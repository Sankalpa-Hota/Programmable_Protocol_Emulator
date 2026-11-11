"""Merge the per-run coverage files (*.cov) of one bench and list unhit bins."""
import glob
import json
import os
import sys

d = sys.argv[1] if len(sys.argv) > 1 else "logs"
total = {}
for f in glob.glob(os.path.join(d, "*.cov")):
    if os.path.basename(f).startswith("bug_"):
        continue
    for k, v in json.load(open(f)).items():
        total[k] = total.get(k, 0) + v
if not total:
    print("no coverage files")
    sys.exit(0)
hit = [k for k, v in total.items() if v]
print("merged functional coverage = %.1f%% (%d/%d bins)" % (100.0 * len(hit) / len(total), len(hit), len(total)))
for k, v in sorted(total.items()):
    if not v:
        print("  UNHIT", k)
