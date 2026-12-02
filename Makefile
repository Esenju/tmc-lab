# TMC lab: one-command entry points.
#   make regs    regenerate RTL/C/Markdown from regs/regmap.yaml
#   make lint    compile all RTL with Icarus (-Wall)
#   make sim     run the cocotb regression (Icarus Verilog)
#   make formal  prove power_seq by k-induction (Yosys)
#   make all     all of the above
#   make clean

.PHONY: all regs lint sim formal clean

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

clean:
	$(MAKE) -C tb clean
	rm -rf tb/sim_build tb/results.xml tb/__pycache__ formal/build
