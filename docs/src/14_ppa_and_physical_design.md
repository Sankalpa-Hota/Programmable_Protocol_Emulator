# 14 PPA and physical design

How PEMU can be made better in power, performance, area (PPA) and physical design (PD), with a verdict and a reason for every idea. Measured numbers come from `results/synth/` (Yosys + IHP sg13cmos5l liberty) and from the Tiny Tapeout LibreLane flow (`results/pnr/`, `results/sta/`).

Verdicts:
- **ADOPT**: done, or will be done, and re-verified.
- **EVALUATE**: worth measuring before deciding.
- **REJECT**: considered and turned down, with the reason.

The judging criteria decide the priorities. Flexibility and verification quality come first. PPA matters only as far as it lets us fit more capability, run protocols faster, or close timing and routing with margin. So a change that saves area but costs a capability is rejected, and a change that buys a capability (more engines, deeper FIFOs, a faster clock) is preferred.

## 1. Measured baseline

| Version | Standard cells (um^2) | Macros (um^2) | Flops | Notes |
|---|---|---|---|---|
| v1: 64 words of flip-flops shared by 4 engines | 463,600 | 0 | 3,076 | 4-port flop memory |
| v2: 4 x 64x16 SRAM macros, shared pin-write unit | 278,800 | 61,000 | 2,053 | D4, D5 |
| v3: v2 + line coder + event vectors | 335,359 | 61,000 | 2,377 | engine 55,602 each without its FIFOs, plus 2 FIFOs of 6,040 each inside every engine; top glue 56,823; host SPI 5,949; synchroniser 1,858 |

**Reading the v3 numbers:** cells plus macros are 396,400 um^2, 32% of the 8x4 die. Area is not the constraint. The strategy is to spend the spare area on capability the judges reward (concurrency, deeper buffering, faster or more accurate timing, receive-side line coding), as long as timing and routing close with margin. Area-saving ideas that cost capability are therefore rejected below.

Die area for 8x4 tiles: 1724.16 x 710.64 um = 1,225,000 um^2.

### Area per block (v3)

Where the 335,359 um^2 of standard cells go, from the hierarchical synthesis `results/synth/area_hier_v3.txt` (Yosys + ABC, IHP sg13cmos5l typical liberty; the command is in 16 Tools, commands and reports). Yosys reports each module's own cells, without the modules inside it, so an engine's 55,602 um^2 does not include its two FIFOs. The four numbers add up exactly to the total: 56,823 + 4 x 55,602 + 8 x 6,040 + 5,949 + 1,858 = 335,359 um^2. The SRAM macros are not in the Yosys total (their area is unknown to the standard-cell liberty); their area, 15,240 um^2 each, is from the macro liberty file.

**Share of the whole design** (one bar mark = 10,000 um^2):

| Part | Area (um^2) | Share of cells | Bar |
|---|---|---|---|
| 4 engines (logic, without FIFOs) | 222,407 | 66.3% | `██████████████████████` |
| Top level: registers, pin crossbar, read mux | 56,823 | 16.9% | `██████` |
| 8 FIFOs (TX and RX of each engine) | 48,321 | 14.4% | `█████` |
| Host SPI interface | 5,949 | 1.8% | `█` |
| Input synchroniser (16 pins x 2 flops) | 1,858 | 0.6% | `▏` |
| **All standard cells** | **335,359** | **100%** | |
| 4 SRAM macros (not standard cells) | 60,962 | | `██████` |

**One instance of each block** (one bar mark = 2,500 um^2), with its flip-flop count (`sg13cmos5l_dfrbpq_1` cells) and the part of its area that is flip-flops:

| Block | Area (um^2) | Flops | Sequential share | Bar |
|---|---|---|---|---|
| `pemu_engine` with its 2 FIFOs | 67,682 | 422 | | `███████████████████████████` |
| `tt_um_pemu_protocol_emulator` (top, own cells) | 56,823 | 607 | 52.3% | `███████████████████████` |
| `pemu_engine` (own cells) | 55,602 | 276 | 24.3% | `██████████████████████` |
| `RM_IHPSG13_1P_64x16_c2` SRAM macro | 15,240 | | | `██████` |
| `pemu_fifo` (4 x 16 bits) | 6,040 | 73 | 59.2% | `██` |
| `pemu_host_spi` | 5,949 | 50 | 41.2% | `██` |
| `pemu_sync` (16 bits) | 1,858 | 32 | 84.4% | `▏` |

What the tables teach:

- **The engines are two thirds of the logic**, so engine changes are the only ones that move the total much (sections 2 and 8).
- **Inside an engine most area is logic, not storage**: only 24% of an engine's own cells are flip-flops. The rest is the instruction decoder, the shifters and the pin-write units, so sharing logic (D5 in 12 Design decisions) is more effective than removing registers.
- **The top level is mostly flip-flops** (52%): the configuration registers of the four engines. That is why the registers were moved into per-engine slices next to their engines (section 7): their many wide outputs would otherwise cross the chip.
- The whole design is 2,377 flip-flops.

## 2. Area

| # | Idea | Verdict | Reason / evidence |
|---|---|---|---|
| A1 | Program memory in SRAM macros instead of flip-flops | ADOPT (v2) | -27% total area and 4x the memory (D4). |
| A2 | One shared rotate-and-mask pin-write unit per engine | ADOPT (v2) | Seven 16-bit crossbars became two (D5). |
| A3 | Share one CRC unit between all engines | REJECT | Saves about 3 x 70 flops but serialises CRC use; concurrent USB + Ethernet would collide. Flexibility first. |
| A4 | Drop the 32-bit polynomial register: fixed CRC5 / CRC16 / CRC32 choices | REJECT | Saves about 30 flops per engine but loses arbitrary CRCs (SD card CRC7, CAN CRC15, Modbus, Bluetooth). Flexibility is the main criterion. |
| A5 | Narrow X and Y to 8 bits | REJECT | 16-bit loop counts and constants (byte counts, timeouts) are needed by USB and I2C programs. |
| A6 | Narrow the TIMER to 12 bits | EVALUATE | 16 bits measure up to 1.3 ms at 50 MHz (UART auto-baud down to about 6 kbaud). 12 bits would limit auto-baud to about 100 kbaud and above. Keep 16 unless area is critical. |
| A7 | Narrow CLKDIV to 12 bits | EVALUATE | 16 bits gives ticks down to 760 Hz at 50 MHz. PS/2 and 1-Wire need ticks around 10-100 kHz, which 12 bits (12 kHz minimum) still covers. Saves 4 flops plus comparator bits per engine. |
| A8 | FIFO depth 4 | EVALUATE upwards | FIFOs are about 30% of engine flops. Depth matters for host latency tolerance; see P-section. |
| A9 | Latch-based FIFOs instead of flop-based | EVALUATE | Latches are 30.8 um^2 versus 49 um^2 per bit, but they need careful timing (pulse write enables) and complicate STA; TT flows support it but it is a risk. |
| A10 | Reset only the flops that need it | ADOPT where safe | The datapath registers (OSR, ISR, X, Y, FIFO storage) do not need reset for correctness. Non-reset flops are smaller in some libraries. In sg13cmos5l, dfrbpq (reset) is 48.99 um^2; check for a smaller non-reset flop. The rule from the competition FAQ (`rst_n` brings the design to a known state) applies to control state; data is overwritten before it is used. Must be re-verified in gate-level simulation with X propagation. |
| A11 | Remove per-engine debug read paths (X, CRC read-back, STATE) | REJECT | They are the observability that makes the chip debuggable in silicon; area is a 16:1 read mux. |
| A12 | Register file: 11 config registers x 4 engines | EVALUATE | Some config is rarely changed; a smaller encoding (for example, packing SIDECFG and INCFG) saves flops but makes the host map harder. Low value. |
| A13 | Yosys `-abc9` / ABC script tuning | EVALUATE | Free area with no RTL change; check with the LibreLane synthesis strategy options (`SYNTH_STRATEGY` AREA 0-3). |
| A14 | One 256x16 macro instead of four 64x16 | REJECT | 28,127 um^2 versus 61,000, but one port cannot feed four engines that fetch every clock. Time-multiplexing the port would make engines run at 1/4 rate or need instruction caches. |
| A15 | Two 128-word macros, each shared by two engines | REJECT | Same port problem, and IHP has no 128x16 macro in the list. |
| A16 | Generic 64:1 host read mux of the register file | ADOPT already | The register read is a case statement; synthesis builds one mux tree. |

## 3. Performance (clock, protocol speed)

| # | Idea | Verdict | Reason / evidence |
|---|---|---|---|
| P1 | Target 50 MHz, aim for 60 MHz | MEASURED | Run 5 STA at 20 ns: typical corner (1.20 V, 25 C) +4.26 ns slack, so about 63 MHz in typical silicon; slow corner (1.08 V, 125 C) -5.38 ns. Sign-off is now 25 ns (40 MHz) in the slow corner, with 50 MHz the normal operating clock on the demo board (section 7, diagnosis of run 5). 60 MHz is not guaranteed. |
| P2 | The critical path is SRAM output -> decode -> execute | MEASURED, partly fixed | Run 5: every failing slow-corner path starts at an SRAM output. The worst ones end in the line-coder flops through the pin-write unit; that link was cut (line level taken from the pin register one clock later). A fetch pipeline stage would remove the rest but adds one clock to every jump and changes every program's timing; rejected for this tape-out. |
| P3 | Fractional clock divider (CLKDIV with 4 fraction bits) | ADOPTED | Removes baud error at odd rates (115200 at 50 MHz was 0.5% off with integer division); low-speed USB at 50 MHz is 0.06% fast with it. |
| P4 | Faster host interface (SCK up to clk/4 using oversampled edge detection, or a quad-SPI mode on uio) | EVALUATE | Host bandwidth limits sustained streaming (10BASE-T needs 10 Mbit/s; SPI at clk/8 gives about 5 Mbit/s of payload). |
| P5 | Packet buffer in another engine's SRAM | ADOPTED | MEM instructions (02, 08). Full Ethernet frames up to 120 bytes at line rate; chosen over FIFO chaining and a faster host link (19). |
| P6 | Single-cycle edge detection without the second synchroniser flop for already-synchronous inputs | REJECT | All pins are asynchronous to the chip clock; two flops are required for metastability safety. |
| P7 | Input sampling at both clock edges | REJECT | Doubles timing complexity; clock recovery in the line coder already centres samples. |

## 4. Power

| # | Idea | Verdict | Reason / evidence |
|---|---|---|---|
| W1 | Clock gating of register groups | ADOPTED | 64 latch-based gates (`sg13cmos5l_lgcp_1`), level-balanced clock tree. 3.4 to 6 times lower power on protocol traffic (18, section 14 below). |
| W2 | SRAM read only when the output must change | ADOPTED | Read on a possible PC change, a host access, one restore read after the host or a borrower, and buffer pointer moves (08). |
| W3 | Freeze the timer and divider of disabled engines | ADOPT already | Both only count while enabled. |
| W4 | Operand isolation of the CRC and coder | EVALUATE | Their inputs only change when used. |

## 5. Physical design

| # | Idea | Verdict | Reason / evidence |
|---|---|---|---|
| D1 | Macros along the bottom edge, flipped so their pins face the logic, on the power-column grid | ADOPT | Follows the Tiny Tapeout CMOS5L SRAM recipe; I/O pins are on the top edge, so the macro row is far from the pins and leaves the top area for the host interface. |
| D2 | Placement density | ADOPTED 40 | Run 3 at 60 could not route (Metal3 95%). 45 routed run 8 and run 16. The final design needs 40 together with a global-routing derate of 0.2 (section 14). |
| D3 | Each engine's logic near its own macro | MEASURED | Fences per engine (runs 10 to 12) cost 32% more wire and were dropped; SRAMs moved to the engines' natural places (run 17) gained 2 ns; timing-driven placement (runs 15, 16) gained 6 ns and is used. See 17 Place and route journey. |
| D4 | Hold-fix buffers | MEASURED | The flow inserts them (about 3,000 in runs 5 and 8); hold met in every corner. |
| D5 | Antenna diodes | ADOPT (flow default) | Precheck must pass. |
| D6 | IR drop | MEASURED | Run 8: worst-case drop 0.11 mV (0.01% of the supply); all power shapes connected through the stripe step. |
| D7 | Gate-level simulation on the routed netlist | ADOPT | Required by the competition FAQ ("strongly recommended"); the gl_test job runs `test/`. |
| D8 | Inputs on one side of the die, outputs on the other | NOT ALLOWED | Tiny Tapeout fixes the pins: the flow applies the template's pin layout, all 24 user pins plus clock and reset on the top edge at about x = 50 to 190 um, in a fixed order. Moving them fails the precheck. What we control is where the logic that uses them sits: the host interface and pin crossbar are top-level logic, placed in the band along the top edge next to the pins. |
| D9 | SRAM macros in the middle of the die | REJECTED | A macro blocks routing over itself. In the middle, the four macros (about 950 um wide together) would cut the logic in two, and every wire crossing them would detour on Metal3, the only horizontal signal layer, which was the bottleneck in run 3. Along the bottom edge the logic stays one block and the macro pins face it. |
| D10 | Rotate the macros (90 degrees) | REJECTED | The macro's power pins are vertical Metal4 columns that must sit under the tile's vertical Metal4 stripes; a rotated macro has horizontal columns that no stripe can reach. Orientation FS (flipped) keeps the columns vertical and turns the signal pins toward the logic. Standard cells are placed one by one, so there is no "module" to rotate. |
| D11 | Decoupling capacitors | ADOPTED (flow default) | The flow fills free space with `sg13cmos5l_decap_*` cells; with a 0.01% IR drop the supply is solid. |

### The floorplan

The floorplan is where the big pieces sit on the die. The figure is drawn to scale (1 unit = 100 um) and shows the design of record (run 16). The die is 1724.16 x 710.64 um. The four SRAM macros (236.8 x 64.36 um each) sit side by side along the bottom edge at x = 3.36, 273.12, 542.88 and 812.64 um (y = 3.78 um), flipped (orientation `FS`) so their pins face up toward the logic. The Tiny Tapeout I/O pins are on the top edge between about x = 29 and x = 191 um. The standard-cell logic is placed by the tool in the space above and beside the macros, with timing-driven placement. The light vertical lines are the tile's Metal4 power stripes, every 44.96 um (`FP_PDN_VPITCH`), matched to the SRAM power columns (positions drawn approximately). Other arrangements (one SRAM per quarter with engine fences, two SRAMs on the top edge) were tried and measured; 17 Place and route journey draws each of them.

```schemdraw
for k in range(39):
    x = 0.0615 + 0.4496 * k
    d += elm.Line().at((x, 0)).to((x, 7.1064)).color('#d5dde8').linewidth(0.6)
d += elm.Rect(corner1=(0, 0), corner2=(17.2416, 7.1064)).at((0, 0)).theta(0).color('#1d2b3a')
for n, x in enumerate([3.36, 273.12, 542.88, 812.64]):
    d += elm.Rect(corner1=(x / 100, 0.0378), corner2=(x / 100 + 2.368, 0.0378 + 0.6436), fill='#fff4e5').at((0, 0)).theta(0).color('#c98a1c')
    d += elm.Rect(corner1=(x / 100 + 0.5, 0.2), corner2=(x / 100 + 1.87, 0.52), fill='#fff4e5').at((0, 0)).theta(0).color('#fff4e5')
    d += elm.Label().at((x / 100 + 1.184, 0.36)).label('imem%d SRAM' % n, fontsize=9)
d += elm.Line().at((0.29, 7.1064)).to((1.91, 7.1064)).color('#1f4e8c').linewidth(5)
d += elm.Label().at((1.1, 7.5)).label('I/O pins (x 29 to 191 um)', fontsize=9)
d += elm.Rect(corner1=(3.6, 3.8), corner2=(13.6, 4.2), fill='white').at((0, 0)).theta(0).color('white')
d += elm.Label().at((8.6, 4.0)).label('standard-cell logic: 4 engine slices, host SPI, registers, pin crossbar', fontsize=10)
d += elm.Label().at((8.6, -0.45)).label('die 1724.16 x 710.64 um (8 x 4 tiles)', fontsize=9)
```

Why this arrangement (verdicts D1, D3 and D8 to D10 above): the macros on the edge leave the logic one connected block, so no wire has to go around a macro on Metal3, the only horizontal layer; flipping the macros points their pins at the logic; with the pins at the top left and the pin crossbar near the centre, this arrangement routed with the most margin of all the arrangements measured (worst cut line 77% of the Metal3 capacity), and timing-driven placement then closes the SRAM-to-register paths at 50 MHz.

## 6. Capability per area (what extra area buys)

| # | Idea | Verdict | Reason |
|---|---|---|---|
| C1 | 4 engines -> 6 or 8 engines | EVALUATE | Each engine is about 1/5 of the logic. If the 8x4 area has room after PnR, more engines allow more concurrent protocols. Pins (16) and host bandwidth limit the value of more than 4-6 engines. |
| C2 | Hardware Manchester decoder for 10BASE-T receive | EVALUATE | Completes the Ethernet stretch goal (TX is done in hardware). |
| C3 | Hardware SE0 / EOP detector for USB | EVALUATE | Helps USB receive; today a program can detect SE0 with WAIT on both data lines. |
| C4 | Instruction-level interrupts between engines (IRQ-triggered vectors) | EVALUATE | Lets one engine start another with no host involvement (already possible with IRQ waits). |

## 7. Flow runs: place-and-route journal (Tiny Tapeout LibreLane flow on GitHub Actions)

Every run of the competition flow, what it showed, and what was changed because of it. The flow is LibreLane 3.1.0.dev4 (3.1.0 from section 15 on) with OpenROAD, PDK ihp-sg13cmos5l, tt-gds-action `ttihp27a`, die 1724.16 x 710.64 um (8x4 tiles). The flow runs on GitHub Actions (the `gds` workflow, see 16 Tools, commands and reports); a run that is still going after 6 hours is stopped by GitHub.

### The steps of the flow

```hflow
Lint | Verilator -then-> Synthesis | Yosys + ABC to IHP cells -then-> Floorplan and PDN | macros, power stripes -then-> Global placement | cells spread on the die -then-> CTS and repair | clock tree, timing fixes
Global routing | plan wires per tile -then-> Detailed routing | exact wires and vias | you -then-> Checks | STA, DRC, LVS, antenna -then-> GDS and precheck | Tiny Tapeout rules
```

**Routing in a few words.** On CMOS5L only three metal layers carry signal wires: Metal2, Metal3 and Metal4 (Metal1 is used inside the cells, and the vertical Metal4 power stripes also take part of Metal4). The global router cuts the die into a grid of small square regions called **routing tiles** (GCells). Each tile has a fixed number of wire **tracks** on each layer. Global routing assigns every connection to a chain of tiles and layers. If more wires want to pass through a tile on a layer than it has tracks, the excess is **overflow**. Detailed routing then has to draw real wires; with overflow it must detour and rip up wires again and again, and it may never finish.

### The runs

| Run | Commit | Result | What it showed | Change made |
|---|---|---|---|---|
| 1 | 8a2c831 / 08933d0 | failed at lint | `MODMISSING`: the flow could not find the SRAM macro module (the macro blackbox was missing) | `src/sram_bb.v` blackbox, `MACROS` and `PDN_MACRO_CONNECTIONS` in `src/config.json`, the `Project.ExtendPowerStripes` step (from the Tiny Tapeout CMOS5L SRAM example, which is adapted from Ken Pettit's CMOS5L SRAM design) |
| 2 | dd2745a | failed at global placement | `GRT-0010 Instance _51418_ is not placed`: synthesis had used the I/O pad cell `sg13cmos5l_IOPadOut16mA` as a buffer (issue PD1 in 13 Issue log) | `src/synth_exclude.cells`, `src/pnr_exclude.cells` (PDK lists plus all 22 I/O cells) |
| 3 | 1fb4404 | cancelled at the 6-hour limit in detailed routing | Placement, CTS, timing repair, global routing (62 min) and antenna repair passed. Detailed routing stalled at 20 violations. Global routing report: Metal2 83%, **Metal3 95% (11,151 overflow)**, Metal4 33%; wirelength 4.47 m; 41,410 instances; utilisation about 50% (flow synthesis 504k um^2 with the default DELAY 4 strategy) | Run 4: `SYNTH_STRATEGY AREA 0`, `PL_TARGET_DENSITY_PCT 45` |
| 4 | ac96606 | cancelled by us | Stopped to analyse the congestion fully before using another 6 hours (see below) | Engine slices (configuration registers next to each engine) |

| 5 | af50bd9 | full flow finished in 1 h 29 min, then failed the setup check | Routing converged: 0 DRC, LVS clean, 0 antenna violations, hold met in every corner. Setup met in the typical (+4.26 ns) and fast (+9.42 ns) corners but not in the slow corner: worst slack -5.38 ns, 557 failing paths, total -659 ns. 125 max-slew and 21 max-cap warnings (reported, not errors). Standard-cell utilisation 36.8%, 31,837 cells, 2,377 flops, global-route wirelength 2.67 m | Run 7: line-coder path cut in the RTL, `CLOCK_PERIOD` 25, post-routing timing and slew/cap repair |
| 6 | 341646f | cancelled by us | Queued for hours during a GitHub Actions outage; it had the old 20 ns settings and would have failed like run 5 | none |
| 7 | f8a87b3 | failed after 15 min at step 45 (post-routing timing repair) | Steps 1-44 passed, including the new slew/cap repair after global routing (step 42). The post-routing timing repair then upsized and added cells and re-ran global routing, which ended with overflow (`GRT-0116`), so `GRT_ALLOW_CONGESTION` 0 stopped the run as designed | Run 8: `RUN_POST_GRT_RESIZER_TIMING` 0, keep step 42 and the 25 ns period |
| 8 | c4a3adf | full flow finished in 2 h 11 min, then failed the setup check by a small margin | Routing clean (0 DRC after detailed routing, no global-route overflow, Metal3 63.7%), LVS clean, 0 antenna violations, hold met. Setup: typical +9.01 ns, fast +14.61 ns, slow **-0.77 ns** on 52 paths, all from `imem1` into engine 1's receive FIFO words (40), pin directions (10) and pin values (2). The worst path ran through `buf_1` fanout chains with 1.0 to 1.6 ns slews: the library's slew limit is 2.5 ns, so the repair step never touched them | Run 9: `CLOCK_PERIOD` 28, `MAX_TRANSITION_CONSTRAINT` 1.0, `PL_RESIZER_SETUP_SLACK_MARGIN` 0.5 |
| 9 | 9b89ac3 | cancelled by us after a few minutes | Stopped to first optimise the RTL timing paths (section 10) and to keep each engine next to its own SRAM (section 11), so the next run tests all the improvements together | Run 10: RTL path optimisation, macros one per quarter, engine placement regions, plus the run 9 settings |
| 10 | 0460dba | failed after 72 min at global routing (`GRT-0229`, edge usage over the limit) | The region steps ran, but only 39% of the cells were labelled (9,888 of 25,209; 151,000 um^2 left as top level). The fences kept those cells out of the engine columns, so they were squeezed into the top band: 26 to 39% of the placement tiles overflowed and global routing could not fit the wires. Cause: a bug in the labelling script (the database's Python bindings return a new object for every `getNet()` call, and the script used those objects as dictionary keys, so labels never spread from net to net) | Run 11: nets keyed by their database id; a guard that creates no regions if less than 85% of the cell area is labelled; offline test made to return new objects like the real bindings |
| 11 | 2c5a76f | failed in minutes at `Project.EngineRegions` | `AttributeError: 'dbNet' object has no attribute 'getId'`: these database bindings have no `getId()` on nets | Run 12: nets keyed by name (unique in the design); the step made fail-safe (any error removes partial regions and placement continues without them, as in run 8); the offline test has no `getId()` either |
| 12 | 642059b | failed after 26 min at global routing (`GRT-0116`, congestion) | The region step worked: 98% of the cells labelled (24,716 of 25,209), engines 78,000 to 90,000 um^2, regions created and removed. But the floorplan needed 32% more wire than run 8 (3.49 m against 2.65 m): Metal3 72% with 4,108 overflow (run 8: 64%, none), 11.6% of the placement tiles overflowed (run 8: about 6%). Each engine talks to the top-level hub through about 150 wires, and the hub sits by the pins at the top left, so spreading the engines over the whole die made engines 2 and 3 send their buses over a millimetre on Metal3, the only horizontal layer | Run 13: hub region at the top centre, engine regions at 40% instead of 36% (more compact), global-routing derate 25% instead of 30%. In parallel, the `safe-baseline` branch: run 8's floorplan with only the low-risk fixes |
| 13 | 0081f26 | cancelled by us after 20 min | The netlist and placement analysis of section 13 predicted that moving the hub would make the worst Metal3 cut line worse (1.29 of capacity), and showed that the fences themselves create long wires | Engine regions switched off; `main` set equal to `safe-baseline` (run 8 floorplan with the low-risk timing fixes) |
| **14** | bb86182 (`safe-baseline`) | **passed: GDS, precheck and gate-level test** (flow 1 h 14 min) | Run 8's floorplan with the RTL depth cut, 1 ns slew limit, 0.5 ns setup target and 28 ns clock. Routing: global route with no overflow (Metal3 55%, run 8: 64%), detailed routing 0 DRC, LVS "circuits match uniquely", 0 antenna violations. Timing at 28 ns: setup slack slow corner **+3.52 ns**, typical +12.74 ns, fast +18.16 ns; hold +0.12 ns (fast) and better elsewhere. Precheck: every check passes, including the full KLayout SG13CMOS5L DRC. Gate-level test on the routed netlist: both tests pass. Standard-cell utilisation 36.9%, 105,881 instances, routed wire 1.84 m, power 6.8 mW (typical, flow estimate). Only the `viewer` job failed: it publishes to GitHub Pages, which is not enabled on the private repository | Reports in `results/pnr`, `results/sta`, `results/precheck`, `results/gl` |
| **15** | a255e57 (`exp-td`) | **passed: GDS, precheck and gate-level test** | Run 14 plus timing-driven global placement (`PL_TIMING_DRIVEN`). Setup slack at 28 ns: slow **+9.52 ns** (run 14: +3.52), typical +16.21, fast +18.33; hold +0.11 ns. Global route Metal3 64% (run 14: 55%), no overflow; 0 antenna violations | Adopted on `main`. Next: `exp-td-20`, the same design signed off at 20 ns (50 MHz) in every corner |
| **16** | 804d58a (`exp-td-20`) | **passed: GDS, precheck and gate-level test at 20 ns (50 MHz)** (flow 1 h 25 min) | Run 15 with `CLOCK_PERIOD` 20. Setup slack: slow **+0.92 ns**, typical +8.08 ns, fast +12.31 ns; hold +0.11 ns (fast). Global route Metal3 57%, no overflow; detailed routing 0 violations; LVS match; 1 net reported by the flow's antenna check (the precheck's DRC passes). 36.5% utilisation, 106,520 instances, routed wire 1.78 m, power 9.4 mW at 50 MHz (typical, flow estimate) | **The design of record**: adopted on `main`; sign-off reports in `results/` are from this run |
| **17** | e54460c (`exp-2x2b`) | **passed: GDS, precheck and gate-level test** (28 ns) | SRAMs moved to the engines' natural places (two top, two bottom), no timing-driven placement, small global-route overflow left to detailed routing (violations 64, 52, 6, 0 over the last iterations). Setup slack slow **+5.51 ns** (run 14: +3.52), typical +13.83, fast +17.93 | Both levers help: 2 x 2 SRAMs about +2 ns, timing-driven placement about +6 ns. Next: `exp-2x2-td-20`, both together at 20 ns |
| 18 | 35538d9 (`exp-2x2-td-20`) | failed: 1 detailed-routing violation left | 2 x 2 SRAMs plus timing-driven placement at 20 ns. Global route: Metal3 63% with 315 overflows (run 16: 57%, none); detailed routing ended with 1 violation it could not clear. Timing met: slow +0.67 ns (run 16: +0.92), typical +7.95 ns; LVS clean | Not adopted: worse than run 16 on routing and on timing. With timing-driven placement already pulling the critical cells together, moving the SRAMs to the top edge only added Metal3 traffic. Run 16 stays the design of record |

Run 4 to run 5 used the engine slices, the area-oriented synthesis and placement density 45, and two "fail fast" settings in `src/config.json`: `GRT_ALLOW_CONGESTION` 0 (global routing stops the run if any overflow remains, so a congested floorplan costs about an hour instead of six and still leaves the full reports) and `DRT_OPT_ITERS` 40 (caps detailed routing). Together they turned a run that could not route in 6 hours into one that routes cleanly in 1.5 hours.

### Diagnosis of run 5 (setup timing in the slow corner)

**What the check means.** Static timing analysis (STA) checks every path from one flip-flop to the next: the data must arrive before the next clock edge, minus the capturing flop's setup time and a 0.25 ns clock uncertainty. The flow checks three corners: fast (1.32 V, -40 C), typical (1.20 V, 25 C) and slow (1.08 V, 125 C). Cells are about 1.6 times slower in the slow corner than in the typical one. The Tiny Tapeout flow requires setup to pass in **every** corner.

**The worst path, step by step** (from `56-openroad-stapostpnr/nom_slow_1p08V_125C/max.rpt` in the run 5 artifact):

```hflow
Clock tree | 1.17 ns to the SRAM -then-> SRAM imem1 | clock to output 5.37 ns | you -then-> Decode | about 30 gates and fanout buffers -then-> Pin-write unit | rotate and mask, 16 bits -then-> coder_lvl flop | data at 25.77 ns
```

| Part of the path | Time (ns) |
|---|---|
| Clock edge to the SRAM clock pin | 1.17 |
| SRAM clock to `A_DOUT[1]` | 5.37 |
| Decode, execute, pin-write unit, line-coder next state | 19.23 |
| Data arrives at `eng[1].u_slice.u_eng.coder_lvl` | 25.77 |
| Required (next edge 20 ns, plus the capture clock tree, minus setup and uncertainty) | 20.40 |
| Slack | -5.38 |

The 557 failing paths sort into three groups:

| Group | Endpoints | Worst slack (ns) |
|---|---|---|
| Line-coder level (`coder_lvl`, `line`) through the pin-write unit | 8 flops, all four engines | -5.38 |
| Pin values and directions (`pins_out_r`, the per-engine `pdir`) | 127 | -3.06 |
| Receive FIFO words (autopush and PUSH) | 254 | -2.80 |
| CRC registers | 109 | -1.80 |
| SRAM address and write inputs (next PC) | 10 | -1.63 |
| OSR, Y, shift counters, serializer buffer, ISR, PC, X | 49 | -0.91 to -0.29 |

**Why it happens.** The engine is built to run one instruction per clock with no fetch stage: the SRAM is read with the address of the next PC (`fetch_pc`), so on the clock edge the SRAM output already holds the instruction, and decode plus execute happen in the same cycle (see 08 Program memory). That removes a cycle from every jump, which programs rely on for exact bit timing. The price is that every path starts with the SRAM's clock-to-output time, 5.37 ns in the slow corner, a quarter of the 20 ns cycle before any logic runs.

**The fix, and why each part.**

1. **RTL: take the line level from the pin register (outlier group).** On a raw pin write (`SET PINS` or `MOV PINS` while the coder is on), the line coder must learn the new pin level. The old code took it from `nx_pout[out_base]`, the output of the full pin-write unit, in the same cycle, so the 16-bit rotate-and-mask sat in front of the coder flops. Now a flag `line_pend` is set, and one clock later the level is read from `pins_out_r[out_base]` (`line_e`). Nothing can observe the difference: the raw write also takes the pin away from the coder (`coder_own` = 0) for that clock. The engine bench compares `line_e` and `lvl_e` against the reference model every clock, so the change is checked cycle by cycle. This removes about 2.3 ns from the worst group.
2. **Flow: sign off at 25 ns (40 MHz) in the slow corner.** After step 1 the worst path is about -3.1 ns at 20 ns, so 25 ns leaves about 1.9 ns of margin in the slow corner. The typical corner already met 20 ns with 4.26 ns to spare, so a demo board at room temperature runs at 50 MHz as all the benches assume.
3. **Flow: slew and capacitance repair after global routing** (`RUN_POST_GRT_DESIGN_REPAIR`). The worst path showed chains of the smallest buffers (`buf_1`) on decode nets with slews of 0.4 to 1.3 ns. Repairing with the real global-route wires fixes most max-slew and max-cap warnings. Timing repair after global routing (`RUN_POST_GRT_RESIZER_TIMING`) was tried in run 7 and removed: the cells it added made the re-route overflow, and on a die where Metal3 is the only horizontal signal layer, routability comes first.

**Alternatives considered.**

| Option | What it costs | Verdict |
|---|---|---|
| Register the SRAM output (a fetch stage) | Every jump and every pin event costs one more clock; the cycle-exact model, all examples and the bit timing of every protocol would change; about 64 more flops | Rejected for this tape-out; the cleanest fix if a 60 MHz worst-case clock is ever needed |
| Only check the typical and fast corners (`TIMING_VIOLATION_CORNERS`) | Nothing in area, but hides a real failure at high temperature and low supply | Rejected: a chip must work at every corner it is checked at |
| Timing-driven placement (`PL_TIMING_DRIVEN`) | Pulls critical cells together, which re-crowds Metal3 (the run 3 problem) | Rejected for now; keep routability first |
| 25 ns sign-off plus RTL cut plus post-route repair | 40 MHz guaranteed in the worst corner instead of 50 MHz | **Chosen** |

### Run 8 to run 9: closing the last 0.77 ns

Run 8 proved the routing and the RTL fix: the slow-corner worst slack went from -5.38 ns (run 5, 557 paths) to -0.77 ns (52 paths), and the typical corner kept 9 ns of margin at 25 ns. Three changes close the rest, each from a different side:

| Change | Side | What it does | Why it is safe |
|---|---|---|---|
| `MAX_TRANSITION_CONSTRAINT` 1.0 ns | physical design | The library allows slews up to 2.5 ns, so the long `buf_1` chains on decode nets (1.0 to 5.6 ns slews, 116 max-slew warnings) were legal and never repaired. A 1 ns limit makes design repair upsize or split them, which shortens every slow path, not only the 52 failing ones | It acts before routing, so it cannot cause a re-route overflow like run 7; Metal3 is at 63.7% with no overflow |
| `PL_RESIZER_SETUP_SLACK_MARGIN` 0.5 ns | physical design | Post-CTS timing repair aims for +0.5 ns instead of +0.05 ns, so the real wires after routing (which cost about 1 to 2 ns on run 8's worst paths) do not eat all the slack | Same step as before, only a stricter target; repair after global routing stays off |
| `CLOCK_PERIOD` 28 ns | specification | About 3 ns of extra margin in the slow corner (35.7 MHz at 1.08 V and 125 C) | The typical corner met 25 ns with 9 ns to spare (about 62 MHz), so the board still runs at 50 MHz at room temperature |

The design-side lever, a fetch pipeline stage after the SRAM, stays in reserve (alternatives table above): it would remove the SRAM's 5.4 ns from every path but changes the cycle timing of every program.

Run 9 was cancelled before it finished; run 10 adds the RTL optimisation of section 10 and the engine regions of section 11 to these three settings. Its results will be added here.

### Diagnosis of run 3

The figure shows how full each signal layer was after global routing in run 3 (from the run's global routing report). The shaded band at 85-90% is the usable capacity once 10-15% is held back for detailed routing (rule R5 in section 9).

```schemdraw
rows = [('Metal2', 83, '#8fb4e3', '83%'), ('Metal3 (horizontal)', 95, '#d9534f', '95%, overflow 11,151'), ('Metal4 (vertical)', 33, '#8fb4e3', '33%')]
for k, (name, pct, col, txt) in enumerate(rows):
    y = -1.2 * k
    d += elm.Rect(corner1=(0, y), corner2=(10, y + 0.7)).at((0, 0)).theta(0).color('#9fb3c8')
    d += elm.Rect(corner1=(0, y), corner2=(pct / 10, y + 0.7), fill=col).at((0, 0)).theta(0).color(col)
    d += elm.Label().at((-0.2, y + 0.35)).label(name, loc='left', halign='right', fontsize=10)
    d += elm.Label().at((10.3, y + 0.35)).label(txt, halign='left', fontsize=10)
d += elm.Rect(corner1=(8.5, -2.6), corner2=(9.0, 0.9), fill='#eaf7ee').at((0, 0)).theta(0).color('#8ccaa0')
d += elm.Label().at((8.75, 1.25)).label('85-90%', fontsize=9)
d += elm.Label().at((0, -3.1)).label('0%', fontsize=9)
d += elm.Label().at((10, -3.1)).label('100%', fontsize=9)
```

- The overload is **global, not local**. Metal3 carries the horizontal wires and is 95% full everywhere; 22% of the routing tiles overflowed already in placement. Spreading cells (lower density) helps a hot spot, not a globally full layer.
- Metal4 is two-thirds empty because the tile's vertical Metal4 power stripes (44.96 um pitch, plus the extra stripes over the SRAM macros) and the macros themselves take much of it, and because a wide, short die (1724 x 711 um) makes most long wires horizontal.
- So the fix must **reduce total wire demand**: fewer cells (area-oriented synthesis), fewer wide buses crossing the chip (engine slices), less wide multiplexing logic inside each engine (shared shifters), and placement that keeps each engine compact next to its own SRAM.

**Why this reasoning works.** Total horizontal wire demand is roughly the number of connections times their horizontal length. A layer that is full everywhere means the total demand is too high for the total supply; moving cells around only moves the demand. The supply is fixed by the die and the layer stack. So only lowering demand helps: fewer cells to connect, shorter wires (keep related logic together), and fewer wide buses that must cross the die.

## 8. Engine feature-cost ablation

An **ablation** measures what a feature costs by removing it and measuring again. `results/synth/ablation/ablate.py` makes a copy of `pemu_engine` for each experiment, replaces some configuration input ports by constants, and synthesises it alone (with its FIFOs) with an area-oriented ABC script and the IHP sg13cmos5l typical liberty. Because the configuration is constant, synthesis removes all the logic that only that configuration controls; the area difference to the full engine is the cost of the feature. Raw numbers: `results/synth/ablation/results.txt` (the first `fixed_pin_bases` attempt is recorded there as `FAILED`; the second attempt gave the number below), per-experiment reports `area_<name>.txt`.

All areas are for one engine with its two FIFOs, in um^2. The full engine is 66,561 um^2 (the current RTL with shared shifters; it differs from the 67,682 um^2 of section 1 because the RTL and the ABC script differ). One bar mark = 500 um^2 saved.

| Experiment | What is tied to a constant | Area | Saved | Saved % | Bar | Flexibility it removes |
|---|---|---|---|---|---|---|
| full | nothing | 66,561 | | | | |
| no line coder | `tx_mode`, `tx_diff`, `stuff_n`, `stuff_any`, `rx_sync`, `rx_code` | 56,747 | 9,814 | 14.7% | `████████████████████` | NRZI, Manchester, bit stuffing, differential output, receive clock recovery: the USB and 10BASE-T stretch goals and CAN-style stuffing |
| fixed pin bases | `out_base`, `set_base`, `side_base`, `in_base` = 0 | 60,199 | 6,362 | 9.6% | `█████████████` | Running a program on any pins; four engines sharing 16 pins |
| fixed shift config | `shiftcfg` = 0 | 60,462 | 6,099 | 9.2% | `████████████` | Shift direction (MSB or LSB first), automatic push and pull, thresholds, CRC feeding |
| no CRC | `poly` = 0 | 61,939 | 4,622 | 6.9% | `█████████` | Any CRC up to 32 bits at line rate (D9 in 12 Design decisions) |
| no side-set | `side_count` = 0, `side_dir` = 0 | 64,556 | 2,005 | 3.0% | `████` | Moving a clock pin in the same instruction as data (SPI); open-drain clocks (I2C, D7) |
| no event | `ev_en`, `ev_pol`, `ev_pin`, `ev_pc` | 64,693 | 1,868 | 2.8% | `████` | Frame abort: SPI target frame end, USB reset, UART break (D11) |
| 8-bit clkdiv | `clkdiv` narrowed from 16 to 8 bits | 65,604 | 957 | 1.4% | `██` | Slow tick rates (long divider periods) |

**What the ablation teaches.**

- **Every feature is a flexibility feature.** Each row removes a way for a program to support a protocol: a line code, a pin map, a bit order, a checksum, a clock style, an abort, a speed range. Flexibility is the first judging criterion, so none of them is a good trade.
- **No single feature is the problem.** The most expensive one, the line coder, is 14.7% of one engine: 4 x 9,814 = 39,256 um^2, about 3% of the 1,225,000 um^2 die. Run 3 failed because a whole metal layer was full (section 7), and the whole netlist in that run was 504k um^2 (DELAY 4 synthesis); removing a feature would remove a few percent of the cells, not the overload.
- **So the routing fix belongs in the flow and in the wire structure, not in removing features**: area-oriented synthesis (fewer and smaller cells), lower placement density, a routing capacity derate, engine slices (configuration registers next to their engine instead of wide buses from the top level), and shared shifters inside the engine. The rules are in section 9.

## 9. Rules for designs with few metal layers

These rules come from the run 3 diagnosis and from general place-and-route practice for processes with few routing layers. The numbers in them are rules of thumb, not measurements of PEMU. They apply whenever only a few layers (here Metal2, Metal3 and Metal4) carry signals.

| # | Rule | Why | What PEMU does |
|---|---|---|---|
| R1 | Keep utilisation about 33-55% with 3 signal layers | Fewer layers means fewer tracks per tile, so cells must be spread further apart to leave room for their wires. Above about 55% even a well-placed design tends to run out of tracks. | Run 3 was at about 50%, the top of the range, because DELAY 4 synthesis inflated the netlist to 504k um^2. The Yosys estimate of v3 is 32% (section 1). |
| R2 | Diagnose overflow as uniform or local before changing anything | **Local** overflow (a few hot tiles, for example around a macro's pins) is fixed by spreading cells or moving them: lower density, placement guides, halos. **Uniform** overflow (a whole layer full, many tiles over) means total wire demand is above total supply; only reducing demand helps. | Run 3 was uniform: Metal3 95%, 22% of tiles overflowed already in placement (section 7). |
| R3 | Use area-oriented synthesis | A delay-oriented script upsizes cells and duplicates logic to shorten paths; every extra cell adds pins and wires. Its timing benefit is not needed if static timing of the area-oriented netlist still meets the 20 ns clock; that is checked in the same run. | `SYNTH_STRATEGY` `AREA 0` in `src/config.json` (was the default DELAY 4). |
| R4 | Keep a halo around every macro | A halo is a ring around a macro where no standard cells are placed. It leaves room for the wires that reach the macro's pins and for wires that go around the macro; without it, cells crowd the macro edge and its pins become a hot spot. | Macros sit on the bottom edge with their pins facing the logic (section 5, D1); no explicit halo is set in `src/config.json` yet; it is a candidate if the next run shows hot spots at the macro edges. |
| R5 | Derate global-routing capacity by 10-15% | Global routing only counts tracks; detailed routing also needs room for vias, pin access and spacing rules. If global routing is allowed to fill a layer to 100%, detailed routing has nothing left to work with. Telling the global router that each layer has 10-15% fewer tracks makes it spread wires early. | Run 3's global route filled Metal3 to 95% and detailed routing stalled for hours; the next run stops early on any overflow (`GRT_ALLOW_CONGESTION` 0). A capacity derate is not set in `src/config.json` yet; it is the next setting to add if global routing passes only with a nearly full layer. |

## 10. RTL timing optimisation (before run 10)

Run 8's 52 failing paths ended in the receive FIFO (40), the pin directions (10) and the pin values (2), all starting at the instruction coming out of the SRAM. Before changing anything more in the flow, the engine RTL was searched for logic that is deeper than it needs to be on those paths. Every change had to keep the behaviour bit for bit, and every change was measured.

**How it was measured.** Each version of the engine was synthesized with the IHP liberty and the same area-oriented ABC script the flow uses. `scripts/path_depth.py` then counts, for every register, the number of cells on the longest path from the `instr` input to its flip-flops. No timing engine runs locally, but on a fixed cell library and mapping script, fewer cells on a path means a faster path. Results: `results/synth/rtl_opt/depth.txt`.

**How it was proven equal.** `scripts/equiv_engine.sh` runs a formal equivalence check in Yosys: registers of the old and new engine are matched by name, then every next-state and output function is proven equal by SAT (`equiv_simple`, `equiv_induct`). Result for the chosen version: 1446 of 1446 equivalence points proven, 0 unproven. The full simulation regression then ran on the new RTL as well (section 8 of 11 Verification).

| Change | Before | After | Why it is faster or smaller |
|---|---|---|---|
| A. Mask of n ones | `(1 << n) - 1`: a shifter and a subtractor | thermometer code, bit k = `n > k` | 16 small comparators in parallel instead of two blocks in series |
| B. Mask for IN and OUT | `lowmask(arg + 1)` | `nmask`, bit k = `arg >= k` | no adder in front of the mask |
| C. Shift by n = arg + 1 | `x << n`, `x >> n` | `(x << 1) << arg`, `(x >> 1) >> arg` | the 1-bit shift is wiring; the shifter's select lines come straight from the instruction |
| D. Rotate for the pin-write unit | `(v << s) or (v >> (16 - s))` | upper half of `{v, v} << s` | one shifter, no subtractor |
| E. CRC width mask | OR of 32 shifted copies of POLY | suffix-OR chain, 31 OR2 gates | far fewer gates; POLY is configuration, so the chain's depth never matters |
| F. Right-justify a pushed word with a register-controlled shifter | `push_raw >> (16 - push_cnt)` | `{in_val, isr} >> (16 - isr_cnt)` | rejected: see the table below |

Longest path from the instruction (cells), per destination register:

| Register | Original | A+B+D+E | C alone | F alone | All six | **Chosen: A to E** |
|---|---|---|---|---|---|---|
| receive FIFO words | 45 | 39 | 47 | 49 | 50 | **37** |
| ISR | 30 | 29 | 31 | 47 | 49 | **31** |
| OSR | 29 | 30 | 30 | 45 | 47 | **31** |
| pin directions | 48 | 44 | 52 | 43 | 43 | **44** |
| pin values | 47 | 45 | 50 | 42 | 42 | **42** |
| CRC | 38 | 34 | 36 | 33 | 32 | **35** |
| deepest of all | 48 | 45 | 52 | 49 | 50 | **44** |
| engine area (um^2) | 67,873 | 67,977 | 67,794 | 69,416 | 69,481 | **67,928** |

What the numbers say:

- **A to E together are the winner**: the deepest path drops from 48 to 44 cells and the receive-FIFO path (most of run 8's failures) from 45 to 37, for 55 um^2 more per engine (0.08%).
- **C alone looks worse** (52), but with A, B, D and E it gives the best result. Logic synthesis restructures the whole cone, so changes must be measured in combination, not one by one.
- **F was rejected although it is correct**: it turns two shifters in series into two in parallel, but with it the synthesis tool restructured the shared shift logic: the paths into the ISR and OSR became 17 to 19 cells deeper, and the engine grew by 1,600 um^2. It is a good example of why every "obvious" optimisation is measured.

**Ideas checked and not used:**

| Idea | Why not |
|---|---|
| One-hot state encoding | The only state machine is the host SPI's 3-state byte sequencer, which is shallow and not timing-critical; one-hot would add a flop for nothing. The engine has no state machine; its "states" are the instruction being executed. |
| One-hot decoded opcode register | Would need the instruction one clock earlier, which is a fetch pipeline stage (section 12). |
| Remove the reset from the FIFO data flops (smaller, one gate less on the write path) | A host read of an empty FIFO would return an unknown value, and the competition rules require a known state after `rst_n`. |
| Adder trees and multipliers | The engine has no multiplier and no multi-operand sums; its arithmetic is single counters and comparisons, already single adders. |

## 11. Engine placement regions (run 10)

**The problem.** Global placement puts cells where their wires are shortest overall, but nothing told it that engine e's logic belongs above SRAM e. With the four macros side by side on the left 1,050 um of the die, the engines' logic could spread anywhere. All of run 8's remaining failing paths started at `imem1`.

**The method.** Two custom flow steps, `Project.EngineRegions` and `Project.ClearEngineRegions`, in `librelane_plugin_engine_regions.py` and `odb_engine_regions.py`:

```hflow
Netlist | flat, generated names -label-> Engine regions | cells to columns | you -fence-> Global placement | engines in columns -then-> Clear regions | fences removed -then-> Repair and CTS | whole core free
```

1. **Find each engine's cells.** Synthesis flattens the design, so most cells have generated names like `_24655_`, but many nets keep their RTL names (`eng[1].u_slice.u_eng.isr`, `imem1.addr`, `u_host.cmd`). Those nets seed the labels. A cell takes the label carried by at least 75% of its labelled nets, then an unnamed net takes the label of at least 75% of its labelled cells, and this repeats until nothing changes (8 passes). Nets with more than 40 pins (clock, reset, the configuration write bus) never vote, so they cannot pull cells from one engine into another. A cell that touches several engines (the pin crossbar, the register read multiplexer) gets no majority and stays top-level. Tried offline on run 8's netlist: 98% of the cells get an engine, and the four engines come out within 8% of each other. (Run 10 showed that the offline test must behave like the real database bindings, which hand out a new Python object for every `getNet()` call: the first version of the script keyed nets by those objects, labelled only 39% of the cells in the real flow, and caused global-routing congestion. Nets are now keyed by their name (run 11 showed these bindings have no `getId()`), the offline test returns new objects the same way and reproduces the run 10 numbers with the old script, and a guard skips the regions entirely if less than 85% of the cell area gets a label, which falls back to the placement of runs 5 and 8.)
2. **One region per engine.** The column above SRAM e, split halfway between neighbouring macros (about 430 um wide), from the bottom of the core up to the height that gives the engine's cells 36% utilisation (below the 45% placement density, with room for the placer's routability inflation). The band along the top edge stays free for the top-level logic next to the pins.
3. **Only during global placement.** OpenROAD treats regions as fences: cells of a region must stay inside, and cells outside may not enter (checked in the OpenROAD source: `gpl` places each region's group separately and blocks the region for all others; `dpl` refuses a non-member inside a region). The resizer does not put the buffers it adds into a region, so with fences left in place, an engine's repair and hold buffers (about 9,000 in run 8) would be pushed outside its own column. The regions are therefore removed right after global placement: the engines keep their clustered positions, and every later step works on the whole core.

**Why the macros moved.** A column needs room: an engine is about 80,000 um^2 of cells, which at 36% needs about 220,000 um^2, a column about 430 um wide and 550 um tall. With the macros side by side the columns would be 270 um wide and would not fit under the top band. One macro per quarter, at x = 3.36 + k x 44.96 um (k = 2, 12, 21, 31), keeps every macro on the power-stripe grid and gives four equal columns.

| Option | Verdict |
|---|---|
| Regions only during global placement (chosen) | Engines start next to their SRAM; buffers and legalisation are free |
| Fences for the whole flow | Rejected: repair, CTS and hold buffers would be pushed out of the engine columns |
| Timing-driven placement (`PL_TIMING_DRIVEN`) | Kept off: it pulls critical cells together and re-crowds Metal3, the run 3 problem |
| Keep the hierarchy in synthesis and place by module | Rejected: blocks optimisation across module borders (more area) and is not needed, since the net names already identify the engines |

**Run 12 result and the run 13 change.** With the labelling fixed, run 12 placed each engine above its own SRAM as intended, but global routing overflowed: total wire length rose by 32% over run 8. The engines are not islands: each one exchanges about 150 signals with the top-level hub (pin values and directions, ownership, register bus, FIFO data, IRQs), while the hub needs only 24 wires to the pins. With the hub next to the pins in the top-left corner, engines 2 and 3 ran those buses over a millimetre on Metal3, the only horizontal signal layer. Metal4, the vertical layer, was only 31% full, so the cure is shorter horizontal runs, not more layers: Tiny Tapeout allows signals on Metal2 to Metal4 only (TopMetal1 is reserved for the chip's power grid, and CMOS5L has no Metal5). Run 13 therefore puts the hub cells in a 300 um region at the top centre (each engine's bus then runs up its column on vertical layers and only a short way along the top), packs the engines at 40% instead of 36%, and lets global routing use 75% of each tile's tracks instead of 70% (`GRT_ADJUSTMENT` 0.25, as the router itself suggested in run 7).

## 12. Buffers, inverters, fan-out and pipelining

**Buffers and inverters are inserted by the flow, under limits we set.** The resizer (OpenROAD `repair_design` and `repair_timing`) adds buffers and inverter pairs, splits high fan-out nets, clones gates that drive many loads, and upsizes or downsizes cells; the hold repair adds delay buffers on paths that are too fast. Hand-placed buffers in the RTL would be removed or resized by synthesis anyway. What we control are the limits:

| Setting | Value | Effect |
|---|---|---|
| `MAX_FANOUT_CONSTRAINT` | 10 | no net drives more than 10 inputs; larger nets get a buffer tree |
| `MAX_TRANSITION_CONSTRAINT` | 1.0 ns (from run 9) | slow nets get upsized drivers or buffers (the library alone allows 2.5 ns, which left slow `buf_1` chains on the critical paths of run 8) |
| `PL_RESIZER_SETUP_SLACK_MARGIN` | 0.5 ns (from run 9) | timing repair after clock-tree synthesis aims for 0.5 ns of spare time, to absorb the real wires added by routing |
| `PL_RESIZER_HOLD_SLACK_MARGIN` | 0.1 ns | hold buffers until every short path has 0.1 ns to spare; hold has been met in every corner since run 5 |
| `RUN_POST_GRT_DESIGN_REPAIR` | on | slew and capacitance repair again with real global-route wires |
| `RUN_POST_GRT_RESIZER_TIMING` | off | tried in run 7: its re-route overflowed Metal3 |

**Fan-in.** Wide functions (the 8-way source multiplexer, the 16-bit compares, the pin-write merge) are already balanced trees after synthesis. The RTL changes in section 10 removed the adders and subtractors that sat in front of shifter and mask select lines, which is the fan-in problem that synthesis cannot fix by itself.

**Pipelining: checked, not needed for this tape-out.** The only stage that would remove the SRAM's 5.4 ns (slow corner) from every path is a fetch register between the SRAM and decode. It would make every jump, wait and pin event one clock later, change the cycle timing of every program and of the reference model, and add about 64 flops. With the RTL optimisation, the engine regions and the 28 ns sign-off, run 8's numbers give at least about 2 ns of margin in the slow corner even before the RTL and placement improvements. A fetch stage stays the documented next step if a faster worst-case clock is ever needed. Other pipeline cuts (between decode and the pin-write unit, or before the FIFO write) would split a single instruction across two clocks, which breaks the one-instruction-per-tick timing that protocols depend on.

## 13. Netlist and placement analysis before choosing the floorplan (runs 8 and 12)

Runs 10 to 12 tried a floorplan idea and learned only that it failed. Before another run, the netlist and the real placements were analysed with the methods of physical-design practice, so the next floorplan is chosen on numbers. The tool is `scripts/placement_analysis.py`; it reads the placed design (DEF) that the flow writes after clock-tree timing repair, just before global routing, so the comparison is at the same point for every run.

### Methods used, and why each

| Method | What it measures | Why it applies here |
|---|---|---|
| Block connectivity matrix (dataflow-driven floorplanning) | nets between each pair of clusters: the four engines, the top-level hub (host SPI, synchroniser), the remaining top level, the pins | tells which blocks must sit together |
| Half-perimeter wire length, split horizontal and vertical | total wire demand per direction | only one layer (Metal3) runs horizontally; two (Metal2, Metal4) run vertically |
| Cut-line (bisection) demand | nets crossing each vertical cut line, against the Metal3 tracks across it | a ratio above 1.0 on any cut line is unroutable |
| RUDY maps (rectangular uniform wire density) | each net's wire spread over its bounding box, per 20 um tile, against the tile's track capacity | locates hot spots |
| Rent's rule from the placement | slope p of log(terminals) against log(cells) over windows of 25 to 400 um | p of 0.5 to 0.7 is typical logic; above 0.7 means heavy wiring |
| What-if remapping | the same metrics after moving clusters of the real placement | estimates a floorplan change without a two-hour run |

The capacities come from the routing tracks in the design: Metal3 tracks are 0.42 um apart, so about 1,670 cross any vertical line of the core (about 1,170 after the router's 30% derate); Metal2 and Metal4 tracks are 0.48 um apart, about 7,160 together across any horizontal line. **Vertical capacity is about six times the horizontal capacity**, so every floorplan question becomes: does it make the long connections horizontal or vertical?

### Results

| Measure | Run 8 (routed cleanly) | Run 12 (congested) |
|---|---|---|
| Horizontal / vertical wire (HPWL) | 1.12 m / 0.68 m | 1.22 m / 0.91 m |
| Worst cut line, nets crossing (share of Metal3 after derate) | 901 at x = 375 um (0.77) | 1,143 at x = 633 um (0.99) |
| Worst RUDY tile, horizontal | 1.36 | 2.51 |
| Rent exponent | 0.69 | 0.71 |

Who crosses the worst cut line:

| Nets crossing | Run 8 | Run 12 |
|---|---|---|
| inside the engine whose area it is | 690 (engines 0 and 1) | 443 (engine 1) |
| inside **other** engines, far from their own column | 0 | **253** (engines 0, 2, 3) |
| between engines and the crossbar, hub or pins | 126 | **287** |
| between engines | 69 | 129 |

The connectivity matrix explains the second and third rows. The heaviest traffic is not between the engines and the host interface (only 28 to 91 nets per engine) but between the engines and the rest of the top level, mostly the pin crossbar (pin ownership and direction logic, 250 to 490 nets per engine), plus broadcast buses that reach all four engines (configuration write bus, synchronised pins, IRQ flags), which appear as about 250 engine-to-engine nets after buffering. The design is a star around the crossbar, and the crossbar must stay near the pins at the top left.

What-if estimates on the run 12 placement (moving whole clusters; pessimistic, because the placer would re-optimise):

| Floorplan | Worst cut (share of Metal3) |
|---|---|
| Run 12 as placed | 0.99 |
| Run 13 idea: hub and crossbar at the top centre | 1.29 |
| Four engines in a 2 x 2 arrangement, hub in the centre | 1.22 |

### What the analysis shows, and the decision

1. **The fences create long wires.** About 2% of the cells serve shared logic but carry one engine's label. Locked into that engine's column, their nets stretch back across the die: 253 such nets cross the middle of engine 1's column. OpenROAD's global placer supports only hard fences (checked in its source), not the soft "guide" regions that would let these cells move.
2. **Spreading the engines lengthens the star.** With the crossbar fixed near the pins, engines far to the right send their buses over a millimetre of Metal3 (126 to 287 crossing nets).
3. **Run 8's floorplan has room.** Its worst cut line uses 77% of the Metal3 capacity; the remaining 23% is margin for timing repair and for timing-driven placement.

**Decision:** the fence-based engine regions are switched off (runs 10 to 13 are kept in the journal as a measured experiment; the region steps stay in the repository, unused). The floorplan of run 8 is the base. Its remaining slow-corner gap is closed by the fixes that do not move the floorplan: the formally verified RTL depth reduction (section 10), the 1 ns slew limit, the 0.5 ns setup target and the 28 ns clock, run on the `safe-baseline` branch.

**Next step if more timing margin is needed:** timing-driven global placement (`PL_TIMING_DRIVEN`). It is the textbook way to keep the logic that receives an SRAM's outputs close to the SRAM, but done softly by the placer, which weighs the critical nets more, instead of fencing whole engines. Run 8's 23% cut-line margin is the room it needs.

### Run 8 in depth: where the placer puts the engines, and why the last paths fail

With fences rejected, the question became how to make run 8's own floorplan better. Its placed design gives two clear findings.

**The failing paths are long wires, not only deep logic.** Run 8's worst slow-corner path has 44 cells, starts at `imem1` (x 273 um, bottom edge) and ends about 700 um away at (983, 200) um; following its cells gives about 5.3 mm of wire, three times the width of the die. This matches the 1.0 to 1.6 ns transitions on its buffers (section 7).

**The placer arranges the engines in a 2 x 2 pattern on its own, and ignores where their SRAMs are:**

| Engine | Its SRAM (centre x, edge) | Where its cells went (median x, y; um) |
|---|---|---|
| 0 | 122, bottom | 325, 518 (top left) |
| 1 | 392, bottom | 541, 212 (bottom) |
| 2 | 661, bottom | 1357, 249 (bottom right, 700 um from its SRAM) |
| 3 | 931, bottom | 1053, 563 (top) |
| crossbar and hub | | about 800, 370 (centre) |

The placer follows the strongest connectivity, the star around the crossbar, and only about 25 nets tie each engine to its SRAM. This arrangement routes cleanly (worst cut line 0.77), so the cure is to stop fighting the placer: move the SRAMs to where the engines want to be, and make the placer weigh the critical nets more.

**Three runs in parallel, each answering one question:**

| Branch | Change against run 8's floorplan | Why |
|---|---|---|
| `safe-baseline` | none (RTL depth cut, 1 ns slew limit, 0.5 ns setup target, 28 ns) | the reference; expected to pass |
| `exp-td` | timing-driven global placement (`PL_TIMING_DRIVEN`) | weights the long SRAM-to-register nets so the placer shortens them; run 8's 23% cut-line margin is its room |
| `exp-2x2` | SRAMs moved to the engines' natural places: imem0 top edge x = 228.16 (right of the pins), imem1 bottom x = 408.00, imem2 bottom x = 1217.28, imem3 top edge x = 947.52; top macros in orientation N so their pins face down into the logic; all on the power-stripe grid (x = 3.36 + k x 44.96) | puts every SRAM next to its engine without fences, so the SRAM-to-register wires shrink while the routable arrangement stays |

The results will be compared on the slow-corner slack, the worst cut line, total wire and the SRAM-to-engine distance, and the best combination becomes the final floorplan.

### Result: the first passing tape-out build (run 14, `safe-baseline`)

| Check | Result |
|---|---|
| GDS (LibreLane flow) | passed |
| Tiny Tapeout precheck | every check passed (KLayout DRC, pin, boundary, layer, cell name, analog pin, Verilog syntax) |
| Gate-level simulation of the routed netlist (`gl_test`) | both tests pass |
| LVS | circuits match uniquely |
| Detailed routing | 0 violations |
| Global routing | no overflow; Metal3 55%, Metal2 48%, Metal4 12% |
| Setup slack at 28 ns | slow +3.52 ns, typical +12.74 ns, fast +18.16 ns |
| Hold slack | fast +0.12 ns, typical +0.30 ns, slow +0.63 ns |
| Fastest clock implied | about 40.8 MHz in the slow corner (24.5 ns), about 65 MHz in the typical corner (15.3 ns) |

The slow-corner improvement from run 8 (-0.77 ns at 25 ns) to run 14 (+3.52 ns at 28 ns) is 4.29 ns, of which 3 ns is the longer period and about 1.3 ns comes from the RTL depth cut and the slew and setup-margin settings. The 1,899 "max slew" reports in the slow corner are counted against our own 1 ns limit, not the library's 2.5 ns limit, and do not fail the flow; the timing they cost is already inside the reported slack.

The two experiments still running (`exp-td`, `exp-2x2b`) can only improve on this result; the passing configuration is kept as the fallback for the submission.

### Timing-driven placement (run 15): the largest single gain

Run 15 differs from run 14 only by `PL_TIMING_DRIVEN`: global placement re-weights the nets of the most critical paths, so their cells move closer together. The slow-corner worst slack rose from +3.52 ns to **+9.52 ns** at 28 ns: the worst path is now about 18.5 ns, which is about 54 MHz guaranteed at 1.08 V and 125 C (about 85 MHz in the typical corner). It used part of the routing headroom measured in section 13: Metal3 went from 55% to 64% of its capacity, the same as run 8, with no overflow. This is the soft form of "place the receiving logic next to the SRAM" that the fences of runs 10 to 13 tried to force, and it confirms the analysis: the critical paths were long wires, and the placer can shorten them when it knows which ones matter.

Because the worst path is now about 18.5 ns, run 16 (`exp-td-20`) signed off at 20 ns, the original 50 MHz target: it passed in every corner, with +0.92 ns of setup slack in the slow corner and +8.08 ns in the typical corner. **50 MHz is now guaranteed at 1.08 V and 125 C**, the goal set in decision D13 before the first place-and-route run.

### Separating the two levers (runs 14, 15 and 17, all at 28 ns)

| Run | SRAM placement | Timing-driven placement | Slow-corner setup slack |
|---|---|---|---|
| 14 | side by side (run 8) | off | +3.52 ns |
| 17 | 2 x 2, at the engines' natural places | off | +5.51 ns |
| 15 | side by side | on | +9.52 ns |

Moving the SRAMs to where the placer puts their engines gains about 2 ns; letting the placer weight the critical nets gains about 6 ns. Both keep the floorplan routable without fences. The combination at 20 ns (run 18, `exp-2x2-td-20`) did not add up: it left one detailed-routing violation and had less slack (+0.67 ns against +0.92 ns). With timing-driven placement, the cells of the critical paths already sit close together, so moving two SRAMs to the top edge brought no further timing gain and only added Metal3 traffic. Run 16 was the design of record until the final design in section 14.

## 14. The design before the larger engines (branch `ppa-v2-final`)

The final design adds clock gating, SRAM read gating, the packet buffer and Manchester receive to run 16 (18 and 19 describe each change and its measurements). Putting them together created a routing problem that none of them had alone.

**Problem: Metal3 overflow.** The first three builds of the combined design (one per clock-tree setting) all failed in global routing the same way: 2,021 hold endpoints after clock-tree synthesis, then 119 overflows, nearly all on Metal3. The identical count in all three showed that the design, not the clock-tree setting, was the cause. Hold repair was normal (2,541 buffers, against 3,097 in run 16). Global-routing demand had grown with each change:

| Build | Global-routing demand | Wirelength (mm) | Overflow |
|---|---|---|---|
| run 16 | 39.3% | 2,290 | 0 |
| clock gating + SRAM read gating | 42.6% | 2,403 | 0 |
| packet buffer and Ethernet alone | 46.7% | 2,673 | 0 |
| combined, density 45 | 52.5% | 3,008 | 119 |

RUDY analysis of the placement (`scripts/placement_analysis.py`, 20 um tiles) showed where: horizontal demand averaged 0.57 of capacity with 186 tiles (5.9%) over it and the middle columns at 0.77 to 0.84, while vertical demand averaged 0.18. The die is 1,724 x 711 um with the engines in a row, and Metal3 is the only horizontal signal layer.

**What was tried:**

| Run | Change | Result |
|---|---|---|
| r1 | `GRT_ADJUSTMENT` 0.3 to 0.2 (more Metal3 tracks for the global router; the router itself suggested 0.18) | routed, setup violation in the slow corner |
| r2 | r1 and hold margin 0.1 to 0.05 ns (fewer hold buffers before routing) | routed, setup violation in the slow corner |
| r3 | r1 and `PL_TARGET_DENSITY_PCT` 45 to 40 (spread the hot spots) | completed the flow |

The final build (GitHub run 43380493692) uses the r3 settings and is identical to r3 in every metric.

**Results of the r3 build** (run 43380493692; the design of record is now the parameterised build below):

| Result | Value |
|---|---|
| Setup slack, slow / typical / fast corner | +0.33 / +7.83 / +12.04 ns |
| Hold slack, slow / typical / fast corner | +0.64 / +0.31 / +0.12 ns |
| Standard cells | 32,390 cells, 441,859 um^2 (run 16: 31,810 cells, 419,200 um^2) |
| Flip-flops | 2,525, of which 2,344 behind 64 clock gates |
| Wirelength | 2,206 mm |
| Routing DRC, LVS | 0 violations, circuits match |
| Precheck, gate-level test | all checks pass, 2 of 2 tests pass |
| Power on protocol traffic | 1.9 to 3.4 mW from the activity model, against 11.6 mW for run 16 (18) |

**Parameterised build with the I8 fix (branch `param`).** The first flow run with the I8 fix failed slow-corner setup by 1.49 ns, and the retimed fix still missed by 0.69 ns. Both worst paths ran from engine 0's SRAM output to its pin-output and pin-direction registers. Every pin write waited on the engine's full stall signal, about 28 levels after the instruction, and the deepest part of it was three stall checks that each added the instruction's bit count to a counter before comparing (IN autopush, IN waiting for decoded bits, OUT serializer full). Each threshold is now computed from registers alone, so only one small compare follows the SRAM, and pin writes are decoded beside the stall logic. Yosys proves the new engine equal to the old one (1,733 of 1,733 points). The logic depth from the SRAM output to the pin registers fell by 10 levels and engine area by 1%. A flow-only attempt, a larger placement setup margin, gave exactly the same slack and was dropped.

| Result (GitHub run 43494829944) | Value |
|---|---|
| Setup slack, slow / typical / fast corner | +1.15 / +8.28 / +12.44 ns |
| Hold slack, slow / typical / fast corner | +0.62 / +0.27 / +0.08 ns |
| Standard cells | 32,355 cells, 441,445 um^2 |
| Flip-flops | 2,541, of which 2,344 behind 64 clock gates |
| Wirelength | 2,193 mm |
| Routing DRC, LVS | 0 violations, circuits match |
| Precheck, gate-level test | all checks pass, 2 of 2 tests pass |

**`OUT_PHASE` for the CAN ACK (issue I9).** Two 16-bit registers per engine hold the pin values and directions until the half tick, behind their own clock gate. The flow runs of the build with it and of the build before it were started together:

| Result | Before (run 43752738803, `main`) | With `OUT_PHASE` (run 43752726760) |
|---|---|---|
| Setup slack, slow / typical / fast corner | +1.15 / +8.28 / +12.44 ns | +1.80 / +8.68 / +12.39 ns |
| Hold slack, slow / typical / fast corner | +0.62 / +0.27 / +0.08 ns | +0.59 / +0.25 / +0.06 ns |
| Standard cells | 32,355 cells, 441,445 um^2 | 32,988 cells, 454,255 um^2 (+2.9%) |
| Flip-flops, clock gates | 2,541, 64 | 2,637, 68 |
| Utilisation | 41.6% | 42.6% |
| Wirelength | 2,193 mm | 2,228 mm |
| Routing DRC, LVS | 0, circuits match | 0, circuits match |
| Precheck, gate-level test | pass, 2 of 2 | pass, 2 of 2 |

The area grew by 12,810 um^2, a little more than the 9,900 um^2 that synthesis estimated, from the buffers placement adds on the new pin paths. The netlist has 96 more flip-flops: per engine 15 value bits (engine pin 8 is the host SCK input and never an output) and 8 direction bits (only the 8 bidirectional pins have a direction at the top), plus the 4 OUTCFG bits. Synthesis removed the rest because nothing reads them. Setup slack improved by 0.64 ns in the slow corner. The new registers are not on the critical path, so this is placement variation between runs, not a gain from the change. Hold stays positive in every corner.

**The critical path and the capture register.** The packet-buffer build alone had only 0.12 ns of setup slack. Its timing report showed why: the worst path started at engine 0's SRAM output and ended in engine 0's pin-direction register, as in run 16, but the instruction net now also fed engine 1's buffer data. The tool added a max-capacitance buffer and a long-wire buffer on that net, 0.55 ns together. A capture register next to each memory now carries the buffer word, so the instruction net gets one short extra load (08).

## 15. The final design with the larger engines (branch `rtl-v3`)

The engines now have 256-word memories, arithmetic, far calls, timeouts and the other additions of 12 and 20. The table compares the chip before (section 14), the first layout of the new RTL that passed every check, and the final layout. The RTL of the last two is the same; only the flow settings differ.

| Result | Before (run 43752726760) | New RTL, first layout (run 52476433244) | New RTL, final layout (run 52606977837, commit `11116a4`) |
|---|---|---|---|
| Setup slack, slow / typical / fast corner | +1.80 / +8.68 / +12.39 ns | +0.78 / +8.08 / +12.15 ns | +2.11 / +8.79 / +12.27 ns |
| Hold slack, smallest corner | +0.06 ns | +0.09 ns | +0.26 ns |
| Slew violations, slow corner (own limit) | not compared | 1,605 at 1 ns | 28 at 0.5 ns |
| Memory inputs over the 0.595 ns slope limit, slow corner | 15, worst 0.92 ns | 15, worst 1.71 ns | none, slowest 0.5948 ns |
| Pins over their load limit | 18 | 14 | 0 |
| Standard cells | 32,988 cells, 454,255 um^2 | 37,000 cells, 500,940 um^2 | 43,498 cells, 585,365 um^2 |
| Flip-flops, clock gates | 2,637, 68 | 2,767, 68 | 2,767, 68 |
| Utilisation | 42.6% | 50.8% | 57.8% |
| Wirelength | 2,228 mm | 2,133 mm | 2,204 mm |
| Routing DRC, LVS, antenna | 0, match, 0 | 0, match, 0 | 0, match, 0 |
| Precheck, gate-level test | pass | pass | pass |

**Where the area goes.** The logic is the same in both new layouts. The final one spends 156,046 um^2 on repair buffers, the first one 71,556 um^2. That buys wires that are driven as they should be, more setup slack, and a hold check that passes on real numbers. The four steps that led there are PD8 to PD11 in 13; the trials are rows 26 to 31 of the table in 17.

**Timing inside the characterised range.** The library tables of the memory end at an input slope of 0.595 ns in the slow corner, 0.476 ns in the typical and 0.380 ns in the fast one. In both earlier layouts up to 15 inputs were slower than that, so their setup and hold numbers were extrapolated. In the final layout no memory input is over its limit in any corner; the slowest is 0.5948 ns in the slow corner. The 28 slew violations left are against our own 0.5 ns target, not against a library limit.

**Power.** The activity model with the clock tree of this layout gives 2.3 to 4.0 mW on protocol traffic, and 17.8 mW with every clock gate open and every memory reading. A read of a 256-word memory costs 14.19 pJ against 11.02 pJ for the 64-word one; the memory is read only when an engine needs a new word.
