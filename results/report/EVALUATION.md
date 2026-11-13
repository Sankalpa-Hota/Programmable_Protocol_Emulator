# PEMU evaluation summary

Final build: GitHub run 43380493692 (IHP sg13cmos5l, Tiny Tapeout 8x4, 50 MHz).

| Area | Result | Evidence |
|---|---|---|
| GDS | built, routing DRC 0, LVS match | `../pnr/` |
| Precheck | all checks pass | `../precheck/results.md` |
| Timing (setup / hold slack) | slow +0.33 / +0.64 ns, typical +7.83 / +0.31 ns, fast +12.04 / +0.12 ns | `../sta/summary.rpt` |
| Gate-level simulation | 2 of 2 pass | `../gl/results.xml` |
| Area | 441,900 um^2 standard cells, 4 SRAM macros, 41.6% utilisation | `../pnr/metrics.csv` |
| Power on protocol traffic | 1.9 to 3.4 mW (11.6 mW without gating) | `../power/power_model_v2.txt` |
| UVM | 7 benches, all 168 runs pass, 100% functional coverage in every bench, 25 of 25 planted bugs caught, 100% line coverage of the RTL in the engine bench | `../uvm/` |
| Formal | 5 blocks proven by induction, gating and reset checked by bounded miters, 39 of 39 covers reached | `../formal/SUMMARY.md` |
| cocotb (earlier flow, kept) | full regression passes | `../sim/summary.txt` |
| Lint | no errors | `../lint/verilator_lint.txt` |

Issue I8 (docs 13), the TX coder taking its line level one clock late after a raw pin write, is fixed on this branch with a 4-bit register that keeps the OUT_BASE of the write.
