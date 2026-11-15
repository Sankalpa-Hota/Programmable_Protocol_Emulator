import re, subprocess, sys
ours = open(sys.argv[1]).read()
mods = re.findall(r"module (sg13cmos5l_\w+) \(([^)]*)\);(.*?)endmodule", ours, re.S)
tb = ["`timescale 1ns/1ps\nmodule tb;\n integer i, bad = 0;\n"]
n = 0
for name, ports, body in mods:
    if "always" in body or not ports.strip():
        continue
    ins = re.findall(r"input (\w+);", body); outs = re.findall(r"output (\w+);", body)
    if not ins: continue
    k = len(ins); n += 1
    tb.append(" reg [%d:0] v%d; wire [%d:0] a%d, b%d;\n" % (k-1, n, len(outs)-1, n, n))
    conn = lambda pfx: ", ".join([".%s(v%d[%d])" % (p, n, j) for j, p in enumerate(ins)] + [".%s(%s%d[%d])" % (o, pfx, n, j) for j, o in enumerate(outs)])
    tb.append(" %s u%d (%s);\n ours_%s w%d (%s);\n" % (name, n, conn("a"), name, n, conn("b")))
    tb.append(" initial begin #%d; for (i = 0; i < %d; i = i + 1) begin v%d = i; #1; if (a%d !== b%d) begin bad = bad + 1; $display(\"MISMATCH %s in=%%b pdk=%%b ours=%%b\", v%d, a%d, b%d); end end end\n" % (n*300, 1 << k, n, n, n, name, n, n, n))
tb.append(" initial begin #%d; $display(\"checked %d cells, mismatches %%0d\", bad); $finish; end\nendmodule\n" % (n*300 + 400, n))
open("eq_tb.v", "w").write("".join(tb))
open("ours_renamed.v", "w").write(re.sub(r"module (sg13cmos5l_\w+)", r"module ours_\1", ours))
