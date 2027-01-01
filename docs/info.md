<!---

This file is used to generate your project datasheet. Please fill in the information below and delete any unused
sections.

You can also include images in this folder and reference them in the markdown. Each image must be less than
512 kb in size, and the combined size of all images must be less than 1 MB.
-->

## How it works

PEMU is a programmable protocol emulator. It has no UART, SPI or I2C hardware: it has four small **protocol engines** that run programs, and a protocol is a program loaded after the chip is made.

Each engine runs up to 256 16-bit instructions from its own IHP SRAM macro, one instruction per tick (a tick is every `CLKDIV + 1` clocks), so every pin change happens on an exact clock. An instruction can shift bits between a 16-bit shift register and the pins, move a clock pin at the same time (side-set), wait for a pin level or edge, jump on a condition, and add a delay. Each engine also has:

- 4-word TX and RX FIFOs to the host, with automatic pull and push and right-justified data
- a 16-bit cycle timer (`MARK` / `IN TIMER`) for pulse and baud-rate measurement
- a 32-bit CRC unit (any reflected CRC up to 32 bits; the width follows the polynomial)
- a line coder: serializer and deserializer with NRZI, Manchester, USB- or CAN-style bit stuffing, differential output and clock recovery
- an event vector: a pin edge, a time-out or a stuffing violation makes the engine jump to a handler from any state
- arithmetic on two registers, one level of call, and MEM instructions for its own memory or the memory of a stopped partner

Pins: engine pins 0-7 are `uio[7:0]` (bidirectional, with output enable for open-drain buses), engine pins 11-15 are inputs on `ui[7:3]`, engine pins 9-15 are outputs on `uo[7:1]`. Each engine owns the outputs it drives (engines that own the same pin act like chips on one open-drain wire: a low wins).

The host talks to the chip over an SPI target (mode 0, SCK at most clk / 8) on `ui[0]` SCK, `ui[1]` CS_N, `ui[2]` MOSI and `uo[0]` MISO. It writes the programs and registers and pushes and pops FIFO data.

Example programs (in `sw/examples`) cover UART TX and RX (with framing errors and auto-baud), SPI controller in modes 0-3, SPI target, I2C controller with clock stretching, PS/2, WS2812 LEDs, JTAG, low-speed USB, 10BASE-T Ethernet, an 8-bit parallel bus, CAN-style frames with arbitration, plain NRZ, SWD and 1-Wire. The full architecture and instruction set are in `docs/01_architecture.pdf` and `docs/02_instruction_set.pdf` in the repository.

## How to test

You need a host with SPI, for example the RP2350 on the Tiny Tapeout demo board. Clock the design at 50 MHz.

1. Reset the design (`rst_n` low, then high). The program memories are not cleared by reset, so load the programs after every reset or reselection.
2. Assemble a program: `PYTHONPATH=sw python -m pemu.asm sw/examples/uart_tx.pasm`.
3. Send SPI frames (mode 0, MSB first, CS_N low for the whole frame):
   - `0x50 + page, addr, hi, lo, ...` writes program words. A page is 64 words, 0 to 3. `addr` is `engine * 64 + word in the page`, and the engine must be stopped.
   - `0x10, addr, hi, lo, ...` writes registers. Engine `e` registers start at `0x10 * (e + 1)`: CLKDIV, WRAP, START, OUTCFG, SETCFG, SIDECFG, INCFG, SHIFTCFG, OWN, POLY_LO, POLY_HI, then EVCFG at offset `0xE`.
   - `0x10, 0x01, 0x00, (e << 4) | e` restarts engine `e` and clears its FIFOs. Then `0x10, 0x00, 0x00, mask` enables the engines in `mask`.
   - `0x3e, hi, lo, ...` pushes data to engine `e`. `0x4e` followed by dummy bytes pops data; read STATUS (register 3) first to see which FIFOs have data.
4. For a first test, load `uart_tx.pasm` on engine 0 with `OUT_BASE = SET_BASE = 9`, `SET_COUNT = 1`, `OUT_RIGHT = 1`, `OWN = 1 << 9` and `CLKDIV = 50e6 / (8 * baud) - 1`. Push bytes and watch `uo[1]` with a serial adapter.

Register 4 reads `0x5045` as an ID check. The repository's `tb/common/chip.py` is a complete reference host driver (used by every test).

## External hardware

- An SPI host (the demo board's RP2350 works).
- Protocol-dependent parts on a Pmod: 4.7 kOhm pull-ups on SDA and SCL for I2C; pull-ups on PS/2 CLK and DATA; 1.5 kOhm on D- for a low-speed USB device; a 10BASE-T magnetics and line driver for Ethernet. UART, SPI, JTAG and WS2812 need no extra parts at 3.3 V.
