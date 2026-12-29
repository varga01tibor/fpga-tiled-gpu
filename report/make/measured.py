"""Reads the tables that measure.sh printed on the board, and prints them as the report's table. figures.py uses them for the dots.
Usage: python measured.py measured.txt measured_dram.txt"""
import re, sys
from pathlib import Path

NAMES = {"2": "2 very big cubes", "10": "10 cubes", "40": "40 small cubes", "70": "70 small cubes", "10 --big": "10 big cubes",
         "20 --big": "20 big cubes", "40 --big": "40 big cubes", "70 --big": "70 big cubes", "sphere": "Sphere and big cube"}
VERSIONS = ["gpu", "tile_gpu", "tile_gpu2"]

def read(path):
    """{(scene, version): (fps, ms, clocks)}. In measured_dram.txt, the versions are called gpu_dram and so on, but they get the same numbers"""
    found = {}
    for l in Path(path).read_text(errors="ignore").splitlines():
        if m := re.match(r"\s*(2|10|40|70|10 --big|20 --big|40 --big|70 --big|sphere)\s+(gpu|tile_gpu|tile_gpu2)(?:_dram)?\s+([\d.]+)\s+([\d.]+)\s+(\d+)\s*$", l):
            found[(m[1], VERSIONS.index(m[2]))] = (float(m[3]), int(m[5]) / 52500, int(m[5]))   # from the clocks, so nothing is rounded twice
    return found

def dots(found):
    """for the chart: {(kind, version): [(cubes, ms), ...]}, without the scene with 2 cubes, which is another one"""
    out = {}
    for (scene, g), (fps, ms, clocks) in found.items():
        if scene in ("2", "sphere"): continue
        out.setdefault(("big" if "--big" in scene else "small", g), []).append((int(scene.split()[0]), ms))
    return out

def fastest(found, scene): return min(range(3), key=lambda g: found[scene, g][2])

if __name__ == "__main__":
    tables = [read(name) for name in sys.argv[1:]]
    memories = ["Block RAM", "DRAM"]
    print("| Measured ms (FPS), bold:\u00a0fastest | " + " | ".join(f"{m}: {v}" for m in memories[:len(tables)] for v in ("basic", "tiles", "sorter")) + " |")
    print("|---" * (1 + 3 * len(tables)) + "|")
    for s, name in NAMES.items():
        cells = []
        for f in tables:
            for g in range(3):
                cell = f"{f[s, g][1]:.1f} ({f[s, g][0]:.0f})"
                cells.append(f"**{cell}**" if g == fastest(f, s) else cell)      # bold: the fastest of the three
        print(f"| {name} | " + " | ".join(cells) + " |")
