# Exercises: grow the TMC like a real management FPGA

Work through these in order. For each one, practice the full architectural loop:

1. **Requirement:** write a new numbered requirement (R17, R18…) in `ARCHITECTURE.md`.
2. **Interface:** decide ports and registers. Edit `regs/regmap.yaml`, run `make regs`.
3. **Fail-safe:** add a row to the fail-safe policy table. What happens if firmware gets it wrong?
4. **RTL:** implement it.
5. **Verification:** add a test (and a formal property where it fits), and a row to the traceability table.
6. **Defend it:** write one "design decision" paragraph with the trade-off, as in section 7.

---

## Level 1: warm-ups (an hour or two each)

**E1. Per-rail delay.** Real regulators need a gap after power-good before the next rail. Add a `RAIL_DELAY` parameter (cycles) between CHECK passing and the next RAMP. Update the formal ordering property.

**E2. Version and build ID.** Add `BUILD_ID[3:0]` registers holding a 32-bit git hash passed in as a parameter from the Makefile (`git rev-parse --short=8 HEAD`). Why is this valuable in a fleet of thousands of racks?

**E3. Retry policy.** Allow up to `RETRY_MAX` automatic retries after a PG timeout, with a minimum off-time, then latch the fault for the BMC. Add a `RETRY_COUNT` register. Compare availability vs. hardware risk in a design-decision paragraph.

**E4. Non-incrementing FIFO port.** Today a block read starting at `LOG_DATA` auto-increments past it, so firmware must use single reads. Make `LOG_DATA` a FIFO port that doesn't advance the pointer, then drain the log with one 16-byte block read in a test.

## Level 2: protocol depth (half a day each)

**E5. Event queue without loss.** Two events in the same cycle currently log only one. Add a small pending-event register so every event reaches the log, in priority order, one per cycle. Prove with a test that fires PG_LOST and TEMP_WARN in the same cycle.

**E6. SMBus PEC.** Add Packet Error Checking: CRC-8 (polynomial 0x07, init 0) over every byte, address bytes included. On writes, accept a ninth byte and reject the write if the PEC mismatches (set a new `PEC_ERR` status bit). On reads, append the PEC byte when the master ACKs the last data byte. Extend the Python master to compute PEC.

**E7. Temperature from another clock domain.** Move `temp_c` into a separate sensor clock domain. Cross it safely (handshake or a 2-entry async FIFO, never bit-by-bit sync), and write down your CDC justification. Run the testbench with the two clocks at unrelated frequencies.

**E8. Clock stretching.** Let the target hold SCL low while a read value is fetched (e.g. a slow telemetry register). Update the master model to wait for SCL to actually go high.

## Level 3: architecture (a weekend each)

**E9. PMBus telemetry master.** Add an I2C/SMBus *master* that polls four simulated voltage regulators (`READ_VOUT`, `READ_IOUT`, `STATUS_WORD`) round-robin, converts LINEAR11 to fixed point, and stores the results in registers with min/max capture. Write a Python VR model with programmable responses, NACKs and stuck-bus faults. Add stuck-bus recovery (9 clocks + STOP) and per-device retry counters.

**E10. LTPI-lite.** Build a simplified version of DC-SCM's LTPI: two FPGAs exchange 16 GPIOs and one tunneled UART over a single serial link with a frame header, CRC and link-up/link-down detection. Decide what each tunneled GPIO does when the link drops; that decision is the most important part.

**E11. Golden image and field update.** Model a dual-image update: a staging register file receives an image over SMBus (PLDM-style chunks), a CRC check validates it, and an "activate" command switches images with automatic fallback if the new image doesn't check in within N seconds. Simulate a corrupted image and a hang after activation.

**E12. Full formal coverage.** Write properties for `smbus_target` (never drives SDA while SCL is high except for ACK/data bits; always returns to IDLE after STOP or timeout) and for the safety logic in `tmc_top` (trip always removes `rail_en` within 2 cycles, from any state). Get them to prove by induction.

## Interview drills using this project

- Draw the block diagram from memory in 3 minutes, then explain the fail-safe policy table.
- Explain why `TEMP_CRIT` is a parameter and `TEMP_WARN` is a register.
- Walk through what happens, cycle by cycle, when a rail loses power-good while ON.
- Explain why the SMBus target changes SDA only on the filtered SCL falling edge.
- Explain base case vs. induction step, and why the proof needed the invariants inside `power_seq`.
