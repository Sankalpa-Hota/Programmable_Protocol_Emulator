# PEMU: a programmable protocol engine (architecture and instruction set)

PEMU is a small chip that can speak serial protocols by running programs. Nothing about UART, SPI, I2C or any other protocol is built into the hardware: a protocol is a short program (a few to a few dozen instructions) loaded after the chip is made. The hardware only provides fast, cycle-exact control of pins, shift registers, counters, a CRC unit and FIFOs to a host.

The idea of small pin-control state machines is inspired by the programmable I/O blocks found in some microcontrollers. PEMU's instruction set, encoding, host interface and extra hardware (cycle timer, edge waits, CRC unit, data justification, pin ownership) are its own.

## 1. Block diagram

```
            host SPI (ui[0..2], uo[0])
                     |
               +-----------+      register file, program memory writes,
               | host_spi  |----> FIFO push / pop
               +-----------+
                     |
   +-----------------+------------------------------+
   |   program memory: 64 x 16-bit, shared          |
   +---+-----------+-----------+-----------+--------+
       |           |           |           |
   +-------+   +-------+   +-------+   +-------+
   | eng 0 |   | eng 1 |   | eng 2 |   | eng 3 |   each: PC, X, Y, OSR, ISR,
   +-------+   +-------+   +-------+   +-------+   timer, CRC, clock divider,
       |           |           |           |       TX FIFO (4), RX FIFO (4)
   +---+-----------+-----------+-----------+--------+
   |  pin crossbar: ownership mask per engine        |
   +-------------------------------------------------+
        |                    |
   16 input pins        16 output pins (uio with output enable, uo)
```

## 2. Pins

| Tiny Tapeout pin | Use |
|---|---|
| `ui[0]` | host SPI SCK |
| `ui[1]` | host SPI CS_N |
| `ui[2]` | host SPI MOSI |
| `uo[0]` | host SPI MISO |
| `uio[7:0]` | engine pins 0-7: inputs and outputs with output enable (use for open-drain I2C, bidirectional data, etc.) |
| `ui[7:0]` | engine input pins 8-15 (pins 8-10 also carry the host SPI; engines can see them) |
| `uo[7:1]` | engine output pins 9-15 (engine pin 8 output is not connected because `uo[0]` is MISO) |

The engines see one **16-pin space**:

| Engine pin | Read from | Driven to |
|---|---|---|
| 0-7 | `uio_in[0-7]` | `uio_out[0-7]` with `uio_oe[0-7]` |
| 8-15 | `ui_in[0-7]` | `uo_out[0-7]` (pin 8 output is dropped; always driven, the direction bit is ignored) |

All 16 inputs pass through a two-flop synchronizer. A pin change is therefore seen by the engines 2 to 3 clock cycles after it happens.

**Pin ownership.** Each engine has a 16-bit `OWN` mask. An output pin takes its value and direction from the highest-numbered engine whose mask contains it. A pin owned by nobody is an input (`uio_oe = 0`) and `uo` pins owned by nobody drive 0. Engines can still read any pin.

**Pin directions at restart.** When the host restarts an engine, the engine's owned pins become outputs (direction 1) and all others inputs, so push-pull protocols need no setup instructions. Programs can still change directions at any time.

**Open drain (I2C).** Leave the output value at 0 and switch the pin direction: direction 1 pulls the line low, direction 0 releases it so an external pull-up raises it. This is done with `SET PINDIRS` or `OUT PINDIRS`.

## 3. The engine

Each of the 4 engines is an independent processor with:

| State | Width | Meaning |
|---|---|---|
| `PC` | 6 | instruction address in the shared program memory |
| `X`, `Y` | 16 | scratch registers (loop counters, constants, data) |
| `OSR` | 16 + count | output shift register, filled from the TX FIFO |
| `ISR` | 16 + count | input shift register, emptied into the RX FIFO |
| `TIMER` | 16 | number of system clocks elapsed since the last `MARK` (MARK loads 1, so an `IN TIMER` k clocks later reads k), stops at 0xFFFF |
| `CRC` | 32 | CRC register, updated 1 bit per clock from OUT or IN bits |
| `pins_out`, `pins_dir` | 16 + 16 | this engine's view of output values and directions |
| TX FIFO, RX FIFO | 4 x 16 each | data to and from the host |

**Timing model.** A clock divider makes a **tick** every `CLKDIV + 1` system clocks. On each tick an engine either:
- counts down a delay (left over from the previous instruction), or
- executes the instruction at `PC`. If the instruction cannot finish (a WAIT not yet true, a PULL from an empty FIFO, a PUSH to a full FIFO, CRC busy), the engine **stalls**: nothing changes except the side-set pins, and it tries again on the next tick.

An instruction that finishes takes exactly one tick, plus its delay field. So programs are cycle exact: the program decides precisely when every pin changes.

**Program order.** After an instruction, `PC` moves to `PC + 1`, except that when `PC == WRAP_TOP` it goes to `WRAP_BOTTOM` (a free loop with no jump instruction). Jumps go anywhere.

## 4. Instruction format

Every instruction is 16 bits:

| Bits | Field |
|---|---|
| 15-12 | `OP`: opcode |
| 11-9 | `DS`: delay / side-set field |
| 8-0 | `ARG`: opcode-specific |

**Delay and side-set.** The engine's `SIDE_COUNT` (0-3) decides how the 3-bit `DS` field is split. The top `SIDE_COUNT` bits are **side-set** values, written to pins `SIDE_BASE ...` each time the instruction is tried. The remaining bits are a **delay**: extra idle ticks after the instruction completes. Side-set lets one instruction move a clock pin and shift data at the same moment, as SPI needs.

### Opcodes

| OP | Name | ARG | Action |
|---|---|---|---|
| 0 | `JMP cond, addr` | [8:6] cond, [5:0] addr | jump if the condition is true |
| 1 | `WAIT pol, src, idx` | [8] pol, [7:6] src, [3:0] idx | stall until the condition holds |
| 2 | `IN src, n` | [8:6] src, [3:0] n-1 | shift n bits (1-16) into ISR |
| 3 | `OUT dst, n` | [8:6] dst, [3:0] n-1 | shift n bits out of OSR |
| 4 | `PUSH` / `PULL` | [8] 1 = PULL, [7] if-full / if-empty, [6] block | move ISR to the RX FIFO, or the TX FIFO to OSR. A non-blocking PULL from an empty FIFO loads X as filler and leaves OSR marked empty (underrun is visible to `jmp !osre` and `pull ifempty`); a non-blocking PUSH to a full FIFO drops the data and clears ISR |
| 5 | `MOV dst, op src` | [8:6] dst, [5:4] op, [2:0] src | copy with optional invert or bit reverse |
| 6 | `IRQ mode, flag` | [7:6] mode, [2:0] flag | set, clear, or set-and-wait on one of 8 shared flags |
| 7 | `SET dst, data` | [8:6] dst, [5:0] data | write a small constant |
| 8 | `LDI reg, imm` | [8] 0 = X, 1 = Y, [7:0] imm | load an 8-bit constant |
| 9 | `MARK` | none | restart `TIMER` (it reads 1 on the next clock) |
| 10-15 | reserved | | executed as NOP |

**JMP conditions:**

| cond | Jump when | Side effect |
|---|---|---|
| 0 | always | |
| 1 | `X == 0` | |
| 2 | `X != 0` | X = X - 1 (always) |
| 3 | `Y == 0` | |
| 4 | `Y != 0` | Y = Y - 1 (always) |
| 5 | `X != Y` | |
| 6 | pin `JMP_PIN` is 1 | |
| 7 | OSR not empty | |

**WAIT sources** (pol is the value or edge waited for):

| src | Waits for |
|---|---|
| 0 | pin `idx` (absolute) equal to pol |
| 1 | pin `IN_BASE + idx` equal to pol |
| 2 | IRQ flag `idx` equal to pol. When pol = 1, the flag is cleared as the wait finishes. |
| 3 | an edge on pin `IN_BASE + idx`: rising if pol = 1, falling if pol = 0. The pin's value at the previous tick must differ from pol and its value now must equal pol. |

**IN sources:** 0 pins (from `IN_BASE`), 1 X, 2 Y, 3 zeros, 4 TIMER, 5 CRC (low 16 bits), 6 ISR, 7 OSR.

**OUT destinations:** 0 pins (from `OUT_BASE`), 1 X, 2 Y, 3 discard, 4 pin directions (from `OUT_BASE`), 5 PC (computed jump), 6 ISR, 7 CRC only (feed bits into the CRC without touching pins).

**MOV:** destinations 0 pins, 1 X, 2 Y, 3 CRC (sets all 32 bits, upper half from the invert of zero when op = invert), 4 pin directions, 5 PC, 6 ISR (count = 0), 7 OSR (count = 0, full). Sources as for IN, plus 3 = zero. op: 0 copy, 1 invert, 2 bit reverse (16 bits), 3 reserved (copy).

**SET destinations:** 0 pins (from `SET_BASE`, `SET_COUNT` bits), 1 X, 2 Y, 4 pin directions (from `SET_BASE`). The data is 6 bits.

**IRQ modes:** 0 set flag, 1 clear flag, 2 set flag and stall until someone clears it.

## 5. Shifting, FIFOs and justification

- `OUT n` takes n bits from the right end of OSR (shift right, LSB first) or from the left end (shift left, MSB first), set by `OUT_RIGHT`. The n bits go to pins `OUT_BASE + 0 ... OUT_BASE + n - 1`, in order of significance.
- `IN n` shifts n bits into ISR, from the left (shift right) or from the right (shift left), set by `IN_RIGHT`.
- **Autopull:** when `OUT` finds the OSR empty (its count has reached `PULL_THRESH`), it refills OSR from the TX FIFO in the same tick, or stalls if the FIFO is empty.
- **Autopush:** when `IN` makes the ISR count reach `PUSH_THRESH`, ISR is pushed to the RX FIFO in the same tick, or the IN stalls if the RX FIFO is full.
- **Justification (PEMU-specific):** data is always right-aligned for the host. For a shift-left OSR with threshold t, a word pulled from the FIFO is moved up by 16 - t, so the host writes an 8-bit byte as the plain value 0x00AB. For a shift-right ISR with count c, the pushed word is moved down by 16 - c, so the host reads a received byte as 0x00AB.
- A threshold of 0 means 16.

## 6. CRC unit

Each engine has a 32-bit CRC register and a 32-bit polynomial, in reflected (LSB-first) form: for each input bit b, `crc = (crc >> 1) ^ (((crc[0] ^ b) != 0) ? POLY : 0)`. Any CRC up to 32 bits in LSB-first form fits.

**The CRC width follows the polynomial.** In reflected form, the highest set bit of POLY is always bit (width - 1). The hardware smears that bit to the right to make a mask, and every CRC write and step is ANDed with it. So `MOV CRC, ~null` gives 0x1F for CRC5, 0xFFFF for CRC16 and 0xFFFFFFFF for CRC32, and unused upper bits can never leak into the result.

| CRC | POLY | Init (MOV CRC, ~zero) |
|---|---|---|
| USB CRC5 | 0x00000014 | all ones, the hardware uses the low 5 bits |
| USB CRC16 | 0x0000A001 | all ones |
| Ethernet CRC32 | 0xEDB88320 | all ones |

When `CRC_ON_OUT` (or `CRC_ON_IN`) is set, each bit that `OUT` (or `IN`) moves is also fed to the CRC, in the order it travels on the wire. The CRC unit takes 1 bit per system clock, so an engine stalls if it needs the CRC (feed, read or write) while earlier bits are still being processed. This only matters when an engine ticks almost every clock.

## 7. Host interface (SPI target, mode 0, MSB first)

The host is the demo board's microcontroller or any SPI controller. SCK must be at most one eighth of the PEMU clock. Each transfer starts when CS_N falls. Byte 0 is a command; its low 4 bits are an argument:

| Command | Bytes that follow | Action |
|---|---|---|
| `0x1_` WRITE_REG | addr, then data hi, data lo (repeat) | write 16-bit registers, address auto-increments |
| `0x2_` READ_REG | addr, then 2 bytes read (repeat) | read registers, auto-increment |
| `0x3e` PUSH | data hi, data lo (repeat) | push words into engine e's TX FIFO (if full: dropped and the `HOST_ERR` flag is set) |
| `0x4e` POP | 2 bytes read (repeat) | pop words from engine e's RX FIFO (if empty: reads 0 and sets `HOST_ERR`) |
| `0x5_` WRITE_IMEM | addr, then instr hi, instr lo (repeat) | load the program, auto-increment |
| `0x6_` READ_IMEM | addr, then 2 bytes read (repeat) | read the program back |

## 8. Registers

| Addr | Name | Bits |
|---|---|---|
| 0x00 | CTRL | [3:0] engine enable |
| 0x01 | CMD (write only) | [3:0] restart engine (PC = START; shift counts, delay and timer cleared; the divider is preloaded so the first instruction runs on the next clock; pin directions = OWN), [7:4] clear that engine's FIFOs, [8] clear `HOST_ERR` |
| 0x02 | IRQ | read: [7:0] flags. Write: [7:0] 1 = clear flag, [15:8] 1 = set flag |
| 0x03 | STATUS (read) | [3:0] TX FIFO full, [7:4] RX FIFO not empty, [11:8] engine stalled, [12] `HOST_ERR` |
| 0x04 | ID (read) | 0x5045 |
| 0x05 | PINS (read) | the 16 synchronized input pins |
| 0x10 + 0x10 * e | engine e registers: | |
| + 0x0 | CLKDIV | tick every CLKDIV + 1 clocks |
| + 0x1 | WRAP | [13:8] WRAP_TOP, [5:0] WRAP_BOTTOM (reset: top 63, bottom 0) |
| + 0x2 | START | [5:0] start address used by restart |
| + 0x3 | OUTCFG | [8:4] OUT_COUNT (unused by OUT, kept for documentation tools), [3:0] OUT_BASE |
| + 0x4 | SETCFG | [6:4] SET_COUNT (0-5), [3:0] SET_BASE |
| + 0x5 | SIDECFG | [6] SIDE_DIR (side-set drives pin directions: open-drain clocks), [5:4] SIDE_COUNT (0-3), [3:0] SIDE_BASE |
| + 0x6 | INCFG | [7:4] JMP_PIN, [3:0] IN_BASE |
| + 0x7 | SHIFTCFG | [0] OUT_RIGHT, [1] IN_RIGHT, [2] AUTOPULL, [3] AUTOPUSH, [7:4] PULL_THRESH, [11:8] PUSH_THRESH, [12] CRC_ON_OUT, [13] CRC_ON_IN |
| + 0x8 | OWN | pins whose outputs this engine drives |
| + 0x9 / 0xA | POLY_LO / POLY_HI | CRC polynomial |
| + 0xB / 0xC | CRC_LO / CRC_HI (read) | CRC register |
| + 0xD / 0xE | X / Y (read) | for debug |
| + 0xF | STATE (read) | [5:0] PC, [8] stalled, [9] delay pending |

## 9. Reset

`rst_n` low puts every flop in a known state: engines disabled, all pins inputs, outputs 0, FIFOs empty, flags clear, program memory **not** cleared (the host loads it). Flops do not power up at 0 on the real chip, so nothing relies on power-up values.
