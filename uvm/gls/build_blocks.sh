#!/bin/bash
# Build the gate-level views for the UVM benches into uvm/gls/blocks/ and the cell models they use.
# usage: build_blocks.sh <liberty>
# Each block is synthesised with the tape-out parameters. A netlist has no parameters, so the defaults are
# declared again in the module header: the benches still pass them, with the same values.
set -e
lib=$1
G=$(cd "$(dirname "$0")" && pwd)
B=$G/blocks
mkdir -p "$B"

shim() {  # shim <file> "<parameter declarations>"
  python3 - "$1" "$2" <<'EOF'
import re, sys
p, decl = sys.argv[1], sys.argv[2]
s = open(p).read()
s = re.sub(r"(module \w+\s*\([^;]*\);\n)", lambda m: m.group(1) + "".join("  parameter %s;\n" % d for d in decl.split(",")), s, 1)
open(p, "w").write(s)
EOF
}

KEEP="pemu_engine/w:line_e pemu_engine/w:lvl_e *pemu_fifo*/w:dout" \
  "$G/synth_block.sh" pemu_engine "$B/pemu_engine.v" "$lib"
shim "$B/pemu_engine.v" "FIFO_DEPTH = 4,HAS_PBUF = 1,HAS_LINE_CODER = 1,HAS_CRC = 1"
"$G/synth_block.sh" pemu_fifo "$B/pemu_fifo.v" "$lib"
shim "$B/pemu_fifo.v" "DEPTH = 4"
"$G/synth_block.sh" pemu_sync "$B/pemu_sync16.v" "$lib" "-set WIDTH 16"
shim "$B/pemu_sync16.v" "WIDTH = 16"
"$G/synth_block.sh" pemu_sync "$B/pemu_sync3.v" "$lib" "-set WIDTH 3"
shim "$B/pemu_sync3.v" "WIDTH = 3"
"$G/synth_block.sh" pemu_host_spi "$B/pemu_host_spi.v" "$lib"
"$G/synth_block.sh" pemu_imem "$B/pemu_imem.v" "$lib"
"$G/synth_block.sh" pemu_cg "$B/pemu_cg.v" "$lib"

cat "$B"/*.v "$G/gate_level_netlist.v" > "$B/all.tmp"
python3 "$G/gen_cells.py" "$lib" "$B/all.tmp" "$G/cells_gl.v"
rm "$B/all.tmp"
grep -h "Chip area" "$B"/*.log
