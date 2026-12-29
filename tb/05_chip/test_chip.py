"""Chip-level bench for tt_um_pemu_protocol_emulator, driven only through the real pins.

Checks:
  * register map: reset values, read/write masks, ID, read-only registers (a small RAL-style test)
  * program memory load / read-back through SPI
  * all four engines in lock step with four reference models (the models see the engine
    inputs observed inside the chip: synchronized pins, IRQ flags, host FIFO strobes), plus
    the pin crossbar and IRQ register checked every clock against their own models
  * pin ownership priority and open-drain style output enables
  * CMD restart / FIFO clear, STATUS, HOST_ERR, IRQ set/clear from the host
"""
import random

import cocotb
from cocotb.triggers import RisingEdge, ReadOnly, ClockCycles

from pemu_tb import setup, TextWave, Coverage, Checker, to_int
from chip import Chip, eng_base, REG_CTRL, REG_CMD, REG_IRQ, REG_STATUS, REG_ID, REG_PINS
from pemu.asm import assemble
from pemu.iss import Engine, Config

BINS = ["reg_reset_values", "reg_rw_all", "imem_readback", "imem_blocked_while_running", "four_engines_run", "pin_priority",
        "uio_oe_follows_dir", "unowned_pin_input", "host_irq_set", "host_irq_clear", "engine_irq",
        "cmd_restart", "cmd_fifo_clear", "host_err_set", "host_err_clear", "status_bits",
        "uart_out_pin", "uo_pin_driven", "random_programs"]

# register masks (bits that are stored) for engine registers 0..0xA
ENG_MASKS = [0xFFFF, 0xFFFF, 0x4FFF, 0x07FF, 0xFFFF, 0x00FF, 0x00FF, 0x3FFF, 0xFFFF, 0xFFFF, 0xFFFF]
ENG_RESET = [0x0000, 0x3F00, 0, 0, 0, 0, 0, 0, 0, 0, 0]


def wave_for(dut):
    return TextWave(dut, [
        ("ui", dut.ui_in, "h"), ("uo", dut.uo_out, "h"), ("uio_out", dut.uio_out, "h"),
        ("uio_oe", dut.uio_oe, "h"), ("uio_in", dut.uio_in, "h"), ("pins", dut.pins, "h"),
        ("en", dut.en, "h"), ("irq", dut.irq, "h"),
        ("pc0", dut.eng[0].u_slice.u_eng.pc, "h"), ("pc1", dut.eng[1].u_slice.u_eng.pc, "h"),
        ("pc2", dut.eng[2].u_slice.u_eng.pc, "h"), ("pc3", dut.eng[3].u_slice.u_eng.pc, "h"),
        ("reg_we", dut.reg_we, "b"), ("reg_addr", dut.reg_addr, "h"), ("reg_wdata", dut.reg_wdata, "h"),
        ("imem_we", dut.imem_we, "b"), ("tx_push", dut.tx_push, "h"), ("rx_pop", dut.rx_pop, "h")], limit=1500)


_ACT = []


async def start(dut):
    import inspect
    from activity import maybe_start
    mon = maybe_start(dut, inspect.stack()[1].function)     # power-model activity (PEMU_ACTIVITY)
    if mon:
        _ACT.append(mon)
    chip = Chip(dut)
    wave = wave_for(dut)
    wave.start()
    await setup(dut)
    await ClockCycles(dut.clk, 4)
    return chip, wave, Checker(dut), Coverage(BINS)


def finish(wave, chk, cov):
    while _ACT:
        _ACT.pop().write()
    wave.write()
    cov.write()
    chk.finish()


@cocotb.test()
async def test_registers(dut):
    """Reset values, ID, read/write masks of every engine register, read-only registers."""
    chip, wave, chk, cov = await start(dut)
    chk.check("ID", await chip.rd(REG_ID), 0x5045)
    chk.check("CTRL reset", await chip.rd(REG_CTRL), 0)
    chk.check("IRQ reset", await chip.rd(REG_IRQ), 0)
    for e in range(4):
        got = await chip.rd(eng_base(e), 11)
        chk.check("engine %d reset values" % e, got, ENG_RESET)
    cov.hit("reg_reset_values")
    for e in range(4):
        vals = [random.getrandbits(16) for _ in range(11)]
        await chip.wr(eng_base(e), *vals)
        got = await chip.rd(eng_base(e), 11)
        chk.check("engine %d rw" % e, got, [v & m for v, m in zip(vals, ENG_MASKS)])
        await chip.wr(eng_base(e) + 0xB, 0xFFFF, 0xFFFF, 0xFFFF)                 # CRC, X: read-only
        chk.check("engine %d crc/x read-only" % e, await chip.rd(eng_base(e) + 0xB, 3), [0, 0, 0])
        v = random.getrandbits(16)
        await chip.wr(eng_base(e) + 0xE, v)                                       # EVCFG
        chk.check("engine %d EVCFG rw" % e, await chip.rd(eng_base(e) + 0xE), v)
    cov.hit("reg_rw_all")
    await chip.wr(REG_ID, 0)
    chk.check("ID read-only", await chip.rd(REG_ID), 0x5045)
    finish(wave, chk, cov)


@cocotb.test()
async def test_imem(dut):
    """All four engines' program memories written and read back; access to a running engine's
    memory is refused and flagged."""
    chip, wave, chk, cov = await start(dut)
    words = [random.getrandbits(16) for _ in range(1024)]
    await chip.spi.write_imem(0, words)
    chk.check("imem readback, 4 engines", await chip.spi.read_imem(0, 1024), words)
    cov.hit("imem_readback")
    await chip.wr(REG_CTRL, 0b0100)                     # engine 2 running (random code, harmless)
    await chip.spi.write_imem(2 << 8, [0xFFFF])
    chk.check("HOST_ERR after write to a running engine", (await chip.rd(REG_STATUS) >> 12) & 1, 1)
    await chip.wr(REG_CTRL, 0)
    chk.check("refused write did not change the memory", await chip.spi.read_imem(2 << 8, 1), [words[512]])
    cov.hit("imem_blocked_while_running")
    finish(wave, chk, cov)


UART_TX = """
.program uart_tx
    set pins, 1
start:
    pull block
    set pins, 0
    ldi x, 7
bit:
    out pins, 1
    jmp x-- bit
    set pins, 1
    jmp start
"""


@cocotb.test()
async def test_uart_out_of_a_pin(dut):
    """The competition's first milestone: a UART transmitter out of a real output pin (uo[1])."""
    chip, wave, chk, cov = await start(dut)
    prog = assemble(UART_TX)
    await chip.load(0, prog, Config(out_base=9, set_base=9, set_count=1, out_right=1), own=1 << 9, clkdiv=4)
    await chip.start(0b0001)
    data = [0x48, 0x69, 0x21]
    trace = []

    async def record():
        while True:
            await RisingEdge(dut.clk)
            trace.append((chip.uo() >> 1) & 1)

    rec = cocotb.start_soon(record())       # record from before the push: the engine starts at once
    await chip.push(0, data)
    await chip.wait(400)
    rec.cancel()
    bit = 2 * 5                       # 2 ticks per bit, 5 clocks per tick
    got = []
    i = 0
    while i < len(trace) - 10 * bit:
        if trace[i] == 1 and trace[i + 1] == 0:
            s = i + 1
            v = 0
            for k in range(8):
                v |= trace[s + bit * (k + 1) + bit // 2] << k
            chk.check("stop bit", trace[s + 9 * bit + bit // 2], 1)
            got.append(v)
            i = s + 9 * bit
        i += 1
    chk.check("bytes on uo[1]", got, data)
    cov.hit("uart_out_pin", got == data)
    cov.hit("uo_pin_driven")
    finish(wave, chk, cov)


@cocotb.test()
async def test_ownership_and_oe(dut):
    """Shared pins combine as on an open-drain wire (low wins, a released pin is left to the others); uio_oe
    is on while any owner drives; unowned pins are inputs; on the dedicated outputs every owner counts."""
    chip, wave, chk, cov = await start(dut)
    #            directions, values of pins 0-3; engine 3 owns only pins 0,1
    setup_ = [(0b0111, 0b1111), (0b0101, 0b1010), (0b0000, 0b0000), (0b0010, 0b0001)]
    for e, (d, v) in enumerate(setup_):
        prog = assemble("set pindirs, %d\nset pins, %d\nend: jmp end" % (d, v), origin=70 * e)
        await chip.load(e, prog, Config(set_base=0, set_count=4), own=0x000F if e < 3 else 0x0003)
    await chip.start(0b1111)
    await chip.wait(20)
    out, oe = chip.uio()
    # pin 0: engine 1 low; pin 1: engine 3 low; pin 2: engine 1 low (value 0); pin 3: released by all
    chk.check("uio_oe pins 0-3", oe & 0xF, 0b0111)
    chk.check("uio_out driven pins", out & 0x7, 0b000)
    await chip.stop(0b0010)
    await chip.wr(eng_base(1) + 8, 0)                     # engine 1 gives its pins up: 0 and 2 go high
    out, oe = chip.uio()
    chk.check("uio_out without engine 1", out & 0x7, 0b101)
    for e, v in ((0, 0b011), (1, 0b110)):                 # uo[3:1] = pins 11-9
        prog = assemble("set pins, %d\nend: jmp end" % v)
        await chip.load(e, prog, Config(set_base=9, set_count=3), own=0x0E00)
    await chip.start(0b0011)
    await chip.wait(20)
    chk.check("uo[3:1], two owners", (to_int(dut.uo_out) >> 1) & 7, 0b010)
    chk.check("uio_oe unowned pins 4-7", oe & 0xF0, 0)
    cov.hit("pin_priority")
    cov.hit("uio_oe_follows_dir")
    cov.hit("unowned_pin_input")
    finish(wave, chk, cov)


@cocotb.test()
async def test_control(dut):
    """IRQ register from host and engine, STATUS, CMD restart and FIFO clear, HOST_ERR."""
    chip, wave, chk, cov = await start(dut)
    await chip.wr(REG_IRQ, 0xA500)
    chk.check("host irq set", await chip.rd(REG_IRQ), 0xA5)
    cov.hit("host_irq_set")
    await chip.wr(REG_IRQ, 0x0021)
    chk.check("host irq clear", await chip.rd(REG_IRQ), 0x84)
    cov.hit("host_irq_clear")
    prog = assemble("irq set 1\nin pins, 4\npush\nend: jmp end")
    await chip.load(1, prog, Config())
    await chip.push(1, [1, 2, 3, 4])
    st = await chip.rd(REG_STATUS)
    chk.check("STATUS tx full eng1", (st >> 1) & 1, 1)
    await chip.push(3, [7, 8])
    chk.check("TX and RX FIFO levels", await chip.rd(0x06, 2), [0x2040, 0x0000])
    await chip.start(0b0010)                       # restart + FIFO clear + enable
    cov.hit("cmd_restart")
    cov.hit("cmd_fifo_clear")
    await chip.wait(20)
    chk.check("engine irq", (await chip.rd(REG_IRQ)) & 0x2, 0x2)
    cov.hit("engine_irq")
    st = await chip.rd(REG_STATUS)
    chk.check("STATUS after clear: tx not full, rx not empty", ((st >> 1) & 1, (st >> 5) & 1), (0, 1))
    cov.hit("status_bits")
    await chip.pop(1, 2)                           # second pop underflows
    chk.check("HOST_ERR set", (await chip.rd(REG_STATUS) >> 12) & 1, 1)
    cov.hit("host_err_set")
    await chip.wr(REG_CMD, 0x100)
    chk.check("HOST_ERR cleared", (await chip.rd(REG_STATUS) >> 12) & 1, 0)
    cov.hit("host_err_clear")
    finish(wave, chk, cov)


# ----------------------------------------------------------------------
# four engines in lock step with four models, observed from inside the chip
# ----------------------------------------------------------------------
class ChipObserver:
    """Feeds each engine model the inputs its RTL engine actually received, every clock,
    and compares engine state, IRQ flags and the pin crossbar outputs."""

    def __init__(self, dut, chk):
        self.dut = dut
        self.chk = chk
        self.imems = [[0] * 256 for _ in range(4)]          # copy of each engine's program memory
        self.cfgs = [Config() for _ in range(4)]
        self.models = [Engine(self.cfgs[e], self.imems[e]) for e in range(4)]
        self.flags = 0
        self.cycle = 0
        self.task = None

    def read_cfg(self):
        d = self.dut
        for e in range(4):
            c = self.cfgs[e]
            c.clkdiv = to_int(d.eng[e].u_slice.r_clkdiv)
            w = to_int(d.eng[e].u_slice.r_wrap)
            c.wrap_top, c.wrap_bot = w >> 8, w & 255
            st = to_int(d.eng[e].u_slice.r_start)
            c.start, c.clkfrac, c.tmr_tick = st & 255, (st >> 8) & 15, st >> 12
            o = to_int(d.eng[e].u_slice.r_outcfg); c.rel_start, c.out_phase, c.out_count, c.out_base = o >> 10, (o >> 9) & 1, (o >> 4) & 31, o & 15
            s = to_int(d.eng[e].u_slice.r_setcfg); c.set_count, c.set_base = (s >> 4) & 7, s & 15
            c.tx_mode, c.tx_diff, c.stuff_n = (s >> 7) & 3, (s >> 9) & 1, (s >> 10) & 7
            c.stuff_any, c.rx_sync, c.rx_code = (s >> 13) & 1, (s >> 14) & 1, (s >> 15) & 1
            s = to_int(d.eng[e].u_slice.r_side); c.rx_nrzi, c.side_dir, c.side_count, c.side_base = s >> 7, (s >> 6) & 1, (s >> 4) & 3, s & 15
            s = to_int(d.eng[e].u_slice.r_incfg); c.jmp_pin, c.in_base = s >> 4, s & 15
            sh = to_int(d.eng[e].u_slice.r_shift)
            c.out_right, c.in_right, c.autopull, c.autopush = sh & 1, (sh >> 1) & 1, (sh >> 2) & 1, (sh >> 3) & 1
            c.pull_thresh, c.push_thresh = (sh >> 4) & 15, (sh >> 8) & 15
            c.crc_on_out, c.crc_on_in = (sh >> 12) & 1, (sh >> 13) & 1
            c.poly = to_int(d.eng[e].u_slice.r_poly)
            c.own = to_int(d.eng[e].u_slice.r_own)
            ev = to_int(d.eng[e].u_slice.r_ev)
            c.ev_en, c.ev_pol, c.ev_pin, c.ev_pc = (ev >> 15) & 1, (ev >> 14) & 1, (ev >> 8) & 15, ev & 255
            c.ev_src = (ev >> 12) & 3

    async def run(self):
        d = self.dut
        while True:
            await RisingEdge(d.clk)
            await ReadOnly()
            # compare the state produced by the previous edge (models were stepped with that clock's inputs)
            if self.cycle:
                self.compare()
            # capture the inputs that will be sampled at the next edge
            self.read_cfg()
            # program memory writes the chip accepts (engine stopped) update the model's copy
            if to_int(d.imem_we) and not to_int(d.imem_blocked):
                a = to_int(d.imem_addr)
                self.imems[a >> 8][a & 255] = to_int(d.imem_wdata)
            en = to_int(d.en)
            restart = to_int(d.restart)
            fclear = to_int(d.fclear)
            tx_push = to_int(d.tx_push)
            rx_pop = to_int(d.rx_pop)
            tx_w = to_int(d.tx_wdata)
            pins = to_int(d.pins)
            irq = to_int(d.irq)
            host_set = to_int(d.reg_wdata) >> 8 if to_int(d.wr_irq) else 0
            host_clr = to_int(d.reg_wdata) & 0xFF if to_int(d.wr_irq) else 0
            sets, clrs = host_set, host_clr
            for e in range(4):
                s, c = self.models[e].clock(enable=(en >> e) & 1, restart=(restart >> e) & 1,
                                            fifo_clear=(fclear >> e) & 1, pins=pins, irq=irq,
                                            tx_push=(tx_push >> e) & 1, tx_data=tx_w, rx_pop=(rx_pop >> e) & 1)
                sets |= s
                clrs |= c
            self.flags = ((irq & ~clrs) | sets) & 0xFF
            self.cycle += 1

    def compare(self):
        d = self.dut
        tag = "cycle %d " % self.cycle
        for e in range(4):
            r = d.eng[e].u_slice.u_eng
            m = self.models[e]
            for rtl, attr in (("pc", "pc"), ("x", "x"), ("y", "y"), ("osr", "osr"), ("isr", "isr"),
                              ("timer", "timer"), ("crc", "crc"), ("pins_out", "pins_out"),
                              ("pins_dir", "pins_dir"), ("stall_q", "stalled")):
                self.chk.check(tag + "eng%d %s" % (e, rtl), to_int(getattr(r, rtl)), getattr(m, attr))
        self.chk.check(tag + "irq", to_int(d.irq), self.flags)
        own = [to_int(d.eng[e].u_slice.r_own) for e in range(4)]      # masks in effect now
        val = dirs = 0
        for p in range(16):                  # owners of a pin combine as on an open-drain wire: low wins
            who = [e for e in range(4) if (own[e] >> p) & 1]
            out = [(self.models[e].pins_out >> p) & 1 for e in who]
            on = [(self.models[e].pins_dir >> p) & 1 for e in who]
            if who and all(v or (p < 8 and not d) for v, d in zip(out, on)):
                val |= 1 << p
            dirs |= int(any(on)) << p
        self.chk.check(tag + "uio_out", to_int(d.uio_out), val & 0xFF)
        self.chk.check(tag + "uio_oe", to_int(d.uio_oe), dirs & 0xFF)
        self.chk.check(tag + "uo_out[7:1]", to_int(d.uo_out) >> 1, (val >> 9) & 0x7F)

    def start(self):
        self.task = cocotb.start_soon(self.run())


def random_word():
    op = random.choices(range(16), weights=[10, 4, 8, 8, 6, 8, 4, 8, 6, 2, 1, 4, 2, 6, 3, 1])[0]
    if op == 1:
        arg = (random.getrandbits(1) << 8) | (random.choice([0, 1, 3]) << 6) | random.getrandbits(4)
    elif op == 6:
        arg = (random.choice([0, 1]) << 6) | random.getrandbits(3)
    elif op == 11:
        arg = 0x100 | random.getrandbits(8)         # the engine's own memory (all four engines run)
    else:
        arg = random.getrandbits(9)
    return (op << 12) | (random.getrandbits(3) << 9) | arg


@cocotb.test()
async def test_four_engines_random(dut):
    """Four engines run random programs at once while the host pushes, pops and toggles pins."""
    chip, wave, chk, cov = await start(dut)
    obs = ChipObserver(dut, chk)
    obs.start()
    # programs can jump anywhere (OUT PC, MOV PC), so every word gets a value first
    await chip.spi.write_imem(0, [random_word() for _ in range(1024)])
    for rnd in range(3):
        page = 64 * random.randint(0, 3)
        for e in range(4):                                # a different random program per engine
            await chip.spi.write_imem((e << 8) | page, [random_word() for _ in range(64)])
        for e in range(4):
            cfg = Config(out_base=random.getrandbits(4), out_count=random.randint(0, 16),
                         set_base=random.getrandbits(4), set_count=random.randint(0, 5),
                         side_base=random.getrandbits(4), in_base=random.getrandbits(4),
                         jmp_pin=random.getrandbits(4), out_right=random.getrandbits(1),
                         in_right=random.getrandbits(1), autopull=random.getrandbits(1),
                         autopush=random.getrandbits(1), pull_thresh=random.getrandbits(4),
                         push_thresh=random.getrandbits(4), crc_on_out=random.getrandbits(1),
                         poly=random.choice([0xA001, 0xEDB88320, 0x14]),
                         ev_en=random.getrandbits(1), ev_pol=random.getrandbits(1),
                         ev_pin=random.getrandbits(4), ev_pc=page + random.getrandbits(6), ev_src=random.getrandbits(2),
                         tmr_tick=random.getrandbits(1))
            cfg.clkdiv = random.choice([0, 1, 3])
            cfg.rel_start = random.getrandbits(1)
            cfg.side_count = random.choice([0, 1, 2])
            cfg.wrap_bot = page + random.randint(0, 20)
            cfg.wrap_top = cfg.wrap_bot + random.randint(4, 40)
            cfg.start = page + random.randint(0, 63)
            await chip.config(e, cfg, own=random.getrandbits(16))
        await chip.start(0b1111)
        for k in range(30):
            act = random.choice(["push", "pop", "pins", "irq", "wait"])
            if act == "push":
                await chip.push(random.getrandbits(2), [random.getrandbits(16)])
            elif act == "pop":
                await chip.pop(random.getrandbits(2), 1)
            elif act == "pins":
                dut.uio_in.value = random.getrandbits(8)
                chip.set_ui_pins(0xF8, random.getrandbits(8))
                await chip.wait(random.randint(1, 20))
            elif act == "irq":
                await chip.wr(REG_IRQ, random.getrandbits(16))
            else:
                await chip.wait(random.randint(5, 50))
        await chip.stop(0b1111)
    cov.hit("four_engines_run")
    cov.hit("random_programs")
    finish(wave, chk, cov)
