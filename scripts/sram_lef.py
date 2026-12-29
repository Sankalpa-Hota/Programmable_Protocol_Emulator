#!/usr/bin/env python3
"""Makes src/RM_IHPSG13_1P_256x16_c2_bm_bist.pnr.lef from the PDK's LEF: python3 scripts/sram_lef.py PDK.lef > OUT.lef

Between the VDD! and the VDDARRAY! pins of a column (y 38.8 to 45.5 um) the PDK's LEF has Metal4 obstructions, but the
GDS of the macro has no Metal4 there. Our power stripes cross this gap, because both pins belong to VPWR, and OpenROAD
(since LibreLane 3.1.0) reports each crossing as a short. This removes those boxes and changes nothing else."""
import sys

layer, obs, n = None, False, 0
print("# Modified: 16 Metal4 obstructions without metal in the macro removed, see scripts/sram_lef.py")
for ln in open(sys.argv[1]):
    t = ln.split()
    obs = obs or t[:1] == ["OBS"]
    if t[:1] == ["LAYER"]:
        layer = t[1]
    if obs and layer == "Metal4" and t[:1] == ["RECT"] and t[2] == "39.085" and t[4] == "45.205":
        n += 1
        continue
    sys.stdout.write(ln)
print("%d boxes removed" % n, file=sys.stderr)
