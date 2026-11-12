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

All results are on branch `demo-usb`. The chip's hardware is unchanged; the branch adds programs and test models, and fixes the host driver (`tb/common/chip.py`). That driver never wrote the line coder fields of SETCFG, so earlier chip-level tests always ran with the coder off. With the fix the full regression still passes (112 of 112 runs, 23 of 23 planted bugs found).

| Step | Program | Test | Independent model checks | Result |
|---|---|---|---|---|
| 1 USB send | `usb_ls_tx.pasm` | `test_usb_ls_tx`: DATA0 with 8 bytes, DATA1 with bytes that force bit stuffing | NRZI, de-stuffing, SYNC, PID check nibble, CRC16, end of packet (SE0 for 1.5 to 2.5 bit times, then J) | pass |
| 2 USB receive | `usb_ls_rx.pasm` | `test_usb_ls_rx`: even and odd lengths with stuffing, a handshake (PID only), a bad CRC16, the bit rate 1.5% fast and 1.5% slow (the USB limit) | the sender model drives SYNC, NRZI, stuffing, CRC16, SE0 and J; the host checks the PID, the bytes and the CRC16 residue reported by the chip (0xB001 for a good packet) | pass, 13 checks; the bad CRC16 is reported |
| 3 10BASE-T frame burst | `eth10_tx.pasm` | `test_eth10_tx` at 40 MHz: preamble, start frame delimiter and 6 data bytes | Manchester decode by following mid-bit transitions, preamble and delimiter, whole bytes, start of idle (TP_IDL) 2.5 to 4.5 bit times | pass; TP_IDL measured 300 ns |
| 3 10BASE-T link pulses | `eth10_nlp.pasm` | `test_eth10_link_pulses` | pulse width, period | pass: width 100 ns, period exactly 3 + 8 x (G + 1) ticks |

How the receive program finds the end of a USB packet: `IN PINS` reads decoded bits, but `MOV` reads the raw pins. After every byte the program copies D+ and D- into the OSR, shifts the 2 bits into X, and `JMP !X` jumps when both lines are low (SE0). This happens in the bit time after the byte, while SE0 lasts two bit times. Two bytes go into each FIFO word, so the host needs one word every 10.7 us. One status read plus one pop takes about 9 us at the fastest host link.

Link pulse timing: the UNH-IOL 10BASE-T MAU test suite (test 14.1.1, from IEEE 802.3 clause 14) requires a link pulse every 16 ms +- 8 ms. With G = 19999 the program gives 160,003 ticks = 16.0003 ms at 40 MHz. The test runs G = 99 (80.3 us) to stay short. The timing is cycle exact, so the formula holds for every G.

**Measured host-link limit for Ethernet** (section 2 predicted it):

- **Before the start:** the program takes the word count and the first word, so 5 words wait (OSR and FIFO). The host then sets IRQ flag 1 and streams the rest.
- **Sweep:**
  - 7 words (preamble, delimiter and 6 data bytes, 14 bytes on the wire) stream without a gap;
  - with 8 or more words the line stops in the same place, and the model reports it.
- **Conclusion:** the minimum frame of 72 bytes on the wire (preamble, delimiter, 64 bytes) needs one of the section 3 options. This is step 4.
