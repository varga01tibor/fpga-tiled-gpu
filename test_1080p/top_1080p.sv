// The whole design of the 1080p test for the PYNQ-Z1. It's like board/top.sv, but instead of a GPU
// it has a test picture. The Arm processor loads this file and gives us its 100 MHz clock, and
// that's all it does here.
module top_1080p (
  // the HDMI OUT port
  output logic        hdmi_clk_p, hdmi_clk_n,
  output logic [2:0]  hdmi_p, hdmi_n,        // 0 = blue, 1 = green, 2 = red
  // the two slide switches SW0 and SW1, and the four small lights LD0 to LD3
  input  logic [1:0]  switches,
  output logic [3:0]  led,
  // These belong to the Arm processor: its memory, clock, SD card, Ethernet and USB.
  // They only pass through here.
  inout  wire  [14:0] DDR_addr,
  inout  wire  [2:0]  DDR_ba,
  inout  wire         DDR_cas_n, DDR_ck_n, DDR_ck_p, DDR_cke, DDR_cs_n,
  inout  wire  [3:0]  DDR_dm,
  inout  wire  [31:0] DDR_dq,
  inout  wire  [3:0]  DDR_dqs_n, DDR_dqs_p,
  inout  wire         DDR_odt, DDR_ras_n, DDR_reset_n, DDR_we_n,
  inout  wire         FIXED_IO_ddr_vrn, FIXED_IO_ddr_vrp,
  inout  wire  [53:0] FIXED_IO_mio,
  inout  wire         FIXED_IO_ps_clk, FIXED_IO_ps_porb, FIXED_IO_ps_srstb
);
    // ---- clocks, and a reset that stays on until they are steady ----
    logic clk_100, clk_pixel, clk_serial, ready;

    clocks_1080p clocks (.clk_100(clk_100), .clk_serial(clk_serial), .clk_pixel(clk_pixel), .ready(ready));

    (* ASYNC_REG = "TRUE" *) logic [1:0] rst = '1;
    always_ff @(posedge clk_pixel) rst <= {rst[0], !ready};

    // ---- the Arm processor ----
    arm_wrapper arm (
        .clk_100(clk_100),
        .DDR_addr(DDR_addr), .DDR_ba(DDR_ba), .DDR_cas_n(DDR_cas_n), .DDR_ck_n(DDR_ck_n), .DDR_ck_p(DDR_ck_p),
        .DDR_cke(DDR_cke), .DDR_cs_n(DDR_cs_n), .DDR_dm(DDR_dm), .DDR_dq(DDR_dq), .DDR_dqs_n(DDR_dqs_n),
        .DDR_dqs_p(DDR_dqs_p), .DDR_odt(DDR_odt), .DDR_ras_n(DDR_ras_n), .DDR_reset_n(DDR_reset_n), .DDR_we_n(DDR_we_n),
        .FIXED_IO_ddr_vrn(FIXED_IO_ddr_vrn), .FIXED_IO_ddr_vrp(FIXED_IO_ddr_vrp), .FIXED_IO_mio(FIXED_IO_mio),
        .FIXED_IO_ps_clk(FIXED_IO_ps_clk), .FIXED_IO_ps_porb(FIXED_IO_ps_porb), .FIXED_IO_ps_srstb(FIXED_IO_ps_srstb)
    );

    // ---- the test picture and the HDMI signal ----
    logic [9:0] red, green, blue;

    test_1080p test (
        .clk(clk_pixel), .rst(rst[1]), .switches(switches), .red(red), .green(green), .blue(blue), .led(led)
    );

    // ---- four pairs of wires go to the monitor. The last one is a clock: 5 bits low, 5 bits high. ----
    serialiser send_blue  (.clk_pixel(clk_pixel), .clk_serial(clk_serial), .rst(rst[1]), .code(blue),          .out_p(hdmi_p[0]),  .out_n(hdmi_n[0]));
    serialiser send_green (.clk_pixel(clk_pixel), .clk_serial(clk_serial), .rst(rst[1]), .code(green),         .out_p(hdmi_p[1]),  .out_n(hdmi_n[1]));
    serialiser send_red   (.clk_pixel(clk_pixel), .clk_serial(clk_serial), .rst(rst[1]), .code(red),           .out_p(hdmi_p[2]),  .out_n(hdmi_n[2]));
    serialiser send_clock (.clk_pixel(clk_pixel), .clk_serial(clk_serial), .rst(rst[1]), .code(10'b1111100000), .out_p(hdmi_clk_p), .out_n(hdmi_clk_n));

endmodule
