// Testbench for the spinning cubes. scripts/make_cube.py has already written one triangle
// list per frame, so this plays them to the GPU one after another and saves every picture.
// scripts/check_cube.py then checks the pictures, and scripts/to_video.py makes the videos.
`timescale 1ns / 1ps

module tb_cube;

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
  logic               we;
  logic signed [9:0]  x, y;
  logic        [11:0] rgb;
  logic               draw_buffer;
  logic               vblank = 1;   // always ready to swap, so no clocks are spent waiting
  logic               done;

  // 3. The module being tested
  gpu #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) dut (.*);

  // 4. Clock: flips every 5 ns, so one cycle takes 10 ns (100 MHz)
  always #5 clk = ~clk;

  // 5. The triangle list, which answers one clock late
  logic [167:0] list [65536];

  always @(posedge clk) tri_data <= list[tri_index];

  // 6. The two framebuffers
  logic [11:0] framebuffer [2][WIDTH*HEIGHT];

  always @(posedge clk) begin
    if (we) begin
      if (x < 0 || x >= WIDTH || y < 0 || y >= HEIGHT)
        $fatal(1, "FAIL: wrote to pixel (%0d, %0d), which is off the screen", x, y);
      framebuffer[draw_buffer][y*WIDTH + x] <= rgb;
    end
  end

  // 7. The video, one frame per lap of the loop.
  //    No waveforms are saved, because this many frames would make a huge file.
  int           frame = 0;
  int           file;
  int           clocks;
  int           slowest = 0;
  logic [167:0] triangle;

  initial begin
    // Hold reset for three clocks, then let go
    repeat (3) @(negedge clk);
    rst = 0;

    forever begin
      // Load this frame's list. If there isn't one, that was the last frame.
      file = $fopen($sformatf("list_%04d.hex", frame), "r");
      if (file == 0) break;
      tri_count = 0;
      while ($fscanf(file, "%h", triangle) == 1) begin
        list[tri_count] = triangle;
        tri_count = tri_count + 1;
      end
      $fclose(file);

      // Raise go for exactly one clock, then count the clocks until the GPU is done
      @(negedge clk) go = 1;
      @(negedge clk) go = 0;
      clocks = 1;
      while (done !== 1) begin
        @(negedge clk);
        clocks = clocks + 1;
        if (clocks > 5_000_000) $fatal(1, "FAIL: timed out on frame %0d, done never went high", frame);
      end
      if (clocks > slowest) slowest = clocks;

      // Save the finished picture: it's in the buffer the GPU isn't drawing into any more
      file = $fopen($sformatf("frame_%04d.hex", frame), "w");
      for (int i = 0; i < WIDTH*HEIGHT; i++)
        $fdisplay(file, "%h", framebuffer[!draw_buffer][i]);
      $fclose(file);

      frame = frame + 1;
      if (frame % 60 == 0) $display("%0d frames drawn", frame);
    end

    $display("Simulation finished: %0d frames, and the slowest took %0d clocks", frame, slowest);
    $finish;
  end

endmodule
