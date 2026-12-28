"""Check the GPU with its depth buffer and its pictures in the DRAM. It must draw exactly the same pictures as gpu.sv.

Usage: python scripts/check_gpu_dram.py build/gpu_dram
"""
from check_gpu import main

if __name__ == "__main__":
    main()
