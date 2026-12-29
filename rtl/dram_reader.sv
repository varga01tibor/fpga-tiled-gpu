// Gets the picture back out of the DRAM for the monitor.
//
// The monitor wants a new pixel at every clock, and it can't wait. The DRAM needs a while for
// every answer. So while the monitor shows one row, this module already gets the next one.
module dram_reader #(
  parameter WIDTH  = 320,    // size of the GPU's picture. The monitor shows every pixel as 2x2
  parameter HEIGHT = 240,
  parameter ROWS   = 525     // rows on the monitor, with the break between two pictures
) (
  input  logic        clk, rst,              // the monitor's clock
  input  logic        dram_on,               // the CPU has given us a piece of DRAM. This comes from the GPU's clock
  input  logic [31:0] buffer_start_add,      // where the picture that we show begins
  // the monitor
  input  logic [9:0]  screen_x, screen_y,    // the pixel that it wants
  output logic [11:0] rgb,                   // the colour of that pixel, one clock later
  // the DRAM's port: requests go out (ar), and words come back (r)
  output logic        arvalid,
  output logic [31:0] araddr,
  output logic [3:0]  arlen,
  input  logic        arready,
  input  logic        rvalid,
  input  logic [63:0] rdata,
  // to check that everything is all right
  output logic        busy,                  // some words of the row are still missing
  output logic        late                   // it happened that a row wasn't here in time
);
    // dram_on can change just as our clock ticks, so it first goes through two flip-flops.
    // buffer_start_add doesn't need that: it has been steady for a while when dram_on gets through.
    (* ASYNC_REG = "TRUE" *) logic [1:0] on;

    always_ff @(posedge clk) on <= {on[0], dram_on};

    // ---- 1. which row does the monitor need next? ----
    logic [9:0] next_y;
    logic       get_row, missing;

    assign next_y  = (screen_y == ROWS-1) ? 0 : screen_y + 1;
    assign get_row = on[1] && (screen_x == 0) && (next_y < 2*HEIGHT) && !missing;

    // ---- 2. ask for it: 5 requests of 16 words ----
    logic [2:0] requests_left;

    always_ff @(posedge clk) begin
        if (rst) requests_left <= 0;
        else if (get_row) begin
            requests_left <= 5;
            araddr        <= buffer_start_add + next_y[9:1]*WIDTH*2;
        end
        else if (arvalid && arready) begin
            requests_left <= requests_left - 1;
            araddr        <= araddr + 128;   // 16 words are 128 bytes
        end
    end

    assign arvalid = (requests_left != 0);
    assign arlen   = 15;   // 16 words (the DRAM wants the number minus 1)

    // ---- 3. count the words that come back ----
    logic [6:0] words_here;   // 80 means that the row is complete

    always_ff @(posedge clk) begin
        if (rst) words_here <= 80;
        else if (get_row) words_here <= 0;
        else if (rvalid && missing) words_here <= words_here + 1;
    end

    assign missing = (words_here != 80);   // some words are still on their way

    // ---- 4. two rows: the monitor reads from one while the other one fills up ----
    logic [3:0][15:0] four_pixels;
    logic [1:0]       which;
    logic [15:0]      pixel;

    two_port_memory #(.WORDS(256), .BITS(64)) two_rows (
        .write_clk  (clk),
        .we         (rvalid),
        .write_addr ({next_y[0], words_here}),
        .data_in    (rdata),
        .read_clk   (clk),
        .read_addr  ({screen_y[0], screen_x[9:3]}),
        .data_out   (four_pixels)
    );

    always_ff @(posedge clk) which <= screen_x[2:1];   // wait one clock, like the memory's answer

    assign pixel = four_pixels[which];
    assign rgb   = on[1] ? pixel[11:0] : 12'h003;         // dark blue until we have some DRAM

    // ---- to check that everything is all right ----
    always_ff @(posedge clk) begin
        if (rst) late <= 0;
        else if (missing && screen_x == 0 && screen_y < 2*HEIGHT) late <= 1;

        busy <= missing;   // out of a flip-flop, because the GPU's clock looks at it
    end

endmodule
