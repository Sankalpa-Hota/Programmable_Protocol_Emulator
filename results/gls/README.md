# Gate-level simulation of the UVM benches

Every UVM bench was run again on gates instead of RTL. These results are kept apart from the RTL results in `../uvm/`.

**Netlist version.** These runs use the netlist of commit `f505ecc`, before the `OUT_PHASE` option was added for the CAN ACK (issue I9). They will be repeated on the netlist of the next GDS run.

## Result

| Bench | Gate-level view | Runs | Pass | Coverage |
|---|---|---|---|---|
| `01_fifo` | FIFO synthesised to IHP cells | 6 | 6 | 100% (17/17) |
| `02_sync` | synchroniser (WIDTH 16) synthesised | 3 | 3 | 100% (8/8) |
| `03_host_spi` | host SPI, synchroniser (WIDTH 3) and FIFOs synthesised; test wrapper in RTL | 6 | 6 | 100% (23/23) |
| `04_imem_cg` | program memory (IHP SRAM macro model) and clock gate | 3 | 3 | 100% (9/9) |
| `05_engine` | engine synthesised (with its FIFOs and clock gates); every register compared with the reference model every clock | 82 | 82 | 100% (128/128) |
| `06_chip` | post-PnR chip netlist | 27 | 27 | 96.9% (31/32) |
| `07_system` | post-PnR chip netlist, every protocol and packet type | 20 | 20 | 100% (51/51) |
| **Total** | | **147** | **147** | |

The same 147 runs pass on RTL (`../uvm/`). No gate-level build compiles any file from `src/`.

## Where the netlists come from

- **Chip netlist** (`uvm/gls/gate_level_netlist.v`): the routed netlist from the GDS run on `main` (run 43694980556, commit `f505ecc`). That run passed precheck and the template gate-level test. Timing: setup +1.155 ns, hold +0.075 ns, no violations, no DRC or antenna errors.
- **Block netlists** (`uvm/gls/blocks/`): `uvm/gls/build_blocks.sh` synthesises each block with Yosys to the same IHP SG13CMOS5L library as the flow (`dfflibmap` and `abc` on the typical corner, clock gates as `sg13cmos5l_lgcp_1`, program memory as the SRAM macro). Synthesising the blocks separately keeps their register names, so the engine bench can still compare every register with the model.

## Cell models

The PDK's Verilog cell models use UDPs, which Verilator cannot run. `uvm/gls/gen_cells.py` writes zero-delay models from the liberty file instead: one assign per output from the liberty `function`, and hand-written models for the flip-flop (`dfrbpq`) and the clock gate (`lgcp`). Every cell that appears in the netlists (42 types) has a model.

The models were checked against the PDK's own models in Icarus Verilog (`uvm/gls/check/`):

- 35 combinational cells: every input combination, 0 mismatches.
- Flip-flop and clock gate: 20,000 random samples with reset pulses, 0 mismatches.

## How we know the gates are simulated

The NAND2 model was inverted on purpose and `07_system test_uart_tx` was run again: it failed with 4 errors. With the correct model it passes.

## Findings

- **No design issue was found.** Every test that passes on RTL passes on gates.
- **06_chip without the per-clock observer.** On RTL this bench compares the internal state of all four engines with the reference model every clock. The routed netlist does not keep those register names (the flow buffers and renames them), so on gates the observer is off and the bench checks only through the pins and the host port: register reset values and read and write, program memory readback, UART bytes on a pin, pin ownership and output enables, IRQ and STATUS bits, host errors, restart and the packet buffer. The one bin it misses, `observer_saw_mem_ops`, is counted by the observer.
- **Three observation wires kept in the engine netlist.** `line_e`, `lvl_e` and the TX FIFO output are read by the engine bench but have no load in the chip, so synthesis would remove them. They are marked `keep`, which adds a 1-bit mux for `lvl_e` that is not in the real chip. The logic under test is unchanged.
- **Zero delay.** These runs check the synthesised and routed logic, including the clock gates and the SRAM macro, but not delays. Timing is covered by the sign-off STA of the GDS run above.

## How to run

```
# once: the IHP stdcell liberty at the PDK commit of the flow (see tt_submission/pdk.json)
curl -LO https://raw.githubusercontent.com/IHP-GmbH/IHP-Open-PDK/89d42ee6d2fd9b50b86a1aada6fee6673c3e6008/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/lib/sg13cmos5l_stdcell_typ_1p20V_25C.lib
uvm/gls/build_blocks.sh sg13cmos5l_stdcell_typ_1p20V_25C.lib      # block netlists and cell models
cd uvm/07_system && make regress GL=1                              # any bench; logs in logs_gl/
```
