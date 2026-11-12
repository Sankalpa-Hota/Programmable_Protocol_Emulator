![](../../workflows/gds/badge.svg) ![](../../workflows/docs/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/fpga/badge.svg)

# PEMU: a chip that can learn to speak any wire protocol

When two chips talk to each other over a few wires, they follow a **protocol**: an agreed pattern of when each wire goes high or low. Common ones have names like UART (the "serial port"), SPI and I2C (used by sensors, memories and displays). Most chips have these protocols built in as fixed circuits, so they can only speak the languages they were designed for.

**PEMU** is a small chip that is different: it has no protocol built in. Instead it has four tiny programmable "engines". You load a short program into an engine, and the program decides exactly when each pin changes. Load a UART program and the chip is a serial port; load an I2C program and it talks to a sensor; load a program for a protocol nobody planned for, and it learns that too.

PEMU is our entry for the [Jane Street protocol emulator ASIC competition](https://blog.janestreet.com/protocol-emulator-asic-competition/). It will be manufactured through [Tiny Tapeout](https://tinytapeout.com) on IHP's 130 nm process, in a space of about 1.7 x 0.7 mm.

**[Open the interactive 3D view of the chip](https://sankalpa-hota.github.io/Jane_Street_Protocol_Emulator_ASIC/)**: rotate and zoom the real layout, and switch individual layers on and off.

![Top view of the PEMU layout](docs/img/gds_top.png)

*The finished chip seen from above. The four orange blocks along the bottom left are the memories that hold each engine's program. Everything else, the fine texture, is about 31,800 tiny logic cells (2,429 of them are one-bit memories, "flip-flops") and the wires between them; the remaining space is filled with blank filler cells. The chip's pins are on the top edge, at the left.*

![3D view of a small window of the layout](docs/img/gds_3d_detail.png)

*A 3D close-up of a spot only 22 x 12 micrometres wide (a human hair is about 70 micrometres thick), with the heights stretched so the layers are visible. At the bottom are the transistors. Above them are four layers of metal wiring. Only one of those layers (green) can carry wires left to right; the others run front to back. That single left-to-right layer is the busiest part of the chip, and making everything fit on it was the main challenge of the layout (see "Our trials" below).*

## What the chip can do

| | In plain words | Technical detail |
|---|---|---|
| Engines | 4 independent engines, each running its own program, all at the same time | each with a 64-instruction program memory (IHP SRAM) |
| Speed | each engine can act up to 50 million times per second, guaranteed even when the chip is hot and the supply is low | 50 MHz met in every corner, including 1.08 V and 125 C; about 84 MHz in typical conditions; each engine has its own clock divider to run slower protocols |
| Inside each engine | two counters, two shift registers that turn words into a stream of bits and back, small queues for data in and out, a stopwatch, and a checksum calculator | X, Y registers; 16-bit shift registers with automatic refill and empty; 4-word FIFOs; 16-bit cycle timer; 32-bit CRC unit |
| Pins | 16 pins the engines can use; each pin is given to one engine | 8 bidirectional, 5 input-only, 7 output-only |
| How you control it | a computer or microcontroller (for example the one on the Tiny Tapeout demo board) talks to the chip over 4 wires to load programs and exchange data | SPI target on `ui[2:0]` / `uo[0]` |
| Software | a program to turn readable instructions into the chip's code, a simulator of the chip, and example programs | `sw/pemu/asm.py`, `sw/pemu/iss.py`, `sw/examples/` |

## Does it work?

The chip passed every check of the Tiny Tapeout manufacturing flow (run 16 in our records):

| Check | Result |
|---|---|
| Can it be built? The manufacturing rule check, and a final check that the layout matches the design | passed (every Tiny Tapeout check, including the full design-rule check) |
| Does the finished layout still behave correctly? A simulation of the actual laid-out circuit | passed |
| Is it fast enough? Signals must arrive before the next clock tick, in the worst conditions (hot, low voltage) and the best (cold, high voltage) | yes at 50 MHz, with 0.92 billionths of a second to spare in the worst case and 8 in typical conditions |
| Size and power | about 37% of the space is used by logic cells; about 9.4 milliwatts at 50 MHz (estimate) |

The full story of how the layout was made to fit and run fast, with a drawing of every arrangement we tried, is in [docs/17_place_and_route_journey.pdf](docs/17_place_and_route_journey.pdf). All documents are in one folder, [docs/](docs/), as PDFs: start with [docs/00_overview.pdf](docs/00_overview.pdf).

## Protocols demonstrated

Each protocol below is a short program in `sw/examples/`. Each was tested in simulation against an independent model of the other device (a separate piece of code written from the protocol's official description), running in real time. The "words" are the size of the program: the chip has room for 64 per engine.

| Protocol | What it is used for | What was tested | Program |
|---|---|---|---|
| UART, sending | the classic serial port (terminals, GPS modules, Bluetooth modules) | 115,200 and 1,000,000 bits per second | `uart_tx.pasm` (7 words) |
| UART, receiving | the same, other direction, with a flag for broken characters | 115,200 and 1,000,000 bits per second | `uart_rx.pasm` (12 words) |
| UART, both at once | two engines sending to each other | 1,000,000 bits per second | both of the above |
| SPI, as the controller | fast link to memories, displays, sensors | all four SPI variants ("modes" 0 to 3) at 2.5 MHz | `spi_controller_mode*.pasm` (13 words) |
| I2C, as the controller | two-wire bus for sensors and small memories | 100 and 400 kHz, a device that pauses the clock, repeated start, "no answer" | `i2c_controller.pasm` (44 words) |
| SPI, as the device | the chip answers another controller | three messages in a row, and one cut short | `spi_target_mode0.pasm` |
| UART speed detection | works out an unknown serial speed from one known character | detects 76,800 bits per second, then receives at that speed | `uart_autobaud.pasm` |
| PS/2 | old-style keyboards and mice (the keyboard drives the clock) | keyboard messages with their error check | `ps2_rx.pasm` |
| WS2812 | addressable RGB LED strips (bits coded as pulse lengths) | 800,000 bits per second, within the LED's timing limits | `ws2812.pasm` |
| JTAG | the test and debug port found on most chips | reads a device's identity code, then checks its bypass mode | `jtag.pasm` |
| Low-speed USB, 10 Mbit Ethernet | stretch goals of the competition | the special encoders and checksums they need are built in and tested inside one engine; full end-to-end demos are planned | |

## Our trials

Every important decision we took, whether it worked, and why. The detailed versions are in [12 Design decisions](docs/12_design_decisions.pdf), [13 Issue log](docs/13_issue_log.pdf), [14 PPA and physical design](docs/14_ppa_and_physical_design.pdf) and [17 Place and route journey](docs/17_place_and_route_journey.pdf).

### The overall design

| What we decided | What else we considered | Did it work, and why |
|---|---|---|
| Programmable engines instead of fixed protocol circuits | fixed UART, SPI and I2C circuits; a small general processor that switches pins in software; a tiny re-wireable logic fabric (eFPGA) | **Yes.** Fixed circuits cannot learn new protocols. A general processor needs several instructions for every pin change, so its timing is slow and uneven. A re-wireable fabric this small holds only a few hundred logic blocks. An engine runs one instruction per step, so timing is exact by design: every protocol in the table above is a short program. |
| Four engines | two (too few to run a two-way protocol and a second protocol at once); eight (does not fit with a checksum unit and data queues in each) | **Yes.** Four fit in the space with room to spare, and several protocols run at once. |
| 16-bit instructions, with a small field each program can split between "wait N steps" and "change these pins too" | 32-bit instructions (twice the memory); a fixed split (every program pays for features it does not use) | **Yes.** A serial-port sender fits in 7 instructions, an I2C controller in 44. |
| Program memory: one small memory block per engine | first version: one shared memory built from ordinary logic cells; one large shared memory block | **Changed after measuring, then yes.** The logic-cell memory took 463,600 square micrometres; four memory blocks bring the whole design to 339,800 with four times the space for programs. One shared block has a single door and cannot feed four engines at every step. |
| One shared "write these pins" circuit per engine | first version: a separate copy inside each of seven instructions | **Yes.** Only one instruction runs at a time, so sharing costs nothing and removed seven copies. |
| Each pin is owned by one engine; the owner sets its value and direction | let all engines drive pins and combine them; make every program set pin directions itself | **Yes.** Predictable sharing, and programs need no setup code. |
| "Open-drain" pins (needed by I2C, where a pin is either pulled low or let go) handled in the same instruction that moves the clock | extra instructions for every I2C bit | **Yes.** I2C at 100 and 400 kHz, including a device that holds the clock to slow things down. |
| Control link: a standard 4-wire SPI connection | a wide parallel bus (too many pins); a custom link (the controller would need special hardware) | **Yes.** The demo board's microcontroller has SPI built in. A message cut off half-way no longer loses data (after fixing issue I3). |
| A checksum (CRC) calculator in each engine, whose size is read from the checksum formula itself | checksums in software (too slow); one shared calculator; only three fixed checksum types; a separate size setting | **Yes, after a fix (I2).** The first version left extra bits set and gave a wrong result for a standard 16-bit checksum. Deriving the size from the formula fixed it, and it can no longer be set up wrongly. |
| A stopwatch the program can read in one instruction | counting in a program loop | **Yes.** The UART speed detector measures an unknown speed from a single character. |
| "Jump when this pin changes" (an event), which must be re-armed by the program after each use | checking the pin in a loop; full interrupts | **Added after testing, yes.** The SPI device program catches the start of every message; the tests check three messages in a row. |
| Exact-rate clock divider (with a fraction), readable bit counters, letting the line encoder hand a pin back, decoding received NRZI signals | not in the first version | **Added during testing, yes.** Serial speeds come out exact; programs can see how many bits are left; USB-style signals are possible. |

### Making the circuit small and fast

"Logic depth" below means how many logic cells a signal passes through in one clock tick: fewer cells means a faster chip.

| What we decided | Did it work, and why |
|---|---|
| Measure the area of each option with the real cell library before building the layout | **Yes.** It gave the numbers behind the memory choice and the shared circuits. |
| One shared bit-shifting circuit per engine instead of five | **Yes.** Each engine became about 2.5% smaller, with fewer wires. |
| Keep each engine's settings next to that engine | **Yes.** Hundreds of wires that crossed the whole chip became 21; part of the fix for the crowded wiring. |
| Read one signal from a stored copy one tick later instead of from the middle of a long calculation | **Yes.** Removed the slowest group of paths (2.3 billionths of a second) in run 5. |
| Rewrite the engine's logic to be shallower: simpler masks, shifting directly by the instruction's number, no subtractions in the way | **Yes.** Longest path from 48 to 44 cells, the receive path from 45 to 37, size up only 0.08%. A mathematical proof (formal equivalence check) shows the new circuit behaves exactly like the old one in every case. |
| Another rewrite that looked faster on paper | **No.** The synthesis tool reorganised the circuit and other paths became 17 to 19 cells longer, so we dropped it. |
| Other textbook speed-ups (one-hot state machines, removing resets, adder trees) | **Not used.** The only state machine has three states; removing a reset would make an empty queue return random data; the engine has no large additions. |
| An extra pipeline step after the program memory | **Not needed.** It would make every program one step slower to react; 50 MHz was reached without it. |

### Testing

| What we decided | Did it work, and why |
|---|---|
| A separate software model of the engine that runs side by side with the circuit and is compared at every clock tick | **Yes.** Any difference shows up at the exact tick it happens. |
| Independent models of the other devices, written from the official protocol descriptions | **Yes.** They caught mistakes where our circuit and our own model agreed with each other but were both wrong (issues I2, I4, I5). |
| 23 deliberately planted bugs that the tests must catch | **Yes, and they found weak spots in the tests themselves** (a test script that never really ran the bugged versions, and a missing edge case), both fixed. |
| A checklist of situations every test bench must reach (coverage) | **Yes.** All 190 of 190 situations reached. |
| Waveforms saved as readable text | **Yes.** They can be read in any editor and quoted in the documents. |

### The physical layout

Turning the circuit into a physical layout was the hardest part, for one reason: the chip has only one wiring layer that can run left to right, and the chip is wide. Each "run" below is one full build of the layout on GitHub (one to two hours each).

| Run | What we tried | What happened, and why |
|---|---|---|
| 1, 2 | first builds | **Failed, then fixed:** the build tools did not know the memory blocks yet, and the tools had wrongly used one of the large pin circuits as an ordinary cell. |
| 3 | default settings | **Failed:** the left-to-right wiring layer was 95% full everywhere; the wiring step ran for six hours and was stopped. **Fix:** a smaller circuit (cells chosen for size), engine settings kept next to each engine, shared circuits, cells spread out more. |
| 5 | the fixed version | **Wiring solved.** But in the worst conditions (hot, low voltage) some signals arrived 5.4 billionths of a second too late: the program memory alone takes 5.4 of the 20 available. |
| 7 | an extra repair step after wiring | **Failed:** it added cells, and the wiring no longer fit. Dropped. |
| 8 | without it, slower clock (40 MHz) | **Very close:** everything passed except the worst conditions, by 0.77 billionths of a second. The slowest signal took a 5.3 mm detour through the chip. |
| 10 to 12 | force each engine to sit right above its own memory | **Failed:** the first two attempts had bugs in our own tool; the third worked as designed but needed 32% more wire. Measuring showed why: all engines connect heavily to the shared pin circuit near the pins, so spreading them apart made those wires long. |
| 13 | move the shared control logic to the centre | **Stopped before finishing:** our measurements predicted the left-to-right layer would be 129% full, which cannot work. |
| 14 | back to run 8's arrangement, with the faster logic and stricter repair settings | **First complete success**, at a slightly slower clock (about 36 MHz guaranteed). |
| 15 | the same, and let the placement tool give priority to the slowest signals ("timing-driven placement") | **The biggest single improvement:** 6 billionths of a second gained, because the tool pulled the cells of the slow signals together. |
| 16 | the same at 50 MHz | **Our final version:** 50 MHz guaranteed in all conditions. |
| 17 | put the memories where the placement tool naturally puts each engine (two at the top, two at the bottom) | **Worked on its own:** 2 billionths of a second better than run 14. |
| 18 | run 17's memory positions together with run 15's method, at 50 MHz | **Did not work:** one wiring error was left, and it was slower than run 16. Run 15's method already pulls the slow signals together, so moving the memories added nothing except more left-to-right wires. Run 16 stays our final version. |
| from run 14 on | always run a known-good version next to every experiment | **Worked:** a failed experiment can no longer cost progress. |

## Competition requirements

The full list of rules and judging points, and where each is met, is in [docs/15_competition_checklist.pdf](docs/15_competition_checklist.pdf). In short:

| Requirement | Where |
|---|---|
| Reprogrammable after manufacturing, not fixed protocol circuits | [docs/01_architecture.pdf](docs/01_architecture.pdf), [docs/02_instruction_set.pdf](docs/02_instruction_set.pdf) |
| IHP CMOS5L Tiny Tapeout template, 8x4 tiles | [info.yaml](info.yaml) |
| The reset input brings everything to a known state; programs are reloaded after the design is selected again | [docs/01_architecture.pdf](docs/01_architecture.pdf), [docs/09_pins_registers_irq.pdf](docs/09_pins_registers_irq.pdf) |
| The circuit description (RTL) | [src/](src/) |
| Tests | [tb/](tb/) (from single blocks up to the whole chip with protocol devices), [test/](test/) (the Tiny Tapeout test, also run on the final layout) |
| A passing layout and Tiny Tapeout checks | GitHub Actions `gds` workflow: everything passes at 50 MHz (run 16); reports in [reports/pnr](reports/pnr), [reports/sta](reports/sta), [reports/precheck](reports/precheck), [reports/gl](reports/gl) |
| Architecture and instruction set documents | [docs/01_architecture.pdf](docs/01_architecture.pdf), [docs/02_instruction_set.pdf](docs/02_instruction_set.pdf), and one PDF per block (03 to 09) |
| Assembler and example programs | [sw/pemu/asm.py](sw/pemu/asm.py), [sw/examples/](sw/examples/) |
| How the design was verified | [docs/11_verification.pdf](docs/11_verification.pdf) |
| Every tool, command and report | [docs/16_tools_commands_reports.pdf](docs/16_tools_commands_reports.pdf), [reports/](reports/) |
| Every problem found and its fix | [docs/13_issue_log.pdf](docs/13_issue_log.pdf); decisions in [docs/12_design_decisions.pdf](docs/12_design_decisions.pdf); the layout work in [docs/14_ppa_and_physical_design.pdf](docs/14_ppa_and_physical_design.pdf) and [docs/17_place_and_route_journey.pdf](docs/17_place_and_route_journey.pdf) |

## Using the chip

A controller, for example the microcontroller on the Tiny Tapeout demo board, talks to the chip over SPI: `ui[0]` clock, `ui[1]` chip select, `ui[2]` data in, `uo[0]` data out (clock at most 1/8 of the chip's clock). To run a protocol:

1. Reset the chip (after power-up or after selecting the design again).
2. Write the program into an engine's memory (command `0x50`, address `engine << 6 | word`).
3. Set the engine's settings: speed, which pins it uses and owns, how its shift registers behave.
4. Restart the engine and clear its queues (CMD register), then switch it on (CTRL register).
5. Send data to it (`0x3e`) and read results back (`0x4e`).

`tb/common/chip.py` does exactly this and serves as the reference driver.

## Running the tests yourself

```bash
# Python environment for the tests (cocotb + Icarus Verilog)
uv venv .venv --python 3.11
uv pip install --python .venv/bin/python -r test/requirements.txt

# turn a program into the chip's code
PYTHONPATH=sw python -m pemu.asm sw/examples/uart_tx.pasm

# run every test (all tests, several random seeds, plus the planted-bug check); writes reports/sim/summary.txt
./scripts/regress_all.sh

# one test
cd tb/06_system && make run TEST=test_i2c_eeprom
```

Each test writes a log, a text waveform and its coverage into the bench's `logs/` folder.

| Level | Tests | What they check |
|---|---|---|
| Small blocks | `tb/01_fifo`, `tb/02_sync` | the data queues and the input synchroniser |
| One engine | `tb/03_engine` | the engine against its software model at every clock tick, on hand-written and random programs, and against published standards |
| Control link | `tb/04_host_spi` | real SPI messages, including messages cut short |
| Whole chip | `tb/05_chip` | all four engines against four models inside the real chip, pin ownership, memory protection |
| Real protocols | `tb/06_system` | the example programs talking to independent device models at standard speeds |

112 of 112 test runs pass, all 190 coverage points are reached, and all 23 planted bugs are caught.

## Repository map

| Path | Content |
|---|---|
| `src/` | the circuit description (Verilog) and the layout settings `config.json` |
| `sw/pemu/` | assembler, software model of the engine, helpers |
| `sw/examples/` | protocol programs |
| `tb/` | tests, from single blocks to the whole chip |
| `test/` | the Tiny Tapeout test (also run on the final layout) and memory models |
| `docs/` | the documents as PDFs (00 to 17), their sources, and pictures |
| `reports/` | results: simulations, circuit size, layout, timing, manufacturing checks |
| `scripts/` | test runner, size and speed measurements, equivalence proof, layout analysis, 3D picture |
| `librelane_plugin_*.py`, `odb_*.py` | extra layout steps: powering the memory blocks (used); keeping engines next to their memories (tried in runs 10 to 12, switched off) |

## License

Apache License 2.0. The IHP SRAM simulation models in `test/models/` are from the IHP Open PDK (Apache 2.0).
