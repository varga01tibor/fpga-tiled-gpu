# Where the report's numbers and figures come from

One command repeats all the simulations. It takes about a minute, and says whether every result is still the same as the stored one:

```bash
bash report/make/simulate.sh
```

| File | What it is |
|---|---|
| `simulate.sh` | builds and runs all the simulations, up to 8 at the same time |
| `scenes.cpp` | writes the triangle lists of all scenes. It includes `board/cube.cpp`, so they are what the board draws |
| `tb_three.sv` | the testbench: all three versions draw the same lists. It compares their pictures, and counts clocks and memory accesses |
| `results.txt` | its results for 25 scenes, without and with the FPS text, 12 pictures each |
| `crossover.txt` | the same for 11 to 16 big cubes: from which one on is the sorter version faster? |
| `back_face_check.diff`, `with_check.txt` | the basic version with the sorter's check for triangles that face away, and how long it then takes |
| `measured.txt` | what `board/measure.sh` printed on the board on 28 December 2026. `measured.py` turns it into the report's table |
| `measured_dram.txt` | what the board printed in the test with the DRAM, on 26 December 2026 |
| `numbers.py` | prints the simulated numbers that the report mentions, and how close the board is to the simulation |
| `figures.py`, `draw.py` | Figures 2, 3, 5, 6 and 7 |
| `tb_trace.sv` | records the signals for the timing diagrams (Figures 5 and 6) |
| `tb_pics.sv`, `tiles.py` | Figure 4, and the four scenes in the project's README |
| `straighten.py`, `photos.py` | Figures 1 and 8. They need the original photos, which aren't in this repository |
| `make_pdf.py`, `extra.css` | the PDF, from `lab-report.md` (with Google Chrome on a Mac) |

To draw the figures again after `simulate.sh`, in the project folder:

```bash
python3 report/make/figures.py report/images
```

```bash
.venv/bin/python report/make/tiles.py report/images
```

## The columns of results.txt

Every line is one picture on one version. It starts with `R`, and then come these columns:

| Column | What it is |
|---|---|
| 1 | the scene: `small` and `big` cubes with their number, or the `sphere`. `plain` is without the FPS text, `text` with it |
| 2 | the picture, 0 to 11 |
| 3 | how many triangles are in the list |
| 4 | the version: 0 is basic, 1 has tiles, 2 has tiles and the sorter |
| 5 | clocks from the start until the picture is finished. One millisecond is 52,500 clocks |
| 6 | colours that went to the picture |
| 7 | depths that went to or came from the depth buffer of the whole screen. Only the basic version has one |
| 8 | triangles that were read from the list |
| 9 to 13 | clocks in the states CLEAR, FETCH and SETUP, TEST and DEPTH, FLUSH, and SORTING |
| 14 | pixels that are different from the basic version's picture |
| 15 | the longest list that any tile had |

The LUTs and the block RAM in the report come from Vivado. `board/build.tcl` saves its report as `size.txt`.
