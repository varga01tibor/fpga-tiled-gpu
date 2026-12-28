# A small GPU on an FPGA, with and without tiles

**Tibor Varga** · second-year MEng student, Electrical and Electronic Engineering, Imperial College London  
Lab report on a personal project · December 2026

## Summary

I built a small GPU in SystemVerilog that draws spinning 3D cubes on a monitor. It runs on a PYNQ-Z1 FPGA board, with a picture of 320 × 240 pixels and up to 60 frames per second (FPS). The board's Arm processor works out where every triangle lands on the screen. The GPU fills in the pixels and decides which surface is in front.

I made three versions of it. The **basic** version draws every triangle straight into the picture. The second one works in **tiles** of 16 × 16 pixels. The third one also has a **sorter**, which finds out first which triangles each tile needs, and leaves out those that face away from the viewer. Phone GPUs work in a similar way.

With 70 big cubes (840 triangles), the board needs 21.2 ms for one picture with the basic version, 33.2 ms with tiles, and 14.5 ms with tiles and the sorter. The sorter version is only ahead because it leaves out triangles that face away. What it really saves is memory traffic: in the simulation of this scene, it moves less than a third as much data to and from memory as the basic version. All three draw exactly the same pictures.

![Left: the board in front of the monitor, which shows a sphere and a part of a cube. Right: the board from above](images/setup.jpg)

*Figure 1. Left: the PYNQ-Z1 in front of the monitor, which shows a sphere and, at the left edge, a part of a big cube. The sphere looks oval because the monitor stretches the picture to its full width. Right: the board from above.*

## 1. The system

![The Arm sends a triangle list to the FPGA, the GPU draws into one of two pictures, and the HDMI part shows the other one](images/overview.svg)

*Figure 2. How a picture gets from the Arm to the monitor.*

A cube is made of 12 triangles. For every picture, the Arm turns the cubes, works out where their corners are on the screen, and writes a list of up to 1,024 triangles into the FPGA. The GPU draws them into one picture while the monitor shows the other one. The two swap in the short break before the monitor starts again at the top, so a half-finished picture is never shown.

| Part | What I used |
|---|---|
| Board | PYNQ-Z1 with a Xilinx (AMD) Zynq-7020, XC7Z020-1CLG400C: an FPGA and two Arm Cortex-A9 cores in one chip |
| Languages | SystemVerilog for the hardware, C++ for the Arm, Python for checking the pictures |
| Tools | Vivado 2025.2, Verilator 5.054, Icarus Verilog 13, VaporView for looking at waveforms |
| Clocks | 52.5 MHz for the GPU, 25.2 MHz for the pixels that go to the monitor |
| Picture | 320 × 240 pixels, 12-bit colour, 16-bit depth, shown as 640 × 480 at 60 Hz |

## 2. The three versions

![State diagrams of the basic version and of the version with tiles and the sorter](images/states.svg)

*Figure 3. The state machines, slightly simplified. Orange: new or changed with the tiles. Green: new with the sorter. The version with only tiles looks like (b) without the green part.*

**Basic.** The GPU takes one triangle after the other and looks at every pixel in the box around it. Each edge of the triangle has an *edge function*, which tells on which side of the edge a pixel is. The pixel is inside if none of the three is negative. This needs multiplications once per triangle (SETUP). From one pixel to the next, a few additions are enough. The *depth buffer* remembers how far away the nearest surface is for every pixel of the screen. A new pixel is only drawn if it is nearer.

**Tiles.** The screen is cut into 300 tiles. The GPU draws one tile at a time in two small memories, 256 colours and 256 depths, and then sends the finished tile to the picture (FLUSH). So it no longer needs a depth buffer for the whole screen. The price is that every tile goes through the whole triangle list again.

**Tiles and sorter.** Before the first tile, the sorter looks at every triangle once. It writes the triangle's number into the lists of all tiles that its box touches (*binning*). Triangles that face away from the viewer are left out (*back-face culling*), which the other two versions don't do. After that, each tile only reads its own list.

![A picture of 10 cubes with the tiles drawn on top, and the number of triangles in the list of every tile](images/tiles.png)

*Figure 4. 10 cubes cut into tiles, and how many triangles the sorter puts into each tile's list. On average it's 1.8. Without the sorter, every tile would go through all 120.*

## 3. Timing

Block RAM is the fast memory inside the FPGA. It answers one clock after it is asked, and that shaped both parts of the GPU below. The signals are from the simulation.

![Timing diagram of eight clocks of drawing](images/timing-pixels.svg)

*Figure 5. Drawing pixels. A pixel outside the triangle takes one clock. A pixel inside takes two: TEST asks for the stored depth, and DEPTH compares it with the new one. The write signal `we` is only 1 if the new depth is smaller, which means nearer.*

![Timing diagram of the start of FLUSH](images/timing-flush.svg)

*Figure 6. Sending a finished tile. `n` asks for a pixel, and its colour comes out one clock later. So the write signal and the position are one clock late as well.*

## 4. Testing

| Test | Result |
|---|---|
| Difficult pictures (7, 8 and 10 for the three versions). In them, triangles cut through each other, hang over the edge of the screen or have no area. For the sorter also 600 small triangles, and a tile with more triangles than its list can hold | Every pixel is the same as in a separate Python version, in two simulators |
| 360 pictures of two spinning cubes, one full turn | Every pixel is the same as in Python, for all three versions |
| 600 pictures from 25 scenes with 1 to 85 cubes, on all three versions at once | All three draw exactly the same pictures |
| The whole system, from the processor's writes to the HDMI signal, with a simulated monitor | The simulated monitor gets the right pictures, pixel for pixel |
| The real board: the scenes of section 5 on all three versions | The measured times match the simulation to about 0.1 ms |

One bug only showed up with huge triangles that reach far over the edge of the screen. Their edge values need 21 bits, and I had given them 20. So the values overflowed, and pixels were missing. Now they have 21 bits, and the tests of all three versions draw such a triangle.

## 5. Results

![Milliseconds per picture over the number of cubes, for big and for small cubes](images/speed.svg)

*Figure 7. Time for one picture. Lines: simulation. Dots: measured on the board. All times include the FPS text at the top of the screen, which is made of about 80 more triangles.*

**Many big cubes: the sorter version is the fastest.** With 70 of them, it is 1.5 times as fast as the basic version. The reason is one check: the sorter leaves out triangles that face away from the viewer, and the basic version spends 8.4 ms on going through their pixels. With the same check, it would need 12.9 ms (both simulated), and that is less than the sorter version. So as long as everything is in fast block RAM, the tiles themselves don't save time.

**Tiles alone are the slowest.** In the simulation of 70 big cubes, going through the whole list 300 times takes 10.6 ms. The sorting only takes 0.1 ms.

**Few or small cubes: the basic version is the fastest.** Clearing the tiles and sending them to the picture always takes 2.9 ms. The basic version only has to clear the screen, which takes 1.5 ms. The sorter version makes up for that from 13 big cubes on.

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

**What the monitor shows.** A new picture can only appear when the monitor starts a new refresh, every 16.7 ms. A picture that takes 21 ms misses the next refresh and has to wait for the one after it. So the FPS drop in steps, from 60 to 30 to 20. The Arm also needs time to send the list, about 2 ms with 70 cubes. That is why 70 big cubes only reach 48 FPS with the sorter (some pictures are just too late), and about 20 with tiles alone. The measuring costs up to 2 more FPS: once a second, the program draws an extra picture for it.

**What tiles with a sorter do save is memory traffic.** In a real GPU without tiles, the picture, the depth buffer and the triangle list are all in DRAM, which is slow and costs a lot of energy. That is why phone GPUs use tiles and a sorter. In a first test on the board with the pictures and the depth buffer in DRAM, the basic version took more than three times as long as before, and the sorter version stayed just as fast. The basic version waits about 20 clocks for every stored depth. Real GPUs have a cache for that, so their gap would be smaller.

| | Basic | Tiles | Tiles + sorter |
|---|---|---|---|
| Data to and from the big memories for one picture, 70 big cubes | 0.82 MB | 5.9 MB | 0.24 MB |
| 40 big cubes on the board, everything in block RAM | 12.8 ms | 20.7 ms | 9.7 ms |
| 40 big cubes on the board, pictures and depth buffer in DRAM | 44 ms | – | 9.6 ms |
| Block RAM (of 140) | 126.5 | 79.5 | 99.5 |
| LUTs (of 53,200) | 1,466 | 1,424 | 1,845 |

The first line is counted in the simulation: all colours, full-screen depths, triangles (text too) and list entries that the GPU reads or writes. The last two lines are for the whole design with block RAM, including the HDMI part and the connection to the Arm.

![Six photos of the monitor: 70 small cubes and 70 big cubes, on each of the three versions](images/photos.jpg)

*Figure 8. Photos of the monitor. Top: 70 small cubes. Bottom: 70 big cubes. The cubes stood still for the photos, so the numbers are from the last second before that and can differ a little from the table. The fine stripes come from the camera.*

## 6. Limitations

- **Small picture.** The basic version needs two pictures and a depth buffer in 0.6 MB of block RAM, so 320 × 240 is about its limit. The tile versions have a bit more room, but not enough for 640 × 480.
- **No 1080p over HDMI.** At 60 Hz, 1080p needs 1,485 Mbit/s on each pair of wires, and this chip is made for up to 950. At 30 Hz the chip could do it, but my monitor doesn't show it. 720p at 60 Hz works on both. I tried it with a test picture.
- **Limited lists.** 1,024 triangles for a picture and 128 for a tile. If a tile gets more, the extra ones are not drawn.
- **One pixel at a time**, which takes one or two clocks.
- **Plain colours only.** There are no textures, and nothing is transparent.

## 7. Next steps

1. **720p with the pictures in DRAM.** A 720p picture has 12 times as many pixels, and a single one needs twice the block RAM of the whole chip. The board also has 512 MB of DRAM. The first test at 320 × 240 already runs, see section 5.
2. **Several pixels at once.** At 720p, I expect the sorter version to need about 52 ms for 10 cubes. If it draws, clears and sends four pixels at once, it should be about 14 ms, which is enough for 60 FPS.
3. **Several GPUs side by side.** No tile needs anything from another tile, so several copies of the tile GPU can work on different tiles at the same time.

**Who wrote what.** I wrote the three GPU versions and the sorter; the parts around them (the connection to the Arm, HDMI, the C++ program, the tests and the DRAM test) were written with the help of an AI assistant, which also reviewed my code.
