module gpu #(
  parameter WIDTH  = 320,    // screen size in pixels, up to 512 each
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
  output logic               done
);
    // depth buffer: one 16-bit depth for every pixel on the screen
    localparam ADDR_BITS = $clog2(WIDTH*HEIGHT);
    logic [15:0] stored_depth, new_depth;
    logic [ADDR_BITS-1:0] addr;

    assign addr = ADDR_BITS'(y*WIDTH + x);

    memory #(.WORDS(WIDTH*HEIGHT), .BITS(16)) depth_buffer (
        .clk      (clk),
        .we       (we),
        .addr     (addr),
        .data_in  (new_depth),
        .data_out (stored_depth)
    );

    typedef enum {IDLE, CLEAR, FETCH, SETUP, TEST, DEPTH, SWAP} my_state;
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
    logic is_inside, move_on;

    // internal to check if it's inside
    assign is_inside = (ev1 >= 0) && (ev2 >= 0) && (ev3 >= 0);
    assign move_on = (current_state == TEST && !is_inside) || (current_state == DEPTH);
    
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
            CLEAR: if (x == WIDTH-1 && y == HEIGHT-1) next_state = FETCH;
            FETCH: begin
                if (tri_index == tri_count) next_state = SWAP;
                else next_state = SETUP;
            end
            SETUP: begin
                if (min_x > max_x || min_y > max_y) next_state = FETCH; // nothing of it is on the screen
                else next_state = TEST;
            end
            TEST: begin
                if ((x == max_x && y == max_y) && !is_inside) next_state = FETCH;
                else if (is_inside) next_state = DEPTH;
            end
            DEPTH: begin
                if (x == max_x && y == max_y) next_state = FETCH;
                else next_state = TEST;
            end
            SWAP: begin
                if (vblank) next_state = IDLE;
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
            end
            CLEAR: begin
                if (x < WIDTH-1) x <= x + 1;
                else if (y < HEIGHT-1) begin
                    x <= 0;
                    y <= y + 1;
                end
            end
            FETCH: begin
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
            DEPTH: ;
            SWAP: begin
                if (vblank) begin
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
        we = (current_state == CLEAR) || ((current_state == DEPTH) && z[27:12] < stored_depth);
        rgb = current_state == CLEAR ? 12'h0 : colour;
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
