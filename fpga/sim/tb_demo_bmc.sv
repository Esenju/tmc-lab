// Self-checking test of the built-in BMC (demo_bmc + i2c_master_lite) driving
// the real tmc_top over a wired-AND SMBus, as in the Basys 3 build.
// Timing is scaled down so the run takes seconds. Run: fpga/sim/run_sim.sh
`timescale 1ns/1ps
module tb_demo_bmc;
  logic clk = 1'b0;
  always #20 clk = ~clk;                       // 25 MHz

  logic       arst_n = 1'b0;
  logic       btn_on = 0, btn_off = 0, btn_clear = 0, btn_wdt = 0, kick_en = 1;
  logic       leak = 0;
  logic [7:0] temp = 8'd25;

  // ---------------- DUT: built-in BMC + TMC on one bus ----------------
  wire m_scl_low, m_sda_low, sda_oe;
  wire bus_scl = ~m_scl_low;
  wire bus_sda = ~(m_sda_low | sda_oe);

  wire       rst_n;
  wire [7:0] pwr_state, fault_status;
  wire       wdt_en, i2c_err;
  wire [3:0] rail_en;
  wire       fan_pwm, pump_en, irq_n;
  logic [3:0] pg = 4'b0;

  rst_sync u_rst (.clk(clk), .arst_n(arst_n), .rst_n(rst_n));

  demo_bmc #(.QTR(10), .POLL_CYCLES(10000), .BTN_SAMPLE(20)) u_bmc (
    .clk(clk), .rst_n(rst_n), .enable(1'b1),
    .btn_on(btn_on), .btn_off(btn_off), .btn_clear(btn_clear), .btn_wdt(btn_wdt),
    .kick_en(kick_en),
    .scl_low(m_scl_low), .sda_low(m_sda_low), .sda_in(bus_sda),
    .pwr_state(pwr_state), .fault_status(fault_status), .wdt_en(wdt_en), .i2c_err(i2c_err)
  );

  tmc_top #(.DEB_CYCLES(4), .PG_TIMEOUT(2000), .WDT_TICK_DIV(500), .SMBUS_TIMEOUT(5000)) u_tmc (
    .clk(clk), .arst_n(arst_n),
    .scl_i(bus_scl), .sda_i(bus_sda), .sda_oe(sda_oe),
    .pg_i(pg), .leak_i(leak), .temp_c(temp),
    .rail_en(rail_en), .fan_pwm(fan_pwm), .pump_en(pump_en), .irq_n(irq_n)
  );

  // Regulator model: power-good 50 cycles after enable, drops with it.
  genvar i;
  generate
    for (i = 0; i < 4; i++) begin : g_vr
      int cnt = 0;
      always @(posedge clk)
        if (!rail_en[i]) begin cnt <= 0; pg[i] <= 1'b0; end
        else if (cnt == 50) pg[i] <= 1'b1;
        else cnt <= cnt + 1;
    end
  endgenerate

  // ---------------- helpers ----------------
  int wn;
  `define WAIT(cond, maxc, msg) \
    begin wn = 0; \
      while (!(cond)) begin \
        @(posedge clk); wn++; \
        if (wn > (maxc)) begin $display("FAIL: timeout waiting for %s", msg); $finish; end \
      end \
      $display("  ok: %s (%0d cycles)", msg, wn); \
    end

  `define CHECK(cond, msg) \
    if (!(cond)) begin $display("FAIL: %s", msg); $finish; end \
    else $display("  ok: %s", msg);

  task automatic press(ref logic b);
    b = 1'b1; repeat (100) @(posedge clk);
    b = 1'b0; repeat (100) @(posedge clk);
  endtask

  // ---------------- test ----------------
  initial begin
    repeat (10) @(posedge clk);
    arst_n = 1'b1;

    $display("1. idle after reset");
    repeat (25000) @(posedge clk);
    `CHECK(pwr_state == 8'h00 && fault_status == 8'h00, "reads PWR_STATE=0, FAULT_STATUS=0")
    `CHECK(rail_en == 4'h0 && pump_en && irq_n, "rails off, pump on, no IRQ")

    $display("2. power on (btnU)");
    press(btn_on);
    `WAIT(rail_en == 4'hF, 20000, "all four rails enabled")
    `WAIT(pwr_state[2:0] == 3'd3, 30000, "PWR_STATE reads ON")

    $display("3. leak");
    leak = 1'b1;
    `WAIT(rail_en == 4'h0, 20, "rails cut within debounce + 2 cycles")
    `WAIT(!pump_en, 2, "pump off (latched, one cycle later)")
    `WAIT(fault_status[4] && pwr_state[3], 30000, "FAULT_STATUS.LEAK and TRIP read back")
    `CHECK(!irq_n, "IRQ asserted (IRQ_EN was written at start-up)")

    $display("4. leak gone, clear (btnR)");
    leak = 1'b0;
    repeat (100) @(posedge clk);
    press(btn_clear);
    `WAIT(fault_status == 8'h00 && irq_n, 40000, "FAULT_STATUS cleared, IRQ released")
    `CHECK(pump_en, "pump back on")
    `WAIT(rail_en == 4'hF, 30000, "rails back up (PWR_REQ still set)")

    $display("5. watchdog (btnL)");
    press(btn_wdt);
    `CHECK(wdt_en, "watchdog enabled")
    repeat (150000) @(posedge clk);
    `CHECK(!fault_status[5], "no expiry while the BMC kicks")
    kick_en = 1'b0;
    `WAIT(fault_status[5], 200000, "FAULT_STATUS.WDT after kicks stop")

    $display("6. power off (btnD)");
    press(btn_off);
    `WAIT(rail_en == 4'h0, 30000, "rails off")
    `WAIT(pwr_state[2:0] == 3'd0, 30000, "PWR_STATE reads OFF")

    `CHECK(!i2c_err, "no NACK on any transaction")
    $display("PASS: built-in BMC drives the TMC over SMBus");
    $finish;
  end

  initial begin
    #50ms $display("FAIL: global timeout"); $finish;
  end
endmodule
