"""Read-only media inspection and preview cutouts before saving."""

import base64
import hashlib
import io

from fastapi import APIRouter, Depends, File, Form, UploadFile
from fastapi.responses import Response
from PIL import Image
from sqlalchemy.orm import Session

from .auth import current_user
from .common import fail
from .db import db_dependency
from .images import background_cutout, open_image
from .models import User
from .packs import media_options, upload_bytes
from .schemas import MediaOptions
from .video import MAX_VIDEO_DURATION, validate_video_upload, video_to_animated_webp
from .wastickers import import_wastickers, validate_wastickers_upload

router = APIRouter(prefix="/imports", tags=["Imports"])


@router.post("/inspect")
def inspect_image(file: UploadFile = File(...), user: User = Depends(current_user)):
    content = upload_bytes(file)
    with open_image(content) as image:
        width, height = image.size
        frames = getattr(image, "n_frames", 1)
        image.seek(0)
        preview = image.convert("RGBA")
        preview.thumbnail((128, 128), Image.Resampling.LANCZOS)
        output = io.BytesIO()
        preview.save(output, format="PNG")
    return {
        "sha256": hashlib.sha256(content).hexdigest(),
        "width": width,
        "height": height,
        "frames": frames,
        "animated": frames > 1,
        "thumbnail": base64.b64encode(output.getvalue()).decode("ascii"),
    }


@router.post("/cutout")
def preview_cutout(
    file: UploadFile = File(...),
    options: MediaOptions = Depends(media_options),
    user: User = Depends(current_user),
):
    if options.backgroundRemovalMode == "none":
        fail(400, "Choose a background removal mode to preview")
    content = upload_bytes(file)
    with open_image(content) as image:
        if getattr(image, "n_frames", 1) > 1:
            fail(400, "Cutout preview is only available for static images")
    result = background_cutout(content, options)
    return Response(content=result, media_type="image/png")


@router.post("/video")
def convert_video(
    file: UploadFile = File(...),
    start: float = Form(0.0),
    duration: float = Form(MAX_VIDEO_DURATION),
    fps: int = Form(15),
    user: User = Depends(current_user),
):
    content = validate_video_upload(file)
    result = video_to_animated_webp(
        content, filename=file.filename or "clip.mp4", start=start, duration=duration, fps=fps
    )
    return Response(content=result, media_type="image/webp")


@router.post("/wastickers", status_code=201)
def upload_wastickers(
    file: UploadFile = File(...),
    user: User = Depends(current_user),
    db: Session = db_dependency,
):
    content = validate_wastickers_upload(file)
    return import_wastickers(db, user, content, filename=file.filename or "pack.wastickers")
