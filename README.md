![](../../workflows/gds/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/regress/badge.svg) ![](../../workflows/docs/badge.svg)

# PEMU: a programmable protocol-emulator chip

**Team:** Jeevan, Priyansh, Narain and Sankalpa

**University of California San Diego**

Built for IHP 130 nm CMOS through Tiny Tapeout, 8x4 tiles, 50 MHz.

![Top view of the PEMU layout](docs/img/gds_top.png)

[![Interactive 3D view of the layout, click to open](docs/img/gds_3d_detail.png)](https://sankalpa-hota.github.io/Jane_Street_Programmable_Protocol_Emulator/)

**[Explore the chip in 3D](https://sankalpa-hota.github.io/Jane_Street_Programmable_Protocol_Emulator/)** in the Tiny Tapeout GDS viewer: rotate, zoom and toggle metal layers in the browser.

## What we built

PEMU has no protocol built into the hardware. Four programmable engines run small programs, loaded over SPI, that drive the pins. With these programs the chip speaks UART, SPI as controller and target, I2C, JTAG, PS/2, WS2812, low-speed USB and 10 Mbit Ethernet, in both directions. The same silicon also runs an 8-bit parallel bus, CAN-style frames with arbitration, plain NRZ, SWD and 1-Wire, none of which it was designed for. Line coding, bit stuffing, CRC and clock recovery are done in hardware inside each engine.

## Architecture

Four independent engines share 16 pins. Each engine runs up to 64 instructions of 16 bits from its own SRAM, one instruction per tick, with cycle-exact timing. A host loads programs and data through an SPI target port, and each engine has a 4-word FIFO in each direction.

### Build parameters

The RTL is parameterised on the top module (`src/project.v`). The defaults are the taped-out chip, and the UVM benches take the same set through `make PARAMS="..."`.

| Parameter | Default | Range | Meaning |
|---|---|---|---|
| NUM_ENGINES | 4 | 1 to 4 | Engines built. A missing engine reads as stopped, with no pins and empty FIFOs. |
| FIFO_DEPTH | 4 | 2 to 16, power of two | Words in each TX and RX FIFO |
| HAS_PBUF | 1 | 0 or 1 | Packet buffer. With 0, MEM instructions are NOPs. |
| HAS_LINE_CODER | 1 | 0 or 1 | NRZI, Manchester, bit stuffing and the differential pair |
| HAS_CRC | 1 | 0 or 1 | CRC unit |
| CLKDIV_WIDTH | 16 | 1 to 16 | Bits of the clock divider register |

Local synthesis (typical corner, standard cells only): default 334,216 um^2; two engines with 8-word FIFOs 188,833 um^2 (-43%); no packet buffer, line coder or CRC and an 8-bit divider 286,947 um^2 (-14%).

## Programming PEMU

A protocol is a short program in PEMU assembly. The tools are plain Python with no dependencies.

```
cd sw
python -m pemu asm examples/uart_tx.pasm                        # assemble and list
python -m pemu sim examples/tutorial_pulse_tx.pasm --cfg set_base=0,set_count=1,own=1,out_right=1 \
       --push 0xA5 --cycles 120 --vcd pulse.vcd                 # simulate one engine, open in GTKWave
```

| Start here | What it is |
|---|---|
| [Write a protocol in 10 minutes](docs/QUICKSTART.md) | A new protocol from an empty file to a checked waveform |
| [Instruction set quick reference](docs/ISA_QUICKREF.md) | Every instruction, its encoding and an example |
| [Example programs](sw/examples) | 33 tested programs: UART, SPI, I2C, JTAG, PS/2 (both directions), WS2812, USB, Ethernet, 8-bit parallel bus, CAN, NRZ, SWD, 1-Wire |
| [Protocol cookbook](docs/src/10_protocol_cookbook.md) | How each example works, line by line |
| [Waveforms](docs/img/waves) | From Verilator simulation of the whole chip, regenerated with `make` in `docs/waves` |

![UART TX on the RTL](docs/img/waves/uart_tx.svg)

## What is new in the design

| Feature | What it does |
|---|---|
| Line coder | NRZI and Manchester encoding, bit stuffing with the USB or CAN rule, and a differential pin pair, all in hardware |
| Clock recovery | Receive timing locks to the incoming edges. For Manchester, every mid-bit edge delivers its bit and a 3/4-bit window rejects the boundary edges. It reuses existing counters and adds no flip-flops. |
| CRC unit | Any CRC from 5 to 32 bits. The width comes from the polynomial and the unit is fed by the bits sent or received. |
| Packet buffer | An engine borrows the 64 x 16 program SRAM of a stopped engine as a 128-byte buffer. This carries full Ethernet frames without adding storage. |
| Pin-event vector | A pin edge makes the engine jump from any state, including waits, stalls and delays, so the start of a packet is never missed. |
| Cycle timer | Measures pulse widths in a few instructions, used for auto-baud and PS/2 |

## Design decisions

| Decision | Reason |
|---|---|
| Programmable engines instead of fixed protocol blocks | New protocols can be added after fabrication |
| Program memory in IHP SRAM macros instead of flip-flops | Measured 27% smaller while holding 4 times the program |
| One private SRAM per engine instead of one shared memory | A single port cannot feed four engines that fetch every clock |
| One CRC unit per engine instead of one shared | USB and Ethernet running together would collide on a shared unit |
| 16-bit instructions with a shared side-set and delay field | Every pin change lands on an exact cycle without extra instructions |
| Pin ownership masks, with directions set from ownership on restart | Engines cannot fight over a pin and push-pull protocols need no setup code |
| Side-set can drive pin directions | Open-drain buses such as I2C work without extra logic |
| Packet buffer by lending SRAM, chosen over FIFO chaining or a faster host link | It is the only option that holds a full Ethernet frame, 128 bytes against the 72 needed, and it adds no storage |
| Ethernet receive at 5 clocks per bit (50 MHz) | At 4 clocks a late boundary edge and an early mid-bit edge can fall on the same clock. At 5 there is a one-clock guard band and reception works up to 1% off rate. |

## Timing, power and area work

| Technique | What we did | Result |
|---|---|---|
| Hiding SRAM latency | The SRAM is addressed with the next PC, so its output already holds the current instruction | No cycle is lost per instruction, and jumps and events stay single cycle |
| Logic depth reduction | Shift amounts come straight from the instruction field, masks are thermometer codes and rotation uses a doubled vector. Each change was proven equivalent with Yosys. | Deepest path from 48 to 44 cells, receive FIFO path from 45 to 37, for 0.08% area |
| Fan-in | Removed the adders and subtractors that sat in front of shifter and mask select lines. Wide functions such as the 8-way source mux and the 16-bit compares synthesise to balanced trees. | Shallower select paths into the shifters |
| Fan-out and buffering | Fan-out limited to 10 and transition time to 1.0 ns, with slew and capacitance repair after global routing. The buffer data for a second engine goes through a capture register so it does not load the critical instruction net. | The capture register removed 0.55 ns of repair buffering from the most critical SRAM output net |
| Resource sharing and merging | One shift datapath serves both IN and OUT, one rotate-and-mask unit does every pin write (seven 16-bit crossbars became two), one right-justification shifter serves push. The 12 configuration clock gates of each engine were merged into one. | Fewer cells on the critical paths, and 44 fewer clock gates |
| Clock gating | 64 latch-based clock gates cover 2,344 of the 2,541 flip-flops, grouped by function (instruction registers, timer, CRC, transmit coder, receive coder, configuration, FIFO words, buffer). The clock tree is level balanced through the gates. | 3.4 to 6 times lower power on every protocol |
| SRAM read gating | A memory reads only when the PC or the buffer pointer can change | No read energy while an engine waits |
| Reset only where needed | FIFO data words carry no reset because a word is always written before it is read | Their clock gates open only on writes |
| Shift-only arithmetic | The receive window is CLKDIV minus CLKDIV/4, a shift and one subtractor, instead of the exact form that also needs an incrementer | Same results from 5 to 10 clocks per bit with one adder less |
| Stall checks on registers | The IN and OUT stall checks used to add the instruction's bit count to a counter and then compare. Each threshold is now worked out from registers ahead of time, so after the SRAM only one small compare is left. Pin writes are decoded beside the stall logic instead of after it. Proven equivalent with Yosys. | 10 fewer logic levels from the SRAM output to the pin registers, slow-corner setup slack from +0.33 to +1.15 ns, 1% less engine area |
| Pipelining (evaluated) | A fetch register between SRAM and decode would remove the 5.4 ns SRAM delay from every path | Not used. It delays every jump, wait and pin event by one clock and adds about 64 flip-flops, and timing closed without it. |
| One-hot encoding (evaluated) | Measured on the pin crossbar: a one-hot AND-OR form against the priority form, both synthesised and proven equal | Not used. The one-hot form came out 8% larger, and the only state machine has three shallow states. |
| Timing-driven placement | Placement weighted by timing at a 20 ns clock, with a 0.5 ns setup margin for routing | 50 MHz met in every corner |
| Routing congestion | Routing-demand analysis showed Metal3, the only horizontal layer, over capacity in hot spots. Placement density went to 40% and the global router derate to 0.2. | Overflow from 119 to 0, routing DRC 0 |
| Floorplan by measurement | Engine placement fences were tried and then removed after analysis showed they cost more Metal3 than they saved | The placer stays free |

## Verification

| Method | What we did |
|---|---|
| Simulation, UVM-style (cocotb) | A separate Python reference model runs beside the RTL and is compared every clock. Stimulus is constrained random: programs, configurations and pin traffic. Functional coverage is 100%. Six benches cover the FIFO up to the whole chip and run on GitHub on every push. |
| Independent checks | Protocol devices are modelled from their standards: UART, SPI, I2C EEPROM, JTAG TAP, PS/2, WS2812, USB, 10BASE-T, a parallel bus device, a CAN node, an SW-DP and a 1-Wire device. CRCs are checked against published values. |
| Beyond the core set | The system bench has 28 protocol tests. Eleven of them show protocols the chip has no special support for: an 8-bit parallel bus (write with WR strobe, read with RD strobe, write then read back on one bidirectional bus, capture with a pixel clock and line sync, and a writer that waits for READY), CAN-style frames in both directions (stuffing after five equal bits, CRC-15, ACK in the ACK slot) with arbitration loss and win, plain NRZ between two engines, SWD register write and read, and 1-Wire reset, presence, write and read. All pass on the same RTL. |
| Error cases | UART framing errors, USB packets with a bad CRC, Ethernet frames with a bad frame check, I2C NACK, aborted SPI frames, FIFO overflow and underflow |
| Planted bugs | 25 deliberate bugs. Each one must make a test fail, and all are caught. |
| UVM (SystemVerilog, Verilator) | Seven benches from FIFO to the whole chip, a superset of the cocotb flow. The reference model runs inside UVM through a DPI-C bridge. Functional and code coverage per bench. Logs in `uvm/*/logs`. |
| Formal (Yosys, SMT) | FIFO, host SPI, clock gate, packet buffer and engine properties proven by induction; clock gating and known state after reset checked with bounded miters; 39 reachability covers |
| Gate level | The template test runs on the routed netlist on every build, and all seven UVM benches run on gates (147 of 147 pass, [results/gls](results/gls/README.md)) |

Known limitations and open items are listed in [results/report/EVALUATION.md](results/report/EVALUATION.md#known-limitations-and-open-items).

## Serial and parallel

The engines move 1 to 16 pins per instruction, so a parallel bus is the same program as a serial one with a wider `OUT pins` or `IN pins`. The pin budget after the host SPI port:

| Pins | Count | Typical use on a parallel bus |
|---|---|---|
| `uio[7:0]` | 8 bidirectional | data D0 to D7 |
| `uo_out[7:1]` | 7 outputs | strobes such as WR, RD, CS |
| `ui_in[7:3]` | 5 inputs | handshake inputs such as READY |

An 8-bit bus with its strobes fits. A 16-bit bus does not, while the host port uses 4 pins.

## Verification results

| Bench | Tests x seeds | Pass | Functional coverage | Code coverage (line / branch / toggle) | Planted bugs |
|---|---|---|---|---|---|
| 01 FIFO | 2 x 3 | 6/6 | 100% (17 bins) | 100% / 90.0% / 99.7% | 2/2 |
| 02 Synchronizer | 1 x 3 | 3/3 | 100% (8 bins) | 100% / 100% / 99.0% | 1/1 |
| 03 Host SPI | 2 x 3 | 6/6 | 100% (23 bins) | 96.2% / 98.1% / 99.0% | 4/4 |
| 04 Memory + clock gate | 1 x 3 | 3/3 | 100% (9 bins) | 100% / 100% / 100% | none planted |
| 05 Engine | 24 tests, up to 8 seeds | 82/82 | 100% (128 bins) | 99.2% / 93.0% / 91.3% | 18/18 |
| 06 Chip | 9 x 3 | 27/27 | 100% (32 bins) | 96.2% / 78.8% / 85.4% | none planted |
| 07 System | 20 x 1 | 20/20 | 100% (51 bins) | 89.6% / 90.2% / 66.7% | none planted |

Every cocotb test, coverage bin and planted bug up to the protocol tests above has a UVM counterpart of the same name; the UVM benches add error cases (UART break, Ethernet bad frame check and runt frame, USB bad PID, FIFO overflow and underflow through the pins, restart during a byte, packet-buffer lending with host access). Engine and chip checks run the Python reference model every clock through a DPI-C bridge: 7.1 million checks in the engine bench and 6.0 million in the chip bench, with no mismatch.

| Formal check | Method | Result |
|---|---|---|
| Clock gating equals the ungated RTL (slice) | two-copy miter | pass, bounded (8 steps) |
| Outputs known after reset, FIFO words unreset | two-copy miter | pass, bounded (11 clocks after reset) |
| Packet buffer and pins at the top (28 properties) | BMC and k-induction | proven |
| FIFO: count, overflow, order | BMC and k-induction | proven |
| Host SPI: writes only on complete words, error pulses, abort | BMC and k-induction | proven |
| Clock gate glitch-free | BMC and k-induction | proven |
| Engine for any program: event, restart, buffer rules | BMC and k-induction | proven |
| Reachability | 39 covers including every opcode | all reached |

## Physical design

| Tool | Used for |
|---|---|
| Yosys | Synthesis to the IHP standard cells, area studies, equivalence proofs |
| OpenROAD (LibreLane flow) | Floorplan, placement, clock-tree synthesis, routing |
| OpenSTA | Static timing in three corners |
| Magic and KLayout (Tiny Tapeout precheck) | DRC, LVS and final checks |
| Verilator | Lint |
| Our scripts | Placement and routing-demand analysis, clock-tree analysis, activity-based power model, 3D view |

| Number | Value |
|---|---|
| Die | 1,724 x 711 um (8x4 tiles) |
| Standard cells | 32,355 cells, 441,445 um^2 |
| Flip-flops | 2,541, of which 2,344 sit behind 64 clock gates |
| Program memory | 4 SRAM macros of 64 x 16 |
| Utilisation | 41.6% |
| Wire length | 2,193 mm |
| Routing DRC errors | 0 |
| Power on protocol traffic | 1.9 to 3.4 mW from the activity model (11.6 mW without gating) |

## Timing results (50 MHz, after routing)

| Corner | Setup slack | Hold slack |
|---|---|---|
| Slow (1.08 V, 125 C) | +1.15 ns | +0.62 ns |
| Typical (1.20 V, 25 C) | +8.28 ns | +0.27 ns |
| Fast (1.32 V, -40 C) | +12.44 ns | +0.08 ns |

All corners meet timing.
