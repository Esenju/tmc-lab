# TMC — Tray Management Controller: architecture spec

A small, complete management FPGA for a fictional liquid-cooled compute tray with four power rails. It is the kind of block that sits beside a BMC in a rack-scale AI system: the BMC firmware is in charge, and the FPGA does what must be fast, deterministic and safe.

The goal of this project is practice in **architectural development**: requirements → partitioning → interfaces → register map → fail-safe policy → verification plan, with working RTL and tests you can extend.

---

## 1. Requirements

Each requirement has an ID. Section 8 traces every ID to a test.

| ID | Requirement |
| --- | --- |
| R1 | The BMC controls and observes the TMC over SMBus (7-bit address 0x40), using byte-addressed registers with auto-increment. |
| R2 | On power request, enable rails 0 → 3 in order. Each rail must report power-good (PG) within `PG_TIMEOUT` before the next rail is enabled. |
| R3 | If a rail's PG doesn't arrive in time, record the fault and rail, and power down every enabled rail in reverse order. |
| R4 | If any enabled rail loses PG while ON, record the fault and rail, and power down in reverse order. |
| R5 | When the power request is removed, power down in reverse order, with no fault. |
| R6 | After a sequencer fault, the tray stays off until the BMC clears the fault (no automatic retry). |
| R7 | Temperature at or above `TEMP_CRIT` (fixed in hardware, not writable) or a leak removes all rail enables **within 2 clock cycles**, without depending on firmware or the sequencer FSM. |
| R8 | A hardware trip is latched; the tray cannot power up again until the cause is gone and the BMC clears it. |
| R9 | A leak turns the coolant pump off and keeps it off until cleared. |
| R10 | Temperature at or above the programmable warning threshold, a hardware trip, or a watchdog expiry forces the fans to full duty. |
| R11 | When enabled, the BMC must kick the watchdog (write 0xA5) before it expires; on expiry, record the fault and force full cooling. |
| R12 | Every fault sets a latched, write-1-to-clear status bit; an enabled status bit asserts the active-low IRQ. |
| R13 | Faults are also queued in a 16-entry event log the BMC drains; overflow is flagged, never silent. |
| R14 | An SMBus transaction stalled with SCL low longer than the SMBus timeout (25 ms) resets the target state machine and flags the fault. |
| R15 | Every asynchronous input is synchronized; PG, leak, SCL and SDA are also filtered against glitches. |
| R16 | At reset, all outputs are in their safe state: rails off, fans at the reset duty, pump on, SDA released, IRQ deasserted. |

## 2. Block diagram

```mermaid
flowchart LR
  BMC[(BMC)] <-- SMBus SCL/SDA --> SMB[smbus_target]
  SMB <--> REG[tmc_regs<br/>register file]
  REG -- irq --> BMC
  PGI[PG inputs x4] --> DEB[sync_debounce]
  LEAK[leak input] --> DEB
  DEB --> SEQ[power_seq]
  DEB --> SAFE[safety logic<br/>in tmc_top]
  TEMP[temp_c] --> SAFE
  REG -- pwr_req / fault_clear --> SEQ
  SEQ -- en x4 --> GATE{{AND gate}}
  SAFE -- trip --> GATE
  SAFE -- trip --> SEQ
  GATE --> RAILS[rail_en x4]
  REG -- wdt_en / kick --> WDT[watchdog]
  WDT -- expired --> SAFE
  SAFE -- duty override --> PWM[pwm8] --> FAN[fan_pwm]
  SAFE --> PUMP[pump_en]
  SEQ & SAFE & WDT & SMB -- events --> LOG[event_fifo] --> REG
```

| Block | File | Job |
| --- | --- | --- |
| `rst_sync` | `rtl/rst_sync.sv` | Asynchronous assert, synchronous deassert reset |
| `sync_debounce` | `rtl/sync_debounce.sv` | 2-flop synchronizer + per-bit stability counter |
| `smbus_target` | `rtl/smbus_target.sv` | SMBus/I2C target: write-byte, read-byte, block auto-increment, repeated start, clock-low timeout |
| `tmc_regs` | `rtl/tmc_regs.sv` | Register file, W1C status, IRQ, command pulses |
| `power_seq` | `rtl/power_seq.sv` | Ordered power-up, PG timeout, PG-lost detection, reverse power-down, fault hold |
| `watchdog` | `rtl/watchdog.sv` | BMC heartbeat watchdog with prescaled ticks |
| `pwm8` | `rtl/pwm8.sv` | 8-bit fan PWM |
| `event_fifo` | `rtl/event_fifo.sv` | 16 × 8-bit synchronous FIFO with overflow flag |
| `tmc_top` | `rtl/tmc_top.sv` | Integration, safety logic, event encoding |

## 3. Interfaces

| Port | Dir | Width | Notes |
| --- | --- | --- | --- |
| `clk` | in | 1 | 25 MHz system clock |
| `arst_n` | in | 1 | Board reset, asynchronous, active low |
| `scl_i`, `sda_i` | in | 1 | SMBus lines as seen on the pins |
| `sda_oe` | out | 1 | 1 = pull SDA low (open-drain; drive an IOBUF with 0/Z) |
| `pg_i` | in | 4 | Power-good from each rail's regulator, asynchronous |
| `leak_i` | in | 1 | Leak sensor, asynchronous, active high |
| `temp_c` | in | 8 | Temperature in °C from an on-tray sensor block, **already in the `clk` domain** |
| `rail_en` | out | 4 | Regulator enables |
| `fan_pwm` | out | 1 | Fan PWM |
| `pump_en` | out | 1 | Coolant pump enable |
| `irq_n` | out | 1 | Active-low interrupt to the BMC |

## 4. Clocks, resets and CDC

- One clock domain (`clk`). Every external input except `temp_c` is asynchronous and enters through `sync_debounce`.
- `temp_c` is assumed to come from an on-FPGA sensor interface in the same domain. If it came from another domain, it would cross as a multi-bit value and need a handshake or Gray-coded crossing (see exercise E7).
- Reset: `arst_n` passes through `rst_sync`. All registers reset to safe values (R16). Debounced PG resets to 0, leak to 0, SCL/SDA to 1.
- Debounce latency is `DEB_CYCLES` + 2; the PG timeout must be much longer than it.

## 5. Fail-safe policy

| Condition | Rails | Fans | Pump | Recovery |
| --- | --- | --- | --- | --- |
| Reset / FPGA not configured | off | reset duty (board pull-ups should force full speed before configuration) | on | — |
| PG timeout or PG lost | ordered power-down | unchanged | on | BMC reads log, clears fault |
| Temperature ≥ warning | unchanged | full | on | automatic when temperature drops |
| Temperature ≥ critical | **gated off in hardware**, then ordered power-down | full | on | cause gone + BMC clear |
| Leak | **gated off in hardware**, then ordered power-down | full | **off** | cause gone + BMC clear |
| Watchdog expired | unchanged | full | on | BMC kicks again |
| SMBus stuck | unchanged | unchanged | on | target resets itself |

Design principle: **the hardware stays safe even if the firmware is wrong.** The critical-temperature limit is a synthesis parameter, not a register, so a firmware bug can't raise it.

## 6. Register map

See [`REGMAP.md`](REGMAP.md), generated from `regs/regmap.yaml`. The same YAML feeds the RTL localparams, the C header for firmware and the testbench.

## 7. Key design decisions (be ready to defend these)

1. **Instant gating plus the FSM.** A critical trip ANDs off `rail_en` combinationally (R7) *and* sends the sequencer to ordered power-down. Gating meets the 2-cycle requirement; the FSM keeps its state consistent. Trade-off: gating drops all rails at once rather than in order. Is that acceptable for your regulators?
2. **Pump off on leak.** Stopping the pump limits coolant loss but removes cooling, which is why rails are cut at the same moment. Some designs keep the pump running and isolate a valve instead.
3. **No automatic retry** after a sequencer fault (R6). Safer for hardware; costs availability. A retry limit with a minimum off-time is exercise E3.
4. **Pop-on-read log.** Simple for firmware, but a read the BMC loses (bus error) loses an event. Alternative: separate read and acknowledge.
5. **One event per cycle into the log.** Simultaneous events are prioritized and only the highest is logged; the status register still captures all of them. Exercise E5 removes this limit.

## 8. Verification plan and traceability

| Req | Method | Test (tb/test_tmc.py) or property (formal/) |
| --- | --- | --- |
| R1 | Simulation | `test_id_scratch_and_nack` |
| R2, R5 | Simulation with PSU model | `test_power_up_and_down` (checks order and reverse order) |
| R3, R6, R12, R13 | Simulation, fault injection | `test_pg_timeout_fault` |
| R4 | Simulation, fault injection | `test_pg_lost_fault` |
| R7, R8, R10 | Simulation | `test_temp_crit_trip` (checks ≤ 2 cycles) |
| R9 | Simulation | `test_leak_trip` |
| R10, R11 | Simulation | `test_watchdog` |
| R13 | Simulation | `test_event_log_overflow` |
| R14 | Simulation | `test_smbus_timeout_recovery` |
| R2–R6 | Formal (k-induction, Yosys SAT) | `formal/power_seq_formal.sv` + invariants inside `rtl/power_seq.sv`: ordering, rails always a contiguous prefix, CHECK exits within the timeout, fault ends all-off, no restart while faulted, trip starts power-down. Proven for all reachable states, not just a bounded depth. |
| R15, R16 | Review + simulation | reset values checked in `test_id_scratch_and_nack` |
