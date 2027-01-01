# PEMU instruction set: quick reference

Full description: [docs/src/02_instruction_set.md](src/02_instruction_set.md). Every hex word below was produced by the assembler (`python -m pemu asm`).

## Word format

```
 15    12 11   9 8                0
+--------+------+------------------+
|   OP   |  DS  |       ARG        |
+--------+------+------------------+
```

`DS` holds the side-set value in its top `SIDE_COUNT` bits and the delay in the rest.

| `.side_set` | Side-set bits | Delay range |
|---|---|---|
| 0 | none | 0 to 7 |
| 1 | DS[2] | 0 to 3 |
| 2 | DS[2:1] | 0 to 1 |
| 3 | DS[2:0] | 0 |

An instruction that does not stall takes `1 + delay` ticks. One tick is `CLKDIV + 1` system clocks.

## Instructions

| OP | Syntax | ARG bits | What it does | Example | Word |
|---|---|---|---|---|---|
| 0 | `jmp [cond,] label` | [8:6] cond, [5:0] address | Jump. cond: none, `!x`, `x--`, `!y`, `y--`, `x!=y`, `pin` (JMP_PIN high), `!osre` (OSR not empty). The target is in the same 64-word page | `jmp x-- loop` | `0080` |
| 1 | `wait pol src idx` | [8] pol, [7:6] src, [3:0] idx | Stall until the condition holds. src: `pin` (absolute pin), `inpin` (IN_BASE + idx), `irq` (flag, cleared when pol = 1), `edge` (rising if pol = 1 on IN_BASE + idx) | `wait 1 edge 0` | `11c0` |
| 2 | `in src, n` | [8:6] src, [3:0] n - 1 | Shift n bits into the ISR. src: `pins x y null timer crc isr osr` | `in pins, 8` | `2007` |
| 3 | `out dst, n` | [8:6] dst, [3:0] n - 1 | Shift n bits out of the OSR. dst: `pins x y null pindirs pc isr crc` | `out pins, 1` | `3000` |
| 4 | `push [iffull] [block\|noblock]` | [8] = 0, [7] iffull, [6] block | ISR to the RX FIFO | `push block` | `4040` |
| 4 | `pull [ifempty] [block\|noblock]` | [8] = 1, [7] ifempty, [6] block | TX FIFO to the OSR. noblock on empty loads X | `pull noblock` | `4100` |
| 5 | `mov dst, [~\|::\|%]src` | [8:6] dst, [5:4] op, [2:0] src | Copy, invert (`~`), bit-reverse (`::`) or read a shift count (`%isr`, `%osr`) or the IRQ flags (`irq`). dst: `pins x y crc pindirs pc isr osr` | `mov x, ~osr` | `5057` |
| 6 | `irq set\|clear\|wait n` | [7:6] mode, [2:0] flag | Set, clear, or set and wait for one of 8 shared flags | `irq wait 2` | `6082` |
| 7 | `set dst, value` | [8:6] dst, [5:0] value | 6-bit constant. dst: `pins x y event pindirs` (`event` arms the event vector) | `set pins, 1` | `7001` |
| 7 | `set tick, div\|rise\|fall\|both` | [8:6] = 5, [1:0] source | Where ticks come from: the divider, or the edges of JMP_PIN | `set tick, both` | `7143` |
| 8 | `ldi x\|y, value` | [8] reg, [7:0] value | Load an 8-bit constant | `ldi y, 200` | `81c8` |
| 9 | `mark` | none | Restart the cycle timer (read it with `in timer, 16`) | `mark` | `9000` |
| 10 | `nop` | none | Do nothing for one tick (plus delay) | `nop` | `a000` |
| 11 | `mem read\|write\|tell` or `mem seek n` | [7:6] mode, [5:0] address | Packet buffer in the partner engine's memory. `mem seek x` takes the address from X | `mem write` | `b040` |
| 11 | `mem read\|write\|seek n own` | [8] = 1 | The engine's own memory, while it runs. `seek n own` goes to word 192 + n | `mem read own` | `b100` |
| 12 | `jmp label` (another page), `call label` | [8] call, [7:0] address | Jump to any of the 256 words. `call` keeps the address of the next instruction (one level) | `call 200` | `c1c8` |
| 13 | `add\|sub\|and\|or\|xor\|cmp\|shr\|tst x\|y, v` | [8:6] operation, [5] y, [4] constant, [3:0] v | Arithmetic on X or Y. v: 0 to 15, or a source of `mov` | `add x, 1` | `d011` |
| 14 | `ret` | 0 | Continue after the last `call` | `ret` | `e000` |
| 14 | `jmp cond, label` | [8:6] cond, [5:0] address | cond: `c`, `!c` (flag), `!pin`, `txempty`, `rxfull`, `!isr` (ISR has no bits) | `jmp c, 5` | `e045` |

The flag after each operation: `add` carry; `sub` and `cmp` 1 if X or Y was less than v; `shr` (X or Y = v / 2) the bit
shifted out; `tst` 1 if X or Y and v have a bit in common. `cmp` and `tst` change only the flag; `and`, `or` and `xor` leave it.

With delay and side-set:

| Source | Word |
|---|---|
| `out pins, 1 [6]` | `3c00` |
| `.side_set 1` then `out pins, 1 side 0 [1]` | `3200` |
| `jmp x-- loop side 1 [1]` | `0a80` |

## Assembler directives

| Directive | Meaning |
|---|---|
| `.program name` | Program name |
| `.side_set n` | Number of side-set bits (0 to 3). Then every instruction needs `side v` |
| `.define NAME value` | Named constant |
| `.origin n` | Load address (default 0) |
| `.wrap_target` / `.wrap` | Loop for free: after the instruction before `.wrap`, continue at `.wrap_target` |
| `.word value` | A data word at this place |
| `.data` | Go on at word 192, where `mem seek 0 own` points |
| `label:` | Names the next instruction |
| `; text` or `# text` | Comment |

## Configuration fields used most

Set per engine by the host (register map in [09](src/09_pins_registers_irq.md)), or with `--cfg` in `python -m pemu sim`.

| Field | Meaning |
|---|---|
| `clkdiv` | Tick = `clkdiv + 1` clocks |
| `out_base`, `out_count` | Pins written by `out pins` and `mov pins` |
| `set_base`, `set_count` | Pins written by `set pins` |
| `side_base` | First side-set pin |
| `in_base` | First pin read by `in pins`, `wait inpin` and `wait edge` |
| `jmp_pin` | Pin tested by `jmp pin` |
| `out_right`, `in_right` | Shift direction (1 = LSB first) |
| `autopull`, `autopush`, `pull_thresh`, `push_thresh` | Automatic FIFO transfers and word size (0 means 16) |
| `own` | Pins this engine may drive (16-bit mask) |
| `tx_mode`, `stuff_n`, `rx_code` | Line coder: NRZI, Manchester, bit stuffing ([06](src/06_line_coder.md)) |
| `poly`, `crc_on_out`, `crc_on_in` | CRC unit ([05](src/05_crc_unit.md)) |
| `ev_en`, `ev_src`, `ev_pin`, `ev_pol`, `ev_pc` | Event vector. `ev_src`: 0 pin edge, 1 time-out (timer has reached Y, Y not 0), 2 stuffing violation, 3 pin edge or time-out |
| `rel_start` | 1: restart releases the owned pins (open-drain buses), 0: drives them |
| `tmr_tick` | 1: the timer counts ticks, 0: clocks |

## Global registers

| Address | Name | Bits |
|---|---|---|
| 0x00 | CTRL | [3:0] enable engine |
| 0x01 | CMD | [3:0] restart engine, [7:4] clear its FIFOs, [8] clear HOST_ERR |
| 0x02 | IRQ | read: flags; write: [15:8] set, [7:0] clear |
| 0x03 | STATUS | [3:0] TX full, [7:4] RX not empty, [11:8] stalled, [12] HOST_ERR |
| 0x04 | ID | 0x5045 |
| 0x05 | PINS | input pins |
| 0x06, 0x07 | TXLEVEL, RXLEVEL | words in each FIFO, 4 bits per engine |
