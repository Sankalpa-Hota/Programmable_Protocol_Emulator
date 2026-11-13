#!/usr/bin/env bash
# Area study: synthesize the RTL to IHP sg13cmos5l standard cells with Yosys + ABC and
# write results/synth/area_<tag>.txt (cell counts and total cell area in um^2).
# The liberty file comes from the IHP Open PDK (dev branch):
#   ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/lib/sg13cmos5l_stdcell_typ_1p20V_25C.lib
# This is an estimate for architecture decisions; the sign-off numbers come from the
# Tiny Tapeout LibreLane flow.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG="${1:-current}"
LIB="../pdk/sg13cmos5l_stdcell_typ.lib"     # paths in the generated script are relative to src/,
OUT="$ROOT/results/synth"                   # so the committed .ys files hold no local paths
ROUT="../results/synth"
mkdir -p "$OUT"
cd "$ROOT/src"
SRCS="project.v pemu_slice.v pemu_engine.v pemu_fifo.v pemu_sync.v pemu_host_spi.v pemu_imem.v $( [ -f pemu_cg.v ] && echo pemu_cg.v )"
DEFS="${DEFS:-}"
# build parameters, e.g. PARAMS="NUM_ENGINES=2 HAS_CRC=0" (see src/project.v); defaults when empty
CHP="$(for p in ${PARAMS:-}; do printf -- '-set %s %s ' "${p%%=*}" "${p#*=}"; done)"
cat > "$OUT/synth_$TAG.ys" <<YS
read_liberty -lib $LIB
read_verilog -lib sram_bb.v
read_verilog -DSYNTHESIS $DEFS $SRCS
$( [ -n "$CHP" ] && echo "chparam $CHP tt_um_pemu_protocol_emulator" )
synth -flatten -top tt_um_pemu_protocol_emulator
dfflibmap -liberty $LIB
abc -liberty $LIB
opt_clean
tee -o $ROUT/area_$TAG.txt stat -liberty $LIB
YS
~/.local/bin/uv run --offline --no-project --with yowasp-yosys yowasp-yosys -q -s "$OUT/synth_$TAG.ys" > "$OUT/synth_$TAG.log" 2>&1
grep -E "Chip area|Number of cells|RM_IHPSG13" "$OUT/area_$TAG.txt"
echo "(SRAM macros are counted separately: 15240.448 um^2 each, from the macro liberty file)"
