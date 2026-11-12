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

| Branch | Change | Status |
|---|---|---|
| `ppa-cg` | clock gates on five engine register groups, every configuration register and every FIFO word (about 100 gates); balanced clock tree | equivalence proven (1955 of 1955); regression running |
| `ppa-sram` | each memory reads only when its engine's PC can change (reset, restart, event or tick) or the host uses it, plus one restore read after a host access | regression running |
| `pd-dens55` | placement density 55% instead of 45% | flow running |
| `ppa-cg-sram` | both RTL changes together, then the activity measurement and the flow | next |

Results are added here as each experiment finishes.

## 6. Architecture review

| Observation | Data | Proposal |
|---|---|---|
| FIFOs hold 4 words each way | at 1 Mbit/s a word lasts 16 us, so the host must refill about every 64 us | FIFO join: one-direction protocols use both FIFOs as one 8-word FIFO (a few multiplexers, no new storage) |
| The host link carries at most clk / 8 | about 5 Mbit/s of data; 10 Mbit Ethernet cannot be streamed | faster host sampling; a larger change, later |
| No interrupt pin to the host | the host polls STATUS | already possible in software: an engine can drive a pin it owns; document it |
| 64 words of program per engine | the largest example uses 44 | enough |

Feature changes alter what the chip does, so they are proposals for approval, not experiments run on their own.
