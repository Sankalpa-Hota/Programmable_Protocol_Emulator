# 15 Competition checklist

Every rule and suggestion from the Jane Street protocol emulator ASIC competition page (rules updated 2026-11-09), and where this repository meets it. Updated at every milestone.

## How to read this checklist

There are three tables: the hard rules (a design that breaks one is not eligible), the items a submission must contain, and the things the judges say they value. Each row says how PEMU meets the point and its status:

- **done**: finished and checked.
- **in progress**: started; the row says what is left.
- **planned** or **to do**: not started yet.

The documents are referred to by number and title (for example 12 Design decisions); all of them are built into PDFs from `docs/src/` (see 16 Tools, commands and reports).

```hflow
RTL and tests | done, verifying -then-> Flow integration | SRAM macros, routing | you -then-> GDS and precheck | to do -then-> Gate-level test | to do -then-> Submission | by January 18, 2027
```

## Hard rules

| Requirement | How PEMU meets it | Status |
|---|---|---|
| Open-source, general-purpose protocol emulator ASIC | Apache-2.0 repository; 4 programmable engines, no protocol in hardware | done |
| Reprogrammable after fabrication to support new protocols | Programs and configuration are loaded over SPI at run time (01 Architecture and instruction set) | done |
| Not a fixed UART + SPI + I2C block set | No protocol-specific logic; every protocol is a program in `sw/examples/` | done |
| Process: IHP 130nm CMOS5L via Tiny Tapeout, main branch of the IHP Verilog template | Repository created from `TinyTapeout/ttihp-verilog-template` main | done |
| Tile size 8x4 in `info.yaml` | set in info.yaml | done |
| Max area 8x4 tiles | checked by the Tiny Tapeout flow (LibreLane / OpenROAD); runs and routing diagnosis in 14 PPA and physical design, section 7 | in progress (flow integration) |
| Use `rst_n` to reach a known state (flops do not start at 0) | Every flop that matters is reset synchronously; program memory is loaded by the host after reset | done in RTL, checked in gate-level simulation (to do) |
| Program reloaded after the design is reselected | Host loads the program after every reset; documented | done |
| 24 digital pins: 8 in, 8 out, 8 bidirectional + clk + rst_n | Pin plan in 01 Architecture and instruction set, section 2 | done |
| Clock that closes timing after place and route; 60 MHz confirmed OK | Run 8 routed cleanly; typical corner about 62 MHz; slow corner -0.77 ns at 25 ns. Fixes: slew limit and setup margin in repair, RTL depth cut (D15), one macro per quarter with engine placement regions (D14), sign-off at 28 ns (35.7 MHz worst case) | done (run 15: slow corner +9.52 ns at 28 ns, about 54 MHz worst case; 50 MHz sign-off run in progress) |
| Deadline January 18, 2027 | | |

## Submission contents

| Required item | Where | Status |
|---|---|---|
| Public repo link | GitHub (private until submission, which is allowed) | to do |
| RTL | `src/` | done, verifying |
| Tests | `tb/` (IP, block, chip, system levels) and `test/` (template cocotb test, also used for gate level) | in progress |
| Passing GDS / precheck from the Tiny Tapeout flow | Run 14 (`safe-baseline`): GDS, precheck (all checks, including the full DRC) and gate-level test pass; reports in `reports/pnr`, `reports/sta`, `reports/precheck`, `reports/gl` | done |
| Architecture and instruction set documentation | 01 Architecture and instruction set + per-block docs, built into PDFs | in progress (docs in PDFs) |
| Assembler or toolchain with example programs | `sw/pemu/asm.py`, `sw/examples/*.pasm` | assembler done, examples in progress |
| Write-up of the verification approach | 11 Verification | in 11 |
| Demo video | optional | not planned |

## Things the judges value (from the page and FAQ)

| Criterion | Our answer | Status |
|---|---|---|
| Flexibility: protocols the chip was not designed for | Generic ISA; system tests beyond the core set: JTAG, PS/2, WS2812 LEDs, UART auto-baud | done for these; SWD and CAN-style framing planned |
| Core protocols: UART, SPI, I2C | Example programs + system tests with independent protocol models (`tb/06_system`) | done |
| Standard settings: common UART baud rates, SPI modes 0-3, I2C 100 and 400 kHz | System tests: UART at 115200 and 1 Mbaud and auto-baud, SPI modes 0 to 3, I2C at 100 and 400 kHz with clock stretching, NACK and repeated start | done |
| Concurrent protocols, controller and target roles | 4 engines run at once (UART TX and RX concurrently; four random programs together at chip level); SPI target role with re-arm and abort; I2C controller | done for these; a UART + SPI + I2C at-once system test is planned |
| Stretch: low-speed USB and 10 Mbit Ethernet, with line coding, CRC and clock recovery on chip | CRC unit (CRC5 / CRC16 / CRC32, width from polynomial) done; line coder (NRZI, bit stuffing, Manchester, receive clock recovery) in the RTL with engine-level directed tests | in progress |
| Unique capabilities | Cycle timer for pulse measurement and auto-baud; edge waits; data justification; pin ownership; CRC width from polynomial | in progress |
| What we would do differently from RP2040 PIO and TI PRU | 12 Design decisions, D12 | done |
| Design and verification quality: formal, constrained random | Lock-step reference model, constrained random, coverage, planted bugs, independent hand and standard checks; formal properties planned | in progress |
| Run synthesis early, check mapped cell area, leave room for clock tree and routing | Yosys area study with the IHP liberty (v1, v2, v3, per-block and feature ablation) and the TT flow runs, in 14 PPA and physical design | in progress (flow integration) |
| SRAM may be more area-efficient for instruction memory | Evaluated against flip-flops in the area study: four 64 x 16 SRAM macros, 27% smaller and 4x the memory (D4 in 12 Design decisions) | done |
| Gate-level simulation strongly recommended | The `gl_test` job runs `test/` on the routed netlist: both tests pass (run 14, `reports/gl/results.xml`) | done |
| Write-up is weighted heavily: easy to read, explains new techniques | Per-block PDFs + complete guide + issue log (13 Issue log), built from `docs/src/` | in progress (docs in PDFs) |
| Start by getting a UART transmitter out of a pin, then make it programmable | `test_uart_tx` (engine level) is the first passing program | done |
