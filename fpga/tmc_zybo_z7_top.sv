// Digilent Zybo Z7-20 (Zynq-7020 xc7z020clg400-1) wrapper for tmc_top: a
// self-contained bench demo in the programmable logic only (the ARM cores are
// not used). The built-in BMC (demo_bmc) talks to the TMC over a real SMBus
// inside the FPGA, as on the Basys 3, but the Zybo has only 4 switches,
// 4 buttons and 4 LEDs plus two RGB LEDs, so the controls are condensed:
//
//   125 MHz (K17)  -> MMCM -> 25 MHz (tmc_top timing defaults assume 25 MHz)
//
//   BTN0           power on        (CTRL.PWR_REQ = 1)
//   BTN1           power off       (CTRL.PWR_REQ = 0)
//   BTN2           clear faults    (CMD.FAULT_CLEAR, then FAULT_STATUS)
//   BTN3           toggle the watchdog (CTRL.WDT_EN)
//   BTN1 + BTN2    held together: reset
//
//   SW0            BMC "firmware alive": kicks the watchdog while up
//   SW1            fault injection: rail 1 loses power-good
//   SW2            heater: temperature climbs 1 C every 50 ms up to 120 C
//                  (warning at 85 C after ~3 s, trip at 105 C after ~4 s);
//                  down: cools back to 25 C at the same rate
//   SW3            leak sensor
//
//   LD3..LD0       rail_en[3:0]
//   LD5 (RGB)      power state, read back over SMBus every 20 ms:
//                    off = OFF, yellow = RAMP/CHECK/PDOWN, green = ON,
//                    red = fault HOLD or hardware trip latched
//   LD6 (RGB)      cooling: blue = fan PWM (brighter = faster),
//                    green = pump on, red = IRQ asserted
//
//   Pmod JD        raw outputs: JD1..JD4 rail_en[0..3], JD7 fan_pwm,
//                  JD8 pump_en, JD9 irq_n, JD10 watchdog enabled
//   Pmod JE        SMBus monitor for a logic analyzer: JE1 SCL, JE2 SDA,
//                  JE3 BMC saw a NACK, JE4 heater temperature >= 85 C
module tmc_zybo_z7_top (
  input  wire       sysclk,    // 125 MHz, K17
  input  wire [3:0] btn,
  input  wire [3:0] sw,
  output wire [3:0] led,
  output wire       led5_r, led5_g, led5_b,
  output wire       led6_r, led6_g, led6_b,
  output wire [7:0] jd,
  output wire [3:0] je
);
  // ---------------- 125 MHz -> 25 MHz ----------------
  wire clk_fb, clk25_mmcm, clk25, locked;

  MMCME2_BASE #(
    .CLKIN1_PERIOD   (8.0),    // 125 MHz
    .DIVCLK_DIVIDE   (1),
    .CLKFBOUT_MULT_F (8.0),    // VCO 1000 MHz
    .CLKOUT0_DIVIDE_F(40.0)    // 25 MHz
  ) u_mmcm (
    .CLKIN1(sysclk), .CLKFBIN(clk_fb), .CLKFBOUT(clk_fb),
    .CLKOUT0(clk25_mmcm), .LOCKED(locked),
    .PWRDWN(1'b0), .RST(1'b0)
  );

  BUFG u_bufg (.I(clk25_mmcm), .O(clk25));

  // Reset: until the MMCM locks, or while BTN1 and BTN2 are held together.
  wire arst_n = locked & ~(btn[1] & btn[2]);
  wire rst_n;
  rst_sync u_rst (.clk(clk25), .arst_n(arst_n), .rst_n(rst_n));

  // ---------------- switches into the clk25 domain ----------------
  (* ASYNC_REG = "TRUE" *) reg [3:0] sw_s1 = 4'd0, sw_s2 = 4'd0;
  always @(posedge clk25) begin
    sw_s1 <= sw;
    sw_s2 <= sw_s1;
  end

  // ---------------- heater model: temp_c ----------------
  // Generated in the clk25 domain, as tmc_top expects (ARCHITECTURE.md section 4).
  localparam integer TEMP_STEP = 1250000;          // 50 ms at 25 MHz
  localparam [7:0]   T_AMBIENT = 8'd25, T_MAX = 8'd120;

  reg [7:0]  temp_c = T_AMBIENT;
  reg [20:0] tdiv   = 21'd0;
  always @(posedge clk25)
    if (tdiv == TEMP_STEP - 1) begin
      tdiv <= 21'd0;
      if      ( sw_s2[2] && temp_c < T_MAX)     temp_c <= temp_c + 8'd1;
      else if (!sw_s2[2] && temp_c > T_AMBIENT) temp_c <= temp_c - 8'd1;
    end else begin
      tdiv <= tdiv + 21'd1;
    end

  // ---------------- simulated regulators ----------------
  localparam integer PG_DELAY = 50000;   // 2 ms at 25 MHz: well inside the 10 ms PG timeout

  wire [3:0] rail_en;
  reg  [3:0] pg_sim = 4'b0;

  genvar i;
  generate
    for (i = 0; i < 4; i = i + 1) begin : g_vr
      reg [15:0] cnt = 16'd0;
      always @(posedge clk25)
        if (!rail_en[i]) begin
          cnt       <= 16'd0;
          pg_sim[i] <= 1'b0;
        end else if (cnt == PG_DELAY) begin
          pg_sim[i] <= 1'b1;
        end else begin
          cnt <= cnt + 16'd1;
        end
    end
  endgenerate

  // SW1 kills rail 1. Asynchronous mix is fine: pg_i enters through sync_debounce.
  wire [3:0] pg_i = pg_sim & ~{2'b00, sw[1], 1'b0};

  // ---------------- built-in BMC and the TMC on an internal SMBus ----------------
  wire sda_oe, m_scl_low, m_sda_low;
  wire bus_scl = ~m_scl_low;
  wire bus_sda = ~(m_sda_low | sda_oe);   // wired-AND

  wire [7:0] pwr_state, fault_status;
  wire       wdt_en, i2c_err;

  demo_bmc u_bmc (
    .clk(clk25), .rst_n(rst_n), .enable(1'b1),
    .btn_on(btn[0]), .btn_off(btn[1]), .btn_clear(btn[2]), .btn_wdt(btn[3]), .kick_en(sw[0]),
    .scl_low(m_scl_low), .sda_low(m_sda_low), .sda_in(bus_sda),
    .pwr_state(pwr_state), .fault_status(fault_status), .wdt_en(wdt_en), .i2c_err(i2c_err)
  );

  wire fan_pwm, pump_en, irq_n;

  tmc_top u_tmc (
    .clk(clk25), .arst_n(arst_n),
    .scl_i(bus_scl), .sda_i(bus_sda), .sda_oe(sda_oe),
    .pg_i(pg_i), .leak_i(sw[3]), .temp_c(temp_c),
    .rail_en(rail_en), .fan_pwm(fan_pwm), .pump_en(pump_en), .irq_n(irq_n)
  );

  // ---------------- indicators ----------------
  assign led = rail_en;

  // The RGB LEDs are very bright: run them at 1/8 duty.
  reg [2:0] dim = 3'd0;
  always @(posedge clk25) dim <= dim + 3'd1;
  wire on = (dim == 3'd0);

  wire [2:0] st      = pwr_state[2:0];
  wire       st_red  = pwr_state[3] || st == 3'd5;              // trip or HOLD
  wire       st_grn  = !st_red && st != 3'd0;                   // ON, or with red = yellow
  wire       st_ylw  = !st_red && (st == 3'd1 || st == 3'd2 || st == 3'd4);

  assign led5_r = on & (st_red | st_ylw);
  assign led5_g = on & st_grn;
  assign led5_b = 1'b0;

  assign led6_r = on & ~irq_n;
  assign led6_g = on & pump_en;
  assign led6_b = on & fan_pwm;

  assign jd = {wdt_en, irq_n, pump_en, fan_pwm, rail_en};
  assign je = {temp_c >= 8'd85, i2c_err, bus_sda, bus_scl};
endmodule
