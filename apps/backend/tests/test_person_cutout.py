import io
import subprocess
from pathlib import Path

from foundry.config import get_settings
from foundry.images import background_cutout
from foundry.schemas import MediaOptions
from foundry.sticker import finish_sticker
from PIL import Image, ImageDraw

from .test_packs import image_bytes


def png(image: Image.Image) -> bytes:
    output = io.BytesIO()
    image.save(output, format="PNG")
    return output.getvalue()


def cutout() -> bytes:
    """What a background remover returns: an opaque subject on a transparent canvas."""
    image = Image.new("RGBA", (200, 320))
    ImageDraw.Draw(image).rectangle((50, 60, 149, 259), fill=(30, 70, 150, 255))
    return png(image)


def check_sticker(content: bytes) -> None:
    """Only the subject remains, cropped tight, with a white border on a transparent background."""
    sticker = Image.open(io.BytesIO(content)).convert("RGBA")
    width, height = sticker.size
    assert 100 < width < 130 and 200 < height < 230
    assert sticker.getpixel((0, 0))[3] == 0
    assert sticker.getpixel((width // 2, height // 2)) == (30, 70, 150, 255)
    edge = next(x for x in range(width) if sticker.getpixel((x, height // 2))[3] == 255)
    assert min(sticker.getpixel((edge + 1, height // 2))[:3]) > 240


def test_finish_adds_a_white_border_around_the_cropped_subject():
    check_sticker(finish_sticker(cutout(), 10))


def test_finish_border_width_is_measured_in_sticker_pixels():
    photo = Image.new("RGBA", (1000, 1500))
    ImageDraw.Draw(photo).rectangle((100, 100, 899, 1399), fill=(30, 70, 150, 255))
    for width in (6, 24):
        sticker = Image.open(io.BytesIO(finish_sticker(png(photo), width))).convert("RGBA")
        middle = sticker.height // 2
        outline = sum(
            1
            for x in range(sticker.width // 2)
            if sticker.getpixel((x, middle))[3] > 127 and min(sticker.getpixel((x, middle))[:3]) > 240
        )
        assert abs(outline * 512 / max(sticker.size) - width) <= 3


def test_finish_without_a_border_keeps_only_the_subject():
    sticker = Image.open(io.BytesIO(finish_sticker(cutout(), 0))).convert("RGBA")
    assert 98 <= sticker.width <= 104 and 198 <= sticker.height <= 204
    assert sticker.getpixel((sticker.width // 2, sticker.height // 2)) == (30, 70, 150, 255)
    assert sticker.getpixel((2, sticker.height // 2))[:3] == (30, 70, 150)


def test_finish_rejects_an_almost_empty_cutout():
    assert finish_sticker(png(Image.new("RGBA", (200, 200))), 10) is None


def test_person_mode_runs_its_own_command_and_finishes_the_sticker(client, monkeypatch):
    get_settings().person_cutout_command = "segment {input} {output}"
    calls = []

    def provider(args, **kwargs):
        calls.append(args[0])
        Path(args[-1]).write_bytes(cutout())

    monkeypatch.setattr(subprocess, "run", provider)
    options = MediaOptions(backgroundRemovalMode="person", personBorderWidth=10)
    check_sticker(background_cutout(image_bytes(), options))
    assert calls == ["segment"]


def test_person_mode_shrinks_a_large_photo_before_the_model(client, monkeypatch):
    get_settings().person_cutout_command = "segment {input} {output}"
    sizes = []

    def provider(args, **kwargs):
        sizes.append(Image.open(args[1]).size)
        Path(args[-1]).write_bytes(cutout())

    monkeypatch.setattr(subprocess, "run", provider)
    photo = png(Image.new("RGB", (3000, 2000), "gray"))
    background_cutout(photo, MediaOptions(backgroundRemovalMode="person"))
    assert sizes == [(1536, 1024)]


def test_person_mode_falls_back_when_the_model_fails(client, monkeypatch):
    get_settings().person_cutout_command = "segment {input} {output}"

    def provider(args, **kwargs):
        raise subprocess.TimeoutExpired(args, kwargs["timeout"])

    monkeypatch.setattr(subprocess, "run", provider)
    output = background_cutout(
        image_bytes(), MediaOptions(backgroundRemovalMode="person", backgroundRemovalFeather=0)
    )
    alpha = Image.open(io.BytesIO(output)).convert("RGBA").getchannel("A")
    assert alpha.getpixel((0, 0)) == 0
    assert alpha.getpixel((15, 15)) == 255
