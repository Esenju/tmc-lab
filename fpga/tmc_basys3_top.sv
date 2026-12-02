// Digilent Basys 3 (Artix-7 xc7a35tcpg236-1) wrapper for tmc_top: a bench demo.
//
//   100 MHz oscillator -> MMCM -> 25 MHz (tmc_top timing defaults assume 25 MHz)
//   btnC               -> reset (held in reset until the MMCM locks)
//   SW7..SW0           -> temp_c in degrees C, binary (85 = warning, 105 = critical trip)
//   SW11..SW8          -> power-good per rail; in simulated-regulator mode, fault injection
//   SW12               -> leak sensor
//   SW13               -> 1 = simulated regulators: each rail reports power-good 2 ms after
//                         its enable, unless its SW8..SW11 switch is up (forces PG low)
//                         0 = power-good comes straight from SW8..SW11
//   SW14               -> 1 = built-in BMC (demo_bmc) drives the SMBus inside the FPGA
//                         0 = external BMC on Pmod JA
//   SW15               -> built-in BMC "firmware alive": kicks the watchdog while up
//   btnU / btnD        -> built-in BMC: power on / power off (CTRL.PWR_REQ)
//   btnR               -> built-in BMC: clear faults (CMD.FAULT_CLEAR, then FAULT_STATUS)
//   btnL               -> built-in BMC: toggle the watchdog (CTRL.WDT_EN)
//   Pmod JA1 / JA2     -> SMBus SCL / SDA to an external BMC (open drain; 4.7k pull-ups)
//   Pmod JB            -> raw outputs for a scope or logic analyzer
//
//   LD3..LD0   rail_en[3:0]          LD11..LD8  power-good as seen by the TMC
//   LD4        pump_en               LD12       leak input
//   LD5        fan PWM (brightness)  LD13       built-in BMC saw a NACK
//   LD6        IRQ asserted          LD14       built-in BMC mode
//   LD7        watchdog enabled      LD15       MMCM locked
//
//   7-segment (built-in BMC mode, read back over SMBus every 20 ms):
//     digit 3   sequencer state: 0 OFF, 1 RAMP, 2 CHECK, 3 ON, 4 PDOWN, 5 HOLD
//     digit 2   "t" when a hardware trip is latched
//     digits 1-0 FAULT_STATUS in hex
module tmc_basys3_top (
  input  wire        clk,      // 100 MHz, W5
  input  wire        btnC,     // centre button, active high
  input  wire        btnU,
  input  wire        btnD,
  input  wire        btnL,
  input  wire        btnR,
  input  wire [15:0] sw,
  input  wire        ja_scl,   // JA1
  inout  wire        ja_sda,   // JA2
  output wire [15:0] led,
  output wire [6:0]  jb,       // rail_en[3:0], fan_pwm, pump_en, irq_n
  output reg  [6:0]  seg,      // a..g, active low
  output wire        dp,
  output reg  [3:0]  an        // digit enables, active low
);
  // ---------------- 100 MHz -> 25 MHz ----------------
  wire clk_fb, clk25_mmcm, clk25, locked;

  MMCME2_BASE #(
    .CLKIN1_PERIOD   (10.0),   // 100 MHz
    .DIVCLK_DIVIDE   (1),
    .CLKFBOUT_MULT_F (10.0),   // VCO 1000 MHz
    .CLKOUT0_DIVIDE_F(40.0)    // 25 MHz
  ) u_mmcm (
    .CLKIN1(clk), .CLKFBIN(clk_fb), .CLKFBOUT(clk_fb),
    .CLKOUT0(clk25_mmcm), .LOCKED(locked),
    .PWRDWN(1'b0), .RST(1'b0)
  );

  BUFG u_bufg (.I(clk25_mmcm), .O(clk25));

  // tmc_top synchronizes the reset release itself (rst_sync); the demo logic
  // gets its own synchronizer.
  wire arst_n = locked & ~btnC;
  wire rst_n;
  rst_sync u_rst (.clk(clk25), .arst_n(arst_n), .rst_n(rst_n));

  // ---------------- switches into the clk25 domain ----------------
  // tmc_top expects temp_c already in its clock domain. Flipping one switch at a
  // time changes one bit, so the bus cannot be captured half-updated.
  (* ASYNC_REG = "TRUE" *) reg [8:0] sw_s1 = 9'd0, sw_s2 = 9'd0;
  always @(posedge clk25) begin
    sw_s1 <= {sw[14], sw[7:0]};
    sw_s2 <= sw_s1;
  end
  wire [7:0] temp_c   = sw_s2[7:0];
  wire       bmc_mode = sw_s2[8];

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

  // Asynchronous mix is fine here: pg_i enters tmc_top through sync_debounce.
  wire [3:0] pg_i = sw[13] ? (pg_sim & ~sw[11:8]) : sw[11:8];

  // ---------------- SMBus: built-in or external BMC ----------------
  // Built-in mode: an internal wired-AND bus between demo_bmc and the TMC; the
  // Pmod pins are released. External mode: the TMC talks on the Pmod pins.
  // demo_bmc always listens to the internal bus, never to the pins, so no
  // unsynchronized pin reaches it (it is idle in external mode anyway).
  wire sda_oe, m_scl_low, m_sda_low;
  wire int_sda = ~(m_sda_low | sda_oe);
  wire bus_scl = bmc_mode ? ~m_scl_low : ja_scl;
  wire bus_sda = bmc_mode ? int_sda    : ja_sda;

  assign ja_sda = (sda_oe & ~bmc_mode) ? 1'b0 : 1'bz;   // open drain: never drive high

  wire [7:0] pwr_state, fault_status;
  wire       wdt_en, i2c_err;

  demo_bmc u_bmc (
    .clk(clk25), .rst_n(rst_n), .enable(bmc_mode),
    .btn_on(btnU), .btn_off(btnD), .btn_clear(btnR), .btn_wdt(btnL), .kick_en(sw[15]),
    .scl_low(m_scl_low), .sda_low(m_sda_low), .sda_in(int_sda),
    .pwr_state(pwr_state), .fault_status(fault_status), .wdt_en(wdt_en), .i2c_err(i2c_err)
  );

  // ---------------- the TMC ----------------
  wire fan_pwm, pump_en, irq_n;

  tmc_top u_tmc (
    .clk(clk25), .arst_n(arst_n),
    .scl_i(bus_scl), .sda_i(bus_sda), .sda_oe(sda_oe),
    .pg_i(pg_i), .leak_i(sw[12]), .temp_c(temp_c),
    .rail_en(rail_en), .fan_pwm(fan_pwm), .pump_en(pump_en), .irq_n(irq_n)
  );

  // ---------------- indicators ----------------
  assign led = {locked, bmc_mode, i2c_err, sw[12], pg_i,
                wdt_en, ~irq_n, fan_pwm, pump_en, rail_en};
  assign jb  = {irq_n, pump_en, fan_pwm, rail_en};

  // ---------------- 7-segment display ----------------
  function [6:0] hex7(input [3:0] h);   // gfedcba, active low
    case (h)
      4'h0: hex7 = 7'b1000000;  4'h1: hex7 = 7'b1111001;
      4'h2: hex7 = 7'b0100100;  4'h3: hex7 = 7'b0110000;
      4'h4: hex7 = 7'b0011001;  4'h5: hex7 = 7'b0010010;
      4'h6: hex7 = 7'b0000010;  4'h7: hex7 = 7'b1111000;
      4'h8: hex7 = 7'b0000000;  4'h9: hex7 = 7'b0010000;
      4'hA: hex7 = 7'b0001000;  4'hB: hex7 = 7'b0000011;
      4'hC: hex7 = 7'b1000110;  4'hD: hex7 = 7'b0100001;
      4'hE: hex7 = 7'b0000110;  default: hex7 = 7'b0001110;
    endcase
  endfunction

  localparam [6:0] SEG_T     = 7'b0000111;   // "t": d, e, f, g
  localparam [6:0] SEG_BLANK = 7'b1111111;

  reg [16:0] refresh = 17'd0;                // each digit ~190 Hz at 25 MHz
  always @(posedge clk25) refresh <= refresh + 17'd1;

  always @(posedge clk25) begin
    if (!bmc_mode) begin
      an  <= 4'b1111;                        // external BMC: nothing to show
      seg <= SEG_BLANK;
    end else
      case (refresh[16:15])
        2'd0: begin an <= 4'b1110; seg <= hex7(fault_status[3:0]); end
        2'd1: begin an <= 4'b1101; seg <= hex7(fault_status[7:4]); end
        2'd2: begin an <= 4'b1011; seg <= pwr_state[3] ? SEG_T : SEG_BLANK; end
        2'd3: begin an <= 4'b0111; seg <= hex7({1'b0, pwr_state[2:0]}); end
      endcase
  end
  assign dp = 1'b1;
endmodule
