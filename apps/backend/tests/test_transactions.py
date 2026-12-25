import pytest
from fastapi.testclient import TestClient
from foundry import media
from foundry.main import create_app
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from .conftest import register
from .test_packs import image_bytes


def test_database_commit_finishes_before_success_response(client, monkeypatch):
    events = []
    commit = Session.commit

    def observed_commit(session):
        commit(session)
        events.append("commit")

    monkeypatch.setattr(Session, "commit", observed_commit)
    app = create_app()

    async def observed_app(scope, receive, send):
        async def observed_send(message):
            if message["type"] == "http.response.start":
                events.append("response")
            await send(message)

        await app(scope, receive, observed_send)

    with TestClient(observed_app) as browser:
        register(browser)
    assert events.index("commit") < events.index("response")


def test_commit_failure_cannot_return_a_success_response(client, monkeypatch):
    def failed_commit(_session):
        raise IntegrityError("INSERT", {}, RuntimeError("Constraint failed"))

    monkeypatch.setattr(Session, "commit", failed_commit)
    response = client.post(
        "/api/auth/register",
        json={"email": "failure@example.test", "displayName": "Failure", "password": "password123"},
    )
    assert response.status_code == 409


@pytest.mark.parametrize("change", ["rename", "remove member", "delete"])
def test_a_pack_stays_editable_while_an_upload_is_processed(client, owner, monkeypatch, change):
    _, headers = owner
    _, editor = register(client, "editor@example.test")
    pack = client.post("/api/packs", headers=headers, json={"name": "Busy", "publisher": "QA"}).json()
    url = f"/api/packs/{pack['id']}"
    invite = client.post(f"{url}/invites", headers=headers, json={"role": "EDITOR"}).json()
    client.post(f"/api/packs/invites/{invite['code']}/accept", headers=editor)
    member = client.get(f"{url}/members", headers=headers).json()[0]
    process = media.process_image

    def meanwhile(content, **options):
        if not options.get("tray"):
            if change == "rename":
                response = client.patch(url, headers=headers, json={"name": "Renamed"})
            elif change == "delete":
                response = client.delete(url, headers=headers)
            else:
                response = client.delete(f"{url}/members/{member['id']}", headers=headers)
            assert response.status_code == 200, response.text
        return process(content, **options)

    monkeypatch.setattr(media, "process_image", meanwhile)
    response = client.post(
        f"{url}/stickers",
        headers=editor,
        files={"file": ("a.png", image_bytes(), "image/png")},
        data={"backgroundRemovalMode": "none"},
    )
    assert response.status_code == {"rename": 201, "remove member": 403, "delete": 404}[change], response.text
    if change == "rename":
        current = client.get(url, headers=headers).json()
        assert current["name"] == "Renamed" and current["stickerCount"] == 1
