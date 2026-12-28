// Everything around the GPU, like rtl/gpu_system.sv. The difference is that both pictures, and the
// depth buffer of the basic GPU, are in the board's DRAM. So there are two new parts: the way to
// the DRAM (dram_port.sv), and a buffer for two rows that the monitor reads from (row_buffer.sv).
//
// Where everything is in our piece of DRAM: it has three slots of the same size. One slot is
// big enough for a picture, rounded up to a power of 2, so an address is simply {slot, place in the slot}.
//   slot 0   picture 0       every pixel has 16 bits: 0000, red, green, blue
//   slot 1   picture 1
//   slot 2   depth buffer    16 bits per pixel too. The tile version leaves it empty.
//
// The CPU can see four more registers than the ones in rtl/cpu_port.sv:
//   0x8014   read:  how many bytes of DRAM we need
//            write: where they start. 0 means that we have to stop using them.
//   0x8018   bit 0: nothing is on its way to or from the DRAM
//            bit 1: the DRAM has refused something
//            bits 31 to 16: how many rows came too late for the monitor
//   0x801C   how often the GPU read from the DRAM for the last picture
//   0x8020   how many clocks it waited for all of those reads together
module dram_system #(
  parameter WIDTH   = 320,   // size of the GPU's picture. The monitor shows every pixel as 2x2.
  parameter HEIGHT  = 240,
  parameter VERSION = 0      // which GPU: 0 = gpu_dram (the basic one), 1 = tile_gpu2_dram (tiles and sorting)
) (
  input  logic        clk_gpu, rst_gpu,        // the GPU, the CPU's port and the DRAM's port
  input  logic        clk_pixel, rst_pixel,    // the monitor, 25.2 MHz
  // the CPU reads and writes 32 bits at a time
  input  logic        cpu_we,
  input  logic [15:0] cpu_addr,
  input  logic [31:0] cpu_data_in,
  output logic [31:0] cpu_data_out,            // one clock after cpu_addr
  // the monitor
  output logic [9:0]  red, green, blue,        // 10 bits per pixel for each colour
  // four lights that show what's going on
  output logic [3:0]  led,
  // the DRAM, see dram_port.sv
  output logic        arvalid, arid,
  output logic [31:0] araddr,
  output logic [3:0]  arlen,
  input  logic        arready,
  input  logic        rvalid, rid, rlast,
  input  logic [63:0] rdata,
  input  logic [1:0]  rresp,
  output logic        awvalid,
  output logic [31:0] awaddr,
  output logic [3:0]  awlen,
  input  logic        awready,
  output logic        wvalid, wlast,
  output logic [63:0] wdata,
  output logic [7:0]  wstrb,
  input  logic        wready,
  input  logic        bvalid,
  input  logic [1:0]  bresp
);
    localparam SLOT_BITS = $clog2(WIDTH*HEIGHT*2);

    // ---- the CPU's port and the triangle list ----
    logic         go, done, busy, no_waiting;
    logic [15:0]  tri_count, tri_index;
    logic [167:0] tri_data;
    logic [31:0]  pictures, port_data;
    logic         on;                  // the CPU has told us where our piece of DRAM is
    logic [31:0]  start;               // and that's here

    // Without DRAM the GPU must not start, or it would write to somebody else's memory.
    // So a write to 0x8000 only gets through when we're on.
    cpu_port cpu_port (
        .clk(clk_gpu), .rst(rst_gpu),
        .we(cpu_we && (on || cpu_addr != 16'h8000)),
        .addr(cpu_addr), .data_in(cpu_data_in), .data_out(port_data),
        .go(go), .no_waiting(no_waiting), .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
        .done(done), .busy(busy), .pictures(pictures)
    );

    // ---- the four new registers ----
    logic [31:0] reads, last_reads, waited, last_waited, our_data;
    logic [15:0] late;
    logic        quiet, failed, ours;

    always_ff @(posedge clk_gpu) begin
        if (rst_gpu) on <= 0;
        else if (cpu_we && cpu_addr == 16'h8014) begin
            on <= (cpu_data_in != 0);
            if (cpu_data_in != 0) start <= cpu_data_in;    // when we stop, something may still need the old one
        end
    end

    always_ff @(posedge clk_gpu) begin
        ours <= 1;
        case (cpu_addr)
            16'h8014: our_data <= 32'd3 << SLOT_BITS;
            16'h8018: our_data <= {late, 14'b0, failed, quiet};
            16'h801C: our_data <= last_reads;
            16'h8020: our_data <= last_waited;
            default:  ours <= 0;
        endcase
    end

    assign cpu_data_out = ours ? our_data : port_data;

    // ---- the GPU ----
    logic        read, read_ready, read_valid, write, write_ready, writes_done;
    logic [23:0] read_addr, write_addr;
    logic [63:0] read_data, write_data;
    logic [4:0]  write_words;
    logic [7:0]  write_bytes;
    logic        draw_buffer, vblank;
    (* ASYNC_REG = "TRUE" *) logic [1:0] vblank_gpu;

    // vblank comes from the monitor's clock, so it goes through two flip-flops first
    always_ff @(posedge clk_gpu) vblank_gpu <= {vblank_gpu[0], vblank};

    // Only one of these two gets built
    if (VERSION == 0) begin : basic
        gpu_dram #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) gpu (
            .clk(clk_gpu), .rst(rst_gpu), .go(go),
            .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
            .read(read), .read_addr(read_addr), .read_ready(read_ready), .read_valid(read_valid), .read_data(read_data),
            .write(write), .write_addr(write_addr), .write_words(write_words), .write_data(write_data),
            .write_bytes(write_bytes), .write_ready(write_ready), .writes_done(writes_done),
            .draw_buffer(draw_buffer), .vblank(vblank_gpu[1] || no_waiting), .done(done)
        );
    end
    else begin : tiles_and_sorting
        tile_gpu2_dram #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) gpu (
            .clk(clk_gpu), .rst(rst_gpu), .go(go),
            .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
            .write(write), .write_addr(write_addr), .write_words(write_words), .write_data(write_data),
            .write_bytes(write_bytes), .write_ready(write_ready), .writes_done(writes_done),
            .draw_buffer(draw_buffer), .vblank(vblank_gpu[1] || no_waiting), .done(done)
        );
        assign read      = 0;          // it has its depth on the chip, so it never reads
        assign read_addr = 0;
    end

    // Count how often the GPU reads, and how long it waits for the answers
    logic reading;

    always_ff @(posedge clk_gpu) begin
        if (rst_gpu || read_valid) reading <= 0;
        else if (read && read_ready) reading <= 1;

        if (go) begin
            reads  <= 0;
            waited <= 0;
        end
        else begin
            if (read && read_ready) reads <= reads + 1;
            if ((read || reading) && !read_valid) waited <= waited + 1;
        end
        if (done) begin
            last_reads  <= reads;
            last_waited <= waited;
        end
    end

    // ---- the way to the DRAM ----
    logic        row_read, row_ready, row_valid;
    logic [23:0] row_addr;
    logic [63:0] row_data;

    dram_port dram_port (
        .clk(clk_gpu), .rst(rst_gpu), .start(start),
        .read(read), .read_addr(read_addr), .read_ready(read_ready), .read_valid(read_valid), .read_data(read_data),
        .row_read(row_read), .row_addr(row_addr), .row_ready(row_ready), .row_valid(row_valid), .row_data(row_data),
        .write(write), .write_addr(write_addr), .write_words(write_words), .write_data(write_data),
        .write_bytes(write_bytes), .write_ready(write_ready), .writes_done(writes_done),
        .quiet(quiet), .failed(failed),
        .arvalid(arvalid), .arid(arid), .araddr(araddr), .arlen(arlen), .arready(arready),
        .rvalid(rvalid), .rid(rid), .rlast(rlast), .rdata(rdata), .rresp(rresp),
        .awvalid(awvalid), .awaddr(awaddr), .awlen(awlen), .awready(awready),
        .wvalid(wvalid), .wlast(wlast), .wdata(wdata), .wstrb(wstrb), .wready(wready),
        .bvalid(bvalid), .bresp(bresp)
    );

    // ---- the monitor ----
    logic [9:0]  screen_x, screen_y;
    logic [11:0] screen_rgb;

    row_buffer #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) row_buffer (
        .clk_pixel(clk_pixel), .rst_pixel(rst_pixel),
        .screen_x(screen_x), .screen_y(screen_y), .rgb(screen_rgb),
        .clk(clk_gpu), .rst(rst_gpu), .on(on), .show_buffer(!draw_buffer),
        .row_read(row_read), .row_addr(row_addr), .row_ready(row_ready), .row_valid(row_valid), .row_data(row_data),
        .late(late)
    );

    hdmi hdmi (
        .clk(clk_pixel), .rst(rst_pixel),
        .x(screen_x), .y(screen_y), .rgb(screen_rgb), .vblank(vblank),
        .red(red), .green(green), .blue(blue)
    );

    // ---- lights, the same ones as in gpu_system.sv ----
    logic [5:0] refreshes;
    logic       old_vblank;

    always_ff @(posedge clk_pixel) begin
        old_vblank <= vblank;
        if (rst_pixel) refreshes <= 0;
        else if (vblank && !old_vblank) refreshes <= refreshes + 1;
    end

    assign led[0] = !rst_gpu;       // the FPGA is loaded and its clocks are running
    assign led[1] = refreshes[5];   // blinks once a second while the HDMI signal runs
    assign led[2] = pictures[5];    // blinks about once a second while the GPU draws 60 pictures a second
    assign led[3] = busy;           // the GPU is drawing, or waiting for the monitor

endmodule
