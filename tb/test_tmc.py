"""cocotb regression for the Tray Management Controller.

Each test name maps to requirements in docs/ARCHITECTURE.md section 8.
Register addresses come from regs/regmap.yaml, the same source as the RTL.
"""
import pathlib

import cocotb
import yaml
from cocotb.clock import Clock
from cocotb.triggers import ClockCycles, ReadOnly, RisingEdge, Timer

from smbus_master import SMBusMaster, SMBusNack

ROOT = pathlib.Path(__file__).resolve().parents[1]
SPEC = yaml.safe_load((ROOT / "regs/regmap.yaml").read_text())
A = {r["name"]: r["addr"] for r in SPEC["registers"]}
ADDR7 = SPEC["smbus_address"]

# FAULT_STATUS bits
PG_TIMEOUT, PG_LOST, TEMP_WARN, TEMP_CRIT, LEAK, WDT, SMBUS_TO, LOG_OVF = (1 << i for i in range(8))
S_OFF, S_ON, S_HOLD = 0, 3, 5


class RegulatorModel:
    """Four regulators: PG follows EN after a ramp; rails can be made dead or dropped."""

    def __init__(self, dut, ramp_cycles=20):
        self.dut = dut
        self.ramp = ramp_cycles
        self.dead = set()          # rails that never report power-good
        self.dropped = set()       # rails forced to lose power-good while enabled
        self.on_order, self.off_order = [], []
        self.pg = 0

    async def run(self):
        cnt = [0] * 4
        prev_en = 0
        while True:
            await RisingEdge(self.dut.clk)
            en = int(self.dut.rail_en.value)
            for i in range(4):
                bit = 1 << i
                if en & bit and not prev_en & bit:
                    self.on_order.append(i)
                if prev_en & bit and not en & bit:
                    self.off_order.append(i)
                if en & bit and i not in self.dead and i not in self.dropped:
                    cnt[i] += 1
                    if cnt[i] >= self.ramp:
                        self.pg |= bit
                else:
                    cnt[i] = 0
                    self.pg &= ~bit
            prev_en = en
            self.dut.pg_i.value = self.pg


async def setup(dut):
    cocotb.start_soon(Clock(dut.clk, 40, unit="ns").start())      # 25 MHz
    dut.arst_n.value = 0
    dut.pg_i.value = 0
    dut.leak_i.value = 0
    dut.temp_c.value = 40
    smb = SMBusMaster(dut, ADDR7)
    psu = RegulatorModel(dut)
    await ClockCycles(dut.clk, 5)
    dut.arst_n.value = 1
    await ClockCycles(dut.clk, 5)
    cocotb.start_soon(psu.run())
    return smb, psu


async def wait_state(smb, state, timeout_reads=40):
    for _ in range(timeout_reads):
        if (await smb.read_reg(A["PWR_STATE"])) & 0x7 == state:
            return
    raise AssertionError(f"sequencer never reached state {state}")


async def power_on(smb):
    await smb.write_reg(A["CTRL"], 0x01)
    await wait_state(smb, S_ON)


@cocotb.test()
async def test_id_scratch_and_nack(dut):
    """R1, R16: identity, scratch, block read, wrong-address NACK, reset values."""
    smb, _ = await setup(dut)
    assert int(dut.rail_en.value) == 0 and int(dut.pump_en.value) == 1 and int(dut.irq_n.value) == 1

    assert await smb.read_reg(A["ID"]) == 0xB3
    assert await smb.read_regs(A["ID"], 3) == [0xB3, 0x01, 0x00]      # auto-increment
    await smb.write_reg(A["SCRATCH"], 0x5A)
    assert await smb.read_reg(A["SCRATCH"]) == 0x5A
    assert await smb.read_reg(A["FAN_DUTY"]) == 0x80
    assert await smb.read_reg(A["FAULT_RAIL"]) == 0x0F

    other = SMBusMaster(dut, 0x41)
    try:
        await other.read_reg(A["ID"])
        raise AssertionError("wrong address was ACKed")
    except SMBusNack:
        pass
    assert await smb.read_reg(A["ID"]) == 0xB3                          # bus still healthy


@cocotb.test()
async def test_power_up_and_down(dut):
    """R2, R5: rails come up 0..3 in order and go down 3..0 with no fault."""
    smb, psu = await setup(dut)
    await power_on(smb)
    assert psu.on_order == [0, 1, 2, 3]
    assert await smb.read_reg(A["RAIL_EN"]) == 0x0F
    assert await smb.read_reg(A["PG"]) == 0x0F

    await smb.write_reg(A["CTRL"], 0x00)
    await wait_state(smb, S_OFF)
    assert psu.off_order == [3, 2, 1, 0]
    assert await smb.read_reg(A["FAULT_STATUS"]) == 0


@cocotb.test()
async def test_pg_timeout_fault(dut):
    """R3, R6, R12, R13: dead rail 2 -> fault latched, reverse power-down, IRQ, log, clear."""
    smb, psu = await setup(dut)
    psu.dead.add(2)
    await smb.write_reg(A["IRQ_EN"], PG_TIMEOUT)
    await smb.write_reg(A["CTRL"], 0x01)
    await wait_state(smb, S_HOLD)

    assert psu.on_order == [0, 1, 2]
    assert psu.off_order == [2, 1, 0]
    assert await smb.read_reg(A["FAULT_STATUS"]) & PG_TIMEOUT
    assert await smb.read_reg(A["FAULT_RAIL"]) == 2
    assert await smb.read_reg(A["RAIL_EN"]) == 0
    assert int(dut.irq_n.value) == 0

    assert await smb.read_reg(A["LOG_COUNT"]) == 1
    assert await smb.read_reg(A["LOG_DATA"]) == 0x12                   # code 1, rail 2
    assert await smb.read_reg(A["LOG_COUNT"]) == 0                     # read popped it

    await Timer(50, unit="us")                                          # R6: no auto-retry
    assert (await smb.read_reg(A["PWR_STATE"])) & 0x7 == S_HOLD

    await smb.write_reg(A["CTRL"], 0x00)
    await smb.write_reg(A["FAULT_STATUS"], PG_TIMEOUT)                 # W1C
    assert int(dut.irq_n.value) == 1
    await smb.write_reg(A["CMD"], 0x01)                                # FAULT_CLEAR
    await wait_state(smb, S_OFF)
    assert await smb.read_reg(A["FAULT_RAIL"]) == 0x0F


@cocotb.test()
async def test_pg_lost_fault(dut):
    """R4: rail 1 loses power-good while ON."""
    smb, psu = await setup(dut)
    await power_on(smb)
    psu.dropped.add(1)
    await wait_state(smb, S_HOLD)
    assert await smb.read_reg(A["FAULT_STATUS"]) & PG_LOST
    assert await smb.read_reg(A["FAULT_RAIL"]) == 1
    assert int(dut.rail_en.value) == 0
    assert psu.off_order == [3, 2, 1, 0]
    assert await smb.read_reg(A["LOG_DATA"]) == 0x21


@cocotb.test()
async def test_temp_crit_trip(dut):
    """R7, R8, R10: critical temperature removes rail enables within 2 cycles, latches,
    forces fans to full, and blocks power-up until cooled and cleared."""
    smb, _ = await setup(dut)
    await power_on(smb)
    assert await smb.read_reg(A["FAN_EFF"]) == 0x80

    await RisingEdge(dut.clk)
    dut.temp_c.value = 110
    for cycles in range(3):
        await ReadOnly()
        if int(dut.rail_en.value) == 0:
            break
        await RisingEdge(dut.clk)
    assert int(dut.rail_en.value) == 0, "rails still enabled 2 cycles after a critical trip"

    await Timer(5, unit="us")
    st = await smb.read_reg(A["PWR_STATE"])
    assert st & 0x08, "trip not latched"
    assert await smb.read_reg(A["FAN_EFF"]) == 0xFF
    fs = await smb.read_reg(A["FAULT_STATUS"])
    assert fs & TEMP_CRIT and fs & TEMP_WARN
    assert await smb.read_reg(A["LOG_DATA"]) == 0x4F                   # crit wins priority

    await smb.write_reg(A["CMD"], 0x01)                                # still hot: clear refused
    assert (await smb.read_reg(A["PWR_STATE"])) & 0x08

    dut.temp_c.value = 40
    await smb.write_reg(A["CMD"], 0x01)
    await wait_state(smb, S_ON)                                         # pwr_req still set
    assert not (await smb.read_reg(A["PWR_STATE"])) & 0x08
    assert await smb.read_reg(A["FAN_EFF"]) == 0x80


@cocotb.test()
async def test_leak_trip(dut):
    """R7, R9: leak cuts rails and the pump until cleared."""
    smb, _ = await setup(dut)
    await power_on(smb)
    dut.leak_i.value = 1
    await ClockCycles(dut.clk, 12)                                      # debounce + sync
    assert int(dut.rail_en.value) == 0
    assert int(dut.pump_en.value) == 0
    assert await smb.read_reg(A["FAULT_STATUS"]) & LEAK
    assert await smb.read_reg(A["LOG_DATA"]) == 0x5F

    dut.leak_i.value = 0
    await ClockCycles(dut.clk, 12)
    assert int(dut.pump_en.value) == 0                                  # latched
    await smb.write_reg(A["CMD"], 0x01)
    assert int(dut.pump_en.value) == 1


@cocotb.test()
async def test_watchdog(dut):
    """R10, R11: kicks keep it quiet; a missed kick forces full cooling."""
    smb, _ = await setup(dut)
    await smb.write_reg(A["WDT_TIMEOUT"], 200)                          # 200 ticks x 2 us = 400 us
    await smb.write_reg(A["CTRL"], 0x02)                                # WDT_EN
    for _ in range(4):
        await smb.write_reg(A["WDT_KICK"], 0xA5)
    await smb.write_reg(A["WDT_KICK"], 0x12)                            # wrong key is ignored
    assert not (await smb.read_reg(A["FAULT_STATUS"])) & WDT
    assert await smb.read_reg(A["FAN_EFF"]) == 0x80

    await Timer(600, unit="us")
    assert await smb.read_reg(A["FAULT_STATUS"]) & WDT
    assert await smb.read_reg(A["FAN_EFF"]) == 0xFF
    assert await smb.read_reg(A["LOG_DATA"]) == 0x6F

    await smb.write_reg(A["WDT_KICK"], 0xA5)
    assert await smb.read_reg(A["FAN_EFF"]) == 0x80


@cocotb.test()
async def test_event_log_overflow(dut):
    """R13: 18 warning crossings -> 16 logged, overflow flagged, never silent."""
    smb, _ = await setup(dut)
    for _ in range(18):
        dut.temp_c.value = 90                                           # >= 85 warning
        await ClockCycles(dut.clk, 3)
        dut.temp_c.value = 40
        await ClockCycles(dut.clk, 3)
    assert await smb.read_reg(A["LOG_COUNT"]) == 16
    assert await smb.read_reg(A["FAULT_STATUS"]) & LOG_OVF
    entries = [await smb.read_reg(A["LOG_DATA"]) for _ in range(16)]   # single reads: LOG_DATA
    assert entries == [0x3F] * 16                                       # auto-increments otherwise
    assert await smb.read_reg(A["LOG_COUNT"]) == 0
    assert await smb.read_reg(A["LOG_DATA"]) == 0x00


@cocotb.test()
async def test_smbus_timeout_recovery(dut):
    """R14: SCL held low mid-transaction -> target resets itself and flags it."""
    smb, _ = await setup(dut)
    await smb.start()
    assert await smb.write_byte(ADDR7 << 1)
    await Timer(300, unit="us")                                         # > 200 us sim timeout
    dut.sda_m.value = 1
    dut.scl_m.value = 1                                                 # release, no STOP
    await Timer(5, unit="us")
    assert await smb.read_reg(A["ID"]) == 0xB3
    assert await smb.read_reg(A["FAULT_STATUS"]) & SMBUS_TO
