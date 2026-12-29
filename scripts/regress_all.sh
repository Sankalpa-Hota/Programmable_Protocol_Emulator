#!/usr/bin/env bash
# trial branch: the UVM benches on the runner
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; OUT="$ROOT/results/sim"; mkdir -p "$OUT"
curl -sL --retry 5 -o /tmp/oss.tgz https://github.com/YosysHQ/oss-cad-suite-build/releases/download/2026-12-29/oss-cad-suite-linux-x64-20261229.tgz
tar xzf /tmp/oss.tgz -C /tmp; rm /tmp/oss.tgz
export PATH="$PATH:/tmp/oss-cad-suite/bin"
sudo fallocate -l 16G /mnt/swap2 && sudo chmod 600 /mnt/swap2 && sudo mkswap /mnt/swap2 >/dev/null && sudo swapon /mnt/swap2; free -g; df -h / /mnt
export BUILD_JOBS=2 BUG_BENCHES=2
( while sleep 60; do echo "MEM $(free -m | awk '/Mem/{print $3}/Swap/{print $3}' | tr "\n" " ")"; done ) &
MON=$!
verilator --version; g++ --version | head -1; nproc
"$ROOT/scripts/uvm_all.sh" gates 2>&1 | tee "$OUT/uvm_console.txt"; r=${PIPESTATUS[0]}; kill $MON
"$ROOT/scripts/scrub_paths.sh"
cp -r "$ROOT/results/uvm" "$ROOT/results/gls" "$OUT/"
mkdir -p "$OUT/fail"; for b in "$ROOT"/uvm/[0-9]*; do n=$(basename $b); cp $b/build.log "$OUT/fail/$n.build.log" 2>/dev/null; for l in $(grep -LE '^UVM_ERROR : +0' $b/logs*/*_s[0-9].log 2>/dev/null | head -5); do cp $l "$OUT/fail/$n.$(basename $l)"; done; done
tar czf "$OUT/uvm_logs.tgz" -C "$ROOT/uvm" $(cd "$ROOT/uvm"; ls -d */logs)
exit $r
