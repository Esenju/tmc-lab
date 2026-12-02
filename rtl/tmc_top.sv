// Tray Management Controller top level: integration and hardware safety logic.
// See docs/ARCHITECTURE.md for requirements R1-R16 and the fail-safe policy.
module tmc_top #(
  parameter logic [6:0] SMBUS_ADDR    = 7'h40,
  parameter int         I2C_FILT      = 3,       // cycles
  parameter int         SMBUS_TIMEOUT = 625000,  // 25 ms at 25 MHz
  parameter int         DEB_CYCLES    = 25000,   // 1 ms PG/leak debounce
  parameter int         PG_TIMEOUT    = 250000,  // 10 ms per rail
  parameter int         WDT_TICK_DIV  = 25000,   // 1 ms watchdog tick
  parameter int         PWM_DIV       = 4,       // ~24 kHz fan PWM at 25 MHz
  parameter logic [7:0] TEMP_CRIT     = 8'd105   // hardware trip, not writable (R7)
)(
  input  logic       clk,
  input  logic       arst_n,
  // SMBus to BMC
  input  logic       scl_i,
  input  logic       sda_i,
  output logic       sda_oe,
  // board
  input  logic [3:0] pg_i,
  input  logic       leak_i,
  input  logic [7:0] temp_c,      // same clock domain (see ARCHITECTURE.md section 4)
  output logic [3:0] rail_en,
  output logic       fan_pwm,
  output logic       pump_en,
  output logic       irq_n
);
  // ---------------- reset and input conditioning ----------------
  logic rst_n;
  rst_sync u_rst (.clk(clk), .arst_n(arst_n), .rst_n(rst_n));

  logic [3:0] pg;
  logic       leak;
  sync_debounce #(.W(5), .DEBOUNCE(DEB_CYCLES), .RESET_VAL(5'b0)) u_deb (
    .clk(clk), .rst_n(rst_n), .din({leak_i, pg_i}), .dout({leak, pg})
  );

  // ---------------- SMBus target and registers ----------------
  logic [7:0] reg_addr, reg_wdata, reg_rdata;
  logic       reg_we, reg_re, evt_smbus_to;

  smbus_target #(.ADDR(SMBUS_ADDR), .FILT(I2C_FILT), .TIMEOUT(SMBUS_TIMEOUT)) u_smb (
    .clk(clk), .rst_n(rst_n), .scl_i(scl_i), .sda_i(sda_i), .sda_oe(sda_oe),
    .reg_addr(reg_addr), .reg_wdata(reg_wdata), .reg_we(reg_we), .reg_re(reg_re),
    .reg_rdata(reg_rdata), .evt_timeout(evt_smbus_to)
  );

  logic       pwr_req, wdt_en, fault_clear, wdt_kick, log_pop, irq;
  logic [7:0] fan_duty, temp_warn_th, wdt_timeout, fan_eff, log_head, fault_events;
  logic [4:0] log_count;
  logic [2:0] seq_state;
  logic [3:0] seq_en, fault_rail;
  logic       trip_latched, leak_latched;

  tmc_regs u_regs (
    .clk(clk), .rst_n(rst_n),
    .reg_addr(reg_addr), .reg_wdata(reg_wdata), .reg_we(reg_we), .reg_re(reg_re), .reg_rdata(reg_rdata),
    .seq_state(seq_state), .trip_latched(trip_latched), .rail_en(rail_en), .pg(pg),
    .fault_rail(fault_rail), .fan_eff(fan_eff), .temp_c(temp_c),
    .log_count({3'b0, log_count}), .log_head(log_head), .fault_events(fault_events),
    .pwr_req(pwr_req), .wdt_en(wdt_en), .fault_clear(fault_clear), .wdt_kick(wdt_kick),
    .fan_duty(fan_duty), .temp_warn_th(temp_warn_th), .wdt_timeout(wdt_timeout),
    .log_pop(log_pop), .irq(irq)
  );

  // ---------------- hardware safety (R7-R10) ----------------
  wire temp_crit  = (temp_c >= TEMP_CRIT);
  wire temp_warn  = (temp_c >= temp_warn_th);
  wire trip_cause = temp_crit | leak;

  logic temp_crit_d, temp_warn_d, leak_d;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      trip_latched <= 1'b0;
      leak_latched <= 1'b0;
      temp_crit_d  <= 1'b0;
      temp_warn_d  <= 1'b0;
      leak_d       <= 1'b0;
    end else begin
      temp_crit_d <= temp_crit;
      temp_warn_d <= temp_warn;
      leak_d      <= leak;
      // latch on cause; release only when the cause is gone AND the BMC clears (R8)
      if (trip_cause)       trip_latched <= 1'b1;
      else if (fault_clear) trip_latched <= 1'b0;
      if (leak)             leak_latched <= 1'b1;
      else if (fault_clear) leak_latched <= 1'b0;
    end

  // Instant gating: does not wait for the latch or the sequencer FSM (R7).
  assign rail_en = seq_en & {4{~(trip_cause | trip_latched)}};
  assign pump_en = ~leak_latched;                                       // R9

  // ---------------- power sequencer ----------------
  logic evt_pg_timeout, evt_pg_lost, seq_fault;
  power_seq #(.N(4), .PG_TIMEOUT(PG_TIMEOUT)) u_seq (
    .clk(clk), .rst_n(rst_n), .pwr_req(pwr_req), .fault_clear(fault_clear),
    .trip(trip_latched | trip_cause), .pg(pg), .en(seq_en), .state_o(seq_state),
    .fault(seq_fault), .fault_rail(fault_rail),
    .evt_pg_timeout(evt_pg_timeout), .evt_pg_lost(evt_pg_lost)
  );

  // ---------------- watchdog and fans ----------------
  logic wdt_expired, evt_wdt;
  watchdog #(.TICK_DIV(WDT_TICK_DIV)) u_wdt (
    .clk(clk), .rst_n(rst_n), .en(wdt_en), .kick(wdt_kick), .timeout(wdt_timeout),
    .expired(wdt_expired), .evt_expire(evt_wdt)
  );

  assign fan_eff = (temp_warn | trip_latched | trip_cause | wdt_expired) ? 8'hFF : fan_duty;  // R10

  pwm8 #(.DIV(PWM_DIV)) u_pwm (.clk(clk), .rst_n(rst_n), .duty(fan_eff), .pwm(fan_pwm));

  // ---------------- events: status bits and log (R12, R13) ----------------
  wire evt_temp_crit = temp_crit & ~temp_crit_d;
  wire evt_temp_warn = temp_warn & ~temp_warn_d;
  wire evt_leak      = leak & ~leak_d;
  logic evt_log_ovf;

  assign fault_events = {evt_log_ovf, evt_smbus_to, evt_wdt, evt_leak,
                         evt_temp_crit, evt_temp_warn, evt_pg_lost, evt_pg_timeout};

  // One entry per cycle, highest priority first (design decision 5).
  logic       log_push;
  logic [7:0] log_din;
  always_comb begin
    log_push = 1'b1;
    if      (evt_temp_crit)  log_din = 8'h4F;
    else if (evt_leak)       log_din = 8'h5F;
    else if (evt_pg_timeout) log_din = {4'h1, fault_rail};  // fault_rail updates on the
    else if (evt_pg_lost)    log_din = {4'h2, fault_rail};  // same edge as the event pulse
    else if (evt_temp_warn)  log_din = 8'h3F;
    else if (evt_wdt)        log_din = 8'h6F;
    else if (evt_smbus_to)   log_din = 8'h7F;
    else begin
      log_push = 1'b0;
      log_din  = 8'h00;
    end
  end

  event_fifo #(.W(8), .DEPTH(16)) u_log (
    .clk(clk), .rst_n(rst_n), .push(log_push), .din(log_din), .pop(log_pop),
    .dout(log_head), .count(log_count), .evt_overflow(evt_log_ovf)
  );

  assign irq_n = ~irq;
endmodule
