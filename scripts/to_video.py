"""Join a testbench's frames into two videos of the same spin: one at 60 fps and one at 30 fps.

The frames were made for 60 fps, so the 30 fps video uses every second one.
macOS does the video encoding, through scripts/write_mp4.swift.
Usage: python scripts/to_video.py build/cube
"""
import subprocess
import sys
from pathlib import Path

import numpy as np

from check_gpu import read_pixels
from check_rasteriser import HEIGHT, WIDTH

SCALE = 3  # every pixel becomes a 3 x 3 block, so the video is 960 x 720
WRITER = Path(__file__).with_name("write_mp4.swift")


def to_bytes(pixels):
    """One frame as the writer wants it: blue, green, red and an unused byte for every pixel."""
    red, green, blue = pixels >> 8 & 15, pixels >> 4 & 15, pixels & 15
    image = np.stack([blue, green, red, np.full_like(red, 15)], axis=2) * 17  # 0 to 15 becomes 0 to 255
    return image.astype(np.uint8).repeat(SCALE, axis=0).repeat(SCALE, axis=1).tobytes()


def write_video(path, frames, width, height, fps):
    """Make an MP4 from frames that are already in the writer's format, like to_bytes makes them."""
    command = ["swift", "-suppress-warnings", WRITER, path, str(width), str(height), str(fps)]
    count = 0
    with subprocess.Popen(command, stdin=subprocess.PIPE) as writer:
        for frame in frames:
            writer.stdin.write(frame)
            count += 1
    if writer.returncode:
        sys.exit(f"Couldn't make {path}")
    print(f"Saved {path}: {count} frames, {count / fps:g} seconds")


def main():
    folder = Path(sys.argv[1])
    files = sorted(folder.glob("frame_*.hex"))
    for fps, used in (60, files), (30, files[::2]):
        frames = (to_bytes(read_pixels(file)) for file in used)
        write_video(folder / f"{folder.name}_{fps}fps.mp4", frames, WIDTH * SCALE, HEIGHT * SCALE, fps)


if __name__ == "__main__":
    main()
