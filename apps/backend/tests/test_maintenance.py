import os
from datetime import timedelta

import pytest
from foundry.config import get_settings
from foundry.db import transaction
from foundry.maintenance import purge_expired, purge_exports
from foundry.models import MediaJob, UserSession, now
from foundry.storage import get_storage
from sqlalchemy import select


def test_old_finished_jobs_their_files_and_expired_sessions_are_removed(client, owner):
    old = now() - timedelta(days=8)
    get_storage().write("packs/jobs/old/input", b"raw")
    with transaction() as db:
        user_id = db.scalar(select(UserSession.user_id))
        db.add(
            MediaJob(
                type="media", status="FAILED", completed_at=old, payload={"inputKey": "packs/jobs/old/input"}
            )
        )
        db.add(MediaJob(type="media", status="COMPLETED", completed_at=now()))
        db.add(MediaJob(type="media", status="QUEUED"))
        db.add(UserSession(user_id=user_id, refresh_token_hash="expired", expires_at=old))

    with transaction() as db:
        purge_expired(db)

    with transaction() as db:
        assert sorted(db.scalars(select(MediaJob.status))) == ["COMPLETED", "QUEUED"]
        assert "expired" not in list(db.scalars(select(UserSession.refresh_token_hash)))
        assert len(list(db.scalars(select(UserSession)))) == 1
    assert not get_storage().exists("packs/jobs/old/input")


@pytest.mark.parametrize("suffix", ["zip", "wastickers", "tmp"])
def test_only_old_export_archives_are_removed(client, suffix):
    directory = get_settings().export_directory
    directory.mkdir(parents=True, exist_ok=True)
    old, fresh = directory / f"old.{suffix}", directory / f"fresh.{suffix}"
    old.write_bytes(b"")
    fresh.write_bytes(b"")
    stamp = old.stat().st_mtime - 8 * 86400
    os.utime(old, (stamp, stamp))

    purge_exports()

    assert not old.exists() and fresh.exists()


def test_a_sent_reset_email_keeps_no_plain_token(client, owner, monkeypatch):
    get_settings().smtp_host = "smtp.example.test"
    monkeypatch.setattr("foundry.worker.send_email", lambda payload: None)

    client.post("/api/auth/password/reset/request", json={"email": "owner@example.test"})

    with transaction() as db:
        job = db.scalar(select(MediaJob).where(MediaJob.type == "email"))
        assert job.status == "COMPLETED" and job.payload is None
