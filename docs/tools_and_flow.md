# Tools, commands and reports

Every tool used on PEMU, the exact version, the exact command, and where its output is stored. Raw outputs live in `reports/`; nothing in this list is summarised without the raw file next to it.

## Tool versions

| Tool | Version | Used for |
|---|---|---|
| Icarus Verilog | 13.0 (stable) | RTL simulation of every bench (also what the Tiny Tapeout `test` workflow uses) |
| cocotb | 2.0.1 (pinned in `test/requirements.txt`) | Python testbenches |
| Python | 3.11.16 (virtual env `.venv`) | testbenches, assembler, reference model |
| uv | 0.12.21 | creating the virtual env and running one-off tools |
| Verilator | 5.052 | lint (`-Wall`) |
| Yosys (YoWASP build) | from `yowasp-yosys` | early generic synthesis (area sanity check) |
| LibreLane / OpenROAD (Tiny Tapeout flow) | pinned by the template's `gds` workflow | synthesis to IHP cells, place and route, STA, DRC/LVS, precheck (to do) |

## Setup

```bash
cd protocol_emulator_asic
uv venv .venv --python 3.11
uv pip install --python .venv/bin/python -r test/requirements.txt
```

## Lint

```bash
verilator --lint-only -Wall -Wno-DECLFILENAME --top-module tt_um_pemu_protocol_emulator src/*.v \
    > reports/lint/verilator_lint.txt 2>&1
```

Result: 0 warnings, 0 errors with `-Wall` (only `DECLFILENAME` is waived, because the Tiny Tapeout top module must live in `project.v`). Report: `reports/lint/verilator_lint.txt`.

## Simulation (every bench)

Each bench directory `tb/NN_name/` has a Makefile built on `tb/common/cocotb.mk`:

```bash
make regress            # every test x every seed; logs/<test>_s<seed>.log, _wave.txt, .cov
make run TEST=test_x SEED=5
make bugs               # rebuild with each planted BUG_* define; each must be CAUGHT
```

Outputs per run in `tb/NN_name/logs/`:

| File | Content |
|---|---|
| `<test>_s<seed>.log` | full simulator and cocotb log, including every MISMATCH line and the `checks=` count |
| `<test>_s<seed>_wave.txt` | text waveform: one row per clock, one column per signal |
| `<test>_s<seed>.cov` | functional coverage bins hit in that run |
| `bug_<BUG>.log` | the run with a planted bug, showing the mismatch that caught it |

`scripts/merge_coverage.py logs` merges coverage for a bench. Summaries are copied to `reports/sim/`.

## Synthesis, place and route, timing, precheck

To be filled in at the hardening step with the exact LibreLane commands, the configuration, and the reports (`reports/synth/`, `reports/pnr/`, `reports/sta/`, `reports/precheck/`).
