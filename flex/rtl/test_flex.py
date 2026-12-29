"""One flex case on the RTL of the whole chip. The programs, configuration and words go in and out through the
host SPI port at SCK = clock / 8, and the outside devices of the case sit on the bidirectional pins."""
import importlib, os, sys

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import FallingEdge

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from chip import eng_base
from rig import resolve


class Host:
    """SPI host as a generator: every yield is a number of clocks. ui: SCK bit 0, CS_N bit 1, MOSI bit 2."""

    def __init__(self, case, miso):
        self.case, self.miso, self.ui = case, miso, 2
        self.rx, self.x, self.started, self.done = [[] for _ in case.engs], None, False, False

    def frame(self, data):
        out = []
        self.ui = 0
        yield 4
        for byte in data:
            v = 0
            for k in range(7, -1, -1):
                self.ui = ((byte >> k) & 1) << 2
                yield 4
                v = v << 1 | self.miso()
                self.ui |= 1
                yield 4
            out.append(v)
        self.ui &= 4
        yield 4
        self.ui = 2
        yield 8
        return out

    def wr(self, cmd, addr, words):
        yield from self.frame([cmd] + ([] if addr is None else [addr]) + [b for w in words for b in (w >> 8, w & 255)])

    def rd(self, addr):
        r = yield from self.frame([0x20, addr, 0, 0])
        return r[2] << 8 | r[3]

    def body(self):
        yield 10
        n = len(self.case.engs)
        for e, g in enumerate(self.case.engs):
            c, b, a = g.cfg, eng_base(e), g.prog.origin
            for k in range(0, len(g.prog.words), 32):
                w = a + k
                yield from self.wr(0x50 | w >> 6, e << 6 | w & 63, g.prog.words[k:k + 32])
            yield from self.wr(0x10, b, [
                c.clkdiv, c.wrap_top << 8 | c.wrap_bot, c.tmr_tick << 14 | c.clkfrac << 8 | c.start,
                c.rel_start << 10 | c.out_phase << 9 | c.out_count << 4 | c.out_base,
                c.rx_code << 15 | c.rx_sync << 14 | c.stuff_any << 13 | c.stuff_n << 10 | c.tx_diff << 9 | c.tx_mode << 7
                | c.set_count << 4 | c.set_base, c.rx_nrzi << 7 | c.side_dir << 6 | c.side_count << 4 | c.side_base,
                c.jmp_pin << 4 | c.in_base, c.shiftcfg(), c.own, c.poly & 0xFFFF, c.poly >> 16])
            yield from self.wr(0x10, b + 0xE, [c.ev_en << 15 | c.ev_pol << 14 | c.ev_src << 12 | c.ev_pin << 8 | c.ev_pc])
        todo = [list(g.push) for g in self.case.engs]
        yield from self.wr(0x10, 1, [(1 << n) - 1])                      # restart
        for e in range(n):
            if todo[e]:
                yield from self.wr(0x30 | e, None, todo[e][:4])
                del todo[e][:4]
        yield from self.wr(0x10, 0, [(1 << n) - 1])                      # enable
        self.started = True
        while not self.done:
            lv = yield from self.frame([0x20, 6] + [0] * 4)              # words in the TX and RX FIFOs
            tx, rx = lv[2] << 8 | lv[3], lv[4] << 8 | lv[5]
            for e in range(n):
                k, m = 4 - (tx >> 4 * e & 15), rx >> 4 * e & 15
                if m:
                    r = yield from self.frame([0x40 | e] + [0] * (2 * m))
                    self.rx[e] += [r[2 * q + 1] << 8 | r[2 * q + 2] for q in range(m)]
                if k and todo[e]:
                    yield from self.wr(0x30 | e, None, todo[e][:k])
                    del todo[e][:k]
        self.x = []
        for e in range(n):
            self.x.append((yield from self.rd(eng_base(e) + 0xD)))
        self.err = (yield from self.rd(3)) >> 12 & 1


@cocotb.test()
async def test_case(dut):
    mod, name = os.environ["CASE"].split(":")
    case = getattr(importlib.import_module(mod), name)()
    own = 0
    for g in case.engs:
        own |= g.cfg.own
    assert not own & 0x100, "pin 8 has no output"
    hi = own & 0xFE00                                                # outputs on uo_out; the other pins 11 to 15 are inputs on ui_in
    clk, out, oe, uo = dut.clk, dut.uio_out, dut.uio_oe, dut.uo_out
    cocotb.start_soon(Clock(clk, 20, unit="ns").start())
    dut.ena.value, dut.rst_n.value, dut.ui_in.value, dut.uio_in.value = 1, 0, 2, case.pull & 255
    for _ in range(5):
        await FallingEdge(clk)
    dut.rst_n.value = 1
    host = Host(case, lambda: int(uo.value) & 1)
    step, wake, ui, pins, t, n = host.body(), 0, 2, None, None, 0

    def levels():
        return int(out.value) | (int(uo.value) << 8 & hi), int(oe.value) | hi

    while True:
        await FallingEdge(clk)
        p = resolve(case, [levels()])
        if host.started and not host.done:
            t = 0 if t is None else t + 1
            for q in case.peers:
                q.step(t, p)
            host.done = t >= case.clocks
            p = resolve(case, [levels()])
        if p != pins:
            pins = p
            dut.uio_in.value = p & 255
        if n >= wake:
            try:
                wake = n + next(step)
            except StopIteration:
                break
        v = host.ui | (pins >> 8 & ~(hi >> 8) & 0xF8)
        if v != ui:
            ui = v
            dut.ui_in.value = ui
        n += 1
    case.x = host.x
    errs = case.check(host.rx, case.peers) + (["HOST_ERR"] if host.err else [])
    dut._log.info("FLEX %s: %s", case.name, "; ".join(map(str, errs))[:600] if errs else "pass")
    assert not errs
