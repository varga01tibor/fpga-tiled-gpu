// A small example: draws eight colour bars, one pixel per clock.
// It's only here to check that the tools work: make run TB=example_bars
module example_bars #(
  parameter int WIDTH  = 320,
  parameter int HEIGHT = 240
) (
  input  logic        clk,
  input  logic        rst,
  input  logic        go,     // high for one clock to start a frame
  output logic        we,     // high while x, y and rgb hold a pixel
  output logic [8:0]  x,
  output logic [7:0]  y,
  output logic [11:0] rgb,    // one hex digit each for red, green and blue
  output logic        done    // high for one clock after the last pixel
);

  typedef enum logic {IDLE, DRAW} state_t;
  state_t state;

  localparam logic [8:0] LAST_X = 9'(WIDTH - 1);
  localparam logic [7:0] LAST_Y = 8'(HEIGHT - 1);

  always_ff @(posedge clk) begin
    if (rst) begin
      state <= IDLE;
      x     <= 0;
      y     <= 0;
      done  <= 0;
    end else begin
      done <= 0;
      case (state)
        IDLE: if (go) begin
          x     <= 0;
          y     <= 0;
          state <= DRAW;
        end
        DRAW: if (x != LAST_X) begin
          x <= x + 1;
        end else if (y != LAST_Y) begin
          x <= 0;
          y <= y + 1;
        end else begin
          done  <= 1;
          state <= IDLE;
        end
        default: ;
      endcase
    end
  end

  assign we = (state == DRAW);

  always_comb begin
    if      (x < 40)  rgb = 12'hFFF;  // white
    else if (x < 80)  rgb = 12'hFF0;  // yellow
    else if (x < 120) rgb = 12'h0FF;  // cyan
    else if (x < 160) rgb = 12'h0F0;  // green
    else if (x < 200) rgb = 12'hF0F;  // magenta
    else if (x < 240) rgb = 12'hF00;  // red
    else if (x < 280) rgb = 12'h00F;  // blue
    else              rgb = 12'h000;  // black
  end

endmodule
