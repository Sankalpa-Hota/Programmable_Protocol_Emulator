#!/bin/bash
# Synthesise one PEMU block to IHP SG13CMOS5L cells (zero-delay gate-level view for the UVM block benches).
# usage: synth_block.sh <top> <out.v> <liberty> [chparam args, e.g. "-set WIDTH 16"]
# KEEP="mod/w:name ..." keeps bench-only observation wires that synthesis would otherwise remove.
# Same mapping as the flow: dfflibmap + abc to the liberty, clock gates as sg13cmos5l_lgcp_1, the program
# memory as the IHP SRAM macro. Register names are kept, so the benches can still read internal state.
set -e
top=$1; out=$2; lib=$3; chp=$4
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
UV="$HOME/.local/bin/uv run -q --no-project --with yowasp-yosys"
src="pemu_engine.v pemu_fifo.v pemu_sync.v pemu_host_spi.v pemu_imem.v pemu_cg.v"
cd "$ROOT"   # relative source paths: Yosys puts them into some generated net names
$UV yowasp-yosys -q -l "${out%.v}.log" -p "
  read_liberty -lib $lib
  read_verilog -lib -DFUNCTIONAL test/models/RM_IHPSG13_1P_256x16_c2_bm_bist.v
  read_verilog -Isrc $(for f in $src; do printf "%s " "src/$f"; done)
  hierarchy -top $top ${chp:+-chparam ${chp#-set }}
  ${KEEP:+setattr -set keep 1 $KEEP}
  synth -flatten -top $top
  dfflibmap -liberty $lib
  abc -liberty $lib
  hilomap -singleton -hicell sg13cmos5l_tiehi L_HI -locell sg13cmos5l_tielo L_LO
  opt_clean
  stat -liberty $lib
  write_verilog -noattr -noexpr $out"
