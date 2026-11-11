# PEMU issue log

Every real design or specification problem found during verification, with the cause, the fix, how it was caught, and how to think about this class of problem. Testbench-only mistakes are listed separately at the end.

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
| **Other ways to catch it** | Compare against standard check values for every supported CRC (done for CRC-16/USB; CRC5 and CRC32 are covered in the system tests); an assertion that bits above the CRC width are always 0. |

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

