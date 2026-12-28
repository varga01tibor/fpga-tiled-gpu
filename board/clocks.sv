// Makes the three clocks we need from the Arm processor's 100 MHz clock.
// The chip has a part for this, called an MMCM. Inside, it makes one very fast clock,
// 100 MHz / 5 * 31.5 = 630 MHz, and every output is that clock divided by a number.
module clocks (
  input  logic clk_100,
  output logic clk_serial,   // 630 / 5  = 126 MHz, exactly 5 times clk_pixel
  output logic clk_pixel,    // 630 / 25 = 25.2 MHz
  output logic clk_gpu,      // 630 / 12 = 52.5 MHz
  output logic ready         // high once the clocks are steady
);
    logic feedback, serial, pixel, gpu;

    MMCME2_BASE #(
        .CLKIN1_PERIOD    (10.0),
        .DIVCLK_DIVIDE    (5),
        .CLKFBOUT_MULT_F  (31.5),
        .CLKOUT0_DIVIDE_F (5.0),
        .CLKOUT1_DIVIDE   (25),
        .CLKOUT2_DIVIDE   (12)
    ) mmcm (
        .CLKIN1   (clk_100),
        .CLKFBOUT (feedback),
        .CLKFBIN  (feedback),
        .CLKOUT0  (serial),
        .CLKOUT1  (pixel),
        .CLKOUT2  (gpu),
        .LOCKED   (ready),
        .PWRDWN   (1'b0),
        .RST      (1'b0),
        .CLKFBOUTB(), .CLKOUT0B(), .CLKOUT1B(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6()
    );

    // a BUFG puts a clock on the wires that reach every flip-flop at the same time
    BUFG serial_wires (.I(serial), .O(clk_serial));
    BUFG pixel_wires  (.I(pixel),  .O(clk_pixel));
    BUFG gpu_wires    (.I(gpu),    .O(clk_gpu));

endmodule
