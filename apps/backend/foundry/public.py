"""Read-only access to public packs, without an account."""

from typing import Literal

from fastapi import APIRouter, Query, Request
from fastapi.responses import FileResponse, Response
from sqlalchemy import func, or_, select
from sqlalchemy.orm import Session

from .access import pack_counts, public_pack, public_summary
from .common import fail
from .db import db_dependency
from .exports import build_wastickers, build_zip, export_stickers
from .models import Pack, Sticker
from .packs import cover_response, find_sticker
from .storage import get_storage

router = APIRouter(prefix="/public/packs", tags=["Public packs"])


@router.get("")
def discover(
    q: str = Query("", max_length=128),
    show: Literal["all", "ready", "needs-work", "static", "animated"] = "all",
    sort: Literal["updated", "name", "stickers"] = "updated",
    limit: int = Query(100, ge=1, le=100),
    offset: int = Query(0, ge=0),
    db: Session = db_dependency,
):
    released = (
        select(func.count())
        .where(
            Sticker.pack_id == Pack.id,
            or_(Pack.requires_approval.is_(False), Sticker.review_status == "APPROVED"),
        )
        .correlate(Pack)
        .scalar_subquery()
    )
    query = select(Pack).where(Pack.is_public.is_(True))
    if text := q.strip():
        query = query.where(
            or_(
                *(
                    field.icontains(text, autoescape=True)
                    for field in (Pack.name, Pack.publisher, Pack.description)
                )
            )
        )
    if show in {"static", "animated"}:
        query = query.where(Pack.is_animated.is_(show == "animated"))
    elif show != "all":
        ready = released.between(3, 30)
        query = query.where(ready if show == "ready" else ~ready)
    order = {
        "updated": Pack.updated_at.desc(),
        "name": func.lower(Pack.name),
        "stickers": released.desc(),
    }[sort]
    rows = list(db.scalars(query.order_by(order, Pack.id).offset(offset).limit(limit)))
    counts = pack_counts(db, [row.id for row in rows])
    return [public_summary(db, row, counts=counts.get(row.id, (0, 0))) for row in rows]


@router.get("/{pack_id}")
def public_detail(pack_id: str, db: Session = db_dependency):
    return public_summary(db, public_pack(db, pack_id), detail=True)


@router.get("/{pack_id}/tray-icon")
def public_cover(pack_id: str, request: Request, db: Session = db_dependency):
    return cover_response(db, public_pack(db, pack_id), request, public=True)


@router.get("/{pack_id}/stickers/{sticker_id}/file")
def public_sticker(pack_id: str, sticker_id: str, db: Session = db_dependency):
    pack = public_pack(db, pack_id)
    sticker = find_sticker(db, pack_id, sticker_id)
    if pack.requires_approval and sticker.review_status != "APPROVED":
        fail(404, "Public sticker not found")
    return Response(
        get_storage().read(sticker.storage_key),
        media_type="image/webp",
        headers={"Cache-Control": "public, max-age=300"},
    )


@router.get("/{pack_id}/export")
def public_export(
    pack_id: str,
    format: Literal["zip", "wastickers"] = Query("zip"),
    db: Session = db_dependency,
):
    pack = public_pack(db, pack_id)
    if not 3 <= len(export_stickers(db, pack)) <= 30:
        fail(404, "Public pack is not exportable yet")
    if format == "wastickers":
        path, checksum = build_wastickers(db, pack)
        return FileResponse(
            path,
            media_type="application/octet-stream",
            filename=f"sticker-pack-{pack_id}.wastickers",
            headers={"ETag": f'"{checksum}"'},
        )
    path, checksum = build_zip(db, pack)
    return FileResponse(
        path,
        media_type="application/zip",
        filename=f"sticker-pack-{pack_id}.zip",
        headers={"ETag": f'"{checksum}"'},
    )
