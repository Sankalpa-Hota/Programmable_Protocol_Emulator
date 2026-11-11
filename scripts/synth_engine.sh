#!/usr/bin/env bash
# Engine-only area measurement with the IHP sg13cmos5l liberty (area-oriented ABC script), used to
# judge RTL optimisations quickly. Usage: scripts/synth_engine.sh <tag> [extra yosys defines]
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG="${1:-engine}"; shift || true
LIB="$ROOT/pdk/sg13cmos5l_stdcell_typ.lib"
OUT="$ROOT/reports/synth"
mkdir -p "$OUT"
cd "$ROOT/src"
cat > "$OUT/engine_$TAG.ys" <<YS
read_verilog -DSYNTHESIS $* pemu_engine.v pemu_fifo.v
synth -flatten -top pemu_engine
dfflibmap -liberty $LIB
abc -liberty $LIB -script +strash;dch;map,-a;topo;dnsize
opt_clean
tee -o $OUT/engine_area_$TAG.txt stat -liberty $LIB
YS
~/.local/bin/uv run --no-project --with yowasp-yosys yowasp-yosys -q -s "$OUT/engine_$TAG.ys" > "$OUT/engine_$TAG.log" 2>&1
grep -E "Chip area" "$OUT/engine_area_$TAG.txt"
awk '/sg13cmos5l_/{if($3 ~ /df/) {fn+=$1; fa+=$2}} END {print "  flops", fn, "area", fa}' "$OUT/engine_area_$TAG.txt"
