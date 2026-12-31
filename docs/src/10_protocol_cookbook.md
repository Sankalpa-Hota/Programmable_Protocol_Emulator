# 10 Protocol cookbook

This document shows how real protocols run on PEMU. For each protocol program in `sw/examples/` it explains the protocol from zero, the pins and engine settings, every line of the program with its timing in ticks, what the host pushes and pops, a waveform taken from a real simulation log, and how the program was checked.

The instruction set, the tick, side-set, delays, autopull and autopush, and the host SPI commands are taught in 01 Architecture and instruction set. This document uses them without explaining them again. The verification method (reference model, coverage, planted bugs) is in 11 Verification.

## How to read this cookbook

A few words used in every section:

- **Engine pin**: one of the 16 pins an engine sees. Pins 0 to 7 are the bidirectional `uio[0..7]`. Pins 11 to 15 are inputs `ui[3..7]` and pins 9 to 15 are outputs `uo[1..7]`. Pins 8 to 10 as inputs carry the host SPI.
- **Tick**: one step of an engine. A tick comes every `CLKDIV + 1` system clocks. An instruction takes one tick plus its delay `[n]`.
- **System clock**: 50 MHz (20 ns) in every test here.
- **Device model**: a Python model in `tb/common/protocols.py` that implements the protocol from its standard, in real time (nanoseconds). The models know nothing about PEMU programs, so they check what a real device would see.
- **Event waveform**: the file `tb/06_system/logs/<test>_s1_wave.txt`. It has one row each time a watched pin changes, with the time in ns. The waveforms in this document are drawn from those rows: each column is one fixed time step (given before each figure), and the value in a column is the value in the log at that time. Columns are numbered from 0.

Every test in this document is in `tb/06_system/test_system.py`. It drives the whole chip (`tt_um_pemu_protocol_emulator`) only through its pins, and the host side goes through the real host SPI port, as the demo board's microcontroller would. The host driver is `tb/common/chip.py`.

### Summary of the programs

| Program | Protocol and role | Words | Engine and pins in the test | Tick | Checked by |
|---|---|---|---|---|---|
| `uart_tx.pasm` | UART 8N1 transmitter | 7 | eng 0, TX = pin 9 (`uo[1]`) | 1/8 bit | `UartMonitor` |
| `uart_rx.pasm` | UART 8N1 receiver, framing error | 12 | eng 1, RX = pin 11 (`ui[3]`) | 1/8 bit | `uart_send` |
| `uart_autobaud.pasm` | measures an unknown baud rate | 7 | eng 1, RX = pin 11 | 1 clock | `uart_send` at 76800 baud |
| `spi_controller_mode0..3.pasm` | SPI controller, modes 0 to 3 | 13 | eng 2, SCK 0, MOSI 1, MISO 2, CS 3 | 1/4 SCK | `SpiPeripheral` |
| `spi_target_mode0.pasm` | SPI target (the chip is the device) | 14 | eng 0, MOSI 11, SCK 12, CS 13, MISO 10 | 1 clock | `SpiControllerModel` |
| `i2c_controller.pasm` | I2C controller, open drain | 44 | eng 0, SDA 4, SCL 5 | 1/8 SCL | `I2cEeprom` |
| `ps2_rx.pasm` | PS/2 receiver (device clocked) | 5 | eng 2, DATA 11, CLK 12 | 1 clock | `ps2_device_send` |
| `ps2_host.pasm` | PS/2 host, both directions: frames in, commands out with ACK | 33 | eng 0, DATA 6, CLK 7, open drain | 1 us | `Ps2Device` |
| `ws2812.pasm` | WS2812 LED data | 4 | eng 3, DIN = pin 15 (`uo[7]`) | 120 ns | `Ws2812Monitor` |
| `jtag.pasm` | JTAG TAP driver | 2 | eng 0, TDI 0, TMS 1, TCK 2, TDO 3 | 1/4 TCK | `JtagTap` |

### How the host runs any program

Every test follows the same five steps, done by `Chip.load` and `Chip.start` in `tb/common/chip.py`:

```hflow
Assemble | sw/pemu/asm.py -program words-> Stop engine | CTRL bit = 0 -write IMEM-> Configure | CLKDIV, pins, SHIFTCFG, OWN -CMD-> Restart | PC = START, FIFOs cleared -CTRL-> Run | push and pop words | you
```

`load_example(name, origin)` in `sw/pemu/library.py` assembles a program from `sw/examples/`. `clkdiv_for(f_clk, f_tick)` returns the `CLKDIV` value for a wanted tick rate, as `round(f_clk / f_tick) - 1`, and the tick rate actually reached. Data then flows with `Chip.push_flow` (it reads STATUS before each word and waits while the TX FIFO is full, as real host firmware must) and `Chip.pop_wait` (it waits until the RX FIFO has a word).

Each test ends by checking that the chip's `HOST_ERR` flag is 0, so no test ever overflowed a TX FIFO or popped an empty RX FIFO.

## 1. UART transmitter

### What UART is

A UART (universal asynchronous receiver transmitter) sends bytes on one wire with no clock wire. Both ends agree on a speed, the **baud rate** (bits per second). The line rests high (**idle**). A byte is a **frame** of 10 bits in the common "8N1" format: a **start bit** (low), 8 data bits with the least significant bit (LSB) first, no parity bit, and a **stop bit** (high). The receiver sees the falling edge of the start bit and then samples each bit in its middle.

### Pins and configuration

```pins
block: uart_tx | engine 0 · 7 words · 8 ticks per bit
in: TX FIFO word | host (push) | one byte per word, 0x00 to 0xFF
out: TX = engine pin 9 | uo[1], UartMonitor | idle high, 8N1 frames
```

| Setting | Value | Why |
|---|---|---|
| `OUT_BASE`, `SET_BASE` | 9 (`uo[1]`) | OUT drives data bits, SET drives start, stop and idle levels |
| `SET_COUNT` | 1 | SET writes one pin |
| `OUT_RIGHT` | 1 | shift right: LSB first, as UART needs |
| `OWN` | `1 << 9` | engine 0 drives `uo[1]` |
| `CLKDIV` | `round(50 MHz / (8 x baud)) - 1` | 8 ticks per bit: 53 for 115200 baud, 5 for 1 Mbaud |

### The program line by line

```
    set pins, 1             ; line idles high
.wrap_target
    pull block              ; wait for a byte (line stays high = stop bit / idle)
    set pins, 0     [6]     ; start bit: 7 ticks + 1 tick for the ldi = 8 ticks
    ldi x, 7
bit:
    out pins, 1     [6]     ; data bit: 7 ticks here + 1 tick for the jmp = 8 ticks
    jmp x-- bit
    set pins, 1     [6]     ; stop bit: 7 ticks + 1 tick for the pull = 8 ticks
.wrap
```

| Line | Ticks | What happens |
|---|---|---|
| `set pins, 1` | 1 | runs once after restart: the line goes high (idle) |
| `pull block` | 1, or a stall | takes the next byte from the TX FIFO into the OSR. If the FIFO is empty the engine stalls here and the line stays high, which is both the stop bit and idle |
| `set pins, 0 [6]` | 7 | start bit begins |
| `ldi x, 7` | 1 | bit counter; the start bit has now lasted 8 ticks |
| `out pins, 1 [6]` | 7 | the next data bit (LSB first) appears on the pin |
| `jmp x-- bit` | 1 | jumps while X was not 0, then decrements X: 8 data bits, each 8 ticks |
| `set pins, 1 [6]` | 7 | stop bit; with the `pull` that follows it lasts 8 ticks |

The program never counts time with a loop: the delay fields make every bit exactly 8 ticks. `.wrap` returns to `pull` with no jump instruction, so the frame has no extra tick.

### Host side

The host pushes one byte per word with `Chip.push_flow(0, data)`. Nothing comes back.

### Waveform

RTL simulation of the whole chip (`docs/waves`), with the program loaded over the host SPI port and 0xA5 pushed into the TX FIFO:

![UART TX on the RTL](../img/waves/uart_tx.svg)

The text waveform below is from the system bench. At 1 Mbaud (`CLKDIV` 5, tick 120 ns, bit 960 ns), in this window the byte 0x55 is sent: column 1 is the start bit, columns 2 to 9 are the data bits 1, 0, 1, 0, 1, 0, 1, 0 (LSB first) and column 10 is the stop bit. Source: `tb/06_system/logs/test_uart_tx_s1_wave.txt`, 978250 to 988810 ns, one column per 960 ns.

```wave
tx     | 101010101011
bit    | ============ | idle start b0 b1 b2 b3 b4 b5 b6 b7 stop stop
```

### How it was verified

`test_uart_tx` sends 0x00, 0xFF, 0x55, 0xA3, 0x7E, 0x81 at 115200 baud and at 1 Mbaud. `UartMonitor` decodes the pin: it finds each falling edge, samples the middle of each bit at the nominal baud rate, and records a framing error if the stop bit is low. The test checks the decoded bytes and that the error list is empty (coverage bins `uart_tx_115200`, `uart_tx_1M`).

Two notes from the numbers. At 50 MHz the dividers are integers, so 115200 baud is really 115741 baud (0.5 percent fast) and "1 Mbaud" is really 1.042 Mbaud (4.2 percent fast). The monitor, which samples at the exact rate, still decodes every byte, but 4 percent uses most of a UART's timing margin; for exact rates choose a clock that is a multiple of 8 x baud (the fractional divider idea is evaluated in 14 PPA and physical design). Second, before the program runs, `uo[1]` is driven 0 (an unowned `uo` pin drives 0, and restart makes owned pins outputs at 0), so a receiver may see one break condition at power-up; `uart_rx` below is written to ignore exactly this.

## 2. UART receiver, with a framing error

### What the receiver must do

It must find the falling edge of the start bit, wait 1.5 bit times to reach the middle of data bit 0, sample 8 bits one bit time apart, and check that the stop bit is high. If the stop bit is low the frame is broken (a **framing error**): the byte must be dropped and the receiver must wait for the line to go idle before it trusts another falling edge.

### Pins and configuration

| Setting | Value | Why |
|---|---|---|
| `IN_BASE`, `JMP_PIN` | 11 (`ui[3]`) | IN samples RX; `jmp pin` tests the stop bit |
| `IN_RIGHT` | 1 | bits enter from the left, so the first bit (LSB) ends in bit 0 after justification |
| `OWN` | 0 | the receiver drives nothing |
| `CLKDIV` | same as `uart_tx` | 8 ticks per bit |

### The program line by line

The address of each instruction is given because the waveform shows the program counter.

```
0       wait 1 inpin 0          ; the line must be idle (high) once before any start bit is trusted
.wrap_target
1 start: wait 0 inpin 0         ; start bit begins (falling line)
2       ldi x, 7        [7]     ; wait into the middle of bit 0:
3       nop             [2]     ;   the first IN runs 12 ticks after the edge = 1.5 bit times
4 bit:  in pins, 1      [6]     ; sample in the middle of the bit; 8 ticks per loop
5       jmp x-- bit
6       jmp pin good            ; middle of the stop bit: must be high
7       irq set 0               ; framing error
8       wait 1 inpin 0          ; wait for idle before looking for the next start bit
9       mov isr, null           ; drop the bad byte
10      jmp start
11 good: push block             ; deliver the byte
.wrap
```

Tick timing, counted from the tick T at which `wait 0 inpin 0` sees the line low:

| Tick | Instruction | Meaning |
|---|---|---|
| T | `wait 0 inpin 0` finishes | start bit seen |
| T+1 to T+8 | `ldi x, 7 [7]` | 8 ticks |
| T+9 to T+11 | `nop [2]` | 3 ticks |
| T+12 | first `in pins, 1` | 12 ticks = 1.5 bits after the edge: middle of bit 0 |
| T+12+8k | k-th `in` | each loop is `in [6]` (7 ticks) plus `jmp` (1 tick) |
| T+76 | `jmp pin good` | 9.5 bits after the edge: middle of the stop bit |
| T+77 | `push block` | byte to the RX FIFO, then `.wrap` back to address 1 |

The engine is back at `wait 0` at tick T+78, two ticks before the stop bit ends, so back-to-back frames are never missed. The first instruction (address 0) is outside the wrap loop: it runs once after restart and protects against a line that is low at power-up.

The host reads each byte as a plain 0x00 to 0xFF: with `IN_RIGHT` = 1 and 8 bits in the ISR, the PUSH moves the word down by 16 - 8 = 8 bits (data justification, see 01 Architecture and instruction set).

### Host side

`Chip.pop_wait(1, n)` returns the received bytes. A framing error sets IRQ flag 0: the host reads register IRQ (0x02), sees bit 0, and clears it by writing 0x0001 to IRQ.

### Waveforms

Normal byte at 115200 baud (`CLKDIV` 53, one tick = 1080 ns): the start bit begins in column 1, `wait 0` finishes in column 1 (pc becomes 2), `ldi` runs in column 2 (pc 3), and the first `in` runs in column 13, which puts bit 0 (a 1) into the top of the ISR (`isr1` = 32768, printed in decimal as in the log). Source: `tb/06_system/logs/test_uart_rx_s1_wave.txt`, 103950 to 128790 ns, one column per tick (1080 ns).

```wave
rx     | 100000000111111110000000
pc1    | ===.......=..=......==.. | 1 2 3 4 5 4 5
isr1   | =............=.......=.. | 0 32768 16384
```

The measured sample point is 13720 ns after the line fell, which is 1.58 bit times: the extra 0.08 bit is the synchronizer (2 to 3 clocks) plus waiting for the next tick.

Framing error at 1 Mbaud (`CLKDIV` 5, one tick = 120 ns): the stop bit of 0x5A is low; the bit loop ends in column 9 (pc 6), `jmp pin good` finds the line low and falls through to `irq set 0` (pc 7, column 10), the engine waits at pc 8 until the line goes high in column 17, then `mov isr, null` clears the ISR in column 18 and the engine returns to address 1. Source: same log, 705570 to 708330 ns, one column per tick (120 ns).

```wave
rx     | 000000000000000001111111
pc1    | ===......===.....===.... | 5 4 5 6 7 8 9 10 1
isr1   | =.=...............=..... | 46080 23040 0
```

### How it was verified

`test_uart_rx` drives frames from `uart_send` (a UART transmitter model that holds each bit for exactly 1e9 / baud ns) at 115200 and 1 Mbaud and checks the popped bytes 0x31, 0xC4, 0x00, 0xFF. Then it sends 0x5A with a low stop bit, checks that IRQ flag 0 is set, clears it, sends 0x77 and checks that exactly 0x77 is received (the bad byte was dropped and the receiver recovered). Bins: `uart_rx_115200`, `uart_rx_1M`, `uart_rx_framing_error`.

This test found a real design issue: at 115200 baud the first instruction after a restart ran a whole divider period late (see I4 in 13 Issue log). The `pc1` column added to this event waveform is what showed it.

## 3. UART auto-baud

### What auto-baud is

Sometimes the receiver does not know the baud rate. The sender then starts with a known **sync character**, usually 0x55. Its start bit (0) is followed by bit 0 (1), so the start bit is exactly one bit time long. Measuring that low pulse gives the bit time.

### Pins and configuration

`IN_BASE` = 11 (RX), `CLKDIV` = 0 (one tick per clock, so the measurement is in system clocks), `OWN` = 0.

### The program line by line

```
    wait 1 inpin 0          ; idle line first
    wait 0 edge 0           ; start bit begins
    mark
    wait 1 edge 0           ; start bit ends (bit 0 of an odd byte is 1)
    in timer, 16
    push block
end:
    jmp end
```

| Line | What happens |
|---|---|
| `wait 1 inpin 0` | ignore a line that is low at start-up |
| `wait 0 edge 0` | finishes on the clock the falling edge arrives through the synchronizer (clock E1) |
| `mark` | runs at E1 + 1 and restarts TIMER, which then counts every clock |
| `wait 1 edge 0` | finishes on the clock the rising edge arrives (clock E2) |
| `in timer, 16` | runs at E2 + 1 and reads E2 - E1: the distance between the two edges in clocks |
| `push block` | the result goes to the host |
| `jmp end` | parks the engine |

Both edges pass through the same two-flop synchronizer, so its 2 to 3 clock delay cancels and the result is the true bit time to within one clock. Any odd byte works, because only bit 0 must be 1.

### Host side

The host pops the measurement, sets `CLKDIV = round(clocks / 8) - 1`, loads `uart_rx` on the same engine and starts it. In the test the measurement was 651 clocks (the true value at 76800 baud is 651.04), giving `CLKDIV` 80 (log line in `tb/06_system/logs/test_uart_autobaud_s1.log`).

### Waveform

The sync byte 0x55 at 76800 baud: column 1 to 2 is the start bit (low), then the bits alternate 1, 0, 1, 0 (each two columns), and the stop bit is high from column 19. Source: `tb/06_system/logs/test_uart_autobaud_s1_wave.txt`, 93400 to 243130 ns, one column per half bit (6510 ns).

```wave
rx     | 100110011001100110011111
```

### How it was verified

`test_uart_autobaud` sends 0x55 at 76800 baud (a rate the program was not told), checks that the measurement is within 1.5 clocks of 651.04, then receives 0x12, 0xEF, 0x80 with `uart_rx` at the measured rate (bin `uart_autobaud`).

## 4. SPI controller, modes 0 to 3

### What SPI is

SPI (serial peripheral interface) uses a clock. The **controller** drives SCK (clock), MOSI (controller out, peripheral in) and CS (chip select, active low). The **peripheral** drives MISO (peripheral out). While CS is low, each SCK cycle moves one bit each way, most significant bit (MSB) first here.

The **mode** fixes the clock details:

| Mode | CPOL (SCK idle level) | CPHA | Data is sampled on | Data changes on |
|---|---|---|---|---|
| 0 | 0 | 0 | leading (rising) edge | trailing edge; first bit before the first edge |
| 1 | 0 | 1 | trailing (falling) edge | leading edge |
| 2 | 1 | 0 | leading (falling) edge | trailing edge; first bit before the first edge |
| 3 | 1 | 1 | trailing (rising) edge | leading edge |

### Pins and configuration

```pins
block: spi_controller_mode0..3 | engine 2 · 13 words · 4 ticks per SCK
in: TX FIFO words | host (push) | byte count - 1, then the bytes
in: MISO = pin 2 | uio[2], SpiPeripheral | read by IN
out: SCK = pin 0 | uio[0] | side-set
out: MOSI = pin 1 | uio[1] | OUT
out: CS = pin 3 | uio[3] | SET, active low
out: RX FIFO words | host (pop) | one received byte per byte sent
```

| Setting | Value | Why |
|---|---|---|
| `SIDE_BASE` | 0 (SCK) | one side-set bit moves SCK in the same tick as the data instruction |
| `OUT_BASE`, `IN_BASE`, `SET_BASE` | 1, 2, 3 | MOSI, MISO, CS; `SET_COUNT` 1 |
| `OUT_RIGHT`, `PULL_THRESH` | 0, 8 | MSB first; a pulled word is justified up by 8, so the host writes 0x00 to 0xFF |
| `IN_RIGHT` | 0 | MSB first; 8 bits shifted in from the right are already right-aligned |
| `OWN` | SCK, MOSI, CS | MISO is an input |
| `CLKDIV` | 4 | 10 MHz ticks, 4 ticks per SCK: 2.5 MHz |

### The program line by line (mode 0)

```
.side_set 1
.define IDLE 0
.define ACT 1
    set pins, 1         side IDLE       ; CS high, SCK idle
start:
    pull block          side IDLE       ; frame header: byte count - 1
    out x, 8            side IDLE       ; (OSR is left-justified, so take the 8 header bits)
    set pins, 0         side IDLE       ; CS low
byte:
    pull block          side IDLE
    ldi y, 7            side IDLE
bit:
    out pins, 1         side IDLE [1]   ; MOSI changes while SCK is idle
    in pins, 1          side ACT        ; leading edge: sample MISO
    jmp y-- bit         side ACT
    push block          side IDLE       ; received byte
    jmp x-- byte        side IDLE
    set pins, 1         side IDLE  [1]  ; CS high
    jmp start           side IDLE
```

| Line | Ticks | What happens |
|---|---|---|
| `set pins, 1` | 1 | CS high once after restart |
| `pull block` / `out x, 8` | 2 | the header word (byte count - 1) goes to X |
| `set pins, 0` | 1 | CS low: frame starts |
| `pull block` / `ldi y, 7` | 2 | next byte to send; bit counter |
| `out pins, 1 side IDLE [1]` | 2 | MOSI shows the next bit; SCK idle for 2 ticks |
| `in pins, 1 side ACT` | 1 | SCK leading edge; MISO sampled in the same tick |
| `jmp y-- bit side ACT` | 1 | SCK stays active; 4 ticks per bit in total |
| `push block` | 1 | the received byte goes to the RX FIFO |
| `jmp x-- byte` | 1 | more bytes? |
| `set pins, 1 [1]` / `jmp start` | 3 | CS high, wait for the next header |

The four mode files differ only in two places. Modes 2 and 3 swap the side-set levels (`.define IDLE 1`, `.define ACT 0`), which inverts SCK. Modes 1 and 3 put `side ACT` on the `out` (data changes on the leading edge) and `side IDLE` on `in` and `jmp` (sample on the trailing edge).

A stalled instruction still applies its side-set value. So when the host is late with the next byte, `pull block side IDLE` holds SCK at its idle level: a slow host makes a slower frame, never a broken one. The waveform logs show such pauses between bytes.

### Host side

The host pushes the header `len(frame) - 1` and then the bytes with `push_flow(2, ...)`, and pops one word per byte. Example from the test: push `[2, 0x9F, 0x00, 0x5A]`, pop `[0x3C, 0xA5, 0x96]`.

### Waveforms

Mode 0 on the RTL (`docs/waves`), one byte 0xA5 after the header word:

![SPI mode 0 on the RTL](../img/waves/spi_mode0.svg)

Mode 0, first byte 0x9F (1001 1111): MOSI shows bit 7 in column 1, SCK rises in columns 2, 4, 6 and so on (the device samples there), and MISO carries the device's 0x3C (0011 1100) from column 5. Source: `tb/06_system/logs/test_spi_modes_s1_wave.txt`, 108290 to 111690 ns, one column per 200 ns (2 ticks).

```wave
cs     | 000000000000000000
sck    | 001010101010101010
mosi   | 011000011111111111
miso   | 000001111111100001
```

Mode 3, same byte: SCK idles high (column 0), its first edge (falling, column 1) is the leading edge where MOSI changes, and data is sampled on the rising edges. Source: same log, 595430 to 598830 ns, one column per 200 ns.

```wave
cs     | 000000000000000000
sck    | 101010101010101011
mosi   | 011000011111111111
miso   | 100001111111100000
```

### How it was verified

`test_spi_modes` loads each mode in turn and runs the frame `[0x9F, 0x00, 0x5A]` against `SpiPeripheral`, a mode-aware device model that answers 0x3C, 0xA5, 0x96. It checks the bytes the device received on MOSI, the bytes the host popped, and the model's error list, which includes a check that SCK is at the CPOL idle level when CS falls. Bins `spi_mode0` to `spi_mode3`.

## 5. SPI target, with the CS event vector

### What changes when the chip is the device

Now an outside controller drives CS, SCK and MOSI, and PEMU only drives MISO. The program cannot choose the timing: it must follow the controller's clock, and it must be ready for CS to rise at any moment, even in the middle of a byte. In mode 0 the first MISO bit must be on the wire before the first SCK edge, so the next reply byte must be fetched before the program can know whether the frame goes on.

PEMU has a **pin-event vector** for this (see 01 Architecture and instruction set and D11 in 12 Design decisions): when a chosen pin makes a chosen edge, the engine abandons whatever it is doing (a blocked WAIT, a long delay) and jumps to a fixed address. Partial input bits are dropped; X, Y and the FIFOs are kept. The vector is **one-shot**: after it fires it is disarmed until the program runs `set event, 1`.

### Pins and configuration

```pins
block: spi_target_mode0 | engine 0 · 14 words · CLKDIV 0
in: MOSI = pin 11 | ui[3], SpiControllerModel | IN_BASE
in: SCK = pin 12 | ui[4] | IN_BASE + 1, edge waits
in: CS = pin 13 | ui[5] | IN_BASE + 2, and the event pin
in: TX FIFO words | host (push) | reply bytes, queued ahead
out: MISO = pin 10 | uo[2] | OUT_BASE
out: RX FIFO words | host (pop) | received bytes
```

| Setting | Value | Why |
|---|---|---|
| `IN_BASE`, `OUT_BASE` | 11, 10 | MOSI, SCK, CS are consecutive inputs; MISO is the output |
| `OUT_RIGHT`, `PULL_THRESH`, `IN_RIGHT` | 0, 8, 0 | MSB first, bytes right-aligned for the host |
| `EV_EN`, `EV_POL`, `EV_PIN`, `EV_PC` | 1, 1, 13, label `start` | CS rising jumps to `start` |
| `CLKDIV` | 0 | one tick per clock: the fastest reaction to SCK edges |
| `OWN` | `1 << 10` | only MISO |

### The program line by line

```
    ldi x, 255
    mov x, ::x              ; X = 0xff00: the filler byte, left-justified like a pulled byte
start:
    wait 0 inpin 2          ; frame starts when CS goes low
    pull ifempty noblock    ; replace a stale filler with queued data; keep a real prefetched byte
    jmp first
byte:
    pull noblock            ; prefetch the next reply (MISO must be valid before the first edge)
first:
    ldi y, 7
bit:
    out pins, 1             ; MISO valid before the rising edge
    wait 1 edge 1           ; SCK rises: sample MOSI
    in pins, 1
    wait 0 edge 1           ; SCK falls
    jmp y-- bit
    push noblock            ; deliver the byte (dropped if the host let the RX FIFO fill)
    jmp byte                ; the frame end is handled by the CS event vector
```

| Line | What happens |
|---|---|
| `ldi x, 255` / `mov x, ::x` | X = 0x00FF bit-reversed = 0xFF00. A non-blocking PULL from an empty FIFO loads X, so an underrun sends 0xFF |
| `wait 0 inpin 2` | wait for CS low |
| `pull ifempty noblock` | if the OSR holds only a stale filler (marked empty), refill it from the FIFO; a real byte fetched earlier is kept (issue I5 in 13 Issue log) |
| `pull noblock` | between bytes: fetch the next reply now, so its first bit is ready before the next rising edge |
| `out pins, 1` | MISO shows the next bit |
| `wait 1 edge 1` / `in pins, 1` | on SCK rising, take one MOSI bit |
| `wait 0 edge 1` | wait for SCK falling, then loop for 8 bits |
| `push noblock` | the received byte goes to the host; if the RX FIFO is full the byte is dropped rather than stalling the bus |
| CS rising (any time) | the event vector jumps to `start`; partial bits are dropped |

Edges reach the engine 3 to 4 clocks after they happen on the pin (two synchronizer flops and the edge compare), and the reply bit appears one more instruction later. The program comment therefore limits SCK to about f_clk / 24, about 2 MHz at 50 MHz. The test runs at 1 MHz.

### Host side

The host pushes the reply bytes before the controller starts the frame, and pops the received bytes afterwards.

### Waveform

First frame: CS falls in column 1, MISO already shows bit 7 of the reply 0xC3 (1100 0011) in column 1, before the first SCK rise in column 4; MISO then changes about 100 ns after each SCK fall. Source: `tb/06_system/logs/test_spi_target_s1_wave.txt`, 120460 to 129960 ns, one column per 500 ns (half an SCK period).

```wave
cs     | 10000000000000000000
sck    | 00001010101010101010
mosi   | 00011000011111111111
miso   | 01111110000000011110
```

### How it was verified

`test_spi_target` uses `SpiControllerModel`, a mode-0 controller at 1 MHz SCK. The host queues 0xC3, 0x5A, 0x01, and the controller sends `[0x9F, 0x10, 0x20, 0x30]`. The test checks MISO `[0xC3, 0x5A, 0x01, 0xFF]` (the fourth byte is an underrun, so the filler 0xFF is correct) and the popped MOSI bytes. A second frame then checks that a byte queued after an underrun is sent (0x77) and not a stale filler. Bins `spi_target`, `spi_target_filler`.

**Open item.** The event vector is one-shot (the RTL has a planted bug, `BUG_EVENT_NO_ONESHOT`, for exactly this rule), but this program never runs `set event, 1`. So the vector fires at the end of the first frame only. The test still passes because its second frame is whole bytes and is the last frame. In a third frame, a CS rise in the middle of a byte would not resynchronise the program, and `pull ifempty` would not run at the frame start. The fix is one instruction, `set event, 1` right after `start:`, and a test with three frames, one of them cut short.

## 6. I2C controller: clock stretching, repeated START, NACK

### What I2C is

I2C uses two wires, SDA (data) and SCL (clock), shared by all devices. Both are **open drain**: a device can only pull a line low or let go of it; a pull-up resistor makes it high when nobody pulls. So no two devices can ever fight.

- Data changes only while SCL is low and is read while SCL is high.
- **START**: SDA falls while SCL is high. **STOP**: SDA rises while SCL is high. A **repeated START** is a START without a STOP before it, used to turn a write into a read without letting another controller take the bus.
- Each byte (MSB first) is followed by a ninth clock where the receiver pulls SDA low to **ACK** (acknowledge) or leaves it high to **NACK**.
- The first byte is the 7-bit target address plus a read / write bit. A target with another address does not ACK.
- **Clock stretching**: a slow target may hold SCL low after the controller releases it. The controller must wait until SCL really is high.

### Open drain on PEMU

An engine pin set to value 0 behaves as an open-drain driver when only its direction changes: direction 1 pulls the line low, direction 0 releases it. `SET PINDIRS` and `OUT PINDIRS` drive SDA this way, and `SIDE_DIR` = 1 makes side-set drive the direction of SCL. The pin values stay 0 for the whole program.

```schemdraw
d += elm.Vdd().label('VDD')
d += elm.Resistor().down().label('pull-up', loc='bottom')
d += (n := elm.Dot())
d += elm.Line().right(3).label('SDA or SCL line', 'right')
d += elm.Line().at(n.start).down(0.8)
d += elm.Switch().down().label('pin direction = 1: pull low', loc='bottom')
d += elm.Ground()
```

### Pins and configuration

```pins
block: i2c_controller | engine 0 · 44 words · 8 ticks per SCL
in: command words | host (push) | routine address in bits 15 to 10, data below
in: SDA, SCL read back | uio[4], uio[5] | IN and wait 1 pin SCL
out: SDA = pin 4 | uio[4], I2cEeprom | OUT / SET PINDIRS
out: SCL = pin 5 | uio[5] | side-set with SIDE_DIR = 1
out: RX FIFO words | host (pop) | ACK bit per write, byte per read
```

| Setting | Value | Why |
|---|---|---|
| `OUT_BASE`, `SET_BASE`, `IN_BASE` | 4 (SDA) | all SDA work uses one pin; `SET_COUNT` 1 |
| `SIDE_BASE`, `SIDE_DIR` | 5 (SCL), 1 | side-set drives the direction of SCL: an open-drain clock |
| `OUT_RIGHT`, `IN_RIGHT` | 0, 0 | MSB first; no autopull or autopush |
| `CLKDIV` | `round(50 MHz / (8 x f_scl)) - 1` | 61 for 100 kHz (tick 1.24 us, SCL 100.8 kHz); 15 for 400 kHz (tick 320 ns, SCL 390.6 kHz) |

### The command word

The program is a small set of routines. The host chooses one per word: bits 15 to 10 are the routine's address, and `out pc, 6` jumps there. `sw/pemu/library.py` builds the words from the assembled program's labels:

| Helper | Word | Result pushed back |
|---|---|---|
| `i2c_start(prog)` | address of `start` | none |
| `i2c_rstart(prog)` | address of `rstart` | none |
| `i2c_write(prog, byte)` | `write`, bits 9 to 2 = inverted byte (a 0 bit must pull SDA low) | the ACK bit: 0 = ACK, 1 = NACK |
| `i2c_read(prog, ack)` | `read`, bit 9 = 1 to answer ACK, 0 to answer NACK | the byte |
| `i2c_stop(prog)` | address of `stop` | none |

### The program, routine by routine

```flow
box: idle | pull block, SCL released | ok
arrow: host word: out pc, 6
row: start | SDA falls, SCL high ;; rstart | release SDA, then start ;; write | 8 bits, read ACK ;; read | 8 bits, send ACK or NACK ;; stop | SDA rises, SCL high
arrow: after start, write, read
box: busy | pull block, SCL held low | hw
back: stop returns to idle; the others return to busy
```

```
    set pindirs, 0      side 0          ; restart made the owned pins outputs: release SDA (SCL by side-set)
idle:
    pull block          side 0          ; bus idle: SCL released
    out pc, 6           side 0
busy:
    pull block          side 1          ; inside a transfer: hold SCL low
    out pc, 6           side 1
rstart:
    set pindirs, 0      side 1 [3]      ; repeated START: release SDA while SCL is low
start:
    nop                 side 0 [3]      ; release SCL
    wait 1 pin SCL      side 0          ; (stretching)
    set pindirs, 1      side 0 [3]      ; SDA falls while SCL is high: START
    jmp busy            side 1 [3]
```

Between commands the engine waits in `idle` (bus free, SCL released) or `busy` (inside a transfer, SCL held low, which I2C allows). A START releases SCL for 4 ticks, waits until SCL reads high (a stretching target is respected even here), pulls SDA low for 4 ticks with SCL high, then pulls SCL low. `rstart` first releases SDA while SCL is low and then runs the same START.

```
write:
    ldi x, 7            side 1
wbit:
    nop                 side 1          ; SCL low
    out pindirs, 1      side 1 [2]      ; data bit on SDA one tick after SCL fell; SCL low 4 ticks
    nop                 side 0          ; SCL released
    wait 1 pin SCL      side 0          ; (stretching)
    nop                 side 0
    jmp x-- wbit        side 0          ; SCL high 4 ticks
    nop                 side 1          ; SCL low
    set pindirs, 0      side 1 [2]      ; release SDA for the target's ACK
    nop                 side 0
    wait 1 pin SCL      side 0
    in pins, 1          side 0          ; target's ACK: 0 = ACK
    push block          side 0
    jmp busy            side 1
```

Each data bit is 8 ticks: SCL low for 4 ticks (`nop`, then `out pindirs [2]`) and high for 4 ticks (`nop`, `wait`, `nop`, `jmp`). SDA changes one tick after SCL falls, never on the SCL edge. The `wait 1 pin SCL` after every release is the clock-stretching support: if the target holds SCL low, the wait stalls, and the high phase only starts counting when SCL is really high. The ninth clock releases SDA and reads the target's ACK.

```
read:
    set pindirs, 0      side 1          ; target drives SDA
    ldi x, 7            side 1 [2]
rbit:
    nop                 side 0          ; SCL released
    wait 1 pin SCL      side 0
    in pins, 1          side 0          ; sample while SCL high
    jmp x-- rlow        side 0
    nop                 side 1          ; SCL low
    out pindirs, 1      side 1 [2]      ; our ACK / NACK one tick later
    nop                 side 0
    wait 1 pin SCL      side 0
    push block          side 0 [1]      ; deliver the byte
    nop                 side 1          ; SCL low
    set pindirs, 0      side 1          ; then release SDA
    jmp busy            side 1
rlow:
    jmp rbit            side 1 [3]      ; SCL low 4 ticks between bits
stop:
    set pindirs, 1      side 1 [3]      ; SDA low while SCL low
    nop                 side 0
    wait 1 pin SCL      side 0 [2]
    set pindirs, 0      side 0 [3]      ; SDA rises while SCL is high: STOP
    jmp idle            side 0
```

`read` samples SDA while SCL is high, 8 times, then drives the controller's ACK or NACK from bit 9 of the command word (still in the OSR after `out pc, 6`). `stop` pulls SDA low while SCL is low, releases SCL, waits for it, and releases SDA while SCL is high.

### Host side

A write of three bytes at pointer 0x10 of an EEPROM at address 0x50:

```
push: i2c_start, i2c_write(0xA0), i2c_write(0x10), i2c_write(0xDE), i2c_write(0xAD), i2c_write(0x42), i2c_stop
pop:  0, 0, 0, 0, 0                      (five ACKs)
```

A random read: set the pointer, repeated START, read three bytes:

```
push: i2c_start, i2c_write(0xA0), i2c_write(0x10), i2c_rstart, i2c_write(0xA1),
      i2c_read(True), i2c_read(True), i2c_read(False), i2c_stop
pop:  0, 0, 0, 0xDE, 0xAD, 0x42          (three ACKs, three bytes)
```

### Waveforms

START and the first address bits at 100 kHz: SDA falls in column 2 while SCL is high (START), SCL falls in column 4, and SDA then shows the address byte 0xA0 (1, 0, 1, 0, ...) changing only while SCL is low. Source: `tb/06_system/logs/test_i2c_eeprom_s1_wave.txt`, 183230 to 240270 ns, one column per 2 ticks (2480 ns).

```wave
scl    | 111100000110011001100110
sda    | 110000001111000011110000
```

Repeated START at 100 kHz: after the ACK clock (columns 0 to 2), SDA is released in column 3 while SCL is low, SCL is released in column 10, SDA falls in column 15 while SCL is high, and SCL falls in column 19. The setup time (5 ticks, 6.2 us) and hold time (4 ticks, 4.96 us) meet the I2C standard-mode minimums of 4.7 us and 4.0 us. Source: same log, 891320 to 919840 ns, one column per tick (1240 ns).

```wave
scl    | 111000000011111111100000
sda    | 000111111111111000000000
```

Clock stretching at 400 kHz: the EEPROM model ACKs the address (SCL high in columns 4 to 7 with SDA low), then holds SCL low for 3 us; SCL stays low from column 8 to column 17 instead of the normal 4 columns, and the controller's next high phase starts only when SCL really rises in column 18. Source: same log, 1653250 to 1662530 ns, one column per tick (320 ns).

```wave
scl    | 000011110000000000111000011110
sda    | 000000000111100000000000000000
```

After a stretch the high phase is about 1.1 us instead of 1.28 us, because it is counted from the tick at which `wait 1 pin SCL` sees SCL high; this is still above the 0.6 us minimum of 400 kHz mode.

### How it was verified

`test_i2c_eeprom` runs against `I2cEeprom`, a 256-byte EEPROM-style target at address 0x50 that reads each bit while SCL is high, treats an SDA change while SCL is high as a START or STOP (as the standard defines them), ACKs its address, writes and reads with an auto-incrementing pointer, and can stretch SCL after each ACK. At 100 kHz (no stretching) and at 400 kHz (3 us stretch after every ACK) the test checks the five write ACKs, the EEPROM contents 0xDE, 0xAD, 0x42 at 0x10, and the read result `[0, 0, 0, 0xDE, 0xAD, 0x42]`. At 100 kHz it also writes to address 0x23 and checks the NACK (popped value 1). Bins: `i2c_100k`, `i2c_400k`, `i2c_stretch`, `i2c_nack_addr`, `i2c_repeated_start`.

Two things seen in the log that the test does not check. In the NACK case the test stops the engine right after popping the NACK, and the log shows the STOP condition was not finished (SDA is left low at 1434390 ns). And between the host's restart command and its enable command both lines are pulled low for about 5.5 us (1606770 to 1612250 ns), because restart makes owned pins outputs; the program's first instruction then releases them.

## 7. PS/2 receiver

### What PS/2 is

PS/2 is the old keyboard and mouse port. The **device** drives the clock (10 to 16.7 kHz), so the host just follows it. A frame is 11 bits: a start bit (0), 8 data bits LSB first, an odd parity bit (the 9 bits data plus parity have an odd number of ones) and a stop bit (1). The device changes DATA while CLK is high; the host reads DATA on each falling CLK edge.

### Pins and configuration

`IN_BASE` = 11 (DATA, `ui[3]`), so CLK is `IN_BASE + 1` = 12 (`ui[4]`). `IN_RIGHT` = 1. `CLKDIV` 0. `OWN` 0. Engine 2.

### The program line by line

```
.wrap_target
    ldi x, 10
bit:
    wait 0 edge 1           ; falling clock edge
    in pins, 1
    jmp x-- bit
    push block
.wrap
```

The loop runs 11 times (X = 10 down to 0). Each pass waits for a falling CLK edge and takes one DATA bit. `push block` sends the 11 bits as one word. With `IN_RIGHT` = 1 the word is justified down by 16 - 11 = 5 bits, so bit 0 is the start bit, bits 1 to 8 the data, bit 9 the parity and bit 10 the stop bit. The program does not judge the frame: the host checks start, parity and stop, which keeps the program at 5 words.

### Host side

The host pops one word per key event and computes `data = (w >> 1) & 0xFF`, then checks bit 0 = 0, bit 10 = 1, and odd parity over bits 1 to 9.

### Waveform

The key code 0x1C ('A' pressed): CLK falls in odd columns; DATA reads start 0, then 0, 0, 1, 1, 1, 0, 0, 0 (0x1C LSB first), parity 0, and the stop bit 1 from column 20, read at the clock fall in column 21. Source: `tb/06_system/logs/test_ps2_rx_s1_wave.txt`, 68770 to 758770 ns, one column per half clock (30 us).

```wave
clk    | 101010101010101010101011
data   | 000000111111000000001111
```

### How it was verified

`test_ps2_rx` sends the keyboard sequence 0x1C, 0xF0, 0x1C (press and release 'A') from `ps2_device_send` at 16.7 kHz, then 0x5A with a wrong parity bit on purpose. It checks the four data bytes and that the host's frame check passes for the first three and fails for the fourth. Bins `ps2_rx`, `ps2_bad_parity_seen`.

This receiver has no timeout: if a clock pulse were lost, it would stay one bit out of step until the line went quiet and the host noticed bad frames. A real host also uses a timeout, which `MARK` and `TIMER` could provide.

### Host to device: `ps2_host.pasm`

A PS/2 host also sends commands to the keyboard, for example reset (0xFF) or set LEDs (0xED, then the LED byte). The host cannot drive the clock, so it asks the device to clock the bits in:

1. Hold CLK low for at least 100 us (inhibit).
2. Pull DATA low (start bit) and release CLK. This is the request to send.
3. The device generates 11 clocks. The host changes DATA while CLK is low and the device samples it on the rising edge: 8 data bits LSB first, odd parity, then the host releases DATA for the stop bit.
4. On the 11th clock the device pulls DATA low as the ACK.

`ps2_host.pasm` does both directions on one engine. Both lines are open drain, so the program only switches pin directions: a pin set to output drives 0, a released pin is pulled up. In its idle loop it runs `pull noblock` and `jmp !osre`: a word from the host starts a send, otherwise `jmp pin` checks CLK, and a low CLK means the device has started a frame, which is received as in `ps2_rx`. To send, it inverts the OSR (`mov osr, ~osr`) so that `out pindirs, 1` pulls DATA low for a 0 bit, holds CLK low for 31 loops of 4 ticks (124 us at 1 us per tick), makes the request to send, then shifts the 9 bits out one per device clock. After the stop bit it pushes the ACK bit (0 = acknowledged).

Host side: push `byte | parity << 8` with odd parity computed by the host, pop one ACK word, then pop the device's reply frames.

`test_ps2_host` runs against `Ps2Device`, a keyboard model on the open-drain lines. The model checks the inhibit time, the request to send, the parity and the stop bit of every host byte, drives the ACK, and replies: 0xFA and 0xAA to reset, 0xFA to each LED byte. The test receives three scancodes, sends reset and checks the ACK and both replies, then sends 0xED, 0x07 and checks that the model's LEDs are 7 and that it reported no errors. Bins `ps2_host_rx`, `ps2_host_reset`, `ps2_host_leds`.

## 8. WS2812 LED driver

### What WS2812 is

WS2812 ("NeoPixel") LEDs are chained on one data wire. Each bit is one high pulse followed by low time, and the **pulse width** is the data: a short high pulse is 0, a long one is 1. Each LED takes 24 bits (green, red, blue, MSB first) and passes the rest down the chain. A low time of more than about 50 us latches the colors.

### Pins and configuration

`SIDE_BASE` = 15 (`uo[7]`), so the line is driven only by side-set. `AUTOPULL` = 1, `OUT_RIGHT` = 0, `PULL_THRESH` = 8: the host writes one color byte per word. `CLKDIV` 5: a 120 ns tick. `OWN` = `1 << 15`. Engine 3.

### The program line by line

```
.side_set 1
.wrap_target
bit:
    out x, 1        side 0 [2]  ; low: 3 ticks (stalls here, low, when out of data)
    jmp !x zero     side 1 [2]  ; high: 3 ticks
    jmp bit         side 1 [3]  ; a 1 bit stays high 4 more ticks
zero:
    nop             side 0 [3]  ; a 0 bit goes low 4 ticks early
.wrap
```

| Bit | High time | Low time | Period |
|---|---|---|---|
| 0 | `jmp !x` 3 ticks = 360 ns | `nop` 4 + next `out` 3 = 7 ticks = 840 ns | 1.2 us |
| 1 | `jmp !x` 3 + `jmp bit` 4 = 7 ticks = 840 ns | next `out` 3 ticks = 360 ns | 1.2 us |

The low part of every bit is finished by the next bit's `out` instruction. When the FIFO is empty, autopull makes `out` stall, and its side-set keeps the line low: the LEDs latch by themselves when the host stops sending. No end-of-frame code is needed.

### Host side

The host pushes the G, R, B bytes of each LED, 3 per LED, and simply stops to latch.

### Waveform

The last 1 bit of 0xFF and the first two 0 bits of 0x00: high for 7 columns then low for 3 (a 1), then high for 3 and low for 7 (a 0). Source: `tb/06_system/logs/test_ws2812_s1_wave.txt`, 84490 to 87970 ns, one column per tick (120 ns).

```wave
din    | 111111100011100000001110000000
```

### How it was verified

`test_ws2812` sends a frame of 3 LEDs (9 bytes), waits 80 us (latch), then a frame of 1 LED. `Ws2812Monitor` measures every pulse: high 250 to 550 ns is a 0, 650 to 950 ns is a 1, anything else is an error; the bit period must be 650 to 1850 ns; a low over 50 us ends a frame. The test checks both frames byte for byte and that no timing error was recorded. Bin `ws2812`.

## 9. JTAG: IDCODE, BYPASS and a data register

### What JTAG is

JTAG (IEEE 1149.1) is the test and debug port of most chips. The controller drives TCK (clock), TMS (mode select) and TDI (data in) and reads TDO (data out). Inside the target, the **TAP controller** is a 16-state machine stepped by TMS on each rising TCK edge. Its two main paths are Shift-DR (shift a data register) and Shift-IR (shift the instruction register). Five TCK cycles with TMS = 1 always reach Test-Logic-Reset, where the IDCODE register (a 32-bit chip identifier) is selected. The BYPASS instruction (all ones) selects a 1-bit register, so TDO is TDI delayed by one clock.

### Pins and configuration

| Setting | Value | Why |
|---|---|---|
| `OUT_BASE` | 0 | TDI = pin 0, TMS = pin 1 (one `out pins, 2` writes both) |
| `SIDE_BASE` | 2 | TCK by side-set |
| `IN_BASE` | 3 | TDO |
| `AUTOPULL`, `OUT_RIGHT`, `PULL_THRESH` | 1, 1, 0 (means 16) | 8 TCK cycles per word: bit 2k = TDI, bit 2k+1 = TMS |
| `AUTOPUSH`, `IN_RIGHT`, `PUSH_THRESH` | 1, 1, 8 | 8 TDO samples per word, first in bit 0 |
| `CLKDIV` | 11 | 240 ns tick, TCK 960 ns (1.04 MHz) |

### The program line by line

```
.side_set 1
.wrap_target
    out pins, 2     side 0 [1]  ; TDI / TMS change while TCK is low
    in pins, 1      side 1 [1]  ; TCK rises: the target samples TDI / TMS, we sample TDO
.wrap
```

Two instructions, 4 ticks per TCK cycle. The program knows nothing about the TAP state machine: it is a pure bit engine, and all protocol knowledge is in the host library. This is a deliberate split. The TAP sequences are long but not time-critical, so they belong in host software, while the bit timing is exact in the engine.

### Host side

`sw/pemu/library.py` builds the TMS / TDI sequences:

| Helper | What it returns |
|---|---|
| `jtag_shift_dr_sequence(nbits, tdi_bits, from_reset)` | (TMS, TDI) pairs: 5 x TMS = 1 to reset (optional), then Run-Test/Idle, Select-DR, Capture-DR, Shift-DR, `nbits` shifts (TMS = 1 on the last), Update-DR, Run-Test/Idle, padded to a multiple of 8; and the index of the first TDO sample that holds DR bit 0 |
| `jtag_shift_ir_sequence(ir_value, ir_len)` | the same for the instruction register, starting from Run-Test/Idle |
| `jtag_words(pairs)` | packs 8 pairs per FIFO word |
| `jtag_tdo_bits(words, n)` | unpacks the popped words into TDO bits |

Reading the IDCODE is: build `jtag_shift_dr_sequence(32)` (48 pairs, 6 words), push the 6 words, pop 6 words, and take 32 TDO bits from the returned index.

### Waveform

The end of the reset sequence and the walk to Shift-DR: TMS is 1, 0, 1, 0, 0 on the TCK rising edges between columns 0 and 1, 2 and 3, 4 and 5, 6 and 7, 12 and 13 (Test-Logic-Reset, Run-Test/Idle, Select-DR, Capture-DR, Shift-DR); in columns 8 to 12 TCK stays low because the engine is waiting for the next FIFO word (a stalled `out` keeps applying `side 0`); from column 14 TDO shows the IDCODE bits 1, 1, 1, 0, 1, 1, 1, 0 (0x77, the low byte of 0x1BA00477, LSB first). Source: `tb/06_system/logs/test_jtag_s1_wave.txt`, 74750 to 88670 ns, one column per half TCK (480 ns).

```wave
tck    | 010101010000010101010101010100
tms    | 110011000000000000000000000000
tdi    | 000000000000000000000000000000
tdo    | 111111111111111111110011111100
```

### How it was verified

`test_jtag` runs against `JtagTap`, a TAP controller model written from IEEE 1149.1: the 16-state table, a 4-bit IR (IDCODE = 0001 after reset, BYPASS = 1111), TDI and TMS sampled on rising TCK and TDO changed on falling TCK. The test checks the IDCODE 0x1BA00477, then loads BYPASS, shifts the pattern 1, 0, 1, 1, 0, 0, 1, 0 and checks that TDO returns `[0]` followed by the same pattern (one clock of delay). Bins `jtag_idcode`, `jtag_bypass`.

`test_jtag_user_dr` uses a 16-bit user data register in the TAP model (IR = 1000, captured on Capture-DR and loaded on Update-DR). After loading the IR it runs three 16-bit scans writing 0xA5C3, 0x1234 and 0. Each scan reads back the value written by the scan before (0, 0xA5C3, 0x1234), which shows full control of the TAP: instruction load, data write and data read. The program is the same 2-word `jtag.pasm`; only the host sequence changes. Bin `jtag_user_dr`.

## 10. Parallel bus, CAN-style frames and plain NRZ

These protocols use no feature that was added for them. They are shown by `test_par8_*`, `test_can_*` and `test_nrz_loop` in `tb/06_system`.

**8-bit parallel bus** (`par8_write`, `par8_read`, `par8_bus`). D0 to D7 are `OUT_BASE` to `OUT_BASE + 7` and also `IN_BASE` to `IN_BASE + 7`, WR and RD are two side-set pins (active low) and CS is a `SET` pin. `out pins, 8` puts a byte on the bus in one tick and the side-set of a later instruction drops WR, so setup and hold are counted in ticks with the delay field. For a read, `mov pindirs` turns the bus to inputs one tick before RD falls, and `in pins, 8` samples it while RD is still low. `par8_bus` writes a block, turns the bus around and reads the same number of bytes back, and no tick has both sides driving.

**CAN-style frames** (`can_tx`, `can_rx`). Plain serial coder mode (`TX_MODE = 1`) with `STUFF_N = 5`, `STUFF_ANY = 1` (stuff after five equal bits of either value) and the CRC-15 polynomial 0x4599, written reflected as `POLY = 0x4CD1`. `CLKDIV + 1` is the number of clocks per bit, 49 for 1 Mbit/s at 50 MHz. The sender reads its own pin back for the ACK. The receiver starts on the falling edge of SOF through the pin event, re-phases on every edge (`RX_SYNC = 1`) and checks the CRC residue. It sets `OUT_PHASE = 1` so its ACK starts on the bit boundary and fills the whole ACK slot; the test checks the ACK at every sample point from 50 to 90 percent of the bit. Key points:
- Decoded `in pins, n` puts the first received bit in bit 0. Fields sent MSB first, such as the DLC, are reversed with `mov osr, ::isr` before use.
- The ACK is driven by the instruction right after the last CRC `in`. The CRC residue is read afterwards, which is safe because only `IN` feeds the CRC.
- At 1 Mbit/s the host packs two data bytes per 16-bit word. One byte per word cannot keep the serializer fed through the host SPI port.

**Plain NRZ** (`nrz_tx`, `nrz_rx`). A start bit, 16 data bits MSB first and at least 5 idle bit times, at 5 or 10 clocks per bit, from engine 0 to engine 1. The sender takes both words of a frame before it starts, so a slow host only lengthens the idle time. The receiver starts on the start-bit edge and reverses the word with `mov isr, ::isr`.

### More protocols from the same instructions

| Program | Pins | What it shows |
|---|---|---|
| `can_arb.pasm` | TX on `OUT_BASE`, RX from the transceiver on `JMP_PIN` | CAN arbitration: each identifier bit is read back with `jmp pin` and the engine stops within one bit when another node wins. After a loss the host clears the FIFOs and restarts the engine before retrying. |
| `par8_capture.pasm` | D0 to D7 on `IN_BASE`, PCLK on pin 12, HSYNC on pin 13 (`JMP_PIN`) | camera-style capture: `wait 1 edge` on PCLK, `in pins, 8` while HSYNC is high, autopush packs two pixels per word. Up to one pixel per 10 clocks; the host drains the RX FIFO between lines. |
| `par8_ready.pasm` | D0 to D7 on `OUT_BASE`, WR and RD on side-set, CS on `SET_BASE`, READY on pin 14 | the writer waits on `wait 1 pin` for READY and then strobes once |
| `swd.pasm` | SWCLK on side-set, SWDIO on `OUT_BASE` = `SET_BASE` = `IN_BASE` | Arm SWD request, turnaround, ACK and data on one bidirectional pin. The host computes the 32-bit data parity. |
| `onewire.pasm` | DQ on `SET_BASE` = `IN_BASE`, open drain | 1-Wire reset and presence, byte write and read at 1 us per tick. Long slot times use counted loops because the delay field goes up to 7. |

## 11. Running protocols at the same time

The four engines are independent. Each has its own program memory (256 words), its own registers (X, Y, OSR, ISR, timer, CRC), its own clock divider and its own 4-word TX and RX FIFOs. Nothing is time-shared, so one engine's protocol never changes another engine's timing. What they share:

| Shared resource | Rule |
|---|---|
| Output pins | each engine's `OWN` mask says which pins it drives; if two masks overlap, the engines act like chips on one open-drain wire and a low wins |
| Input pins | every engine can read every pin, so two engines can watch the same line |
| IRQ flags | 8 flags shared by all engines and the host: engines can signal each other |
| Host SPI port | one port for all four engines; the host time-shares it, so the sum of all data rates must fit the host link |

The pin assignments in this document were chosen so that most programs can run together. For example UART TX (pin 9), UART RX (pin 11), the SPI controller (pins 0 to 3) and the I2C controller (pins 4 and 5) use four engines and do not overlap. JTAG uses pins 0 to 3 like the SPI controller, and the PS/2 and SPI target inputs share `ui[3..5]` with UART RX, so those would need other pins (only the `IN_BASE`, `OUT_BASE`, `SIDE_BASE` settings change, not the programs).

`test_concurrent_protocols` runs four of these programs at the same time: UART TX on engine 0 (pin 9), the I2C controller on engine 1 (pins 4 and 5), the SPI controller in mode 0 on engine 2 (pins 0 to 3) and WS2812 on engine 3 (pin 15). The host feeds them in turns over its one SPI port, starting the longest transfer first, and each protocol is checked by its own model. A sampler records which lines change in each 20 us window; all four are active together in 10 of 120 windows. The rates (UART 115200 baud, I2C 100 kHz, SPI 250 kHz) are chosen so that each transfer outlasts the host's pushes to the other engines, which take about 150 us per round. Bin `concurrent_four_protocols`.

### What was run together

`test_uart_concurrent_loopback` runs `uart_tx` on engine 0 and `uart_rx` on engine 1 at 1 Mbaud at the same time, with TX wired to RX outside the chip, and checks that the 4 bytes sent arrive unchanged (bin `uart_concurrent`). In the log the RX line follows TX 10 ns later (the wire task's step). The byte 0x10 in this window: start bit in column 1, bit 4 high in column 6, stop bit in column 10. Source: `tb/06_system/logs/test_uart_concurrent_loopback_s1_wave.txt`, 158590 to 169150 ns, one column per bit (960 ns).

```wave
tx     | 100000100010
rx     | 100000100010
```

The chip-level bench `tb/05_chip` `test_four_engines_random` runs random programs on all four engines at once while the host pushes, pops and toggles pins, with four reference models checked every clock (see 11 Verification). A system test with three or four real protocols at once (for example UART, SPI and I2C together against their device models) is not yet written.

## 12. Writing a new protocol

A recipe, in the order the examples above were written.

1. **Write down the protocol's timing as ticks.** Choose the number of ticks per bit (8 for UART and I2C, 4 for SPI and JTAG, 10 for WS2812). More ticks give finer placement of edges; fewer give higher speed. The tick then fixes `CLKDIV = round(f_clk / f_tick) - 1` (`clkdiv_for`). Check the real rate it gives (section 1 shows a 4 percent error at 1 Mbaud).
2. **Assign pins.** Outputs on `uio` (any direction, needed for open drain) or `uo[1..7]`; inputs on `uio` or `ui[3..7]`. Keep pins that one instruction must move together consecutive: OUT, SET and IN use a base and a count; side-set uses a base.
3. **Pick which instruction drives each pin.** A clock that must move in the same tick as data is side-set (SPI SCK, JTAG TCK, I2C SCL). Data is OUT. Fixed levels (CS, start and stop bits) are SET. Open-drain lines use `PINDIRS` with the value left at 0, and `SIDE_DIR` for a side-set clock.
4. **Decide the host word format.** Let the hardware justify data (`PULL_THRESH`, `PUSH_THRESH`, `OUT_RIGHT`, `IN_RIGHT`) so the host sees plain right-aligned values. Use autopull and autopush when the bit loop is tight (WS2812, JTAG). For a command-driven protocol, put a routine address in the top bits and use `out pc, n` (I2C).
5. **Write the bit loop first,** then framing around it. Count the ticks of every path with the delay fields, as in the tables above, so every bit has the same length. Put the place where the engine waits for the host (`pull block`) at a moment when the line may safely pause, and give it the idle side-set value.
6. **Handle the outside world.** Use `wait ... edge` for clocks driven by others (PS/2, SPI target), `wait 1 pin` after releasing an open-drain clock (stretching), the event vector for a select line that can end a transfer at any time (and re-arm it with `set event, 1`), and `MARK` / `TIMER` to measure (auto-baud).
7. **Run it on the reference model first.** `sw/pemu/iss.py` runs the program in Python, cycle by cycle, with no simulator. This is the fastest way to debug.
8. **Check it against an independent device model** in `tb/06_system`, written from the protocol's standard, not from the program: use `PinBus` for the pins, add coverage bins for each setting (speeds, modes, error cases), and end the test with the `HOST_ERR` check.
9. **Add a helper to `sw/pemu/library.py`** if the host words are not plain bytes.

## 13. Limits worth knowing

| Limit | Value | Where it shows |
|---|---|---|
| Program size | 256 words per engine, program and data together | the examples here need at most 44 words (I2C controller); the longest programs of the flexibility study (20) also keep tables from word 192 on |
| Reaction to an input edge | 2 to 3 clocks (synchronizer) plus up to one tick | SPI target SCK limit about f_clk / 24 |
| FIFO depth | 4 words each way | the host must keep up: `push_flow`, `pop_wait`; a late host stalls the engine at a safe point |
| Integer clock divider | rate error depends on the clock | 115200 baud is 0.5 percent fast at 50 MHz |
| Pins before the program runs | owned pins are outputs at 0 from restart until the first instruction | UART TX line low at start-up; I2C lines pulled low for about 5.5 us between the host's restart and enable writes |
