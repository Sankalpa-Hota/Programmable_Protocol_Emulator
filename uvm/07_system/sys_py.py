"""Toolchain helpers for the UVM system bench, called through the DPI-C Python bridge.

Only stimulus and program images are made here (assembler, configuration words, I2C and JTAG
command words, Ethernet frames). Every pin-level check is done by the SystemVerilog agents.
"""
import zlib

from pemu.iss import Config
from pemu.library import (load_example, clkdiv_for, clkdiv_frac_for, i2c_start, i2c_rstart, i2c_stop,
                          i2c_write, i2c_read, jtag_words, jtag_tdo_bits, jtag_shift_dr_sequence,
                          jtag_shift_ir_sequence)

PROGS = {}
JT = {}


def ints(v):
    return ",".join(str(int(x)) for x in v)


def load(eng, name, origin=-1, clkdiv=0, clkfrac=-1, own=0, ev_label=None, **cfg_kw):
    """Program image and configuration writes for engine eng, exactly as the host driver writes them.
    Returns 'imem_addr|w,w,...|reg_base|v,v,...|ev_addr|ev' (all decimal)."""
    prog = load_example(name, origin=None if origin < 0 else origin)
    PROGS[name] = prog
    if ev_label:
        cfg_kw["ev_pc"] = prog.labels[ev_label]
    c = Config(**cfg_kw)
    c.wrap_bot, c.wrap_top, c.side_count, c.start = prog.wrap_bottom, prog.wrap_top, prog.side_count, prog.origin
    c.clkdiv = clkdiv
    if clkfrac >= 0:
        c.clkfrac = clkfrac
    b = 0x10 * (eng + 1)
    regs = [c.clkdiv, (c.wrap_top << 8) | c.wrap_bot, (c.tmr_tick << 14) | (c.clkfrac << 8) | c.start,
            (c.rel_start << 10) | (c.out_phase << 9) | (c.out_count << 4) | c.out_base,
            (c.rx_code << 15) | (c.rx_sync << 14) | (c.stuff_any << 13) | (c.stuff_n << 10) | (c.tx_diff << 9)
            | (c.tx_mode << 7) | (c.set_count << 4) | c.set_base,
            (c.rx_nrzi << 7) | (c.side_dir << 6) | (c.side_count << 4) | c.side_base, (c.jmp_pin << 4) | c.in_base,
            c.shiftcfg(), own, c.poly & 0xFFFF, (c.poly >> 16) & 0xFFFF]
    ev = (c.ev_en << 15) | (c.ev_pol << 14) | (c.ev_src << 12) | (c.ev_pin << 8) | c.ev_pc
    return "%d|%s|%d|%s|%d|%d" % ((eng << 8) | prog.origin, ints(prog.words), b, ints(regs), b + 0xE, ev)


def label(name, lab):
    return PROGS[name].labels[lab]


def div_frac(f_clk, f_tick):
    d, f, _ = clkdiv_frac_for(f_clk, f_tick)
    return "%d,%d" % (d, f)


def div_only(f_clk, f_tick):
    return clkdiv_for(f_clk, f_tick)[0]


def i2c(kind, arg=0):
    p = PROGS["i2c_controller"]
    if kind == "start":
        return i2c_start(p)
    if kind == "rstart":
        return i2c_rstart(p)
    if kind == "stop":
        return i2c_stop(p)
    if kind == "write":
        return i2c_write(p, arg)
    return i2c_read(p, bool(arg))


def jtag_idcode_words():
    pairs, first = jtag_shift_dr_sequence(32)
    JT["n"], JT["first"] = len(pairs), first
    return ints(jtag_words(pairs))


def jtag_idcode_decode(words):
    tdo = jtag_tdo_bits([int(x) for x in words.split(",")], JT["n"])
    return sum(b << k for k, b in enumerate(tdo[JT["first"]:JT["first"] + 32]))


def jtag_bypass_words(pattern):
    pairs = jtag_shift_ir_sequence(0b1111)
    p2, first2 = jtag_shift_dr_sequence(len(pattern) + 1, list(pattern) + [0], from_reset=False)
    JT["bn"], JT["bfirst"], JT["blen"] = len(pairs) + len(p2), len(pairs) + first2, len(pattern) + 1
    return ints(jtag_words(pairs + p2))


def jtag_bypass_decode(words):
    tdo = jtag_tdo_bits([int(x) for x in words.split(",")], JT["bn"])
    return ints(tdo[JT["bfirst"]:JT["bfirst"] + JT["blen"]])


def jtag_user_select_words():
    """Test-Logic-Reset, Run-Test/Idle, then the user data register (IR = 0b1000)."""
    return ints(jtag_words([(1, 0)] * 5 + [(0, 0)] * 3 + jtag_shift_ir_sequence(0b1000)))


def jtag_user_words(value):
    p, first = jtag_shift_dr_sequence(16, [(value >> k) & 1 for k in range(16)], from_reset=False)
    JT["un"], JT["ufirst"] = len(p), first
    return ints(jtag_words(p))


def jtag_user_decode(words):
    tdo = jtag_tdo_bits([int(x) for x in words.split(",")], JT["un"])
    return sum(b << k for k, b in enumerate(tdo[JT["ufirst"]:JT["ufirst"] + 16]))


def eth_frame(dst, src, ethertype, payload, bad_fcs=0):
    body = list(dst) + list(src) + [ethertype >> 8, ethertype & 0xFF] + list(payload)
    fcs = zlib.crc32(bytes(body)) ^ (1 if bad_fcs else 0)
    return ints(body + [(fcs >> (8 * k)) & 0xFF for k in range(4)])
