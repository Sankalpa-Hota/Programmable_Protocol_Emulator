![](../../workflows/gds/badge.svg) ![](../../workflows/test/badge.svg) ![](../../workflows/regress/badge.svg) ![](../../workflows/docs/badge.svg)

# PEMU: a programmable protocol-emulator chip

Our entry for the [Jane Street protocol emulator ASIC competition](https://blog.janestreet.com/protocol-emulator-asic-competition/), built for IHP 130 nm through Tiny Tapeout (8x4 tiles).

**Team:** Jeevan, Priyansh, Narain and Sankalpa, UC San Diego.

**[Open the interactive 3D view of the chip](https://sankalpa-hota.github.io/Jane_Street_Protocol_Emulator_ASIC/)**

![Top view of the PEMU layout](docs/img/gds_top.png)

![3D close-up of the layout](docs/img/gds_3d_detail.png)

## What the judges look for, and our answer

| They look for | Our answer |
|---|---|
| Flexibility: new protocols after the chip is made | No protocol is built in. Every protocol is a small program loaded over SPI. |
| Protocols shown, and what the architecture makes possible | UART (115200, 1 Mbaud, auto-baud), SPI modes 0 to 3 as controller and target, I2C 100 and 400 kHz, JTAG, PS/2, WS2812 LEDs, low-speed USB and 10 Mbit Ethernet, both ways. All are tested against independent models. |
| Stretch goals: low-speed USB, 10 Mbit Ethernet | Both done on chip: line coding, CRC and clock recovery in hardware, full Ethernet frames |
| Running protocols at the same time | Four engines run at once. Two engines exchange Ethernet frames through a loopback test. |
| How it was designed and verified | A reference model checked every clock, random tests, coverage, planted bugs and formal equivalence (below) |
| Gate-level simulation | Runs on the final netlist on every build |
| A clear write-up | This page, plus one PDF per block in `docs/` |

## Architecture

Four independent engines share 16 pins. Each runs its own program of up to 64 instructions from its own SRAM, one instruction per tick, with exact timing. A host loads programs and data over SPI; each engine has a 4-word FIFO each way.

## Design: what it covers, and what is new

Each engine has shift registers with automatic push and pull, side-set pins, delays, a fractional clock divider, a cycle timer and an IRQ link to the other engines. That base follows the RP2040 PIO idea. What is new is that one engine also handles the physical layer of a protocol:

| New | What it does |
|---|---|
| Line coder | NRZI and Manchester encoding, bit stuffing (USB or CAN rule) and a differential pin pair, in hardware |
| Clock recovery | Receive timing re-locks to the incoming edges. Manchester bits are taken at each mid-bit edge, with a 3/4-bit window that ignores the other edges. Built from existing counters, with no new flip-flops. |
| CRC unit | Any CRC from 5 to 32 bits, width taken from the polynomial, fed by the bits sent or received |
| Packet buffer | An engine can borrow a stopped engine's program SRAM as a 128-byte buffer: full Ethernet frames, no new storage |
| Pin-event vector | A pin edge makes the engine jump from any state, so the start of a packet is never missed |
| Low power | 64 clock gates, memory reads only when needed, unreset data registers: 3.4x to 6x lower power on every protocol |

## Verification

| | What we did |
|---|---|
| Simulation, UVM-style (cocotb) | A separate Python reference model runs beside the RTL and is compared every clock. Constrained-random programs, configurations and pin traffic. 100% functional coverage. Six benches, from FIFO to whole chip: 125 runs, all passing, on GitHub on every push. |
| Independent checks | Protocol devices modelled from their standards (UART, SPI, I2C EEPROM, JTAG TAP, PS/2, WS2812, USB, 10BASE-T); published CRC check values |
| Planted bugs | 25 deliberate bugs, each of which must make a test fail; all are caught |
| Formal | Equivalence proofs with Yosys: the engine's timing and area optimisations, and the clock gating as first added (1,955 of 1,955 points), behave exactly like the design before them |
| Gate level | The routed netlist is simulated on every build |

## Physical design

| Tool | Used for |
|---|---|
| Yosys | synthesis to the IHP standard cells; area studies |
| OpenROAD (LibreLane flow) | floorplan, placement, clock tree, routing |
| OpenSTA | timing in three corners |
| Magic and KLayout (Tiny Tapeout precheck) | DRC, LVS and the final checks |
| Verilator | lint |
| Our scripts | placement and routing-demand analysis, clock-tree analysis, power model, 3D picture |

| Number | Value |
|---|---|
| Die | 1,724 x 711 um (8x4 tiles) |
| Standard cells | 32,390 cells, 441,900 um^2 |
| Flip-flops | 2,525, of which 2,344 sit behind 64 clock gates |
| Program memory | 4 SRAM macros, 64 x 16 each |
| Utilisation | 41.6% |
| Wire length | 2,206 mm |
| Route DRC errors | 0 |
| Clock | 50 MHz |
| Power on real protocol traffic | 1.9 to 3.4 mW (activity model; 11.6 mW without gating) |

## Timing results (50 MHz, after routing)

| Corner | Setup slack | Hold slack |
|---|---|---|
| slow (1.08 V, 125 C) | +0.33 ns | +0.64 ns |
| typical (1.20 V, 25 C) | +7.83 ns | +0.31 ns |
| fast (1.32 V, -40 C) | +12.04 ns | +0.12 ns |

All corners met.
