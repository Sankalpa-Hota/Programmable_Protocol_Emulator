#!/usr/bin/env bash
# Every UVM bench: on RTL (all tests x seeds, then the planted bugs) and on gates (all tests x seeds).
# Writes results/uvm/<bench>/{regress,bugs,coverage_merged,code_coverage}.txt and results/gls/<bench>/
# {regress,coverage_merged}.txt. Needs Verilator 5 with coroutine support and the repo's .venv.
# usage: scripts/uvm_all.sh [rtl|gates|bugs ...]      (default: all three)
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/uvm"
J="$(getconf _NPROCESSORS_ONLN)"
BENCHES="01_fifo 02_sync 03_host_spi 04_imem_cg 05_engine 06_chip 07_system"
WHAT="${*:-rtl gates bugs}"
status=0
var() { make -s -C "$1" "print-$2"; }

run_view() {  # run_view <make arguments> <log folder> <results folder>
  local b t s l
  for b in $BENCHES; do
    rm -f "$b/$2"/*_s[0-9].log "$b/$2"/*.cov.dat
    make -s -C "$b" build $1 || { echo "BUILD FAILED $b $1"; status=1; }
  done
  # the random tests of the engine run with 8 seeds, every other test with the seeds of its bench
  for b in $BENCHES; do
    for t in $(var "$b" TESTS); do
      s="$(var "$b" SEEDS)"
      case "$b/$t" in 05_engine/test_random|05_engine/test_sv_random) s="1 2 3 4 5 6 7 8";; esac
      for l in $s; do echo "$b $t $l"; done
    done
  done | xargs -P "$J" -L 1 sh -c 'make -s -C $0 run TEST=$1 SEED=$2 '"$1" > /dev/null 2>&1
  for b in $BENCHES; do
    mkdir -p "$ROOT/results/$3/$b"
    for l in "$b/$2"/*_s[0-9].log; do ( cd "$b" && ../common/check_log.sh "$2/$(basename "$l")" ); done > "$ROOT/results/$3/$b/regress.txt"
    python3 common/merge_coverage.py "$b/$2" > /dev/null
    cp "$b/$2/coverage_merged.txt" "$ROOT/results/$3/$b/"
    if ls "$b/$2"/*.cov.dat > /dev/null 2>&1; then
      python3 common/code_coverage.py "$b/$2" "$ROOT" > /dev/null
      cp "$b/$2/code_coverage.txt" "$ROOT/results/$3/$b/"
    fi
    printf "%-6s %-12s %4s runs %4s pass   %s\n" "$3" "$b" "$(wc -l < "$ROOT/results/$3/$b/regress.txt" | tr -d ' ')" \
      "$(grep -c '^PASS' "$ROOT/results/$3/$b/regress.txt")" "$(head -1 "$b/$2/coverage_merged.txt")"
    grep -q '^FAIL' "$ROOT/results/$3/$b/regress.txt" && { grep '^FAIL' "$ROOT/results/$3/$b/regress.txt"; status=1; }
  done
}

for w in $WHAT; do
  case $w in
    rtl)   run_view "" logs uvm;;
    gates) run_view "GL=1" logs_gl gls;;
    bugs)
      for b in $BENCHES; do echo "$b"; done | xargs -P "${BUG_BENCHES:-4}" -I{} sh -c 'mkdir -p {}/logs; make -s -C {} bugs > /dev/null 2>&1'
      for b in $BENCHES; do
        mkdir -p "$ROOT/results/uvm/$b"; cp "$b/logs/bugs.txt" "$ROOT/results/uvm/$b/"
        printf "bugs   %-12s %s caught, %s missed\n" "$b" "$(grep -c CAUGHT "$b/logs/bugs.txt")" "$(grep -cE 'MISSED|FAILED' "$b/logs/bugs.txt")"
        grep -E 'MISSED|FAILED' "$b/logs/bugs.txt" && status=1
      done;;
  esac
done
exit $status
