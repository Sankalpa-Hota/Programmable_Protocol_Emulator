# 18 PPA improvement program

After the first passing build at 50 MHz (run 16, see 17 Place and route journey), the next goal is a chip that is clearly better in power, performance and area (PPA) without losing anything that already works. This document is the plan and the lab notebook of that work: what was measured, which ideas came from the measurements, how each idea is tested, and what each experiment showed. Every experiment lives on its own branch; a branch is merged into `main` only when it is better in every measured aspect and the merge is approved.

## 1. Where the power, area and time go today (run 16)

### Power

The flow's power report for run 16 (typical corner, 50 MHz):

| Part | Power | Share |
|---|---|---|
| Flip-flops (internal power, almost all of it from the clock pin) | 6.46 mW | 68.6% |
| Clock tree (buffers and wires that carry the clock) | 2.66 mW | 28.3% |
| Combinational logic | 0.28 mW | 3.0% |
| SRAM macros (as reported) | 0.01 mW | 0.1% |
| **Total** | **9.41 mW** | |

**About 97% of the power is the clock**: every one of the 2,429 flip-flops is clocked in every cycle, whether its value changes or not. The logic itself costs only 3%.

The SRAM line is misleading. The SRAM's own characterisation data gives **11.0 pJ for every clock edge with the memory enabled and reading**, 14.4 pJ for a write and 0 pJ with the memory disabled. In run 16 all four memories have memory-enable and read-enable tied to 1, so they read in every cycle: 4 x 11.0 pJ x 50 MHz = **about 2.2 mW**, roughly a quarter of the chip's power, which the flow's default-activity estimate does not show. (The CMOS5L file is not public; the value is from the same macro's published SG13G2 characterisation.)

### Which flip-flops could be stopped

The 2,429 flip-flops of run 16, grouped by register name in the final netlist:

| Group | Flip-flops | When its value can change |
|---|---|---|
| Engine state (PC, X, Y, shift registers and counts, delay, pins and directions, CRC, line coder, timer, divider) | about 1,190 (49%) | most only when an instruction completes (once per tick); timer and divider every clock while the engine runs; coder only when the coder is on |
| Engine configuration (including the pin-ownership masks) | about 610 (25%) | only when the host writes a register |
| FIFO data words | 512 (21%) | only when a word is pushed |
| Host interface, synchroniser, top level | about 110 (5%) | most every clock |

So about half of the flip-flops change only on a host action, and most of the rest change at most once per tick. A UART at 115200 baud ticks once every 54 clocks; in a typical use one or two of the four engines run and the rest are stopped.

### Timing and area

Setup slack at 50 MHz: +0.92 ns in the slow corner, +8.08 ns typical. Standard-cell utilisation 36.5%; about 31,800 logic cells. The library has no flip-flops with a built-in enable, so every register that holds its value has a 2-to-1 multiplexer in front of each bit.

## 2. Goals

| Measure | Run 16 | Goal |
|---|---|---|
| Power at 50 MHz, realistic traffic | the baseline of the activity model (section 4) | at least 2 times lower |
| Setup slack at 50 MHz, slow corner | +0.92 ns | not worse |
| Standard-cell area | 419,201 um^2 | not larger |
| Routing, DRC, LVS, precheck, gate-level test | clean | clean |
| Behaviour | 112 of 112 tests, 23 of 23 planted bugs | identical, proven |

## 3. Ideas, and which ones the data supports

The techniques come from the physical-design and low-power material of the project library (clock gating, memory-enable gating, encoding, multi-bit flip-flops, operand isolation, reset removal, clock-tree methods). Each was checked against the data above.

| Technique | What the data says | Decision |
|---|---|---|
| **Clock gating with integrated clock-gate cells** | 97% of the power is clock; half the flops change only on host actions; the IHP library has a latch-based gate (`sg13cmos5l_lgcp_1`, 27 um^2) | **do it** (branch `ppa-cg`) |
| **SRAM memory/read-enable gating** | about 2.2 mW of reads, nearly all re-reading the same word | **do it** (branch `ppa-sram`) |
| Clock-tree methods: balanced levels through gates, clustering, useful skew | the clock tree is 28% of the power; gating changes the tree | **with gating** (`CTS_BALANCE_LEVELS`), then tune |
| Denser placement | run 16 used 57% of Metal3; shorter wires mean less wire and clock power | **try** (branch `pd-dens55`) |
| One-hot or Gray encoding of state, operand isolation | logic is 3% of power; the only state machine has three states | not for power; only where it shortens a critical path |
| Multi-bit flip-flops | none in the IHP library | not possible |
| Flip-flops without reset for datapath registers | every IHP flip-flop has a reset; no smaller cell exists | not possible |
| Power gating, voltage scaling | not available on a Tiny Tapeout tile | not possible |

## 4. How every experiment is checked

1. **Behaviour.** A formal equivalence check proves the new design equal to the old one where that is meaningful (for clock gating: the gated design written as plain enables is proven equal to the original, which shows that no gated register ever needs to change while its gate is closed). Then the full regression: 112 test runs with the cycle-by-cycle reference model, coverage and the 23 planted bugs.
2. **Power, from real activity.** A default-activity power estimate cannot judge clock gating (the notebook material is explicit about this, and the SRAM case above shows why). A monitor in the system bench records, in every clock of a real protocol run, which gates are open and which memories read. Multiplying by the energy per event gives the power of every variant on identical traffic:

| Event | Energy | Source |
|---|---|---|
| one flip-flop clocked for one cycle | 0.053 pJ | run 16: 6.46 mW / (2,429 flops x 50 MHz) |
| clock-tree share per clocked sink (flop or gate) | 0.022 pJ | run 16: 2.66 mW / (2,429 x 50 MHz) |
| one clock gate's own clock pin | about 0.05 pJ | library, rounded up |
| one SRAM read | 11.0 pJ | SRAM characterisation |

3. **Physical design.** The full Tiny Tapeout flow on GitHub: timing in all corners, routing, DRC, LVS, precheck, gate-level test, the flow's power report, and the clock-tree skew (run 16: 0.41 ns) to confirm the tree stays balanced with the gates.

## 5. Experiments

| Branch | Change | Verification | Status |
|---|---|---|---|
| `ppa-cg` | 100 clock gates: five per engine on its register groups (instruction registers, timer and divider, CRC, TX coder, RX decoder), one per configuration register, one per FIFO word; clock tree balanced through the gates (`CTS_BALANCE_LEVELS`) | formal equivalence 1955 of 1955 points (the gated design written as plain enables equals the original); regression 112 of 112, 23 of 23 planted bugs | layout run in progress |
| `ppa-sram` | each memory reads only when its engine's PC can change (reset, restart, event, tick) or the host uses it, plus one restore read after a host access | regression 112 of 112, 23 of 23 planted bugs; the chip bench compares every engine's instruction with the reference model in every clock through the real SRAM model | layout run in progress |
| `ppa-cg-sram` | both | regression 112 of 112, 23 of 23 planted bugs | layout run in progress |
| `pd-dens55` | placement density 55% instead of 45% | layout only | layout run in progress |

### 5.1 How the clock gates were placed

Each engine's registers were split into groups that each change only under one known condition, and each group got one gate whose enable is exactly that condition:

| Group (per engine) | Flip-flops | Gate opens when |
|---|---|---|
| Configuration (12 gates, one per register) | 153 | the host writes that register |
| Instruction registers: PC, X, Y, OSR, ISR and counts, delay, pins, directions | 133 | reset, restart, event or tick |
| CRC unit | 53 | reset, restart, tick, CRC loading or busy |
| Timer and divider | 38 | reset, restart or engine enabled |
| TX line coder | 30 | reset, restart, event, coder on, one clock after a raw pin write, or coder level different from line level |
| RX line coder | 26 | reset, restart, event or receive decoding on |
| FIFO words (8 gates) | 16 each | that word is written |

Four 1-bit flags per engine, the FIFO pointers and the host interface stay on the plain clock (173 flip-flops in all): a gate is not worth it below 3 to 4 flip-flops. All the enables are early signals (counter compare, register-write decode), so no enable waits for the instruction decode.

### 5.2 Area (local synthesis, same script, IHP typical library)

| | `main` (run 16 RTL) | `ppa-cg` |
|---|---|---|
| Standard-cell area | 328,166 um^2 | **305,747 um^2 (-6.8%)** |
| Flip-flops | 2,429 | 2,413 |
| Hold-value logic (`a21oi` + `o21ai` cells) | 6,736 | 5,249 |
| Clock gates | 0 | 100 (2,722 um^2) |

The library has no flip-flop with an enable, so every register that holds its value had a multiplexer in front of each bit; a clock gate makes those multiplexers unnecessary, which saves more than the gates cost.

### 5.3 Power on real traffic (activity model, 50 MHz)

The monitor ran every system test (each protocol talking to its independent device model) and the chip bench's four random engines (worst case: all four engines running random programs with fast ticks). Power in mW; the baseline reproduces run 16 (9.4 mW from the flow plus 2.2 mW of SRAM reads the flow did not count):

| Workload | Baseline | Clock gating | SRAM gating | Both | Gain |
|---|---|---|---|---|---|
| UART send | 11.60 | 3.64 | 9.42 | 1.46 | 8.0x |
| UART receive | 11.60 | 3.63 | 9.42 | 1.45 | 8.0x |
| UART both directions, two engines | 11.60 | 3.67 | 9.47 | 1.54 | 7.5x |
| SPI controller, modes 0 to 3 | 11.60 | 3.62 | 9.45 | 1.47 | 7.9x |
| I2C controller | 11.60 | 3.62 | 9.41 | 1.44 | 8.1x |
| SPI device | 11.60 | 4.08 | 9.79 | 2.27 | 5.1x |
| UART speed detection | 11.60 | 3.77 | 9.53 | 1.69 | 6.8x |
| PS/2 (samples every clock) | 11.60 | 4.31 | 9.94 | 2.65 | 4.4x |
| WS2812 LEDs | 11.60 | 3.70 | 9.48 | 1.57 | 7.4x |
| JTAG | 11.60 | 3.65 | 9.44 | 1.48 | 7.8x |
| Four random engines, fast ticks | 11.60 | 3.68 | 9.51 | 1.59 | 7.3x |

On average only 210 to 390 of the 2,429 flip-flops are clocked in a cycle, and the four memories read 0.02 to 0.98 times per cycle instead of 4. Clock gating alone gives about 3x; SRAM gating then removes most of what is left. **The goal of at least 2x lower power is met with margin on every workload (4.4x to 8.1x).**

Limits of the model: the logic's own power is kept at the run 16 value (gating also lowers it, so this is conservative); the clock tree is assumed to scale with the number of clocked sinks. The flow's own power report for the gated layouts is compared when the runs finish. Results: `results/power/` on the `ppa-cg-sram` branch; model: `scripts/power_model.py`; monitor: `tb/common/activity.py`.

### 5.4 Flow results (GitHub flow runs, all passed: GDS, precheck, gate-level test)

| Metric | run 16 (`main`) | `pd-dens55` | `ppa-cg` | `ppa-sram` | `ppa-cg-sram` | `eth-pbuf` |
|---|---|---|---|---|---|---|
| setup slack, slow corner (ns) | 0.915 | 0.511 | **1.701** | **1.439** | 0.650 | 0.120 |
| hold slack, all corners (ns) | 0.113 | 0.110 | 0.089 | 0.105 | 0.106 | 0.120 |
| clock skew, worst (ns) | 0.41 | 0.42 | 0.75 | 0.45 | 0.71 | 0.47 |
| standard-cell area (um^2) | 419,200 | 419,900 | **405,900 (-3.2%)** | 418,400 | **405,400 (-3.3%)** | 430,400 (+2.7%) |
| standard cells | 31,810 | 31,890 | **28,570 (-10%)** | 31,840 | **28,590 (-10%)** | 33,460 |
| timing-repair buffers | 6,035 | 6,079 | **4,462** | 5,957 | **4,498** | 6,161 |
| clock buffers (flow count) | 271 | 266 | 765 | 274 | 755 | 255 |
| flow power, no activity data (mW) | 9.41 | 9.38 | 10.49 | 10.71 | 10.50 | 9.54 |
| wirelength (mm) | 1,784 | 1,837 | 1,790 | 1,796 | 1,878 | 2,092 |
| route DRC, antenna nets | 0, 1 | 0, 0 | 0, 0 | 0, 0 | 0, 0 | 0, 0 |

**The clock tree** (`scripts/clock_tree_analysis.py` on the final netlists, branch `ppa-cg-sram`):

| | run 16 | `ppa-cg-sram` |
|---|---|---|
| buffers before any clock gate (clocked every cycle) | 372 | **132** |
| buffers below a clock gate (clocked only when it is open) | - | 734 |
| flops on the plain clock | 2,429 | 173 |
| deepest buffer chain to a flop | 5 | 10 |

Balancing the tree through 100 gates (CTS_BALANCE_LEVELS) nearly tripled the buffers, but 85% of them sit below a gate. The largest gate (`u_cg_ins`, 133 flops per engine) drives 55 buffers per engine. The 48 configuration-register gates drive 200 buffers for 584 flops that change only when the host writes.

**Power with the real tree.** The activity model now charges each buffer the run 16 cost: 2.66 mW / (372 buffers x 50 MHz) = 0.143 pJ per clock. That is cautious, because all tree energy goes to buffers. A gated buffer is charged only while its gate is open. On the measured traffic the gated design with memory read gating draws **2.12 to 3.61 mW against 11.60 mW: 3.2x to 5.5x lower** (the earlier per-flop tree model said 4.4x to 8.1x). With every gate open and every memory reading, the peak case is **15.35 mW, 32% above run 16**. The flow's own power, which has no activity data and treats every gated clock as running, shows the same direction: +11.5%.

**Status against the rule "better in every aspect" (no merge to `main` yet):**

| Branch | Better | Worse |
|---|---|---|
| `ppa-cg` | setup slack +0.79 ns, area -3.2%, 10% fewer cells, traffic power about 5x lower | skew 0.75 ns (hold still met, 0.089 ns), peak power +32%, flow power +11.5% |
| `ppa-sram` | setup slack +0.52 ns, memory read power | flow power +1.3 mW (internal power 8.86 against 7.59 mW; the cause is not yet explained and needs the power report from the build logs), skew 0.45 ns |
| `ppa-cg-sram` | area -3.3%, lowest traffic power | setup slack 0.65 ns (less than run 16), skew 0.71 ns, peak power +32% |
| `pd-dens55` | none measurable | setup slack 0.51 ns: dropped |
| `eth-pbuf` | new function (Ethernet) | setup slack 0.12 ns, area +2.7%, wirelength +17%: the PPA fixes in section 8 come first |

**Next experiments:**

- **Fewer, coarser configuration gates:** one gate per engine for all its configuration registers instead of 12. Configuration writes are rare, so the saving per gate is the same, and it removes 44 gates and their tree branches.
- **Clock-tree settings that cut buffer levels:** larger sink clusters, longer wire limits.
- **The `ppa-sram` flow-power question:** read the power report from the build logs.
- **The packet-buffer timing fixes**, then a new flow run.

### 5.5 Combined branch `ppa-v2`: first flow runs and routing analysis

`ppa-v2` = `ppa-cg-sram` + packet buffer and 10BASE-T (from `eth-pbuf`) + one configuration clock gate per slice (60 gates instead of 100) + FIFO data words without reset. Its buffer reads memory only when the pointer moved, and buffer data reaches the borrowing engine through a capture register. The `eth-pbuf` timing report showed why that register is needed: the extra branch on memory 0's output, the owner's instruction bus, made the tool add a max-capacitance buffer and a long-wire buffer on the critical path, 0.55 ns together.

Before the flow runs:
- lint with the flow's settings: same warning types as `ppa-cg-sram`, no errors;
- local synthesis: 326,162 um^2 of logic, 0.6% below run 16 with Ethernet included; 60 gates, no latches;
- full regression on GitHub (branch `ppa-v2-regress`): passes, after two testbench fixes it found. The test filter was not anchored, so `test_eth10_tx` also ran `test_eth10_tx_buf`. The host bench converted all four FIFO outputs at once, and unreset words in empty FIFOs are unknown.

Three flow runs with different clock-tree settings (current; level balancing off; larger sink clusters) **all failed in global routing, the same way**: 2,021 hold endpoints after clock-tree synthesis, then Metal3 overflow. Because the count is identical in all three, the cause is the design, not the clock-tree setting. (An earlier note blamed balancing for the second run; that was wrong.)

| Build | global-routing demand | wirelength (mm) | overflow |
|---|---|---|---|
| run 16 | 39.3% | 2,290 | 0 |
| `ppa-cg-sram` | 42.6% | 2,403 | 0 |
| `eth-pbuf` | 46.7% | 2,673 | 0 |
| `ppa-v2` | 52.5% | 3,008 | 119, nearly all Metal3 |

Hold repair was not unusual: 2,541 buffers, against 3,097 in run 16. The placement (`scripts/placement_analysis.py`, RUDY on 20 um tiles) shows where the limit is. Horizontal demand averages 0.57 of capacity, with 186 tiles (5.9%) over it, the middle columns worst at 0.77 to 0.84. Vertical demand averages 0.18. The die is 1,724 x 711 um, with the engines in a row, and Metal3 is the only horizontal signal layer. The design runs out of horizontal tracks in hot spots, not routing as a whole.

Next runs, same RTL, one or two settings each:

| Branch | Change |
|---|---|
| `ppa-v2-r1` | `GRT_ADJUSTMENT` 0.3 -> 0.2 (the router suggested 18% for Metal3) |
| `ppa-v2-r2` | r1 + `PL_RESIZER_HOLD_SLACK_MARGIN` 0.1 -> 0.05 (fewer hold buffers before routing) |
| `ppa-v2-r3` | r1 + `PL_TARGET_DENSITY_PCT` 45 -> 40 (spread the hot spots) |

If none routes cleanly through detailed routing, the next step is in the RTL: measure, then cut, the horizontal wiring that the configuration-gate change and the buffer buses add.

### 5.6 Routing variants and per-protocol power (`ppa-v2`)

| Branch | Change | Result |
|---|---|---|
| `ppa-v2-r1` | `GRT_ADJUSTMENT` 0.2 | routes; setup violation at the slow corner |
| `ppa-v2-r2` | r1 + hold margin 0.05 | routes; setup violation at the slow corner |
| `ppa-v2-r3` | r1 + `PL_TARGET_DENSITY_PCT` 40 | **completes the flow**: setup slack 0.326 ns (slow corner), hold 0.115 ns, route DRC 0, 2 antenna nets |

Lowering the routing derate removed the Metal3 overflow in all three runs, so congestion was the blocker. Only the spread placement (r3) also kept timing. Precheck and the gate-level test of r3 did not run: the CI jobs were not started.

`ppa-v2-r3` against run 16: setup slack 0.326 against 0.915 ns, skew 0.71 against 0.41 ns, standard-cell area 441,900 against 419,200 um^2 (+5.4%), wirelength 2,206 against 1,784 mm. Flow power without activity data is 9.78 mW (`ppa-cg-sram`: 10.50 mW). The flow's max-slew and max-cap counts (2,165 and 21) are warnings that run 16 also has (1,296 and 12).

Clock tree of r3 (`scripts/clock_tree_analysis.py`): 64 gates, 117 buffers before any gate (run 16: 372), 800 below gates, 10 levels. The single configuration gate per slice drives 224 buffers for 612 flops: the tree re-forms, and no buffers are saved against 12 smaller gates (200 buffers). Its gain is 44 fewer gates and lower flow power.

**Power per protocol** (`scripts/power_model_v2.py`, activity of every system test from the GitHub activity job, r3 tree, 50 MHz):

| Workload | run 16 (mW) | `ppa-v2` (mW) | Saving |
|---|---|---|---|
| I2C EEPROM | 11.60 | 1.94 | 6.0x |
| SPI (4 modes), UART RX, UART TX | 11.60 | 1.96-1.98 | 5.9x |
| JTAG | 11.60 | 2.00 | 5.8x |
| USB low speed send / receive | 11.60 | 2.07 / 2.20 | 5.6x / 5.3x |
| 10BASE-T burst / from buffer | 11.60 | 2.09 / 2.42 | 5.6x / 4.8x |
| 10BASE-T link pulses / receive / loopback | 11.60 | 2.20 / 2.53 / 2.81 | 5.3x / 4.6x / 4.1x |
| four engines, random programs | 11.60 | 2.13 | 5.5x |
| SPI target | 11.60 | 2.96 | 3.9x |
| PS/2 receive | 11.60 | 3.42 | 3.4x |
| every gate open, every memory reading | 11.60 | 15.91 | +37% |

The saving by gate group, averaged over the 18 workloads:

| Gate group | Share |
|---|---|
| configuration registers | 23.7% |
| instruction registers | 20.6% |
| FIFO data words | 18.4% |
| SRAM read gating | 15.3% |
| CRC | 6.3% |
| TX coder | 4.3% |
| timer | 4.3% |
| RX coder | 3.4% |
| buffer capture | 2.2% |
| buffer pointer | 1.5% |

The timer and divider group is open 65% to 90% of cycles on most protocols, because it runs whenever its engine is enabled. It is the clearest target for module-level gating in the next round: it could run only when the program uses the timer or the divider is above 0.

**Status:** r3 routes and meets timing. It is 5.4% larger than run 16, which was accepted because it adds USB, Ethernet and the packet buffer and draws 3.4 to 6 times less power. The final build `ppa-v2-final` uses the r3 settings, is identical to r3 in every metric, and passes GDS, precheck, gate-level test and LVS (14, section 14; 17).

## 6. Parameterisation

Done on branch `param` with six parameters: `NUM_ENGINES` (1 to 4), `FIFO_DEPTH` (2 to 16), `HAS_PBUF`, `HAS_LINE_CODER`, `HAS_CRC` and `CLKDIV_WIDTH`. The defaults are the tape-out build, proven equal to the earlier RTL apart from the I8 fix. Local synthesis: 2 engines with 8-word FIFOs is 43% smaller, and the build without packet buffer, line coder and CRC is 14% smaller. The plan as first written follows.

Every size in the RTL becomes a Verilog parameter with today's value as the default, so the tape-out build does not change but a testbench can build and check other versions: number of engines, FIFO depth, program-memory depth and PC width, register and shift width, divider and timer width, CRC width, and switches for clock gating, SRAM read gating and the program-memory implementation (IHP SRAM or flip-flops). The top-level testbenches pass the parameters, and the reference model reads the same values, so any combination runs in lock step. A formal equivalence check proves the default build equal to the current design. Fixed limits are documented: the IHP SRAM macro is 64 x 16 and the Tiny Tapeout tile has 24 pins, so larger memories use the flip-flop memory and more pins need another tile. A FIFO-depth parameter is also the simplest form of the Ethernet buffer options in 19 Stretch goals.

## 7. Architecture review

| Observation | Data | Proposal |
|---|---|---|
| FIFOs hold 4 words each way | at 1 Mbit/s a word lasts 16 us, so the host must refill about every 64 us | FIFO join: one-direction protocols use both FIFOs as one 8-word FIFO (a few multiplexers, no new storage) |
| The host link carries at most clk / 8 | about 5 Mbit/s of data; 10 Mbit Ethernet cannot be streamed | faster host sampling; a larger change, later |
| No interrupt pin to the host | the host polls STATUS | already possible in software: an engine can drive a pin it owns; document it |
| 64 words of program per engine | the largest example uses 44 | enough |

Feature changes alter what the chip does, so they are proposals for approval, not experiments run on their own.

## 8. RTL review: loops, arithmetic and approximations

**Loops.** A `for` loop in Verilog is not executed by the chip: synthesis unrolls it into copies of the logic in its body. The cost is that logic, not the loop. All six loops were checked:

| Where | What it builds | Verdict |
|---|---|---|
| `pemu_engine.v` `rev16` | bit reversal | wires only |
| `pemu_engine.v` `nmask`, `lowmask` | thermometer mask, bit k = (n > k) | 16 compares with constants; chosen earlier instead of a shifter and a subtractor |
| `pemu_engine.v` `crc_mask` (generate) | OR chain over the polynomial | 31 gates on a configuration value: its depth does not matter |
| `project.v` engines (generate) | the four engine instances | structure only |
| `project.v` pin crossbar (nested loop with `if`) | per pin, "last owner wins" | measured, see below |

The crossbar was the only loop whose form could matter: a priority chain (4 levels per pin) against a one-hot AND-OR mux. Both forms were synthesised with Yosys and the IHP typical library, and a SAT miter proved them equal. The loop form is **1,632 um^2** and the hand-written one-hot form **1,770 um^2** (8% larger). ABC already maps the chain to AND-OR-invert cells (`a22oi`, `o21ai`), so the loop form stays.

**Arithmetic.** The RTL has no divider, multiplier or modulo operator. The engine's "clock divider" is a counter compared with CLKDIV. Divisions by constants are powers of two (shifts, which are wires). The only real division, baud rate to CLKDIV and CLKFRAC, is done once by the host in software (`clkdiv_frac_for`), never in hardware. Iterative methods such as Newton-Raphson pay off when hardware must divide at run time; this design never does, by choice.

**Approximation adopted.** The Manchester receive window (19, step 5) needs the divider value at 3/4 of a bit. The exact `CLKDIV - (CLKDIV + 1)/4` needs an incrementer and a subtractor. The approximation `CLKDIV - CLKDIV/4` needs only a shift and the subtractor, and it takes one adder off the divider's loop. Model sweep (66 words, +-1%, 5 phases, 2 seeds): identical results at 5, 6, 8 and 10 clocks per bit. It differs only at 4 clocks per bit, which receive does not support either way. Adopted.

**PPA gaps in the packet buffer (branch `eth-pbuf`), to fix next:**

| Gap | Fix | Effect |
|---|---|---|
| a lent memory is read every clock (read enable tied to 1 on this branch) | read only after the pointer moves or while a MEM READ waits; join the read-enable gating of `ppa-sram` | buffer read power about one read per word instead of one per clock |
| MEM WRITE's write enable is combinational from instruction decode to the SRAM pin | register the write (address and data one clock later) | removes a long path into the macro; one clock of latency, hidden at 4 or more clocks per bit |
| the address mux sits on the instruction-fetch path | select from registered state (`lend_q`, host select) | keeps the fetch timing of run 16 |
| 8 new flip-flops per engine on the plain clock | a gated group enabled by MEM instructions and restart (on the gated design) | no toggling unless the buffer is used |
| the feature is always built | parameter `HAS_PBUF` (default 1) | exact cost measurable; part of the parameterisation work (section 6) |

