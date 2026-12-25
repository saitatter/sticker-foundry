"""Remove a photo's background with a rembg model.

Usage: ``python -m foundry.remove_background MODEL INPUT OUTPUT``. It runs as a separate process so
that model memory is released after each image and a stuck run can be timed out.
"""

import sys
from pathlib import Path


def main(model: str, source: str, target: str) -> None:
    from rembg import new_session, remove  # optional dependency: the "ai" extra

    Path(target).write_bytes(remove(Path(source).read_bytes(), session=new_session(model)))


if __name__ == "__main__":
    main(*sys.argv[1:])
