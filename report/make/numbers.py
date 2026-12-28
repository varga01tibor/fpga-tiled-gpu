"""Prints the simulated numbers that the report mentions, from the stored results. README.md says what the columns are.
Usage: python numbers.py"""
from collections import defaultdict
from pathlib import Path

import measured

HERE = Path(__file__).parent
BASIC, TILES, SORTER = 0, 1, 2
CLOCKS, COLOURS, DEPTHS, TRIANGLES, CLEAR, FETCH_SETUP, TEST_DEPTH, FLUSH, SORTING = range(9)

def read(name):
    """the average of every column over the 12 pictures of a scene: {(scene, version): [clocks, colours, ...]}"""
    rows = defaultdict(list)
    for line in (HERE / name).read_text().splitlines():
        w = line.split(); rows[w[1], int(w[4])].append([int(v) for v in w[5:]])
    return {key: [sum(c) / len(c) for c in zip(*r)] for key, r in rows.items()}

results, crossover, checked = read("results.txt"), read("crossover.txt"), read("with_check.txt")
ms = lambda clocks: clocks / 52500           # the GPU's clock is 52.5 MHz

def trips(r, version):
    """how often the GPU reads or writes the big memories for one picture: colours, depths, triangles, list entries"""
    # Every entry of a tile's list is written once and read once. FETCH and SETUP need 2 clocks for each of
    # them, and there's one last FETCH for each of the 300 tiles.
    entries = (r[FETCH_SETUP] - 300) / 2 * 2 if version == SORTER else 0
    return r[COLOURS], r[DEPTHS], r[TRIANGLES], entries

def megabytes(r, version):
    return sum(n * bits for n, bits in zip(trips(r, version), (12, 16, 168, 16))) / 8 / 1e6

big = [results["big_70_text", v] for v in range(3)]
print("70 big cubes, basic / tiles / tiles + sorter: " + " / ".join(f"{ms(r[CLOCKS]):.1f}" for r in big) + " ms")
for name, counts in zip(("colours", "depths", "triangles", "list entries"), zip(*(trips(r, v) for v, r in enumerate(big)))):
    print(f"  {name + ':':14}" + " / ".join(f"{n:,.0f}" for n in counts))
print("  all trips:    " + " / ".join(f"{sum(trips(r, v)):,.0f}" for v, r in enumerate(big)))
print("  data:         " + " / ".join(f"{megabytes(r, v):.2f}" for v, r in enumerate(big)) + " MB")
fast = checked["big_70_text", BASIC]
print(f"  basic with the sorter's check: {sum(trips(fast, BASIC)):,.0f} trips")
print(f"  basic with the sorter's check: {ms(fast[CLOCKS]):.1f} ms, so {ms(big[BASIC][CLOCKS] - fast[CLOCKS]):.1f} ms less")
print(f"  tiles: going through the whole list 300 times takes {ms(big[TILES][FETCH_SETUP]):.1f} ms")
print(f"  sorter: the sorting takes {ms(big[SORTER][SORTING]):.1f} ms")
print(f"Clearing all tiles and sending them: {ms(big[SORTER][CLEAR] + big[SORTER][FLUSH]):.1f} ms. Clearing the screen: {ms(big[BASIC][CLEAR]):.1f} ms")
board = measured.read(HERE / "measured.txt")
names = {"sphere": "sphere_text", **{str(n): f"small_{n}_text" for n in (2, 10, 40, 70)}, **{f"{n} --big": f"big_{n}_text" for n in (10, 20, 40, 70)}}
apart = {key: abs(took - ms(results[names[key[0]], key[1]][CLOCKS])) for key, (_, took, _) in board.items()}
print(f"The board and the simulation are at most {max(apart.values()):.2f} ms apart, in {len(apart)} measurements")
print("Big cubes, basic / tiles + sorter:")
for n in range(11, 17):
    a, b = (ms(crossover[f"big_{n}_text", v][CLOCKS]) for v in (BASIC, SORTER))
    print(f"  {n}: {a:.2f} / {b:.2f} ms" + ("   the sorter version is faster" if b < a else ""))
