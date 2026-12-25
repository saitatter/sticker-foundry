"""Convert short video clips into animated WebP stickers via ffmpeg."""

import json
import shutil
import subprocess
import tempfile
from pathlib import Path

from .common import fail
from .config import get_settings
from .images import open_image

MAX_VIDEO_BYTES = 20 * 1024 * 1024
MAX_VIDEO_DURATION = 10.0
ALLOWED_VIDEO_EXTENSIONS = {".mp4", ".mov", ".webm", ".m4v", ".mkv"}
ALLOWED_VIDEO_MIMES = {
    "video/mp4",
    "video/quicktime",
    "video/webm",
    "video/x-m4v",
    "video/x-matroska",
    "application/octet-stream",
}


# The file name and MIME type come from the client. Only open real video containers, so a
# playlist disguised as a video cannot make ffmpeg read other files or addresses.
SAFE_INPUT = ["-protocol_whitelist", "file", "-format_whitelist", "mov,matroska"]


def validate_video_upload(file) -> bytes:
    filename = Path(file.filename or "").name.lower()
    suffix = Path(filename).suffix
    mime = (file.content_type or "").split(";")[0].strip().lower()
    if mime not in ALLOWED_VIDEO_MIMES and not mime.startswith("video/"):
        fail(400, "Only video uploads are accepted")
    if mime == "application/octet-stream" and suffix not in ALLOWED_VIDEO_EXTENSIONS:
        fail(400, "Only MP4, MOV, WebM, M4V, or MKV videos are accepted")
    content = file.file.read(MAX_VIDEO_BYTES + 1)
    if len(content) > MAX_VIDEO_BYTES:
        fail(413, f"Video upload exceeds {MAX_VIDEO_BYTES} bytes")
    if not content:
        fail(400, "The video file is empty")
    return content


def _probe_video(path: Path) -> tuple[int, int]:
    ffprobe = shutil.which("ffprobe")
    if not ffprobe:
        fail(503, "Video conversion requires ffmpeg on the server")
    try:
        proc = subprocess.run(
            [
                ffprobe,
                "-v",
                "error",
                *SAFE_INPUT,
                "-select_streams",
                "v:0",
                "-show_entries",
                "stream=width,height",
                "-of",
                "json",
                str(path),
            ],
            check=True,
            capture_output=True,
            timeout=10,
        )
        data = json.loads(proc.stdout.decode("utf-8", errors="replace"))
        streams = data.get("streams") or []
        if not streams:
            fail(400, "Video file contains no video stream")
        width = int(streams[0].get("width") or 0)
        height = int(streams[0].get("height") or 0)
    except (OSError, subprocess.SubprocessError, ValueError, KeyError):
        fail(400, "Could not inspect video file")
    if width <= 0 or height <= 0:
        fail(400, "Video has invalid dimensions")
    settings = get_settings()
    if width * height > settings.upload_max_pixels:
        fail(400, f"Video resolution {width}x{height} exceeds {settings.upload_max_pixels} pixels")
    return width, height


def video_to_animated_webp(
    content: bytes,
    *,
    filename: str = "clip.mp4",
    start: float = 0.0,
    duration: float = MAX_VIDEO_DURATION,
    fps: int = 15,
) -> bytes:
    if start < 0 or duration < 0.2 or duration > MAX_VIDEO_DURATION or not 1 <= fps <= 30:
        fail(400, "Choose a video trim of 0.2 to 10 seconds at 1 to 30 FPS")
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        fail(503, "Video conversion requires ffmpeg on the server")
    suffix = Path(filename).suffix.lower()
    if suffix not in ALLOWED_VIDEO_EXTENSIONS:
        suffix = ".mp4"
    with tempfile.TemporaryDirectory(prefix="sticker-foundry-video-") as directory:
        source = Path(directory) / f"input{suffix}"
        target = Path(directory) / "output.webp"
        source.write_bytes(content)
        _probe_video(source)
        try:
            subprocess.run(
                [
                    ffmpeg,
                    "-y",
                    "-v",
                    "error",
                    "-ss",
                    f"{start:.3f}",
                    "-t",
                    f"{duration:.3f}",
                    *SAFE_INPUT,
                    "-i",
                    str(source),
                    "-an",
                    "-sn",
                    "-dn",
                    "-vf",
                    f"fps={fps},scale=512:512:force_original_aspect_ratio=decrease",
                    "-c:v",
                    "libwebp",
                    "-loop",
                    "0",
                    "-preset",
                    "default",
                    "-quality",
                    "75",
                    "-compression_level",
                    "4",
                    str(target),
                ],
                cwd=directory,
                check=True,
                capture_output=True,
                timeout=30,
            )
        except subprocess.TimeoutExpired:
            fail(408, "Video conversion timed out")
        except (OSError, subprocess.SubprocessError):
            fail(400, "Could not convert video into an animated sticker")
        if not target.is_file() or target.stat().st_size == 0:
            fail(400, "Could not convert video into an animated sticker")
        result = target.read_bytes()
    with open_image(result) as checked:
        if getattr(checked, "n_frames", 1) < 2:
            fail(400, "Video clip produced fewer than two animated frames")
    return result
