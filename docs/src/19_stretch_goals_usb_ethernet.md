# 19 Stretch goals: USB and 10 Mbit Ethernet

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

### Decision: option C, packet buffer in a stopped engine's program memory

Made after the step 3 measurement: with today's FIFOs and host link at most 7 words (14 bytes on the wire) leave without a gap, and a minimum frame is 72 bytes on the wire (preamble and delimiter 8, frame 64 including the 4-byte checksum).

| Option | Bytes one engine can hold | Minimum frame (72 bytes on the wire) | New storage | Main cost |
|---|---|---|---|---|
| A. FIFO join | 16 | no | none | two FIFOs read as one: small, but far too little |
| B. FIFO chaining | 64 with all eight FIFOs | no (and leaves no FIFO for the other direction or other engines) | none | 16-bit paths from every FIFO to every engine: the widest new wiring of all options |
| **C. packet buffer** | **128 (64 x 16 SRAM)** | **yes, with 56 bytes to spare** | **none: the memory macro already exists** | an address and data path from each engine to its partner's memory, a 6-bit pointer and four instructions |
| D. faster host link | unchanged (16) | no: even at exactly 10 Mbit/s there is no margin, and the host must sample faster | none | the host interface's timing changes |

Why C:

- **Enough room.** It is the only option that holds a whole minimum frame (128 > 72 bytes).
- **No new storage.** The SRAM bits already exist, and a stopped engine's memory is idle. SRAM bits are much smaller than flip-flops (a FIFO word is 16 flip-flops).
- **No new host path.** The host already writes and reads the memory of a stopped engine (07 Host interface). It fills the frame at its own speed before the start and reads a received frame after the end, so the slow host link no longer matters.
- **Short new wiring.** Engines are paired (0 with 1, 2 with 3), so each memory gets only one extra user.

The cost is that the partner engine must be stopped while its memory is borrowed. With four engines that still leaves two engines running other protocols.

How it works (branch `eth-pbuf`, built on `demo-usb`; results in section 5):

- **Ownership.** While engine e^1 is stopped and the host is not using its memory, engine e may use that memory through a 6-bit pointer.
- **Four instructions** (opcode 11):

| Instruction | Effect |
|---|---|
| `mem read` | OSR = word at the pointer, pointer + 1 |
| `mem write` | word at the pointer = ISR, ISR cleared, pointer + 1 |
| `mem seek n` | pointer = n |
| `mem tell` | X = pointer, so a receive program can report the length |

- **Stalls.** An instruction stalls while the memory is not free. A read also stalls for the one clock after the pointer moves, because the SRAM answers one clock after its address.

**Since then** the memories have grown from 64 to 256 words (08). The buffer now holds 512 bytes, the pointer has 8 bits, and an engine can also use its own memory for data while it runs. The numbers above are those of the decision.

### Alternatives kept for later optimisation

| Idea | What it would give | When it is worth it |
|---|---|---|
| Ring buffer on C (the host refills one half while the engine sends the other) | frames longer than 128 bytes: up to about 2 x 128 bytes, because the line drains twice as fast as the host fills | frames of more than 128 bytes |
| C over two or three stopped memories | 256 or 384 bytes | when more engines can be stopped |
| D together with C | a faster host link raises the ring-buffer limit | if the host interface timing has margin |
| A (FIFO join) | double FIFO depth for every one-direction protocol, at little cost | jitter-sensitive protocols at high rates |
| Read enable only while a buffer instruction is near (as on branch `ppa-sram`) | no SRAM read power while nothing is borrowed | when merged with the PPA work |
| Hardware preamble and checksum (CRC32) append in the line coder | frees 4 words of the buffer and the host's CRC32 work | full MAC behaviour |
| Manchester receive in the line coder | 10BASE-T receive (today the coder decodes NRZ and NRZI only) | needed for Ethernet receive, see step 5 |


## 4. Plan

| Step | What | Hardware change |
|---|---|---|
| 1 | USB low-speed **send**: a program that sends SYNC, a token packet with CRC5 and a data packet with CRC16, then end of packet; an independent USB receiver model (NRZI decode, de-stuffing, SYNC, PID check, CRC5 and CRC16 check, end of packet) | none |
| 2 | USB low-speed **receive**: the model sends data packets, including bytes that force bit stuffing; the chip decodes them with clock recovery and checks the CRC16 residue | none |
| 3 | 10BASE-T **link pulses and a short burst**: Manchester at 40 MHz, preamble and start delimiter, checked by an independent Manchester decoder | none |
| 4 | 10BASE-T **full frames** sent from the packet buffer, with the CRC32 checked by the model; a receive program that stores words in the buffer (tested with USB) | option C (section 3) |
| 5 | 10BASE-T **receive** | Manchester decoding in the line coder |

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

**Step 4, full frames from the packet buffer (option C, branch `eth-pbuf`):**

| Check | Result |
|---|---|
| `test_eth10_tx_buf` (chip, 40 MHz) | engine 0 sends, engine 1 is stopped and lends its memory. A minimum frame (64 bytes, 36 words with the preamble) and the largest that fits (120 bytes, all 64 words) both decode without a gap; the frame check sequence (CRC32) is correct. Per frame the host writes the memory, then pushes one word. |
| `test_mem_buffer` (engine, lock step with the instruction-set model every clock) | writes wait while the memory is not lent; a read right after a pointer move waits one clock (memory latency); words read back; MEM TELL gives the pointer. 2,863 checks. |
| `test_random` (engine) | random programs now include MEM instructions, with the memory randomly not lent 10% of the time. 335,313 checks, all MEM coverage bins hit. |
| planted bug `BUG_MEM_READ_EARLY` (a read that ignores the latency) | found: the model sees the stale word at cycle 29 |

Correction: the GitHub `test` workflow runs only the two smoke tests in `test/test.py`, not the full regression. For this branch the selected engine and chip tests above were run locally. The full regression of the combined design runs on GitHub on branch `ppa-v2-regress` (see 18). Area and timing: from the flow runs (18, section 5.4).

**Step 5, 10BASE-T receive (branch `eth-pbuf`):** Manchester decoding in the line coder (TX_MODE = 3 with RX_CODE).

The first design sampled each bit a quarter bit after its mid-bit edge, like the NRZ receiver samples at mid-bit. At 40 MHz a half bit is only 2 clocks. With a stream 1% slow, the sample point slid until a boundary edge was taken for a mid-bit edge, and a bit was inserted (engine test, trace in the model). The adopted design has no sample point:

| Part | How it works | Cost |
|---|---|---|
| Bit | each accepted mid-bit edge delivers its bit at once: the new line level is the bit value | none |
| Window | an edge counts once about 3/4 of a bit has passed since the last one (a boundary edge comes after 1/2), or after a whole bit without one, or when it starts a frame (the pin event). The divider restarts at every accepted edge. | one compare with `CLKDIV - CLKDIV/4` (a shift and a subtractor; see 18, section 8) |
| End of frame | after two bit times without a mid-bit edge, a word in progress (bits waiting, or bits already in the ISR) is completed with zeros, so the program never waits for bits that will not come | the de-stuffing run counter is reused as the bit-time counter (no stuffing in Manchester): no new flip-flops |
| First bit | the frame-start event is the first mid-bit edge; it is kept as bit 1 | none |

The program (`eth10_rx_buf.pasm`) reads 8 bits at a time. That leaves 8 bits of slack in the 16-bit deserializer for bit times in which a fast sender gives no tick. Reading 16 at a time failed at 1% fast: the buffer was full when a tick was missing. After each word it checks for silence (RD+ = RD- = 0, after the start of idle) and then pushes the word count.

How many clocks per bit receive needs (model sweep, 66 words, 5 phases of the stream against the clock, 2 data seeds):

| Clocks per bit | Exact rate | +-0.1% | +-1% |
|---|---|---|---|
| 4 (40 MHz) | decodes | fails at some phases | fails |
| 5 (50 MHz) and 6, 8, 10 | decodes | decodes | decodes |

With 4 clocks a boundary edge one clock late and a mid-bit edge one clock early land on the same clock, so no window can separate them. From 5 clocks on there is a one-clock guard band. **Receive therefore runs at 50 MHz**, the clock the design closes timing at. IEEE 802.3 allows +-0.01%, so 50 MHz has a margin of 100 times. Send works at 40 MHz (exact 2-clock halves) and at 50 MHz (halves of 2 and 3 clocks, 40 and 60 ns), which the loopback test uses.

| Check | Result |
|---|---|
| `test_coder_manchester_rx` (engine, lock step with the model every clock) | 5 and 8 clocks per bit at +-1% and several phases, 4 at the exact rate; a frame ending in the middle of a word; 541,858 checks |
| `test_eth10_rx_buf` (chip, 50 MHz) | an independent 10BASE-T sender model; the host reads each frame from the partner's memory and checks bytes and frame check sequence: minimum frame, odd length (47 data bytes), the largest frame that fits (120 bytes; the 6-bit pointer wraps, so a count of 0 means 64 words), and frames 1% fast and 1% slow: all pass |
| `test_eth10_loopback` (chip, 50 MHz) | engine 0 sends a frame from engine 1's memory, the pair is wired outside the chip to engine 2, which receives it into engine 3's memory: pass |
| `test_random`, `test_coder_usb_rx` (engine) | unchanged behaviour for the other modes: pass |
| planted bug `BUG_MANCH_RX_NO_WINDOW` (boundary edges accepted) | found |

Limits, for later work: a frame longer than 128 bytes overwrites the buffer from word 0 (the ring buffer in the alternatives table). The length of an odd frame is told by its frame check sequence, because the program stores whole words. A receive bit counter readable by `MOV` would remove both.

## 6. Full-speed USB (12 Mbit/s)

The line coder settings are the same as for low speed. Three things change:

| Point | Low speed | Full speed |
|---|---|---|
| Idle level (J) | D- high | D+ high, so the two pins are exchanged |
| Clocks per bit | 33.3 at 50 MHz | 5 at 60 MHz |
| Where the packet waits | host FIFO | the engine's own program memory, because the line is faster than the host port |

- **Send** (`usb_fs_tx.pasm`, 24 words): the host pushes the packet, the program stores it behind its own code and then sends it without a gap. The CRC unit adds the CRC16.
- **Receive** (`usb_fs_rx.pasm`, 40 words): the program stores the decoded words until it sees SE0. It then gives the host the CRC16 register, the word count and the words.

**Why 60 MHz.** A model sweep of the receiver used four clock phases, a sender 0.25% fast and slow (the USB limit) and edge jitter of 0, 4 and 8 ns. At 60 MHz all 108 cases decode. At 48 MHz there are 4 clocks per bit, the sample falls on the last clock of the bit, and cases with jitter fail. Timing at 60 MHz (16.67 ns) is met in the typical corner (worst path about 11.2 ns) and the fast corner. The slow corner needs about 17.9 ns, so it covers 50 MHz and not 60 MHz.

| Test | What it checks |
|---|---|
| `test_usb_fs_tx` (cocotb and UVM) | packets up to 64 data bytes, with bit stuffing; SYNC, PID, CRC16 and end of packet read by an independent receiver |
| `test_usb_fs_rx` (cocotb and UVM) | even and odd lengths, 64 bytes, stuffing, a handshake, a bad CRC16, the sender 0.25% fast and slow |

Simulation runs at a 60 MHz clock. The gate-level runs have no delays, so the timing statement above comes from static timing analysis.
