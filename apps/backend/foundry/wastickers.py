"""Import Sticker Maker (.wastickers) pack archives safely."""

import io
import json
import unicodedata
import zipfile
import zlib
from pathlib import Path
from uuid import uuid4

from sqlalchemy.orm import Session

from .access import Access, quota
from .common import audit, data, fail
from .images import open_image, process_image
from .media import stage_file
from .models import Pack, Sticker, User
from .storage import get_storage

MAX_WASTICKERS_BYTES = 20 * 1024 * 1024
MAX_WASTICKERS_UNCOMPRESSED = 32 * 1024 * 1024
MAX_WASTICKERS_ENTRIES = 64
MAX_TEXT_BYTES = 16 * 1024
MAX_EMOJI_LENGTH = 32


def validate_wastickers_upload(file) -> bytes:
    content = file.file.read(MAX_WASTICKERS_BYTES + 1)
    if len(content) > MAX_WASTICKERS_BYTES:
        fail(413, f"Archive exceeds {MAX_WASTICKERS_BYTES} bytes")
    if not content:
        fail(400, "The archive is empty")
    return content


def _safe_entry_name(name: str) -> str:
    if not name or name.startswith(("/", "\\")) or ":" in name:
        fail(400, "Archive contains an unsafe path")
    normalized = name.replace("\\", "/")
    parts = [part for part in normalized.split("/") if part]
    if any(part in {".", ".."} for part in parts):
        fail(400, "Archive contains an unsafe path")
    if len(parts) != 1:
        fail(400, "Archive must keep sticker files at the top level")
    return parts[0]


def _read_archive(content: bytes) -> dict[str, bytes]:
    try:
        archive = zipfile.ZipFile(io.BytesIO(content))
    except zipfile.BadZipFile:
        fail(400, "Upload is not a valid .wastickers archive")
    entries: dict[str, bytes] = {}
    total_size = 0
    with archive:
        infos = [info for info in archive.infolist() if not info.is_dir()]
        if not infos:
            fail(400, "The archive contains no files")
        if len(infos) > MAX_WASTICKERS_ENTRIES:
            fail(400, f"Archive contains too many files (max {MAX_WASTICKERS_ENTRIES})")
        for info in infos:
            name = _safe_entry_name(info.filename)
            if name.startswith(".") or name.lower() == "__macosx":
                continue
            if info.file_size > MAX_WASTICKERS_UNCOMPRESSED:
                fail(400, "Archive entry is too large")
            remaining = MAX_WASTICKERS_UNCOMPRESSED - total_size
            try:
                with archive.open(info) as member:
                    chunk = member.read(remaining + 1)
            except (zipfile.BadZipFile, zlib.error, EOFError, OSError, RuntimeError):
                # Damaged, encrypted (RuntimeError) or compressed in an unknown way (NotImplementedError).
                fail(400, "Archive is damaged, encrypted or uses an unsupported compression")
            if len(chunk) > remaining:
                fail(400, "Archive exceeds the maximum uncompressed size")
            total_size += len(chunk)
            entries[name] = chunk
    return entries


def _storable(text: str) -> bool:
    """Control characters and lone surrogates cannot be stored in PostgreSQL text."""
    return not any(unicodedata.category(char) in {"Cc", "Cs"} for char in text)


def _clean_name(value, fallback: str) -> str:
    """The first line of a pack or author name, without control characters the database rejects."""
    lines = value.strip().splitlines() if isinstance(value, str) else []
    text = "".join(char for char in lines[0] if _storable(char)).strip() if lines else ""
    return (text or fallback)[:128]


def _read_text(raw: bytes) -> str:
    return raw.decode("utf-8", errors="ignore") if len(raw) <= MAX_TEXT_BYTES else ""


def _pack_document(raw: bytes) -> dict:
    """The first pack described by contents.json, or nothing when the file is not usable."""
    if len(raw) > 256 * 1024:
        return {}
    try:
        document = json.loads(raw)
    except (ValueError, RecursionError):
        return {}
    packs = document.get("sticker_packs") if isinstance(document, dict) else None
    return packs[0] if isinstance(packs, list) and packs and isinstance(packs[0], dict) else {}


def _emoji_map(document: dict) -> dict[str, list[str]]:
    result = {}
    items = document.get("stickers")
    for item in items if isinstance(items, list) else []:
        if not isinstance(item, dict) or not isinstance(item.get("image_file"), str):
            continue
        values = item.get("emojis")
        emojis = [
            value
            for value in (values if isinstance(values, list) else [])
            if isinstance(value, str)
            and value.strip()
            and len(value) <= MAX_EMOJI_LENGTH
            and _storable(value)
        ][:3]
        if emojis:
            result[item["image_file"].lower()] = emojis
    return result


def _extract_metadata(
    entries: dict[str, bytes], filename: str, user: User
) -> tuple[str, str, dict[str, list[str]]]:
    lower_map = {name.lower(): name for name in entries}
    document = _pack_document(entries[lower_map["contents.json"]]) if "contents.json" in lower_map else {}
    name = _clean_name(document.get("name"), _clean_name(Path(filename).stem, "Imported Pack"))
    author = _clean_name(document.get("publisher"), user.display_name)
    if "title.txt" in lower_map:
        name = _clean_name(_read_text(entries[lower_map["title.txt"]]), name)
    if "author.txt" in lower_map:
        author = _clean_name(_read_text(entries[lower_map["author.txt"]]), author)
    return name, author, _emoji_map(document)


def import_wastickers(db: Session, user: User, content: bytes, *, filename: str = "pack.wastickers"):
    entries = _read_archive(content)
    name, publisher, emoji_map = _extract_metadata(entries, filename, user)

    tray_bytes: bytes | None = None
    sticker_entries: list[tuple[str, bytes]] = []
    other_images: list[tuple[str, bytes]] = []

    for entry_name in sorted(entries):
        lower = entry_name.lower()
        if lower in {"title.txt", "author.txt", "contents.json"}:
            continue
        suffix = Path(lower).suffix
        if suffix not in {".webp", ".png", ".jpg", ".jpeg", ".gif"}:
            continue
        if lower.startswith("tray") or lower in {"icon.png", "icon.webp"}:
            if tray_bytes is None:
                tray_bytes = entries[entry_name]
            continue
        if suffix == ".webp":
            sticker_entries.append((entry_name, entries[entry_name]))
        else:
            other_images.append((entry_name, entries[entry_name]))

    # Sticker Maker stores tray icons as a single .png alongside .webp stickers.
    if tray_bytes is None and len(other_images) == 1 and sticker_entries:
        tray_bytes = other_images[0][1]
    elif not sticker_entries and other_images:
        sticker_entries = other_images

    if not sticker_entries:
        fail(400, "Archive contains no sticker images")
    if len(sticker_entries) > 30:
        fail(400, "A pack can contain at most 30 stickers")

    animated_flags = []
    for _, raw in sticker_entries:
        with open_image(raw) as checked:
            animated_flags.append(getattr(checked, "n_frames", 1) > 1)
    if any(animated_flags) and not all(animated_flags):
        fail(400, "Archive cannot mix static and animated stickers")
    is_animated = all(animated_flags)

    processed = []
    seen_hashes: set[str] = set()
    for entry_name, raw in sticker_entries:
        result = process_image(raw, animated=is_animated)
        if result.perceptual_hash in seen_hashes:
            continue
        seen_hashes.add(result.perceptual_hash)
        processed.append((entry_name, result))

    if not processed:
        fail(400, "Archive contains no valid stickers")

    tray_source = tray_bytes if tray_bytes is not None else sticker_entries[0][1]
    tray_result = process_image(tray_source, tray=True, auto_tray=tray_bytes is None)

    total_bytes = sum(item.size for _, item in processed) + tray_result.size
    quota(db, user.id, total_bytes)

    pack = Pack(
        owner_id=user.id,
        name=name,
        publisher=publisher,
        is_animated=is_animated,
    )
    db.add(pack)
    db.flush()

    storage = get_storage()
    cover_key = storage.new_cover_key(pack.id)
    stage_file(db, cover_key, tray_result.content)
    pack.cover_key = cover_key

    for position, (entry_name, item) in enumerate(processed):
        stored_name = f"{uuid4()}.webp"
        key = storage.pack_key(pack.id, stored_name)
        stage_file(db, key, item.content)
        db.add(
            Sticker(
                pack_id=pack.id,
                file_name=stored_name,
                storage_key=key,
                position=position,
                mime_type="image/webp",
                width=item.width,
                height=item.height,
                emojis=emoji_map.get(entry_name.lower(), ["\U0001f600"]),
                size_bytes=item.size,
                sha256=item.sha256,
                perceptual_hash=item.perceptual_hash,
            )
        )

    db.flush()
    audit(
        db,
        user.id,
        "pack.import.wastickers",
        "pack",
        pack.id,
        {"stickerCount": len(processed), "after": data(pack, exclude=("coverKey",))},
    )
    return Access(db, user.id).summary(pack, detail=True)
