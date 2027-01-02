# 11 Verification

This document explains how PEMU was verified: the plan, the reference model that runs beside the RTL every clock, the checks against outside standards, random stimulus, coverage, planted bugs, the results, the files every run leaves behind, what is not yet verified, and how the method guards against shared mistakes.

The protocol programs and the device models that check them are taught in 10 Protocol cookbook. Every problem verification found is written up in 13 Issue log. This document points to both instead of repeating them.

## 1. What has to be proven

PEMU is a programmable chip, so "it works" means more than "UART works". It means:

- every instruction does exactly what 01 Architecture and instruction set says, **in exactly the right clock cycle**, for every configuration (pins, shift direction, thresholds, divider, side-set, CRC, line coder, event vector);
- the host SPI port, FIFOs, registers, program memories and pin crossbar move data with no loss and no extra side effects;
- real protocol programs talk correctly to real devices at standard speeds;
- the netlist that is manufactured behaves like the RTL.

A program decides the exact tick on which each pin changes. An engine that computes the right byte one clock late is a broken UART, a broken SPI and a broken WS2812. So the method checks **timing every clock**, not only final results.

## 2. The strategy: layers

Each layer tests one thing with the simplest stimulus that can reach it, and the layers above trust the layers below.

```tree
PEMU verification | layered, bottom up | root
  IP level | one small block, every corner | comp
    tb/01_fifo | pemu_fifo against a Python list | obj
    tb/02_sync | pemu_sync: exactly 2 clocks delay | obj
  Block level | one engine or the host port | comp
    tb/03_engine | pemu_engine in lock step with the reference model | obj
    tb/04_host_spi | pemu_host_spi with real SPI frames | obj
  Chip level | the Tiny Tapeout top, real pins only | comp
    tb/05_chip | four engines in lock step with four models | obj
  System level | protocol programs against device models | comp
    tb/06_system | UART, SPI, I2C, PS/2, WS2812, JTAG, parallel bus, CAN-style, NRZ, SWD, 1-Wire | obj
  Gate level | the routed netlist and synthesised blocks | comp
    test/ | Tiny Tapeout test on RTL and netlist | obj
    uvm/ GL=1 | every UVM bench on gates | obj
```

| Bench | Device under test | Compared against | Tests | Seeds | Runs | Coverage bins |
|---|---|---|---|---|---|---|
| `tb/01_fifo` | `pemu_fifo` (4 x 16) | a Python list, every cycle | `test_smoke`, `test_corners`, `test_random` | 3 | 9 | 13 |
| `tb/02_sync` | `pemu_sync` (two flops) | the input delayed by exactly 2 clocks, input changed at random points inside the clock period | `test_latency`, `test_random` | 3 | 6 | 6 |
| `tb/03_engine` | `pemu_engine` with its FIFOs and SRAM | `sw/pemu/iss.py`, every register, every clock, plus outside standards | 14 tests | 3 | 42 | 106 |
| `tb/04_host_spi` | `pemu_host_spi` behind the synchronizer | a Python model of registers, program memory, FIFOs and error counter | 6 tests | 3 | 18 | 16 |
| `tb/05_chip` | `tt_um_pemu_protocol_emulator` | four reference models every clock, crossbar model, register map | 6 tests | 3 | 18 | 19 |
| `tb/06_system` | `tt_um_pemu_protocol_emulator` | independent protocol device models in real time | 21 tests | 1 | 21 | 45 |

### Why layers and not only system tests

A system test runs for hundreds of microseconds and checks a few bytes. It would take a very long time to reach, for example, a PUSH to a full FIFO in the same clock as a host pop, and when it fails the cause is far from the symptom. A small bench reaches that corner in a few cycles and names the failing signal and cycle. The other way round, block benches use models written by the same team as the RTL; only the system level checks the chip against the protocol standards themselves. Each layer covers the other's blind spot, and 13 Issue log shows bugs found at every layer (I3 at block level, I4 and I5 at system level).

### What every bench shares

All benches are cocotb (Python) testbenches on Icarus Verilog. They share `tb/common/pemu_tb.py`:

| Helper | What it does |
|---|---|
| `Checker` | `check(what, got, expected)` counts every comparison and every mismatch; the test fails at the end if any mismatch happened, and the log shows the first ten |
| `Coverage` | named functional-coverage bins; writes `logs/<test>_s<seed>.cov` |
| `TextWave` | one row per clock of chosen signals: `logs/<test>_s<seed>_wave.txt` |
| `EventWave` | one row whenever a slow protocol pin changes, with the time in ns (system tests) |
| `setup()` | starts the clock, applies reset, seeds Python's random generator from `PEMU_SEED` |

The make rules are in `tb/common/cocotb.mk`: `make regress` runs every test with every seed, `make run TEST=name SEED=n` runs one, `make bugs` runs the planted-bug check (section 7). `scripts/regress_all.sh` runs all six benches and writes `results/sim/summary.txt`.

## 3. The reference model in lock step, every clock

`sw/pemu/iss.py` is a Python model of one engine. It is **cycle exact**: its `clock()` method advances one system clock and updates the same state the RTL has (PC, X, Y, OSR and count, ISR and count, delay counter, timer, CRC and its bit buffer, divider counter, last pin values, IRQ wait, stall, event state, line-coder state, pin outputs and directions, FIFOs).

In `tb/03_engine` the RTL engine and the model run **in lock step**: in each clock the bench drives the same inputs to both (enable, restart, FIFO clear, pins, host push and pop, IRQ flags, program memory writes), then after the rising edge compares 35 state fields, the IRQ flags, both FIFO counts and both FIFO heads.

```hflow
Random or directed inputs | each clock -same inputs-> RTL engine | pemu_engine.v -state after the edge-> Compare | 35 fields + FIFOs + IRQ | you
Random or directed inputs | each clock -same inputs-> Model | iss.py clock() -predicted state-> Compare | 35 fields + FIFOs + IRQ | you
```

The amount of checking is large. The 9 us directed `test_uart_tx` makes 34888 comparisons (`tb/03_engine/logs/test_uart_tx_s1.log`); each `test_random` seed makes about 290 thousand; each seed of the chip-level `test_four_engines_random` makes about 6 million.

### Why lock step, and not only "check the result"

- **It catches timing bugs.** A delay one tick too long, a side-set applied one clock late or a stall that misses one cycle can still give the right final bytes. Lock step fails on the first clock where any register differs. For example the planted bug `BUG_DELAY_EXTRA` fails with `MISMATCH cycle 6 dly: got 0x2 expected 0x1`.
- **It points at the cause.** The first mismatch names the cycle and the register, so debugging starts at the cause, not at a wrong byte hundreds of cycles later.
- **It makes random programs checkable.** Nobody can hand-compute what a random program should do; the model can.
- **It gives a fast debugger.** The model runs a program in Python with no simulator. 13 Issue log entries T9 and T11 used it to show that the program and RTL were right and a test assumption was wrong.

### Lock step at chip level

In `tb/05_chip` the bench cannot drive the engines directly, because only the chip pins are available. A `ChipObserver` reads, inside the chip, the inputs each RTL engine actually receives in each clock (synchronized pins, enables, restarts, FIFO strobes, IRQ flags, program memory writes, and the configuration registers in each engine slice, `dut.eng[e].u_slice`) and feeds them to four models. After each edge it compares PC, X, Y, OSR, ISR, timer, CRC, pin outputs and directions, and stall of each engine (`dut.eng[e].u_slice.u_eng`), the shared IRQ flags, and the pin crossbar outputs `uio_out`, `uio_oe`, `uo_out[7:1]` against a model of the ownership rule. So the four engines, their configuration registers, the crossbar and the IRQ logic are all checked every clock while four random programs run at once.

### A text waveform from a lock-step run

The engine-level UART test (CLKDIV 3, one tick every 4 clocks): the host's restart is in column 1, the first instruction (`set pins, 1`) runs on the next clock and the TX pin goes high in column 2, the `pull` loads 0x55 into the OSR in column 6, the start bit begins in column 10, and the first data bit (a 1) is shifted out in column 18. Source: `tb/03_engine/logs/test_uart_tx_s1_wave.txt`, cycles 12 to 31, one column per clock.

```wave
rs     | 01000000000000000000
pc     | =.=...=...=...=...=. | 00 01 02 03 04 05
osr    | =.....=...........=. | 0000 0055 002a
tx     | 00111111110000000011
txc    | =.======............ | 0 1 2 3 4 3 4
```

## 4. Independent checks against outside standards

The model and the RTL were written by the same team from the same specification. If the specification itself is wrong, or both copies share a misunderstanding, they agree with each other and lock step sees nothing. This really happened twice: I1 (TIMER read one less) and I2 (CRC-16 wrong for a 16-bit polynomial) in 13 Issue log were both found **only** by checks against outside references. So every directed test also checks something that does not come from the model:

| Check | Bench and test | Outside reference |
|---|---|---|
| UART framing | `tb/03_engine` `test_uart_tx`; `tb/05_chip` `test_uart_out_of_a_pin`; `test/` | the pin waveform is decoded as 8N1 (start bit, 8 data bits LSB first, stop bit high) and compared with the bytes sent |
| CRC-16/USB | `tb/03_engine` `test_crc16_usb` | the published check value of "123456789", 0xB4C8, and a bitwise CRC written from the standard definition |
| USB NRZI and bit stuffing | `test_coder_usb_tx`, `test_coder_usb_rx` | a line-level reference written from the USB 2.0 rules (NRZI: a 0 is a change; a stuffed 0 after six 1s), independent of the model; the receive stream is sent 1 percent slow |
| Manchester | `test_coder_manchester` | IEEE 802.3 convention (1 = low then high), decoded from the pin |
| Measured times | `test_wait_irq_timer`, `test_side_set_delay`, `test_wrap_restart_clkdiv` | hand-computed pulse width (30 clocks), SCK period (4 clocks), divider spacing (every 3 clocks) |
| JTAG | `tb/06_system` `test_jtag` | a TAP model written from IEEE 1149.1 (16-state table, IDCODE and BYPASS) |
| UART, SPI modes 0 to 3, I2C, PS/2, WS2812 | `tb/06_system` | device models in `tb/common/protocols.py`, written from each protocol's rules and timed in nanoseconds (see 10 Protocol cookbook) |
| 8-bit parallel bus, CAN-style frames, plain NRZ | `tb/06_system` | a bus device that flags any tick where both sides drive, a CAN node that destuffs, checks CRC-15 and acknowledges, an NRZ loop between two engines |

The device models never import the PEMU model or assembler. They see only pin levels in time.

## 5. Constrained-random programs and configurations

Directed tests check what the designer thought of. Random tests find what nobody thought of. "Constrained" means the random choices are shaped so they reach interesting states often.

| Bench | What is random | Constraints |
|---|---|---|
| `tb/01_fifo` `test_random` | push, pop, clear, data for 2000 cycles | push and pop rates change during the run |
| `tb/02_sync` `test_random` | input values and the time inside the clock period they change | changes land anywhere in the period, like a real asynchronous pin |
| `tb/03_engine` `test_random` | 16 segments, each with a new configuration, 64 random instruction words, then 400 random cycles | opcodes weighted (common ones more often); arguments shaped per opcode; CLKDIV mostly 0, sometimes 1, 2, 5; CRC polynomial one of CRC16, CRC5, CRC32 or random; line-coder modes and stuffing lengths from useful sets; event vector on 40 percent of the time; TX, RX and pin activity rates chosen per segment (low, medium, high); rare restarts and FIFO clears (0.3 percent per clock); random IRQ set and clear from the host |
| `tb/04_host_spi` `test_random` | a mix of register, program memory, push and pop commands | random SCK speeds, including the maximum (SCK = clock / 8) |
| `tb/05_chip` `test_four_engines_random` | four random programs and configurations at once, host pushes, pops and pin changes | everything through the real pins and the SPI port |

Each test runs with 3 seeds in the regression (`SEEDS` in `tb/common/cocotb.mk`). A failing seed is replayed exactly with `make run TEST=test_random SEED=n`.

## 6. Functional coverage

Random stimulus is only useful if it actually reaches the interesting cases. **Functional coverage** counts named events (**bins**) during each run. A bin is "hit" when its event happened at least once.

| Bench | Bins | Examples |
|---|---|---|
| `tb/01_fifo` | 13 | every count 0 to 4, push when full, pop when empty, push and pop in the same cycle when empty / full, clear with data, pointer wrap |
| `tb/02_sync` | 6 | reset value, rise, fall, all bits toggle, one-cycle pulse, change at a random time |
| `tb/03_engine` | 106 | every opcode; every jump condition taken and not taken; every wait source done and stalled; every IN source, OUT destination, MOV destination and operation, SET destination, IRQ mode; PUSH and PULL with each if-full / block combination; autopull and autopush with and without stall; CRC busy stall; every line-coder event; side-set counts 1 to 3; delay; wrap; event; restart; `jmp7_boundary` |
| `tb/04_host_spi` | 16 | each command, bursts of 4 or more, push to a full FIFO, pop from an empty one, abort in the middle of a byte and of a word, slowest and fastest SCK, address wrap at 0xFF |
| `tb/05_chip` | 19 | register reset values and masks, program memory readback, write refused while running, pin priority, `uio_oe` follows direction, unowned pin is an input, host and engine IRQs, CMD restart and FIFO clear, HOST_ERR set and clear, random programs |
| `tb/06_system` | 45 | one per protocol setting: two UART speeds each way, framing error, concurrent UART, SPI modes 0 to 3, I2C 100 and 400 kHz, stretching, NACK, repeated START, SPI target and its filler, auto-baud, PS/2 and bad parity, WS2812, JTAG IDCODE and BYPASS, 8-bit parallel write, read and bus turnaround, CAN-style send (with and without ACK) and receive (including a bad CRC), plain NRZ at 5 and 10 clocks per bit |

**Merging.** Each run writes its hits to `logs/<test>_s<seed>.cov` (JSON). `scripts/merge_coverage.py` adds all runs of a bench (skipping the planted-bug runs), prints `merged functional coverage = X% (hit/total bins)` and lists every unhit bin by name. A bin that only a directed test hits still counts, which is the point: directed and random tests together must close coverage.

**Boundary bins.** Random stimulus once never ran `jmp !osre` exactly when the OSR count equalled the threshold, and a planted off-by-one in that compare was missed (T2 in 13 Issue log). The fix added the bin `jmp7_boundary` and the directed test `test_osre_loop`. The rule since then: every comparison needs a bin at its boundary value, not only "taken" and "not taken".

## 7. Planted bugs: proving the checks can fail

A test that passes proves nothing if it could never fail. A **planted bug** is a deliberate, realistic mistake compiled into the RTL only when a `BUG_*` macro is defined:

```
`ifdef BUG_FIFO_PUSH_FULL
  wire do_push = push;                  // planted bug: writes over the oldest entry when full
`else
  wire do_push = push && !full;
`endif
```

`make bugs` rebuilds the bench once per bug (`-DBUG_...`) and runs every test. The bug must make at least one test fail. Every `ifdef BUG_` and `ifndef BUG_` in `src/` is listed below with what catches it; the first mismatch is copied from `results/sim/*_bugs.txt`.

| Bug | Block | The mistake | Failing tests | First mismatch |
|---|---|---|---|---|
| `BUG_FIFO_PUSH_FULL` | `pemu_fifo` | a push when full overwrites data | `test_smoke`, `test_corners`, `test_random` | `full: got 0x0 expected 0x1` |
| `BUG_FIFO_COUNT` | `pemu_fifo` | push and pop in one cycle counted as a push | `test_corners`, `test_random` | `full: got 0x1 expected 0x0` |
| `BUG_SYNC_ONE_STAGE` | `pemu_sync` | one flop instead of two | `test_latency`, `test_random` | `q: got 0x0 expected 0x1` |
| `BUG_XDEC_BEFORE_TEST` | engine JMP | `x--` tests the decremented value | `test_uart_tx`, `test_jmp_and_regs`, `test_side_set_delay`, `test_crc16_usb`, `test_coder_usb_tx`, `test_random` | `cycle 77 pc: got 0x6 expected 0x4` |
| `BUG_OSRE_COND` | engine JMP | `!osre` compare off by one | `test_osre_loop` | `cycle 40 pc: got 0x2 expected 0x5` |
| `BUG_EDGE_AS_LEVEL` | engine WAIT | edge wait finishes on a level | `test_random` | `cycle 3058 pc: got 0x2d expected 0x2c` |
| `BUG_IRQ_WAIT_NO_CLEAR` | engine WAIT | `wait 1 irq` does not clear the flag | `test_wait_irq_timer`, `test_random` | `cycle 64 irq: got 0x10 expected 0x0` |
| `BUG_NO_PULL_JUSTIFY` | engine PULL | no justification of pulled words | `test_shift_justify`, `test_side_set_delay`, `test_random` | `cycle 5 osr: got 0x14a expected 0x4a00` |
| `BUG_AUTOPUSH_NO_STALL` | engine IN | autopush to a full RX FIFO does not stall | `test_fifo_backpressure` | `cycle 33 pc: got 0x2 expected 0x1` |
| `BUG_CRC_MSB_ORDER` | engine CRC | wrong bit order for MSB-first OUT | `test_random` | `cycle 1043 crc_buf: got 0x8000 expected 0x1` |
| `BUG_WRAP_IGNORED` | engine PC | `.wrap` ignored | `test_wrap_restart_clkdiv`, `test_random` | `cycle 10 pc: got 0x3 expected 0x1` |
| `BUG_SIDE_ONLY_ON_DONE` | engine side-set | side-set lost while stalled | `test_random` | `cycle 530 pins_out_r: got 0x0 expected 0x40` |
| `BUG_DELAY_EXTRA` | engine delay | every delay one tick too long | `test_side_set_delay`, `test_event_vector`, `test_random` | `cycle 6 dly: got 0x2 expected 0x1` |
| `BUG_EVENT_LEVEL` | engine event vector | fires on a level, not an edge | `test_event_vector`, `test_random` | `cycle 22 pc: got 0x3 expected 0x5` |
| `BUG_EVENT_NO_ONESHOT` | engine event vector | stays armed after firing | `test_event_vector`, `test_coder_usb_rx`, `test_random` | `cycle 20 ev_arm: got 0x1 expected 0x0` |
| `BUG_NRZI_INVERT` | line coder | NRZI toggles on 1 instead of 0 | `test_coder_usb_tx` | `cycle 14 line: got 0x0 expected 0x1` |
| `BUG_STUFF_LATE` | line coder | stuff bit one bit late | `test_coder_usb_tx` | `cycle 70 ccnt: got 0x1 expected 0x2` |
| `BUG_DESTUFF_KEEP` | line coder | receive keeps the stuffed bit | `test_coder_usb_rx`, `test_random` | `cycle 138 rcnt: got 0x6 expected 0x5` |
| `BUG_MANCH_PHASE` | line coder | Manchester halves swapped | `test_coder_manchester` | `cycle 15 coder_lvl: got 0x0 expected 0x1` |
| `BUG_SPI_SHIFT_EVERY_FALL` | `pemu_host_spi` | shifts once more after the last bit | all 6 tests | `read_regs @12: got [31966] expected [48879]` |
| `BUG_SPI_NO_AUTOINC` | `pemu_host_spi` | burst address does not increment | `test_regs`, `test_imem`, `test_random` | `read_regs @3f` returns wrong words |
| `BUG_SPI_CS_NORESET` | `pemu_host_spi` | bit counter not reset when CS rises | `test_abort` | `read_regs @20: got [0] expected [3855]` |
| `BUG_SPI_POP_ON_LOAD` | `pemu_host_spi` | the old read-ahead pop (issue I3) | `test_pop_no_overread` | `pop eng 2: got [13107] expected [8738]` |

Some bugs are caught only by one directed test (`BUG_OSRE_COND`, `BUG_AUTOPUSH_NO_STALL`, the line-coder bugs, `BUG_SPI_CS_NORESET`, `BUG_SPI_POP_ON_LOAD`), and some only by random tests (`BUG_EDGE_AS_LEVEL`, `BUG_CRC_MSB_ORDER`, `BUG_SIDE_ONLY_ON_DONE`). Both kinds of test are needed. The chip and system benches have no planted bugs of their own; the RTL they run is the same RTL whose bugs the lower benches catch.

### The strict bug runner (issue T1)

The first bug runner reported 13 of 13 bugs caught while no bug build had ever run: a test list containing `|` was read by the shell as a pipe, the simulation never started, and the runner counted "no PASS line" as "caught" (T1 in 13 Issue log). The runner in `tb/common/cocotb.mk` now decides in three steps:

```flow
box: Build with -DBUG_x and run every test | logs/bug_BUG_x.log
arrow: did the bench run? (a TESTS= summary line is present)
row: no: ERROR | bench did not run | bad ;; yes | look at the result
arrow: did at least one test fail? (FAIL= not 0)
row: no: MISSED | the tests cannot see this bug | bad ;; yes: CAUGHT | print the first MISMATCH | ok
```

Only CAUGHT passes. The printed first mismatch makes it easy to open the log and confirm that the failure is the bug and not something else, which is the habit T1 teaches.

## 8. Results

From `results/sim/summary.txt` (the full run of `scripts/regress_all.sh` on GitHub, on the final RTL). `06_system` includes the 11 protocol checks, the PS/2 host, the JTAG data register test, full-speed USB and the four-protocol concurrency test:

| Bench | Runs | Pass | Merged coverage | Planted bugs caught |
|---|---|---|---|---|
| `01_fifo` | 9 | 9 | 100.0% (13/13) | 2/2 |
| `02_sync` | 6 | 6 | 100.0% (6/6) | 1/1 |
| `03_engine` | 81 | 81 | 100.0% (164/164) | 21/21 |
| `04_host_spi` | 18 | 18 | 100.0% (16/16) | 4/4 |
| `05_chip` | 18 | 18 | 100.0% (19/19) | 1/1 |
| `06_system` | 33 | 33 | 100.0% (86/86) | none planted |
| **Total** | **165** | **165** | **304/304 bins** | **29/29** |

The same run drives the flexibility study: 60 of 60 protocol cases (12 probe, 8 device roles, 40 held out) pass on the RTL of the whole chip (`results/sim/flex.txt`, 20).

The 11 protocol checks (parallel bus, CAN, NRZ, SWD, 1-Wire) are part of `06_system`.

Timing optimisations that must not change behaviour are also proven equal to the version before them by a formal equivalence check (`scripts/equiv_engine.sh`), so simulation and proof cover such a change from two independent directions.

The per-bench pass lists are `results/sim/NN_*_regress.txt` and the bug lists `results/sim/NN_*_bugs.txt`.

## 9. Logs and text waveforms

Every run leaves three files in its bench's `logs/` folder, so any result can be checked without running a simulator:

| File | Content |
|---|---|
| `<test>_s<seed>.log` | the full cocotb log: seed, every MISMATCH (first ten), `checks=N errors=M`, coverage of this run, PASS or FAIL |
| `<test>_s<seed>_wave.txt` | text waveform. IP, block and chip benches: one row per clock, one column per signal, values sampled just after the rising edge (first 200 to 1500 cycles). System bench: one row each time a protocol pin changes, with the time in ns |
| `<test>_s<seed>.cov` | the coverage bins of this run |
| `bug_<BUG>.log` and its wave and coverage | the same for each planted-bug run |

Text waveforms were chosen over binary dump files because they can be read in any editor, compared with `diff`, searched with `grep`, and quoted in documents: every waveform figure in 10 Protocol cookbook and in this document is drawn from them. A few lines of `tb/03_engine/logs/test_uart_tx_s1_wave.txt` (some columns left out):

```
cycle | en | rs | pc |  instr | x    | osr  | pins_out | txc
   13 |  0 |  1 | 00 |   7001 | 0000 | 0000 |     0000 |   0
   14 |  1 |  0 | 01 |   4140 | 0000 | 0000 |     0004 |   1
   18 |  1 |  0 | 02 |   7000 | 0000 | 0055 |     0004 |   3
   22 |  1 |  0 | 03 |   8007 | 0000 | 0055 |     0000 |   4
```

The system bench's event waveforms record extra internal signals where they helped debugging; for example `test_uart_rx` records engine 1's PC, ISR, RX count and CLKDIV, which is how issue I4 was found.

## 10. Tiny Tapeout test and gate-level simulation

`test/` is the Tiny Tapeout test directory. `test/test.py` uses only the chip pins and the same host driver (`tb/common/chip.py`):

- `test_id_and_program_memory`: reads the ID register (0x5045), writes 256 program words across all four engine memories and reads them back, and checks `HOST_ERR` is 0.
- `test_uart_tx_out_of_a_pin`: loads `uart_tx` on engine 0 and sends "PEMU" at 1 Mbaud on `uo[1]`; the bytes are decoded from the pin.

It runs in two ways. `make` in `test/` simulates the RTL (with the IHP SRAM functional models); the GitHub Actions `test` job does this on every push. `make GATES=yes` simulates the **gate-level netlist** produced by the hardening flow, with the IHP standard-cell models; the `gl_test` job of the `gds` workflow runs it on the routed netlist after each hardening run. Gate-level simulation catches what RTL simulation cannot: synthesis and RTL disagreeing (for example a missing reset or an `x` that RTL simulation hides), and a netlist that is not the intended design.

Result on the final build (GDS run 52606977837, commit `11116a4`): both tests pass on the routed netlist (`results/gl/results.xml`), and precheck passes (`results/precheck/results.md`).

### UVM benches on gates

The two template tests touch only a small part of the chip, so every UVM bench was also run on gates (`make regress GL=1` in any bench; results and findings in `results/gls/`):

| Bench | Gate-level view | Runs | Pass | Functional coverage |
|---|---|---|---|---|
| 01 FIFO | FIFO synthesised to IHP cells | 6 | 6 | 100% (17 bins) |
| 02 Synchronizer | synchroniser synthesised | 3 | 3 | 100% (8 bins) |
| 03 Host SPI | host SPI, synchroniser and FIFOs synthesised | 6 | 6 | 100% (23 bins) |
| 04 Memory + clock gate | SRAM macro model and clock gate | 3 | 3 | 100% (9 bins) |
| 05 Engine | engine synthesised, every register compared with the reference model every clock | 106 | 106 | 100% (175 bins) |
| 06 Chip | post-PnR chip netlist, checks through the pins and the host port | 27 | 27 | 96.9% (31 of 32 bins) |
| 07 System | post-PnR chip netlist, every protocol and packet type | 36 | 36 | 100% (89 bins) |

- **Netlists.** The chip and system benches use the routed netlist of the run above. The block benches use netlists from `uvm/gls/build_blocks.sh`, which synthesises each block with Yosys to the same IHP library as the flow. Synthesising a block on its own keeps its register names, so the engine bench still runs the reference model in lock step.
- **Cell models.** The PDK's cell models use UDPs, which Verilator cannot run. `uvm/gls/gen_cells.py` writes zero-delay models from the liberty `function` of each cell, with hand-written models for the flip-flop and the clock gate. They were checked against the PDK models in Icarus Verilog: 43 combinational cells over every input combination and the flip-flop and clock gate over 20,000 random samples, with no mismatch.
- **The check can fail.** With the NAND2 model inverted on purpose, `07_system test_uart_tx` fails with 4 errors.
- **Limits.** The routed netlist does not keep internal register names, so the chip bench runs without its per-clock observer; the bin it misses (`observer_saw_mem_ops`) is counted by the observer. Three wires that only the engine bench reads are kept in the engine netlist. The runs are zero delay; timing is covered by the sign-off STA.

No design issue was found: every test that passes on RTL passes on gates. These gate-level runs use the netlist of the final layout (GDS run 52606977837, commit `11116a4`).

## 11. What is not yet verified

| Gap | Status | Plan |
|---|---|---|
| Gate-level simulation of the final netlist | done: both template tests pass on the routed netlist, and all 187 UVM runs pass on gates (section 10) | |
| Formal verification | done: block properties proven by induction, clock gating and reset checked by bounded miters, 39 covers reached (section 13); items 1 and 2 are bounded, not full proofs | |
| Static timing at the target clock | from the flow reports; see 14 PPA and physical design | |
| Several protocols at once against device models | done: `test_concurrent_protocols` runs UART, I2C, SPI and WS2812 on four engines at once with interleaved host traffic; all four lines are active together in 10 of 120 windows of 20 us | |
| SPI target over many frames | done: three whole frames (the program re-arms its one-shot event vector after each) and one frame cut short (`test_spi_target`, bins `spi_target_rearm`, `spi_target_abort`) | |
| I2C STOP after a NACK | done: the test waits for the STOP and checks the bus is released and the target saw it (bin `i2c_stop_after_nack`) | |
| Behaviour on silicon | not possible before fabrication | bring-up plan with the demo board |
| Metastability | the two-flop synchronizer is checked for latency, not for real metastability, which simulation cannot show | standard two-flop design; see 12 Design decisions |

## 12. Guarding against shared mistakes

A test written by the same hand as the RTL can agree with the RTL's own mistake. The method was built so that no single misunderstanding can pass unnoticed:

| Risk | How the method guards against it |
|---|---|
| RTL and test share one misunderstanding | the reference model is a separate program (Python, written to the specification, not translated from the RTL) and is compared every clock; directed tests also check hand-computed values |
| The specification itself is wrong | checks against outside standards that no part of the project wrote: the published CRC-16/USB check value, the USB 2.0 NRZI and stuffing rules, the IEEE 1149.1 TAP state table, UART framing, I2C, SPI, PS/2 and WS2812 timing in device models that never import PEMU code. I1 and I2 were found exactly this way |
| Tests that cannot fail | 29 planted bugs, each of which must make a test fail; a strict runner that tells "failed" from "did not run" (T1) |
| Tests that do not reach the hard cases | functional coverage with named bins, merged across runs, 100 percent required; boundary bins after T2 |
| Errors hidden by optimism | every problem found is recorded in 13 Issue log with its cause and fix, **including mistakes in the testbenches themselves** (T1 to T11): the runner that counted unrun builds as passes, hand expectations off by one, monitors started too late, device models left driving a pin. Writing these down keeps them visible |
| Unverifiable claims in documents | numbers in the documents come from logs and reports in the repository (`results/`, `tb/*/logs/`), and each waveform figure names the log and time range it was drawn from |

The rule throughout: nothing is trusted because of who wrote it, only because an independent check passed.

## 13. UVM and formal results

| Bench | Tests x seeds | Pass | Functional coverage | Code coverage (line / branch / toggle) | Planted bugs |
|---|---|---|---|---|---|
| 01 FIFO | 2 x 3 | 6/6 | 100% (17 bins) | 94.1% / 87.5% / 98.2% | 2/2 |
| 02 Synchronizer | 1 x 3 | 3/3 | 100% (8 bins) | 100% / 100% / 99.0% | 1/1 |
| 03 Host SPI | 2 x 3 | 6/6 | 100% (23 bins) | 97.1% / 96.2% / 98.5% | 4/4 |
| 04 Memory + clock gate | 1 x 3 | 3/3 | 100% (9 bins) | 100% / 100% / 100% | none planted |
| 05 Engine | 32 tests, up to 8 seeds | 106/106 | 100% (175 bins) | 96.4% / 96.0% / 93.6% | 21/21 |
| 06 Chip | 9 x 3 | 27/27 | 100% (32 bins) | 91.6% / 85.9% / 84.3% | 1/1 |
| 07 System | 36 x 1 | 36/36 | 100% (89 bins) | 87.9% / 90.0% / 70.2% | none planted |

Code coverage is measured by Verilator 5.055, and by 5.052 for the system bench. The two versions count the points of a file differently. The reports in `results/uvm/*/code_coverage.txt` name every line and branch point that was not reached. In the engine bench there are 28, and none of them can be reached in the default build: the paths of options that are switched off by a parameter (line coder, CRC, packet buffer), the level output of a FIFO with 16 words, conditions that are constant because the clock gate already decides them, and a write without a read in the memory model, which the memory bench covers. The chip and system benches do not aim for full code coverage of the engine; the engine bench does that.

Every cocotb test, coverage bin and planted bug has a UVM counterpart of the same name; the UVM benches add error cases (UART break, Ethernet bad frame check and runt frame, USB bad PID, FIFO overflow and underflow through the pins, restart during a byte, packet-buffer lending with host access). Engine and chip checks run the Python reference model every clock through a DPI-C bridge: 9.5 million checks in the engine bench and 83.1 million in the chip bench, with no mismatch.

| Formal check | Method | Result |
|---|---|---|
| Clock gating equals the ungated RTL (slice) | two-copy miter | pass, bounded (8 steps) |
| Outputs known after reset, FIFO words unreset | two-copy miter | pass, bounded (11 clocks after reset) |
| Packet buffer and pins at the top (28 properties) | BMC and k-induction | proven |
| FIFO: count, overflow, order | BMC and k-induction | proven |
| Host SPI: writes only on complete words, error pulses, abort | BMC and k-induction | proven |
| Clock gate glitch-free | BMC and k-induction | proven |
| Engine for any program: event, restart, buffer rules | BMC and k-induction | proven |
| Reachability | 39 covers including every opcode | all reached |
