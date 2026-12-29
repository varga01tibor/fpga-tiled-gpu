// tile_gpu2 draws the second picture of a scene. This saves the picture, and how many triangles the sorter put
// into every tile's list. tiles.py makes Figure 4 from it. simulate.sh runs it.
`timescale 1ns / 1ps
module tb_pics;
  localparam int WIDTH = 320, HEIGHT = 240;
  logic clk = 0, rst = 1, go = 0, vblank = 1, we, draw_buffer, done;
  logic [15:0] tri_count = 0, tri_index;
  logic [167:0] tri_data, t;
  logic signed [9:0] x, y;
  logic [11:0] rgb;
  tile_gpu2 g (.clk, .rst, .go, .tri_count, .vblank, .tri_index, .tri_data, .flush_we(we), .x, .y, .rgb_out(rgb), .draw_buffer, .done,
               .tile_done(1'b1), .queue_has_space(1'b1));
  always #5 clk = ~clk;
  logic [167:0] list [1024];
  logic [11:0] fb [2][WIDTH*HEIGHT];
  always @(posedge clk) begin tri_data <= list[tri_index[9:0]]; if (we && !rst) fb[draw_buffer][y*WIDTH + x] <= rgb; end
  string name; int file, n;
  initial begin
    if (!$value$plusargs("scene=%s", name)) $fatal(1, "no scene");
    file = $fopen({name, ".txt"}, "r");
    repeat (2) begin           // the first list gets overwritten by the second one
      if ($fscanf(file, "%d", n) != 1) $fatal(1, "no triangle list");
      for (int i = 0; i < n; i++) if ($fscanf(file, "%h", t) == 1) list[i] = t;
    end
    $fclose(file);
    tri_count = 16'(n);
    repeat (3) @(negedge clk); rst = 0; @(negedge clk) go = 1; @(negedge clk) go = 0;
    @(posedge done); @(negedge clk);
    file = $fopen({name, ".hex"}, "w"); for (int i = 0; i < WIDTH*HEIGHT; i++) $fdisplay(file, "%03x", fb[!draw_buffer][i]); $fclose(file);
    file = $fopen({name, ".counts"}, "w"); for (int i = 0; i < 300; i++) $fdisplay(file, "%0d", g.sort_gpu.count[i]); $fclose(file);
    $finish;
  end
endmodule
