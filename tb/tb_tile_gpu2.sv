// Testbench for tile_gpu2, the tile GPU with the sorter. Frames 0 to 6 are the ones from
// tb_tile_gpu.sv, and frames 7 to 9 are made to be difficult for the sorter.
// It plays the three things around it: the CPU that fills the triangle list, the memory with the
// two framebuffers, and the monitor. Afterwards scripts/check_tile_gpu2.py draws the same frames
// in Python and compares them.
`timescale 1ns / 1ps

module tb_tile_gpu2;

  // 1. Settings
  localparam int WIDTH  = 320;
  localparam int HEIGHT = 240;

  // 2. One signal for every port of the GPU
  logic               clk = 0;
  logic               rst = 1;
  logic               go  = 0;
  logic [15:0]        tri_count = 0;
  logic [15:0]        tri_index;
  logic [167:0]       tri_data;
  logic               flush_we;
  logic signed [9:0]  x, y;
  logic        [11:0] rgb_out;
  logic               draw_buffer;
  logic               vblank;
  logic               done;
  logic               tile_done = 1, queue_has_space = 1;   // the framebuffers here always have room

  // 3. The module being tested
  tile_gpu2 #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) dut (.*);

  // 4. Clock: flips every 5 ns, so one cycle takes 10 ns (100 MHz)
  always #5 clk = ~clk;

  // 5. The triangle list: like a block RAM, it answers one clock after tri_index changes
  logic [167:0] list [65536];   // tri_index is 16 bits, so it can ask for any of these

  always @(posedge clk) tri_data <= list[tri_index];

  // 6. The two framebuffers. Nothing clears them here, because that's the GPU's job.
  logic [11:0] framebuffer [2][WIDTH*HEIGHT];

  always @(posedge clk) begin
    if (flush_we && !rst) begin   // before the reset it can be anything
      if (x < 0 || x >= WIDTH || y < 0 || y >= HEIGHT)
        $fatal(1, "FAIL: wrote to pixel (%0d, %0d), which is off the screen", x, y);
      framebuffer[draw_buffer][y*WIDTH + x] <= rgb_out;
    end
  end

  // 7. The monitor: runs all the time, whatever the GPU is doing.
  //    A real one is much slower, but that would only make the simulation longer.
  always begin
    vblank = 0;  repeat (9000) @(negedge clk);   // showing a picture
    vblank = 1;  repeat (1000) @(negedge clk);   // between two pictures
  end

  always @(draw_buffer)
    if (!rst && !vblank) $fatal(1, "FAIL: swapped while the monitor was showing a picture");

  // 8. The CPU's job: work out the depth steps and add one triangle to the list.
  //    Depths go from 1 (nearest) to 65534 (furthest).
  int   frame = 0;
  int   triangle_file;
  logic tell_python = 1;   // frame 9 has triangles that must not be drawn, so Python doesn't get those

  task add_triangle(input int x0, y0, z0, x1, y1, z1, x2, y2, z2, input logic [11:0] colour);
    longint right1, right2, right3, down1, down2, down3, area, z_right, z_down;

    right1 = y1-y0;  right2 = y2-y1;  right3 = y0-y2;    // the same steps as in Setup
    down1  = x0-x1;  down2  = x1-x2;  down3  = x2-x0;
    area   = (x2-x0)*right1 + (y2-y0)*down1;             // ev1 at corner 2

    z_right = 0;
    z_down  = 0;
    if (area != 0) begin
      z_right = 4096 * (right2*z0 + right3*z1 + right1*z2) / area;
      z_down  = 4096 * (down2*z0  + down3*z1  + down1*z2)  / area;
    end

    list[tri_count] = {10'(x0), 10'(y0), 10'(x1), 10'(y1), 10'(x2), 10'(y2),
                       32'(z0*4096), 32'(z_right), 32'(z_down), colour};
    tri_count = tri_count + 1;

    // Tell Python about it too
    if (tell_python) $fdisplay(triangle_file, "%0d  %0d %0d %0d  %0d %0d %0d  %0d %0d %0d  %h",
                               frame, x0, y0, z0, x1, y1, z1, x2, y2, z2, colour);
  endtask

  // 9. Draw the list, wait until the GPU has swapped, and save what's on the monitor
  int frame_file;

  task draw_frame();
    // The CPU needs a different time for every picture. Until go comes, the GPU has to do nothing.
    repeat ($urandom_range(3000)) @(negedge clk);

    // Raise go for exactly one clock
    @(negedge clk) go = 1;
    @(negedge clk) go = 0;

    // Wait for the GPU to finish
    while (done !== 1) @(negedge clk);

    // One clock later done must be low again, and the buffers must have swapped exactly once.
    // Even frames are drawn into buffer 0 and odd frames into buffer 1.
    @(negedge clk);
    if (done !== 0)
      $fatal(1, "FAIL: done stayed high for more than one clock (frame %0d)", frame);
    if (draw_buffer !== !frame[0])
      $fatal(1, "FAIL: draw_buffer is %b after frame %0d, but should be %b", draw_buffer, frame, !frame[0]);

    // The monitor shows the buffer that the GPU isn't drawing into
    frame_file = $fopen($sformatf("frame_%03d.hex", frame), "w");
    for (int i = 0; i < WIDTH*HEIGHT; i++)
      $fdisplay(frame_file, "%h", framebuffer[!draw_buffer][i]);
    $fclose(frame_file);

    // Start the next frame with an empty list
    frame     = frame + 1;
    tri_count = 0;
  endtask

  // 10. The test itself, from top to bottom
  int left, top;

  initial begin
    $dumpfile("waves.fst");
    $dumpvars(0, tb_tile_gpu2);
    triangle_file = $fopen("triangles.txt", "w");

    // Hold reset for three clocks, then let go
    repeat (3) @(negedge clk);
    rst = 0;

    // Frame 0: two triangles that cut through each other
    add_triangle(130, 15, 30000,  20, 190,  5000,  270, 215, 60000,  12'h38D);
    add_triangle(200, 30, 30000,  50, 225, 60000,  300, 170,  5000,  12'hE92);
    draw_frame();

    // Frame 1: the same two in the other order, so the picture must be the same
    add_triangle(200, 30, 30000,  50, 225, 60000,  300, 170,  5000,  12'hE92);
    add_triangle(130, 15, 30000,  20, 190,  5000,  270, 215, 60000,  12'h38D);
    draw_frame();

    // Frame 2: one triangle far behind the last two. Any old depths left over would hide it.
    // Its last corner is the last pixel on the screen.
    add_triangle(160, 0, 65000,  0, 200, 65000,  319, 239, 65000,  12'h2A6);
    draw_frame();

    // Frame 3: no triangles at all, so everything must be black
    draw_frame();

    // Frames 4 and 5: 20 random triangles each. About half come out clockwise, so they
    // must not be drawn.
    repeat (2) begin
      repeat (20)
        add_triangle($urandom_range(WIDTH-1), $urandom_range(HEIGHT-1), $urandom_range(65534, 1),
                     $urandom_range(WIDTH-1), $urandom_range(HEIGHT-1), $urandom_range(65534, 1),
                     $urandom_range(WIDTH-1), $urandom_range(HEIGHT-1), $urandom_range(65534, 1),
                     12'($urandom));
      draw_frame();
    end

    // Frame 6: flat triangles. They have no area, so only the pixels on their line are inside.
    // That line goes on outside the triangle's box, but nothing may be drawn there.
    add_triangle( 40, 100, 20000,   90, 100, 20000,   60, 100, 20000,  12'hE92);   // a row
    add_triangle(200,  30, 20000,  200,  80, 20000,  200,  50, 20000,  12'h38D);   // a column
    add_triangle(120, 155, 20000,  160, 135, 20000,  200, 115, 20000,  12'h2A6);   // a slope
    add_triangle(250, 200, 20000,  250, 200, 20000,  250, 200, 20000,  12'hFD4);   // one pixel
    draw_frame();

    // Frame 7: triangles that hang over the edge of the screen. The part that's on the screen
    // must be drawn. The last two are completely outside, so there's nothing to draw.
    add_triangle(-512,  511, 64000,  511, 511, 64000,  511, -512, 64000,  12'h345);   // so big that its edge values need all 21 bits
    add_triangle(-100, -100, 60000, -100, 500, 60000,  500, -100, 60000,  12'h234);   // over all four edges
    add_triangle(  30,   40, 30000,  -40,  90, 20000,   50,  120, 10000,  12'hE92);   // left
    add_triangle( 300,   50, 30000,  270, 110, 20000,  360,  100, 10000,  12'h38D);   // right
    add_triangle( 150,  -30, 30000,  120,  30, 20000,  190,   20, 10000,  12'h2A6);   // top
    add_triangle( 160,  200, 30000,  110, 270, 20000,  220,  260, 10000,  12'hFD4);   // bottom
    add_triangle( -20,  230, 30000,  -30, 250, 20000,   30,  245, 10000,  12'hF4A);   // the bottom left corner
    add_triangle( -60,  100,  5000,  -90, 130,  5000,  -30,  140,  5000,  12'hFFF);   // completely left of it
    add_triangle( 100,  260,  5000,   80, 300,  5000,  140,  290,  5000,  12'hFFF);   // completely below it
    draw_frame();

    // Frame 8: 600 small triangles, so their numbers need more than 8 bits
    repeat (600) begin
      left = $urandom_range(WIDTH-25);
      top  = $urandom_range(HEIGHT-25);
      add_triangle(left + $urandom_range(24), top + $urandom_range(24), $urandom_range(65534, 1),
                   left + $urandom_range(24), top + $urandom_range(24), $urandom_range(65534, 1),
                   left + $urandom_range(24), top + $urandom_range(24), $urandom_range(65534, 1),
                   12'($urandom));
    end
    draw_frame();

    // Frame 9: 300 triangles in tile 150, whose list only has room for the first 128. The others
    // must be left out, and the first 128 must still be there.
    add_triangle(150, 100, 60000,  130, 140, 60000,  230, 150, 60000,  12'h38D);   // also in the tiles around it
    repeat (299) begin
      tell_python = (tri_count < 128);
      left = $urandom_range(174, 160);   // tile 150 has x from 160 to 175 and y from 112 to 127
      top  = $urandom_range(126, 112);
      add_triangle(left,                      top,                      $urandom_range(59999, 1),
                   left,                      $urandom_range(127, top), $urandom_range(59999, 1),
                   $urandom_range(175, left), 127,                      $urandom_range(59999, 1),
                   12'($urandom));
    end
    draw_frame();

    $fclose(triangle_file);
    $display("Simulation finished: %0d frames drawn", frame);
    $finish;
  end

  // 11. Safety net: give up if done never arrives
  initial begin
    #60ms;   // a normal run takes about 30 ms
    $fatal(1, "FAIL: timed out on frame %0d, done never went high", frame);
  end

endmodule
