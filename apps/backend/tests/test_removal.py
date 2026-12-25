from foundry.config import get_settings
from foundry.db import transaction
from foundry.models import MediaJob, StickerComment, Team, User
from foundry.storage import get_storage
from sqlalchemy import func, select

from .conftest import register
from .test_packs import image_bytes


def create_team(client, headers, *members):
    team = client.post("/api/teams", headers=headers, json={"name": "Crew"}).json()
    for email in members:
        body = {"email": email, "role": "EDITOR"}
        assert client.post(f"/api/teams/{team['id']}/members", headers=headers, json=body).status_code == 201
    return team["id"]


def create_pack(client, headers, **options):
    body = {"name": "Pack", "publisher": "QA", **options}
    return client.post("/api/packs", headers=headers, json=body).json()["id"]


def test_members_leave_and_owners_delete_a_team_without_losing_packs(client, owner):
    _, headers = owner
    _, member = register(client, "member@example.test")
    team = create_team(client, headers, "member@example.test")
    pack = create_pack(client, member, teamId=team)
    assert client.post(f"/api/teams/{team}/leave", headers=headers).status_code == 400
    assert client.delete(f"/api/teams/{team}", headers=member).status_code == 403
    assert client.post(f"/api/teams/{team}/leave", headers=member).status_code == 200
    assert client.get("/api/teams", headers=member).json() == []
    assert client.post(f"/api/teams/{team}/leave", headers=member).status_code == 404

    assert client.get(f"/api/packs/{pack}", headers=headers).status_code == 200
    assert client.delete(f"/api/teams/{team}", headers=headers).status_code == 200
    assert client.get(f"/api/packs/{pack}", headers=headers).status_code == 403
    assert client.get(f"/api/packs/{pack}", headers=member).json()["teamId"] is None


def test_deleting_an_account_removes_everything_it_owns(client, owner):
    _, headers = owner
    result, leaving = register(client, "leaving@example.test")
    team = create_team(client, leaving, "owner@example.test")
    kept, removed = create_pack(client, headers, teamId=team), create_pack(client, leaving, isPublic=True)
    for pack, author in ((kept, headers), (removed, leaving)):
        job = client.post(
            f"/api/packs/{pack}/stickers/jobs",
            headers=author,
            files={"file": ("a.png", image_bytes(), "image/png")},
            data={"backgroundRemovalMode": "none"},
        ).json()
        assert job["status"] == "COMPLETED", job
    sticker = client.get(f"/api/packs/{kept}", headers=leaving).json()["stickers"][0]["id"]
    comment = f"/api/packs/{kept}/stickers/{sticker}/comments"
    assert client.post(comment, headers=leaving, json={"body": "Hi"}).status_code == 201
    leftover = "packs/jobs/leftover/input"
    get_storage().write(leftover, b"raw")
    with transaction() as db:
        db.add(
            MediaJob(
                user_id=result["user"]["id"], type="media", status="FAILED", payload={"inputKey": leftover}
            )
        )

    url = "/api/auth/account/delete"
    assert client.post(url, headers=leaving, json={"password": "wrong"}).status_code == 403
    assert client.post(url, headers=headers, json={"password": "password123"}).status_code == 400
    assert client.post(url, headers=leaving, json={"password": "password123"}).status_code == 200

    assert client.get("/api/auth/me", headers=leaving).status_code == 401
    assert client.get(f"/api/public/packs/{removed}").status_code == 404
    assert client.get(f"/api/packs/{kept}", headers=headers).json()["teamId"] is None
    root = get_settings().data_dir / "packs"
    assert (root / kept).exists() and not (root / removed).exists()
    assert not get_storage().exists(leftover)
    with transaction() as db:
        assert db.scalar(select(func.count()).select_from(User)) == 1
        assert db.scalar(select(func.count()).select_from(Team)) == 0
        assert db.scalar(select(func.count()).select_from(StickerComment)) == 0
        assert list(db.scalars(select(MediaJob.user_id))) == [owner[0]["user"]["id"]]
