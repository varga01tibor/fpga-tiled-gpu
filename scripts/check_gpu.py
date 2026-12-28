"""Draw the testbench's frames in Python with a depth buffer, and compare them with the simulation.

Usage: python scripts/check_gpu.py build/gpu
"""
import sys
from collections import defaultdict
from pathlib import Path

import numpy as np
from PIL import Image

from check_rasteriser import BACKGROUND, HEIGHT, WIDTH, edge, save_diff
from to_image import read_frame

FARTHEST = 0xFFFF  # what Clear puts in the depth buffer
ONE = 4096         # depths have 12 bits of fraction, so 1.0 is stored as 4096


def depth_steps(a, b, c):
    """How much the depth changes per pixel right and per pixel down. This is the CPU's job."""
    (x0, y0, z0), (x1, y1, z1), (x2, y2, z2) = a, b, c
    area = edge(a, b, x2, y2)
    if area == 0:
        return 0, 0
    right = (y2 - y1) * z0 + (y0 - y2) * z1 + (y1 - y0) * z2
    down = (x1 - x2) * z0 + (x2 - x0) * z1 + (x0 - x1) * z2
    # int() rounds towards zero, like division in SystemVerilog. Python's // would round down.
    return int(ONE * right / area), int(ONE * down / area)


def on_screen(values, size):
    """From the smallest to the largest value, but only the part from 0 to size-1."""
    return slice(*np.clip((min(values), max(values) + 1), 0, size))


def draw(triangles, count=None):
    """The obvious way: the full formulas for every pixel in each triangle's box, no stepping.

    With a Counter, it also counts the pixels that were compared and the ones that were drawn.
    """
    picture = np.full((HEIGHT, WIDTH), BACKGROUND)
    depths = np.full((HEIGHT, WIDTH), FARTHEST)

    for a, b, c, colour in triangles:
        xs, ys = (a[0], b[0], c[0]), (a[1], b[1], c[1])
        box = on_screen(ys, HEIGHT), on_screen(xs, WIDTH)
        y, x = np.mgrid[box]  # the coordinates of every pixel in the box

        inside = (edge(a, b, x, y) >= 0) & (edge(b, c, x, y) >= 0) & (edge(c, a, x, y) >= 0)
        z_right, z_down = depth_steps(a, b, c)
        z = (a[2] * ONE + (x - a[0]) * z_right + (y - a[1]) * z_down) // ONE

        nearer = inside & (z < depths[box])
        picture[box][nearer] = colour
        depths[box][nearer] = z[nearer]
        if count is not None:
            count.update(compared=int(inside.sum()), drawn=int(nearer.sum()))
    return picture


def read_triangles(path):
    """The triangles of every frame. A line is: frame, x y depth for each corner, then the colour."""
    frames = defaultdict(list)
    for line in path.read_text().splitlines():
        frame, *corners, colour = line.split()
        x0, y0, z0, x1, y1, z1, x2, y2, z2 = map(int, corners)
        frames[int(frame)].append(((x0, y0, z0), (x1, y1, z1), (x2, y2, z2), int(colour, 16)))
    return frames


def read_pixels(path):
    """Read a saved frame, with one pixel of three hex digits per line. Unknown pixels become -1."""
    text = np.frombuffer(path.read_bytes(), np.uint8).reshape(HEIGHT, WIDTH, 4)  # the 4th is the newline
    digits = np.select([(text >= 48) & (text <= 57), (text >= 97) & (text <= 102)],  # 0 to 9, a to f
                       [text.astype(int) - 48, text.astype(int) - 87], -1)[:, :, :3]
    return np.where((digits < 0).any(axis=2), -1, digits @ (256, 16, 1))


def save_all_frames(path, files, columns=3, gap=8):
    """Every frame in one picture, from left to right and top to bottom."""
    rows = (len(files) + columns - 1) // columns
    sheet = Image.new("RGB", (columns * (WIDTH + gap) - gap, rows * (HEIGHT + gap) - gap), "white")
    for i, file in enumerate(files):
        sheet.paste(read_frame(file, WIDTH, HEIGHT), (i % columns * (WIDTH + gap), i // columns * (HEIGHT + gap)))
    sheet.save(path)


def compare_frames(folder):
    """Compare every saved frame with the Python version, and stop with an error if any is wrong."""
    files = sorted(folder.glob("frame_*.hex"))
    triangles = read_triangles(folder / "triangles.txt")
    failed = 0
    for frame, file in enumerate(files):
        expected = draw(triangles[frame])
        simulated = read_pixels(file)
        wrong = expected != simulated
        if wrong.any():
            failed += 1
            y, x = np.argwhere(wrong)[0]
            save_diff(folder / f"diff_{frame:03d}.png", expected, simulated)
            got = "unknown" if simulated[y, x] < 0 else f"{simulated[y, x]:03x}"
            print(f"Frame {frame}: {wrong.sum()} pixels wrong, first ({x}, {y}) should be "
                  f"{expected[y, x]:03x}, got {got}. See diff_{frame:03d}.png")

    if failed or not files:
        sys.exit(f"FAIL: {failed} of {len(files)} frames are wrong")
    print(f"PASS: all {len(files)} frames match the Python version, pixel for pixel")


def main():
    folder = Path(sys.argv[1])
    save_all_frames(folder / "all_frames.png", sorted(folder.glob("frame_*.hex")))
    print(f"Saved {folder / 'all_frames.png'}")
    compare_frames(folder)


if __name__ == "__main__":
    main()
