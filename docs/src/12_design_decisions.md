# 12 Design decisions

This document lists every significant choice in PEMU, the options that were considered, the evidence, and why the chosen option is the best one for this competition. Decisions that were changed by verification or by measurement say what changed them; those cases are also in 13 Issue log.

## How to read this document

Each decision has the same parts:

- **What was decided**, in one or two sentences.
- **A small diagram** where a picture makes the choice clearer.
- **An options table**: every option that was considered, what it would cost or break, and the verdict. The chosen option is in bold.
- **The evidence**: measured area numbers (from `results/synth/`) or test results (from `tb/*/logs/`).

The yardstick, from the competition rules and FAQ: flexibility first (protocols the chip was not designed for), then protocol coverage, unique capabilities, design and verification quality, and a clear write-up, inside 8x4 IHP CMOS5L tiles at a clock that closes timing (60 MHz is supported by the demo board).

Two terms are used throughout:

- **Engine**: one small programmable processor inside PEMU that runs a protocol program and drives pins. PEMU has four.
- **Tick**: one step of an engine. An engine's clock divider (`CLKDIV`) decides how many system clocks pass between ticks.

## D1. Programmable engines, not protocol blocks

**Decision:** PEMU contains no protocol in hardware. It has small engines whose instruction set is built for moving bits on pins with exact timing. A UART, SPI or I2C controller is a short program.

```hflow
Host MCU | RP2350 on the demo board -SPI-> PEMU host interface | loads programs -program-> Engine | one instruction per tick | you -pins-> Outside device | sensor, EEPROM, PC
```

| Option | What it would cost or break | Verdict |
|---|---|---|
| Fixed UART + SPI + I2C peripherals | Explicitly not what the competition wants; cannot learn new protocols. | Rejected |
| A general CPU (RISC-V, 8051) bit-banging pins | A CPU spends several instructions per pin edge (load, mask, store, loop), and its timing depends on the pipeline and branches, so cycle-exact protocols at MHz rates are hard. A CPU also costs most of the area budget before any I/O help. | Rejected |
| eFPGA fabric | On 1 mm², a few hundred LUTs at most; a bitstream flow is heavy for users; the timing of a mapped design is not exact by construction. | Rejected |
| **Small engines with an I/O-oriented instruction set** | Every instruction takes exactly one tick (plus an optional delay), so timing is exact by construction. One instruction can shift a bit out, move a clock pin (side-set) and wait. Programs for full protocols fit in 2 to 44 words. | **Chosen** |

This is the idea behind the RP2040 PIO and TI PRU, which the competition page names as inspiration. What PEMU does differently is listed in D12.

## D2. Four engines

**Decision:** four identical engines run at the same time.

Four engines give: a protocol in both directions at once (UART TX + RX), a controller and a target at the same time, or four independent protocols.

```tree
tt_um_pemu_protocol_emulator | top: registers, pin crossbar, glue (56,823 um^2) | root
  pemu_sync | 16-pin input synchroniser (1,858 um^2) | comp
  pemu_host_spi | SPI host interface (5,949 um^2) | comp
  pemu_engine x 4 | 55,602 um^2 each, without its FIFOs | comp
    pemu_fifo x 2 | TX and RX FIFO (6,040 um^2 each) | obj
  pemu_imem x 4 | one 256 x 16 SRAM macro each (28,127 um^2 each; 64 x 16 when this table was made) | hw
```

The numbers in the tree come from `results/synth/area_hier_v3.txt` (the v3 design, see 14 PPA and physical design).

| Option | What it would cost or break | Verdict |
|---|---|---|
| Two engines | Would make the concurrency demonstrations impossible (for example a two-direction protocol plus a second protocol). | Rejected |
| **Four engines** | Measured (`results/synth/area_sram_v2.txt`): the whole design with four engines, the host interface and the registers is 278,800 um^2 of standard cells plus 61,000 um^2 of SRAM macros, about a third of the 8x4 tile area, which leaves room for routing and for line-coding hardware. | **Chosen** |
| Eight engines | Would not fit with per-engine CRC units and FIFOs. | Rejected |

A per-module area breakdown is in 14 PPA and physical design (section on area per block), and the commands that produced it are in 16 Tools, commands and reports.

## D3. Instruction encoding: 16 bits, 4-bit opcode, 3-bit delay/side-set field

**Decision:** every instruction is 16 bits: `OP` in bits 15-12, the delay / side-set field `DS` in bits 11-9, and an opcode-specific argument `ARG` in bits 8-0.

```hflow
OP | bits 15-12, opcode -then-> DS | bits 11-9, side-set and delay | you -then-> ARG | bits 8-0, operands
```

16-bit instructions halve program memory compared with 32-bit and match the 16-bit SRAM macro width. The 3-bit DS field is split per engine between side-set (0-3 bits) and delay, so an SPI program spends bits on a clock pin while a UART program spends them on delay. Unused opcodes execute as NOP. That is how MEM (11), far jumps (12), arithmetic (13) and more conditions (14) came in later without changing a word of the older programs; 15 is still free.

| Option | What it would cost or break | Verdict |
|---|---|---|
| 32-bit instructions | Double the program memory for the same programs; does not match the 16-bit SRAM macro width. | Rejected |
| 16 bits with a fixed side-set width and a fixed delay width | Every program pays for side-set bits, even a UART program that needs only delay. | Rejected |
| **16 bits, DS field split per engine (`SIDE_COUNT` 0-3)** | Each program chooses how many DS bits are side-set and how many are delay. | **Chosen** |

## D4. Program memory: four private 256 x 16 IHP SRAM macros (changed twice after measurement)

**Decision:** each engine has its own 256-word, 16-bit SRAM macro (`RM_IHPSG13_1P_256x16_c2_bm_bist`).

| Option | Cell area (um^2, measured with Yosys + sg13cmos5l liberty) | Memory | Verdict |
|---|---|---|---|
| v1: one 64-word flip-flop memory shared by 4 engines, 4 read ports | 463,600 total design | 64 words shared | Replaced |
| **v2: four 64 x 16 SRAM macros, one per engine** | 278,800 cells + 4 x 15,240 macros = **339,800 total** | **256 words**, 64 per engine | Replaced by v3 |
| one 256 x 16 macro shared | 28,127 macro | 256 shared, but one port cannot feed four engines that each fetch every clock | Rejected |
| **v3: four 256 x 16 macros, one per engine** | 4 x 28,127 = 112,500 of macros, 51,500 more than v2 | **1,024 words**, 256 per engine | **Chosen** |

The v1 numbers showed program memory and its four 64:1 read multiplexers were the largest single cost, and the I2C controller (44 words) alone filled two thirds of the shared memory, so concurrent protocols did not fit. v2 is 27% smaller and has four times the memory. v3 came from writing device roles: the receiving half of a USB device takes 112 instructions plus its token table, and an I2C device needs room for its registers. In 64 words the host would have to take part in the timing. The larger macro has the same width and power stripe positions, so the floorplan did not change.

**How the synchronous SRAM keeps one instruction per clock:** a synchronous SRAM gives its data one clock after it receives the address. So each clock the engine presents the address its PC will have after the coming edge (`fetch_pc`), and the SRAM's registered output always holds the instruction at the current PC. No fetch stage was added and the instruction set did not change.

```hflow
Engine | computes next PC -fetch_pc-> SRAM 256 x 16 | registered output | hw -instr-> Engine | executes the word at PC
```

The cost is one longer timing path (instruction, execute, next PC, SRAM address), checked by static timing in the flow.

**Single port:** the host may read or write an engine's memory only while that engine is stopped; otherwise the access is refused and HOST_ERR is set (checked in `tb/05_chip`). A flip-flop implementation with identical timing (`PEMU_IMEM_FLOPS`) is kept as a fallback if the macro causes trouble in the flow.

## D5. One shared pin-write unit and one side-set unit per engine

**Decision:** all instructions that write pins share one rotate-and-mask unit; side-set has its own.

```hflow
OUT, MOV, SET | to pins or directions -value, base, count-> Rotate and mask | one per engine | you -pins_out, pins_dir-> Pin crossbar | top level
```

| Option | What it would cost or break | Verdict |
|---|---|---|
| v1: a separate 16-bit "write n bits at pin base" network in each of seven instruction cases | Seven 16-bit crossbars per engine. | Replaced |
| **v2: one rotate-and-mask unit for instruction writes (OUT, MOV, SET to pins or directions) and one for side-set** | Only one instruction executes per tick, so sharing is free. | **Chosen** |

This was part of the 463,600 to 339,800 um^2 reduction.

## D6. Pin model: 16 engine pins, ownership masks, directions from ownership

**Decision:** every engine sees all 16 pins; an ownership mask per engine decides which outputs it drives.

```pins
block: Pin crossbar | project.v · owners of a pin combine as a wired AND
in: pins_out, pins_dir | engines 0-3 | each engine's pin values and directions
in: own | engine slices | ownership mask per engine (16 bits)
out: uio_out, uio_oe | uio[7:0] | engine pins 0-7; enable = direction AND owned
out: uo_out[7:1] | uo[7:1] | engine pins 9-15 (uo[0] is the host MISO)
```

All 16 pins can be read by every engine (two-flop synchronised: engine pins 0-7 come from `uio`, 8-15 from `ui`). Outputs go through an ownership mask per engine; engines that own the same pin behave like chips on one open-drain wire: any 0 wins, and an engine that released the pin leaves it to the others. In the first version the highest-numbered owner won, but then a released line of one engine hid the 0 of another (`flex/FINDINGS.md`, F6). On restart an engine's owned pins become outputs, so push-pull programs need no setup instructions; for open-drain buses `REL_START` makes them start released.

| Option | What it would cost or break | Verdict |
|---|---|---|
| A direction-init register | One more register per engine to program and get wrong. | Rejected |
| Setup instructions in every program | Costs program words and depends on the pin map. | Rejected |
| OR of all engine outputs (as PIO does) | A 1 from one engine hides the 0 of another, the opposite of an open-drain bus. | Rejected |
| Ownership masks, highest owner wins | Two engines cannot share an open-drain line. | Replaced |
| **Ownership masks, directions follow ownership on restart, owners combine as a wired AND** | No setup words for push-pull programs; deterministic sharing. | **Chosen** |

## D7. Open-drain support: side-set can drive pin directions (SIDE_DIR)

**Decision:** a per-engine bit `SIDE_DIR` makes the side-set bits drive pin directions instead of pin values.

I2C, 1-Wire and other wired-AND buses drive a line by switching its direction with the output value held at 0 (open drain: the chip either pulls the line low or lets it float high through a resistor). With SIDE_DIR the side-set bits drive directions, so one instruction moves SCL while another moves SDA, with no extra instructions in the bit loop.

```hflow
Side-set bits | from DS field -SIDE_DIR = 1-> Pin direction | output = pull low, input = release | you -drives-> SCL line | wired-AND with pull-up
```

| Option | What it would cost or break | Verdict |
|---|---|---|
| Separate instructions that change the direction at every SCL edge | Extra instructions in the bit loop, so lower bit rates and longer programs. | Rejected |
| **SIDE_DIR: side-set drives directions** | Same idea as the PIO's side-set to pin directions; no extra instructions. | **Chosen** |

## D8. Host interface: SPI target, mode 0, on ui[2:0] / uo[0]

**Decision:** the host talks to PEMU over a 4-wire SPI link: SCK on `ui[0]`, CS_N on `ui[1]`, MOSI on `ui[2]`, MISO on `uo[0]`.

```pins
block: pemu_host_spi | SPI target, mode 0, MSB first · SCK at most clk / 8
in: sck, csn, mosi | host MCU via pemu_sync | ui[0], ui[1], ui[2], synchronised
out: miso | host MCU | uo[0]
out: reg_we, reg_addr, reg_wdata | registers | WRITE_REG / READ_REG commands
out: imem_we, imem_re, imem_addr | program memories | WRITE_IMEM / READ_IMEM
out: tx_push, rx_pop | engine FIFOs | PUSH / POP commands
```

The demo board's RP2350 has hardware SPI, so a 4-wire SPI host costs only 4 of our 24 pins and needs no custom host hardware. Inputs are synchronised (the host clock is asynchronous to ours), which limits SCK to clk / 8 (6.25 MHz at 50 MHz): about 5 Mbit/s of payload, enough for every protocol in the list except a sustained 10 Mbit/s stream (see the stretch goals). Commands are byte-oriented with auto-incrementing addresses so a program or a burst of FIFO data is one frame.

| Option | What it would cost or break | Verdict |
|---|---|---|
| A parallel bus to the host | Many more pins, which are then not available to the engines. | Rejected |
| A custom host protocol | The host would need custom hardware or bit-banging. | Rejected |
| **SPI target, mode 0** | 4 pins; the RP2350 drives it with its hardware SPI. | **Chosen** |

POP reads use **peek then commit** (issue I3 in 13 Issue log): a word is removed from the RX FIFO only when the host clocks its first bit, so a frame that ends early never loses data.

## D9. Per-engine CRC unit, width taken from the polynomial

**Decision:** each engine has its own 32-bit CRC unit (a CRC, cyclic redundancy check, is a checksum computed by a shift register with feedback). Its width follows the polynomial.

USB (CRC5, CRC16), Ethernet (CRC32), SD cards, Modbus and many others need CRCs at line rate. A 32-bit reflected-form CRC register fed 1 bit per clock from OUT or IN costs about 70 flops per engine and removes the slowest part of those protocols from software. The CRC width follows the polynomial (issue I2): the top set bit of a reflected polynomial is bit (width - 1), so the hardware derives a mask and no width register is needed.

```hflow
OUT or IN bit | as it travels on the wire -1 bit per clock-> CRC register | 32 bits, reflected | you -AND-> Width mask | from top set bit of POLY | hw
```

| Option | What it would cost or break | Verdict |
|---|---|---|
| CRC in software | The slowest part of USB, Ethernet and SD protocols would run as instructions. | Rejected |
| One CRC unit shared by all engines | Serialises CRC use; concurrent USB + Ethernet would collide (A3 in 14 PPA and physical design). | Rejected |
| Fixed CRC5 / CRC16 / CRC32 modes | Loses arbitrary CRCs (SD card CRC7, CAN CRC15, Modbus, Bluetooth) (A4). | Rejected |
| A separate CRC width register | One more register to program and get wrong (issue I2). | Rejected |
| **Per-engine CRC, any reflected CRC up to 32 bits, width from the polynomial** | About 70 flops plus about 32 OR gates per engine; cannot be misconfigured. | **Chosen** |

## D10. Cycle timer and MARK

**Decision:** each engine has a 16-bit counter, TIMER, that counts clocks since the last `MARK` instruction and can be read with `IN`.

A 16-bit counter of clocks since MARK gives programs pulse-width and period measurement: UART auto-baud (demonstrated), PWM capture, ultrasonic sensors, IR remote decoding, DHT-style one-wire sensors. MARK loads 1 so TIMER reads exactly the elapsed clocks (issue I1).

```hflow
wait edge | pulse starts -then-> mark | TIMER = 1 | you -then-> wait edge | pulse ends -then-> in timer | width in clocks | ok
```

| Option | What it would cost or break | Verdict |
|---|---|---|
| Count with a program loop (as on the PIO) | Resolution of one loop iteration, not one clock; the loop occupies the engine. | Rejected |
| A 12-bit timer | Would limit auto-baud to about 100 kbaud and above (A6 in 14 PPA and physical design). | Evaluated, not taken |
| **16-bit timer, read with one instruction** | Measures up to 1.3 ms at 50 MHz (UART auto-baud down to about 6 kbaud). | **Chosen** |

## D11. Pin-event vectors (added after verification)

**Decision:** each engine can name one pin (`ev_pin`) and a level (`ev_pol`). When the pin changes to that level, the engine jumps to a vector address (`ev_pc`) from any state.

Target-role protocols must react when the outside controller ends a transaction at any moment, for example SPI CS rising in the middle of a byte. A program cannot wait for two conditions at once, so before this feature an SPI target got stuck waiting for an SCK edge that never came (issue I5). Each engine can now name one pin and a level; when the pin changes to that level the engine jumps to a vector address from any state, drops partial input bits and keeps its registers, OSR and FIFOs. Uses: SPI target frame end, USB bus reset (SE0), UART break, JTAG TRST, any "abort and resync". Cost: one 16-bit register and a few gates per engine.

```flow
box: ANY STATE | waiting, delaying or stalled
arrow: pin ev_pin changes to level ev_pol (ev_en = 1)
box: JUMP TO ev_pc | partial ISR bits dropped | hw
arrow: next tick
box: VECTOR CODE | registers, OSR and FIFOs kept | ok
```

| Option | What it would cost or break | Verdict |
|---|---|---|
| Polling loops | Cannot sample two pins with one conditional jump; would also slow the bit loop. | Rejected |
| Interrupts with a saved context | More state, and a protocol engine does not need to resume after an abort. | Rejected |
| **Pin-event vector, one per engine** | One 16-bit register and a few gates per engine. | **Chosen** |

## D12. What PEMU does differently from the RP2040 PIO and TI PRU

The RP2040 PIO is a block of four small state machines with a 9-instruction set for pin I/O, sharing 32 instruction words. The TI PRU is a small real-time CPU next to the main processor of TI Sitara chips. Both are named by the competition page as inspiration.

| Topic | PIO / PRU | PEMU |
|---|---|---|
| Timing measurement | PIO: none in hardware (count with a loop); PRU: CPU cycle counter | 16-bit cycle timer read with one instruction: exact pulse widths, auto-baud |
| CRC | none in PIO; software on PRU | CRC unit per engine, any reflected CRC up to 32 bits, width from polynomial |
| Edge waits | PIO waits on levels | WAIT on a rising or falling edge |
| Frame abort | none (CPU must restart the state machine) | pin-event vector per engine |
| Data alignment | PIO: the CPU shifts bytes into place | hardware justification of FIFO words for any threshold |
| Underrun detection | none | non-blocking PULL leaves OSR marked empty, visible to `jmp !osre` and `pull ifempty` |
| Pin sharing | PIO: OR of state machine outputs plus GPIO function select | explicit ownership; several owners combine as on an open-drain wire |
| Open drain | PIO side-set to pindirs (sideset_pindirs) | same idea (SIDE_DIR) |
| Program memory | PIO: 32 instructions shared by 4 SMs | 256 instructions private to each engine (1,024 total), also usable as data by the running program |
| Arithmetic | PIO: none (decrement and compare X with Y); PRU: full CPU | add, subtract, compare, logic, shift and bit test on X and Y, one tick each |
| Outside clock | PIO: wait on the clock pin, several cycles per bit | the clock wire can be the tick: one instruction per edge |
| Host | on-chip CPU | external host over SPI, so the chip is a protocol co-processor for any MCU or PC |

## D13. Clock target: 50 MHz nominal, 60 MHz stretch

**Decision:** the design is built for a 20 ns clock period (50 MHz, `CLOCK_PERIOD` 20 in `src/config.json`), with 60 MHz as a stretch.

**Update after run 5 (place and route):** 20 ns was met in the typical corner with 4.26 ns to spare (about 63 MHz) but not in the slow corner (1.08 V, 125 C), where the SRAM alone needs 5.37 ns from clock to output. Timing is now signed off at 28 ns (35.7 MHz) in the slow corner (`CLOCK_PERIOD` 28; run 8 at 25 ns missed by 0.77 ns, and the typical corner kept 9 ns of margin at 25 ns), and 50 MHz stays the operating clock for the demo board at room temperature. 60 MHz is dropped as a stretch goal: it would need a fetch pipeline stage, which would change the timing of every program (PD2 in 13 Issue log).

**Result (run 14, the first passing build):** at 28 ns the slow corner has +3.52 ns of setup slack (about 40.8 MHz worst case) and the typical corner +12.74 ns (about 65 MHz). The demo board's 50 MHz is inside the typical-corner margin; 35.7 MHz is guaranteed at every corner.

**Final result (run 16):** with timing-driven placement, **20 ns (50 MHz) is met in every corner**: setup slack +0.92 ns slow, +8.08 ns typical, +12.31 ns fast. The sign-off period is back at the original 50 MHz target.

| Option | What it gives | Verdict |
|---|---|---|
| **50 MHz** | Round dividers for common rates (115200 baud: 54 clocks per 1/8 bit, 0.5% error) and margin for the SRAM fetch path. | **Chosen (nominal)** |
| 60 MHz | Supported by the demo board; gives 6 clocks per 10 Mbit/s bit for Manchester. | Stretch |

Final choice after static timing in the Tiny Tapeout flow (see 14 PPA and physical design).

## D14. Floorplan: SRAMs side by side, no engine fences (after an experiment with one SRAM per quarter and engine fences)

**Outcome (runs 10 to 13):** the option marked chosen below was tried and **reversed** after the netlist and placement analysis in 14 PPA and physical design, section 13: the fences cost more Metal3 than they saved. The floorplan of run 8 (macros side by side, no regions) is used with timing-driven placement, which closed 50 MHz in every corner (run 16). The drawings of every arrangement tried are in 17 Place and route journey. The original reasoning is kept below.

**Decision:** the four program-memory macros sit along the bottom edge, one centred in each quarter of the die (x = 93.28, 542.88, 947.52, 1397.12 um), and during global placement each engine's cells are confined to the column above its own macro; the regions are removed after global placement (14 PPA and physical design, section 11).

| Option | What it gives | Verdict |
|---|---|---|
| Macros side by side on the left, no regions (runs 1 to 8) | Short macro row; the placer decides where each engine goes | Replaced: all 52 remaining failing paths of run 8 started at one macro |
| **One macro per quarter plus engine regions during global placement** | Every critical path (SRAM output to engine registers) stays inside one 430 um column; the top band stays free for the host interface next to the pins | **Chosen** |
| Regions kept for the whole flow | Same clustering | Rejected: the resizer's buffers are not region members and would be pushed out of the columns |
| Macros in the middle of the die | Shorter distance to the top-level logic | Rejected: the macros would split the logic and force wires around them on Metal3, the only horizontal layer |
| Inputs on one side, outputs on the other | Shorter pin wires | Not possible: Tiny Tapeout fixes all pin positions on the top edge |

## D15. RTL written for depth, every change measured and proven

**Decision:** on the critical paths, shift amounts and masks come straight from the instruction field (no adder or subtractor in front of a shifter's select lines), masks are thermometer codes, rotation uses a doubled vector, and the configuration-only CRC mask is a chain. Each change is kept only if the mapped netlist shows a shorter path, and the result is proven equal to the previous engine by a formal equivalence check (14 PPA and physical design, section 10).

| Option | Measured | Verdict |
|---|---|---|
| **Masks and rotation rewritten, shifts by the instruction field (A to E)** | deepest path 48 to 44 cells, receive FIFO 45 to 37, area +0.08% | **Chosen** |
| Also a register-controlled shifter for the pushed word (F) | paths into ISR and OSR 17 to 19 cells deeper, area +2.4% | Rejected |
| Fetch pipeline stage | removes the SRAM delay from every path, but every jump and event one clock later | Not needed now; documented as the next step for a faster worst-case clock |

## D16. Packet buffer: lend a stopped engine's SRAM

**Decision:** an engine can use its partner's program memory as a 512-byte data buffer through the MEM instructions (02, 08).

| Option | Bytes for one engine | Minimum Ethernet frame (72 bytes on the wire) | Cost |
|---|---|---|---|
| FIFO join | 16 | no | a few multiplexers |
| FIFO chaining | up to 64 | no | 16-bit paths from every FIFO to every engine |
| **Lend a stopped engine's SRAM (chosen)** | 512 (128 with the first macros) | yes | address and data path to the partner memory, a pointer, 4 instructions, no new storage |
| Faster host link | unchanged | no margin even at exactly 10 Mbit/s | host interface timing |

Measured before the decision: with only FIFOs and the host link, at most 7 words (14 bytes on the wire) of a 10BASE-T frame leave without a gap. The partner must be stopped while its memory is lent, which leaves two engines for other protocols. A program that needs only a few words can use its own memory instead (`mem read own`), and its partner stays free.

## D17. Manchester receive: bit at the edge, not at a sample point

**Decision:** each accepted mid-bit edge delivers its bit; a window of CLKDIV - CLKDIV/4 rejects boundary edges; receive runs at 5 or more clocks per bit (06, I6). The window uses a shift instead of the exact form with an incrementer, after a model sweep showed identical results from 5 to 10 clocks per bit.

## D18. Clock gating by register group, not by register

**Decision:** 64 latch-based clock gates, one per group of registers that change under the same condition (03), with a level-balanced clock tree.

| Option | Measured | Verdict |
|---|---|---|
| One gate per configuration register (12 per engine, first version) | 200 clock buffers below the configuration gates | replaced |
| **One configuration gate per engine (chosen)** | 224 buffers for the same 612 flip-flops: the tree re-forms, so no buffers saved, but 44 fewer gates and 0.7 mW less flow power | chosen |
| Clock-tree level balancing off | the same hold and routing failure as with balancing (17) | rejected |

The saving on protocol traffic is 3.4 to 6 times against run 16 (18). With every gate open, power is 37% above run 16 because of the larger clock tree, which is reported, not hidden.

