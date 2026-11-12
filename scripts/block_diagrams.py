"""Block diagrams for the README: the whole chip and one engine. Names and widths follow src/*.v.
Usage: python3 scripts/block_diagrams.py docs/img"""
import sys
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch

OUT = sys.argv[1] if len(sys.argv) > 1 else "."
C = {"io": "#e8eef7", "host": "#fff4e5", "reg": "#eef7ee", "eng": "#f3eefa", "mem": "#fdecea", "xbar": "#e9f6f8", "edge": "#2b3a4a"}


def box(ax, x, y, w, h, title, lines=(), color="#ffffff", tsize=11.5, lsize=9.2):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0.02,rounding_size=0.12", fc=color, ec=C["edge"], lw=1.3))
    ax.text(x + w / 2, y + h - 0.22, title, ha="center", va="top", fontsize=tsize, weight="bold", color="#14233a")
    for i, t in enumerate(lines):
        ax.text(x + w / 2, y + h - 0.62 - i * 0.30, t, ha="center", va="top", fontsize=lsize, color="#333")


def arrow(ax, x0, y0, x1, y1, text=None, tx=None, ty=None, both=False, size=8.6, color="#1f4e8c"):
    ax.annotate("", xy=(x1, y1), xytext=(x0, y0),
                arrowprops=dict(arrowstyle="<->" if both else "->", lw=1.3, color=color, shrinkA=0, shrinkB=0))
    if text:
        ax.text(tx if tx is not None else (x0 + x1) / 2, ty if ty is not None else (y0 + y1) / 2 + 0.12, text,
                ha="center", va="bottom", fontsize=size, color=color, bbox=dict(fc="white", ec="none", pad=0.6))


def chip():
    fig, ax = plt.subplots(figsize=(17, 10.5))
    ax.set_xlim(0, 17); ax.set_ylim(0, 10.5); ax.axis("off")
    ax.text(8.5, 10.25, "PEMU chip: top level (tt_um_pemu_protocol_emulator)", ha="center", fontsize=15, weight="bold")
    box(ax, 0.2, 6.9, 2.6, 2.6, "Chip pins (inputs)", ["ui_in[7:0]: 8 inputs", "uio_in[7:0]: 8 bidirectional", "ui[0] SCK, ui[1] CS_N,", "ui[2] MOSI (host SPI)", "clk, rst_n"], C["io"])
    box(ax, 3.3, 7.5, 2.6, 1.6, "pemu_sync", ["2-flop synchroniser", "16 bits: pins = {ui, uio}"], C["io"])
    arrow(ax, 2.8, 8.3, 3.3, 8.3)
    box(ax, 6.5, 7.2, 3.6, 2.3, "pemu_host_spi", ["SPI target, mode 0, SCK <= clk/8", "commands: write/read register,", "write/read program memory,", "push TX FIFO, pop RX FIFO", "MISO -> uo[0]"], C["host"])
    arrow(ax, 5.9, 8.3, 6.5, 8.3)
    ax.text(6.2, 8.15, "pins[10:8]", ha="center", va="top", fontsize=7.4, color="#1f4e8c")
    box(ax, 10.8, 7.2, 3.0, 2.3, "Global registers", ["CTRL: engine enables", "CMD: restart, FIFO clear", "IRQ: 8 shared flags", "STATUS, ID 0x5045, PINS", "HOST_ERR"], C["reg"])
    arrow(ax, 10.1, 8.35, 10.8, 8.35, both=True)
    ax.text(10.45, 8.55, "reg bus", ha="center", fontsize=8.4, color="#1f4e8c")
    # engines
    for e in range(4):
        y = 5.35 - e * 1.32
        box(ax, 3.3, y, 6.2, 1.15, "engine slice %d (pemu_slice)" % e,
            ["config registers + protocol engine (pemu_engine):", "program, X/Y, shift registers, 2 FIFOs, CRC, line coder"], C["eng"], tsize=10.5, lsize=8.6)
        box(ax, 10.6, y, 3.0, 1.15, "imem%d: SRAM 64 x 16" % e, ["RM_IHPSG13_1P_64x16_c2", "host port only if engine stopped"], C["mem"], tsize=10.2, lsize=8.4)
        arrow(ax, 9.5, y + 0.75, 10.6, y + 0.75, "fetch_pc[5:0]", ty=y + 0.80, size=7.8)
        arrow(ax, 10.6, y + 0.32, 9.5, y + 0.32, "instr[15:0]", ty=y + 0.36, size=7.8)
    arrow(ax, 4.6, 7.5, 4.6, 6.5, "pins_in[15:0] to every engine", tx=4.6, ty=6.82, size=8.2)
    arrow(ax, 7.6, 7.2, 7.6, 6.5, "reg bus, FIFO push/pop", tx=7.6, ty=6.82, size=8.2)
    arrow(ax, 9.3, 7.2, 12.1, 6.5, "program load / read", tx=11.25, ty=6.72, size=8.2)
    box(ax, 14.2, 2.0, 2.6, 4.5, "Pin crossbar", ["each engine: pins_out,", "pins_dir, OWN mask (16 b)", "highest-numbered owner", "drives value and", "direction of a pin", "", "uo_out[7:1] <- pins 15..9", "uio_out <- pins 7..0", "uio_oe <- dir & owned"], C["xbar"])
    for e in range(4):
        y = 5.35 - e * 1.32
        ax.plot([9.5, 9.9, 9.9], [y + 0.15, y + 0.15, y + 0.15], color="#6b8f71", lw=1.0)
    ax.plot([9.9, 9.9, 15.5], [5.5, 1.15, 1.15], color="#3d6b45", lw=1.3)
    arrow(ax, 15.5, 1.15, 15.5, 2.0, color="#3d6b45")
    ax.text(12.2, 1.2, "pins_out, pins_dir, own (16 b each, x4)", ha="center", va="bottom", fontsize=8.2, color="#3d6b45", bbox=dict(fc="white", ec="none", pad=0.6))
    box(ax, 14.2, 7.0, 2.6, 2.5, "Chip pins (outputs)", ["uo_out[7:0]: 8 outputs", "(uo[0] = MISO)", "uio_out[7:0], uio_oe[7:0]"], C["io"])
    arrow(ax, 15.5, 6.5, 15.5, 7.0)
    box(ax, 3.3, 0.15, 6.2, 0.8, "8 shared IRQ flags", ["engines set, clear and wait on them; the host reads and writes them"], C["reg"], tsize=10, lsize=8.4)
    fig.savefig(f"{OUT}/block_chip.png", dpi=110, bbox_inches="tight", facecolor="white")


def engine():
    fig, ax = plt.subplots(figsize=(17, 10.5))
    ax.set_xlim(0, 17); ax.set_ylim(0, 10.5); ax.axis("off")
    ax.set_ylim(0.2, 10.9)
    ax.text(8.5, 10.6, "One protocol engine (pemu_engine) with its configuration (pemu_slice)", ha="center", fontsize=15, weight="bold")
    box(ax, 0.2, 7.6, 3.4, 2.1, "Tick generator", ["CLKDIV (16 b) + CLKFRAC (4 b)", "one tick every CLKDIV+1 clocks,", "fraction dithers to exact rates", "RX clock recovery re-aligns it"], C["reg"])
    box(ax, 4.1, 7.6, 3.6, 2.1, "Program counter / fetch", ["fetch_pc[5:0] -> SRAM, one ahead", "wrap TOP/BOTTOM, jumps,", "START address on restart"], C["mem"])
    box(ax, 8.2, 7.6, 3.6, 2.1, "Event vector", ["edge on EV_PIN to EV_POL:", "jump to EV_PC from any state", "one-shot, re-armed by", "SET EVENT"], C["reg"])
    box(ax, 12.3, 7.6, 4.5, 2.1, "Decode and execute", ["instr[15:12] opcode: JMP WAIT IN OUT", "PUSH/PULL MOV IRQ SET LDI MARK", "instr[11:9] delay / side-set,", "instr[8:0] argument; one instruction per tick"], C["eng"])
    box(ax, 0.2, 4.3, 3.4, 2.7, "TX FIFO 4 x 16  ->  OSR", ["host pushes words;", "OSR = output shift register,", "autopull when empty", "(PULL_THRESH, justified)"], C["host"])
    box(ax, 4.1, 4.3, 3.6, 2.7, "Funnel shifter (32 b)", ["shared by OUT and IN:", "OUT n: bits leave the OSR", "IN n: bits enter the ISR", "left or right, n = 1..16"], C["eng"])
    box(ax, 8.2, 4.3, 3.6, 2.7, "ISR  ->  RX FIFO 4 x 16", ["ISR = input shift register,", "autopush at PUSH_THRESH,", "right-justified;", "host pops words"], C["host"])
    box(ax, 12.3, 4.3, 4.5, 2.7, "Registers", ["X, Y (16 b): counters, data,", "JMP X--/Y--, X!=Y, conditions", "TIMER (16 b): clocks since MARK", "MOV %isr/%osr: bit counts"], C["reg"])
    box(ax, 0.2, 0.9, 3.4, 2.8, "CRC unit", ["32-bit LFSR, reflected,", "POLY register; width =", "top set bit of POLY;", "fed by OUT/IN bits, 1 bit/clock"], C["reg"])
    box(ax, 4.1, 0.9, 3.6, 2.8, "Line coder TX", ["serializer: NRZI, Manchester,", "bit stuffing (USB/CAN rule),", "differential pair;", "drives pin OUT_BASE"], C["xbar"])
    box(ax, 8.2, 0.9, 3.6, 2.8, "Line coder RX", ["deserializer from IN_BASE:", "NRZI decode, de-stuffing,", "clock recovery on edges;", "IN PINS reads decoded bits"], C["xbar"])
    box(ax, 12.3, 0.9, 4.5, 2.8, "Pin-write unit + side-set", ["OUT/MOV/SET pins or pindirs:", "rotate-and-mask n bits at a base pin", "side-set: up to 3 bits per instruction,", "to pin values or directions (open drain)", "-> pins_out[15:0], pins_dir[15:0]"], C["xbar"])
    arrow(ax, 3.6, 8.65, 4.1, 8.65, "tick", ty=8.75, size=8)
    arrow(ax, 8.2, 8.65, 7.7, 8.65)
    ax.text(7.95, 8.15, "EV_PC", ha="center", va="top", fontsize=7.4, color="#1f4e8c")
    ax.plot([14.55, 14.55, 5.9], [9.7, 9.95, 9.95], color="#1f4e8c", lw=1.3)
    arrow(ax, 5.9, 9.95, 5.9, 9.7, color="#1f4e8c")
    ax.text(10.2, 9.98, "next PC (jumps, wrap)", ha="center", va="bottom", fontsize=8, color="#1f4e8c", bbox=dict(fc="white", ec="none", pad=0.6))
    arrow(ax, 3.6, 5.6, 4.1, 5.6); arrow(ax, 7.7, 5.6, 8.2, 5.6)
    arrow(ax, 14.5, 7.6, 14.5, 7.0, "control", tx=15.15, ty=7.2, size=8)
    arrow(ax, 5.9, 4.3, 5.9, 3.7, "OUT bits in wire order", tx=5.9, ty=3.9, size=8)
    arrow(ax, 10.0, 3.7, 10.0, 4.3, "decoded bits", tx=10.0, ty=3.9, size=8)
    arrow(ax, 4.1, 4.6, 3.6, 3.4, "CRC feed", tx=3.55, ty=3.95, size=8)
    ax.plot([5.9, 5.9, 14.55], [0.9, 0.45, 0.45], color="#1f4e8c", lw=1.3)
    arrow(ax, 14.55, 0.45, 14.55, 0.9, color="#1f4e8c")
    ax.text(10.0, 0.5, "coder level overrides pin OUT_BASE while the coder owns it", ha="center", va="bottom", fontsize=8, color="#1f4e8c", bbox=dict(fc="white", ec="none", pad=0.6))
    fig.savefig(f"{OUT}/block_engine.png", dpi=110, bbox_inches="tight", facecolor="white")


chip()
engine()
