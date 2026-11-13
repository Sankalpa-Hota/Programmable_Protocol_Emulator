#!/usr/bin/env python3
"""Bind-style property insertion without touching src/: copies an RTL file and inserts
`include "<props>"` just before the endmodule of the named module.
Usage: inject.py <rtl.v> <module> <props.vh> <out.v>"""
import re, sys
src, mod, props, out = sys.argv[1:5]
s = open(src).read()
m = re.search(r"\bmodule\s+%s\b" % re.escape(mod), s)
e = s.index("endmodule", m.end())
s = s[:e] + '`include "%s"\n' % props + s[e:]
open(out, "w").write(s)
