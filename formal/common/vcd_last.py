#!/usr/bin/env python3
"""Print the values of chosen signals at every step of a counterexample VCD (smtbmc output)."""
import re, sys
vcd, names = sys.argv[1], sys.argv[2:]
txt = open(vcd).read()
ids = {}
scope = []
for line in txt.split("\n"):
    m = re.match(r"\$scope \S+ (\S+)", line)
    if m: scope.append(m.group(1))
    if line.startswith("$upscope"): scope.pop()
    m = re.match(r"\$var \S+ \d+ (\S+) (\S+)", line)
    if m and m.group(2) in names and m.group(2) not in ids:
        ids[m.group(2)] = m.group(1)
vals = {n: "?" for n in names}
rows = []
t = None
for line in txt.split("\n"):
    if line.startswith("#"):
        if t is not None: rows.append((t, dict(vals)))
        t = int(line[1:])
        continue
    m = re.match(r"b([01xz]+) (\S+)", line) or re.match(r"([01xz])(\S+)", line)
    if m:
        for n, i in ids.items():
            if i == m.group(2): vals[n] = m.group(1)
if t is not None: rows.append((t, dict(vals)))
for t, v in rows:
    print(t, " ".join("%s=%s" % (n, int(v[n], 2) if set(v[n]) <= {"0","1"} else v[n]) for n in names))
