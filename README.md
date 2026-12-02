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

The design targets a small AMD 7-series part: a Spartan-7 by default, the Artix-7 on a Digilent Basys 3 board, or the Zynq-7020 on a Digilent Zybo Z7-20. Run from Linux or Git Bash on Windows; the script finds Vivado in `PATH`, `$VIVADO` or `C:/Xilinx/<version>/Vivado`.

```
make fpga                                       # Spartan-7 xc7s25csga324-1: synthesis, place and route, reports
fpga/build_fpga.sh -part xc7s15ftgb196-1        # any other 7-series part
fpga/build_fpga.sh -pins board.xdc              # your own board's pins: also writes fpga/build/tmc.bit
make basys3                                     # Basys 3 demo bitstream: fpga/build/basys3/tmc.bit
make basys3-sim                                 # xsim test: built-in BMC drives the TMC over SMBus
make zybo                                       # Zybo Z7-20 demo bitstream: fpga/build/zybo-z7-20/tmc.bit
```

The build fails if timing is not met. Reports (utilization, timing, CDC, DRC, power) are in `<out>/reports/`, the log in `<out>/vivado.log`. Without a pin file no bitstream is written, because Vivado would place the I/Os at random.

| File | Purpose |
| --- | --- |
| `fpga/tmc_fpga_top.sv` | Generic pin wrapper: SDA as an open-drain pin |
| `fpga/tmc_timing.xdc` | 25 MHz clock, LVCMOS33, false paths on the synchronized inputs, `temp_c` input delay |
| `fpga/tmc_basys3_top.sv`, `fpga/basys3.xdc` | Basys 3 wrapper and pins: 100 → 25 MHz MMCM, switches, LEDs, 7-segment display, simulated regulators |
| `fpga/tmc_zybo_z7_top.sv`, `fpga/zybo_z7_20.xdc` | Zybo Z7-20 wrapper and pins: 125 → 25 MHz MMCM, heater model, RGB status LEDs, built-in BMC only |
| `fpga/demo_bmc.sv`, `fpga/i2c_master_lite.sv` | Built-in BMC for the demos: buttons → SMBus register writes, status polling |
| `fpga/sim/tb_demo_bmc.sv`, `fpga/sim/run_sim.sh` | Self-checking xsim test of the built-in BMC with the TMC |
| `fpga/build.tcl`, `fpga/build_fpga.sh` | Vivado non-project flow and the launcher |

Typical result for the TMC alone: about 420 LUTs and 310 flip-flops, no block RAM, 24 I/Os, more than 20 ns of slack at 25 MHz. The Basys 3 build with the built-in BMC uses about 640 LUTs and 620 flip-flops.

### Basys 3 demo

Program `fpga/build/basys3/tmc.bit` from the Vivado Hardware Manager.

| Control | Function |
| --- | --- |
| SW7–SW0 | Temperature in °C, binary (85 = warning, full fan; 105 = critical trip) |
| SW12 | Leak: rails and pump off |
| SW13 | Up: simulated regulators report power-good 2 ms after each enable. Down: power-good comes from SW11–SW8 |
| SW11–SW8 | With SW13 up, forces that rail's power-good low (fault injection) |
| SW14 | Up: built-in BMC owns the SMBus. Down: external BMC on Pmod JA |
| SW15 | Built-in BMC "firmware alive": kicks the watchdog while up |
| btnU / btnD | Built-in BMC: power on / power off (`CTRL.PWR_REQ`) |
| btnR | Built-in BMC: clear faults (`CMD.FAULT_CLEAR`, then `FAULT_STATUS`) |
| btnL | Built-in BMC: toggle the watchdog (`CTRL.WDT_EN`) |
| btnC | Reset |
| LD3–LD0 | `rail_en` |
| LD4, LD5, LD6, LD7 | Pump, fan PWM (brightness = duty), IRQ, watchdog enabled |
| LD11–LD8, LD12 | Power-good seen by the TMC, leak |
| LD13, LD14, LD15 | Built-in BMC saw a NACK, built-in BMC mode, clock locked |
| 7-segment | Built-in BMC mode, read back every 20 ms: sequencer state (0 OFF, 1 RAMP, 2 CHECK, 3 ON, 4 PDOWN, 5 HOLD), `t` when a trip is latched, `FAULT_STATUS` in hex |
| Pmod JA1 / JA2 | SMBus SCL / SDA to an external BMC (SW14 down): open drain, fit 4.7k pull-ups to 3.3 V |
| Pmod JB | `rail_en[3:0]`, `fan_pwm`, `pump_en`, `irq_n` for a scope or logic analyzer |

With SW13 and SW14 up the board needs nothing else. The built-in BMC sets `IRQ_EN` to `0xFF` at start-up and then talks to the TMC over the real SMBus protocol inside the FPGA, at about 100 kHz. A walk-through:

1. Press btnU: LD0–LD3 light in order and the display shows `3` (ON).
2. Raise SW9: rail 1 loses power-good, the rails drop, the display shows `5` (HOLD) with fault `02` (PG_LOST), and LD6 (IRQ) lights. Lower SW9 and press btnR to clear; the tray powers up again because `PWR_REQ` is still set.
3. Set SW7–SW0 to 105 (`01101001`) or raise SW12: a hardware trip, `t` on the display. Remove the cause and press btnR.
4. Raise SW15, then press btnL to enable the watchdog. Lower SW15 ("firmware hangs"): about 100 ms later fault `20` (WDT) appears and the fan goes to full.

With SW14 down, an external BMC drives Pmod JA instead, such as a Raspberry Pi, Arduino or USB-to-I2C adapter. For example, from a Raspberry Pi: `i2cset -y 1 0x40 0x19 0xff` (enable IRQs), then `i2cset -y 1 0x40 0x10 0x01` (set `CTRL.PWR_REQ`).

### Zybo Z7-20 demo

The same built-in BMC on a Zybo Z7-20, in the programmable logic only: the ARM cores are not used. Program `fpga/build/zybo-z7-20/tmc.bit` over JTAG from the Vivado Hardware Manager. The board has only 4 switches, 4 buttons and 4 LEDs, so temperature comes from a heater model instead of switches, and there is no external-BMC mode.

| Control | Function |
| --- | --- |
| BTN0 / BTN1 | Power on / power off (`CTRL.PWR_REQ`) |
| BTN2 | Clear faults (`CMD.FAULT_CLEAR`, then `FAULT_STATUS`) |
| BTN3 | Toggle the watchdog (`CTRL.WDT_EN`) |
| BTN1 + BTN2 held | Reset |
| SW0 | BMC "firmware alive": kicks the watchdog while up |
| SW1 | Rail 1 loses power-good (fault injection) |
| SW2 | Heater: temperature rises 1 °C every 50 ms to 120 °C (warning at 85 °C after about 3 s, trip at 105 °C after about 4 s); down: cools back to 25 °C |
| SW3 | Leak |
| LD3–LD0 | `rail_en` |
| LD5 (RGB) | Power state read back over SMBus: off = OFF, yellow = RAMP/CHECK/PDOWN, green = ON, red = fault HOLD or trip latched |
| LD6 (RGB) | Cooling: blue = fan PWM (brighter = faster), green = pump on, red = IRQ |
| Pmod JD | JD1–JD4 `rail_en[0..3]`, JD7 `fan_pwm`, JD8 `pump_en`, JD9 `irq_n`, JD10 watchdog enabled |
| Pmod JE | JE1 SCL, JE2 SDA of the internal SMBus for a logic analyzer, JE3 NACK seen, JE4 temperature ≥ 85 °C |

A walk-through: press BTN0 and LD0–LD3 light in order while LD5 goes yellow, then green. Raise SW2: after about 3 s LD6 turns red (TEMP_WARN interrupt) and brighter blue (fan forced to full); at 105 °C the rails drop and LD5 turns red. Lower SW2, wait for it to cool below 105 °C, and press BTN2. Raise SW1 for a PG-lost fault on rail 1, or SW3 for a leak (LD6 loses its green: pump off).

## Not included (see exercises)

SMBus PEC, clock stretching, PMBus telemetry master, LTPI tunneling, dual-image field update, multi-clock-domain sensor input. Each is a graded exercise with the architectural questions to answer first.
