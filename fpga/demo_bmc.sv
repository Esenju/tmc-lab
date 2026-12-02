// Built-in "BMC" for the board demo: turns button presses into SMBus register
// writes to the TMC and polls its status for the display, through
// i2c_master_lite. Every access goes over the real SMBus protocol, so the
// TMC's smbus_target is exercised exactly as an external BMC would.
//
//   after reset    IRQ_EN    <- 0xFF            (so the IRQ LED means something)
//   btn_on         CTRL      <- PWR_REQ=1
//   btn_off        CTRL      <- PWR_REQ=0
//   btn_clear      CMD       <- FAULT_CLEAR, then FAULT_STATUS <- 0xFF (W1C)
//   btn_wdt        CTRL      <- WDT_EN toggled
//   every poll     WDT_KICK  <- 0xA5 if WDT_EN and kick_en ("firmware alive")
//                  read PWR_STATE and FAULT_STATUS
//
// Register addresses come from the generated register map.
module demo_bmc #(
  parameter int QTR         = 63,       // I2C quarter bit, cycles (99 kHz at 25 MHz)
  parameter int POLL_CYCLES = 500000,   // 20 ms at 25 MHz
  parameter int BTN_SAMPLE  = 250000    // button sampling period, 10 ms at 25 MHz
)(
  input  logic       clk,
  input  logic       rst_n,
  input  logic       enable,            // 1 = built-in BMC owns the bus
  input  logic       btn_on,            // raw, asynchronous, active high
  input  logic       btn_off,
  input  logic       btn_clear,
  input  logic       btn_wdt,
  input  logic       kick_en,           // level, asynchronous
  output logic       scl_low,
  output logic       sda_low,
  input  logic       sda_in,
  output logic [7:0] pwr_state,         // last value read from PWR_STATE
  output logic [7:0] fault_status,      // last value read from FAULT_STATUS
  output logic       wdt_en,            // CTRL.WDT_EN as last requested
  output logic       i2c_err            // a transaction was NACKed (cleared by btn_clear)
);
  `include "tmc_regmap.svh"

  // ---------------- buttons and switches ----------------
  (* ASYNC_REG = "TRUE" *) logic [4:0] s1, s2;
  logic [4:0] btn_q, btn_p;
  logic [31:0] bcnt;
  logic        sample;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      s1 <= '0; s2 <= '0; btn_q <= '0; btn_p <= '0; bcnt <= '0; sample <= 1'b0;
    end else begin
      s1     <= {kick_en, btn_wdt, btn_clear, btn_off, btn_on};
      s2     <= s1;
      sample <= (bcnt == BTN_SAMPLE - 1);
      bcnt   <= (bcnt == BTN_SAMPLE - 1) ? '0 : bcnt + 1;
      if (sample) begin                       // sampling slower than the bounce = debounce
        btn_p <= btn_q;
        btn_q <= s2;
      end
    end

  wire [3:0] press = sample ? (btn_q[3:0] & ~btn_p[3:0]) : 4'b0;
  wire       kick_ok = btn_q[4];

  // ---------------- requests ----------------
  localparam int Q_INIT = 0, Q_FCLR = 1, Q_SCLR = 2, Q_CTRL = 3,
                 Q_KICK = 4, Q_RSTATE = 5, Q_RFAULT = 6, NQ = 7;

  logic [NQ-1:0] pend;
  logic            pwr_req, en_d;
  logic [31:0]     pcnt;

  // Master interface
  logic       m_start, m_rd, m_busy, m_done, m_nack, inflight;
  logic [7:0] m_reg, m_wdata, m_rdata;
  logic [2:0] cur;
  logic [15:0] gap;                           // bus free time between transactions

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      pend         <= '0;
      pwr_req      <= 1'b0;
      wdt_en       <= 1'b0;
      en_d         <= 1'b0;
      pcnt         <= '0;
      m_start      <= 1'b0;
      m_rd         <= 1'b0;
      m_reg        <= 8'h00;
      m_wdata      <= 8'h00;
      inflight     <= 1'b0;
      cur          <= 3'd0;
      gap          <= '0;
      pwr_state    <= 8'h00;
      fault_status <= 8'h00;
      i2c_err      <= 1'b0;
    end else begin
      m_start <= 1'b0;
      en_d    <= enable;

      // Issue the highest-priority pending request. Requests raised below in the
      // same cycle win over the clear here, so no request is lost.
      if (enable && !inflight && !m_busy && gap == 0 && pend != '0) begin
        inflight <= 1'b1;
        m_start  <= 1'b1;
        m_rd     <= 1'b0;
        if      (pend[Q_INIT])   begin cur <= Q_INIT;   m_reg <= A_IRQ_EN;       m_wdata <= 8'hFF;                 pend[Q_INIT]   <= 1'b0; end
        else if (pend[Q_FCLR])   begin cur <= Q_FCLR;   m_reg <= A_CMD;          m_wdata <= 8'h01;                 pend[Q_FCLR]   <= 1'b0; end
        else if (pend[Q_SCLR])   begin cur <= Q_SCLR;   m_reg <= A_FAULT_STATUS; m_wdata <= 8'hFF;                 pend[Q_SCLR]   <= 1'b0; end
        else if (pend[Q_CTRL])   begin cur <= Q_CTRL;   m_reg <= A_CTRL;         m_wdata <= {6'b0, wdt_en, pwr_req}; pend[Q_CTRL] <= 1'b0; end
        else if (pend[Q_KICK])   begin cur <= Q_KICK;   m_reg <= A_WDT_KICK;     m_wdata <= 8'hA5;                 pend[Q_KICK]   <= 1'b0; end
        else if (pend[Q_RSTATE]) begin cur <= Q_RSTATE; m_reg <= A_PWR_STATE;    m_rd <= 1'b1;                     pend[Q_RSTATE] <= 1'b0; end
        else                     begin cur <= Q_RFAULT; m_reg <= A_FAULT_STATUS; m_rd <= 1'b1;                     pend[Q_RFAULT] <= 1'b0; end
      end

      // (Re)initialize whenever the built-in BMC takes over the bus.
      if (enable && !en_d) pend[Q_INIT] <= 1'b1;

      if (press[0]) begin pwr_req <= 1'b1;    pend[Q_CTRL] <= 1'b1; end
      if (press[1]) begin pwr_req <= 1'b0;    pend[Q_CTRL] <= 1'b1; end
      if (press[2]) begin pend[Q_FCLR] <= 1'b1; pend[Q_SCLR] <= 1'b1; i2c_err <= 1'b0; end
      if (press[3]) begin wdt_en  <= ~wdt_en; pend[Q_CTRL] <= 1'b1; end

      if (pcnt == POLL_CYCLES - 1) begin
        pcnt             <= '0;
        pend[Q_RSTATE]   <= 1'b1;
        pend[Q_RFAULT]   <= 1'b1;
        if (wdt_en && kick_ok) pend[Q_KICK] <= 1'b1;
      end else begin
        pcnt <= pcnt + 1;
      end

      if (gap != 0) gap <= gap - 1;

      if (m_done) begin
        inflight <= 1'b0;
        gap      <= 16'(4 * QTR);
        if (m_nack) i2c_err <= 1'b1;
        else if (cur == Q_RSTATE) pwr_state    <= m_rdata;
        else if (cur == Q_RFAULT) fault_status <= m_rdata;
      end
    end

  i2c_master_lite #(.QTR(QTR), .ADDR(SMBUS_ADDR_DEFAULT)) u_i2c (
    .clk(clk), .rst_n(rst_n),
    .start(m_start), .rd(m_rd), .reg_addr(m_reg), .wdata(m_wdata),
    .busy(m_busy), .done(m_done), .rdata(m_rdata), .nack(m_nack),
    .scl_low(scl_low), .sda_low(sda_low), .sda_in(sda_in)
  );
endmodule
