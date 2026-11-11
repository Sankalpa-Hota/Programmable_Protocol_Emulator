"""Shared helpers for every PEMU testbench.

TextWave   records chosen signals once per clock and writes logs/<test>_wave.txt
Coverage   named bins counted during a test, written to logs/<test>.cov for merging
Checker    counts and reports mismatches; the test fails at the end if any happened
setup()    starts the clock and applies reset
"""
import os
import json
import random

import cocotb
from cocotb.clock import Clock
from cocotb.triggers import RisingEdge, ReadOnly, ClockCycles, FallingEdge


def log_dir():
    d = os.environ.get("LOG_DIR", "logs")
    os.makedirs(d, exist_ok=True)
    return d


def test_name():
    return os.environ.get("PEMU_TEST", "test") + "_s" + os.environ.get("PEMU_SEED", "1")


def seed():
    return int(os.environ.get("PEMU_SEED", "1"))


def to_int(v):
    """Value of a signal as an int; X/Z bits read as -1 so checks fail loudly."""
    try:
        return int(v.value)
    except ValueError:
        return -1


class TextWave:
    """Text waveform: one row per clock, one column per signal.

    signals: list of (label, handle, fmt) where fmt is 'b' (binary) or 'h' (hex).
    Only the first `limit` cycles are kept so files stay readable.
    """

    def __init__(self, dut, signals, limit=400):
        self.dut = dut
        self.signals = signals
        self.limit = limit
        self.rows = []
        self.cycle = 0
        self.task = None

    def fmt(self, handle, kind):
        s = str(handle.value)
        if kind == "b" or "x" in s.lower() or "z" in s.lower():
            return s
        width = len(s)
        return format(int(s, 2), "0%dx" % ((width + 3) // 4))

    async def run(self):
        while True:
            await RisingEdge(self.dut.clk)
            await ReadOnly()
            if len(self.rows) < self.limit:
                self.rows.append([str(self.cycle)] + [self.fmt(h, k) for _, h, k in self.signals])
            self.cycle += 1

    def start(self):
        self.task = cocotb.start_soon(self.run())

    def write(self, name=None):
        name = name or test_name()
        head = ["cycle"] + [label for label, _, _ in self.signals]
        widths = [max(len(head[i]), max((len(r[i]) for r in self.rows), default=0)) for i in range(len(head))]
        path = os.path.join(log_dir(), name + "_wave.txt")
        with open(path, "w") as f:
            f.write("# text waveform: values sampled just after each rising clock edge\n")
            f.write(" | ".join(h.rjust(w) for h, w in zip(head, widths)) + "\n")
            f.write("-+-".join("-" * w for w in widths) + "\n")
            for r in self.rows:
                f.write(" | ".join(c.rjust(w) for c, w in zip(r, widths)) + "\n")


class Coverage:
    """Named functional-coverage bins. Every bin listed in `bins` must be hit across the regression."""

    def __init__(self, bins):
        self.hits = {b: 0 for b in bins}

    def hit(self, name, cond=True):
        if cond:
            if name not in self.hits:
                raise KeyError("unknown coverage bin " + name)
            self.hits[name] += 1

    def write(self, name=None):
        name = name or test_name()
        with open(os.path.join(log_dir(), name + ".cov"), "w") as f:
            json.dump(self.hits, f, indent=1)
        hit = sum(1 for v in self.hits.values() if v)
        cocotb.log.info("coverage this run: %d of %d bins" % (hit, len(self.hits)))


class Checker:
    def __init__(self, dut, max_report=10):
        self.dut = dut
        self.errors = 0
        self.checks = 0
        self.max_report = max_report

    def check(self, what, got, exp):
        self.checks += 1
        if got != exp:
            self.errors += 1
            if self.errors <= self.max_report:
                self.dut._log.error("MISMATCH %s: got %s expected %s" % (what, fmtv(got), fmtv(exp)))
            return False
        return True

    def finish(self):
        self.dut._log.info("checks=%d errors=%d" % (self.checks, self.errors))
        assert self.errors == 0, "%d mismatches" % self.errors


def fmtv(v):
    return hex(v) if isinstance(v, int) and v >= 0 else str(v)


async def setup(dut, period_ns=10, reset_cycles=5):
    random.seed(seed())
    cocotb.start_soon(Clock(dut.clk, period_ns, unit="ns").start())
    dut.rst_n.value = 0
    await ClockCycles(dut.clk, reset_cycles)
    await FallingEdge(dut.clk)
    dut.rst_n.value = 1


class EventWave:
    """Text waveform for slow protocol pins: one row each time any listed signal changes.

    signals: list of (label, function returning an int). Sampled every `step_ns`.
    """

    def __init__(self, signals, step_ns=10, limit=4000):
        self.signals = signals
        self.step = step_ns
        self.limit = limit
        self.rows = []
        self.task = None

    async def run(self):
        from cocotb.triggers import Timer
        from cocotb.utils import get_sim_time
        last = None
        while True:
            vals = [f() for _, f in self.signals]
            if vals != last and len(self.rows) < self.limit:
                self.rows.append([str(int(get_sim_time("ns")))] + [str(v) for v in vals])
                last = vals
            await Timer(self.step, unit="ns")

    def start(self):
        self.task = cocotb.start_soon(self.run())

    def write(self, name=None):
        name = name or test_name()
        head = ["time_ns"] + [l for l, _ in self.signals]
        widths = [max(len(head[i]), max((len(r[i]) for r in self.rows), default=0)) for i in range(len(head))]
        with open(os.path.join(log_dir(), name + "_wave.txt"), "w") as f:
            f.write("# event waveform: one row whenever a listed pin changes (time in ns)\n")
            f.write(" | ".join(h.rjust(w) for h, w in zip(head, widths)) + "\n")
            f.write("-+-".join("-" * w for w in widths) + "\n")
            for r in self.rows:
                f.write(" | ".join(c.rjust(w) for c, w in zip(r, widths)) + "\n")
