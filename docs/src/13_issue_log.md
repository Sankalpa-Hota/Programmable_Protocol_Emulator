# 13 Issue log

Every real design or specification problem found during verification, with the cause, the fix, how it was caught, and how to think about this class of problem. Testbench-only mistakes are listed separately at the end.

## How to read this log

Each entry has an id and a table with the same rows:

- **Block** (or **Stage**): the part of the chip, or the step of the flow, where the problem was.
- **Symptom**: what was seen from outside, before the cause was known.
- **Caught by**: the bench and test (or the flow job) that showed it. The benches are `tb/01_fifo` to `tb/06_system`; the verification method is taught in 11 Verification.
- **Cause** and **Fix**: what was wrong and what was changed. When the RTL, the reference model and the specification all changed, the entry says so.
- **Why this fix is best**: the alternatives and why they lost.
- **How to think about it** and **Other ways to catch it**: the general lesson, for the reader's own designs.

Ids: **I** entries are design or specification issues; **PD** entries are physical-design (flow) issues; **T** entries are testbench and method lessons. For the design issues a small before / after picture is added. These pictures are drawn from the facts in the entry (they are not copied from a simulation log), and cycles are numbered from 0.

Two words used below: the **reference model** (`sw/pemu/iss.py`) is a Python model of the chip that runs the same program and is compared with the RTL every clock (**lock-step**); a **planted bug** is a deliberate error compiled into the RTL with a `BUG_*` define to prove that the tests can see it.

## Summary

| Id | Block | Found by | Fix |
|---|---|---|---|
| I1 | `pemu_engine` MARK / TIMER | `tb/03_engine` `test_wait_irq_timer` (hand-computed width) | MARK loads 1, so TIMER is the exact elapsed clocks |
| I2 | `pemu_engine` CRC unit | `tb/03_engine` `test_crc16_usb` (published check value) | CRC width taken from the polynomial; every write and step masked |
| I3 | `pemu_host_spi` POP | `tb/04_host_spi` `test_fifos`, `test_random` (error counter) | Peek, then commit at the first SCK rise of the word |
| I4 | `pemu_engine` clock divider | `tb/06_system` `test_uart_rx` | Restart preloads the divider, first instruction on the next clock |
| I5 | engine PULL, `spi_target_mode0` program | `tb/06_system` `test_spi_target` | Non-blocking PULL from an empty FIFO leaves the OSR marked empty |
| I6 | Manchester receive, first design | `tb/03_engine` `test_coder_manchester_rx`, stream 1% slow | Bits taken at the mid-bit edge with a 3/4-bit window; 5 clocks per bit for receive |
| I8 | TX coder line level after a raw pin write | `uvm/05_engine` `test_sv_random` seed 4 | Keep the OUT_BASE of the write in a 4-bit register and read the pin register one clock later |
| I7 | Ethernet receive program | engine model sweep, stream 1% fast | Read 8 bits at a time; end-of-frame zero fill covers the ISR |
| PD1 | LibreLane synthesis / placement | GitHub Actions `gds` job | Exclude all I/O cells from synthesis and PnR |
| PD2 | `pemu_engine` line coder, flow timing settings | GitHub Actions `gds` job, slow-corner STA | Line level read from the pin register one clock later; 28 ns slow-corner sign-off; 1 ns slew limit and 0.5 ns setup margin in repair; slew/cap repair after global routing |
| PD3 | floorplan, flow repair limits | GitHub Actions `gds` job run 8, slow-corner violator list | Slew limit 1 ns and setup margin 0.5 ns in repair; RTL depth cut (D15); one macro per quarter with engine placement regions (D14) |
| PD4 | engine-region flow step | GitHub Actions `gds` jobs runs 10 and 11, region-step log | Nets keyed by name; labelling guard; step fail-safe; offline test with new objects per call and no `getId()` |
| PD5 | floorplan experiment (engine fences) | runs 12 and 13; `scripts/placement_analysis.py` | Fences switched off; run 8 floorplan kept; decisions now made from cut-line, RUDY and connectivity analysis before a run |
| PD6 | packet buffer, top level | `eth-pbuf` build, slow-corner timing report | Capture register for buffer data |
| PD7 | final design, global routing | three `ppa-v2` builds, global-routing log and RUDY | Placement density 40 and routing derate 0.2 |
| PD8 | larger engines, global routing | `gds` job, overflow map | Every engine synthesized on its own, flattened afterwards |
| PD9 | power grid check at the memories | `gds` job after the flow update | Copy of the macro LEF without its empty Metal4 boxes; the check stays on |
| PD10 | wire estimates before routing | slew violations of the routed chip | Wire capacitance fitted to our own routed chip |
| PD11 | hold in the fast corner | sign-off timing of the trial layouts | Hold repair also after global routing, with a target that covers the corners |
| T1 | planted-bug runner | reading a bug log | Runner requires a real run and a real failure |
| T2 | `tb/03_engine` stimulus | planted bug `BUG_OSRE_COND` MISSED | Boundary coverage bin and `test_osre_loop` |
| T3 | `test_osre_loop` expectation | RTL and model agreed | Expectation corrected |
| T4 | chip-level UART test | false failure | Monitor started before the push |
| T5 | chip-level crossbar check | false mismatches | Same-cycle masks |
| T6 | system tests | HOST_ERR set | `push_flow` and an end-of-test HOST_ERR check |
| T7 | protocol device models | SPI mode 3 and I2C 400 kHz failures | `stop()` on every model |
| T8 | I2C tests | last byte missing | `pop_wait` polls STATUS |
| T9 | I2C target model | I2C 400 kHz with stretching failed | Model samples on each SCL high |
| T10 | `test_uart_rx` after SRAM move | HOST_ERR check failed | Driver stops an engine before loading it |
| T11 | line-coder directed tests | three false failures | Counted loop, decode from coder start, stream timed from test start |
| T12 | chip test driver (`tb/common/chip.py`) | USB send test at chip level | Driver writes the line-coder fields of SETCFG |
| T13 | regression runner | first full regression on GitHub | Test-name filter anchored |
| T14 | host interface bench | first full regression on GitHub | Bench reads one FIFO's 16 bits before converting |

## I1. TIMER read one less than the elapsed clocks

| | |
|---|---|
| **Block** | `pemu_engine` (MARK / TIMER) and the spec |
| **Symptom** | A 30-clock pulse measured with `wait edge`, `mark`, `wait edge`, `in timer` read 29 |
| **Caught by** | `tb/03_engine` `test_wait_irq_timer`: the hand-computed expected width. The RTL and the reference model **agreed** with each other, so the lock-step comparison alone could not see it. |
| **Cause** | MARK cleared TIMER to 0 at its clock edge. The timer is 0 during the clock after MARK, so an IN k clocks after MARK reads k - 1. The spec said "counts clocks since MARK" but the encoding did not match that sentence. |
| **Fix** | MARK loads 1. Now TIMER is exactly the number of clocks elapsed since the MARK instruction, and a measurement framed by two identical waits returns the true width. RTL, model and spec changed together. |
| **How to think about it** | Any counter that is "reset by an event and read later" has a fencepost question: is the reset cycle counted? Write the intended reading for a concrete case (MARK at cycle 10, IN at cycle 15 reads 5) into the spec before writing RTL. |
| **Other ways to catch it** | A directed test with a known-width pulse (used here); a formal property `MARK at t, IN at t+k ⇒ value = k`; a review checklist item for every counter. |


**Before and after.** In this picture `mark` executes in cycle 1 and `in timer` executes in cycle 6, five clocks later. Before the fix TIMER was 0 in the clock after MARK, so the read in cycle 6 gave 4; after the fix it starts at 1 and the read gives 5.

```wave
clk     | pppppppppp
instr   | x=xxxx=xxx | mark in
before  | xx=====xxx | 0 1 2 3 4
after   | xx=====xxx | 1 2 3 4 5
```

## I2. CRC-16 gave a wrong value because unused upper CRC bits were set

| | |
|---|---|
| **Block** | `pemu_engine` CRC unit and the spec |
| **Symptom** | CRC-16/USB of "123456789" gave 0xB4D3 instead of the published check value 0xB4C8 |
| **Caught by** | `tb/03_engine` `test_crc16_usb`, which compares with the value published in the CRC catalogue (an outside reference). The RTL and the reference model agreed, so only the outside reference could catch it. |
| **Cause** | `MOV CRC, ~null` set all 32 bits. For a 16-bit polynomial the register must be 16 bits wide; bit 16 shifted down into bit 15 on the first step and corrupted the result. |
| **Fix** | The CRC width now follows the polynomial. In reflected form the top set bit of POLY is bit (width - 1), so the hardware smears it right to form a mask and ANDs every CRC write and step with it. One instruction (`MOV CRC, ~null`) now initialises CRC5, CRC16 and CRC32 correctly, and no width register is needed. |
| **Why this fix is best** | Alternatives were: a separate CRC width register (one more register to program and get wrong); asking programs to clear the upper half by hand (two more instructions and an easy mistake); fixed CRC16 and CRC32 modes (less general). Deriving the width from the polynomial costs about 32 OR gates per engine and cannot be misconfigured. |
| **How to think about it** | When a register is wider than the value it holds, ask what the unused bits do on every operation. Shifts move unused bits into used ones. |
| **Other ways to catch it** | Compare against standard check values for every supported CRC (done on the RTL for CRC-16/USB; CRC5, CRC32 and CAN CRC15 are checked so far only against a Python model of the same update rule, and RTL tests for them are still to add); an assertion that bits above the CRC width are always 0. |


**Before and after** (CRC-16/USB, POLY 0x0000A001, whose top set bit is bit 15):

```flow
box: BEFORE: MOV CRC, ~null | CRC = 0xFFFFFFFF, all 32 bits set | bad
arrow: first CRC step
box: Bit 16 shifts into bit 15 | result 0xB4D3, wrong | bad
back: after the fix
box: AFTER: mask from POLY | top set bit 15, so mask = 0x0000FFFF | hw
arrow: MOV CRC, ~null is ANDed with the mask
box: CRC = 0x0000FFFF | result 0xB4C8, the published check value | ok
```

## I3. Host POP read one word past the end of a transfer (data loss)

| | |
|---|---|
| **Block** | `pemu_host_spi` |
| **Symptom** | After every POP burst one extra RX word was removed from the FIFO. If the FIFO held more data, that word was silently lost; if it was empty, a false host error was flagged. |
| **Caught by** | `tb/04_host_spi` `test_fifos` and `test_random`: the **error counter** was 16 where the model expected 12. The returned data matched, because the lost words were never asked for again in those tests. |
| **Cause** | To keep up with SCK, the interface loads the next 16-bit word as soon as the previous word's last bit arrives, so its first bit is on MISO before the next clock edge. The load also popped the FIFO. But at that moment the interface cannot know if the host will read another word or end the frame. |
| **Fix** | Peek, then commit on first use. The load only copies the FIFO head into the shift register and remembers that it is pending. The FIFO entry is removed (or the underflow error raised) at the first SCK rise of that word, which is the moment the host commits to reading it. If CS rises first, nothing is consumed. Added directed test `test_pop_no_overread` (one word per frame, plus a frame that ends right after the command); the old behaviour is kept as planted bug `BUG_SPI_POP_ON_LOAD` and is now caught by direct data loss. |
| **Why this fix is best** | Alternatives were: (a) a length field in the POP command, which costs a byte per frame and the host must know the count; (b) a one-cycle-later load, which does not remove the read-ahead because the next byte can start immediately; (c) a dummy byte between words, which halves throughput. Peek and commit keeps full speed and needs only 2 flops. |
| **How to think about it** | Any read with a side effect (pop, clear-on-read, interrupt acknowledge) must happen when the consumer commits, not when data is prefetched. Prefetching is only safe for side-effect-free reads. |
| **Other ways to catch it** | Check side effects, not only data: FIFO occupancy and error counters after every frame (this is what caught it); a test that pops one word per frame; an assertion "rx_pop only while a POP word is being shifted out". |


**Before and after.** The case that loses data: the host reads word N and then ends the frame (CS rises) without reading word N+1.

```hflow
Last bit of word N | arrives -load-> BEFORE: word N+1 loaded and popped | bad -CS rises-> Word N+1 lost | never read | bad
```

```hflow
Last bit of word N | arrives -load-> AFTER: word N+1 copied, pending | hw -CS rises-> Nothing consumed | word N+1 stays in FIFO | ok
```

If instead the host goes on reading, the first SCK rise of word N+1 commits it: only then is it removed from the FIFO.

## I4. First instruction after a restart was delayed by a whole divider period

| | |
|---|---|
| **Block** | `pemu_engine` clock divider |
| **Symptom** | UART RX at 115200 baud received one wrong byte (0xFF) and lost the others when a byte started 13 clocks after the host enabled the engine. At 1 Mbaud the same test passed. |
| **Caught by** | `tb/06_system` `test_uart_rx`. The event waveform with the engine's PC showed the program's first instruction ("wait for idle line") ran 54 clocks after enable, by which time the start bit had begun, so the receiver locked on in the middle of a byte. The reference model run of the same program on a clean line proved the program itself was right. |
| **Cause** | Restart cleared the divider counter to 0, so the first tick came `CLKDIV + 1` clocks later. At low speeds (large CLKDIV) the start latency grew to microseconds and depended on the configured speed. |
| **Fix** | Restart preloads the divider counter with CLKDIV, so the first instruction always runs on the next clock. The start latency is now 1 clock at every speed. RTL and model changed together; the test link also idles for 2 bit times before the first frame, as a real line does. |
| **Why this is best** | Alternatives: (a) leave it and document "wait CLKDIV clocks after enable" (a trap for every host program); (b) a separate start-delay register (more state, no benefit). Preloading costs nothing and makes timing independent of speed. |
| **How to think about it** | Whenever a counter gates the first action after a start event, check the latency of that first action at the slowest setting, not just the steady-state period. |
| **Other ways to catch it** | A directed test that measures start latency for several CLKDIV values; an assertion "restart at t, then the first instruction executes at t+1". |


**Before and after.** In this picture `CLKDIV` is 3, so the divider gives one tick every 4 clocks, and restart is in cycle 1. Before the fix the first tick (the first instruction) came `CLKDIV + 1` = 4 clocks later, in cycle 5; after the fix it comes on the next clock, in cycle 2, and the period is unchanged.

```wave
clk     | pppppppppppp
restart | 010000000000
before  | 000001000100
after   | 001000100010
```

## I5. SPI target: a filler byte prefetched at the end of a frame was sent in the next frame

| | |
|---|---|
| **Block** | engine PULL semantics, and the `spi_target_mode0` program |
| **Symptom** | After a frame that ended with an underrun (device answered 0xFF), the host queued 0x77 for the next frame, but the next frame still answered 0xFF. |
| **Caught by** | `tb/06_system` `test_spi_target`, second frame. |
| **Cause** | In SPI mode 0 the first MISO bit must be valid before the first clock edge, so the device fetches its next reply as soon as a byte ends, before it can know whether the frame goes on. A non-blocking PULL from an empty FIFO loaded the filler and marked the OSR full, so at the next frame start the program could not tell the filler from real data. |
| **Fix** | A non-blocking PULL from an empty FIFO still loads the filler from X but leaves the OSR marked **empty**. The program does `pull ifempty noblock` at every CS fall: a stale filler is replaced by queued data, a real prefetched byte is kept. Programs can also detect underruns with `jmp !osre`. RTL, model, spec and program changed together; the engine lock-step regression re-run. |
| **Why this is best** | Alternatives: (a) discard the prefetched byte at every frame start (loses real data that was queued in time); (b) a "peek without pop" pull (more hardware: a second FIFO read path and a commit instruction); (c) require the host to always pre-fill (pushes the problem to every user). The chosen change is one constant in the RTL and gives programs a new capability (underrun detection). |
| **How to think about it** | Same family as I3: anything prefetched speculatively must be distinguishable from committed data, or be undoable. |
| **Other ways to catch it** | Multi-frame tests where the host is late on purpose (this test); a coverage bin for "underrun at a frame boundary". |


**Before and after.** Frame 1 ends with an underrun, so the device prefetches the filler (0xFF from X); the host then queues 0x77 before frame 2.

```hflow
Frame 1 ends | TX FIFO empty -pull noblock-> BEFORE: filler loaded, OSR full | bad -CS falls-> Frame 2 answers 0xFF | 0x77 ignored | bad
```

```hflow
Frame 1 ends | TX FIFO empty -pull noblock-> AFTER: filler loaded, OSR empty | hw -pull ifempty noblock-> Frame 2 answers 0x77 | queued data used | ok
```

## I6. Manchester receive inserted a bit when the stream was 1% slow

**Symptom.** `test_coder_manchester_rx` at 4 clocks per bit with the stream 1% slow decoded the first word, then the second word came out one bit shifted. The RTL and the model agreed every clock, so the design itself was wrong, not the RTL.

**Cause.** The first design sampled each bit a quarter bit after its mid-bit edge, the way the NRZ receiver samples at mid-bit. At 4 clocks per bit a half bit is 2 clocks. As the stream drifted, a mid-bit edge sometimes arrived on the same clock as the sample, the sample was taken and the reload scheduled a second sample for the same bit.

**Fix.** No sample point: every accepted mid-bit edge delivers its bit, and a 3/4-bit window rejects boundary edges (06). A model sweep then showed 4 clocks per bit still fails at some phases when the sender is slow, because a late boundary edge and an early mid-bit edge can land on the same clock. 5 clocks per bit has a one-clock guard band, so Ethernet receive runs at 50 MHz.

**Lesson.** At a few clocks per bit, check every phase of the stream against the clock, not one.

## I7. Ethernet receive lost a bit when the sender was 1% fast

**Symptom.** At 50 MHz with the stream 1% fast, a bit was dropped inside a run of ones.

**Cause.** With a fast sender some bit times give no tick, so the program misses an instruction slot. The program read 16 bits at a time and the deserializer buffer is 16 bits, so it was full when the tick was missing and the next bit was dropped.

**Fix.** The program reads 8 bits at a time, which leaves 8 bits of slack. The end-of-frame zero fill was extended to a word whose first byte is already in the ISR, so a frame with an odd number of bytes still completes.

**Lesson.** A receiver buffer as deep as the read width has no slack for timing jitter.

## I8. TX coder line level taken one clock late after a raw pin write (fixed)

Found by the UVM constrained-random engine test (`test_sv_random`, seed 4), not by any directed test. After `SET PINS` or `MOV PINS` writes the coder pin, the coder takes the new line level one clock later from `pins_out_r[out_base]`. It uses OUT_BASE as it is in that next clock. If the program changes OUT_BASE in exactly that clock, the coder takes the wrong pin's level and the line stays wrong (cycle 3255: RTL 1, model 0). The same result appears with every clock gate turned into an enable, so the gating is not involved.

Impact: only a program that rewrites OUT_BASE in the clock right after a raw write. No protocol program does this.

Fix: a 4-bit register `ob_q` keeps the OUT_BASE of the raw write, and in the next clock `line_e` and `lvl_e` read `pins_out_r[ob_q]`, which holds the written pins. Capturing the level directly from `nx_pout` failed slow-corner setup by 1.49 ns in the flow, because it hung the pin-write logic and a 16-way mux off the SRAM output. With the register form the miss fell to 0.69 ns, and the rest was closed by shortening the stall logic on the same path (14, section on the param build). The reference model already had the right behaviour and is unchanged. Seed 4 now passes, the full UVM regression passes, and Yosys proves the rest of the design equal to the previous RTL with only this change applied.

## I9. CAN receiver ACK started in the middle of the ACK slot (fixed)

Found by a stricter CAN model. The receiver's ACK was dominant only from 58 percent of the ACK slot to its end. The old model sampled the slot at 75 percent and passed, but a node with an earlier sample point (CAN allows 50 to 90 percent) would have seen no ACK and signalled an ACK error.

Cause: with `RX_SYNC` the divider is re-aligned so that ticks sit mid-bit, which is right for sampling. Instructions run on the same ticks, so every pin write landed mid-bit, and the program cannot wait half a bit (the smallest delay is one tick).

Fix: a generic option, `OUT_PHASE` (OUTCFG bit 9). When set, the pins and directions the engine drives take their new values half a tick after the instruction, which with `RX_SYNC` is the bit boundary. Two 16-bit registers per engine hold the values; their clock gate stays closed when the option is off, so every other program keeps its exact timing and power. `can_rx` drives the ACK after 14 CRC bits and reads the 15th from the decoder afterwards. The ACK is now dominant from 8 to 114 percent of the slot. The reference model implements the option, the random engine tests run every third segment with it on, and the planted bug `BUG_OUT_PHASE_EVERY_CLOCK` is caught. Cost: about 2,460 um^2 per engine in synthesis.

## PD1. Synthesis used an I/O pad cell as a buffer inside the core

| | |
|---|---|
| **Stage** | Tiny Tapeout LibreLane flow (physical design), first run with the SRAM macros |
| **Symptom** | Global placement failed: `[GRT-0010] Instance _51418_ is not placed`. |
| **Caught by** | The GitHub Actions `gds` job. The flow's run directory (artifact `GDS_logs`) showed that `_51418_` is an `sg13cmos5l_IOPadOut16mA`, and the synthesis log said `ABC RESULTS: sg13cmos5l_IOPadOut16mA cells: 1`. |
| **Cause** | The cell libraries given to synthesis include the CMOS5L I/O library, and the PDK's `synth_exclude.cells` only removes five special flops and clock gates. ABC found that the pad cell computes "output = input" and used it as a buffer. A pad cell has no legal site in the core rows, so placement could never place it. |
| **Fix** | Our own `src/synth_exclude.cells` and `src/pnr_exclude.cells`: the PDK's entries plus all 22 cells of the I/O library, set in `src/config.json` (`SYNTH_EXCLUDED_CELL_FILE`, `PNR_EXCLUDED_CELL_FILE`). PnR is covered too, because the resizer could make the same choice when it inserts buffers. |
| **How to think about it** | A technology mapper picks any cell whose function matches. Every library given to it must contain only cells that are legal in the place they will be used. Check the synthesis cell report for unexpected cell types before blaming placement. |
| **Other ways to catch it** | Grep the synthesis statistics for cell families other than standard cells; a pre-placement check that every instance's master is a CORE-class cell or a declared macro. |


**Before and after:**

```hflow
Synthesis libraries | standard cells and I/O cells -ABC-> IOPadOut16mA | used as a buffer | bad -placement-> GRT-0010 | instance not placed | bad
```

```hflow
Synthesis libraries | I/O cells excluded -ABC-> Standard cells only | CORE-class buffers | ok -placement-> Placement passes | run 3 reached routing | ok
```

## PD2. Setup timing failed in the slow corner (run 5)

| | |
|---|---|
| **Stage** | Tiny Tapeout LibreLane flow, run 5 (first run to finish routing) |
| **Symptom** | All steps passed (0 DRC, LVS clean, hold met), then the run stopped with `Setup violations found in the following corners: nom_slow_1p08V_125C`. Worst slack -5.38 ns, 557 failing paths. |
| **Caught by** | The flow's deferred setup checker; the paths were read in `56-openroad-stapostpnr/nom_slow_1p08V_125C/max.rpt` of the run artifact, and the endpoint flops were named by looking them up in the final netlist. |
| **Cause** | Two things together. (1) Every path starts at an SRAM output, which needs 5.37 ns after the clock in the slow corner, because the engine decodes and executes the instruction in the same cycle it leaves the SRAM (no fetch stage). (2) The worst paths also went through the whole pin-write unit into the line-coder flops: on a raw pin write the coder copied the new pin level from `nx_pout[out_base]` in the same cycle. |
| **Fix** | RTL: a flag `line_pend` makes the coder read the level from `pins_out_r[out_base]` one clock later (`line_e`); the change cannot be seen at the pins because the raw write also takes the pin away from the coder for that clock, and the engine bench checks it against the model every clock. Flow: `CLOCK_PERIOD` 28 (35.7 MHz worst case; typical silicon met 25 ns with 9 ns to spare), a 1 ns slew limit (`MAX_TRANSITION_CONSTRAINT`) so the slow `buf_1` chains are repaired, a 0.5 ns setup target for post-CTS repair (run 8 at 25 ns still missed by 0.77 ns), and slew/cap repair after global routing (timing repair after global routing was tried in run 7 and removed because its re-route overflowed). Details and alternatives in 14 PPA and physical design, section 7. |
| **How to think about it** | When a path starts at a slow macro output, look at what the path does after the macro, not only at its length: a value that is only needed one clock later should be taken from a register, not from the middle of the datapath. Check timing at the slow corner during design, not only at the end. |
| **Other ways to catch it** | Run OpenSTA with the slow-corner liberty after synthesis (before placement) using the SRAM's slow liberty; it would have shown the same SRAM-to-coder path in minutes instead of a full flow run. |

**Before and after:**

```hflow
SRAM output | 5.37 ns -decode-> Pin-write unit | 16-bit rotate and mask -same clock-> coder_lvl flop | slack -5.38 ns | bad
```

```hflow
SRAM output | 5.37 ns -decode-> Pin-write unit -clock edge-> pins_out_r | register -next clock-> coder_lvl flop | short path | ok
```

## PD3. Run 8: the last 0.77 ns, all from one SRAM

| | |
|---|---|
| **Stage** | Tiny Tapeout LibreLane flow, run 8 (25 ns, after the PD2 fixes) |
| **Symptom** | Routing, LVS, antenna and hold all clean; setup failed only in the slow corner: worst slack -0.77 ns, 52 paths. |
| **Caught by** | The flow's setup checker; the violator list of `57-openroad-stapostpnr/nom_slow_1p08V_125C` grouped by endpoint register (receive FIFO words 40, pin directions 10, pin values 2), every start point `imem1.u_sram`. |
| **Cause** | Three contributions. (1) The worst path ran through chains of the smallest buffer with 1.0 to 1.6 ns transitions; the library allows 2.5 ns, so the repair step considered them legal. (2) Adders and subtractors sat in front of shifter and mask select lines in the engine (`lowmask(arg + 1)`, shift by `arg + 1`, `16 - s` in the rotate). (3) Nothing kept an engine's logic next to its own SRAM, and with the macros side by side engine 1's paths were the longest. |
| **Fix** | (1) `MAX_TRANSITION_CONSTRAINT` 1.0 ns and `PL_RESIZER_SETUP_SLACK_MARGIN` 0.5 ns, `CLOCK_PERIOD` 28. (2) RTL rewritten for depth, measured and formally proven equal (D15). (3) One macro per quarter and per-engine placement regions during global placement (D14). |
| **How to think about it** | When every failing path starts at one block, look at where the logic it feeds was placed, not only at the logic itself. A library limit is a legality limit, not a quality target: set your own slew limit. |
| **Other ways to catch it** | Look at the placement picture of the first routed run and colour cells by engine; check the worst path's slews before choosing a clock. |

## PD4. Run 10: the engine-region step labelled only 39% of the cells

| | |
|---|---|
| **Stage** | Tiny Tapeout LibreLane flow, run 10 (first run with `Project.EngineRegions`) |
| **Symptom** | Global routing failed (`GRT-0229`, edge usage 2876 over the limit 2800). Global placement already showed 26 to 39% of its tiles overflowed (run 8: 6%). |
| **Caught by** | The region step's own log on the diagnostics branch: "pass 1: 9888 cells labelled, 0 changed", 151,000 um^2 of cells left as top level, and 87,962 "nets" counted for a design with about 32,000. |
| **Cause** | The OpenDB Python bindings return a new wrapper object for every `getNet()` call. The script used those objects as dictionary keys, so two cells on the same net held two different keys: labels could pass from a named net to its cells, but never from one cell to the next. Most cells stayed unlabelled; the fences kept them out of the engine columns, so they were packed into the band along the top edge, which congested the routing there. The offline test had used one Python object per net, which hid the bug. |
| **Fix** | Nets are keyed by their name (the first fix used `getId()`, which these bindings do not have: run 11 stopped on it). The step is now fail-safe: any error removes partly created regions and placement continues without them. The offline test now returns a new object per call; with it, the old script reproduces run 10 exactly (pass 1, 0 changed) and the new one labels 98%. A guard creates no regions if less than 85% of the cell area is labelled, which falls back to the known-good placement of runs 5 and 8. |
| **How to think about it** | A test double must reproduce the behaviour that matters of the real interface, including object identity. A new optimisation step should have a guard that turns it off when its own result looks wrong. |
| **Other ways to catch it** | Compare the step's own counts with known numbers (nets in the design); fail the step if labelling stops early with most cells unlabelled. |

## PD5. Engine fences made routing worse (run 12)

| | |
|---|---|
| **Stage** | Tiny Tapeout LibreLane flow, run 12 (engine regions working as intended) |
| **Symptom** | Global routing overflow on Metal3 (4,108), wire length up 32% over run 8. |
| **Caught by** | The flow; then explained with `scripts/placement_analysis.py` on the placed designs of runs 8 and 12: worst cut line 0.99 of the Metal3 capacity (run 8: 0.77), 253 long nets of cells fenced away from their partners, and 287 engine-to-crossbar nets crossing the hot spot (run 8: 126). |
| **Cause** | The floorplan idea (each engine above its own SRAM) ignored the dominant connectivity: the design is a star around the pin crossbar, which must stay near the pins. Hard fences also lock the few shared cells into one engine's column. |
| **Fix** | Fences switched off; run 8's floorplan with the timing fixes that do not move it. Run 13 (hub moved to the centre) was cancelled because the same analysis predicted a worse cut line (1.29). |
| **How to think about it** | Measure the connectivity matrix and the cut-line demand before choosing a floorplan; on a one-horizontal-layer stack, the question is which long connections become horizontal. |
| **Other ways to catch it** | Run the cut-line and RUDY estimate on a trial placement before a full flow run. |

## PD6. The packet buffer cost 0.55 ns on the most critical path

**Symptom.** The build with the packet buffer met timing with only 0.12 ns of setup slack in the slow corner (run 16: 0.92 ns).

**Cause.** The timing report showed the worst path from engine 0's SRAM output to engine 0's pin-direction register, the same logic as in run 16. The SRAM output now also fed engine 1 as buffer data, so the tool added a max-capacitance buffer and a long-wire buffer on that net, 0.27 and 0.28 ns.

**Fix.** A capture register next to each memory carries the buffer word, so the instruction net has one short extra load. It costs one clock of buffer read latency (03, 08).

## PD7. The final design overflowed Metal3

**Symptom.** Three builds of the combined design, each with a different clock-tree setting, failed in global routing with the same 2,021 hold endpoints and 119 overflows on Metal3.

**Cause.** The same count in all three pointed at the design. Global-routing demand had grown from 39.3% (run 16) to 52.5%, and RUDY on the placement showed horizontal hot spots up to 0.84 of capacity while vertical demand averaged 0.18 (14, section 14).

**Fix.** Global-routing derate 0.3 to 0.2 and placement density 45 to 40. The derate alone (r1) and the derate with a smaller hold margin (r2) routed but missed setup in the slow corner. Both together (r3) passed, and the final build uses them.

## PD8. The larger design overflowed Metal3 again: decoders shared by all engines

**Seen.** The first layout with 256-word memories stopped in global routing: 86 overflows on Metal3, wire length 3.21 m against 2.78 m before. The hot spot was just above the memories.

**Cause.** The four engines are copies of one module. Synthesis flattened them first and then merged equal logic, so the register address decoders of the four engines became one set. About 25 nets of 1 to 1.7 mm, each with 50 to 90 loads, ran across the whole chip.

**Fix.** `SYNTH_HIERARCHY_MODE` is `deferred_flatten`: every engine is synthesized on its own and flattened afterwards. The RTL did not change. Three variants ran side by side:

| Variant | Routing | Setup slack, slow corner | Smallest hold slack |
|---|---|---|---|
| Engines synthesized one by one | clean | +0.72 ns | +0.09 ns |
| Router derate 0.15 instead of 0.2 | clean | +1.13 ns | +0.03 ns |
| Both | clean | +0.84 ns | -0.01 ns, one violation |

The first one was chosen: it removes the cause, and hold slack cannot be repaired after fabrication by a slower clock.

## PD9. The power check called 36 stripe crossings a short

**Seen.** All three variants routed and met timing, then stopped at the final power grid check: 36 places where a VPWR stripe is "shorted" to a memory macro. The flow had moved from LibreLane 3.1.0.dev4 to 3.1.0 since the last build.

**Cause.** In each bit-cell column of the macro the pins `VDD!` and `VDDARRAY!` lie in line with a gap of 6.6 um between them. Our stripe crosses the gap, since both pins belong to VPWR. The macro's LEF has Metal4 obstructions in the gap, but its GDS has no metal there.

**Check.** The stripes of the routed layout were laid over the Metal4 of the macro's GDS. Every piece of macro metal that a stripe touches, or comes within 0.2 um of, is a pin of the same supply; there are 9 such gaps per macro, 36 in all.

**Fix.** Place and route reads a copy of the LEF without these 16 empty boxes (`scripts/sram_lef.py`). The check itself stays on.

**Confirmed.** With the new LEF copy the check reports "All shapes on net VPWR are connected", and the same for VGND. The chip before this change, built again with the new flow version, stops at the same check, so the cause was the flow update and not the RTL.

## PD10. Wires were estimated at half their capacitance

**Seen.** Before routing the flow counted 3 slew violations, after routing 1,605. Among them were 15 input pins of the memories. The worst had a slope of 1.71 ns in the slow corner, and the memory is characterised only up to 0.595 ns. Setup and hold passed, but for these pins with numbers extrapolated beyond the tables. The chip before had the same problem on 15 pins, up to 0.92 ns.

**Cause.** Until the wires are routed, the flow estimates them from the technology LEF: 0.092 fF per um. That value leaves out the coupling to neighbouring wires. A fit over all 36,756 nets of our routed chip (`scripts/fit_wire_rc.py`, R2 = 0.98) gives 0.170, 0.185 and 0.138 fF per um on Metal2, Metal3 and Metal4, in total 1.9 times the estimate. The resistance was right. Placement, buffering and timing repair had all worked with wires that looked half as heavy as they are.

**Fix.** `LAYERS_RC` in `src/config.json` holds the fitted values.

**Result.** Same RTL, same flow, only the wire values and the margins of the repair after global routing changed: slew violations in the slow corner fell from 1,605 to 17, pins over their load limit from 14 to 0, and setup slack in the slow corner rose from +0.78 to +1.66 ns. The memory pins improved from 1.71 to 0.94 ns but stayed over their own limit, because the repair step aims at the one global limit in the configuration and not at the limit of each pin. A lower global limit fixes them: with 0.75 ns 11 pins were over (worst 0.83 ns), with 0.6 ns 2 (0.67 ns), and with 0.5 ns, the final setting, none in any corner. That costs 6% more cell area than the 1 ns limit. With correct wires the flow also found that hold was not met: PD11.

## PD11. Hold was repaired before the clock wires were known

**Seen.** With the wires of PD10 the routed chip missed hold in the fast corner, on 1 to 14 paths depending on the settings, by 0.02 to 0.13 ns. A larger margin in the hold repair (0.3 instead of 0.2 ns) did not help: the same path, the host address register to address bit 7 of memory 3, missed by 0.044 instead of 0.020 ns.

**Cause.** The slack of this path was followed through the flow (typical corner until routing):

| Step | Slack of the path |
|---|---|
| after the hold repair | +0.63 ns |
| after global routing and design repair | +0.18 ns |
| after routing, fast corner | -0.04 ns |

The branch of the clock tree to the memories has a long trunk wire. Its real length is known only after global routing, and then the clock reaches memory 3 later by 0.33 ns. The hold repair had already run, and the second one, after global routing, had been switched off since an early build in which it overflowed Metal3. The repair steps also look at the typical corner only, and the fast corner came out about 0.2 ns worse.

**Fix.** The hold repair after global routing is on again (`RUN_POST_GRT_RESIZER_TIMING`), with a target of 0.35 ns to cover the difference between the corners. Hold is now positive in every corner (+0.26 ns at worst in the final layout), and Metal3 does not overflow (62% used).

**Lesson.** A margin helps only in a step that sees the problem. Follow the slack of the failing path through the steps before raising a margin.

## Testbench and method lessons

| # | What went wrong | Effect | Fix and lesson |
|---|---|---|---|
| T1 | The planted-bug runner passed a test list containing `\|` to the simulator make file, where the shell read it as a pipe. No bug build ever ran, and the runner counted "no PASS line" as "bug caught". | 13 of 13 planted bugs were reported caught while nothing had been simulated. | The runner now requires that the bench actually ran (`TESTS=` line present) and that at least one test failed; anything else is reported as ERROR. Lesson: a checker must distinguish "failed" from "did not run". Always open one bug log and look at the actual mismatch. |
| T2 | Random stimulus never executed `jmp !osre` exactly when the OSR count equalled the threshold. | Planted bug `BUG_OSRE_COND` (off by one in that compare) was MISSED. | Added coverage bin `jmp7_boundary` and directed test `test_osre_loop` (the natural "shift until empty" idiom). Lesson: every comparison needs a coverage bin at its boundary value, not just taken / not taken. |
| T3 | `test_osre_loop` expected `~y` to equal the bit count, but y counts down from 0, so `~y` is the count minus 1. | False failure (RTL and model agreed). | Expectation corrected. Lesson: when a hand expectation disagrees with two independent models that agree with each other, check the hand math first. |
| T4 | The chip-level UART test started recording the output pin only after the SPI push returned; the engine had already sent most of the first byte. | False failure: decoded 1 garbage byte. | Record in a background task started before the push. Lesson: start monitors before stimulus, never after. |
| T5 | The chip-level crossbar check used pin-ownership masks sampled one clock earlier. | False mismatches exactly on the cycle the host changed a mask. | Compare with the masks in effect in the same cycle. Lesson: a combinational output must be predicted from same-cycle inputs. |
| T6 | System tests pushed 6 bytes into a 4-entry TX FIFO without checking for space. | One byte dropped and HOST_ERR set (correct chip behaviour). | Added `push_flow` (polls STATUS before each word) and a HOST_ERR == 0 check at the end of every system test. Lesson: the test host must follow the same rules as real host firmware. |
| T7 | Protocol device models from earlier loop iterations were never stopped: several SPI peripherals drove MISO and two EEPROMs answered at 0x50. | SPI mode 3 and I2C 400 kHz failures. | Every device model has `stop()`, called before the next configuration. Lesson: a model is a driver; two drivers on one net is a testbench short circuit. |
| T8 | I2C tests waited a guessed time before popping results. | The last byte arrived after the pop. | `pop_wait` polls STATUS for data. Lesson: synchronise on events, not on estimated delays. |
| T9 | The I2C target model waited for SCL low before each bit. After stretching the clock it released SCL straight into the first data bit's high phase and missed that bit. | I2C 400 kHz with clock stretching failed: every byte after the address shifted by one bit. | Model samples on each SCL high; it waits for SCL low only after a START. Lesson: a protocol model's own optional features (stretching) need their own directed checks before the DUT is blamed; here the reference-model run of the program and the passing 100 kHz case pointed at the model. |
| T10 | After the move to per-engine SRAM program memory, `test_uart_rx` reloaded engine 1's program while it was still running. | The chip correctly refused the write and set HOST_ERR (the new rule: one-port memory, host access only while stopped); the test's HOST_ERR check failed. | The host driver stops an engine before loading it. Lesson: a new hardware rule must be reflected in the host driver; the end-of-test HOST_ERR check turned a silent hazard into a visible failure. |
| T11 | Line-coder directed tests: the USB TX program ended after one word (`jmp !osre` is false right after a 16-bit OUT empties the OSR); the Manchester decoder looked for the first edge, but a bit whose first half equals the idle level has none; the USB RX stimulus timed bits from the absolute cycle count, which included program loading, so the first symbol got zero clocks. | Three false failures; the lock-step comparison (RTL = model every clock) stayed clean, which pointed at the tests. | Counted loop; decode from the coder's own start; time the stream from the start of the test. The model was used as a fast debugger (Python, no simulator) to see the coder decode SYNC correctly. Lesson: when RTL and model agree every clock, debug the test's assumptions first, and use the model to do it quickly. |
| T12 | The chip-level host driver never wrote the line-coder fields of SETCFG (`config()` only wrote SET_BASE and SET_COUNT), and the chip observer decoded them wrongly. | Every earlier chip-level test ran with the line coder off without anyone noticing; the first chip-level USB test failed. | Driver writes all SETCFG fields; observer decodes them. The full regression still passed. Lesson: a configuration path that no test reads back is not tested. |
| T13 | The regression runner selected a test with an unanchored name filter, so `test_eth10_tx` also ran `test_eth10_tx_buf` and `test_coder_manchester` also ran `..._rx`. | Runs reported as failed although every check passed, and one coverage file was overwritten, hiding two bins. | Filter anchored at the end of the name. Lesson: test selection by pattern needs anchors once names share prefixes. |
| T14 | The host bench converted all four FIFO outputs, 64 bits, to one number. With FIFO data words unreset, the outputs of empty FIFOs are unknown, so the whole conversion failed. | FIFO data read as 0xFFFF in `test_fifos` and `test_random`. | Take the one FIFO's 16 bits, then convert. Lesson: read only the bits a check needs. |
