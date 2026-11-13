# RTL issues found by the engine UVM bench

The RTL is not changed here; each issue is fixed later and the bench rerun.

## E1. Raw pin write followed by an OUT_BASE change: the coder line takes the wrong pin

| | |
|---|---|
| Found by | `test_sv_random`, seed 4 (`logs/test_sv_random_s4.log`), first mismatch at clock 3255 |
| Log | `MISMATCH cycle 3255 line_e: got 0x1 expected 0x0`, `MISMATCH cycle 3255 lvl_e: got 0x1 expected 0x0`, then the same every clock |
| Where | `src/pemu_engine.v`: `line_pend` and `line_e = line_pend ? pins_out_r[out_base] : line` |

**What happens.** Clock 3254 runs `SET PINS` while the TX coder is on (TX_MODE = 2, OUT_BASE = 2): a raw pin write, which sets the coder line to the written level of pin OUT_BASE. The reference model takes that level in the same clock: bit 2 of the pins, 0. The RTL takes it one clock later on purpose (it keeps the pin-write unit out of the line-coder flip-flops, a timing fix), as `pins_out_r[out_base]` with OUT_BASE as it is in the next clock. In clock 3255 the configuration changes (OUT_BASE 2 to 3, the engine is stopped and a new random segment is loaded), so the RTL latches bit 3 (1) instead of bit 2 (0), and the coder line stays 1.

**When it matters.** Only when OUT_BASE is rewritten in the clock right after a raw pin write with the coder on. A host normally changes OUT_BASE while the engine is stopped and then restarts it, and restart reloads the line, so programs are not affected in practice. It is still a difference between the RTL and its specification (the reference model).

**Fix options (for the RTL owner).** Keep the out_base value of the write clock with `line_pend` (4 more flip-flops) and use `pins_out_r[line_pend_base]`; or store the written pin level itself (1 flip-flop) instead of re-reading `pins_out_r`. Either keeps the timing fix. The second is cheaper. After the fix, rerun `test_sv_random` seed 4.

**Not the clock gating.** The same mismatch appears with every gate turned into a plain enable (`+define+CG_AS_ENABLE`), so the TX coder gate (`en_txc`) is not involved.

**Proposed fix (one flip-flop).** Capture the written level in the write clock and use it in the next: add `reg line_raw;` with `line_raw <= nx_pout[out_base];` next to `line_pend <= do_ins && tx_raw;`, and change `line_e` to `line_pend ? line_raw : line` (and `lvl_e` the same way).
