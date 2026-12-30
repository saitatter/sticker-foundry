import io
import subprocess
from pathlib import Path

import numpy as np
import pytest
from fastapi import HTTPException
from foundry.config import get_settings
from foundry.images import background_cutout, keep_people
from foundry.people import select_people
from foundry.schemas import MediaOptions
from PIL import Image, ImageDraw

from .test_person_cutout import png


def two_people() -> bytes:
    """A cutout of two subjects, red on the left and blue on the right."""
    image = Image.new("RGBA", (400, 200))
    draw = ImageDraw.Draw(image)
    draw.rectangle((20, 40, 119, 179), fill=(200, 0, 0, 255))
    draw.rectangle((280, 40, 379, 179), fill=(0, 0, 200, 255))
    return png(image)


def two_masks() -> np.ndarray:
    # Coarser and a little smaller than the cutout, as the detector's masks are.
    masks = np.zeros((2, 50, 100), bool)
    masks[0, 12:43, 7:28] = True
    masks[1, 12:43, 72:93] = True
    return np.where(masks, 5.0, -5.0).astype(np.float32)


def test_keeping_one_person_erases_the_others_but_not_their_own_edge():
    kept = Image.open(io.BytesIO(keep_people(two_people(), two_masks(), [1]))).convert("RGBA")
    assert kept.getpixel((70, 100))[3] == 0
    assert kept.getpixel((281, 41))[3] == 255
    assert kept.getpixel((378, 178))[3] == 255


def test_keeping_everyone_changes_nothing():
    kept = Image.open(io.BytesIO(keep_people(two_people(), two_masks(), [0, 1])))
    assert kept.getchannel("A").getbbox() == (20, 40, 380, 180)


def test_a_person_who_is_not_in_the_photo_is_refused():
    with pytest.raises(HTTPException):
        keep_people(two_people(), two_masks(), [2])


def test_detected_people_are_ordered_left_to_right_without_duplicates():
    logits = np.full((4, 91), -10.0, np.float32)
    logits[:3, 1] = (3.0, 2.0, 1.0)
    masks = np.full((4, 10, 20), -1.0, np.float32)
    masks[0, 2:8, 12:18] = 1
    masks[1, 2:8, 2:8] = 1
    masks[2, 2:8, 12:18] = 1  # the first person again
    masks[3, 2:8, 8:12] = 1  # not a person
    boxes, found = select_people(logits, masks)
    assert len(found) == 2
    assert boxes[:, 0].tolist() == pytest.approx([0.1, 0.6])


def test_person_mode_keeps_only_the_chosen_people(client, monkeypatch):
    get_settings().person_cutout_command = "segment {input} {output}"
    get_settings().person_detect_command = "detect {input} {output}"

    def provider(args, **kwargs):
        if args[0] == "segment":
            Path(args[-1]).write_bytes(two_people())
        else:
            with open(args[-1], "wb") as output:
                np.savez(output, boxes=np.zeros((2, 4)), masks=two_masks())

    monkeypatch.setattr(subprocess, "run", provider)
    options = MediaOptions(backgroundRemovalMode="person", people="0", personBorderWidth=0)
    sticker = Image.open(io.BytesIO(background_cutout(two_people(), options))).convert("RGBA")
    assert sticker.width < 120
    assert sticker.getpixel((sticker.width // 2, sticker.height // 2))[:3] == (200, 0, 0)


def test_chosen_people_never_fall_back_to_cutting_out_everyone(client, monkeypatch):
    get_settings().person_cutout_command = "segment {input} {output}"

    def provider(args, **kwargs):
        raise subprocess.TimeoutExpired(args, kwargs["timeout"])

    monkeypatch.setattr(subprocess, "run", provider)
    with pytest.raises(HTTPException):
        background_cutout(two_people(), MediaOptions(backgroundRemovalMode="person", people="0"))
