// Makes the signal for a monitor: 640x480 pixels, 60 pictures a second.
// It goes over the screen one pixel per clock. x and y say which pixel it wants, and rgb must
// hold that pixel's colour one clock later, just like reading a memory.
module hdmi (
  input  logic        clk, rst,            // 25.2 MHz, one pixel per clock
  output logic [9:0]  x, y,                // the pixel it wants
  input  logic [11:0] rgb,                 // its colour, one clock later
  output logic        vblank,              // high for one row, right after a picture ends
  output logic [9:0]  red, green, blue     // what goes down the cable, 10 bits per pixel
);
    // The monitor needs a break after every row and a longer one after every picture.
    // So we count to 800 instead of 640, and to 525 instead of 480. Each break has a sync pulse
    // in it, which tells the monitor where the next row or picture starts.
    // All these numbers are the standard ones for 640x480 at 60 Hz: 800 * 525 * 60 = 25.2 MHz.
    localparam WIDTH  = 640, HSYNC_START = 656, HSYNC_END = 752, ROW_LENGTH = 800;
    localparam HEIGHT = 480, VSYNC_START = 490, VSYNC_END = 492, ROWS       = 525;

    logic visible, hsync, vsync;

    // walk over the screen, breaks included
    always_ff @(posedge clk) begin
        if (rst) begin
            x <= 0;
            y <= 0;
        end
        else if (x < ROW_LENGTH-1) x <= x + 1;
        else begin
            x <= 0;
            if (y < ROWS-1) y <= y + 1;
            else y <= 0;
        end
    end

    // where we are, one clock later so that it arrives together with rgb
    always_ff @(posedge clk) begin
        visible <= (x < WIDTH) && (y < HEIGHT);
        hsync   <= !(x >= HSYNC_START && x < HSYNC_END);   // low during the pulse
        vsync   <= !(y >= VSYNC_START && y < VSYNC_END);
        vblank  <= (y == HEIGHT);
    end

    // Each colour has 4 bits, but the cable wants 8. Writing them twice makes 0 stay 0 and
    // 15 become 255. The sync pulses travel with blue.
    tmds_encoder encode_red   (.clk(clk), .rst(rst), .colour({2{rgb[11:8]}}), .visible(visible), .sync(2'b00),          .code(red));
    tmds_encoder encode_green (.clk(clk), .rst(rst), .colour({2{rgb[7:4]}}),  .visible(visible), .sync(2'b00),          .code(green));
    tmds_encoder encode_blue  (.clk(clk), .rst(rst), .colour({2{rgb[3:0]}}),  .visible(visible), .sync({vsync, hsync}), .code(blue));

endmodule
