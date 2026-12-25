import hashlib
import io
import sys
from types import SimpleNamespace

import numpy as np
import pytest
from foundry import remove_background
from PIL import Image


def serve(monkeypatch, tmp_path, content: bytes, expected: bytes) -> None:
    monkeypatch.setenv("U2NET_HOME", str(tmp_path))
    monkeypatch.setattr(remove_background, "SMALL_MODEL_SHA256", hashlib.sha256(expected).hexdigest())
    monkeypatch.setattr(remove_background.urllib.request, "urlopen", lambda url, timeout: io.BytesIO(content))


def test_small_model_is_cached_after_a_verified_download(monkeypatch, tmp_path):
    serve(monkeypatch, tmp_path, b"model", b"model")
    path = remove_background.small_model_path()
    assert path.read_bytes() == b"model"
    assert list(tmp_path.iterdir()) == [path]


def test_small_model_with_a_wrong_checksum_is_discarded(monkeypatch, tmp_path):
    serve(monkeypatch, tmp_path, b"tampered", b"model")
    with pytest.raises(ValueError):
        remove_background.small_model_path()
    assert list(tmp_path.iterdir()) == []


def test_small_model_matte_becomes_the_alpha_of_the_upright_photo(monkeypatch, tmp_path):
    logits = np.full((1, 1, 512, 512), -20.0, np.float32)
    logits[..., :256] = 20.0
    session = SimpleNamespace(
        get_inputs=lambda: [SimpleNamespace(name="input_image")], run=lambda names, inputs: [logits]
    )
    runtime = SimpleNamespace(
        SessionOptions=SimpleNamespace, InferenceSession=lambda *args, **kwargs: session
    )
    monkeypatch.setitem(sys.modules, "onnxruntime", runtime)
    monkeypatch.setattr(remove_background, "small_model_path", lambda: tmp_path / "model.onnx")
    photo = io.BytesIO()
    exif = Image.Exif()
    exif[0x0112] = 6  # stored on its side: rotate a quarter turn to display
    Image.new("RGB", (40, 20), "red").save(photo, format="JPEG", exif=exif)

    result = Image.open(io.BytesIO(remove_background.remove_with_small_model(photo.getvalue())))

    assert result.size == (20, 40)
    assert result.getpixel((2, 20))[3] == 255
    assert result.getpixel((17, 20))[3] == 0
