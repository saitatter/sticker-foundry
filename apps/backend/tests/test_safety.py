import pytest
from foundry import health, safety
from foundry.config import get_settings


class Counters:
    """The two Redis replies the limiter needs, without a server."""

    def __init__(self):
        self.values = {}

    def eval(self, script, keys, key, window):
        self.values[key] = self.values.get(key, 0) + 1
        return self.values[key], window


@pytest.mark.parametrize(
    ("path", "allowed"),
    [
        ("/api/auth/password/reset/request", 5),
        ("/api/auth/login", 10),
        ("/api/imports/video", 20),
        ("/api/imports/wastickers", 20),
        ("/api/imports/cutout/jobs", 20),
        ("/api/packs/any/stickers/jobs", 20),
        ("/api/imports/inspect", 30),
    ],
)
def test_expensive_requests_have_their_own_limit(client, monkeypatch, path, allowed):
    counters = Counters()
    monkeypatch.setattr(health, "get_redis", lambda: counters)
    settings = get_settings()
    settings.testing, settings.throttle_limit = False, 30
    statuses = [client.post(path).status_code for _ in range(allowed + 1)]
    assert 429 not in statuses[:-1] and statuses[-1] == 429
    assert client.post(path).headers["retry-after"] == "60"


def test_only_archives_and_videos_may_exceed_the_image_size():
    assert safety.body_limit("POST", "/api/imports/video") > safety.body_limit("PUT", "/api/imports/video")
    assert safety.body_limit("POST", "/api/packs") == 11 * 1024 * 1024
