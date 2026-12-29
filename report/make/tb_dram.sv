// The three versions with their pictures in the DRAM draw the same triangle lists at the same time. After every picture
// it compares them with the picture that the basic version draws in block RAM, and prints one line for each version.
// README.md in this folder says what the columns are. simulate.sh runs it: ./sim +scene=big_70_text reads big_70_text.txt.
// For the timing diagram (Figure 5) it also writes down what the basic version does with its first triangle.
`timescale 1ns / 1ps
module tb_dram;
  // So many clocks the pretend DRAM (tb/sim_dram.sv) takes until it answers. With 14, the GPU waits 15 clocks for every
  // depth, like on the board: that's what the times in measured_dram.txt come down to (report_numbers.py works it out).
  parameter int DELAY = 14;
  localparam int WIDTH = 320, HEIGHT = 240, PIXELS = WIDTH*HEIGHT, BYTES = PIXELS*2;
  localparam logic [31:0] START = 32'h1000_0000;
  logic clk = 0, rst = 1, go = 0, vblank = 1;
  logic [15:0] tri_count = 0;
  logic [15:0] tri_index [4];
  logic [167:0] tri_data [4];
  logic we [4];
  logic signed [9:0] x [4], y [4];
  logic [11:0] rgb [4];
  logic draw_buffer [4], done [4];

  // what goes between the GPUs, their writers and their DRAMs: 0 = basic, 1 = tiles, 2 = tiles and sorter
  logic [31:0] awaddr [3], araddr;
  logic [63:0] wdata [3], rdata;
  logic [7:0]  wstrb [3];
  logic [3:0]  awlen [3];
  logic        awvalid [3], awready [3], wvalid [3], wready [3], wlast [3], bvalid [3], written [3], space [3];
  logic        arvalid, arready, rvalid, to_depth, clearing;
  logic [15:0] new_depth;

  gpu_dram  g0 (.clk, .rst, .go, .tri_count, .vblank, .tri_index(tri_index[0]), .tri_data(tri_data[0]), .we(we[0]),
                .x(x[0]), .y(y[0]), .rgb(rgb[0]), .draw_buffer(draw_buffer[0]), .done(done[0]), .new_depth, .to_depth, .clearing,
                .tile_done(written[0]), .queue_has_space(space[0]), .depth_start_add(START + 2*BYTES),
                .depth_arvalid(arvalid), .depth_araddr(araddr), .depth_arready(arready), .depth_rvalid(rvalid), .depth_rdata(rdata));
  tile_gpu  g1 (.clk, .rst, .go, .tri_count, .vblank, .tri_index(tri_index[1]), .tri_data(tri_data[1]), .flush_we(we[1]),
                .x(x[1]), .y(y[1]), .rgb_out(rgb[1]), .draw_buffer(draw_buffer[1]), .done(done[1]),
                .tile_done(written[1]), .queue_has_space(space[1]));
  tile_gpu2 g2 (.clk, .rst, .go, .tri_count, .vblank, .tri_index(tri_index[2]), .tri_data(tri_data[2]), .flush_we(we[2]),
                .x(x[2]), .y(y[2]), .rgb_out(rgb[2]), .draw_buffer(draw_buffer[2]), .done(done[2]),
                .tile_done(written[2]), .queue_has_space(space[2]));
  gpu     block (.clk, .rst, .go, .tri_count, .vblank, .tri_index(tri_index[3]), .tri_data(tri_data[3]), .we(we[3]),
                .x(x[3]), .y(y[3]), .rgb(rgb[3]), .draw_buffer(draw_buffer[3]), .done(done[3]));

  dram_writer_basic w0 (.clk, .rst, .buffer_start_add(START + (draw_buffer[0] ? BYTES : 0)), .depth_start_add(START + 2*BYTES),
                        .we(we[0]), .to_depth, .clearing, .x(x[0]), .y(y[0]), .rgb(rgb[0]), .new_depth, .tile_done(written[0]), .queue_has_space(space[0]),
                        .dram_ready(wready[0]), .dram_add_ready(awready[0]), .burst_done(bvalid[0]), .burst_data(wdata[0]), .burst_bytes(wstrb[0]),
                        .burst_addr(awaddr[0]), .burst_last(wlast[0]), .queue1_ready(wvalid[0]), .queue2_ready(awvalid[0]), .burst_count(awlen[0]));
  for (genvar g = 1; g < 3; g++) begin : writers
    dram_writer w (.clk, .rst, .buffer_start_add(START + (draw_buffer[g] ? BYTES : 0)), .flush_we(we[g]), .x(x[g]), .y(y[g]), .rgb(rgb[g]),
                   .tile_done(written[g]), .queue_has_space(space[g]), .dram_ready(wready[g]), .dram_add_ready(awready[g]), .burst_done(bvalid[g]),
                   .burst_data(wdata[g]), .burst_addr(awaddr[g]), .burst_last(wlast[g]), .queue1_ready(wvalid[g]), .queue2_ready(awvalid[g]), .burst_count(awlen[g]));
    assign wstrb[g] = 8'hFF;
  end
  for (genvar g = 0; g < 3; g++) begin : drams
    logic answer_ready, answer; logic [63:0] word;
    sim_dram #(.START(START), .BYTES(3*BYTES), .DELAY(DELAY)) dram (.clk_write(clk), .rst_write(rst), .clk_read(clk), .rst_read(rst),
      .awvalid(awvalid[g]), .awaddr(awaddr[g]), .awlen(awlen[g]), .awready(awready[g]), .wvalid(wvalid[g]), .wdata(wdata[g]), .wstrb(wstrb[g]),
      .wlast(wlast[g]), .wready(wready[g]), .bvalid(bvalid[g]), .bresp(),
      .depth_arvalid(g == 0 && arvalid), .depth_araddr(araddr), .depth_arready(answer_ready), .depth_rvalid(answer), .depth_rdata(word),
      .arvalid(1'b0), .araddr(32'd0), .arlen(4'd0), .arready(), .rvalid(), .rdata());     // nobody looks at the pictures here
  end
  assign arready = drams[0].answer_ready;  assign rvalid = drams[0].answer;  assign rdata = drams[0].word;
  always #5 clk = ~clk;

  logic [167:0] list [65536];
  logic [11:0] fb [2][PIXELS];                     // the block RAM pictures
  always @(posedge clk) begin
    for (int g = 0; g < 4; g++) tri_data[g] <= list[tri_index[g]];
    if (we[3] && !rst) fb[draw_buffer[3]][y[3]*WIDTH + x[3]] <= rgb[3];
  end

  // what goes to the DRAM: bursts (one address each) and words of 64 bits. And how many clocks the GPUs wait for it: the
  // basic version for the depths that it reads, and all of them until what they wrote has arrived or there's space again
  int clocks [4], bursts [3], words [3], reads, wait_depth, wait_write [3];
  always @(posedge clk) if (!rst) begin
    for (int g = 0; g < 3; g++) begin
      if (awvalid[g] && awready[g]) bursts[g]++;
      if (wvalid[g] && wready[g]) words[g]++;
    end
    if (arvalid && arready) reads++;
    if (g0.current_state == g0.WAIT || (arvalid && !arready)) wait_depth++;
    if ((g0.current_state == g0.FETCH && g0.tri_index != tri_count && !written[0]) || (g0.current_state == g0.SWAP && !written[0]) || (!space[0] &&
        (g0.current_state inside {g0.CLEAR, g0.COLOUR} || (g0.current_state == g0.DEPTH && g0.is_nearer)))) wait_write[0]++;
    if ((g1.current_state == g1.FLUSH && !space[1]) || (g1.current_state == g1.SWAP && !written[1])) wait_write[1]++;
    if ((g2.current_state == g2.FLUSH && !space[2]) || (g2.current_state == g2.SWAP && !written[2])) wait_write[2]++;
    if ((g1.current_state == g1.FLUSH && !space[1]) || (g2.current_state == g2.FLUSH && !space[2])) flush_waited++;
  end

  // every clock of the first triangle, with the depths in block RAM (B) and in the DRAM (D)
  int trace = 0, clock = 0;
  always @(posedge clk) if (trace != 0) begin
    clock++;
    if (tri_index[3] == 1 && block.current_state inside {block.TEST, block.DEPTH})
      $fdisplay(trace, "B %0d %s x=%0d y=%0d we=%0d", clock, block.current_state.name(), x[3], y[3], we[3]);
    if (tri_index[0] == 1 && g0.current_state inside {g0.TEST, g0.WAIT, g0.DEPTH, g0.COLOUR})
      $fdisplay(trace, "D %0d %s x=%0d y=%0d we=%0d", clock, g0.current_state.name(), x[0], y[0], we[0]);
  end

  function automatic logic [11:0] shown(input int g, input int i);   // a pixel of the finished picture
    logic [63:0] w;
    int at = (draw_buffer[g] ? 0 : PIXELS/4) + i/4;
    w = g == 0 ? drams[0].dram.mem[at] : g == 1 ? drams[1].dram.mem[at] : drams[2].dram.mem[at];
    return w[16*(i%4) +: 12];
  endfunction

  string name;
  int file, n, picture = 0, wrong [3], flush_waited = 0;
  logic finished [4];
  logic [167:0] t;
  initial begin
    if (!$value$plusargs("scene=%s", name)) $fatal(1, "no scene");
    file = $fopen({name, ".txt"}, "r");
    if (file == 0) $fatal(1, "no file for %s", name);
    if (name == "small_2_text") trace = $fopen("depths.txt", "w");
    repeat (3) @(negedge clk);
    rst = 0;
    while ($fscanf(file, "%d", n) == 1) begin
      for (int i = 0; i < n; i++) if ($fscanf(file, "%h", t) == 1) list[i] = t;
      tri_count = 16'(n);
      for (int g = 0; g < 4; g++) begin clocks[g] = 1; finished[g] = 0; end
      for (int g = 0; g < 3; g++) begin bursts[g] = 0; words[g] = 0; wrong[g] = 0; wait_write[g] = 0; end
      reads = 0; wait_depth = 0;
      @(negedge clk) go = 1;
      @(negedge clk) go = 0;
      while (!finished[0] || !finished[1] || !finished[2] || !finished[3]) begin
        @(negedge clk);
        for (int g = 0; g < 4; g++) if (!finished[g]) begin
          clocks[g]++;
          finished[g] = done[g];
          if (clocks[g] > 60_000_000) $fatal(1, "timeout");
        end
      end
      for (int g = 0; g < 3; g++)
        for (int i = 0; i < PIXELS; i++) if (shown(g, i) !== fb[!draw_buffer[3]][i]) wrong[g]++;
      for (int g = 0; g < 3; g++)
        $display("R %s %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d", name, picture, n, g, clocks[g], bursts[g], words[g], g == 0 ? reads : 0,
                 g == 0 ? wait_depth : 0, wait_write[g], wrong[g]);
      picture++;
      trace = 0;                                   // only the first picture
    end
    if (flush_waited != 0) $display("FLUSH had to wait %0d clocks", flush_waited);
    $finish;
  end
endmodule
