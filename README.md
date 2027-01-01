![](../../workflows/gds/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/regress/badge.svg) ![](../../workflows/docs/badge.svg)

# PEMU: a programmable protocol emulator chip

Jeevan, Priyansh, Narain and Sankalpa, University of California San Diego. Built for IHP 130 nm CMOS through Tiny Tapeout, 8x4 tiles, 50 MHz.

**[Project report (PDF)](report/PEMU_Project_Report.pdf)** · [3D view of the layout](https://sankalpa-hota.github.io/Programmable_Protocol_Emulator/)

![Top view of the PEMU layout](docs/img/gds_top.png)

## Approach

No protocol is built into the chip. Four small engines share 16 pins. Each one runs a program from its own 256 x 16 SRAM, one 16-bit instruction per tick, with cycle-exact timing. A host loads the programs and moves data over SPI. Work that is too fast for a program (line coding, bit stuffing, CRC, clock recovery) is done by hardware in each engine, and the program sets it up.

To test that this is general, we listed 52 protocols and let a script draw 12 that were allowed to shape the RTL. The other 40 were written after the RTL was frozen. All 40 run without a change to the RTL. The draw and the limits of each program are in [flex/DRAW.md](flex/DRAW.md) and [flex/FINDINGS.md](flex/FINDINGS.md).

## Results

| What | Result |
|---|---|
| Protocols | 65: 13 core, 12 probes, 40 written after the RTL freeze ([list](#protocols-verified)) |
| Flexibility study on the RTL | 60 of 60: 12 probes, 40 held-out protocols, 8 device roles |
| cocotb | 163 of 163 runs, 29 of 29 planted bugs caught |
| UVM | 171 of 171 runs on the RTL and again on gates |
| Formal | 5 blocks proven by induction, 2 checks bounded, 39 covers reached |
| Layout | 43,498 cells, 57.8% utilisation, routing DRC 0, LVS match, precheck 10 of 10 |
| Setup slack at 50 MHz | +2.11 ns slow, +8.79 ns typical, +12.27 ns fast |
| Hold slack | +1.06 ns slow, +0.57 ns typical, +0.26 ns fast |
| Power | 2.3 to 4.0 mW on protocol traffic (estimate from the activity model) |

These are simulation, proof and layout results. The raw reports are in [results](results/README.md).

## Protocols verified

65 protocols, all in simulation, against device models written from the bus rules.

**Core set (13)**

- On the RTL and on gates: UART with auto-baud, SPI modes 0 to 3 (controller and target), I2C controller, JTAG, PS/2, WS2812, low-speed USB, 10 Mbit Ethernet. The PS/2 host and JTAG data register tests run on the RTL only.
- On the RTL: 8-bit parallel bus, CAN-style frames with arbitration, NRZ, SWD, 1-Wire.

**Probes that shaped the RTL (12):** ARINC 429 transmit, I2S transmit, HDLC receive, DMX512, HDQ, ISO 7816, PSI5, quadrature decoder, J1850 VPW, SENT, SWIM, infrared NEC receive.

**Written after the RTL was frozen (40)**

| Group | Protocols |
|---|---|
| Processor and instrument buses | 8080, Z80 memory, IEEE 488 listener, MIL-STD-1553B, ARINC 429 receive |
| Industry, car, building | Modbus RTU, LIN, FlexRay (send only), DALI, SMBus, MDIO |
| Memory and programming | SD card (SPI mode), quad SPI flash, Microwire EEPROM, AVR programmer |
| Sensors and input | DHT22, HX711, BiSS-C, SSI, PDM microphone, Wiegand, NES gamepad |
| Audio and video | S/PDIF, I2S receive, TDM, MIDI, HDMI-CEC |
| Infrared and tags | NEC transmit, RC5, SIRC, RC6, IrDA, EM4100 |
| Motors, models, displays | DShot600, servos, stepper, DCC, SBUS, HD44780, TM1637 |

**Device roles (8 more cases):** I2C device, SPI device in all four modes, low-speed USB device at three host clock speeds.

**At the same time:** UART, I2C, SPI and WS2812 run together in one test.

**Not verified yet**

- Nothing has run on an FPGA or in silicon.
- The parallel bus, CAN, NRZ, SWD and 1-Wire have cocotb tests but no UVM tests.
- The 12 probes, the 40 later protocols and the device roles run on the RTL, not on gates.
- Two formal checks (clock gating, known state after reset) are bounded, not full proofs.
- Full-speed USB is not verified. CAN is frames and arbitration, not a full CAN controller.

## Setup

| You want to | Install |
|---|---|
| Write and simulate protocol programs | Python 3.11 |
| Run the RTL tests | Icarus Verilog, GNU Make, and the Python packages below |
| Run UVM | Verilator 5.052 or later and the Python 3.11 development files. The UVM library is in the repository. |
| Run the formal checks | Z3, Perl and the Python package `yowasp-yosys` |

```bash
# Ubuntu 24.04: python3.11 comes from the deadsnakes PPA
sudo apt-get install -y iverilog make perl z3 python3.11 python3.11-venv python3.11-dev
# macOS
brew install icarus-verilog verilator z3 python@3.11

git clone https://github.com/Sankalpa-Hota/Programmable_Protocol_Emulator.git
cd Programmable_Protocol_Emulator
python3.11 -m venv .venv
.venv/bin/pip install -r test/requirements.txt yowasp-yosys
```

The Verilator package of Ubuntu 24.04 is too old. Take it from the [OSS CAD Suite](https://github.com/YosysHQ/oss-cad-suite-build). All versions we used are in [requirements.md](requirements.md).

## Write a protocol

```bash
cd sw
python3 -m pemu asm examples/uart_tx.pasm        # assemble and list
python3 -m pemu sim examples/tutorial_pulse_tx.pasm --cfg set_base=0,set_count=1,own=1,out_right=1 \
        --push 0xA5 --cycles 120 --vcd pulse.vcd # one engine, open the VCD in GTKWave
```

[docs/QUICKSTART.md](docs/QUICKSTART.md) goes from an empty file to a checked waveform. [docs/ISA_QUICKREF.md](docs/ISA_QUICKREF.md) lists every instruction. [sw/examples](sw/examples) has 33 programs to start from.

## Run the tests

From the top folder:

```bash
python3 flex/heldout.py                        # 40 held-out protocols on the Python model, seconds
.venv/bin/python flex/on_rtl.py heldout        # the same 40 on the RTL
make -C tb/01_fifo regress                     # one cocotb bench, tb/01_fifo to tb/06_system
scripts/regress_all.sh                         # every cocotb bench, planted bugs, flexibility study
make -C uvm/01_fifo regress                    # one UVM bench, uvm/01_fifo to uvm/07_system
scripts/uvm_all.sh rtl                         # every UVM bench (also: gates, bugs)
formal/run_all.sh quick                        # formal checks without the slow ones
```

## Firmware on the demo board

The RP2350 on the Tiny Tapeout board is the host. The MicroPython driver runs against the RTL in simulation and has not been on a real board yet.

```bash
pip install mpremote
python3 sw/micropython/export_programs.py      # after changing a .pasm file
mpremote cp sw/micropython/pemu_mpy.py sw/micropython/programs.py :
mpremote run sw/micropython/demos/uart_hello.py
```

Pins and the board-specific part are in [sw/micropython](sw/micropython/README.md).

## Build the chip

Fork the repository, enable Actions, and set Pages to "GitHub Actions". Every push then runs the Tiny Tapeout flow: layout, precheck, gate-level test and viewer. The layout settings are in `src/config.json`. A smaller chip can be built by changing the parameters of `src/project.v`, such as `NUM_ENGINES` and `FIFO_DEPTH`.

## Where things are

| Folder | Content |
|---|---|
| `src` | RTL and layout settings |
| `sw` | assembler, simulator, example programs, MicroPython driver |
| `tb`, `uvm`, `formal`, `flex`, `test` | cocotb, UVM, formal, flexibility study, Tiny Tapeout test |
| `docs/src` | one document per block, design decisions, issue log |
| `results` | reports of the final runs |
| `report` | project report and its source |

## Use of AI tools

We used Claude from Anthropic, through Claude Code, for documentation, for checking the report logs, and for finding, checking and fixing bugs in the RTL and the tests. Models: Claude Opus 5.5, Claude Opus 5.6 and Claude Fable 5.1. The numbers come from the EDA tools, and their raw reports are in [results](results/README.md).


Apache 2.0, see [LICENSE](LICENSE).
