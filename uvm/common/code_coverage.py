#!/usr/bin/env python3
"""Merge Verilator code coverage of all runs in a bench's logs/ folder and report it per RTL file.

Writes logs/code_coverage.txt (line, branch and toggle coverage per file in src/) and logs/code_cov_annotated/
(the RTL with every counted point marked; points never hit are flagged by verilator_coverage).
Usage: code_coverage.py <logs dir> <repo root>
"""
import collections
import glob
import os
import re
import subprocess
import sys

logdir, root = sys.argv[1], os.path.abspath(sys.argv[2])
dats = sorted(glob.glob(os.path.join(logdir, "*.cov.dat")))
merged = os.path.join(logdir, "code_coverage_merged.dat")
subprocess.run(["verilator_coverage", "--write", merged] + dats, check=True, capture_output=True)
ann = os.path.join(logdir, "code_cov_annotated")
subprocess.run(["verilator_coverage", "--annotate", ann, "--annotate-min", "1", merged], capture_output=True)
# each record: C '\x01f\x02<file>\x01l\x02<line>...\x01page\x02v_<kind>/...' <count>
stats = collections.defaultdict(lambda: collections.Counter())
missed = []                       # line and branch points that no run reached
for line in open(merged, errors="ignore"):
    if not line.startswith("C '"):
        continue
    body, count = line[3:].rsplit("' ", 1)
    f = re.search(r"\x01f\x02([^\x01]*)", body)
    pg = re.search(r"\x01page\x02v_([a-z]+)", body)
    if not f or not pg:
        continue
    fname = f.group(1)
    if "/src/" not in fname and not fname.startswith("src/"):
        continue
    kind = pg.group(1)            # line, branch, toggle, user
    key = os.path.basename(fname)
    stats[key][kind + "_total"] += 1
    if int(count) > 0:
        stats[key][kind + "_hit"] += 1
    elif kind in ("line", "branch"):
        ln = int(re.search(r"\x01l\x02(\d+)", body).group(1))
        what = re.search(r"\x01o\x02([^\x01']*)", body)
        text = open(os.path.join(root, "src", key)).read().splitlines()[ln - 1].strip()
        missed.append((key, ln, kind, what.group(1) if what else "", text))
out = ["code coverage of the RTL (merged over all runs of this bench)",
       "%-22s %18s %18s %18s" % ("file", "line", "branch", "toggle")]
tot = collections.Counter()
for key in sorted(stats):
    s = stats[key]
    cells = []
    for kind in ("line", "branch", "toggle"):
        t, h = s[kind + "_total"], s[kind + "_hit"]
        tot[kind + "_total"] += t; tot[kind + "_hit"] += h
        cells.append("%5.1f%% (%d/%d)" % (100.0 * h / t, h, t) if t else "-")
    out.append("%-22s %18s %18s %18s" % (key, *cells))
cells = []
for kind in ("line", "branch", "toggle"):
    t, h = tot[kind + "_total"], tot[kind + "_hit"]
    cells.append("%5.1f%% (%d/%d)" % (100.0 * h / t, h, t) if t else "-")
out.append("%-22s %18s %18s %18s" % ("all RTL", *cells))
if missed:
    out += ["", "line and branch points that were never reached (%d)" % len(missed)]
    out += ["%s:%d  %s %s  | %s" % m for m in sorted(missed)]
text = "\n".join(out) + "\n"
text = text.replace(root, ".")
open(os.path.join(logdir, "code_coverage.txt"), "w").write(text)
for f in glob.glob(os.path.join(ann, "*")):
    if not os.path.basename(f).startswith("pemu_") and os.path.basename(f) != "project.v":
        os.remove(f)                  # keep the RTL only
        continue
    t = open(f, errors="ignore").read().replace(root, ".")
    open(f, "w").write(t)
os.remove(merged)
for d in dats:
    os.remove(d)                      # raw per-run data holds absolute paths
print(text, end="")
