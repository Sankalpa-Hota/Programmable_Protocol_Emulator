"""Bridge between the UVM engine bench and the project's Python reference flow.

The UVM driver calls advance() once per clock (in the low half). It resumes the selected test coroutine
from tb/03_engine/test_engine.py (or from eng_new_tests.py) until the test asks for the next clock; the
inputs it wants are then read with inputs() and applied to the RTL by the driver. After the rising edge
the UVM monitor hands the RTL state to set_rtl(), and the next advance() compares it with the reference
model (sw/pemu/iss.py) exactly like Bench.compare in the cocotb bench.
"""
import importlib.util
import os
import random
import sys
import traceback
import types

ROOT = os.environ.get("PEMU_ROOT", ".")
TRACE = tuple(int(v) for v in os.environ.get("ENG_TRACE", "-1,-2").split(","))   # cycle range to trace, debug only
_trace = open(os.environ.get("ENG_TRACE_FILE", "eng_trace.txt"), "w") if TRACE[0] >= 0 else None
SEED = 1

# ---- stand-ins for cocotb and the cocotb helper module: the test bodies only use them through Bench ----
_cocotb = types.ModuleType("cocotb")
_cocotb.test = lambda *a, **k: (lambda f: f)
_trig = types.ModuleType("cocotb.triggers")
for _n in ("RisingEdge", "FallingEdge", "ReadOnly", "ClockCycles", "Timer", "First", "Edge"):
    setattr(_trig, _n, object)
_cocotb.triggers = _trig
sys.modules["cocotb"] = _cocotb
sys.modules["cocotb.triggers"] = _trig


class Coverage:
    def __init__(self, bins):
        self.hits = {b: 0 for b in bins}

    def hit(self, name, cond=True):
        if cond:
            if name not in self.hits:
                raise KeyError("unknown coverage bin " + name)
            self.hits[name] += 1

    def write(self, name=None):
        pass


class Checker:
    def __init__(self, dut=None, max_report=10):
        self.errors = 0
        self.checks = 0
        self.max_report = max_report
        self.messages = []

    def check(self, what, got, exp):
        self.checks += 1
        if got != exp:
            self.errors += 1
            if self.errors <= self.max_report:
                self.messages.append("MISMATCH %s: got %s expected %s" % (what, _fmt(got), _fmt(exp)))
            return False
        return True

    def finish(self):
        assert self.errors == 0, "%d mismatches" % self.errors


def _fmt(v):
    return hex(v) if isinstance(v, int) and v >= 0 else str(v)


class TextWave:
    def __init__(self, *a, **k):
        pass

    def start(self):
        pass

    def write(self, name=None):
        pass


async def _setup(dut, period_ns=10, reset_cycles=5):
    random.seed(SEED)


_tb = types.ModuleType("pemu_tb")
_tb.Coverage, _tb.Checker, _tb.TextWave, _tb.setup = Coverage, Checker, TextWave, _setup
_tb.to_int = lambda v: v
_tb.seed = lambda: SEED
sys.modules["pemu_tb"] = _tb

_spec = importlib.util.spec_from_file_location("test_engine", os.path.join(ROOT, "tb", "03_engine", "test_engine.py"))
te = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(te)

# bins of the new UVM tests (eng_new_tests.py), added to the cocotb bins
NEW_BINS = ["buffer_unlent_long", "buffer_lend_toggle", "sv_random_cycles", "manch_rx_invalid_bit",
            "manch_rx_p5", "manch_rx_p8", "rx_nrzi_fast_rate", "rx_nrzi_slow_rate",
            "push_full_noblock_drop", "push_full_block_stall", "mov_pins_waits_drain"]
ALL_BINS = list(te.BINS) + NEW_BINS
STATE_NAMES = [r for r, _ in te.STATE] + ["irq", "tx_count", "rx_count", "tx_head", "rx_head"]


class _Tick:
    def __await__(self):
        yield "tick"


class PyBench(te.Bench):
    """te.Bench with the cocotb signal access replaced by the UVM driver and monitor."""

    def __init__(self, dut=None, name_wave=True):
        self.dut = None
        self.cfg = te.Config()
        self.imem = [0] * 256
        self.model = te.Engine(self.cfg, self.imem)
        self.flags = 0
        self.chk = Checker()
        self.cov = Coverage(ALL_BINS)
        self.cycle = 0
        self.pins = 0
        self.rx_words = []
        self.wave = TextWave()
        self.req = (0,) * 13
        self.rtl = None
        RUN.bench = self

    def apply_cfg(self):
        pass                                  # the configuration is sent to the RTL with every clock

    async def start(self):
        random.seed(SEED)

    async def step(self, enable=1, restart=0, fifo_clear=0, pins=None, tx=None, rx_pop=0,
                   irq_set=0, irq_clr=0, imem=None, lend=1):
        if pins is not None:
            self.pins = pins & 0xFFFF
        tx_push = 1 if tx is not None else 0
        self.req = (enable, restart, fifo_clear, self.pins, tx_push, tx or 0, rx_pop, irq_set, irq_clr, lend,
                    1 if imem is not None else 0, imem[0] if imem is not None else 0, imem[1] if imem is not None else 0)
        m = self.model
        cov = self.cov
        cov.hit("restart", restart)
        cov.hit("fifo_clear", fifo_clear)
        cov.hit("host_push_full", tx_push and m.tx.full())
        cov.hit("host_pop_empty", rx_pop and m.rx.empty())
        cov.hit("clkdiv_gt0", enable and self.cfg.clkdiv > 0)
        cov.hit("frac_stretch", enable and m.stretch)
        if enable and self.cfg.tx_mode:
            cov.hit("tx_mode_%d" % self.cfg.tx_mode)
        if rx_pop and not m.rx.empty():
            self.rx_words.append(m.rx.head())
        own_before = m.coder_own
        e_set, e_clr = m.clock(enable=enable, restart=restart, fifo_clear=fifo_clear, pins=self.pins,
                               irq=self.flags, tx_push=tx_push, tx_data=tx or 0, rx_pop=rx_pop, lend=lend)
        for ev in getattr(m, "ev", []) if not restart else []:
            if ev == "event":
                cov.hit("event")
            if ev == "mov_op3":
                cov.hit("mov_count")
            if ev in cov.hits:
                cov.hit(ev)
        cov.hit("coder_release", own_before and not m.coder_own and self.cfg.tx_mode != 0)
        self.flags = ((self.flags & ~(e_clr | irq_clr)) | e_set | irq_set) & 0xFF
        if imem is not None:
            self.imem[imem[0]] = imem[1]
        await _Tick()                         # the UVM driver clocks the RTL; the monitor fills self.rtl
        lo, hi = TRACE
        if lo <= self.cycle <= hi:
            r, mm = self.rtl, self.model
            pc_before = getattr(self, "_pc_prev", None)
            _trace.write("cyc %d req=%s cfg(tx_mode=%d tx_diff=%d out_base=%d stuff_n=%d set_base=%d set_count=%d own=%04x)"
                         " | rtl pc=%d line=%d lvl=%d ccnt=%d mact=%d coder_own=%d pins_out_r=%04x | model pc=%d line=%d lvl=%d ccnt=%d mact=%d coder_own=%d pins_out_r=%04x ev=%s\n"
                         % (self.cycle, self.req, self.cfg.tx_mode, self.cfg.tx_diff, self.cfg.out_base, self.cfg.stuff_n,
                            self.cfg.set_base, self.cfg.set_count, self.cfg.own,
                            r["pc"], r["line_e"], r["lvl_e"], r["ccnt"], r["mact"], r["coder_own"], r["pins_out_r"],
                            mm.pc, mm.line, mm.coder_lvl, mm.ccnt, mm.mact, mm.coder_own, mm.pins_out_r, getattr(mm, "ev", [])))
            _trace.flush()
        self.compare()
        self.cycle += 1

    def compare(self):
        r, m = self.rtl, self.model
        tag = "cycle %d " % self.cycle
        for rtl, attr in te.STATE:
            self.chk.check(tag + rtl, r[rtl], getattr(m, attr))
        self.chk.check(tag + "irq", r["irq"], self.flags)
        self.chk.check(tag + "tx_count", r["tx_count"], len(m.tx.q))
        self.chk.check(tag + "rx_count", r["rx_count"], len(m.rx.q))
        if m.tx.q:
            self.chk.check(tag + "tx_head", r["tx_head"], m.tx.head())
        if m.rx.q:
            self.chk.check(tag + "rx_head", r["rx_head"], m.rx.head())


te.Bench = PyBench


class Runner:
    def __init__(self):
        self.bench = None
        self.coro = None
        self.failure = None
        self.sv_item = None

    def start(self, name, seed):
        global SEED
        SEED = seed
        random.seed(seed)
        fn = getattr(te, name, None)
        if fn is None:
            import eng_new_tests
            fn = getattr(eng_new_tests, name)
        self.coro = fn(None)
        return 0

    def advance(self):
        try:
            self.coro.send(None)
            return 1
        except StopIteration:
            return 0
        except AssertionError as e:
            if self.bench is None or self.bench.chk.errors == 0:
                self.failure = "assertion: %s" % e
            return 0
        except Exception:
            self.failure = traceback.format_exc().replace(ROOT, ".")
            return 0

    def inputs(self):
        b = self.bench
        c = b.cfg
        cfg = (c.clkdiv, c.clkfrac, c.wrap_top, c.wrap_bot, c.start, c.out_base, c.out_count, c.set_base, c.set_count,
               c.side_base, c.side_count, c.side_dir, c.in_base, c.jmp_pin, c.shiftcfg(), c.poly & 0xFFFFFFFF,
               c.own, c.ev_en, c.ev_pol, c.ev_pin, c.ev_pc, c.tx_mode, c.tx_diff, c.stuff_n, c.stuff_any,
               c.rx_sync, c.rx_code, c.rx_nrzi, c.out_phase, c.ev_src, c.tmr_tick, c.rel_start)
        return " ".join(str(int(v)) for v in tuple(b.req) + tuple(cfg))

    def set_rtl(self, text):
        vals = [int(v) for v in text.split()]
        self.bench.rtl = dict(zip(STATE_NAMES, vals))

    def errors(self):
        b = self.bench
        return (b.chk.errors if b else 0) + (1 if self.failure else 0)

    def checks(self):
        return self.bench.chk.checks if self.bench else 0

    def messages(self):
        out = list(self.bench.chk.messages) if self.bench else []
        if self.failure:
            out.append(self.failure)
        return "\x1f".join(out)

    def coverage(self):
        h = self.bench.cov.hits if self.bench else {}
        n = sum(1 for v in h.values() if v)
        lines = ["functional coverage = %.1f%%" % (100.0 * n / max(len(h), 1))]
        lines += ["    %-28s %d" % (k, v) for k, v in h.items()]
        return "\n".join(lines)


RUN = Runner()
