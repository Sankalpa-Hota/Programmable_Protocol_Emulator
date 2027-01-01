# PEMU evaluation summary

Final build: GitHub run 52606977837, commit 11116a4 (IHP sg13cmos5l, Tiny Tapeout 8x4, 50 MHz).

| Area | Result | Evidence |
|---|---|---|
| GDS | built, routing DRC 0, LVS match | `../pnr/` |
| Precheck | all checks pass | `../precheck/results.md` |
| Timing (slow / typical / fast) | setup +2.11 / +8.79 / +12.27 ns, hold +1.06 / +0.57 / +0.26 ns | `../sta/summary.rpt` |
| Gate-level simulation | template tests 2 of 2 pass on the routed netlist; all 7 UVM benches on gates, 171 of 171 runs pass | `../gl/results.xml`, `../gls/README.md` |
| Area | 585,365 um^2 standard cells, 4 SRAM macros of 256 x 16, 57.8% utilisation | `../pnr/metrics.csv` |
| Power on protocol traffic | 2.3 to 4.0 mW (17.8 mW with every gate open) | `../power/power_model_final.txt` |
| UVM | 7 benches, all 171 runs pass, 100% functional coverage in every bench, 29 of 29 planted bugs caught, 96.4% line and 96.0% branch coverage of the RTL in the engine bench (points never reached are listed per bench) | `../uvm/` |
| Formal | 5 blocks proven by induction, gating and reset checked by bounded miters, 39 of 39 covers reached | `../formal/SUMMARY.md` |
| cocotb | full regression passes, plus 11 protocol checks (parallel bus, CAN, NRZ, SWD, 1-Wire), the PS/2 host, a JTAG data register test and a four-protocol concurrency test on the final RTL | `../sim/summary.txt`, `../sim/protocol_gaps.txt` |
| Lint | no errors | `../lint/verilator_lint.txt` |

Issue I8 (docs 13), the TX coder taking its line level one clock late after a raw pin write, is fixed with a 4-bit register that keeps the OUT_BASE of the write. The stall checks on the SRAM-to-pin path were shortened by 10 logic levels at the same time, which raised slow-corner setup slack from +0.33 to +1.15 ns.

## Known limitations and open items

Design limits (by choice or by the pin and area budget):
- The host SPI port refills a 4-word FIFO. At high bit rates (CAN at 1 Mbit/s, NRZ at 5 to 10 clocks per bit) a program must pack two bytes per 16-bit word to keep the line fed.
- Decoded `IN` puts the first received bit in bit 0, so MSB-first fields are reversed in the program or by the host.
- Parallel capture runs at up to one pixel per 10 clocks. The RX FIFO holds 8 pixels, so the host drains it between lines.
- A 16-bit parallel bus does not fit: after the 4 host pins, 8 bidirectional, 7 output and 5 input pins are left.
- The CRC unit starts at 5 bits, so the 32-bit SWD data parity is computed by the host.
- The delay field is 3 bits, so long waits (1-Wire slots) use counted loops.
- A build with `NUM_ENGINES=2` still places all 4 SRAM macros (the unused two are tied off). Leaving them out needs a change to the macro list in `src/config.json`.

Verification still open:
- Power figures come from an activity model, not from silicon or from a sign-off power tool.
- Formal items 1 (clock gating equivalence) and 2 (known state after reset) are bounded checks, not full proofs.
- The 11 protocol checks (parallel bus, CAN, NRZ, SWD, 1-Wire) run in cocotb only. They have no UVM counterparts yet.
- Several chip-level tests assume 4 engines and 4-word FIFOs, so reduced builds (`NUM_ENGINES=2`, `HAS_PBUF=0`) fail those fixed checks even though the model comparison matches.
- Full-speed USB (12 Mbit/s) is not verified. Only low-speed USB is tested.
