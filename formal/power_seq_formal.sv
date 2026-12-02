// Formal harness for power_seq (requirements R2-R6).
// Written in the immediate-assertion style that open-source Yosys supports, so it
// runs with yosys + yosys-smtbmc + z3 (formal/run_formal.sh) or SymbiYosys
// (formal/power_seq.sby). All inputs are unconstrained: the solver tries every
// possible PG, request, clear and trip sequence.
module power_seq_formal (
  input logic       clk,
  input logic       rst_n,
  input logic       pwr_req,
  input logic       fault_clear,
  input logic       trip,
  input logic [3:0] pg
);
  localparam int PG_TIMEOUT = 6;          // small, so proofs stay short

  logic [3:0] en;
  logic [2:0] st;
  logic       fault;
  logic [3:0] fault_rail;
  logic       evt_pg_timeout, evt_pg_lost;

  power_seq #(.N(4), .PG_TIMEOUT(PG_TIMEOUT)) dut (
    .clk(clk), .rst_n(rst_n), .pwr_req(pwr_req), .fault_clear(fault_clear), .trip(trip),
    .pg(pg), .en(en), .state_o(st), .fault(fault), .fault_rail(fault_rail),
    .evt_pg_timeout(evt_pg_timeout), .evt_pg_lost(evt_pg_lost)
  );

  localparam logic [2:0] S_OFF = 3'd0, S_RAMP = 3'd1, S_CHECK = 3'd2,
                         S_ON  = 3'd3, S_PDOWN = 3'd4, S_HOLD = 3'd5;

`ifdef FORMAL
  // Start in reset, then let reset do whatever it likes.
  reg init = 1'b1;
  always @(posedge clk) init <= 1'b0;
  always @(*) if (init) assume (!rst_n);

  reg       past_valid = 1'b0;
  reg [3:0] en_q, pg_q, pg_qq;
  reg [2:0] st_q;
  reg       trip_q, rst_q;
  always @(posedge clk) begin
    past_valid <= 1'b1;
    en_q  <= en;   pg_q <= pg;   pg_qq <= pg_q;
    st_q  <= st;   trip_q <= trip;   rst_q <= rst_n;
  end

  // Count consecutive cycles spent in CHECK.
  reg [3:0] check_cnt = '0;
  always @(posedge clk)
    if (!rst_n || st != S_CHECK) check_cnt <= '0;
    else                         check_cnt <= check_cnt + 1'b1;

  always @(*) if (rst_n && !init) begin
    // Rails are always a contiguous prefix: 0, 0-1, 0-2 or 0-3 (ordering invariant).
    a_prefix:     assert (en == 4'b0000 || en == 4'b0001 || en == 4'b0011 ||
                          en == 4'b0111 || en == 4'b1111);
    // Only legal states.
    a_legal:      assert (st <= S_HOLD);
    // R3/R4/R6: a fault means all rails are off, except while powering down.
    a_fault_off:  assert (!fault || st == S_PDOWN || en == 4'b0000);
    // R6: never ramp while a fault is latched.
    a_no_restart: assert (!(fault && (st == S_RAMP || st == S_CHECK || st == S_ON)));
    // HOLD always has every rail off.
    a_hold_off:   assert (st != S_HOLD || en == 4'b0000);
    // R2 liveness (bounded): CHECK never lasts longer than the timeout.
    a_check_exit: assert (check_cnt <= PG_TIMEOUT + 1);
    // ON means all four rails are enabled.
    a_on_all:     assert (st != S_ON || en == 4'b1111);
  end

  always @(posedge clk) if (past_valid && rst_n && rst_q) begin
    // R2: a rail turns on only after the previous rail reported power-good
    // (seen in CHECK two cycles earlier: CHECK -> RAMP -> enable).
    if (!en_q[1] && en[1]) a_order1: assert (en[0] && pg_qq[0]);
    if (!en_q[2] && en[2]) a_order2: assert (en[1] && pg_qq[1]);
    if (!en_q[3] && en[3]) a_order3: assert (en[2] && pg_qq[2]);
    // Trip while ON always starts the power-down on the next cycle.
    if (st_q == S_ON && trip_q) a_trip: assert (st == S_PDOWN);
  end

  // Cover: show that the solver can reach ON and HOLD (proves the asserts aren't vacuous).
  always @(*) if (rst_n && !init) begin
    c_on:   cover (st == S_ON);
    c_hold: cover (st == S_HOLD && fault);
  end
`endif
endmodule
