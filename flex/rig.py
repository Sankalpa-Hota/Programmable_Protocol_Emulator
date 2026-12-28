"""One protocol description, run on the cycle-exact model here and on the RTL by flex/rtl.

A Case holds the engine programs, their configuration, the words the host sends, and the outside
devices (Peers). A Peer is called once per clock with the level of every pin and answers with the pins
it drives, so the same Peer object works with the model and with the RTL.
"""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "sw"))
from pemu.asm import assemble
from pemu.iss import Config, Engine

HERE = os.path.dirname(os.path.abspath(__file__))
MHZ = 50                       # clocks per microsecond


class Peer:
    """An outside device. body() is a generator: it yields the number of clocks to wait (or a function
    that says when to go on) and sets self.drive[pin] = 0, 1 or None (released)."""

    def __init__(self):
        self.drive, self.pins, self.t = {}, 0, 0
        self._g, self._until, self._cond = self.body(), 0, None

    def body(self):
        return iter(())

    def lvl(self, p):
        return (self.pins >> p) & 1

    def wait(self, cond, limit=None):
        """yield from: go on when cond() holds; returns False after `limit` clocks."""
        end = None if limit is None else self.t + limit
        while not cond():
            if end is not None and self.t >= end:
                return False
            yield 1
        return True

    def edge(self, p, v, limit=None):
        ok = yield from self.wait(lambda: self.lvl(p) != v, limit)
        return ok and (yield from self.wait(lambda: self.lvl(p) == v, limit))

    def step(self, t, pins):
        self.t, self.pins = t, pins
        while self._g is not None and t >= self._until:
            try:
                self._until = t + max(1, int(next(self._g)))
            except StopIteration:
                self._g = None


class Eng:
    def __init__(self, program, cfg, own=0, clkdiv=0, clkfrac=0, push=(), start=None):
        self.prog = assemble(program if "\n" in program else open(os.path.join(HERE, "programs", program + ".pasm")).read())
        c = cfg
        c.wrap_bot, c.wrap_top, c.side_count = self.prog.wrap_bottom, self.prog.wrap_top, self.prog.side_count
        c.start, c.own, c.clkdiv, c.clkfrac = self.prog.labels[start] if start else self.prog.origin, own, clkdiv, clkfrac
        self.cfg, self.push = c, list(push)


class Case:
    """check(rx, peers) returns a list of problems (empty = pass). pull: pins with a pull-up."""

    def __init__(self, name, engs, peers, clocks, check, pull=0xFFFF, od=0, host_gap=300, note=""):
        self.name, self.engs, self.peers, self.clocks, self.check = name, engs, peers, clocks, check
        self.pull, self.od, self.host_gap, self.note = pull, od, host_gap, note


def resolve(case, driven):
    """Pin levels from the chip's outputs [(value, direction)] per engine, the peers and the pull-ups."""
    v = case.pull
    for out, en in driven:
        v = (v & ~en) | (out & en)
    for p in case.peers:
        for k, b in p.drive.items():
            if b is not None:
                if (case.od >> k) & 1:
                    v &= ~(1 << k) if not b else 0xFFFF
                else:
                    v = (v & ~(1 << k)) | (b << k)
    return v & 0xFFFF


def run_model(case, trace=None):
    """The host moves one word per host_gap clocks per direction, as a polling SPI host does."""
    engs = []
    for e in case.engs:
        m = Engine(e.cfg, (e.prog.words + [0] * 512)[:max(64, len(e.prog.words))])
        m.restart(case.pull)
        engs.append(m)
    rx, todo = [[] for _ in engs], [list(e.push) for e in case.engs]
    nxt_push, nxt_pop = [0] * len(engs), [0] * len(engs)
    s1 = s2 = case.pull
    irq = 0
    for t in range(case.clocks):
        pins = resolve(case, [(m.pins_out, m.pins_dir & e.cfg.own) for m, e in zip(engs, case.engs)])
        if trace is not None:
            trace.append(pins)
        for p in case.peers:
            p.step(t, pins)
        st = cl = 0
        for k, m in enumerate(engs):
            pu = bool(todo[k]) and t >= nxt_push[k] and not m.tx.full()
            po = t >= nxt_pop[k] and not m.rx.empty()
            d = todo[k].pop(0) if pu else 0
            if po:
                rx[k].append(m.rx.head())
                nxt_pop[k] = t + case.host_gap
            if pu and len(case.engs[k].push) - len(todo[k]) > 4:
                nxt_push[k] = t + case.host_gap
            a, b = m.clock(pins=s2, irq=irq, tx_push=int(pu), tx_data=d, rx_pop=int(po))
            st |= a
            cl |= b
        irq = (irq & ~cl) | st
        s1, s2 = pins, s1
    case.x = [m.x for m in engs]          # the X registers, which the host can read
    return rx


def report(cases, backend=run_model):
    bad = 0
    for c in cases:
        rx = backend(c)
        errs = c.check(rx, c.peers)
        bad += bool(errs)
        print("%-5s %-38s words %-10s %s" % ("FAIL" if errs else "pass", c.name,
              "+".join(str(len(e.prog.words)) for e in c.engs), "; ".join(map(str, errs))[:200]), flush=True)
    return bad
