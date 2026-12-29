"""Block bench for pemu_host_spi (SPI target used by the host).

A Python SPI controller (tb/common/spi_host.py) sends real SPI frames through the
input synchronizer. A Python model of the register array, program memory and FIFOs
predicts every read value, every FIFO word and every error count.
"""
import random

import cocotb
from cocotb.triggers import FallingEdge, RisingEdge, ReadOnly, ClockCycles

from pemu_tb import setup, TextWave, Coverage, Checker, to_int
from spi_host import SpiHost

BINS = ["write_reg", "read_reg", "write_imem", "read_imem", "push", "pop",
        "burst_write_4plus", "burst_read_4plus", "push_full_err", "pop_empty_err",
        "abort_mid_byte", "abort_mid_word", "max_speed", "slow_speed", "all_engines",
        "addr_wrap_ff"]


class Bench:
    def __init__(self, dut, half=4):
        self.dut = dut
        dut.sck.value = 0
        dut.csn.value = 1
        dut.mosi.value = 0
        dut.tb_tx_pop.value = 0
        dut.tb_rx_push.value = 0
        dut.tb_rx_data.value = 0
        self.spi = SpiHost(dut, lambda v: setattr(dut.sck, "value", v), lambda v: setattr(dut.csn, "value", v),
                           lambda v: setattr(dut.mosi, "value", v), lambda: to_int(dut.miso), half)
        self.regs = {k: (k * 0x0101) & 0xFFFF for k in range(256)}
        self.imem = {}
        self.tx = [[] for _ in range(4)]
        self.rx = [[] for _ in range(4)]
        self.errors = 0
        self.chk = Checker(dut)
        self.cov = Coverage(BINS)
        h = dut.u_host
        self.wave = TextWave(dut, [
            ("csn", dut.csn, "b"), ("sck", dut.sck, "b"), ("mosi", dut.mosi, "b"), ("miso", dut.miso, "b"),
            ("bitcnt", h.bitcnt, "h"), ("st", h.st, "h"), ("ph", h.ph, "b"), ("cmd", h.cmd, "h"),
            ("addr", h.addr, "h"), ("hold", h.hold, "h"), ("out_sh", h.out_sh, "h"), ("ld", h.ld, "b"),
            ("reg_we", h.reg_we, "b"), ("imem_we", h.imem_we, "b"), ("tx_push", h.tx_push, "h"),
            ("rx_pop", h.rx_pop, "h"), ("err", h.err_set, "b")], limit=800)

    async def start(self):
        self.wave.start()
        await setup(self.dut)

    # ---- model + checks ----
    async def write_regs(self, addr, vals):
        await self.spi.write_regs(addr, vals)
        for k, v in enumerate(vals):
            self.regs[(addr + k) & 0xFF] = v
        self.cov.hit("write_reg")
        self.cov.hit("burst_write_4plus", len(vals) >= 4)
        self.cov.hit("addr_wrap_ff", addr + len(vals) > 256)

    async def read_regs(self, addr, n):
        got = await self.spi.read_regs(addr, n)
        exp = [self.regs[(addr + k) & 0xFF] for k in range(n)]
        self.chk.check("read_regs @%02x" % addr, got, exp)
        self.cov.hit("read_reg")
        self.cov.hit("burst_read_4plus", n >= 4)
        self.cov.hit("addr_wrap_ff", addr + n > 256)

    async def write_imem(self, addr, vals):
        await self.spi.write_imem(addr, vals)
        for k, v in enumerate(vals):
            self.imem[(addr + k) & 0x3FF] = v
        self.cov.hit("write_imem")

    async def read_imem(self, addr, n):
        got = await self.spi.read_imem(addr, n)
        exp = [self.imem.get((addr + k) & 0x3FF) for k in range(n)]
        for k, (g, e) in enumerate(zip(got, exp)):
            if e is not None:
                self.chk.check("read_imem @%03x" % ((addr + k) & 0x3FF), g, e)
        self.cov.hit("read_imem")

    async def push(self, eng, vals):
        await self.spi.push(eng, vals)
        for v in vals:
            if len(self.tx[eng]) < 4:
                self.tx[eng].append(v)
            else:
                self.errors += 1
                self.cov.hit("push_full_err")
        self.cov.hit("push")

    async def pop(self, eng, n):
        got = await self.spi.pop(eng, n)
        exp = []
        for _ in range(n):
            if self.rx[eng]:
                exp.append(self.rx[eng].pop(0))
            else:
                exp.append(0)
                self.errors += 1
                self.cov.hit("pop_empty_err")
        self.chk.check("pop eng %d" % eng, got, exp)
        self.cov.hit("pop")

    async def tb_fill_rx(self, eng, vals):
        for v in vals:
            await FallingEdge(self.dut.clk)
            if len(self.rx[eng]) < 4:
                self.dut.tb_rx_push.value = 1 << eng
                self.dut.tb_rx_data.value = v
                self.rx[eng].append(v)
            await FallingEdge(self.dut.clk)
            self.dut.tb_rx_push.value = 0

    async def tb_drain_tx(self, eng):
        """Pop the TX FIFO from the engine side and compare with the model."""
        while True:
            await FallingEdge(self.dut.clk)
            await ReadOnly()
            empty = (to_int(self.dut.tb_tx_empty) >> eng) & 1
            # only this engine's 16 bits: the other FIFOs may be empty, and their (unreset) words unknown
            bits = str(self.dut.tb_tx_data.value)[::-1][16 * eng:16 * eng + 16][::-1]
            data = int(bits, 2) if set(bits) <= {"0", "1"} else -1
            self.chk.check("tx fifo %d empty" % eng, empty, int(not self.tx[eng]))
            if empty or not self.tx[eng]:
                break
            self.chk.check("tx fifo %d word" % eng, data, self.tx[eng].pop(0))
            await FallingEdge(self.dut.clk)
            self.dut.tb_tx_pop.value = 1 << eng
            await FallingEdge(self.dut.clk)
            self.dut.tb_tx_pop.value = 0

    async def check_errors(self):
        await ClockCycles(self.dut.clk, 4)
        self.chk.check("error count", to_int(self.dut.err_count), self.errors & 0xFF)

    def finish(self):
        self.wave.write()
        self.cov.write()
        self.chk.finish()


@cocotb.test()
async def test_regs(dut):
    """Single and burst register writes and reads, including address wrap past 0xff."""
    b = Bench(dut)
    await b.start()
    b.cov.hit("max_speed")
    await b.read_regs(0x00, 1)
    await b.write_regs(0x12, [0xBEEF])
    await b.read_regs(0x12, 1)
    await b.write_regs(0x40, [0x1111, 0x2222, 0x3333, 0x4444, 0x5555])
    await b.read_regs(0x3F, 7)
    await b.write_regs(0xFE, [0xAAAA, 0xBBBB, 0xCCCC])
    await b.read_regs(0xFD, 5)
    await b.check_errors()
    b.finish()


@cocotb.test()
async def test_imem(dut):
    """Program memory burst write and read-back over all 4 engine regions, one burst over all pages, wrapping at 1024."""
    b = Bench(dut)
    await b.start()
    words = [random.getrandbits(16) for _ in range(1024)]
    await b.write_imem(0, words)
    await b.read_imem(0, 1024)
    for a in (62, 254, 1022):                            # over a page, an engine and the end
        await b.write_imem(a, [0x1234 ^ a, 0x5678, 0x9ABC])
        await b.read_imem((a - 4) & 0x3FF, 10)
    b.finish()


@cocotb.test()
async def test_fifos(dut):
    """Push to every engine's TX FIFO (with overflow), pop every RX FIFO (with underflow)."""
    b = Bench(dut)
    await b.start()
    for eng in range(4):
        await b.push(eng, [0x1000 * (eng + 1) + k for k in range(6)])    # 2 too many
        await b.tb_drain_tx(eng)
        await b.tb_fill_rx(eng, [0xA000 + 16 * eng + k for k in range(3)])
        await b.pop(eng, 4)                                              # 1 too many
    b.cov.hit("all_engines")
    await b.check_errors()
    b.finish()


@cocotb.test()
async def test_pop_no_overread(dut):
    """Words popped one per frame must arrive in order with none lost (catches read-ahead pops)."""
    b = Bench(dut)
    await b.start()
    await b.tb_fill_rx(2, [0x1111, 0x2222, 0x3333, 0x4444])
    for _ in range(4):
        await b.pop(2, 1)
    await b.pop(2, 1)                       # one real underflow
    await b.tb_fill_rx(2, [0x5555])
    await b.spi.xfer([0x42], abort_after_bits=8)   # command only: word loaded but never clocked
    await b.pop(2, 1)                       # must still be 0x5555
    await b.check_errors()
    b.finish()


@cocotb.test()
async def test_abort(dut):
    """CS rises in the middle of a byte or a word: nothing is written, the next frame works."""
    b = Bench(dut)
    await b.start()
    await b.write_regs(0x20, [0x0F0F])
    await b.spi.xfer([0x10, 0x20, 0x12, 0x34], abort_after_bits=20)      # stops inside the data hi byte
    b.cov.hit("abort_mid_byte")
    await b.read_regs(0x20, 1)                                           # still 0x0f0f
    await b.spi.xfer([0x10, 0x20, 0x12, 0x34, 0x56], abort_after_bits=36)  # word 1 done, word 2 cut
    b.regs[0x20] = 0x1234
    b.cov.hit("abort_mid_word")
    await b.read_regs(0x20, 2)
    await b.spi.xfer([0x30], abort_after_bits=5)                         # aborted command byte
    await b.write_regs(0x21, [0x7777])
    await b.read_regs(0x21, 1)
    b.finish()


@cocotb.test()
async def test_random(dut):
    """Random command mix at random SCK speeds."""
    b = Bench(dut)
    await b.start()
    for _ in range(60):
        b.spi.half = random.choice([4, 4, 5, 7, 12])
        b.cov.hit("max_speed", b.spi.half == 4)
        b.cov.hit("slow_speed", b.spi.half >= 7)
        kind = random.choice(["wr", "rr", "wm", "rm", "push", "pop"])
        if kind == "wr":
            await b.write_regs(random.getrandbits(8), [random.getrandbits(16) for _ in range(random.randint(1, 5))])
        elif kind == "rr":
            await b.read_regs(random.getrandbits(8), random.randint(1, 5))
        elif kind == "wm":
            await b.write_imem(random.getrandbits(10), [random.getrandbits(16) for _ in range(random.randint(1, 5))])
        elif kind == "rm":
            await b.read_imem(random.getrandbits(10), random.randint(1, 5))
        elif kind == "push":
            eng = random.getrandbits(2)
            await b.push(eng, [random.getrandbits(16) for _ in range(random.randint(1, 3))])
            if random.random() < 0.5:
                await b.tb_drain_tx(eng)
        else:
            eng = random.getrandbits(2)
            await b.tb_fill_rx(eng, [random.getrandbits(16) for _ in range(random.randint(0, 3))])
            await b.pop(eng, random.randint(1, 3))
    await b.check_errors()
    b.finish()
