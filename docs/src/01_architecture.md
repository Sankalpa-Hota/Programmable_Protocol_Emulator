# 01 Architecture

PEMU is a protocol co-processor. A host (a microcontroller or PC) chooses the protocol, loads a short program and supplies or consumes the data over SPI. Four engines run those programs and move pins on exact clock cycles. No protocol is built into the hardware. This document explains how one architecture covers very different protocols, how it compares with earlier programmable I/O designs, what is new, and then every block, connection, pin and register. How an engine executes an instruction is in 03, and the instruction set in 02.

## How one architecture covers many protocols

A protocol is a pattern of pin changes in time plus some data processing. PEMU splits that work in three:

| Layer | Done by | Why there |
|---|---|---|
| Timing and pin pattern | the engine program, one instruction per tick, each instruction exactly one tick plus an optional delay | timing is exact by construction, so any clocked or timed protocol can be written as a program |
| Bit-level processing that a program would be too slow for | fixed hardware inside each engine: line coder (NRZI, Manchester, bit stuffing, differential pair), clock recovery, CRC unit | these run every bit at line rate; a program would need several instructions per bit |
| Bytes and packets | the host, through 4-word FIFOs, or a 128-byte packet buffer for line-rate bursts | the host is fast at data, the engine at timing |

The features each protocol class relies on:

| Feature | Clocked serial (SPI, I2C, JTAG) | Asynchronous (UART) | Line coded (USB, 10BASE-T) | Timing coded (WS2812, PS/2) |
|---|---|---|---|---|
| Cycle-exact program, fractional clock divider | SCK rate | baud rate (115200 at 50 MHz: CLKDIV 53) | bit rate (USB 1.5 Mbit/s, Ethernet 10 Mbit/s) | pulse widths |
| Side-set (up to 3 pins in the same tick as the instruction) | SCK, TCK edges | | | WS2812 pulse |
| Shift registers with autopush and autopull | data bits | data bits | data bits | data bits |
| Pin ownership and direction control | I2C open drain (SDA, SCL by direction) | | | |
| Line coder (TX) | | | NRZI, Manchester, bit stuffing, D+/D- or TD+/TD- pair, end of packet | |
| Clock recovery (RX) | | resync on edges | re-lock to edges, Manchester mid-bit window | |
| CRC unit | | | CRC16 (USB), CRC32 (Ethernet) | |
| Pin-event vector and edge waits | SPI target chip select | start bit | start of packet | PS/2 clock edges |
| Cycle timer | | auto-baud | | |
| Packet buffer | | | full Ethernet frames at line rate | |

### Worked examples, one per class

- **Clocked serial, SPI mode 0** (`sw/examples/spi_controller_mode0.pasm`, 16 lines): `OUT PINS, 1 side 0 [1]` changes MOSI while SCK is low, the next instruction raises SCK with side-set and samples MISO with `IN PINS, 1` in the same tick. Four ticks per SCK period. The other three modes move the edge to a different instruction. **I2C** (`i2c_controller.pasm`) uses the same idea with `SIDE_DIR = 1`, so side-set drives the SCL direction (open drain) and SDA is released or pulled low by direction only.
- **Asynchronous, UART TX** (`uart_tx.pasm`, 8 lines): pull a byte, `SET PINS 0` for the start bit, a loop of `OUT PINS, 1 [6]` and `JMP X--`, so each bit is exactly 8 ticks. The receiver waits for the start edge and samples mid-bit. Auto-baud measures the start bit with the cycle timer and writes CLKDIV from the host.
- **Line coded, low-speed USB send** (`usb_ls_tx.pasm`, 13 lines): with TX_MODE NRZI, STUFF_N 6 and TX_DIFF, `OUT PINS, 8` only shifts plain data bits. The coder adds the NRZI transitions, the stuffed zeros and the D-/D+ pair. CRC_ON_OUT feeds every data bit to the CRC unit, and the program sends `~CRC` at the end, then `SET PINS 0` waits for the coder to drain and drives end-of-packet (SE0). **10BASE-T** works the same way with Manchester, and its receiver takes each bit at the mid-bit edge. Frames longer than the FIFOs come from the packet buffer (`eth10_tx_buf.pasm`, `eth10_rx_buf.pasm`).
- **Timing coded, WS2812** (`ws2812.pasm`, 6 lines): one bit is 10 ticks. `OUT X, 1` takes the data bit while the line is low, the line goes high, and `JMP !X` either keeps it high 4 more ticks (a 1: 7 ticks high) or drops it early (a 0: 3 ticks high). Side-set and delays do all the timing. **PS/2** (`ps2_rx.pasm`, 6 lines) waits for each falling edge of the device's clock with `WAIT 0 EDGE 1`, shifts the data pin with `IN PINS, 1`, and pushes the 11-bit frame (start, 8 data, parity, stop) for the host to check.

## Prior work and how PEMU differs

| Design | What it is | What PEMU does differently |
|---|---|---|
| Bit-banging on a CPU | pins toggled by load, mask, store and branch instructions | a CPU needs several instructions per pin edge and its timing depends on interrupts and the pipeline. PEMU instructions take exactly one tick and run without a CPU. |
| RP2040 / RP2350 PIO (Raspberry Pi) | state machines with a small pin-oriented instruction set, side-set, delays, shift registers with autopush and autopull, 4-word FIFOs, a fractional clock divider. A 32-instruction memory is shared by the 4 state machines of a block. | PEMU keeps this proven engine model and adds per-engine hardware for the physical layer: line coder, receive clock recovery, CRC unit, pin-event vector and cycle timer. Each PEMU engine has its own 64-instruction SRAM. On PIO, USB and Ethernet line coding and CRC are done by instructions or by the CPU. |
| TI PRU-ICSS | 32-bit deterministic RISC cores with direct pin access, programmed in C or assembly | the PRU is a general processor, so protocols are firmware loops. PEMU engines are much smaller, their timing is exact by construction, and line coding and CRC are hardware. |
| NXP FlexIO | configurable shifters and timers that are wired together to emulate UART, SPI, I2C and similar | FlexIO is configured, not programmed, so protocol logic beyond what the shifters and timers express needs the CPU. PEMU engines run programs with branches, waits and events. |
| XMOS xCORE | multicore processors with hardware threads and ports that serialize, buffer and timestamp pin data | xCORE is a full processor family; protocols are software on threads. PEMU is a small fixed-function co-processor next to a host, with line coding and CRC in hardware. |

The comparison is limited to features we are sure of from the public descriptions of these designs.

## What is new in PEMU

| Feature | What it does | Why it matters for flexibility |
|---|---|---|
| Line coder in every engine | NRZ, NRZI and Manchester transmit, bit stuffing with either the USB rule (0 after six 1s) or the CAN rule (opposite bit after N equal bits), a differential pin pair, and raw writes that wait for the coder to drain (06) | One program can speak USB, Ethernet or CAN-style framing at line rate, and the program stays a plain data loop |
| Edge-timed Manchester receive built from existing counters | every accepted mid-bit edge delivers its bit, a 3/4-bit window (CLKDIV minus CLKDIV/4) rejects boundary edges, and the de-stuffing counter is reused to detect end of frame (06) | receive works with a 4 to 5 clock per bit budget and tolerates 1% rate error at 50 MHz, with no new flip-flops |
| CRC width taken from the polynomial | the highest set bit of POLY gives the width, so the same unit computes CRC5, CRC16 and CRC32, fed by the bits sent or received (05) | any CRC-protected protocol works without a protocol-specific checker |
| Packet buffer by lending a stopped engine's SRAM | an engine reads and writes its partner's 256 x 16 program memory with MEM instructions (02, 08) | line-rate bursts longer than the FIFOs (full Ethernet frames) without adding storage |
| Pin-event vector | a chosen pin edge makes the engine jump from any state, one shot, re-armed by the program (03) | the start of a packet or a chip select is never missed, even during a wait or a delay |

## Blocks

A real example: to send the byte 0x41 on a UART, the host sends one SPI frame (`0x30, 0x00, 0x41`) to PEMU; engine 0 then produces the 10 UART bits on `uo_out[1]`, each exactly 432 clocks long at 115200 baud. 00 PEMU at a glance follows that byte block by block.

The blocks:

| Block | File | Instances | Job |
|---|---|---|---|
| Top level | `src/project.v` (`tt_um_pemu_protocol_emulator`) | 1 | global registers (CTRL, CMD, IRQ, STATUS, ID, PINS), IRQ flags, pin crossbar, program-memory port sharing between host, owner and borrowing engine, SRAM read enables, buffer capture registers, 4-way register read select |
| Synchronizer | `src/pemu_sync.v` | 1 (16 bits wide) | two flip-flops on every input pin |
| Host SPI target | `src/pemu_host_spi.v` | 1 | turns SPI frames from the host into register writes and reads, program-memory writes and reads, FIFO pushes and pops |
| Engine slice | `src/pemu_slice.v` | 4 | one engine plus its own configuration registers and register read mux |
| Engine | `src/pemu_engine.v` | 4 (one per slice) | runs the protocol program: PC, X, Y, OSR, ISR, timer, CRC, line coder, event vector, packet-buffer pointer |
| FIFO | `src/pemu_fifo.v` | 8 (TX and RX per engine) | 4 words of 16 bits between host and engine |
| Program memory | `src/pemu_imem.v` | 4 | 256 x 16-bit IHP SRAM macro `RM_IHPSG13_1P_256x16_c2_bm_bist`, one per engine, also the packet buffer of the partner engine while its owner is stopped |
| Clock gate | `src/pemu_cg.v` | 64 | latch-based IHP clock gate `sg13cmos5l_lgcp_1` in front of each register group (03, 14) |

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
    u_sram : RM_IHPSG13_1P_256x16_c2_bm_bist | IHP SRAM macro, 256 x 16, synchronous | hw
```

The instance names `imem0.u_sram` to `imem3.u_sram` are the names the physical design flow uses to place the four macros (`src/config.json`); see 08 Program memory and SRAM.

## The block diagram

The first row is the control path from the host (register read data and MISO flow back along the same path). The second row is the pin path. The third row shows the program memories, which have two users.

```hflow
Host | SPI controller | you -SPI-> u_sync | 2 flops per pin -pins 8-10-> u_host | pemu_host_spi -reg bus, FIFOs-> Top + 4 slices | CTRL, CMD, IRQ, 4 x pemu_slice
Pins ui_in, uio_in | 16 inputs | you -sync-> u_sync | pins[15:0] -to all-> 4 x pemu_slice | run programs -out, dir, own-> Pin crossbar | top owner wins -drive-> uo_out, uio_out, uio_oe | outputs | you
u_host | program load | comp -write, read-> imem0 .. imem3 | one SRAM per engine | hw -instr-> pemu_slice e | fetches every clock -fetch_pc-> imem0 .. imem3 | host only while stopped | hw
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
| slice e | `imem` e | `fetch_pc[7:0]`, `fetch_en` | address of the instruction the engine will need next clock, and whether the PC can change (read enable) |
| slice e | `imem` e^1 | `buf_addr[7:0]`, `buf_we`, `buf_wdata[15:0]`, `buf_act`, `buf_rd` | packet buffer: the partner's memory, used only while the partner is stopped (08) |
| top capture register | slice e | `buf_q[15:0]`, `buf_ok`, `buf_rvalid` | buffer word captured one clock after the partner's memory output, and whether it is valid |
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
in: buf_q[15:0], buf_ok, buf_rvalid | top | packet-buffer word and handshake
in: pins_in[15:0] | u_sync | all 16 synchronized pins
in: irq_in[7:0] | top | shared IRQ flags
in: tx_push, tx_wdata[15:0], rx_pop | u_host | FIFO traffic from the host
out: cfg_rdata[15:0] | top read select | the addressed engine register
out: fetch_pc[7:0], fetch_en | imem e | next instruction address, read enable
out: buf_addr, buf_we, buf_wdata, buf_act, buf_rd | imem e^1 | packet-buffer access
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

Each engine has a 16-bit `OWN` register. For every pin, the crossbar in `src/project.v` combines the engines whose `OWN` contains that pin like chips on an open-drain wire: a 0 from any of them wins, and an engine that has released the pin leaves it to the others (09). A pin owned by nobody is an input on `uio` (`uio_oe = 0`) and drives 0 on `uo_out`. The priority is fixed and deterministic, so a "supervisor" engine 3 can override a pin of engine 0. When the host restarts an engine, its owned pins become outputs (direction 1), so push-pull programs need no setup instruction.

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

The host writes words with WRITE_IMEM (`0x5_`, address, high, low, ...). The low two command bits select the 64-word page, address bits [7:6] the engine and [5:0] the word. Each SRAM has one port. The owner engine fetches from it while running, the host may use it only while that engine is stopped (an access to a running engine's memory is refused and sets `HOST_ERR`), and the partner engine may borrow it as a packet buffer while it is stopped and the host is not using it. The host has priority over the borrowing engine, and an engine whose memory was lent waits one clock after it is enabled so that its own instruction is fetched again (08).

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
| 0x06 | TXLEVEL | read only | words waiting in each TX FIFO, 4 bits per engine, engine 0 in [3:0] |
| 0x07 | RXLEVEL | read only | words waiting in each RX FIFO, 4 bits per engine |

**Restart** (CMD bit e) puts engine e at `PC = START`; clears X, Y, the shift registers and their counts, the delay, the timer and the line coders; preloads the clock divider so the first instruction runs on the next clock after the engine is enabled; sets the engine's pin directions to `OWN`; and arms the pin-event vector. It does not change the configuration registers, the program, or the pin values already written. The usual start sequence (as in `tb/common/chip.py`) is: write CMD = `(mask << 4) | mask` to restart and clear the FIFOs, then set the bits in CTRL.

`HOST_ERR` is set by a PUSH to a full TX FIFO (the word is dropped), a POP from an empty RX FIFO (the host reads 0), or a program-memory access to a running engine. It stays set until CMD bit 8 clears it.

### Engine registers (in `src/pemu_slice.v`)

Engine e (0 to 3) has 16 registers at `0x10 * (e + 1) + offset`: engine 0 at 0x10 to 0x1F, engine 1 at 0x20 to 0x2F, engine 2 at 0x30 to 0x3F, engine 3 at 0x40 to 0x4F. All reset to 0 except WRAP.

| Offset | Name | Access | Bits |
|---|---|---|---|
| 0x0 | CLKDIV | r/w | [15:0] a tick every `CLKDIV + 1` clocks |
| 0x1 | WRAP | r/w | [15:8] `WRAP_TOP`, [7:0] `WRAP_BOTTOM`. After the instruction at `WRAP_TOP` the PC goes to `WRAP_BOTTOM`. Reset: top 63, bottom 0 |
| 0x2 | START | r/w | [7:0] PC loaded by restart; [11:8] `CLKFRAC`; [14] `TMR_TICK` |
| 0x3 | OUTCFG | r/w | [3:0] `OUT_BASE`; [8:4] `OUT_COUNT` (number of pins written by `MOV PINS` and `MOV PINDIRS`; `OUT` uses its own bit count); [9] `OUT_PHASE`; [10] `REL_START` |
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
| 0xE | EVCFG | r/w | pin-event vector: [15] `EV_EN`, [14] `EV_POL`, [13:12] `EV_SRC`, [11:8] `EV_PIN`, [7:0] `EV_PC` |
| 0xF | STATE | read only | [7:0] PC; [8] stalled; [9] delay pending |

The meaning of each field is taught where it is used: shift and FIFO fields in 04, CRC fields in 05, line coder fields in 06, pin and IRQ fields in 09, and the instruction fields (`*_BASE`, `*_COUNT`, `JMP_PIN`, `EVCFG`) in 02.

## Reset behaviour

`rst_n` is **synchronous** and active low: every register is written on a clock edge while `rst_n` is 0, so the clock must run during reset. After reset:

| What | State after reset |
|---|---|
| Engines | all disabled (CTRL = 0), PC 0, X = Y = 0, shift counts empty, timer 0, CRC 0 |
| Engine registers | 0, except WRAP (top 63, bottom 0) |
| Pins | owned by nobody: `uio_oe = 0` (all inputs), `uio_out = 0`, `uo_out[7:1] = 0`, MISO 0 |
| FIFOs | empty (pointers and counts reset; the data words have no reset because a word is always written before it is read, see 04) |
| IRQ flags, `HOST_ERR` | clear |
| Host interface | idle, waiting for CS_N to fall |
| Program memories | **not cleared**: SRAM contents are unknown after power-up and are kept over a reset |

Nothing relies on power-up values, because flip-flops do not power up at 0 on a real chip. The host must load programs after every power-up and after the design is selected again on the Tiny Tapeout chip.

## Clocking

There is one clock, `clk`, at 50 MHz (`CLOCK_PERIOD` 20 ns). Everything, including the SRAMs, runs on it.

- **Clock gating.** 64 latch-based clock gates (`sg13cmos5l_lgcp_1`) stop the clock of register groups that are idle: per engine the instruction registers, timer and divider, CRC, transmit coder, receive coder, buffer pointer, the configuration registers and each FIFO word, and per memory the buffer capture register. 2,344 of the 2,541 flip-flops sit behind a gate. Each gate's enable is the exact condition under which its registers can change, so the gated design behaves like the ungated one (proven by equivalence for the first version, 11). The clock tree is level balanced through the gates. The power saving is 3.4 to 6 times on protocol traffic (14, 18).
- **The host SPI clock is not a clock.** SCK is sampled through the synchronizer and its edges are found by comparing with the previous sample. This keeps one clock domain at the price of SCK at most clk / 8.
- **Engine ticks are enables, not clocks.** Each engine's 16-bit divider (with a 4-bit fraction) produces a one-clock `tick` every `CLKDIV + 1 + CLKFRAC/16` clocks on average.
- **Asynchronous inputs** (all 16 engine pins) pass through the two-flop synchronizer before any logic uses them.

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


Verification of the chip-level behaviour is described in 11.
