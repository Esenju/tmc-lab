# TMC lab: one-command entry points.
#   make regs    regenerate RTL/C/Markdown from regs/regmap.yaml
#   make lint    compile all RTL with Icarus (-Wall)
#   make sim     run the cocotb regression (Icarus Verilog)
#   make formal  prove power_seq by k-induction (Yosys)
#   make fpga    synthesize + implement for Spartan-7 (Vivado); FPGA_ARGS="-pins board.xdc" for a bitstream
#   make basys3  bitstream for the Digilent Basys 3 demo (fpga/build/basys3/tmc.bit)
#   make basys3-sim  simulate the demo's built-in BMC against the TMC (Vivado xsim)
#   make zybo    bitstream for the Digilent Zybo Z7-20 demo (fpga/build/zybo-z7-20/tmc.bit)
#   make all     all of the above
#   make clean

.PHONY: all regs lint sim formal fpga basys3 basys3-sim zybo clean

all: regs lint sim formal

regs:
	python3 scripts/gen_regs.py

lint: regs
	iverilog -g2012 -Wall -I rtl/generated -s tmc_top -o /tmp/tmc_lint.vvp rtl/*.sv
	@echo "lint: OK"

sim: regs
	$(MAKE) -C tb

formal:
	formal/run_formal.sh

fpga:
	fpga/build_fpga.sh $(FPGA_ARGS)

basys3:
	fpga/build_fpga.sh -board basys3

basys3-sim:
	fpga/sim/run_sim.sh

zybo:
	fpga/build_fpga.sh -board zybo-z7-20

clean:
	$(MAKE) -C tb clean
	rm -rf tb/sim_build tb/results.xml tb/__pycache__ formal/build fpga/build
