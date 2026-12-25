"""What a device needs to decide which packs to download for offline use."""

import hashlib

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from .access import Access, stickers_by_pack
from .auth import current_user
from .common import iso
from .db import db_dependency
from .exports import content_hash, released
from .models import Pack, User, now

router = APIRouter(prefix="/sync", tags=["Offline sync"])


@router.get("/packs")
def sync(user: User = Depends(current_user), db: Session = db_dependency):
    access = Access(db, user.id)
    rows = list(db.scalars(access.visible().order_by(Pack.updated_at.desc(), Pack.name)))
    grouped = stickers_by_pack(db, [row.id for row in rows])
    result = []
    for pack in rows:
        exported = released(pack, grouped[pack.id])
        summary = access.summary(pack, rows=grouped[pack.id])
        summary["stickerCount"] = len(exported)
        summary["isOwner"] = pack.owner_id == user.id
        summary["contentHash"] = content_hash(pack, exported, tray=False)
        summary["syncHash"] = hashlib.sha256(
            f"{pack.id}:{pack.image_data_version}:{len(exported)}:{iso(pack.updated_at)}:{str(pack.is_animated).lower()}".encode()
        ).hexdigest()
        summary["exportPath"] = f"/packs/{pack.id}/export"
        summary["trayIconPath"] = f"/packs/{pack.id}/tray-icon"
        result.append(summary)
    return {"serverTime": iso(now()), "packs": result}
