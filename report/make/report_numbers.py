"""Prints the numbers that the report mentions, from the stored results. README.md says what the columns are.
Usage: python report_numbers.py"""
import re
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
with_dram, checked_dram = read("results_dram.txt"), read("with_check_dram.txt")
BURSTS, WORDS, READS, WAIT_DEPTH, WAIT_WRITE = range(1, 6)      # the other columns with DRAM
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
print("WITH BLOCK RAM\n70 big cubes, basic / tiles / tiles + sorter: " + " / ".join(f"{ms(r[CLOCKS]):.1f}" for r in big) + " ms")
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
print(f"  depths of the basic version: {big[BASIC][COLOURS]:,.0f} written and {big[BASIC][DEPTHS] - big[BASIC][COLOURS]:,.0f} read")
board, board_dram = measured.read(HERE / "measured.txt"), measured.read(HERE / "measured_dram.txt")
names = {"sphere": "sphere_text", **{str(n): f"small_{n}_text" for n in (2, 10, 40, 70)}, **{f"{n} --big": f"big_{n}_text" for n in (10, 20, 40, 70)}}
apart = {key: abs(took - ms(results[names[key[0]], key[1]][CLOCKS])) for key, (_, took, _) in board.items()}
print(f"The board and the simulation are at most {max(apart.values()):.2f} ms apart, in {len(apart)} measurements")
print("Big cubes, basic / tiles + sorter:")
for n in range(11, 17):
    a, b = (ms(crossover[f"big_{n}_text", v][CLOCKS]) for v in (BASIC, SORTER))
    print(f"  {n}: {a:.2f} / {b:.2f} ms" + ("   the sorter version is faster" if b < a else ""))

print("\nWITH DRAM")
scenes = list(measured.NAMES)
for name, table in (("block RAM", board), ("DRAM", board_dram)):
    won = [sum(measured.fastest(table, s) == v for s in scenes) for v in range(3)]
    print(f"Fastest on the board with {name}: basic in {won[BASIC]}, tiles in {won[TILES]}, tiles + sorter in {won[SORTER]} of {len(scenes)} scenes")
a, b = ([table["70 --big", v][2] for v in range(3)] for table in (board, board_dram))
print("70 big cubes on the board, block RAM -> DRAM: " + ", ".join(f"{ms(x):.2f} -> {ms(y):.2f} ms" for x, y in zip(a, b)))
print(f"  basic / sorter with DRAM: {b[BASIC] / b[SORTER]:.2f}. Tiles / basic with block RAM: {a[TILES] / a[BASIC]:.2f}, basic / tiles with DRAM: {b[BASIC] / b[TILES]:.2f}")
print(f"With DRAM, the tile versions need so many clocks more for a picture: {sorted(board_dram[s, v][2] - board[s, v][2] for s in scenes for v in (TILES, SORTER))}")
print("  (where it isn't 12 to 14, the board didn't measure the same pictures both times)")
print("What one depth from the DRAM costs the basic version: the board's time, minus what the simulation needs for everything else")
for s in scenes[:-1]:                        # without the sphere, because its time depends on the angle
    r = with_dram[names[s], BASIC]; got = board_dram[s, BASIC][2]
    print(f"  {measured.NAMES[s] + ':':17}{(got - r[CLOCKS] + r[WAIT_DEPTH]) / r[READS]:5.1f} clocks, {r[READS]:8,.0f} depths. Board {ms(got):5.2f} ms, simulation {ms(r[CLOCKS]):5.2f} ms")
r, fast = with_dram["big_70_text", BASIC], checked_dram["big_70_text", BASIC]
print(f"70 big cubes, simulated: {ms(r[WAIT_DEPTH]):.1f} of {ms(r[CLOCKS]):.1f} ms are waiting for depths, and {ms(r[WAIT_WRITE]):.2f} ms waiting for writes")
print(f"  with the sorter's check: {ms(fast[CLOCKS]):.1f} ms, {fast[READS]:,.0f} depths read (without it {r[READS]:,.0f}), {fast[BURSTS]:,.0f} bursts written ({r[BURSTS]:,.0f})")
print("  the tile versions write " + " and ".join(f"{with_dram['big_70_text', v][BURSTS]:,.0f} bursts" for v in (TILES, SORTER)))
apart = [abs(took - ms(with_dram[names[s], v][CLOCKS])) for (s, v), (_, took, _) in board_dram.items() if v != BASIC]
print(f"The board and the simulation are at most {max(apart):.2f} ms apart for the tile versions")

print("\nTHE SPHERE SCENE WITH DRAM, while the big cube goes round")
rows = [re.match(r"\s*\d+\s+(gpu|tile_gpu|tile_gpu2)_dram\s+([\d.]+)\s+([\d.]+)\s+(\d+)$", l) for l in (HERE / "sphere_dram.txt").read_text().splitlines()]
for name in measured.VERSIONS:
    fps, took = zip(*((float(m[2]), ms(int(m[4]))) for m in rows if m and m[1] == name))
    print(f"  {name + '_dram:':16}{min(took):5.2f} to {max(took):5.2f} ms, {min(fps):.1f} to {max(fps):.1f} FPS, in {len(took)} seconds on the board")
reads = [int(w[8]) for w in map(str.split, (HERE / "results_dram.txt").read_text().splitlines()) if w[1].startswith("round") and w[4] == "0"]
print(f"  depths that the basic version reads: {min(reads):,} to {max(reads):,} per picture, so {max(reads) / min(reads):.1f} times as many ({len(reads)} pictures, simulated)")
