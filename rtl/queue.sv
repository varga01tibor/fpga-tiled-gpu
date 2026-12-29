module queue #(
  parameter LENGTH = 16,   // power of 2 so it wraps around
  parameter BITS  = 12     // size of entry
) (
  input  logic                     clk, rst,
  input  logic                     put_req,    // we want to put something in the fifo
  input  logic [BITS-1:0]          data_in,    // data that comes in
  input  logic                     out_req,      // the dram is ready to take one out, but it only leaves if valid is 1 too (handshake)

  output logic                     valid,      // do we have something to give
  output logic [BITS-1:0]          data_out
);

    logic [BITS-1:0] fifo [LENGTH];
    logic [$clog2(LENGTH)-1:0] back, front;

    always_ff @(posedge clk) begin
        if (put_req) begin
            fifo[back] <= data_in;
            back <= back + 1;
        end
        if (valid && out_req) begin
            front <= front + 1;
        end

        if (rst) begin
            back <= 0;
            front <= 0;
        end
    end


    always_comb begin
        valid = (front != back);
        data_out = fifo[front];
    end

endmodule
