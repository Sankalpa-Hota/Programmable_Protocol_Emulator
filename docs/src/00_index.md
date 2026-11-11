# PEMU documentation: start here

Every document for the project is in this one folder. Read in this order.

| File | What it contains |
|---|---|
| [01_architecture_and_isa.md](01_architecture_and_isa.md) | The chip: block diagram, pins, engine, instruction set, line coder, event vectors, host protocol, register map, reset |
| [02_design_decisions.md](02_design_decisions.md) | Every major choice, the alternatives, the measurements, and why the choice is the best; what we do differently from RP2040 PIO and TI PRU |
| [03_verification.md](03_verification.md) | The verification approach: levels (IP, block, chip, system, gate level), reference model, coverage, planted bugs, results, and how AI tools were used |
| [04_issue_log.md](04_issue_log.md) | Every design problem found by verification (cause, fix, how it was caught, how to think about it) and every testbench lesson |
| [05_ppa_and_physical_design.md](05_ppa_and_physical_design.md) | Power, performance, area and physical design study: measured numbers and a verdict for every improvement idea |
| [06_competition_checklist.md](06_competition_checklist.md) | Every competition rule and judging point, and where this project meets it |
| [07_tools_commands_reports.md](07_tools_commands_reports.md) | Every tool, version, exact command and the report it produced (raw reports are in `reports/`) |
| [info.md](info.md) | Tiny Tapeout datasheet page (name and place required by the Tiny Tapeout tools) |

Code and data that the documents refer to:

| Path | Content |
|---|---|
| `src/` | RTL |
| `sw/pemu/` | assembler, reference model, host helpers |
| `sw/examples/` | protocol programs |
| `tb/` | testbenches by level; each `tb/NN_*/logs/` has the log, text waveform and coverage of every run |
| `test/` | Tiny Tapeout cocotb test (RTL and gate level) |
| `reports/` | lint, simulation summaries, synthesis, place-and-route, timing |
