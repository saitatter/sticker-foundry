"""Media inspection, conversion and preview cutouts before saving."""

import base64
import hashlib
import io
from uuid import uuid4

from fastapi import APIRouter, Depends, File, Form, UploadFile
from fastapi.responses import Response
from PIL import Image
from sqlalchemy.orm import Session

from .auth import current_user
from .common import fail
from .config import get_settings
from .db import db_dependency
from .images import open_image
from .jobs import assert_queue_capacity, enqueue, owned_job
from .media import stage_file
from .models import User
from .packs import media_options, upload_bytes
from .schemas import MediaOptions
from .storage import get_storage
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


@router.post("/cutout/jobs", status_code=202)
def queue_cutout(
    file: UploadFile = File(...),
    options: MediaOptions = Depends(media_options),
    user: User = Depends(current_user),
    db: Session = db_dependency,
):
    if options.backgroundRemovalMode == "none":
        fail(400, "Choose a background removal mode to preview")
    content = upload_bytes(file)
    with open_image(content) as image:
        if getattr(image, "n_frames", 1) > 1:
            fail(400, "Cutout preview is only available for static images")
    assert_queue_capacity(db)
    storage = get_storage()
    folder = f"{get_settings().s3_prefix}/jobs/{uuid4()}"
    payload = {
        "inputKey": storage.safe_key(f"{folder}/input"),
        "outputKey": storage.safe_key(f"{folder}/output"),
        "options": options.model_dump(),
    }
    stage_file(db, payload["inputKey"], content)
    return enqueue(db, user.id, "cutout", payload)


@router.get("/cutout/jobs/{job_id}/file")
def cutout_file(job_id: str, user: User = Depends(current_user), db: Session = db_dependency):
    job = owned_job(db, user.id, job_id)
    if job.type != "cutout" or job.status != "COMPLETED":
        fail(404, "Cutout preview not found")
    return Response(
        get_storage().read(job.payload["outputKey"]),
        media_type="image/png",
        headers={"Cache-Control": "no-store"},
    )


@router.post("/people/jobs", status_code=202)
def queue_people(
    file: UploadFile = File(...),
    user: User = Depends(current_user),
    db: Session = db_dependency,
):
    if not get_settings().person_detect_command:
        fail(400, "Choosing people is not set up on this server")
    content = upload_bytes(file)
    with open_image(content) as image:
        if getattr(image, "n_frames", 1) > 1:
            fail(400, "People can only be chosen in static images")
    assert_queue_capacity(db)
    key = get_storage().safe_key(f"{get_settings().s3_prefix}/jobs/{uuid4()}/input")
    stage_file(db, key, content)
    return enqueue(db, user.id, "people", {"inputKey": key})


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
