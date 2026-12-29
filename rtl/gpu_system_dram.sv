// Everything around the GPU when its two pictures are in the board's DRAM:
//   tile_gpu2 -> dram_writer -> DRAM -> dram_reader -> hdmi
module gpu_system_dram #(
  parameter WIDTH   = 320,   // size of the GPU's picture. The monitor shows every pixel as 2x2.
  parameter HEIGHT  = 240,
  parameter VERSION = 2      // which GPU: 1 = tile_gpu, 2 = tile_gpu2 (tiles and sorting)
) (
  input  logic        clk_gpu, rst_gpu,        // the GPU and the CPU's port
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

  // The DRAM's first port, on clk_gpu. Everything that goes between dram_writer and the DRAM
  input logic dram_ready, dram_add_ready, burst_done, // the inputs from dram, is dram ready for data, address and is it done with a burst
  
  output queue1_ready, queue2_ready, // have the two queue got info to give?
  output logic        [63:0] burst_data,
  output logic        [31:0] burst_addr,  
  output logic               burst_last,
  output logic        [3:0]  burst_count,


  // the DRAM's second port, on clk_pixel. dram_reader gets the picture for the monitor here
  output logic        arvalid,
  output logic [31:0] araddr,
  output logic [3:0]  arlen,
  input  logic        arready, rvalid,
  input  logic [63:0] rdata,
  input  logic [1:0]  burst_error              // the DRAM's answer to a write, 0 = fine. Only cpu_port needs it
);
    // ---- the GPU and its triangle list ----
    logic               go, done, busy, no_waiting;
    logic [15:0]        tri_count, tri_index;
    logic [167:0]       tri_data;
    logic               we, draw_buffer;
    logic signed [9:0]  x, y;
    logic [11:0]        rgb;
    logic [31:0]        pictures;
    logic               vblank;
    logic               dram_on;               // the CPU has given us a piece of the DRAM
    logic [31:0]        dram_start;            // and this is its first address
    logic               reader_busy, reader_late;
   
    // The two wires that go from dram_writer back to the GPU
    logic tile_done, queue_has_space;

    (* ASYNC_REG = "TRUE" *) logic [1:0] vblank_gpu, show_buffer;   // see the last section

    cpu_port #(.DRAM_BYTES(2*WIDTH*HEIGHT*2)) cpu_port (    // two pictures, 2 bytes for every pixel
        .clk(clk_gpu), .rst(rst_gpu),
        .we(cpu_we), .addr(cpu_addr), .data_in(cpu_data_in), .data_out(cpu_data_out),
        .go(go), .no_waiting(no_waiting), .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
        .done(done), .busy(busy), .pictures(pictures),
        .dram_on(dram_on), .dram_start(dram_start), .tile_done(tile_done), .burst_done(burst_done), .burst_error(burst_error),
        .reader_busy(reader_busy), .reader_late(reader_late)
    );

    // Only one of these two gets built. Their ports are the same.
    if (VERSION == 1) begin : tiles
        tile_gpu #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) gpu (
            .clk(clk_gpu), .rst(rst_gpu), .go(go),
            .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
            .flush_we(we), .x(x), .y(y), .rgb_out(rgb), .draw_buffer(draw_buffer),
            .vblank(vblank_gpu[1] || no_waiting), .done(done),
            .tile_done(tile_done), .queue_has_space(queue_has_space)     
        );
    end
    else begin : tiles_and_sorting
        tile_gpu2 #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) gpu (
            .clk(clk_gpu), .rst(rst_gpu), .go(go),
            .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
            .flush_we(we), .x(x), .y(y), .rgb_out(rgb), .draw_buffer(draw_buffer),
            .vblank(vblank_gpu[1] || no_waiting), .done(done),
            .tile_done(tile_done), .queue_has_space(queue_has_space)     
        );
    end

    // The two pictures: the GPU draws into one while the monitor shows the other ----
    // The address where the picture that the GPU draws starts
    logic        [31:0] buffer_start_add;
    assign buffer_start_add = dram_start + (draw_buffer ? (WIDTH*HEIGHT*2) : 0);

    // Dram_writer

    dram_writer #(
        .WIDTH(WIDTH)
     ) dram_writer (
        .clk             (clk_gpu),
        .rst             (rst_gpu),
        .buffer_start_add(buffer_start_add),
        .flush_we        (we),
        .x               (x),
        .y               (y),
        .rgb             (rgb),
        .tile_done       (tile_done),
        .queue_has_space (queue_has_space),
        .dram_ready      (dram_ready),
        .dram_add_ready  (dram_add_ready),
        .burst_done      (burst_done),
        .burst_data      (burst_data),
        .burst_addr      (burst_addr),
        .burst_last      (burst_last),
        .queue1_ready    (queue1_ready),
        .queue2_ready    (queue2_ready),
        .burst_count     (burst_count)
    );

    // ---- the monitor ----
    logic [9:0]  screen_x, screen_y;
    logic [11:0] screen_rgb;
    logic [31:0] show_start;

    assign show_start = dram_start + (show_buffer[1] ? WIDTH*HEIGHT*2 : 0);

    dram_reader #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) dram_reader (
        .clk(clk_pixel), .rst(rst_pixel), .dram_on(dram_on), .buffer_start_add(show_start),
        .screen_x(screen_x), .screen_y(screen_y), .rgb(screen_rgb),
        .arvalid(arvalid), .araddr(araddr), .arlen(arlen), .arready(arready), .rvalid(rvalid), .rdata(rdata),
        .busy(reader_busy), .late(reader_late)
    );

    hdmi hdmi (
        .clk(clk_pixel), .rst(rst_pixel),
        .x(screen_x), .y(screen_y), .rgb(screen_rgb), .vblank(vblank),
        .red(red), .green(green), .blue(blue)
    );

    // ---- two signals go from one clock to the other ----
    // They can change just as the other clock ticks, so each one first goes through two flip-flops.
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
