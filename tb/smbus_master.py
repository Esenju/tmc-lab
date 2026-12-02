"""Bit-banged SMBus master model for cocotb (open-drain SDA via tb_top.sda_m)."""
from cocotb.triggers import Timer


class SMBusNack(Exception):
    pass


class SMBusMaster:
    def __init__(self, dut, addr7, quarter_ns=500):
        self.dut = dut
        self.addr = addr7
        self.q = quarter_ns          # quarter of an SCL period (2 us bit at 500 ns)
        dut.scl_m.value = 1
        dut.sda_m.value = 1

    async def _wait(self, n=1):
        await Timer(self.q * n, unit="ns")

    def _line(self):
        return int(self.dut.sda_line.value)

    # ---- bus primitives ----
    async def start(self):
        self.dut.sda_m.value = 1
        await self._wait()
        self.dut.scl_m.value = 1
        await self._wait()
        self.dut.sda_m.value = 0          # SDA falls while SCL high
        await self._wait()
        self.dut.scl_m.value = 0
        await self._wait()

    async def stop(self):
        self.dut.sda_m.value = 0
        await self._wait()
        self.dut.scl_m.value = 1
        await self._wait()
        self.dut.sda_m.value = 1          # SDA rises while SCL high
        await self._wait()

    async def write_bit(self, b):
        self.dut.sda_m.value = b
        await self._wait()
        self.dut.scl_m.value = 1
        await self._wait(2)
        self.dut.scl_m.value = 0
        await self._wait()

    async def read_bit(self):
        self.dut.sda_m.value = 1          # release
        await self._wait()
        self.dut.scl_m.value = 1
        await self._wait()
        b = self._line()
        await self._wait()
        self.dut.scl_m.value = 0
        await self._wait()
        return b

    async def write_byte(self, v):
        for i in range(7, -1, -1):
            await self.write_bit((v >> i) & 1)
        return (await self.read_bit()) == 0     # True = ACK

    async def read_byte(self, ack):
        v = 0
        for _ in range(8):
            v = (v << 1) | await self.read_bit()
        await self.write_bit(0 if ack else 1)
        return v

    # ---- register transactions ----
    async def write_regs(self, reg, data):
        await self.start()
        if not await self.write_byte(self.addr << 1):
            await self.stop()
            raise SMBusNack("address")
        assert await self.write_byte(reg), "cmd NACK"
        for d in data:
            assert await self.write_byte(d), "data NACK"
        await self.stop()

    async def write_reg(self, reg, value):
        await self.write_regs(reg, [value])

    async def read_regs(self, reg, n):
        await self.start()
        if not await self.write_byte(self.addr << 1):
            await self.stop()
            raise SMBusNack("address")
        assert await self.write_byte(reg), "cmd NACK"
        await self.start()                       # repeated start
        assert await self.write_byte((self.addr << 1) | 1), "read address NACK"
        out = [await self.read_byte(ack=(i < n - 1)) for i in range(n)]
        await self.stop()
        return out

    async def read_reg(self, reg):
        return (await self.read_regs(reg, 1))[0]
