#!/bin/bash
# drawio/*.drawio -> fig/*.pdf with the official draw.io viewer in headless Chrome. Usage: render_drawio.sh viewer-static.min.js
cd "$(dirname "$0")"; V=$(realpath "$1"); T=$(mktemp -d); CH="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
for f in drawio/*.drawio; do n=$(basename $f .drawio)
python3 - "$f" "$V" "$T/$n.html" <<'P'
import sys, json, html, re
x = open(sys.argv[1]).read()
g = [(float(a), float(b), float(c), float(e)) for a, b, c, e in re.findall(r'<mxGeometry x="([-\d.]+)" y="([-\d.]+)" width="([\d.]+)" height="([\d.]+)"', x)]
w = max(a + c for a, b, c, e in g) + 40; h = max(b + e for a, b, c, e in g) + 50
cfg = json.dumps({"xml": x, "nav": False, "toolbar": None, "lightbox": False, "resize": True, "border": 6})
open(sys.argv[3], "w").write(f'<!doctype html><meta charset=utf-8><style>@page{{size:{w}px {h}px;margin:0}}body{{margin:0;font-family:Helvetica}}</style>'
  f'<div class="mxgraph" style="max-width:none" data-mxgraph="{html.escape(cfg)}"></div><script src="file://{sys.argv[2]}"></script>')
P
"$CH" --headless --disable-gpu --allow-file-access-from-files --user-data-dir=$T/p_$n --virtual-time-budget=8000 --no-pdf-header-footer --print-to-pdf=fig/$n.pdf "file://$T/$n.html" 2>/dev/null &
done; wait; ls -la fig
uv run --no-project --with pymupdf python crop.py fig/{chip,engine,execute,memport,linecoder,verify}.pdf
