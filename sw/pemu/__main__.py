"""PEMU command line.

    python -m pemu asm file.pasm                 listing: address, word, source line
    python -m pemu asm file.pasm --hex out.hex   also write one hex word per line
    python -m pemu sim file.pasm --cfg set_base=0,set_count=1,own=1 --push 0xA5 --cycles 400 --vcd out.vcd

sim runs one engine in the instruction-set simulator (pemu.iss) from restart. The words given
with --push go into the TX FIFO as soon as there is space. --cfg sets Config fields
(see pemu/iss.py); wrap and side-set come from the program. The VCD holds the clock, the
16 engine pins (value and direction), the PC and the FIFO levels, ready for GTKWave.
"""
import argparse
import sys

from .asm import assemble
from .iss import Config, Engine


def num(s):
    return int(s, 0)


def make_config(prog, cfg_text):
    cfg = Config()
    if cfg_text:
        for item in cfg_text.split(","):
            key, val = item.split("=")
            setattr(cfg, key.strip(), num(val))
    cfg.wrap_bot = prog.wrap_bottom
    cfg.wrap_top = prog.wrap_top
    cfg.side_count = prog.side_count
    cfg.start = prog.origin
    return cfg


def run(prog, cfg, push, cycles, in_pins=0):
    """Run the engine, return one record per clock: (pins out, pin directions, pc, tx level, rx words)."""
    imem = [0] * 256
    for k, w in enumerate(prog.words):
        imem[prog.origin + k] = w
    eng = Engine(cfg, imem)
    eng.restart(in_pins)
    todo = list(push)
    rx = []
    trace = []
    for _ in range(cycles):
        trace.append((eng.pins_out, eng.pins_dir, eng.pc, len(eng.tx.q)))
        do_push = 1 if todo and not eng.tx.full() else 0
        do_pop = 1 if not eng.rx.empty() else 0
        if do_pop:
            rx.append(eng.rx.head())
        eng.clock(pins=in_pins, tx_push=do_push, tx_data=todo[0] if do_push else 0, rx_pop=do_pop)
        if do_push:
            todo.pop(0)
    return trace, rx


def write_vcd(path, trace, period_ns=20):
    ids = {"clk": "!", "pins": "#", "dirs": "$", "pc": "%", "tx_level": "&"}
    with open(path, "w") as f:
        f.write("$timescale 1ns $end\n$scope module pemu_iss $end\n")
        f.write("$var wire 1 ! clk $end\n$var wire 16 # pins $end\n$var wire 16 $ pindirs $end\n")
        f.write("$var wire 8 % pc $end\n$var wire 3 & tx_level $end\n")
        for p in range(16):
            f.write("$var wire 1 p%d pin%d $end\n" % (p, p))
        f.write("$upscope $end\n$enddefinitions $end\n")
        last = None
        for t, (pins, dirs, pc, lvl) in enumerate(trace):
            f.write("#%d\n1!\n" % (t * period_ns))
            if last is None or (pins, dirs, pc, lvl) != last:
                f.write("b{:b} #\nb{:b} $\nb{:b} %\nb{:b} &\n".format(pins, dirs, pc, lvl))
                for p in range(16):
                    if last is None or ((pins ^ last[0]) >> p) & 1:
                        f.write("%dp%d\n" % ((pins >> p) & 1, p))
                last = (pins, dirs, pc, lvl)
            f.write("#%d\n0!\n" % (t * period_ns + period_ns // 2))
        f.write("#%d\n" % (len(trace) * period_ns))


def main(argv=None):
    ap = argparse.ArgumentParser(prog="python -m pemu", description="PEMU assembler and simulator")
    sub = ap.add_subparsers(dest="cmd", required=True)
    a = sub.add_parser("asm", help="assemble a .pasm file")
    a.add_argument("file")
    a.add_argument("--hex", help="write the words to this file, one hex word per line")
    s = sub.add_parser("sim", help="run a .pasm file on one engine in the simulator")
    s.add_argument("file")
    s.add_argument("--cfg", default="", help="Config fields, e.g. set_base=0,set_count=1,own=1")
    s.add_argument("--push", default="", help="TX FIFO words, comma separated")
    s.add_argument("--pins", default="0", help="input pin values (16-bit number)")
    s.add_argument("--cycles", type=int, default=1000)
    s.add_argument("--vcd", help="write a VCD waveform to this file")
    args = ap.parse_args(argv)

    prog = assemble(open(args.file).read())
    if args.cmd == "asm":
        print("; %s  origin %d  wrap %d..%d  side_set %d  %d words"
              % (prog.name, prog.origin, prog.wrap_bottom, prog.wrap_top, prog.side_count, len(prog.words)))
        print(prog.listing())
        if args.hex:
            with open(args.hex, "w") as f:
                f.write("".join("%04x\n" % w for w in prog.words))
        return 0

    cfg = make_config(prog, args.cfg)
    push = [num(v) for v in args.push.split(",") if v.strip()]
    trace, rx = run(prog, cfg, push, args.cycles, num(args.pins))
    changes = sum(1 for k in range(1, len(trace)) if trace[k][0] != trace[k - 1][0])
    print("%s: %d clocks, %d pin changes, RX words: %s"
          % (prog.name, len(trace), changes, " ".join("%04x" % w for w in rx) or "none"))
    if args.vcd:
        write_vcd(args.vcd, trace)
        print("wrote", args.vcd)
    return 0


if __name__ == "__main__":
    sys.exit(main())
