# PEMU evaluation summary

Final build: GitHub run 43494829944, commit 5f6ed39 (IHP sg13cmos5l, Tiny Tapeout 8x4, 50 MHz).

| Area | Result | Evidence |
|---|---|---|
| GDS | built, routing DRC 0, LVS match | `../pnr/` |
| Precheck | all checks pass | `../precheck/results.md` |
| Timing (setup / hold slack) | slow +1.15 / +0.62 ns, typical +8.28 / +0.27 ns, fast +12.44 / +0.08 ns | `../sta/summary.rpt` |
| Gate-level simulation | 2 of 2 pass | `../gl/results.xml` |
| Area | 441,445 um^2 standard cells, 4 SRAM macros, 41.6% utilisation | `../pnr/metrics.csv` |
| Power on protocol traffic | 1.9 to 3.4 mW (11.6 mW without gating) | `../power/power_model_v2.txt` |
| UVM | 7 benches, all 147 runs pass, 100% functional coverage in every bench, 25 of 25 planted bugs caught, 99.2% line coverage of the RTL in the engine bench (the two lines not hit are `endcase` and `end` markers after an empty `default`) | `../uvm/` |
| Formal | 5 blocks proven by induction, gating and reset checked by bounded miters, 39 of 39 covers reached | `../formal/SUMMARY.md` |
| cocotb (earlier flow, kept) | full regression passes | `../sim/summary.txt` |
| Lint | no errors | `../lint/verilator_lint.txt` |

Issue I8 (docs 13), the TX coder taking its line level one clock late after a raw pin write, is fixed with a 4-bit register that keeps the OUT_BASE of the write. The stall checks on the SRAM-to-pin path were shortened by 10 logic levels at the same time, which raised slow-corner setup slack from +0.33 to +1.15 ns.
