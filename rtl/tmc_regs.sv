// TMC register file. Addresses, resets and fields come from the generated
// include, so RTL, firmware header and testbench always agree.
module tmc_regs (
  input  logic       clk,
  input  logic       rst_n,
  // bus side (from smbus_target)
  input  logic [7:0] reg_addr,
  input  logic [7:0] reg_wdata,
  input  logic       reg_we,
  input  logic       reg_re,
  output logic [7:0] reg_rdata,
  // status in
  input  logic [2:0] seq_state,
  input  logic       trip_latched,
  input  logic [3:0] rail_en,
  input  logic [3:0] pg,
  input  logic [3:0] fault_rail,
  input  logic [7:0] fan_eff,
  input  logic [7:0] temp_c,
  input  logic [7:0] log_count,
  input  logic [7:0] log_head,
  input  logic [7:0] fault_events,        // one-cycle pulses, FAULT_STATUS bit order
  // control out
  output logic       pwr_req,
  output logic       wdt_en,
  output logic       fault_clear,         // pulse
  output logic       wdt_kick,            // pulse
  output logic [7:0] fan_duty,
  output logic [7:0] temp_warn_th,
  output logic [7:0] wdt_timeout,
  output logic       log_pop,             // pulse
  output logic       irq
);
  `include "tmc_regmap.svh"

  logic [7:0] scratch, ctrl, fault_status, irq_en;

  wire wr = reg_we;
  wire [7:0] w1c_mask = (wr && reg_addr == A_FAULT_STATUS) ? reg_wdata : 8'h00;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      scratch      <= R_SCRATCH;
      ctrl         <= R_CTRL;
      fault_status <= R_FAULT_STATUS;
      irq_en       <= R_IRQ_EN;
      fan_duty     <= R_FAN_DUTY;
      temp_warn_th <= R_TEMP_WARN;
      wdt_timeout  <= R_WDT_TIMEOUT;
      fault_clear  <= 1'b0;
      wdt_kick     <= 1'b0;
    end else begin
      fault_clear <= wr && reg_addr == A_CMD && reg_wdata[CMD_FAULT_CLEAR_LSB];
      wdt_kick    <= wr && reg_addr == A_WDT_KICK && reg_wdata == 8'hA5;

      if (wr) begin
        case (reg_addr)
          A_SCRATCH:     scratch      <= reg_wdata;
          A_CTRL:        ctrl         <= reg_wdata & 8'h03;
          A_IRQ_EN:      irq_en       <= reg_wdata;
          A_FAN_DUTY:    fan_duty     <= reg_wdata;
          A_TEMP_WARN:   temp_warn_th <= reg_wdata;
          A_WDT_TIMEOUT: wdt_timeout  <= reg_wdata;
          default: ;
        endcase
      end

      // W1C: a new event wins over a clear in the same cycle
      fault_status <= (fault_status & ~w1c_mask) | fault_events;
    end

  assign pwr_req = ctrl[CTRL_PWR_REQ_LSB];
  assign wdt_en  = ctrl[CTRL_WDT_EN_LSB];
  assign irq     = |(fault_status & irq_en);
  assign log_pop = reg_re && reg_addr == A_LOG_DATA;

  always_comb begin
    case (reg_addr)
      A_ID:           reg_rdata = R_ID;
      A_VERSION:      reg_rdata = R_VERSION;
      A_SCRATCH:      reg_rdata = scratch;
      A_CTRL:         reg_rdata = ctrl;
      A_PWR_STATE:    reg_rdata = {4'b0, trip_latched, seq_state};
      A_RAIL_EN:      reg_rdata = {4'b0, rail_en};
      A_PG:           reg_rdata = {4'b0, pg};
      A_FAULT_STATUS: reg_rdata = fault_status;
      A_IRQ_EN:       reg_rdata = irq_en;
      A_FAULT_RAIL:   reg_rdata = {4'b0, fault_rail};
      A_FAN_DUTY:     reg_rdata = fan_duty;
      A_FAN_EFF:      reg_rdata = fan_eff;
      A_TEMP:         reg_rdata = temp_c;
      A_TEMP_WARN:    reg_rdata = temp_warn_th;
      A_WDT_TIMEOUT:  reg_rdata = wdt_timeout;
      A_LOG_COUNT:    reg_rdata = log_count;
      A_LOG_DATA:     reg_rdata = log_head;
      default:        reg_rdata = 8'h00;     // WO and unmapped registers read 0
    endcase
  end
endmodule
