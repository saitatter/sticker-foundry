from .conftest import register
from .test_packs import image_bytes, make_pack, upload


def join(client, headers, pack_id, role, email):
    _, member = register(client, email, role.title())
    invite = client.post(f"/api/packs/{pack_id}/invites", headers=headers, json={"role": role}).json()
    assert client.post(f"/api/packs/invites/{invite['code']}/accept", headers=member).status_code == 201
    return member


def test_activity_never_reveals_invite_codes_or_network_details(client, owner):
    _, headers = owner
    pack = make_pack(client, headers)
    viewer = join(client, headers, pack["id"], "VIEWER", "viewer@example.test")
    secret = client.post(f"/api/packs/{pack['id']}/invites", headers=headers, json={"role": "EDITOR"}).json()

    response = client.get(f"/api/packs/{pack['id']}/activity", headers=viewer)

    assert response.status_code == 200
    assert secret["code"] not in response.text
    assert not {"ipAddress", "userAgent", "requestId"} & set(response.json()[0])


def test_visitors_of_a_public_pack_only_get_released_stickers(client, owner):
    _, headers = owner
    pack = make_pack(client, headers, isPublic=True, requiresApproval=True)
    base = f"/api/packs/{pack['id']}"
    row = upload(client, headers, pack["id"])
    _, visitor = register(client, "visitor@example.test", "Visitor")

    detail = client.get(base, headers=visitor).json()
    assert detail["stickers"] == [] and detail["isMember"] is False
    assert client.get(f"{base}/stickers/{row['id']}/file", headers=visitor).status_code == 404
    assert client.get(f"{base}/activity", headers=visitor).status_code == 403
    assert client.get(f"{base}/stickers/{row['id']}/comments", headers=visitor).status_code == 403


def test_a_new_image_needs_a_new_approval(client, owner):
    _, headers = owner
    pack = make_pack(client, headers, requiresApproval=True)
    base = f"/api/packs/{pack['id']}"
    row = upload(client, headers, pack["id"])
    client.patch(f"{base}/stickers/{row['id']}", headers=headers, json={"reviewStatus": "APPROVED"})

    replaced = client.put(
        f"{base}/stickers/{row['id']}/file",
        headers=headers,
        files={"file": ("new.png", image_bytes(2), "image/png")},
        data={"backgroundRemovalMode": "none"},
    )

    assert replaced.json()["reviewStatus"] == "PENDING"
    assert "storageKey" not in replaced.json()


def test_a_pack_with_stickers_cannot_change_between_static_and_animated(client, owner):
    _, headers = owner
    pack = make_pack(client, headers)
    upload(client, headers, pack["id"])
    response = client.patch(f"/api/packs/{pack['id']}", headers=headers, json={"isAnimated": True})
    assert response.status_code == 400


def test_a_queued_replacement_keeps_the_sticker_and_changes_its_image(client, owner):
    _, headers = owner
    pack = make_pack(client, headers)
    row = upload(client, headers, pack["id"])

    job = client.put(
        f"/api/packs/{pack['id']}/stickers/{row['id']}/file/jobs",
        headers=headers,
        files={"file": ("new.png", image_bytes(2), "image/png")},
        data={"backgroundRemovalMode": "none"},
    )

    assert job.status_code == 202, job.text
    stickers = client.get(f"/api/packs/{pack['id']}", headers=headers).json()["stickers"]
    assert [item["id"] for item in stickers] == [row["id"]]
    assert stickers[0]["sha256"] != row["sha256"]


def test_discovery_searches_filters_sorts_and_pages(client, owner):
    _, headers = owner

    def pack(name, stickers=0, **options):
        body = {"name": name, "publisher": "QA", "isPublic": True, **options}
        pack_id = client.post("/api/packs", headers=headers, json=body).json()["id"]
        for index in range(stickers):
            client.post(
                f"/api/packs/{pack_id}/stickers",
                headers=headers,
                files={"file": ("a.png", image_bytes(index), "image/png")},
                data={"backgroundRemovalMode": "none"},
            )

    pack("Birds", 3)
    pack("ants", 1)
    pack("Cats 100%", 3, requiresApproval=True)
    pack("Dogs", isAnimated=True)
    pack("Hidden", isPublic=False)

    def names(**params):
        response = client.get("/api/public/packs", params=params)
        assert response.status_code == 200, response.text
        return [row["name"] for row in response.json()]

    assert names() == ["Dogs", "Cats 100%", "ants", "Birds"]
    assert names(sort="name") == ["ants", "Birds", "Cats 100%", "Dogs"]
    assert names(sort="name", limit=2, offset=1) == ["Birds", "Cats 100%"]
    assert names(sort="stickers")[:2] == ["Birds", "ants"]
    assert names(q="BIRD") == ["Birds"] and names(q="0%") == ["Cats 100%"] and names(q="hid") == []
    assert names(show="ready") == ["Birds"]
    assert names(show="needs-work", sort="name") == ["ants", "Cats 100%", "Dogs"]
    assert names(show="animated") == ["Dogs"]
    assert client.get("/api/public/packs", params={"limit": 101}).status_code == 400
