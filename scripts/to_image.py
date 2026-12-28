"""Turn the pixel files a testbench saves into a PNG, or a GIF if there are several frames.

Usage: python scripts/to_image.py build/example_bars
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image

UNKNOWN = (255, 0, 255)  # pixels the simulation never set show up bright pink


def read_frame(path, width, height):
    """Read one $writememh file: one pixel per word, e.g. F80 is red F, green 8, blue 0."""
    words = []
    for line in path.read_text().splitlines():
        words += [w for w in line.split("//")[0].split() if not w.startswith("@")]
    if len(words) != width * height:
        raise SystemExit(f"{path}: expected {width * height} pixels, found {len(words)}")

    pixels, unknown = [], 0
    for word in words:
        try:
            value = int(word, 16)
            pixels.append(((value >> 8 & 15) * 17, (value >> 4 & 15) * 17, (value & 15) * 17))
        except ValueError:  # contains x or z
            pixels.append(UNKNOWN)
            unknown += 1
    if unknown:
        print(f"{path.name}: {unknown} pixels were never set (shown in pink)")
    return Image.fromarray(np.array(pixels, dtype=np.uint8).reshape(height, width, 3))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("folder", type=Path)
    parser.add_argument("--width", type=int, default=320)
    parser.add_argument("--height", type=int, default=240)
    parser.add_argument("--scale", type=int, default=2, help="how much to enlarge the image")
    parser.add_argument("--fps", type=int, default=30, help="speed of the GIF")
    args = parser.parse_args()

    files = sorted(args.folder.glob("frame_*.hex"))
    if not files:
        raise SystemExit(f"No frame_*.hex files in {args.folder}")

    size = (args.width * args.scale, args.height * args.scale)
    frames = [read_frame(f, args.width, args.height).resize(size, Image.Resampling.NEAREST) for f in files]

    if len(frames) == 1:
        out = args.folder / "frame.png"
        frames[0].save(out)
    else:
        out = args.folder / "frames.gif"
        frames[0].save(out, save_all=True, append_images=frames[1:], duration=1000 // args.fps, loop=0)
    print(f"Saved {out}")


if __name__ == "__main__":
    main()
