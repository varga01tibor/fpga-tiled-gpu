// The monitor wants a pixel at every clock and can't wait for the DRAM. So this module reads every
// row of the picture before the monitor needs it.
//
// It has room for two rows. The monitor gets its pixels from one of them, and meanwhile the next
// row of the picture goes into the other one. The monitor shows every row twice, so there is a lot
// of time: 2 * 800 clocks of the monitor.
module row_buffer #(
  parameter WIDTH  = 320,      // size of the GPU's picture
  parameter HEIGHT = 240,
  parameter ROWS   = 525       // rows on the monitor, with the break between two pictures
) (
  // the monitor's side
  input  logic        clk_pixel, rst_pixel,
  input  logic [9:0]  screen_x, screen_y,    // where the monitor is. It has 2x2 pixels for each of ours.
  output logic [11:0] rgb,                   // that pixel's colour, one clock later
  // the DRAM's side
  input  logic        clk, rst,
  input  logic        on,                    // we know where our piece of DRAM is
  input  logic        show_buffer,           // which picture the monitor shows
  output logic        row_read,              // read 16 words (see dram_port.sv)
  output logic [23:0] row_addr,
  input  logic        row_ready,
  input  logic        row_valid,
  input  logic [63:0] row_data,
  output logic [15:0] late                   // how many rows came too late. Should stay 0.
);
    localparam SLOT_BITS = $clog2(WIDTH*HEIGHT*2); // see "where everything is" in dram_system.sv
    localparam WORDS     = WIDTH / 4;              // in one row
    localparam BURSTS    = WORDS / 16;             // in one row
    localparam WORD_BITS = $clog2(WORDS);

    // ---- the monitor's side: say which row will be next ----
    // When the monitor starts with a row of the picture, it's time to get the one after it. The first
    // row of all is needed at the end of the break, so we get it two rows of the monitor earlier.
    logic [8:0] next_row;
    logic       ask;              // changes from 0 to 1 or from 1 to 0 when there's a new next_row

    always_ff @(posedge clk_pixel) begin
        if (rst_pixel) begin
            next_row <= 0;
            ask      <= 0;
        end
        else if (screen_x == 0) begin
            if (screen_y == ROWS-2) begin
                next_row <= 0;
                ask      <= !ask;
            end
            else if (!screen_y[0] && screen_y < 2*(HEIGHT-1)) begin
                next_row <= screen_y[9:1] + 1;
                ask      <= !ask;
            end
        end
    end

    // ---- the DRAM's side: get that row ----
    // ask comes from the other clock, so it goes through two flip-flops first. The third one keeps
    // the old value, to see when it changes. By then next_row has been steady for a long time.
    (* ASYNC_REG = "TRUE" *) logic [1:0] ask_here;
    logic                 old_ask, waiting, busy;
    logic [8:0]           row;
    logic [WORD_BITS-4:0] burst;          // the next one to ask for
    logic [WORD_BITS-1:0] word;           // the next one to arrive

    // One burst is 16 words, and that's 128 bytes
    assign row_read = busy && (32'(burst) < BURSTS);
    assign row_addr = 24'({show_buffer, SLOT_BITS'((row*BURSTS + 32'(burst)) * 128)});

    always_ff @(posedge clk) begin
        ask_here <= {ask_here[0], ask};
        old_ask  <= ask_here[1];
        if (rst) begin
            waiting <= 0;
            busy    <= 0;
            late    <= 0;
        end
        else begin
            if (row_read && row_ready) burst <= burst + 1;
            if (row_valid) begin
                word <= word + 1;
                if (word == WORD_BITS'(WORDS-1)) busy <= 0;
            end
            // Start with the new row, but only when the last one is complete
            if (waiting && !busy) begin
                waiting <= 0;
                busy    <= 1;
                row     <= next_row;
                burst   <= 0;
                word    <= 0;
            end
            if (on && ask_here[1] != old_ask) begin
                waiting <= 1;
                if (waiting || busy) late <= late + 1;
            end
        end
    end

    // ---- the two rows ----
    // Even rows go into the first half of this memory and odd rows into the second half.
    logic [63:0] four_pixels;
    logic [1:0]  which;
    (* ASYNC_REG = "TRUE" *) logic [1:0] on_there;

    two_port_memory #(.WORDS(2 << WORD_BITS), .BITS(64)) rows (
        .write_clk  (clk),
        .we         (row_valid),
        .write_addr ({row[0], word}),
        .data_in    (row_data),
        .read_clk   (clk_pixel),
        .read_addr  ({screen_y[1], screen_x[3 +: WORD_BITS]}),
        .data_out   (four_pixels)
    );

    always_ff @(posedge clk_pixel) begin
        which    <= screen_x[2:1];
        on_there <= {on_there[0], on};
    end

    // Dark blue means that the CPU hasn't given us any DRAM yet
    assign rgb = on_there[1] ? four_pixels[16*which +: 12] : 12'h003;

endmodule
