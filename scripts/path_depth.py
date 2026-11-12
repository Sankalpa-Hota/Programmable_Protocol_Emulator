"""Logic depth from the instruction input to every flip-flop, per register, for mapped engine netlists.

The engine's critical paths start at the SRAM output (the `instr` port) and end at flip-flops in the
same clock cycle. Without a timing engine on hand, the number of cells on the longest instr-to-flop
path (levels) is a good relative measure for comparing RTL versions mapped with the same script.

Usage:
  python3 scripts/path_depth.py <liberty> <name>=<mapped.v> [<name>=<mapped.v> ...]
The mapped netlists come from Yosys (synth -flatten; dfflibmap; abc -liberty; write_verilog -noattr).
"""
import collections
import re
import sys

KEYS = ["u_rxf.mem", "isr", "osr", "pins_dir", "pins_out_r", "rcnt", "cbuf", "rbuf", "crc", "pc", "x", "y"]


def output_pins(lib_text):
    outs = collections.defaultdict(set)
    for cm in re.finditer(r'cell\s*\(\s*"?(\w+)"?\s*\)\s*\{', lib_text):
        start = cm.end()
        depth, i = 1, start
        while depth:
            depth += (lib_text[i] == "{") - (lib_text[i] == "}")
            i += 1
        for pm in re.finditer(r'pin\s*\(\s*"?(\w+)"?\s*\)\s*\{[^{}]*?direction\s*:\s*"?output', lib_text[start:i]):
            outs[cm.group(1)].add(pm.group(1))
    return outs


def depth_per_register(netlist_text, outs):
    driver = {}
    flops = []
    for m in re.finditer(r"\n\s*(sg13cmos5l_\w+)\s+(\S+)\s*\((.*?)\);", netlist_text, re.S):
        cell, _, body = m.groups()
        pins = {p: n.strip() for p, n in re.findall(r"\.(\w+)\(([^()]*)\)", body)}
        ins = [n for p, n in pins.items() if p not in outs[cell]]
        for p, n in pins.items():
            if p in outs[cell]:
                driver[n] = (cell, ins)
        if "df" in cell:
            flops.append((pins.get("Q", ""), pins.get("D", "")))

    memo = {}

    def level(net):
        if net in memo:
            return memo[net]
        d = driver.get(net)
        result = None
        if d is None:
            result = 0 if net.startswith("instr") else None
        elif "df" not in d[0]:
            levels = [v for v in (level(n) for n in d[1]) if v is not None]
            result = max(levels) + 1 if levels else None
        memo[net] = result
        return result

    per_reg = collections.defaultdict(int)
    for q, d in flops:
        v = level(d)
        if v is not None:
            reg = re.sub(r"\s*\[\d+\]$", "", q.lstrip("\\").split(" ")[0])
            per_reg[reg] = max(per_reg[reg], v)
    return per_reg


def main():
    sys.setrecursionlimit(100000)
    outs = output_pins(open(sys.argv[1]).read())
    results = {}
    for arg in sys.argv[2:]:
        name, path = arg.split("=", 1)
        results[name] = depth_per_register(open(path).read(), outs)
    names = list(results)
    print(f"{'register':12s}" + "".join(f"{n:>10s}" for n in names))
    for k in KEYS:
        print(f"{k:12s}" + "".join(f"{results[n].get(k, 0):>10d}" for n in names))
    print(f"{'deepest':12s}" + "".join(f"{max(results[n].values()):>10d}" for n in names))


if __name__ == "__main__":
    main()
