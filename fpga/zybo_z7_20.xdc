# TMC on the Digilent Zybo Z7-20 (xc7z020clg400-1): clocks, timing and pins.
# Top: fpga/tmc_zybo_z7_top.sv. Pin names follow Digilent's Zybo-Z7-Master.xdc.
# Build: fpga/build_fpga.sh -board zybo-z7-20   ->  fpga/build/zybo-z7-20/tmc.bit
# Programmable logic only: load over JTAG; the Zynq PS is not configured.

# ---------------- clock ----------------
set_property -dict { PACKAGE_PIN K17 IOSTANDARD LVCMOS33 } [get_ports sysclk]
create_clock -name sys_clk -period 8.000 [get_ports sysclk]
# The 25 MHz MMCM output clock is derived automatically.

# ---------------- buttons ----------------
set_property -dict { PACKAGE_PIN K18 IOSTANDARD LVCMOS33 } [get_ports {btn[0]}]
set_property -dict { PACKAGE_PIN P16 IOSTANDARD LVCMOS33 } [get_ports {btn[1]}]
set_property -dict { PACKAGE_PIN K19 IOSTANDARD LVCMOS33 } [get_ports {btn[2]}]
set_property -dict { PACKAGE_PIN Y16 IOSTANDARD LVCMOS33 } [get_ports {btn[3]}]

# ---------------- switches ----------------
set_property -dict { PACKAGE_PIN G15 IOSTANDARD LVCMOS33 } [get_ports {sw[0]}]
set_property -dict { PACKAGE_PIN P15 IOSTANDARD LVCMOS33 } [get_ports {sw[1]}]
set_property -dict { PACKAGE_PIN W13 IOSTANDARD LVCMOS33 } [get_ports {sw[2]}]
set_property -dict { PACKAGE_PIN T16 IOSTANDARD LVCMOS33 } [get_ports {sw[3]}]

# ---------------- LEDs ----------------
set_property -dict { PACKAGE_PIN M14 IOSTANDARD LVCMOS33 } [get_ports {led[0]}]
set_property -dict { PACKAGE_PIN M15 IOSTANDARD LVCMOS33 } [get_ports {led[1]}]
set_property -dict { PACKAGE_PIN G14 IOSTANDARD LVCMOS33 } [get_ports {led[2]}]
set_property -dict { PACKAGE_PIN D18 IOSTANDARD LVCMOS33 } [get_ports {led[3]}]

set_property -dict { PACKAGE_PIN Y11 IOSTANDARD LVCMOS33 } [get_ports led5_r]
set_property -dict { PACKAGE_PIN T5  IOSTANDARD LVCMOS33 } [get_ports led5_g]
set_property -dict { PACKAGE_PIN Y12 IOSTANDARD LVCMOS33 } [get_ports led5_b]
set_property -dict { PACKAGE_PIN V16 IOSTANDARD LVCMOS33 } [get_ports led6_r]
set_property -dict { PACKAGE_PIN F17 IOSTANDARD LVCMOS33 } [get_ports led6_g]
set_property -dict { PACKAGE_PIN M17 IOSTANDARD LVCMOS33 } [get_ports led6_b]

# ---------------- Pmod JD: raw TMC outputs ----------------
# JD1..JD4 = rail_en[0..3], JD7 = fan_pwm, JD8 = pump_en, JD9 = irq_n, JD10 = wdt_en
set_property -dict { PACKAGE_PIN T14 IOSTANDARD LVCMOS33 } [get_ports {jd[0]}]
set_property -dict { PACKAGE_PIN T15 IOSTANDARD LVCMOS33 } [get_ports {jd[1]}]
set_property -dict { PACKAGE_PIN P14 IOSTANDARD LVCMOS33 } [get_ports {jd[2]}]
set_property -dict { PACKAGE_PIN R14 IOSTANDARD LVCMOS33 } [get_ports {jd[3]}]
set_property -dict { PACKAGE_PIN U14 IOSTANDARD LVCMOS33 } [get_ports {jd[4]}]
set_property -dict { PACKAGE_PIN U15 IOSTANDARD LVCMOS33 } [get_ports {jd[5]}]
set_property -dict { PACKAGE_PIN V17 IOSTANDARD LVCMOS33 } [get_ports {jd[6]}]
set_property -dict { PACKAGE_PIN V18 IOSTANDARD LVCMOS33 } [get_ports {jd[7]}]

# ---------------- Pmod JE: SMBus monitor ----------------
# JE1 = SCL, JE2 = SDA (internal bus, driven push-pull for probing), JE3 = NACK seen,
# JE4 = temperature >= 85 C
set_property -dict { PACKAGE_PIN V12 IOSTANDARD LVCMOS33 } [get_ports {je[0]}]
set_property -dict { PACKAGE_PIN W16 IOSTANDARD LVCMOS33 } [get_ports {je[1]}]
set_property -dict { PACKAGE_PIN J15 IOSTANDARD LVCMOS33 } [get_ports {je[2]}]
set_property -dict { PACKAGE_PIN H15 IOSTANDARD LVCMOS33 } [get_ports {je[3]}]

# ---------------- timing exceptions ----------------
# Buttons and switches are asynchronous and enter through two-flop synchronizers
# (tmc_zybo_z7_top, demo_bmc, rst_sync, sync_debounce). Outputs drive LEDs and
# Pmod headers: no external timing budget.
set_false_path -from [get_ports {btn[*] sw[*]}]
set_false_path -to   [get_ports {led[*] led5_* led6_* jd[*] je[*]}]

# ---------------- configuration ----------------
set_property CFGBVS VCCO        [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
