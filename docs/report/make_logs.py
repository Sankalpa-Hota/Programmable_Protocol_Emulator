#!/usr/bin/env python3
"""Snapshots of the raw reports in results/ as figures: every line is copied from the file, "[...]" marks lines left out."""
import sys, pathlib, re, html, subprocess, tempfile
from concurrent.futures import ThreadPoolExecutor
H = pathlib.Path(__file__).resolve().parent; R = H.parents[1] / "results"
CH = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
def rd(f): return (R / f).read_text().splitlines()
def pick(f, *rng):
    """rng: (first, last) line numbers from 1, or regular expressions (all lines that match)."""
    L, keep = rd(f), set()
    for r in rng:
        if isinstance(r, tuple): keep |= set(range(r[0] - 1, min(r[1], len(L))))
        else: keep |= {i for i, l in enumerate(L) if re.search(r, l)}
    out, last = [], -1
    for i in sorted(keep):
        if i != last + 1: out.append("[...]")
        out.append(L[i].rstrip()); last = i
    if last < len(L) - 1 and any(l.strip() for l in L[last + 1:]): out.append("[...]")
    return out
def cols(L, n):
    k = -(-len(L) // n); c = [L[i * k:(i + 1) * k] for i in range(n)]; w = [max(map(len, x)) + 3 for x in c]
    return ["".join((x[i] if i < len(x) else "").ljust(w[j]) for j, x in enumerate(c)).rstrip() for i in range(k)]
sl, fa, ty = "sta/nom_slow_1p08V_125C/", "sta/nom_fast_1p32V_m40C/", "sta/nom_typ_1p20V_25C/"
def sta():
    keep = []
    for l in rd("sta/summary.rpt"):
        c = [x.strip() for x in re.split("[│┃]", l)[1:-1]]
        if len(c) == 13: keep.append([c[i] for i in (0, 1, 3, 4, 6, 8, 9, 11, 12)])
    h = ["Corner/Group", "Hold WS", "Hold TNS", "Hold Vios", "Setup WS", "Setup TNS", "Setup Vios", "Max Cap", "Max Slew"]
    rows = [r for r in keep if re.match("Overall|nom_", r[0])]
    return ["  ".join(x.ljust(20 if i == 0 else 10) for i, x in enumerate(r)).rstrip() for r in [h] + rows]
S = {
 "sim": ("results/sim/summary.txt", pick("sim/summary.txt", (1, 99))),
 "flex": ("results/sim/flex.txt", cols([l.replace(": pass", "") for l in rd("sim/flex.txt") if l.startswith("pass")], 2) + [rd("sim/flex.txt")[-1]]),
 "bugs": ("results/sim/03_engine_bugs.txt", [l.strip() for l in pick("sim/03_engine_bugs.txt", "CAUGHT")]),
 "uvm": ("results/uvm/05_engine/regress.txt (seed 1 of every test)", [l for l in rd("uvm/05_engine/regress.txt") if "_s1.log" in l or "merged" in l]),
 "cov": ("results/uvm/05_engine/code_coverage.txt", pick("uvm/05_engine/code_coverage.txt", (1, 7))),
 "gls": ("results/gls/07_system/regress.txt", pick("gls/07_system/regress.txt", (1, 40))),
 "formal": ("results/formal/07_engine/engine_prove.log", pick("formal/07_engine/engine_prove.log", (1, 60))),
 "sta": ("results/sta/summary.rpt (reg-to-reg columns left out)", sta()),
 "path": ("results/" + sl + "max_top10.rpt", pick(sl + "max_top10.rpt", (6, 13), (44, 47), (221, 229))),
 "power": ("results/" + ty + "power.rpt", pick(ty + "power.rpt", (1, 99))),
 "model": ("results/power/power_model_final.txt", cols(pick("power/power_model_final.txt", (1, 99)), 2)),
 "route": ("results/pnr/detailed_routing_violations.txt, global_routing_congestion.txt", pick("pnr/detailed_routing_violations.txt", (1, 9)) + [""] + pick("pnr/global_routing_congestion.txt", (1, 99))),
 "lvs": ("results/pnr/lvs.rpt", pick("pnr/lvs.rpt", "^Cell pin lists are eq.*", "Device classes tt_um", "Final result")[-4:]),
 "precheck": ("results/precheck/results.md", pick("precheck/results.md", (1, 14))),
 "gl": ("results/gl/results.xml", [re.sub(r' file=".*?" lineno="\d+"', "", l) for l in rd("gl/results.xml")]),
}
CSS = "*{margin:0}body{padding:4px;background:#fff}pre{font:11px/1.32 Menlo,monospace;color:#111;white-space:pre}.h{font:10px Menlo,monospace;background:#e4e4e4;color:#333;padding:3px 6px;margin-bottom:4px;display:block}"
def one(n):
    t, L = S[n]; w = max(max(map(len, L)), len(t) + 2) * 6.63 + 16; h = len(L) * 14.6 + 40
    with tempfile.TemporaryDirectory() as d:
        p = pathlib.Path(d) / "a.html"
        p.write_text(f"<!doctype html><meta charset=utf-8><style>@page{{size:{w}px {h}px;margin:0}}{CSS}</style><span class=h>{html.escape(t)}</span><pre>{html.escape(chr(10).join(L))}</pre>")
        subprocess.run([CH, "--headless", "--disable-gpu", f"--user-data-dir={d}/p", "--no-pdf-header-footer", f"--print-to-pdf={H}/fig/log_{n}.pdf", p.as_uri()], capture_output=True, timeout=60)
with ThreadPoolExecutor(5) as ex: list(ex.map(one, sys.argv[1:] or S))
