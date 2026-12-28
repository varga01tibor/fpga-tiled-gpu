"""Draw the testbench's triangle in Python and compare it with the simulation, pixel by pixel.

Usage: python scripts/check_rasteriser.py build/rasteriser
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

WIDTH, HEIGHT = 320, 240
BACKGROUND = 0x000


def edge(a, b, x, y):
    """Zero or more when (x, y) is on the triangle's side of the line from a to b."""
    return (x - a[0]) * (b[1] - a[1]) - (y - a[1]) * (b[0] - a[0])


def draw(a, b, c, colour):
    """The slow, obvious way: the full formula for every pixel, with no steps to get wrong."""
    frame = np.full((HEIGHT, WIDTH), BACKGROUND)
    for y in range(min(a[1], b[1], c[1]), max(a[1], b[1], c[1]) + 1):
        for x in range(min(a[0], b[0], c[0]), max(a[0], b[0], c[0]) + 1):
            if edge(a, b, x, y) >= 0 and edge(b, c, x, y) >= 0 and edge(c, a, x, y) >= 0:
                frame[y, x] = colour
    return frame


def read_simulation(path):
    """Read the pixels saved by $writememh. Unknown values (x) become -1, so they never match."""
    words = [w for line in path.read_text().splitlines() for w in line.split("//")[0].split()]
    return np.array([-1 if "x" in w.lower() else int(w, 16) for w in words]).reshape(HEIGHT, WIDTH)


def save_diff(path, expected, simulated):
    """Grey = both agree it's lit, red = missing, blue = shouldn't be there, yellow = wrong colour."""
    lit, drawn = expected != BACKGROUND, simulated != BACKGROUND
    picture = np.zeros((HEIGHT, WIDTH, 3), dtype=np.uint8)
    picture[lit & drawn] = (110, 110, 110)
    picture[lit & ~drawn] = (255, 0, 0)
    picture[~lit & drawn] = (60, 120, 255)
    picture[lit & drawn & (expected != simulated)] = (255, 220, 0)
    Image.fromarray(picture).resize((WIDTH * 2, HEIGHT * 2), Image.Resampling.NEAREST).save(path)


def main():
    folder = Path(sys.argv[1])
    *numbers, colour = (folder / "triangle.txt").read_text().split()
    x0, y0, x1, y1, x2, y2 = map(int, numbers)

    expected = draw((x0, y0), (x1, y1), (x2, y2), int(colour, 16))
    simulated = read_simulation(folder / "frame_000.hex")
    wrong = expected != simulated

    if not wrong.any():
        print(f"PASS: all {wrong.size} pixels match the Python version")
        return

    y, x = np.argwhere(wrong)[0]
    save_diff(folder / "diff.png", expected, simulated)
    print(f"First wrong pixel: ({x}, {y}) should be {expected[y, x]:03x}, got {simulated[y, x]:03x}")
    print(f"Saved {folder / 'diff.png'} (red = missing, blue = shouldn't be there)")
    sys.exit(f"FAIL: {wrong.sum()} of {wrong.size} pixels are wrong")


if __name__ == "__main__":
    main()
