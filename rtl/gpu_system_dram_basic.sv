// Everything around the basic GPU, with both pictures and its depth buffer in the DRAM:
//   gpu_dram --> dram_writer_basic --> DRAM --> dram_reader --> hdmi
// The old depths also come back from the DRAM, straight to gpu_dram. The tile GPUs don't need that, because the depth
// buffer of one tile fits on the chip.
//
// Where everything is in our piece of DRAM (every pixel takes 2 bytes, so each of them has 153,600 bytes):
//   dram_start              picture 0
//   dram_start + 153,600    picture 1
//   dram_start + 307,200    the depth buffer
module gpu_system_dram_basic #(
  parameter WIDTH  = 320,    // size of the GPU's picture. The monitor shows every pixel as 2x2.
  parameter HEIGHT = 240
) (
  input  logic        clk_gpu, rst_gpu,        // the GPU, the CPU's port and the DRAM's first port
  input  logic        clk_pixel, rst_pixel,    // the monitor and the DRAM's second port, 25.2 MHz
  // the CPU reads and writes 32 bits at a time
  input  logic        cpu_we,
  input  logic [15:0] cpu_addr,
  input  logic [31:0] cpu_data_in,
  output logic [31:0] cpu_data_out,            // one clock after cpu_addr
  // the monitor
  output logic [9:0]  red, green, blue,        // 10 bits per pixel for each colour
  // four lights that show what's going on
  output logic [3:0]  led,
  // the DRAM's first port, writing: colours and new depths go in (see dram_writer_basic.sv)
  input  logic        dram_ready, dram_add_ready, burst_done,
  input  logic [1:0]  burst_error,             // 0 = fine
  output logic [63:0] burst_data,
  output logic [7:0]  burst_bytes,
  output logic [31:0] burst_addr,
  output logic        burst_last, queue1_ready, queue2_ready,
  output logic [3:0]  burst_count,
  // the DRAM's first port, reading: old depths come out, always one word (see gpu_dram.sv)
  output logic        depth_arvalid,
  output logic [31:0] depth_araddr,
  input  logic        depth_arready,
  input  logic        depth_rvalid,
  input  logic [63:0] depth_rdata,
  // the DRAM's second port: the monitor's pixels come out (see dram_reader.sv)
  output logic        arvalid,
  output logic [31:0] araddr,
  output logic [3:0]  arlen,
  input  logic        arready,
  input  logic        rvalid,
  input  logic [63:0] rdata
);
    // copies of signals from the other clock, see "two signals go from one clock to the other"
    (* ASYNC_REG = "TRUE" *) logic [1:0] vblank_gpu, show_buffer;

    // ---- the CPU's port and the triangle list ----
    localparam PICTURE_BYTES = WIDTH*HEIGHT*2;     // every pixel takes 2 bytes

    logic         go, done, busy, no_waiting;
    logic [15:0]  tri_count, tri_index;
    logic [167:0] tri_data;
    logic [31:0]  pictures;
    logic         dram_on;
    logic [31:0]  dram_start;
    logic         tile_done, reader_busy, reader_late;

    cpu_port #(.DRAM_BYTES(3*PICTURE_BYTES)) cpu_port (
        .clk(clk_gpu), .rst(rst_gpu),
        .we(cpu_we), .addr(cpu_addr), .data_in(cpu_data_in), .data_out(cpu_data_out),
        .go(go), .no_waiting(no_waiting), .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
        .done(done), .busy(busy), .pictures(pictures),
        .dram_on(dram_on), .dram_start(dram_start),
        .tile_done(tile_done && !busy),            // while the GPU is busy, an old depth can be on its way too
        .burst_done(burst_done), .burst_error(burst_error),
        .reader_busy(reader_busy), .reader_late(reader_late)
    );

    // ---- where is everything? ----
    logic        draw_buffer;                      // the GPU draws picture 0 or 1, and the monitor shows the other one
    logic [31:0] draw_start, show_start, depth_start;

    assign draw_start  = dram_start + (draw_buffer    ? PICTURE_BYTES : 0);
    assign show_start  = dram_start + (show_buffer[1] ? PICTURE_BYTES : 0);
    assign depth_start = dram_start + 2*PICTURE_BYTES;

    // ---- the GPU ----
    logic               we, to_depth, clearing, queue_has_space;
    logic signed [9:0]  x, y;
    logic [11:0]        rgb;
    logic [15:0]        new_depth;
    logic               vblank;

    gpu_dram #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) gpu (
        .clk(clk_gpu), .rst(rst_gpu), .go(go),
        .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
        .we(we), .x(x), .y(y), .rgb(rgb), .draw_buffer(draw_buffer),
        .vblank(vblank_gpu[1] || no_waiting), .done(done),
        .new_depth(new_depth), .to_depth(to_depth), .clearing(clearing),
        .tile_done(tile_done), .queue_has_space(queue_has_space),
        .depth_start_add(depth_start),
        .depth_arvalid(depth_arvalid), .depth_araddr(depth_araddr), .depth_arready(depth_arready),
        .depth_rvalid(depth_rvalid), .depth_rdata(depth_rdata)
    );

    // ---- from the GPU to the DRAM ----
    dram_writer_basic #(.WIDTH(WIDTH)) dram_writer_basic (
        .clk(clk_gpu), .rst(rst_gpu),
        .buffer_start_add(draw_start), .depth_start_add(depth_start),
        .we(we), .to_depth(to_depth), .clearing(clearing), .x(x), .y(y), .rgb(rgb), .new_depth(new_depth),
        .tile_done(tile_done), .queue_has_space(queue_has_space),
        .dram_ready(dram_ready), .dram_add_ready(dram_add_ready), .burst_done(burst_done),
        .burst_data(burst_data), .burst_bytes(burst_bytes), .burst_addr(burst_addr), .burst_last(burst_last),
        .queue1_ready(queue1_ready), .queue2_ready(queue2_ready), .burst_count(burst_count)
    );

    // ---- from the DRAM to the monitor ----
    logic [9:0]  screen_x, screen_y;
    logic [11:0] screen_rgb;

    dram_reader #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) dram_reader (
        .clk(clk_pixel), .rst(rst_pixel), .dram_on(dram_on), .buffer_start_add(show_start),
        .screen_x(screen_x), .screen_y(screen_y), .rgb(screen_rgb),
        .arvalid(arvalid), .araddr(araddr), .arlen(arlen), .arready(arready),
        .rvalid(rvalid), .rdata(rdata),
        .busy(reader_busy), .late(reader_late)
    );

    hdmi hdmi (
        .clk(clk_pixel), .rst(rst_pixel),
        .x(screen_x), .y(screen_y), .rgb(screen_rgb), .vblank(vblank),
        .red(red), .green(green), .blue(blue)
    );

    // ---- two signals go from one clock to the other ----
    // They can change just as the other clock ticks, so each one first goes through two flip-flops.
    // (cpu_port and dram_reader do the same with the other signals that cross over.)
    always_ff @(posedge clk_gpu)   vblank_gpu  <= {vblank_gpu[0], vblank};
    always_ff @(posedge clk_pixel) show_buffer <= {show_buffer[0], !draw_buffer};

    // ---- lights ----
    logic [5:0] refreshes;
    logic       old_vblank;

    always_ff @(posedge clk_pixel) begin
        old_vblank <= vblank;
        if (rst_pixel) refreshes <= 0;
        else if (vblank && !old_vblank) refreshes <= refreshes + 1;
    end

    assign led[0] = !rst_gpu;       // the FPGA is loaded and its clocks are running
    assign led[1] = refreshes[5];   // blinks once a second while the HDMI signal runs
    assign led[2] = pictures[5];    // blinks once a second while the GPU draws 60 pictures a second
    assign led[3] = busy;           // the GPU is drawing, or waiting for the monitor

endmodule
