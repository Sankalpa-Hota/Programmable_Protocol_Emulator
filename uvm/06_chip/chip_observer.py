"""Chip observer for the UVM chip bench, called every clock through the DPI-C Python bridge.

Same method as ChipObserver in tb/05_chip/test_chip.py: four reference-model engines (sw/pemu/iss.py)
are fed the inputs their RTL engines received, and engine state, IRQ flags and the pin crossbar are
compared every clock. Extended for the packet buffer: each model gets its partner's program memory
as buffer, the lend input of the top level, and the one-clock refetch delay (en_run).
"""
from pemu.iss import Engine, Config, PARAMS
from pemu.asm import assemble


class Obs:
    def __init__(self):
        self.imems = [[0] * 256 for _ in range(4)]
        self.cfgs = [Config() for _ in range(4)]
        self.models = [Engine(self.cfgs[e], self.imems[e], buf=self.imems[e ^ 1]) for e in range(4)]
        self.flags = 0
        self.cycle = 0
        self.checks = 0
        self.errors = []
        self.mem_ops = 0

    def set_cfg(self, e, r):
        """r = the slice registers r_clkdiv, r_wrap, r_start, r_outcfg, r_setcfg, r_side, r_incfg,
        r_shift, r_poly, r_own, r_ev as the RTL holds them."""
        c = self.cfgs[e]
        c.clkdiv = r[0]
        c.wrap_top, c.wrap_bot = r[1] >> 8, r[1] & 255
        c.start, c.clkfrac, c.tmr_tick = r[2] & 255, (r[2] >> 8) & 15, r[2] >> 12
        c.rel_start, c.out_phase, c.out_count, c.out_base = r[3] >> 10, (r[3] >> 9) & 1, (r[3] >> 4) & 31, r[3] & 15
        s = r[4]
        c.set_count, c.set_base = (s >> 4) & 7, s & 15
        c.tx_mode, c.tx_diff, c.stuff_n = (s >> 7) & 3, (s >> 9) & 1, (s >> 10) & 7
        c.stuff_any, c.rx_sync, c.rx_code = (s >> 13) & 1, (s >> 14) & 1, (s >> 15) & 1
        s = r[5]
        c.rx_nrzi, c.side_dir, c.side_count, c.side_base = s >> 7, (s >> 6) & 1, (s >> 4) & 3, s & 15
        c.jmp_pin, c.in_base = r[6] >> 4, r[6] & 15
        sh = r[7]
        c.out_right, c.in_right, c.autopull, c.autopush = sh & 1, (sh >> 1) & 1, (sh >> 2) & 1, (sh >> 3) & 1
        c.pull_thresh, c.push_thresh = (sh >> 4) & 15, (sh >> 8) & 15
        c.crc_on_out, c.crc_on_in = (sh >> 12) & 1, (sh >> 13) & 1
        c.poly = r[8]
        c.own = r[9]
        ev = r[10]
        c.ev_en, c.ev_pol, c.ev_pin, c.ev_pc = (ev >> 15) & 1, (ev >> 14) & 1, (ev >> 8) & 15, ev & 255
        c.ev_src = (ev >> 12) & 3

    def check(self, what, got, exp):
        self.checks += 1
        if got != exp:
            self.errors.append("cycle %d %s: rtl %x model %x" % (self.cycle, what, got, exp))

    def compare(self, rtl, irq, uio_out, uio_oe, uo_out, own):
        names = ("pc", "x", "y", "osr", "isr", "timer", "crc", "pins_out", "pins_dir", "stalled")
        for e in range(PARAMS["NUM_ENGINES"]):
            m = self.models[e]
            for k, n in enumerate(names):
                self.check("eng%d %s" % (e, n), rtl[e][k], getattr(m, n))
        self.check("irq", irq, self.flags)
        val = dirs = 0
        for p in range(16):                  # owners of a pin combine as on an open-drain wire: low wins
            who = [e for e in range(4) if (own[e] >> p) & 1]
            out = [(self.models[e].pins_out >> p) & 1 for e in who]
            on = [(self.models[e].pins_dir >> p) & 1 for e in who]
            if who and all(v or (p < 8 and not d) for v, d in zip(out, on)):
                val |= 1 << p
            dirs |= int(any(on)) << p
        self.check("uio_out", uio_out, val & 0xFF)
        self.check("uio_oe", uio_oe, dirs & 0xFF)
        self.check("uo_out[7:1]", uo_out >> 1, (val >> 9) & 0x7F)

    def step(self, cfgregs, imem_we, imem_blocked, imem_addr, imem_wdata, en, en_run, host_here, restart,
             fclear, tx_push, rx_pop, tx_w, pins, irq, wr_irq, reg_wdata):
        for e in range(4):
            self.set_cfg(e, cfgregs[e])
        if imem_we and not imem_blocked:
            self.imems[imem_addr >> 8][imem_addr & 255] = imem_wdata
        host_set = reg_wdata >> 8 if wr_irq else 0
        host_clr = reg_wdata & 0xFF if wr_irq else 0
        sets, clrs = host_set, host_clr
        for e in range(4):
            p = e ^ 1
            lend = int(not (en >> p) & 1 and not (host_here >> p) & 1)
            s, c = self.models[e].clock(enable=(en_run >> e) & 1, restart=(restart >> e) & 1,
                                        fifo_clear=(fclear >> e) & 1, pins=pins, irq=irq,
                                        tx_push=(tx_push >> e) & 1, tx_data=tx_w, rx_pop=(rx_pop >> e) & 1,
                                        lend=lend)
            if any(ev.startswith("mem_") for ev in getattr(self.models[e], "ev", []) or []):
                self.mem_ops += 1
            sets |= s
            clrs |= c
        self.flags = ((irq & ~clrs) | sets) & 0xFF
        self.cycle += 1

    def take(self):
        e, self.errors = self.errors, []
        return "\n".join(e[:20])


def asm(src, origin=0):
    """Assemble and return the words as 'w0 w1 ...' (hex)."""
    p = assemble(src, origin=origin)
    return " ".join("%x" % w for w in p.words), p
