// A pretend DRAM, only for simulations. It has two ports, like the two that we use on the real chip.
// The GPU writes to the first one, and the monitor's picture comes out of the second one. The basic GPU
// also reads its depth buffer through the first one. It's slow like the real DRAM, and it stops the
// simulation when somebody breaks a rule.
module sim_dram #(
  parameter START  = 32'h1000_0000,     // the address where our piece of the DRAM starts
  parameter BYTES  = 2*320*240*2,       // how big it is. Two pictures have 2 bytes for every pixel.
  parameter DELAY  = 20,                // how many clocks an answer takes
  parameter RANDOM = 0                  // 1 = extra pauses at random times
) (
  // the first port, for writing
  input  logic        clk_write, rst_write,
  input  logic        awvalid,
  input  logic [31:0] awaddr,
  input  logic [3:0]  awlen,
  output logic        awready = 0,
  input  logic        wvalid,
  input  logic [63:0] wdata,
  input  logic [7:0]  wstrb,            // which of the 8 bytes get written
  input  logic        wlast,
  output logic        wready = 0,
  output logic        bvalid = 0,
  output logic [1:0]  bresp,
  // the first port can also read, one word at a time
  input  logic        depth_arvalid,
  input  logic [31:0] depth_araddr,
  output logic        depth_arready = 0,
  output logic        depth_rvalid = 0,
  output logic [63:0] depth_rdata,
  // the second port, for reading
  input  logic        clk_read, rst_read,
  input  logic        arvalid,
  input  logic [31:0] araddr,
  input  logic [3:0]  arlen,
  output logic        arready = 0,
  output logic        rvalid = 0,
  output logic [63:0] rdata
);
  localparam MOST = 8;                  // so many bursts can wait at each port

  logic [63:0] mem [BYTES/8];
  int bursts_written = 0, bursts_read = 0, depth_reads = 0;     // for the testbench
  logic asleep = 0;                                 // the testbench can set this, and then nothing happens here
  logic refuse = 0;                                 // and this, and then every row that comes is refused

  assign bresp = refuse ? 2 : 0;                    // 0 = fine

  // Like the real one after switching it on: full of nonsense
  initial for (int i = 0; i < BYTES/8; i++) mem[i] = {$urandom, $urandom};

  function automatic logic pause();
    return asleep || (RANDOM != 0 && $urandom_range(0, 2) == 0);
  endfunction

  // The rules for every request, and then the place of its first word in mem
  function automatic int place(input logic [31:0] address, input int words);
    if (address[2:0] != 0) $fatal(1, "FAIL: address %h isn't a multiple of 8", address);
    if (address < START || address + 8*words > START + BYTES)
      $fatal(1, "FAIL: %0d words at %h are outside our piece of the DRAM", words, address);
    if (32'(address[11:0]) + 8*words > 4096)
      $fatal(1, "FAIL: %0d words at %h go over a 4 KB border, and the DRAM's port forbids that", words, address);
    return int'((address - START) >> 3);
  endfunction

  // ------------------------------------------------------------ writing
  // Addresses and words wait here until all words of a burst have come. Then the burst waits for its
  // answer, and only when the answer goes out, the words are in the memory. That's the latest moment
  // that the real DRAM allows, so a picture that's shown too early will have old pixels in it.
  int          waiting_place [$], waiting_words [$];
  logic [72:0] waiting_data  [$];                   // wstrb, wlast and then the word
  int          done_place [$], done_words [$], done_at [$];
  logic [71:0] done_data  [$];                      // wstrb and the word
  int          now_write = 0, put, count, extra;
  logic [72:0] one;
  logic [71:0] word;

  logic        aw_held = 0, w_held = 0;             // a request that wasn't taken must stay as it is
  logic [35:0] old_aw;
  logic [72:0] old_w;

  always @(posedge clk_write) if (!rst_write) begin
    now_write = now_write + 1;

    if (aw_held && (awvalid !== 1 || {awaddr, awlen} !== old_aw)) $fatal(1, "FAIL: a write's address changed before it was taken");
    if (w_held && (wvalid !== 1 || {wstrb, wlast, wdata} !== old_w)) $fatal(1, "FAIL: a word changed before it was taken");
    aw_held <= (awvalid === 1) && !awready;  old_aw <= {awaddr, awlen};
    w_held  <= (wvalid === 1) && !wready;    old_w  <= {wstrb, wlast, wdata};

    if (awvalid === 1 && awready) begin
      waiting_place.push_back(place(awaddr, awlen + 1));
      waiting_words.push_back(awlen + 1);
    end
    if (wvalid === 1 && wready) waiting_data.push_back({wstrb, wlast, wdata});

    // Is a whole burst here?
    if (waiting_words.size() != 0 && waiting_data.size() >= waiting_words[0]) begin
      count = waiting_words.pop_front();
      for (int i = 0; i < count; i++) begin
        one = waiting_data.pop_front();
        if (one[64] !== (i == count-1)) $fatal(1, "FAIL: wlast is %b at word %0d of a burst with %0d words", one[64], i, count);
        done_data.push_back({one[72:65], one[63:0]});
      end
      done_place.push_back(waiting_place.pop_front());
      done_words.push_back(count);
      extra = (RANDOM != 0) ? $urandom_range(0, 30) : 0;
      done_at.push_back(now_write + DELAY + extra);
    end

    // Is an answer due?
    bvalid <= 0;
    if (done_at.size() != 0 && done_at[0] <= now_write && !pause()) begin
      put   = done_place.pop_front();
      count = done_words.pop_front();
      extra = done_at.pop_front();
      for (int i = 0; i < count; i++) begin
        word = done_data.pop_front();
        for (int b = 0; b < 8; b++) if (word[64 + b]) mem[put + i][8*b +: 8] = word[8*b +: 8];
      end
      bvalid <= 1;
      bursts_written = bursts_written + 1;
    end

    awready <= (waiting_words.size() + done_words.size() < MOST) && !pause();
    wready  <= (waiting_data.size() < 32) && !pause();
  end

  // ------------------------------------------------------------ reading at the first port
  // A read gets what's in the memory when its request is taken. So it can overtake a write that's still
  // on its way, and then it gets the old value. The real DRAM does that too.
  logic [63:0] depth_answers [$];
  int          depth_answer_at [$];
  int          depth_wait, extra_depth;
  logic        depth_held = 0;
  logic [31:0] old_depth;

  always @(posedge clk_write) if (!rst_write) begin
    if (depth_held && (depth_arvalid !== 1 || depth_araddr !== old_depth)) $fatal(1, "FAIL: a depth's address changed before it was taken");
    depth_held <= (depth_arvalid === 1) && !depth_arready;  old_depth <= depth_araddr;

    if (depth_arvalid === 1 && depth_arready) begin
      extra_depth = (RANDOM != 0) ? $urandom_range(0, 30) : 0;
      depth_answers.push_back(mem[place(depth_araddr, 1)]);
      depth_answer_at.push_back(now_write + DELAY + extra_depth);
      depth_reads = depth_reads + 1;
    end

    depth_rvalid <= 0;
    if (depth_answers.size() != 0 && depth_answer_at[0] <= now_write && !pause()) begin
      depth_rvalid <= 1;
      depth_rdata  <= depth_answers.pop_front();
      depth_wait    = depth_answer_at.pop_front();
    end

    depth_arready <= (depth_answers.size() < MOST) && !pause();
  end

  // ------------------------------------------------------------ reading at the second port
  logic [63:0] answers [$];
  int          answer_at [$];
  int          now_read = 0, get, wait_for, extra_read;

  logic        ar_held = 0;
  logic [35:0] old_ar;

  always @(posedge clk_read) if (!rst_read) begin
    now_read = now_read + 1;

    if (ar_held && (arvalid !== 1 || {araddr, arlen} !== old_ar)) $fatal(1, "FAIL: a read's address changed before it was taken");
    ar_held <= (arvalid === 1) && !arready;  old_ar <= {araddr, arlen};

    if (arvalid === 1 && arready) begin
      get   = place(araddr, arlen + 1);
      extra_read = (RANDOM != 0) ? $urandom_range(0, 30) : 0;
      for (int i = 0; i <= arlen; i++) begin
        answers.push_back(mem[get + i]);
        answer_at.push_back(now_read + DELAY + extra_read + i);
      end
      bursts_read = bursts_read + 1;
    end

    rvalid <= 0;
    if (answers.size() != 0 && answer_at[0] <= now_read && !pause()) begin
      rvalid   <= 1;
      rdata    <= answers.pop_front();
      wait_for = answer_at.pop_front();
    end

    arready <= (answers.size() < 16*MOST) && !pause();
  end

endmodule
