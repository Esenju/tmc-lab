// FPGA pin wrapper for tmc_top.
// Adds what the core leaves to the board level (ARCHITECTURE.md section 3):
//   - SDA as a real open-drain pin: drive 0 or release (Z); read back from the pad.
//   - SCL is input only (the target does not stretch the clock).
// Everything else passes straight through. Hardware timing defaults in tmc_top
// assume clk = 25 MHz.
module tmc_fpga_top (
  input  wire       clk,        // 25 MHz system clock
  input  wire       arst_n,     // board reset, active low
  input  wire       scl,        // SMBus clock from the BMC
  inout  wire       sda,        // SMBus data, open drain (external pull-up)
  input  wire [3:0] pg_i,       // regulator power-good
  input  wire       leak_i,     // leak sensor, active high
  input  wire [7:0] temp_c,     // temperature, assumed synchronous to clk
  output wire [3:0] rail_en,    // regulator enables
  output wire       fan_pwm,
  output wire       pump_en,
  output wire       irq_n
);
  wire sda_oe;

  assign sda = sda_oe ? 1'b0 : 1'bz;   // open drain: never drive high

  tmc_top u_tmc (
    .clk(clk), .arst_n(arst_n),
    .scl_i(scl), .sda_i(sda), .sda_oe(sda_oe),
    .pg_i(pg_i), .leak_i(leak_i), .temp_c(temp_c),
    .rail_en(rail_en), .fan_pwm(fan_pwm), .pump_en(pump_en), .irq_n(irq_n)
  );
endmodule
