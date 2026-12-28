// Sends 10 bits one after another over one pair of HDMI wires, the lowest bit first.
// The chip has a part for this next to every pin, called OSERDESE2. It sends a bit on both edges
// of clk_serial, so 5 clocks are enough for 10 bits. One part holds 8 bits, so we need two.
module serialiser (
  input  logic       clk_pixel,     // a new code every clock
  input  logic       clk_serial,    // exactly 5 times as fast
  input  logic       rst,
  input  logic [9:0] code,
  output logic       out_p, out_n   // the same bit twice, the second one upside down
);
    logic one_bit, from_second_1, from_second_2;

    OSERDESE2 #(
        .DATA_RATE_OQ("DDR"), .DATA_RATE_TQ("SDR"), .DATA_WIDTH(10), .TRISTATE_WIDTH(1), .SERDES_MODE("MASTER")
    ) first (
        .CLK(clk_serial), .CLKDIV(clk_pixel), .RST(rst), .OCE(1'b1),
        .D1(code[0]), .D2(code[1]), .D3(code[2]), .D4(code[3]),
        .D5(code[4]), .D6(code[5]), .D7(code[6]), .D8(code[7]),
        .SHIFTIN1(from_second_1), .SHIFTIN2(from_second_2), .SHIFTOUT1(), .SHIFTOUT2(),
        .OQ(one_bit), .OFB(), .TQ(), .TFB(), .TBYTEOUT(),
        .T1(1'b0), .T2(1'b0), .T3(1'b0), .T4(1'b0), .TBYTEIN(1'b0), .TCE(1'b0)
    );

    OSERDESE2 #(
        .DATA_RATE_OQ("DDR"), .DATA_RATE_TQ("SDR"), .DATA_WIDTH(10), .TRISTATE_WIDTH(1), .SERDES_MODE("SLAVE")
    ) second (
        .CLK(clk_serial), .CLKDIV(clk_pixel), .RST(rst), .OCE(1'b1),
        .D1(1'b0), .D2(1'b0), .D3(code[8]), .D4(code[9]),    // the second one starts at D3
        .D5(1'b0), .D6(1'b0), .D7(1'b0), .D8(1'b0),
        .SHIFTIN1(1'b0), .SHIFTIN2(1'b0), .SHIFTOUT1(from_second_1), .SHIFTOUT2(from_second_2),
        .OQ(), .OFB(), .TQ(), .TFB(), .TBYTEOUT(),
        .T1(1'b0), .T2(1'b0), .T3(1'b0), .T4(1'b0), .TBYTEIN(1'b0), .TCE(1'b0)
    );

    OBUFDS #(.IOSTANDARD("TMDS_33")) pair (.I(one_bit), .O(out_p), .OB(out_n));

endmodule
