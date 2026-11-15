# Results

Flow reports below are from the final build of this branch: GitHub run 43494829944, commit 5f6ed39, LibreLane 3.1.0.dev4, IHP sg13cmos5l, 50 MHz.

| Folder | Content | Result |
|---|---|---|
| `sta/` | Static timing after routing: summary, and per corner the clock, top 10 setup and hold paths, skew, power, worst slack and violators | Setup slack +1.15 ns (slow), +8.28 ns (typical), +12.44 ns (fast). Hold slack +0.62, +0.27, +0.08 ns. No setup or hold violations. |
| `pnr/` | Flow metrics, synthesis statistics, global-routing congestion, detailed-routing DRC, LVS, layout render | 0 routing DRC violations, 0 global-routing overflow, LVS: circuits match uniquely |
| `precheck/` | Tiny Tapeout precheck: KLayout DRC, pin, boundary, layer, cell name and Verilog checks | All checks pass |
| `gl/` | Gate-level simulation of the routed netlist | 2 of 2 tests pass |
| `lint/` | Verilator lint from the flow | No errors |
| `synth/` | Local Yosys area studies and equivalence proofs | see the files |
| `power/` | Gate activity per protocol and the activity-based power model | 1.9 to 3.4 mW on protocol traffic (model from the previous build; the RTL change since then does not touch the gated groups) |
| `sim/` | cocotb regression summaries and the 11 protocol checks | see `summary.txt` and `protocol_gaps.txt` |
| `uvm/` | UVM summaries per bench (regression, functional and code coverage, planted bugs); full logs in `../uvm/*/logs` | all pass |
| `formal/` | Formal summary and proof logs | all pass; 5 proven, 2 bounded |
| `report/` | One-page evaluation summary | `EVALUATION.md` |

The max-slew and max-capacitance counts in the timing summary are flow warnings. The previous design of record has them too, and they do not fail any check.
