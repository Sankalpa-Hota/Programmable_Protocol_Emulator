# PEMU on the Tiny Tapeout demo board (MicroPython)

The demo board's RP2350 is the host. It loads programs into PEMU over the host SPI port, configures the engines and moves data through their FIFOs, just like the desktop driver `tb/common/chip.py` does in simulation.

| File | What it is |
|---|---|
| `pemu_mpy.py` | the driver: register, program-memory and FIFO frames, engine configuration, push and pop with flow control, I2C and JTAG helpers, and the bit-banged SPI transport |
| `programs.py` | every example program, assembled (generated, do not edit) |
| `export_programs.py` | regenerates `programs.py` from `sw/examples/*.pasm` on the desktop |
| `demos/` | `uart_hello.py`, `i2c_scan.py`, `ws2812.py`, `jtag_idcode.py` |
| `test_host.py` | desktop check of the bit-banged transport |

## Running a demo

1. On the desktop, after changing any `.pasm` file: `python sw/micropython/export_programs.py`.
2. Copy `pemu_mpy.py`, `programs.py` and a demo to the board, for example with `mpremote`:
   `mpremote cp sw/micropython/pemu_mpy.py sw/micropython/programs.py sw/micropython/demos/uart_hello.py :`
3. Run it: `mpremote run sw/micropython/demos/uart_hello.py`. It prints the chip ID (0x5045) and sends "PEMU" on `uo[1]` at 115200 baud.

Pins of the demos: UART TX on `uo[1]`; I2C SDA `uio[4]`, SCL `uio[5]` (pull-ups needed); WS2812 data on `uo[7]`; JTAG TDI, TMS, TCK, TDO on `uio[0..3]`.

## The board-specific part

Only `demo_board()` in `pemu_mpy.py` uses the Tiny Tapeout SDK (`ttboard`). It assumes `DemoBoard.get()`, `tt.shuttle.<project>.enable()`, `tt.clock_project_PWM(hz)`, `tt.reset_project(bool)`, the `RPMode.ASIC_RP_CONTROL` mode and machine.Pin-like objects `tt.pins.ui_in0..2` and `tt.pins.uo_out0`. These names come from the SDK and have to be checked on a real board; nothing else in the driver depends on them. The design clock is 50 MHz, and the host SCK only has to stay below 6.25 MHz (clk / 8), which bit-banged MicroPython always does.

## What was verified

- **The same module against the RTL.** `tb/06_system/test_mpy_host.py` runs `pemu_mpy` unchanged inside the cocotb bench: the driver code runs in a thread (`cocotb.task.bridge`), and each SPI frame it sends is carried out on the chip's host pins (`resume`). Both tests pass:
  - `test_mpy_uart_hello`: chip ID, program load and read back, "PEMU" at 115200 baud decoded from `uo[1]` by an independent UART model;
  - `test_mpy_jtag_idcode`: the IDCODE 0x1BA00477 read from an IEEE 1149.1 TAP model.
  Run with `make run MODULE=test_mpy_host TEST=test_mpy_uart_hello` in `tb/06_system`.
- **The bit-banged transport.** `python sw/micropython/test_host.py` drives a mode-0 target on fake pins and checks bit order, CS framing and the bytes read back.

## What needs a real board

The `ttboard` names above, the bit-bang speed on the RP2350, and the pull-ups for the open-drain demos. The chip itself is expected on the March 2027 shuttle.
