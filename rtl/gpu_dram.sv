// gpu.sv, but both pictures and the depth buffer are in the DRAM. Everything that's different is marked with NEW:
//   CLEAR    writes 4 pixels in every clock. First it does the whole picture, and then the whole depth buffer.
//   FETCH    waits until everything that the last triangle wrote has arrived in the DRAM
//   TEST     asks the DRAM for the old depth, if the pixel is inside
//   WAIT     is a new state, because the answer takes many clocks
//   DEPTH    compares like before, but it only writes the depth
//   COLOUR   is a new state. It writes the colour, because that goes to a different place in the DRAM.
//   SWAP     also waits until everything has arrived, or the monitor could show an unfinished picture
// The three states that write (CLEAR, DEPTH and COLOUR) stay where they are while dram_writer_basic has no
// space, just like FLUSH in tile_gpu2.
module gpu_dram #(
  parameter WIDTH  = 320,    // screen size in pixels, up to 512 each (NEW: in steps of 16, because of CLEAR)
  parameter HEIGHT = 240     // (10-bit signed coordinates stop at 511)
) (
  input  logic               clk, rst, go,
  input  logic [15:0]        tri_count,    // how many triangles are in the list
  output logic [15:0]        tri_index,    // which one you want
  input  logic [167:0]       tri_data,     // arrives one clock later
  output logic               we,
  output logic signed [9:0]  x, y,
  output logic        [11:0] rgb,
  output logic               draw_buffer,  // which framebuffer to draw into
  input  logic               vblank,       // high while the monitor is between pictures
  output logic               done,

  // NEW: what we write goes to dram_writer_basic, together with we, x, y and rgb
  output logic        [15:0] new_depth,
  output logic               to_depth,         // 1 = write new_depth to the depth buffer, 0 = write rgb to the picture
  output logic               clearing,         // 1 = write 4 pixels at once, starting at x. 0 = only the pixel at x
  input  logic               tile_done,        // everything we wrote has arrived in the DRAM
  input  logic               queue_has_space,  // we may write

  // NEW: the old depth comes straight from the DRAM: an address goes out (ar), and many clocks later a word comes back (r)
  input  logic        [31:0] depth_start_add,  // where the depth buffer starts in the DRAM
  output logic               depth_arvalid,
  output logic        [31:0] depth_araddr,
  input  logic               depth_arready,
  input  logic               depth_rvalid,
  input  logic        [63:0] depth_rdata
);
    // depth buffer: one 16-bit depth for every pixel on the screen
    // NEW: it isn't a memory in here anymore. This is only the address of our pixel's depth in the DRAM.
    logic [15:0] stored_depth;
    logic [31:0] depth_add;

    assign depth_add = depth_start_add + $unsigned((y*WIDTH + x)*2); // every depth is 2 bytes

    typedef enum {IDLE, CLEAR, FETCH, SETUP, TEST, WAIT, DEPTH, COLOUR, SWAP} my_state; // NEW: WAIT and COLOUR
    my_state current_state, next_state;

    // internal setup signals
    logic signed [9:0] min_x, min_y, max_x, max_y;
    logic signed [19:0] right1, right2, right3; // right steps
    logic signed [19:0] down1, down2, down3; // down steps
    logic signed [20:0] tlv1, tlv2, tlv3; // top left value
    logic signed [20:0] ev1, ev2, ev3; // current edge values
    
    // internal signals
    logic signed [9:0]  x0, y0, x1, y1, x2, y2;
    logic signed [31:0] z0, z_right, z_down;   // sent with the triangle
    logic signed [31:0] z, z_row;              // the depth at the current pixel, and at the start of its row
    logic        [11:0] colour;
    logic is_inside, is_nearer, move_on;
    logic picture_cleared;                     // NEW: CLEAR has finished the picture, so now it does the depth buffer

    // internal to check if it's inside
    assign is_inside = (ev1 >= 0) && (ev2 >= 0) && (ev3 >= 0);
    assign is_nearer = z[27:12] < stored_depth;
    // NEW: a pixel is finished when it's outside, or hidden, or when its colour has gone out
    assign move_on = (current_state == TEST && !is_inside) || (current_state == DEPTH && !is_nearer)
                  || (current_state == COLOUR && queue_has_space);
    
    // state flip flops
    always_ff @(posedge clk) begin
        if (rst) current_state <= IDLE;
        else current_state <= next_state;
    end

    // next state logic
    always_comb begin
        next_state = current_state;
        case (current_state)
            IDLE: if (go) next_state = CLEAR;
            CLEAR: if (queue_has_space && picture_cleared && x == WIDTH-4 && y == HEIGHT-1) next_state = FETCH; // NEW
            FETCH: begin
                if (tri_index == tri_count) next_state = SWAP;
                // NEW: a read can overtake a write that's still on its way. The next triangle may need a depth that the
                // last one wrote, so wait until all of them have arrived. Inside one triangle that can't happen,
                // because it only looks at every pixel once.
                else if (tile_done) next_state = SETUP;
            end
            SETUP: begin
                if (min_x > max_x || min_y > max_y) next_state = FETCH; // nothing of it is on the screen
                else next_state = TEST;
            end
            TEST: begin
                if ((x == max_x && y == max_y) && !is_inside) next_state = FETCH;
                else if (is_inside && depth_arready) next_state = WAIT; // NEW: the DRAM has taken our address
            end
            WAIT: if (depth_rvalid) next_state = DEPTH; // NEW: the old depth is here
            DEPTH: begin
                if (is_nearer) begin // NEW
                    if (queue_has_space) next_state = COLOUR;
                end
                else if (x == max_x && y == max_y) next_state = FETCH;
                else next_state = TEST;
            end
            COLOUR: if (queue_has_space) begin // NEW
                if (x == max_x && y == max_y) next_state = FETCH;
                else next_state = TEST;
            end
            SWAP: begin
                if (vblank && tile_done) next_state = IDLE; // NEW: tile_done
            end
            default:;
        endcase
    end

    // state flip flop calculations
    always_ff @(posedge clk) begin
        done <= 0;
        if (rst) draw_buffer <= 0;
        case (current_state)
            IDLE: begin 
                x <= 0;
                y <= 0;
                tri_index <= 0;
                picture_cleared <= 0; // NEW
            end
            CLEAR: if (queue_has_space) begin // NEW
                if (x < WIDTH-4) x <= x + 4; // NEW: 4 pixels at once
                else if (y < HEIGHT-1) begin
                    x <= 0;
                    y <= y + 1;
                end
                else begin // NEW: the picture is empty, so do the same again for the depth buffer
                    x <= 0;
                    y <= 0;
                    picture_cleared <= 1;
                end
            end
            FETCH: if (tile_done) begin // NEW: tri_index mustn't count up while we wait, or we'd skip triangles
                {x0, y0, x1, y1, x2, y2, z0, z_right, z_down, colour} <= tri_data;
                tri_index <= tri_index + 1;
            end
            SETUP: begin
                right1 <= y1-y0;
                right2 <= y2-y1;
                right3 <= y0-y2;
                down1 <= x0-x1;
                down2 <= x1-x2;
                down3 <= x2-x0;
                x <= min_x;
                y <= min_y;
                tlv1 <= (min_x-x0) * (y1-y0) - (min_y-y0) * (x1-x0);
                tlv2 <= (min_x-x1) * (y2-y1) - (min_y-y1) * (x2-x1);
                tlv3 <= (min_x-x2) * (y0-y2) - (min_y-y2) * (x0-x2);
                ev1 <= (min_x-x0) * (y1-y0) - (min_y-y0) * (x1-x0);
                ev2 <= (min_x-x1) * (y2-y1) - (min_y-y1) * (x2-x1);
                ev3 <= (min_x-x2) * (y0-y2) - (min_y-y2) * (x0-x2);
                z <= z0 + 32'(min_x-x0)*z_right + 32'(min_y-y0)*z_down;
                z_row <= z0 + 32'(min_x-x0)*z_right + 32'(min_y-y0)*z_down;
            end
            TEST: ;
            WAIT: if (depth_rvalid) stored_depth <= depth_rdata[16*x[1:0] +: 16]; // NEW: 4 depths come back, and x says which one is ours
            DEPTH: ;
            COLOUR: ;
            SWAP: begin
                if (vblank && tile_done) begin // NEW: tile_done
                    draw_buffer <= !draw_buffer;
                    done <= 1;
                end
            end
            default:;
        endcase
        if (move_on) begin
            if (x < max_x) begin
                x <= x + 1;
                ev1 <= ev1 + right1;
                ev2 <= ev2 + right2;
                ev3 <= ev3 + right3;
                z <= z + z_right;
            end
            else if (y < max_y) begin
                x <= min_x;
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
        // the box around the triangle, but only the part that's on the screen
        min_x = max2(min3(x0, x1, x2), 0);
        min_y = max2(min3(y0, y1, y2), 0);
        max_x = min2(max3(x0, x1, x2), WIDTH-1);
        max_y = min2(max3(y0, y1, y2), HEIGHT-1);
    end

    // output calculations
    always_comb begin
        // NEW: only write when there's space, and COLOUR writes too
        we = queue_has_space && ((current_state == CLEAR) || ((current_state == DEPTH) && is_nearer) || (current_state == COLOUR));
        rgb = current_state == CLEAR ? 12'h0 : colour;
        new_depth = current_state == CLEAR ? 16'hFFFF : z[27:12];

        // NEW: where it goes, and how much it is
        to_depth = (current_state == CLEAR && picture_cleared) || (current_state == DEPTH);
        clearing = (current_state == CLEAR);

        // NEW: ask for the old depth. The DRAM only gives out whole words of 8 bytes, so the lowest 3 bits of the address are 0.
        depth_arvalid = (current_state == TEST) && is_inside;
        depth_araddr = {depth_add[31:3], 3'b000};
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
