# Formal verification summary

Tools: Yosys 0.71 (YoWASP) with `yosys-smtbmc` and Z3 5.3. `run_all.sh` runs every check in parallel (`run_all.sh quick` leaves out items 1, 2 and 5); `common/run.sh` runs one of them in three modes:

- **bmc**: bounded model check of every assertion, from reset, for the stated number of clocks.
- **prove**: k-induction. The properties hold in every reachable state, with no depth limit.
- **cover**: a trace is found that reaches every cover statement.

Properties are inserted into the RTL modules by `common/inject.py`, which copies the source into `work/`, so `src/` is untouched. Block checks (items 3 to 5, 7) build the clock gates as plain enables (`CG_AS_ENABLE`). Item 1 compares that build with the real gated clocks.

| # | Check | Properties | Method | Depth | Result | Time |
|---|---|---|---|---|---|---|
| 1 | Clock gating: the slice with real gated clocks (latch gate model) equals the same RTL with gates as enables | all slice outputs equal every clock (FIFO read data compared when not empty) | two-copy miter, `clk2fflogic`, bmc | 8 global steps (about 4 clocks) | PASS (bounded) | 78 s |
| 2 | Known state after reset: two whole-chip copies from independent arbitrary states (every flop, memory word and unreset FIFO word), same inputs, reset 3 clocks | `uo_out`, `uio_oe` and driven `uio_out` equal after reset | two-copy miter, bmc | 14 clocks (11 after reset) | PASS (bounded) | 43 s |
| 3 | Packet-buffer and pin safety at the top, engines and host interface free stubs: one user per memory per clock, own-memory data access included; only owned pins drive; an owner driving 0 always wins and a driven pin is 1 only if no owner drives 0 | 6 per memory x 4, 3 per pin x 8 + 8 covers | bmc + k-induction + cover | bmc 8, k = 4 | PASS, **proven** | 8 s |
| 4 | FIFO: count, no overflow, full and empty never both, pointers consistent, data order (one tracked word), level output | 7 + 3 covers | bmc + k-induction + cover | bmc 20, k = 20 | PASS, **proven** | 7 s |
| 5 | Host SPI: writes only on a complete word, pushes only on a complete word, nothing while CS is high, error pulse only for a full push or empty pop, abort returns to idle, memory bursts step through all 1,024 words | 6 + 10 supporting invariants + 8 covers | bmc + k-induction + cover | bmc 12, k = 8 | PASS, **proven** | 68 s |
| 6 | Clock gate: high only while the clock is high, no change while the clock stays high, rises only with the clock, passes exactly the enable latched while low | 4 + 3 covers | bmc + k-induction + cover, clock as a free signal | 24 steps, k = 24 | PASS, **proven** | 7 s |
| 7 | Engine, every input free (any program): event one-shot and re-arm sources, restart directions from ownership, buffer write only when lent, read only settled data, pointer moves only by MEM or restart and are flagged, buffer asked only by MEM; own-memory access only by a running engine and at the pointer, the data word is never run as an instruction, a read reaches the OSR; only CALL writes the link register and RET uses it; a time-out event only after the timer reached Y | 17 + 24 covers | bmc + k-induction + cover | bmc 10, k = 4 | PASS, **proven** | 15 s |
| 8 | Reachability | FIFO full and push offered while full; every host SPI command path; a buffer write; the wait after lending; every opcode 0 to 14 completes; own-memory read and write; RET; time-out and stuffing events; the event fires and re-arms | cover (inside items 3 to 7) | as above | all covers reached | |

**Bounded, not fully proven:** item 1 (about 4 clocks of the slice under arbitrary edge ordering) and item 2 (11 clocks after reset). In 11 clocks no host frame can enable an engine, so item 2 shows the idle state after reset is fully known. It does not cover engines running from unwritten program memory. The earlier induction-based equivalence of the clock gating as first added (1,955 of 1,955 points) still stands for the parts that did not change.

**RTL issues found:** none (see RTL_ISSUES.md).

All items were rerun on the RTL with 256-word memories (`rtl-v3`). Items 2 and 3 build the program memory as flip-flops (`PEMU_IMEM_FLOPS`), so every memory word starts arbitrary.
