"""Clock-tree analysis of a final gate-level netlist (doc 18, section 5.4).

Follows the clock from the root net `clk` through buffers and inverters, through clock gates
(sg13cmos5l_lgcp_1, CLK -> GCLK), to the flip-flop clock pins, and reports:
  - buffers and flops before any clock gate (always clocked) and after one (clocked when enabled),
  - the deepest buffer chain to a flop,
  - per clock gate, the buffers and flops below it (written to <netlist>.icg.json).
Usage: python3 scripts/clock_tree_analysis.py <final netlist .v>
"""
import re, sys, collections
txt = open(sys.argv[1]).read()
inst_re = re.compile(r'^\s*(sg13\w+|RM_\w+)\s+(\S+)\s*\((.*?)\);', re.M | re.S)
pin_re = re.compile(r'\.(\w+)\(\s*([^()]*?)\s*\)')
sinks = collections.defaultdict(list)          # net -> [(cell, inst, pin)]
outs = {}                                      # inst -> (cell, {pin: net})
for m in inst_re.finditer(txt):
    cell, inst, body = m.groups()
    pins = dict(pin_re.findall(body))
    outs[inst] = (cell, pins)
    for p, n in pins.items():
        sinks[n].append((cell, inst, p))
OUTPIN = {"X", "Y", "GCLK"}
def kind(cell):
    if "lgcp" in cell: return "icg"
    if "dff" in cell or "dfr" in cell or "dl" in cell and "dly" not in cell: return "ff"
    if cell.startswith("RM_"): return "sram"
    if re.search(r"_(buf|inv|clkbuf|clkinv)", cell): return "buf"
    return "other"
stats = collections.Counter()
cells = collections.Counter()
seen = set()
stack = [("clk", "root", 0)]
maxdepth = collections.Counter()
while stack:
    net, region, depth = stack.pop()
    for cell, inst, pin in sinks.get(net, []):
        if (inst, pin) in seen: continue
        seen.add((inst, pin))
        k = kind(cell)
        if k == "buf" and pin == "A":
            stats[region + " buffers"] += 1
            cells[(region, cell)] += 1
            o = outs[inst][1]
            for op in OUTPIN:
                if op in o: stack.append((o[op], region, depth + 1))
        elif k == "icg" and pin == "CLK":
            stats["clock gates"] += 1
            stack.append((outs[inst][1]["GCLK"], "gated", depth + 1))
        elif k == "ff" and pin in ("CLK", "GATE", "GATE_N"):
            stats[region + " flops"] += 1
            maxdepth[region] = max(maxdepth[region], depth)
        elif k == "sram":
            stats[region + " sram clocks"] += 1
        elif pin in ("CLK",):
            stats[region + " other clock pins (" + cell + ")"] += 1
for k, v in sorted(stats.items()): print("%-40s %d" % (k, v))
print("max buffer levels to a flop:", dict(maxdepth))
area = {}

# buffers and flops below each clock gate
per = {}
for inst, (cell, pins) in outs.items():
    if "lgcp" not in cell: continue
    nb = nf = 0
    st = [pins["GCLK"]]; vis = set()
    while st:
        n = st.pop()
        for c, i, p in sinks.get(n, []):
            if (i, p) in vis: continue
            vis.add((i, p))
            k = kind(c)
            if k == "buf" and p == "A":
                nb += 1
                for op in OUTPIN:
                    if op in outs[i][1]: st.append(outs[i][1][op])
            elif k == "ff":
                nf += 1
    per[inst] = (nb, nf)
import json
json.dump(per, open(sys.argv[1] + ".icg.json", "w"), indent=0)
names = sorted(per)
print(len(names), "gates; examples:", names[:3], names[-2:])
