module sort_gpu #(
  parameter WIDTH  = 320,    // screen size in pixels, up to 512 each
  parameter HEIGHT = 240,     // (10-bit signed coordinates stop at 511)
  parameter TILE_SIZE = 16,     // TILE sizes, 16 x 16 for now
  parameter COUNT_LENGTH = 300,     // Length of the count array
  parameter COUNT_SIZE = 8,     // Max amount of triangles per tile (in bits)
  parameter TRIANGLE_MAX = 128     // Max amount of triangles per tile.
) (
  input  logic               clk, rst, go,
  input  logic [167:0]       tri_data,     // arrives one clock later
  input  logic [15:0]        tri_count,    // how many triangles are in the list
  input  logic [4:0]         tile_x_req, tile_y_req, // requested tile coords
  input logic  [7:0]         req_tile_list_index, // requested index from a tiles list

  output logic [COUNT_SIZE-1:0] tile_list_count, // output is the current tiles triangle count
  output logic [15:0]        tri_index, stored_tri_index,   // triangle we want, triangle index we give from list
  output logic done
);

    typedef enum {IDLE, EMPTY, FETCH, SETUP, SORT} my_state;
    my_state current_state, next_state;

    // internal signals
    logic [COUNT_SIZE-1:0] count [COUNT_LENGTH];
    logic signed [9:0] min_x, min_y, max_x, max_y; // min max edges for the triangle boxes
    logic unsigned [4:0] start_x, start_y, end_x, end_y; // bounds that get set from tile, these are tile index's not pixel
    logic signed   [20:0] area;
    logic unsigned [4:0] tile_x, tile_y; 
    logic unsigned [8:0] tile_addr, n, req_tile_addr;  // tile_addr will be used for tile_gpu to fetch stuff and for writing to tile_list , and n is for clearing
    logic unsigned [COUNT_SIZE-2:0] list_tri_index; // which triangle in a tile's list we want (save or get), -2 coz we dont need to go to max as we index from 0
    logic unsigned [15:0] list_addr;
    logic unsigned [15:0] current_tri_index; // we have to save the current tri index coz fetch will change tri_index (+1) to start getting the new one
    logic list_we; // enable for writing to the list

    assign req_tile_addr = (tile_y_req * 20 + tile_x_req); // the requested tile address 
    assign list_tri_index = (current_state == IDLE) ? req_tile_list_index[6:0] : count[tile_addr][6:0]; // this is truncated but obviously if it's larger than 128 we dont add it
    assign list_addr = {tile_addr, list_tri_index};


    // sent with triangles
    logic signed [9:0]  x0, y0, x1, y1, x2, y2;

    memory #(.WORDS(COUNT_LENGTH*TRIANGLE_MAX), .BITS(16)) tile_list (
        .clk      (clk),
        .we       (list_we),
        .addr     (list_addr),
        .data_in  (current_tri_index),
        .data_out (stored_tri_index)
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
            IDLE: if (go) next_state = EMPTY;
            EMPTY: if (n == 299) next_state = FETCH;
            FETCH: begin
                if (tri_index == tri_count) next_state = IDLE;
                else next_state = SETUP;
            end
            SETUP: begin
                if (max_x < 0 || min_x >= WIDTH || max_y < 0 || min_y >= HEIGHT || area < 0) next_state = FETCH; // if we're outisde of the screen or area < 0: skip
                else next_state = SORT;
            end
            SORT: begin
                if (tile_x == end_x && tile_y == end_y) next_state = FETCH;
            end
            default:;
        endcase
    end

    // state flip flop calculations
    always_ff @(posedge clk) begin
        done <= 0;
        case (current_state)
            IDLE: begin 
                n <= 0;
                tri_index <= 0;
            end
            EMPTY: begin
                n <= n + 1;
                count[n] <= 0;
            end
            FETCH: begin
                current_tri_index <= tri_index;
                tri_index <= tri_index + 1;
                {x0, y0, x1, y1, x2, y2} <= tri_data[167:108];
                if (tri_index == tri_count) done <= 1;
            end
            SETUP: begin
                tile_x <= start_x;
                tile_y <= start_y;
            end
            SORT: begin
                if (list_we) count[tile_addr] <= count[tile_addr] + 1;
                if (tile_x < end_x) begin
                    tile_x <= tile_x + 1;
                end
                else begin 
                    tile_x <= start_x;
                    tile_y <= tile_y + 1;
                end
            end
            default:;
        endcase
    end

    // // state comb calculations
    always_comb begin
        min_x = min3(x0, x1, x2);
        min_y = min3(y0, y1, y2);
        max_x = max3(x0, x1, x2);
        max_y = max3(y0, y1, y2);


        start_x = (min_x < 0) ? 0 : min_x[8:4];
        start_y = (min_y < 0) ? 0 : min_y[8:4];
        end_x = (max_x >= WIDTH) ? 19 : max_x[8:4];
        end_y = (max_y >= HEIGHT) ? 14 : max_y[8:4];

        area = (x2-x0)*(y1-y0) - (y2-y0)*(x1-x0);

        // the tile addr is complicated as we have to change it from n to tile_x, tile_y and then to req_tile_addr when sorting is done
        if (current_state == IDLE) tile_addr = req_tile_addr; // if in idle that means the tile_gpu2 is asking for the tile data
        else tile_addr = (current_state == EMPTY ? n : (tile_y * 20 + tile_x)); // else we are in charge of tile_addr
    end

    // output calculations
    always_comb begin
        list_we = (current_state == SORT && count[tile_addr] < 128); // we only write when in sort and also check if current tiles count is less than max amount, 127 is ok but 128 NO!!!
        tile_list_count = count[req_tile_addr];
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
endmodule
