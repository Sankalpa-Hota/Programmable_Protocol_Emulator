![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# PEMU: a programmable protocol emulator ASIC

PEMU is our entry for the [Jane Street protocol emulator ASIC competition](https://blog.janestreet.com/protocol-emulator-asic-competition/). It is a small chip, built on Tiny Tapeout with IHP 130 nm CMOS5L in an 8x4 tile area, that speaks serial protocols by running programs.

There is no UART, SPI or I2C block inside. The chip has four small **protocol engines**. Each one runs its own program of up to 64 16-bit instructions, and that program decides exactly when every pin changes. A protocol is a program loaded by a host after the chip is made, so the chip can learn protocols nobody planned for.

| | |
|---|---|
| Engines | 4, running at the same time, each with its own 64-word program memory (IHP SRAM macro) |
| Instruction rate | up to 1 instruction per clock per engine (50 MHz, signed off in every corner including 1.08 V / 125 C (+0.9 ns slack); about 84 MHz possible in typical silicon), with a 16-bit clock divider per engine |
| Per engine | X, Y registers; 16-bit in/out shift registers with auto pull/push; 4-word TX and RX FIFOs; 16-bit cycle timer; 32-bit CRC unit whose width follows the polynomial |
| Pins | 16 engine pins: 8 bidirectional (`uio`), 5 inputs (`ui[7:3]`), 7 outputs (`uo[7:1]`); any engine can drive any pin it owns |
| Host | SPI target on `ui[2:0]` / `uo[0]`: load programs, write registers, push and pop FIFO data |
| Toolchain | assembler (`sw/pemu/asm.py`), cycle-exact reference model (`sw/pemu/iss.py`), host helpers, example programs |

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
| SPI | target (the chip is the device) | mode 0 | `spi_target_mode0.pasm` (in progress) |
| UART auto-baud | measures an unknown baud rate with the cycle timer | | `uart_autobaud.pasm` (in progress) |
| PS/2 | receiver (device-clocked) | | `ps2_rx.pasm` (in progress) |
| WS2812 LEDs | pulse-width coded output | 800 kbit/s | `ws2812.pasm` (in progress) |
| JTAG | TAP driver: reads a device IDCODE | | `jtag.pasm` (in progress) |
| Low-speed USB, 10BASE-T | stretch goals: line coding, bit stuffing, CRC5/16/32 | | planned |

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

## Repository map

| Path | Content |
|---|---|
| `src/` | RTL: `project.v` (top), `pemu_slice.v`, `pemu_engine.v`, `pemu_host_spi.v`, `pemu_fifo.v`, `pemu_sync.v`, `pemu_imem.v`, `sram_bb.v`; flow settings `config.json` |
| `sw/pemu/` | assembler, reference model, host-side helpers |
| `sw/examples/` | protocol programs |
| `tb/` | testbenches by level, shared helpers in `tb/common/` |
| `test/` | Tiny Tapeout cocotb test (RTL and gate level), IHP SRAM simulation models |
| `docs/` | architecture, verification, checklist, tools, issue log |
| `reports/` | lint, simulation summaries, synthesis and flow reports |
| `scripts/` | regression, coverage merge, area study, logic-depth measurement, formal equivalence check |
| `librelane_plugin_*.py`, `odb_*.py` | custom flow steps: power stripes over the SRAM macros, per-engine placement regions |

## License

Apache License 2.0. The IHP SRAM simulation models in `test/models/` are from the IHP Open PDK (Apache 2.0).
