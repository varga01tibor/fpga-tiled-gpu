"""Compare what the monitor showed with the Python version of the same pictures, pixel by pixel.

tb_board.sv saved every screen that the monitor saw from top to bottom, and how many pictures the GPU
had finished by then. The screen must show the last one of those, and nothing of any other picture.
Usage: python scripts/check_board.py build/board
"""
import sys
from pathlib import Path

import numpy as np

from check_gpu import draw
from check_rasteriser import HEIGHT, WIDTH
from make_cube import FPS, SECONDS, scene_at, triangles_of
from to_image import read_frame


def expected_screen(picture):
    """One picture of the spinning cubes. The monitor shows every pixel of the GPU as 2x2."""
    triangles = [t for cube in scene_at(picture / (FPS * SECONDS)) for t in triangles_of(*cube)]
    return draw(triangles).repeat(2, axis=0).repeat(2, axis=1)


def read_screen(path):
    """Read a saved screen, with three hex digits for every pixel. Unknown pixels become -1."""
    words = path.read_text().lower().split()
    return np.array([-1 if "x" in w else int(w, 16) for w in words]).reshape(2 * HEIGHT, 2 * WIDTH)


def save_png(hex_file, png_file):
    read_frame(hex_file, 2 * WIDTH, 2 * HEIGHT).save(png_file)
    print(f"Saved {png_file}")


def main():
    folder = Path(sys.argv[1])
    screens = [line.split() for line in (folder / "screens.txt").read_text().splitlines()]
    writes = (folder / "writes.txt").read_text().splitlines()
    pictures = [expected_screen(n) for n in range(sum(w.startswith("8000") for w in writes))]
    save_png(folder / screens[-1][0], folder / "last_screen.png")

    shown = []
    for name, finished in screens:
        if finished == "0":
            continue   # the GPU hadn't finished any picture yet, so there can be anything on the screen
        picture = int(finished) - 1
        expected, screen = pictures[picture], read_screen(folder / name)
        wrong = screen != expected
        if wrong.any():
            save_png(folder / name, folder / "wrong_screen.png")
            for other in range(len(pictures)):
                if (screen == pictures[other]).all():
                    sys.exit(f"FAIL: {name} shows picture {other}, but it should be picture {picture}")
            y, x = np.argwhere(wrong)[0]
            got = "unknown" if screen[y, x] < 0 else f"{screen[y, x]:03x}"
            sys.exit(f"FAIL: {name} should be picture {picture}, but {wrong.sum()} pixels are wrong. "
                     f"The first is ({x}, {y}): it should be {expected[y, x]:03x}, but it's {got}")
        shown.append(picture)

    if not shown or set(shown) != set(range(len(pictures))):
        sys.exit(f"FAIL: the CPU sent {len(pictures)} pictures, but the monitor only showed these: {shown}")
    print(f"PASS: the monitor showed pictures {', '.join(map(str, shown))} in that order, and all "
          f"{2 * WIDTH} x {2 * HEIGHT} pixels match the Python version every time "
          f"(skipped {len(screens) - len(shown)} screen from before the first picture)")


if __name__ == "__main__":
    main()
