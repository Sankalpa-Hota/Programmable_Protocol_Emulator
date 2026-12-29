# 00 PEMU at a glance

This document is the front door to the PEMU document set. It explains what a protocol emulator is and why one is useful, shows the whole chip in one picture, lists what the chip can do today, follows one UART byte from the host to the pin, and tells you which document to read next.

## What a protocol emulator is

### Protocols are just pins changing at the right times

Two chips talk to each other through a **protocol**: a set of rules saying which wire changes, to which level, and when. A few examples:

- **UART** (the serial port) uses one wire per direction. The line rests high. To send a byte, the sender pulls the line low for one bit time (the **start bit**), then puts the 8 data bits on the line one after the other, least significant bit first, then drives the line high for one bit time (the **stop bit**). At 115200 baud one bit lasts 8.68 microseconds.
- **SPI** uses a clock wire (SCK), a data wire in each direction (MOSI, MISO) and a chip-select wire (CS). The controller pulls CS low, then toggles SCK; data changes on one clock edge and is read on the other.
- **I2C** uses two shared wires (SDA, SCL) that are only ever pulled low or let go. A pull-up resistor raises a released wire. Many devices share the same two wires.

Every one of these is, at the bottom, a list of "set this pin to this level at this clock cycle" and "read that pin at that clock cycle". A chip that can do exactly that, with exact timing, can speak any of them.

### Bit-banging, and why it is hard

**Bit-banging** means producing a protocol in software by writing and reading pins directly, instead of using a dedicated hardware block. A microcontroller can bit-bang a UART with a loop such as "set pin, wait 8.68 us, set pin, wait ...". The trouble is timing. A normal CPU needs several instructions per pin change (load the data, mask a bit, write the port, count the loop), and the time each takes depends on the pipeline, branches, caches and interrupts. At a few kHz that does not matter. At MHz rates the edges land at the wrong times and the protocol breaks.

### Why programmable, and what the competition asks

The usual answer is a **fixed block**: one UART circuit, one SPI circuit, one I2C circuit. Each is fast and exact, but it can only ever speak the protocol it was built for. A chip with fixed blocks cannot learn a protocol nobody planned for.

The Jane Street protocol emulator ASIC competition asks for the opposite: a small chip, made on Tiny Tapeout in IHP 130 nm CMOS5L within 8x4 tiles, that can be **reprogrammed after fabrication** to speak many protocols. The judging puts flexibility first (protocols the chip was not designed for), then protocol coverage, unique capabilities, design and verification quality, and a clear write-up.

PEMU answers with small **protocol engines**: tiny processors whose instructions are made for pins. Every instruction takes exactly one **tick** (a step of the engine's own clock), so the program decides exactly on which clock every pin changes. One instruction can shift a data bit onto a pin and move a clock pin at the same moment. A protocol is a short program, loaded by a host after the chip is made.

## The chip in one picture

PEMU has one host port and four engines. The host is any microcontroller or PC with an SPI port (for example the RP2350 on the Tiny Tapeout demo board). The host loads programs, writes configuration registers, and moves data in and out of the engines. The engines drive and read 16 **engine pins**.

```hflow
Host MCU | RP2350 or any SPI controller | you -SPI: SCK, CS_N, MOSI-> Synchronizer | 2 flops on every input pin -bits-> Host SPI target | commands: registers, program, FIFOs -register bus, FIFO data-> 4 engine slices | engine + its config registers -pin values, directions-> Pin crossbar | ownership: who drives each pin
Program memories | 4 x 256 words of 16 bits, one SRAM per engine | hw -instruction each clock-> 4 engine slices | run one instruction per tick -pins out-> uio[7:0], uo[7:1] | to the outside world -pins in-> Synchronizer | 2 flops, then to every engine
```

The second row shows the paths the first row hides: each engine fetches its instruction every clock from its own program memory, and every engine reads every input pin through the same two-flop synchronizer.

The top module seen from outside, with the real port names:

```pins
block: tt_um_pemu_protocol_emulator | src/project.v · 50 MHz target · 8x4 tiles IHP CMOS5L
in: clk, rst_n | demo board | clock and active-low reset
in: ui_in[0], ui_in[1], ui_in[2] | host SPI | SCK, CS_N, MOSI (engines can read them too)
in: ui_in[7:3] | outside devices | engine input pins 11-15
in: uio_in[7:0] | outside devices | engine pins 0-7 read back
out: uo_out[0] | host SPI | MISO
out: uo_out[7:1] | outside devices | engine output pins 9-15
out: uio_out[7:0], uio_oe[7:0] | outside devices | engine pins 0-7 value and output enable
```

Inside each engine (details in 01 Chip architecture and 03 Engine microarchitecture):

| Part | Size | What it is for |
|---|---|---|
| Program memory | 256 x 16 bits | the protocol program and its data, private to this engine |
| X, Y | 16 bits each | loop counters, constants, scratch data |
| OSR, ISR | 16 bits each | output and input **shift registers**: bits move between them and the pins |
| TX FIFO, RX FIFO | 4 words of 16 bits each | queues to and from the host (a **FIFO** is a first-in, first-out queue) |
| Clock divider | 16 bits | makes a tick every `CLKDIV + 1` clocks |
| Cycle timer | 16 bits | counts clocks since `MARK`, for pulse and baud-rate measurement |
| CRC unit | up to 32 bits | checks or generates CRCs bit by bit as data moves |
| Line coder | | NRZI, Manchester, bit stuffing, differential output, clock recovery |
| Pin-event vector | | jumps to a handler when a chosen pin changes, from any state |

## What PEMU can do

Every protocol below is a program in `sw/examples/`. Each passes in the system bench `tb/06_system`, where the whole chip, driven only through its pins at 50 MHz, talks to an independent model of the device written from the protocol standard (results in `results/sim/06_system_regress.txt`).

| Protocol | Role | Settings checked | Program |
|---|---|---|---|
| UART 8N1 | transmitter | 115200 baud, 1 Mbaud | `uart_tx.pasm` (7 words) |
| UART 8N1 | receiver, with framing-error flag | 115200 baud, 1 Mbaud | `uart_rx.pasm` (12 words) |
| UART | TX and RX on two engines at once, looped back | 1 Mbaud | both of the above |
| UART auto-baud | measures an unknown baud rate with the cycle timer | 76800 baud measured as 651 clocks per bit (true 651.04) | `uart_autobaud.pasm` |
| SPI | controller | modes 0, 1, 2, 3 at 2.5 MHz SCK | `spi_controller_mode0.pasm` to `mode3` (13 words each) |
| SPI | target (the chip is the device) | mode 0, 1 MHz SCK, frame abort by CS | `spi_target_mode0.pasm` |
| I2C | controller, open drain | 100 kHz and 400 kHz, clock stretching, repeated START, NACK | `i2c_controller.pasm` (44 words) |
| PS/2 | receiver, and host with commands to the device | | `ps2_rx.pasm`, `ps2_host.pasm` |
| WS2812 LEDs | pulse-width coded output | 800 kbit/s | `ws2812.pasm` |
| JTAG | TAP driver | reads the IDCODE, writes and reads a data register | `jtag.pasm` |
| Low-speed USB | packets out and in: NRZI, bit stuffing, CRC16, EOP | 1.5 Mbit/s, bad CRC detected | `usb_ls_tx.pasm`, `usb_ls_rx.pasm` |
| 10BASE-T Ethernet | full frames out and in, link pulses, packet buffer | 10 Mbit/s Manchester, bad frame check detected | `eth10_*.pasm` |
| 8-bit parallel bus | controller: write, read, write then read back, READY handshake | WR and RD strobes, bus turnaround | `par8_write`, `par8_read`, `par8_bus`, `par8_ready` |
| 8-bit parallel capture | receiver with pixel clock and line sync | 40 and 10 clocks per pixel | `par8_capture.pasm` |
| CAN-style frames | send, receive, arbitration | 1 Mbit/s, stuffing after 5 equal bits, CRC-15, ACK, loss and win | `can_tx`, `can_rx`, `can_arb` |
| Plain NRZ | engine to engine | 5 and 10 clocks per bit | `nrz_tx.pasm`, `nrz_rx.pasm` |
| SWD | debug host | DPIDR read, register write and read back, ACK and turnaround | `swd.pasm` |
| 1-Wire | controller, open drain | reset and presence, byte write and read, CRC-8 | `onewire.pasm` |

Because the hardware knows nothing about any of these protocols, the list can grow after the chip is made. 10 Protocol cookbook shows how each program works and how to write new ones.

## How to read the document set

Each document teaches one part of the chip in the same order: what it is, where it sits, how it works inside, why it is built this way, and how it was verified.

| No. | Title | Read it for |
|---|---|---|
| 00 | PEMU at a glance | this overview |
| 01 | Architecture | how one architecture covers many protocols, prior work and what is new, every block and wire, pin map, register map, reset, clocking |
| 02 | Instruction set and programming | every instruction including the MEM packet-buffer instructions, the timing model, the assembler, two programs worked tick by tick |
| 03 | Engine microarchitecture | how one engine executes: tick generation, execute logic, stalls, side-set, event vector, clock-gate groups, buffer pointer |
| 04 | Shift registers and FIFOs | OSR, ISR, auto pull and push, data justification, the 4-word FIFOs |
| 05 | CRC unit | the bit-serial CRC, width taken from the polynomial, feeding from OUT and IN |
| 06 | Line coder | serializer and deserializer, NRZI, Manchester, bit stuffing, clock recovery, edge-timed Manchester receive |
| 07 | Host interface | the SPI target, its commands, byte timing, error handling |
| 08 | Program memory and SRAM | the IHP SRAM macros, one instruction per clock from a synchronous memory, read enable, lending as packet buffer |
| 09 | Pins, registers and IRQ | synchronizer, pin crossbar and ownership, open drain, IRQ flags |
| 10 | Protocol cookbook | every example program explained, and how to write a new protocol |
| 11 | Verification | benches by level, the reference model, coverage, planted bugs, UVM and formal results |
| 12 | Design decisions | every major choice with alternatives and evidence |
| 13 | Issue log | every problem found, its cause, its fix, how it was caught |
| 14 | PPA and physical design | power, performance, area, floorplan, timing, the final design's routing fix and results |
| 15 | Competition checklist | each competition rule and where PEMU meets it |
| 16 | Tools, commands and reports | every tool, version, command and report |
| 17 | Place and route journey | every floorplan and flow setting we tried, with drawings: what we expected, what we measured, what we kept |
| 18 | PPA improvement program | the plan and results of the power, performance and area work after the first passing build: measurements, experiments, decisions |
| 19 | Stretch goals: low-speed USB and 10 Mbit Ethernet | what each protocol needs, the data-rate check, the options for Ethernet, and the plan and results of the demonstrations |
| 20 | Protocol coverage plan | the parallel bus, CAN, NRZ, SWD and 1-Wire checks and their results |

A reader new to the chip should read 00, 01 and 02 in order, then 10 to see real protocols, then any block document. A judge in a hurry can read 00, 12, 15 and 17.

## The life of one UART byte, from host to pin

This walk-through follows the letter `A` (0x41) from the host's SPI port to engine pin 9 (`uo_out[1]`). It touches every main block once. The setup is the one used by the system bench and by the Tiny Tapeout datasheet (`docs/info.md`): engine 0 runs `sw/examples/uart_tx.pasm` with `OUT_BASE = SET_BASE = 9`, `SET_COUNT = 1`, `OUT_RIGHT = 1`, `OWN = 1 << 9`, and `CLKDIV = 53`, so a tick comes every 54 clocks at 50 MHz and one UART bit (8 ticks) lasts 432 clocks, which is 115741 baud (0.47% above 115200).

```hflow
Host | sends 0x30 0x00 0x41 | you -SPI frame-> Host SPI target | builds word 0x0041 -tx_push-> TX FIFO, engine 0 | 4 words deep -PULL-> OSR | 0x0041 -OUT pins, 1-> uo_out[1] | start, 8 bits, stop
```

**Step 1: the host sends one SPI frame.** It pulls CS_N (`ui_in[1]`) low and sends three bytes, most significant bit first, in SPI mode 0, with SCK at most one eighth of the chip clock: `0x30` (command PUSH, engine 0), `0x00` (data high byte), `0x41` (data low byte). Then it raises CS_N.

**Step 2: the pins are synchronized.** The host's SCK is not related to the chip's clock, so `ui_in` first passes through two flip-flops (`src/pemu_sync.v`). This removes metastability (a flop caught between 0 and 1) and delays every input by 2 to 3 clocks. The host interface does not use SCK as a clock; it samples it like any other signal and looks for a change from 0 to 1. That is why SCK must stay at most clk / 8.

**Step 3: the host interface decodes the frame.** `src/pemu_host_spi.v` shifts in one MOSI bit on each SCK rising edge. After 8 bits it has the command byte `0x30`: the high nibble 3 means PUSH and the low bits say engine 0. The next byte is kept as the high half. On the clock that completes the third byte, it raises `tx_push[0]` with `tx_wdata = 0x0041`. If engine 0's TX FIFO were full, the word would be dropped and the `HOST_ERR` status bit set, so the host can poll the STATUS register (bit 0 is "TX FIFO 0 full") to avoid that.

**Step 4: the word waits in the TX FIFO.** The FIFO keeps up to 4 words. The engine has been sitting at its `pull block` instruction, which cannot finish while the FIFO is empty: it **stalls**, trying again on every tick.

**Step 5: the engine pulls the word.** On the next tick, `pull block` finds data, moves `0x0041` into the OSR and removes it from the FIFO. Because `OUT_RIGHT = 1`, bits will leave from the right end, least significant bit first, as UART needs.

**Step 6: the start bit.** The next tick runs `set pins, 0 [6]`. It writes 0 to engine pin `SET_BASE` = 9, then waits 6 more ticks (the `[6]` is a **delay**). Engine 0 owns pin 9, so the pin crossbar passes its value to `uo_out[1]`, and the line falls at the clock edge that ends this tick. With `ldi x, 7` (1 tick) the start bit lasts exactly 8 ticks.

**Step 7: eight data bits.** `out pins, 1 [6]` moves one bit from the OSR to pin 9 and waits 6 ticks; `jmp x-- bit` (1 tick) loops while X is not zero, counting X down. Each bit lasts exactly 8 ticks. For 0x41 the line carries 1, 0, 0, 0, 0, 0, 1, 0.

**Step 8: the stop bit and the next byte.** `set pins, 1 [6]` drives the line high for 7 ticks, and the program wraps back to `pull block` (1 tick), giving an 8-tick stop bit. If the host has already queued the next byte, its start bit follows immediately; if not, the line stays high (idle) while `pull block` stalls.

The whole byte takes 10 bits x 8 ticks x 54 clocks = 4320 clocks (86.4 us), and every edge falls on an exact, predictable clock. 02 Instruction set and programming works through this program tick by tick, and 07 Host interface explains the SPI frame bit by bit.

## Where the evidence is

| Claim | Evidence |
|---|---|
| Every protocol in the table works | `tb/06_system/logs/*.log`, summaries in `results/sim/06_system_regress.txt` and `results/sim/protocol_gaps.txt` |
| Each engine matches its reference model on every register at every clock | `tb/03_engine`, against `sw/pemu/iss.py` (see 11 Verification) |
| The checks really find bugs | 16 of 16 planted engine bugs caught (`results/sim/03_engine_bugs.txt`) |
| The design fits and meets timing | 14 PPA and physical design |
