// Makes the two clocks for 1080p from the Arm processor's 100 MHz clock.
// This is board/clocks.sv with other numbers, and without the clock for the GPU. The very fast
// clock inside the MMCM is 100 MHz / 5 * 37.125 = 742.5 MHz here.
module clocks_1080p (
  input  logic clk_100,
  output logic clk_serial,   // 742.5 / 2  = 371.25 MHz, exactly 5 times clk_pixel
  output logic clk_pixel,    // 742.5 / 10 = 74.25 MHz
  output logic ready         // high once the clocks are steady
);
    logic feedback, serial, pixel;

    MMCME2_BASE #(
        .CLKIN1_PERIOD    (10.0),
        .DIVCLK_DIVIDE    (5),
        .CLKFBOUT_MULT_F  (37.125),
        .CLKOUT0_DIVIDE_F (2.0),
        .CLKOUT1_DIVIDE   (10)
    ) mmcm (
        .CLKIN1   (clk_100),
        .CLKFBOUT (feedback),
        .CLKFBIN  (feedback),
        .CLKOUT0  (serial),
        .CLKOUT1  (pixel),
        .LOCKED   (ready),
        .PWRDWN   (1'b0),
        .RST      (1'b0),
        .CLKFBOUTB(), .CLKOUT0B(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6()
    );

    // a BUFG puts a clock on the wires that reach every flip-flop at the same time
    BUFG serial_wires (.I(serial), .O(clk_serial));
    BUFG pixel_wires  (.I(pixel),  .O(clk_pixel));

endmodule
