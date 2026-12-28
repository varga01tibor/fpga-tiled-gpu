// tile_gpu2.sv, but both pictures are in the board's DRAM. The drawing hasn't changed at all, because the
// depths and colours of the current tile are still on the chip. What's different:
//   ports    flush_we, x, y and rgb_out don't leave the GPU any more. They go into tile_queue.sv, and
//            from there the finished tiles go to the DRAM (see dram_port.sv).
//   FETCH    after a tile's last triangle, it waits until the queue has room for a whole tile
//   SWAP     also waits until the whole picture has arrived in the DRAM
module tile_gpu2_dram #(
  parameter WIDTH  = 320,    // screen size in pixels, up to 512 each
  parameter HEIGHT = 240,     // (10-bit signed coordinates stop at 511)
  parameter TILE_SIZE = 16,     // TILE sizes, 16 x 16 for now
  parameter COLOR_SIZE = 12,     // Color data size, 12 for now
  parameter DEPTH_SIZE = 16,     // Size of the depth/z coordinate, 16 for now
  // these three are only passed on to sort_gpu
  parameter COUNT_LENGTH = (WIDTH/TILE_SIZE) * (HEIGHT/TILE_SIZE), // number of tiles, 300 for now
  parameter COUNT_SIZE = 8,     // size of one tile's triangle count (in bits)
  parameter TRIANGLE_MAX = 128     // Max amount of triangles per tile
) (
  input  logic               clk, rst, go,
  input  logic [15:0]        tri_count,    // how many triangles are in the list
  output logic [15:0]        tri_index,    // which one you want
  input  logic [167:0]       tri_data,     // arrives one clock later
  // the DRAM (see dram_port.sv). This GPU only writes.
  output logic               write,
  output logic [23:0]        write_addr,
  output logic [4:0]         write_words,
  output logic [63:0]        write_data,
  output logic [7:0]         write_bytes,
  input  logic               write_ready, writes_done,
  output logic               draw_buffer,  // which picture to draw into
  input  logic               vblank,       // high while the monitor is between pictures
  output logic               done
);
    typedef enum {IDLE, SORTING, CLEAR, FETCH, SETUP, TEST, DEPTH, FLUSH, SWAP} my_state;
    my_state current_state, next_state;

    // these were ports in tile_gpu2, and now they go into the queue
    logic               flush_we;
    logic signed [9:0]  x, y;
    logic        [11:0] rgb_out;

    // The color and depth buffer
    localparam ADDR_BITS = $clog2(TILE_SIZE*TILE_SIZE);
    logic [DEPTH_SIZE-1:0] stored_depth, new_depth;
    logic [COLOR_SIZE-1:0] new_color;
    logic [ADDR_BITS-1:0] tile_pixel_addr, n; // n is used when clearing, no need for x&y

    assign tile_pixel_addr = (current_state == CLEAR || current_state == FLUSH) ? n : {y[3:0], x[3:0]};
    logic bram_we;

    memory #(.WORDS(TILE_SIZE*TILE_SIZE), .BITS(DEPTH_SIZE)) tile_depth_buffer (
        .clk      (clk),
        .we       (bram_we),
        .addr     (tile_pixel_addr),
        .data_in  (new_depth),
        .data_out (stored_depth)
    );
    memory #(.WORDS(TILE_SIZE*TILE_SIZE), .BITS(COLOR_SIZE)) tile_color_buffer (
        .clk      (clk),
        .we       (bram_we),
        .addr     (tile_pixel_addr),
        .data_in  (new_color),
        .data_out (rgb_out)
    );


    // internal setup signals
    logic signed [9:0] min_x, min_y, max_x, max_y; // min max edges for the triangle boxes
    logic signed [9:0] start_x, start_y, end_x, end_y; // min max values for triangle edges but clamped to the tile
    logic signed [9:0] tile_L, tile_R, tile_U, tile_D; // tiles edge coordinates, left, right, up and down
    logic signed [19:0] right1, right2, right3; // right steps
    logic signed [19:0] down1, down2, down3; // down steps
    logic signed [20:0] tlv1, tlv2, tlv3; // top left value
    logic signed [20:0] ev1, ev2, ev3; // current edge values
    logic        [7:0]  tile_list_count; 
    
    // internal signals
    logic signed [9:0]  x0, y0, x1, y1, x2, y2;
    logic signed [31:0] z0, z_right, z_down;   // sent with the triangle
    logic signed [31:0] z, z_row;              // the depth at the current pixel, and at the start of its row
    logic        [11:0] colour;
    logic unsigned [4:0] tile_x, tile_y; // the current tile x and y
    logic is_inside, move_on, sort_start, sort_done; // 1) if pixel is inside triangle, 2) if we go to the next pixel
    logic [7:0] tile_tri_index; // current tile triangle index -> we ask from sorter, and total amount of triangles -> sorter gives us
    logic [15:0] sort_tri_index, stored_tri_index; // requested tri index from sort, and the triangle index we get from sort
    logic queue_room, queue_empty; // 1) if a whole tile fits into the queue, 2) if every pixel has left it
    logic can_swap; // the new picture is complete, and the monitor is between two pictures

    // internal to check if it's inside
    assign is_inside = (ev1 >= 0) && (ev2 >= 0) && (ev3 >= 0);
    assign move_on = (current_state == TEST && !is_inside) || (current_state == DEPTH);
    assign tri_index = (current_state == SORTING ? sort_tri_index : stored_tri_index);

    // A word that has left the queue still needs a while to the DRAM, so an empty queue isn't enough.
    // If we swapped before writes_done, the monitor could show a picture that isn't complete.
    assign can_swap = vblank && queue_empty && writes_done;
    
    // sort_gpu
    sort_gpu #(
        .WIDTH        (WIDTH),
        .HEIGHT       (HEIGHT),
        .TILE_SIZE    (TILE_SIZE),
        .COUNT_LENGTH (COUNT_LENGTH),
        .COUNT_SIZE   (COUNT_SIZE),
        .TRIANGLE_MAX (TRIANGLE_MAX)
    ) sort_gpu (
        .clk      (clk),
        .rst      (rst),
        .go       (sort_start),
        .tri_data     (tri_data),
        .tri_count    (tri_count),
        .tile_x_req   (tile_x),
        .tile_y_req   (tile_y),
        .req_tile_list_index (tile_tri_index),

        .tile_list_count (tile_list_count),
        .tri_index  (sort_tri_index),
        .stored_tri_index (stored_tri_index),
        .done (sort_done)
    );

    // the finished tiles wait in here until the DRAM takes them
    tile_queue #(
        .WIDTH  (WIDTH),
        .HEIGHT (HEIGHT)
    ) tile_queue (
        .clk         (clk),
        .rst         (rst),
        .flush_we    (flush_we),
        .x           (x),
        .y           (y),
        .rgb         (rgb_out),
        .draw_buffer (draw_buffer),
        .room        (queue_room),
        .empty       (queue_empty),

        .write       (write),
        .write_addr  (write_addr),
        .write_words (write_words),
        .write_data  (write_data),
        .write_bytes (write_bytes),
        .write_ready (write_ready)
    );

    // state flip flops
    always_ff @(posedge clk) begin
        if (rst) current_state <= IDLE;
        else current_state <= next_state;
    end

    // next state logic
    always_comb begin
        next_state = current_state;
        case (current_state)
            IDLE: if (go) next_state = SORTING;
            SORTING: if (sort_done) next_state = CLEAR;
            CLEAR: if (n == 255) next_state = FETCH;
            FETCH: begin
                if (tile_tri_index == tile_list_count) begin
                    if (queue_room) next_state = FLUSH; // FLUSH can't stop in the middle, so the whole tile has to fit
                end
                else next_state = SETUP;
            end
            SETUP: next_state = TEST;
            TEST: begin
                if ((x == end_x && y == end_y) && !is_inside) next_state = FETCH;
                else if (is_inside) next_state = DEPTH;
            end
            DEPTH: begin
                if (x == end_x && y == end_y) next_state = FETCH;
                else next_state = TEST;
            end
            FLUSH: begin
                if (n == 255 && tile_x == 19 && tile_y == 14) next_state = SWAP;
                else if (n == 255) next_state = CLEAR;
            end
            SWAP: begin
                if (can_swap) next_state = IDLE;
            end
            default:;
        endcase
    end

    // state flip flop calculations
    always_ff @(posedge clk) begin
        done <= 0;
        flush_we <= 0;
        sort_start <= 0;
        if (rst) draw_buffer <= 0;
        case (current_state)
            IDLE: begin 
                tile_x <= 0;
                tile_y <= 0;
                n <= 0;
                sort_start <= go; 
            end
            SORTING: ;
            CLEAR: begin
                n <= n + 1;
                tile_tri_index <= 0;
            end
            FETCH: begin
                {x0, y0, x1, y1, x2, y2, z0, z_right, z_down, colour} <= tri_data;
                if (tile_tri_index != tile_list_count) tile_tri_index <= tile_tri_index + 1; // it has to stay while we wait for room
            end
            SETUP: begin
                right1 <= y1-y0;
                right2 <= y2-y1;
                right3 <= y0-y2;
                down1 <= x0-x1;
                down2 <= x1-x2;
                down3 <= x2-x0;
                x <= start_x;
                y <= start_y;
                tlv1 <= (start_x-x0) * (y1-y0) - (start_y-y0) * (x1-x0);
                tlv2 <= (start_x-x1) * (y2-y1) - (start_y-y1) * (x2-x1);
                tlv3 <= (start_x-x2) * (y0-y2) - (start_y-y2) * (x0-x2);
                ev1 <= (start_x-x0) * (y1-y0) - (start_y-y0) * (x1-x0);
                ev2 <= (start_x-x1) * (y2-y1) - (start_y-y1) * (x2-x1);
                ev3 <= (start_x-x2) * (y0-y2) - (start_y-y2) * (x0-x2);
                z <= z0 + 32'(start_x-x0)*z_right + 32'(start_y-y0)*z_down;
                z_row <= z0 + 32'(start_x-x0)*z_right + 32'(start_y-y0)*z_down;
            end
            TEST: ;
            DEPTH: ;
            FLUSH: begin
                flush_we <= (current_state == FLUSH);
                n <= n + 1;
                x <= {1'b0, tile_x, n[3:0]};
                y <= {1'b0, tile_y, n[7:4]};
                if (n == 255) begin
                    if (tile_x == 19) begin
                        tile_x <= 0;
                        tile_y <= tile_y + 1;
                    end
                    else tile_x <= tile_x + 1;
                end
            end
            SWAP: begin
                if (can_swap) begin
                    draw_buffer <= !draw_buffer;
                    done <= 1;
                end
            end
            default:;
        endcase
        if (move_on) begin
            if (x < end_x) begin
                x <= x + 1;
                ev1 <= ev1 + right1;
                ev2 <= ev2 + right2;
                ev3 <= ev3 + right3;
                z <= z + z_right;
            end
            else if (y < end_y) begin
                x <= start_x;
                y <= y + 1;
                ev1  <= tlv1 + down1;
                tlv1 <= tlv1 + down1;
                ev2  <= tlv2 + down2;
                tlv2 <= tlv2 + down2;
                ev3  <= tlv3 + down3;
                tlv3 <= tlv3 + down3;
                z <= z_row + z_down;
                z_row <= z_row + z_down;
            end
        end
    end

    // // state comb calculations
    always_comb begin
        min_x = min3(x0, x1, x2);
        min_y = min3(y0, y1, y2);
        max_x = max3(x0, x1, x2);
        max_y = max3(y0, y1, y2);

        tile_L = {1'b0, tile_x, 4'd0};
        tile_R = {1'b0, tile_x, 4'd15};
        tile_U = {1'b0, tile_y, 4'd0};
        tile_D = {1'b0, tile_y, 4'd15};

        start_x = min2((min_x < tile_L) ? tile_L : min_x, tile_R);
        start_y = min2((min_y < tile_U) ? tile_U : min_y, tile_D);
        end_x = max2((max_x > tile_R) ? tile_R : max_x, tile_L);
        end_y = max2((max_y > tile_D) ? tile_D : max_y, tile_U);
    end

    // output calculations
    always_comb begin
        bram_we = (current_state == CLEAR) || ((current_state == DEPTH) && z[27:12] < stored_depth);
        new_color = current_state == CLEAR ? 12'h0 : colour;
        new_depth = current_state == CLEAR ? 16'hFFFF : z[27:12];
    end


    // functions:
    function automatic logic signed [9:0] min3(
        input logic signed [9:0] a, b, c
    );
        logic signed [9:0] tmp;

        tmp = (a < b) ? a : b;
        return (tmp < c) ? tmp : c;
    endfunction
    function automatic logic signed [9:0] max3(
        input logic signed [9:0] a, b, c
    );
        logic signed [9:0] tmp;

        tmp = (a > b) ? a : b;
        return (tmp > c) ? tmp : c;
    endfunction

    function automatic logic signed [9:0] min2(
        input logic signed [9:0] a, b
    );
        return (a < b) ? a : b;
    endfunction

    function automatic logic signed [9:0] max2(
        input logic signed [9:0] a, b
    );
        return (a > b) ? a : b;
    endfunction



endmodule
