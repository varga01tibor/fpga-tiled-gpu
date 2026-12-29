// how sending to the dram works:
// every time we send data to the dram it's 64 bits (one word), so that's 4 pixels, coz each pixel takes 16 bits
// however each address only holds 8 bits, so one pixel is 2 addresses and the whole 64 bits is 8 addresses
// but we only have to give it the start address of the first 8 bits
// also one row is 16 pixels (so 4 * 4 pixels), we can send this as a burst, so we only actually give it the first address and then send 4 * 64 bits
// and on the last send we set burst_last to true, saying this was the end of the burst (end of row)
// so one row is 64 * 4 bits
// and one row actually takes 64 * 4 / 8 = 32 addresses (each holding 8 bits), but we only really give it the first address at the start of a burst

module dram_writer #(
  parameter WIDTH = 320      // width of the picture in pixels
) (
  input  logic               clk, rst,

  input  logic        [31:0] buffer_start_add,   // the start address of the buffer we are drawing into (we have two in dram, so it changes after every swap)

  // from flush state of the gpu
  input  logic               flush_we,
  input  logic signed [9:0]  x, y,
  input  logic        [11:0] rgb,
  output logic               tile_done, queue_has_space,     // has everything we sent finished writing to dram, does the queue have space

  // from and to the dram 
  input  logic               dram_ready,            // dram ready for the next word of a burst -> part of handshake with queue1_ready
  input  logic               dram_add_ready,         // ready to receive the address of the next burst -> part of handshake with queue2_ready, every address is 4 words
  input  logic               burst_done,            // the dram tells us if our burst (one row) has arrived

  output logic        [63:0] burst_data,
  output logic        [31:0] burst_addr,                  // the address of the row, and where the burst starts, comes from queue2
  output logic               burst_last,                  // last word of the burst (end of row)
  output logic               queue1_ready, queue2_ready,  // queue is ready to give next word of a burst -> part of handshake if both 1 then on rising edge queue will output a new word, queue1 is for data, queue2 is for addresses
  output logic        [3:0]  burst_count                  // how many words the burst has, n-1 always (so 3 means 4 words)
);

// how the handshakes work:
// the dram can keep its ready on the whole time, so what counts is in how many clocks both sides are 1: once for the address of a row and 4 times for its data
// so if queue2 has two addresses inside, the dram can take the second one before it has gotten all 4 words of the first row
// this looks wrong at first, but it works coz the dram has its own waiting line for addresses and both queues keep the order
// so the first 4 words always belong to the first address, the next 4 words to the second address and so on
// the dram can also wait with dram_add_ready till the row is finished, then the next address just stays in queue2, so both ways work

    // part 1, the dram needs the data from a queue
    logic [3:0][15:0] word;             
    logic     word_full, last_row;

    always_ff @(posedge clk) begin
        if (flush_we) word[x[1:0]] <= {4'b0, rgb};
        word_full <= flush_we && (x[1:0] == 3);
        last_row <= (x[3:0] == 15);
    end

    queue #(
        .LENGTH(64),
        .BITS  (65)
    ) queue_data (
        .clk     (clk),
        .rst     (rst),
        .put_req (word_full),
        .data_in ({last_row, word}),
        .out_req   (dram_ready),
        .valid   (queue1_ready),
        .data_out({burst_last, burst_data})
    );

    // part 2, the data has its queue now, but the dram also needs the addresses
    logic new_row;
    logic [31:0] address;
    assign new_row = flush_we && (x[3:0] == 4'd0);
    assign address = buffer_start_add + $unsigned((y*WIDTH + x)*2); // each row is width pixels, each pixel is 2 bytes, x and y are signed but never negative in flush so we can drop the sign
    assign burst_count = 3; // n-1 -> 3 words after the first one
    
    queue #(
      .LENGTH(16),
      .BITS  (32)
    ) queue_addr (
      .clk     (clk),
      .rst     (rst),
      .put_req (new_row),
      .data_in (address),
      .out_req (dram_add_ready),
      .valid   (queue2_ready),
      .data_out(burst_addr)
    );


    // part 3, how many rows are still on their way to the dram
    // flush will flush all of its data to dram writer, but it wont wait for the dram to finish writing it before jumping to the next tile, this is amazing
    // the only cases we would wait for the dram:
    // 1) it's very very slow and 15 rows are still on their way, then flush has to wait. these can be rows from the prev tile, but also from the same tile, coz a tile has 16 rows
    // 2) after the last flush we jump to swap, but flush doesnt wait to jump to the next state. so swap still has to wait till the dram_writer has finished
    // this also means that the next flush can arrive while there is still stuff from the prev flush being written to the dram as long as the queue has space, thats genius

    logic [3:0] rows_left;      
    assign tile_done = rows_left == 0;
    assign queue_has_space = rows_left < 15; // not 16 as if we let it get fully full then front == back and the queue would look empty


    always_ff @(posedge clk) begin
      if (rst) rows_left <= 0;
      else if (new_row && !burst_done) rows_left <= rows_left + 1;
      else if (!new_row && burst_done) rows_left <= rows_left - 1;
      
    end


endmodule

