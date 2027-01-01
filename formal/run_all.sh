#!/usr/bin/env bash
# All formal checks, in parallel. run_all.sh        every check
#                                 run_all.sh quick  without the three slow ones (1, 2 and 5: minutes each)
cd "$(dirname "$0")" || exit 1
SRC=../../src; RUN=../common/run.sh; INJ=../common/inject.py
prep() { mkdir -p "$1/work" "$1/logs"; }
for d in 0[1-7]_*; do prep "$d"; done
(cd 03_packet_buffer; python3 $INJ $SRC/project.v tt_um_pemu_protocol_emulator top_internal.vh work/project_f.v)
(cd 04_fifo;     python3 $INJ $SRC/pemu_fifo.v pemu_fifo fifo_internal.vh work/pemu_fifo_f.v)
(cd 05_host_spi; python3 $INJ $SRC/pemu_host_spi.v pemu_host_spi spi_internal.vh work/pemu_host_spi_f.v)
(cd 07_engine;   python3 $INJ $SRC/pemu_engine.v pemu_engine engine_internal.vh work/pemu_engine_f.v)
# 1: a second copy of the slice (modules named *_g) with the clock gates as enables
(cd 01_gating_equiv; for m in slice engine fifo cg; do
  { echo '`define CG_AS_ENABLE'; perl -pe 's/\bpemu_(slice|engine|fifo|cg)\b(?!\.)/pemu_$1_g/g' $SRC/pemu_$m.v; } > work/pemu_${m}_g.v; done)
run() { (cd "$1" && shift && bash $RUN "$@") & }          # directory, name, mode, depth, top, files
M="-DCG_AS_ENABLE -DPEMU_IMEM_FLOPS"
F="stubs.v work/project_f.v $SRC/pemu_sync.v $SRC/pemu_imem.v $SRC/pemu_cg.v"; T=tt_um_pemu_protocol_emulator
export DEFS="$M"
run 03_packet_buffer packet_buffer bmc 8 $T $F
run 03_packet_buffer packet_buffer prove 4 $T $F
run 03_packet_buffer packet_buffer cover 10 $T $F
export DEFS="-DCG_AS_ENABLE"
for m in "bmc 20" "prove 20" "cover 20"; do run 04_fifo fifo $m fifo_props fifo_props.sv work/pemu_fifo_f.v $SRC/pemu_cg.v; done
for m in "bmc 10" "prove 4" "cover 12"; do
  run 07_engine engine $m engine_props engine_props.sv work/pemu_engine_f.v $SRC/pemu_fifo.v $SRC/pemu_cg.v; done
export DEFS="" PASSES="clk2fflogic"
for m in "bmc 24" "prove 24" "cover 24"; do run 06_clock_gate clock_gate $m cg_props cg_props.sv $SRC/pemu_cg.v; done
if [ "${1:-}" != quick ]; then
  run 01_gating_equiv gating_equiv bmc 8 equiv_props equiv_props.sv $SRC/pemu_{slice,engine,fifo,cg}.v work/pemu_{slice,engine,fifo,cg}_g.v
  unset PASSES
  export DEFS="$M"
  run 02_reset_known reset_known bmc 14 reset_props reset_props.sv $SRC/project.v $SRC/pemu_{slice,engine,fifo,cg,sync,host_spi,imem}.v
  export DEFS="-DCG_AS_ENABLE"
  for m in "bmc 12" "prove 8" "cover 80"; do run 05_host_spi host_spi $m spi_props spi_props.sv work/pemu_host_spi_f.v; done
fi
wait
