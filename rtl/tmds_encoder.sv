// Turns 8 bits of colour into the 10 bits that go down an HDMI cable. This code is called TMDS.
//   Step 1 rewrites the 8 bits so that the wire changes as little as possible,
//          because every change makes some noise.
//   Step 2 flips them all if the wire has carried too many 1s or too many 0s so far,
//          because the monitor needs about the same number of each.
// The two extra bits say what was done, so the monitor can undo it.
module tmds_encoder (
  input  logic       clk, rst,
  input  logic [7:0] colour,
  input  logic       visible,     // high for a pixel, low in the breaks around the picture
  input  logic [1:0] sync,        // what to tell the monitor in those breaks
  output logic [9:0] code         // one clock later. The lowest bit goes down the cable first.
);
    logic              use_xnor, flip;
    logic        [8:0] step1;
    logic        [9:0] step2;
    logic signed [4:0] extra_ones;   // 1s minus 0s in the 8 bits from step 1
    logic signed [4:0] balance;      // 1s minus 0s sent so far in this row
    genvar i;

    // Step 1: every bit is the bit before it XOR (or XNOR) the next colour bit
    assign use_xnor = ($countones(colour) > 4) || ($countones(colour) == 4 && !colour[0]);
    assign step1[0] = colour[0];
    for (i = 1; i < 8; i++) begin : chain
        assign step1[i] = step1[i-1] ^ colour[i] ^ use_xnor;
    end
    assign step1[8] = !use_xnor;

    // Step 2: flip if these bits would push the balance further away from 0
    always_comb begin
        extra_ones = 5'(2*$countones(step1[7:0]) - 8);
        if (balance == 0 || extra_ones == 0) flip = use_xnor;
        else flip = (balance > 0) == (extra_ones > 0);
        step2 = {flip, step1[8], step1[7:0] ^ {8{flip}}};
    end

    always_ff @(posedge clk) begin
        if (rst || !visible) begin
            balance <= 0;
            case (sync)             // four codes that can never be a colour
                2'b00: code <= 10'b1101010100;
                2'b01: code <= 10'b0010101011;
                2'b10: code <= 10'b0101010100;
                2'b11: code <= 10'b1010101011;
            endcase
        end
        else begin
            balance <= balance + 5'(2*$countones(step2) - 10);
            code <= step2;
        end
    end

endmodule
