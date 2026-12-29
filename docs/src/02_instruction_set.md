# 02 Instruction set and programming

This document teaches every PEMU instruction, the timing model that makes programs cycle exact, the assembler syntax, how to choose `CLKDIV` for a bit rate, and two real programs (`uart_tx` and `spi_controller_mode0`) worked through tick by tick. The semantics come from `src/pemu_engine.v` and its reference model `sw/pemu/iss.py`.

## What a PEMU program is

A program is a list of up to 256 instructions of 16 bits in one engine's program memory. The engine runs one instruction per **tick**, and a tick comes every `CLKDIV + 1` system clocks. Each instruction can also move up to 3 pins at the same moment (**side-set**) and then wait a few extra ticks (**delay**). Because nothing else affects timing, the programmer can count exactly when every pin changes. Example: in `uart_tx`, `out pins, 1 [6]` puts one data bit on the TX pin and holds it for 7 ticks; the following `jmp` takes 1 tick, so every bit lasts exactly 8 ticks.

## Encoding

Every instruction is 16 bits:

| Bits | Field | Meaning |
|---|---|---|
| 15-12 | `OP` | opcode (0 to 9 and 11 to 14 used, 10 is NOP, 15 reserved and executed as NOP) |
| 11-9 | `DS` | delay / side-set field, split by `SIDE_COUNT` |
| 8-0 | `ARG` | opcode-specific argument |

| OP | Name | ARG layout |
|---|---|---|
| 0 | `JMP cond, addr` | [8:6] cond, [5:0] addr in the same 64-word page |
| 1 | `WAIT pol, src, idx` | [8] pol, [7:6] src, [3:0] idx |
| 2 | `IN src, n` | [8:6] src, [3:0] n - 1 |
| 3 | `OUT dst, n` | [8:6] dst, [3:0] n - 1 |
| 4 | `PUSH` / `PULL` | [8] 0 = PUSH, 1 = PULL; [7] iffull / ifempty; [6] block |
| 5 | `MOV dst, op src` | [8:6] dst, [5:4] op, [2:0] src |
| 6 | `IRQ mode, flag` | [7:6] mode, [2:0] flag |
| 7 | `SET dst, data` | [8:6] dst, [5:0] data |
| 8 | `LDI reg, imm` | [8] 0 = X, 1 = Y; [7:0] imm |
| 9 | `MARK` | none |
| 11 | `MEM mode` | [8] 0 = partner's memory, 1 = own memory; [7:6] mode: 0 read, 1 write, 2 seek, 3 tell, or seek X with [0] = 1; [5:0] seek address |
| 12 | `JMP addr`, `CALL addr` | [8] 0 = jump, 1 = call; [7:0] any address |
| 13 | `ADD SUB AND OR XOR CMP SHR TST` | [8:6] operation, [5] 0 = X, 1 = Y, [4] 1 = constant; [3:0] constant or MOV source |
| 14 | `RET`, `JMP cond, addr` | [8:6] cond (0 = RET), [5:0] addr in the same page |

### The DS field: side-set and delay

`SIDE_COUNT` (SIDECFG [5:4], 0 to 3) decides the split. The top `SIDE_COUNT` bits of DS are the **side-set value**, written to pins `SIDE_BASE`, `SIDE_BASE + 1`, ... (bit 0 of the value to `SIDE_BASE`). The remaining low bits are the **delay**: idle ticks after the instruction completes.

| `SIDE_COUNT` | Side-set bits | Delay range |
|---|---|---|
| 0 | none | 0 to 7 |
| 1 | DS[2] | 0 to 3 |
| 2 | DS[2:1] | 0 to 1 |
| 3 | DS[2:0] | 0 |

With `SIDE_DIR = 1` the side-set bits write pin **directions** instead of values, which drives an open-drain clock such as I2C SCL. If an instruction writes the same pin as its side-set, the instruction wins.

Example: `out pins, 1 side 0 [1]` with `SIDE_COUNT = 1` encodes as `0x3200`: OP 3, DS `001` (side 0, delay 1), ARG 0 (dst pins, n = 1).

## Every instruction

All pin numbers wrap modulo 16. "Completes" means the instruction finishes this tick; otherwise it **stalls** and is tried again next tick (see the timing model).

### JMP cond, addr (OP 0)

Jumps to `addr` if the condition holds, else goes to the next instruction. Always completes. The six address bits select a word in the 64-word page that holds the jump; opcodes 12 and 14 below reach further and test more. The assembler picks the opcode.

| cond | Syntax | Jump when | Side effect |
|---|---|---|---|
| 0 | (none) | always | |
| 1 | `!x` | X == 0 | |
| 2 | `x--` | X != 0 (tested before the decrement) | X = X - 1, always |
| 3 | `!y` | Y == 0 | |
| 4 | `y--` | Y != 0 (tested before the decrement) | Y = Y - 1, always |
| 5 | `x!=y` | X != Y | |
| 6 | `pin` | engine pin `JMP_PIN` is 1 | |
| 7 | `!osre` | OSR not empty (shift count below `PULL_THRESH`) | |

So `ldi x, 7` followed by a `jmp x--` loop runs the loop body 8 times.

### WAIT pol, src, idx (OP 1)

Stalls until the condition holds.

| src | Syntax | Waits for |
|---|---|---|
| 0 | `pin` | engine pin `idx` (absolute) equal to pol |
| 1 | `inpin` | pin `IN_BASE + idx` equal to pol |
| 2 | `irq` | IRQ flag `idx` (0 to 7) equal to pol; with pol = 1 the flag is cleared as the wait completes |
| 3 | `edge` | an edge on pin `IN_BASE + idx`: rising if pol = 1, falling if pol = 0. The pin's value at the previous tick must differ from pol and its value now must equal pol |

Edges are judged at tick granularity, and pins are seen through the two-flop synchronizer (2 to 3 clocks late).

The waveform below is from RTL simulation of the whole chip (`docs/waves`): `wait 1 edge 0` on pin 11, then `set pins, 1 [3]` and `set pins, 0`. The output rises 3 clocks after the input edge: 2 for the input synchronizer and 1 for the WAIT to complete. It stays high for the 4 ticks of `set pins, 1 [3]`.

![wait on a rising edge](../img/waves/wait_edge.svg)

### IN src, n (OP 2)

Shifts n bits (1 to 16) of a source into the ISR. With `IN_RIGHT = 1` the bits enter at the top and the ISR shifts right; with `IN_RIGHT = 0` they enter at the bottom and it shifts left. The ISR count increases by n (saturating at 16).

Sources: 0 `pins` (n pins from `IN_BASE`, pin `IN_BASE` in bit 0), 1 `x`, 2 `y`, 3 `null` (zeros), 4 `timer`, 5 `crc` (low 16 bits), 6 `isr`, 7 `osr`.

Stalls when: **autopush** is on and the new count reaches `PUSH_THRESH` while the RX FIFO is full; the CRC unit is busy and this IN needs it (`CRC_ON_IN`, or source `crc`). With autopush the full ISR goes to the RX FIFO in the same tick, right-justified when shifting right, and the ISR is cleared. Each bit also feeds the CRC when `CRC_ON_IN` is set.

**Line coder:** with `RX_CODE = 1`, `IN pins, n` takes n decoded bits from the receive deserializer instead of the raw pins (NRZI-decoded when `TX_MODE = 2`, with stuffed bits removed), first-received bit in bit 0, and stalls until n bits are available. See 06 Line coder.

### OUT dst, n (OP 3)

Shifts n bits (1 to 16) out of the OSR. With `OUT_RIGHT = 1` the low n bits leave and the OSR shifts right (LSB first); with `OUT_RIGHT = 0` the top n bits leave and it shifts left (MSB first). If **autopull** is on and the OSR is empty (count at or above `PULL_THRESH`), the OSR is first refilled from the TX FIFO in the same tick; with an empty FIFO the OUT stalls.

| dst | Syntax | Effect |
|---|---|---|
| 0 | `pins` | bit k to pin `OUT_BASE + k` |
| 1 | `x` | X = the bits |
| 2 | `y` | Y = the bits |
| 3 | `null` | discard |
| 4 | `pindirs` | bit k to the direction of pin `OUT_BASE + k` |
| 5 | `pc` | jump to the low 6 bits (computed jump) |
| 6 | `isr` | ISR = the bits, ISR count = n |
| 7 | `crc` | feed the bits to the CRC only |

The bits are fed to the CRC in wire order when `CRC_ON_OUT` is set or dst is `crc`; the OUT stalls while the CRC unit is still busy.

**Line coder:** with `TX_MODE` not 0, `OUT pins, n` does not write pins. The n bits are appended, in wire order, to a 16-bit serializer that sends one bit per tick on `OUT_BASE` (and the complement on `OUT_BASE + 1` with `TX_DIFF`), as plain, NRZI or Manchester levels, with bit stuffing if enabled. The OUT stalls only if the serializer has no room for n more bits, so the program runs ahead of the line. `OUT pindirs` is unaffected.

### PUSH and PULL (OP 4)

| Form | Behaviour |
|---|---|
| `push` (block) | ISR to RX FIFO (right-justified when `IN_RIGHT`), ISR cleared; stalls while the FIFO is full |
| `push noblock` | as above, but if the FIFO is full the data is dropped and the ISR cleared |
| `push iffull` | does nothing (completes) unless the ISR count has reached `PUSH_THRESH` |
| `pull` (block) | TX FIFO head to OSR (justified: with shift-left and threshold t, moved up by 16 - t), count 0; stalls while empty |
| `pull noblock` | as above, but if the FIFO is empty the OSR is loaded from X and stays **marked empty**, so `jmp !osre` and `pull ifempty` can see the underrun |
| `pull ifempty` | does nothing unless the OSR is empty |

Justification means the host always writes and reads right-aligned values: a byte is the plain word 0x00AB in both directions. See 04 Shift registers and FIFOs.

### MOV dst, op src (OP 5)

Copies a source (as for IN: `pins x y null timer crc isr osr`) with op 0 copy, 1 invert (`~` or `!`), 2 bit-reverse 16 bits (`::`), 3 copy.

| dst | Effect |
|---|---|
| 0 `pins` | `OUT_COUNT` pins from `OUT_BASE` |
| 1 `x`, 2 `y` | register |
| 3 `crc` | CRC = {upper 16 bits all ones if op is invert, else 0; value}, masked to the CRC width; so `mov crc, ~null` initialises any CRC to all ones |
| 4 `pindirs` | `OUT_COUNT` directions from `OUT_BASE` |
| 5 `pc` | jump |
| 6 `isr` | ISR = value, count 0 |
| 7 `osr` | OSR = value, count 0 (full) |

Stalls while the CRC unit is busy if the source or destination is `crc`. **Line coder:** `MOV pins` waits until the serializer is empty, then writes the pins directly; the coder's line level takes the written value (for example to drive an idle or SE0 state).

### IRQ mode, flag (OP 6)

Eight IRQ flags are shared by the four engines and the host (register 0x02). Mode 0 `set`, 1 `clear` complete at once; mode 2 `wait` sets the flag and then stalls until someone clears it. Mode 3 is a NOP. Set wins over clear in the same clock.

### SET dst, data (OP 7)

Writes a 6-bit constant.

| dst | Effect |
|---|---|
| 0 `pins` | `SET_COUNT` pins from `SET_BASE` |
| 1 `x`, 2 `y` | register = data (zero-extended) |
| 3 `event` | data bit 0 arms (1) or disarms (0) the pin-event vector |
| 4 `pindirs` | `SET_COUNT` directions from `SET_BASE` |
| 5 `tick` | tick source: 0 `div` (the divider), 1 `rise`, 2 `fall`, 3 `both` edges of `JMP_PIN` |
| 6, 7 | nothing |

**Ticks from a clock wire:** after `set tick, both` the engine runs one instruction per edge of `JMP_PIN`, so a loop of one `in` and one `out` follows a clock made by another device (`flex/programs/spi_device_cpha0.pasm`: an SPI device at 5 Mbit/s in 6 words). Restart, a pin event and a time-out event go back to the divider.

**Pin-event vector:** when `EV_EN` is set and the vector is armed, a change of pin `EV_PIN` to level `EV_POL` makes the engine jump to `EV_PC` on that clock, from any state (waits, delays, stalls). Partial ISR bits are dropped and both line coders restart; registers, OSR and FIFOs are kept. It is one-shot: the handler re-arms it with `set event, 1`. Restart arms it. `EV_SRC` can choose another cause: a time-out (the timer has reached Y, and Y is not 0), a broken bit-stuffing rule on the received line (an HDLC flag or a CAN error; the bit timing continues), or a pin change or time-out, whichever comes first. Details in 03 Engine microarchitecture.

**Line coder:** `SET pins` waits until the serializer is empty, then writes directly, like `MOV pins`.

### LDI reg, imm (OP 8), MARK (OP 9), NOP

`ldi x, 200` loads an 8-bit constant, zero-extended. `mark` restarts the cycle timer: it loads 1, so `in timer, 16` executed k clocks later reads k. The timer counts system clocks (not ticks) while the engine is enabled and stops at 0xFFFF. `nop` assembles to opcode 10.

### MEM mode (OP 11): packet buffer and own memory

An engine can keep data in two places: in the 256 x 16 memory of its partner engine e^1 (0 with 1, 2 with 3) while the partner is stopped, or, with `own`, in its own program memory while it runs. One 8-bit pointer serves both.

| Syntax | Effect | Stalls while |
|---|---|---|
| `mem read` | OSR = word at the pointer (OSR count 0, full); pointer + 1 | the word is not yet valid: the memory is not lent, or the pointer moved in the last two clocks |
| `mem write` | word at the pointer = ISR; ISR and its count cleared; pointer + 1 | the memory is not lent this clock |
| `mem read own`, `mem write own` | the same on the engine's own memory | never |
| `mem seek n` | pointer = n (0 to 63) | never |
| `mem seek n own` | pointer = 192 + n: the last 64 words, where programs keep their data | never |
| `mem seek x` | pointer = the low 8 bits of X | never |
| `mem tell` | X = pointer | never |

**Partner memory.** The first `mem` instruction without `own` after a restart asks for the memory; lending starts on the next clock if the partner is stopped and the host is not using that memory. A read needs the pointer to be stable for two clocks: one for the SRAM read and one for the capture register that carries the word to the engine (08 explains why the register is there). At 4 or more clocks per bit this costs no line time. The pointer wraps from 255 to 0. The host fills or reads the buffer with WRITE_IMEM and READ_IMEM addressed to the partner, before or after the engine uses it.

**Own memory.** The memory has one port, so an access takes the place of an instruction read. The engine reads its next instruction in the following clock; at one tick per clock (`CLKDIV = 0`) the next instruction therefore starts one clock later, and at any slower tick rate the access is free. A program can hold tables, received bytes and small register files this way, with no second engine: the I2C device in `flex/programs/i2c_device.pasm` keeps its 16 registers there. Nothing stops a program from writing over its own instructions.

### JMP and CALL to any address (OP 12), RET and more conditions (OP 14)

| Syntax | Effect |
|---|---|
| `jmp label` | to any of the 256 words; the assembler uses this form when the label is in another page |
| `call label` | the same, and the address of the next instruction is kept in one link register |
| `ret` | continue after the last `call` |
| `jmp c, label`, `jmp !c, label` | the flag of the arithmetic instructions is 1, or 0 |
| `jmp !pin, label` | `JMP_PIN` is low |
| `jmp txempty, label`, `jmp rxfull, label` | the host has sent nothing, or the RX FIFO has no room |
| `jmp !isr, label` | the ISR holds no bits |

There is one link register, so a subroutine cannot call another one. A jump with a condition stays in its 64-word page; the assembler reports an error otherwise.

### Arithmetic (OP 13)

`add x, 1` or `sub y, isr`: the first operand is X or Y and takes the result; the second is a constant from 0 to 15 or any `mov` source.

| Operation | Result | Flag |
|---|---|---|
| `add` | X + v | carry out |
| `sub` | X - v | 1 if X was less than v |
| `cmp` | not written | 1 if X is less than v |
| `and`, `or`, `xor` | bitwise | unchanged |
| `shr` | v / 2 | the bit shifted out |
| `tst` | not written | 1 if X and v have a 1 in common |

### Reading the shared flags

`mov x, irq` copies the eight shared flags without waiting and without clearing them, so one loop can watch several flags. `wait 1 irq n` remains the fastest way to wait for one.

## Timing model

### Ticks

Each engine has a 16-bit counter that counts 0 to `CLKDIV`. The clock on which it equals `CLKDIV` is a **tick**. On each tick the engine does exactly one of:

```flow
row: restart from host | PC = START, divider preloaded | hw ;; event vector fires | PC = EV_PC, any clock | hw
arrow: otherwise, on a tick
box: delay left from the last instruction? | yes: count it down, nothing else changes
arrow: no
box: try the instruction at PC | side-set pins are written on every try | you
row: it can finish | registers update, PC moves, delay = DS delay | ok ;; it cannot | stall: try again next tick | bad
```

After an instruction, PC becomes `PC + 1`, except that at `WRAP_TOP` it becomes `WRAP_BOTTOM`; a jump overrides both. So an instruction that does not stall takes exactly `1 + delay` ticks, and a stall adds whole ticks. A pin written by an instruction changes at the clock edge that ends its tick.

### Waveform: side-set and delay

This waveform is from `tb/03_engine/logs/test_side_set_delay_s1_wave.txt`, cycles 10 to 33 (column 0 is cycle 10). The program is `out pins, 1 side 0 [1]` / `jmp x-- bit side 1 [1]` with `CLKDIV = 0` (every clock is a tick), MOSI on pin 4 and SCK on pin 5, sending 0xC3 MSB first. In column 1 the OUT completes (MOSI = 1, SCK = 0) and leaves one delay tick (column 2); in column 3 the JMP raises SCK and counts X down, with its own delay tick in column 4. One SCK period is 4 ticks.

```wave
clk  | pppppppppppppppppppppppp
pc   | ==.=.=.=.=.=.=.=.=.=.=.= | 01 02 01 02 01 02 01 02 01 02 01 02 01
dly  | 010101010101010101010101
x    | =..=...=...=...=...=...= | 7 6 5 4 3 2 1
MOSI | 011111111000000000000000
SCK  | 000110011001100110011001
```

The same rule on the RTL, from `docs/waves`: a four-instruction loop with one side-set bit. Each instruction holds its side-set value for 1 + delay ticks. The PC row is the engine's PC register, which already points at the next instruction while a delay runs.

![side-set and delay on the RTL](../img/waves/sideset_delay.svg)

## The assembler

`sw/pemu/asm.py` turns source text into words. Run `PYTHONPATH=sw python -m pemu.asm file.pasm` for a listing, or call `assemble(text)` to get a `Program` with `.words`, `.origin`, `.wrap_bottom`, `.wrap_top`, `.side_count` and `.labels`.

| Syntax | Meaning |
|---|---|
| `;` or `#` | comment to end of line |
| `label:` | names the address of the next instruction (may share a line with it) |
| `.program name` | program name |
| `.side_set n` | `SIDE_COUNT` (0 to 3); then **every** instruction needs `side v` |
| `.define NAME value` | named constant |
| `.origin n` | load address (default 0); the program must fit in 256 words |
| `.word value` | a data word at this place |
| `.data` | go on at word 192, where `mem seek 0 own` points |
| `.wrap_target` / `.wrap` | `WRAP_BOTTOM` is the next instruction / `WRAP_TOP` is the previous one (defaults: origin and the last instruction) |
| `side v` | side-set value, after the operands |
| `[n]` | delay, at the very end of the line |
| numbers | decimal, `0x..`, `0b..`, or a define or label |

Mnemonics: `jmp [cond,] target`, `wait pol src idx` (for example `wait 1 edge 1`), `in src, n`, `out dst, n`, `push [iffull] [block or noblock]`, `pull [ifempty] [block or noblock]` (block is the default), `mov dst, src` with `~` or `::` before the source, `irq set|clear|wait n`, `set dst, value`, `ldi x|y, value`, `mark`, `nop`, `mem ...`, `call`, `ret`, `add|sub|and|or|xor|cmp|shr|tst x|y, value`. Values out of range are errors that name the source line.

The assembler sets only the program, the wrap points and `SIDE_COUNT`. Pin bases, shift settings, `OWN` and `CLKDIV` are written by the host (`tb/common/chip.py` `load()` shows the order).

## Choosing CLKDIV

If a program spends T ticks per bit and the bit rate is R, then

`CLKDIV = round(f_clk / (T x R)) - 1`, and the real rate is `f_clk / (T x (CLKDIV + 1))`.

`sw/pemu/library.py` `clkdiv_for()` does exactly this. At 50 MHz:

| Use | T | f_clk / (T x R) | CLKDIV | Real rate | Error |
|---|---|---|---|---|---|
| UART 9600 | 8 | 651.04 | 650 | 9600.6 baud | +0.006% |
| UART 115200 | 8 | 54.25 | 53 | 115741 baud | +0.47% |
| UART 1 Mbaud | 8 | 6.25 | 5 | 1041667 baud | +4.2% |
| SPI 2.5 MHz | 4 | 5 | 4 | 2.5 MHz | 0 |
| I2C 100 kHz | 8 | 62.5 | 61 | 100806 Hz | +0.8% |
| I2C 400 kHz | 8 | 15.6 | 15 | 390625 Hz | -2.3% (slower is safe) |

At 1 Mbaud the 4.2% error adds up to about 0.4 bit by the stop bit: the bench's receiver still decodes it, but the margin is small. Since 50 clocks per bit equals 10 ticks of 5 clocks, a variant with 10 ticks per bit would be exact. The slowest tick is 65536 clocks (about 763 Hz).

## Worked program 1: uart_tx

Configuration: `OUT_RIGHT = 1`, `OUT_BASE = SET_BASE` = TX pin, `SET_COUNT = 1`, `OWN` includes the TX pin, `CLKDIV = f_clk / (8 x baud) - 1`.

```
00  7001   set pins, 1             ; line idles high
01  4140   pull block              ; .wrap_target
02  7c00   set pins, 0     [6]     ; start bit
03  8007   ldi x, 7
04  3c00   out pins, 1     [6]     ; bit:
05  0084   jmp x-- bit
06  7c01   set pins, 1     [6]     ; stop bit ; .wrap
```

Line by line:

- **00** runs once after restart: the line goes high (UART idle). The wrap points skip it later.
- **01** waits for a byte; while the FIFO is empty it stalls and the line stays high.
- **02** drives the start bit and holds it 7 ticks; with **03** (1 tick, X = 7) the start bit is 8 ticks.
- **04** puts the next LSB on the pin for 7 ticks; **05** (1 tick) loops while X was not zero. 8 iterations, 8 ticks each.
- **06** drives the stop bit for 7 ticks; the wrap returns to **01**, whose tick completes 8.

Tick by tick, with tick 0 the tick on which `pull` completes:

| Tick | Instruction | Line |
|---|---|---|
| 0 | `pull block` | high (previous stop bit or idle) |
| 1 to 7 | `set pins, 0 [6]` | low: start bit |
| 8 | `ldi x, 7` | low |
| 9 to 15, 16 | `out` bit 0, `jmp` (X 7 to 6) | bit 0 |
| 9 + 8k to 16 + 8k | bit k | bit k |
| 65 to 72 | `out` bit 7, `jmp` falls through | bit 7 |
| 73 to 79 | `set pins, 1 [6]` | high: stop bit |
| 80 | `pull block` | high; next start bit at tick 81 if data is ready |

So a byte takes exactly 80 ticks, and back-to-back bytes leave no gap.

The waveform below is from the engine bench (`tb/03_engine/logs/test_uart_tx_s1_wave.txt`, cycles 14 to 41, column 0 = cycle 14). That test uses a shortened version of the same program without delays (2 ticks per bit) with `CLKDIV = 3`, so a tick comes every 4 clocks and a bit lasts 8 clocks; TX is pin 2 and the byte is 0x55. The `tick` row is high in the clock before each instruction takes effect. Column 4: the PULL loads 0x0055; column 8: the start bit; column 12: `ldi x, 7`; column 16: bit 0 (1) goes out; column 20: the jump counts X to 6; column 24: bit 1 (0).

```wave
clk  | pppppppppppppppppppppppppppp
tick | 0001000100010001000100010001
pc   | =...=...=...=...=...=...=... | 01 02 03 04 05 04 05
x    | =...........=.......=....... | 0 7 6
osr  | =...=...........=.......=... | 0000 0055 002a 0015
TX   | 1111111100000000111111110000
```

## Worked program 2: spi_controller_mode0

SPI mode 0: SCK idles low, data is read on the rising edge and changes on the falling edge. Configuration: `.side_set 1` with `SIDE_BASE` = SCK, `OUT_BASE` = MOSI, `IN_BASE` = MISO, `SET_BASE` = CS with `SET_COUNT = 1`, `OUT_RIGHT = 0`, `IN_RIGHT = 0`, `PULL_THRESH = 8`, 4 ticks per SCK period (`CLKDIV = 4` for 2.5 MHz at 50 MHz). The host pushes the byte count minus 1, then the bytes; one received byte per word comes back.

```
00  7001   set pins, 1         side 0       ; CS high, SCK low
01  4140   pull block          side 0       ; start: header = count - 1
02  3047   out x, 8            side 0
03  7000   set pins, 0         side 0       ; CS low
04  4140   pull block          side 0       ; byte:
05  8107   ldi y, 7            side 0
06  3200   out pins, 1         side 0 [1]   ; bit:
07  2800   in pins, 1          side 1
08  0906   jmp y-- bit         side 1
09  4040   push block          side 0
10  0084   jmp x-- byte        side 0
11  7201   set pins, 1         side 0 [1]   ; CS high
12  0001   jmp start           side 0
```

Line by line:

- **00** CS high, SCK low (every instruction also sets SCK by side-set).
- **01, 02** take the header. With shift-left and `PULL_THRESH = 8` the word 0x00NN is pulled as 0xNN00, so `out x, 8` gets NN: X = byte count - 1.
- **03** CS low: the frame starts.
- **04, 05** load one data byte (as 0xBB00) and Y = 7.
- **06** MOSI = the MSB, SCK low, for 2 ticks: the target has the bit well before the rising edge.
- **07** SCK rises (side 1) and in the same tick MISO is shifted into the ISR. IN reads the synchronized pin, so it sees MISO as it was just before this rising edge, as mode 0 requires.
- **08** SCK stays high one more tick; loop for 8 bits. The next **06** lowers SCK and changes MOSI on the same edge, which is the mode 0 falling edge.
- **09** SCK low, push the received byte (shift-left, so already right-aligned 0x00BB).
- **10** next byte while X was not zero.
- **11, 12** CS high for 2 ticks, back for the next frame.

Tick by tick for one byte, tick 0 being `pull block` at 04:

| Tick | Instruction | SCK | MOSI | Note |
|---|---|---|---|---|
| 0 | `pull block` | 0 | | OSR = 0xBB00 |
| 1 | `ldi y, 7` | 0 | | |
| 2, 3 | `out pins, 1 [1]` | 0 | bit 7 | setup half |
| 4 | `in pins, 1` | 1 | bit 7 | rising edge, sample MISO |
| 5 | `jmp y--` | 1 | bit 7 | |
| 2 + 4k to 5 + 4k | bit 7 - k, k = 0 to 7 | 0, 0, 1, 1 | bit 7 - k | 4 ticks per bit; last bit ends at tick 33 |
| 34 | `push block` | 0 | | byte to RX FIFO |
| 35 | `jmp x-- byte` | 0 | | next byte at tick 36 |

Inside a byte SCK has a clean 4-tick period (2 low, 2 high); between bytes SCK simply stays low 4 extra ticks, which SPI allows. The side-set waveform above shows exactly this bit loop. Modes 1 to 3 differ only in the side-set values and which instruction samples (`sw/examples/spi_controller_mode1.pasm` to `mode3`).

## Why the instruction set looks like this

| Choice | Alternatives and why not |
|---|---|
| 16-bit instructions | 32 bits would double program memory (the SRAM macro is 256 x 16) for fields no protocol needed; 8 bits cannot hold an opcode, a pin index and a delay. |
| 4-bit opcode, 14 used | 3 bits would not fit LDI and MARK, which make loop counts and timing measurement single instructions. The spare codes ran as NOP, which let MEM and later the far jumps, arithmetic and extra conditions be added without changing one word of the older programs. |
| 3-bit DS field split by `SIDE_COUNT` | A fixed split wastes bits: an SPI program spends them on a clock pin, a UART program on delays. A separate delay instruction would cost a tick and a word per bit. |
| One tick per instruction, no pipeline hazards | Exact timing by construction; a CPU-style pipeline would make timing depend on branches. |
| Stall instead of polling | `pull block`, `wait` and full FIFOs cost no loop instructions and keep the next edge exact. |
| Arithmetic, calls and data in the own memory | Added after 12 probe protocols and several device roles showed what a program could not do on the chip (`flex/FINDINGS.md`): compare, average and look up without the host. |
| Edge waits, timer, CRC, event vector in the ISA | Common protocol needs (device clocks, auto-baud, checksums, frame abort) without long software loops. |

The full comparison with the RP2040 PIO and TI PRU is in 12 Design decisions.

## How it was verified

`tb/03_engine` runs the RTL engine and the reference model `sw/pemu/iss.py` side by side and compares every register at every clock, on directed tests (`test_jmp_and_regs`, `test_side_set_delay`, `test_wait_irq_timer`, `test_shift_justify`, `test_fifo_backpressure`, `test_osre_loop`, `test_wrap_restart_clkdiv`, `test_event_vector`, `test_uart_tx`, CRC and line-coder tests) and random programs (`test_random`). All 16 planted engine bugs are caught (`results/sim/03_engine_bugs.txt`), for example `BUG_DELAY_EXTRA` (one tick too long, caught at cycle 6 by `dly`), `BUG_XDEC_BEFORE_TEST` (`jmp x--` testing the decremented value), `BUG_SIDE_ONLY_ON_DONE` (side-set lost while stalled), `BUG_EDGE_AS_LEVEL` and `BUG_WRAP_IGNORED`. The example programs themselves are checked against device models in `tb/06_system` (see 11 Verification).
