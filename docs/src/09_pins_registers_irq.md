# 09 Pins, registers and IRQ flags

## What it is

This document covers the glue around the four engines in the top level (`src/project.v`) and in the engine slices (`src/pemu_slice.v`):

- the **16-pin space** the engines see, and how it maps to the Tiny Tapeout pins;
- **input synchronisation** of those pins;
- the **ownership crossbar** that decides which engine drives each output pin, and in which direction;
- the **register file** the host reads and writes, including the global CTRL, CMD, IRQ and STATUS registers;
- the eight shared **IRQ flags** that engines and the host use to signal each other.

A real example from the chip bench (`tb/05_chip`, `test_ownership_and_oe`): engines 0, 1 and 2 own pins 0 to 3 and engine 3 owns only pins 0 and 1. Each engine writes a different value to pins 0 to 3. On `uio_out` the chip shows engine 3's bits on pins 0 and 1 and engine 2's bits on pins 2 and 3, with output enables only where the owning engine set its direction bit, and pins 4 to 7, owned by nobody, stay inputs.

## Where it sits

```pins
block: Top level | src/project.v · synchroniser, crossbar, global registers, IRQ flags, read select
in: ui_in[7:0], uio_in[7:0] | chip pins | the 16 engine input pins, asynchronous
in: reg_we, reg_addr, reg_wdata | host SPI target | register writes
in: pins_out, pins_dir, own | the four engine slices | each engine's pin values, directions and ownership mask
in: irq_set, irq_clr | the four engines | flag requests from instructions
out: uio_out, uio_oe, uo_out[7:1] | chip pins | driven values and output enables
out: pins[15:0] | every engine | synchronised inputs
out: irq[7:0] | every engine | the shared flags
out: reg_rdata | host SPI target | value of the addressed register
```

## The 16-pin space

Every engine sees the same 16 pins, numbered 0 to 15. Programs refer only to these numbers (through OUT_BASE, SET_BASE, SIDE_BASE, IN_BASE, JMP_PIN and the event pin), so a program can be moved to other pins by changing registers, not code.

| Engine pin | Read from | Driven to | Direction |
|---|---|---|---|
| 0 to 7 | `uio_in[0..7]` | `uio_out[0..7]` | `uio_oe[0..7]`: real bidirectional pins |
| 8 | `ui_in[0]` (also host SCK) | not connected: `uo_out[0]` is MISO | input only |
| 9 to 15 | `ui_in[1..7]` (pins 9 and 10 are also host CS_N and MOSI) | `uo_out[1..7]` | always outputs; direction bits are ignored |

So pins 0 to 7 are the true I/O pins (I2C, bidirectional data, open drain); pins 9 to 15 are an input and an output that share a number: reading pin 12 reads `ui_in[4]`, driving pin 12 drives `uo_out[4]`.

## Input synchronisation

All 16 inputs pass through one two-flop synchroniser before any engine, the host interface or the PINS register sees them. The circuit and the reason (metastability) are explained in 07 Host interface, step 1. Two consequences matter here:

- A pin change reaches the engines two clock edges after it happens. Edge waits and the cycle timer measure from the synchronised signal, so every engine sees the same edge on the same clock.
- For pins 0 to 7 the input is the real pad level, even while the chip drives the pin. An I2C program therefore reads the true bus level: it sees a target holding SCL low (clock stretching) and a SDA line pulled low by another device.

## The ownership crossbar

### Ownership and priority

Each engine has a 16-bit **OWN** register: bit p set means "this engine drives pin p". For every pin the crossbar takes the value and the direction from the **highest-numbered** engine that owns it. A pin owned by nobody is an input on `uio` (output enable 0) and drives 0 on `uo`.

The circuit for one pin p is a chain of 2-to-1 multiplexers, one per engine, where each owner overrides the result of the lower-numbered engines:

```schemdraw
prev = None
for e in range(4):
    d += (m := elm.Multiplexer(pins=[elm.IcPin(name='0', side='L', anchorname='i0'), elm.IcPin(name='1', side='L', anchorname='i1'), elm.IcPin(side='B', anchorname='sel'), elm.IcPin(side='R', anchorname='o')], size=(1.0, 2.0)).right().at((e * 3.2, 0)).anchor('i0'))
    if prev is None:
        d += elm.Line().at(m.i0).left(0.6)
        d += elm.Dot(open=True).label("'0'", 'left')
    else:
        d += elm.Line().at(prev.o).to((prev.o[0] + 0.6, prev.o[1]))
        d += elm.Line().at((prev.o[0] + 0.6, prev.o[1])).to((prev.o[0] + 0.6, m.i0[1]))
        d += elm.Line().at((prev.o[0] + 0.6, m.i0[1])).to(m.i0)
    d += elm.Line().at(m.i1).left(0.5)
    d += elm.Dot(open=True).label('out%d[p]' % e, 'top')
    d += elm.Line().at(m.sel).down(0.4)
    d += elm.Dot(open=True).label('OWN%d[p]' % e, 'bottom')
    prev = m
d += elm.Line().at(prev.o).right(0.8)
d += elm.Dot(open=True).label('pin p value', 'right')
```

An identical chain selects the direction bit. For pins 0 to 7 the output enable is that direction AND "some engine owns the pin" (the OR of the four OWN bits), so an unowned pin can never be driven by accident. In the RTL this is a simple loop over engines in `src/project.v`; synthesis builds the chain from it.

Why ownership masks with a fixed priority:

| Option | Problem | Verdict |
|---|---|---|
| OR of all engines' outputs (as in the RP2040 PIO) | two engines on one pin create a wired-OR that neither intended; directions also need separate handling | rejected |
| A function-select register per pin (like a microcontroller GPIO mux) | 16 x 2-bit selectors, and an extra register write for every pin of every protocol | rejected |
| **OWN mask per engine, highest-numbered owner wins (chosen)** | 16 bits per engine; deterministic; a "supervisor" engine (engine 3) can take over a pin from another, for example to force a bus idle | adopted |

### Directions on restart

When the host restarts an engine (CMD register), the engine's pin directions are set to its OWN mask: owned pins become outputs, all others inputs. Push-pull protocols (UART, SPI controller) therefore need no setup instruction at all. Open-drain programs start by releasing their lines with their first instruction (`set pindirs, 0`). The alternatives, a separate direction-initialisation register or setup instructions in every program, cost a register per engine or program words (see 12 Design decisions, D6).

### Open drain and SIDE_DIR

A **wired-AND** bus (I2C, 1-Wire, SMBus) has a pull-up resistor; devices only ever pull the line low or let it go. PEMU does this by keeping the pin's output value at 0 and switching its **direction**: direction 1 pulls the line low, direction 0 releases it and the pull-up raises it.

Instructions can write directions (`SET PINDIRS`, `OUT PINDIRS`, `MOV PINDIRS`). For the clock line of such a bus PEMU also lets **side-set** drive directions instead of values: with SIDE_DIR = 1 (bit 6 of SIDECFG), the side-set bits of every instruction go to the pin directions. The I2C controller (`sw/examples/i2c_controller.pasm`) uses this: SCL is a side-set pin with SIDE_DIR = 1, SDA is moved with `out pindirs, 1` and `set pindirs`, so one instruction can change SDA and SCL together and the bit loop needs no extra instructions:

```
wbit:
    nop                 side 1          ; SCL low
    out pindirs, 1      side 1 [2]      ; data bit on SDA one tick after SCL fell
    nop                 side 0          ; SCL released
    wait 1 pin SCL      side 0          ; clock stretching: wait until SCL is really high
```

Side-set to directions is applied even while the instruction is stalled, like side-set to values (see 03 Engine microarchitecture).

## The register file

### The registers live next to their engine (engine slices)

Each engine has eleven writable configuration registers (about 150 bits) and four read-only views (CRC, X, state). In the first layout all of them sat in the top level: about 150 wires ran from the top level to each engine, and about 56 read-back wires (CRC, X, PC and state) ran back into one big read multiplexer, several hundred long wires across the die in total. The first place-and-route runs showed the chip's horizontal routing layer Metal3 95% full everywhere (14 PPA and physical design, run 3), so wide buses crossing the chip had to go.

The registers now live in an **engine slice** (`src/pemu_slice.v`): the engine plus its own configuration registers and its own 16-way read multiplexer. Only small buses cross the chip:

```hflow
Host SPI | reg_we, reg_addr, reg_wdata -write bus, 21 wires-> Slice n | cfg_we, cfg_addr[3:0], cfg_wdata | you -16-bit read word-> Read select | 4 slices + globals -reg_rdata-> Host SPI | READ_REG
```

```pins
block: pemu_slice (x4) | src/pemu_slice.v · engine + its registers + its read mux
in: cfg_we | top level: write to address 0x10 x (n + 1) + offset | one decoded write strobe per slice
in: cfg_addr[3:0], cfg_wdata[15:0] | host SPI target (shared by all slices) | register offset and data
in: enable, restart, fifo_clear | CTRL and CMD in the top level | engine control
out: cfg_rdata[15:0] | top-level read select | the register at cfg_addr (16-way mux inside the slice)
out: own[15:0] | pin crossbar | the OWN register, needed by the crossbar every clock
out: pins_out, pins_dir, irq_set, irq_clr, stalled | crossbar, IRQ flags, STATUS | engine outputs
```

The top level keeps only the global registers (CTRL, CMD, IRQ, HOST_ERR), decodes which slice a write is for, and reads with a small select: one of five global values, or the 16-bit word of the slice given by address bits [7:4]. The register map seen by the host did not change, and the same chip tests pass (they now look inside `eng[e].u_slice`). The effect on routing will be measured by the next flow run (14 PPA and physical design).

### Register map

| Address | Name | Bits |
|---|---|---|
| 0x00 | CTRL | [3:0] engine enables |
| 0x01 | CMD (write only, reads 0) | [3:0] restart engine; [7:4] clear that engine's FIFOs; [8] clear HOST_ERR |
| 0x02 | IRQ | read: [7:0] flags. Write: [15:8] 1 = set flag, [7:0] 1 = clear flag |
| 0x03 | STATUS (read only) | [3:0] TX FIFO full, [7:4] RX FIFO not empty, [11:8] engine stalled, [12] HOST_ERR |
| 0x04 | ID (read only) | 0x5045 ("PE") |
| 0x05 | PINS (read only) | the 16 synchronised input pins |
| 0x10 x (e + 1) + offset | engine e (e = 0 to 3) | offsets below |

| Offset | Name | Bits |
|---|---|---|
| 0x0 | CLKDIV | tick every CLKDIV + 1 clocks |
| 0x1 | WRAP | [13:8] WRAP_TOP, [5:0] WRAP_BOTTOM (reset: 63 and 0) |
| 0x2 | START | [5:0] start address used by restart |
| 0x3 | OUTCFG | [9] OUT_PHASE, [8:4] OUT_COUNT, [3:0] OUT_BASE. OUT_PHASE = 1: the engine's pins and directions change half a tick after the instruction instead of at once. With RX_SYNC the ticks sit mid-bit, so a pin write lands on the bit boundary of the received clock (used by `can_rx` for the ACK slot). 0 (reset) keeps the old timing exactly |
| 0x4 | SETCFG | [15:7] line coder (see 06 Line coder), [6:4] SET_COUNT, [3:0] SET_BASE |
| 0x5 | SIDECFG | [6] SIDE_DIR, [5:4] SIDE_COUNT, [3:0] SIDE_BASE |
| 0x6 | INCFG | [7:4] JMP_PIN, [3:0] IN_BASE |
| 0x7 | SHIFTCFG | shift directions, autopull and autopush, thresholds, CRC feeds (see 04 Shift registers and FIFOs) |
| 0x8 | OWN | pins this engine drives |
| 0x9, 0xA | POLY_LO, POLY_HI | CRC polynomial (see 05 CRC unit) |
| 0xB, 0xC | CRC_LO, CRC_HI (read only) | the CRC register |
| 0xD | X (read only) | scratch register X, for debugging |
| 0xE | EVCFG | [15] event enable, [14] polarity, [11:8] pin, [5:0] vector address |
| 0xF | STATE (read only) | [9] delay pending, [8] stalled, [5:0] PC |

Unused bits read as 0; writes to unused bits and to read-only registers are ignored. Addresses with no register read 0. The host can read back everything it wrote, and the read-only views (PC, X, CRC, stall) make a stuck program visible from outside: this observability was kept on purpose (14 PPA and physical design, A11).

### CTRL, CMD, IRQ and STATUS

- **CTRL** holds the four enable bits. A disabled engine stops at once: its divider, timer and PC freeze, and its pins keep their last values. Only a stopped engine's program memory can be written (see 08 Program memory).
- **CMD** is a write-only strobe register: each 1 bit acts for one clock. Restart puts the PC at START, clears the shift counts, delay, timer and line coder, preloads the divider so the first instruction runs on the next clock (issue I4), and sets the pin directions to OWN. FIFO clear empties both FIFOs of that engine. Bit 8 clears HOST_ERR. A typical start: write CMD with the restart and FIFO-clear bits of the engine, then set its CTRL bit.
- **IRQ** shows the eight shared flags. The host writes the high byte to set flags and the low byte to clear them, in one register write.
- **STATUS** gathers what a host driver polls: FIFO space before a PUSH, data before a POP, which engines are stalled, and the sticky HOST_ERR. HOST_ERR is set by a push to a full FIFO, a pop from an empty one (see 07 Host interface) or a refused program memory access, and stays set until CMD bit 8 clears it.

## IRQ flags

### What they are for

Eight flags are shared by all engines and the host. Engines set and clear them with the IRQ instruction and wait on them with WAIT. Uses: one engine starts another at an exact moment (a UART receiver tells a transmitter to answer), an engine waits for the host (`irq wait` sets a flag and stalls until the host clears it), or the host sees a protocol event without polling FIFOs.

### Set wins over clear

In one clock several engines and the host may set and clear the same flag. The rule is simple and order-free: all set requests are ORed, all clear requests are ORed, and **set wins**:

`irq_next = (irq AND NOT any_clear) OR any_set`

```schemdraw
d += (f := elm.DFlipFlop().right().label('irq[k]', 'top'))
d += (a := logic.And(inputs=2, inputnots=[2]).right().at((f.Q[0] + 1.4, f.Q[1] - 2.6)).anchor('in1'))
d += (o := logic.Or(inputs=2).right().at((a.out[0] + 0.8, a.out[1] - 0.25)).anchor('in1'))
d += elm.Line().at(a.out).to((a.out[0] + 0.4, a.out[1]))
d += elm.Line().at((a.out[0] + 0.4, a.out[1])).to((a.out[0] + 0.4, o.in1[1]))
d += elm.Line().at((a.out[0] + 0.4, o.in1[1])).to(o.in1)
d += elm.Line().at(f.Q).to((f.Q[0] + 0.8, f.Q[1]))
d += elm.Line().at((f.Q[0] + 0.8, f.Q[1])).to((f.Q[0] + 0.8, a.in1[1]))
d += elm.Line().at((f.Q[0] + 0.8, a.in1[1])).to(a.in1)
d += elm.Dot().at((f.Q[0] + 0.8, f.Q[1]))
d += elm.Line().at((f.Q[0] + 0.8, f.Q[1])).to((f.Q[0] + 1.8, f.Q[1]))
d += elm.Dot(open=True).label('flag k (to engines, host)', 'right')
d += elm.Line().at(a.in2).left(1.4)
d += elm.Dot(open=True).label('any clear', 'left')
d += elm.Line().at(o.in2).to((o.in2[0] - 0.4, o.in2[1]))
d += elm.Line().at((o.in2[0] - 0.4, o.in2[1])).to((o.in2[0] - 0.4, o.in2[1] - 1.0))
d += elm.Line().at((o.in2[0] - 0.4, o.in2[1] - 1.0)).to((o.in2[0] - 4.0, o.in2[1] - 1.0))
d += elm.Dot(open=True).label('any set', 'left')
xr = o.out[0] + 0.5
d += elm.Line().at(o.out).to((xr, o.out[1]))
d += elm.Line().at((xr, o.out[1])).to((xr, f.D[1] + 1.6))
d += elm.Line().at((xr, f.D[1] + 1.6)).to((f.D[0] - 0.6, f.D[1] + 1.6))
d += elm.Line().at((f.D[0] - 0.6, f.D[1] + 1.6)).to((f.D[0] - 0.6, f.D[1]))
d += elm.Line().at((f.D[0] - 0.6, f.D[1])).to(f.D)
```

Why set wins: a set is an event that must not be lost. If an engine clears a flag to acknowledge an old event in the same clock that another engine raises a new one, "clear wins" would silently drop the new event; with "set wins" the flag stays up and the waiting side sees it. The alternative of fixed priorities between engines would make the outcome depend on engine numbering, which programs should not have to know.

The waveforms are from `tb/05_chip/logs/test_control_s1_wave.txt`. First, log cycles 262 to 270 shown as 0 to 8: the host's SPI write of 0xA500 to the IRQ register completes in cycle 4 (`reg_we`), and the flags read 0xA5 from cycle 5. The address then auto-increments to 0x03.

```wave
clk       | ppppppppp
reg_we    | 000010000
reg_addr  | =....=... | 02 03
reg_wdata | =........ | A500
irq       | =....=... | 00 A5
```

Second, log cycles 808 to 816 shown as 0 to 8: the host writes 0x0021, which clears flags 0 and 5 in cycle 5: 0xA5 becomes 0x84. (`reg_wdata` changes afterwards because the SPI receiver keeps shifting; the strobe is only valid in the clock of `reg_we`.)

```wave
clk       | ppppppppp
reg_we    | 000010000
reg_wdata | =....=... | 0021 0043
irq       | =....=... | A5 84
```

## How it was verified

The chip bench `tb/05_chip` drives the chip only through its real pins, using the SPI controller model:

| Test | What it checks |
|---|---|
| `test_registers` | ID, CTRL and IRQ reset values; reset values and read/write masks of all eleven writable registers of every engine; CRC and X read-only; EVCFG mask 0xCF3F; ID read-only |
| `test_ownership_and_oe` | the example above: priority of the highest owner, `uio_oe` following the owner's direction, unowned pins as inputs |
| `test_control` | IRQ set and clear from the host and from an engine, STATUS bits, CMD restart and FIFO clear, HOST_ERR set by an underflow and cleared by CMD |
| `test_four_engines_random` | four engines run random programs while the host pushes, pops and toggles pins; an observer feeds four reference models with the inputs each engine really received and checks, every clock, each engine's state, the IRQ register and the crossbar outputs (`uio_out`, `uio_oe`, `uo_out[7:1]`) |
| `test_imem`, `test_uart_out_of_a_pin` | program memory guard (see 08) and a UART byte out of a real output pin |

All 18 runs pass with 19 of 19 coverage bins (`results/sim/05_chip_regress.txt`). The crossbar check found one testbench mistake (lesson T5 in 13 Issue log): the model first used ownership masks from one clock earlier and reported false mismatches on the clock the host changed a mask; the crossbar is combinational, so it must be predicted from same-cycle inputs.

The set-wins rule is also part of the engine bench (`tb/03_engine`): its wrapper keeps an IRQ register with the same rule and the random test sets and clears flags from the "host" at random, sometimes in the same clock as the engine. Planted bug `BUG_IRQ_WAIT_NO_CLEAR` (a WAIT on a flag that does not clear it) is caught there.
