// A block RAM. Each clock it can write one word, and it reads the word at addr.
// The word it reads comes out one clock later.
module memory #(
  parameter WORDS = 320*240,   // how many words it holds
  parameter BITS  = 16         // size of one word
) (
  input  logic                     clk, we,
  input  logic [$clog2(WORDS)-1:0] addr,
  input  logic [BITS-1:0]          data_in,
  output logic [BITS-1:0]          data_out   // one clock after addr
);
    logic [BITS-1:0] ram [WORDS];

    always_ff @(posedge clk) begin
        if (we) ram[addr] <= data_in;
        data_out <= ram[addr];
    end

endmodule
