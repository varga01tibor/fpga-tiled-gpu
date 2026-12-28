// A pretend DRAM, only for simulations. It has the same AXI port as the real one, and it behaves
// like it too: an answer takes a while, and a write isn't in the memory until its answer comes back.
// It also stops the simulation when somebody breaks a rule of AXI.
module sim_dram #(
  parameter START       = 32'h1230_0000,   // where our piece starts, and how big it is
  parameter BYTES       = 1 << 20,
  parameter READ_DELAY  = 16,              // clocks from an address to its first word
  parameter WRITE_DELAY = 16,              // clocks from the last word of a burst to its answer
  parameter RANDOM      = 0                // 1 = extra pauses at random times, everywhere
) (
  input  logic        clk, rst,
  input  logic        arvalid, arid,
  input  logic [31:0] araddr,
  input  logic [3:0]  arlen,
  output logic        arready,
  output logic        rvalid, rid, rlast,
  output logic [63:0] rdata,
  output logic [1:0]  rresp,
  input  logic        awvalid,
  input  logic [31:0] awaddr,
  input  logic [3:0]  awlen,
  output logic        awready,
  input  logic        wvalid, wlast,
  input  logic [63:0] wdata,
  input  logic [7:0]  wstrb,
  output logic        wready,
  output logic        bvalid,
  output logic [1:0]  bresp
);
  localparam WORDS = BYTES / 8;
  localparam MOST  = 8;                    // so many reads, and so many writes, at the same time

  logic [63:0] mem [WORDS];
  int now = 0;                             // counts clocks

  // reads that wait for their answer, one queue for each arid
  typedef struct { logic [63:0] data; logic last; int ready_at; } answer_t;
  answer_t answers [2][$];
  int      reads_open = 0;

  // writes: bursts, their words, and complete bursts that aren't in the memory yet
  typedef struct { int first; int words; } burst_t;
  typedef struct { logic [63:0] data; logic [7:0] bytes; logic last; } word_t;
  typedef struct { int first; int words; int ready_at; } done_t;
  burst_t bursts [$];
  word_t  words [$];
  done_t  complete [$];
  word_t  complete_words [$];
  int     writes_open = 0;

  // statistics for the testbench
  int read_bursts = 0, read_words = 0, write_bursts = 0, write_words = 0;

  function automatic int check(input string what, input logic [31:0] addr, input logic [3:0] len);
    if (addr[2:0] != 0) $fatal(1, "FAIL: %s address %h isn't a multiple of 8", what, addr);
    if (addr < START || addr + 8*(32'(len)+1) > START + BYTES)
      $fatal(1, "FAIL: %s of %0d words at %h is outside our piece of the DRAM", what, 32'(len)+1, addr);
    if (32'(addr[11:0]) + 8*(32'(len)+1) > 4096)
      $fatal(1, "FAIL: %s of %0d words at %h goes over a 4 KB border, and AXI forbids that", what, 32'(len)+1, addr);
    return int'((addr - START) >> 3);
  endfunction

  // A request that wasn't taken must stay exactly as it is
  logic        ar_held = 0, aw_held = 0, w_held = 0;
  logic [36:0] old_ar;
  logic [35:0] old_aw;
  logic [72:0] old_w;

  function automatic logic pause();
    return RANDOM != 0 && $urandom_range(0, 2) == 0;
  endfunction

  always @(posedge clk) begin
    now <= now + 1;
    if (rst) begin
      arready <= 0; awready <= 0; wready <= 0; rvalid <= 0; bvalid <= 0;
      ar_held <= 0; aw_held <= 0; w_held <= 0;
    end
    else begin
      // ---- the rules ----
      if (ar_held && (!arvalid || {arid, araddr, arlen} != old_ar)) $fatal(1, "FAIL: a read request changed before it was taken");
      if (aw_held && (!awvalid || {awaddr, awlen} != old_aw)) $fatal(1, "FAIL: a write request changed before it was taken");
      if (w_held && (!wvalid || {wlast, wdata, wstrb} != old_w)) $fatal(1, "FAIL: a word changed before it was taken");
      ar_held <= arvalid && !arready;  old_ar <= {arid, araddr, arlen};
      aw_held <= awvalid && !awready;  old_aw <= {awaddr, awlen};
      w_held  <= wvalid && !wready;    old_w  <= {wlast, wdata, wstrb};

      // ---- reading ----
      // A read gets what's in the memory now. So if a write to the same place hasn't got its answer
      // yet, this read gets the old data, and the picture will be wrong.
      if (arvalid && arready) begin
        automatic int first = check("a read", araddr, arlen);
        automatic int at = now + READ_DELAY + (RANDOM != 0 ? $urandom_range(0, 30) : 0);
        for (int i = 0; i <= 32'(arlen); i++) begin
          automatic answer_t a;
          a.data = mem[first + i];  a.last = (i == 32'(arlen));  a.ready_at = at + i;
          answers[arid].push_back(a);
        end
        reads_open = reads_open + 1;
        read_bursts = read_bursts + 1;
        read_words = read_words + 32'(arlen) + 1;
      end
      rvalid <= 0;
      begin
        automatic logic who = (RANDOM != 0) ? 1'($urandom_range(0, 1)) : rid;
        if (answers[who].size() == 0 || answers[who][0].ready_at > now) who = !who;
        if (answers[who].size() != 0 && answers[who][0].ready_at <= now && !pause()) begin
          automatic answer_t a = answers[who].pop_front();
          rvalid <= 1;  rid <= who;  rdata <= a.data;  rlast <= a.last;
          if (a.last) reads_open = reads_open - 1;
        end
      end
      arready <= (reads_open < MOST) && !pause();

      // ---- writing ----
      if (awvalid && awready) begin
        automatic burst_t b;
        b.first = check("a write", awaddr, awlen);  b.words = 32'(awlen) + 1;
        bursts.push_back(b);
        writes_open = writes_open + 1;
        write_bursts = write_bursts + 1;
      end
      if (wvalid && wready) begin
        automatic word_t w;
        w.data = wdata;  w.bytes = wstrb;  w.last = wlast;
        words.push_back(w);
        write_words = write_words + 1;
      end
      // Is a whole burst here? Then wlast must be on its last word, and nowhere else.
      if (bursts.size() != 0 && words.size() >= bursts[0].words) begin
        automatic burst_t b = bursts.pop_front();
        automatic done_t d;
        for (int i = 0; i < b.words; i++) begin
          automatic word_t w = words.pop_front();
          if (w.last != (i == b.words-1)) $fatal(1, "FAIL: wlast is wrong at word %0d of a burst of %0d", i, b.words);
          complete_words.push_back(w);
        end
        d.first = b.first;  d.words = b.words;
        d.ready_at = now + WRITE_DELAY + (RANDOM != 0 ? $urandom_range(0, 30) : 0);
        complete.push_back(d);
      end
      bvalid <= 0;
      if (complete.size() != 0 && complete[0].ready_at <= now && !pause()) begin
        automatic done_t d = complete.pop_front();
        for (int i = 0; i < d.words; i++) begin
          automatic word_t w = complete_words.pop_front();
          for (int k = 0; k < 8; k++) if (w.bytes[k]) mem[d.first + i][8*k +: 8] = w.data[8*k +: 8];
        end
        bvalid <= 1;
        writes_open = writes_open - 1;
      end
      awready <= (writes_open < MOST) && !pause();
      wready  <= (words.size() < 32) && !pause();
    end
  end

  assign rresp = 0;
  assign bresp = 0;

  // Like the real one after switching it on: full of nonsense
  initial for (int i = 0; i < WORDS; i++) mem[i] = {$urandom, $urandom};

endmodule
