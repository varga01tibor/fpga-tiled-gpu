// Writes down the signals of gpu and tile_gpu2 in every clock of one picture. figures.py draws
// timing-pixels.svg and timing-flush.svg from these recordings. simulate.sh runs it.
`timescale 1ns / 1ps
module tb_trace;
  localparam int WIDTH = 320, HEIGHT = 240;
  logic clk = 0, rst = 1, go = 0, vblank = 1;
  logic [15:0] tri_count = 0;
  logic [15:0] tri_index [2];
  logic [167:0] tri_data [2];
  logic we [2];
  logic signed [9:0] x [2], y [2];
  logic [11:0] rgb [2];
  logic draw_buffer [2], done [2];
  gpu       g0 (.clk, .rst, .go, .tri_count, .vblank, .tri_index(tri_index[0]), .tri_data(tri_data[0]), .we(we[0]),
                .x(x[0]), .y(y[0]), .rgb(rgb[0]), .draw_buffer(draw_buffer[0]), .done(done[0]));
  tile_gpu2 g2 (.clk, .rst, .go, .tri_count, .vblank, .tri_index(tri_index[1]), .tri_data(tri_data[1]), .flush_we(we[1]),
                .x(x[1]), .y(y[1]), .rgb_out(rgb[1]), .draw_buffer(draw_buffer[1]), .done(done[1]),
                .tile_done(1'b1), .queue_has_space(1'b1));
  always #5 clk = ~clk;
  logic [167:0] list [1024];
  always @(posedge clk) for (int g = 0; g < 2; g++) tri_data[g] <= list[tri_index[g][9:0]];
  int file, n, clock = 0, f0, f2;
  logic [167:0] t;
  // the values just before every rising edge: what the flip-flops see
  always @(negedge clk) if (!rst) begin
    clock++;
    if (g0.current_state != g0.CLEAR && g0.current_state != g0.IDLE)
      $fdisplay(f0, "%0d %s x=%0d y=%0d in=%0d stored=%0d new=%0d we=%0d tri=%0d", clock, g0.current_state.name(), x[0], y[0], g0.is_inside, g0.stored_depth, g0.new_depth, we[0], tri_index[0]);
    if (g2.current_state != g2.IDLE)
      $fdisplay(f2, "%0d %s n=%0d x=%0d y=%0d tile=%0d,%0d we=%0d rgb=%03x in=%0d tti=%0d cnt=%0d stri=%0d tri=%0d s=%s", clock, g2.current_state.name(), g2.n, x[1], y[1], g2.tile_x, g2.tile_y, we[1], rgb[1],
                g2.is_inside, g2.tile_tri_index, g2.tile_list_count, g2.stored_tri_index, tri_index[1], g2.sort_gpu.current_state.name());
  end
  initial begin
    f0 = $fopen("basic.txt", "w"); f2 = $fopen("tile2.txt", "w");
    file = $fopen("small_2_plain.txt", "r");     // only its first picture
    if ($fscanf(file, "%d", n) != 1) $fatal(1, "no list");
    for (int i = 0; i < n; i++) if ($fscanf(file, "%h", t) == 1) list[i] = t;
    tri_count = 16'(n);
    repeat (3) @(negedge clk); rst = 0;
    @(negedge clk) go = 1; @(negedge clk) go = 0;
    fork
      begin @(posedge done[0]); end
      begin @(posedge done[1]); end
    join
    repeat (3) @(negedge clk);
    $finish;
  end
endmodule
