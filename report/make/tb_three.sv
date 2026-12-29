// All three versions draw the same triangle lists at the same time. After every picture it compares the three
// pictures, and prints one line for each version. README.md in this folder says what the columns are.
// simulate.sh runs it: ./sim +scene=big_70_text reads the lists in big_70_text.txt.
`timescale 1ns / 1ps
module tb_three;
  localparam int WIDTH = 320, HEIGHT = 240;
  logic clk = 0, rst = 1, go = 0, vblank = 1;
  logic [15:0] tri_count = 0;
  logic [15:0] tri_index [3];
  logic [167:0] tri_data [3];
  logic we [3];
  logic signed [9:0] x [3], y [3];
  logic [11:0] rgb [3];
  logic draw_buffer [3], done [3];

  gpu       g0 (.clk, .rst, .go, .tri_count, .vblank, .tri_index(tri_index[0]), .tri_data(tri_data[0]), .we(we[0]),
                .x(x[0]), .y(y[0]), .rgb(rgb[0]), .draw_buffer(draw_buffer[0]), .done(done[0]));
  tile_gpu  g1 (.clk, .rst, .go, .tri_count, .vblank, .tri_index(tri_index[1]), .tri_data(tri_data[1]), .flush_we(we[1]),
                .x(x[1]), .y(y[1]), .rgb_out(rgb[1]), .draw_buffer(draw_buffer[1]), .done(done[1]),
                .tile_done(1'b1), .queue_has_space(1'b1));
  tile_gpu2 g2 (.clk, .rst, .go, .tri_count, .vblank, .tri_index(tri_index[2]), .tri_data(tri_data[2]), .flush_we(we[2]),
                .x(x[2]), .y(y[2]), .rgb_out(rgb[2]), .draw_buffer(draw_buffer[2]), .done(done[2]),
                .tile_done(1'b1), .queue_has_space(1'b1));
  always #5 clk = ~clk;

  logic [167:0] list [65536];
  logic [11:0] fb [3][2][WIDTH*HEIGHT];
  always @(posedge clk)
    for (int g = 0; g < 3; g++) begin
      tri_data[g] <= list[tri_index[g]];
      if (we[g] && !rst) begin
        if (x[g] < 0 || x[g] >= WIDTH || y[g] < 0 || y[g] >= HEIGHT) $fatal(1, "off the screen: GPU %0d (%0d, %0d)", g, x[g], y[g]);
        fb[g][draw_buffer[g]][y[g]*WIDTH + x[g]] <= rgb[g];
      end
    end

  // What goes to and from the big memories: colours, depths of the full-screen depth buffer, and triangles
  int clocks [3], colours [3], depths [3], triangles [3];
  int st [3][5];     // clocks in each state: 0 clear, 1 fetch and setup, 2 test and depth, 3 flush, 4 sorting
  int longest;
  always @(posedge clk) if (!rst) begin
    if (g0.current_state == g0.DEPTH) depths[0]++;
    if (we[0]) begin depths[0]++; colours[0]++; end
    if (we[1]) colours[1]++;
    if (we[2]) colours[2]++;
    if (g0.current_state == g0.FETCH) triangles[0]++;
    if (g1.current_state == g1.FETCH) triangles[1]++;
    if (g2.current_state == g2.FETCH || g2.sort_gpu.current_state == g2.sort_gpu.FETCH) triangles[2]++;
    case (g0.current_state) g0.CLEAR: st[0][0]++; g0.FETCH, g0.SETUP: st[0][1]++; g0.TEST, g0.DEPTH: st[0][2]++; default:; endcase
    case (g1.current_state) g1.CLEAR: st[1][0]++; g1.FETCH, g1.SETUP: st[1][1]++; g1.TEST, g1.DEPTH: st[1][2]++; g1.FLUSH: st[1][3]++; default:; endcase
    case (g2.current_state) g2.CLEAR: st[2][0]++; g2.FETCH, g2.SETUP: st[2][1]++; g2.TEST, g2.DEPTH: st[2][2]++; g2.FLUSH: st[2][3]++; g2.SORTING: st[2][4]++; default:; endcase
    if (g2.current_state == g2.FETCH && int'(g2.tile_list_count) > longest) longest = int'(g2.tile_list_count);
  end

  string name;
  int file, n, picture = 0, wrong1, wrong2;
  logic finished [3];
  logic [167:0] t;
  initial begin
    if (!$value$plusargs("scene=%s", name)) $fatal(1, "no scene");
    file = $fopen({name, ".txt"}, "r");
    if (file == 0) $fatal(1, "no file for %s", name);
    repeat (3) @(negedge clk);
    rst = 0;
    while ($fscanf(file, "%d", n) == 1) begin
      for (int i = 0; i < n; i++) if ($fscanf(file, "%h", t) == 1) list[i] = t;
      tri_count = 16'(n);
      longest = 0;
      for (int g = 0; g < 3; g++) begin
        clocks[g] = 1; finished[g] = 0; colours[g] = 0; depths[g] = 0; triangles[g] = 0;
        for (int s = 0; s < 5; s++) st[g][s] = 0;
      end
      @(negedge clk) go = 1;
      @(negedge clk) go = 0;
      while (!finished[0] || !finished[1] || !finished[2]) begin
        @(negedge clk);
        for (int g = 0; g < 3; g++) if (!finished[g]) begin
          clocks[g]++;
          finished[g] = done[g];
          if (clocks[g] > 20_000_000) $fatal(1, "timeout");
        end
      end
      wrong1 = 0; wrong2 = 0;
      for (int i = 0; i < WIDTH*HEIGHT; i++) begin
        if (fb[1][!draw_buffer[1]][i] !== fb[0][!draw_buffer[0]][i]) wrong1++;
        if (fb[2][!draw_buffer[2]][i] !== fb[0][!draw_buffer[0]][i]) wrong2++;
      end
      for (int g = 0; g < 3; g++)
        $display("R %s %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d", name, picture, n, g, clocks[g], colours[g], depths[g], triangles[g],
                 st[g][0], st[g][1], st[g][2], st[g][3], st[g][4], g == 0 ? 0 : g == 1 ? wrong1 : wrong2, longest);
      picture++;
    end
    $finish;
  end
endmodule
