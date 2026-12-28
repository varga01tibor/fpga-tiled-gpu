// gpu.sv, but the depth buffer and both pictures are in the board's DRAM. dram_port.sv is the way there.
// How a pixel is worked out hasn't changed. These states have:
//   CLEAR    writes 4 pixels in every clock, first the whole picture and then the whole depth buffer
//   FETCH    first waits until everything we wrote has arrived in the DRAM
//   TEST     asks the DRAM for the old depth, if the pixel is inside
//   WAIT     is new, because the answer takes many clocks
//   DEPTH    compares like before, but it only writes the depth
//   COLOUR   is new. It writes the colour, because that goes to a different place in the DRAM.
module gpu_dram #(
  parameter WIDTH  = 320,    // screen size in pixels, up to 512 each (WIDTH in steps of 64, because of CLEAR)
  parameter HEIGHT = 240     // (10-bit signed coordinates stop at 511)
) (
  input  logic               clk, rst, go,
  input  logic [15:0]        tri_count,    // how many triangles are in the list
  output logic [15:0]        tri_index,    // which one you want
  input  logic [167:0]       tri_data,     // arrives one clock later
  // the DRAM (see dram_port.sv)
  output logic               read,
  output logic [23:0]        read_addr,
  input  logic               read_ready, read_valid,
  input  logic [63:0]        read_data,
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
    // Slots 0 and 1 of our DRAM are the two pictures, and slot 2 is the depth buffer (dram_system.sv has
    // the whole map). They all have 16 bits for every pixel on the screen.
    localparam ADDR_BITS = $clog2(WIDTH*HEIGHT);
    localparam logic [1:0] DEPTH_SLOT = 2;
    logic signed [9:0] x, y;
    logic [11:0] rgb;
    logic [15:0] stored_depth, new_depth;
    logic [ADDR_BITS-1:0] addr;

    assign addr = ADDR_BITS'(y*WIDTH + x);

    // The DRAM moves words of 64 bits, and that's 4 pixels. So the last two bits of addr say which of the
    // 4 pixels is ours, and the other bits say which word it's in.
    logic [ADDR_BITS-3:0] word;
    logic [1:0] which;

    assign {word, which} = addr;

    typedef enum {IDLE, CLEAR, FETCH, SETUP, TEST, WAIT, DEPTH, COLOUR, SWAP} my_state;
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
    logic picture_cleared;                     // CLEAR has finished the picture, so now it does the depth buffer
    logic to_depth;                            // what we write goes to the depth buffer, not to the picture

    // internal to check if it's inside
    assign is_inside = (ev1 >= 0) && (ev2 >= 0) && (ev3 >= 0);
    assign is_nearer = z[27:12] < stored_depth;
    // a pixel is finished when it's outside, or hidden, or when the DRAM port has taken its colour
    assign move_on = (current_state == TEST && !is_inside) || (current_state == DEPTH && !is_nearer)
                  || (current_state == COLOUR && write_ready);
    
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
            CLEAR: if (write_ready && picture_cleared && x == WIDTH-4 && y == HEIGHT-1) next_state = FETCH;
            // A read can overtake a write on its way to the DRAM. The next triangle may need a depth that the
            // last one wrote, and the monitor needs the whole picture. So wait for all the writes first.
            // (writes_done goes low one clock after a write is taken. By the time we're here, that has happened.)
            FETCH: if (writes_done) begin
                if (tri_index == tri_count) next_state = SWAP;
                else next_state = SETUP;
            end
            SETUP: begin
                if (min_x > max_x || min_y > max_y) next_state = FETCH; // nothing of it is on the screen
                else next_state = TEST;
            end
            TEST: begin
                if ((x == max_x && y == max_y) && !is_inside) next_state = FETCH;
                else if (is_inside && read_ready) next_state = WAIT;
            end
            WAIT: if (read_valid) next_state = DEPTH;
            DEPTH: begin
                if (is_nearer) begin
                    if (write_ready) next_state = COLOUR;
                end
                else if (x == max_x && y == max_y) next_state = FETCH;
                else next_state = TEST;
            end
            COLOUR: if (write_ready) begin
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
                picture_cleared <= 0;
            end
            CLEAR: if (write_ready) begin
                if (x < WIDTH-4) x <= x + 4; // the next word starts 4 pixels further
                else if (y < HEIGHT-1) begin
                    x <= 0;
                    y <= y + 1;
                end
                else begin
                    x <= 0;
                    y <= 0;
                    picture_cleared <= 1;
                end
            end
            FETCH: if (writes_done) begin // tri_index must not count up while we wait, or we'd skip triangles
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
            WAIT: if (read_valid) stored_depth <= read_data[16*which +: 16]; // 4 depths arrive, and we need one
            DEPTH: ;
            COLOUR: ;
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
        rgb = current_state == CLEAR ? 12'h0 : colour;
        new_depth = current_state == CLEAR ? 16'hFFFF : z[27:12];

        // An address counts bytes. A word has 8 of them, so the last 3 bits are always 0.
        read = (current_state == TEST) && is_inside;
        read_addr = 24'({DEPTH_SLOT, word, 3'b0});

        write = (current_state == CLEAR) || ((current_state == DEPTH) && is_nearer) || (current_state == COLOUR);
        to_depth = (current_state == CLEAR && picture_cleared) || (current_state == DEPTH);
        write_addr = 24'({to_depth ? DEPTH_SLOT : {1'b0, draw_buffer}, word, 3'b0});

        // The same pixel goes into all 4 places of the word, and write_bytes says which of them really get
        // written: all of them in CLEAR, and after that only the 2 bytes of our own pixel.
        write_data = to_depth ? {4{new_depth}} : {4{4'b0, rgb}};
        write_bytes = current_state == CLEAR ? 8'hFF : 8'b11 << (2*which);
        write_words = current_state == CLEAR ? 16 : 1; // in CLEAR one address is enough for 16 words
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
