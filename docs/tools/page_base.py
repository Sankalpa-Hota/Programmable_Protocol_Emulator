# Copyright (c) 2026 The PEMU team
# SPDX-License-Identifier: Apache-2.0
"""Page helpers for the documentation builder (build_docs.py): text-waveform figures
(```wave fences), the HTML page shell and its print stylesheet."""
import html
import re

# ---------------------------------------------------------------- timing diagrams
CELL, NAMEW, ROWH, SIGH = 30, 96, 30, 16

def wave_svg(src):
    rows = []
    for line in src.strip("\n").split("\n"):
        if not line.strip():
            continue
        parts = [p.strip() for p in line.split("|")]
        name, w = parts[0], parts[1].replace(" ", "")
        labels = parts[2].split() if len(parts) > 2 and parts[2] else []
        rows.append((name, w, labels))
    ncyc = max(len(w) for _, w, _ in rows)
    W = NAMEW + ncyc * CELL + 10
    H = 22 + len(rows) * ROWH + 4
    o = [f'<svg class="wave" xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}">']
    o.append('<defs><pattern id="hx" width="5" height="5" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">'
             '<line x1="0" y1="0" x2="0" y2="5" stroke="#b9c2cf" stroke-width="2"/></pattern></defs>')
    for c in range(ncyc + 1):
        x = NAMEW + c * CELL
        o.append(f'<line x1="{x}" y1="14" x2="{x}" y2="{H-2}" stroke="#e3e8ef" stroke-width="1"/>')
        if c < ncyc:
            o.append(f'<text x="{x + CELL/2}" y="11" font-size="9" fill="#8a94a3" text-anchor="middle">{c}</text>')
    for r, (name, w, labels) in enumerate(rows):
        top = 22 + r * ROWH
        yh, yl = top + 3, top + 3 + SIGH
        ym = (yh + yl) / 2
        o.append(f'<text x="4" y="{ym + 4}" font-size="11" fill="#1d2330" font-family="Menlo,monospace">{html.escape(name)}</text>')
        # segments
        segs = []
        for i, ch in enumerate(w):
            if ch == "." and segs:
                segs[-1][1] = i + 1
            else:
                segs.append([i, i + 1, ch])
        if any(s[2] == "p" for s in segs) or w.startswith("p"):
            pts = []
            for c in range(len(w)):
                x0 = NAMEW + c * CELL
                pts += [(x0, yl), (x0, yh), (x0 + CELL / 2, yh), (x0 + CELL / 2, yl), (x0 + CELL, yl)]
            o.append('<polyline fill="none" stroke="#1f4e8c" stroke-width="1.4" points="' +
                     " ".join(f"{x},{y}" for x, y in pts) + '"/>')
            continue
        li = 0
        prev_level = None
        for s0, s1, ch in segs:
            x0, x1 = NAMEW + s0 * CELL, NAMEW + s1 * CELL
            if ch in "01hl":
                y = yh if ch in "1h" else yl
                if prev_level is not None and prev_level != y:
                    o.append(f'<line x1="{x0}" y1="{yh}" x2="{x0}" y2="{yl}" stroke="#1d2330" stroke-width="1.4"/>')
                o.append(f'<line x1="{x0}" y1="{y}" x2="{x1}" y2="{y}" stroke="#1d2330" stroke-width="1.4"/>')
                prev_level = y
            elif ch in "x=":
                d = 3
                poly = f"{x0},{ym} {x0+d},{yh} {x1-d},{yh} {x1},{ym} {x1-d},{yl} {x0+d},{yl}"
                fill = "url(#hx)" if ch == "x" else "#eef4fb"
                o.append(f'<polygon points="{poly}" fill="{fill}" stroke="#1d2330" stroke-width="1"/>')
                if ch == "=" and li < len(labels):
                    o.append(f'<text x="{(x0+x1)/2}" y="{ym+3.5}" font-size="9.5" text-anchor="middle" '
                             f'font-family="Menlo,monospace" fill="#14233a">{html.escape(labels[li])}</text>')
                    li += 1
                prev_level = None
            elif ch == "z":
                o.append(f'<line x1="{x0}" y1="{ym}" x2="{x1}" y2="{ym}" stroke="#4b7bd1" stroke-width="1.4"/>')
                prev_level = None
    o.append("</svg>")
    return "".join(o)

def preprocess(text):
    def wave(m):
        return f'\n<div class="wavebox">{wave_svg(m.group(1))}</div>\n'
    text = re.sub(r"```wave\n(.*?)```", wave, text, flags=re.S)
    def merm(m):
        body = "\n".join(l for l in m.group(1).split("\n") if l.strip())
        return f'\n<div class="mermaidbox"><pre class="mermaid">\n{html.escape(body)}\n</pre></div>\n'
    text = re.sub(r"```mermaid\n(.*?)```", merm, text, flags=re.S)
    return text

CSS = """
@page { size: Letter; margin: 15mm 14mm 15mm 14mm;
  @bottom-right { content: counter(page); font: 8pt -apple-system, 'Helvetica Neue', sans-serif; color: #8a8f98; }
  @bottom-left  { content: "%FOOT%"; font: 8pt -apple-system, 'Helvetica Neue', sans-serif; color: #8a8f98; } }
@page :first { @bottom-right { content: none; } @bottom-left { content: none; } }
:root { --ink:#1d2330; --muted:#5b6474; --accent:#1f4e8c; --rule:#dfe3ea; --code-bg:#f6f8fb; --tint:#eef4fb; --qbg:#f3f6fb; }
html { -webkit-print-color-adjust: exact; print-color-adjust: exact; }
body { font-family: -apple-system, 'Helvetica Neue', Helvetica, Arial, sans-serif; font-size: 10.1pt; line-height: 1.5; color: var(--ink); margin: 0; }
h1 { font-size: 21pt; color: var(--accent); margin: 0 0 4mm; padding-bottom: 2mm; border-bottom: 2px solid var(--accent); }
h2 { font-size: 13.5pt; margin: 8mm 0 2mm; break-after: avoid; color: #14233a; }
h3 { font-size: 11pt; color: var(--accent); margin: 5mm 0 1.5mm; break-after: avoid; }
p { margin: 0 0 2.3mm; }  ul, ol { margin: 0 0 2.3mm; padding-left: 5.5mm; }  li { margin: .5mm 0; }
a { color: var(--accent); text-decoration: none; }
.chapter { break-before: page; }
code { font-family: 'SF Mono', Menlo, Consolas, monospace; font-size: 8.6pt; background: var(--code-bg); padding: .2mm 1mm; border-radius: 2px; }
.hl { background: var(--code-bg); border-left: 3px solid #b8c7dd; border-radius: 3px; margin: 1.5mm 0 3.5mm; padding: 2.2mm 3mm; break-inside: avoid; }
.hl.long { break-inside: auto; }
.hl pre { margin: 0; font-family: 'SF Mono', Menlo, Consolas, monospace; font-size: 8.2pt; line-height: 1.42; white-space: pre-wrap; word-break: break-word; }
.hl pre code, pre code { background: none; padding: 0; font-size: inherit; }
pre { background: var(--code-bg); padding: 2.2mm 3mm; font-size: 8.2pt; white-space: pre-wrap; }
table { border-collapse: collapse; width: 100%; margin: 1.5mm 0 4mm; font-size: 8.9pt; }
th { text-align: left; background: var(--tint); color: #17304f; font-weight: 600; border-bottom: 1.5px solid #b8c7dd; padding: 1.3mm 2mm; }
td { border-bottom: 1px solid var(--rule); padding: 1.2mm 2mm; vertical-align: top; }
tr { break-inside: avoid; }
blockquote { margin: 2mm 0 3.5mm; padding: 2.5mm 4mm; background: var(--tint); border-left: 3px solid var(--accent); border-radius: 3px; break-inside: avoid; }
blockquote p:last-child { margin-bottom: 0; }
.wavebox { margin: 2mm 0 4mm; padding: 2mm 3mm; border: 1px solid var(--rule); border-radius: 4px; break-inside: avoid; overflow: hidden; }
.wave { max-width: 100%; height: auto; }
.mermaidbox { margin: 2mm 0 4mm; padding: 2mm; border: 1px solid var(--rule); border-radius: 4px; text-align: center; break-inside: avoid; }
.mermaidbox pre.mermaid { background: none; margin: 0; }
.cover { padding-top: 45mm; }
.cover .kicker { font-size: 9pt; letter-spacing: 1.6px; text-transform: uppercase; color: var(--muted); }
.cover h1 { font-size: 29pt; border: none; margin: 3mm 0 3mm; }
.cover .sub { font-size: 11.5pt; color: var(--muted); margin-bottom: 8mm; max-width: 160mm; }
.cover .box { background: var(--tint); border-radius: 4px; padding: 4mm 5mm; font-size: 9.6pt; max-width: 165mm; }
.toc li { margin-bottom: 2mm; }
.toc .subs { font-size: 8.4pt; color: var(--muted); }
"""

def page(title, foot, cover, body, css_code):
    return f"""<!doctype html><html><head><meta charset="utf-8"><title>{title}</title>
<style>{CSS.replace('%FOOT%', foot)}{css_code}
.hl .c1, .hl .cm, .hl .c {{ color: #5f7f5f; font-style: normal; }}</style></head><body>
{cover}{body}
<script src="https://cdn.jsdelivr.net/npm/mermaid@10.9.1/dist/mermaid.min.js"></script>
<script>mermaid.initialize({{startOnLoad:true, theme:'neutral', securityLevel:'loose',
  flowchart:{{htmlLabels:false}}, state:{{useMaxWidth:true}}, themeVariables:{{fontSize:'13px'}}}});</script>
</body></html>"""

def mark_long(h):
    def f(m):
        blk = m.group(0)
        return blk.replace('<div class="hl">', '<div class="hl long">', 1) if blk.count("\n") > 22 else blk
    return re.sub(r'<div class="hl">.*?</pre></div>', f, h, flags=re.S)
