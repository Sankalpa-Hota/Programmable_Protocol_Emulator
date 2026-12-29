"""Activity monitor for the power model (docs 18 PPA improvement program).

Counts, at every rising clock edge, which clock-gate enables are 1 and which program memories
read. One trace of the gated design gives the activity of every variant: the baseline clocks
every flop and reads every memory each cycle; the gated variants only what the enables allow.
Enabled with PEMU_ACTIVITY=<file.json> in the environment; the counts are written at the end.
"""
import json
import os

import cocotb
from cocotb.triggers import RisingEdge

ENGINE_GATES = ["en_ins", "en_tmr", "en_crc", "en_txc", "en_rxc", "en_buf", "en_pin"]


def _val(h):
    try:
        return int(h.value)
    except ValueError:
        return 1                    # X or Z: count as enabled (pessimistic)


class ActivityMonitor:
    def __init__(self, dut, path):
        self.dut, self.path = dut, path
        self.cycles = 0
        self.counts = {}
        self.handles = []
        for e in range(4):
            sl = dut.eng[e].u_slice
            eng = sl.u_eng
            for g in ENGINE_GATES:
                self.handles.append((f"e{e}.{g}", getattr(eng, g)))
            self.handles.append((f"e{e}.cfg", sl.en_cfg))
            for f in ("u_txf", "u_rxf"):
                for w in range(4):
                    self.handles.append((f"e{e}.{f}.w{w}", getattr(eng, f).g_word[w].en_w))
            self.handles.append((f"e{e}.imem_ren", ("ren", e)))
            self.handles.append((f"e{e}.cap", ("lend_q", e)))       # capture register of memory e (open while lent)
        for name, _ in self.handles:
            self.counts[name] = 0
        cocotb.start_soon(self._run())

    async def _run(self):
        clk = self.dut.clk
        while True:
            await RisingEdge(clk)
            self.cycles += 1
            vec = {"ren": _val(self.dut.imem_ren), "lend_q": _val(self.dut.lend_q)}
            for name, h in self.handles:
                if isinstance(h, tuple):
                    self.counts[name] += (vec[h[0]] >> h[1]) & 1
                else:
                    self.counts[name] += _val(h)

    def write(self):
        os.makedirs(os.path.dirname(self.path) or ".", exist_ok=True)
        with open(self.path, "w") as f:
            json.dump({"cycles": self.cycles, "counts": self.counts}, f, indent=1)


def maybe_start(dut, name):
    path = os.environ.get("PEMU_ACTIVITY")
    if not path:
        return None
    return ActivityMonitor(dut, os.path.join(path, name + ".json"))
