"""Find each person in a photo with an instance segmentation model.

Usage: ``python -m foundry.people INPUT OUTPUT``. It writes an ``.npz`` file with one box and one
mask per person (positive
inside, negative outside), ordered from left to right. Like background removal it runs as a separate process,
so that model memory is released after each photo.
"""

import os
import sys

import numpy as np
from PIL import Image, ImageOps

from .remove_background import cached_model

# RF-DETR Seg Nano (Apache-2.0) exported to ONNX. The revision and checksum pin the exact file.
MODEL = "rf-detr-seg-nano"
MODEL_URL = (
    "https://huggingface.co/Younicorn/rf-detr-seg-nano-ONNX/resolve/"
    "ca884e906b9efdcad02547547202cdad3dd50af7/onnx/model.onnx"
)
MODEL_SHA256 = "c97d7fa779f7d3d94b16cf693904e46db0ff826350d50c65f067d0d3fbad99a8"
MODEL_SIZE = 312
PERSON_CLASS = 1  # COCO category id
MIN_SCORE = 0.5
MAX_PEOPLE = 8


def select_people(logits: np.ndarray, masks: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """Turn the model output into boxes (fractions of the photo) and masks of the people found.

    The masks keep their soft values, so that enlarging them later gives smooth edges.
    """
    scores = 1 / (1 + np.exp(-logits[:, PERSON_CLASS]))
    found: list[np.ndarray] = []
    kept: list[int] = []
    for index in np.argsort(-scores):
        if scores[index] < MIN_SCORE or len(found) == MAX_PEOPLE:
            break
        mask = masks[index] > 0
        # The model can report the same person twice.
        if mask.any() and all((mask & other).sum() / (mask | other).sum() < 0.7 for other in found):
            found.append(mask)
            kept.append(index)
    height, width = masks.shape[1:]
    boxes = []
    for mask in found:
        rows, columns = np.nonzero(mask)
        boxes.append(
            (
                columns.min() / width,
                rows.min() / height,
                (columns.max() + 1) / width,
                (rows.max() + 1) / height,
            )
        )
    order = sorted(range(len(found)), key=lambda i: boxes[i][0] + boxes[i][2])
    return (
        np.array([boxes[i] for i in order], np.float32).reshape(-1, 4),
        masks[[kept[i] for i in order]].astype(np.float32).reshape(-1, height, width),
    )


def main(source: str, target: str) -> None:
    import onnxruntime

    options = onnxruntime.SessionOptions()
    if threads := os.environ.get("OMP_NUM_THREADS"):
        options.inter_op_num_threads = options.intra_op_num_threads = int(threads)
    model = cached_model(MODEL, MODEL_URL, MODEL_SHA256)
    session = onnxruntime.InferenceSession(str(model), options, providers=["CPUExecutionProvider"])
    with Image.open(source) as opened:
        image = ImageOps.exif_transpose(opened).convert("RGB")
    size = (MODEL_SIZE, MODEL_SIZE)
    pixels = np.asarray(image.resize(size, Image.Resampling.BILINEAR), np.float32)
    pixels = (pixels / 255 - (0.485, 0.456, 0.406)) / (0.229, 0.224, 0.225)
    logits, _, masks = session.run(
        ["logits", "pred_boxes", "pred_masks"],
        {"pixel_values": pixels.transpose(2, 0, 1)[None].astype(np.float32)},
    )
    boxes, masks = select_people(logits[0], masks[0])
    # Writing through a file object keeps numpy from appending ".npz" to the name.
    with open(target, "wb") as output:
        np.savez_compressed(output, boxes=boxes, masks=masks)


if __name__ == "__main__":
    main(*sys.argv[1:])
