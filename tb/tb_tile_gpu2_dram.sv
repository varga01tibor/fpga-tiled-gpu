// Testbench for tile_gpu2_dram, the tile GPU with its pictures in the DRAM. The frames are the ones
// from tb_tile_gpu2.sv.
// It plays the three things around it: the CPU that fills the triangle list, the DRAM with the two
// pictures, and the monitor. Afterwards scripts/check_tile_gpu2_dram.py draws the same frames in
// Python and compares them.
`timescale 1ns / 1ps

module tb_tile_gpu2_dram;

  // 1. Settings
  localparam int WIDTH  = 320;
  localparam int HEIGHT = 240;
  int frame = 0;                // the one we're drawing. It also decides how difficult we make it.

  // 2. One signal for every port of the GPU
  logic               clk = 0;
  logic               rst = 1;
  logic               go  = 0;
  logic [15:0]        tri_count = 0;
  logic [15:0]        tri_index;
  logic [167:0]       tri_data;
  logic               write;
  logic [23:0]        write_addr;
  logic [4:0]         write_words;
  logic [63:0]        write_data;
  logic [7:0]         write_bytes;
  logic               write_ready, writes_done;
  logic               draw_buffer;
  logic               vblank;
  logic               done;

  // 3. The module being tested
  tile_gpu2_dram #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) dut (.*);

  // 4. Clock: flips every 5 ns, so one cycle takes 10 ns (100 MHz)
  always #5 clk = ~clk;

  // 5. The triangle list: like a block RAM, it answers one clock after tri_index changes
  logic [167:0] list [65536];   // tri_index is 16 bits, so it can ask for any of these

  always @(posedge clk) tri_data <= list[tri_index];

  // 6. The DRAM with the two pictures, and the port that leads there. Each picture has its own slot,
  //    and the size of a slot is a power of 2. The DRAM here answers after only 4 clocks. That's
  //    difficult at the end of a picture, because it can be ready before the GPU's last pixel is out.
  localparam int SLOT_BYTES = 1 << $clog2(WIDTH*HEIGHT*2);

  logic [31:0] start = dram.START;
  logic        arvalid, arid, arready, rvalid, rid, rlast, awvalid, awready, wvalid, wlast, wready, bvalid;
  logic [31:0] araddr, awaddr;
  logic [3:0]  arlen, awlen;
  logic [63:0] rdata, wdata;
  logic [7:0]  wstrb;
  logic [1:0]  rresp, bresp;
  logic        quiet, failed;
  logic        port_ready;
  logic        blocked = 0;

  dram_port port (
    .read(1'b0), .read_addr(24'd0), .read_ready(), .read_valid(), .read_data(),        // this GPU never reads
    .row_read(1'b0), .row_addr(24'd0), .row_ready(), .row_valid(), .row_data(),        // and there's no row buffer
    .write(write && !blocked), .write_ready(port_ready), .*
  );
  sim_dram #(.WRITE_DELAY(4)) dram (.*);

  // The DRAM isn't only ours, the CPU uses it too. So in every second frame there are long breaks in
  // which it takes nothing from us. Then the queue fills up, and the GPU has to wait.
  assign write_ready = port_ready && !blocked;

  always begin
    blocked = 0;         repeat ($urandom_range(600, 1))  @(negedge clk);
    blocked = frame[0];  repeat ($urandom_range(2000, 1)) @(negedge clk);
  end

  // Everything has to go into the picture that the monitor isn't showing
  int first_byte;

  always @(posedge clk) begin
    if (!rst && awvalid && awready) begin
      first_byte = awaddr - start - draw_buffer*SLOT_BYTES;
      if (first_byte < 0 || first_byte + 8*(awlen+1) > WIDTH*HEIGHT*2)
        $fatal(1, "FAIL: a burst went to byte %0d, but picture %0d starts at byte %0d and has %0d bytes (frame %0d). Did the GPU swap too early?",
               awaddr - start, draw_buffer, draw_buffer*SLOT_BYTES, WIDTH*HEIGHT*2, frame);
    end
  end

  // 7. The monitor: runs all the time, whatever the GPU is doing.
  //    A real one is much slower, but that would only make the simulation longer.
  //    Frames 2, 3, 6 and 7 don't wait for it, like ./cube --fast on the board. Then the DRAM is the
  //    only thing that SWAP has to wait for, so we see if the GPU really does.
  logic between_pictures;

  assign vblank = between_pictures || frame[1];

  always begin
    between_pictures = 0;  repeat (9000) @(negedge clk);   // showing a picture
    between_pictures = 1;  repeat (1000) @(negedge clk);   // between two pictures
  end

  always @(draw_buffer) if (!rst) begin
    if (!vblank) $fatal(1, "FAIL: swapped while the monitor was showing a picture (frame %0d)", frame);
    if (!quiet)  $fatal(1, "FAIL: swapped before the whole picture was in the DRAM (frame %0d)", frame);
  end

  // 8. The CPU's job: work out the depth steps and add one triangle to the list.
  //    Depths go from 1 (nearest) to 65534 (furthest).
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
  int          frame_file;
  logic [15:0] pixel;

  task draw_frame();
    // Wipe the place where the new picture goes. FFFF isn't a colour, because a pixel starts with four
    // zeros. So if the GPU leaves one out, we'll see it.
    for (int i = 0; i < WIDTH*HEIGHT/4; i++) dram.mem[draw_buffer*SLOT_BYTES/8 + i] = '1;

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

    // The monitor shows the picture that the GPU isn't drawing into. A word of the DRAM has 4 pixels.
    frame_file = $fopen($sformatf("frame_%03d.hex", frame), "w");
    for (int i = 0; i < WIDTH*HEIGHT; i++) begin
      pixel = dram.mem[!draw_buffer*SLOT_BYTES/8 + i/4][16*(i%4) +: 16];
      if (pixel[15:12] == 0) $fdisplay(frame_file, "%h", pixel[11:0]);
      else                   $fdisplay(frame_file, "xxx");   // nobody wrote it. It turns pink in the image.
    end
    $fclose(frame_file);

    // Start the next frame with an empty list
    frame     = frame + 1;
    tri_count = 0;
  endtask

  // 10. The test itself, from top to bottom
  int left, top;

  initial begin
    $dumpfile("waves.fst");
    $dumpvars(0, tb_tile_gpu2_dram);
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
