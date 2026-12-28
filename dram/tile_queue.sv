// Finished tiles wait in here on their way to the DRAM. FLUSH sends one pixel per clock and can't stop
// in the middle, but the DRAM port isn't always ready. So this queue takes in the whole tile, and while
// it goes out again, the GPU can already draw the next one.
//
// The DRAM port moves words of 4 pixels. One row of a tile is 4 words that follow each other in the
// DRAM, so they go out together, as one burst. There's room for 2 tiles: 32 rows, and that's 128 words.
module tile_queue #(
  parameter WIDTH  = 320,    // screen size in pixels
  parameter HEIGHT = 240
) (
  input  logic               clk, rst,
  // from the GPU: one pixel per clock while it's in FLUSH
  input  logic               flush_we,
  input  logic signed [9:0]  x, y,
  input  logic        [11:0] rgb,
  input  logic               draw_buffer,  // which picture the pixel belongs to
  // for the GPU
  output logic               room,         // a whole tile fits in
  output logic               empty,        // the DRAM port has taken everything
  // to the DRAM port (see dram_port.sv)
  output logic               write,
  output logic [23:0]        write_addr,
  output logic [4:0]         write_words,
  output logic [63:0]        write_data,
  output logic [7:0]         write_bytes,
  input  logic               write_ready
);
    localparam SLOT_BITS = $clog2(WIDTH*HEIGHT*2); // room for one picture in the DRAM, see dram_system.sv

    // ---- pixels come in ----
    // Three pixels wait here for the fourth one. Every new pixel comes in at the top and pushes the
    // others down, so the one with the lowest x ends up in the lowest bits.
    logic [47:0] three_pixels;                     // 16 bits each
    logic        word_in, row_in;
    logic [23:0] address;

    assign word_in = flush_we && (x[1:0] == 3);    // the fourth pixel is here, so the word is complete
    assign row_in  = flush_we && (x[3:0] == 15);   // it's also the last word of a row
    // The word goes where its first pixel goes, and that's 3 to the left of the fourth one
    assign address = 24'({1'b0, draw_buffer, SLOT_BITS'((y*WIDTH + 32'(x) - 3) * 2)});

    always_ff @(posedge clk) begin
        if (flush_we) three_pixels <= {4'b0, rgb, three_pixels[47:16]};
    end

    // ---- words wait in a memory, each one with its address ----
    // Both places go round and round: after 127 comes 0 again.
    logic [6:0] in_place;                          // where the next word goes in
    logic [6:0] out_place, next_out_place;         // the word that goes out now, and in the next clock
    logic [5:0] rows;                              // how many complete rows are in here, 0 to 32
    logic       word_out, row_out;

    two_port_memory #(.WORDS(128), .BITS(24 + 64)) words (
        .write_clk  (clk),
        .we         (word_in),
        .write_addr (in_place),
        .data_in    ({address, 4'b0, rgb, three_pixels}),
        .read_clk   (clk),
        .read_addr  (next_out_place),              // it answers one clock late, so ask one clock early
        .data_out   ({write_addr, write_data})
    );

    always_ff @(posedge clk) begin
        if (rst) begin
            in_place  <= 0;
            out_place <= 0;
            rows      <= 0;
        end
        else begin
            if (word_in) in_place <= in_place + 1;
            out_place <= next_out_place;
            rows      <= rows + 6'(row_in) - 6'(row_out);   // both can happen in the same clock
        end
    end

    // ---- words go out ----
    // Only complete rows count, so when a burst starts, all of its words are already here. Otherwise the
    // DRAM port could have to wait for one in the middle of the burst.
    // A row has 32 bytes and starts at a multiple of 32, so a burst never goes over a 4 KB border. The
    // DRAM's bus, AXI, doesn't allow that.
    assign write       = (rows != 0);
    assign write_words = 4;
    assign write_bytes = 8'hFF;                    // all 4 pixels of the word

    assign word_out       = write && write_ready;
    assign row_out        = word_out && (out_place[1:0] == 3);
    assign next_out_place = word_out ? out_place + 1 : out_place;

    // ---- what the GPU wants to know ----
    assign room  = (rows <= 16);                   // a tile has 16 rows, and there are places for 32
    // flush_we is one clock late, so in the first clock of SWAP the last pixel is only just coming in.
    // Its row isn't complete before that, so without flush_we here the queue could already look empty.
    assign empty = (rows == 0) && !flush_we;

endmodule
