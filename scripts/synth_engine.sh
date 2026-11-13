#!/usr/bin/env bash
# Engine-only area measurement with the IHP sg13cmos5l liberty (area-oriented ABC script), used to
# judge RTL optimisations quickly. Usage: scripts/synth_engine.sh <tag> [extra yosys defines]
# ENGINE_SRC=<file> synthesises another version of the engine (default src/pemu_engine.v).
# Also writes the mapped netlist results/synth/engine_map_<tag>.v (input of scripts/path_depth.py).
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG="${1:-engine}"; shift || true
LIB="../pdk/sg13cmos5l_stdcell_typ.lib"     # paths in the generated script are relative to src/,
OUT="$ROOT/results/synth"                   # so the committed .ys files hold no local paths
ROUT="../results/synth"
mkdir -p "$OUT"
ENGINE_SRC="$(python3 -c 'import os, sys; print(os.path.relpath(os.path.abspath(sys.argv[1]), sys.argv[2]))' "${ENGINE_SRC:-$ROOT/src/pemu_engine.v}" "$ROOT/src")"
cd "$ROOT/src"
cat > "$OUT/engine_$TAG.ys" <<YS
read_verilog -DSYNTHESIS $* $ENGINE_SRC pemu_fifo.v
synth -flatten -top pemu_engine
dfflibmap -liberty $LIB
abc -liberty $LIB -script +strash;dch;map,-a;topo;dnsize
opt_clean
tee -o $ROUT/engine_area_$TAG.txt stat -liberty $LIB
write_verilog -noattr $ROUT/engine_map_$TAG.v
YS
~/.local/bin/uv run --no-project --with yowasp-yosys yowasp-yosys -q -s "$OUT/engine_$TAG.ys" > "$OUT/engine_$TAG.log" 2>&1
grep -E "Chip area" "$OUT/engine_area_$TAG.txt"
awk '/sg13cmos5l_/{if($3 ~ /df/) {fn+=$1; fa+=$2}} END {print "  flops", fn, "area", fa}' "$OUT/engine_area_$TAG.txt"
