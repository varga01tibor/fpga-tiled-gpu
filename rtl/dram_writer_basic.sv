// dram_writer.sv for the basic GPU (gpu_dram.sv). It has the same three parts and the same two queues.
// These things are different:
//   1. The basic GPU has no tiles, so it sends every pixel on its own. But the DRAM still takes a whole word, and that's
//      4 pixels. So burst_bytes tells it which 2 of the word's 8 bytes to write. The other 3 pixels stay as they are.
//   2. There are two places to write to, because the depth buffer is in the DRAM now too. to_depth says which one.
//   3. A burst isn't always 4 words. A single pixel is a burst of 1 word. Only CLEAR sends 4 words for one address, like
//      a row of a tile. So burst_count isn't fixed anymore, and it waits in the queue together with its address.

module dram_writer_basic #(
  parameter WIDTH = 320      // width of the picture in pixels
) (
  input  logic               clk, rst,

  input  logic        [31:0] buffer_start_add,   // where the picture that we're drawing starts
  input  logic        [31:0] depth_start_add,    // where the depth buffer starts

  // from the GPU
  input  logic               we,
  input  logic               to_depth,           // 1 = write new_depth to the depth buffer, 0 = write rgb to the picture
  input  logic               clearing,           // 1 = write 4 pixels at once, starting at x. 0 = only the pixel at x
  input  logic signed [9:0]  x, y,
  input  logic        [11:0] rgb,
  input  logic        [15:0] new_depth,
  output logic               tile_done, queue_has_space,     // everything we sent has been written, and the GPU may write

  // from and to the DRAM
  input  logic               dram_ready,            // the DRAM is ready for the next word    -> handshake with queue1_ready
  input  logic               dram_add_ready,        // the DRAM is ready for the next address -> handshake with queue2_ready
  input  logic               burst_done,            // one burst has arrived

  output logic        [63:0] burst_data,
  output logic        [7:0]  burst_bytes,           // which of the 8 bytes of burst_data get written, one bit for each
  output logic        [31:0] burst_addr,
  output logic               burst_last,            // last word of the burst
  output logic               queue1_ready, queue2_ready,  // queue1 is for the words, queue2 is for the addresses
  output logic        [3:0]  burst_count            // how many words the burst has, minus 1
);

    // part 1, the words
    // All 4 places of the word get the same value, and bytes says which of them really get written: all of them in
    // CLEAR, and after that only the 2 bytes of our own pixel. So we don't have to collect 4 pixels first.
    logic [15:0] value;
    logic [7:0]  bytes;
    logic        last_word;

    assign value     = to_depth ? new_depth : {4'b0, rgb};
    assign bytes     = clearing ? 8'b1111_1111 : 8'b0000_0011 << (2*x[1:0]);
    assign last_word = !clearing || (x[3:0] == 12);     // in CLEAR x goes 0, 4, 8, 12, and then the next burst starts

    queue #(
        .LENGTH(64),
        .BITS  (73)
    ) queue_data (
        .clk     (clk),
        .rst     (rst),
        .put_req (we),
        .data_in ({last_word, bytes, {4{value}}}),
        .out_req (dram_ready),
        .valid   (queue1_ready),
        .data_out({burst_last, burst_bytes, burst_data})
    );

    // part 2, the addresses
    // In CLEAR a burst starts at every 16th pixel, so at a multiple of 32 bytes. That's why it never goes over a 4 KB
    // border, which AXI forbids.
    logic        new_burst;
    logic [31:0] pixel_add, address;
    logic [3:0]  count;

    assign new_burst = we && (!clearing || x[3:0] == 0);
    assign pixel_add = (to_depth ? depth_start_add : buffer_start_add) + $unsigned((y*WIDTH + x)*2);
    assign address   = {pixel_add[31:3], 3'b000};       // the word that our pixel is in: it has 8 bytes, so it starts at a multiple of 8
    assign count     = clearing ? 3 : 0;

    queue #(
        .LENGTH(16),
        .BITS  (36)
    ) queue_addr (
        .clk     (clk),
        .rst     (rst),
        .put_req (new_burst),
        .data_in ({count, address}),
        .out_req (dram_add_ready),
        .valid   (queue2_ready),
        .data_out({burst_count, burst_addr})
    );

    // part 3, how many bursts are still on their way to the DRAM
    // There are never more than 15, because the GPU only writes while queue_has_space is 1, and a new burst counts from
    // the next clock on. So at most 15 addresses and 15*4 = 60 words are waiting, and the queues have room for 15 and 63.
    logic [3:0] bursts_left;

    assign tile_done       = bursts_left == 0;
    assign queue_has_space = bursts_left < 15;

    always_ff @(posedge clk) begin
        if (rst) bursts_left <= 0;
        else if (new_burst && !burst_done) bursts_left <= bursts_left + 1;
        else if (!new_burst && burst_done) bursts_left <= bursts_left - 1;
    end

endmodule
