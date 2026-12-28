// Like memory.sv, but one side can write while the other side reads.
// Each side has its own clock, so the GPU and the monitor can run at different speeds.
module two_port_memory #(
  parameter WORDS = 320*240,   // how many words it holds
  parameter BITS  = 12         // size of one word
) (
  input  logic                     write_clk, we,
  input  logic [$clog2(WORDS)-1:0] write_addr,
  input  logic [BITS-1:0]          data_in,
  input  logic                     read_clk,
  input  logic [$clog2(WORDS)-1:0] read_addr,
  output logic [BITS-1:0]          data_out    // one read_clk after read_addr
);
    logic [BITS-1:0] ram [WORDS];

    always_ff @(posedge write_clk) begin
        if (we) ram[write_addr] <= data_in;
    end

    always_ff @(posedge read_clk) begin
        data_out <= ram[read_addr];
    end

endmodule
