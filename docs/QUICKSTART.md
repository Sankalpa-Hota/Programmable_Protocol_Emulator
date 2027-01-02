# Write a custom protocol in 10 minutes

This walks through a new protocol from an empty file to a waveform. The protocol is a small pulse-width code, the same idea as 1-Wire or WS2812:

- the line idles high;
- every bit is 9 ticks and starts with the line going low;
- a 1 is 3 ticks low then 6 high, a 0 is 7 ticks low then 2 high;
- 8 bits per byte, LSB first.

No PEMU hardware knows this protocol. It is a 13-instruction program.

You need Python 3 and, for step 5, Verilator and GTKWave. Run the commands from the `sw/` folder.

## 1. Pick the pins and settings (1 minute)

One engine, one output pin. The program uses `set pins` for the line and `out y, 1` to take the next data bit, so the settings are:

| Setting | Value | Why |
|---|---|---|
| `set_base`, `set_count` | 0, 1 | `set pins` drives engine pin 0 |
| `out_right` | 1 | `out` takes the LSB first |
| `own` | 0x0001 | the engine may drive pin 0 |
| `clkdiv` | 0 | one tick per clock (raise it to slow the line down) |

## 2. Write the program (4 minutes)

Create `my_pulse.pasm` (the finished version is `examples/tutorial_pulse_tx.pasm`):

```
.program my_pulse
    set pins, 1             ; idle high
start:
    pull block              ; wait for a byte from the host
    ldi x, 7                ; 8 bits
bit:
    set pins, 0             ; every bit starts low
    out y, 1                ; next data bit
    jmp !y zero
    set pins, 1     [4]     ; bit 1: high after 3 ticks low
    jmp x-- bit             ; 3 + 5 + 1 = 9 ticks
    jmp start
zero:
    nop             [3]     ; bit 0: stay low for 7 ticks
    set pins, 1
    jmp x-- bit             ; 3 + 4 + 1 + 1 = 9 ticks
    jmp start
```

How to count ticks: every instruction takes one tick, plus its `[delay]`. A pin written by an instruction changes when that tick ends. So for a 1, the line is low during `set pins, 0`, `out` and `jmp` (3 ticks), then high for `set pins, 1 [4]` (5) and `jmp x--` (1). For a 0, the `nop [3]` adds 4 more low ticks, and the line is high only during the last `set` and `jmp`. Both bits take 9 ticks.

The full instruction list is in [ISA_QUICKREF.md](ISA_QUICKREF.md).

## 3. Assemble it (1 minute)

```
python -m pemu asm my_pulse.pasm
```

```
; my_pulse  origin 0  wrap 0..12  side_set 0  13 words
00  7001   set pins, 1             ; idle high
01  4140   pull block              ; wait for a byte from the host
02  8007   ldi x, 7                ; 8 bits
03  7000   set pins, 0             ; every bit starts low
...
```

Errors name the line, for example a delay too large for the side-set setting. Add `--hex my_pulse.hex` to write the words to a file.

## 4. Simulate it (2 minutes)

```
python -m pemu sim my_pulse.pasm --cfg set_base=0,set_count=1,own=1,out_right=1 --push 0xA5 --cycles 120 --vcd my_pulse.vcd
gtkwave my_pulse.vcd
```

`sim` runs one engine in the instruction-set simulator, which is the same model the RTL is checked against every clock in verification. `--push` puts words in the TX FIFO as if the host had sent them. The VCD has the 16 pins, their directions, the PC and the TX FIFO level.

## 5. See it on the real RTL (2 minutes)

`docs/waves` runs the same program on the whole chip in Verilator. The host loads it over the SPI port exactly as firmware would, then the decoded line is checked against the simulator:

```
cd ../docs/waves && make
```

```
tutorial: RTL low pulses [3, 7, 3, 7, 7, 3, 7, 3] decode to 0xA5 (expected 0xA5)
tutorial: RTL and simulator lines are equal over the 72 clocks of the byte
PASS
```

![Tutorial pulse protocol on the RTL](img/waves/tutorial_pulse.svg)

The PC row is the engine's program counter register. During a delay it already holds the next instruction's address.

## 6. Run it on the chip

The host does five things over SPI (frames in [07 Host interface](src/07_host_interface.md)):

1. Stop the engine: write `CTRL` (register 0x00).
2. Load the words with `WRITE_IMEM` (command `0x50 + page`, a page is 64 words, 0 to 3) at address `engine * 64 + word in the page`.
3. Write the engine's configuration registers (engine 0 at 0x10 to 0x1A, 0x1E for the event vector).
4. Restart the engine and clear its FIFOs with `CMD` (0x01), then enable it in `CTRL`.
5. Push data bytes with `PUSH` (command 0x30 + engine).

![Host SPI loading a program](img/waves/host_load.svg)

`docs/waves/waves.py` (function `stimulus`) is a complete host sequence in about 15 lines, and `tb/common/chip.py` is the one the tests use.

## Where to go next

- [ISA_QUICKREF.md](ISA_QUICKREF.md): every instruction on one page.
- [sw/examples](../sw/examples): 35 working programs (UART, SPI, I2C, JTAG, PS/2, WS2812, USB, Ethernet, parallel bus, CAN, NRZ, SWD, 1-Wire), each with its pins and settings in the header.
- [10 Protocol cookbook](src/10_protocol_cookbook.md): how each example works, line by line.
- Hardware help for harder protocols: line coding and bit stuffing ([06](src/06_line_coder.md)), CRC ([05](src/05_crc_unit.md)), and the pin-event vector and cycle timer ([02](src/02_instruction_set.md)).
