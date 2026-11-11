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

## Testbench and method lessons

| # | What went wrong | Effect | Fix and lesson |
|---|---|---|---|
| T1 | The planted-bug runner passed a test list containing `\|` to the simulator make file, where the shell read it as a pipe. No bug build ever ran, and the runner counted "no PASS line" as "bug caught". | 13 of 13 planted bugs were reported caught while nothing had been simulated. | The runner now requires that the bench actually ran (`TESTS=` line present) and that at least one test failed; anything else is reported as ERROR. Lesson: a checker must distinguish "failed" from "did not run". Always open one bug log and look at the actual mismatch. |
| T2 | Random stimulus never executed `jmp !osre` exactly when the OSR count equalled the threshold. | Planted bug `BUG_OSRE_COND` (off by one in that compare) was MISSED. | Added coverage bin `jmp7_boundary` and directed test `test_osre_loop` (the natural "shift until empty" idiom). Lesson: every comparison needs a coverage bin at its boundary value, not just taken / not taken. |
| T3 | `test_osre_loop` expected `~y` to equal the bit count, but y counts down from 0, so `~y` is the count minus 1. | False failure (RTL and model agreed). | Expectation corrected. Lesson: when a hand expectation disagrees with two independent models that agree with each other, check the hand math first. |
| T4 | The chip-level UART test started recording the output pin only after the SPI push returned; the engine had already sent most of the first byte. | False failure: decoded 1 garbage byte. | Record in a background task started before the push. Lesson: start monitors before stimulus, never after. |
| T5 | The chip-level crossbar check used pin-ownership masks sampled one clock earlier. | False mismatches exactly on the cycle the host changed a mask. | Compare with the masks in effect in the same cycle. Lesson: a combinational output must be predicted from same-cycle inputs. |

