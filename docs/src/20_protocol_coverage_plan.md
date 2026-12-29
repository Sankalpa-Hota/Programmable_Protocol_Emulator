# 20. Protocol coverage plan: parallel buses, CAN framing and the untested coder modes

Every protocol demonstrated so far is serial, and the line coder has been exercised only in the USB and Ethernet settings. This document lists what the RTL should be able to do beyond that, how each claim is checked, and the result of each check. The checks are programs and system tests only; the RTL is not changed unless a check fails.

## 1. What is missing today

| Area | What exists | What is not shown |
|---|---|---|
| Parallel data | `OUT pins, n` and `IN pins, n` move up to 16 pins in one clock, side-set toggles a strobe in the same clock | no parallel-bus program, no test with a bus and strobes |
| NRZ (plain) coder, `TX_MODE = 1` | the mode is in the RTL and the engine coder tests touch it | no protocol program uses it; no receive test with `RX_CODE = 1` in mode 1 |
| CAN-style framing | `STUFF_N = 5` with `STUFF_ANY = 1` (stuff after five equal bits), CRC-15 from the polynomial | never configured in a test; no CAN frame sent or received; arbitration (read back while writing, stop on loss) not shown |
| SWD | bidirectional single data pin with turnaround, `pindirs` from the program | no program |
| 1-Wire | open drain, `mark` and `in timer` for slot timing | no program |
| Pin budget | 15 outputs and 13 inputs free after the host port, 8 of them bidirectional | not stated anywhere |

## 2. Pin budget for a parallel bus

| Resource | Pins | Use in the parallel examples |
|---|---|---|
| `uio[7:0]` | 8 bidirectional | data bus D0 to D7 |
| `uo_out[7:1]` | 7 outputs | strobes: WR, RD, CS, ALE or PCLK |
| `ui_in[7:3]` | 5 inputs | handshake inputs: READY, HSYNC, pixel clock |

A 16-bit data bus does not fit while the host port occupies 4 pins. An 8-bit bus with up to 7 control outputs and 5 control inputs does.

## 3. Checks

Each check is a program in `sw/examples/`, a cocotb system test in `tb/06_system/` with an independent model of the peripheral, and a UVM counterpart in `uvm/07_system/`. A check passes when the model and the chip agree on every transfer and the coverage bins for it are hit.

| # | Check | Program | What the model verifies | RTL feature exercised |
|---|---|---|---|---|
| P1 | 8-bit parallel write with WR strobe | `par8_write.pasm` | each byte present on D0 to D7 while WR is low, data stable one clock before and after the strobe edge | `out pins, 8` with side-set strobe |
| P2 | 8-bit parallel read with RD strobe | `par8_read.pasm` | the model drives a byte while RD is low; the chip pushes the same byte | `pindirs` to input, `in pins, 8` in the same clock as the strobe |
| P3 | 8-bit bidirectional bus, write then read back | `par8_bus.pasm` | turnaround: no cycle where both sides drive | direction change through `set pindirs` |
| P4 | Parallel capture with pixel clock and line sync | `par8_capture.pasm` | 8 bits captured on every rising PCLK edge while HSYNC is high; byte count per line matches | `wait 1 edge`, `in pins, 8`, autopush |
| P5 | Handshake bus with READY | `par8_ready.pasm` | the writer holds data until READY, then strobes once | `wait 1 pin`, side-set |
| C1 | CAN-style frame transmit | `can_tx.pasm` | the model destuffs and checks CRC-15 on an 11-bit identifier data frame at 1 Mbit/s (50 clocks per bit) | `TX_MODE = 1`, `STUFF_N = 5`, `STUFF_ANY = 1`, CRC poly 0x4599 |
| C2 | CAN-style frame receive | `can_rx.pasm` | the model sends a stuffed frame; the chip delivers the destuffed fields with a correct CRC | `RX_CODE = 1` in mode 1, destuffing after five equal bits |
| C3 | Arbitration loss | `can_arb.pasm` | the model drives a dominant bit while the chip sends a recessive one; the chip stops sending within one bit | read back of the own pin while transmitting, `jmp pin` |
| N1 | Plain NRZ at a fixed rate, both directions | `nrz_loop.pasm` | engine 0 sends through the coder in mode 1, engine 1 receives with `RX_CODE = 1`, data matches at 5 and 10 clocks per bit | `TX_MODE = 1` without stuffing |
| S1 | SWD write and read of one register | `swd.pasm` | the model is a SW-DP: parity, ACK and the turnaround cycle | single bidirectional data pin, `pindirs` from the program |
| W1 | 1-Wire reset, presence, write byte, read byte | `onewire.pasm` | slot timing within the standard windows | `mark`, `in timer`, open drain |

## 4. Order

1. P1 to P3 first. They answer the parallel question with the least work and share one bus model.
2. C1 and C2 next, then C3. These show the CAN stuffing rule and CRC-15 that the coder was built for.
3. N1 closes the untested coder mode.
4. P4, P5, S1 and W1 as time allows.

## 5. Results

All results are on the unchanged RTL. Notes per check, with the observations below, are in `tb/06_system/logs/protocol_gaps_results.txt`.

| # | Result | Notes |
|---|---|---|
| P1 | PASS, 4 checks | `test_par8_write`: every byte latched on the WR rising edge, data stable while WR is low |
| P2 | PASS, 4 checks | `test_par8_read`: the chip releases the bus, samples the byte in the RD strobe clock and pushes it |
| P3 | PASS, 4 checks | `test_par8_bus`: write then read back on one bus, no cycle where both sides drive |
| P4 | PASS, 11 checks | `test_par8_capture`: 8 bits on every rising PCLK while HSYNC is high, at 40 and 10 clocks per pixel, byte count per line matches |
| P5 | PASS, 4 checks | `test_par8_ready`: the writer holds each byte until READY, then strobes once |
| C1 | PASS, 12 checks | `test_can_tx`: stuffing after five equal bits, CRC-15, ACK read back, missing ACK detected |
| C2 | PASS, 11 checks | `test_can_rx`: event on SOF, clock recovery, destuffing, CRC residue, ACK driven in the ACK slot, bad CRC detected |
| C3 | PASS, 3 cases | `test_can_arb`: loses at bit 10 and at bit 1 and stops within one bit, wins when the other node backs off |
| N1 | PASS, 3 checks | `test_nrz_loop`: engine 0 to engine 1 in plain NRZ at 5 and 10 clocks per bit |
| S1 | PASS, 13 checks | `test_swd`: DPIDR read, then write and read back of 4 values against an SW-DP model, with ACK and turnaround |
| W1 | PASS, 9 checks | `test_onewire`: reset and presence, write and read of bytes, CRC-8, slot timing inside the standard windows |

Observations from the passing checks:

- Decoded `IN pins, n` puts the first received bit in bit 0. A program receiving an MSB-first field (the CAN DLC, an NRZ word) reverses it with `mov isr, ::isr` or the host reverses it.
- At 1 Mbit/s CAN and at 5 to 10 clocks per bit NRZ, one byte per FIFO word is more than the host SPI port can refill. These programs pack two bytes per 16-bit word.
- The CAN receiver reads 14 CRC bits, drives ACK, then reads the 15th CRC bit from the decoder and the residue. The CRC only changes on `IN`, so the residue is the same.
- Parallel capture runs at up to one pixel per 10 clocks. The 4-word RX FIFO holds 8 pixels, so the host drains it between lines.
- SWD data parity over 32 bits is computed by the host, since the CRC unit starts at 5 bits.
- The delay field is 3 bits, so the long 1-Wire times use counted loops at 1 us per tick.
- After losing CAN arbitration the host clears the engine's FIFOs and restarts it before retrying.
- The ACK must be dominant at every sample point another node may use (50 to 90 percent of the bit). The first version started at 58 percent of the slot, because with `RX_SYNC` every pin write lands mid-bit; the old test sampled only at 75 percent and missed it. `OUT_PHASE` (OUTCFG bit 9) moves pin writes to the bit boundary, and the ACK is now dominant from 8 to 114 percent of the slot, one bit delayed only by the input synchroniser (issue I9). `test_can_rx` checks the whole profile.

## 6. After this plan: the flexibility study

The checks above were chosen by us, so they say little about a protocol nobody thought of. The second step used a draw. From a list of 52 more protocols a script picked 12 to probe the RTL. What they could not do became the list of changes F1 to F11 in `flex/FINDINGS.md`: more program memory, own data memory, arithmetic, time-outs, a clock from a pin, and shared open-drain pins. The RTL was then frozen (tag `rtl-v3-freeze`), and only after that the other 40 programs were written. All 40 run on the frozen RTL of the whole chip.

| Set | Cases | Where |
|---|---|---|
| Probe | 12 | `flex/probe.py` |
| Device roles: I2C, SPI in four modes, low-speed USB at three clock offsets | 8 | `flex/roles.py` |
| Held out | 40 | `flex/heldout.py` |

`scripts/regress_all.sh` runs all 60 on the RTL. Limits per protocol are listed in `flex/FINDINGS.md`.
