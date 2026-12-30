"""Remove a photo's background with a segmentation model.

Usage: ``python -m foundry.remove_background MODEL INPUT OUTPUT``. It runs as a separate process so
that model memory is released after each image and a stuck run can be timed out. ``MODEL`` is
``birefnet-lite-512`` or the name of a rembg model. The packages it needs come with the optional
"ai" extra.
"""

import hashlib
import io
import os
import sys
import tempfile
import urllib.request
from pathlib import Path

import numpy as np
from PIL import Image, ImageOps

# BiRefNet lite exported at 512x512 (MIT). rembg only ships the 1024x1024 export, which needs about
# four times the memory. The revision and checksum pin the exact file.
SMALL_MODEL = "birefnet-lite-512"
SMALL_MODEL_URL = (
    "https://huggingface.co/studioludens/birefnet-lite-512/resolve/"
    "962e67969ec6acec9c19fab76acee4f5e22e990c/onnx/model.onnx"
)
SMALL_MODEL_SHA256 = "1cb0fb360dadd15af77c639085d77a9df67db0c64315560c3de005f676345ac2"
SMALL_MODEL_SIZE = 512


def cached_model(name: str, url: str, sha256: str) -> Path:
    """Return the cached model, downloading and verifying it on first use."""
    directory = Path(os.environ.get("U2NET_HOME", Path.home() / ".u2net"))
    target = directory / f"{name}.onnx"
    if target.exists():
        return target
    directory.mkdir(parents=True, exist_ok=True)
    digest = hashlib.sha256()
    partial = tempfile.NamedTemporaryFile(dir=directory, suffix=".part", delete=False)
    try:
        with partial, urllib.request.urlopen(url, timeout=60) as response:
            while chunk := response.read(1024 * 1024):
                digest.update(chunk)
                partial.write(chunk)
        if digest.hexdigest() != sha256:
            raise ValueError(f"{name} download does not match its checksum")
        os.replace(partial.name, target)
    finally:
        Path(partial.name).unlink(missing_ok=True)
    return target


def small_model_path() -> Path:
    return cached_model(SMALL_MODEL, SMALL_MODEL_URL, SMALL_MODEL_SHA256)


def remove_with_small_model(content: bytes) -> bytes:
    import onnxruntime

    options = onnxruntime.SessionOptions()
    if threads := os.environ.get("OMP_NUM_THREADS"):
        options.inter_op_num_threads = options.intra_op_num_threads = int(threads)
    session = onnxruntime.InferenceSession(
        str(small_model_path()), options, providers=["CPUExecutionProvider"]
    )
    with Image.open(io.BytesIO(content)) as opened:
        image = ImageOps.exif_transpose(opened).convert("RGBA")
    size = (SMALL_MODEL_SIZE, SMALL_MODEL_SIZE)
    pixels = np.asarray(image.convert("RGB").resize(size, Image.Resampling.BILINEAR), np.float32)
    pixels = (pixels / 255 - (0.485, 0.456, 0.406)) / (0.229, 0.224, 0.225)
    inputs = {session.get_inputs()[0].name: pixels.transpose(2, 0, 1)[None].astype(np.float32)}
    logits = session.run(None, inputs)[-1][0, 0]
    matte = 1 / (1 + np.exp(-logits))
    alpha = Image.fromarray(np.rint(matte * 255).astype(np.uint8))
    image.putalpha(alpha.resize(image.size, Image.Resampling.BILINEAR))
    output = io.BytesIO()
    image.save(output, format="PNG", compress_level=1)
    return output.getvalue()


def main(model: str, source: str, target: str) -> None:
    content = Path(source).read_bytes()
    if model == SMALL_MODEL:
        result = remove_with_small_model(content)
    else:
        from rembg import new_session, remove

        result = remove(content, session=new_session(model))
    Path(target).write_bytes(result)


if __name__ == "__main__":
    main(*sys.argv[1:])
