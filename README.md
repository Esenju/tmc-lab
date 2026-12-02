# TMC lab: a small FPGA-based board management controller

A practice project in management-FPGA architecture: logic that sits beside a BMC in a rack-scale AI system and keeps a liquid-cooled compute tray safe and serviceable.

The **Tray Management Controller (TMC)** gives a BMC an SMBus register interface to:

- power four rails up in order, with power-good timeouts and reverse power-down on faults
- trip all rails off in hardware within 2 cycles on critical temperature or a coolant leak
- run a BMC heartbeat watchdog and force full cooling if firmware stops responding
- drive the fan PWM and coolant pump
- latch every fault in a write-1-to-clear status register with an interrupt, and queue it in an event log

Start with **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**: requirements, block diagram, fail-safe policy, design decisions and the verification plan. Then grow the design with **[docs/EXERCISES.md](docs/EXERCISES.md)**.

## Layout

```
regs/regmap.yaml          single source of truth for the register map
scripts/gen_regs.py       -> rtl/generated/tmc_regmap.svh, sw/tmc_regs.h, docs/REGMAP.md
rtl/                      SystemVerilog RTL (Icarus- and Yosys-compatible subset)
tb/                       cocotb testbench: SMBus master model, regulator model, 9 tests
formal/                   power_seq proof harness (k-induction)
fpga/                     Vivado build: pin wrappers, constraints, Basys 3 demo
docs/                     architecture spec, generated register map, exercises
sw/                       generated C header for BMC firmware
```

## Requirements

- Python 3.9+ with `pip install cocotb pyyaml` (tested with cocotb 2.1)
- Icarus Verilog 12 (`apt install iverilog` / `brew install icarus-verilog`)
- Yosys (`apt install yosys`) for the formal proof; SymbiYosys is optional (`formal/power_seq.sby`)
- AMD Vivado (tested with 2025.1; the free Standard edition covers these parts) for the FPGA build

## Run

```
make all        # regs + lint + sim + formal
make sim        # 9 cocotb tests, about 10 s
make formal     # k-induction proof of the power sequencer
```

Expected results:

```
** TESTS=9 PASS=9 FAIL=0 SKIP=0 **
PASS: all power_seq assertions proven by k-induction (8 steps)
```

Waveforms: `make -C tb WAVES=1`, then open `tb/sim_build/tb_top.fst` in GTKWave or Surfer.

## Timing in simulation

`tb/tb_top.sv` scales the hardware timing down (debounce 4 cycles, PG timeout 200 cycles, watchdog tick 2 µs, SMBus timeout 200 µs) so the regression runs in seconds. Hardware defaults in `rtl/tmc_top.sv` assume a 25 MHz clock: 1 ms debounce, 10 ms PG timeout, 1 ms watchdog tick, 25 ms SMBus timeout.

## FPGA build

The design targets a small AMD 7-series part: a Spartan-7 by default, or the Artix-7 on a Digilent Basys 3 board. Run from Linux or Git Bash on Windows; the script finds Vivado in `PATH`, `$VIVADO` or `C:/Xilinx/<version>/Vivado`.

```
make fpga                                       # Spartan-7 xc7s25csga324-1: synthesis, place and route, reports
fpga/build_fpga.sh -part xc7s15ftgb196-1        # any other 7-series part
fpga/build_fpga.sh -pins board.xdc              # your own board's pins: also writes fpga/build/tmc.bit
make basys3                                     # Basys 3 demo bitstream: fpga/build/basys3/tmc.bit
```

The build fails if timing is not met. Reports (utilization, timing, CDC, DRC, power) are in `<out>/reports/`, the log in `<out>/vivado.log`. Without a pin file no bitstream is written, because Vivado would place the I/Os at random.

| File | Purpose |
| --- | --- |
| `fpga/tmc_fpga_top.sv` | Generic pin wrapper: SDA as an open-drain pin |
| `fpga/tmc_timing.xdc` | 25 MHz clock, LVCMOS33, false paths on the synchronized inputs, `temp_c` input delay |
| `fpga/tmc_basys3_top.sv`, `fpga/basys3.xdc` | Basys 3 wrapper and pins: 100 → 25 MHz MMCM, switches, LEDs, simulated regulators |
| `fpga/build.tcl`, `fpga/build_fpga.sh` | Vivado non-project flow and the launcher |

Typical result: about 420 LUTs and 310 flip-flops, no block RAM, 24 I/Os, more than 20 ns of slack at 25 MHz.

### Basys 3 demo

Program `fpga/build/basys3/tmc.bit` from the Vivado Hardware Manager.

| Control | Function |
| --- | --- |
| SW7–SW0 | Temperature in °C, binary (85 = warning, full fan; 105 = critical trip) |
| SW12 | Leak: rails and pump off |
| SW13 | Up: simulated regulators report power-good 2 ms after each enable. Down: power-good comes from SW11–SW8 |
| SW11–SW8 | With SW13 up, forces that rail's power-good low (fault injection) |
| btnC | Reset |
| LD3–LD0 | `rail_en` |
| LD4, LD5, LD6 | Pump, fan PWM (brightness = duty), IRQ |
| LD11–LD8, LD12, LD15 | Power-good seen by the TMC, leak, clock locked |
| Pmod JA1 / JA2 | SMBus SCL / SDA to the BMC: open drain, fit 4.7k pull-ups to 3.3 V |
| Pmod JB | `rail_en[3:0]`, `fan_pwm`, `pump_en`, `irq_n` for a scope or logic analyzer |

The temperature and leak paths work from the switches alone. Powering the rails up needs a BMC on Pmod JA, such as a Raspberry Pi, Arduino or USB-to-I2C adapter. For example, from a Raspberry Pi: `i2cset -y 1 0x40 0x10 0x01` (set `CTRL.PWR_REQ`) brings up LD0–LD3 in order; then raise SW9 to see a PG-lost fault on rail 1.

## Not included (see exercises)

SMBus PEC, clock stretching, PMBus telemetry master, LTPI tunneling, dual-image field update, multi-clock-domain sensor input. Each is a graded exercise with the architectural questions to answer first.
