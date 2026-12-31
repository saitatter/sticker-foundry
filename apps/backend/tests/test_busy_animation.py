import io
import random

from foundry.images import process_image
from PIL import Image


def test_busy_animation_keeps_its_frames_by_losing_sharpness():
    noise = random.Random(1)
    frames = [Image.frombytes("RGB", (512, 512), noise.randbytes(512 * 512 * 3)) for _ in range(12)]
    source = io.BytesIO()
    frames[0].save(source, format="WEBP", save_all=True, append_images=frames[1:], duration=100, quality=90)

    result = process_image(source.getvalue(), animated=True)

    assert len(result.content) <= 500 * 1024
    assert result.softened and result.quality == 25
    with Image.open(io.BytesIO(result.content)) as checked:
        assert checked.n_frames == len(frames)
