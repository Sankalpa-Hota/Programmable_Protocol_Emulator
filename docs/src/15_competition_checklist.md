# 15 Competition checklist

Every rule and suggestion from the Jane Street protocol emulator ASIC competition page (rules updated 2026-11-09), and where this repository meets it. Updated at every milestone.

## How to read this checklist

There are three tables: the hard rules (a design that breaks one is not eligible), the items a submission must contain, and the things the judges say they value. Each row says how PEMU meets the point and its status:

- **done**: finished and checked.
- **in progress**: started; the row says what is left.
- **planned** or **to do**: not started yet.

The documents are referred to by number and title (for example 12 Design decisions); their sources are in `docs/src/`.

```hflow
RTL and tests | done -then-> Flow integration | done | you -then-> GDS and precheck | pass -then-> Gate-level test | pass -then-> UVM and formal | done -then-> Submission | by January 18, 2027
```

## Hard rules

| Requirement | How PEMU meets it | Status |
|---|---|---|
| Open-source, general-purpose protocol emulator ASIC | Apache-2.0 repository; 4 programmable engines, no protocol in hardware | done |
| Reprogrammable after fabrication to support new protocols | Programs and configuration are loaded over SPI at run time (01 Architecture, 02 Instruction set) | done |
| Not a fixed UART + SPI + I2C block set | No protocol-specific logic; every protocol is a program in `sw/examples/` | done |
| Process: IHP 130nm CMOS5L via Tiny Tapeout, main branch of the IHP Verilog template | Repository created from `TinyTapeout/ttihp-verilog-template` main | done |
| Tile size 8x4 in `info.yaml` | set in info.yaml | done |
| Max area 8x4 tiles | final build passes the Tiny Tapeout flow at 8x4: 57.8% utilisation, 0 routing DRC, LVS match (14, section 15) | done |
| Use `rst_n` to reach a known state (flops do not start at 0) | Every flop whose value can be observed is reset synchronously. The FIFO data words are not reset because a word is always written before it is read and an empty FIFO reads 0 to the host. Program memory is loaded by the host after reset. | done; gate-level test passes; formal proof: outputs known after reset (bounded, 11 clocks) |
| Program reloaded after the design is reselected | Host loads the program after every reset; documented | done |
| 24 digital pins: 8 in, 8 out, 8 bidirectional + clk + rst_n | Pin map in 01 Architecture | done |
| Clock that closes timing after place and route; 60 MHz confirmed OK | Final build: 20 ns (50 MHz) met in every corner (setup +2.11 ns slow, +8.79 ns typical; hold +0.26 ns worst) | done |
| Deadline January 18, 2027 | Repository, layout and documents are finished | submission form to be sent |

## Submission contents

| Required item | Where | Status |
|---|---|---|
| Public repo link | GitHub, public | done |
| RTL | `src/` | done |
| Tests | `tb/` (cocotb: block, engine, chip and system levels, 165 runs), `uvm/` (UVM benches), `formal/`, `test/` (template test, also used for gate level) | done: cocotb 165 runs (including full-speed USB, 11 protocol checks, the PS/2 host and a JTAG data register test), UVM 7 benches (187 of 187 runs pass), formal 8 items |
| Passing GDS / precheck from the Tiny Tapeout flow | Final build (GitHub run 52606977837, commit `11116a4`): GDS, precheck (all checks), gate-level test and LVS pass, setup +2.11 ns and hold +0.26 ns worst slack; reports in `results/` | done |
| Architecture and instruction set documentation | 01 Architecture, 02 Instruction set and the per-block documents in `docs/src/` | done |
| Assembler or toolchain with example programs | `sw/pemu/asm.py`, reference model `sw/pemu/iss.py`, 35 example programs in `sw/examples/` | done |
| Write-up of the verification approach | Project report and 11 Verification | done |
| Demo video | the page says it is not required | not planned |

## Things the judges value (from the page and FAQ)

| Criterion | Our answer | Status |
|---|---|---|
| Flexibility: protocols the chip was not designed for | Generic instruction set; system tests beyond the core set: JTAG, PS/2, WS2812 LEDs, UART auto-baud, low-speed and full-speed USB, 10BASE-T, 8-bit parallel bus, CAN-style frames both ways, plain NRZ, parallel capture and READY handshake, CAN arbitration, SWD, 1-Wire | done |
| Core protocols: UART, SPI, I2C | Example programs + system tests with independent protocol models (`tb/06_system`) | done |
| Standard settings: common UART baud rates, SPI modes 0-3, I2C 100 and 400 kHz | System tests: UART at 115200 and 1 Mbaud and auto-baud, SPI modes 0 to 3, I2C at 100 and 400 kHz with clock stretching, NACK and repeated start | done |
| Concurrent protocols, controller and target roles | 4 engines run at once: UART, I2C, SPI and WS2812 together with interleaved host traffic (`test_concurrent_protocols`), UART TX and RX together, four random programs at chip level, two engines exchanging Ethernet frames; SPI target with re-arm and abort; I2C controller | done |
| Stretch: low-speed USB and 10 Mbit Ethernet, with line coding, CRC and clock recovery on chip | USB send and receive at low speed and at full speed (60 MHz clock), 10BASE-T full frames both ways (packet buffer, Manchester receive), checked against independent models (19) | done |
| Unique capabilities | Line coder in every engine, edge-timed Manchester receive, CRC width from the polynomial, packet buffer by SRAM lending, pin-event vector, cycle timer (01) | done |
| What we do differently from RP2040 PIO, TI PRU, NXP FlexIO and XMOS | 01 Architecture, prior work | done |
| Design and verification quality: formal, constrained random | Reference model compared every clock, constrained random, functional and code coverage, planted bugs, standards-based protocol models, formal equivalence, UVM benches, formal properties, gate-level runs of every UVM bench (11) | done: UVM with DPI-C reference model, functional and code coverage, 29 planted bugs caught, formal proofs, 187 of 187 UVM runs on gates |
| Run synthesis early, check mapped cell area, leave room for clock tree and routing | Yosys area studies and the flow runs (14, 17) | done |
| SRAM may be more area-efficient for instruction memory | Evaluated against flip-flops in the area study: four 64 x 16 SRAM macros were 27% smaller with 4x the memory (D4 in 12 Design decisions); the final chip has four 256 x 16 macros | done |
| Gate-level simulation strongly recommended | The `gl_test` job runs `test/` on the routed netlist: both tests pass (GDS run 52606977837, `results/gl/results.xml`). All seven UVM benches also run on gates: 187 of 187 runs pass (`results/gls/`, 11 section 10) | done |
| Write-up is weighted heavily: easy to read, explains new techniques | Project report `report/PEMU_Project_Report.pdf`, then one document per block in `docs/src` and the issue log (13) | done |
| Start by getting a UART transmitter out of a pin, then make it programmable | `test_uart_tx` (engine level) is the first passing program | done |
