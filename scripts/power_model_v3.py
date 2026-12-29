"""Activity-based power model of the final chip (doc 14, section 15).

The clock tree comes from the routed netlist: scripts/clock_tree_analysis.py writes, for every clock gate,
the buffers and flip-flops below it. A flip-flop or buffer is charged only in the clocks in which its gate
is open, a program memory only in the clocks in which it reads. The gate activity comes from the system
tests (PEMU_ACTIVITY, tb/common/activity.py).

Energy per clock, typical corner: flip-flop 0.0532 pJ, clock buffer 0.143 pJ and clock gate 0.05 pJ (doc 18);
memory read 14.19 pJ (liberty file of the 256x16 macro). Combinational logic 0.47 mW, from the flow's report.
The reference is the same chip with every gate open and every memory reading.

usage: python3 scripts/power_model_v3.py <clock gates .json> <root buffers> <root flops> <activity dir> [MHz]
"""
import collections
import glob
import json
import os
import re
import sys

E_FF, E_BUF, E_ICG, E_READ, P_COMB = 0.0532, 0.143, 0.05, 14.19, 0.47


def activity_name(gate):
    """Clock gate instance in the netlist -> name of its enable in the activity file, and its group."""
    g = gate.replace("\\", "")
    m = re.match(r"g_bcap\[(\d)\]", g)
    if m:
        return "e%s.cap" % m.group(1), "buffer capture"
    e = re.match(r"eng\[(\d)\]", g).group(1)
    m = re.search(r"(u_[tr]xf)\.g_word\[(\d)\]", g)
    if m:
        return "e%s.%s.w%s" % (e, m.group(1), m.group(2)), "fifo words"
    n = re.search(r"u_cg_(\w+)\.u_icg", g).group(1)
    return ("e%s.cfg" % e, "cfg") if n == "cfg" else ("e%s.en_%s" % (e, n), "en_" + n)


def main():
    tree = json.load(open(sys.argv[1]))
    root_buf, root_ff = int(sys.argv[2]), int(sys.argv[3])
    f = (float(sys.argv[5]) if len(sys.argv) > 5 else 50.0) * 1e6
    mw = lambda pj: pj * f * 1e-9 + P_COMB
    always = root_ff * E_FF + root_buf * E_BUF + len(tree) * E_ICG
    units = [(*activity_name(g), ff * E_FF + bf * E_BUF) for g, (bf, ff) in tree.items()]
    full = always + sum(u[2] for u in units) + 4 * E_READ
    saved = collections.Counter()
    print("%-28s %8s %8s" % ("workload", "mW", "saving"))
    files = sorted(glob.glob(os.path.join(sys.argv[4], "*.json")))
    for p in files:
        act = json.load(open(p))
        n, c = act["cycles"], act["counts"]
        pj = always
        for name, group, e in units:
            d = c[name] / n                          # a gate without a record is an error, not a zero
            pj += e * d
            saved[group] += e * (1 - d) / len(files)
        for k in range(4):
            d = c["e%d.imem_ren" % k] / n
            pj += E_READ * d
            saved["memory reads"] += E_READ * (1 - d) / len(files)
        print("%-28s %8.2f %7.1fx" % (os.path.basename(p)[5:-5], mw(pj), mw(full) / mw(pj)))
    print("every gate open, every memory reading: %.2f mW" % mw(full))
    print("share of the saving, average over the workloads:")
    for k, v in saved.most_common():
        print("  %-16s %5.1f%%" % (k, 100 * v / sum(saved.values())))
    print("(at %.0f MHz)" % (f / 1e6))


if __name__ == "__main__":
    main()
