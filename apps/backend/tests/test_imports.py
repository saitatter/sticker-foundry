import base64
import hashlib
import io
import json
import shutil
import subprocess
import zipfile
from datetime import timedelta

import numpy as np
import pytest
from foundry.config import get_settings
from foundry.db import transaction
from foundry.maintenance import purge_expired
from foundry.models import MediaJob, now
from PIL import Image

from .conftest import register
from .test_packs import image_bytes


@pytest.mark.parametrize("animated", [False, True])
def test_import_inspection_validates_media_without_creating_packs(client, owner, animated):
    _, headers = owner
    content = image_bytes(animated=animated)
    response = client.post(
        "/api/imports/inspect", headers=headers, files={"file": ("sticker.webp", content, "image/webp")}
    )
    assert response.status_code == 200, response.text
    info = response.json()
    assert info["animated"] is animated
    assert info["frames"] == (3 if animated else 1)
    assert (info["width"], info["height"]) == (64, 48)
    assert info["sha256"] == hashlib.sha256(content).hexdigest()
    with Image.open(io.BytesIO(base64.b64decode(info["thumbnail"]))) as thumbnail:
        assert thumbnail.format == "PNG" and max(thumbnail.size) <= 128
    assert client.get("/api/packs", headers=headers).json() == []


def test_inspection_requires_auth_and_rejects_unsafe_images(client, owner, monkeypatch):
    _, headers = owner
    url = "/api/imports/inspect"
    assert client.post(url, files={"file": ("a.png", image_bytes(), "image/png")}).status_code == 401
    for content, mime in [(b"broken", "image/webp"), (b"text", "text/plain")]:
        assert (
            client.post(url, headers=headers, files={"file": ("bad.webp", content, mime)}).status_code == 400
        )
    oversized = b"x" * (10 * 1024 * 1024 + 1)
    assert (
        client.post(url, headers=headers, files={"file": ("big.png", oversized, "image/png")}).status_code
        == 413
    )
    monkeypatch.setenv("UPLOAD_MAX_PIXELS", "10")
    get_settings.cache_clear()
    response = client.post(url, headers=headers, files={"file": ("a.png", image_bytes(), "image/png")})
    assert response.status_code == 400 and "too large" in response.json()["message"]


def test_cutout_preview_runs_removal_and_validates_inputs(client, owner):
    _, headers = owner
    url = "/api/imports/cutout/jobs"
    photo = Image.new("RGBA", (32, 32), (255, 255, 255, 255))
    for y in range(10, 22):
        for x in range(10, 22):
            photo.putpixel((x, y), (200, 20, 20, 255))
    buf = io.BytesIO()
    photo.save(buf, format="PNG")
    png = buf.getvalue()

    assert client.post(url, files={"file": ("a.png", png, "image/png")}).status_code == 401
    assert (
        client.post(
            url,
            headers=headers,
            files={"file": ("a.png", png, "image/png")},
            data={"backgroundRemovalMode": "none"},
        ).status_code
        == 400
    )
    assert (
        client.post(
            url,
            headers=headers,
            files={"file": ("anim.webp", image_bytes(animated=True), "image/webp")},
            data={"backgroundRemovalMode": "threshold"},
        ).status_code
        == 400
    )

    response = client.post(
        url,
        headers=headers,
        files={"file": ("a.png", png, "image/png")},
        data={"backgroundRemovalMode": "threshold", "backgroundRemovalThreshold": "240"},
    )
    assert response.status_code == 202, response.text
    job = response.json()
    assert job["status"] == "COMPLETED", job
    preview = client.get(f"{url}/{job['id']}/file", headers=headers)
    assert preview.headers["content-type"].startswith("image/png")
    with Image.open(io.BytesIO(preview.content)) as cutout:
        assert cutout.getpixel((0, 0))[3] == 0
        assert cutout.getpixel((16, 16))[3] == 255
    _, stranger = register(client, "other@example.test")
    assert client.get(f"{url}/{job['id']}/file", headers=stranger).status_code == 404

    # Previews of private photos are kept only briefly.
    files = get_settings().data_dir / "packs" / "jobs"
    assert [path.name for path in files.rglob("*") if path.is_file()] == ["output"]
    with transaction() as db:
        db.get(MediaJob, job["id"]).completed_at = now() - timedelta(hours=2)
    with transaction() as db:
        purge_expired(db)
    assert not [path for path in files.rglob("*") if path.is_file()]
    assert client.get(f"{url}/{job['id']}/file", headers=headers).status_code == 404


def test_video_conversion_validates_and_converts_clips(client, owner, monkeypatch):
    from pathlib import Path

    _, headers = owner
    url = "/api/imports/video"
    assert client.post(url, files={"file": ("a.mp4", b"video", "video/mp4")}).status_code == 401
    assert (
        client.post(url, headers=headers, files={"file": ("a.txt", b"hello", "text/plain")}).status_code
        == 400
    )

    monkeypatch.setattr(shutil, "which", lambda name: None)
    assert (
        client.post(url, headers=headers, files={"file": ("a.mp4", b"video", "video/mp4")}).status_code == 503
    )

    monkeypatch.setattr(shutil, "which", lambda name: f"/usr/bin/{name}")
    animated = image_bytes(animated=True)

    def fake_run(args, **kwargs):
        if "ffprobe" in args[0]:
            stdout = json.dumps({"streams": [{"width": 640, "height": 480}]}).encode()
            return subprocess.CompletedProcess(args, 0, stdout=stdout, stderr=b"")
        Path(args[-1]).write_bytes(animated)
        return subprocess.CompletedProcess(args, 0, stdout=b"", stderr=b"")

    monkeypatch.setattr(subprocess, "run", fake_run)
    response = client.post(
        url,
        headers=headers,
        files={"file": ("clip.mp4", b"fake-mp4-data", "video/mp4")},
        data={"start": "1.0", "duration": "4.0", "fps": "12"},
    )
    assert response.status_code == 200, response.text
    assert response.headers["content-type"].startswith("image/webp")
    with Image.open(io.BytesIO(response.content)) as converted:
        assert getattr(converted, "n_frames", 1) >= 2

    # Rejects clips exceeding the configured pixel budget before decoding.
    monkeypatch.setenv("UPLOAD_MAX_PIXELS", "1000")
    get_settings.cache_clear()
    too_large = client.post(
        url,
        headers=headers,
        files={"file": ("clip.mp4", b"fake-mp4-data", "video/mp4")},
    )
    assert too_large.status_code == 400 and "exceeds" in too_large.json()["message"]


@pytest.mark.skipif(not shutil.which("ffmpeg"), reason="ffmpeg is not installed")
@pytest.mark.parametrize(("extension", "codec"), [("mp4", "mpeg4"), ("mov", "mpeg4"), ("webm", "libvpx")])
def test_only_real_video_containers_are_opened(client, owner, tmp_path, extension, codec):
    clip = tmp_path / f"clip.{extension}"
    subprocess.run(
        ["ffmpeg", "-v", "error", "-f", "lavfi", "-i", "smptebars=size=64x64:rate=10", "-t", "1"]
        + ["-vf", "hue=h=t*90", "-c:v", codec, str(clip)],
        check=True,
    )

    def convert(content):
        return client.post(
            "/api/imports/video",
            headers=owner[1],
            files={"file": (f"clip.{extension}", content, "application/octet-stream")},
        ).status_code

    assert convert(clip.read_bytes()) == 200
    playlist = f"ffconcat version 1.0\nfile {clip.name}\n".encode()
    assert convert(playlist) == 400
    assert convert(f"#EXTM3U\n#EXTINF:1,\n{clip.as_posix()}\n#EXT-X-ENDLIST\n".encode()) == 400


@pytest.mark.skipif(not shutil.which("ffmpeg"), reason="ffmpeg is not installed")
def test_a_ten_second_clip_becomes_an_animated_sticker(client, owner, tmp_path):
    _, headers = owner
    clip = tmp_path / "clip.mp4"
    subprocess.run(
        [
            *("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "smptebars=size=720x720:rate=30"),
            *("-vf", "hue=h=t*36", "-t", "10", "-pix_fmt", "yuv420p", str(clip)),
        ],
        check=True,
    )
    converted = client.post(
        "/api/imports/video", headers=headers, files={"file": ("clip.mp4", clip.read_bytes(), "video/mp4")}
    )
    assert converted.status_code == 200, converted.text
    pack = client.post(
        "/api/packs", headers=headers, json={"name": "Clips", "publisher": "QA", "isAnimated": True}
    ).json()
    # The editor always sends its trim range, even when nothing was changed.
    saved = client.post(
        f"/api/packs/{pack['id']}/stickers",
        headers=headers,
        files={"file": ("clip.webp", converted.content, "image/webp")},
        data={
            "backgroundRemovalMode": "none",
            "animatedTrimStart": "0",
            "animatedTrimEnd": "10",
            "animatedFrameRate": "15",
        },
    )
    assert saved.status_code == 201, saved.text


def test_wastickers_export_and_import_roundtrip_and_safety(client, owner):
    _, headers = owner
    pack = client.post(
        "/api/packs",
        headers=headers,
        json={"name": "Cafe Pack", "publisher": "Barista", "isPublic": True},
    ).json()
    for color in ((220, 40, 40, 255), (40, 200, 60, 255), (40, 80, 220, 255)):
        buf = io.BytesIO()
        Image.new("RGBA", (64, 64), color).save(buf, format="PNG")
        assert (
            client.post(
                f"/api/packs/{pack['id']}/stickers",
                headers=headers,
                files={"file": ("sticker.png", buf.getvalue(), "image/png")},
            ).status_code
            == 201
        )

    exported = client.get(f"/api/packs/{pack['id']}/export?format=wastickers", headers=headers)
    assert exported.status_code == 200, exported.text
    assert exported.headers["content-disposition"].endswith('.wastickers"')
    with zipfile.ZipFile(io.BytesIO(exported.content)) as archive:
        names = set(archive.namelist())
        assert {"title.txt", "author.txt", "tray.png", "01.webp", "02.webp", "03.webp"} <= names
        assert archive.read("title.txt").decode() == "Cafe Pack"
        assert archive.read("author.txt").decode() == "Barista"

    pub_export = client.get(f"/api/public/packs/{pack['id']}/export?format=wastickers")
    assert pub_export.status_code == 200

    imported = client.post(
        "/api/imports/wastickers",
        headers=headers,
        files={"file": ("cafe.wastickers", exported.content, "application/octet-stream")},
    )
    assert imported.status_code == 201, imported.text
    created = imported.json()
    assert created["id"] != pack["id"]
    assert created["name"] == "Cafe Pack"
    assert created["publisher"] == "Barista"
    assert created["isAnimated"] is False
    assert len(created["stickers"]) == 3

    # Rejects unsafe archive paths (zip slip).
    bad_buf = io.BytesIO()
    with zipfile.ZipFile(bad_buf, "w") as archive:
        archive.writestr("../escape.webp", image_bytes())
    assert (
        client.post(
            "/api/imports/wastickers",
            headers=headers,
            files={"file": ("bad.wastickers", bad_buf.getvalue(), "application/octet-stream")},
        ).status_code
        == 400
    )

    # Rejects mixing static and animated stickers in one archive.
    mixed_buf = io.BytesIO()
    with zipfile.ZipFile(mixed_buf, "w") as archive:
        archive.writestr("01.webp", image_bytes(animated=False))
        archive.writestr("02.webp", image_bytes(animated=True))
    mixed = client.post(
        "/api/imports/wastickers",
        headers=headers,
        files={"file": ("mixed.wastickers", mixed_buf.getvalue(), "application/octet-stream")},
    )
    assert mixed.status_code == 400 and "mix" in mixed.json()["message"]


def sticker_archive(**extra):
    output = io.BytesIO()
    with zipfile.ZipFile(output, "w") as archive:
        for index in range(3):
            archive.writestr(f"{index}.webp", image_bytes(index))
        for name, content in extra.items():
            archive.writestr(name.replace("_", "."), content)
    return output.getvalue()


def import_archive(client, headers, content):
    return client.post(
        "/api/imports/wastickers",
        headers=headers,
        files={"file": ("my pack.wastickers", content, "application/octet-stream")},
    )


@pytest.mark.parametrize("damage", ["checksum", "encrypted", "compression"])
def test_unreadable_wastickers_archives_are_rejected(client, owner, damage):
    content = bytearray(sticker_archive())
    central = content.find(b"PK\x01\x02")
    if damage == "checksum":
        content[60] ^= 0xFF
    elif damage == "encrypted":
        content[6] |= 1
        content[central + 8] |= 1
    else:
        content[8] = content[central + 10] = 99
    response = import_archive(client, owner[1], bytes(content))
    assert response.status_code == 400 and "damaged" in response.json()["message"]


@pytest.mark.parametrize(
    "document", ["[]", "{", '{"sticker_packs": {"a": 1}}', '{"sticker_packs": [{"stickers": 5}]}']
)
def test_unusable_wastickers_metadata_is_ignored(client, owner, document):
    response = import_archive(client, owner[1], sticker_archive(contents_json=document))
    assert response.status_code == 201, response.text
    assert response.json()["name"] == "my pack" and response.json()["publisher"] == "Owner"


def test_wastickers_text_is_cleaned_before_it_is_stored(client, owner):
    stickers = [{"image_file": "0.webp", "emojis": ["x" * 5000, "\U0001f389"]}]
    document = json.dumps({"sticker_packs": [{"name": "ignored", "stickers": stickers}]})
    response = import_archive(
        client, owner[1], sticker_archive(contents_json=document, title_txt="My\0 Pack\nsecond line")
    )
    assert response.status_code == 201, response.text
    assert response.json()["name"] == "My Pack"
    assert response.json()["stickers"][0]["emojis"] == ["\U0001f389"]


def test_people_detection_returns_boxes_from_the_media_queue(client, owner, monkeypatch):
    _, headers = owner
    url = "/api/imports/people/jobs"
    photo = {"file": ("a.png", image_bytes(), "image/png")}
    assert client.post(url, headers=headers, files=photo).status_code == 400

    get_settings().person_detect_command = "detect {input} {output}"

    def provider(args, **kwargs):
        with open(args[-1], "wb") as output:
            np.savez(output, boxes=[[0.0, 0.25, 0.5, 1.0]], masks=np.zeros((1, 4, 4), bool))

    monkeypatch.setattr(subprocess, "run", provider)
    assert client.post(url, files=photo).status_code == 401
    response = client.post(url, headers=headers, files=photo)
    assert response.status_code == 202, response.text
    job = response.json()
    assert job["status"] == "COMPLETED", job
    assert job["result"] == {"people": [{"left": 0.0, "top": 0.25, "right": 0.5, "bottom": 1.0}]}
