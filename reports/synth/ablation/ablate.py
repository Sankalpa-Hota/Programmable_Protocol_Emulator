"""Feature-cost ablation for pemu_engine.

For each experiment, configuration input ports are removed from a copy of the engine and replaced
by constant wires, so synthesis removes the logic they control. The area difference to 'full' is
the cost of that feature. Results go to results.txt (Yosys + ABC area script, IHP sg13cmos5l typ).
"""
import pathlib, re, subprocess, sys

ROOT = pathlib.Path(__file__).resolve().parents[3]
D = ROOT / "reports/synth/ablation"
LIB = ROOT / "pdk/sg13cmos5l_stdcell_typ.lib"
SRC = (ROOT / "src/pemu_engine.v").read_text()

EXPERIMENTS = {
    "full": {},
    "no_line_coder": {"tx_mode": "2'd0", "tx_diff": "1'b0", "stuff_n": "3'd0", "stuff_any": "1'b0", "rx_sync": "1'b0", "rx_code": "1'b0"},
    "no_crc": {"poly": "32'd0"},
    "no_event": {"ev_en": "1'b0", "ev_pol": "1'b0", "ev_pin": "4'd0", "ev_pc": "6'd0"},
    "fixed_pin_bases": {"out_base": "4'd0", "set_base": "4'd0", "side_base": "4'd0", "in_base": "4'd0"},
    "no_side_set": {"side_count": "2'd0", "side_dir": "1'b0"},
    "fixed_shift_cfg": {"shiftcfg": "14'd0"},
    "clkdiv_8bit": {},   # handled below by narrowing the port
}


def make(name, ties):
    s = SRC
    for port, val in ties.items():
        m = re.search(r"\n\s*input\s+wire\s+(\[[^\]]+\])?\s*%s,[ \t]*(//[^\n]*)?" % re.escape(port), s)
        assert m, port
        width = m.group(1) or ""
        s = s[:m.start()] + s[m.end():]
        s = s.replace("  localparam OP_JMP", "  wire %s %s = %s;\n  localparam OP_JMP" % (width, port, val), 1)
    if name == "clkdiv_8bit":
        s = s.replace("input  wire [15:0] clkdiv,", "input  wire [7:0]  clkdiv_in,")
        s = s.replace("  localparam OP_JMP", "  wire [15:0] clkdiv = {8'd0, clkdiv_in};\n  localparam OP_JMP", 1)
    f = D / ("engine_%s.v" % name)
    f.write_text(s)
    return f


def synth(name, f):
    ys = D / ("s_%s.ys" % name)
    area = D / ("area_%s.txt" % name)
    ys.write_text("read_verilog -DSYNTHESIS %s %s\nsynth -flatten -top pemu_engine\ndfflibmap -liberty %s\n"
                  "abc -liberty %s -script +strash;dch;map,-a;topo;dnsize\nopt_clean\ntee -q -o %s stat -liberty %s\n"
                  % (f, ROOT / "src/pemu_fifo.v", LIB, LIB, area, LIB))
    subprocess.run([str(pathlib.Path.home() / ".local/bin/uv"), "run", "--no-project", "--with", "yowasp-yosys",
                    "yowasp-yosys", "-q", "-s", str(ys)], capture_output=True)
    txt = area.read_text() if area.exists() else ""
    m = re.search(r"Chip area for module '\\pemu_engine': ([\d.]+)", txt)
    return float(m.group(1)) if m else None


if __name__ == "__main__":
    names = sys.argv[1:] or list(EXPERIMENTS)
    with open(D / "results.txt", "a") as out:
        for n in names:
            a = synth(n, make(n, EXPERIMENTS[n]))
            line = "%-18s %s" % (n, "%.0f" % a if a else "FAILED")
            print(line, flush=True)
            out.write(line + "\n")
