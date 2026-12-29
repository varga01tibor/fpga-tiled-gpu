// The whole design for the PYNQ-Z1 with the pictures in the board's DRAM: the Arm processor, two ports to
// its DRAM, the clocks, the GPU and the HDMI pins. (top.sv is the one with the pictures in block RAM.)
module top_dram #(
  parameter VERSION = 2      // 0 = gpu_dram, 1 = tile_gpu, 2 = tile_gpu2. "make fpga GPU=..." sets it.
) (
  // the HDMI OUT port
  output logic        hdmi_clk_p, hdmi_clk_n,
  output logic [2:0]  hdmi_p, hdmi_n,        // 0 = blue, 1 = green, 2 = red
  // the four small lights, LD0 to LD3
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
    // ---- clocks, and a reset for each that stays on until the clocks are steady ----
    logic clk_100, clk_gpu, clk_pixel, clk_serial, ready;

    clocks clocks (
        .clk_100(clk_100), .clk_serial(clk_serial), .clk_pixel(clk_pixel), .clk_gpu(clk_gpu), .ready(ready)
    );

    (* ASYNC_REG = "TRUE" *) logic [1:0] rst_gpu = '1, rst_pixel = '1;
    always_ff @(posedge clk_gpu)   rst_gpu   <= {rst_gpu[0], !ready};
    always_ff @(posedge clk_pixel) rst_pixel <= {rst_pixel[0], !ready};

    // ---- the Arm processor. It sees the FPGA as 64 KB of memory at address 0x40000000. ----
    logic        cpu_en;
    logic [3:0]  cpu_we;             // one bit for each byte
    logic [15:0] cpu_addr;
    logic [31:0] cpu_data_in, cpu_data_out;

    // ---- two of the chip's four ports to the DRAM. Here we ask, and the DRAM answers. ----
    // The ports speak AXI. A name on the left below is AXI's own (aw = the address of a write, w = its words,
    // b = the answer to it, ar = the address of a read, r = the words that come back), and the name in the
    // brackets is the one from dram_writer.sv or dram_reader.sv.
    logic        dram_ready, dram_add_ready, burst_done, burst_last, queue1_ready, queue2_ready;
    logic        arvalid, arready, rvalid, depth_arvalid, depth_arready, depth_rvalid;
    logic [1:0]  burst_error;
    logic [3:0]  burst_count, arlen;
    logic [7:0]  burst_bytes;
    logic [31:0] burst_addr, araddr, depth_araddr;
    logic [63:0] burst_data, rdata, depth_rdata;

    arm_wrapper arm (
        .clk_100(clk_100), .clk_gpu(clk_gpu), .clk_pixel(clk_pixel), .rst_gpu_n(!rst_gpu[1]),
        .cpu_en(cpu_en), .cpu_we(cpu_we), .cpu_addr(cpu_addr), .cpu_din(cpu_data_in), .cpu_dout(cpu_data_out),
        .cpu_clk(), .cpu_rst(),
        // the first port, S_AXI_HP0: the GPU writes its picture
        .dram_write_awvalid(queue2_ready), .dram_write_awready(dram_add_ready), .dram_write_awaddr(burst_addr), .dram_write_awlen(burst_count),
        .dram_write_wvalid(queue1_ready), .dram_write_wready(dram_ready), .dram_write_wdata(burst_data), .dram_write_wlast(burst_last),
        .dram_write_wstrb(burst_bytes), .dram_write_bvalid(burst_done), .dram_write_bresp(burst_error),
        // and the basic GPU also reads old depths there, one word at a time
        .dram_write_arvalid(depth_arvalid), .dram_write_arready(depth_arready), .dram_write_araddr(depth_araddr), .dram_write_arlen(4'd0),
        .dram_write_rvalid(depth_rvalid), .dram_write_rdata(depth_rdata),
        // the second port, S_AXI_HP1: the picture comes back for the monitor
        .dram_read_arvalid(arvalid), .dram_read_arready(arready), .dram_read_araddr(araddr), .dram_read_arlen(arlen),
        .dram_read_rvalid(rvalid), .dram_read_rdata(rdata),
        // These never change. We always have time for an answer (ready). A word has 8 bytes (size 3 means 2^3),
        // and the words of a burst lie one after the other in the DRAM (burst 1).
        // The rest means: normal memory, nothing special.
        .dram_write_bready(1'b1), .dram_write_rready(1'b1), .dram_read_rready(1'b1),
        .dram_write_awsize(3'd3), .dram_write_awburst(2'd1), .dram_write_awcache(4'b0011), .dram_write_awid(6'b0),
        .dram_write_awlock(2'b0), .dram_write_awprot(3'b0), .dram_write_awqos(4'b0), .dram_write_wid(6'b0), .dram_write_bid(),
        .dram_write_arsize(3'd3), .dram_write_arburst(2'd1), .dram_write_arcache(4'b0011), .dram_write_arid(6'b0),
        .dram_write_arlock(2'b0), .dram_write_arprot(3'b0), .dram_write_arqos(4'b0),
        .dram_write_rid(), .dram_write_rlast(), .dram_write_rresp(),
        .dram_read_arsize(3'd3), .dram_read_arburst(2'd1), .dram_read_arcache(4'b0011), .dram_read_arid(6'b0),
        .dram_read_arlock(2'b0), .dram_read_arprot(3'b0), .dram_read_arqos(4'b0),
        .dram_read_rid(), .dram_read_rlast(), .dram_read_rresp(),
        // The second port could also write, but it never does.
        .dram_read_awvalid(1'b0), .dram_read_wvalid(1'b0), .dram_read_bready(1'b0),
        .DDR_addr(DDR_addr), .DDR_ba(DDR_ba), .DDR_cas_n(DDR_cas_n), .DDR_ck_n(DDR_ck_n), .DDR_ck_p(DDR_ck_p),
        .DDR_cke(DDR_cke), .DDR_cs_n(DDR_cs_n), .DDR_dm(DDR_dm), .DDR_dq(DDR_dq), .DDR_dqs_n(DDR_dqs_n),
        .DDR_dqs_p(DDR_dqs_p), .DDR_odt(DDR_odt), .DDR_ras_n(DDR_ras_n), .DDR_reset_n(DDR_reset_n), .DDR_we_n(DDR_we_n),
        .FIXED_IO_ddr_vrn(FIXED_IO_ddr_vrn), .FIXED_IO_ddr_vrp(FIXED_IO_ddr_vrp), .FIXED_IO_mio(FIXED_IO_mio),
        .FIXED_IO_ps_clk(FIXED_IO_ps_clk), .FIXED_IO_ps_porb(FIXED_IO_ps_porb), .FIXED_IO_ps_srstb(FIXED_IO_ps_srstb)
    );

    // ---- the GPU, its pictures and the HDMI signal ----
    logic [9:0] red, green, blue;

    // Only one of these two gets built
    if (VERSION == 0) begin : basic
        gpu_system_dram_basic gpu_system (
            .clk_gpu(clk_gpu), .rst_gpu(rst_gpu[1]), .clk_pixel(clk_pixel), .rst_pixel(rst_pixel[1]),
            .cpu_we(cpu_en && cpu_we == 4'b1111), .cpu_addr(cpu_addr), .cpu_data_in(cpu_data_in), .cpu_data_out(cpu_data_out),
            .red(red), .green(green), .blue(blue), .led(led),
            .dram_ready(dram_ready), .dram_add_ready(dram_add_ready), .burst_done(burst_done), .burst_error(burst_error),
            .burst_data(burst_data), .burst_addr(burst_addr), .burst_last(burst_last), .burst_bytes(burst_bytes),
            .queue1_ready(queue1_ready), .queue2_ready(queue2_ready), .burst_count(burst_count),
            .depth_arvalid(depth_arvalid), .depth_araddr(depth_araddr), .depth_arready(depth_arready),
            .depth_rvalid(depth_rvalid), .depth_rdata(depth_rdata),
            .arvalid(arvalid), .araddr(araddr), .arlen(arlen), .arready(arready), .rvalid(rvalid), .rdata(rdata)
        );
    end
    else begin : tiles
        gpu_system_dram #(.VERSION(VERSION)) gpu_system (
            .clk_gpu(clk_gpu), .rst_gpu(rst_gpu[1]), .clk_pixel(clk_pixel), .rst_pixel(rst_pixel[1]),
            .cpu_we(cpu_en && cpu_we == 4'b1111), .cpu_addr(cpu_addr), .cpu_data_in(cpu_data_in), .cpu_data_out(cpu_data_out),
            .red(red), .green(green), .blue(blue), .led(led),
            .dram_ready(dram_ready), .dram_add_ready(dram_add_ready), .burst_done(burst_done), .burst_error(burst_error),
            .burst_data(burst_data), .burst_addr(burst_addr), .burst_last(burst_last),
            .queue1_ready(queue1_ready), .queue2_ready(queue2_ready), .burst_count(burst_count),
            .arvalid(arvalid), .araddr(araddr), .arlen(arlen), .arready(arready), .rvalid(rvalid), .rdata(rdata)
        );
        assign burst_bytes   = 8'hFF;      // a tile's rows are always whole words
        assign depth_arvalid = 0;          // and its depths stay in the FPGA
        assign depth_araddr  = 0;
    end

    // ---- four pairs of wires go to the monitor. The last one is a clock: 5 bits low, 5 bits high. ----
    serialiser send_blue  (.clk_pixel(clk_pixel), .clk_serial(clk_serial), .rst(rst_pixel[1]), .code(blue),          .out_p(hdmi_p[0]),  .out_n(hdmi_n[0]));
    serialiser send_green (.clk_pixel(clk_pixel), .clk_serial(clk_serial), .rst(rst_pixel[1]), .code(green),         .out_p(hdmi_p[1]),  .out_n(hdmi_n[1]));
    serialiser send_red   (.clk_pixel(clk_pixel), .clk_serial(clk_serial), .rst(rst_pixel[1]), .code(red),           .out_p(hdmi_p[2]),  .out_n(hdmi_n[2]));
    serialiser send_clock (.clk_pixel(clk_pixel), .clk_serial(clk_serial), .rst(rst_pixel[1]), .code(10'b1111100000), .out_p(hdmi_clk_p), .out_n(hdmi_clk_n));

endmodule
