"""Assemble the example programs on the desktop and write programs.py for the board.

The RP2350 runs no assembler, so the demo board gets the words ready-made.
usage: python sw/micropython/export_programs.py   (from the repository root)
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, ".."))
from pemu.library import load_example, EXAMPLES   # noqa: E402

out = ['"""Example programs, assembled by export_programs.py. Do not edit by hand."""\n\nPROGRAMS = {\n']
for f in sorted(os.listdir(EXAMPLES)):
    if not f.endswith(".pasm"):
        continue
    p = load_example(f[:-5])
    out.append("    %r: {'words': [%s], 'origin': %d, 'wrap_bottom': %d, 'wrap_top': %d, 'side_count': %d,\n"
               "        'labels': %r},\n" % (p.name, ", ".join("0x%04x" % w for w in p.words), p.origin,
                                            p.wrap_bottom, p.wrap_top, p.side_count, dict(sorted(p.labels.items()))))
out.append("}\n")
open(os.path.join(HERE, "programs.py"), "w").write("".join(out))
print("wrote %d programs" % (len(out) - 2))
