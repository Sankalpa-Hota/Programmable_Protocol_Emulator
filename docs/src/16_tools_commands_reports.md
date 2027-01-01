# 16 Tools, commands and reports

Every tool used on PEMU, the exact version, the exact command, and where its output is stored. Raw outputs live in `results/`; nothing in this list is summarised without the raw file next to it.

The work runs in two places: the team's computer (simulation, lint, the Yosys area study, the documentation) and GitHub Actions (the Tiny Tapeout flow that makes the chip layout, called GDS, and the official checks).

```hflow
src/*.v | RTL -lint, simulate-> tb/ and results/sim | local | you -Yosys-> results/synth | area study, local -git push-> GitHub Actions | gds, test, docs -gds job-> GDS and precheck | Tiny Tapeout
```

## Tool versions

| Tool | Version | Used for |
|---|---|---|
| Icarus Verilog | 13.0 (stable) | RTL simulation of every bench (also what the Tiny Tapeout `test` workflow uses) |
| cocotb | 2.0.1 (pinned in `test/requirements.txt`) | Python testbenches |
| Python | 3.11.16 (virtual env `.venv`) | testbenches, assembler, reference model |
| uv | 0.12.21 | creating the virtual env and running one-off tools |
| Verilator | 5.052 | lint (`-Wall`) |
| Yosys (YoWASP build) | from `yowasp-yosys` | early generic synthesis (area sanity check) |
| LibreLane / OpenROAD (Tiny Tapeout flow) | pinned by the template's `gds` workflow: LibreLane 3.1.0, through `TinyTapeout/tt-gds-action@ttihp27a` | synthesis to IHP cells, place and route, STA, DRC/LVS, precheck (see 14 PPA and physical design) |
| IHP Open PDK | `ihp-sg13cmos5l` (the `pdk:` input of the `gds` workflow); the typical standard-cell liberty is copied to `pdk/sg13cmos5l_stdcell_typ.lib` for the local area study | cell library for synthesis and the flow |
| Google Chrome (headless) | installed browser | turns each document's HTML into a PDF |
| markdown, pygments, schemdraw, matplotlib, pymupdf | latest, fetched by `uv run --with` | documentation builder, figures, PDF checks |

## Setup

```bash
cd protocol_emulator_asic
uv venv .venv --python 3.11
uv pip install --python .venv/bin/python -r test/requirements.txt
```

## Lint

```bash
verilator --lint-only -Wall -Wno-DECLFILENAME --top-module tt_um_pemu_protocol_emulator src/*.v \
    > results/lint/verilator_lint.txt 2>&1
```

Result: 0 warnings, 0 errors with `-Wall` (only `DECLFILENAME` is waived, because the Tiny Tapeout top module must live in `project.v`). Report: `results/lint/verilator_lint.txt`.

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

`scripts/merge_coverage.py logs` merges coverage for a bench. Summaries are copied to `results/sim/`.

To run every bench in turn (all tests and seeds, then the planted-bug check) and write the summary table:

```bash
scripts/regress_all.sh          # writes results/sim/<bench>_regress.txt, <bench>_bugs.txt and summary.txt
scripts/scrub_paths.sh          # (run by regress_all.sh) replaces the local repository path in logs with '.'
```

## Area study (local Yosys synthesis with the IHP liberty)

These commands give the area numbers in 12 Design decisions and 14 PPA and physical design. They map the RTL to IHP sg13cmos5l standard cells with Yosys and ABC and print the cell area in um^2. They are estimates for architecture decisions; the sign-off numbers come from the Tiny Tapeout flow. The SRAM macro is a blackbox (`scripts/sram_blackbox.v` or `src/sram_bb.v`: ports only), so Yosys does not know its area; it is 15,240.448 um^2 each, from the macro liberty file.

**Whole design, flattened** (`scripts/synth_area.sh <tag>`; extra Verilog defines in the `DEFS` environment variable):

```bash
scripts/synth_area.sh sram_v2                   # writes results/synth/synth_sram_v2.ys, synth_sram_v2.log, area_sram_v2.txt
DEFS=-DPEMU_IMEM_FLOPS scripts/synth_area.sh x  # same, with the flip-flop program memory
```

The script writes a Yosys script that reads the blackbox and the RTL, runs `synth -flatten`, maps flip-flops (`dfflibmap`) and logic (`abc`) to the liberty, and writes `stat -liberty` to `area_<tag>.txt`.

**Whole design, hierarchical** (per-module areas, the source of the per-block tables in 14 PPA and physical design). The script is kept in `results/synth/synth_hier.ys` and runs from the repository root:

```bash
~/.local/bin/uv run --no-project --with yowasp-yosys yowasp-yosys -s results/synth/synth_hier.ys \
    > results/synth/synth_hier_v3.log 2>&1      # writes results/synth/area_hier_v3.txt
```

It is the same flow without `-flatten`, so `stat` reports each module separately. Each module's "Chip area" is its own cells only, without the modules inside it. The script now also reads `src/pemu_slice.v` (added with the engine slices); `area_hier_v3.txt` was produced before the slices existed, so it has no slice module.

**One engine alone** (`scripts/synth_engine.sh <tag> [defines]`), used to judge RTL optimisations quickly. It synthesises `pemu_engine` with its FIFOs, flattened, with an area-oriented ABC script (`+strash;dch;map,-a;topo;dnsize`), and also prints the flip-flop count and area:

```bash
scripts/synth_engine.sh baseline     # results/synth/engine_baseline.ys, engine_baseline.log, engine_area_baseline.txt
scripts/synth_engine.sh shared_v1    # after sharing the shifters: engine_area_shared_v1.txt
```

Measured: 68,295 um^2 (`baseline`) and 66,561 um^2 (`shared_v1`).

**Feature-cost ablation** (14 PPA and physical design, section 8). The script makes one copy of the engine per experiment with some configuration ports tied to constants, synthesises each with the same area-oriented script, and appends one line per experiment to `results.txt`:

```bash
~/.local/bin/uv run --no-project python results/synth/ablation/ablate.py              # all experiments
~/.local/bin/uv run --no-project python results/synth/ablation/ablate.py no_crc       # one experiment
```

**RTL timing optimisation: logic depth and formal equivalence** (14 PPA and physical design, section 10). Each engine version is mapped with the area-oriented script and written out as a netlist; `scripts/path_depth.py` counts the cells on the longest path from the instruction input to each register; `scripts/equiv_engine.sh` proves two engine versions equal.

```bash
ENGINE_SRC=results/synth/rtl_opt/pemu_engine_before.v scripts/synth_engine.sh rtlopt_before
scripts/synth_engine.sh rtlopt_after                                    # src/pemu_engine.v
python3 scripts/path_depth.py pdk/sg13cmos5l_stdcell_typ.lib \
    before=results/synth/engine_map_rtlopt_before.v after=results/synth/engine_map_rtlopt_after.v
scripts/equiv_engine.sh results/synth/rtl_opt/pemu_engine_before.v     # gold; gate = src/pemu_engine.v
```

Measured: deepest instruction-to-register path 48 to 44 cells, receive-FIFO path 45 to 37, engine area 67,873 to 67,928 um^2; equivalence 1446 of 1446 points proven.

## Tiny Tapeout flow on GitHub Actions

Every `git push` starts the workflows in `.github/workflows/`. They come from the Tiny Tapeout IHP Verilog template and use the actions of `TinyTapeout/tt-gds-action` at tag `ttihp27a`.

| Workflow | Jobs | What it does |
|---|---|---|
| `gds` | `gds`, then `precheck`, `gl_test`, `viewer` | `gds`: runs the LibreLane 3.1.0 flow (synthesis, floorplan, placement, CTS, routing, checks) with `pdk: ihp-sg13cmos5l` and the settings in `src/config.json`, and writes the GDS. `precheck`: the Tiny Tapeout rule checks. `gl_test`: the cocotb test in `test/` on the routed gate-level netlist. `viewer`: publishes the Tiny Tapeout layout viewer page to GitHub Pages. |
| `test` | `test` | Installs Icarus Verilog and Python 3.11, runs the cocotb test in `test/` on the RTL, checks `results.xml`, and uploads `tb.fst` and the results as the `test-results` artifact. |
| `docs` | `docs` | Builds the Tiny Tapeout datasheet page from `docs/info.md` and `info.yaml`. |
| `fpga` | | Builds an ICE40UP5K FPGA bitstream (Tiny Tapeout template; not used by PEMU so far). |

The flow's inputs are `info.yaml` (tiles `8x4`, top module, source files) and `src/config.json` (die, macros, power grid, synthesis and placement settings, exclude lists `src/synth_exclude.cells` and `src/pnr_exclude.cells`, power grid script `src/pdn_cfg.tcl`). The run directory with all logs and reports is attached to the run as the artifact `GDS_logs`; the GitHub command line tool downloads it:

```bash
gh run list --workflow gds --limit 5
gh run download <run-id> --name GDS_logs --dir <folder>
```

**Placement analysis before a run** (14 PPA and physical design, section 13): cluster connectivity, wire length per direction, RUDY hot spots, cut-line demand against Metal3 capacity, and Rent's rule, from a placed DEF in a run's `GDS_logs` artifact:

```bash
python3 scripts/placement_analysis.py runs/wokwi/38-openroad-resizertimingpostcts/tt_um_pemu_protocol_emulator.def
```

**Pictures in the README** (`docs/img/`): the 3D view is made from the final GDS (artifact `tt_submission` of the design of record) by `scripts/gds_3d_view.py`; the top view is the flow's own render (artifact `gds_render`).

```bash
python3 scripts/gds_3d_view.py tt_um_pemu_protocol_emulator.gds docs/img/gds_3d_detail.png 700 300 22 12 28 -58 2.4
```

**Project flow steps.** Three custom steps are loaded from the repository root (LibreLane imports every `librelane_plugin_*.py` there) and inserted by the `meta` block of `src/config.json`:

| Step | File | Where in the flow | What it does |
|---|---|---|---|
| `Project.ExtendPowerStripes` | `librelane_plugin_sram_pdn.py`, `odb_stripes.py` | after `OpenROAD.GeneratePDN` | draws the tile's Metal4 power stripes over the SRAM macros' power columns (Tiny Tapeout CMOS5L SRAM recipe, from Ken Pettit's design) |
| `Project.EngineRegions` (switched off after run 13, see 14 section 13) | `librelane_plugin_engine_regions.py`, `odb_engine_regions.py create` | before `OpenROAD.GlobalPlacementSkipIO` | labels every cell with its engine and gives each engine a placement region above its own SRAM |
| `Project.ClearEngineRegions` | same, `odb_engine_regions.py clear` | after `OpenROAD.GlobalPlacement` | removes the regions so repair, CTS and detailed placement use the whole core |

**Diagnostics branch.** The `gds` job's last step always writes `run-<id>.txt` (failed step, errors, congestion, detailed-routing violations, timing summaries, engine-region log, slow-corner violators, final metrics) and pushes it to the `diagnostics` branch, so a run can be diagnosed with `git fetch` even when GitHub's log and artifact downloads fail:

```bash
git fetch origin diagnostics && git show origin/diagnostics:run-<id>.txt
```

A run that is still going after 6 hours is stopped by GitHub. The runs so far and what they showed are in 14 PPA and physical design, section 7.

## Documentation build

The documents are Markdown files in `docs/src/` (`NN_name.md`, one `# NN Title` heading each). `docs/tools/build_docs.py` turns the figure fences (`pins`, `hflow`, `flow`, `tree`, `wave`, `schemdraw`) into drawings and prints each document to a PDF with headless Chrome. These PDFs are not kept in the repository. The writing rules are in `docs/tools/STYLE_GUIDE.md`.

```bash
cd docs
~/.local/bin/uv run --no-project --with markdown --with pygments --with schemdraw --with matplotlib \
    python tools/build_docs.py                         # every docs/<name>.pdf and docs/PEMU_Complete_Guide.pdf
~/.local/bin/uv run --no-project --with markdown --with pygments --with schemdraw --with matplotlib \
    python tools/build_docs.py --modules-only 14_ppa   # only the documents whose file name contains 14_ppa
~/.local/bin/uv run --no-project --with markdown --with pygments --with schemdraw --with matplotlib \
    python tools/build_docs.py --combined-only         # only the complete guide
~/.local/bin/uv run --no-project --with pymupdf python tools/overlap_check.py <name>.pdf   # text overlap check
```

The overlap check looks for text boxes on the same page that overlap (for example a label drawn over another label) and must print `overlaps 0`.

## Every file under results/

| File | What it is |
|---|---|
| `results/lint/verilator_lint.txt` | Verilator `-Wall` lint of `src/*.v`: 0 warnings, 0 errors |
| `results/sim/summary.txt` | Regression table per bench: runs, passes, merged coverage, planted bugs caught (written by `scripts/regress_all.sh`) |
| `results/sim/regress_all_console.txt` | Console output of the last `scripts/regress_all.sh` run |
| `results/sim/01_fifo_regress.txt` | `tb/01_fifo` regression: PASS / FAIL per test and seed, merged coverage |
| `results/sim/01_fifo_bugs.txt` | `tb/01_fifo` planted bugs: CAUGHT / MISSED with the first mismatch |
| `results/sim/02_sync_regress.txt`, `02_sync_bugs.txt` | the same for `tb/02_sync` (input synchroniser) |
| `results/sim/03_engine_regress.txt`, `03_engine_bugs.txt` | the same for `tb/03_engine` (engine against the reference model) |
| `results/sim/04_host_spi_regress.txt`, `04_host_spi_bugs.txt` | the same for `tb/04_host_spi` |
| `results/sim/05_chip_regress.txt`, `05_chip_bugs.txt` | the same for `tb/05_chip` (whole chip) |
| `results/sim/06_system_regress.txt`, `06_system_bugs.txt` | the same for `tb/06_system` (protocol programs against device models) |
| `results/synth/synth_flops64_v1.ys`, `synth_flops64_v1.log` | v1 area run: Yosys script and log (64-word flip-flop program memory shared by 4 engines) |
| `results/synth/area_flops64_v1.txt` | v1 cell statistics: 463,591 um^2, 3,076 flip-flops |
| `results/synth/synth_sram_v2.ys`, `synth_sram_v2.log` | v2 area run: Yosys script and log (four SRAM macros as blackboxes) |
| `results/synth/area_sram_v2.txt` | v2 cell statistics: 278,806 um^2 of standard cells, 2,053 flip-flops, 4 macros |
| `results/synth/run_sram_v2.txt` | console summary of the v2 run, with the SRAM macro area (15,240.448 um^2 each) |
| `results/synth/synth_hier.ys` | hierarchical (per-module) area script |
| `results/synth/synth_hier_v3.log` | log of the hierarchical v3 run |
| `results/synth/area_hier_v3.txt` | v3 per-module cell statistics: 335,359 um^2 in total; engine, FIFO, host SPI, synchroniser and top level |
| `results/synth/engine_baseline.ys`, `engine_baseline.log` | engine-only run before sharing the shifters (`scripts/synth_engine.sh baseline`) |
| `results/synth/engine_area_baseline.txt` | its cell statistics: 68,295 um^2 |
| `results/synth/engine_shared_v1.ys`, `engine_shared_v1.log` | engine-only run after sharing the shifters |
| `results/synth/engine_area_shared_v1.txt` | its cell statistics: 66,561 um^2 |
| `results/synth/rtl_opt/depth.txt` | RTL timing optimisation: instruction-to-register depth per register and engine area for each variant, and the equivalence result |
| `results/synth/engine_map_rtlopt_before.v`, `engine_map_rtlopt_after.v`, `engine_area_rtlopt_*.txt` | mapped engine netlists and areas before and after the optimisation (inputs of `scripts/path_depth.py`) |
| `results/synth/rtl_opt/pemu_engine_before.v` | the engine before the optimisation (gold model for `scripts/equiv_engine.sh`) |
| `results/synth/equiv_engine.ys`, `equiv_engine.txt` | the equivalence-check script and its result (1446 of 1446 proven) |
| `results/synth/ablation/ablate.py` | feature-cost ablation script |
| `results/synth/ablation/results.txt` | one line per experiment: name and engine area in um^2 (or `FAILED`) |
| `results/synth/ablation/engine_<name>.v` | the engine copy for each experiment, with the tied ports |
| `results/synth/ablation/s_<name>.ys` | the Yosys script for each experiment |
| `results/synth/ablation/area_<name>.txt` | the cell statistics for each experiment (`full`, `no_line_coder`, `no_crc`, `no_event`, `fixed_pin_bases`, `no_side_set`, `fixed_shift_cfg`, `clkdiv_8bit`) |

## Synthesis, place and route, timing, precheck

The flow itself runs on GitHub Actions (see above). The place-and-route, timing and precheck reports of the final run will be copied to `results/pnr/`, `results/sta/` and `results/precheck/`, with the exact configuration, at the hardening step; those folders do not exist yet.

## Versions, UVM and formal

The version of every tool, for the flow and for local work, is in `requirements.md` at the top of the repository. The UVM benches are in `uvm/` (Verilator with the UVM library in `uvm/lib`, `make regress` and `make bugs` in each bench, code coverage on by default). The DPI-C bridge `uvm/common/pemu_py_dpi.cc` runs the Python reference model and assembler inside the UVM simulation. `make regress GL=1` runs a bench on gates: the chip and system benches on the routed netlist (`uvm/gls/gate_level_netlist.v`, from the GDS run's `tt_submission` artifact), the block benches on netlists from `uvm/gls/build_blocks.sh <liberty>` (Yosys to the IHP cells). `uvm/gls/gen_cells.py` writes the zero-delay cell models from the liberty file, and `uvm/gls/check/` compares them with the PDK models in Icarus Verilog. Logs go to `logs_gl/`, results to `results/gls/`. Formal proofs are in `formal/`.
