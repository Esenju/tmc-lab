// Two-flop synchronizer followed by a per-bit stability filter.
// An output bit changes only after the synchronized input has held its new
// value for DEBOUNCE consecutive cycles. DEBOUNCE = 0 gives a plain synchronizer
// (output follows the second flop one cycle later).
module sync_debounce #(
  parameter int       W         = 1,
  parameter int       DEBOUNCE  = 16,
  parameter [W-1:0]   RESET_VAL = '0
)(
  input  logic         clk,
  input  logic         rst_n,
  input  logic [W-1:0] din,     // asynchronous
  output logic [W-1:0] dout     // synchronous, filtered
);
  localparam int CW = (DEBOUNCE < 2) ? 2 : $clog2(DEBOUNCE + 1);

  (* ASYNC_REG = "TRUE" *) logic [W-1:0] s1, s2;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      s1 <= RESET_VAL;
      s2 <= RESET_VAL;
    end else begin
      s1 <= din;
      s2 <= s1;
    end

  genvar i;
  generate
    for (i = 0; i < W; i = i + 1) begin : g_bit
      logic [CW-1:0] cnt;
      logic          q;

      always_ff @(posedge clk or negedge rst_n)
        if (!rst_n) begin
          cnt <= '0;
          q   <= RESET_VAL[i];
        end else if (s2[i] == q) begin
          cnt <= '0;                       // input agrees with output
        end else if (cnt >= DEBOUNCE) begin
          q   <= s2[i];                    // held long enough: accept it
          cnt <= '0;
        end else begin
          cnt <= cnt + 1'b1;
        end

      assign dout[i] = q;
    end
  endgenerate
endmodule
