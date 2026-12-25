import base64
import hashlib
import io

import pytest
from foundry.config import get_settings
from PIL import Image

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
    url = "/api/imports/cutout"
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
    assert response.status_code == 200, response.text
    assert response.headers["content-type"].startswith("image/png")
    with Image.open(io.BytesIO(response.content)) as cutout:
        assert cutout.getpixel((0, 0))[3] == 0
        assert cutout.getpixel((16, 16))[3] == 255


def test_video_conversion_validates_and_converts_clips(client, owner, monkeypatch):
    import json
    import shutil
    import subprocess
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
