// What the CPU can see of the FPGA: the triangle list, and a few registers.
// The CPU reads and writes 32 bits at a time. Addresses count bytes, like in C++.
//
//   0x0000 + 32*i   triangle i: seven words (the eighth is spare). board/gpu.hpp has the same layout.
//   0x8000          write 1 to start the GPU, or 3 to start it and not wait for the monitor.
//                   Reads 1 while the GPU is busy.
//   0x8004          how many triangles are in the list
//   0x8008          how many pictures are finished
//   0x800C          how many clocks the last picture took, from go to done
//   0x8010          always the letters GPU1, so the CPU can check that this design is loaded
//   0x8014          read: how many bytes of DRAM the two pictures need, or 0 if they are in block RAM
//                   write: the address where our piece of DRAM starts, or 0 to stop using it
//   0x8018          bit 0: nothing is on its way to or from the DRAM
//                   bit 1: the DRAM has refused a write
//                   bit 2: always 1, because we read through a port of its own
//                   bit 16: a row came too late for the monitor
module cpu_port #(
  parameter TRIANGLES  = 1024,
  parameter DRAM_BYTES = 0           // what the CPU reads at 0x8014
) (
  input  logic         clk, rst,
  // the CPU's side
  input  logic         we,
  input  logic [15:0]  addr,
  input  logic [31:0]  data_in,
  output logic [31:0]  data_out,     // one clock after addr
  // the GPU's side
  output logic         go,
  output logic         no_waiting,   // swap straight away, even in the middle of a picture
  output logic [15:0]  tri_count,
  input  logic [15:0]  tri_index,
  output logic [167:0] tri_data,     // one clock after tri_index
  input  logic         done,
  output logic         busy,
  output logic [31:0]  pictures,
  // Only for gpu_system_dram, where the two pictures are in the DRAM
  output logic         dram_on,      // the CPU has given us a piece of DRAM
  output logic [31:0]  dram_start,   // and that's where it starts
  input  logic         tile_done,    // from dram_writer: everything has been written
  input  logic         burst_done,   // the DRAM has answered a write
  input  logic [1:0]   burst_error,  // and that's the answer: 0 means that it's fine
  input  logic         reader_busy,  // from dram_reader: some words are still missing
  input  logic         reader_late   // from dram_reader: a row came too late for the monitor
);
    localparam ADDR_BITS = $clog2(TRIANGLES);

    logic [31:0] clocks, last_clocks;

    // The triangle list is seven memories next to each other, one for each word of a triangle.
    // The CPU writes one word at a time, and the GPU reads all seven at once.
    logic [6:0][31:0] word;
    genvar i;

    for (i = 0; i < 7; i++) begin : list
        two_port_memory #(.WORDS(TRIANGLES), .BITS(32)) words (
            .write_clk  (clk),
            .we         (we && !addr[15] && addr[4:2] == i),
            .write_addr (addr[5 +: ADDR_BITS]),
            .data_in    (data_in),
            .read_clk   (clk),
            .read_addr  (tri_index[ADDR_BITS-1:0]),
            .data_out   (word[i])
        );
    end

    // The corners are 16 bits each in C++, with x in the lower half. The GPU uses 10 of them.
    assign tri_data = {word[0][9:0], word[0][25:16],   // x0, y0
                       word[1][9:0], word[1][25:16],   // x1, y1
                       word[2][9:0], word[2][25:16],   // x2, y2
                       word[3], word[4], word[5],      // z0, z_right, z_down
                       word[6][11:0]};                 // colour

    // the CPU writes a register, and the GPU reports back
    always_ff @(posedge clk) begin
        go <= 0;
        if (rst) begin
            no_waiting  <= 0;
            tri_count   <= 0;
            busy        <= 0;
            pictures    <= 0;
            dram_on     <= 0;
            clocks      <= 0;
            last_clocks <= 0;
        end
        else begin
            clocks <= clocks + 1;
            if (we && addr == 16'h8004) tri_count <= data_in[15:0];
            // Without its piece of DRAM the GPU must not start, or it would write into Linux's own memory
            if (we && addr == 16'h8000 && data_in[0] && !busy && (dram_on || DRAM_BYTES == 0)) begin
                go         <= 1;
                busy       <= 1;
                clocks     <= 0;
                no_waiting <= data_in[1];
            end
            if (done) begin
                busy        <= 0;
                pictures    <= pictures + 1;
                last_clocks <= clocks;
            end
            if (we && addr == 16'h8014) begin
                dram_on <= (data_in != 0);
                if (data_in != 0) dram_start <= data_in;     // when we stop, the last row still needs it
            end
        end
    end

    // What the CPU can ask about the DRAM. The reader runs on the monitor's clock, so its two signals can
    // change just as our clock ticks. That's why they first go through two flip-flops.
    (* ASYNC_REG = "TRUE" *) logic [1:0] busy_here, late_here;
    logic refused;

    always_ff @(posedge clk) begin
        busy_here <= {busy_here[0], reader_busy};
        late_here <= {late_here[0], reader_late};
        if (rst) refused <= 0;
        else if (burst_done && burst_error != 0) refused <= 1;
    end

    // the CPU reads a register
    always_ff @(posedge clk) begin
        case (addr)
            16'h8000: data_out <= 32'(busy);
            16'h8004: data_out <= 32'(tri_count);
            16'h8008: data_out <= pictures;
            16'h800C: data_out <= last_clocks;
            16'h8010: data_out <= "GPU1";
            16'h8014: data_out <= DRAM_BYTES;
            16'h8018: data_out <= {15'b0, late_here[1], 13'b0, 1'b1, refused, tile_done && !busy_here[1]};
            default:  data_out <= 0;
        endcase
    end

endmodule
