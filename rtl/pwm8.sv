// 8-bit PWM. Period = 256 * DIV cycles. duty = 0xFF means always on.
module pwm8 #(
  parameter int DIV = 4
)(
  input  logic       clk,
  input  logic       rst_n,
  input  logic [7:0] duty,
  output logic       pwm
);
  localparam int PW = (DIV < 2) ? 1 : $clog2(DIV);
  localparam logic [PW-1:0] DIV_M1 = DIV - 1;

  logic [PW-1:0] pre;
  logic [7:0]    cnt;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      pre <= '0;
      cnt <= '0;
      pwm <= 1'b0;
    end else begin
      if (pre == DIV_M1) begin
        pre <= '0;
        cnt <= cnt + 1'b1;
      end else begin
        pre <= pre + 1'b1;
      end
      pwm <= (duty == 8'hFF) || (cnt < duty);
    end
endmodule
