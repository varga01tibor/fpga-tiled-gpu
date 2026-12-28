// The way to the DRAM. The GPU and the row buffer ask here for what they need, and this module
// gets it over AXI, the bus that the chip's DRAM port speaks.
//
// The DRAM port moves 64 bits at a time, and that's 4 of our pixels. Here it's called a word.
// Addresses count bytes from the start of our own piece of DRAM, so a word's address is always a
// multiple of 8.
//
// Asking always works the same way. Whoever asks keeps its signals as they are until "ready" is
// high. That's the clock in which the request is taken. AXI itself works like that too.
module dram_port (
  input  logic        clk, rst,
  input  logic [31:0] start,         // where our piece of the DRAM starts

  // The GPU reads one word
  input  logic        read,
  input  logic [23:0] read_addr,
  output logic        read_ready,    // the request is taken
  output logic        read_valid,    // many clocks later, for one clock: the answer is here
  output logic [63:0] read_data,

  // The row buffer reads 16 words. It goes first, because the monitor can't wait.
  input  logic        row_read,
  input  logic [23:0] row_addr,
  output logic        row_ready,
  output logic        row_valid,     // the next one of those words is here
  output logic [63:0] row_data,

  // The GPU writes 1 to 16 words that follow each other in the DRAM. That's called a burst.
  input  logic        write,
  input  logic [23:0] write_addr,    // where the first word goes. Not used for the other words.
  input  logic [4:0]  write_words,   // how many words there are. Not used for the other words either.
  input  logic [63:0] write_data,
  input  logic [7:0]  write_bytes,   // which of the word's 8 bytes to write
  output logic        write_ready,   // this word is taken
  output logic        writes_done,   // everything we wrote so far has arrived in the DRAM

  output logic        quiet,         // nothing is on its way, in either direction
  output logic        failed,        // the DRAM has refused something

  // AXI, reading: an address goes out, and up to 16 words come back
  output logic        arvalid, arid,
  output logic [31:0] araddr,
  output logic [3:0]  arlen,         // how many words, minus 1
  input  logic        arready,
  input  logic        rvalid, rid, rlast,
  input  logic [63:0] rdata,
  input  logic [1:0]  rresp,         // 0 = fine
  // AXI, writing: an address and up to 16 words go out, and one answer comes back
  output logic        awvalid,
  output logic [31:0] awaddr,
  output logic [3:0]  awlen,
  input  logic        awready,
  output logic        wvalid, wlast,
  output logic [63:0] wdata,
  output logic [7:0]  wstrb,
  input  logic        wready,
  input  logic        bvalid,
  input  logic [1:0]  bresp
);
    // ---- reading ----
    // The request waits in the ar... flip-flops until the DRAM takes it. Then the next one can go in.
    // arid says who asked, and the DRAM sends it back with the answer as rid.
    logic       ar_free;
    logic [7:0] reads_waiting;      // how many answers haven't fully arrived yet

    assign ar_free    = !arvalid || arready;
    assign row_ready  = ar_free;
    assign read_ready = ar_free && !row_read;

    always_ff @(posedge clk) begin
        if (rst) arvalid <= 0;
        else if (ar_free) arvalid <= row_read || read;

        if (ar_free) begin
            arid   <= row_read;
            araddr <= start + 32'(row_read ? row_addr : read_addr);
            arlen  <= row_read ? 4'd15 : 4'd0;
        end
    end

    assign read_valid = rvalid && !rid;
    assign row_valid  = rvalid && rid;
    assign read_data  = rdata;
    assign row_data   = rdata;

    // ---- writing ----
    // The address and the words go out separately, but the first word always comes with its address.
    logic       first_word, aw_free, w_free;
    logic [3:0] words_left;         // of this burst, after the words we already took
    logic [7:0] writes_waiting;     // how many bursts haven't arrived yet. The chip never takes 256 at once.

    assign first_word  = (words_left == 0);
    assign aw_free     = !awvalid || awready;
    assign w_free      = !wvalid || wready;
    assign write_ready = w_free && (aw_free || !first_word);

    always_ff @(posedge clk) begin
        if (awready) awvalid <= 0;
        if (wready)  wvalid  <= 0;
        if (write && write_ready) begin
            wvalid <= 1;
            wdata  <= write_data;
            wstrb  <= write_bytes;
            if (first_word) begin
                awvalid    <= 1;
                awaddr     <= start + 32'(write_addr);
                awlen      <= 4'(write_words - 1);
                wlast      <= (write_words == 1);
                words_left <= 4'(write_words - 1);
            end
            else begin
                wlast      <= (words_left == 1);
                words_left <= words_left - 1;
            end
        end
        if (rst) begin
            awvalid    <= 0;
            wvalid     <= 0;
            words_left <= 0;
        end
    end

    // ---- what's still on its way ----
    always_ff @(posedge clk) begin
        if (rst) begin
            reads_waiting  <= 0;
            writes_waiting <= 0;
            failed         <= 0;
        end
        else begin
            reads_waiting  <= reads_waiting + 8'(ar_free && (row_read || read)) - 8'(rvalid && rlast);
            writes_waiting <= writes_waiting + 8'(write && write_ready && first_word) - 8'(bvalid);
            if ((rvalid && rresp != 0) || (bvalid && bresp != 0)) failed <= 1;
        end
    end

    assign writes_done = (writes_waiting == 0);
    assign quiet       = writes_done && (reads_waiting == 0);

endmodule
