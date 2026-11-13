# 06 Line coder (serializer, deserializer)

## What it is

Many serial links do not send their data bits as plain high and low levels. They first **encode** the bits so that the wire carries extra information: enough edges for the receiver to recover the sender's clock, or a guarantee that the line is never quiet for too long. Three encodings cover a large share of real protocols:

- **NRZI** (non-return-to-zero, inverted). A 0 bit is sent as a change of the line level; a 1 bit as no change. USB uses it.
- **Bit stuffing.** After N equal bits in a row, the sender inserts one extra bit of the opposite value, so the line always has an edge at least every N + 1 bit times. The receiver removes (destuffs) the extra bit. USB inserts a 0 after six 1s; CAN inserts the opposite bit after five equal bits.
- **Manchester.** Every bit has an edge in its middle. In the IEEE 802.3 convention (10BASE-T Ethernet), a 1 is low in the first half and high in the second half; a 0 is high then low.

The receiver of such a line also needs **clock recovery**: it has no clock wire, so it watches the edges of the data line and moves its own sampling point to the middle of each bit.

The **line coder** is a small piece of hardware inside every PEMU engine that does these jobs in hardware: a **serializer** on the transmit side (encodes and sends bits on one pin, or on a differential pair of two pins) and a **deserializer** on the receive side (samples one pin at the middle of each bit, decodes NRZI, removes stuff bits and collects the bits for the program). The program only moves whole groups of bits, for example `out pins, 16` hands sixteen bits to the serializer in one instruction.

A real example from the USB test (`tb/03_engine`, `test_coder_usb_tx`). The program sends the word 0x3F00 least significant bit first: eight 0s, six 1s, two 0s. On pin 4 the line toggles eight times (each 0 is a change), stays still for six bit times (each 1 is no change), then toggles once more for the stuffed 0 that the hardware inserted after the sixth 1, and then continues with the real data. The program never sees the stuffed bit.

### Why software alone cannot do this at speed

An engine executes one instruction per tick (see 03 Engine microarchitecture). Without the coder, a program would need, for every bit: take one bit out of the OSR, branch on its value, update a run counter, compare it with N, and write the pin. That is about five instructions per bit, and the two branch paths (stuff or no stuff) have different lengths, so bit times would not even be equal.

| Link | Bit rate | Clocks per bit at 48 to 60 MHz | Instructions a software coder would need per bit |
|---|---|---|---|
| USB full speed | 12 Mbit/s | 4 to 5 | about 5 (NRZI + stuffing), plus data movement |
| 10BASE-T | 10 Mbit/s | 5 to 6 | 2 pin writes (two half bits) plus data movement |
| CAN | up to 1 Mbit/s | 48 to 60 | about 5, possible but with uneven bit times |

So the fast links are impossible in software, and even the slow ones are inexact. With the coder the program spends one instruction per 16 bits, and the hardware places every bit exactly one tick long.

Receiving is harder still. A software receiver must, at the same time, wait for the next data edge to re-align its timing and sample in the middle of the bit. A PEMU program can wait for one condition at a time (see 12 Design decisions, D11), so it cannot do both in a tight loop. The deserializer does the re-alignment in hardware on every edge.

## Where it sits

The coder lives inside each engine (`src/pemu_engine.v`), between the shift registers and the pins. It is configured by the upper bits of the engine's SETCFG register.

```pins
block: Line coder | inside pemu_engine · SETCFG[15:7] · about 9,800 um^2 per engine
in: OUT PINS bits | OSR shifter | n bits in wire order, appended to the serializer
in: SET / MOV PINS | instruction pin write | raw level for the coder pin, after the coder drains
in: tick | clock divider | one bit period per tick
in: pin IN_BASE | input synchroniser | the received line
out: pin OUT_BASE (and OUT_BASE+1) | pin crossbar | coded line, complement on the second pin if TX_DIFF
out: decoded bits | IN PINS | up to 16 bits waiting for the program
out: resync | clock divider | moves the next tick to the middle of the bit
```

| SETCFG bits | Name | Meaning |
|---|---|---|
| [8:7] | TX_MODE | 0 off (OUT PINS writes pins directly), 1 plain serial (NRZ), 2 NRZI, 3 Manchester |
| [9] | TX_DIFF | also drive pin OUT_BASE + 1 with the complement (differential pair) |
| [12:10] | STUFF_N | 0 off; otherwise stuff after N bits (transmit) and destuff (receive) |
| [13] | STUFF_ANY | 1: N equal bits of either value (CAN rule); 0: N ones (USB rule) |
| [14] | RX_SYNC | clock recovery: an edge on pin IN_BASE re-phases the divider |
| [15] | RX_CODE | IN PINS reads decoded bits from the deserializer (NRZI decode when TX_MODE = 2) |

The data path of one engine with the coder switched on:

```hflow
TX FIFO | host words -autopull-> OSR | shift register -OUT PINS, n-> Serializer | 16-bit buffer | you -1 bit per tick-> Pins | OUT_BASE, OUT_BASE+1
Pin IN_BASE | synchronised -sample per tick-> Deserializer | decode, destuff | you -IN PINS, n-> ISR | shift register -autopush-> RX FIFO | to host
```

## How the serializer works

### The parts

```tree
Serializer | per engine | hw
  bit buffer cbuf | 16 bits, next bit in bit 0, count ccnt | obj
  stuffing run counter trun | equal bits sent in a row, and the last bit tlast | obj
  line flop | the NRZI or NRZ line level | obj
  cur, mact | bit being sent and "a bit period is active" (Manchester) | obj
  coder_lvl | registered output level, drives the pin | obj
```

- **Buffer.** `OUT PINS, n` appends n bits to `cbuf` in the order they will leave the wire (the shifter reverses them for MSB-first protocols). If the buffer has no room for n more bits, counting the bit that leaves in this same tick, the OUT instruction stalls. So `out pins, 16` waits until the buffer is empty and is accepted in the very tick the last old bit leaves: a continuous stream with no gap.
- **One bit per tick.** On every tick, if a stuff bit is due the coder sends it; otherwise, if bits are waiting, it sends `cbuf[0]` and shifts the buffer. The coder runs on its own: the program may be stalled, waiting or doing other work, and the bits still leave on time.

The decision made at every tick:

```flow
box: tick | the divider reached CLKDIV | hw
arrow:
box: stuff due? | run counter = STUFF_N and (STUFF_ANY or last bit was 1)
arrow: yes
row: send the stuff bit | the complement of the last bit, buffer unchanged | ok ;; else, bits waiting? | send cbuf[0], shift the buffer | ok ;; else idle | mact = 0, pin returns to the line level
back: the next tick repeats the decision; the run counter counts every bit sent, stuffed or not
```

### NRZI: the toggle flop

The NRZI encoder is one flip-flop. When a bit is sent (`tx_emit`), the line keeps its level for a 1 and toggles for a 0. In logic: the next line level is `line XOR NOT tx_bit`; between bits a multiplexer keeps the old level.

```schemdraw
d += (bit := elm.Dot(open=True).label('tx_bit', 'left'))
d += (inv := logic.Not().right().at(bit.center))
d += elm.Line().right(0.4)
d += (x := logic.Xor(inputs=2).anchor('in2').right())
d += elm.Line().at(x.out).right(0.6)
d += (m := elm.Multiplexer(pins=[elm.IcPin(name='1', side='L', anchorname='i1'), elm.IcPin(name='0', side='L', anchorname='i0'), elm.IcPin(side='B', anchorname='sel'), elm.IcPin(side='R', anchorname='o')], size=(1.2, 2.4)).anchor('i1'))
d += elm.Line().at(m.sel).down(0.6)
d += elm.Dot(open=True).label('tx_emit', 'right')
d += elm.Line().at(m.o).right(0.6)
d += (f := elm.DFlipFlop().anchor('D').label('line flop', 'top'))
qx, qy = f.Q
ytop = m.i0[1] + 1.2
xfb = x.in1[0] - 0.6
d += elm.Line().at(f.Q).to((qx + 2.0, qy))
d += elm.Dot(open=True).label('line level', 'right')
d += elm.Dot().at((qx + 0.8, qy))
d += elm.Line().at((qx + 0.8, qy)).to((qx + 0.8, ytop))
d += elm.Line().at((qx + 0.8, ytop)).to((xfb, ytop))
d += elm.Line().at((xfb, ytop)).to((xfb, x.in1[1]))
d += elm.Line().at((xfb, x.in1[1])).to(x.in1)
d += elm.Dot().at((m.i0[0] - 0.5, ytop))
d += elm.Line().at((m.i0[0] - 0.5, ytop)).to((m.i0[0] - 0.5, m.i0[1]))
d += elm.Line().at((m.i0[0] - 0.5, m.i0[1])).to(m.i0)
```

In plain serial mode (TX_MODE = 1) the same flop simply takes `tx_bit`.

### Bit stuffing: the run counter

A 3-bit counter `trun` counts how many equal bits were sent in a row (it saturates at 7), and `tlast` remembers the last bit. Every bit sent updates them, including stuffed bits, which is exactly the rule both USB and CAN use. A stuff bit is due when the run reaches STUFF_N and, for the USB rule, the run is a run of 1s:

```schemdraw
d += (eq := elm.Ic(pins=[elm.IcPin(name='N', side='L', anchorname='n'), elm.IcPin(name='run', side='L', anchorname='t'), elm.IcPin(side='R', anchorname='o')], size=(1.4, 1.6)).label('equal?', 'top'))
d += elm.Line().at(eq.t).left(0.6)
d += elm.Dot(open=True).label('run counter', 'left')
d += elm.Line().at(eq.n).left(0.6)
d += elm.Dot(open=True).label('STUFF_N', 'left')
d += (o := logic.Or(inputs=2).right().at((eq.o[0] - 1.6, eq.o[1] - 2.6)).anchor('out'))
d += elm.Line().at(o.in1).left(0.8)
d += elm.Dot(open=True).label('STUFF_ANY', 'left')
d += elm.Line().at(o.in2).left(0.8)
d += elm.Dot(open=True).label('tlast', 'left')
xj = eq.o[0] + 0.6
d += (a := logic.And(inputs=2).right().at((eq.o[0] + 1.2, eq.o[1] - 1.0)).anchor('in1'))
d += elm.Line().at(eq.o).to((xj, eq.o[1]))
d += elm.Line().at((xj, eq.o[1])).to((xj, a.in1[1]))
d += elm.Line().at((xj, a.in1[1])).to(a.in1)
d += elm.Line().at(o.out).to((xj, o.out[1]))
d += elm.Line().at((xj, o.out[1])).to((xj, a.in2[1]))
d += elm.Line().at((xj, a.in2[1])).to(a.in2)
d += elm.Line().at(a.out).right(0.6)
d += (m := elm.Multiplexer(pins=[elm.IcPin(name='0', side='L', anchorname='i0'), elm.IcPin(name='1', side='L', anchorname='i1'), elm.IcPin(side='T', anchorname='sel'), elm.IcPin(side='R', anchorname='o')], size=(1.2, 2.4)).at((a.out[0] + 4.0, a.out[1] - 3.6)).anchor('i0'))
d += elm.Line().at((a.out[0] + 0.6, a.out[1])).to((m.sel[0], a.out[1])).label('stuff_due', 'top')
d += elm.Line().at((m.sel[0], a.out[1])).to(m.sel)
d += elm.Line().at(m.i0).left(1.0)
d += elm.Dot(open=True).label('data bit', 'left')
d += (nt := logic.Not().right().anchor('out').at((m.i1[0] - 0.8, m.i1[1])))
d += elm.Line().at(nt.out).to(m.i1)
d += elm.Line().at(nt.in1).left(1.0)
d += elm.Dot(open=True).label('tlast', 'left')
d += elm.Line().at(m.o).right(0.8)
d += elm.Dot(open=True).label('tx_bit', 'right')
```

The stuff bit is the complement of the last bit: a 0 after six 1s for USB, the opposite value for CAN. While a stuff bit is sent the buffer does not move, so no data bit is lost or delayed by more than that one bit time.

The waveform below is taken from `tb/03_engine/logs/test_coder_usb_tx_s1_wave.txt`, log cycles 46 to 75, shown as cycles 0 to 29 (CLKDIV = 3, so one bit lasts 4 clocks; NRZI, STUFF_N = 6, USB rule). In cycle 1 the 0 bit toggles the line low; in cycles 5 to 28 six 1 bits leave the line unchanged; in cycle 29 the stuffed 0 toggles the line. The OUT instruction is stalled the whole time, waiting for room in the buffer, while the coder keeps sending.

```wave
clk     | pppppppppppppppppppppppppppppp
pin 4   | 100000000000000000000000000001
bit     | ==...=...=...=...=...=...=...= | 0 0 1 1 1 1 1 1 st
stall   | 111111111111111111111111111111
```

### Manchester: the phase comes from the divider

A Manchester bit needs two half-bit levels, but the engine only has one tick per bit. PEMU takes the half-bit timing from the clock divider that makes the ticks. The divider counts 0 to CLKDIV in every bit period; the coder is in the **second half** when the count is at least (CLKDIV + 1) / 2. The level is then `cur` in the second half and `NOT cur` in the first half, which is an XNOR of `cur` and "second half". With an even number of clocks per bit (CLKDIV odd) the halves are equal; with an odd number they differ by one clock.

```schemdraw
d += (cmp := elm.Ic(pins=[elm.IcPin(name='count', side='L', anchorname='a'), elm.IcPin(side='R', anchorname='o')], size=(2.2, 1.0)).right().label('second half?', 'top'))
d += elm.Line().at(cmp.a).left(0.5)
d += elm.Dot(open=True).label('divider', 'left')
d += (x := logic.Xnor(inputs=2).right().at((cmp.o[0] + 1.0, cmp.o[1])).anchor('in1'))
d += elm.Line().at(cmp.o).to(x.in1)
d += elm.Line().at(x.in2).left(0.4)
d += elm.Line().down(0.9)
d += elm.Line().left(1.6)
d += elm.Dot(open=True).label('cur (bit being sent)', 'left')
d += (m := elm.Multiplexer(pins=[elm.IcPin(name='0', side='L', anchorname='i0'), elm.IcPin(name='1', side='L', anchorname='i1'), elm.IcPin(side='B', anchorname='sel'), elm.IcPin(side='R', anchorname='o')], size=(1.2, 2.4)).right().at((x.out[0] + 0.8, x.out[1])).anchor('i1'))
d += elm.Line().at(x.out).to(m.i1)
d += elm.Line().at(m.i0).left(1.0)
d += elm.Dot(open=True).label('line level', 'left')
d += elm.Line().at(m.sel).down(0.5)
d += elm.Dot(open=True).label('Manchester and bit active', 'bottom')
d += elm.Line().at(m.o).right(0.6)
d += (f := elm.DFlipFlop().anchor('D').label('coder_lvl', 'top'))
d += elm.Line().at(f.Q).right(1.6)
d += elm.Dot(open=True).label('pin OUT_BASE', 'right')
d += elm.Dot().at((f.Q[0] + 0.6, f.Q[1]))
d += elm.Line().at((f.Q[0] + 0.6, f.Q[1])).to((f.Q[0] + 0.6, f.Q[1] - 2.6))
d += (n := logic.Not().right())
d += elm.Line().right(0.2)
d += elm.Dot(open=True).label('pin OUT_BASE+1 (TX_DIFF)', 'right')
```

The output passes through the `coder_lvl` flip-flop, so the pin is driven straight from a register: no glitches from the logic in front of it. When no bit is active the multiplexer selects the line level, so the pin rests at the last level instead of continuing to toggle.

### The differential pair

With TX_DIFF = 1 the coder owns two pins: OUT_BASE carries `coder_lvl` and OUT_BASE + 1 carries its complement, from the same register, so the two edges happen on the same clock. This is what USB (D+ and D-) and 10BASE-T (TD+ and TD-, through a driver and transformer) need.

The waveform below is from `tb/03_engine/logs/test_coder_manchester_s1_wave.txt`, log cycles 14 to 43 shown as 0 to 29 (CLKDIV = 5, so 6 clocks per bit and 3 per half; TX_DIFF = 1 on pins 6 and 7; byte 0xA6 sent LSB first, so the bits are 0, 1, 1, 0, ...). The first bit starts in cycle 6. Each bit is three clocks of the complement followed by three clocks of the bit value. From cycle 12 the next OUT stalls because the TX FIFO is empty, but the serializer continues on its own.

```wave
clk     | pppppppppppppppppppppppppppppp
pc      | =.....=....................... | 1 0
pin 6   | 000000111000000111000111111000
pin 7   | 111111000111111000111000000111
bit     | x.....=.....=.....=.....=..... | 0 1 1 0
stall   | 000000000000111111111111111111
```

### Raw writes and the drain rule

Protocols also need levels that are not data bits: USB ends a packet, CAN and Ethernet have idle levels. A program writes such a level with `SET PINS` or `MOV PINS` on the coder pin (a **raw write**). The rule is: **a raw write waits until the coder has drained** (buffer empty and no stuff bit due). Only then does it set the line level directly and reset the run counter. Without this rule a raw write would cut the last data bits of a packet; with it the program can simply write "data, data, end level" and the hardware keeps the order. The USB test ends with `set pins, 0` and checks that the line is 0 after every data bit has left.

## How the deserializer works

### Clock recovery by re-phasing the divider

The receiver samples pin IN_BASE once per tick. With RX_SYNC = 1, every edge on that pin reloads the engine's clock divider with CLKDIV / 2, so the next tick, and therefore the next sample, comes about half a bit period after the edge: in the middle of the bit. Between edges the divider runs freely at the programmed bit rate. A small rate error therefore only accumulates over the longest run without edges, and bit stuffing bounds that run (at most 7 bit times for USB).

The same divider also times the engine's instructions, so the program stays in step with the recovered clock. The edge detector is one flip-flop (`rx_lvl`, the pin level one clock earlier) and an XOR:

```schemdraw
d += (s := elm.Dot(open=True).label('rx_s (pin IN_BASE)', 'left'))
d += elm.Line().right(1.0)
d += (j1 := elm.Dot())
d += elm.Line().right(3.4)
d += (j2 := elm.Dot())
d += elm.Line().at(j1.center).down(1.0)
d += (f1 := elm.DFlipFlop().right().anchor('D').label('rx_lvl (every clock)', 'bottom'))
d += (x := logic.Xor(inputs=2).right().at((f1.Q[0] + 1.6, j1.center[1] - 0.4)).anchor('in1'))
d += elm.Line().at(j2.center).to((j2.center[0], x.in1[1]))
d += elm.Line().at((j2.center[0], x.in1[1])).to(x.in1)
d += elm.Line().at(f1.Q).to((f1.Q[0] + 0.8, f1.Q[1]))
d += elm.Line().at((f1.Q[0] + 0.8, f1.Q[1])).to((f1.Q[0] + 0.8, x.in2[1]))
d += elm.Line().at((f1.Q[0] + 0.8, x.in2[1])).to(x.in2)
d += (a := logic.And(inputs=2).right().at((x.out[0] + 0.6, x.out[1])).anchor('in1'))
d += elm.Line().at(x.out).to(a.in1)
d += elm.Line().at(a.in2).left(0.6)
d += elm.Dot(open=True).label('RX_SYNC', 'bottom')
d += elm.Line().at(a.out).right(0.6)
d += elm.Dot(open=True).label('edge: divider = CLKDIV/2', 'right')
d += elm.Line().at(j2.center).to((x.out[0] + 3.0, j2.center[1]))
d += (xn := logic.Xnor(inputs=2).right().at((x.out[0] + 3.0, j2.center[1])).anchor('in2'))
d += elm.Line().at(xn.in1).left(0.6)
d += elm.Dot(open=True).label('rprev', 'left')
d += elm.Line().at(xn.out).right(0.6)
d += elm.Dot(open=True).label('rx_d (1 = no change)', 'right')
```

### NRZI decode and destuffing

- **NRZI decode** (when TX_MODE = 2): the decoded bit is 1 when the sample equals the previous sample (`rprev`), 0 when it changed. That is the XNOR on the right of the figure.
- **Destuffing**: the receiver keeps its own run counter `rrun` and last bit `rlast`, with the same rule as the transmitter. When the run has reached STUFF_N, the next sampled bit is a stuff bit: it updates the counter but is not stored.
- **Bit buffer**: kept bits are appended to the 16-bit buffer `rbuf`. With RX_CODE = 1, `IN PINS, n` takes n decoded bits from it, and stalls until at least n bits are there. If the program falls 16 bits behind, newer bits are dropped, so a receive loop must keep up (one IN per 16 bits is enough).

A note for receive-only engines: NRZI decoding is selected by TX_MODE = 2, which also switches on the serializer for pin OUT_BASE. A receive-only engine should therefore set OUT_BASE to a pin it does not own.

### Manchester receive: bits taken at mid-bit edges

With TX_MODE = 3 and RX_CODE = 1 the deserializer decodes Manchester (10BASE-T). It has no sample point. Every mid-bit edge delivers its bit at once: the new line level is the bit value.

| Part | How it works | Cost |
|---|---|---|
| Window | an edge counts once about 3/4 of a bit has passed since the last counted edge (a boundary edge comes after 1/2), or after a whole bit without one, or when it starts a frame (the pin event). The divider restarts at every counted edge. | one compare with `CLKDIV - CLKDIV/4` |
| End of frame | after two bit times without a mid-bit edge, a word in progress (bits waiting, or bits already in the ISR) is completed with zeros, so the program never waits for bits that will not come | the de-stuffing run counter is reused as the bit-time counter (no stuffing in Manchester) |
| First bit | the frame-start event is the first mid-bit edge and is kept as bit 1 | none |

No flip-flops were added. The window uses the shift-only form `CLKDIV - CLKDIV/4`. The exact form `CLKDIV - (CLKDIV+1)/4` needs an incrementer as well. A model sweep (66 words, 1% rate error, 5 phases, 2 data seeds) gave identical results for both from 5 to 10 clocks per bit, so the cheaper form was kept.

**Why not a sample point.** The first design sampled a quarter bit after each mid-bit edge, as the NRZ receiver samples at mid-bit. At 40 MHz a half bit is 2 clocks. With a stream 1% slow, the sample slid until a boundary edge was taken for a mid-bit edge and a bit was inserted (engine test trace).

**How many clocks per bit.** Model sweep, 66 words, 5 phases of the stream against the clock, 2 data seeds:

| Clocks per bit | Exact rate | 0.1% off | 1% off |
|---|---|---|---|
| 4 (40 MHz) | decodes | fails at some phases | fails |
| 5 to 10 (50 MHz and up) | decodes | decodes | decodes |

At 4 clocks a boundary edge one clock late and a mid-bit edge one clock early fall on the same clock, so no window can separate them. From 5 clocks there is a one-clock guard band. Ethernet receive therefore runs at 50 MHz. IEEE 802.3 allows 0.01%, so that is a margin of 100 times.

**Reads of 8 bits.** A receive program must read 8 bits at a time (`in pins, 8` twice per word), not 16. A fast sender gives bit times without a tick, and with 16-bit reads the 16-bit buffer was already full when a tick was missing, so a bit was lost at 1% fast. 8-bit reads leave 8 bits of slack.

### Event-started reception

A packet starts at an unknown moment. PEMU combines the coder with the pin-event vector (see 12 Design decisions, D11): the event is set to the first edge of a packet (for USB, the idle J level changing to K). When the event fires, the engine jumps to the receive code, the deserializer is cleared, `rprev` is set to the level before the edge (so the first NRZI bit decodes correctly), and, because the edge also re-phases the divider, the very first sample lands in the middle of the first bit. No instruction time is lost hunting for the start.

The waveform is from `tb/03_engine/logs/test_coder_usb_rx_s1_wave.txt`, log cycles 28 to 57 shown as 0 to 29 (CLKDIV = 7, 8 clocks per bit, the stream is sent 1% slow at 8.08 clocks per bit). In cycle 4 the line falls (start of the USB SYNC field) and the PC jumps to the `sop` label in the same clock; from cycle 9 the `in pins, 8` instruction waits for its 8 decoded bits while the deserializer collects them.

```wave
clk     | pppppppppppppppppppppppppppppp
pin 2   | 111100000000011111111000000001
pc      | =...=......................... | idle sop
stall   | 000000000111111111111111111111
```

## Examples

| Protocol | TX_MODE | TX_DIFF | STUFF_N, STUFF_ANY | RX | Notes |
|---|---|---|---|---|---|
| USB (D+ and D-) | 2 NRZI | 1 | 6, 0 (a 0 after six 1s) | RX_SYNC, RX_CODE, event on the first K | CLKDIV = 3 gives 4 clocks per bit, that is 12 Mbit/s at a 48 MHz clock |
| CAN (to a transceiver) | 1 serial | 0 | 5, 1 (opposite bit after five equal bits) | RX_SYNC, RX_CODE, event on the start-of-frame edge | plain NRZ to an external CAN transceiver |
| 10BASE-T Ethernet | 3 Manchester | 1 | 0 | RX_SYNC, RX_CODE, event on the first rising edge of RD+ | transmit at 40 MHz (CLKDIV = 3, 2-clock halves) or 50 MHz; receive at 50 MHz (CLKDIV = 4) |

Only the USB and Manchester configurations have standards-based directed tests; CAN-style settings (STUFF_ANY = 1, plain serial) are exercised by the random lock-step test.

With TX_DIFF on, the two pins are complementary while the coder sends bits. A raw write (`SET PINS` or `MOV PINS`) sets both pins directly after the coder drains, so `set pins, 0` with SET_COUNT = 2 gives the USB end-of-packet state SE0 (both lines low) and the 10BASE-T silence. `test_usb_ls_tx` and `test_eth10_tx` (19 Stretch goals) check both.

## Why it is built this way

| Option | Cost or problem | Verdict |
|---|---|---|
| Software coding (no coder) | about 5 instructions per bit; USB and 10BASE-T rates impossible, slow links get uneven bit times | rejected |
| Fixed protocol blocks (a USB PHY, an Ethernet MAC) | one protocol each, against the competition's flexibility goal | rejected |
| A separate oversampling receiver (sample every clock, vote) | more flops and a second timing base; the engine program would not be in step with the samples | rejected |
| **Generic coder: NRZ, NRZI, Manchester, configurable stuffing, divider re-phase, edge-timed Manchester receive (chosen)** | about 9,800 um^2 per engine (measured before Manchester receive, which added no flip-flops) | adopted |

Measured cost: synthesising the engine alone with the coder tied off gives 56,747 um^2 instead of 66,561 um^2 (`results/synth/ablation/results.txt`), so the coder is about 15% of an engine. Area is not the constraint (cells and macros use about a third of the die, see 14 PPA and physical design), and the coder opens a whole class of protocols.

Design choices inside the coder:

- **One bit per tick, from the same divider as the instructions.** No second clock domain or second divider, and the program and the line stay in step. Manchester half bits come from the divider count, so no 2x clock is needed.
- **Registered output (`coder_lvl`).** The pin never glitches, and both pins of a differential pair switch on the same clock edge.
- **Stuffing counts every transmitted bit, including stuff bits,** exactly as the USB and CAN specifications state.
- **Re-phase on every edge** instead of a phase-locked loop: one flop and an XOR, and the stuffing rules of the protocols guarantee edges often enough.
- **Raw writes wait for the coder to drain,** so a program never has to count bits to know when a packet has left.

## How it was verified

The engine bench `tb/03_engine` runs the RTL and the reference model `sw/pemu/iss.py` in lock step: after every clock all coder state (`cbuf`, `ccnt`, `cur`, `mact`, `line`, `trun`, `tlast`, `coder_lvl`, `rbuf`, `rcnt`, `rprev`, `rrun`, `rlast`, `rx_lvl`) and the pins are compared. Because the model and the RTL could share a misreading of a standard, three directed tests also compare against references written from the standards:

| Test | Reference | Result (seed 1) |
|---|---|---|
| `test_coder_usb_tx` | line levels built from the USB 2.0 NRZI and stuffing rules by a separate Python function; runs of 6, 7 and 13 ones; raw SET after the packet | pass, 16,858 checks |
| `test_coder_manchester` | IEEE 802.3 (1 = low then high): each half constant, halves different, 0xA6 decoded; the pair always complementary | pass, 5,830 checks |
| `test_coder_usb_rx` | SYNC plus three words NRZI-coded and stuffed by the same USB function, sent 1% slower than the receiver's rate; decoded words must equal the sent ones | pass, 21,267 checks |
| `test_coder_manchester_rx` | Manchester streams at 5 and 8 clocks per bit, 1% fast and slow, several phases, and 4 clocks per bit at the exact rate; a frame ending in the middle of a word | pass, 541,858 checks |

`test_random` also runs random programs with random coder settings (all TX modes, STUFF_N of 1, 2, 5, 6, both stuffing rules, RX_SYNC and RX_CODE on and off). Coverage bins include stuff bits sent and removed, serializer full, drain waits and each TX mode.

Planted bugs (each compiled in with a define, the bench must fail):

| Bug | What it breaks | Caught by |
|---|---|---|
| `BUG_NRZI_INVERT` | toggles on 1 instead of 0 | `test_coder_usb_tx` (first mismatch on `line`) |
| `BUG_STUFF_LATE` | stuffs after N + 1 bits | `test_coder_usb_tx` (first mismatch on `ccnt`) |
| `BUG_MANCH_PHASE` | Manchester halves swapped | `test_coder_manchester` (first mismatch on `coder_lvl`) |
| `BUG_DESTUFF_KEEP` | the receiver keeps stuff bits | `test_coder_usb_rx` and `test_random` (mismatch on `rcnt`) |
| `BUG_MANCH_RX_NO_WINDOW` | boundary edges are counted as mid-bit edges | `test_coder_manchester_rx` |

All 18 engine bugs are caught (`results/sim/03_engine_bugs.txt`). The chip-level USB and Ethernet tests are in 19.
