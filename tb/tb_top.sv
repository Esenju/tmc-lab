// Simulation wrapper: resolves the open-drain SDA line and scales the timing
// parameters down so tests run in milliseconds of simulated time, not seconds.
module tb_top (
  input  logic       clk,
  input  logic       arst_n,
  input  logic       scl_m,        // master drives SCL (push-pull in this model)
  input  logic       sda_m,        // master SDA: 1 = release, 0 = pull low
  output logic       sda_line,     // wired-AND of master and target
  input  logic [3:0] pg_i,
  input  logic       leak_i,
  input  logic [7:0] temp_c,
  output logic [3:0] rail_en,
  output logic       fan_pwm,
  output logic       pump_en,
  output logic       irq_n
);
  logic sda_oe;
  assign sda_line = sda_m & ~sda_oe;

  tmc_top #(
    .SMBUS_ADDR   (7'h40),
    .I2C_FILT     (3),
    .SMBUS_TIMEOUT(5000),   // 200 us at 25 MHz
    .DEB_CYCLES   (4),
    .PG_TIMEOUT   (200),
    .WDT_TICK_DIV (50),
    .PWM_DIV      (1),
    .TEMP_CRIT    (8'd105)
  ) u_dut (
    .clk(clk), .arst_n(arst_n),
    .scl_i(scl_m), .sda_i(sda_line), .sda_oe(sda_oe),
    .pg_i(pg_i), .leak_i(leak_i), .temp_c(temp_c),
    .rail_en(rail_en), .fan_pwm(fan_pwm), .pump_en(pump_en), .irq_n(irq_n)
  );
endmodule
