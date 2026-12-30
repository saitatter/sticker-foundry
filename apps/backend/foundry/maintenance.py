"""Remove finished work and expired credentials so storage does not grow forever."""

from datetime import UTC, timedelta

from sqlalchemy import delete, or_, select

from .config import get_settings
from .db import after_commit
from .exports import FORMATS
from .models import MediaJob, PasswordResetToken, UserSession, now
from .storage import get_storage

JOB_RETENTION = timedelta(days=7)
PREVIEW_RETENTION = timedelta(hours=1)
CREDENTIAL_GRACE = timedelta(days=1)
EXPORT_RETENTION = timedelta(days=7)


def purge_expired(db):
    moment = now()
    finished = db.scalars(
        select(MediaJob)
        .where(
            MediaJob.status.in_(["COMPLETED", "FAILED", "CANCELLED"]),
            or_(
                MediaJob.completed_at < moment - JOB_RETENTION,
                MediaJob.type.in_(["cutout", "people"])
                & (MediaJob.completed_at < moment - PREVIEW_RETENTION),
            ),
        )
        .with_for_update(skip_locked=True)
    )
    storage = get_storage()
    for job in list(finished):
        for name in ("inputKey", "outputKey"):
            if key := (job.payload or {}).get(name):
                after_commit(db, lambda key=key: storage.delete(key))
        db.delete(job)
    for model in (UserSession, PasswordResetToken):
        ended = model.revoked_at if model is UserSession else model.used_at
        cutoff = moment - CREDENTIAL_GRACE
        db.execute(delete(model).where(or_(model.expires_at < cutoff, ended < cutoff)))


def purge_exports():
    """Cached archives are rebuilt on demand."""
    directory = get_settings().export_directory
    oldest = (now() - EXPORT_RETENTION).replace(tzinfo=UTC).timestamp()
    # Interrupted builds leave .tmp files behind.
    for path in (path for suffix in (*FORMATS, "tmp") for path in directory.glob(f"*.{suffix}")):
        try:
            if path.stat().st_mtime < oldest:
                path.unlink()
        except FileNotFoundError:
            pass
