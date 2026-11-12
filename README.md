![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# PEMU: a programmable protocol emulator ASIC

PEMU is our entry for the [Jane Street protocol emulator ASIC competition](https://blog.janestreet.com/protocol-emulator-asic-competition/). It is a small chip, built on Tiny Tapeout with IHP 130 nm CMOS5L in an 8x4 tile area, that speaks serial protocols by running programs.

**[Open the interactive 3D view of the chip](https://sankalpa-hota.github.io/Jane_Street_Protocol_Emulator_ASIC/)** (Tiny Tapeout GDS viewer: rotate, zoom and switch layers on the final layout).

![Top view of the PEMU layout](docs/img/gds_top.png)

*Top view of the final layout (design of record, run 16), rendered by the Tiny Tapeout flow: the four program-memory SRAMs along the bottom left, the standard-cell logic above and beside them, the pins on the top edge at the left.*

![3D view of a small window of the layout](docs/img/gds_3d_detail.png)

*3D view of a 22 x 12 um window of the routed logic, made from the GDS with `scripts/gds_3d_view.py` (heights exaggerated). Transistors and Metal1 are inside the cells at the bottom; Metal2 and Metal4 run vertically; Metal3 (green) is the only horizontal signal layer and the busiest, which drove most of the physical-design decisions below.*

## How it works

![Block diagram of the chip](docs/img/block_chip.png)

*The whole chip. A host (for example the RP2350 on the demo board) talks SPI to `pemu_host_spi`, which loads each engine's program into its SRAM, writes the registers and moves FIFO data. All 16 synchronised pins go to every engine; the pin crossbar gives each pin to the highest-numbered engine that owns it.*

![Block diagram of one engine](docs/img/block_engine.png)

*One engine. Each tick of the clock divider executes at most one instruction from the SRAM (an instruction can wait for a pin, a FIFO or an IRQ, or add a delay). OUT and IN move bits between the shift registers, the FIFOs and the pins through one shared funnel shifter; the CRC unit and the line coder work on those bits in hardware.*

There is no UART, SPI or I2C block inside. The chip has four small **protocol engines**. Each one runs its own program of up to 64 16-bit instructions, and that program decides exactly when every pin changes. A protocol is a program loaded by a host after the chip is made, so the chip can learn protocols nobody planned for.

| | |
|---|---|
| Engines | 4, running at the same time, each with its own 64-word program memory (IHP SRAM macro) |
| Instruction rate | up to 1 instruction per clock per engine (50 MHz, signed off in every corner including 1.08 V / 125 C (+0.9 ns slack); about 84 MHz possible in typical silicon), with a 16-bit clock divider per engine |
| Per engine | X, Y registers; 16-bit in/out shift registers with auto pull/push; 4-word TX and RX FIFOs; 16-bit cycle timer; 32-bit CRC unit whose width follows the polynomial |
| Pins | 16 engine pins: 8 bidirectional (`uio`), 5 inputs (`ui[7:3]`), 7 outputs (`uo[7:1]`); any engine can drive any pin it owns |
| Host | SPI target on `ui[2:0]` / `uo[0]`: load programs, write registers, push and pop FIFO data |
| Toolchain | assembler (`sw/pemu/asm.py`), cycle-exact reference model (`sw/pemu/iss.py`), host helpers, example programs |

| Sign-off (run 16) | Result |
|---|---|
| GDS, Tiny Tapeout precheck (including full DRC), gate-level simulation of the routed netlist | pass |
| Clock | 50 MHz met in every corner: setup slack +0.92 ns at 1.08 V / 125 C, +8.08 ns typical, +12.31 ns fast; hold positive everywhere |
| Routing | 0 detailed-routing violations, LVS match, Metal3 57% used |
| Size, power | 36.5% standard-cell utilisation, 106,520 instances, about 9.4 mW at 50 MHz (typical corner, flow estimate) |

The whole place-and-route story, with a drawing of every floorplan we tried, is in [docs/17_place_and_route_journey.pdf](docs/17_place_and_route_journey.pdf).

**All documentation is in one folder, [docs/](docs/), as PDFs: start with [docs/00_overview.pdf](docs/00_overview.pdf).**

## Protocols demonstrated

Every protocol below is a program in `sw/examples/`. Each is checked in simulation against an independent device model that implements the protocol from its standard, in real time.

| Protocol | Role | Settings verified | Program |
|---|---|---|---|
| UART 8N1 | transmitter | 115200 baud, 1 Mbaud | `uart_tx.pasm` (7 words) |
| UART 8N1 | receiver, with framing-error flag | 115200 baud, 1 Mbaud | `uart_rx.pasm` (12 words) |
| UART | TX and RX on two engines at once, looped back | 1 Mbaud | both of the above |
| SPI | controller | modes 0, 1, 2, 3 at 2.5 MHz | `spi_controller_mode*.pasm` (13 words) |
| I2C | controller, open drain | 100 kHz and 400 kHz, clock stretching, repeated START, NACK | `i2c_controller.pasm` (44 words) |
| SPI | target (the chip is the device) | mode 0; three frames with the event vector re-armed, one frame cut short | `spi_target_mode0.pasm` |
| UART auto-baud | measures an unknown baud rate with the cycle timer | 76800 baud from a 0x55 sync byte, then receives at that rate | `uart_autobaud.pasm` |
| PS/2 | receiver (device-clocked) | 16.7 kHz keyboard frames, parity checked | `ps2_rx.pasm` |
| WS2812 LEDs | pulse-width coded output | 800 kbit/s, two frames of three LEDs within the datasheet timing | `ws2812.pasm` |
| JTAG | TAP driver | reads the IDCODE of an IEEE 1149.1 TAP model, then checks BYPASS | `jtag.pasm` |
| Low-speed USB, 10BASE-T | stretch goals | line coder (NRZI, Manchester, bit stuffing, clock recovery) and CRC5/16/32 in hardware, tested at engine level; full system demos planned | |

## Competition requirements

The full list of rules and judging points, with where each one is met, is in [docs/15_competition_checklist.pdf](docs/15_competition_checklist.pdf). In short:

| Requirement | Where |
|---|---|
| Reprogrammable after fabrication, not fixed protocol blocks | [docs/01_architecture.pdf](docs/01_architecture.pdf), [docs/02_instruction_set.pdf](docs/02_instruction_set.pdf) |
| IHP CMOS5L Tiny Tapeout template (main branch), 8x4 tiles | [info.yaml](info.yaml) |
| `rst_n` brings every flop to a known state; program is reloaded after reselection | [docs/01_architecture.pdf](docs/01_architecture.pdf), [docs/09_pins_registers_irq.pdf](docs/09_pins_registers_irq.pdf) |
| RTL | [src/](src/) |
| Tests | [tb/](tb/) (IP, block, chip and system levels), [test/](test/) (Tiny Tapeout cocotb test, also used for gate level) |
| GDS and precheck from the Tiny Tapeout flow | GitHub Actions `gds` workflow: GDS, precheck and gate-level test pass at 50 MHz (run 16); reports in [reports/pnr](reports/pnr), [reports/sta](reports/sta), [reports/precheck](reports/precheck), [reports/gl](reports/gl) |
| Architecture and instruction set documentation | [docs/01_architecture.pdf](docs/01_architecture.pdf), [docs/02_instruction_set.pdf](docs/02_instruction_set.pdf), and one PDF per block (03 to 09) |
| Assembler and example programs | [sw/pemu/asm.py](sw/pemu/asm.py), [sw/examples/](sw/examples/) |
| Verification write-up | [docs/11_verification.pdf](docs/11_verification.pdf) |
| Every tool, command and report | [docs/16_tools_commands_reports.pdf](docs/16_tools_commands_reports.pdf), [reports/](reports/) |
| Every design and verification problem found, and its fix | [docs/13_issue_log.pdf](docs/13_issue_log.pdf); design choices in [docs/12_design_decisions.pdf](docs/12_design_decisions.pdf); physical design and every flow run in [docs/14_ppa_and_physical_design.pdf](docs/14_ppa_and_physical_design.pdf) |

## Quick start

```bash
# Python environment for the testbenches (cocotb + Icarus Verilog)
uv venv .venv --python 3.11
uv pip install --python .venv/bin/python -r test/requirements.txt

# assemble a program
PYTHONPATH=sw python -m pemu.asm sw/examples/uart_tx.pasm

# run every testbench (all tests, all seeds, plus the planted-bug check); writes reports/sim/summary.txt
./scripts/regress_all.sh

# one bench, one test
cd tb/06_system && make run TEST=test_i2c_eeprom
```

Each run writes `logs/<test>_s<seed>.log`, a text waveform `logs/<test>_s<seed>_wave.txt`, and coverage `logs/<test>_s<seed>.cov`.

## Using the chip from a host

The host (for example the RP2350 on the Tiny Tapeout demo board) talks SPI mode 0 to `ui[0]` SCK, `ui[1]` CS_N, `ui[2]` MOSI, `uo[0]` MISO, with SCK at most 1/8 of the chip clock. To run a protocol:

1. Pulse `rst_n` (after power-up or after the design is selected again).
2. Write the program into an engine's memory: command `0x50`, address `engine << 6 | word`.
3. Write the engine's registers: clock divider, wrap points, pin bases, shift settings and the pins it owns.
4. Write CMD to restart the engine and clear its FIFOs, then set its bit in CTRL to start it.
5. Push data into its TX FIFO (`0x3e`) and pop results from its RX FIFO (`0x4e`).

`tb/common/chip.py` does exactly this and is the reference host driver.

## Verification at a glance

Results from the latest run of `scripts/regress_all.sh` (see [reports/sim/summary.txt](reports/sim/summary.txt)):

| Level | Bench | What it checks |
|---|---|---|
| IP | `tb/01_fifo`, `tb/02_sync` | FIFO against a list model, every corner; synchronizer latency with asynchronous input changes |
| Block | `tb/03_engine` | the engine against the reference model, **every register, every clock**, on directed and random programs; external standards (UART framing, the published CRC-16/USB check value) |
| Block | `tb/04_host_spi` | real SPI frames through the synchronizer; registers, program memory, FIFOs, aborted frames, error counting |
| Chip | `tb/05_chip` | all four engines in lock step with four models inside the real top level; register map; pin ownership; program memory guard |
| System | `tb/06_system` | protocol programs against independent device models at standard speeds |

112 of 112 test runs pass, every bench has 100% functional coverage (190 of 190 bins), and every planted bug (23 `BUG_*` defines in the RTL) is caught. RTL optimisations are also proven equal to the previous version by a formal equivalence check (`scripts/equiv_engine.sh`). Each problem found on the way is written up in the issue log, with its cause, its fix and how it was caught.

## Our trials

Every significant decision we took, whether it worked, and why. Details are in [12 Design decisions](docs/12_design_decisions.pdf), [13 Issue log](docs/13_issue_log.pdf), [14 PPA and physical design](docs/14_ppa_and_physical_design.pdf) and [17 Place and route journey](docs/17_place_and_route_journey.pdf).

### Architecture

| Decision | Alternatives we weighed | Outcome and why |
|---|---|---|
| Programmable engines, no protocol in hardware | fixed UART/SPI/I2C blocks; a small CPU bit-banging pins; an eFPGA fabric | **Worked.** Fixed blocks cannot learn new protocols; a CPU spends several instructions per pin edge and its timing depends on branches; an eFPGA of this size holds a few hundred LUTs. One instruction per tick gives exact timing by construction: every protocol in the table above is a short program. |
| Four engines | two (too few for two-direction protocols plus a second protocol); eight (does not fit with per-engine CRC and FIFOs) | **Worked.** Four fit the 8x4 area at 36.5% utilisation and run UART TX and RX, or several protocols, at once. |
| 16-bit instructions with a delay/side-set field split per program | 32-bit instructions (double memory, does not match the 16-bit SRAM); fixed side-set width (every program pays for it) | **Worked.** UART TX fits in 7 words, I2C in 44. |
| Program memory: four private 64 x 16 SRAM macros | one shared flip-flop memory with four read ports (first version); one shared 256 x 16 macro | **Changed after measurement, worked.** The flip-flop version measured 463,600 um^2; four macros give the whole design 339,800 um^2 and 4 times the words. One shared macro has one port and cannot feed four engines every clock. |
| One shared pin-write unit per engine | a separate write network in each of seven instruction cases (first version) | **Worked.** Only one instruction runs per tick, so sharing costs nothing; seven 16-bit crossbars were removed. |
| Pin ownership masks, directions follow ownership on restart | an OR of all engine outputs; setup instructions in every program; a direction register | **Worked.** Deterministic sharing, no setup words; checked at chip level. |
| Open drain through side-set on pin directions | extra direction-change instructions in every I2C bit | **Worked.** I2C at 100 and 400 kHz with clock stretching. |
| Host link: SPI target mode 0, 4 pins | a parallel bus; a custom protocol | **Worked.** The demo board's RP2350 drives it with hardware SPI; frames cut short never lose data (after fix I3). |
| Per-engine CRC unit, width from the polynomial | CRC in software; one shared unit; fixed CRC5/16/32 modes; a width register | **Worked after fix I2.** The first version left bits above the width set and gave a wrong CRC-16; the width is now derived from the polynomial, so it cannot be misconfigured. |
| Cycle timer read with one instruction | counting with a program loop | **Worked.** UART auto-baud measures 76800 baud from one sync byte. |
| Pin-event vectors (one-shot, re-armed by the program) | polling loops; interrupts with saved state | **Added after verification, worked.** The SPI target found frame starts reliably; a one-shot vector needs re-arming, which the system test checks over three frames. |
| Fractional clock divider, shift-counter reads, line-coder pin hand-back, NRZI receive | none of these in the first version | **Added during verification, worked.** Exact UART baud rates; programs can test how many bits are left; USB SE0 can be driven by a raw pin write. |

### RTL and PPA

| Decision | Outcome and why |
|---|---|
| Area study with the IHP liberty before the flow | **Worked.** Gave the numbers behind the SRAM choice and the shared units, and set the area budget. |
| One 32-bit funnel shifter per engine instead of five shifters | **Worked.** 66,561 instead of 68,295 um^2 per engine, and fewer wires. |
| Engine slices: configuration registers next to each engine | **Worked.** Replaced hundreds of cross-chip wires with a 21-wire bus; part of the routing fix. |
| Line-coder level taken from a register one clock later | **Worked.** Removed the worst 2.3 ns from the slow-corner paths of run 5. |
| RTL rewritten for depth: thermometer masks, shifts by the instruction field, rotate without subtractor, CRC mask as a chain | **Worked.** Deepest path 48 to 44 cells, receive-FIFO path 45 to 37, area +0.08%; proven equal to the old engine by formal equivalence (1446 of 1446 points). |
| A register-controlled shifter for the pushed word | **Did not work.** Correct, but synthesis restructured the shared shift logic and the ISR and OSR paths got 17 to 19 cells deeper. Dropped. |
| One-hot state encoding, removing the FIFO data reset, adder trees | **Not used.** The only state machine has three states; removing the reset would make an empty-FIFO read undefined; there are no multi-operand sums. |
| Fetch pipeline stage | **Not needed.** It would remove the SRAM delay from every path but changes the timing of every program; 50 MHz closed without it. |

### Verification

| Decision | Outcome and why |
|---|---|
| A cycle-exact reference model in lock step with the RTL, every register, every clock | **Worked.** Any difference is reported at the exact clock it appears. |
| Independent device models written from the protocol standards | **Worked.** They caught what lock step cannot: the model and RTL agreeing on a wrong behaviour (issues I2, I4, I5). |
| Planted bugs (23 `BUG_*` defines) that the benches must catch | **Worked, and found test weaknesses:** a runner that never really ran the bug builds (T1) and a missing boundary test (T2), both fixed. |
| Functional coverage with a 100% goal on every bench | **Worked.** 190 of 190 bins. |
| Text waveforms instead of binary dumps | **Worked.** Readable in any editor, used in the documents. |
| Formal equivalence for RTL optimisations | **Worked.** Proves an optimisation changed nothing, independently of the tests. |

### Physical design

| Run(s) | What we tried | Outcome and why |
|---|---|---|
| 1, 2 | first flow runs with SRAM macros | **Failed, fixed:** the SRAM module needed a blackbox; synthesis used an I/O pad as a buffer, so all I/O cells were excluded. |
| 3 | default synthesis, density 60% | **Failed:** Metal3, the only horizontal layer, 95% full; detailed routing ran into GitHub's 6-hour limit. Fix: area-oriented synthesis, engine slices, shared shifters, density 45%, stop early on overflow. |
| 5 | the fixed floorplan at 20 ns | **Routing solved**; slow corner missed by 5.38 ns (every path starts at an SRAM output, 5.4 ns in that corner). |
| 7 | timing repair after global routing | **Failed:** it added cells and the re-route overflowed Metal3. Dropped. |
| 8 | without it, 25 ns | **Closest:** everything passed except the slow corner by 0.77 ns; the worst path was 44 cells over 5.3 mm of wire. |
| 10 to 12 | each engine fenced above its own SRAM, one SRAM per quarter | **Failed:** first two runs were bugs in our region step; run 12 worked as designed but used 32% more wire. Analysis showed why: shared cells locked into the wrong column, and the engines spread away from the pin crossbar they all connect to. |
| 13 | host interface moved to the centre | **Stopped by analysis:** the predicted worst cut line was 129% of the Metal3 capacity. |
| 14 | run 8's floorplan + RTL depth cut + 1 ns slew limit + 0.5 ns setup target, 28 ns | **First passing build** (GDS, precheck, gate level), slow corner +3.52 ns. |
| 15 | + timing-driven placement | **Worked best:** +9.52 ns; the placer pulls the critical cells together. |
| 16 | the same at 20 ns | **Design of record:** 50 MHz in every corner, +0.92 ns slow corner. |
| 17 | SRAMs where the placer puts each engine (two top, two bottom) | **Worked:** +2 ns over run 14 at the same clock; the combination with timing-driven placement at 20 ns is the last run. |
| always, from run 14 | a known-good baseline run next to every experiment | **Worked:** experiments can no longer cost progress. |

## Repository map

| Path | Content |
|---|---|
| `src/` | RTL: `project.v` (top), `pemu_slice.v`, `pemu_engine.v`, `pemu_host_spi.v`, `pemu_fifo.v`, `pemu_sync.v`, `pemu_imem.v`, `sram_bb.v`; flow settings `config.json` |
| `sw/pemu/` | assembler, reference model, host-side helpers |
| `sw/examples/` | protocol programs |
| `tb/` | testbenches by level, shared helpers in `tb/common/` |
| `test/` | Tiny Tapeout cocotb test (RTL and gate level), IHP SRAM simulation models |
| `docs/` | the PDFs (00 to 17), their sources in `docs/src/`, the build tools in `docs/tools/`, pictures in `docs/img/` |
| `reports/` | lint, simulation summaries, synthesis and flow reports |
| `scripts/` | regression, coverage merge, area study, logic-depth measurement, formal equivalence check, placement analysis, 3D layout view |
| `librelane_plugin_*.py`, `odb_*.py` | custom flow steps: power stripes over the SRAM macros (used); per-engine placement regions (tried in runs 10 to 12, switched off) |

## License

Apache License 2.0. The IHP SRAM simulation models in `test/models/` are from the IHP Open PDK (Apache 2.0).
