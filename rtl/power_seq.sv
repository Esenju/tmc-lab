// Power sequencer.
//   - Enables rails 0..N-1 in order; each must report power-good within PG_TIMEOUT
//     cycles before the next is enabled (R2).
//   - PG timeout (R3) or PG lost while ON (R4): latch the fault and rail, then power
//     down every enabled rail in reverse order.
//   - Removing pwr_req powers down in reverse order with no fault (R5).
//   - After a fault, stays in HOLD until fault_clear (R6).
//   - trip (hardware safety) forces the ordered power-down path; tmc_top also gates
//     the enables directly so the trip does not depend on this FSM (R7).
module power_seq #(
  parameter int N          = 4,
  parameter int PG_TIMEOUT = 250000        // cycles; 10 ms at 25 MHz
)(
  input  logic         clk,
  input  logic         rst_n,
  input  logic         pwr_req,
  input  logic         fault_clear,         // one-cycle pulse from the register file
  input  logic         trip,                // latched hardware trip
  input  logic [N-1:0] pg,                  // debounced power-good
  output logic [N-1:0] en,
  output logic [2:0]   state_o,
  output logic         fault,
  output logic [3:0]   fault_rail,          // 0xF = none
  output logic         evt_pg_timeout,      // one-cycle event pulses
  output logic         evt_pg_lost
);
  localparam logic [2:0] S_OFF   = 3'd0,
                         S_RAMP  = 3'd1,
                         S_CHECK = 3'd2,
                         S_ON    = 3'd3,
                         S_PDOWN = 3'd4,
                         S_HOLD  = 3'd5;

  localparam int IW = (N < 2) ? 1 : $clog2(N);
  localparam int TW = $clog2(PG_TIMEOUT + 1);
  localparam logic [TW-1:0] PG_T   = PG_TIMEOUT;
  localparam logic [IW-1:0] LAST   = N - 1;

  logic [2:0]    st;
  logic [IW-1:0] idx;
  logic [TW-1:0] tmr;

  // Lowest-numbered enabled rail that has lost power-good.
  logic [3:0] lost_idx;
  logic       lost_any;
  always_comb begin
    lost_idx = 4'hF;
    for (int k = N - 1; k >= 0; k--)
      if (en[k] && !pg[k]) lost_idx = k;
    lost_any = |(en & ~pg);
  end

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      st             <= S_OFF;
      en             <= '0;
      idx            <= '0;
      tmr            <= '0;
      fault          <= 1'b0;
      fault_rail     <= 4'hF;
      evt_pg_timeout <= 1'b0;
      evt_pg_lost    <= 1'b0;
    end else begin
      evt_pg_timeout <= 1'b0;
      evt_pg_lost    <= 1'b0;

      case (st)
        S_OFF:
          if (pwr_req && !fault && !trip) begin
            idx <= '0;
            st  <= S_RAMP;
          end

        S_RAMP: begin
          en[idx] <= 1'b1;
          tmr     <= PG_T;
          st      <= S_CHECK;
        end

        S_CHECK:
          if (trip || !pwr_req) begin
            st <= S_PDOWN;                          // idx = highest enabled rail
          end else if (pg[idx]) begin
            if (idx == LAST) st <= S_ON;
            else begin
              idx <= idx + 1'b1;
              st  <= S_RAMP;
            end
          end else if (tmr == '0) begin
            fault          <= 1'b1;
            fault_rail     <= idx;
            evt_pg_timeout <= 1'b1;
            st             <= S_PDOWN;
          end else begin
            tmr <= tmr - 1'b1;
          end

        S_ON:
          if (trip || !pwr_req) begin
            idx <= LAST;
            st  <= S_PDOWN;
          end else if (lost_any) begin
            fault       <= 1'b1;
            fault_rail  <= lost_idx;
            evt_pg_lost <= 1'b1;
            idx         <= LAST;
            st          <= S_PDOWN;
          end

        S_PDOWN: begin                               // one rail per cycle, highest first
          en[idx] <= 1'b0;
          if (idx == '0) st <= S_HOLD;
          else           idx <= idx - 1'b1;
        end

        S_HOLD:                                      // faults wait for the BMC
          if (!fault) st <= S_OFF;
          else if (fault_clear) begin
            fault      <= 1'b0;
            fault_rail <= 4'hF;
            st         <= S_OFF;
          end

        default: st <= S_OFF;
      endcase
    end

  assign state_o = st;

`ifdef FORMAL
  // Internal invariants. They make the induction proof close by ruling out
  // states the FSM can never reach (e.g. PDOWN with rails above idx still on).
  function automatic logic [N-1:0] prefix(input int k);  // rails 0..k-1 on
    prefix = (k >= N) ? {N{1'b1}} : N'((1 << k) - 1);
  endfunction

  always @(*) if (rst_n) begin
    if (st == S_OFF)   a_off_en:   assert (en == '0);
    if (st == S_RAMP)  a_ramp_en:  assert (en == prefix(idx));
    if (st == S_CHECK) a_check_en: assert (en == prefix(idx + 1));
    if (st == S_CHECK) a_tmr:      assert (tmr <= PG_T);
    if (st == S_ON)    a_on_en:    assert (en == {N{1'b1}});
    if (st == S_PDOWN) a_pdown_en: assert (en == prefix(idx + 1));
    if (st == S_HOLD)  a_hold_en:  assert (en == '0);
    a_state: assert (st <= S_HOLD);
  end
`endif
endmodule
