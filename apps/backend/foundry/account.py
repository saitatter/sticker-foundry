"""Permanent removal of an account and everything it owns."""

from fastapi import APIRouter, Depends
from sqlalchemy import select
from sqlalchemy.orm import Session

from .auth import check_password, current_user
from .common import audit, fail
from .db import after_commit, db_dependency
from .models import MediaJob, Pack, User
from .packs import delete_pack_files
from .schemas import DeleteAccount
from .storage import get_storage

router = APIRouter(prefix="/auth", tags=["Accounts"])


@router.post("/account/delete")
def delete_account(payload: DeleteAccount, user: User = Depends(current_user), db: Session = db_dependency):
    if not check_password(payload.password, user.password_hash):
        fail(403, "Current password is incorrect")
    if user.is_admin:
        fail(400, "The administrator account cannot be deleted")
    for pack_id in db.scalars(select(Pack.id).where(Pack.owner_id == user.id).with_for_update()).all():
        after_commit(db, lambda pack_id=pack_id: delete_pack_files(pack_id))
    for job in db.scalars(select(MediaJob).where(MediaJob.user_id == user.id)).all():
        for name in ("inputKey", "outputKey"):
            if key := (job.payload or {}).get(name):
                after_commit(db, lambda key=key: get_storage().delete(key))
        db.delete(job)
    audit(db, None, "auth.account.delete", "user", user.id)
    # Packs, owned teams, memberships, comments and sessions go with the account.
    db.delete(user)
    return {"deleted": True}
