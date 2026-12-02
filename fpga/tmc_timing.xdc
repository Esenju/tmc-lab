# TMC timing and I/O constraints (board-independent).
# Pin locations go in a separate board XDC passed with -pins (see fpga/build.tcl).

# 25 MHz system clock (tmc_top hardware defaults depend on it).
create_clock -name clk -period 40.000 [get_ports clk]

# 3.3 V I/O on every pin; SDA is open drain with an external pull-up.
set_property IOSTANDARD LVCMOS33 [get_ports *]
set_property CFGBVS VCCO        [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]

# Asynchronous inputs: each enters through rst_sync or sync_debounce (R15),
# whose first flops carry ASYNC_REG in the RTL. No timing relationship to clk.
set_false_path -from [get_ports {arst_n scl sda pg_i[*] leak_i}]

# temp_c is specified as already in the clk domain (ARCHITECTURE.md section 4),
# e.g. from a sensor bridge clocked by the same oscillator. Budget 10 ns of the
# 40 ns period for the external source. If temp_c comes from another clock,
# this is wrong: see exercise E7 and add a proper CDC instead.
set_input_delay -clock clk -max 10.000 [get_ports {temp_c[*]}]
set_input_delay -clock clk -min  0.000 [get_ports {temp_c[*]}]

# Outputs drive slow board loads (regulator enables, fan, pump, IRQ, SMBus at
# <= 1 MHz). R7's "2 cycles" is measured at the FPGA, so no external budget.
set_false_path -to [get_ports {rail_en[*] fan_pwm pump_en irq_n sda}]
