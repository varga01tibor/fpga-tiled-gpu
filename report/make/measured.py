"""Reads the table that measure.sh printed on the board, and prints it as the report's table. figures.py uses it for the dots."""
import re, sys
from pathlib import Path

NAMES = {"2": ("2 very big cubes", 24), "10": ("10 cubes", 120), "40": ("40 small cubes", 480), "70": ("70 small cubes", 840), "10 --big": ("10 big cubes", 120),
         "20 --big": ("20 big cubes", 240), "40 --big": ("40 big cubes", 480), "70 --big": ("70 big cubes", 840), "sphere": ("Sphere with a big cube", 92)}
VERSIONS = ["gpu", "tile_gpu", "tile_gpu2"]

def read(path):
    """{(scene, version): (fps, ms, clocks)}"""
    found = {}
    for l in Path(path).read_text(errors="ignore").splitlines():
        if m := re.match(r"\s*(2|10|40|70|10 --big|20 --big|40 --big|70 --big|sphere)\s+(gpu|tile_gpu|tile_gpu2)\s+([\d.]+)\s+([\d.]+)\s+(\d+)\s*$", l):
            found[(m[1], VERSIONS.index(m[2]))] = (float(m[3]), int(m[5]) / 52500, int(m[5]))   # from the clocks, so nothing is rounded twice
    return found

def dots(found):
    """for the chart: {(kind, version): [(cubes, ms), ...]}, without the scene with 2 cubes, which is another one"""
    out = {}
    for (scene, g), (fps, ms, clocks) in found.items():
        if scene in ("2", "sphere"): continue
        out.setdefault(("big" if "--big" in scene else "small", g), []).append((int(scene.split()[0]), ms))
    return out

if __name__ == "__main__":
    f = read(sys.argv[1]); print(len(f), "of", len(NAMES) * 3)
    print("| Measured on the board | Triangles | Basic | Tiles | Tiles + sorter |\n|---|---|---|---|---|")
    for s, (name, n) in NAMES.items():
        print(f"| {name} | {n} | " + " | ".join(f"{f[(s, g)][0]:.0f} FPS, {f[(s, g)][1]:.1f} ms" if (s, g) in f else "?" for g in range(3)) + " |")
