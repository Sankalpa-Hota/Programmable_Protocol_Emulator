# Competition requirements checklist

Every rule and suggestion from the Jane Street protocol emulator ASIC competition page (rules updated 2026-11-09), and where this repository meets it. Updated at every milestone.

## Hard rules

| Requirement | How PEMU meets it | Status |
|---|---|---|
| Open-source, general-purpose protocol emulator ASIC | Apache-2.0 repository; 4 programmable engines, no protocol in hardware | done |
| Reprogrammable after fabrication to support new protocols | Programs and configuration are loaded over SPI at run time (docs/01_architecture_and_isa.md) | done |
| Not a fixed UART + SPI + I2C block set | No protocol-specific logic; every protocol is a program in `sw/examples/` | done |
| Process: IHP 130nm CMOS5L via Tiny Tapeout, main branch of the IHP Verilog template | Repository created from `TinyTapeout/ttihp-verilog-template` main | done |
| Tile size 8x4 in `info.yaml` | set in info.yaml | to do (with GDS step) |
| Max area 8x4 tiles | checked by the Tiny Tapeout flow (LibreLane / OpenROAD) | to do |
| Use `rst_n` to reach a known state (flops do not start at 0) | Every flop that matters is reset synchronously; program memory is loaded by the host after reset | done in RTL, checked in gate-level simulation (to do) |
| Program reloaded after the design is reselected | Host loads the program after every reset; documented | done |
| 24 digital pins: 8 in, 8 out, 8 bidirectional + clk + rst_n | Pin plan in docs/01_architecture_and_isa.md section 2 | done |
| Clock that closes timing after place and route; 60 MHz confirmed OK | Target 50-60 MHz, checked by STA in the TT flow | to do |
| Deadline January 18, 2027 | | |

## Submission contents

| Required item | Where | Status |
|---|---|---|
| Public repo link | GitHub (private until submission, which is allowed) | to do |
| RTL | `src/` | done, verifying |
| Tests | `tb/` (IP, block, chip, system levels) and `test/` (template cocotb test, also used for gate level) | in progress |
| Passing GDS / precheck from the Tiny Tapeout flow | GitHub Actions `gds` workflow | to do |
| Architecture and instruction set documentation | `docs/01_architecture_and_isa.md` + per-block docs | in progress |
| Assembler or toolchain with example programs | `sw/pemu/asm.py`, `sw/examples/*.pasm` | assembler done, examples in progress |
| Write-up of the verification approach | `docs/03_verification.md` | to do |
| Demo video | optional | not planned |

## Things the judges value (from the page and FAQ)

| Criterion | Our answer | Status |
|---|---|---|
| Flexibility: protocols the chip was not designed for | Generic ISA; demonstrations beyond the core set (JTAG, SWD, PS/2, CAN-style framing, WS2812 LEDs) | planned |
| Core protocols: UART, SPI, I2C | Example programs + system tests with independent protocol models | in progress |
| Standard settings: common UART baud rates, SPI modes 0-3, I2C 100 and 400 kHz | System tests sweep these | planned |
| Concurrent protocols, controller and target roles | 4 engines run at once; SPI and I2C target programs | planned |
| Stretch: low-speed USB and 10 Mbit Ethernet, with line coding, CRC and clock recovery on chip | CRC unit (CRC5 / CRC16 / CRC32, width from polynomial) done; NRZI, bit stuffing and Manchester support planned | in progress |
| Unique capabilities | Cycle timer for pulse measurement and auto-baud; edge waits; data justification; pin ownership; CRC width from polynomial | in progress |
| What we would do differently from RP2040 PIO and TI PRU | Section in docs/01_architecture_and_isa.md | to do |
| Design and verification quality: formal, constrained random | Lock-step reference model, constrained random, coverage, planted bugs, independent hand and standard checks; formal properties planned | in progress |
| Run synthesis early, check mapped cell area, leave room for clock tree and routing | After verification: TT flow area and timing reports, recorded in docs | to do |
| SRAM may be more area-efficient for instruction memory | Evaluated against flip-flops in the area study | to do |
| Gate-level simulation strongly recommended | Template `test/` runs on the gate-level netlist | to do |
| Write-up is weighted heavily: easy to read, explains new techniques | Per-block PDFs + guide + issue log, as for earlier projects | in progress |
| Start by getting a UART transmitter out of a pin, then make it programmable | `test_uart_tx` (engine level) is the first passing program | done |
