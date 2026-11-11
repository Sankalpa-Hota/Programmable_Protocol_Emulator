# PEMU power, performance, area and physical design study

How PEMU can be made better in power, performance, area (PPA) and physical design (PD), with a verdict and a reason for every idea. Measured numbers come from `reports/synth/` (Yosys + IHP sg13cmos5l liberty) and from the Tiny Tapeout LibreLane flow (`reports/pnr/`, `reports/sta/`).

Verdicts:
- **ADOPT**: done, or will be done, and re-verified.
- **EVALUATE**: worth measuring before deciding.
- **REJECT**: considered and turned down, with the reason.

The judging criteria decide the priorities. Flexibility and verification quality come first. PPA matters only as far as it lets us fit more capability, run protocols faster, or close timing and routing with margin. So a change that saves area but costs a capability is rejected, and a change that buys a capability (more engines, deeper FIFOs, a faster clock) is preferred.

## 1. Measured baseline

| Version | Standard cells (um^2) | Macros (um^2) | Flops | Notes |
|---|---|---|---|---|
| v1: 64 words of flip-flops shared by 4 engines | 463,600 | 0 | 3,076 | 4-port flop memory |
| v2: 4 x 64x16 SRAM macros, shared pin-write unit | 278,800 | 61,000 | 2,053 | D4, D5 |
| v3: v2 + line coder + event vectors | 335,359 | 61,000 | | engine 55,602 each (2 FIFOs 6,040 each inside); top glue 56,823; host SPI 5,949; synchroniser 1,858 |

**Reading the v3 numbers:** cells plus macros are 396,400 um^2, 32% of the 8x4 die. Area is not the constraint. The strategy is to spend the spare area on capability the judges reward (concurrency, deeper buffering, faster or more accurate timing, receive-side line coding), as long as timing and routing close with margin. Area-saving ideas that cost capability are therefore rejected below.

Die area for 8x4 tiles: 1724.16 x 710.64 um = 1,225,000 um^2.

## 2. Area

| # | Idea | Verdict | Reason / evidence |
|---|---|---|---|
| A1 | Program memory in SRAM macros instead of flip-flops | ADOPT (v2) | -27% total area and 4x the memory (D4). |
| A2 | One shared rotate-and-mask pin-write unit per engine | ADOPT (v2) | Seven 16-bit crossbars became two (D5). |
| A3 | Share one CRC unit between all engines | REJECT | Saves about 3 x 70 flops but serialises CRC use; concurrent USB + Ethernet would collide. Flexibility first. |
| A4 | Drop the 32-bit polynomial register: fixed CRC5 / CRC16 / CRC32 choices | REJECT | Saves about 30 flops per engine but loses arbitrary CRCs (SD card CRC7, CAN CRC15, Modbus, Bluetooth). Flexibility is the main criterion. |
| A5 | Narrow X and Y to 8 bits | REJECT | 16-bit loop counts and constants (byte counts, timeouts) are needed by USB and I2C programs. |
| A6 | Narrow the TIMER to 12 bits | EVALUATE | 16 bits measure up to 1.3 ms at 50 MHz (UART auto-baud down to about 6 kbaud). 12 bits would limit auto-baud to about 100 kbaud and above. Keep 16 unless area is critical. |
| A7 | Narrow CLKDIV to 12 bits | EVALUATE | 16 bits gives ticks down to 760 Hz at 50 MHz. PS/2 and 1-Wire need ticks around 10-100 kHz, which 12 bits (12 kHz minimum) still covers. Saves 4 flops plus comparator bits per engine. |
| A8 | FIFO depth 4 | EVALUATE upwards | FIFOs are about 30% of engine flops. Depth matters for host latency tolerance; see P-section. |
| A9 | Latch-based FIFOs instead of flop-based | EVALUATE | Latches are 30.8 um^2 versus 49 um^2 per bit, but they need careful timing (pulse write enables) and complicate STA; TT flows support it but it is a risk. |
| A10 | Reset only the flops that need it | ADOPT where safe | The datapath registers (OSR, ISR, X, Y, FIFO storage) do not need reset for correctness. Non-reset flops are smaller in some libraries. In sg13cmos5l, dfrbpq (reset) is 48.99 um^2; check for a smaller non-reset flop. The rule from the competition FAQ (`rst_n` brings the design to a known state) applies to control state; data is overwritten before it is used. Must be re-verified in gate-level simulation with X propagation. |
| A11 | Remove per-engine debug read paths (X, CRC read-back, STATE) | REJECT | They are the observability that makes the chip debuggable in silicon; area is a 16:1 read mux. |
| A12 | Register file: 11 config registers x 4 engines | EVALUATE | Some config is rarely changed; a smaller encoding (for example, packing SIDECFG and INCFG) saves flops but makes the host map harder. Low value. |
| A13 | Yosys `-abc9` / ABC script tuning | EVALUATE | Free area with no RTL change; check with the LibreLane synthesis strategy options (`SYNTH_STRATEGY` AREA 0-3). |
| A14 | One 256x16 macro instead of four 64x16 | REJECT | 28,127 um^2 versus 61,000, but one port cannot feed four engines that fetch every clock. Time-multiplexing the port would make engines run at 1/4 rate or need instruction caches. |
| A15 | Two 128-word macros, each shared by two engines | REJECT | Same port problem, and IHP has no 128x16 macro in the list. |
| A16 | Generic 64:1 host read mux of the register file | ADOPT already | The register read is a case statement; synthesis builds one mux tree. |

## 3. Performance (clock, protocol speed)

| # | Idea | Verdict | Reason / evidence |
|---|---|---|---|
| P1 | Target 50 MHz, aim for 60 MHz | ADOPT | The demo board supports 60 MHz. 60 MHz gives 6 clocks per 10 Mbit/s bit (exact Manchester halves); 50 MHz gives round UART dividers. Choose after STA. |
| P2 | The critical path is SRAM output -> decode -> next PC -> SRAM address | EVALUATE | Measured in STA. If it limits the clock, pipeline the fetch with a 2-entry fetch-ahead (fetch PC+1 and the jump target) or register the decode. |
| P3 | Fractional clock divider (CLKDIV with 4 fraction bits) | EVALUATE | Removes baud error at odd rates (for example 115200 at 50 MHz is 0.5% off with integer division). PIO has this. Costs 4 flops and an adder per engine. High value for UART accuracy at high baud. |
| P4 | Faster host interface (SCK up to clk/4 using oversampled edge detection, or a quad-SPI mode on uio) | EVALUATE | Host bandwidth limits sustained streaming (10BASE-T needs 10 Mbit/s; SPI at clk/8 gives about 5 Mbit/s of payload). |
| P5 | Deeper TX FIFO for one engine (for example, use another engine's SRAM as a 64-word buffer) | EVALUATE | Lets an Ethernet frame be buffered. Large change; only if 10BASE-T frames are a priority. |
| P6 | Single-cycle edge detection without the second synchroniser flop for already-synchronous inputs | REJECT | All pins are asynchronous to the chip clock; two flops are required for metastability safety. |
| P7 | Input sampling at both clock edges | REJECT | Doubles timing complexity; clock recovery in the line coder already centres samples. |

## 4. Power

| # | Idea | Verdict | Reason / evidence |
|---|---|---|---|
| W1 | Clock gating of stopped engines | EVALUATE | An engine that is not enabled still clocks its registers. Integrated clock gate cells exist in sg13cmos5l (check the liberty for an ICG). The TT flow inserts CTS; gating adds risk to CTS. Use enable-based flops (already mostly the case) first. |
| W2 | SRAM read only when the fetch address changes or on a tick | ADOPT candidate | Today REN = 1 every clock. Reading only when needed (tick, restart, event, host access) cuts SRAM dynamic power by up to 1/(CLKDIV+1) for slow protocols. Needs care: the SRAM output must still hold the instruction at PC, which it does if no read happens in between. |
| W3 | Freeze the timer and divider of disabled engines | ADOPT already | Both only count while enabled. |
| W4 | Operand isolation of the CRC and coder | EVALUATE | Their inputs only change when used. |

## 5. Physical design

| # | Idea | Verdict | Reason / evidence |
|---|---|---|---|
| D1 | Macros along the bottom edge, flipped so their pins face the logic, on the power-column grid | ADOPT | Follows the Tiny Tapeout CMOS5L SRAM recipe; I/O pins are on the top edge, so the macro row is far from the pins and leaves the top area for the host interface. |
| D2 | Placement density (PL_TARGET_DENSITY_PCT 60) | EVALUATE | With about 30% utilisation, lower density spreads cells and eases routing; higher density shortens wires. Tune after the first run. |
| D3 | Each engine's logic near its own macro | EVALUATE | Global placement does this automatically through connectivity; check the placement image. Region constraints if not. |
| D4 | Hold-fix buffers | EVALUATE | Check the hold repair count in the reports. |
| D5 | Antenna diodes | ADOPT (flow default) | Precheck must pass. |
| D6 | IR drop | ADOPT check | The SRAM recipe says check the IR drop report shows all VPWR/VGND shapes connected. |
| D7 | Gate-level simulation on the routed netlist | ADOPT | Required by the competition FAQ ("strongly recommended"); the gl_test job runs `test/`. |

## 6. Capability per area (what extra area buys)

| # | Idea | Verdict | Reason |
|---|---|---|---|
| C1 | 4 engines -> 6 or 8 engines | EVALUATE | Each engine is about 1/5 of the logic. If the 8x4 area has room after PnR, more engines allow more concurrent protocols. Pins (16) and host bandwidth limit the value of more than 4-6 engines. |
| C2 | Hardware Manchester decoder for 10BASE-T receive | EVALUATE | Completes the Ethernet stretch goal (TX is done in hardware). |
| C3 | Hardware SE0 / EOP detector for USB | EVALUATE | Helps USB receive; today a program can detect SE0 with WAIT on both data lines. |
| C4 | Instruction-level interrupts between engines (IRQ-triggered vectors) | EVALUATE | Lets one engine start another with no host involvement (already possible with IRQ waits). |
