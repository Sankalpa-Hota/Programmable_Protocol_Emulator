#!/usr/bin/env bash
# Run one formal check with Yosys + yosys-smtbmc + Z3 (no SymbiYosys needed).
#   run.sh <name> <mode> <depth> <top> <files...>
# PASSES: Yosys passes after prep (default "async2sync ; dffunmap"; "clk2fflogic" for latch and clock-level checks).
# DEFS: extra defines, default -DCG_AS_ENABLE (clock gates as enables, proven equivalent in check 1).
#   mode: bmc (bounded check of every assert for <depth> clocks from reset),
#         prove (k-induction of depth <depth>: holds for every reachable state),
#         cover (finds a trace that reaches every cover statement within <depth> clocks)
# Writes logs/<name>_<mode>.log next to the check's files (run from the check's directory).
set -u
name=$1; mode=$2; depth=$3; top=$4; shift 4
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
UV="$HOME/.local/bin/uv run --offline --no-project --with yowasp-yosys"
[ -x "$ROOT/.venv/bin/yowasp-yosys" ] && UV="env PATH=$ROOT/.venv/bin:/opt/homebrew/bin:$PATH"
export PATH=/opt/homebrew/bin:$PATH
mkdir -p logs work
log=logs/${name}_${mode}.log
t0=$(date +%s)
{
  echo "check: $name  mode: $mode  depth: $depth  top: $top"
  echo "files: $*"
  $UV yowasp-yosys -q -p "read_verilog -formal -DFORMAL -DSIM ${DEFS--DCG_AS_ENABLE} -I$ROOT/src -I. -Iwork $* ; prep -top $top ; ${PASSES:-async2sync ; dffunmap} ; write_smt2 -wires work/${name}_${mode}.smt2" 2>&1
  case $mode in
    bmc)   $UV yowasp-yosys-smtbmc -s z3 --presat -t $depth --dump-vcd work/${name}_bmc.vcd work/${name}_${mode}.smt2 2>&1 ;;
    prove) $UV yowasp-yosys-smtbmc -s z3 --presat -i -t $depth --dump-vcd work/${name}_ind.vcd work/${name}_${mode}.smt2 2>&1 ;;
    cover) $UV yowasp-yosys-smtbmc -s z3 -c -t $depth --dump-vcd work/${name}_cov.vcd work/${name}_${mode}.smt2 2>&1 ;;
  esac
  echo "exit: $?"
} > $log 2>&1
t1=$(date +%s)
echo "time: $((t1 - t0)) s" >> $log
perl -pi -e "s|\Q$ROOT\E|.|g" $log
status=$(grep -E "Status: (PASSED|FAILED)|status.*(PASSED|FAILED)" $log | tail -1)
echo "$name $mode depth=$depth -> ${status:-see $log} ($((t1 - t0)) s)"
