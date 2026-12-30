# 17 Place and route journey

This document tells the story of how PEMU went from RTL to a passing tape-out build: every idea that was tried in place and route, what we expected, what we measured, and why it was kept or dropped. The raw numbers of every flow run are in 14 PPA and physical design (sections 7 and 13); the RTL changes are explained in 14, section 10; problems are written up in 13 Issue log. Here the aim is to understand the reasoning, with a drawing of each floorplan.

## 1. The problem in one page

**What has to fit.** Four protocol engines, each with its own 64 x 16 SRAM program memory, the host SPI interface, the global registers and the pin crossbar, on a Tiny Tapeout IHP CMOS5L tile of 8 x 4 tiles: a die of 1724 x 711 um. The standard cells take about 37% of the core; the four SRAM macros are 237 x 64 um each.

**What makes it hard.** Three things.

- **Only one horizontal routing layer.** Signals may use Metal2, Metal3 and Metal4 only (Metal1 is inside the cells, TopMetal1 carries the chip's power). Metal2 and Metal4 run vertically, Metal3 horizontally. About 1,670 Metal3 tracks cross any vertical line of the core, but about 7,160 Metal2 and Metal4 tracks cross any horizontal line: **vertical routing capacity is about six times the horizontal capacity**, and the die is wide, which makes long wires horizontal.
- **The pins are fixed.** All 24 user pins, clock and reset sit on the top edge between x = 29 and x = 191 um. The template sets this; it cannot be changed.
- **Every critical path starts at an SRAM.** The engine fetches one instruction ahead, so the SRAM output feeds decode and execute in the same clock. In the slow corner (1.08 V, 125 C) the SRAM alone needs 5.4 ns from the clock to its output.

```hflow
Bring-up | runs 1-2 | ok -then-> Routing | runs 3-5 | ok -then-> Slow-corner timing | runs 5-9 | you -then-> Floorplan experiments | runs 10-17 -then-> 50 MHz in every corner | runs 15-16 | ok
```

The four stages below follow this path.

## 2. Stage 1: getting the flow to run (runs 1 and 2)

| Run | What we tried | What happened | Why | Fix | Worked? |
|---|---|---|---|---|---|
| 1 | first flow run with the SRAM macros | lint stopped: `MODMISSING` | the flow had no description of the SRAM module | a blackbox for the macro, the macro and power settings, and the power-stripe step of the Tiny Tapeout CMOS5L SRAM example | yes |
| 2 | flow with the macros | placement stopped: `GRT-0010`, an instance cannot be placed | synthesis had used an I/O pad cell as a buffer; a pad cell has no place in the core | exclude all 22 I/O cells from synthesis and place and route | yes |

**Thought process.** Both were set-up problems, not design problems: read the first error, find which cell or module it names, and look it up in the flow's reports (the synthesis cell list showed the pad cell).

## 3. Stage 2: making it routable (runs 3 to 5)

**Run 3: the six-hour failure.** Placement, clock tree and global routing passed, but detailed routing never converged and GitHub stopped the job after six hours. The global routing report showed why: Metal3, the only horizontal layer, was **95% full with 11,151 overflows**, everywhere, not in one spot.

**Thought process.** A layer that is full everywhere means the total wire demand is too high for the die; moving cells only moves the problem. So the demand had to drop:

| Change | Why it lowers wire demand | Effect |
|---|---|---|
| Area-oriented synthesis (`AREA 0` instead of `DELAY 4`) | fewer and smaller cells, fewer wires | about 504,000 to about 340,000 um^2 of cells |
| Engine slices: each engine's ~180 configuration bits next to the engine | replaces several hundred cross-chip wires with a 21-wire write bus | far fewer long horizontal wires |
| Shared shifters inside each engine | one 32-bit funnel shifter instead of five separate shifters | less logic, fewer wires |
| Placement density 60% to 45% | more room between cells | eases local hot spots |
| Fail fast: stop if global routing overflows; cap detailed routing at 40 iterations | a bad floorplan costs about an hour, not six | saved hours on every later failure |

**Run 5: routing solved.** The whole flow finished in 1.5 hours: routing with 0 errors, LVS clean, hold met. Only one check failed: setup timing in the slow corner. Routing has not been a design problem since.

## 4. Stage 3: slow-corner timing (runs 5 to 9)

Run 5 met 20 ns (50 MHz) in the typical corner with 4.3 ns to spare, but missed it in the slow corner by 5.38 ns on 557 paths. Every failing path started at an SRAM output.

| Run | What we tried | Thought process | Result | Verdict |
|---|---|---|---|---|
| 7 | cut the worst path in the RTL (the line coder took a pin level from the middle of the pin-write unit; now one clock later from a register); clock 25 ns; timing repair again after global routing | the worst 8 paths ran through a 16-bit rotate-and-mask into two flops; a value needed one clock later should come from a register | stopped at global routing: the late timing repair added cells and the re-route overflowed Metal3 | RTL cut kept; late timing repair dropped |
| 8 | same, without the late timing repair | keep routability first | **whole flow passed except the slow corner by 0.77 ns** (52 paths, all from `imem1`) | the closest so far |
| 9 | 1 ns slew limit, 0.5 ns setup target, 28 ns | the worst path ran through chains of the smallest buffer with 1.0 to 1.6 ns transitions, which the library's 2.5 ns limit allowed | cancelled to add the RTL depth optimisation first | settings kept |

Between runs 9 and 10 the engine RTL was rewritten for depth: masks as thermometer codes, shifts driven directly by the instruction field, a rotate without a subtractor, the CRC mask as a chain. Each change was measured on the mapped netlist and the result was proven equal to the old engine by a formal equivalence check (1446 of 1446 points): the deepest path from the instruction to a register went from 48 to 44 cells, the receive-FIFO path from 45 to 37 (14 PPA and physical design, section 10).

## 5. Stage 4: floorplan experiments (runs 10 to 17)

### 5.1 Where things were: the floorplan of runs 1 to 9

The four SRAMs sat side by side along the bottom left, flipped so their pins face up. Nothing told the placer where each engine should go.

```schemdraw
W, H = 17.2416, 7.1064
d += elm.Rect(corner1=(0, 0), corner2=(W, H)).at((0, 0)).theta(0).color('#1d2b3a')
for n, x in enumerate([3.36, 273.12, 542.88, 812.64]):
    d += elm.Rect(corner1=(x / 100, 0.04), corner2=(x / 100 + 2.368, 0.68), fill='#fff4e5').at((0, 0)).theta(0).color('#c98a1c')
    d += elm.Label().at((x / 100 + 1.18, 0.36)).label('imem%d' % n, fontsize=9)
d += elm.Line().at((0.29, H)).to((1.91, H)).color('#1f4e8c').linewidth(5)
d += elm.Label().at((1.1, H + 0.35)).label('pins', fontsize=9)
for n, (x0, x1, y0, y1) in enumerate([(0.73, 6.40, 3.55, 6.54), (1.71, 9.84, 1.06, 3.36), (11.55, 15.61, 0.79, 4.01), (7.74, 13.82, 4.23, 6.73)]):
    d += elm.Rect(corner1=(x0, y0), corner2=(x1, y1)).at((0, 0)).theta(0).color('#6b8f71').linestyle('--')
    d += elm.Label().at(((x0 + x1) / 2, (y0 + y1) / 2)).label('engine %d' % n, fontsize=10, color='#3d6b45')
d += elm.Dot().at((8.0, 3.7)).color('#b03a2e')
d += elm.Label().at((8.0, 3.95)).label('crossbar', fontsize=9, color='#b03a2e')
d += elm.Arrow().at((3.91, 0.70)).to((9.83, 2.0)).color('#b03a2e')
d += elm.Label().at((15.4, 5.6)).label('red arrow: worst path\nabout 5.3 mm of wire', fontsize=9, color='#b03a2e')
```

Dashed boxes: where run 8's placer actually put each engine's cells (10th to 90th percentile); red: the crossbar and the worst path of run 8. Engine 2's logic ended up about 700 um from its SRAM, and engines 0 and 3 went to the top. The placer follows the strongest connections, which go to the pin crossbar near the centre, not the 25 or so wires from each engine to its SRAM.

### 5.2 Runs 10 to 12: fence each engine above its own SRAM

**Idea.** Every critical path starts at an SRAM, so keep each engine's logic right above its own SRAM. Move the SRAMs to one per quarter of the die, and confine each engine's cells to the column above it during global placement (OpenROAD placement regions), then remove the regions so buffering and legalisation are free.

```schemdraw
W, H = 17.2416, 7.1064
d += elm.Rect(corner1=(0, 0), corner2=(W, H)).at((0, 0)).theta(0).color('#1d2b3a')
for n, (x0, x1) in enumerate([(0.03, 4.36), (4.36, 8.64), (8.64, 12.91), (12.91, 17.21)]):
    d += elm.Rect(corner1=(x0 + 0.05, 0.75), corner2=(x1 - 0.05, 5.5), fill='#eef4fb').at((0, 0)).theta(0).color('#8fb4e3')
    d += elm.Label().at((x0 + 1.1, 3.2)).label('engine %d fence' % n, fontsize=10)
for n, x in enumerate([93.28, 542.88, 947.52, 1397.12]):
    d += elm.Rect(corner1=(x / 100, 0.04), corner2=(x / 100 + 2.368, 0.68), fill='#fff4e5').at((0, 0)).theta(0).color('#c98a1c')
    d += elm.Label().at((x / 100 + 1.18, 0.36)).label('imem%d' % n, fontsize=9)
d += elm.Line().at((0.29, H)).to((1.91, H)).color('#1f4e8c').linewidth(5)
d += elm.Label().at((10.6, 6.3)).label('top band: host SPI, registers, crossbar', fontsize=9)
d += elm.Line().at((6.33, 0.75)).to((6.33, H)).color('#b03a2e').linestyle('--')
d += elm.Label().at((6.33, H + 0.35)).label('worst cut line (run 12)', fontsize=9, color='#b03a2e')
```

| Run | Result | Why |
|---|---|---|
| 10 | global routing failed | a bug: only 39% of the cells got an engine label, so 60% of the logic was squeezed into the top band (the Python database bindings hand out a new object per call, and the script used them as dictionary keys) |
| 11 | stopped in minutes | the fix called `getId()`, which these bindings do not have; the step was then made fail-safe |
| 12 | global routing failed: Metal3 72% with 4,108 overflows, 32% more wire than run 8 | the step worked (98% labelled), but the idea itself costs wire |

**Why the idea failed (measured).** The placed designs of runs 8 and 12 were analysed with the cut-line method: count the nets crossing each vertical line and compare with the Metal3 tracks across it. Run 12's worst line used 99% of the capacity (run 8: 77%). Across that line ran 253 nets of cells locked into a far-away engine's fence (shared cells that carried one engine's label; OpenROAD's placer supports only hard fences, not soft guides), and 287 nets between the engines and the crossbar (run 8: 126), because spreading the engines over the whole width stretched the star around the crossbar. The design is a star: the pin crossbar in the middle is connected to all four engines and must stay near the pins.

### 5.3 Run 13: move the hub to the centre (stopped by analysis)

**Idea.** Put the host interface and registers in a region at the top centre, so every engine's bus to it is short.

**Analysis before the run finished.** The connectivity matrix showed that the engines exchange only 28 to 91 nets each with the host interface, but 250 to 490 with the crossbar, which belongs near the pins. A what-if on run 12's placement predicted the worst cut line at 129% of the capacity, which cannot route. The run was cancelled after 20 minutes. **Verdict:** dropped; the fences were switched off.

### 5.4 Runs 14 to 16: keep run 8's floorplan and let the placer work

**Idea.** Run 8 routes with room to spare (77% on the worst cut line), and its failing paths are long wires. Keep its floorplan, apply the safe timing fixes, and let the placer itself shorten the critical wires.

| Run | Change | Slow-corner setup slack | Result |
|---|---|---|---|
| 14 (`safe-baseline`) | run 8 + RTL depth cut + 1 ns slew limit + 0.5 ns setup target, 28 ns | +3.52 ns | **first passing build**: GDS, precheck, gate-level test |
| 15 (`exp-td`) | + timing-driven global placement | **+9.52 ns** | passes; the largest single gain |
| 16 (`exp-td-20`) | the same at 20 ns (50 MHz) | **+0.92 ns at 50 MHz** | **passes in every corner: the design of record** |

**Why timing-driven placement worked.** It re-weights the nets of the slowest paths during global placement, so their cells move together. It does softly, for only the nets that matter, what the fences tried to force on whole engines; the rest of the placement stays as connectivity wants it. It used part of the measured routing headroom: Metal3 went from 55% to 64% in run 15 and was 57% in run 16, with no overflow.

### 5.5 Runs 17 and 18: put the SRAMs where the placer puts the engines

**Idea.** Instead of fighting the placer, move each SRAM to where run 8's placer put its engine: two on the bottom edge, two on the top edge to the right of the pins, the top ones turned (orientation N) so their pins face down into the logic. No fences.

```schemdraw
W, H = 17.2416, 7.1064
d += elm.Rect(corner1=(0, 0), corner2=(W, H)).at((0, 0)).theta(0).color('#1d2b3a')
for n, (x, y) in [(0, (228.16, 642.50)), (1, (408.00, 3.78)), (2, (1217.28, 3.78)), (3, (947.52, 642.50))]:
    d += elm.Rect(corner1=(x / 100, y / 100), corner2=(x / 100 + 2.368, y / 100 + 0.64), fill='#fff4e5').at((0, 0)).theta(0).color('#c98a1c')
    d += elm.Label().at((x / 100 + 1.18, y / 100 + 0.32)).label('imem%d' % n, fontsize=9)
for n, (x0, x1, y0, y1) in enumerate([(0.73, 6.40, 3.55, 6.20), (1.71, 9.84, 1.06, 3.36), (11.55, 15.61, 0.79, 4.01), (7.74, 13.82, 4.23, 6.20)]):
    d += elm.Rect(corner1=(x0, y0), corner2=(x1, y1)).at((0, 0)).theta(0).color('#6b8f71').linestyle('--')
    d += elm.Label().at(((x0 + x1) / 2, (y0 + y1) / 2)).label('engine %d' % n, fontsize=10, color='#3d6b45')
d += elm.Line().at((0.29, H)).to((1.91, H)).color('#1f4e8c').linewidth(5)
d += elm.Label().at((1.1, H + 0.35)).label('pins', fontsize=9)
d += elm.Dot().at((8.0, 3.7)).color('#b03a2e')
d += elm.Label().at((8.0, 3.3)).label('crossbar', fontsize=9, color='#b03a2e')
```

Every x position is 3.36 + k x 44.96 um (k = 5, 9, 27, 21), so each macro's power columns still sit under the tile's power stripes.

| Run | Change | Result |
|---|---|---|
| `exp-2x2` | SRAMs as drawn, 28 ns | global routing left 150 small overflows (run 3 had 11,151) and the fail-fast setting stopped it; yet total wire (2.57 m) and Metal3 use (58%) were both below run 8 |
| 17 (`exp-2x2b`) | the same, overflow left to detailed routing | **passes**: detailed routing cleared it (64, 52, 6, 0 violations); slow-corner slack **+5.51 ns** at 28 ns (run 14: +3.52) |
| 18 (`exp-2x2-td-20`) | 2 x 2 SRAMs + timing-driven placement at 20 ns | **failed**: one detailed-routing violation left (global route: Metal3 63% with 315 overflows); timing slack +0.67 ns, below run 16's +0.92 ns. Not adopted |

**What runs 14, 15 and 17 separate.** At the same 28 ns: moving the SRAMs to the engines' natural places gains about 2 ns; timing-driven placement gains about 6 ns. **The two do not add up (run 18):** timing-driven placement already pulls the critical cells together, so the SRAM move brought no further gain and its extra Metal3 traffic left one wiring error. Run 16 stays the design of record.

## 6. Run 16, the first design of record

| Check | Result |
|---|---|
| GDS, Tiny Tapeout precheck (all checks, including the full DRC), gate-level test | pass |
| Setup slack at 20 ns (50 MHz) | slow +0.92 ns, typical +8.08 ns, fast +12.31 ns |
| Hold slack | +0.11 ns at worst |
| Routing | no global overflow (Metal3 57%), 0 detailed-routing violations, LVS match |
| Size, power | 36.5% utilisation, 106,520 instances, 1.78 m of routed wire, about 9.4 mW at 50 MHz (typical corner, flow estimate) |

Run 16 stayed the design of record until the next design below.

## 6a. Stage 5: the combined design (clock gating, packet buffer, Ethernet receive)

Combining the PPA work of 18 with the packet buffer and Manchester receive of 19 raised global-routing demand from 39.3% (run 16) to 52.5%, and the first three builds failed with 119 overflows on Metal3 (14, section 14 has the table and the RUDY analysis). Three routing variants were run in parallel:

| Run | Change | Result |
|---|---|---|
| r1 | global-routing derate 0.3 to 0.2 | routed, setup violation, slow corner |
| r2 | r1 and hold margin 0.05 ns | routed, setup violation, slow corner |
| r3 | r1 and placement density 45 to 40 | passed |

The final build with the r3 settings (GitHub run 43380493692) passes everything: GDS, precheck, gate-level test, LVS, 0 routing DRC. Setup slack is +0.33 / +7.83 / +12.04 ns and hold slack +0.64 / +0.31 / +0.12 ns (slow, typical, fast). It has 32,390 standard cells (441,859 um^2), 2,525 flip-flops and 2,206 mm of wire. Lowering density spread the Metal3 hot spots without losing timing, where lowering only the derate or the hold margin did not. The reports are in `results/`, and the layout is published by the `viewer` job on the project's GitHub Pages site.

The parameterised RTL with the I8 fix (branch `param`) then failed the slow corner twice, by 1.49 and 0.69 ns, on the SRAM-to-pin-register path. Raising the placement setup margin from 0.5 to 0.9 ns changed nothing, so the fix went into the RTL: the stall thresholds were moved onto registers, 10 logic levels shorter. GitHub run 43494829944 passes everything with setup slack +1.15 / +8.28 / +12.44 ns, 441,445 um^2 and 2,193 mm of wire, and it is the design of record.

## 6b. Stage 6: the larger engines (branch `rtl-v3`)

Four times the program memory and the new instructions made the engines bigger. Getting from the first try to the final layout took four steps, each with its own cause (details in 13, PD8 to PD11):

1. **Metal3 overflowed.** The synthesis had merged the address decoders of all four engines. Each engine is now synthesized on its own. In the final layout every engine also sits in one block, where the old layout had them mixed.
2. **The power check stopped the flow.** It read empty boxes in the memory macro's outline file as metal.
3. **Wires were twice as heavy as the flow thought.** With values fitted to our own routed chip, the repair steps see the real load.
4. **Hold was repaired too early.** A second repair after global routing sees the real clock wires.

A tighter slew limit then brought all memory inputs inside the range the memory is characterised for. The final build is GitHub run 52606977837: setup slack +2.11 ns and hold slack +0.26 ns at worst, no routing or LVS errors, precheck and gate-level test pass. The comparison with the earlier chips is in 14, section 15.

## 7. Everything we tried, in one table

| # | What | Why we tried it | Result | Kept? |
|---|---|---|---|---|
| 1 | SRAM macros instead of flip-flops for program memory | flops for 4 x 64 x 16 bits cost about 200,000 um^2 | 27% smaller and 4 times the memory | yes |
| 2 | Shared 32-bit funnel shifter per engine | five separate shifters were all present in silicon | 66,561 instead of 68,295 um^2 per engine | yes |
| 3 | Engine slices (configuration next to each engine) | hundreds of configuration wires crossed the chip | part of the run 3 congestion fix | yes |
| 4 | Area-oriented synthesis | delay-oriented synthesis upsized the netlist to 504,000 um^2 | about 340,000 um^2 | yes |
| 5 | Exclude I/O cells from synthesis and PnR | an I/O pad cell was used as a buffer (run 2) | placement works | yes |
| 6 | Placement density 45% (from 60%) | Metal3 overflow in run 3 | routable from run 5 on | yes |
| 7 | Fail fast on global-route overflow; detailed routing capped at 40 iterations | run 3 burned six hours | failures cost about an hour | yes (off only for the 2 x 2 runs, where the overflow was small) |
| 8 | Line-coder path cut in the RTL | worst 8 paths of run 5 | removed the outlier group | yes |
| 9 | Timing repair after global routing | real wire parasitics for repair | re-route overflowed Metal3 (run 7) | no |
| 10 | Slew and capacitance repair after global routing | 125 max-slew warnings in run 5 | routes fine | yes |
| 11 | 1 ns slew limit | slow `buf_1` chains were legal under the library's 2.5 ns | part of +1.3 ns (runs 8 to 14) | yes |
| 12 | 0.5 ns setup target in repair | leave room for routing parasitics | part of +1.3 ns | yes |
| 13 | RTL depth rewrite (masks, shifts, rotate, CRC mask) | adders and subtractors in front of select lines | deepest path 48 to 44 cells, formally equivalent | yes |
| 14 | Register-controlled push justification | looked like it removes a shifter from the path | ISR and OSR paths 17 to 19 cells deeper | no |
| 15 | Fetch pipeline stage | would remove the SRAM delay from every path | changes the timing of every program; not needed | no (documented next step) |
| 16 | Clock 20, 25, 28, then 20 ns | sign off what the layout can meet | 20 ns met in every corner with timing-driven placement | 20 ns |
| 17 | Engine fences, one SRAM per quarter | keep each engine at its SRAM | long wires from fenced shared cells; 32% more wire | no |
| 18 | Hub region at the top centre | shorter buses to the host interface | predicted 129% on the worst cut line | no (stopped) |
| 19 | Global-route derate 25% (from 30%) | more capacity per tile | only in run 13 (cancelled) | no |
| 20 | Timing-driven global placement | shorten the critical wires softly | +6 ns in the slow corner | yes |
| 21 | SRAMs at the engines' natural places (2 x 2) | shorter SRAM-to-engine wires without fences | +2 ns on its own (run 17); combined with timing-driven placement (run 18) it left one wiring error and less slack | no |
| 22 | GitHub Pages for the layout viewer | the `viewer` job publishes the layout | enabled; viewer passes | yes |
| 23 | Clock-tree level balancing off (final design) | fewer clock buffers in front of the SRAMs | same 2,021 hold endpoints and Metal3 overflow as with balancing: the overflow came from the design | no |
| 24 | Global-route derate 0.2 (final design) | more Metal3 tracks | removed the overflow, setup violation in the slow corner | only with 25 |
| 25 | Placement density 40 (final design) | spread the Metal3 hot spots | passes with the derate at 0.2 | yes |
| 26 | Engines synthesized one by one, flattened afterwards (256-word memories) | the merged address decoders of the four engines had 1 to 1.7 mm wires | 86 overflows gone, 50 MHz met (13, PD8) | yes |
| 27 | Global-route derate 0.15 instead of 26, and with it | even more Metal3 tracks | routes, but less hold slack | no |
| 28 | Wire capacitance fitted to our own routed chip | the estimate before routing was 1.9 times too low | slew violations 1,605 to 17, slow-corner setup +0.9 ns (13, PD10) | yes |
| 29 | Hold target 0.3 instead of 0.2 ns before routing | one path missed hold after 28 | same path still missing, 1,470 more hold buffers | no |
| 30 | Hold repair after global routing, target 0.35 ns | the clock trunk to the memories gets its real length only there | hold met in every corner (13, PD11); 9 no longer holds for this design | yes |
| 31 | Slew limit 0.75, 0.6 and 0.5 instead of 1 ns | input slopes of the memories, whose tables end at 0.595 ns in the slow corner | 11, 2 and 0 memory inputs over their limit, against 9 with 1 ns; 0.5 ns costs 6% more cell area and still leaves +2.1 ns of setup slack | yes, 0.5 ns |

## 8. What we learned

- **Measure before moving things.** The cut-line count against the Metal3 tracks predicted both the failure of run 12 and of the run 13 idea, from data already on disk, in minutes instead of two-hour runs.
- **On a one-horizontal-layer stack, ask which long wires become horizontal.** Vertical capacity is six times larger; floorplans that stretch the busiest connections across the die fail.
- **Work with the placer.** Hard fences fought the connectivity and lost; timing-driven placement and SRAMs placed where the engines naturally sit both helped.
- **Keep a known-good baseline running next to every experiment.** Runs 7, 10 and 11 stopped earlier than the run before them because of new, untested flow steps; with a baseline in parallel (from run 14 on) an experiment can no longer cost progress.
