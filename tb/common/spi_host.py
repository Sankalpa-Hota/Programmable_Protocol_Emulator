"""SPI controller model (mode 0, MSB first) that drives the PEMU host port.

Used by the host-interface bench and by every chip-level and system test.
half_period is in system clocks; PEMU needs half_period >= 4 (SCK <= clk / 8).
"""
from cocotb.triggers import FallingEdge, ClockCycles


class SpiHost:
    def __init__(self, dut, set_sck, set_csn, set_mosi, get_miso, half_period=4):
        self.dut = dut
        self.set_sck = set_sck
        self.set_csn = set_csn
        self.set_mosi = set_mosi
        self.get_miso = get_miso
        self.half = half_period
        self.set_csn(1)
        self.set_sck(0)
        self.set_mosi(0)

    async def xfer(self, data, abort_after_bits=None):
        """Send bytes, return the bytes read on MISO. abort_after_bits ends the frame early."""
        clk = self.dut.clk
        await FallingEdge(clk)
        self.set_csn(0)
        await ClockCycles(clk, self.half, rising=False)
        out = []
        bits = 0
        for byte in data:
            rx = 0
            for k in range(7, -1, -1):
                self.set_mosi((byte >> k) & 1)
                await ClockCycles(clk, self.half, rising=False)
                rx = (rx << 1) | self.get_miso()      # controller samples MISO at the rising edge
                self.set_sck(1)
                await ClockCycles(clk, self.half, rising=False)
                self.set_sck(0)
                bits += 1
                if abort_after_bits is not None and bits >= abort_after_bits:
                    break
            out.append(rx)
            if abort_after_bits is not None and bits >= abort_after_bits:
                break
        await ClockCycles(clk, self.half, rising=False)
        self.set_csn(1)
        await ClockCycles(clk, 2 * self.half, rising=False)
        return out

    # ---- PEMU commands ----
    async def write_regs(self, addr, values):
        data = [0x10, addr]
        for v in values:
            data += [(v >> 8) & 0xFF, v & 0xFF]
        await self.xfer(data)

    async def read_regs(self, addr, n):
        r = await self.xfer([0x20, addr] + [0] * (2 * n))
        return [(r[2 + 2 * k] << 8) | r[3 + 2 * k] for k in range(n)]

    # program memory: addr = engine << 8 | word; the 64-word page travels in the command byte
    async def write_imem(self, addr, words):
        data = [0x50 | (addr >> 6) & 3, (addr >> 2) & 0xC0 | addr & 63]
        for v in words:
            data += [(v >> 8) & 0xFF, v & 0xFF]
        await self.xfer(data)

    async def read_imem(self, addr, n):
        r = await self.xfer([0x60 | (addr >> 6) & 3, (addr >> 2) & 0xC0 | addr & 63] + [0] * (2 * n))
        return [(r[2 + 2 * k] << 8) | r[3 + 2 * k] for k in range(n)]

    async def push(self, eng, words):
        data = [0x30 | eng]
        for v in words:
            data += [(v >> 8) & 0xFF, v & 0xFF]
        await self.xfer(data)

    async def pop(self, eng, n):
        r = await self.xfer([0x40 | eng] + [0] * (2 * n))
        return [(r[1 + 2 * k] << 8) | r[2 + 2 * k] for k in range(n)]
