// Everything around the GPU that a board needs: the CPU's port with the triangle list, the two
// pictures, and the HDMI signal. Nothing in here is special to one FPGA, so it can be simulated.
module gpu_system #(
  parameter WIDTH   = 320,   // size of the GPU's picture. The monitor shows every pixel as 2x2.
  parameter HEIGHT  = 240,
  parameter VERSION = 2      // which GPU: 0 = gpu (the basic one), 1 = tile_gpu, 2 = tile_gpu2 (tiles and sorting)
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
  output logic [3:0]  led
);
    localparam ADDR_BITS = $clog2(WIDTH*HEIGHT);

    // ---- the GPU and its triangle list ----
    logic               go, done, busy, no_waiting;
    logic [15:0]        tri_count, tri_index;
    logic [167:0]       tri_data;
    logic               we, draw_buffer;
    logic signed [9:0]  x, y;
    logic [11:0]        rgb;
    logic [31:0]        pictures;
    logic               vblank;
    (* ASYNC_REG = "TRUE" *) logic [1:0] vblank_gpu, show_buffer;   // see the last section

    cpu_port cpu_port (
        .clk(clk_gpu), .rst(rst_gpu),
        .we(cpu_we), .addr(cpu_addr), .data_in(cpu_data_in), .data_out(cpu_data_out),
        .go(go), .no_waiting(no_waiting), .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
        .done(done), .busy(busy), .pictures(pictures),
        // only for gpu_system_dram
        .dram_on(), .dram_start(), .tile_done(1'b1), .burst_done(1'b0), .burst_error(2'd0),
        .reader_busy(1'b0), .reader_late(1'b0)
    );

    // Only one of these three gets built. Their ports are the same, except for two names, and two more inputs that
    // the tile GPUs have for the DRAM version (see gpu_system_dram.sv).
    if (VERSION == 0) begin : basic
        gpu #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) gpu (
            .clk(clk_gpu), .rst(rst_gpu), .go(go),
            .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
            .we(we), .x(x), .y(y), .rgb(rgb), .draw_buffer(draw_buffer),
            .vblank(vblank_gpu[1] || no_waiting), .done(done)
        );
    end
    else if (VERSION == 1) begin : tiles
        tile_gpu #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) gpu (
            .clk(clk_gpu), .rst(rst_gpu), .go(go),
            .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
            .flush_we(we), .x(x), .y(y), .rgb_out(rgb), .draw_buffer(draw_buffer),
            .vblank(vblank_gpu[1] || no_waiting), .done(done),
            .tile_done(1'b1), .queue_has_space(1'b1)     // a block RAM takes every pixel straight away
        );
    end
    else begin : tiles_and_sorting
        tile_gpu2 #(.WIDTH(WIDTH), .HEIGHT(HEIGHT)) gpu (
            .clk(clk_gpu), .rst(rst_gpu), .go(go),
            .tri_count(tri_count), .tri_index(tri_index), .tri_data(tri_data),
            .flush_we(we), .x(x), .y(y), .rgb_out(rgb), .draw_buffer(draw_buffer),
            .vblank(vblank_gpu[1] || no_waiting), .done(done),
            .tile_done(1'b1), .queue_has_space(1'b1)
        );
    end

    // ---- the two pictures: the GPU draws into one while the monitor shows the other ----
    logic [ADDR_BITS-1:0] write_addr, show_addr;
    logic [11:0]          write_rgb;
    logic [1:0]           write_we;
    logic [1:0][11:0]     shown;
    genvar i;

    // Everything the GPU writes waits here for one clock, so that working out y*320 + x
    // doesn't slow the GPU down.
    always_ff @(posedge clk_gpu) begin
        write_addr  <= ADDR_BITS'(y*WIDTH + x);
        write_rgb   <= rgb;
        write_we[0] <= we && !draw_buffer;
        write_we[1] <= we && draw_buffer;
    end

    for (i = 0; i < 2; i++) begin : pictures_memory
        two_port_memory #(.WORDS(WIDTH*HEIGHT), .BITS(12)) picture (
            .write_clk  (clk_gpu),
            .we         (write_we[i]),
            .write_addr (write_addr),
            .data_in    (write_rgb),
            .read_clk   (clk_pixel),
            .read_addr  (show_addr),
            .data_out   (shown[i])
        );
    end

    // ---- the monitor ----
    logic [9:0] screen_x, screen_y;

    // half of x and y, because every pixel is shown as 2x2
    assign show_addr = ADDR_BITS'(screen_y[9:1]*WIDTH + screen_x[9:1]);

    hdmi hdmi (
        .clk(clk_pixel), .rst(rst_pixel),
        .x(screen_x), .y(screen_y), .rgb(shown[show_buffer[1]]), .vblank(vblank),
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
