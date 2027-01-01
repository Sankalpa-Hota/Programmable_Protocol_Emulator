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
| Core protocols | UART, SPI, I2C, JTAG, PS/2, WS2812, low-speed USB, 10 Mbit Ethernet, CAN-style frames, SWD, 1-Wire, NRZ, 8-bit parallel bus |
| Flexibility study on the RTL | 60 of 60: 12 probes, 40 held-out protocols, 8 device roles |
| cocotb | 163 of 163 runs, 29 of 29 planted bugs caught |
| UVM | 171 of 171 runs on the RTL and again on gates |
| Formal | 5 blocks proven by induction, 2 checks bounded, 39 covers reached |
| Layout | 43,498 cells, 57.8% utilisation, routing DRC 0, LVS match, precheck 10 of 10 |
| Setup slack at 50 MHz | +2.11 ns slow, +8.79 ns typical, +12.27 ns fast |
| Hold slack | +1.06 ns slow, +0.57 ns typical, +0.26 ns fast |
| Power | 2.3 to 4.0 mW on protocol traffic (estimate from the activity model) |

These are simulation, proof and layout results. The chip has not been tested on an FPGA or in silicon yet. The raw reports are in [results](results/README.md).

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

## Ideas to make it better

- Run it on an FPGA with real devices.
- Full-speed USB. Only low speed is verified.
- Frames longer than the 512-byte packet buffer.
- Deeper FIFOs. Near 1 Mbit/s a program must pack two bytes per word.
- A third counter, a multi-bit shift and a 16-bit constant would make programs shorter.

Apache 2.0, see [LICENSE](LICENSE).
