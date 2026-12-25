"""Finish a cut-out photo like a messaging-app sticker."""

import io

import numpy as np
from PIL import Image
from scipy import ndimage

BORDER = 0.022  # white outline width, as a fraction of the subject's longest side
MIN_SUBJECT = 0.05  # a smaller cutout, as a fraction of the photo, is not trusted


def finish_sticker(content: bytes) -> bytes | None:
    """Smooth the edge, crop to the subject and add a white border.

    Returns ``None`` when the background remover left next to nothing.
    """
    with Image.open(io.BytesIO(content)) as opened:
        pixels = np.array(opened.convert("RGBA"))
    alpha = pixels[:, :, 3].astype(np.float32) / 255
    if alpha.mean() < MIN_SUBJECT:
        return None
    soft = ndimage.gaussian_filter(alpha, max(1.0, max(alpha.shape) / 600))
    pixels[:, :, 3] = np.rint(np.clip((soft - 0.5) * 2 + 0.5, 0, 1) * 255).astype(np.uint8)
    rows, columns = np.nonzero(pixels[:, :, 3] > 8)
    if not rows.size:
        return None
    subject = Image.fromarray(pixels[rows.min() : rows.max() + 1, columns.min() : columns.max() + 1])
    border = max(2, round(max(subject.size) * BORDER))
    canvas = Image.new("RGBA", (subject.width + 4 * border, subject.height + 4 * border))
    canvas.paste(subject, (2 * border, 2 * border))
    distance = ndimage.distance_transform_edt(np.asarray(canvas.getchannel("A")) < 128)
    ring = np.rint(np.clip(border + 0.5 - distance, 0, 1) * 255).astype(np.uint8)
    sticker = Image.new("RGBA", canvas.size, (255, 255, 255, 0))
    sticker.putalpha(Image.fromarray(ring))
    sticker.alpha_composite(canvas)
    output = io.BytesIO()
    sticker.save(output, format="PNG", compress_level=1)
    return output.getvalue()
