#!/usr/bin/env bash
# Run every bench (all tests x seeds, then the planted-bug check) and write
# results/sim/summary.txt with the per-bench result table.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/results/sim"
mkdir -p "$OUT"
SUM="$OUT/summary.txt"
echo "PEMU regression  $(date '+%Y-%m-%d %H:%M')" > "$SUM"
printf "%-16s %-10s %-12s %-30s %s\n" bench runs pass coverage bugs >> "$SUM"
status=0
for d in "$ROOT"/tb/[0-9]*/; do
  b=$(basename "$d")
  ( cd "$d" && make -s regress > "$OUT/${b}_regress.txt" 2>&1 ); r1=$?
  ( cd "$d" && make -s bugs > "$OUT/${b}_bugs.txt" 2>&1 ); r2=$?
  runs=$(grep -cE "^(PASS|FAIL) " "$OUT/${b}_regress.txt")
  pass=$(grep -cE "^PASS " "$OUT/${b}_regress.txt")
  cov=$(grep -o "merged functional coverage = [^ ]*" "$OUT/${b}_regress.txt" | awk '{print $5}')
  caught=$(grep -c "CAUGHT" "$OUT/${b}_bugs.txt"); total=$(grep -cE "CAUGHT|MISSED|ERROR" "$OUT/${b}_bugs.txt")
  printf "%-16s %-10s %-12s %-30s %s\n" "$b" "$runs" "$pass" "${cov:-n/a}" "$caught/$total caught" >> "$SUM"
  [ $r1 -ne 0 ] && status=1
  [ $r2 -ne 0 ] && status=1
done
# the flexibility study: every protocol case on the RTL of the whole chip (flex/DRAW.md, flex/FINDINGS.md)
"$ROOT/.venv/bin/python" "$ROOT/flex/on_rtl.py" -j "$(getconf _NPROCESSORS_ONLN)" probe roles heldout > "$OUT/flex.txt" 2>&1 || status=1
printf "%-16s %s\n" flex "$(tail -1 "$OUT/flex.txt")" >> "$SUM"
"$ROOT/scripts/scrub_paths.sh"   # no machine-specific paths in the committed logs
cat "$SUM"
exit $status
