// Testbench for the rasteriser: draws one triangle and saves the picture.
// Afterwards scripts/check_rasteriser.py compares it with the right answer.
`timescale 1ns / 1ps

module tb_rasteriser;

  // 1. Settings
  localparam int          WIDTH      = 320;
  localparam int          HEIGHT     = 240;
  localparam logic [11:0] BACKGROUND = 12'h000;

  // 2. One signal for every port of the rasteriser
  logic               clk = 0;
  logic               rst = 1;
  logic               go  = 0;
  logic signed [9:0]  x0, y0, x1, y1, x2, y2;
  logic        [11:0] colour;
  logic               we;
  logic signed [9:0]  x, y;
  logic        [11:0] rgb;
  logic               done;

  // 3. The module being tested
  rasteriser dut (.*);

  // 4. Clock: flips every 5 ns, so one cycle takes 10 ns (100 MHz)
  always #5 clk = ~clk;

  // 5. Pretend framebuffer: stores every pixel the rasteriser writes
  logic [11:0] framebuffer [WIDTH*HEIGHT];
  int          pixels = 0;

  initial foreach (framebuffer[i]) framebuffer[i] = BACKGROUND;

  always @(posedge clk) begin
    if (we) begin
      if (framebuffer[y*WIDTH + x] != BACKGROUND)
        $fatal(1, "FAIL: pixel (%0d, %0d) was written twice", x, y);
      framebuffer[y*WIDTH + x] <= rgb;
      pixels <= pixels + 1;
    end
  end

  // 6. The test itself, from top to bottom
  int file;

  initial begin
    $dumpfile("waves.fst");
    $dumpvars(0, tb_rasteriser);

    // The triangle, anticlockwise on screen
    x0 = 100;  y0 = 20;     // top
    x1 = 40;   y1 = 150;    // left
    x2 = 290;  y2 = 210;    // bottom right
    colour = 12'hF80;       // orange

    // Hold reset for three clocks, then let go
    repeat (3) @(negedge clk);
    rst = 0;

    // Raise go for exactly one clock
    @(negedge clk) go = 1;
    @(negedge clk) go = 0;

    // Wait for the rasteriser to finish
    while (!done) @(negedge clk);

    // done must drop again after one clock
    @(negedge clk);
    if (done) $fatal(1, "FAIL: done stayed high for more than one clock");

    // Save the picture, and the triangle so Python can draw the same one
    $writememh("frame_000.hex", framebuffer);
    file = $fopen("triangle.txt", "w");
    $fwrite(file, "%0d %0d %0d %0d %0d %0d %h\n", x0, y0, x1, y1, x2, y2, colour);
    $fclose(file);

    $display("Simulation finished: %0d pixels written", pixels);
    $finish;
  end

  // 7. Safety net: give up if done never arrives
  initial begin
    #5ms;
    $fatal(1, "FAIL: timed out, done never went high");
  end

endmodule
