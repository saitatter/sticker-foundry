import hashlib
import io
import json
import os
import zipfile
from typing import Literal
from uuid import uuid4

from fastapi.responses import FileResponse
from PIL import Image

from .access import stickers
from .common import fail
from .config import get_settings
from .storage import get_storage


def released(pack, rows):
    return [row for row in rows if not pack.requires_approval or row.review_status == "APPROVED"]


def export_stickers(db, pack):
    return released(pack, stickers(db, pack.id))


def clean_emojis(values):
    return [value for value in (values or []) if value][:3] or ["\U0001f600"]


def content_hash(pack, rows, *, tray=True):
    digest = hashlib.sha256(f"{pack.id}:{pack.image_data_version}:{str(pack.is_animated).lower()}".encode())
    if tray:
        storage = get_storage()
        try:
            if not pack.cover_key:
                raise FileNotFoundError("No cover")
            digest.update(storage.read(pack.cover_key))
        except FileNotFoundError:
            digest.update(b"missing-tray-icon")
    for row in rows:
        digest.update(f"{row.file_name}:{row.sha256}".encode())
    return digest.hexdigest()


def contents(db, pack):
    rows = export_stickers(db, pack)
    if not 3 <= len(rows) <= 30:
        fail(400, "A WhatsApp pack needs between 3 and 30 eligible stickers")
    return {
        "android_play_store_link": "",
        "ios_app_store_link": "",
        "sticker_packs": [
            {
                "identifier": pack.id[:128],
                "name": pack.name,
                "publisher": pack.publisher,
                "tray_image_file": "tray_icon.webp",
                "image_data_version": pack.image_data_version,
                "avoid_cache": False,
                "animated_sticker_pack": pack.is_animated,
                "publisher_email": "",
                "publisher_website": "",
                "privacy_policy_website": "",
                "license_agreement_website": "",
                "stickers": [
                    {
                        "image_file": row.file_name,
                        "emojis": clean_emojis(row.emojis),
                        **({"accessibility_text": row.accessibility_text} if row.accessibility_text else {}),
                    }
                    for row in rows
                ],
            }
        ],
    }


def manifest(db, pack):
    rows = export_stickers(db, pack)
    return {
        "id": pack.id,
        "name": pack.name,
        "publisher": pack.publisher,
        "requiresApproval": pack.requires_approval,
        "isAnimated": pack.is_animated,
        "imageDataVersion": pack.image_data_version,
        "stickerCount": len(rows),
        "canExport": 3 <= len(rows) <= 30,
        "contentHash": content_hash(pack, rows),
        "exportPath": f"/packs/{pack.id}/export",
        "trayIconPath": f"/packs/{pack.id}/tray-icon",
        "stickers": [
            {
                "fileName": row.file_name,
                "emojis": clean_emojis(row.emojis),
                "accessibilityText": row.accessibility_text,
                "sha256": row.sha256,
                "sizeBytes": row.size_bytes,
            }
            for row in rows
        ],
    }


def zip_entries(db, pack, rows, cover):
    yield "contents.json", json.dumps(contents(db, pack), ensure_ascii=False, indent=2)
    yield "tray_icon.webp", cover
    for row in rows:
        if "/" in row.file_name or "\\" in row.file_name or row.file_name in {".", ".."}:
            raise ValueError("Unsafe sticker filename")
        yield row.file_name, get_storage().read(row.storage_key)


def wastickers_entries(db, pack, rows, cover):
    yield "title.txt", pack.name
    yield "author.txt", pack.publisher
    with Image.open(io.BytesIO(cover)) as image:
        tray = io.BytesIO()
        image.convert("RGBA").save(tray, format="PNG")
    yield "tray.png", tray.getvalue()
    for index, row in enumerate(rows, start=1):
        yield f"{index:02d}.webp", get_storage().read(row.storage_key)


ExportFormat = Literal["zip", "wastickers"]
FORMATS = {
    "zip": (zip_entries, "application/zip"),
    "wastickers": (wastickers_entries, "application/octet-stream"),
}


def build_archive(db, pack, kind: ExportFormat = "zip"):
    """The path and checksum of the pack's archive, built once for each version of its content."""
    contents(db, pack)
    rows = export_stickers(db, pack)
    checksum = content_hash(pack, rows)
    directory = get_settings().export_directory.resolve()
    directory.mkdir(parents=True, exist_ok=True)
    target = directory / f"{pack.id}-{checksum}.{kind}"
    if not target.is_relative_to(directory):
        raise ValueError("Unsafe export path")
    if target.is_file():
        return target, checksum
    if not pack.cover_key:
        fail(400, "Set a tray icon before exporting")
    temporary = target.with_suffix(f".{uuid4()}.tmp")
    try:
        with zipfile.ZipFile(temporary, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
            entries, _ = FORMATS[kind]
            for name, content in entries(db, pack, rows, get_storage().read(pack.cover_key)):
                archive.writestr(name, content)
        os.replace(temporary, target)
    finally:
        temporary.unlink(missing_ok=True)
    return target, checksum


def export_response(db, pack, kind: ExportFormat):
    path, checksum = build_archive(db, pack, kind)
    return FileResponse(
        path,
        media_type=FORMATS[kind][1],
        filename=f"sticker-pack-{pack.id}.{kind}",
        headers={"ETag": f'"{checksum}"'},
    )
