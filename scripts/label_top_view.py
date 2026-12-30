"""Labelled top view of the layout (README picture).

Takes the top-view render of the final GDS and marks, from the real layout data:
  - the four program-memory SRAM macros (outlines from their placement in the GDS),
  - where each engine's logic and the host interface were placed: the die is cut into 20 um tiles and
    every tile is shaded with the group that owns most of the cells placed in it (cells are grouped by
    engine with the same net-voting as scripts/placement_analysis.py).

Usage: python3 scripts/label_top_view.py <final .def> <final .gds> <top-view .png> <out .png>
"""
import collections
import os
import sys

import gdstk
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Rectangle

sys.path.insert(0, os.path.dirname(__file__))
from placement_analysis import parse_def, label, HUB   # noqa: E402

def_file, gds_file, png_in, png_out = sys.argv[1:5]
die, dbu, comps, pins, nets = parse_def(def_file)
W, H = die[2] / dbu, die[3] / dbu
lab = label(comps, nets)

# SRAM macro outlines from the GDS
lib = gdstk.read_gds(gds_file)
top = lib.top_level()[0]
macros = []
for ref in top.references:
    name = ref.cell.name if hasattr(ref.cell, "name") else str(ref.cell)
    if name.startswith("RM_IHPSG13"):
        (x0, y0), (x1, y1) = ref.bounding_box()
        macros.append((x0, y0, x1 - x0, y1 - y0))
macros.sort()

# majority owner per tile
T = 20.0
tiles = collections.defaultdict(collections.Counter)
cent = collections.defaultdict(lambda: [0.0, 0.0, 0])
for c, g in lab.items():
    if c not in comps:
        continue
    _, x, y, _ = comps[c]
    tiles[(int(x // T), int(y // T))][g] += 1
    s = cent[g]
    s[0] += x; s[1] += y; s[2] += 1

img = plt.imread(png_in)
ih, iw = img.shape[0], img.shape[1]
sx, sy = iw / W, ih / H
fig = plt.figure(figsize=(iw / 100, ih / 100), dpi=100)
ax = fig.add_axes([0, 0, 1, 1])
ax.imshow(img)
ax.set_axis_off()
COL = {0: "#1f77b4", 1: "#d62728", 2: "#2ca02c", 3: "#9467bd", HUB: "#ff7f0e"}
NAME = {0: "Engine 0", 1: "Engine 1", 2: "Engine 2", 3: "Engine 3", HUB: "Host SPI interface"}
for (tx, ty), cnt in tiles.items():
    g, k = cnt.most_common(1)[0]
    if k < 3 or g not in COL:
        continue
    ax.add_patch(Rectangle((tx * T * sx, ih - (ty + 1) * T * sy), T * sx, T * sy, color=COL[g], alpha=0.28, lw=0))
for i, (x, y, w, h) in enumerate(macros):
    ax.add_patch(Rectangle((x * sx, ih - (y + h) * sy), w * sx, h * sy, fill=False, ec="white", lw=2.5))
    ax.text((x + w / 2) * sx, ih - (y + h / 2) * sy, "Program memory %d\n(256 x 16 SRAM)" % i, ha="center", va="center",
            fontsize=13, color="white", weight="bold")
for g, (sxx, syy, n) in cent.items():
    if g not in NAME or n < 50:
        continue
    cx, cy = sxx / n, syy / n
    ax.text(cx * sx, ih - cy * sy, NAME[g], ha="center", va="center", fontsize=16, weight="bold", color="black",
            bbox=dict(boxstyle="round,pad=0.3", fc="white", ec=COL[g], lw=2.5, alpha=0.92))
fig.savefig(png_out, dpi=100)
print("macros", len(macros), "groups", {NAME.get(g, g): n for g, (_, _, n) in cent.items()})
