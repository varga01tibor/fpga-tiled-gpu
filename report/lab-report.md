# A small GPU on an FPGA, with and without tiles

**Tibor Varga** · second-year MEng student, Electrical and Electronic Engineering, Imperial College London  
Lab report on a personal project · December 2026

## Summary

I built a small GPU in SystemVerilog that draws spinning 3D cubes on a monitor. It runs on a PYNQ-Z1 FPGA board, with a picture of 320 × 240 pixels and up to 60 frames per second (FPS). The board's Arm processor works out where every triangle lands on the screen. The GPU fills in the pixels and decides which surface is in front.

I made three versions of it, and all of them draw exactly the same pictures. The **basic** version draws every triangle straight into the picture. The second one works in **tiles** of 16 × 16 pixels. The third one also has a **sorter**, which finds out first which triangles each tile needs, and leaves out those that face away from the viewer. Phone GPUs work in a similar way.

**The main result: the basic version only looks fast.** At first, everything was in block RAM, the fast memory inside the FPGA, which answers in one clock. There, the basic version was the fastest in 6 of 9 scenes. Then the pictures and its depth buffer moved into the board's DRAM, like in a real GPU without tiles, and now it's the fastest in only 1 of the 9. With 70 big cubes (840 triangles), it went from 21.2 ms for a picture to 66.3 ms. The version with tiles and the sorter still takes about 14.5 ms, so it's more than 4.5 times as fast.

**The reason is the trips to memory.** For that picture, the basic version reads or writes its big memories about 437,000 times. With tiles and the sorter, it's only about 90,000 times. The simulation counted every trip. In block RAM, these trips cost almost nothing. In DRAM, the basic version waits about 15 clocks for every stored depth that it needs. Tiles keep their depths on the chip. That alone turns the result around, even without the sorter: with the 70 big cubes, the tiles took 1.6 times as long as the basic version with block RAM, and with DRAM they are twice as fast.

![Left: the board in front of the monitor, which shows a sphere and a part of a cube. Right: the board from above](images/setup.jpg)

*Figure 1. Left: the PYNQ-Z1 in front of the monitor, which shows a sphere and, at the left edge, a part of a big cube. The sphere looks oval because the monitor stretches the picture to its full width. Right: the board from above.*

## 1. The system

![The Arm sends a triangle list to the FPGA, the GPU draws it, the DRAM writer sends the pixels to one of two pictures in the DRAM, and the other one goes to the monitor](images/overview-dram.svg)

*Figure 2. How a picture gets from the Arm to the monitor. At first, the two pictures were in block RAM instead.*

A cube is made of 12 triangles. For every picture, the Arm turns the cubes, works out where their corners are on the screen, and writes a list of up to 1,024 triangles into the FPGA. The GPU draws them into one picture while the monitor shows the other one. The two swap in the short break before the monitor starts again at the top, so a half-finished picture is never shown.

| Part | What I used |
|---|---|
| Board | PYNQ-Z1 with a Xilinx (AMD) Zynq-7020, XC7Z020-1CLG400C: an FPGA and two Arm Cortex-A9 cores |
| Languages | SystemVerilog for the hardware, C++ for the Arm, Python for checking the pictures |
| Tools | Vivado 2025.2, Verilator 5.054, Icarus Verilog 13, VaporView for looking at waveforms |
| Picture | 320 × 240 pixels, 12-bit colour, 16-bit depth, shown as 640 × 480 at 60 Hz |

## 2. The three versions

![State diagrams of the basic version and of the version with tiles and the sorter](images/states.svg)

*Figure 3. The state machines, slightly simplified. Orange: new or changed with the tiles. Green: new with the sorter. The version with only tiles looks like (b) without the green part.*

**Basic.** The GPU takes one triangle after the other and looks at every pixel in the box around it. Each edge of the triangle has an *edge function*, which tells on which side of the edge a pixel is. The pixel is inside if none of the three is negative. This needs multiplications once per triangle (SETUP). From one pixel to the next, a few additions are enough. The *depth buffer* remembers how far away the nearest surface is for every pixel of the screen. A new pixel is only drawn if it is nearer.

**Tiles.** The screen is cut into 300 tiles. The GPU draws one tile at a time in two small memories, 256 colours and 256 depths, and then sends the finished tile to the picture (FLUSH). So it no longer needs a depth buffer for the whole screen. The price is that every tile goes through the whole triangle list again.

**Tiles and sorter.** Before the first tile, the sorter looks at every triangle once. It writes the triangle's number into the lists of all tiles that its box touches (*binning*). Triangles that face away from the viewer are left out (*back-face culling*), which the other two versions don't do. After that, each tile only reads its own list.

![A picture of 10 cubes with the tiles drawn on top, and the number of triangles in the list of every tile](images/tiles.png)

*Figure 4. 10 cubes cut into tiles, and how many triangles the sorter puts into each tile's list. On average it's 1.8. Without the sorter, every tile would go through all 120.*

## 3. The pictures in DRAM

The board has 512 MB of DRAM. Its port speaks AXI, Arm's bus protocol. So I put a *DRAM writer* in front of it.

**Words and bursts.** The port takes 64 bits at a time. A pixel needs 16 bits, so 4 pixels make one *word*. After one address, several words can follow (a *burst*). One row of a tile has 16 pixels, so it's exactly one address and 4 words.

**Two queues.** The writer collects the pixels that come out of FLUSH. Every 4 of them go into one queue as a word, and the address of every row goes into a second queue. The DRAM takes them out when it's ready. Something only leaves a queue in a clock in which both sides are ready (a *handshake*).

**Drawing goes on while the DRAM writes.** A counter knows how many rows are on their way. It goes up when FLUSH starts a row, and down when one has arrived in the DRAM. In the meantime, the GPU already draws the next tile. It only waits in two cases. FLUSH stops while 15 rows are on their way, because a queue with 16 places looks empty again when all of them are full. And SWAP waits for the last row, so the monitor never shows an unfinished picture. With a DRAM as fast as mine, FLUSH never had to wait in the simulation. On the board, a picture only takes about 13 clocks more than with block RAM.

**Two pictures, two clocks.** The Arm sends the address where the first picture starts, and the second one starts 153,600 bytes later. The GPU and the writer run at 52.5 MHz, but the part that reads the other picture for the monitor runs at 25.2 MHz. So every single-bit signal between them first goes through two flip-flops.

**The basic version** writes through the same kind of queues. But its depth buffer is in the DRAM too, and for every pixel inside a triangle it has to read the stored depth and wait for it, before it can go on.

![18 clocks of the basic version: with block RAM it draws 9 pixels, with DRAM only one](images/timing-dram.svg)

*Figure 5. Drawing pixels with the basic version, from the simulation. With block RAM, a pixel inside the triangle takes 2 clocks: TEST asks for the stored depth, and DEPTH compares it with the new one. The tile versions always work like this, because their depths are on the chip. With DRAM, the answer takes 15 clocks, about as long as on my board. So one pixel takes as long as nine did before.*

## 4. Testing

| Test | Result |
|---|---|
| Difficult pictures (7, 8 and 10 for the three versions). In them, triangles cut through each other, hang over the edge of the screen or have no area. For the sorter also 600 small triangles, and a tile with more triangles than its list can hold | Every pixel is the same as in a separate Python version, in two simulators |
| 360 pictures of two spinning cubes, one full turn | Every pixel is the same as in Python |
| 600 pictures from 25 scenes with 1 to 85 cubes | The same on all three versions |
| 288 pictures with a simulated DRAM | The same ones as with block RAM |
| The whole system, from the processor's writes to the HDMI signal, with a simulated monitor and DRAM | The simulated monitor gets the right pictures, pixel for pixel |
| The real board: the scenes of section 5 on all three versions | The times match the simulation to about 0.1 ms (the basic version with DRAM to 7%) |

One bug only showed up with huge triangles that reach far over the edge of the screen. Their edge values need 21 bits, and I had given them 20. So the values overflowed, and pixels were missing. Now they have 21 bits, and the tests of all three versions draw such a triangle.

## 5. Results

**Memory trips: the sorter version needs almost five times fewer.** In a real GPU without tiles, the pictures, the depth buffer and the triangle list are in DRAM, so every read or write costs time and energy. The simulation counted one trip for every colour, depth, triangle and list entry. The numbers are averages of 12 pictures, with the FPS text:

| One picture with 70 big cubes | Basic | Tiles | Tiles + sorter |
|---|---|---|---|
| Colours written to the picture | 140,286 | 76,800 | 76,800 |
| Depths written | 140,286 | 0 | 0 |
| Depths read | 155,370 | 0 | 0 |
| Triangles read from the list | 925 | 277,500 | 5,017 |
| Entries of the tiles' own lists, written and read | 0 | 0 | 7,583 |
| **All memory trips** | **436,867** | **354,300** | **89,400** |
| Data moved, with 12 bits for a colour | 0.82 MB | 5.9 MB | 0.24 MB |

With tiles, the depth buffer of the whole screen is gone, and every pixel goes to the picture only once, when its tile is finished. But every tile reads the whole triangle list again, and a triangle has 168 bits, so tiles alone move the most data. With the sorter, a tile only reads the triangles it needs. That is why phone GPUs use tiles and a sorter. The check for triangles that face away isn't the reason here: with it, the basic version would need exactly as many trips.

**With block RAM, the basic version looks fast.** Its trips cost almost nothing there, but tiles need extra clocks. Clearing them and sending them to the picture always takes 2.9 ms. The basic version only has to clear the screen, which takes 1.5 ms. Without the sorter, going through the whole list 300 times takes another 10.6 ms with 70 big cubes. The sorter version only wins with many big cubes, because it leaves out the triangles that face away. With the same check, the basic version would need 12.9 ms for the 70 big cubes (simulated), so less than the sorter version.

**With DRAM, it falls far behind.** For the 70 big cubes, it reads 155,000 stored depths and waits about 15 clocks for each, which makes 44 of the 66 ms. (That comes from the measured time and the simulation.) The tile versions never read from the DRAM. They only send finished rows and don't wait for them, so they are as fast as before. And this time it's really the tiles. The version without the sorter leaves out no triangles, but now it's twice as fast as the basic version. With the sorter's check, the basic version would still need 57.8 ms (simulated), because it makes just as many trips.

![Milliseconds per picture over the number of big cubes, with block RAM and with DRAM](images/speed-dram.svg)

*Figure 6. Time for one picture. Lines: simulation, with a DRAM that needs 15 clocks for an answer. Dots: measured on the board. All times include the FPS text at the top of the screen, which is made of about 80 more triangles.*

**Where the basic version still wins.** With 70 small cubes, it's the fastest even with DRAM. They cover few pixels, so it only has to read about 5,600 depths. With 40 and 70 small cubes, it also still beats the tiles without the sorter.

**What the monitor shows.** A new picture can only appear every 16.7 ms, when the monitor starts again at the top. A picture that takes longer has to wait for the next time, so the FPS drop in steps, from 60 to 30 to 20. The Arm also needs about 2 ms to send 70 cubes, so 70 big ones don't reach 60 FPS with the sorter. Measuring costs up to 2 FPS.

**You can watch it happen.** I noticed this on the monitor: in the sphere scene, a big cube flies past behind the sphere, and whenever it comes into the middle, the basic version with DRAM drops from 60 to 30 FPS. The cube covers so many pixels there that the GPU has to read three times as many depths, and a picture takes up to 18.8 ms instead of 6.6 ms. With tiles, it's only 9.5 ms instead of 6.4 ms, and with the sorter 5.9 ms instead of 3.9 ms. So both stay at about 60 FPS. (The table's times for this scene are from only 6 seconds, so they depend on where the cube was.)

**Size.** With DRAM, the whole design only needs 7.5 (basic), 8.5 (tiles) and 28.5 (tiles and sorter) of the 140 block RAMs. Before, it was 126.5, 79.5 and 99.5. All six designs need at most 2,000 of the 53,200 LUTs.

| Measured ms (FPS), bold: fastest | Block RAM: basic | Block RAM: tiles | Block RAM: sorter | DRAM: basic | DRAM: tiles | DRAM: sorter |
|---|---|---|---|---|---|---|
| 2 very big cubes | **4.2 (60)** | 6.9 (60) | 4.7 (60) | 11.0 (59) | 6.9 (60) | **4.7 (60)** |
| 10 cubes | **4.6 (60)** | 8.3 (59) | 4.8 (60) | 12.1 (59) | 8.3 (59) | **4.8 (60)** |
| 40 small cubes | **2.4 (60)** | 10.3 (59) | 3.5 (60) | 4.1 (60) | 10.3 (59) | **3.5 (60)** |
| 70 small cubes | **2.1 (60)** | 14.1 (58) | 3.4 (60) | **3.1 (60)** | 14.0 (58) | 3.4 (60) |
| 10 big cubes | **4.4 (60)** | 8.1 (59) | 4.6 (60) | 11.1 (59) | 8.1 (59) | **4.6 (60)** |
| 20 big cubes | 7.1 (60) | 12.2 (59) | **6.3 (60)** | 20.7 (30) | 12.2 (59) | **6.3 (60)** |
| 40 big cubes | 12.8 (59) | 20.7 (30) | **9.7 (59)** | 38.8 (19) | 20.7 (30) | **9.7 (59)** |
| 70 big cubes | 21.2 (30) | 33.2 (19) | **14.5 (48)** | 66.3 (11) | 33.2 (19) | **14.6 (45)** |
| Sphere and big cube | **4.5 (60)** | 8.0 (60) | 4.6 (60) | 14.8 (45) | 8.0 (60) | **4.6 (60)** |

![Six photos of the monitor: 70 big cubes on each of the three versions, with block RAM and with DRAM](images/photos-dram.jpg)

*Figure 7. Photos of the monitor with 70 big cubes. The cubes stood still for the photos, so the numbers are from the last second before that and can differ a little from the table. The fine stripes come from the camera.*

## 6. Limitations

- **The triangle lists are still in block RAM.** In a real GPU they are in DRAM as well. That would slow down the tiles without the sorter, because they read 277,500 triangles for one picture. The sorter version only reads about 5,000. The lists are also short, with 1,024 triangles for a picture and 128 for a tile. More are not drawn.
- **The basic version reads one depth at a time and waits for it.** Real GPUs have a cache for the depths and read many of them at once, so their gap is smaller.
- **No 1080p over HDMI.** At 60 Hz, 1080p needs 1,485 Mbit/s on each pair of wires, and this chip is made for up to 950. At 30 Hz my monitor doesn't show it. 720p at 60 Hz works, I tried it with a test picture.
- **One pixel at a time, and plain colours only.** There are no textures, and nothing is transparent.

## 7. Next steps

1. **720p.** Now that the pictures are in DRAM, there is room for them. But there are 12 times as many pixels and tiles, so the GPU has to get faster, and the tiles' lists shorter, or they don't fit into block RAM.
2. **Several pixels at once.** At 720p, I expect the sorter version to need about 52 ms for 10 cubes. If it draws, clears and sends four pixels at once, it should be about 14 ms, which is enough for 60 FPS.
3. **Several GPUs side by side.** No tile needs anything from another tile, so several copies of the tile GPU can work on different tiles at the same time.

**Who wrote what.** I wrote the three GPU versions, the sorter, the queue and the DRAM writer, and connected both tile versions to it; the parts around them (the connection to the Arm, HDMI with its DRAM reader, the C++ program and the tests) were written with the help of an AI assistant, which also wrote the DRAM version of my basic GPU for the comparison and reviewed my code.
