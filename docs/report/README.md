# Source of the project report

`report.tex` builds `../PEMU_Project_Report.pdf`.

| File | What it does |
|---|---|
| `make_drawio.py` | writes the diagrams in `drawio/`; open them in draw.io to edit |
| `render_drawio.sh viewer-static.min.js` | turns them into `fig/*.pdf` with the draw.io viewer (from `viewer.diagrams.net/js`) and Chrome |
| `make_logs.py` | copies report lines from `../../results` into `fig/log_*.pdf` |
| `fig/{fetch,tick,fifo,cg,pout}.png` | schematics drawn from `src/` by Yosys (`show`) and netlistsvg |

Build: `tectonic report.tex`, then copy the PDF to `docs/PEMU_Project_Report.pdf`.
