# 03 Engine microarchitecture

This document explains how one PEMU engine (`src/pemu_engine.v`) is built inside: how it decides when to run an instruction, how it fetches instructions from a synchronous SRAM without losing a clock, what happens when an instruction cannot finish, how side-set and delay share one field, how pins are written, and how the timer, the IRQ flags, the pin-event vector and restart work. The instruction set itself (opcodes, fields, assembler syntax) is in 01 Architecture and instruction set. Shift registers and FIFOs are in 04 Shift registers and FIFOs, the CRC unit in 05 CRC unit, and the TX/RX line coder in 06 Line coder.

## 1. What the engine is

An **engine** is a very small processor whose only job is to move bits between pins and FIFOs with exact timing. A **FIFO** (first in, first out) is a small queue: the host writes 16-bit words into the TX FIFO and reads words from the RX FIFO. The chip has four engines. Each one has:

- a program counter `pc` (8 bits, so 256 instructions) and two scratch registers `x` and `y` (16 bits),
- an output shift register (OSR) and an input shift register (ISR), each 16 bits plus a bit count,
- a clock divider, a 16-bit cycle timer, a 32-bit CRC unit, a delay counter,
- its own 4-entry TX FIFO and 4-entry RX FIFO (two `pemu_fifo` instances inside the engine),
- a flag for the arithmetic instructions and a link register for one level of `call`,
- its own 256 x 16 program memory (an IHP SRAM macro, outside the engine).

A real example. The UART transmit program used in the engine bench is seven instructions:

```
    set pins, 1         ; idle high
start:
    pull block          ; wait for a byte from the host
    set pins, 0         ; start bit
    ldi x, 7
bit:
    out pins, 1         ; one data bit, LSB first
    jmp x-- bit
    set pins, 1         ; stop bit
    jmp start
```

With `CLKDIV = 3` the engine runs one instruction every 4 clocks. Each data bit is "`out` then `jmp`", two instructions, so each bit lasts exactly 8 clocks on the pin, every time, with no software jitter. The test `test_uart_tx` decodes the pin and gets back the bytes 0x55, 0xA3, 0x00, 0xFF, 0x81 that were pushed.

**Cycle exact** is the key property: every instruction that finishes takes exactly one **tick** plus its delay field, so the program, not the hardware, decides when every pin changes.

## 2. Where it sits: the pins of `pemu_engine`

The engine is wrapped by `pemu_slice` (`src/pemu_slice.v`), which holds the engine's configuration registers (CLKDIV, WRAP, START, OUTCFG, SETCFG, SIDECFG, INCFG, SHIFTCFG, OWN, POLY, EVCFG) right next to it, and decodes a narrow register write bus from the host interface. Keeping about 180 configuration bits inside the slice, instead of in the top level, replaced several hundred wires that crossed the chip with a 21-wire write bus and a 16-bit read word per slice; this was a routing-congestion fix (see 14 PPA and physical design). So almost every configuration input below comes from a register a few micrometres away.

```pins
block: pemu_engine | src/pemu_engine.v · one engine, 2 FIFOs inside
in: clk, rst_n | chip clock and reset | synchronous reset, active low
in: enable, restart, fifo_clear | CTRL / CMD registers (host) | run the engine, restart it, empty its FIFOs
in: clkdiv, wrap_top, wrap_bot, start_pc | pemu_slice registers | tick rate, free loop, restart address
in: out_base, out_count, set_base, set_count, side_base, side_count, side_dir, in_base, jmp_pin | pemu_slice registers | which pins each instruction uses
in: shiftcfg, poly | pemu_slice registers | shift directions, thresholds, autopull and autopush, CRC polynomial
in: own, ev_en, ev_pol, ev_pin, ev_pc | pemu_slice registers | owned pins, pin-event vector
in: tx_mode, tx_diff, stuff_n, stuff_any, rx_sync, rx_code | pemu_slice SETCFG[15:7] | line coder (06 Line coder)
in: instr | pemu_imem (SRAM) | the instruction word at the current PC
in: pins_in | pemu_sync | all 16 pins, two-flop synchronised
in: irq_in | shared IRQ register (top) | 8 flags shared by all engines and the host
in: tx_push, tx_wdata, rx_pop | pemu_host_spi | host side of the two FIFOs
out: fetch_pc | pemu_imem (SRAM) | address: the PC after the coming clock edge
out: pins_out, pins_dir | pin crossbar (top) | this engine's pin values and directions
out: irq_set, irq_clr | shared IRQ register | set or clear flags this clock
out: tx_full, rx_rdata, rx_empty | pemu_host_spi | FIFO status and the RX head word
out: dbg_pc, dbg_x, dbg_crc, stalled, dly_pending | pemu_slice read mux | STATE, X, CRC_LO / CRC_HI registers
```

Two things in this picture are unusual and are explained below: the engine **drives the address of its own program memory** (`fetch_pc`) instead of receiving an instruction for its `pc`, and the IRQ flags are not stored in the engine at all; the engine only sends set and clear requests to a shared register at the top level, which applies `irq = (irq & ~clear) | set` every clock (so a set wins over a clear in the same clock).

## 3. How it works inside: the blocks

```hflow
Clock divider | div_cnt, makes tick -tick-> Decode and execute | one opcode per tick -done or stall-> State registers | pc, x, y, OSR, ISR, dly -next pc-> Fetch-ahead mux | fetch_pc to SRAM | you
TX FIFO | 4 x 16, from host -autopull, pull-> OSR | shift out -bits-> Pin-write unit | rotate and mask -pins_out, pins_dir-> Pin crossbar | at the top level
pins_in | synchronised -in-> ISR | shift in -autopush, push-> RX FIFO | 4 x 16, to host
Side-set unit | rotate and mask -every try-> pins_out_r or pins_dir | side-set pins
TIMER | clocks since MARK -read by IN-> CRC unit | 1 bit per clock -read by IN, MOV-> Event detector | ev_pin edge, jumps to ev_pc | hw
```

Everything that decides "what happens this tick" is one large combinational block (`always @*`): it decodes the instruction, computes every next value (`nx_pc`, `nx_x`, `nx_osr`, ...) and a single bit `done` that says whether the instruction can finish now. One clocked block then stores those values. There is no pipeline: an instruction is decoded and completed in the same clock, which is what makes the timing exact and simple to reason about.

The main internal signals:

| Signal | Meaning |
|---|---|
| `tick` | `enable` and `div_cnt == clkdiv`: this clock is an engine step |
| `exec` | `tick`, no delay pending (`dly == 0`), not `restart`, not `ev_fire`: try the instruction |
| `done` | the instruction can finish this try (computed per opcode) |
| `do_ins` | `exec && done`: the instruction completes at this clock edge |
| `stall_q` | registered: the last try did not finish (the STATUS "stalled" bit) |
| `ev_fire` | the pin-event condition: jump to `ev_pc` at this edge |

## 4. The tick: clock divider

### What

The engine does not run an instruction every clock. A 16-bit counter `div_cnt` counts system clocks; when it equals `CLKDIV`, that clock is a **tick** and the counter goes back to 0. So a tick happens every `CLKDIV + 1` clocks: `CLKDIV = 0` means every clock, `CLKDIV = 3` every 4 clocks. All instruction timing is counted in ticks, so changing one register changes the speed of a whole protocol without touching the program.

### How (circuit)

The counter is a register with a two-input multiplexer in front of it: if the counter equals CLKDIV the next value is 0, otherwise it is the counter plus 1. The same comparison, ANDed with `enable`, is the `tick` signal.

```schemdraw
def box(cx, cy, w, h, text, fs=10):
    p = [elm.IcPin(name='', side='left', anchorname='L'), elm.IcPin(name='', side='right', anchorname='R')]
    return d.add(elm.Ic(pins=p, size=(w, h), leadlen=0).right().at((cx, cy)).anchor('center').label(text, 'center', fontsize=fs))
reg = box(4.5, 0, 2.0, 1.4, 'div_cnt\n16 flops')
cmp = box(8.5, 0, 2.0, 1.4, 'equal to\nCLKDIV ?')
inc = box(5.5, -2.4, 1.2, 0.9, '+ 1')
mux = d.add(elm.Multiplexer(pins=[elm.IcPin(name='', side='left', anchorname='I0'), elm.IcPin(name='', side='left', anchorname='I1'), elm.IcPin(name='', side='right', anchorname='Y'), elm.IcPin(name='', side='top', anchorname='S')], size=(1.2, 2.0), leadlen=0.4).right().at((1.0, -1.0)))
d.add(elm.Line().at(mux.Y).to(reg.L))
d.add(elm.Line().at(reg.R).to(cmp.L))
d.add(elm.Dot().at((6.4, 0)))
d.add(elm.Line().at((6.4, 0)).to((6.4, -2.4)))
d.add(elm.Line().at((6.4, -2.4)).to(inc.R))
d.add(elm.Line().at(inc.L).to((0.2, -2.4)))
d.add(elm.Line().at((0.2, -2.4)).toy(mux.I0))
d.add(elm.Line().at((0.2, mux.I0[1])).to(mux.I0))
d.add(elm.Line().at(mux.I1).left(0.8).label('0', 'left'))
d.add(elm.Line().at(cmp.R).right(0.6))
d.add(elm.Dot())
g = d.add(logic.And(inputs=2).right().anchor('in1'))
d.add(elm.Line().at(g.in2).left(0.3))
d.add(elm.Line().down(1.0))
d.add(elm.Dot(open=True).label('enable', 'bottom'))
d.add(elm.Line().at(g.out).right(0.8).label('tick', 'right'))
d.add(elm.Line().at((10.1, 0)).toy(1.6))
d.add(elm.Line().at((10.1, 1.6)).tox(mux.S))
d.add(elm.Line().at((mux.S[0], 1.6)).to(mux.S).label('select', 'right', fontsize=9))
```

When the select line is 1 (counter equals CLKDIV) the multiplexer picks the constant 0 (upper input); otherwise it picks counter + 1. The full RTL (`div_n`) has three more cases in front of this, in priority order:

| Case | Next `div_cnt` | Why |
|---|---|---|
| `restart` | `clkdiv` | the first instruction runs on the very next clock (issue I4, below) |
| `!enable` | unchanged | a stopped engine freezes its phase |
| `rx_resync` (clock recovery) | `clkdiv >> 1` | the next tick lands in the middle of the bit (06 Line coder) |
| `ev_fire` | `clkdiv` | after a pin event the vector code runs on the next clock |
| otherwise | 0 if equal to `clkdiv`, else + 1 | the normal divider |

### Waveform: CLKDIV = 2 and restart

From `tb/03_engine/logs/test_wrap_restart_clkdiv_s1_wave.txt`, log cycles 8 to 20 (shown as 0 to 12). The program is `ldi x, 0` followed by a two-instruction loop `set pins, 1` / `set pins, 0` closed by `.wrap` (no jump instruction), with `CLKDIV = 2`. In cycle 0 the host pulses `restart`; in cycle 1 the first instruction (`ldi`, word 0x8000) already completes and `pc` becomes 1; from then on an instruction completes every 3 clocks (cycles 4, 7, 10), and pin 1 toggles every 3 clocks. The `tick` row marks the clock edges at which an instruction completed (it is derived from the `pc` changes, not a logged signal).

```wave
clk         | ppppppppppppp
restart     | 1000000000000
enable      | 0111111111111
tick        | 0100100100100
pc          | ==..=..=..=.. | 00 01 02 01 02
instr       | ==..=..=..=.. | 8000 7001 7000 7001 7000
pin 1       | 0000111000111
```

### Why this way

| Option | Cost or problem |
|---|---|
| One instruction every clock, no divider; slow protocols use delay loops | A UART at 115200 baud and 50 MHz needs 434 clocks per bit: loops of nested counters in every program, using X and Y that the protocol needs for data. |
| An 8-bit divider | Measured 957 um^2 smaller per engine (ablation `clkdiv_8bit`, 65,604 against 66,561 um^2 in `results/synth/ablation/results.txt`), but the slowest tick would be clk / 256 = 195 kHz at 50 MHz. A UART receiver that samples 8 times per bit (CLKDIV 53 at 115200 baud) could not go below about 24 kbaud, so 9600 baud (CLKDIV 650) would not fit. |
| **16-bit divider (chosen)** | Ticks from 50 MHz down to 763 Hz. Every common UART, I2C (100 kHz and 400 kHz) and SPI rate fits with a plain CLKDIV value. |
| Fractional divider (integer plus fraction) | Better long-term average rate, but a tick that moves by one clock from bit to bit (jitter). Receivers re-align on every start bit or edge, and the 0.5 % error of an integer divider at 115200 baud is far inside the UART tolerance, so the extra adder was not worth it. |

### Issue I4: the first instruction after restart came a whole divider period late

Restart used to clear `div_cnt` to 0, so the first tick came `CLKDIV + 1` clocks after the restart. At 115200 baud (`CLKDIV = 53`) the UART receiver's first instruction ("wait for an idle line") ran 54 clocks late, after a start bit had already begun, and the receiver locked on in the middle of a byte (`tb/06_system` `test_uart_rx`). The fix is the first row of the table above: restart **preloads** the counter with CLKDIV, so `div_cnt == clkdiv` on the next clock and the first instruction always runs 1 clock after restart, at every speed. The waveform above shows exactly that: restart in cycle 0, `ldi` done in cycle 1 even though CLKDIV is 2. The same preload is used after a pin event. Lesson from the issue log: whenever a counter gates the first action after a start event, check that first latency at the slowest setting.

## 5. Fetching from a synchronous SRAM without losing a clock (fetch-ahead)

### What

The program memory is an IHP SRAM macro (`RM_IHPSG13_1P_256x16_c2_bm_bist`, wrapped by `src/pemu_imem.v`). It is **synchronous**: the address is captured at a clock edge and the data word appears after that edge. A simple processor that sends `pc` as the address would get the instruction for `pc` one clock too late, so it would need two clocks per instruction or an extra pipeline stage.

### How

The engine sends the SRAM the PC it **will have after the coming clock edge**:

```
fetch_pc = restart ? start_pc : (ev_fire ? ev_pc : ((exec && done) ? nx_pc : pc));
```

At the edge where an instruction completes, `pc` becomes `nx_pc` and, at the same edge, the SRAM captures `nx_pc` as its address. So right after the edge, the SRAM output `instr` already holds the word at the new `pc`. If no instruction completes (no tick, a delay, or a stall), the address is the current `pc` and the SRAM simply reads the same word again. Restart and the event vector put their target address on `fetch_pc` the same way.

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
def jog(a, b):
    xm = (a[0] + b[0]) / 2
    d.add(elm.Line().at(a).tox(xm))
    d.add(elm.Line().toy(b[1]))
    d.add(elm.Line().to(b))
m1 = mux2(0, 0, 'exec and done')
d.add(elm.Line().at(m1.I0).left(0.8).label('pc', 'left'))
d.add(elm.Line().at(m1.I1).left(0.8).label('nx_pc', 'left'))
m2 = mux2(4.0, 0, 'ev_fire')
jog(m1.Y, m2.I0)
d.add(elm.Line().at(m2.I1).left(1.2).label('ev_pc', 'left'))
m3 = mux2(8.0, 0, 'restart')
jog(m2.Y, m3.I0)
d.add(elm.Line().at(m3.I1).left(1.2).label('start_pc', 'left'))
s = box(12.0, m3.Y[1], 1.8, 1.6, 'SRAM\n256 x 16\n(registered)')
d.add(elm.Line().at(m3.Y).to(s.L).label('fetch_pc', 'top', fontsize=9))
d.add(elm.Arrow().at(s.R).right(1.6).label('instr', 'top', fontsize=9))
```

Each multiplexer passes its upper input when its select is 1. The last multiplexer (restart) has the highest priority, which matches the priority of the clocked block (restart, then event, then normal execution).

### Waveform

The waveform in section 4 already shows it: in every cycle where `pc` changes, `instr` changes in the same cycle to the word at the new address (pc 01 holds 0x7001 `set pins, 1`, pc 02 holds 0x7000 `set pins, 0`). There is never a cycle where `pc` is new but `instr` is old. The same holds with `CLKDIV = 0`: in `test_crc16_usb_s1_wave.txt` the engine completes instructions on consecutive clocks (cycles 13, 14, 15: pc 01, 02, 03 with instr 0x8008, 0x30c7, 0x0082).

### Why this way

| Option | Cost or problem |
|---|---|
| v1: one flip-flop memory shared by four engines with four read ports | Measured 463,600 um^2 for the whole design; the memory and its four 64:1 read multiplexers were the largest single cost, and 64 words shared by four engines were too few (the I2C controller alone is 44 words). See 02 Design decisions, D4. |
| SRAM with an extra fetch stage | Every taken jump would need a bubble (one lost tick) or a branch predictor; instruction timing would depend on jumps, which breaks "every instruction is exactly one tick" at `CLKDIV = 0`. |
| SRAM read on the opposite clock edge | Half a clock for the SRAM access plus decode; a much harder timing constraint and a second clock phase in the flow. |
| **Address = next PC (chosen)** | No new state, no change to the instruction set, one instruction per clock at `CLKDIV = 0`. Whole design 339,800 um^2 including four SRAM macros (27 % smaller than v1 with four times the program memory). |

The cost is one long combinational path inside a clock: SRAM output, then decode, then `nx_pc`, then the fetch multiplexers, then the SRAM address setup time. This path is checked by static timing in the Tiny Tapeout flow (14 PPA and physical design). The SRAM has one port, so the host may load or read an engine's program only while that engine is stopped; the top level switches the SRAM address from `fetch_pc` to the host address in that case.

## 6. Execute and the stall model

### What

On each tick the engine **tries** the instruction at `pc`. Some instructions can always finish (JMP, LDI, MARK, SET to X). Others depend on the outside world: a WAIT for a pin, a PULL from a FIFO that may be empty, an OUT that needs the CRC unit while it is still busy. If the instruction cannot finish, the engine **stalls**: nothing changes except the side-set pins, and it tries again on the next tick. There is no partial execution and no state to undo.

### How (state machine)

```flow
box: WAIT FOR TICK | div_cnt counts clocks; nothing else happens | hw
arrow: tick (div_cnt == CLKDIV and enable)
box: DELAY PENDING? | dly != 0: dly = dly - 1, no instruction, no side-set
arrow: dly == 0
box: TRY THE INSTRUCTION | apply side-set; compute done and every next value | you
row: DONE | commit pc, x, y, OSR, ISR, pins, pins_dir; dly = delay field | ok ;; STALL | only side-set changes; stall_q = 1; try again next tick | bad
back: both paths return to WAIT FOR TICK
```

In the RTL, the clocked block does exactly this on a tick: if `dly != 0` it counts down; otherwise it always writes `pins_out_r` (side-set and instruction pin writes), sets `stall_q = !done`, and only if `done` writes `pc`, `x`, `y`, `osr`, `isr`, their counts, the pin directions and the delay counter. The FIFO pops and pushes, IRQ set and clear, CRC loads and TIMER restart are combinational requests that are only raised in the "done" branch of each opcode, so a stalled instruction cannot pop, push or set anything by accident.

**What makes an instruction stall:**

| Instruction | Stalls while |
|---|---|
| `WAIT` | the pin, edge or IRQ flag condition is not true |
| `IN` | the CRC unit is busy and this IN feeds or reads the CRC; or autopush would push into a full RX FIFO; or (line coder) not enough decoded bits have arrived |
| `OUT` | autopull is due and the TX FIFO is empty; or the CRC unit is busy and this OUT feeds it; or (line coder) the serializer has no room |
| `PUSH block` / `PULL block` | RX FIFO full / TX FIFO empty |
| `MOV` | it reads or writes CRC while the CRC unit is busy; or it writes the coder pin while coded bits are still leaving |
| `SET pins` | (line coder on) coded bits are still leaving |
| `IRQ wait` | the flag it set has not been cleared yet (section 10) |

Non-blocking `PUSH` and `PULL` never stall; what they do with a full or empty FIFO (including the underrun rule from issue I5) is in 04 Shift registers and FIFOs.

### Waveform: a stall and its release

From `test_crc16_usb_s1_wave.txt`, cycles 13 to 33 (shown as 0 to 20), `CLKDIV = 0`. The loop is `out null, 8` (pc 02, feeds 8 bits to the CRC) and `jmp x-- b` (pc 03). In cycle 2 the OUT completes and loads 8 bits into the CRC unit (`crc_n` = 8). In cycle 3 the JMP runs while the CRC unit works. From cycle 4 the next OUT is tried every clock but stalls (`stall` = 1) because the CRC unit is still busy; in cycle 11, the clock after `crc_n` reached 0, it completes. The CRC values themselves are explained in 05 CRC unit.

```wave
clk         | ppppppppppppppppppppp
pc          | ====.......==.......= | 01 02 03 02 03 02 03
stall       | 000011111110011111110
crc_n       | =.=================== | 0 8 7 6 5 4 3 2 1 0 8 7 6 5 4 3 2 1 0 8
```

Note `stall` is the registered `stall_q`: after each clock edge it shows the result of the try made at that edge, 1 after a failed try and 0 after the try that completes.

### Why this way

| Option | Cost or problem |
|---|---|
| Interrupts or status polling ("is the FIFO empty?" in a loop) | Each check is several instructions; the reaction time depends on where the loop is, so timing is no longer exact. |
| Exceptions (an error when a FIFO is empty) | The program must recover; protocols simply want to wait. |
| **Stall and retry on the next tick (chosen)** | No state to undo, so the logic is only a `done` bit per opcode. The program resumes on a tick boundary, so bit timing after a stall is as exact as before. Back-pressure from the host (full RX, empty TX) slows the protocol down instead of losing data. |

Side-set is applied on every try, including stalled ones. This is deliberate: a program can hold a clock pin at a level while it waits, for example `wait 1 pin 3 side 0`. The planted bug `BUG_SIDE_ONLY_ON_DONE` (side-set written only when the instruction completes) is caught by `test_random` (first mismatch: cycle 530, `pins_out_r` got 0x0 expected 0x40).

## 7. Delay and side-set: one 3-bit field, split per engine

### What

Every instruction has a 3-bit `DS` field (bits 11 to 9). **Side-set** means "while executing this instruction, also drive these pins to these values", for example the SPI clock pin. **Delay** means "after this instruction completes, wait this many extra ticks". The engine's `SIDE_COUNT` (0 to 3) says how many of the 3 bits are side-set bits; the rest are delay:

```
side_val  = ds >> (3 - side_count);     // the top SIDE_COUNT bits
dly_field = ds & (3'b111 >> side_count); // the remaining low bits
```

| SIDE_COUNT | Side-set bits | Delay bits | Delay range |
|---|---|---|---|
| 0 | none | `ds[2:0]` | 0 to 7 ticks |
| 1 | `ds[2]` | `ds[1:0]` | 0 to 3 ticks |
| 2 | `ds[2:1]` | `ds[0]` | 0 or 1 tick |
| 3 | `ds[2:0]` | none | 0 |

The side-set value is written by a second rotate-and-mask unit (section 8) into `pins_out` at `SIDE_BASE`, or into `pins_dir` when `SIDE_DIR = 1` (open-drain clocks such as I2C SCL, where pulling low means "direction = output, value = 0"). If an instruction writes the same pin, the instruction wins.

A delay is counted in **ticks**, by the `dly` register. While `dly != 0` the engine executes nothing (`exec` is false) and side-set is not re-applied; the pins simply hold. So an instruction with delay d takes exactly `(1 + d) x (CLKDIV + 1)` clocks.

### Waveform: SPI-style clock with side-set and delay

From `test_side_set_delay_s1_wave.txt`, log cycles 9 to 24 (shown as 0 to 15). `SIDE_COUNT = 1`, side-set on pin 5 (SCK), OUT on pin 4 (data), MSB first, the host has pushed 0x00C3:

```
ldi x, 7         side 0
bit:
out pins, 1      side 0 [1]     ; word 0x3200: DS = 001 (side 0, delay 1)
jmp x-- bit      side 1 [1]     ; word 0x0a81: DS = 101 (side 1, delay 1)
```

Cycle 0 is the restart. In cycle 2 the OUT completes: data = 1 (the MSB of 0xC3), SCK = 0, and `dly` = 1. Cycle 3 is the delay tick. In cycle 4 the JMP completes: SCK rises, X counts down, `dly` = 1 again. So every half period of SCK is exactly 2 ticks and the data bit is stable for a whole SCK high phase. The test checks 8 rising edges, all 4 clocks apart.

```wave
clk         | pppppppppppppppp
pc          | ===.=.=.=.=.=.=. | 00 01 02 01 02 01 02 01 02
dly         | 0010101010101010
SCK pin 5   | 0000110011001100
data pin 4  | 0011111111000000
x           | ==..=...=...=... | 0000 0007 0006 0005 0004
```

### Why this way

| Option | Cost or problem |
|---|---|
| Separate delay and side-set fields | 6 or more extra bits per instruction: a 22- or 24-bit word, a wider SRAM, or fewer opcode bits. |
| No side-set (use a SET for each clock edge) | An SPI bit would need at least 4 instructions instead of 2; the maximum bit rate halves and programs grow. Measured cost of side-set: 2,005 um^2 per engine (ablation `no_side_set`, 64,556 against 66,561 um^2). |
| Fixed split | SPI wants clock bits, a UART wants long delays. A per-engine split lets each program choose (02 Design decisions, D3). |
| **3-bit field, split by SIDE_COUNT (chosen)** | One field, two uses, configured once per engine. |

The planted bug `BUG_DELAY_EXTRA` (one tick too long) is caught by `test_side_set_delay`, `test_event_vector` and `test_random` (first mismatch: cycle 6, `dly` got 2 expected 1).

## 8. The shared pin-write unit (rotate and mask)

### What

Six instruction forms write pins or pin directions: `OUT pins`, `OUT pindirs`, `MOV pins`, `MOV pindirs`, `SET pins`, `SET pindirs`. Each writes n bits of a value into a 16-bit vector starting at a base pin, wrapping from pin 15 to pin 0. Example: `SET_BASE = 14`, `SET_COUNT = 3`, value 0b101: pin 14 = 1, pin 15 = 0, pin 0 = 1.

### How (circuit)

```
m      = rotl16(lowmask(n), base);                  // n ones, moved to the base pin
result = (vec & ~m) | (rotl16(val, base) & m);      // keep the other pins, insert the new bits
```

For the example: `lowmask(3)` = 0x0007, rotated left by 14 gives m = 0xC001 (pins 14, 15, 0). The value 0b101 rotated by 14 is 0x4001. The result keeps every pin outside m and takes pins 14, 15 and 0 from 0x4001: 1, 0, 1.

**How the two helpers are built in gates.** `lowmask(n)` is written as a thermometer code: bit k is simply `n > k`, sixteen small comparators side by side. The textbook form `(1 << n) - 1` would build a shifter and a 16-bit subtractor in series. `rotl16(v, s)` takes the upper half of `{v, v} << s`: one shifter and no `16 - s` subtractor in front of its select lines. Both forms give identical results (proven with a formal equivalence check, see 14 PPA and physical design, section 10); the new forms are shallower, and this unit sits on the slow-corner critical paths into `pins_out_r` and the pin directions.

```schemdraw
def box(cx, cy, w, h, text, fs=10):
    p = [elm.IcPin(name='', side='left', anchorname='L'), elm.IcPin(name='', side='right', anchorname='R')]
    return d.add(elm.Ic(pins=p, size=(w, h), leadlen=0).right().at((cx, cy)).anchor('center').label(text, 'center', fontsize=fs))
lm = box(2.0, 2.0, 1.8, 1.0, 'n ones\n(lowmask)')
d.add(elm.Line().at(lm.L).left(0.8).label('n', 'left'))
r1 = box(5.2, 2.0, 1.8, 1.0, 'rotate left\nby base')
d.add(elm.Line().at(lm.R).to(r1.L))
a1 = d.add(logic.And(inputs=2).right().at((8.6, 0.25)).anchor('in1'))
r2 = box(5.2, a1.in2[1], 1.8, 1.0, 'rotate left\nby base')
d.add(elm.Line().at(r2.L).left(3.9).label('val', 'left'))
d.add(elm.Line().at(r2.R).to(a1.in2))
d.add(elm.Line().at(r1.R).right(1.0).label('m', 'top'))
d.add(elm.Dot())
d.add(elm.Line().toy(a1.in1))
d.add(elm.Line().to(a1.in1))
a2 = d.add(logic.And(inputs=2, inputnots=[2]).right().at((8.6, 2.6)).anchor('in2'))
d.add(elm.Line().at((7.1, 2.0)).toy(a2.in2))
d.add(elm.Line().to(a2.in2))
d.add(elm.Line().at(a2.in1).left(4.0).label('vec (old pins)', 'left'))
o = d.add(logic.Or(inputs=2).right().at((11.6, 1.6)).anchor('in1'))
d.add(elm.Line().at(a2.out).tox(o.in1[0] - 0.4))
d.add(elm.Line().toy(o.in1))
d.add(elm.Line().to(o.in1))
d.add(elm.Line().at(a1.out).tox(o.in2[0] - 0.4))
d.add(elm.Line().toy(o.in2))
d.add(elm.Line().to(o.in2))
d.add(elm.Line().at(o.out).right(0.8).label('new pins', 'right'))
```

Each gate in the drawing stands for 16 gates (one per pin), and each "rotate left" box is a 16-bit barrel rotator (4 stages of 2:1 multiplexers). The execute block does not compute this per opcode. Instead each opcode only fills four request signals, `pw_en`, `pw_dir` (pins or directions), `pw_val`, `pw_base` and `pw_n`, and one instance after the opcode `case` performs the write:

| Instruction | `pw_val` | `pw_base` | `pw_n` |
|---|---|---|---|
| `OUT pins` / `OUT pindirs` | the n bits shifted out | `OUT_BASE` | n from the instruction (1 to 16) |
| `MOV pins` / `MOV pindirs` | the source value (after invert or reverse) | `OUT_BASE` | `OUT_COUNT` |
| `SET pins` / `SET pindirs` | the 6-bit constant | `SET_BASE` | `SET_COUNT` |

Side-set uses a second instance of the same function (`side_res`), applied first, so the instruction write lands on top of it.

### Why this way

Only one instruction executes per tick, so a per-instruction copy of this network would never be used twice at once. The first version (v1) had seven copies, one in each instruction case; replacing them with one shared unit for instructions and one for side-set was part of the measured reduction from 463,600 to 339,800 um^2 for the whole design (02 Design decisions, D5; the share of that reduction due to this change alone was not measured separately). Being able to put each function at any pin also has a measurable price: tying all pin bases to 0 would save 6,362 um^2 per engine (ablation `fixed_pin_bases`), but then two engines could not use different pins, and a program could not be moved to other pins without being rewritten, so the flexibility is kept.

## 9. Shared shift datapath (a PPA decision)

OUT and IN are never executed in the same tick either, so they share their shifters. Before this change, OUT had a left shifter and a right shifter for the OSR, IN had its own left and right shifters for the ISR, OUT had a third shifter to put MSB-first bits in wire order, and autopush and `PUSH` each had a right-justification shifter. Now there is one 32-bit left funnel shifter, one 32-bit right funnel shifter, a free wire reversal, and one justification shifter, all computed once per tick in the "shared datapath" block in front of the opcode `case`. Measured with the same area-oriented ABC script (`+strash;dch;map,-a;topo;dnsize`, IHP sg13cmos5l typical library), the engine went from **68,295 to 66,561 um^2** (`results/synth/engine_area_baseline.txt`, `results/synth/engine_area_shared_v1.txt`), 1,734 um^2 or 2.5 % per engine, about 6,900 um^2 for four engines. Behaviour is unchanged: the lock-step regression against the reference model passed on the new RTL. The diagram and the exact sharing are in 04 Shift registers and FIFOs, section 6.

## 10. TIMER and MARK

### What

`TIMER` is a 16-bit counter of system clocks (not ticks) while the engine is enabled. `MARK` restarts it. `IN timer, 16` (or `MOV x, timer`) reads it. So a program can measure how long something took, exactly, at the full clock resolution, even when it ticks slowly. Example from `test_wait_irq_timer`:

```
wait 1 edge 0     ; rising edge on the input pin
mark
wait 0 edge 0     ; falling edge
in timer, 16      ; ISR = pulse width in clocks
push
```

A 30-clock pulse reads exactly 30 (0x001e).

### How

```
if (enable) begin
  if (mark)                    timer <= 16'd1;   // clocks elapsed since MARK
  else if (timer != 16'hFFFF)  timer <= timer + 16'd1;
end
```

With `TMR_TICK` (START bit 14) the counter counts ticks instead of clocks. The clock count is the finer ruler; the tick count reaches further, 65,535 ticks, which infrared marks of 9 ms and more need.

The counter stops at 0xFFFF (it does not wrap), so a long timeout reads as "at least 65,535 clocks" instead of a small wrong number. `UART auto-baud` (`tb/06_system` `test_uart_autobaud`) uses this to measure a start bit and compute CLKDIV.

### Issue I1: why MARK loads 1, not 0

MARK first cleared the timer to 0. The timer is then 0 during the clock after MARK, so an IN executed k clocks after MARK read k - 1: the 30-clock pulse read 29. The RTL and the reference model agreed with each other (both were written from the same sentence of the spec), so only the hand-computed expected width in `test_wait_irq_timer` caught it. Loading 1 makes TIMER equal to "clocks elapsed since the MARK instruction". In the log: the rising edge is seen at cycle 22, MARK completes at cycle 23 (timer = 1 after that edge), the falling edge is seen at cycle 52, and the IN at cycle 53 reads the value before its edge: 1 + (52 - 23) = 30. The measurement framed by two identical waits returns the true width.

### Why this way

A PIO-style design has no timer; a program counts with a loop, which costs a register and gives a resolution of several ticks. A timer that counts ticks would lose resolution at slow tick rates. A 16-bit clock counter read by one instruction gives exact pulse widths for auto-baud, PWM capture, IR remote decoding and sensor protocols (02 Design decisions, D10).

## 11. IRQ flags and the IRQ WAIT handshake

### What

Eight IRQ flags are shared by the four engines and the host. They are how engines synchronise with each other and with the host: one engine sets a flag, another waits for it. The flags live in one 8-bit register at the top level (`project.v`); each engine only outputs `irq_set` and `irq_clr` request bits for the current clock, and the register applies `irq = (irq & ~all_clr) | all_set`, ORing the requests of all four engines and the host's IRQ register write.

| Instruction | Effect |
|---|---|
| `irq set n` | set flag n |
| `irq clear n` | clear flag n |
| `irq wait n` | set flag n, then stall until someone clears it |
| `wait 1 irq n` | stall until flag n is 1, and clear it as the wait finishes |
| `wait 0 irq n` | stall until flag n is 0 |

### How: `irq wait` is a two-step handshake

`irq wait` needs to remember that it has already set its flag, otherwise on the next try it would see the flag set (by itself) and either wait forever or set it again after someone cleared it. The engine has one flop, `irq_waiting`:

```flow
box: FIRST TRY (irq_waiting = 0) | raise irq_set[n]; irq_waiting = 1; stall
arrow: next tick
box: LATER TRIES (irq_waiting = 1) | flag n still 1: stall
arrow: flag n is 0 (cleared by the host or another engine)
box: DONE | irq_waiting = 0; pc advances | ok
```

`wait 1 irq n` is the other side of the handshake: it consumes the flag, so "engine A sets, engine B waits and clears" works as a one-shot event with no extra instruction. Restart and a pin event clear `irq_waiting`.

### Waveform

From `test_wait_irq_timer_s1_wave.txt`, log cycles 48 to 71 (shown as 0 to 23). The input pulse ends in cycle 4 (the WAIT for the falling edge completes, pc 03); in cycle 5 `in timer, 16` loads 0x001e (30) into the ISR; in cycle 6 it is pushed (RX count 1). In cycle 7 `irq wait 3` sets flag 3 (IRQ = 0x08) and stalls. The host clears the flag in cycle 14; in cycle 15 the IRQ WAIT completes. `wait 1 irq 4` then stalls until the host sets flag 4 (IRQ = 0x10) in cycle 20; in cycle 21 the wait completes and the same edge clears the flag. Then `ldi x, 77` and `mov isr, x` (0x004d).

```wave
clk         | pppppppppppppppppppppppp
pin 9       | 111100000000000000000000
pc          | =...===........=.....=== | 02 03 04 05 06 07 08 09
stall       | 111100011111111011111000
isr         | =....==................= | 0000 001e 0000 004d
irq         | =......=......=.....==.. | 00 08 00 10 00
rx count    | =.....=................. | 0 1
```

### Why this way

Shared flags with set, clear and wait are the cheapest way to synchronise engines: 8 flops for the whole chip. A mailbox or a message FIFO between engines would cost far more and is not needed, because data already flows through the host FIFOs. The planted bug `BUG_IRQ_WAIT_NO_CLEAR` (`wait 1 irq` does not consume the flag) is caught by `test_wait_irq_timer` and `test_random` (first mismatch: cycle 64, `irq` got 0x10 expected 0x0).

## 12. The pin-event vector

### What

Target-role protocols must react when the outside controller ends a transaction at any moment, for example SPI chip-select rising in the middle of a byte, a USB bus reset, a UART break, JTAG TRST. A program cannot wait for two things at once (the next clock edge and chip-select). Each engine can therefore name one pin (`ev_pin`) and a level (`ev_pol`); when that pin **changes to** that level, the engine jumps to `ev_pc` from any state: a stalled WAIT, a delay, a stall on a FIFO. Partial input bits are dropped; X, Y, the OSR and both FIFOs are kept. This feature was added after verification found that an SPI target program got stuck waiting for a clock edge that never came (issue I5 and 02 Design decisions, D11).

### How

```
ev_fire = enable && ev_en && ev_arm && ev_hit;
```

`EV_SRC` selects what `ev_hit` means:

| `EV_SRC` | Event | Typical use |
|---|---|---|
| 0 | pin `EV_PIN` changes to `EV_POL`: `(pins_in[ev_pin] == ev_pol) && (ev_last != ev_pol)` | chip select, start of a packet |
| 1 | time-out: the timer has reached Y, and Y is not 0 | no answer from the other device |
| 2 | the receive coder saw a stuffed bit with the wrong value | HDLC flag and abort, CAN error frame; the bit timing runs on, so the bits after it are sampled at the right place |
| 3 | 0 or 1, whichever comes first | wait for an edge, but not for ever |

The time-out compare goes through a flip-flop (`tmo_q`), so the 16-bit comparison is not part of the longest path; it fires one clock after the timer reaches Y.

`ev_last` is the event pin's level at the previous **clock** (not tick), so the event is an edge detector that works at full clock rate, independent of CLKDIV. `ev_fire` takes priority over normal execution (`exec` is false when it is high). At that edge the clocked block does something like a restart that keeps the data:

| Reset by the event | Kept |
|---|---|
| `pc = ev_pc`, `dly = 0`, ISR and its count, `irq_waiting`, `stall_q`, both line coders, divider preloaded (next instruction on the next clock) | X, Y, OSR and its count, TX and RX FIFOs, pins, TIMER (keeps counting), CRC (keeps stepping) |

The vector is **one-shot**: `ev_arm` is cleared when it fires, and the vector code re-arms it with `set event, 1`. Restart arms it. This prevents an event from firing again inside its own handler, and lets a program choose when it is ready for the next one.

### Waveform

From `test_event_vector_s1_wave.txt`, log cycles 22 to 45 (shown as 0 to 23). The program has taken 3 partial input bits (ISR count 3) and is stalled on `wait 1 pin 0` at pc 02, a pin that never rises. In cycle 3 pin 5 rises: in the same cycle `pc` is 03 (the vector), and the ISR count is 0. The vector re-arms, pushes X (42, kept), and runs `nop [7]`, a 7-tick delay (cycles 7 to 14) and a second one. Pin 5 stays high for 9 cycles but fires only once (edge, not level). In cycle 20 it rises again while the second delay still has 3 ticks to go: the delay is abandoned and the vector runs again; the second push (cycle 23) again contains 42.

```wave
clk         | pppppppppppppppppppppppp
pin 5       | 000111111111000000001111
pc          | =..=====.......=....==== | 02 03 04 05 06 07 08 03 04 05 06
dly         | =......==============... | 0 7 6 5 4 3 2 1 0 7 6 5 4 3 0
isr count   | =..=.................... | 3 0
rx count    | =.....=................= | 0 1 2
```

### Why this way

| Option | Cost or problem |
|---|---|
| Polling chip-select in the bit loop | One conditional jump tests one pin; testing two needs extra instructions per bit, which slows every protocol that uses it. |
| Interrupts with a saved context | More state (saved PC, registers); a protocol engine does not need to resume after an abort, it needs to resynchronise. |
| **Jump to a vector, keep data, one-shot (chosen)** | Measured cost 1,868 um^2 per engine (ablation `no_event`: 64,693 against 66,561 um^2): one configuration register and a few gates. |

The planted bugs prove each property: `BUG_EVENT_LEVEL` (level instead of edge) is caught by `test_event_vector` (first mismatch: cycle 22, `pc` got 0x3 expected 0x5); `BUG_EVENT_NO_ONESHOT` (never disarms) is caught by `test_event_vector`, `test_coder_usb_rx` and `test_random`.

## 13. Restart

`restart` (CMD register, one clock) puts the engine in a known starting state without a chip reset:

| Set by restart | Value |
|---|---|
| `pc` | `START` (and `fetch_pc = start_pc`, so the first instruction word is ready on the next clock) |
| X, Y, ISR, ISR count, delay, TIMER, IRQ waiting, stall | 0 |
| OSR count | 16 (OSR empty, so the first OUT with autopull refills) |
| divider | preloaded with CLKDIV: first instruction on the next clock (I4) |
| pin directions | `OWN`: owned pins become outputs, so push-pull programs need no setup instruction |
| `last_pins`, `ev_last` | the current pins, so no false edge is seen right after restart |
| `ev_arm` | 1 (event vector armed) |
| line coders | emptied; the coder line level is taken from the current pin value |

With `REL_START` (OUTCFG bit 10) restart sets the pin directions to 0 instead of `OWN`. An open-drain bus that is already in use then sees no false START.

Restart **keeps** the pin output values (`pins_out_r`) and the CRC register, so a line does not glitch when an engine is restarted, and FIFOs are only emptied if the host also sets the FIFO-clear bit in the same CMD write. Restart has the highest priority in the clocked block (even over `enable` and the event vector). The waveform in section 4 shows restart followed by the first instruction one clock later. The planted bug `BUG_WRAP_IGNORED` (the free `.wrap` loop is ignored) is caught by `test_wrap_restart_clkdiv` and `test_random` (first mismatch: cycle 10, `pc` got 0x3 expected 0x1).

## 14. Clock-gate groups

The engine's registers are split into groups that each change only under a known condition. Each group has its own latch-based clock gate (`pemu_cg`, the IHP cell `sg13cmos5l_lgcp_1`), and its clock runs only in cycles where that condition holds.

| Group | Flip-flops per engine | Clock enable | Open on UART TX (engine 0, measured) |
|---|---|---|---|
| Instruction registers (PC, X, Y, OSR, ISR, delay, pins, directions, IRQ wait, stall) | 133 | reset, restart, event, tick | 3.4% of cycles |
| Timer and divider | 38 | reset, restart, engine enabled | 86% |
| CRC unit | 53 | reset, restart, tick, CRC load, CRC busy | |
| Transmit line coder | 30 | reset, restart, event, coder on, pending raw write, line level change | |
| Receive line coder | 26 | reset, restart, event, receive decoding on | |
| Packet-buffer pointer | 9 | reset, restart, MEM instruction, pointer moved in the last two clocks | |
| Event state, synchronizer copies | not gated | every clock | |

Each enable is exactly the set of conditions under which the group's next state can differ from its present state, so the gated engine behaves like the ungated one. Under the define `CG_AS_ENABLE` each gate becomes an ordinary enable (`if (en)`), which is how the equivalence proof compares the two (11). The groups are coarse on purpose: a gate per register would cost more in clock-tree buffers than it saves (14). Per-protocol savings by group are in 18. The timer group is the one that stays open most of the time, and it is the first candidate for finer gating.

## 15. Memory pointer and read timing

The MEM instructions (02) use an 8-bit pointer `bptr`, for the partner's memory and for the engine's own, and these flags:

| State | Meaning |
|---|---|
| `buf_act` | a MEM instruction has been tried since restart, so the engine asks the top level for its partner's memory |
| `bmoved`, `bmoved2` | the pointer changed one or two clocks ago, so the buffered word is not yet the word at the pointer |
| `mbusy` | the own memory was used for data in the previous clock: the word on its output is data, do not run it |
| `mread` | ... and it was a read: put that word in the OSR |

A `mem read` completes when the top level reports the partner memory lent for the last two clocks (`buf_rvalid`) and neither flag is set. Two clocks are needed because the memory output first goes through a capture register in the top level (08): the long wire to the partner engine then starts at a flip-flop and not at the owner's instruction bus, which removed 0.55 ns of repair buffering from the most critical path in place and route (14). A `mem write` completes on any clock in which the memory is lent and writes the ISR word at the pointer.

`mem read own` and `mem write own` need no handshake: in the clock in which they run, `fetch_pc` is the pointer instead of the next PC. The next clock is an ordinary restore read of the instruction at the PC, and `mbusy` stops the engine from running the data word. The planted bug `BUG_OWN_MEM_NO_WAIT` removes that stop and is caught by `test_own_memory`.

## 16. Ticks from a clock wire

Many protocols bring their own clock: SPI and I2C controllers, I2S, HDLC, keyboards. Following such a clock with `wait` instructions costs several ticks per bit. After `set tick, rise`, `fall` or `both`, the tick is an edge of pin `JMP_PIN` instead of the end of a divider period, so each clock edge runs exactly one instruction:

```
tick = enable && (xt != 0 ? (jp != jp_q && (jp ? xt[0] : xt[1])) : div_cnt == tgt)
```

While edges are the tick, the divider stops at its last count, so switching back with `set tick, div` gives a tick at once. A pin event or a time-out also switches back: an SPI device whose chip select rises in the middle of a byte is free again even though the clock has stopped. Together with `RX_SYNC` (06) an engine can take its time from three places: its own divider, the edges of the data line, or a clock wire.

## 17. How the engine is verified

**Bench:** `tb/03_engine` runs `pemu_engine` with its two FIFOs and a program memory with the same one-clock read timing (`tb_engine.v`), in **lock step** with the Python reference model `sw/pemu/iss.py`. The model was written from the specification, separately from the RTL. Every clock the bench drives the same inputs into both and then compares 35 state values (pc, x, y, OSR, ISR and counts, delay, timer, CRC, divider, pins, directions, line-coder state, ...), plus the IRQ flags and both FIFO counts and head words. Because the comparison is every clock, the model must match the timing exactly, not just the results.

**Directed tests** add expectations that do not come from the model, so the model is checked too: decoded UART bytes (`test_uart_tx`), every jump condition (`test_jmp_and_regs`), SCK edges and spacing (`test_side_set_delay`), a 30-clock pulse width and the IRQ handshake (`test_wait_irq_timer`), toggle spacing for CLKDIV 2 and the PC after restart (`test_wrap_restart_clkdiv`), event vector behaviour (`test_event_vector`), back-pressure without data loss (`test_fifo_backpressure`), and the published CRC-16/USB check value (`test_crc16_usb`). **Random test:** `test_random` loads 16 random programs with random configurations and drives random pins, FIFO traffic, IRQ flags, restarts and FIFO clears for 400 clocks each.

**Results** (`results/sim/03_engine_regress.txt`): 19 tests, each run with 3 seeds, 57 of 57 runs pass; merged functional coverage 110 of 110 bins (every opcode including MEM, every jump condition taken and not taken, every WAIT source done and stalled, delays, wrap, side-set counts, stalls of every kind, events, the `jmp !osre` boundary, every MEM mode done and stalled). The engine tests added for the packet buffer are `test_mem_buffer` (writes stall while the memory is not lent, reads wait for the memory latency) and random programs that include MEM with the memory randomly not lent.

**Planted bugs** (`results/sim/03_engine_bugs.txt` and `tb/03_engine/logs/bug_*.log`): each bug is a real mistake that could have been made, enabled by a define; the regression proves that some test fails for each one.

| Planted bug | What it breaks | Caught by |
|---|---|---|
| `BUG_WRAP_IGNORED` | `.wrap` loop | `test_wrap_restart_clkdiv`, `test_random` |
| `BUG_XDEC_BEFORE_TEST` | `jmp x--` tests the decremented value | 6 tests including `test_uart_tx`, `test_jmp_and_regs` |
| `BUG_OSRE_COND` | `jmp !osre` off by one | `test_osre_loop` |
| `BUG_EDGE_AS_LEVEL` | WAIT edge treated as level | `test_random` |
| `BUG_IRQ_WAIT_NO_CLEAR` | `wait 1 irq` does not consume the flag | `test_wait_irq_timer`, `test_random` |
| `BUG_SIDE_ONLY_ON_DONE` | side-set lost while stalled | `test_random` |
| `BUG_DELAY_EXTRA` | delay one tick too long | `test_side_set_delay`, `test_event_vector`, `test_random` |
| `BUG_EVENT_LEVEL` | event on level, not edge | `test_event_vector`, `test_random` |
| `BUG_EVENT_NO_ONESHOT` | event never disarms | `test_event_vector`, `test_coder_usb_rx`, `test_random` |
| `BUG_MEM_READ_EARLY` | MEM READ ignores the memory latency and takes a stale word | `test_mem_buffer` |

The shift, FIFO and CRC bugs are listed in 04 and 05, and the line-coder bugs in 06.
