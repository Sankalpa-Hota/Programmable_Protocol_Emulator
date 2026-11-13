"""Waveform figures for the docs, taken from RTL simulation of the whole chip.

    python waves.py stim OUTDIR          write one stimulus file per figure
    python waves.py svg  OUTDIR IMGDIR   read OUTDIR/<name>.vcd and .marks, write IMGDIR/<name>.svg
    python waves.py check OUTDIR         decode the UART and tutorial lines from the RTL and compare
                                         the tutorial line with the instruction-set simulator

Every figure loads a real example program over the host SPI port, exactly as host firmware
would, then runs it. The Makefile builds the Verilator harness and runs all three steps.
"""
import bisect
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "sw"))

from pemu.asm import assemble          # noqa: E402
from pemu.iss import Config            # noqa: E402
from pemu.__main__ import run as iss_run   # noqa: E402

CLK_NS = 20
REG_CTRL, REG_CMD = 0, 1

SIDESET_DEMO = """
.program sideset_demo
.side_set 1
loop:
    set pins, 1     side 0 [3]
    set pins, 0     side 1 [1]
    nop             side 0
    jmp loop        side 1 [2]
"""

WAIT_EDGE_DEMO = """
.program wait_edge_demo
.wrap_target
    wait 1 edge 0           ; rising edge on IN_BASE + 0
    set pins, 1     [3]
    set pins, 0
.wrap
"""


def example(name):
    return open(os.path.join(ROOT, "sw", "examples", name + ".pasm")).read()


# name: program text, Config fields, owned pins, TX FIFO words, stimulus after start, clocks to run
FIGURES = {
    "uart_tx": dict(src=example("uart_tx"), own=0x1, push=[0xA5], run=110,
                    cfg=dict(out_right=1, out_base=0, set_base=0, set_count=1)),
    "spi_mode0": dict(src=example("spi_controller_mode0"), own=0x7, push=[0x00, 0xA5], run=60,
                      cfg=dict(side_base=0, out_base=1, out_count=1, set_base=2, set_count=1, in_base=11,
                               pull_thresh=8)),
    "sideset_delay": dict(src=SIDESET_DEMO, own=0x3, push=[], run=40,
                          cfg=dict(side_base=0, set_base=1, set_count=1)),
    "wait_edge": dict(src=WAIT_EDGE_DEMO, own=0x1, push=[], run=0,
                      cfg=dict(in_base=11, set_base=0, set_count=1),
                      after=["wait 8", "ui 08 08", "wait 18", "ui 08 00", "wait 6", "ui 08 08", "wait 16"]),
    "tutorial_pulse": dict(src=example("tutorial_pulse_tx"), own=0x1, push=[0xA5], run=90,
                           cfg=dict(out_right=1, set_base=0, set_count=1)),
}


def words_frame(cmd, addr, words):
    b = [cmd, addr]
    for w in words:
        b += [(w >> 8) & 0xFF, w & 0xFF]
    return "spi " + " ".join("%02x" % x for x in b)


def config_words(c):
    """Engine registers 0x0 to 0xB, in the order of the register map (docs 09)."""
    return [c.clkdiv, (c.wrap_top << 8) | c.wrap_bot, (c.clkfrac << 8) | c.start,
            (c.out_count << 4) | c.out_base,
            (c.rx_code << 15) | (c.rx_sync << 14) | (c.stuff_any << 13) | (c.stuff_n << 10)
            | (c.tx_diff << 9) | (c.tx_mode << 7) | (c.set_count << 4) | c.set_base,
            (c.rx_nrzi << 7) | (c.side_dir << 6) | (c.side_count << 4) | c.side_base,
            (c.jmp_pin << 4) | c.in_base, c.shiftcfg(), c.own, c.poly & 0xFFFF, (c.poly >> 16) & 0xFFFF]


def figure_config(fig, prog):
    c = Config(**fig["cfg"])
    c.own = fig["own"]
    c.wrap_bot, c.wrap_top = prog.wrap_bottom, prog.wrap_top
    c.side_count = prog.side_count
    c.start = prog.origin
    return c


def stimulus(fig):
    """Host firmware for engine 0: stop, load the program, configure, start, push the data."""
    prog = assemble(fig["src"])
    c = figure_config(fig, prog)
    out = ["mark load_start", words_frame(0x10, REG_CTRL, [0]),
           "mark imem_start", words_frame(0x50, prog.origin, prog.words), "mark imem_end",
           words_frame(0x10, 0x10, config_words(c)),
           words_frame(0x10, REG_CMD, [0x11]), words_frame(0x10, REG_CTRL, [0x1]), "mark run"]
    for w in fig["push"]:
        out.append("spi %02x %02x %02x" % (0x30, (w >> 8) & 0xFF, w & 0xFF))
    out.append("mark pushed")
    out += fig.get("after", [])
    out.append("wait %d" % fig["run"])
    out.append("mark end")
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------- VCD reading
class Vcd:
    def __init__(self, path, wanted):
        self.ids = {}           # id -> name of a wanted signal
        self.changes = {}       # name -> ([times], [values])
        scope = []
        t = 0
        with open(path) as f:
            for line in f:
                tok = line.split()
                if not tok:
                    continue
                if tok[0] == "$scope":
                    scope.append(tok[2])
                elif tok[0] == "$upscope":
                    scope.pop()
                elif tok[0] == "$var":
                    full = ".".join(scope + [tok[4]])
                    for name, suffix in wanted.items():
                        if full.endswith(suffix) and name not in self.changes:
                            self.ids.setdefault(tok[3], []).append(name)
                            self.changes[name] = ([], [])
                elif tok[0][0] == "#":
                    t = int(tok[0][1:])
                elif tok[0][0] == "b":
                    self._set(tok[1], t, tok[0][1:])
                elif tok[0][0] in "01xz" and len(tok) == 1:
                    self._set(tok[0][1:], t, tok[0][0])
        missing = [n for n in wanted if n not in self.changes]
        if missing:
            raise SystemExit("signals not found in %s: %s" % (path, missing))

    def _set(self, vid, t, val):
        for name in self.ids.get(vid, []):
            v = int(val, 2) if set(val) <= set("01") else None
            self.changes[name][0].append(t)
            self.changes[name][1].append(v)

    def at(self, name, t):
        times, vals = self.changes[name]
        k = bisect.bisect_right(times, t) - 1
        return vals[k] if k >= 0 else None


TOP = "tt_um_pemu_protocol_emulator."
SIGS = {"ui": TOP + "ui_in", "uo": TOP + "uo_out", "uio": TOP + "uio_out", "oe": TOP + "uio_oe",
        "pc": "eng[0].u_slice.u_eng.pc"}


def read_marks(path):
    marks = {}
    for line in open(path):
        name, t = line.split()
        marks[name] = int(t)
    return marks


def sample(vcd, name, bit, t0, n):
    """Value per clock, taken in the middle of each clock period after the rising edge."""
    out = []
    for k in range(n):
        v = vcd.at(name, t0 + k * CLK_NS + CLK_NS // 2)
        out.append(None if v is None else (v >> bit) & 1 if bit is not None else v)
    return out


# ---------------------------------------------------------------- SVG drawing
def svg(rows, n, title, path, notes=()):
    """rows: (label, kind, values) with kind 'clk', 'bit' or 'bus'. notes: (first clock, last clock, text)."""
    lw, rh, top = 110, 34, 34
    px = max(4.0, min(24.0, 860.0 / n))
    width = lw + n * px + 20
    height = top + rh * len(rows) + (rh if notes else 0) + 10
    s = ['<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d" font-family="Helvetica, Arial, sans-serif" '
         'font-size="12">' % (width, height, width, height),
         '<rect width="100%" height="100%" fill="#ffffff"/>',
         '<text x="10" y="20" font-size="14" font-weight="bold" fill="#222">%s</text>' % title]
    for k in range(0, n + 1, max(1, n // 20)):
        x = lw + k * px
        s.append('<line x1="%.1f" y1="%d" x2="%.1f" y2="%d" stroke="#eee"/>' % (x, top, x, height - 10))
    for r, (label, kind, vals) in enumerate(rows):
        y0 = top + r * rh
        hi, lo = y0 + 6, y0 + rh - 8
        s.append('<text x="10" y="%d" fill="#222">%s</text>' % (y0 + rh // 2 + 4, label))
        if kind == "clk":
            pts = []
            for k in range(n):
                x = lw + k * px
                pts += ["%.1f,%d" % (x, lo), "%.1f,%d" % (x, hi), "%.1f,%d" % (x + px / 2, hi),
                        "%.1f,%d" % (x + px / 2, lo)]
            s.append('<polyline points="%s" fill="none" stroke="#888" stroke-width="1"/>' % " ".join(pts))
        elif kind == "bit":
            for yy, txt in ((hi, "1"), (lo, "0")):
                s.append('<line x1="%d" y1="%d" x2="%.1f" y2="%d" stroke="#ddd" stroke-dasharray="2,3"/>'
                         % (lw, yy, lw + n * px, yy))
                s.append('<text x="%d" y="%d" font-size="9" fill="#999">%s</text>' % (lw - 10, yy + 3, txt))
            pts = []
            for k, v in enumerate(vals):
                y = hi if v else lo
                x = lw + k * px
                pts += ["%.1f,%d" % (x, y), "%.1f,%d" % (x + px, y)]
            s.append('<polyline points="%s" fill="none" stroke="#1565c0" stroke-width="2"/>' % " ".join(pts))
        else:
            k = 0
            while k < n:
                j = k
                while j + 1 < n and vals[j + 1] == vals[k]:
                    j += 1
                x0, x1 = lw + k * px, lw + (j + 1) * px
                mid = (hi + lo) / 2
                d = min(3, (x1 - x0) / 2)
                s.append('<polygon points="%.1f,%.1f %.1f,%d %.1f,%d %.1f,%.1f %.1f,%d %.1f,%d" fill="#e3f2fd" '
                         'stroke="#1565c0"/>' % (x0, mid, x0 + d, hi, x1 - d, hi, x1, mid, x1 - d, lo, x0 + d, lo))
                text = "" if vals[k] is None else "%d" % vals[k]
                if x1 - x0 >= 7 * len(text) + 4:
                    s.append('<text x="%.1f" y="%.1f" text-anchor="middle" fill="#222">%s</text>'
                             % ((x0 + x1) / 2, mid + 4, text))
                k = j + 1
    if notes:
        y0 = top + rh * len(rows)
        for a, b, text in notes:
            x0, x1 = lw + a * px, lw + (b + 1) * px
            s.append('<line x1="%.1f" y1="%d" x2="%.1f" y2="%d" stroke="#c62828"/>' % (x0, y0 + 4, x0, y0 + 14))
            s.append('<line x1="%.1f" y1="%d" x2="%.1f" y2="%d" stroke="#c62828"/>' % (x0, y0 + 9, x1, y0 + 9))
            s.append('<text x="%.1f" y="%d" text-anchor="middle" fill="#c62828">%s</text>'
                     % ((x0 + x1) / 2, y0 + 26, text))
    s.append("</svg>")
    with open(path, "w") as f:
        f.write("\n".join(s) + "\n")


def from_idle(vals):
    """Drop the clocks before the line first goes high (reset level, before the program's first SET)."""
    k = vals.index(1)
    return vals[k:]


def first_change(vals, start=0):
    for k in range(start + 1, len(vals)):
        if vals[k] != vals[k - 1]:
            return k
    return None


def draw(outdir, imgdir):
    os.makedirs(imgdir, exist_ok=True)
    for name in FIGURES:
        vcd = Vcd(os.path.join(outdir, name + ".vcd"), SIGS)
        m = read_marks(os.path.join(outdir, name + ".marks"))
        if name == "uart_tx":
            t0 = m["run"]
            n = (m["end"] - t0) // CLK_NS
            tx = sample(vcd, "uio", 0, t0, n)
            s0 = first_change(tx, tx.index(1)) - 1
            tx, pc = tx[s0:s0 + 88], sample(vcd, "pc", None, t0 + s0 * CLK_NS, 88)
            labels = ["start"] + ["b%d" % k for k in range(8)] + ["stop"]
            notes = [(1 + 8 * k, 8 + 8 * k, labels[k]) for k in range(10) if 8 + 8 * k < 88]
            svg([("clk", "clk", None), ("TX (pin 0)", "bit", tx), ("PC", "bus", pc)], 88,
                "UART TX of 0xA5, 8 clocks per bit (CLKDIV = 0), LSB first", os.path.join(imgdir, name + ".svg"), notes)
        elif name == "spi_mode0":
            t0 = m["pushed"] - 18 * CLK_NS
            n = 50
            rows = [("clk", "clk", None),
                    ("CS (pin 2)", "bit", sample(vcd, "uio", 2, t0, n)),
                    ("SCK (pin 0)", "bit", sample(vcd, "uio", 0, t0, n)),
                    ("MOSI (pin 1)", "bit", sample(vcd, "uio", 1, t0, n)),
                    ("PC", "bus", sample(vcd, "pc", None, t0, n))]
            mosi = rows[3][2]
            a = first_change(mosi)
            svg(rows, n, "SPI controller mode 0, one byte 0xA5 MSB first, 4 clocks per SCK period",
                os.path.join(imgdir, name + ".svg"),
                [(a + 4 * k, a + 4 * k + 3, "%d" % ((0xA5 >> (7 - k)) & 1)) for k in range(8)])
        elif name == "sideset_delay":
            t0 = m["run"] + 4 * CLK_NS
            n = 30
            side = sample(vcd, "uio", 0, t0, n)
            a = side.index(0, side.index(1))
            svg([("clk", "clk", None),
                 ("PC", "bus", sample(vcd, "pc", None, t0, n)),
                 ("side pin 0", "bit", side),
                 ("set pin 1", "bit", sample(vcd, "uio", 1, t0, n))], n,
                "Side-set and delay: set pins side 0 [3] / set pins side 1 [1] / nop side 0 / jmp side 1 [2]",
                os.path.join(imgdir, name + ".svg"),
                [(a, a + 3, "1 + 3 ticks"), (a + 4, a + 5, "1 + 1"), (a + 6, a + 6, "1"), (a + 7, a + 9, "1 + 2")])
        elif name == "wait_edge":
            t0 = m["pushed"]
            n = (m["end"] - t0) // CLK_NS
            svg([("clk", "clk", None),
                 ("IN (pin 11)", "bit", sample(vcd, "ui", 3, t0, n)),
                 ("PC", "bus", sample(vcd, "pc", None, t0, n)),
                 ("OUT (pin 0)", "bit", sample(vcd, "uio", 0, t0, n))], n,
                "wait 1 edge 0: the engine waits for a rising edge, then pulses its output for 4 ticks",
                os.path.join(imgdir, name + ".svg"))
        elif name == "tutorial_pulse":
            t0 = m["run"]
            n = (m["end"] - t0) // CLK_NS
            line = sample(vcd, "uio", 0, t0, n)
            s0 = first_change(line, line.index(1)) - 1
            n = 8 * 9 + 4
            line = line[s0:s0 + n]
            bits = [1, 0, 1, 0, 0, 1, 0, 1]
            notes = [(1 + 9 * k, 9 + 9 * k, "bit %d = %d" % (k, bits[k])) for k in range(8)]
            svg([("clk", "clk", None), ("line (pin 0)", "bit", line),
                 ("PC", "bus", sample(vcd, "pc", None, t0 + s0 * CLK_NS, n))], n,
                "Tutorial pulse protocol sending 0xA5: bit 1 = 3 ticks low, bit 0 = 7 ticks low",
                os.path.join(imgdir, name + ".svg"), notes)
        else:
            continue
        print("wrote", os.path.join(imgdir, name + ".svg"))
    host_load(outdir, imgdir)


def host_load(outdir, imgdir):
    """The start of the WRITE_IMEM frame that loads the tutorial program."""
    vcd = Vcd(os.path.join(outdir, "tutorial_pulse.vcd"), SIGS)
    m = read_marks(os.path.join(outdir, "tutorial_pulse.marks"))
    t0 = m["imem_start"] - 6 * CLK_NS
    n = 6 + 4 + 4 * 64 + 8
    prog = assemble(example("tutorial_pulse_tx"))
    bytes4 = [0x50, prog.origin, prog.words[0] >> 8, prog.words[0] & 0xFF]
    notes = [(10 + 64 * k, 10 + 64 * k + 63, "0x%02X" % b) for k, b in enumerate(bytes4)]
    notes[0] = (notes[0][0], notes[0][1], "0x50 WRITE_IMEM")
    notes[1] = (notes[1][0], notes[1][1], "address 0")
    svg([("CS_N (ui 1)", "bit", sample(vcd, "ui", 1, t0, n)),
         ("SCK (ui 0)", "bit", sample(vcd, "ui", 0, t0, n)),
         ("MOSI (ui 2)", "bit", sample(vcd, "ui", 2, t0, n))], n,
        "Host SPI loading a program: command, address, then 16-bit words (first word 0x%04X)" % prog.words[0],
        os.path.join(imgdir, "host_load.svg"), notes)
    print("wrote", os.path.join(imgdir, "host_load.svg"))


# ---------------------------------------------------------------- checks
def low_runs(vals):
    runs, k = [], 0
    while k < len(vals):
        if vals[k] == 0:
            j = k
            while j < len(vals) and vals[j] == 0:
                j += 1
            runs.append(j - k)
            k = j
        else:
            k += 1
    return runs


def check(outdir):
    ok = True
    # UART: sample the middle of each bit after the start edge
    vcd = Vcd(os.path.join(outdir, "uart_tx.vcd"), SIGS)
    m = read_marks(os.path.join(outdir, "uart_tx.marks"))
    tx = from_idle(sample(vcd, "uio", 0, m["run"], (m["end"] - m["run"]) // CLK_NS))
    s0 = first_change(tx)
    byte = sum(tx[s0 + 8 * (k + 1) + 4] << k for k in range(8))
    print("uart_tx: RTL line decodes to 0x%02X (expected 0xA5)" % byte)
    ok &= byte == 0xA5
    # tutorial: decode from the low pulse widths, and compare the whole line with the simulator
    vcd = Vcd(os.path.join(outdir, "tutorial_pulse.vcd"), SIGS)
    m = read_marks(os.path.join(outdir, "tutorial_pulse.marks"))
    rtl = from_idle(sample(vcd, "uio", 0, m["run"], (m["end"] - m["run"]) // CLK_NS))
    runs = low_runs(rtl)
    byte = sum((1 if r == 3 else 0) << k for k, r in enumerate(runs))
    print("tutorial: RTL low pulses %s decode to 0x%02X (expected 0xA5)" % (runs, byte))
    ok &= byte == 0xA5 and len(runs) == 8
    fig = FIGURES["tutorial_pulse"]
    prog = assemble(fig["src"])
    trace, _ = iss_run(prog, figure_config(fig, prog), [0xA5], 200, 0)
    iss = from_idle([p & 1 for p, _, _, _ in trace])
    a, b = first_change(rtl), first_change(iss)
    same = rtl[a:a + 72] == iss[b:b + 72]
    print("tutorial: RTL and simulator lines are %s over the 72 clocks of the byte" % ("equal" if same else "DIFFERENT"))
    ok &= same
    print("PASS" if ok else "FAIL")
    return 0 if ok else 1


def main():
    cmd, outdir = sys.argv[1], sys.argv[2]
    os.makedirs(outdir, exist_ok=True)
    if cmd == "stim":
        for name, fig in FIGURES.items():
            with open(os.path.join(outdir, name + ".stim"), "w") as f:
                f.write(stimulus(fig))
        return 0
    if cmd == "svg":
        draw(outdir, sys.argv[3])
        return 0
    if cmd == "check":
        return check(outdir)
    raise SystemExit(__doc__)


if __name__ == "__main__":
    sys.exit(main())
