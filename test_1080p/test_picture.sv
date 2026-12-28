// The test picture. There's no memory with a picture in it: this works out the colour of every
// pixel (x, y) while it goes down the cable, and that takes 3 clocks.
//
//   What's on the screen                     What it tells you
//   A white line around everything.          The monitor shows the whole picture. The line is one
//                                            pixel wide, and it's at the very edge.
//   Big letters, like "1080P 30HZ".          Which mode is on.
//   Eight bars with a letter under each.     The colours are right: white, yellow, cyan, green,
//                                            magenta, red, blue and black (K).
//   A white square that moves.               New pictures keep coming. It moves 8 pixels in each.
//   A strip that looks grey from far away.   Every pixel is sharp. From close up it's single black
//                                            and white pixels, like a chessboard. If the monitor
//                                            stretches the picture, it gets stripes or looks blurred.
//
// Everything except the line is in a block in the middle of the screen, and that's the same in
// every mode. It's 1024 pixels wide, and it has 9 strips of 64 rows, so it's 576 rows high:
//   strip 0 = the mode, 2 and 3 = the bars, 4 = their letters, 6 = the square, 8 = the chessboard
module test_picture (
  input  logic        clk,
  input  logic [1:0]  mode,
  input  logic [11:0] width, height,     // the size of the whole picture
  input  logic [6:0]  picture,           // the number of this picture, 0 to 127
  input  logic [11:0] x, y,              // the pixel that the monitor needs
  output logic [23:0] rgb                // its colour, 3 clocks later. 8 bits each for red, green and blue
);
    localparam logic [23:0] WHITE = 24'hFFFFFF, GREY = 24'h303030, BLACK = 24'h000000;

    // The number at the end of a name says how many clocks after x and y the signal arrives.

    // ---- 1 clock later: where is this pixel? ----
    logic [11:0] left, top;               // the top left corner of the block
    logic        on_line_1, in_block_1, chess_1;
    logic [9:0]  block_x_1;               // how far the pixel is from the block's left edge
    logic [3:0]  strip_1;
    logic [2:0]  font_row_1;

    assign left = (width - 1024) / 2;
    assign top  = (height - 576) / 2;

    always_ff @(posedge clk) begin
        on_line_1  <= (x == 0) || (x == width-1) || (y == 0) || (y == height-1);
        in_block_1 <= (x >= left) && (x < left+1024) && (y >= top) && (y < top+576);
        chess_1    <= (x[0] != y[0]);     // different for any two pixels that are next to each other
        block_x_1  <= 10'(x - left);
        strip_1    <= 4'((y - top) / 12'd64);
        font_row_1 <= 3'((y - top) / 12'd8);     // a letter has 8 rows, and each is 8 rows high here
    end

    // ---- 2 clocks later: what's in this part of the strip? ----
    logic [15:0][7:0] text;               // 16 letters of 64 x 64 pixels are as wide as the block
    logic [7:0]       letter_2;
    logic [2:0]       font_row_2, font_column_2;
    logic [2:0]       bar_2;              // 0 to 7. Every bar is 128 pixels wide.
    logic             in_square_2;
    logic             on_line_2, in_block_2, chess_2;
    logic [3:0]       strip_2;

    always_comb begin
        case (mode)
            2'd0: text = "   1080P 30HZ   ";
            2'd1: text = "   1080P 25HZ   ";
            2'd2: text = "   1080P 24HZ   ";
            2'd3: text = "   720P 60HZ    ";
        endcase
        if (strip_1 == 4) text = "W Y C G M R B K ";    // a bar is as wide as two letters
    end

    always_ff @(posedge clk) begin
        letter_2      <= text[4'd15 - block_x_1[9:6]];  // the first letter has the number 15
        font_column_2 <= block_x_1[5:3];
        bar_2         <= block_x_1[9:7];
        // The square is 64 pixels wide, and its left edge is at picture*8. After 1023 it goes on at 0.
        in_square_2   <= 10'(block_x_1 - {picture, 3'b000}) < 64;

        // these only have to arrive together with the others
        on_line_2  <= on_line_1;
        in_block_2 <= in_block_1;
        chess_2    <= chess_1;
        strip_2    <= strip_1;
        font_row_2 <= font_row_1;
    end

    // ---- 3 clocks later: the colour ----
    logic lit;

    font font (.letter(letter_2), .column(font_column_2), .row(font_row_2), .lit(lit));

    always_ff @(posedge clk) begin
        rgb <= GREY;
        if (in_block_2) begin
            case (strip_2)
                4'd0, 4'd4: if (lit) rgb <= WHITE;
                // Red, green and blue are each either off or fully on. That makes exactly 8 colours.
                4'd2, 4'd3: rgb <= {{8{!bar_2[1]}}, {8{!bar_2[2]}}, {8{!bar_2[0]}}};
                4'd6: rgb <= in_square_2 ? WHITE : BLACK;
                4'd8: rgb <= chess_2 ? WHITE : BLACK;
                default: ;                // nothing here, so it stays grey
            endcase
        end
        if (on_line_2) rgb <= WHITE;
    end

endmodule
