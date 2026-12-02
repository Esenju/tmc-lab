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
//   Pmod JA1 / JA2     -> SMBus SCL / SDA to the BMC (open drain; add 4.7k pull-ups to 3.3 V)
//   Pmod JB            -> raw outputs for a scope or logic analyzer
//
//   LD3..LD0   rail_en[3:0]          LD11..LD8  power-good as seen by the TMC
//   LD4        pump_en               LD12       leak input
//   LD5        fan PWM (brightness = duty)       LD15  MMCM locked
//   LD6        IRQ asserted
module tmc_basys3_top (
  input  wire        clk,      // 100 MHz, W5
  input  wire        btnC,     // centre button, active high
  input  wire [13:0] sw,
  input  wire        ja_scl,   // JA1
  inout  wire        ja_sda,   // JA2
  output wire [15:0] led,
  output wire [6:0]  jb        // rail_en[3:0], fan_pwm, pump_en, irq_n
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

  // tmc_top synchronizes the reset release itself (rst_sync).
  wire arst_n = locked & ~btnC;

  // ---------------- temperature from switches ----------------
  // tmc_top expects temp_c already in its clock domain. Switches are asynchronous,
  // so bring them in through two flops. Flipping one switch at a time changes one
  // bit, so the bus cannot be captured half-updated.
  (* ASYNC_REG = "TRUE" *) reg [7:0] temp_s1 = 8'd0, temp_s2 = 8'd0;
  always @(posedge clk25) begin
    temp_s1 <= sw[7:0];
    temp_s2 <= temp_s1;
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

  // Asynchronous mix is fine here: pg_i enters tmc_top through sync_debounce.
  wire [3:0] pg_i = sw[13] ? (pg_sim & ~sw[11:8]) : sw[11:8];

  // ---------------- the TMC ----------------
  wire sda_oe, fan_pwm, pump_en, irq_n;

  assign ja_sda = sda_oe ? 1'b0 : 1'bz;   // open drain: never drive high

  tmc_top u_tmc (
    .clk(clk25), .arst_n(arst_n),
    .scl_i(ja_scl), .sda_i(ja_sda), .sda_oe(sda_oe),
    .pg_i(pg_i), .leak_i(sw[12]), .temp_c(temp_s2),
    .rail_en(rail_en), .fan_pwm(fan_pwm), .pump_en(pump_en), .irq_n(irq_n)
  );

  // ---------------- indicators ----------------
  assign led = {locked, 2'b00, sw[12], pg_i, 1'b0, ~irq_n, fan_pwm, pump_en, rail_en};
  assign jb  = {irq_n, pump_en, fan_pwm, rail_en};
endmodule
