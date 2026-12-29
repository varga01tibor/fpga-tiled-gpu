// Testbench that compares two versions: gpu.sv (basic) and tile_gpu.sv (tiles). Both get the same
// triangle list on the same clock. It checks that they draw the same picture, and counts how
// many clocks each one takes and how many trips it makes to the big memory.
//
// A trip is one colour, one depth or one triangle going to or from the big memory. That's where
// everything that's too large for the chip has to be: the framebuffers, the basic one's depth buffer
// and the triangle list. The tile GPU's two small memories are inside the chip, so they're free.
//
// scripts/make_compare.py writes the triangle lists first. Afterwards scripts/check_compare.py
// checks the pictures and the counts, and scripts/video_compare.py makes the video.
`timescale 1ns / 1ps

module tb_compare;

  // 1. Settings
  localparam int WIDTH  = 320;
  localparam int HEIGHT = 240;
  localparam int SLOW   = 60;   // this frame is also saved write by write, for the slow motion

  // 2. The signals both GPUs share
  logic               clk = 0;
  logic               rst = 1;
  logic               go  = 0;
  logic [15:0]        tri_count = 0;
  logic               vblank = 1;   // always ready to swap, so no clocks are spent waiting

  // 3. The signals each GPU has for itself: number 0 is the basic one and number 1 is the tile GPU
  logic [15:0]        tri_index   [2];
  logic [167:0]       tri_data    [2];
  logic               we          [2];
  logic signed [9:0]  x           [2];
  logic signed [9:0]  y           [2];
  logic        [11:0] rgb         [2];
  logic               draw_buffer [2];
  logic               done        [2];

  // 4. The two GPUs
  gpu #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) basic (
    .clk, .rst, .go, .tri_count, .vblank,
    .tri_index(tri_index[0]), .tri_data(tri_data[0]), .we(we[0]), .x(x[0]), .y(y[0]),
    .rgb(rgb[0]), .draw_buffer(draw_buffer[0]), .done(done[0])
  );
  tile_gpu #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) tiles (
    .clk, .rst, .go, .tri_count, .vblank,
    .tri_index(tri_index[1]), .tri_data(tri_data[1]), .flush_we(we[1]), .x(x[1]), .y(y[1]),
    .rgb_out(rgb[1]), .draw_buffer(draw_buffer[1]), .done(done[1]),
    .tile_done(1'b1), .queue_has_space(1'b1)   // the framebuffers here always have room
  );

  // 5. Clock: flips every 5 ns, so one cycle takes 10 ns (100 MHz)
  always #5 clk = ~clk;

  // 6. The big memory: the triangle list, which both GPUs read, and two framebuffers for each
  logic [167:0] list [65536];
  logic [11:0]  framebuffer [2][2][WIDTH*HEIGHT];   // which GPU, which of its two buffers, which pixel

  always @(posedge clk)
    for (int g = 0; g < 2; g++) begin
      tri_data[g] <= list[tri_index[g]];
      if (we[g] && !rst) begin
        if (x[g] < 0 || x[g] >= WIDTH || y[g] < 0 || y[g] >= HEIGHT)
          $fatal(1, "FAIL: GPU %0d wrote to pixel (%0d, %0d), which is off the screen", g, x[g], y[g]);
        framebuffer[g][draw_buffer[g]][y[g]*WIDTH + x[g]] <= rgb[g];
      end
    end

  // 7. Count the trips
  int frame = 0;
  int clocks [2], colours [2], depths [2], triangles [2];
  int slow_file [2];

  always @(posedge clk)
    if (!rst) begin
      // The basic one reads a stored depth for every pixel it compares, and always writes a colour and a
      // depth together, in Clear as well
      if (basic.current_state == basic.DEPTH) depths[0]++;
      if (we[0]) begin
        depths[0]++;
        colours[0]++;
      end
      // The tile GPU only sends out finished colours
      if (we[1]) colours[1]++;
      // Both read one triangle in every Fetch
      if (basic.current_state == basic.FETCH) triangles[0]++;
      if (tiles.current_state == tiles.FETCH) triangles[1]++;

      // For the slow motion: every pixel that's written, and the counts at that moment
      for (int g = 0; g < 2; g++)
        if (we[g] && frame == SLOW)
          $fdisplay(slow_file[g], "%0d %0d %0d %0d %0d %0d", clocks[g], colours[g], depths[g],
                    triangles[g], y[g]*WIDTH + x[g], rgb[g]);
    end

  // 8. The video, one frame per lap of the loop
  int           file, trips_file;
  logic         finished [2];
  logic [167:0] triangle;

  initial begin
    trips_file   = $fopen("trips.txt", "w");
    slow_file[0] = $fopen("slow_0.txt", "w");
    slow_file[1] = $fopen("slow_1.txt", "w");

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

      // Start both GPUs, then count each one's clocks until it's done
      for (int g = 0; g < 2; g++) begin
        clocks[g] = 1;  finished[g] = 0;
        colours[g] = 0;  depths[g] = 0;  triangles[g] = 0;
      end
      @(negedge clk) go = 1;
      @(negedge clk) go = 0;
      while (!finished[0] || !finished[1]) begin
        @(negedge clk);
        for (int g = 0; g < 2; g++)
          if (!finished[g]) begin
            clocks[g]++;
            finished[g] = done[g];
            if (clocks[g] > 5_000_000) $fatal(1, "FAIL: GPU %0d timed out on frame %0d", g, frame);
          end
      end
      for (int g = 0; g < 2; g++)
        $fdisplay(trips_file, "%0d %0d %0d %0d %0d %0d", frame, g, clocks[g], colours[g], depths[g], triangles[g]);

      // The two pictures must be the same, so save just one. Each finished picture is in the buffer
      // that its GPU isn't drawing into any more.
      file = $fopen($sformatf("frame_%04d.hex", frame), "w");
      for (int i = 0; i < WIDTH*HEIGHT; i++) begin
        if (framebuffer[1][!draw_buffer[1]][i] !== framebuffer[0][!draw_buffer[0]][i])
          $fatal(1, "FAIL: the pictures differ in frame %0d, at pixel (%0d, %0d)", frame, i % WIDTH, i / WIDTH);
        $fdisplay(file, "%h", framebuffer[0][!draw_buffer[0]][i]);
      end
      $fclose(file);

      frame = frame + 1;
      if (frame % 60 == 0) $display("%0d frames drawn", frame);
    end

    $fclose(trips_file);
    $fclose(slow_file[0]);
    $fclose(slow_file[1]);
    $display("Simulation finished: %0d frames, drawn the same by both GPUs", frame);
    $finish;
  end

endmodule
