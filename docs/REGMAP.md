# TMC register map

Generated from `regs/regmap.yaml` by `scripts/gen_regs.py`. Do not edit by hand.

SMBus target address: `0x40` (7-bit). Register addresses are 8-bit; multi-byte reads and writes auto-increment.

| Addr | Name | Access | Reset | Description |
| --- | --- | --- | --- | --- |
| 0x00 | ID | RO | 0xB3 | Fixed device ID; read it first to check the bus |
| 0x01 | VERSION | RO | 0x01 | RTL version |
| 0x02 | SCRATCH | RW | 0x00 | Scratch register for bus sanity checks |
| 0x10 | CTRL | RW | 0x00 | Control |
| 0x11 | CMD | WO | 0x00 | Commands (self-clearing) |
| 0x12 | PWR_STATE | RO | 0x00 | Power state |
| 0x13 | RAIL_EN | RO | 0x00 | Rail enables as driven on the pins [3:0] |
| 0x14 | PG | RO | 0x00 | Debounced power-good inputs [3:0] |
| 0x18 | FAULT_STATUS | W1C | 0x00 | Latched fault causes; drives IRQ when enabled |
| 0x19 | IRQ_EN | RW | 0x00 | Interrupt enable per FAULT_STATUS bit |
| 0x1A | FAULT_RAIL | RO | 0x0F | Rail index of the last sequencer fault (0xF = none) |
| 0x20 | FAN_DUTY | RW | 0x80 | Requested fan duty, 0-255 |
| 0x21 | FAN_EFF | RO | 0x80 | Effective duty after safety override (0xFF when forced) |
| 0x22 | TEMP | RO | 0x00 | Current temperature, degrees C |
| 0x23 | TEMP_WARN | RW | 0x55 | Warning threshold, degrees C (default 85) |
| 0x30 | WDT_KICK | WO | 0x00 | Write 0xA5 to kick the watchdog; other values are ignored |
| 0x31 | WDT_TIMEOUT | RW | 0x64 | Watchdog timeout in ticks (1 tick = 1 ms in hardware) |
| 0x40 | LOG_COUNT | RO | 0x00 | Entries waiting in the event log |
| 0x41 | LOG_DATA | ROP | 0x00 | Oldest event; reading pops it (0x00 when empty) |

## CTRL (0x10)

| Bits | Field | Description |
| --- | --- | --- |
| 0 | PWR_REQ | 1 = request tray power-up, 0 = ordered power-down |
| 1 | WDT_EN | 1 = enable the BMC watchdog |

## CMD (0x11)

| Bits | Field | Description |
| --- | --- | --- |
| 0 | FAULT_CLEAR | Write 1 to clear the sequencer fault and hardware trip, if the cause is gone |

## PWR_STATE (0x12)

| Bits | Field | Description |
| --- | --- | --- |
| 2:0 | SEQ_STATE | 0 OFF, 1 RAMP, 2 CHECK, 3 ON, 4 PDOWN, 5 HOLD |
| 3 | TRIP | Hardware trip latched (critical temperature or leak) |

## FAULT_STATUS (0x18)

| Bits | Field | Description |
| --- | --- | --- |
| 0 | PG_TIMEOUT | A rail did not report power-good in time |
| 1 | PG_LOST | A rail lost power-good while ON |
| 2 | TEMP_WARN | Temperature crossed the warning threshold |
| 3 | TEMP_CRIT | Temperature crossed the critical limit (hardware trip) |
| 4 | LEAK | Coolant leak detected (hardware trip) |
| 5 | WDT | BMC watchdog expired |
| 6 | SMBUS_TO | SMBus clock-low timeout; target reset itself |
| 7 | LOG_OVF | Event log overflowed; entries were dropped |

## LOG_DATA (0x41)

| Bits | Field | Description |
| --- | --- | --- |
| 7:4 | CODE | 1 PG_TIMEOUT, 2 PG_LOST, 3 TEMP_WARN, 4 TEMP_CRIT, 5 LEAK, 6 WDT, 7 SMBUS_TO |
| 3:0 | RAIL | Rail index, or 0xF when not rail-specific |
