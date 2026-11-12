#!/usr/bin/env bash
# Formal equivalence of two versions of the engine (for RTL optimisations that must not change
# behaviour). Registers are matched by name, then Yosys proves every next-state and output
# function equal (equiv_simple + equiv_induct). Usage: scripts/equiv_engine.sh <gold.v> [gate.v]
# (gate defaults to src/pemu_engine.v). Report: reports/synth/equiv_engine.txt
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REL='import os, sys; print(os.path.relpath(os.path.abspath(sys.argv[1]), sys.argv[2]))'
GOLD="$(python3 -c "$REL" "$1" "$ROOT/src")"                         # relative to src/: no local paths
GATE="$(python3 -c "$REL" "${2:-$ROOT/src/pemu_engine.v}" "$ROOT/src")"   # in the committed script
OUT="$ROOT/reports/synth"
mkdir -p "$OUT"
cd "$ROOT/src"
cat > "$OUT/equiv_engine.ys" <<YS
read_verilog -DSYNTHESIS $GOLD pemu_fifo.v
rename pemu_engine gold
design -stash gold
read_verilog -DSYNTHESIS $GATE pemu_fifo.v
rename pemu_engine gate
design -stash gate
design -copy-from gold -as gold gold
design -copy-from gold -as pemu_fifo pemu_fifo
design -copy-from gate -as gate gate
proc
memory -nomap
flatten
opt_clean
async2sync
equiv_make gold gate equiv
hierarchy -top equiv
equiv_simple -seq 5
equiv_induct -seq 5
tee -o ../reports/synth/equiv_engine.txt equiv_status -assert
YS
~/.local/bin/uv run --no-project --with yowasp-yosys yowasp-yosys -q -s "$OUT/equiv_engine.ys"
grep -E "proven|unproven" "$OUT/equiv_engine.txt"
