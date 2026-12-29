# A small GPU on an FPGA, with and without tiles

A small GPU in SystemVerilog that draws spinning 3D cubes on a monitor. It runs on a PYNQ-Z1 FPGA board (Zynq-7020), with a picture of 320 × 240 pixels and up to 60 frames per second (FPS). There are three versions of it:

- The **basic** version draws every triangle straight into the picture.
- The second one works in **tiles** of 16 × 16 pixels.
- The third one also has a **sorter**, which finds out first which triangles each tile needs, and leaves out those that face away from the viewer. Phone GPUs work in a similar way.

All three draw exactly the same pictures. In the simulation, every pixel is the same as in a separate Python version. Each version can have its pictures in two kinds of memory: in block RAM, the fast memory inside the FPGA, or in the board's DRAM, like a real GPU.

**The main result: almost five times fewer memory trips, and with DRAM more than 4.5 times as fast.** For one picture with 70 big cubes (840 triangles), the basic version reads or writes its big memories about 437,000 times. With tiles and the sorter, it's only about 90,000 times. The simulation counted every trip. On the board, this picture takes:

| 70 big cubes | Basic | Tiles | Tiles + sorter |
|---|---|---|---|
| Pictures in block RAM | 21.2 ms | 33.2 ms | 14.5 ms |
| **Pictures in DRAM** | **66.3 ms** | **33.2 ms** | **14.6 ms** |

With block RAM, the basic version looked good: it was the fastest in 6 of 9 scenes. But that was only because block RAM answers in one clock, so all its trips are cheap. With DRAM it has to wait for every stored depth, and it's the fastest in only 1 of 9. The tile versions need the same time as before.

![Left: the board in front of the monitor, which shows a sphere and a part of a cube. Right: the board from above](report/images/setup.jpg)

*Left: the PYNQ-Z1 in front of the monitor, which shows a sphere and, at the left edge, a part of a big cube. The sphere looks oval because the monitor stretches the picture to its full width. Right: the board from above.*

**All the details are in the lab report:** [PDF, 5 pages](report/lab-report.pdf), or [Markdown](report/lab-report.md).

> A personal project, December 2026.
>
> **Who wrote what.** I wrote the three GPU versions, the sorter, the queue and the DRAM writer, and connected both tile versions to it; the parts around them (the connection to the Arm, HDMI with its DRAM reader, the C++ program and the tests) were written with the help of an AI assistant, which also wrote the DRAM version of my basic GPU for the comparison and reviewed my code.

## Results

**Memory trips: the sorter version needs almost five times fewer.** In a real GPU without tiles, the picture, the depth buffer and the triangle list are in DRAM, so every read or write costs time and energy. The simulation counted one trip for every colour, depth, triangle and list entry. The numbers are averages of 12 pictures, with the FPS text:

| One picture with 70 big cubes | Basic | Tiles | Tiles + sorter |
|---|---|---|---|
| Colours written to the picture | 140,286 | 76,800 | 76,800 |
| Depths written and read | 295,656 | 0 | 0 |
| Triangles read from the list | 925 | 277,500 | 5,017 |
| Entries of the tiles' own lists, written and read | 0 | 0 | 7,583 |
| **All memory trips** | **436,867** | **354,300** | **89,400** |
| Data moved, with 12 bits for a colour | 0.82 MB | 5.9 MB | 0.24 MB |

With tiles, the depth buffer of the whole screen is gone, and every pixel goes to the picture only once, when its tile is finished. But every tile reads the whole triangle list again, and a triangle has 168 bits, so tiles alone move the most data. With the sorter, a tile only reads the triangles it needs. That is why phone GPUs use tiles and a sorter. Real GPUs also have a cache for the stored depths, so their gap is smaller. The check for triangles that face away isn't the reason here: with it, the basic version would need exactly as many trips.

**Time: with DRAM, the trips cost real time.** The basic version needs the stored depth of every pixel that is inside a triangle, and it waits about 15 clocks for each one. The tile versions have the depths of their tile on the chip. They only send finished rows to the DRAM and never read from it, so they need the same time as with block RAM, to 0.1 ms.

![Milliseconds per picture over the number of big cubes, with block RAM and with DRAM](report/images/speed-dram.svg)

*Time for one picture. Lines: simulation, with a DRAM that needs 15 clocks for an answer. Dots: measured on the board. All times include the FPS text at the top of the screen, which is made of about 80 more triangles.*

![Six photos of the monitor: 70 big cubes on each of the three versions, with block RAM and with DRAM](report/images/photos-dram.jpg)

*Photos of the monitor with 70 big cubes. Top: pictures in block RAM. Bottom: pictures in DRAM. The basic version falls from 30 to 11 FPS.*

| Measured on the board | Triangles | Basic, block RAM | Basic, DRAM | Tiles, DRAM | Tiles + sorter, DRAM |
|---|---|---|---|---|---|
| 2 very big cubes | 24 | 60 FPS, 4.2 ms | 59 FPS, 11.0 ms | 60 FPS, 6.9 ms | 60 FPS, 4.7 ms |
| 10 cubes | 120 | 60 FPS, 4.6 ms | 59 FPS, 12.1 ms | 59 FPS, 8.3 ms | 60 FPS, 4.8 ms |
| 40 small cubes | 480 | 60 FPS, 2.4 ms | 60 FPS, 4.1 ms | 59 FPS, 10.3 ms | 60 FPS, 3.5 ms |
| 70 small cubes | 840 | 60 FPS, 2.1 ms | 60 FPS, 3.1 ms | 58 FPS, 14.0 ms | 60 FPS, 3.4 ms |
| 10 big cubes | 120 | 60 FPS, 4.4 ms | 59 FPS, 11.1 ms | 59 FPS, 8.1 ms | 60 FPS, 4.6 ms |
| 20 big cubes | 240 | 60 FPS, 7.1 ms | 30 FPS, 20.7 ms | 59 FPS, 12.2 ms | 60 FPS, 6.3 ms |
| 40 big cubes | 480 | 59 FPS, 12.8 ms | 19 FPS, 38.8 ms | 30 FPS, 20.7 ms | 59 FPS, 9.7 ms |
| 70 big cubes | 840 | 30 FPS, 21.2 ms | 11 FPS, 66.3 ms | 19 FPS, 33.2 ms | 45 FPS, 14.6 ms |
| Sphere with a big cube | 92 | 60 FPS, 4.5 ms | 45 FPS, 14.8 ms | 60 FPS, 8.0 ms | 60 FPS, 4.6 ms |

The milliseconds are only the drawing. A new picture can only appear when the monitor starts a new refresh, every 16.7 ms. A picture that takes 21 ms misses the next refresh and has to wait for the one after it, so the FPS drop in steps, from 60 to 30 to 20. The Arm also needs time to send the list, about 2 ms with 70 cubes. That is why 70 big cubes only reach 45 FPS with the sorter: some pictures are just too late. The measuring costs up to 2 more FPS.

- **You can see it while it runs.** In the scene with the sphere, a big cube flies past behind it. When it is in the middle, the basic version with DRAM goes from 6.6 to 18.8 ms and falls from 60 to 30 FPS, because it has to read three times as many depths. With tiles it only goes from 6.4 to 9.5 ms, and with the sorter from 3.9 to 5.9 ms. Both stay at about 60 FPS.
- **It's the tiles, not only the check for triangles that face away.** Tiles without the sorter leave out no triangles. With 70 big cubes and block RAM, they take 1.6 times as long as the basic version. With DRAM, they are twice as fast. The sorter version's lead with block RAM did come from that check: with the same check, the basic version would need 12.9 ms. With DRAM, it would still need 57.8 ms, because it makes just as many trips (both simulated).
- **With many small triangles, the basic version can still win.** 70 small cubes cover so few pixels that there are few depths to wait for. And tiles alone are the slowest there, because every tile goes through the whole triangle list again.
- **What this comparison can't show.** The basic version asks for one depth at a time. A real GPU has a cache and asks for many depths ahead, so its gap would be smaller. And the triangle list is still in block RAM for all three. Tiles without the sorter read it 277,500 times for 70 big cubes, so with the list in DRAM they would be a lot slower.

![Four pictures: a ring of 10 cubes, a ring of 70 small cubes, a ball of 70 big cubes, and a sphere next to a big cube](report/images/scenes.png)

*Four of these scenes, from the simulation: 10 cubes, 70 small cubes, 70 big cubes, and the sphere with a big cube.*

**Size** of the whole design, with HDMI and the connection to the Arm:

| | Basic | Tiles | Tiles + sorter |
|---|---|---|---|
| Pictures in block RAM: block RAMs (of 140) | 126.5 | 79.5 | 99.5 |
| Pictures in DRAM: block RAMs (of 140) | 7.5 | 8.5 | 28.5 |
| Pictures in block RAM: LUTs (of 53,200) | 1,466 | 1,424 | 1,845 |
| Pictures in DRAM: LUTs (of 53,200) | 1,676 | 1,678 | 2,000 |

## How it works

![The Arm sends a triangle list to the FPGA, the GPU draws into one of two pictures in the DRAM, and the HDMI part shows the other one](report/images/overview-dram.svg)

*With the pictures in DRAM. In the other versions, the two pictures are in block RAM inside the FPGA, and the DRAM writer and reader aren't there.*

A cube is made of 12 triangles. For every picture, the board's Arm processor turns the cubes, works out where their corners are on the screen, and writes a list of up to 1,024 triangles into the FPGA. The GPU fills in the pixels and decides which surface is in front. It draws into one picture while the monitor shows the other one, and the two swap in the short break before the monitor starts again at the top.

![State diagrams of the basic version and of the version with tiles and the sorter](report/images/states.svg)

*The state machines, slightly simplified. Orange: new or changed with the tiles. Green: new with the sorter. The version with only tiles looks like (b) without the green part.*

- **Basic** ([`gpu.sv`](rtl/gpu.sv)): it takes one triangle after the other and looks at every pixel in the box around it. Three *edge functions* tell if the pixel is inside, and a *depth buffer* remembers how far away the nearest surface is for every pixel of the screen.
- **Tiles** ([`tile_gpu.sv`](rtl/tile_gpu.sv)): it draws one tile at a time in two small memories, 256 colours and 256 depths, and then sends the finished tile to the picture. So it no longer needs a depth buffer for the whole screen. The price is that every tile goes through the whole triangle list again.
- **Tiles and sorter** ([`tile_gpu2.sv`](rtl/tile_gpu2.sv), [`sort_gpu.sv`](rtl/sort_gpu.sv)): before the first tile, the sorter looks at every triangle once. It writes the triangle's number into the lists of all tiles that its box touches (*binning*). Triangles that face away are left out (*back-face culling*). After that, each tile only reads its own list.
- **To the DRAM** ([`dram_writer.sv`](rtl/dram_writer.sv), [`queue.sv`](rtl/queue.sv)): the port to the DRAM speaks AXI, Arm's bus protocol, and takes 64 bits at a time. So four pixels become one *word*, and the four words of a tile's row go out as one *burst* with a single address. The words and the addresses wait in two queues, so the GPU can go on while the DRAM is busy. If there is no room left, the GPU waits in FLUSH. And it only swaps the two pictures when the DRAM has confirmed every row.
- **Back to the monitor** ([`dram_reader.sv`](rtl/dram_reader.sv)): the monitor can't wait for the DRAM. So while it shows one row, this part already gets the next one.

![A picture of 10 cubes with the tiles drawn on top, and the number of triangles in the list of every tile](report/images/tiles.png)

*10 cubes cut into tiles, and how many triangles the sorter puts into each tile's list. On average it's 1.8. Without the sorter, every tile would go through all 120.*

Two timing diagrams from the simulation: [drawing pixels](report/images/timing-pixels.svg), and [sending a finished tile](report/images/timing-flush.svg).

## Tests

| Test | Result | How to repeat it |
|---|---|---|
| Difficult pictures (7, 8 and 10 for the three versions): triangles that cut through each other, hang over the edge of the screen or have no area, and for the sorter also 600 small triangles and a tile with more triangles than its list can hold | Every pixel is the same as in Python, in two simulators | `make run TB=gpu`, `TB=tile_gpu` or `TB=tile_gpu2`, and the same with `SIM=icarus` |
| 360 pictures of two spinning cubes, one full turn | Every pixel is the same as in Python, for all three versions | `make run TB=cube` compares the basic version with Python, `bash report/make/simulate.sh` all three with each other |
| 600 pictures from 25 scenes with 1 to 85 cubes, on all three versions at once | All three draw exactly the same pictures | `bash report/make/simulate.sh` |
| 288 pictures with a pretend DRAM, on all three versions | The same pictures as with block RAM | `bash report/make/simulate.sh` |
| The whole system, from the processor's writes to the HDMI signal, with a simulated monitor | The simulated monitor gets the right pictures, pixel for pixel (3 pictures) | `make run TB=board GPU=gpu` (or `tile_gpu`, `tile_gpu2`) |
| The same with the pictures in DRAM. The pretend DRAM answers late, checks the rules of its ports, and can also be very slow and make random pauses | The simulated monitor gets the right pictures, pixel for pixel, for all three versions | `make run TB=board GPU=tile_gpu2_dram` (or `gpu_dram`, `tile_gpu_dram`). `DELAY=200 RANDOM=1` makes the DRAM very slow |
| The real board: the scenes of the table "Measured on the board" in [Results](#results), on all three versions | The measured times match the simulation to about 0.1 ms (the basic version with DRAM to 7%) | `bash /boot/gpu/measure.sh` on the board, and `bash /boot/gpu/measure.sh dram` |

## Limits and next steps

- **Small picture.** With block RAM, 320 × 240 is about the limit, because two pictures and a depth buffer take 120 of the 140 block RAMs. With DRAM there is room for more, but I haven't built that yet.
- **The triangle list is still in block RAM.** It has room for 1,024 triangles, and every tile's list for 128. If a tile gets more, the extra ones are not drawn.
- **No 1080p over HDMI.** At 60 Hz, 1080p is too fast for this chip. At 30 Hz the chip could do it, but my monitor doesn't show it. 720p at 60 Hz works on both. I tried it with a test picture.
- **One pixel at a time,** and plain colours only: there are no textures, and nothing is transparent.

Next comes 720p, now that the pictures are in DRAM. For that, the GPU has to get faster: with several pixels at once, or with several GPUs side by side, because no tile needs anything from another tile.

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
make run TB=board GPU=tile_gpu2_dram # the same with the pictures in a pretend DRAM
make run TB=cube                     # 360 pictures, and on a Mac also a video
bash report/make/simulate.sh         # the report's simulated results
```

On my Mac, each one takes about a minute or less. The pictures land in `build/`, and the tests with the difficult pictures also save their waveforms there (`waves.fst`). The top of the [`Makefile`](Makefile) explains the other commands.

## Build it and run it on a PYNQ-Z1

**1. Build the FPGA file** with Vivado 2025.2, in the project folder:

```bash
vivado -mode batch -source board/build.tcl -tclargs tile_gpu2_dram
mv gpu.bin board/tile_gpu2_dram.bin
```

`gpu_dram` and `tile_gpu_dram` build the other two versions. Without `_dram`, the pictures are in block RAM.

**2. Copy it to the board.** The board needs AMD's Linux image for it, PYNQ 3.1.1, on its microSD card ([setup guide](https://pynq.readthedocs.io/en/v3.1/getting_started/pynq_z1_setup.html)). Make a folder called `gpu` on the card's small partition, the one that a computer can open. Copy the `.bin` file, `cube.cpp`, `gpu.hpp`, `dram.hpp`, `start.sh` and `measure.sh` from [`board/`](board) into it.

**3. Start it.** Connect a monitor to HDMI OUT, open the board's terminal (over the USB cable, 115200 baud) and type:

```bash
bash /boot/gpu/start.sh 10 --gpu tile_gpu2_dram
```

This compiles the C++ program on the board, loads the FPGA and spins 10 cubes. If it asks for a password, that's the standard one of the PYNQ image, `xilinx`. Ctrl+C stops the cubes. Other scenes are any number from 1 to 85, `70 --big` for big cubes, and `sphere`. With all six `.bin` files on the card, `bash /boot/gpu/measure.sh dram` measures the table "Measured on the board" in [Results](#results) again, and without `dram` the versions with block RAM. Don't press the board's PROG button while a `_dram` version runs. If it happens, switch the board off and on.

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
  gpu_system.sv          connects one of the three GPUs with the parts around it, for block RAM
  dram_writer.sv         collects the pixels of a tile and sends them to the DRAM in bursts
  queue.sv               a queue (FIFO). dram_writer has two of them
  dram_reader.sv         gets the picture back from the DRAM for the monitor
  gpu_system_dram.sv     connects one of the two tile GPUs with the DRAM and the parts around it
  gpu_dram.sv            the basic version with its pictures and depths in DRAM, with
                         dram_writer_basic.sv and gpu_system_dram_basic.sv
  example_bars.sv        a small example, to check that the tools work
board/                 for the PYNQ-Z1: top modules, clocks, pins, Vivado script, C++ program
test_1080p/            the test picture for 1080p and 720p
tb/                    the testbenches
scripts/               Python: draws the same pictures, compares them, makes images and videos
report/                the lab report and its images
  make/                  the stored results, and the scripts for the simulations and figures
```

`tb/tb_compare.sv` is older than the sorter. It only compares the first two versions, with two cubes, so its numbers aren't the report's. The processor settings and pin numbers in `board/` and `test_1080p/` come from AMD's [PYNQ project](https://github.com/Xilinx/PYNQ), under the BSD 3-Clause licence.
