# Copyright (c) 2026 The PEMU team
# SPDX-License-Identifier: Apache-2.0
#
# Per-engine placement regions for global placement.
#
# Each engine's logic should sit right above its own program-memory SRAM: every
# timing-critical path starts at an SRAM output (fetch-ahead, see docs 14 PPA and
# physical design). Synthesis flattens the design, so most cells have generated
# names; this step finds which engine a cell belongs to from the nets it touches:
#
#   1. Seed: a net whose name contains eng[e] or imem<e> belongs to engine e; one
#      with u_host / u_sync belongs to the top level (host interface, synchroniser).
#   2. A cell takes the label that at least --share of its labelled nets carry.
#   3. An unnamed net takes the label of at least --share of its labelled cells.
#   4. Repeat until nothing changes. Nets with more than --max-fanout pins (clock,
#      reset, configuration write bus) never vote.
#
# Cells of engine e go into a region: the core column around SRAM e (split at the
# midpoints between neighbouring macros), from the bottom of the core up to the
# height that gives the engine's cells a utilisation of --util. The band above the
# columns is left to the top-level logic, next to the Tiny Tapeout pins on the top
# edge. OpenROAD treats regions as fences (cells outside a region may not enter it),
# so the companion "clear" command removes the regions right after global placement:
# the engines keep their clustered positions, and resizer buffers, CTS and detailed
# placement work on the whole core as usual.
import collections
import re
import traceback

import click
import odb
from reader import click_odb

ENG_RE = re.compile(r"eng\\?\[(\d)\\?\]")
IMEM_RE = re.compile(r"(?<![A-Za-z0-9_])imem(\d)")
TOP_RE = re.compile(r"(?<![A-Za-z0-9_])(u_host|u_sync)\.")
TOP = 4


def seed_label(name):
    m = ENG_RE.search(name)
    if m:
        return int(m.group(1))
    m = IMEM_RE.search(name)
    if m:
        return int(m.group(1))
    if TOP_RE.search(name):
        return TOP
    return None


def movable(inst):
    master = inst.getMaster()
    if master.isBlock() or inst.isFixed():
        return False
    return master.getType() in ("CORE", "CORE_TIEHIGH", "CORE_TIELOW")


def majority(votes, share):
    if not votes:
        return None
    label, count = votes.most_common(1)[0]
    return label if count >= share * sum(votes.values()) else None


@click.group()
def cli():
    pass


@cli.command("create")
@click.option("--engines", default=4, type=int)
@click.option("--util", default=0.40, type=float, help="Cell utilisation of each engine region during global placement")
@click.option("--share", default=0.75, type=float, help="Share of labelled neighbours needed to take a label")
@click.option("--max-fanout", default=40, type=int, help="Nets with more pins never vote")
@click.option("--top-reserve-um", default=60.0, type=float, help="Minimum height of the top band left free of engine regions")
@click.option("--min-labelled", default=0.85, type=float, help="Create no regions at all if a smaller share of the cell area gets an engine or top label")
@click.option("--hub-width-um", default=0.0, type=float, help="If > 0: a region of this width, centred at the top of the core, for the top-level hub cells (host interface, global registers)")
@click_odb
def create(reader, **kwargs):
    # Fail-safe: the regions are an optimisation. Any error leaves the design without regions
    # (the known-good placement of runs 5 and 8) instead of stopping the flow (run 11 stopped on
    # an API difference).
    try:
        make_regions(reader.block, **kwargs)
    except Exception:
        traceback.print_exc()
        groups, regions = list(reader.block.getGroups()), list(reader.block.getRegions())
        for g in groups:
            odb.dbGroup_destroy(g)
        for r in regions:
            odb.dbRegion_destroy(r)
        print(f"[WARNING] engine regions failed (see above); removed {len(groups)} groups and "
              f"{len(regions)} regions, placement continues without regions")


def make_regions(block, engines, util, share, max_fanout, top_reserve_um, min_labelled, hub_width_um):
    dbu = block.getDefUnits()
    core = block.getCoreArea()

    # Nets are keyed by their name (unique in the block): the Python bindings return a new wrapper object for
    # every getNet() call, so the wrapper itself cannot be a dictionary key (run 10: labels
    # never spread from net to net because each cell saw its own copy of every net).
    cells = [i for i in block.getInsts() if movable(i)]
    cell_nets = {}
    net_label = {}
    net_ok = {}
    net_seeded = {}
    for inst in cells:
        nets = []
        for it in inst.getITerms():
            net = it.getNet()
            if net is None or net.getSigType() in ("POWER", "GROUND"):
                continue
            nid = net.getName()   # (dbNet has no getId() in these bindings: run 11)
            nets.append(nid)
            if nid not in net_ok:
                net_ok[nid] = net.getITermCount() <= max_fanout and net.getSigType() != "CLOCK"
                net_label[nid] = seed_label(net.getName())
                net_seeded[nid] = net_label[nid] is not None
        cell_nets[inst] = nets
    seeded = sum(1 for v in net_label.values() if v is not None)
    print(f"[INFO] {len(cells)} movable cells, {len(net_label)} nets, {seeded} nets labelled from their names")

    cell_label = {}
    for it in range(30):
        changed = 0
        for inst in cells:
            votes = collections.Counter(net_label[n] for n in cell_nets[inst] if net_ok[n] and net_label[n] is not None)
            lab = majority(votes, share)
            if lab is not None and cell_label.get(inst) != lab:
                cell_label[inst] = lab
                changed += 1
        by_net = collections.defaultdict(collections.Counter)
        for inst, lab in cell_label.items():
            for n in cell_nets[inst]:
                by_net[n][lab] += 1
        for n, votes in by_net.items():
            if net_ok[n] and not net_seeded[n]:
                net_label[n] = majority(votes, share)
        print(f"[INFO] pass {it}: {len(cell_label)} cells labelled, {changed} changed")
        if changed == 0:
            break

    def area_um2(insts):
        return sum(i.getMaster().getWidth() * i.getMaster().getHeight() for i in insts) / (dbu * dbu)

    members = {e: [i for i, l in cell_label.items() if l == e] for e in range(engines)}
    rest = [i for i in cells if cell_label.get(i) not in range(engines)]
    for e in range(engines):
        print(f"[INFO] engine {e}: {len(members[e])} cells, {area_um2(members[e]):.0f} um^2")
    print(f"[INFO] top level and unassigned: {len(rest)} cells, {area_um2(rest):.0f} um^2")
    labelled = sum(area_um2(members[e]) for e in range(engines)) + area_um2([i for i in rest if cell_label.get(i) == TOP])
    total = area_um2(cells)
    if labelled < min_labelled * total:
        # Safety net: with most cells unlabelled, fences would squeeze them into the top band
        # (run 10). Placing without regions is the known-good behaviour of runs 5 and 8.
        print(f"[WARNING] only {labelled / total:.0%} of the cell area labelled (< {min_labelled:.0%}): no regions created")
        return

    srams = []
    for e in range(engines):
        inst = block.findInst(f"imem{e}.u_sram")
        if inst is None:
            raise RuntimeError(f"macro imem{e}.u_sram not found")
        srams.append(inst.getBBox())
    order = sorted(range(engines), key=lambda e: srams[e].xMin())
    if order != list(range(engines)):
        raise RuntimeError(f"SRAM macros are not placed left to right in engine order: {order}")

    rows = list(block.getRows())
    site_w = rows[0].getSite().getWidth()
    row_h = rows[0].getSite().getHeight()

    def snap_x(x):
        return core.xMin() + ((x - core.xMin()) // site_w) * site_w

    bounds = [core.xMin()]
    for e in range(engines - 1):
        bounds.append(snap_x((srams[e].xMax() + srams[e + 1].xMin()) // 2))
    bounds.append(core.xMax())

    top_area = area_um2(rest) * dbu * dbu
    top_band = max(int(top_reserve_um * dbu), int(top_area / util / (core.xMax() - core.xMin())))
    y_cap = core.yMax() - top_band
    y_cap = core.yMin() + ((y_cap - core.yMin()) // row_h) * row_h

    for e in range(engines):
        if not members[e]:
            print(f"[WARNING] engine {e}: no cells found, no region created")
            continue
        x0, x1 = bounds[e], bounds[e + 1]
        width = x1 - x0
        sram = srams[e]
        sram_area = (sram.xMax() - sram.xMin()) * (sram.yMax() - sram.yMin())
        need = area_um2(members[e]) * dbu * dbu / util + sram_area
        y1 = core.yMin() + -(-int(need / width) // row_h) * row_h
        if y1 > y_cap:
            print(f"[WARNING] engine {e}: region capped at the top band; utilisation will exceed {util:.2f}")
            y1 = y_cap
        region = odb.dbRegion_create(block, f"engine{e}_region")
        odb.dbBox_create(region, x0, core.yMin(), x1, y1)
        group = odb.dbGroup_create(region, f"engine{e}")
        for inst in members[e]:
            group.addInst(inst)
        free = (x1 - x0) * (y1 - core.yMin()) - sram_area
        u = area_um2(members[e]) * dbu * dbu / free
        print(f"[INFO] engine {e}: region x {x0 / dbu:.2f}-{x1 / dbu:.2f} um, y {core.yMin() / dbu:.2f}-{y1 / dbu:.2f} um, "
              f"utilisation {u:.2f}")
        if u > 0.445:
            raise RuntimeError(f"engine {e} region too full ({u:.2f}); global placement would fail")

    # Top-level hub: every engine talks to the host interface and global registers through about
    # 150 wires, the hub to the pins through 24. Centring the hub halves the horizontal length of
    # the engine buses (Metal3 is the only horizontal signal layer); the 24 pin wires go to the
    # Tiny Tapeout pins at the top left.
    hub = [i for i, l in cell_label.items() if l == TOP]
    if hub_width_um > 0 and hub:
        width = int(hub_width_um * dbu)
        cx = (core.xMin() + core.xMax()) // 2
        x0, x1 = snap_x(cx - width // 2), snap_x(cx + width // 2)
        need = area_um2(hub) * dbu * dbu / util
        h = -(-int(need / (x1 - x0)) // row_h) * row_h
        y0 = max(y_cap, core.yMax() - h)
        y0 = core.yMin() + ((y0 - core.yMin()) // row_h) * row_h
        region = odb.dbRegion_create(block, "hub_region")
        odb.dbBox_create(region, x0, y0, x1, core.yMax())
        group = odb.dbGroup_create(region, "hub")
        for inst in hub:
            group.addInst(inst)
        u = area_um2(hub) * dbu * dbu / ((x1 - x0) * (core.yMax() - y0))
        print(f"[INFO] hub: {len(hub)} cells, {area_um2(hub):.0f} um^2, region x {x0 / dbu:.2f}-{x1 / dbu:.2f} um, "
              f"y {y0 / dbu:.2f}-{core.yMax() / dbu:.2f} um, utilisation {u:.2f}")
        if u > 0.445:
            raise RuntimeError(f"hub region too full ({u:.2f})")


@cli.command("clear")
@click_odb
def clear(reader):
    block = reader.block
    groups = list(block.getGroups())
    regions = list(block.getRegions())
    for g in groups:
        odb.dbGroup_destroy(g)
    for r in regions:
        odb.dbRegion_destroy(r)
    print(f"[INFO] removed {len(groups)} groups and {len(regions)} regions after global placement")


if __name__ == "__main__":
    cli()
