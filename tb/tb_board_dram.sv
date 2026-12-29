// Testbench for everything that goes on the FPGA, for the GPUs that have their pictures in the DRAM.
// (tb_board.sv is the one for the pictures in block RAM.) It plays the three things around it:
//   The DRAM is sim_dram.sv. It answers late, and it checks the rules of its two ports.
//   The CPU does exactly the writes that board/cube.cpp does on the real board. The Makefile runs
//   that program first, and it prints them to writes.txt. Before that it says where the DRAM is.
//   The monitor only sees the 10-bit codes that go down the cable. It turns them back into
//   pictures, and checks at every clock that it gets what a monitor expects.
// Afterwards scripts/check_board.py draws the same pictures in Python and compares them.
// No waveforms are saved, because this many clocks would make a huge file.
`timescale 1ns / 1ps

module tb_board_dram;
  parameter VERSION = 2;       // 0 = gpu_dram, 1 = tile_gpu, 2 = tile_gpu2. The Makefile sets it from GPU=...
  parameter DELAY   = 20;      // how many clocks the DRAM takes for an answer
  parameter RANDOM  = 0;       // 1 = the DRAM makes extra pauses

  // Two pictures, and the basic GPU also has its depth buffer there. Each of them takes 2 bytes for every pixel.
  localparam DRAM_BYTES = (VERSION == 0 ? 3 : 2) * 320*240*2;

  // 1. One signal for every port of the design
  logic        clk_gpu     = 0;
  logic        rst_gpu     = 1;
  logic        clk_pixel   = 0;
  logic        rst_pixel   = 1;
  logic        cpu_we      = 0;
  logic [15:0] cpu_addr    = 0;
  logic [31:0] cpu_data_in = 0;
  logic [31:0] cpu_data_out;
  logic [9:0]  red, green, blue;
  logic [3:0]  led;
  logic        dram_ready, dram_add_ready, burst_done, burst_last, queue1_ready, queue2_ready;
  logic [1:0]  burst_error;
  logic [63:0] burst_data, rdata, depth_rdata;
  logic [31:0] burst_addr, araddr, depth_araddr;
  logic [3:0]  burst_count, arlen;
  logic [7:0]  burst_bytes;
  logic        arvalid, arready, rvalid, depth_arvalid, depth_arready, depth_rvalid;

  // 2. The design being tested. The tile GPUs always write whole words, and they never read.
  if (VERSION == 0) begin : basic
    gpu_system_dram_basic dut (.*);
  end
  else begin : tiles
    gpu_system_dram #(.VERSION(VERSION)) dut (.*);
    assign burst_bytes   = 8'hFF;
    assign depth_arvalid = 0;
    assign depth_araddr  = 0;
  end

  //    And the pretend DRAM. The names on the left are the ones that the real DRAM's port has.
  sim_dram #(.BYTES(DRAM_BYTES), .DELAY(DELAY), .RANDOM(RANDOM)) dram (
    .clk_write(clk_gpu), .rst_write(rst_gpu), .clk_read(clk_pixel), .rst_read(rst_pixel),
    .awvalid(queue2_ready), .awready(dram_add_ready), .awaddr(burst_addr), .awlen(burst_count),
    .wvalid(queue1_ready), .wready(dram_ready), .wdata(burst_data), .wstrb(burst_bytes), .wlast(burst_last),
    .bvalid(burst_done), .bresp(burst_error), .*
  );

  // 3. The two clocks, as fast as on the board: 52.5 MHz and 25.2 MHz.
  //    Each reset is held for three clocks, and then let go.
  always #9.524  clk_gpu   = ~clk_gpu;
  always #19.841 clk_pixel = ~clk_pixel;

  initial begin
    repeat (3) @(negedge clk_gpu);
    rst_gpu = 0;
  end
  initial begin
    repeat (3) @(negedge clk_pixel);
    rst_pixel = 0;
  end

  // 4. How far the CPU and the monitor are
  int   started  = 0;    // pictures the CPU has started
  int   finished = 0;    // pictures the GPU has finished, as far as the CPU knows
  int   saved    = 0;    // pictures the monitor has seen from top to bottom
  logic found    = 0;    // the monitor has found the top left corner of the picture
  logic stopped  = 0;    // the CPU has told the design to stop using the DRAM, so the screen is dark blue
  int   x = 0, y = 0;    // where the monitor is. It counts the breaks too, so up to 799 and 524.

  // ---------------------------------------------------------------------- the CPU

  // 5. One write, and one read. The signals change on the falling edge, so they are steady when
  //    the design looks at them on the rising edge.
  task cpu_write(input logic [15:0] address, input logic [31:0] value);
    @(negedge clk_gpu);
    cpu_we = 1;  cpu_addr = address;  cpu_data_in = value;
    @(negedge clk_gpu);
    cpu_we = 0;
  endtask

  task cpu_read(input logic [15:0] address, output logic [31:0] value);
    @(negedge clk_gpu) cpu_addr = address;
    @(negedge clk_gpu) value = cpu_data_out;    // the answer comes one clock later
  endtask

  // 6. Wait until the GPU isn't busy, like wait() in board/gpu.hpp. Then check what it did.
  logic [31:0] busy, pictures, clocks;

  task wait_for_gpu();
    cpu_read(16'h8000, busy);
    while (busy !== 0) cpu_read(16'h8000, busy);

    cpu_read(16'h8008, pictures);
    if (pictures !== started)
      $fatal(1, "FAIL: register 0x8008 says %0d pictures are finished, but it should be %0d", pictures, started);

    if (finished != started) begin
      // The GPU has just swapped the two pictures. The monitor must be in the break between two
      // pictures now, or it shows the top of one and the bottom of the other. Python can't always
      // see that, because the top and bottom rows of our pictures are all black.
      if (y < 480)
        $fatal(1, "FAIL: the GPU swapped the pictures while the monitor was showing row %0d", y);
      finished = started;
      cpu_read(16'h800C, clocks);
      $display("Picture %0d took %0d clocks, including the wait for the monitor", finished - 1, clocks);
    end
  endtask

  task draw_without_monitor();
    cpu_write(16'h8000, 3);         // bit 0 starts the GPU, and bit 1 says "don't wait for the monitor"
    do cpu_read(16'h8000, busy); while (busy !== 0);
  endtask

  // 7. What the CPU does, from top to bottom
  int          writes_file;
  logic [15:0] address;
  logic [31:0] value;
  logic        new_picture = 1;
  int          writes, reads;

  initial begin
    writes_file = $fopen("writes.txt", "r");
    if (writes_file == 0) $fatal(1, "FAIL: there is no writes.txt. Start this with: make run TB=board GPU=tile_gpu2_dram");

    // On the board the monitor is already on when the program starts
    wait (found);

    cpu_read(16'h8010, value);
    if (value !== 32'h47505531) $fatal(1, "FAIL: register 0x8010 is %h, but it should be 47505531", value);

    // Without DRAM the GPU must not start, and nothing may go out to the DRAM
    cpu_write(16'h8000, 1);
    cpu_read(16'h8000, busy);
    if (busy !== 0) $fatal(1, "FAIL: the GPU started before it had any DRAM");
    if (dram.bursts_read != 0 || dram.bursts_written != 0 || dram.depth_reads != 0) $fatal(1, "FAIL: something used the DRAM before we said where it is");

    // Ask how much it needs, and say where that is
    cpu_read(16'h8014, value);
    if (value !== DRAM_BYTES) $fatal(1, "FAIL: register 0x8014 asks for %0d bytes, but it should be %0d", value, DRAM_BYTES);
    cpu_write(16'h8014, dram.START);

    // Writing to 0x8000 starts the GPU, so the write after that is the first one of a new picture
    while ($fscanf(writes_file, "%h %h", address, value) == 2) begin
      if (new_picture) wait_for_gpu();
      cpu_write(address, value);
      new_picture = (address == 16'h8000);
      if (new_picture) started = started + 1;
    end
    $fclose(writes_file);
    wait_for_gpu();

    // The last picture must appear on the monitor, and still be there the next time
    repeat (2) @(saved);
    $display("Simulation finished: the GPU drew %0d pictures, and the monitor saw %0d", finished, saved);

    // Now the monitor has seen enough. One more picture that doesn't wait for it, so SWAP only waits for the DRAM.
    // When the GPU says that it has finished, everything must be there: nothing may arrive after that.
    stopped = 1;
    dram.asleep = 0;
    writes = dram.bursts_written;
    reads  = dram.depth_reads;
    draw_without_monitor();
    cpu_read(16'h800C, clocks);
    writes = dram.bursts_written - writes;
    reads  = dram.depth_reads - reads;
    $display("Without waiting for the monitor a picture takes %0d clocks. It needs %0d writes and %0d reads.", clocks, writes, reads);
    if (VERSION != 0 && writes != 4800)
      $fatal(1, "FAIL: the GPU says it has finished, but only %0d of the 4800 rows are in the DRAM", writes);
    writes = dram.bursts_written;
    #50us;
    if (dram.bursts_written != writes)
      $fatal(1, "FAIL: the GPU said it had finished, but %0d writes came after that", dram.bursts_written - writes);
    cpu_read(16'h8018, value);
    if ((value & ~1) !== 4) $fatal(1, "FAIL: register 0x8018 is %h, but nothing was refused and no row was too late", value);

    // And one that the DRAM refuses. The CPU must hear about it.
    dram.refuse = 1;
    draw_without_monitor();
    cpu_read(16'h8018, value);
    if (!value[1]) $fatal(1, "FAIL: the DRAM has refused a whole picture, but bit 1 of register 0x8018 is 0");

    // Before another design gets loaded, the CPU tells this one to stop using the DRAM. Here some words are still
    // on their way at that moment, so the FPGA may only say "quiet" (bit 0) when they have arrived.
    wait (y == 100);
    dram.asleep = 1;
    #40us;
    cpu_write(16'h8014, 0);
    #100us;
    cpu_read(16'h8018, value);
    if (value[0]) $fatal(1, "FAIL: some words are still missing, but bit 0 of register 0x8018 says that everything is quiet");
    dram.asleep = 0;
    #100us;
    cpu_read(16'h8018, value);
    if (value !== 32'h00010007) $fatal(1, "FAIL: register 0x8018 is %h after stopping. It should be 00010007: quiet, a write was refused, two ports, and a row came too late", value);
    pictures = dram.bursts_read;
    #20ms;
    if (dram.bursts_read != pictures) $fatal(1, "FAIL: it still reads the DRAM after it was told to stop");
    $finish;
  end

  // ---------------------------------------------------------------------- the monitor

  // 8. How to read the codes. These are the rules of DVI 1.0, and HDMI still uses them.
  //    In the breaks around the picture there are only these four codes, for two bits each:
  localparam logic [9:0] SYNC_00 = 10'b1101010100, SYNC_01 = 10'b0010101011,
                         SYNC_10 = 10'b0101010100, SYNC_11 = 10'b1010101011;

  function logic is_sync(input logic [9:0] code);
    return code === SYNC_00 || code === SYNC_01 || code === SYNC_10 || code === SYNC_11;
  endfunction

  //    Any other code is 8 bits of colour. If bit 9 is 1, the lowest 8 bits were flipped, so flip
  //    them back. Then a colour bit is 1 if that bit is different from the one before it. If bit 8
  //    is 0 it's the other way round. The first bit has nothing before it, so it's just itself.
  function logic [7:0] decode(input logic [9:0] code);
    logic [7:0] bits, different;
    bits      = code[9] ? ~code[7:0] : code[7:0];
    different = bits ^ {bits[6:0], 1'b0};
    return code[8] ? different : {~different[7:1], different[0]};
  endfunction

  // 9. Look at one colour of one visible pixel: check its code, and decode it
  logic [7:0] decoded;

  task get_colour(input string name, input logic [9:0] code, inout int balance, output logic [3:0] colour);
    if (is_sync(code))
      $fatal(1, "FAIL: pixel (%0d, %0d) must be visible, but %s sends a sync code", x, y, name);
    decoded = decode(code);
    colour  = decoded[7:4];

    // Until the GPU has finished a picture, Icarus doesn't know the colours, so there is nothing
    // to check. If that happens later on, check_board.py finds it.
    if (!$isunknown(code)) begin
      // The design sends its 4 bits of colour twice, to make 8
      if (decoded[3:0] != decoded[7:4])
        $fatal(1, "FAIL: %s is %h at pixel (%0d, %0d), but both digits must be the same", name, decoded, x, y);

      // A colour code never changes between 0 and 1 more than 5 times. A sync code does it at least
      // 7 times, and that's how a real monitor finds out where a code starts.
      if ($countones(code[9:1] ^ code[8:0]) > 5)
        $fatal(1, "FAIL: %s sends %b at pixel (%0d, %0d), and that has too many changes", name, code, x, y);

      // The 1s and 0s of a row must balance. With the rules of DVI there are never more than 8 too many.
      balance = balance + 2*$countones(code) - 10;
      if (balance > 8 || balance < -8)
        $fatal(1, "FAIL: %s is out of balance at pixel (%0d, %0d): 1s minus 0s in this row is %0d", name, x, y, balance);
    end
  endtask

  // 10. Save a complete picture. Python also needs to know which one of the GPU's it should be, so
  //     save how many the GPU had finished when the monitor was at the top left corner.
  logic [11:0] screen [640*480];
  int          finished_at_corner;
  int          file;

  task save_screen();
    file = $fopen($sformatf("screen_%02d.hex", saved), "w");
    for (int i = 0; i < 640*480; i++) $fdisplay(file, "%h", screen[i]);
    $fclose(file);

    file = $fopen("screens.txt", saved == 0 ? "w" : "a");
    $fdisplay(file, "screen_%02d.hex %0d", saved, finished_at_corner);
    $fclose(file);
    saved = saved + 1;
  endtask

  // 11. The monitor itself. Every clock brings it one code for each colour.
  logic        after_vsync = 0;
  logic        hsync, vsync;
  logic [11:0] pixel;
  int          red_balance, green_balance, blue_balance;    // 1s minus 0s in this row so far

  always @(negedge clk_pixel) if (!rst_pixel) begin
    // Blue brings the two syncs in the breaks
    vsync = (blue === SYNC_10 || blue === SYNC_11);
    hsync = (blue === SYNC_01 || blue === SYNC_11);

    // A monitor that was just switched on doesn't know where it is. So it waits for vsync, and the
    // first visible pixel after that is the top left corner.
    if (!found) begin
      if (!is_sync(blue)) found = after_vsync;
      else if (!vsync) after_vsync = 1;
    end

    // From then on it knows what must come at every clock
    if (found) begin
      if (x < 640 && y < 480) begin
        if (x == 0 && y == 0) finished_at_corner = finished;
        if (x == 0) begin
          red_balance = 0;  green_balance = 0;  blue_balance = 0;
        end
        get_colour("red",   red,   red_balance,   pixel[11:8]);
        get_colour("green", green, green_balance, pixel[7:4]);
        get_colour("blue",  blue,  blue_balance,  pixel[3:0]);
        screen[y*640 + x] = pixel;
        if (x == 639 && y == 479 && !stopped) save_screen();
      end
      else begin
        if (!is_sync(blue) || red !== SYNC_00 || green !== SYNC_00)
          $fatal(1, "FAIL: (%0d, %0d) is in a break, so red and green must send %b and blue a sync code, but they send %b, %b and %b",
                 x, y, SYNC_00, red, green, blue);
        // hsync is low for 96 clocks, and that starts 16 clocks after the last pixel of a row
        if (hsync != !(x >= 640+16 && x < 640+16+96))
          $fatal(1, "FAIL: hsync is %b at (%0d, %0d), but it must be low exactly from x = 656 to 751", hsync, x, y);
        // vsync is low for 2 rows, and that starts 10 rows after the last visible one
        if (vsync != !(y >= 480+10 && y < 480+10+2))
          $fatal(1, "FAIL: vsync is %b at (%0d, %0d), but it must be low exactly in rows 490 and 491", vsync, x, y);
      end

      // On to the next clock: 800 for a row and 525 rows, with the breaks
      x = x + 1;
      if (x == 800) begin
        x = 0;
        y = (y == 524) ? 0 : y + 1;
      end
    end
  end

  // 12. Now and then the DRAM takes nothing for 8 microseconds, so the GPU has to wait for room
  always begin
    #90us if (!stopped) dram.asleep = 1;
    #8us  if (!stopped) dram.asleep = 0;
  end

  // 13. Safety net: give up if something never happens
  initial begin
    #((DELAY > 20 ? 5 : 1) * 400ms);   // a normal run takes about 120 ms
    $fatal(1, "FAIL: timed out. The GPU has finished %0d pictures, and the monitor has seen %0d", finished, saved);
  end

endmodule
