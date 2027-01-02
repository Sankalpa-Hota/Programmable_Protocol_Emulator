#!/usr/bin/env python3
"""Writes the draw.io diagrams of the project report (drawio/*.drawio). Open them in draw.io to edit."""
import pathlib
from xml.sax.saxutils import quoteattr as q
OUT = pathlib.Path(__file__).parent / "drawio"
C = dict(b="fillColor=#dae8fc;strokeColor=#6c8ebf;", g="fillColor=#d5e8d4;strokeColor=#82b366;",
         o="fillColor=#ffe6cc;strokeColor=#d79b00;", y="fillColor=#fff2cc;strokeColor=#d6b656;",
         r="fillColor=#f8cecc;strokeColor=#b85450;", p="fillColor=#e1d5e7;strokeColor=#9673a6;",
         w="fillColor=#ffffff;strokeColor=#333333;", n="fillColor=none;strokeColor=#888888;dashed=1;",
         k="fillColor=#eeeeee;strokeColor=#333333;")

class D:
    def __init__(s, name): s.name, s.c, s.n = name, [], 0
    def box(s, i, x, y, w, h, t, col="w", extra="", fs=12):
        s.c.append(f'<mxCell id="{i}" value={q(t)} style="html=1;whiteSpace=wrap;fontSize={fs};{C[col]}{extra}" vertex="1" parent="1">'
                   f'<mxGeometry x="{x}" y="{y}" width="{w}" height="{h}" as="geometry"/></mxCell>')
    def txt(s, x, y, w, h, t, fs=11, extra=""):
        s.n += 1
        s.c.append(f'<mxCell id="t{s.n}" value={q(t)} style="text;html=1;whiteSpace=wrap;align=center;verticalAlign=middle;fontSize={fs};{extra}" vertex="1" parent="1">'
                   f'<mxGeometry x="{x}" y="{y}" width="{w}" height="{h}" as="geometry"/></mxCell>')
    def e(s, a, b, t="", out=None, inn=None, pts=(), extra="", fs=11):
        s.n += 1
        st = "edgeStyle=orthogonalEdgeStyle;rounded=0;html=1;endArrow=block;endFill=1;fontSize=%d;labelBackgroundColor=#ffffff;" % fs
        if out: st += f"exitX={out[0]};exitY={out[1]};exitDx=0;exitDy=0;"
        if inn: st += f"entryX={inn[0]};entryY={inn[1]};entryDx=0;entryDy=0;"
        p = "".join(f'<mxPoint x="{x}" y="{y}"/>' for x, y in pts)
        p = f'<Array as="points">{p}</Array>' if p else ""
        s.c.append(f'<mxCell id="e{s.n}" value={q(t)} style="{st}{extra}" edge="1" parent="1" source="{a}" target="{b}">'
                   f'<mxGeometry relative="1" as="geometry">{p}</mxGeometry></mxCell>')
    def save(s):
        OUT.mkdir(exist_ok=True)
        (OUT / f"{s.name}.drawio").write_text(
            f'<mxfile host="app.diagrams.net"><diagram id="{s.name}" name="{s.name}"><mxGraphModel grid="1" gridSize="10" page="0" math="0" shadow="0">'
            '<root><mxCell id="0"/><mxCell id="1" parent="0"/>' + "\n".join(s.c) + "</root></mxGraphModel></diagram></mxfile>\n")

R, L, T, B = (1, .5), (0, .5), (.5, 0), (.5, 1)
BI = "startArrow=block;startFill=1;"

# ---- 1. chip ----
d = D("chip")
d.box("xb", 210, 20, 690, 46, "<b>Pin crossbar</b>: engines that own a pin combine as wired-AND, low wins (OWN mask, 16 pins)", "o")
d.box("po", 960, 20, 120, 46, "uio_out, uio_oe<br>uo_out[7:1]", "k")
d.e("xb", "po", "", R, L)
for i in range(4):
    x = 210 + i * 175
    d.box(f"s{i}", x, 110, 165, 128, f"<b>eng[{i}].u_slice</b><br>12 config registers<br>pemu_engine<br>TX FIFO 4 x 16<br>RX FIFO 4 x 16", "b")
    d.box(f"m{i}", x, 292, 105, 62, f"<b>imem{i}</b><br>SRAM 256 x 16", "g")
    d.e(f"s{i}", "xb", "", T, ((x + 82.5 - 210) / 690, 1))
    d.e(f"s{i}", f"m{i}", "", (.18, 1), ((.18 * 165) / 105, 0))
    d.e(f"m{i}", f"s{i}", "", (.8, 0), (.8 * 105 / 165, 1))
    d.txt(x + 31, 250, 52, 30, "PC / instr", 10)
    d.c.append(f'<mxCell id="pv{i}" style="endArrow=block;endFill=1;html=1;strokeColor=#9673a6;" edge="1" parent="1"><mxGeometry relative="1" as="geometry"><mxPoint x="{x+128}" y="395" as="sourcePoint"/><mxPoint x="{x+128}" y="238" as="targetPoint"/></mxGeometry></mxCell>')
    d.c.append(f'<mxCell id="hv{i}" style="endArrow=block;endFill=1;startArrow=block;startFill=1;html=1;strokeColor=#b85450;" edge="1" parent="1"><mxGeometry relative="1" as="geometry"><mxPoint x="{x+150}" y="440" as="sourcePoint"/><mxPoint x="{x+150}" y="238" as="targetPoint"/></mxGeometry></mxCell>')
    d.c.append(f'<mxCell id="hm{i}" style="endArrow=block;endFill=1;startArrow=block;startFill=1;html=1;strokeColor=#b85450;" edge="1" parent="1"><mxGeometry relative="1" as="geometry"><mxPoint x="{x+52}" y="440" as="sourcePoint"/><mxPoint x="{x+52}" y="354" as="targetPoint"/></mxGeometry></mxCell>')
d.box("pb", 210, 395, 690, 24, "pins[15:0] after the synchroniser, irq[7:0]", "p")
d.box("hb", 210, 440, 690, 24, "host bus: register write and read, program memory, TX push, RX pop", "r")
d.box("pi", 0, 388, 80, 38, "uio_in, ui_in", "k")
d.box("sy", 105, 382, 85, 50, "<b>pemu_sync</b><br>2 FF x 16", "y")
d.e("pi", "sy", "", R, L); d.e("sy", "pb", "", R, L)
d.box("hs", 80, 470, 110, 62, "<b>pemu_host_spi</b><br>SCK, CS_N, MOSI<br>f/8 maximum", "y")
d.e("sy", "hs", "", B, (.61, 0)); d.e("hs", "hb", "", (1, .3), (.03, 1), [(231, 489)], BI)
d.box("gr", 330, 490, 420, 42, "<b>Global registers</b>: CTRL, CMD, IRQ (8 flags), STATUS, ID, PINS, FIFO levels", "y")
d.e("hb", "gr", "", (.478, 1), T, (), BI)
d.box("mi", 0, 482, 55, 38, "uo[0]<br>MISO", "k"); d.e("hs", "mi", "", L, R)
d.box("lg", 930, 290, 150, 66, "Memory lending: a running engine may use the memory of its <b>stopped</b> partner (0 with 1, 2 with 3)", "n", fs=11)
d.save()

# ---- 2. engine ----
d = D("engine")
W, H = 140, 58
def g(i, c, r, t, col="b", w=W, h=H): d.box(i, 20 + c * 180, 20 + r * 100, w, h, t, col)
g("div", 0, 0, "<b>Tick generator</b><br>17-bit count, CLKDIV + frac/16, or JMP_PIN edges", "y")
g("ev", 1, 0, "<b>Event vector</b><br>pin edge, time-out, stuffing violation", "y")
g("fm", 2, 0, "<b>Fetch mux</b><br>own MEM, restart, event, next PC, PC", "o")
g("im", 3, 0, "<b>SRAM 256 x 16</b><br>address = next PC", "g")
g("de", 4, 0, "<b>Decode</b><br>15 opcodes, side-set and delay split", "o")
g("dn", 5, 0, "<b>done / stall</b><br>exec = tick, no delay, no event", "o")
g("tf", 0, 1, "<b>TX FIFO</b><br>4 x 16", "g")
g("os", 1, 1, "<b>OSR</b> 16 bits<br>osr_cnt", "b")
g("sh", 2, 1, "<b>Shared shifters</b><br>one 32-bit left, one 32-bit right", "o")
g("pw", 3, 1, "<b>Pin-write unit</b><br>mask and rotate, side-set applied first", "o")
g("pr", 4, 1, "<b>pins_out_r</b><br><b>pins_dir_r</b>", "b")
g("om", 5, 1, "<b>Output select</b><br>raw, coder or half-tick phase", "o")
g("al", 0, 2, "<b>X, Y, flag, link</b><br>one adder: ADD, SUB, CMP", "b")
g("cr", 1, 2, "<b>CRC unit</b><br>32 bits, one bit per clock", "b")
g("tc", 3, 2, "<b>TX line coder</b><br>stuffing, NRZI, Manchester, pair", "p")
g("ti", 4, 2, "<b>TIMER</b><br>16 bits, clocks or ticks", "b")
g("bp", 5, 2, "<b>MEM pointer</b><br>own or partner memory", "b")
g("rf", 0, 3, "<b>RX FIFO</b><br>4 x 16", "g")
g("is", 1, 3, "<b>ISR</b> 16 bits<br>isr_cnt", "b")
g("rs", 2, 3, "<b>IN source mux</b><br>pins, X, Y, timer, CRC, coder bits", "o")
g("rd", 3, 3, "<b>RX line decoder</b><br>NRZI, Manchester, destuff, clock recovery", "p")
g("pi", 4, 3, "<b>pins_in[15:0]</b><br>synchronised", "k")
d.box("po", 1100, 120, 100, 58, "pins_out<br>pins_dir<br>to crossbar", "k")
for a, b in (("ev", "fm"), ("fm", "im"), ("im", "de"), ("de", "dn"), ("tf", "os"), ("os", "sh"), ("sh", "pw"), ("pw", "pr"), ("pr", "om"), ("om", "po")):
    d.e(a, b, "", R, L)
d.e("div", "ev", "tick", R, L)
for a, b in (("pi", "rd"), ("rd", "rs"), ("rs", "is"), ("is", "rf")): d.e(a, b, "", L, R)
d.e("dn", "fm", "nx_pc", T, T, [(990, 0), (450, 0)])
d.e("sh", "cr", "OUT, IN bits", (.25, 1), (.75, 0), [(415, 199), (305, 199)])
d.e("sh", "tc", "OUT pins", (.75, 1), (.3, 0), [(485, 199), (602, 199)])
d.e("tc", "om", "", (.8, 0), (.3, 1), [(672, 199), (962, 199)])
d.e("sh", "is", "shifted ISR", (.5, 1), (.5, 0), [(450, 299), (270, 299)])
d.e("rd", "div", "edge restarts the divider", B, (0, .5), [(630, 400), (0, 400), (0, 49)], "dashed=1;")
d.save()

# ---- 3. execution flow ----
d = D("execute")
dia = "rhombus;"
d.box("a", 150, 0, 180, 40, "Clock edge", "k", "rounded=1;")
d.box("r", 150, 70, 180, 70, "restart?", "y", dia)
d.box("r1", 400, 80, 190, 50, "PC = START, divider preloaded,<br>first instruction next clock", "b")
d.box("v", 150, 170, 180, 70, "armed event hit?", "y", dia)
d.box("v1", 400, 175, 190, 60, "PC = EV_PC, delay and stall dropped, ISR count cleared", "b")
d.box("t", 150, 270, 180, 70, "tick?", "y", dia)
d.box("t1", 400, 280, 190, 50, "hold, SRAM not read", "b")
d.box("l", 150, 370, 180, 70, "delay pending?", "y", dia)
d.box("l1", 400, 380, 190, 50, "delay = delay - 1", "b")
d.box("x", 130, 470, 220, 50, "Apply side-set, decode, compute every next value and <b>done</b>", "o")
d.box("n", 150, 550, 180, 70, "done?", "y", dia)
d.box("n1", 400, 555, 190, 60, "<b>Stall</b>: only side-set changes, same word tried at the next tick", "r")
d.box("c", 130, 655, 220, 56, "<b>Commit</b>: PC, X, Y, OSR, ISR, pins, FIFO push or pop, delay field", "g")
d.e("a", "r", "", B, T)
for a, b, s in (("r", "v", 1), ("v", "t", 1)): d.e(a, b, "no", B, T)
d.e("t", "l", "yes", B, T); d.e("l", "x", "no", B, T); d.e("x", "n", "", B, T); d.e("n", "c", "yes", B, T)
d.e("r", "r1", "yes", R, L); d.e("v", "v1", "yes", R, L); d.e("t", "t1", "no", R, L); d.e("l", "l1", "yes", R, L); d.e("n", "n1", "no", R, L)
d.save()

# ---- 4. memory port ----
d = D("memport")
d.box("s", 150, 0, 200, 40, "Port of memory g, every clock", "k", "rounded=1;")
for k, (i, t, a) in enumerate((("h", "engine g stopped and<br>host access?", "address and data from the <b>host</b>"),
                               ("l", "engine g stopped and<br>partner g^1 runs MEM?", "<b>lent</b>: partner's pointer, data returns through buf_cap"),
                               ("o", "engine g runs<br>MEM own?", "engine's own pointer (<b>bptr</b>), one extra clock to fetch again"))):
    y = 70 + k * 110
    d.box(i, 140, y, 220, 80, t, "y", dia)
    d.box(i + "1", 430, y + 13, 200, 54, a, "b")
    d.e(i, i + "1", "yes", R, L)
d.box("f", 150, 400, 200, 54, "<b>fetch_pc</b>: the next PC<br>read only if the PC can change", "g")
d.e("s", "h", "", B, T); d.e("h", "l", "no", B, T); d.e("l", "o", "no", B, T); d.e("o", "f", "no", B, T)
d.save()

# ---- 5. line coder ----
d = D("linecoder")
def row(y, items, col):
    for k, (i, t) in enumerate(items):
        d.box(i, 10 + k * 185, y, 150, 66, t, col if k not in (0, len(items) - 1) else "k")
        if k: d.e(items[k - 1][0], i, "", R, L)
d.txt(10, 0, 200, 22, "<b>Transmit</b>", 12, "align=left;")
row(26, (("a0", "OUT pins, n<br>1 to 16 bits"), ("a1", "<b>cbuf</b> 16 bits<br>one bit per tick"), ("a2", "<b>Stuffing</b><br>run counter = STUFF_N: insert the opposite bit"),
         ("a3", "<b>Code</b><br>serial, NRZI or Manchester"), ("a4", "<b>Pair</b><br>second pin = complement"), ("a5", "OUT_BASE,<br>OUT_BASE + 1")), "p")
d.txt(10, 122, 200, 22, "<b>Receive</b>", 12, "align=left;")
row(148, (("b0", "IN_BASE<br>synchronised"), ("b1", "<b>Edge detector</b><br>Manchester: only after 3/4 bit"), ("b2", "<b>Decode</b><br>level, or no change = 1"),
          ("b3", "<b>Destuff</b><br>drop the bit after STUFF_N"), ("b4", "<b>rbuf</b> 16 bits<br>rcnt decoded bits"), ("b5", "IN pins, n<br>stalls until n bits")), "p")
d.box("dv", 195, 250, 150, 50, "<b>Divider</b><br>restarted at each edge", "y"); d.e("b1", "dv", "", B, T)
d.box("vi", 565, 250, 150, 50, "<b>Event vector</b><br>stuffing violation", "y"); d.e("b3", "vi", "", B, T)
d.e("dv", "b2", "sample", R, B, (), "", 11)
d.save()

# ---- 6. verification flow ----
d = D("verify")
d.box("sp", 230, 0, 200, 40, "Instruction set and register spec", "k", "rounded=1;")
d.box("ml", 20, 80, 190, 56, "<b>Reference model</b><br>sw/pemu/iss.py", "b")
d.box("rt", 450, 80, 190, 56, "<b>RTL</b><br>src/*.v", "g")
d.box("st", 230, 80, 200, 56, "<b>Stimulus</b><br>directed and random programs", "y")
d.e("sp", "ml", "", L, T); d.e("sp", "rt", "", R, T); d.e("st", "ml", "", L, R); d.e("st", "rt", "", R, L)
d.box("cm", 230, 176, 200, 50, "<b>Compare every register, every clock</b>", "o")
d.e("ml", "cm", "", B, L); d.e("rt", "cm", "", (.3, 1), R)
d.box("pm", 20, 270, 190, 56, "<b>Device models</b><br>from the bus standards", "b")
d.box("sy", 230, 270, 200, 56, "<b>Whole chip, real pins</b><br>31 + 60 protocol runs", "o")
d.box("fv", 450, 270, 190, 56, "<b>Formal</b><br>induction, 39 covers", "p")
d.e("cm", "sy", "", B, T); d.e("pm", "sy", "", R, L, (), BI); d.e("rt", "fv", "", (.75, 1), (.75, 0))
d.box("gd", 230, 366, 200, 50, "<b>GDS flow</b><br>LibreLane, OpenROAD", "g")
d.box("gl", 20, 366, 190, 50, "<b>Netlist runs</b><br>187 UVM, 2 template", "o")
d.box("so", 450, 366, 190, 50, "<b>Sign-off</b><br>STA, DRC, LVS, precheck", "o")
d.e("sy", "gd", "", B, T); d.e("fv", "gd", "", (.2, 1), (.9, 0), [(488, 346), (410, 346)]); d.e("gd", "gl", "", L, R); d.e("gd", "so", "", R, L)
d.save()
