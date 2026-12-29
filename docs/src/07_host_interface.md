# 07 Host interface (SPI target)

## What it is

PEMU is a co-processor: a **host** (the demo board's RP2350 microcontroller, or any SPI controller) loads the engines' programs, writes their configuration registers and moves data in and out of their FIFOs. All of this goes over one **SPI** link, in which PEMU is the **target** (the side that does not drive the clock).

SPI in one paragraph: the controller pulls **CS_N** (chip select, active low) low to start a frame, then toggles **SCK**. In **mode 0**, used here, both sides change their output data after a falling SCK edge and sample the other side's data on a rising edge. **MOSI** carries controller-to-target bits, **MISO** target-to-controller bits, most significant bit first. A frame ends when CS_N goes high.

A real example: to write 0xBEEF into register 0x12 the host sends the three bytes `10 12 BE EF` in one frame: the command WRITE_REG, the address, then the 16-bit value high byte first. To read it back it sends `20 12 00 00` and receives `BE EF` during the last two bytes (`tb/04_host_spi`, `test_regs`).

## Where it sits

```pins
block: pemu_host_spi | src/pemu_host_spi.v · 5,949 um^2 · mode 0, MSB first, SCK at most clk/8
in: sck, csn, mosi | pins ui[0], ui[1], ui[2] via the synchroniser | the host's SPI signals
in: reg_rdata | register read select (top level) | value of the addressed register
in: imem_rdata | program memory of the addressed engine | arrives one clock after imem_re
in: tx_full, rx_rdata, rx_empty | engine FIFOs | FIFO state and the RX head word
out: miso | pin uo[0] | data to the host, 0 while CS_N is high
out: reg_we, reg_addr, reg_wdata | registers (top level and slices) | register writes
out: imem_we, imem_re, imem_addr, imem_wdata | program memories | program load and read-back
out: tx_push, rx_pop | engine FIFOs | one-clock strobes for the selected engine
out: err_set | HOST_ERR flag | push to a full FIFO or pop from an empty one
```

The pins also belong to the engines' 16-pin space (engine pins 8, 9 and 10 are ui[0], ui[1] and ui[2]), so a program could watch the host bus; see 09 Pins, registers and IRQ flags.

## How it works

### Step 1: the two-flop synchroniser

The host's SCK has nothing to do with PEMU's clock. If an input changes just as a flip-flop samples it, the flop can be caught between 0 and 1 for a while: it is **metastable**, and it settles to a random value after an unpredictable time. If that undecided value fed the logic directly, some flops could read it as 0 and others as 1 in the same clock, and a state machine could jump to an impossible state.

The cure is a **synchroniser**: two flip-flops in series. The first (`meta`) may go metastable, but it has a whole clock period to settle before the second flop (`q`) samples it. The chance that it is still undecided after a full period is extremely small, so the logic only ever sees clean 0s and 1s. PEMU passes all 16 input pins through one 16-bit synchroniser (`src/pemu_sync.v`, 1,858 um^2), including SCK, CS_N and MOSI.

```schemdraw
d += elm.Dot(open=True).label('pin (async)', 'left')
d += elm.Line().right(0.8)
d += (f1 := elm.DFlipFlop().right().anchor('D').label('meta', 'top'))
d += elm.Line().at(f1.Q).right(1.0)
d += (f2 := elm.DFlipFlop().right().anchor('D').label('q', 'top'))
d += elm.Line().at(f2.Q).right(1.6)
d += elm.Dot(open=True).label('to the logic', 'right')
```

The waveform is from `tb/02_sync/logs/test_latency_s1_wave.txt`, log cycles 13 to 24 shown as 0 to 11 (bit 15). The bench changes the pin 3 ns after a clock edge, so it is first seen in the sample of cycle 3; `meta` captures it at that edge and `q` one edge later, in cycle 4. The output follows the pin with exactly two clock edges of delay, for rising and falling changes alike.

```wave
clk     | pppppppppppp
pin 15  | 000111110000
meta    | 000111110000
q       | 000011111000
```

Because SCK, CS_N and MOSI pass through identical flop pairs, they are delayed equally, so their relative timing (MOSI stable around the SCK rise) is preserved.

### Step 2: edge detection

After the synchroniser, SCK is an ordinary signal in the PEMU clock domain, sampled many times per SCK period. One more flop, `sck_q`, holds the value of the previous clock. A rising edge is "high now, low before", and it is only accepted inside a frame:

```schemdraw
d += elm.Dot(open=True).label('sck (synchronised)', 'left')
d += elm.Line().right(1.0)
d += (j := elm.Dot())
d += elm.Line().down(1.2)
d += elm.Line().right(0.4)
d += (f := elm.DFlipFlop().right().anchor('D').label('sck_q', 'bottom'))
d += (n := logic.Not().right().at(f.Q))
d += (a := logic.And(inputs=3).right().at((n.out[0] + 1.4, f.Q[1])).anchor('in2'))
d += elm.Line().at(n.out).to(a.in2)
xj = a.in1[0] - 0.9
d += elm.Line().at(j.center).to((xj, j.center[1]))
d += elm.Line().at((xj, j.center[1])).to((xj, a.in1[1]))
d += elm.Line().at((xj, a.in1[1])).to(a.in1)
xk = a.in3[0] - 0.25
d += elm.Line().at(a.in3).to((xk, a.in3[1]))
d += elm.Line().at((xk, a.in3[1])).to((xk, a.in3[1] - 1.2))
d += elm.Dot(open=True).label('active (CS_N low)', 'bottom')
d += elm.Line().at(a.out).right(0.6)
d += elm.Dot(open=True).label('rise (one clock long)', 'right')
```

The falling edge is the mirror image (low now, high before). Each edge produces a pulse exactly one PEMU clock long, so the rest of the interface is ordinary synchronous logic with no second clock domain.

### Step 3: the shift registers

- **Receive.** On every `rise` the MOSI bit is shifted into a 7-bit register `shin` and a 3-bit counter `bitcnt` counts up. On the eighth rise (`bc`, byte complete) the byte is `{shin, mosi}`: the last bit is used directly, without waiting a clock.
- **Transmit.** MISO is bit 7 of an 8-bit register `out_sh`. On every `fall` it shifts left by one, except on the fall that follows the last bit of a byte: the first bit of the next byte has already been loaded into bit 7, and it must stay there until the host samples it.
- **Words.** All data is 16 bits, sent as two bytes, high byte first. A register `hold` keeps the high byte of a write until the low byte arrives, and keeps the low byte of a read until the high byte has been shifted out. A flag `ph` says which half comes next.
- **CS_N high** resets `bitcnt`, the frame state, `ph`, `out_sh` and the pending POP flag, so every frame starts clean, even after a frame that ended in the middle of a byte.

### Step 4: the frame state machine and the commands

```flow
box: CS_N falls | bitcnt = 0, state = command | hw
arrow: 8 bits
box: COMMAND byte | stored in cmd; a POP already loads its first word
arrow: 8 bits
box: FIRST BYTE | address (register and memory commands) or first data byte (PUSH, POP)
arrow: 8 bits
box: DATA bytes | pairs of bytes, high then low; after each word: write strobe or next read load, address + 1
back: repeats until CS_N rises; CS_N high returns to the command state from anywhere
```

| Command byte | Then | Action |
|---|---|---|
| `0x1_` WRITE_REG | address, then data high, data low, repeated | `reg_we` pulses on the clock that completes each low byte, with `{hold, byte}` as data; the address increments after each word |
| `0x2_` READ_REG | address, then 2 bytes per word read on MISO | the register is read into `out_sh` / `hold` one clock after the address byte (and after each word); the address increments |
| `0x3e` PUSH | data high, data low, repeated | pushes each word into engine e's TX FIFO; if it is full the word is dropped and `err_set` pulses |
| `0x4e` POP | 2 bytes per word read on MISO | reads words from engine e's RX FIFO with peek-then-commit (below); an empty FIFO reads 0 and pulses `err_set` |
| `0x5p` WRITE_IMEM | address, then instruction high, low, repeated | writes program memory; p (0 to 3) is the 64-word page, address bits [7:6] select the engine, [5:0] the word in the page. A burst runs on through the pages of an engine and then into the next engine |
| `0x6p` READ_IMEM | address, then 2 bytes per word | reads program memory back through the memory pipeline (below) |

The levels of all FIFOs are in registers 0x06 and 0x07 (09), so a host reads one frame and then moves as many words as fit in one burst per engine.

For PUSH and POP the low two bits of the command byte give the engine number e. Other command values do nothing and MISO stays 0. Every write strobe is combinational: it fires on the very clock that completes the low byte, while the address and data are still valid.

### The timing limit: SCK at most clk / 8

The limit comes from MISO. In mode 0 the target changes MISO after a falling SCK edge, and the host samples it at the next rising edge, half an SCK period later. Count the PEMU clocks from the real falling edge to the new MISO bit:

| Step | Clock edges after the real SCK fall |
|---|---|
| `meta` samples the new SCK level | up to 1 (the fall can happen just after an edge) |
| `q` (synchronised `sck`) goes low, so `fall` is high | 2 |
| `out_sh` shifts, MISO shows the new bit | up to 3 |

So MISO can change up to 3 PEMU clocks after the SCK fall, plus the delay of the output pad. The host samples half an SCK period after the fall, so half a period must be longer than 3 clocks: with 4 clocks per half period (SCK = clk / 8) one clock of margin remains for pad delays and the host's setup time. At 50 MHz this is 6.25 MHz SCK, about 5 Mbit/s of payload in long bursts. The receive direction is easier: MOSI and SCK pass through the same synchroniser, and MOSI is stable for half a period on each side of the rising edge.

The bench's SPI controller model (`tb/common/spi_host.py`) runs at this limit (half period 4 clocks) in most tests and at slower speeds in `test_random`.

### POP: peek, then commit (issue I3)

To keep up with SCK, the next 16-bit word must be in `out_sh` before the host's first rising edge of that word, so the interface loads it as soon as the previous word's last bit has arrived. At that moment it cannot know whether the host will read another word or end the frame. The first version popped the FIFO at the load, so every POP burst silently lost one extra word (issue I3 in 13 Issue log).

The fix separates the two halves of a read with a side effect:

- **Peek.** The load only copies the FIFO head into `out_sh` / `hold` and sets the flag `pend_pop` (and `pend_empty` if the FIFO was empty).
- **Commit.** At the first SCK rise of that word (`rise` while `bitcnt = 0` and `pend_pop`), the host has committed to reading it: `rx_pop` pulses and the entry leaves the FIFO, or, if it was empty, `err_set` pulses.
- **Abort.** If CS_N rises first, `pend_pop` is cleared and nothing is consumed.

The first waveform is from `tb/04_host_spi/logs/test_pop_no_overread_s1_wave.txt`, log cycles 202 to 223 shown as 0 to 21 (engine 2's RX FIFO holds 0x1111, 0x2222, ...; the frame reads one word). The `sck` row is the raw pin, so the logic reacts 2 clocks after each pin change. In cycle 6 the last bit of word 0x1111 completes and `ld` pulses; in cycle 7 the next word's high byte 0x22 is peeked into `out_sh`. CS_N rises in cycle 12, `out_sh` is cleared in cycle 14, and `rx_pop` never pulses: 0x2222 stays in the FIFO.

```wave
clk     | pppppppppppppppppppppp
csn     | 0000000000001111111110
sck     | 0000111100000000000000
ld      | 0000001000000000000000
out_sh  | =.=....=......=....... | 40 80 22 00
rx_pop  | 0000000000000000000000
```

The second waveform is the next frame, log cycles 286 to 299 shown as 0 to 13. The POP command byte completes in cycle 3 (`ld`), the word is peeked in cycle 4, and the commit pulse `rx_pop` is high in cycle 10: SCK rose on the pin just before cycle 9, and the synchronised rise reaches the logic two clock edges later. `bitcnt` counts that bit at the end of the same clock.

```wave
clk     | pppppppppppppp
csn     | 00000000000000
sck     | 01111000011110
bitcnt  | =..=.......=.. | 7 0 1
ld      | 00010000000000
out_sh  | =...=......... | 00 22
rx_pop  | 00000000001000
```

The test then pops the remaining words and checks that 0x2222 arrives in order, so no word was lost.

### Reading program memory: one extra pipeline step

Registers are read combinationally: `reg_rdata` is valid in the clock where `ld` is high. Program memory is a synchronous SRAM (see 08 Program memory and the IHP SRAM), so a read takes one more clock:

```hflow
ld | after the address byte or a word -imem_re-> SRAM address | top selects the host address -1 clock-> SRAM output | engine chosen by imem_sel_q -ld2-> out_sh, hold | word ready for MISO
```

`ld2` is `ld` delayed by one clock, and the top level remembers which engine's memory was addressed (`imem_sel_q`) so that the right macro output is taken. The word is in place one clock later than a register word, still well before the host's next rising edge even at the maximum SCK. If the addressed engine is running, the access is refused and HOST_ERR is set (08 explains why).

### The error flag

`err_set` pulses for one clock when a PUSH finds the TX FIFO full (the word is dropped) and when a committed POP finds the RX FIFO empty (the host reads 0). The top level turns these pulses, and refused program memory accesses, into the sticky flag HOST_ERR, read in STATUS bit 12 and cleared by writing CMD bit 8 (see 09 Pins, registers and IRQ flags). A host driver checks it at the end of a transaction instead of after every word.

## Why it is built this way

| Option | Pins | What it would cost or break | Verdict |
|---|---|---|---|
| I2C target as host link | 2 | 400 kHz to 1 MHz, 5 to 15 times slower; SDA must be bidirectional, which would take a uio pin from the engines; clock stretching and arbitration logic | rejected |
| Parallel bus (8 data + strobes) | 10 or more | the fastest, but it uses most of the 24 pins, leaving too few for protocols | rejected |
| UART host | 2 | needs an agreed baud rate and oversampling; at 1 Mbaud only about 100 kbyte/s; no clock, so the host must pace itself | rejected |
| **SPI target, mode 0 (chosen)** | 4 | about 5 Mbit/s of payload; the RP2350 has hardware SPI; 5,949 um^2 | adopted |
| Faster SCK (clk / 4 with oversampled edges) or quad SPI | 4 to 7 | more host bandwidth for sustained 10 Mbit/s streams | evaluated in 14 PPA and physical design (P4) |

Choices inside the design:

- **Synchronise, then oversample** instead of clocking the shift registers by SCK. A second clock domain would need its own clock tree and safe hand-over of every byte; the oversampled design is fully synchronous and its only cost is the clk / 8 limit.
- **Byte commands with auto-incrementing addresses**, so a whole program or a FIFO burst is one frame.
- **Peek then commit** costs two flops and keeps full speed, compared with a length byte in every POP (the host must know the count), a later load (does not remove the read-ahead) or a dummy byte per word (halves throughput). See issue I3.

## How it was verified

`tb/02_sync` checks the synchroniser: `test_latency` (single bits, all bits, one-clock pulses) and `test_random` (random values changed at random points inside the clock period) require the output to equal the input exactly two edges later and 0 during reset. Planted bug `BUG_SYNC_ONE_STAGE` (only one flop) is caught. Simulation cannot show metastability itself; the bench proves the structure and the latency.

`tb/04_host_spi` drives real SPI frames from the controller model through the synchroniser into `pemu_host_spi`. A wrapper adds a 256-word synchronous memory (same read timing as the SRAM) and four pairs of real FIFOs. A Python model of registers, memory and FIFOs predicts every read value, every FIFO word and the error count.

| Test | What it checks |
|---|---|
| `test_regs` | single and burst writes and reads, address wrap past 0xFF |
| `test_imem` | 256-word burst write and read-back over all four engine regions, wrap at 256 |
| `test_fifos` | push to every TX FIFO including 2 overflows, pop every RX FIFO including an underflow, error count |
| `test_pop_no_overread` | one word per frame, a frame that ends right after the POP command: no word lost |
| `test_abort` | CS_N rising in the middle of a byte and of a word: nothing written, the next frame works |
| `test_random` | random command mix at half periods 4, 5, 7 and 12 clocks |

All 18 runs (6 tests, 3 seeds) pass with 16 of 16 coverage bins. Planted bugs, all caught:

| Bug | Effect | Caught by |
|---|---|---|
| `BUG_SPI_POP_ON_LOAD` | the old pop-at-load behaviour of issue I3 | `test_pop_no_overread` (words lost) |
| `BUG_SPI_SHIFT_EVERY_FALL` | also shifts after the last bit of a byte | `test_regs` (wrong read data) |
| `BUG_SPI_NO_AUTOINC` | no address increment in write bursts | `test_regs`, `test_imem` |
| `BUG_SPI_CS_NORESET` | bit counter not cleared by CS_N high | `test_abort` |

At chip level (`tb/05_chip`), every test talks to the chip only through these pins, so the interface is exercised again in every chip and system test.
