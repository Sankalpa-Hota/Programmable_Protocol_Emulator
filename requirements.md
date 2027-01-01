# Requirements

Versions of every tool used to build, verify and document PEMU. Local versions are from the tools themselves. Flow versions are from the GitHub build logs of the final build (branch `rtl-v3`).

## Chip flow (GitHub Actions, Tiny Tapeout IHP template)

| Tool | Version | Used for |
|---|---|---|
| Runner | Ubuntu 24.04 | all workflows |
| LibreLane | 3.1.0 | RTL to GDS flow |
| OpenROAD, Magic, Netgen | as pinned by LibreLane 3.1.0 (Nix): Magic 8.3.706 (8.3.657 or later is required for sg13cmos5l), Netgen 1.5.336 | placement, clock tree, routing, timing, DRC, LVS |
| Yosys | 0.72 (flow), 0.63 (precheck) | synthesis |
| KLayout | 0.29.12 (flow), 0.30.14 (precheck) | GDS handling and DRC |
| PDK | IHP `ihp-sg13cmos5l`, commit `e73adb4045731ddec21634146d536380057f6a26` | standard cells, SRAM macros, rules |
| Tiny Tapeout tools | `TinyTapeout/tt-support-tools`, `main` | GDS action, precheck, viewer |
| Icarus Verilog | 13.0 | gate-level test |
| Python | 3.11 | flow scripts and cocotb |

## Verification

| Tool | Version | Used for |
|---|---|---|
| Verilator | 5.052 (local), 5.055 (UVM runs on GitHub, OSS CAD Suite of 2026-12-29) | lint, UVM simulation |
| UVM library | Accellera 1800.2 UVM 2020.3.2 (in `uvm/lib`) | UVM testbenches |
| Icarus Verilog | 13.0 | cocotb benches |
| Python | 3.11.16 | reference model, assembler, cocotb, DPI-C bridge for UVM |
| cocotb | 2.0.1 | Python testbenches |
| pytest | 8.4.2 (local), 9.0.3 (`test/requirements.txt`) | test runner |
| Yosys (YoWASP) | 0.71 | local synthesis, formal equivalence |
| GNU Make | 3.81 | build and run rules |
| Perl | 5.34 | log path scrubbing |

## Analysis and documentation (local)

| Tool | Version | Used for |
|---|---|---|
| uv | 0.12.21 | Python environments |
| gdstk | 1.0.2 | 3D layout picture |
| matplotlib | 3.11.2 | pictures |
| numpy | 2.4.6 | analysis scripts |
| Markdown | 3.11.3 | documentation build |
| Pygments | 2.21.0 | documentation build |
| schemdraw | 0.23 | schematics in documents |
| pypdf | 6.20.1 | PDF checks |
| Google Chrome | 157 | PDF printing of the documentation |

## Host used for local runs

macOS 26.5 on Apple silicon.
