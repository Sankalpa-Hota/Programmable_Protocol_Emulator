# 04 Shift registers and FIFOs

This document explains how data moves between the host and the pins inside one engine: the output shift register (OSR) and input shift register (ISR), the `OUT` and `IN` instructions in both shift directions, automatic refill and automatic push, thresholds, the PEMU-specific justification of FIFO words, the underrun rule of a non-blocking `PULL`, the shared shift datapath, and the 4 x 16 FIFO circuit. How the engine decides when an instruction runs or stalls is in 03 Engine microarchitecture.

## 1. What: the data path of one engine

The host does not talk to pins directly. It writes 16-bit words into the engine's **TX FIFO** (a 4-entry queue). The program takes a word into the **OSR** (`PULL`, or automatically) and shifts it out a few bits at a time with `OUT`, for example one bit per instruction onto a pin. In the other direction, `IN` shifts bits from pins (or registers) into the **ISR**, and a full ISR is moved into the **RX FIFO** (`PUSH`, or automatically), where the host reads it.

```hflow
Host (SPI) | PUSH command -16-bit word-> TX FIFO | 4 x 16 -pull, autopull-> OSR | 16 bits + count -out n bits-> pins, X, Y, PC, ISR, CRC | you
pins, X, Y, TIMER, CRC, ISR, OSR | sources -in n bits-> ISR | 16 bits + count -push, autopush-> RX FIFO | 4 x 16 -16-bit word-> Host (SPI) | POP command
```

A real example: `test_shift_justify` sends one byte MSB first on pin 3 and reads it back on the same pin LSB first:

```
loop:
    out pins, 1     ; OSR shifts left (MSB first), refills itself every 8 bits
    in pins, 1      ; ISR shifts right (LSB first), pushes itself every 8 bits
    jmp loop
```

The host writes 0x00A5 and later reads back 0x00A5, a plain right-aligned byte both ways, although one direction sends the most significant bit first and the other receives the least significant bit first. Sections 2 to 4 explain how.

## 2. The OSR and ISR

Each shift register is 16 data bits plus a 5-bit counter:

| Register | Counter | Counter meaning | Reset and restart value |
|---|---|---|---|
| `osr` | `osr_cnt` | bits **already shifted out** since the last refill (0 = full) | `osr_cnt` = 16: empty |
| `isr` | `isr_cnt` | bits **shifted in** since the last push (0 = empty) | `isr_cnt` = 0: empty |

Both counters saturate at 16. The OSR is called **empty** when `osr_cnt` has reached the pull threshold (section 4); `jmp !osre` jumps while it is not empty (`osr_cnt < PULL_THRESH`). The ISR is **full** when `isr_cnt` has reached the push threshold.

### OUT: shifting out, both directions

`OUT dst, n` (n = 1 to 16) takes n bits from one end of the OSR, set by `OUT_RIGHT` (SHIFTCFG bit 0):

| `OUT_RIGHT` | Bits taken | OSR after | Bit order on a pin |
|---|---|---|---|
| 1 (shift right) | the low n bits: `osr & lowmask(n)` | `osr >> n` | LSB first (UART, USB) |
| 0 (shift left) | the top n bits: `osr >> (16 - n)` | `osr << n` | MSB first (SPI, I2C) |

The n bits go to the destination: pins (n pins from `OUT_BASE`, through the shared pin-write unit), X, Y, pin directions, PC (a computed jump), ISR, or only the CRC unit. Example: OSR = 0xA500, shift left, `out pins, 1` puts bit 15 (1) on the pin and leaves 0x4A00.

### IN: shifting in, both directions

`IN src, n` takes the low n bits of a source (pins from `IN_BASE`, X, Y, zeros, TIMER, CRC, ISR, OSR) and shifts them into the ISR, set by `IN_RIGHT` (SHIFTCFG bit 1):

| `IN_RIGHT` | ISR after | Use |
|---|---|---|
| 1 (shift right) | `(isr >> n) or (val << (16 - n))`: new bits enter at the top | LSB-first protocols: the first bit received ends up lowest |
| 0 (shift left) | `(isr << n) or val`: new bits enter at the bottom | MSB-first protocols: the first bit received ends up highest |

Example: shift right, three `in pins, 1` reading 1, 0, 1 give ISR = 0x8000, then 0x4000, then 0xA000.

## 3. Autopull and autopush

**Autopull** (SHIFTCFG bit 2): when an `OUT` finds the OSR empty (`osr_cnt >= PULL_THRESH`), it first refills the OSR from the TX FIFO head and then shifts from the fresh word, **in the same tick**. If the TX FIFO is empty, the OUT stalls until the host pushes. So a transmit loop needs no `PULL` instruction and never sends stale bits.

**Autopush** (SHIFTCFG bit 3): when an `IN` makes the count reach `PUSH_THRESH`, the new ISR value is pushed into the RX FIFO in the same tick and the ISR is cleared. If the RX FIFO is full, the IN stalls (and does not take its bits) until the host pops a word.

Refill is done on demand at the start of the OUT that needs data, not right after the OUT that emptied the register. That way the TX FIFO is touched only when a new bit is really needed, and the program can still test "is there more data?" with `jmp !osre` between words.

Planted bugs: `BUG_AUTOPUSH_NO_STALL` (autopush into a full FIFO does not stall, so data is lost) is caught by `test_fifo_backpressure` (first mismatch: cycle 33, `pc` got 0x2 expected 0x1). `BUG_OSRE_COND` (`jmp !osre` compares with `<=`) is caught by `test_osre_loop`; it was first missed by random testing (testbench lesson T2 in the issue log), which is why a coverage bin now checks the exact boundary value.

## 4. Thresholds and justification

### Thresholds

`PULL_THRESH` (SHIFTCFG bits 7:4) and `PUSH_THRESH` (bits 11:8) set how many bits make a "full word" for this protocol; 0 means 16. A UART uses 8, a 9-bit UART uses 9, a 12-bit frame uses 12, and so on.

### Justification: the host always sees right-aligned values

The FIFO words are 16 bits but the protocol may use 8. The question is where the 8 bits sit in the 16-bit word. PEMU's rule is simple for the host: **a value of t bits is always written and read right-aligned**, as the plain number (0x00A5 for the byte 0xA5), whatever the shift direction. The hardware moves the bits into place:

| Case | Problem without justification | What the hardware does |
|---|---|---|
| OSR shifts left (MSB first), threshold t | OUT takes bits from the top; the byte 0x00A5 would send 8 zeros first | a pulled word is moved up by 16 - t: `pull_word = tx_head << (16 - t)` |
| OSR shifts right (LSB first) | none: OUT takes bits from the bottom | nothing |
| ISR shifts right (LSB first), c bits collected | bits enter at the top; after 8 bits the byte is in bits 15:8 | the pushed word is moved down by 16 - c |
| ISR shifts left (MSB first) | none: bits enter at the bottom | nothing |

Numeric examples:

- SPI byte out, MSB first, `PULL_THRESH = 8`. The host writes 0x00A5. The OSR is loaded with 0x00A5 shifted left by 8 = 0xA500. Eight `out pins, 1` send 1, 0, 1, 0, 0, 1, 0, 1, the bits of 0xA5 from the top. Without justification (planted bug `BUG_NO_PULL_JUSTIFY`) the OSR would hold 0x00A5 and the first OUT would leave 0x014A; the bench caught exactly that (first mismatch: cycle 5, `osr` got 0x14a expected 0x4a00).
- UART byte in, LSB first, `PUSH_THRESH = 8`. After 8 bits the ISR holds 0xA500 (the first bit received, 1, has been shifted down to bit 8). The pushed word is `0xA500 >> (16 - 8)` = 0x00A5.
- Explicit `PUSH` of a partial word, LSB first. A frame ended after 5 bits 1, 1, 0, 1, 0: ISR = 0x5800 with count 5. `push` writes `0x5800 >> 11` = 0x000B, the 5 bits right-aligned (bit 0 = first bit received).
- 9-bit UART out, LSB first, `PULL_THRESH = 9`. The host writes 0x01FF; no shift is needed because OUT takes from the bottom.

This is a PEMU addition: a PIO-style design leaves the alignment to the host CPU, which must shift each byte before writing it and after reading it.

### Waveform: one byte out MSB first and back in LSB first

From `tb/03_engine/logs/test_shift_justify_s1_wave.txt`, log cycles 9 to 32 (shown as 0 to 23). Pin 3 is looped back to its input by the bench. In cycle 0 the host's word 0x00A5 is in the TX FIFO. In cycle 1 the first OUT autopulls (TX count drops to 0), so the OSR gets 0xA500 shifted left by one: 0x4A00, count 1, and the pin shows the MSB, 1. In cycle 2 the IN reads the pin and shifts it into the top of the ISR (0x8000). The pattern repeats every 3 cycles (OUT, IN, JMP). In cycle 23 the eighth IN reaches the threshold: the ISR value 0xA500 is justified to 0x00A5, pushed (RX count 1), and the ISR is cleared. The OSR is empty (count 8); the next OUT will stall until the host pushes more.

```wave
clk         | pppppppppppppppppppppppp
tx count    | ==...................... | 1 0
osr         | ==..=..=..=..=..=..=..=. | 0000 4a00 9400 2800 5000 a000 4000 8000 0000
osr count   | ==..=..=..=..=..=..=..=. | 16 1 2 3 4 5 6 7 8
pin 3       | 011100011100000011100011
isr         | =.=..=..=..=..=..=..=..= | 0000 8000 4000 a000 5000 2800 9400 4a00 0000
isr count   | =.=..=..=..=..=..=..=..= | 0 1 2 3 4 5 6 7 0
rx count    | =......................= | 0 1
```

### Why justification in hardware

| Option | Cost or problem |
|---|---|
| Host shifts every word | Every host driver must know the threshold and direction of every program; an easy source of bugs, and extra CPU work per byte. |
| Program shifts the data (`mov`, extra `out null, 8`) | Extra instructions in the bit loop or per word; slower and longer programs. |
| **Hardware moves the word by 16 - t (chosen)** | Two shifters by a configuration-dependent amount; in the shared datapath (section 6) the push side uses one shifter for both autopush and `PUSH`. The whole configurable shift feature (directions, thresholds, autopull, autopush, justification) costs 6,099 um^2 per engine (ablation `fixed_shift_cfg`: 60,462 against 66,561 um^2 in `reports/synth/ablation/results.txt`). |

## 5. PUSH, PULL and the underrun rule

`PUSH` and `PULL` move whole words explicitly. Both have two option bits:

| Option | `PUSH` | `PULL` |
|---|---|---|
| `iffull` / `ifempty` (ARG bit 7) | do nothing unless the ISR count has reached `PUSH_THRESH` | do nothing unless the OSR is empty (count at `PULL_THRESH`) |
| `block` (ARG bit 6) | stall while the RX FIFO is full | stall while the TX FIFO is empty |
| `noblock` | RX FIFO full: drop the data, clear the ISR, continue | TX FIFO empty: load X as a filler, **leave the OSR marked empty**, continue |

### Issue I5: why a non-blocking PULL from an empty FIFO leaves the OSR empty

An SPI target in mode 0 must put its first reply bit on MISO before the controller's first clock edge. So the target program fetches its next reply byte as soon as a byte ends, before it knows whether the controller will continue the frame. When the host had nothing queued, a non-blocking `PULL` loaded the filler (0xFF from X) and, in the first version, marked the OSR full. At the next frame start the program could not tell this stale filler from real data, so a byte the host queued in time (0x77) was sent one frame late, after a 0xFF (`tb/06_system` `test_spi_target`, second frame).

The fix: the filler is still loaded from X (so MISO has a defined value), but `osr_cnt` is set to 16, so the OSR stays **empty**. The program does `pull ifempty noblock` at every chip-select fall: a stale filler is replaced by queued data, and a real prefetched byte is kept. Programs can also detect an underrun with `jmp !osre`. In the RTL this was a single constant (`nx_osr_cnt = 5'd16` in the PULL branch), changed together with the reference model, the specification and the program.

| Option | Cost or problem |
|---|---|
| Discard the prefetched byte at every frame start | Loses real data that was queued in time. |
| A "peek without pop" pull plus a commit instruction | A second FIFO read path and a new instruction. |
| Require the host to always pre-fill | Pushes the problem to every user. |
| **Filler loaded, OSR still marked empty (chosen)** | One constant; also gives programs underrun detection. |

The same lesson appears in the host interface (issue I3): anything prefetched speculatively must be distinguishable from committed data.

## 6. The shared shift datapath (a PPA decision)

### What changed and why

OUT and IN never execute in the same tick (one instruction per tick), so a shifter used by OUT is idle whenever IN runs, and the other way round. The first RTL still had separate shifters inside each opcode: a left and a right shifter for the OSR, a left and a right shifter for the ISR, another shifter to put MSB-first bits in wire order for the CRC unit and the line coder, and one right-justification shifter each for autopush and `PUSH`. Each variable shifter of 16 bits by 1 to 16 places is a barrel of multiplexers, and they were all present in silicon, all the time.

The current RTL computes a small "shared datapath" once per tick, in front of the opcode `case`:

```
osr_in    = (autopull && osr_cnt >= pull_th) ? pull_word : osr;   // OSR after a refill
in_val    = (IN source bits) & nmask;                 // nmask = n ones, n = arg + 1
shl32     = {15'd0, (op == OUT) ? osr_in : isr, 1'b0} << arg;               // = ... << n
shr32     = {1'b0, ((op == OUT) ? {16'd0, osr_in} : {in_val, isr}) >> 1} >> arg;   // = ... >> n
wire_bits = out_right ? (osr_in & nmask) : (rev16(osr_in) & nmask);
```

A 32-bit **funnel shifter** shifts two 16-bit halves as one 32-bit value, so one shift gives both the bits that leave and the bits that stay:

| Instruction | Uses | Why it is the same result |
|---|---|---|
| OUT, shift left | bits = `shl32[31:16]`, new OSR = `shl32[15:0]` | the top n bits of `osr_in` land in the upper half; the rest is `osr_in << n` |
| OUT, shift right | bits = `osr_in & lowmask(n)`, new OSR = `shr32[15:0]` | `osr_in >> n` |
| IN, shift left | new ISR = `shl32[15:0] or in_val` | `isr << n`, new bits in the gap at the bottom |
| IN, shift right | new ISR = `shr32[15:0]` | `{in_val, isr} >> n` = `(isr >> n) or (in_val << (16 - n))` |
| OUT bits in wire order (CRC feed, serializer) | `wire_bits` | for MSB first, reversing all 16 wires (free, no gates) puts the top bit of `osr_in` in bit 0; masking keeps n bits. The old form `rev16(val) >> (16 - n)` needed a third shifter. |
| autopush and `PUSH` | one shifter `push_raw >> (16 - push_cnt)` | the two cases now only fill `push_raw` and `push_cnt` |

**Why the shift is by `arg` and not by n.** The bit count n = `arg + 1` (1 to 16) comes from the instruction, and the instruction arrives from the SRAM late in the clock cycle. Shifting by n directly puts a 5-bit adder in front of the shifter's select lines. Shifting by 1 first (free: it is only wiring) and then by `arg` gives the same result with the select lines driven straight from the instruction field. In the same way `nmask` (n ones) is decoded directly from `arg`: bit k is `arg >= k`. Measured on the mapped engine: the deepest path into the receive FIFO went from 45 to 37 cells, with the same area (14 PPA and physical design, section 10).

A further idea was rejected after measurement: computing the right-justified push word as `{in_val, isr} >> (16 - isr_cnt)`, so that its shift amount comes from a register. It is mathematically equal, but the synthesis tool then built a second wide shifter, and the paths into the ISR and OSR became 17 to 19 cells deeper.

```schemdraw
def box(cx, cy, w, h, text, fs=10):
    p = [elm.IcPin(name='', side='left', anchorname='L'), elm.IcPin(name='', side='right', anchorname='R')]
    return d.add(elm.Ic(pins=p, size=(w, h), leadlen=0).right().at((cx, cy)).anchor('center').label(text, 'center', fontsize=fs))
def mux2(x, y, sel):
    p = [elm.IcPin(name='', side='left', anchorname='I0'), elm.IcPin(name='', side='left', anchorname='I1'), elm.IcPin(name='', side='right', anchorname='Y'), elm.IcPin(name='', side='bot', anchorname='S')]
    m = d.add(elm.Multiplexer(pins=p, size=(1.0, 1.8), leadlen=0.3).right().at((x, y)).anchor('center'))
    d.add(elm.Line().at(m.S).down(0.4))
    d.add(elm.Dot(open=True).label(sel, 'bottom', fontsize=9))
    return m
ma = mux2(0, 4.0, 'op is OUT')
d.add(elm.Line().at(ma.I0).left(0.8).label('ISR', 'left'))
d.add(elm.Line().at(ma.I1).left(0.8).label('OSR (after refill)', 'left'))
sl = box(4.0, 4.0, 2.8, 1.0, 'shift left by n\n(32-bit result)')
d.add(elm.Line().at(ma.Y).to(sl.L))
d.add(elm.Arrow().at(sl.R).right(1.2).label('shl32', 'top', fontsize=9))
mb = mux2(0, 0, 'op is OUT')
d.add(elm.Line().at(mb.I0).left(0.8).label('{IN bits, ISR}', 'left'))
d.add(elm.Line().at(mb.I1).left(0.8).label('{0, OSR (after refill)}', 'left'))
sr = box(4.0, 0, 2.8, 1.0, 'shift right by n\n(32-bit input)')
d.add(elm.Line().at(mb.Y).to(sr.L))
d.add(elm.Arrow().at(sr.R).right(1.2).label('shr32', 'top', fontsize=9))
mc = mux2(0, -4.0, 'autopush')
d.add(elm.Line().at(mc.I0).left(0.8).label('ISR (PUSH)', 'left'))
d.add(elm.Line().at(mc.I1).left(0.8).label('new ISR (IN)', 'left'))
sj = box(4.0, -4.0, 2.8, 1.0, 'shift right by\n16 - count')
d.add(elm.Line().at(mc.Y).to(sj.L))
d.add(elm.Arrow().at(sj.R).right(1.2).label('rx word', 'top', fontsize=9).label('RX FIFO', 'right', fontsize=9))
```

Each multiplexer passes its upper input when its select is 1. `shl32` serves OUT shifting left and IN shifting left; `shr32` serves OUT shifting right and IN shifting right. The third shifter is only applied when `IN_RIGHT` is set and the count is not 0; otherwise the word is pushed as it is.

### Evidence

Measured engine area with the same area-oriented synthesis script (Yosys, ABC script `+strash;dch;map,-a;topo;dnsize`, IHP sg13cmos5l typical library, engine plus its two FIFOs):

| Version | Engine area | Report |
|---|---|---|
| separate shifters per opcode | 68,295 um^2 | `reports/synth/engine_area_baseline.txt` |
| **shared datapath (current)** | **66,561 um^2** | `reports/synth/engine_area_shared_v1.txt` |

The saving is 1,734 um^2 per engine (2.5 %), about 6,900 um^2 for the four engines. The flip-flop area is identical in both (20,673 um^2): only combinational logic was removed. The engine lock-step regression (RTL compared with the reference model every clock, 14 tests with 3 seeds each) passed on the new RTL. Less logic also means fewer wires, which matters for this chip: the first full place-and-route run failed on routing congestion, and "less wide multiplexing logic inside each engine" is one of the fixes listed in 14 PPA and physical design.

Alternatives considered: keeping separate shifters (simplest to read, but pays for logic that is idle half the time); a single shifter time-shared over two clocks (would break one instruction per clock at `CLKDIV = 0`). Sharing across opcodes inside one clock has no timing cost in cycles and only adds the small input multiplexers drawn above.

## 7. The FIFO (`src/pemu_fifo.v`)

### What

A 4-entry, 16-bit synchronous FIFO. Each engine has two: TX (host pushes, engine pops) and RX (engine pushes, host pops). Push and pop can happen in the same clock. The head word is always visible on `dout` without a pop (a "first-word fall-through" FIFO), which lets autopull refill the OSR from the head in the same tick that it pops it.

```pins
block: pemu_fifo | src/pemu_fifo.v · 4 x 16
in: clk, rst_n | chip | clock, synchronous reset
in: clear | CMD register (host) | empty the FIFO (wins over push)
in: push, din | host SPI (TX) or engine (RX) | write a word
in: pop | engine (TX) or host SPI (RX) | remove the head word
out: dout | engine (TX) or host SPI (RX) | head word, always visible
out: full, empty | engine stall logic, STATUS register | flow control
```

### How (circuit)

Four 16-bit registers `mem[0..3]`, a 2-bit write pointer, a 2-bit read pointer and a 3-bit `count` (0 to 4). The pointers wrap naturally from 3 to 0 because they are 2 bits wide.

```
do_push = push && !full;        // a push to a full FIFO is dropped
do_pop  = pop  && !empty;       // a pop from an empty FIFO does nothing
full    = (count == 4);   empty = (count == 0);   dout = mem[rd_ptr];
count: +1 if do_push and not do_pop, -1 if do_pop and not do_push, else unchanged
```

```schemdraw
def box(cx, cy, w, h, text, fs=10):
    p = [elm.IcPin(name='', side='left', anchorname='L'), elm.IcPin(name='', side='right', anchorname='R')]
    return d.add(elm.Ic(pins=p, size=(w, h), leadlen=0).right().at((cx, cy)).anchor('center').label(text, 'center', fontsize=fs))
g1 = d.add(logic.And(inputs=2, inputnots=[2]).right().at((0, 3.0)).anchor('in1'))
d.add(elm.Line().at(g1.in1).left(0.6).label('push', 'left'))
d.add(elm.Line().at(g1.in2).left(0.6).label('full', 'left'))
g2 = d.add(logic.And(inputs=2, inputnots=[2]).right().at((0, -1.0)).anchor('in1'))
d.add(elm.Line().at(g2.in1).left(0.6).label('pop', 'left'))
d.add(elm.Line().at(g2.in2).left(0.6).label('empty', 'left'))
wp = box(5.4, g1.out[1], 2.4, 1.0, 'wr_ptr (2 bits)\n+1 on do_push')
d.add(elm.Line().at(g1.out).to(wp.L).label('do_push', 'top', fontsize=9))
rp = box(5.4, g2.out[1], 2.4, 1.0, 'rd_ptr (2 bits)\n+1 on do_pop')
d.add(elm.Line().at(g2.out).to(rp.L).label('do_pop', 'top', fontsize=9))
mem = box(10.0, g1.out[1], 2.6, 1.4, 'mem[0..3]\n4 x 16 flops\nwrite at wr_ptr')
d.add(elm.Line().at(wp.R).to(mem.L))
rm = box(10.0, g2.out[1], 2.6, 1.0, '4 to 1 mux\nselect rd_ptr')
d.add(elm.Line().at(rp.R).to(rm.L))
d.add(elm.Arrow().at((10.0, g1.out[1] - 0.7)).toy(g2.out[1] + 0.5))
d.add(elm.Arrow().at(rm.R).right(1.0).label('dout', 'right'))
d.add(elm.Dot(open=True).at((10.0, g1.out[1] + 1.7)).label('din', 'top'))
d.add(elm.Arrow().at((10.0, g1.out[1] + 1.7)).toy(g1.out[1] + 0.7))
cn = box(5.4, -3.4, 2.4, 1.0, 'count (3 bits)\n+1, -1 or hold')
d.add(elm.Line().at(cn.L).left(1.0).label('do_push, do_pop', 'left'))
f = box(10.0, -2.8, 2.0, 0.7, 'count == 4', 9)
e = box(10.0, -4.0, 2.0, 0.7, 'count == 0', 9)
d.add(elm.Line().at(cn.R).tox(7.8))
d.add(elm.Dot())
d.add(elm.Line().toy(f.L))
d.add(elm.Line().to(f.L))
d.add(elm.Line().at((7.8, -3.4)).toy(e.L))
d.add(elm.Line().to(e.L))
d.add(elm.Arrow().at(f.R).right(1.0).label('full', 'right'))
d.add(elm.Arrow().at(e.R).right(1.0).label('empty', 'right'))
```

Two details matter. First, `full` and `empty` are decided from the count **before** the clock edge, so a push to a full FIFO is dropped even if a pop happens in the same clock (the waveform below shows this). Second, `clear` has priority over push and pop: it only resets the pointers and the count, the stored words are left as they are but can no longer be read.

### Waveform

From `tb/01_fifo/logs/test_corners_s1_wave.txt`, cycles 5 to 24 (shown as 0 to 19); each row shows the inputs applied at that clock edge and the outputs after it. In cycle 1 a push and a pop on an empty FIFO: only the push happens (count 1). In cycle 2 push and pop together in the middle: both happen (count stays 1, head moves to 0xA1). Cycles 3 to 5 fill the FIFO; in cycle 6 the push of 0xB3 is dropped (full). In cycle 7 push and pop at full: the pop happens, the push of 0xCC is dropped (count 3). In cycle 8 0xDD is pushed (full again). In cycle 9 `clear` wins over the push of 0xEE (count 0). Cycles 11 to 16 push every clock while popping every other clock, and cycles 17 to 19 drain; `dout` is shown as unknown while the FIFO is empty because it then shows an old, meaningless word.

```wave
clk         | pppppppppppppppppppp
push        | 01111111110111111000
pop         | 01100001001010101111
clear       | 00000000010000000000
din         | x=========x======xxx | a0 a1 b0 b1 b2 b3 cc dd ee f0 f1 f2 f3 f4 f5
count       | ==.===.===.=.=.=.=== | 0 1 2 3 4 3 4 0 1 2 3 2 1 0
full        | 00000110100000000000
empty       | 10000000011000000001
dout        | x==....=.xx==.=.===x | a0 a1 b0 f0 f1 f2 f3 f4 f5
```

### Why depth 4

| Option | Cost or problem |
|---|---|
| Depth 1 or 2 | The host must service the engine within one or two words; at 1 Mbaud that is 10 to 20 us, too tight for a microcontroller that also polls STATUS over SPI. |
| **Depth 4 (chosen)** | 4 words of slack: about 347 us at 115200 baud (four bytes of 86.8 us) and 40 us at 1 Mbaud. The SPI host interface moves one word in 24 SCK periods (8-bit command plus 16 data bits), 3.84 us at 6.25 MHz, so throughput is never the limit, only the host's reaction time. |
| Depth 8 or 16 | The words are flip-flops (64 per FIFO, 128 per engine). In the engine report one flop is about 49 um^2 (20,673 um^2 for 422 flops), so doubling the depth would add roughly 6,300 um^2 of flops per engine plus a wider read multiplexer, about 25,000 um^2 for four engines (an estimate from the report, not a synthesis run). That is more than any single feature costs except the line coder. |
| SRAM-based FIFO | A synchronous read adds a clock of latency to the head word, which breaks same-tick autopull; and a macro for 64 bits is far larger than the flops. |

A count register was chosen over the other common design, 3-bit pointers whose extra top bit tells full from empty: the flop count is about the same, and "count == 4" and "count == 0" are easy to read and to check. The planted bug `BUG_FIFO_COUNT` targets exactly that counter.

## 8. How it was verified

**FIFO bench** (`tb/01_fifo`): a Python list is the reference model. Every clock the bench drives push, pop and clear on the falling edge and, after the rising edge, compares `full`, `empty`, `dout` and the number of words with the model. Tests: `test_smoke` (fill, push one more, drain in order), `test_corners` (the waveform above), `test_random` (2,000 clocks with changing push and pop rates; seed 1 made 5,346 checks with 0 errors). Result: 9 runs (3 tests, 3 seeds) pass, functional coverage 13 of 13 bins (every count 0 to 4, push when full, pop when empty, push and pop together at empty, middle and full, clear with data, clear with push, pointer wrap).

| Planted bug | What it breaks | Caught by |
|---|---|---|
| `BUG_FIFO_PUSH_FULL` | push to a full FIFO overwrites the oldest word | all 3 tests (1,411 mismatches in `test_random`) |
| `BUG_FIFO_COUNT` | push and pop together counted as a push | `test_corners`, `test_random` (1,238 mismatches) |

**Engine bench** (`tb/03_engine`, see 03 Engine microarchitecture): the OSR, ISR, counts and both FIFOs are compared with the reference model every clock. Directed tests: `test_shift_justify` (MSB-first out, LSB-first in, both justified: the host reads back 0x00A5 and 0x003C), `test_fifo_backpressure` (a full RX FIFO stalls autopush, an empty TX FIFO stalls autopull; the 8 bytes come back in order 0x21, 0x43, 0x65, 0x87, 0xA9, 0xCB, 0xED, 0x0F), `test_osre_loop` (exactly 8 bits per word with `jmp !osre`), and `test_random`.

| Planted bug | Caught by |
|---|---|
| `BUG_NO_PULL_JUSTIFY` | `test_shift_justify`, `test_side_set_delay`, `test_random` |
| `BUG_AUTOPUSH_NO_STALL` | `test_fifo_backpressure` |
| `BUG_OSRE_COND` | `test_osre_loop` |

The underrun rule of section 5 is checked by the system test `test_spi_target` (two frames, the host late on purpose) and by the lock-step comparison, which covers all four PULL and PUSH variants (`pull_c0_b0` to `push_c1_b1` coverage bins).
