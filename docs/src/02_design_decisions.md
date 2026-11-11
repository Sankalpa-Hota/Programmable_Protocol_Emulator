# PEMU design decisions

Every significant choice, the options that were considered, the evidence, and why the chosen option is the best one for this competition. Decisions that were changed by verification or by measurement say what changed them; those cases are also in the issue log.

The yardstick, from the competition rules and FAQ: flexibility first (protocols the chip was not designed for), then protocol coverage, unique capabilities, design and verification quality, and a clear write-up, inside 8x4 IHP CMOS5L tiles at a clock that closes timing (60 MHz is supported by the demo board).

## D1. Programmable engines, not protocol blocks

| Option | Verdict |
|---|---|
| Fixed UART + SPI + I2C peripherals | Rejected: explicitly not what the competition wants; cannot learn new protocols. |
| A general CPU (RISC-V, 8051) bit-banging pins | Rejected: a CPU spends several instructions per pin edge (load, mask, store, loop), and its timing depends on the pipeline and branches, so cycle-exact protocols at MHz rates are hard. A CPU also costs most of the area budget before any I/O help. |
| eFPGA fabric | Rejected: on 1 mm², a few hundred LUTs at most; a bitstream flow is heavy for users; the timing of a mapped design is not exact by construction. |
| **Small engines with an I/O-oriented instruction set (chosen)** | Every instruction takes exactly one tick (plus an optional delay), so timing is exact by construction. One instruction can shift a bit out, move a clock pin (side-set) and wait. Programs for full protocols fit in 2 to 44 words. |

This is the idea behind the RP2040 PIO and TI PRU, which the competition page names as inspiration. What PEMU does differently is listed in D12.

## D2. Four engines

Four engines give: a protocol in both directions at once (UART TX + RX), a controller and a target at the same time, or four independent protocols. Measured (reports/synth/area_sram_v2.txt): the whole design with four engines, the host interface and the registers is 278,800 um^2 of standard cells plus 61,000 um^2 of SRAM macros, about a third of the 8x4 tile area, which leaves room for routing and for line-coding hardware. Two engines would make the concurrency demonstrations impossible; eight would not fit with per-engine CRC units and FIFOs. (A per-module area breakdown is added in the area study section of docs/07_tools_commands_reports.md.)

## D3. Instruction encoding: 16 bits, 4-bit opcode, 3-bit delay/side-set field

16-bit instructions halve program memory compared with 32-bit and match the 16-bit SRAM macro width. The 3-bit DS field is split per engine between side-set (0-3 bits) and delay, so an SPI program spends bits on a clock pin while a UART program spends them on delay. Opcodes 10-15 are reserved and execute as NOP, so future extensions do not change old programs.

## D4. Program memory: four private 64 x 16 IHP SRAM macros (changed after measurement)

| Option | Cell area (um^2, measured with Yosys + sg13cmos5l liberty) | Memory |
|---|---|---|
| v1: one 64-word flip-flop memory shared by 4 engines, 4 read ports | 463,600 total design | 64 words shared |
| **v2: four 64 x 16 SRAM macros, one per engine (chosen)** | 278,800 cells + 4 x 15,240 macros = **339,800 total** | **256 words**, 64 per engine |
| one 256 x 16 macro shared | 28,127 macro | 256 shared, but one port cannot feed four engines that each fetch every clock |

The v1 numbers showed program memory and its four 64:1 read multiplexers were the largest single cost, and the I2C controller (44 words) alone filled two thirds of the shared memory, so concurrent protocols did not fit. v2 is 27% smaller and has four times the memory.

**How the synchronous SRAM keeps one instruction per clock:** each clock the engine presents the address its PC will have after the coming edge (`fetch_pc`), so the SRAM's registered output always holds the instruction at the current PC. No fetch stage was added and the instruction set did not change. The cost is one longer timing path (instruction, execute, next PC, SRAM address), checked by static timing in the flow.

**Single port:** the host may read or write an engine's memory only while that engine is stopped; otherwise the access is refused and HOST_ERR is set (checked in `tb/05_chip`). A flip-flop implementation with identical timing (`PEMU_IMEM_FLOPS`) is kept as a fallback if the macro causes trouble in the flow.

## D5. One shared pin-write unit and one side-set unit per engine

v1 had a separate 16-bit "write n bits at pin base" network in each of seven instruction cases. They were replaced by one rotate-and-mask unit for instruction writes (OUT, MOV, SET to pins or directions) and one for side-set. Only one instruction executes per tick, so sharing is free. This was part of the 463,600 to 339,800 um^2 reduction.

## D6. Pin model: 16 engine pins, ownership masks, directions from ownership

All 16 pins can be read by every engine (two-flop synchronised). Outputs go through an ownership mask per engine; the highest-numbered owner wins a shared pin, which is deterministic and lets a "supervisor" engine override another. On restart an engine's owned pins become outputs, so push-pull programs need no setup instructions; open-drain programs (I2C) release their lines with their first instruction. Alternatives (a direction-init register; setup instructions in every program) cost registers or program words and depend on the pin map.

## D7. Open-drain support: side-set can drive pin directions (SIDE_DIR)

I2C, 1-Wire and other wired-AND buses drive a line by switching its direction with the output value held at 0. With SIDE_DIR the side-set bits drive directions, so one instruction moves SCL while another moves SDA, with no extra instructions in the bit loop.

## D8. Host interface: SPI target, mode 0, on ui[2:0] / uo[0]

The demo board's RP2350 has hardware SPI, so a 4-wire SPI host costs only 4 of our 24 pins and needs no custom host hardware. Inputs are synchronised (the host clock is asynchronous to ours), which limits SCK to clk / 8 (6.25 MHz at 50 MHz): about 5 Mbit/s of payload, enough for every protocol in the list except a sustained 10 Mbit/s stream (see the stretch goals). Commands are byte-oriented with auto-incrementing addresses so a program or a burst of FIFO data is one frame.

POP reads use **peek then commit** (issue I3): a word is removed from the RX FIFO only when the host clocks its first bit, so a frame that ends early never loses data.

## D9. Per-engine CRC unit, width taken from the polynomial

USB (CRC5, CRC16), Ethernet (CRC32), SD cards, Modbus and many others need CRCs at line rate. A 32-bit reflected-form CRC register fed 1 bit per clock from OUT or IN costs about 70 flops per engine and removes the slowest part of those protocols from software. The CRC width follows the polynomial (issue I2): the top set bit of a reflected polynomial is bit (width - 1), so the hardware derives a mask and no width register is needed.

## D10. Cycle timer and MARK

A 16-bit counter of clocks since MARK gives programs pulse-width and period measurement: UART auto-baud (demonstrated), PWM capture, ultrasonic sensors, IR remote decoding, DHT-style one-wire sensors. MARK loads 1 so TIMER reads exactly the elapsed clocks (issue I1).

## D11. Pin-event vectors (added after verification)

Target-role protocols must react when the outside controller ends a transaction at any moment, for example SPI CS rising in the middle of a byte. A program cannot wait for two conditions at once, so before this feature an SPI target got stuck waiting for an SCK edge that never came (issue I5). Each engine can now name one pin and a level; when the pin changes to that level the engine jumps to a vector address from any state, drops partial input bits and keeps its registers, OSR and FIFOs. Uses: SPI target frame end, USB bus reset (SE0), UART break, JTAG TRST, any "abort and resync". Cost: one 16-bit register and a few gates per engine.

Alternatives: polling loops (cannot sample two pins with one conditional jump; would also slow the bit loop); interrupts with a saved context (more state, and a protocol engine does not need to resume after an abort).

## D12. What PEMU does differently from the RP2040 PIO and TI PRU

| Topic | PIO / PRU | PEMU |
|---|---|---|
| Timing measurement | PIO: none in hardware (count with a loop); PRU: CPU cycle counter | 16-bit cycle timer read with one instruction: exact pulse widths, auto-baud |
| CRC | none in PIO; software on PRU | CRC unit per engine, any reflected CRC up to 32 bits, width from polynomial |
| Edge waits | PIO waits on levels | WAIT on a rising or falling edge |
| Frame abort | none (CPU must restart the state machine) | pin-event vector per engine |
| Data alignment | PIO: the CPU shifts bytes into place | hardware justification of FIFO words for any threshold |
| Underrun detection | none | non-blocking PULL leaves OSR marked empty, visible to `jmp !osre` and `pull ifempty` |
| Pin sharing | PIO: OR of state machine outputs plus GPIO function select | explicit ownership with deterministic priority; directions follow ownership |
| Open drain | PIO side-set to pindirs (sideset_pindirs) | same idea (SIDE_DIR) |
| Program memory | PIO: 32 instructions shared by 4 SMs | 64 instructions private to each engine (256 total) |
| Host | on-chip CPU | external host over SPI, so the chip is a protocol co-processor for any MCU or PC |

## D13. Clock target: 50 MHz nominal, 60 MHz stretch

50 MHz gives round dividers for common rates (115200 baud: 54 clocks per 1/8 bit, 0.5% error) and margin for the SRAM fetch path; 60 MHz (supported by the demo board) gives 6 clocks per 10 Mbit/s bit for Manchester. Final choice after static timing in the Tiny Tapeout flow.
