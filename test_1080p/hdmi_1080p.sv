// Makes the signal for a monitor, like rtl/hdmi.sv, but for 1080p and 720p.
// It goes over the screen one pixel per clock. x and y say which pixel it wants, and rgb must
// hold that pixel's colour DELAY clocks later.
//
// There are four modes. They all need 74.25 million places per second, breaks included, so the
// clock never changes. Only the numbers we count to are different:
//   mode 0   1920x1080, 30 pictures a second   2200 * 1125 * 30 = 74.25 million
//   mode 1   1920x1080, 25 pictures a second   2640 * 1125 * 25 = 74.25 million
//   mode 2   1920x1080, 24 pictures a second   2750 * 1125 * 24 = 74.25 million
//   mode 3   1280x720,  60 pictures a second   1650 *  750 * 60 = 74.25 million
module hdmi_1080p #(
  parameter DELAY = 1                      // how many clocks after x and y the colour arrives
) (
  input  logic        clk, rst,            // 74.25 MHz, one pixel per clock
  input  logic [1:0]  next_mode,           // the mode for the next picture
  output logic [1:0]  mode,                // the mode of this picture
  output logic [11:0] width, height,       // its size
  output logic [11:0] x, y,                // the pixel it wants
  input  logic [23:0] rgb,                 // its colour, DELAY clocks later. 8 bits each for red, green and blue
  output logic [9:0]  red, green, blue     // what goes down the cable, 10 bits per pixel
);
    // The numbers from the standard (CEA-861). A row has the visible pixels, then a gap, the hsync
    // pulse and another gap. A picture is the same from top to bottom, but counted in rows.
    logic [11:0] gap_1, pulse, gap_2;                  // in pixels
    logic [11:0] row_gap_1, row_pulse, row_gap_2;      // in rows

    always_comb begin
        case (mode)
            2'd0: {width, gap_1, pulse, gap_2} = {12'd1920, 12'd88,  12'd44, 12'd148};
            2'd1: {width, gap_1, pulse, gap_2} = {12'd1920, 12'd528, 12'd44, 12'd148};
            2'd2: {width, gap_1, pulse, gap_2} = {12'd1920, 12'd638, 12'd44, 12'd148};
            2'd3: {width, gap_1, pulse, gap_2} = {12'd1280, 12'd110, 12'd40, 12'd220};
        endcase
        if (mode == 3) {height, row_gap_1, row_pulse, row_gap_2} = {12'd720,  12'd5, 12'd5, 12'd20};
        else           {height, row_gap_1, row_pulse, row_gap_2} = {12'd1080, 12'd4, 12'd5, 12'd36};
    end

    // The same numbers, added up to places that we can compare x and y with
    logic [11:0] hsync_start, hsync_end, row_length;
    logic [11:0] vsync_start, vsync_end, rows;

    assign hsync_start = width + gap_1;
    assign hsync_end   = hsync_start + pulse;
    assign row_length  = hsync_end + gap_2;

    // vsync has to change in the same clock in which hsync starts, so its rows are counted from one
    // hsync to the next. The first hsync after the last pixel is still in the last visible row, and
    // that row has the number height-1.
    assign vsync_start = height-1 + row_gap_1;
    assign vsync_end   = vsync_start + row_pulse;
    assign rows        = height + row_gap_1 + row_pulse + row_gap_2;

    // Walk over the screen, breaks included. A new mode only starts together with a new picture.
    always_ff @(posedge clk) begin
        if (rst) begin
            x    <= 0;
            y    <= 0;
            mode <= next_mode;
        end
        else if (x < row_length-1) x <= x + 1;
        else begin
            x <= 0;
            if (y < rows-1) y <= y + 1;
            else begin
                y    <= 0;
                mode <= next_mode;
            end
        end
    end

    // Where we are, DELAY clocks later, so that it arrives together with rgb. These are shift
    // registers: bit 0 is one clock late, bit 1 is two clocks late, and so on.
    logic [DELAY-1:0] visible, hsync, vsync;

    always_ff @(posedge clk) begin
        if (rst) begin
            visible <= 0;
            hsync   <= 0;
            vsync   <= 0;
        end
        else begin
            visible <= DELAY'({visible, (x < width) && (y < height)});
            hsync   <= DELAY'({hsync, (x >= hsync_start) && (x < hsync_end)});    // high during the pulse
            vsync   <= DELAY'({vsync, (x == hsync_start) ? (y >= vsync_start) && (y < vsync_end) : vsync[0]});
        end
    end

    // The sync pulses travel with blue.
    tmds_encoder encode_red   (.clk(clk), .rst(rst), .colour(rgb[23:16]), .visible(visible[DELAY-1]), .sync(2'b00), .code(red));
    tmds_encoder encode_green (.clk(clk), .rst(rst), .colour(rgb[15:8]),  .visible(visible[DELAY-1]), .sync(2'b00), .code(green));
    tmds_encoder encode_blue  (.clk(clk), .rst(rst), .colour(rgb[7:0]),   .visible(visible[DELAY-1]),
                               .sync({vsync[DELAY-1], hsync[DELAY-1]}), .code(blue));

endmodule
