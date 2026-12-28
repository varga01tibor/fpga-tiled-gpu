"""Check the comparison: every picture, and the number of trips each GPU made to the big memory.

The testbench has already checked that both GPUs drew the same pictures. This works out the picture
and the trips again in Python, from nothing but the triangles.
Usage: python scripts/check_compare.py build/compare
"""
import sys
from collections import Counter
from pathlib import Path

import numpy as np

from check_gpu import draw, read_pixels, read_triangles
from check_rasteriser import HEIGHT, WIDTH

PIXELS = WIDTH * HEIGHT
TILES = PIXELS // 256


def expected_trips(triangles, count):
    """What each GPU should need for one frame: (colours, depths, triangles)."""
    reads = len(triangles) + 1   # Fetch only sees the end of the list one triangle after the last
    basic = (PIXELS + count["drawn"],                       # Clear, then every pixel it draws
              PIXELS + count["compared"] + count["drawn"],   # the same, plus a read to compare
              reads)
    tiles = PIXELS, 0, TILES * reads   # every pixel once, no depths, and the whole list for every tile
    return basic, tiles


def main():
    folder = Path(sys.argv[1])
    frames = read_triangles(folder / "triangles.txt")
    counts = np.loadtxt(folder / "trips.txt", dtype=int).reshape(-1, 2, 6)   # frame, GPU, clocks, trips
    if len(counts) != len(frames):
        sys.exit(f"FAIL: {len(frames)} frames were asked for, but only {len(counts)} were drawn")

    for frame, triangles in frames.items():
        count = Counter()
        picture = draw(triangles, count)
        if (picture != read_pixels(folder / f"frame_{frame:04d}.hex")).any():
            sys.exit(f"FAIL: frame {frame} doesn't match the Python version")
        for gpu, expected in enumerate(expected_trips(triangles, count)):
            if tuple(counts[frame, gpu, 3:]) != expected:
                sys.exit(f"FAIL: GPU {gpu} made {counts[frame, gpu, 3:]} trips in frame {frame}, not {expected}")
    print(f"PASS: all {len(frames)} frames and all the trip counts match the Python version")

    print("An average frame    clocks    trips   colours   depths  triangles")
    for name, (clocks, *trips) in zip(("Basic", "Tiles"), counts[:, :, 2:].mean(axis=0)):
        print(f"{name:16}{clocks:10,.0f}{sum(trips):9,.0f}" + "".join(f"{t:{w},.0f}" for t, w in zip(trips, (10, 9, 11))))


if __name__ == "__main__":
    main()
