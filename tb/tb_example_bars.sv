// Testbench for example_bars. It plays the outside world: it makes the clock,
// drives the inputs, collects the pixels and checks the result.
`timescale 1ns / 1ps

module tb_example_bars;
  localparam int WIDTH  = 320;
  localparam int HEIGHT = 240;

  logic        clk = 0;
  logic        rst = 1;
  logic        go  = 0;
  logic        we, done;
  logic [8:0]  x;
  logic [7:0]  y;
  logic [11:0] rgb;

  // The module being tested. ".*" connects ports to signals of the same name.
  example_bars #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) dut (.*);

  // 1. Clock: 100 MHz, so one cycle is 10 ns.
  always #5 clk = ~clk;

  // 2. Pretend framebuffer: keep every pixel the module writes.
  logic [11:0] framebuffer [WIDTH*HEIGHT];
  int          pixels = 0;

  always @(posedge clk) begin
    if (we) begin
      framebuffer[y*WIDTH + x] <= rgb;
      pixels <= pixels + 1;
    end
  end

  // 3. The test. Inputs change on the falling edge, so they are steady when the
  //    module reads them on the rising edge.
  initial begin
    $dumpfile("waves.fst");         // the waveform, for VaporView
    $dumpvars(0, tb_example_bars);

    repeat (3) @(negedge clk);
    rst = 0;
    @(negedge clk) go = 1;
    @(negedge clk) go = 0;

    while (!done) @(negedge clk);

    if (pixels != WIDTH*HEIGHT)
      $fatal(1, "FAIL: expected %0d pixels, got %0d", WIDTH*HEIGHT, pixels);

    $writememh("frame_000.hex", framebuffer);
    $display("PASS: %0d pixels drawn", pixels);
    $finish;
  end

  // 4. Safety net: stop if the module never finishes.
  initial begin
    #2ms;
    $fatal(1, "FAIL: timed out waiting for done");
  end

endmodule
