"""Compare every frame of the spinning cubes with the Python version.

Usage: python scripts/check_cube.py build/cube
"""
import sys
from pathlib import Path

from check_gpu import compare_frames, read_triangles

folder = Path(sys.argv[1])
drawn, asked = len(list(folder.glob("frame_*.hex"))), len(read_triangles(folder / "triangles.txt"))
if drawn != asked:
    sys.exit(f"FAIL: {asked} frames were asked for, but only {drawn} were drawn")
compare_frames(folder)
