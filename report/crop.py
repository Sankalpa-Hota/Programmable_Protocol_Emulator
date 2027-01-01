"""Crops one-page PDFs to their drawing: uv run --no-project --with pymupdf python crop.py fig/a.pdf ..."""
import sys, os, pymupdf
for f in sys.argv[1:]:
    d = pymupdf.open(f); p = d[0]; r = pymupdf.Rect()
    page = p.rect
    for g in p.get_drawings():
        b = g["rect"]
        if g.get("fill") == (1.0, 1.0, 1.0) and g.get("color") is None: continue
        if b.width >= page.width * .98 and b.height >= page.height * .98: continue
        r |= b
    for b in p.get_text("blocks"): r |= pymupdf.Rect(b[:4])
    r = (r + (-3, -3, 3, 3)) & page
    o = pymupdf.open(); q = o.new_page(width=r.width, height=r.height); q.show_pdf_page(q.rect, d, 0, clip=r)
    o.save(f + ".t", garbage=4, deflate=True); d.close(); os.replace(f + ".t", f)
