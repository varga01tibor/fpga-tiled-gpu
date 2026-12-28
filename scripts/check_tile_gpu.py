"""Check the tile GPU. It must draw exactly the same pictures as the basic version, so the checks are the same.

Usage: python scripts/check_tile_gpu.py build/tile_gpu
"""
from check_gpu import main

if __name__ == "__main__":
    main()
