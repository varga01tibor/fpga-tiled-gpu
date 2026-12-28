// The whole test except for the parts that only exist on the chip, so it can be simulated:
// from the two switches to the codes that go down the HDMI cable.
//
//   SW1    SW0      mode
//   down   down     0 = 1080p at 30 Hz
//   down   up       1 = 1080p at 25 Hz
//   up     down     2 = 1080p at 24 Hz
//   up     up       3 = 720p at 60 Hz
module test_1080p (
  input  logic       clk, rst,             // 74.25 MHz, one pixel per clock
  input  logic [1:0] switches,             // bit 1 is SW1 and bit 0 is SW0. Up is 1.
  output logic [9:0] red, green, blue,     // 10 bits per pixel for each colour
  output logic [3:0] led
);
    logic [1:0]  mode;
    logic [11:0] width, height, x, y;
    logic [23:0] rgb;
    logic [6:0]  pictures;                 // how many went out so far. After 127 it starts again at 0.

    // A switch can change just as the clock ticks, so both first go through two flip-flops.
    (* ASYNC_REG = "TRUE" *) logic [1:0] switches_1, switches_2;

    always_ff @(posedge clk) begin
        switches_1 <= switches;
        switches_2 <= switches_1;
    end

    hdmi_1080p #(.DELAY(3)) hdmi (
        .clk(clk), .rst(rst), .next_mode(switches_2), .mode(mode), .width(width), .height(height),
        .x(x), .y(y), .rgb(rgb), .red(red), .green(green), .blue(blue)
    );

    test_picture test_picture (
        .clk(clk), .mode(mode), .width(width), .height(height), .picture(pictures),
        .x(x), .y(y), .rgb(rgb)
    );

    // Count in the break after a picture, so the square never moves while the monitor is showing it.
    always_ff @(posedge clk) begin
        if (rst) pictures <= 0;
        else if (x == 0 && y == height) pictures <= pictures + 1;
    end

    assign led[0]   = !rst;                                      // the clocks are steady
    assign led[1]   = (mode == 3) ? pictures[5] : pictures[4];   // blinks about once a second
    assign led[3:2] = mode;                                      // lit like the switches: LD3 = SW1, LD2 = SW0

endmodule
