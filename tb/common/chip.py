"""Driver for the whole PEMU chip through its real pins only.

Pin map (docs/01_architecture_and_isa.md):
    ui[0] SCK, ui[1] CS_N, ui[2] MOSI, uo[0] MISO      host SPI
    engine pins 0-7  = uio (bidirectional, with output enable)
    engine pins 8-15 = ui[0..7] as inputs, uo[0..7] as outputs (pin 8 output = MISO, not available)
"""
from cocotb.triggers import ClockCycles

from spi_host import SpiHost
from pemu_tb import to_int

REG_CTRL, REG_CMD, REG_IRQ, REG_STATUS, REG_ID, REG_PINS = 0, 1, 2, 3, 4, 5


def eng_base(e):
    return 0x10 * (e + 1)


class Chip:
    def __init__(self, dut, half=4):
        self.dut = dut
        self.ui = 0
        dut.ui_in.value = 0
        dut.uio_in.value = 0
        dut.ena.value = 1
        self.enabled = 0
        self.spi = SpiHost(dut, lambda v: self._ui_bit(0, v), lambda v: self._ui_bit(1, v),
                           lambda v: self._ui_bit(2, v), lambda: to_int(dut.uo_out) & 1, half)

    def _ui_bit(self, k, v):
        self.ui = (self.ui & ~(1 << k)) | ((v & 1) << k)
        self.dut.ui_in.value = self.ui

    def set_ui_pins(self, mask, value):
        """Drive ui[7:3] (engine pins 11-15); the low 3 bits belong to the host SPI."""
        mask &= 0xF8
        self.ui = (self.ui & ~mask) | (value & mask)
        self.dut.ui_in.value = self.ui

    # ---- registers ----
    async def wr(self, addr, *vals):
        await self.spi.write_regs(addr, list(vals))

    async def rd(self, addr, n=1):
        r = await self.spi.read_regs(addr, n)
        return r if n > 1 else r[0]

    # ---- programs ----
    async def load(self, eng, prog, cfg=None, own=0, clkdiv=0, start=None, clkfrac=None):
        """Load a program (pemu.asm.Program) at its origin and configure engine `eng`.

        cfg: pemu.iss.Config with pin / shift settings (wrap and side_count are taken from prog).
        """
        from pemu.iss import Config
        cfg = cfg or Config()
        cfg.wrap_bot = prog.wrap_bottom
        cfg.wrap_top = prog.wrap_top
        cfg.side_count = prog.side_count
        cfg.start = prog.origin if start is None else start
        cfg.clkdiv = clkdiv
        if clkfrac is not None:
            cfg.clkfrac = clkfrac
        await self.stop(1 << eng)          # program memory can only be written while the engine is stopped
        await self.spi.write_imem((eng << 8) | prog.origin, prog.words)   # engine's own memory
        await self.config(eng, cfg, own)
        return cfg

    async def config(self, eng, cfg, own):
        b = eng_base(eng)
        await self.wr(b, cfg.clkdiv, (cfg.wrap_top << 8) | cfg.wrap_bot, (cfg.tmr_tick << 14) | (cfg.clkfrac << 8) | cfg.start,
                      (cfg.rel_start << 10) | (cfg.out_phase << 9) | (cfg.out_count << 4) | cfg.out_base,
                      (cfg.rx_code << 15) | (cfg.rx_sync << 14) | (cfg.stuff_any << 13) | (cfg.stuff_n << 10)
                      | (cfg.tx_diff << 9) | (cfg.tx_mode << 7) | (cfg.set_count << 4) | cfg.set_base,
                      (cfg.rx_nrzi << 7) | (cfg.side_dir << 6) | (cfg.side_count << 4) | cfg.side_base, (cfg.jmp_pin << 4) | cfg.in_base,
                      cfg.shiftcfg(), own, cfg.poly & 0xFFFF, (cfg.poly >> 16) & 0xFFFF)
        await self.wr(b + 0xE, (cfg.ev_en << 15) | (cfg.ev_pol << 14) | (cfg.ev_src << 12) | (cfg.ev_pin << 8) | cfg.ev_pc)

    async def start(self, mask):
        """Restart and clear FIFOs of the engines in mask, then enable them (keeps others running)."""
        await self.wr(REG_CMD, (mask << 4) | mask)
        self.enabled |= mask
        await self.wr(REG_CTRL, self.enabled)

    async def stop(self, mask):
        self.enabled &= ~mask
        await self.wr(REG_CTRL, self.enabled)

    async def push(self, eng, words):
        await self.spi.push(eng, list(words))

    async def push_flow(self, eng, words):
        """Push with flow control: wait for space in the TX FIFO before each word (what a real host does)."""
        for w in words:
            while (await self.rd(REG_STATUS) >> eng) & 1:
                await ClockCycles(self.dut.clk, 50)
            await self.spi.push(eng, [w])

    async def pop_wait(self, eng, n, timeout_cycles=2_000_000):
        """Pop n words, waiting for each one to arrive (polls STATUS like host firmware)."""
        out = []
        waited = 0
        for _ in range(n):
            while not (await self.rd(REG_STATUS) >> (4 + eng)) & 1:
                await ClockCycles(self.dut.clk, 200)
                waited += 200
                if waited > timeout_cycles:
                    return out
            out += await self.spi.pop(eng, 1)
        return out

    async def host_err(self):
        return (await self.rd(REG_STATUS) >> 12) & 1

    async def pop(self, eng, n):
        return await self.spi.pop(eng, n)

    async def wait(self, cycles):
        await ClockCycles(self.dut.clk, cycles)

    # ---- pins seen from outside ----
    def uo(self):
        return to_int(self.dut.uo_out)

    def uio(self):
        return to_int(self.dut.uio_out), to_int(self.dut.uio_oe)

    def pin_out(self, p):
        """Value the outside world sees on engine pin p (uio pins only when driven)."""
        if p < 8:
            out, oe = self.uio()
            return (out >> p) & 1 if (oe >> p) & 1 else None
        return (self.uo() >> (p - 8)) & 1
