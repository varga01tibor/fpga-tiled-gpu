"""Check every pixel of the pictures that the pretend monitor saw, and save one of each mode as a PNG.

tb_test_1080p.sv saved some pictures, and it wrote their modes and numbers to pictures.txt. This draws
the same pictures again in Python, from the description at the top of test_picture.sv.
Usage: python check_test_1080p.py build
"""
import re
import sys
from pathlib import Path

import numpy as np
from PIL import Image

NAMES = ["1080P 30HZ", "1080P 25HZ", "1080P 24HZ", "720P 60HZ"]     # what the picture says in each mode
WHITE, GREY, BLACK = (255, 255, 255), (48, 48, 48), (0, 0, 0)
BARS = {"W": WHITE, "Y": (255, 255, 0), "C": (0, 255, 255), "G": (0, 255, 0),
        "M": (255, 0, 255), "R": (255, 0, 0), "B": (0, 0, 255), "K": BLACK}

# The shapes of the letters come straight from font.sv. Whether they look right is something to see
# in the PNG files, because a program can't tell.
FONT = {letter: np.array(list(bits.replace("_", ""))).reshape(8, 8) == "1"
        for letter, bits in re.findall(r'"(.)": shape = 64\'b([01_]+);', Path(__file__).with_name("font.sv").read_text())}


def expected_picture(mode, number):
    width, height = (1280, 720) if mode == 3 else (1920, 1080)
    picture = np.full((height, width, 3), GREY, np.uint8)
    picture[[0, -1], :] = WHITE       # the line around everything
    picture[:, [0, -1]] = WHITE

    # The block in the middle. It's a part of the picture, not a copy, so this draws into the picture.
    block = picture[(height - 576) // 2:, (width - 1024) // 2:][:576, :1024]
    strips = block.reshape(9, 64, 1024, 3) if block.flags.c_contiguous else [block[64 * n:64 * (n + 1)] for n in range(9)]

    for strip, text in (0, "   " + NAMES[mode]), (4, " ".join(BARS)):
        for place, letter in enumerate(text):
            if letter != " ":
                shape = FONT[letter].repeat(8, axis=0).repeat(8, axis=1)
                strips[strip][:, 64 * place:64 * (place + 1)][shape] = WHITE
    for n, colour in enumerate(BARS.values()):
        block[128:256, 128 * n:128 * (n + 1)] = colour
    strips[6][:] = BLACK
    strips[6][:, (8 * number + np.arange(64)) % 1024] = WHITE
    rows, columns = np.indices((64, 1024))
    strips[8][:] = np.where((rows + columns) % 2 == 1, 255, 0)[..., None]
    return picture


def check_line_and_chessboard(picture, name):
    """The two things that need exact pixels, checked a second time without expected_picture()."""
    height, width, _ = picture.shape
    white = (picture == 255).all(axis=2)
    corners = white[0, 0] and white[0, -1] and white[-1, 0] and white[-1, -1]
    line = white[0].all() and white[-1].all() and white[:, 0].all() and white[:, -1].all()
    inside = white[1, 1:-1].any() or white[-2, 1:-1].any() or white[1:-1, 1].any() or white[1:-1, -2].any()
    if not corners or not line or inside:
        sys.exit(f"FAIL: {name} doesn't have a white line that's exactly one pixel wide at the edge")

    top, left = (height - 576) // 2 + 8 * 64, (width - 1024) // 2
    chess = picture[top:top + 64, left:left + 1024].astype(int)
    only_black_and_white = ((chess == 0).all(axis=2) | (chess == 255).all(axis=2)).all()
    neighbours_differ = (np.abs(np.diff(chess, axis=0)) == 255).all() and (np.abs(np.diff(chess, axis=1)) == 255).all()
    if not only_black_and_white or not neighbours_differ:
        sys.exit(f"FAIL: {name} doesn't have a chessboard of single pixels")


def main():
    folder = Path(sys.argv[1])
    pictures = (folder / "pictures.txt").read_text().splitlines()
    if {line.split()[1] for line in pictures} != {"0", "1", "2", "3"}:
        sys.exit("FAIL: there must be pictures of all four modes, but the simulation didn't save them")
    for line in pictures:
        name, mode, number = line.split()[0], int(line.split()[1]), int(line.split()[2])
        picture = np.array(Image.open(folder / name))
        # The monitor misses the first picture after the reset, so its picture 0 has the number 1.
        expected = expected_picture(mode, number + 1)
        if picture.shape != expected.shape:
            sys.exit(f"FAIL: {name} has the wrong size: {picture.shape} instead of {expected.shape}")

        png = folder / (NAMES[mode].lower().replace(" ", "_") + ".png")
        Image.fromarray(picture).save(png)
        wrong = (picture != expected).any(axis=2)
        if wrong.any():
            y, x = np.argwhere(wrong)[0]
            sys.exit(f"FAIL: {name} (see {png}) has {wrong.sum()} wrong pixels. The first is ({x}, {y}): "
                     f"it should be {expected[y, x].tolist()}, but it's {picture[y, x].tolist()}")
        check_line_and_chessboard(picture, name)
        print(f"{name}: all {picture.shape[1]} x {picture.shape[0]} pixels are right, {NAMES[mode]}, saved as {png}")
    print("PASS: every saved picture is right, and the square moves 8 pixels from each one to the next")


if __name__ == "__main__":
    main()
