# 19 Stretch goals: low-speed USB and 10 Mbit Ethernet

The competition lists low-speed USB and 10 Mbit Ethernet as stretch goals: protocols that need line coding, checksums and clock recovery on the chip. PEMU has the hardware for all three (06 Line coder, 05 CRC unit), tested inside one engine. This document plans the full demonstrations: the whole chip, driven only through its pins, talking to an independent model of the other device written from the standard. It is a plan first; results are added as each part is done.

## 1. What each protocol needs, and what PEMU has

| Need | Low-speed USB (1.5 Mbit/s) | 10BASE-T Ethernet (10 Mbit/s) | PEMU feature |
|---|---|---|---|
| Line code | NRZI: a 0 bit toggles the line, a 1 bit keeps it | Manchester: every bit has a transition in its middle | line coder modes NRZI and Manchester |
| Bit stuffing | a 0 is inserted after six 1s, removed on receive | none | coder stuffing (USB rule) and de-stuffing |
| Two-wire output | D+ and D- driven as a differential pair | TD+ and TD- as a differential pair | coder differential pair (`OUT_BASE` and `OUT_BASE + 1`) |
| Special line states | end of packet: both wires low (SE0) for two bit times, then idle (J) | link pulses about every 16 ms when idle | raw pin write takes the pins from the coder (SE0); link pulses are a program |
| Start of a packet or frame | SYNC field (KJKJKJKK) | preamble 7 x 0x55 and start delimiter 0xD5 | ordinary OUT bits |
| Checksum | CRC5 on tokens, CRC16 on data | CRC32 (frame check sequence) | CRC unit, width taken from the polynomial |
| Receive clock | recovered from the transitions | recovered from the mid-bit transitions | clock recovery re-aligns the divider on input edges |
| Bit time at 50 MHz | 33.33 clocks; the fractional divider gives 33.31 (0.06% fast; USB allows 1.5%) | 5 clocks, so the two Manchester halves are 2 and 3 clocks long | fractional divider |
| Bit time at 40 MHz | 26.67 clocks (fractional divider) | exactly 4 clocks, halves of 2 | timing closes at 50 MHz, so 40 MHz is safe |

## 2. The data-rate check

The host feeds and drains the engines through the SPI link, at most clk / 8 (07 Host interface): about 5 Mbit/s of data at 40 MHz and 6 Mbit/s at 50 MHz.

| | Line rate | Host link | Result |
|---|---|---|---|
| Low-speed USB | 1.5 Mbit/s | 5 to 6 Mbit/s | fits: the host keeps the 4-word FIFO full with time to spare |
| 10BASE-T | 10 Mbit/s, a whole frame without a pause | 5 to 6 Mbit/s | **does not fit**: a frame leaves at twice the speed the host can deliver it |

A minimum Ethernet frame is 64 bytes after the preamble (destination, source, type, 46 bytes of data, checksum). If data arrives at half the speed it leaves, half of it must already be on the chip when the frame starts: at least 32 bytes. Each FIFO holds 8 bytes. Receiving has the same problem the other way. **A full Ethernet frame therefore cannot be streamed through today's chip**; a demonstration needs a hardware addition.

## 3. Options for Ethernet (a decision for the team)

| Option | What it adds | Buffer for one engine | Cost and risk |
|---|---|---|---|
| A. FIFO join | one-direction programs use both FIFOs of their engine as one | 16 bytes | a few multiplexers; not enough on its own |
| B. FIFO chaining | an engine can borrow the FIFOs of stopped engines | up to 64 bytes (all eight FIFOs) | more multiplexing between engines; enough for a minimum frame |
| C. Packet buffer in a stopped engine's program memory | an engine reads and writes data words in another engine's 64 x 16 SRAM | 128 bytes | new instructions and a memory port path; enough for a full minimum frame each way |
| D. Faster host link (clk / 4 for writes) | twice the host bandwidth | unchanged | the host must sample faster; with A, close to 10 Mbit/s but with no margin |

The recommendation is made after the USB work, with area and timing measured for the chosen option on a branch, like every other change.

## 4. Plan

| Step | What | Hardware change |
|---|---|---|
| 1 | USB low-speed **send**: a program that sends SYNC, a token packet with CRC5 and a data packet with CRC16, then end of packet; an independent USB receiver model (NRZI decode, de-stuffing, SYNC, PID check, CRC5 and CRC16 check, end of packet) | none |
| 2 | USB low-speed **receive**: the model sends data packets, including bytes that force bit stuffing; the chip decodes them with clock recovery and checks the CRC16 residue | none |
| 3 | 10BASE-T **link pulses and a short burst**: Manchester at 40 MHz, preamble and start delimiter, checked by an independent Manchester decoder | none |
| 4 | 10BASE-T **full frames** both ways, with the CRC32 checked by the model | the option chosen in section 3 |

## 5. Results

To be filled in as each step is completed.
