"""Activity-based power model for the ppa-v2 gate set (doc 18, section 5.6).

Charges every flop and clock buffer only while its clock gate is open, every program-memory read
when its read enable is on, and compares with run 16 (every flop and buffer each cycle, every memory
reading). Gate groups and the buffers below each gate come from the ppa-v2-r3 final netlist
(scripts/clock_tree_analysis.py; reports/power/clock_gates_ppa-v2-r3.json). Energies are run 16's:
flop 0.0532 pJ, clock buffer 0.143 pJ (2.66 mW / (372 buffers x 50 MHz), all tree energy charged
to buffers), clock gate 0.05 pJ, SRAM read 11.0 pJ, combinational logic 0.28 mW (kept constant).

Usage: python3 scripts/power_model_v2.py <activity dir> [clock MHz]
"""
import collections
import glob
import json
import os
import sys

E_FF, E_BUF, E_ICG, E_READ, P_COMB = 0.0532, 0.143, 0.05, 11.0, 0.28
GROUPS = {"en_ins": (133, 54), "en_tmr": (38, 11), "en_crc": (53, 12), "en_txc": (30, 11),
          "en_rxc": (26, 7), "en_buf": (9, 4), "cfg": (153, 56)}        # per engine: (flops, buffers)
FIFO_WORD, CAPTURE = (16, 5), (16, 5)
UNGATED_FF, ROOT_BUF, N_ICG = 181, 117, 64
GATED_FF, GATED_BUF = 2344, 800


def model(act):
    n, c = act["cycles"], act["counts"]
    duty = lambda k: c.get(k, 0) / n
    pj = UNGATED_FF * E_FF + ROOT_BUF * E_BUF + N_ICG * E_ICG
    saved = collections.Counter()
    reads = 0.0
    for e in range(4):
        units = [(g, GROUPS[g], "e%d.%s" % (e, g)) for g in GROUPS]
        units += [("fifo words", FIFO_WORD, "e%d.%s.w%d" % (e, f, w)) for f in ("u_txf", "u_rxf") for w in range(4)]
        units += [("buffer capture", CAPTURE, "e%d.cap" % e)]
        for name, (ff, bf), key in units:
            full = ff * E_FF + bf * E_BUF
            pj += full * duty(key)
            saved[name] += full * (1 - duty(key))
        r = duty("e%d.imem_ren" % e)
        reads += r
        saved["SRAM reads"] += E_READ * (1 - r)
    return pj + reads * E_READ, saved


def main():
    d = sys.argv[1]
    f = (float(sys.argv[2]) if len(sys.argv) > 2 else 50.0) * 1e6
    mw = lambda pj: pj * f * 1e-9 + P_COMB
    base = 2429 * E_FF + 372 * E_BUF + 4 * E_READ
    share = collections.Counter()
    files = sorted(glob.glob(os.path.join(d, "*.json")))
    print("%-28s %8s %8s %7s" % ("workload", "run16", "ppa-v2", "saving"))
    for p in files:
        pj, saved = model(json.load(open(p)))
        total = sum(saved.values())
        for k, v in saved.items():
            share[k] += v / total / len(files)
        print("%-28s %7.2f %8.2f %6.1fx" % (os.path.basename(p)[5:-5], mw(base), mw(pj), base / pj if pj else 0))
    peak = (UNGATED_FF + GATED_FF) * E_FF + (ROOT_BUF + GATED_BUF) * E_BUF + N_ICG * E_ICG + 4 * E_READ
    print("peak, every gate open and every memory reading: %.2f mW (run 16: %.2f mW)" % (mw(peak), mw(base)))
    print("share of the saving by gate group (average over the workloads):")
    for k, v in share.most_common():
        print("  %-16s %5.1f%%" % (k, 100 * v))
    print("(mW at %.0f MHz)" % (f / 1e6))


if __name__ == "__main__":
    main()
