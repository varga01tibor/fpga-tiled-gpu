// Testbench for gpu_dram, the GPU with its pictures and its depth buffer in the DRAM. Frames 0 to 6 are
// the ones from tb_gpu.sv, and frame 7 catches a GPU that reads a depth before it has arrived there.
// It plays the three things around it: the CPU that fills the triangle list, the DRAM (that's
// sim_dram.sv, behind the real dram_port.sv), and the monitor. Afterwards scripts/check_gpu_dram.py
// draws the same frames in Python and compares them.
`timescale 1ns / 1ps

module tb_gpu_dram;

  // 1. Settings
  localparam int WIDTH  = 320;
  localparam int HEIGHT = 240;
  parameter RANDOM = 1;      // 1 = the DRAM makes the GPU wait at random times. 0 is easier to read in the waveforms.
  parameter DELAY  = 16;     // clocks until the DRAM answers
  int frame = 0;             // the one we're drawing

  // 2. One signal for every port of the GPU
  logic               clk = 0;
  logic               rst = 1;
  logic               go  = 0;
  logic [15:0]        tri_count = 0;
  logic [15:0]        tri_index;
  logic [167:0]       tri_data;
  logic               read, read_ready, read_valid;
  logic [23:0]        read_addr;
  logic [63:0]        read_data;
  logic               write, write_ready, writes_done;
  logic [23:0]        write_addr;
  logic [4:0]         write_words;
  logic [63:0]        write_data;
  logic [7:0]         write_bytes;
  logic               draw_buffer;
  logic               vblank;
  logic               done;

  // 3. The module being tested
  gpu_dram #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) dut (.*);

  // 4. Clock: flips every 5 ns, so one cycle takes 10 ns (100 MHz)
  always #5 clk = ~clk;

  // 5. The triangle list: like a block RAM, it answers one clock after tri_index changes
  logic [167:0] list [65536];   // tri_index is 16 bits, so it can ask for any of these

  always @(posedge clk) tri_data <= list[tri_index];

  // 6. The DRAM, and the port that leads there. Nothing clears the pictures or the depth buffer here,
  //    because that's the GPU's job.
  localparam int          SLOT_BYTES = 1 << $clog2(WIDTH*HEIGHT*2);   // slot 0 and 1 are the pictures, 2 is the depth buffer
  localparam logic [31:0] START      = 32'h1230_0000;                 // where our piece of the DRAM starts

  logic        arvalid, arid, arready, rvalid, rid, rlast, awvalid, awready, wvalid, wlast, wready, bvalid;
  logic [31:0] araddr, awaddr;
  logic [3:0]  arlen, awlen;
  logic [63:0] rdata, wdata;
  logic [7:0]  wstrb;
  logic [1:0]  rresp, bresp;
  logic        port_read_ready, port_write_ready;
  logic        blocked = 0;

  dram_port port (
    .start(START),
    .read(read && !blocked),   .read_ready(port_read_ready),
    .write(write && !blocked), .write_ready(port_write_ready),
    .row_read(1'b0), .row_addr(24'd0), .row_ready(), .row_valid(), .row_data(),   // there's no row buffer here
    .quiet(), .failed(), .*
  );
  /* verilator tracing_off */   // the inside of the pretend DRAM would make the waveforms twice as big
  sim_dram #(.START(START), .RANDOM(RANDOM), .READ_DELAY(DELAY), .WRITE_DELAY(DELAY)) dram (.*);
  /* verilator tracing_on */

  //    The DRAM isn't only ours. The CPU uses it too, and the rows for the monitor go first. So at random
  //    times nothing gets through, and then the GPU has to wait.
  assign read_ready  = port_read_ready  && !blocked;
  assign write_ready = port_write_ready && !blocked;

  always @(negedge clk) blocked = (RANDOM != 0) && ($urandom_range(3) == 0);

  //    The GPU may only write to the picture it's drawing, and to the depth buffer
  int slot, first_byte;

  always @(posedge clk) begin
    if (!rst && awvalid && awready) begin
      slot       = (awaddr - START) / SLOT_BYTES;
      first_byte = (awaddr - START) % SLOT_BYTES;
      if (slot != 2 && slot != draw_buffer)
        $fatal(1, "FAIL: wrote to slot %0d while drawing picture %0d (frame %0d). Did the GPU swap too early?", slot, draw_buffer, frame);
      if (first_byte + 8*(awlen+1) > WIDTH*HEIGHT*2)
        $fatal(1, "FAIL: wrote to byte %0d of slot %0d, which is off the screen (frame %0d)", first_byte, slot, frame);
    end
  end

  // 7. The monitor: runs all the time, whatever the GPU is doing.
  //    A real one is much slower, but that would only make the simulation longer.
  //    In frame 7 the GPU doesn't wait for it, like with ./cube --fast on the board. Then the DRAM is
  //    the only thing that the swap has to wait for, so we see if it really does.
  logic between_pictures;

  assign vblank = between_pictures || (frame == 7);

  always begin
    between_pictures = 0;  repeat (9000) @(negedge clk);   // showing a picture
    between_pictures = 1;  repeat (1000) @(negedge clk);   // between two pictures
  end

  always @(draw_buffer) if (!rst) begin
    if (!vblank)      $fatal(1, "FAIL: swapped while the monitor was showing a picture (frame %0d)", frame);
    if (!writes_done) $fatal(1, "FAIL: swapped before the whole picture was in the DRAM (frame %0d)", frame);
  end

  // 8. The CPU's job: work out the depth steps and add one triangle to the list.
  //    Depths go from 1 (nearest) to 65534 (furthest).
  int triangle_file;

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
    $fdisplay(triangle_file, "%0d  %0d %0d %0d  %0d %0d %0d  %0d %0d %0d  %h",
              frame, x0, y0, z0, x1, y1, z1, x2, y2, z2, colour);
  endtask

  // 9. Draw the list, wait until the GPU has swapped, and save what's on the monitor
  int          frame_file;
  logic [63:0] word;

  task draw_frame();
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

    // The monitor shows the picture that the GPU isn't drawing into. A word of the DRAM has 4 pixels,
    // and the first one is in the lowest bits.
    frame_file = $fopen($sformatf("frame_%03d.hex", frame), "w");
    for (int i = 0; i < WIDTH*HEIGHT; i++) begin
      word = dram.mem[!draw_buffer*SLOT_BYTES/8 + i/4];
      $fdisplay(frame_file, "%h", word[16*(i%4) +: 12]);
    end
    $fclose(frame_file);

    // Start the next frame with an empty list
    frame     = frame + 1;
    tri_count = 0;
  endtask

  // 10. The test itself, from top to bottom
  initial begin
    $dumpfile("waves.fst");
    $dumpvars(0, tb_gpu_dram);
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

    // Frame 6: triangles that hang over the edge of the screen. The part that's on the screen
    // must be drawn. The last six are just outside, so there's nothing to draw. Two of them are
    // flat, and the line through their corners goes on over the screen.
    add_triangle(-512,  511, 64000,  511, 511, 64000,  511, -512, 64000,  12'h345);   // so big that its edge values need all 21 bits
    add_triangle(-100, -100, 60000, -100, 500, 60000,  500, -100, 60000,  12'h234);   // over all four edges
    add_triangle(  30,   40, 30000,  -40,  90, 20000,   50,  120, 10000,  12'hE92);   // left
    add_triangle( 300,   50, 30000,  270, 110, 20000,  360,  100, 10000,  12'h38D);   // right
    add_triangle( 150,  -30, 30000,  120,  30, 20000,  190,   20, 10000,  12'h2A6);   // top
    add_triangle( 160,  200, 30000,  110, 270, 20000,  220,  260, 10000,  12'hFD4);   // bottom
    add_triangle( -20,  230, 30000,  -30, 250, 20000,   30,  245, 10000,  12'hF4A);   // the bottom left corner
    add_triangle( -60,  100,  5000,  -90, 130,  5000,   -1,  140,  5000,  12'hFFF);   // left of the screen
    add_triangle( 350,  100,  5000,  320, 130,  5000,  380,  140,  5000,  12'hFFF);   // right of it
    add_triangle( 100,  -60,  5000,   80, -20,  5000,  140,   -1,  5000,  12'hFFF);   // above it
    add_triangle( 100,  240,  5000,   80, 300,  5000,  140,  290,  5000,  12'hFFF);   // below it
    add_triangle( -50,  150,  5000,  -30, 150,  5000,  -10,  150,  5000,  12'hFFF);   // flat, left of it
    add_triangle( 250,  -50,  5000,  250, -30,  5000,  250,  -10,  5000,  12'hFFF);   // flat, above it
    draw_frame();

    // Frame 7: a staircase. Every triangle starts at the pixel where the last one ended, and it's further
    // away, so that pixel has to keep its colour. A GPU that reads too early gets the depth from before
    // the last triangle, and then it draws over that pixel.
    for (int i = 0; i < 20; i++)
      add_triangle(10*i, 10*i, 1000*(i+1),  10*i, 10*i+10, 1000*(i+1),  10*i+10, 10*i+10, 1000*(i+1),
                   i[0] ? 12'hE92 : 12'h38D);
    draw_frame();

    $fclose(triangle_file);
    $display("Simulation finished: %0d frames drawn", frame);
    $finish;
  end

  // 11. Safety net: give up if done never arrives
  initial begin
    #500ms;   // a normal run takes about 160 ms
    $fatal(1, "FAIL: timed out on frame %0d, done never went high", frame);
  end

endmodule
