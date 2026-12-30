"""3D view of a window of the final GDS (README picture): every polygon of the active, poly, contact,
Metal1-4 and via layers inside the window is extruded to its layer height (heights exaggerated).

Usage: python3 scripts/gds_3d_view.py <chip.gds> <out.png> <x0> <y0> <width> <height> <elevation> <azimuth> [z scale]
README picture: ... 700 300 22 12 28 -58 2.4 (um), from the tt_submission artifact of the design of record."""
import sys, gdstk, numpy as np
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt
from mpl_toolkits.mplot3d.art3d import Poly3DCollection
gds, out, x0, y0, w, h = sys.argv[1], sys.argv[2], *map(float, sys.argv[3:7])
elev, azim = float(sys.argv[7]), float(sys.argv[8])
# IHP layer: (z bottom, z top, colour, alpha) - heights exaggerated for viewing
L = {(1,0):(0.00,0.05,'#7fbf7f',1.0), (5,0):(0.05,0.25,'#d9534f',1.0), (6,0):(0.25,0.55,'#555555',1.0),
     (8,0):(0.55,0.85,'#4f81bd',0.95), (19,0):(0.85,1.15,'#333333',1.0), (10,0):(1.15,1.45,'#8064a2',0.9),
     (29,0):(1.45,1.75,'#333333',1.0), (30,0):(1.75,2.05,'#9bbb59',0.9), (49,0):(2.05,2.35,'#333333',1.0),
     (50,0):(2.35,2.75,'#f79646',0.85)}
lib = gdstk.read_gds(gds); top = lib.top_level()[0]
win = gdstk.rectangle((x0, y0), (x0 + w, y0 + h))
polys = []
for p in top.polygons:
    if (p.layer, p.datatype) in L: polys.append(p)
for ref in top.references:
    bb = ref.bounding_box()
    if bb is None or bb[1][0] < x0 or bb[0][0] > x0 + w or bb[1][1] < y0 or bb[0][1] > y0 + h: continue
    for p in ref.get_polygons():
        if (p.layer, p.datatype) in L: polys.append(p)
for path in top.paths:
    for p in path.to_polygons():
        if (p.layer, p.datatype) in L: polys.append(p)
faces = {k: [] for k in L}
n = 0
for p in polys:
    clip = gdstk.boolean(p, win, "and", layer=p.layer, datatype=p.datatype)
    for q in clip:
        z0, z1, c, a = L[(q.layer, q.datatype)]
        pts = q.points
        if len(pts) < 3: continue
        bot = [(x, y, z0) for x, y in pts]; tp = [(x, y, z1) for x, y in pts]
        faces[(q.layer, q.datatype)].append(tp)
        for i in range(len(pts)):
            a1, b1 = pts[i], pts[(i + 1) % len(pts)]
            faces[(q.layer, q.datatype)].append([(a1[0], a1[1], z0), (b1[0], b1[1], z0), (b1[0], b1[1], z1), (a1[0], a1[1], z1)])
        n += 1
fig = plt.figure(figsize=(16, 9), dpi=110); ax = fig.add_subplot(111, projection="3d")
for k in sorted(L, key=lambda k: L[k][0]):
    if faces[k]:
        z0, z1, c, a = L[k]
        ax.add_collection3d(Poly3DCollection(faces[k], facecolor=c, edgecolor=(0, 0, 0, 0.15), linewidths=0.2, alpha=a), autolim=False)
ax.set_xlim(x0, x0 + w); ax.set_ylim(y0, y0 + h); ax.set_zlim(0, 3.2)
ax.set_box_aspect((w, h, 3.2 * float(sys.argv[9]) if len(sys.argv) > 9 else 6))
ax.view_init(elev=elev, azim=azim); ax.set_axis_off()
from matplotlib.patches import Patch
names = {(1,0):"active", (5,0):"poly gate", (6,0):"contact", (8,0):"Metal1", (10,0):"Metal2 (vertical)", (30,0):"Metal3 (horizontal)", (50,0):"Metal4 (vertical)", (19,0):"vias"}
ax.legend(handles=[Patch(facecolor=L[k][2], label=v) for k, v in names.items()], loc="upper left", fontsize=13, frameon=False)
plt.subplots_adjust(0, 0, 1, 1); fig.savefig(out, facecolor="white", bbox_inches="tight", pad_inches=0.1); print("polygons", n)
