# A small GPU on an FPGA, with and without tiles

A small GPU in SystemVerilog that draws spinning 3D cubes on a monitor. It runs on a PYNQ-Z1 FPGA board (Zynq-7020), with a picture of 320 × 240 pixels and up to 60 frames per second (FPS). There are three versions of it:

- The **basic** version draws every triangle straight into the picture.
- The second one works in **tiles** of 16 × 16 pixels.
- The third one also has a **sorter**, which finds out first which triangles each tile needs, and leaves out those that face away from the viewer. Phone GPUs work in a similar way.

All three draw exactly the same pictures. In the simulation, every pixel is the same as in a separate Python version.

With 70 big cubes (840 triangles), the board needs 21.2 ms for one picture with the basic version, 33.2 ms with tiles, and 14.5 ms with tiles and the sorter. The sorter version is only ahead because it leaves out triangles that face away. What it really saves is memory traffic: in the simulation of this scene, it moves less than a third as much data to and from memory as the basic version.

![Left: the board in front of the monitor, which shows a sphere and a part of a cube. Right: the board from above](report/images/setup.jpg)

*Left: the PYNQ-Z1 in front of the monitor, which shows a sphere and, at the left edge, a part of a big cube. The sphere looks oval because the monitor stretches the picture to its full width. Right: the board from above.*

**All the details are in the lab report:** [PDF, 5 pages](report/lab-report.pdf), or [Markdown](report/lab-report.md).

> A personal project, December 2026.
>
> **Who wrote what.** I wrote the three GPU versions and the sorter; the parts around them (the connection to the Arm, HDMI, the C++ program, the tests and the DRAM test) were written with the help of an AI assistant, which also reviewed my code.

## Results

![Milliseconds per picture over the number of cubes, for big and for small cubes](report/images/speed.svg)

*Time for one picture. Lines: simulation. Dots: measured on the board. All times include the FPS text at the top of the screen, which is made of about 80 more triangles.*

| Measured on the board | Triangles | Basic | Tiles | Tiles + sorter |
|---|---|---|---|---|
| 2 very big cubes | 24 | 60 FPS, 4.2 ms | 60 FPS, 6.9 ms | 60 FPS, 4.7 ms |
| 10 cubes | 120 | 60 FPS, 4.6 ms | 59 FPS, 8.3 ms | 60 FPS, 4.8 ms |
| 40 small cubes | 480 | 60 FPS, 2.4 ms | 59 FPS, 10.3 ms | 60 FPS, 3.5 ms |
| 70 small cubes | 840 | 60 FPS, 2.1 ms | 58 FPS, 14.1 ms | 60 FPS, 3.4 ms |
| 20 big cubes | 240 | 60 FPS, 7.1 ms | 59 FPS, 12.2 ms | 60 FPS, 6.3 ms |
| 40 big cubes | 480 | 59 FPS, 12.8 ms | 30 FPS, 20.7 ms | 59 FPS, 9.7 ms |
| 70 big cubes | 840 | 30 FPS, 21.2 ms | 19 FPS, 33.2 ms | 48 FPS, 14.5 ms |
| Sphere with a big cube | 92 | 60 FPS, 4.5 ms | 60 FPS, 8.0 ms | 60 FPS, 4.6 ms |

The milliseconds are only the drawing. A new picture can only appear when the monitor starts a new refresh, every 16.7 ms. A picture that takes 21 ms misses the next refresh and has to wait for the one after it, so the FPS drop in steps, from 60 to 30 to 20. The Arm also needs time to send the list, about 2 ms with 70 cubes. That is why 70 big cubes only reach 48 FPS with the sorter: some pictures are just too late. The measuring costs up to 2 more FPS.

![Four pictures: a ring of 10 cubes, a ring of 70 small cubes, a ball of 70 big cubes, and a sphere next to a big cube](report/images/scenes.png)

*Four of these scenes, from the simulation: 10 cubes, 70 small cubes, 70 big cubes, and the sphere with a big cube.*

- **Many big cubes: the sorter version is the fastest.** With 70 of them, it is 1.5 times as fast as the basic version. The reason is one check: the sorter leaves out triangles that face away from the viewer. With the same check, the basic version would need 12.9 ms (simulated), and that is less than the sorter version. So as long as everything is in fast block RAM, the tiles themselves don't save time.
- **Tiles alone are the slowest,** because every tile goes through the whole triangle list again.
- **Few or small cubes: the basic version is the fastest.** Clearing the tiles and sending them to the picture always takes 2.9 ms. In the simulation, the sorter version makes up for that from 13 big cubes on.
- **What tiles with a sorter do save is memory traffic.** In a real GPU without tiles, the picture, the depth buffer and the triangle list are all in DRAM, which is slow and costs a lot of energy. In a first test on the board with the pictures and the depth buffer in DRAM, the basic version took more than three times as long as before, and the sorter version stayed just as fast. Real GPUs have a cache for the stored depths, so their gap would be smaller.

| | Basic | Tiles | Tiles + sorter |
|---|---|---|---|
| Data to and from the big memories for one picture, 70 big cubes | 0.82 MB | 5.9 MB | 0.24 MB |
| 40 big cubes on the board, everything in block RAM | 12.8 ms | 20.7 ms | 9.7 ms |
| 40 big cubes on the board, pictures and depth buffer in DRAM | 44 ms | – | 9.6 ms |
| Block RAM (of 140) | 126.5 | 79.5 | 99.5 |
| LUTs (of 53,200) | 1,466 | 1,424 | 1,845 |

The first line is counted in the simulation. The last two lines are for the whole design with block RAM, including the HDMI part and the connection to the Arm.

## How it works

![The Arm sends a triangle list to the FPGA, the GPU draws into one of two pictures, and the HDMI part shows the other one](report/images/overview.svg)

A cube is made of 12 triangles. For every picture, the board's Arm processor turns the cubes, works out where their corners are on the screen, and writes a list of up to 1,024 triangles into the FPGA. The GPU fills in the pixels and decides which surface is in front. It draws into one picture while the monitor shows the other one, and the two swap in the short break before the monitor starts again at the top.

![State diagrams of the basic version and of the version with tiles and the sorter](report/images/states.svg)

*The state machines, slightly simplified. Orange: new or changed with the tiles. Green: new with the sorter. The version with only tiles looks like (b) without the green part.*

- **Basic** ([`gpu.sv`](rtl/gpu.sv)): it takes one triangle after the other and looks at every pixel in the box around it. Three *edge functions* tell if the pixel is inside, and a *depth buffer* remembers how far away the nearest surface is for every pixel of the screen.
- **Tiles** ([`tile_gpu.sv`](rtl/tile_gpu.sv)): it draws one tile at a time in two small memories, 256 colours and 256 depths, and then sends the finished tile to the picture. So it no longer needs a depth buffer for the whole screen. The price is that every tile goes through the whole triangle list again.
- **Tiles and sorter** ([`tile_gpu2.sv`](rtl/tile_gpu2.sv), [`sort_gpu.sv`](rtl/sort_gpu.sv)): before the first tile, the sorter looks at every triangle once. It writes the triangle's number into the lists of all tiles that its box touches (*binning*). Triangles that face away are left out (*back-face culling*). After that, each tile only reads its own list.

![A picture of 10 cubes with the tiles drawn on top, and the number of triangles in the list of every tile](report/images/tiles.png)

*10 cubes cut into tiles, and how many triangles the sorter puts into each tile's list. On average it's 1.8. Without the sorter, every tile would go through all 120.*

## Tests

| Test | Result | How to repeat it |
|---|---|---|
| Difficult pictures (7, 8 and 10 for the three versions): triangles that cut through each other, hang over the edge of the screen or have no area, and for the sorter also 600 small triangles and a tile with more triangles than its list can hold | Every pixel is the same as in Python, in two simulators | `make run TB=gpu`, `TB=tile_gpu` or `TB=tile_gpu2`, and the same with `SIM=icarus` |
| 360 pictures of two spinning cubes, one full turn | Every pixel is the same as in Python, for all three versions | `make run TB=cube` compares the basic version with Python, `bash report/make/simulate.sh` all three with each other |
| 600 pictures from 25 scenes with 1 to 85 cubes, on all three versions at once | All three draw exactly the same pictures | `bash report/make/simulate.sh` |
| The whole system, from the processor's writes to the HDMI signal, with a simulated monitor | The simulated monitor gets the right pictures, pixel for pixel (3 pictures) | `make run TB=board GPU=gpu` (or `tile_gpu`, `tile_gpu2`) |
| The real board: the scenes of the first table in [Results](#results), on all three versions | The measured times match the simulation to about 0.1 ms | `bash /boot/gpu/measure.sh` on the board |

## Limits and next steps

- **Small picture.** The basic version needs two pictures and a depth buffer in 0.6 MB of block RAM, so 320 × 240 is about its limit.
- **No 1080p over HDMI.** At 60 Hz, 1080p is too fast for this chip. At 30 Hz the chip could do it, but my monitor doesn't show it. 720p at 60 Hz works on both. I tried it with a test picture.
- **Limited lists.** 1,024 triangles for a picture and 128 for a tile. If a tile gets more, the extra ones are not drawn.
- **One pixel at a time,** and plain colours only: there are no textures, and nothing is transparent.

Next would be 720p with the pictures in DRAM, then several pixels at once, and then several GPUs side by side, because no tile needs anything from another tile.

## Run the simulations

I used Verilator 5.054, Icarus Verilog 13 and Python 3.15 on a Mac. It isn't tested on Linux or Windows. With [Homebrew](https://brew.sh), these commands install everything. Type them in the project folder:

```bash
brew install python@3.15 verilator icarus-verilog lz4
python3.15 -m venv .venv
.venv/bin/pip install -r requirements.txt
```

Then you can run the tests:

```bash
make run TB=tile_gpu2                # 10 difficult pictures, checked by Python
make run TB=tile_gpu2 SIM=icarus     # the same in Icarus Verilog
make run TB=board GPU=tile_gpu2      # the whole system, up to the HDMI signal
make run TB=dram GPU=tile_gpu2_dram  # the same with the pictures in DRAM
make run TB=cube                     # 360 pictures, and on a Mac also a video
bash report/make/simulate.sh         # the report's simulated results
```

On my Mac, each one takes less than a minute. The pictures land in `build/`, and the tests with the difficult pictures also save their waveforms there (`waves.fst`). The top of the [`Makefile`](Makefile) explains the other commands.

## Build it and run it on a PYNQ-Z1

**1. Build the FPGA file** with Vivado 2025.2, in the project folder:

```bash
vivado -mode batch -source board/build.tcl -tclargs tile_gpu2
mv gpu.bin board/tile_gpu2.bin
```

`gpu` and `tile_gpu` instead of `tile_gpu2` build the other two versions. The versions with the pictures in DRAM are `gpu_dram` and `tile_gpu2_dram`, and their script is `dram/build.tcl`.

**2. Copy it to the board.** The board needs AMD's Linux image for it, PYNQ 3.1.1, on its microSD card ([setup guide](https://pynq.readthedocs.io/en/v3.1/getting_started/pynq_z1_setup.html)). Make a folder called `gpu` on the card's small partition, the one that a computer can open. Copy the `.bin` file, `cube.cpp`, `gpu.hpp`, `dram.hpp`, `start.sh` and `measure.sh` from [`board/`](board) into it.

**3. Start it.** Connect a monitor to HDMI OUT, open the board's terminal (over the USB cable, 115200 baud) and type:

```bash
bash /boot/gpu/start.sh 10 --gpu tile_gpu2
```

This compiles the C++ program on the board, loads the FPGA and spins 10 cubes. If it asks for a password, that's the standard one of the PYNQ image, `xilinx`. Ctrl+C stops the cubes. Other scenes are any number from 1 to 85, `70 --big` for big cubes, and `sphere`. With all three versions on the card, `bash /boot/gpu/measure.sh` measures the first table in [Results](#results) again.

## What is where

```
rtl/                   the GPU, and the parts around it
  gpu.sv                 the basic version
  tile_gpu.sv            the version with tiles
  tile_gpu2.sv           the version with tiles and the sorter
  sort_gpu.sv            the sorter
  rasteriser.sv          the first step: one triangle without depth. It still has the bug with
                         huge triangles that the report describes, the other versions don't
  memory.sv              block RAM with one port, two_port_memory.sv with two
  cpu_port.sv            where the Arm writes the triangle list
  hdmi.sv                the signal for the monitor, with tmds_encoder.sv
  gpu_system.sv          connects one of the three GPUs with the parts around it
  example_bars.sv        a small example, to check that the tools work
board/                 for the PYNQ-Z1: top module, clocks, pins, Vivado script, C++ program
dram/                  the test with the pictures and the depth buffer in DRAM
test_1080p/            the test picture for 1080p and 720p
tb/                    the testbenches
scripts/               Python: draws the same pictures, compares them, makes images and videos
report/                the lab report and its images
  make/                  the stored results, and the scripts for the simulations and figures
```

`tb/tb_compare.sv` is older than the sorter. It counts memory accesses in another way, so its numbers aren't the report's. The processor settings and pin numbers in `board/` and `test_1080p/` come from AMD's [PYNQ project](https://github.com/Xilinx/PYNQ), under the BSD 3-Clause licence.
