module rasteriser (
  input  logic               clk, rst, go,
  input  logic signed [9:0]  x0, y0, x1, y1, x2, y2,  // the three corners
  input  logic        [11:0] colour,
  output logic               we,     // high when this pixel is inside
  output logic signed [9:0]  x, y,   // the pixel being tested
  output logic        [11:0] rgb,
  output logic               done
);
    typedef enum {IDLE, SETUP, TEST} my_state;
    my_state current_state, next_state;

    // internal setup signals
    logic signed [9:0] min_x, min_y, max_x, max_y;
    logic signed [19:0] right1, right2, right3; // right steps
    logic signed [19:0] down1, down2, down3; // down steps
    logic signed [19:0] tlv1, tlv2, tlv3; // top left value
    logic signed [19:0] ev1, ev2, ev3; // current edge values

    // state flip flops
    always_ff @(posedge clk, posedge rst) begin
        if (rst) current_state <= IDLE;
        else current_state <= next_state;
    end

    // next state logic
    always_comb begin
        next_state = current_state;
        case (current_state)
            IDLE: if (go) next_state = SETUP;
            SETUP: next_state = TEST;
            TEST: if (x == max_x && y == max_y) next_state = IDLE;
            default:;
        endcase
    end

    // state flip flop calculations
    always_ff @(posedge clk) begin
        done <= 0;
        case (current_state)
            IDLE: ;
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
            end
            TEST: begin
                if (x < max_x) begin
                    x <= x + 1;
                    ev1 <= ev1 + right1;
                    ev2 <= ev2 + right2;
                    ev3 <= ev3 + right3;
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
                end
                else done <= 1;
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
    end

    // output calculations
    always_comb begin
        we = (current_state == TEST) && (ev1 >= 0) && (ev2 >= 0) && (ev3 >= 0);
        rgb = colour;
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
