# 01 Chip architecture

This document shows every block of PEMU, every connection between them, the pin map, the complete register map, what reset does, how the chip is clocked, and why the chip is cut into these blocks. It stays at the level of blocks and wires. How an engine executes an instruction is in 03 Engine microarchitecture, and what each instruction does is in 02 Instruction set and programming.

## What the chip is made of

PEMU is a **protocol co-processor**. An outside host (a microcontroller or PC) does the thinking: it decides which protocol to speak, loads the program, and supplies and consumes the data. PEMU does the part a host cannot do well: changing and reading pins on exact clock cycles.

A real example: to send the byte 0x41 on a UART, the host sends one SPI frame (`0x30, 0x00, 0x41`) to PEMU; engine 0 then produces the 10 UART bits on `uo_out[1]`, each exactly 432 clocks long at 115200 baud. 00 PEMU at a glance follows that byte block by block.

The blocks:

| Block | File | Instances | Job |
|---|---|---|---|
| Top level | `src/project.v` (`tt_um_pemu_protocol_emulator`) | 1 | global registers (CTRL, CMD, IRQ, STATUS, ID, PINS), IRQ flags, pin crossbar, program-memory port sharing, 4-way register read select |
| Synchronizer | `src/pemu_sync.v` | 1 (16 bits wide) | two flip-flops on every input pin |
| Host SPI target | `src/pemu_host_spi.v` | 1 | turns SPI frames from the host into register writes and reads, program-memory writes and reads, FIFO pushes and pops |
| Engine slice | `src/pemu_slice.v` | 4 | one engine plus its own configuration registers and register read mux |
| Engine | `src/pemu_engine.v` | 4 (one per slice) | runs the protocol program: PC, X, Y, OSR, ISR, timer, CRC, line coder, event vector |
| FIFO | `src/pemu_fifo.v` | 8 (TX and RX per engine) | 4 words of 16 bits between host and engine |
| Program memory | `src/pemu_imem.v` | 4 | 64 x 16-bit IHP SRAM macro `RM_IHPSG13_1P_64x16_c2`, one per engine |

### Hierarchy

```tree
tt_um_pemu_protocol_emulator | src/project.v: global registers, IRQ flags, pin crossbar, read select | root
  u_sync : pemu_sync | 16 input pins, two flops each | hw
  u_host : pemu_host_spi | SPI target: commands, register bus, FIFO and program ports | comp
  eng[0..3].u_slice : pemu_slice | one per engine: config registers + read mux | comp
    u_eng : pemu_engine | PC, X, Y, OSR, ISR, timer, CRC, line coder, event vector | comp
      u_txf : pemu_fifo | TX FIFO, host to engine, 4 x 16 | obj
      u_rxf : pemu_fifo | RX FIFO, engine to host, 4 x 16 | obj
  imem0 .. imem3 : pemu_imem | program memory of engine 0 .. 3 | comp
    u_sram : RM_IHPSG13_1P_64x16_c2 | IHP SRAM macro, 64 x 16, synchronous | hw
```

The instance names `imem0.u_sram` to `imem3.u_sram` are the names the physical design flow uses to place the four macros (`src/config.json`); see 08 Program memory and SRAM.

## The block diagram

The first row is the control path from the host. The second row is the pin path. The third row shows the program memories, which have two users.

```hflow
Host | SPI controller outside the chip | you -SCK, CS_N, MOSI-> u_sync | pemu_sync, 2 flops x 16 pins -pins[8..10]-> u_host | pemu_host_spi -reg bus, tx_push, rx_pop-> Top registers + 4 slices | CTRL, CMD, IRQ; 4 x pemu_slice -reg_rdata, MISO-> u_host | read data back to the host
Pins ui_in, uio_in | 16 engine input pins | you -2-3 clocks-> u_sync | pins[15:0] -same 16 bits to all-> 4 x pemu_slice | each engine runs its program -pins_out, pins_dir, own-> Pin crossbar | highest-numbered owner wins -pin values, oe-> Pins uo_out, uio_out, uio_oe | to the outside world | you
u_host | program load and read-back | comp -imem_addr, imem_wdata-> imem0 .. imem3 | one SRAM per engine | hw -instr (16 bits)-> pemu_slice e | engine e fetches every clock -fetch_pc-> imem0 .. imem3 | address mux: host only while engine stopped | hw
```

### The connections, wire by wire

| From | To | Signals | Meaning |
|---|---|---|---|
| `ui_in`, `uio_in` | `u_sync` | `{ui_in, uio_in}` | the 16 engine input pins, raw |
| `u_sync` | every slice, `u_host`, PINS register | `pins[15:0]` | the same pins, synchronized |
| `u_sync` | `u_host` | `pins[8]`, `pins[9]`, `pins[10]` | host SCK, CS_N, MOSI |
| `u_host` | top registers and slices | `reg_we`, `reg_addr[7:0]`, `reg_wdata[15:0]` | register write bus |
| top read select | `u_host` | `reg_rdata[15:0]` | register read data (combinational) |
| `u_host` | `imem0..3` | `imem_we`, `imem_re`, `imem_addr[7:0]`, `imem_wdata[15:0]` | program memory access; `imem_addr[7:6]` picks the engine |
| `imem0..3` | `u_host` | `imem_q[e]`, selected by `imem_sel_q` | program read-back, one clock after the request |
| `u_host` | slice e | `tx_push[e]`, `tx_wdata[15:0]` | push a word into engine e's TX FIFO |
| slice e | `u_host` | `tx_full[e]` | TX FIFO full |
| `u_host` | slice e | `rx_pop[e]` | remove the head of engine e's RX FIFO |
| slice e | `u_host` | `rx_rdata[16e+15:16e]`, `rx_empty[e]` | head of the RX FIFO, and empty |
| `u_host` | top | `err_set` | a push to a full FIFO or a pop from an empty one: sets `HOST_ERR` |
| top | slice e | `en[e]`, `restart[e]`, `fclear[e]` | run, restart, clear FIFOs (from CTRL and CMD) |
| top | slice e | `cfg_we`, `cfg_addr[3:0]`, `cfg_wdata[15:0]` | the slice's own register write port (already decoded for this slice) |
| slice e | top | `cfg_rdata[15:0]` | the slice's selected register, for the 4-way read select |
| slice e | `imem` e | `fetch_pc[5:0]` | address of the instruction the engine will need next clock |
| `imem` e | slice e | `instr[15:0]` | the instruction at the engine's PC |
| slice e | crossbar | `pins_out[15:0]`, `pins_dir[15:0]`, `own[15:0]` | the engine's pin values, directions, and which pins it owns |
| top | every slice | `irq[7:0]` | the 8 shared IRQ flags |
| slice e | top | `irq_set[7:0]`, `irq_clr[7:0]` | flag set and clear requests |
| slice e | top | `stalled` | the engine's last attempted instruction could not finish (for STATUS) |
| crossbar | pads | `uio_out`, `uio_oe`, `uo_out[7:1]` | the chip's outputs |
| `u_host` | pad | `uo_out[0]` | MISO |

### One engine slice

Each slice keeps an engine and the roughly 180 bits of configuration that steer it side by side, so only a narrow bus crosses the chip to reach them.

```pins
block: pemu_slice | src/pemu_slice.v · engine + config registers + read mux
in: enable, restart, fifo_clear | top: CTRL, CMD | run, restart, clear this engine's FIFOs
in: cfg_we, cfg_addr[3:0], cfg_wdata[15:0] | top: decoded register bus | write one of 16 engine registers
in: instr[15:0] | imem e | instruction at PC
in: pins_in[15:0] | u_sync | all 16 synchronized pins
in: irq_in[7:0] | top | shared IRQ flags
in: tx_push, tx_wdata[15:0], rx_pop | u_host | FIFO traffic from the host
out: cfg_rdata[15:0] | top read select | the addressed engine register
out: fetch_pc[5:0] | imem e | next instruction address
out: pins_out, pins_dir, own | pin crossbar | values, directions, owned pins
out: irq_set[7:0], irq_clr[7:0] | top IRQ flags | flag requests
out: tx_full, rx_rdata[15:0], rx_empty | u_host | FIFO state for the host
out: stalled | top STATUS | engine is stalled
```

## Pin map

### The real pins

| Top port | Direction | Engine pin | Use |
|---|---|---|---|
| `clk` | in | | system clock, 50 MHz target |
| `rst_n` | in | | reset, active low, synchronous |
| `ena` | in | | always 1 when the design is selected; ignored |
| `ui_in[0]` | in | 8 (input) | host SPI SCK |
| `ui_in[1]` | in | 9 (input) | host SPI CS_N |
| `ui_in[2]` | in | 10 (input) | host SPI MOSI |
| `ui_in[7:3]` | in | 11 to 15 (input) | free engine inputs |
| `uo_out[0]` | out | (none) | host SPI MISO |
| `uo_out[7:1]` | out | 9 to 15 (output) | engine outputs, always driven |
| `uio_in[7:0]` | in | 0 to 7 (input) | read back of the bidirectional pins |
| `uio_out[7:0]` | out | 0 to 7 (output value) | engine output values |
| `uio_oe[7:0]` | out | 0 to 7 (direction) | 1 = drive the pin, 0 = let it float (input) |

### The engines' view: 16 engine pins

Programs never see port names; they see 16 **engine pins**, numbered 0 to 15, chosen so that every protocol program can name a pin with 4 bits.

```pins
block: engine pin space | as seen by every program
in: pins 0-7 | uio_in[7:0] | read the bidirectional pins
in: pins 8-15 | ui_in[7:0] | 8-10 are the host SPI, 11-15 free
out: pins 0-7 | uio_out, uio_oe | value and direction: push-pull or open drain
out: pins 9-15 | uo_out[7:1] | value only, always driven
out: pin 8 | not connected | uo_out[0] is MISO
```

Things to notice:

- **Pins 8 to 15 are two different wires for in and out.** Reading engine pin 9 reads `ui_in[1]` (the host CS_N); driving engine pin 9 drives `uo_out[1]`. So a UART transmitter on pin 9 and a UART receiver on pin 11 (`ui_in[3]`) are on separate wires, as the system bench uses them (`TX, RX = 9, 11` in `tb/06_system/test_system.py`).
- **Pins 0 to 7 are true bidirectional pins.** Their direction comes from the owning engine. This is what open-drain buses such as I2C need: the program keeps the output value at 0 and switches the direction (1 pulls the wire low, 0 lets the pull-up raise it). See 09 Pins, registers and IRQ.
- **The direction bit of pins 8 to 15 is ignored**: `uo_out` pins are always driven, 0 when nobody owns them.
- **Every engine can read every pin**, including the host SPI pins and pins driven by another engine, always through the synchronizer, so a pin change is seen 2 to 3 clocks after it happens.

### Who drives a pin: ownership

Each engine has a 16-bit `OWN` register. For every pin, the crossbar in `src/project.v` takes the value and direction from the **highest-numbered engine** whose `OWN` contains that pin. A pin owned by nobody is an input on `uio` (`uio_oe = 0`) and drives 0 on `uo_out`. The priority is fixed and deterministic, so a "supervisor" engine 3 can override a pin of engine 0. When the host restarts an engine, its owned pins become outputs (direction 1), so push-pull programs need no setup instruction.

## Data flow

### Host to engine to pin

1. The host sends a PUSH frame (`0x3e`, high byte, low byte, ...) for engine e. The host interface writes each 16-bit word into engine e's TX FIFO on the clock that completes its low byte (see 07 Host interface).
2. The engine takes words from the TX FIFO into its OSR with `PULL`, or automatically with **autopull** when an `OUT` finds the OSR empty (see 04 Shift registers and FIFOs).
3. `OUT PINS, n` moves n bits from the OSR to engine pins starting at `OUT_BASE`; `SET PINS` writes a constant; side-set moves up to 3 pins in the same tick. With the line coder on, `OUT PINS` bits go to a serializer that sends one bit per tick (see 06 Line coder).
4. The pin crossbar picks the owner's value and drives the port.

### Pin to engine to host

1. The pin is synchronized (2 flops).
2. `IN PINS, n` shifts n pins starting at `IN_BASE` into the ISR. `WAIT` and `JMP PIN` test single pins.
3. `PUSH`, or **autopush** when the ISR has collected enough bits, moves the ISR into the RX FIFO.
4. The host polls STATUS (bits [7:4]: RX FIFO not empty) and reads words with a POP frame (`0x4e`, then 2 bytes per word). A word leaves the FIFO only when the host clocks its first bit, so a frame that ends early loses nothing.

### Program load

The host writes words with WRITE_IMEM (`0x5_`, address, high, low, ...). Address bits [7:6] select the engine and [5:0] the word. Each SRAM has one port, which the engine uses every clock to fetch; the host may only use it while that engine is stopped (its CTRL bit is 0). An access to a running engine's memory is refused and sets `HOST_ERR`.

## Register map

The host reads and writes 16-bit registers by an 8-bit address over SPI (commands `0x1_` WRITE_REG and `0x2_` READ_REG, with auto-incrementing address). Reading an unused address returns 0. Writes to read-only registers are ignored.

### Global registers (in `src/project.v`)

| Addr | Name | Access | Bits |
|---|---|---|---|
| 0x00 | CTRL | read/write | [3:0] engine enable, one bit per engine. Reset 0 |
| 0x01 | CMD | write only (reads 0) | [3:0] restart engine e; [7:4] clear engine e's TX and RX FIFOs; [8] clear `HOST_ERR`. Bits act for one clock only |
| 0x02 | IRQ | read/write | read: [7:0] the 8 shared flags. Write: [7:0] 1 = clear flag, [15:8] 1 = set flag. Set wins over clear in the same clock |
| 0x03 | STATUS | read only | [3:0] TX FIFO full; [7:4] RX FIFO not empty; [11:8] engine stalled; [12] `HOST_ERR` |
| 0x04 | ID | read only | 0x5045 (the letters "PE") |
| 0x05 | PINS | read only | the 16 synchronized engine input pins |

**Restart** (CMD bit e) puts engine e at `PC = START`; clears X, Y, the shift registers and their counts, the delay, the timer and the line coders; preloads the clock divider so the first instruction runs on the next clock after the engine is enabled; sets the engine's pin directions to `OWN`; and arms the pin-event vector. It does not change the configuration registers, the program, or the pin values already written. The usual start sequence (as in `tb/common/chip.py`) is: write CMD = `(mask << 4) | mask` to restart and clear the FIFOs, then set the bits in CTRL.

`HOST_ERR` is set by a PUSH to a full TX FIFO (the word is dropped), a POP from an empty RX FIFO (the host reads 0), or a program-memory access to a running engine. It stays set until CMD bit 8 clears it.

### Engine registers (in `src/pemu_slice.v`)

Engine e (0 to 3) has 16 registers at `0x10 * (e + 1) + offset`: engine 0 at 0x10 to 0x1F, engine 1 at 0x20 to 0x2F, engine 2 at 0x30 to 0x3F, engine 3 at 0x40 to 0x4F. All reset to 0 except WRAP.

| Offset | Name | Access | Bits |
|---|---|---|---|
| 0x0 | CLKDIV | r/w | [15:0] a tick every `CLKDIV + 1` clocks |
| 0x1 | WRAP | r/w | [13:8] `WRAP_TOP`, [5:0] `WRAP_BOTTOM`. After the instruction at `WRAP_TOP` the PC goes to `WRAP_BOTTOM`. Reset: top 63, bottom 0 |
| 0x2 | START | r/w | [5:0] PC loaded by restart |
| 0x3 | OUTCFG | r/w | [3:0] `OUT_BASE`; [8:4] `OUT_COUNT` (number of pins written by `MOV PINS` and `MOV PINDIRS`; `OUT` uses its own bit count) |
| 0x4 | SETCFG | r/w | [3:0] `SET_BASE`; [6:4] `SET_COUNT` (pins written by `SET PINS` and `SET PINDIRS`; the SET data is 6 bits, so 0 to 6 are useful); line coder: [8:7] `TX_MODE` (0 off, 1 serial, 2 NRZI, 3 Manchester), [9] `TX_DIFF`, [12:10] `STUFF_N` (0 off), [13] `STUFF_ANY`, [14] `RX_SYNC`, [15] `RX_CODE` |
| 0x5 | SIDECFG | r/w | [3:0] `SIDE_BASE`; [5:4] `SIDE_COUNT` (0 to 3 side-set bits); [6] `SIDE_DIR` (side-set drives pin directions, for open-drain clocks) |
| 0x6 | INCFG | r/w | [3:0] `IN_BASE`; [7:4] `JMP_PIN` |
| 0x7 | SHIFTCFG | r/w | [0] `OUT_RIGHT`; [1] `IN_RIGHT`; [2] `AUTOPULL`; [3] `AUTOPUSH`; [7:4] `PULL_THRESH`; [11:8] `PUSH_THRESH` (0 means 16); [12] `CRC_ON_OUT`; [13] `CRC_ON_IN` |
| 0x8 | OWN | r/w | [15:0] pins whose output this engine drives |
| 0x9 | POLY_LO | r/w | CRC polynomial bits [15:0] |
| 0xA | POLY_HI | r/w | CRC polynomial bits [31:16] |
| 0xB | CRC_LO | read only | CRC register bits [15:0] |
| 0xC | CRC_HI | read only | CRC register bits [31:16] |
| 0xD | X | read only | the X register, for debug |
| 0xE | EVCFG | r/w | pin-event vector: [15] `EV_EN`, [14] `EV_POL`, [11:8] `EV_PIN`, [5:0] `EV_PC` (other bits read 0) |
| 0xF | STATE | read only | [5:0] PC; [8] stalled; [9] delay pending |

The meaning of each field is taught where it is used: shift and FIFO fields in 04, CRC fields in 05, line coder fields in 06, pin and IRQ fields in 09, and the instruction fields (`*_BASE`, `*_COUNT`, `JMP_PIN`, `EVCFG`) in 02.

## Reset behaviour

`rst_n` is **synchronous** and active low: every register is written on a clock edge while `rst_n` is 0, so the clock must run during reset. After reset:

| What | State after reset |
|---|---|
| Engines | all disabled (CTRL = 0), PC 0, X = Y = 0, shift counts empty, timer 0, CRC 0 |
| Engine registers | 0, except WRAP (top 63, bottom 0) |
| Pins | owned by nobody: `uio_oe = 0` (all inputs), `uio_out = 0`, `uo_out[7:1] = 0`, MISO 0 |
| FIFOs | empty |
| IRQ flags, `HOST_ERR` | clear |
| Host interface | idle, waiting for CS_N to fall |
| Program memories | **not cleared**: SRAM contents are unknown after power-up and are kept over a reset |

Nothing relies on power-up values, because flip-flops do not power up at 0 on a real chip. The host must load programs after every power-up and after the design is selected again on the Tiny Tapeout chip.

## Clocking

There is **one clock**, `clk`, with a 50 MHz target (`CLOCK_PERIOD` 20 ns in `src/config.json`). Everything, including the SRAMs, runs on it.

- **The host SPI clock is not a clock.** SCK is sampled through the synchronizer and its rising and falling edges are found by comparing with the previous sample. This keeps the design in one clock domain, at the price of the limit SCK at most clk / 8 (6.25 MHz at 50 MHz).
- **Engine ticks are enables, not clocks.** Each engine's 16-bit divider produces a one-clock `tick` pulse every `CLKDIV + 1` clocks; the engine registers still use `clk`. There are no derived or gated clocks, so static timing analysis has a single clock to check.
- **Asynchronous inputs** (all 16 engine pins) pass through the two-flop synchronizer before any logic uses them.

At 50 MHz the fastest tick is 20 ns (`CLKDIV = 0`) and the slowest is 65536 clocks (about 763 Hz). Common rates divide well: 115200 baud with 8 ticks per bit needs `CLKDIV = 53` (0.47% fast). 02 shows the calculation.

## What lives where

| State or function | Lives in | Why there |
|---|---|---|
| CTRL, CMD decode, IRQ flags, `HOST_ERR`, STATUS, ID, PINS | top (`src/project.v`) | shared by all engines or by the host |
| CLKDIV, WRAP, START, OUTCFG, SETCFG, SIDECFG, INCFG, SHIFTCFG, OWN, POLY, EVCFG | each slice (`src/pemu_slice.v`) | used only by that engine, so kept next to it |
| PC, X, Y, OSR, ISR, delay, divider, timer, CRC, line coder, event state | each engine (`src/pemu_engine.v`) | the engine's working state |
| TX and RX FIFOs | inside each engine | the engine pops TX and pushes RX every tick |
| Programs | 4 SRAM macros (`src/pemu_imem.v`) | one port each, read every clock by one engine |
| Pin crossbar | top | needs all four engines' outputs |
| SPI command decoding, address auto-increment, read prefetch | `src/pemu_host_spi.v` | the only block that knows the SPI protocol |

## Why this partitioning

### Programmable engines rather than a CPU, an eFPGA, or fixed blocks

| Option | What it would cost or break |
|---|---|
| Fixed UART, SPI and I2C blocks | Exactly what the competition does not want: the chip could never learn a new protocol. |
| A small CPU (RISC-V, 8051) bit-banging pins | Several instructions per pin change and timing that depends on the pipeline and branches; exact MHz-rate protocols are hard. The CPU alone would take much of the area before any I/O help. |
| eFPGA fabric | A few hundred lookup tables at most in this area, a heavy bitstream flow for users, and timing of a mapped design is not exact by construction. |
| **Four small engines with a pin-oriented instruction set (chosen)** | Each instruction takes exactly one tick plus an optional delay, so timing is exact by construction. Full protocols fit in 2 to 44 words. |

The full comparison, including what PEMU does differently from the RP2040 PIO and TI PRU, is in 12 Design decisions.

### Why four engines, each with its own memory

Four engines allow a protocol in both directions at once (UART TX and RX), a controller and a target together, or four unrelated protocols. Each engine fetches an instruction every clock, so each needs its own memory port: one shared single-port memory cannot feed four engines. The first version used one 64-word flip-flop memory with four read ports; moving to four 64 x 16 SRAM macros cut the measured design area from 463,600 to 339,800 um^2 and gave four times the memory (12 Design decisions, D4; 08 Program memory and SRAM).

### Why slices

Each engine's configuration (about 180 bits) used to sit in the top level, so several hundred configuration wires ran from the top across the chip into each engine. Moving the registers and their read mux into `pemu_slice` replaces those with a 21-wire write bus (`cfg_we`, `cfg_addr`, `cfg_wdata`) and one 16-bit read word per slice, which relieves routing congestion. Register addresses and behaviour did not change. The measurement is in 14 PPA and physical design.

### Why a host over SPI

The demo board's microcontroller has hardware SPI, so four pins (SCK, CS_N, MOSI, MISO) give full control of the chip and leave 16 engine pins for protocols. An on-chip CPU would cost area and still need a way to load its own program.

## How it was verified

The chip-level bench `tb/05_chip` drives the real top module only through its pins, with SPI frames from the reference host driver `tb/common/chip.py`:

| Test | What it checks |
|---|---|
| `test_registers` | reset values, the ID, the read/write mask of every engine register, read-only registers |
| `test_control` | IRQ register from host and engine, STATUS, CMD restart and FIFO clear, `HOST_ERR` |
| `test_imem` | program write and read-back for each engine, and that access to a running engine's memory is refused with `HOST_ERR` |
| `test_ownership_and_oe` | the crossbar: highest-numbered owner wins, unowned pins are inputs, `uio_oe` follows directions |
| `test_four_engines_random` | all four engines run random programs in lock step with four reference models inside the real top level |
| `test_uart_out_of_a_pin` | the first competition milestone: a UART transmitter out of a real output pin (`uo_out[1]`) |

Results are in `reports/sim/05_chip_regress.txt`. The method (reference model, coverage, planted bugs) is in 11 Verification.
