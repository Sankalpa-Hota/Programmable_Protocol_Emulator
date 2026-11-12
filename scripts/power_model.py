"""Activity-based power model (docs 18 PPA improvement program, section 4).

Reads the activity files written by the testbenches with PEMU_ACTIVITY=<dir> (tb/common/activity.py)
and computes, for the same traffic, the power of four variants of the chip:

  baseline : every flip-flop clocked in every cycle, every program memory reads every cycle (run 16)
  cg       : clock gates on the engine register groups, configuration registers and FIFO words
  sram     : program memories read only when the engine's PC can change or the host uses them
  cg+sram  : both

Energy per event (see doc 18 for the sources):
  flip-flop clocked for one cycle      0.0532 pJ   (run 16: 6.46 mW / (2,429 flops x 50 MHz))
  clock-tree share per clocked sink     0.0219 pJ   (run 16: 2.66 mW / (2,429 x 50 MHz))
  clock gate's own clock pin            0.05 pJ     (library, rounded up)
  program-memory read                   11.0 pJ     (SRAM characterisation)
  combinational logic                   0.28 mW     (run 16, kept constant: gating only lowers it)

Usage: python3 scripts/power_model.py <activity dir> [clock MHz]
"""
import glob
import json
import os
import sys

E_FF, E_TREE, E_ICG, E_READ = 0.0532, 0.0219, 0.05, 11.0      # pJ
P_COMB_MW = 0.28
BASE_FLOPS = 2429                                              # run 16
UNGATED = 173                                                  # flops on the plain clock in the gated design
ENGINE_GROUPS = {"en_ins": 133, "en_tmr": 38, "en_crc": 53, "en_txc": 30, "en_rxc": 26}
CFG_BITS = [16, 12, 10, 9, 16, 8, 8, 14, 16, 16, 16, 12]       # per configuration register (cfg0..cfg11)
N_ICG = 100


def power(act, f_mhz):
    n = act["cycles"]
    c = act["counts"]
    duty = {k: v / n for k, v in c.items()}
    gated_flop_cycles = 0.0
    for e in range(4):
        for g, bits in ENGINE_GROUPS.items():
            gated_flop_cycles += bits * duty[f"e{e}.{g}"]
        for k, bits in enumerate(CFG_BITS):
            gated_flop_cycles += bits * duty[f"e{e}.cfg{k}"]
        for fifo in ("u_txf", "u_rxf"):
            for w in range(4):
                gated_flop_cycles += 16 * duty[f"e{e}.{fifo}.w{w}"]
    reads = sum(duty[f"e{e}.imem_ren"] for e in range(4))
    f = f_mhz * 1e6
    flops_all = BASE_FLOPS * (E_FF + E_TREE)                                   # pJ per cycle
    flops_cg = (UNGATED + gated_flop_cycles) * (E_FF + E_TREE) + N_ICG * (E_ICG + E_TREE)
    read_all, read_g = 4 * E_READ, reads * E_READ
    mw = lambda pj: pj * f * 1e-9 + P_COMB_MW                                  # pJ/cycle x Hz -> mW
    return {"baseline": mw(flops_all + read_all), "cg": mw(flops_cg + read_all),
            "sram": mw(flops_all + read_g), "cg+sram": mw(flops_cg + read_g),
            "clocked flops per cycle (cg)": UNGATED + gated_flop_cycles, "memory reads per cycle": reads}


def main():
    d = sys.argv[1]
    f_mhz = float(sys.argv[2]) if len(sys.argv) > 2 else 50.0
    rows = []
    for p in sorted(glob.glob(os.path.join(d, "*.json"))):
        act = json.load(open(p))
        rows.append((os.path.basename(p)[:-5], power(act, f_mhz)))
    print(f"{'workload':34s} {'baseline':>9s} {'cg':>7s} {'sram':>7s} {'cg+sram':>8s}  {'ratio':>6s}  clocked flops  reads/cycle")
    for name, r in rows:
        print(f"{name:34s} {r['baseline']:8.2f}  {r['cg']:6.2f}  {r['sram']:6.2f}  {r['cg+sram']:7.2f}  "
              f"{r['baseline'] / r['cg+sram']:5.1f}x  {r['clocked flops per cycle (cg)']:13.0f}  {r['memory reads per cycle']:6.2f}")
    print("(mW at %.0f MHz; ratio = baseline / cg+sram)" % f_mhz)


if __name__ == "__main__":
    main()
