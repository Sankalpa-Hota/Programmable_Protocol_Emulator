"""Netlist and placement analysis for floorplan decisions (14 PPA and physical design, section 13).

Reads a placed DEF from the flow and reports, before any routing:

  1. Cluster connectivity: which engine each cell belongs to (same labelling as odb_engine_regions.py:
     RTL net names seed the labels, majority vote spreads them), and how many nets join each pair of
     clusters (engines, the top-level hub, the chip pins). This is the "block connectivity matrix" of
     dataflow-driven floorplanning.
  2. Wire length (half-perimeter, HPWL) per net class, split into horizontal and vertical parts.
  3. RUDY routing demand (Rectangular Uniform wire DensitY): every net's HPWL spread uniformly over its
     bounding box, horizontal and vertical separately, on a grid of tiles, compared with the track
     capacity of the layers in that direction (Metal3 horizontal; Metal2 and Metal4 vertical) after the
     global router's capacity derate.
  4. Cut-line demand: horizontal tracks needed across every vertical cut line of the core (the classic
     bisection estimate), against the Metal3 tracks available.
  5. Rent's rule from the placement: square windows of several sizes; G = cells inside, T = nets with
     pins both inside and outside; the slope of log T against log G is the Rent exponent p.

Usage:
  python3 scripts/placement_analysis.py <placed.def> [--derate 0.30] [--move-hub X,Y] [--tile 20]
--move-hub models moving the top-level hub cells to (X, Y) um (a what-if without a new flow run).
"""
import argparse
import collections
import math
import re

ENG_RE = re.compile(r"eng\\?\[(\d)\\?\]")
IMEM_RE = re.compile(r"(?<![A-Za-z0-9_])imem(\d)")
TOP_RE = re.compile(r"(?<![A-Za-z0-9_])(u_host|u_sync)\.")
HUB = 4
NAMES = {0: "eng0", 1: "eng1", 2: "eng2", 3: "eng3", HUB: "hub", None: "other", "pins": "pins"}


def seed(name):
    for rx in (ENG_RE, IMEM_RE):
        m = rx.search(name)
        if m:
            return int(m.group(1))
    return HUB if TOP_RE.search(name) else None


def parse_def(path):
    text = open(path).read()
    dbu = int(re.search(r"UNITS DISTANCE MICRONS (\d+)", text).group(1))
    die = [int(v) for v in re.search(r"DIEAREA \( (\d+) (\d+) \) \( (\d+) (\d+) \)", text).groups()]
    comps = {}
    sec = text[text.index("\nCOMPONENTS"):text.index("END COMPONENTS")]
    for m in re.finditer(r"- (\S+) (\S+)((?:(?!;).)*?)\+ (PLACED|FIXED) \( (-?\d+) (-?\d+) \)", sec, re.S):
        comps[m.group(1)] = (m.group(2), int(m.group(5)) / dbu, int(m.group(6)) / dbu, m.group(4))
    pins = {}
    sec = text[text.index("\nPINS"):text.index("END PINS")]
    for m in re.finditer(r"- (\S+) \+ NET.*?\+ (?:PLACED|FIXED) \( (-?\d+) (-?\d+) \)", sec, re.S):
        pins[m.group(1)] = (int(m.group(2)) / dbu, int(m.group(3)) / dbu)
    nets = {}
    sec = text[text.index("\nNETS"):text.index("END NETS")]
    for m in re.finditer(r"- (\S+)(.*?);", sec, re.S):
        conns = re.findall(r"\( (\S+) (\S+) \)", m.group(2))
        nets[m.group(1)] = [(c, p) for c, p in conns]
    return die, dbu, comps, pins, nets


def label(comps, nets, share=0.75, max_fanout=40):
    cell_nets = collections.defaultdict(list)
    for n, conns in nets.items():
        for c, _ in conns:
            if c in comps and not comps[c][0].startswith(("sg13cmos5l_fill", "sg13cmos5l_decap", "RM_")):
                cell_nets[c].append(n)
    ok = {n: len(c) <= max_fanout for n, c in nets.items()}
    net_lab = {n: seed(n) for n in nets}
    seeded = {n: net_lab[n] is not None for n in nets}
    cell_lab = {}
    for _ in range(30):
        changed = 0
        for c, ns in cell_nets.items():
            votes = collections.Counter(net_lab[n] for n in ns if ok[n] and net_lab[n] is not None)
            if votes:
                lab, k = votes.most_common(1)[0]
                if k >= share * sum(votes.values()) and cell_lab.get(c) != lab:
                    cell_lab[c] = lab
                    changed += 1
        by_net = collections.defaultdict(collections.Counter)
        for c, lab in cell_lab.items():
            for n in cell_nets[c]:
                by_net[n][lab] += 1
        for n, votes in by_net.items():
            if ok[n] and not seeded[n]:
                lab, k = votes.most_common(1)[0]
                net_lab[n] = lab if k >= share * sum(votes.values()) else None
        if not changed:
            break
    return cell_lab


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("def_file")
    ap.add_argument("--derate", type=float, default=0.30)
    ap.add_argument("--tile", type=float, default=20.0)
    ap.add_argument("--move-hub", default=None)
    ap.add_argument("--m3-pitch", type=float, default=0.42)
    ap.add_argument("--vpitch", type=float, default=0.48, help="Metal2 and Metal4 pitch")
    a = ap.parse_args()

    die, dbu, comps, pins, nets = parse_def(a.def_file)
    lab = label(comps, nets)
    pos = {c: (v[1], v[2]) for c, v in comps.items()}

    if a.move_hub:
        hx, hy = (float(v) for v in a.move_hub.split(","))
        hub_cells = [c for c, l in lab.items() if l == HUB]
        cx = sum(pos[c][0] for c in hub_cells) / len(hub_cells)
        cy = sum(pos[c][1] for c in hub_cells) / len(hub_cells)
        for c in hub_cells:
            pos[c] = (pos[c][0] - cx + hx, pos[c][1] - cy + hy)
        print(f"what-if: {len(hub_cells)} hub cells moved from ({cx:.0f}, {cy:.0f}) to ({hx:.0f}, {hy:.0f}) um")

    # 1. cluster connectivity and 2. wire length per class
    pair = collections.Counter()
    wl = collections.defaultdict(lambda: [0.0, 0.0, 0])
    boxes = []
    for n, conns in nets.items():
        pts, clusters = [], set()
        for c, p in conns:
            if c == "PIN":
                if p in pins:
                    pts.append(pins[p]); clusters.add("pins")
            elif c in pos:
                pts.append(pos[c])
                if comps[c][0].startswith("RM_"):
                    clusters.add(seed(c))
                else:
                    clusters.add(lab.get(c))
        if len(pts) < 2:
            continue
        xs, ys = [p[0] for p in pts], [p[1] for p in pts]
        w, h = max(xs) - min(xs), max(ys) - min(ys)
        big = len(conns) > 40
        cls = "high fanout (clock, reset, buses > 40 pins)" if big else (
            "inside one cluster" if len(clusters) == 1 else "between clusters")
        wl[cls][0] += w; wl[cls][1] += h; wl[cls][2] += 1
        if not big and len(clusters) > 1:
            names = sorted(NAMES.get(k, str(k)) for k in clusters)
            for i in range(len(names)):
                for j in range(i + 1, len(names)):
                    pair[(names[i], names[j])] += 1
        boxes.append((min(xs), min(ys), w, h))

    counts = collections.Counter(NAMES.get(l, "other") for l in lab.values())
    print(f"cells labelled: {dict(sorted(counts.items()))}, unlabelled {len(comps) - len(lab)} (incl. fill/tap/macros)")
    print("\nnets between clusters (fan-out <= 40):")
    for (x, y), k in sorted(pair.items(), key=lambda kv: -kv[1])[:16]:
        print(f"  {x:6s} - {y:6s} {k:6d}")
    print("\nwire length (HPWL, m): horizontal / vertical / nets")
    th = tv = 0.0
    for cls, (h, v, k) in wl.items():
        print(f"  {cls:45s} {h / 1e6:6.3f} / {v / 1e6:6.3f} / {k}")
        th += h; tv += v
    print(f"  {'total':45s} {th / 1e6:6.3f} / {tv / 1e6:6.3f}")

    # 3. RUDY maps
    x0, y0, x1, y1 = (v / dbu for v in die)
    t = a.tile
    nx, ny = int(math.ceil((x1 - x0) / t)), int(math.ceil((y1 - y0) / t))
    hmap = [[0.0] * nx for _ in range(ny)]
    vmap = [[0.0] * nx for _ in range(ny)]
    for bx, by, w, h in boxes:
        w2, h2 = max(w, t / 4), max(h, t / 4)          # degenerate boxes: spread over a quarter tile
        hd, vd = w / (w2 * h2), h / (w2 * h2)           # wire length per unit area in each direction
        i0, i1 = int((bx - x0) // t), int(min(nx - 1, (bx + w2 - x0) // t))
        j0, j1 = int((by - y0) // t), int(min(ny - 1, (by + h2 - y0) // t))
        for j in range(max(j0, 0), j1 + 1):
            oy = min(by + h2, y0 + (j + 1) * t) - max(by, y0 + j * t)
            for i in range(max(i0, 0), i1 + 1):
                ox = min(bx + w2, x0 + (i + 1) * t) - max(bx, x0 + i * t)
                if ox > 0 and oy > 0:
                    hmap[j][i] += hd * ox * oy
                    vmap[j][i] += vd * ox * oy
    # capacity: wire length a tile can carry = tracks x tile length
    hcap = (t / a.m3_pitch) * t * (1 - a.derate)
    vcap = 2 * (t / a.vpitch) * t * (1 - a.derate)
    hu = [hmap[j][i] / hcap for j in range(ny) for i in range(nx)]
    vu = [vmap[j][i] / vcap for j in range(ny) for i in range(nx)]
    over_h = sum(1 for u in hu if u > 1.0)
    print(f"\nRUDY ({t:.0f} um tiles, derate {a.derate:.2f}): horizontal (Metal3) mean {sum(hu) / len(hu):.2f}, "
          f"max {max(hu):.2f}, tiles over capacity {over_h} ({100 * over_h / len(hu):.1f}%); "
          f"vertical (Metal2+4) mean {sum(vu) / len(vu):.2f}, max {max(vu):.2f}")
    # where: horizontal demand by die region (thirds in y, fifths in x)
    print("horizontal demand / capacity by region (rows top to bottom, columns left to right):")
    for jy in reversed(range(3)):
        row = []
        for ix in range(5):
            tiles = [hmap[j][i] / hcap for j in range(ny) for i in range(nx)
                     if j * 3 // ny == jy and i * 5 // nx == ix]
            row.append(f"{sum(tiles) / len(tiles):5.2f}")
        print("   " + "  ".join(row))

    # 4. cut-line demand
    cuts = []
    for k in range(1, 20):
        xc = x0 + k * (x1 - x0) / 20
        cross = sum(1 for bx, by, w, h in boxes if bx < xc < bx + w)
        cuts.append((xc, cross))
    cap = (y1 - y0) / a.m3_pitch * (1 - a.derate)
    worst = max(cuts, key=lambda c: c[1])
    print(f"\ncut lines: nets crossing a vertical cut, worst {worst[1]} at x = {worst[0]:.0f} um "
          f"(Metal3 tracks across the cut after derate: {cap:.0f}); "
          + ", ".join(f"{xc:.0f}:{n}" for xc, n in cuts[::3]))

    # 5. Rent's rule from the placement
    cell_xy = [(c, pos[c]) for c in lab]
    pts = []
    for s in (25, 50, 100, 200, 400):
        for _ in range(1):
            for cx in range(int(x0 + s), int(x1 - s), max(int(s), 60)):
                for cy in range(int(y0 + s / 2), int(y1 - s / 2), max(int(s), 60)):
                    inside = {c for c, (x, y) in cell_xy if cx <= x < cx + s and cy <= y < cy + s}
                    if len(inside) < 20:
                        continue
                    term = 0
                    for n, conns in nets.items():
                        if len(conns) > 40:
                            continue
                        ins = sum(1 for c, _ in conns if c in inside)
                        if 0 < ins < len(conns):
                            term += 1
                    pts.append((math.log(len(inside)), math.log(max(term, 1))))
            if len(pts) > 60:
                break
    if len(pts) >= 3:
        mx = sum(p[0] for p in pts) / len(pts)
        my = sum(p[1] for p in pts) / len(pts)
        p = sum((u - mx) * (v - my) for u, v in pts) / sum((u - mx) ** 2 for u, v in pts)
        tcoef = math.exp(my - p * mx)
        print(f"\nRent's rule from {len(pts)} windows: T = {tcoef:.2f} * G^{p:.2f}")


if __name__ == "__main__":
    main()
