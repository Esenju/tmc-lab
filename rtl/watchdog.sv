// BMC heartbeat watchdog (R11).
// One tick every TICK_DIV cycles (1 ms at 25 MHz by default). When enabled, the
// BMC must kick before `timeout` ticks pass. Expiry raises `expired` (held until
// the next kick or until disabled) and a one-cycle event.
module watchdog #(
  parameter int TICK_DIV = 25000
)(
  input  logic       clk,
  input  logic       rst_n,
  input  logic       en,
  input  logic       kick,          // one-cycle pulse
  input  logic [7:0] timeout,       // ticks
  output logic       expired,
  output logic       evt_expire
);
  localparam int PW = $clog2(TICK_DIV + 1);
  localparam logic [PW-1:0] DIV_M1 = TICK_DIV - 1;

  logic [PW-1:0] pre;
  logic          tick;
  logic [7:0]    cnt;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      pre  <= '0;
      tick <= 1'b0;
    end else if (pre == DIV_M1) begin
      pre  <= '0;
      tick <= 1'b1;
    end else begin
      pre  <= pre + 1'b1;
      tick <= 1'b0;
    end

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      cnt        <= '0;
      expired    <= 1'b0;
      evt_expire <= 1'b0;
    end else begin
      evt_expire <= 1'b0;
      if (!en || kick) begin
        cnt     <= '0;
        expired <= 1'b0;
      end else if (tick && !expired) begin
        if (cnt >= timeout) begin
          expired    <= 1'b1;
          evt_expire <= 1'b1;
        end else begin
          cnt <= cnt + 1'b1;
        end
      end
    end
endmodule
