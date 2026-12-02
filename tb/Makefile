# cocotb + Icarus Verilog regression.  Run from tb/:  make   (or from the root: make sim)
SIM            ?= icarus
TOPLEVEL_LANG  ?= verilog

RTL_DIR        := ../rtl
VERILOG_SOURCES = $(RTL_DIR)/rst_sync.sv $(RTL_DIR)/sync_debounce.sv $(RTL_DIR)/smbus_target.sv \
                  $(RTL_DIR)/tmc_regs.sv $(RTL_DIR)/power_seq.sv $(RTL_DIR)/watchdog.sv \
                  $(RTL_DIR)/pwm8.sv $(RTL_DIR)/event_fifo.sv $(RTL_DIR)/tmc_top.sv tb_top.sv

COMPILE_ARGS   += -g2012 -I$(RTL_DIR)/generated
COCOTB_TOPLEVEL     = tb_top
COCOTB_TEST_MODULES = test_tmc

include $(shell cocotb-config --makefiles)/Makefile.sim
