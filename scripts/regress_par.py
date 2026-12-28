#!/usr/bin/env python3
"""Run the cocotb benches in parallel: every test x every seed, then every planted bug.

Same tests, seeds and pass rule as `make regress` and `make bugs`; only the scheduling differs.
Each bench is compiled once, then its runs share the compiled simulation.

    python scripts/regress_par.py [-j 8] [--out DIR] [--no-bugs] [bench ...]     e.g. 03_engine 06_system
"""
import argparse, glob, os, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
ap = argparse.ArgumentParser()
ap.add_argument("benches", nargs="*")
ap.add_argument("-j", type=int, default=8)
ap.add_argument("--out", default=os.path.join(ROOT, "runs", "regress"))
ap.add_argument("--no-bugs", action="store_true")
ap.add_argument("--only", help="regular expression: run only the tests that match")
a = ap.parse_args()
env0 = dict(os.environ, PATH=os.path.join(ROOT, ".venv", "bin") + ":" + os.environ["PATH"])


def var(d, name):
    t = open(os.path.join(d, "Makefile")).read()
    m = re.search(r"^%s[ \t]*[?:]?=[ \t]*(.*)$" % name, t, re.M)
    return m.group(1).split() if m else []


def make(d, log, test, seed, build, bug=None, target="sim"):
    os.makedirs(os.path.dirname(log), exist_ok=True)
    env = dict(env0, PEMU_TEST=test, PEMU_SEED=str(seed))
    cmd = ["make", "-s", target, "SIM_BUILD=" + build, "LOG_DIR=" + os.path.dirname(log),
           "COCOTB_RANDOM_SEED=%d" % seed, "COCOTB_RESULTS_FILE=" + log[:-4] + ".xml"]
    if bug:
        cmd.append("BUG=" + bug)
    elif target == "sim":
        cmd.append("COCOTB_TEST_FILTER=%s$$" % test)
    with open(log, "w") as f:
        subprocess.run(cmd, cwd=d, env=env, stdout=f, stderr=subprocess.STDOUT)
    return open(log, errors="replace").read()


jobs, builds = [], []
for d in sorted(glob.glob(os.path.join(ROOT, "tb", "[0-9]*"))):
    b = os.path.basename(d)
    if a.benches and b not in a.benches:
        continue
    out, sb = os.path.join(a.out, b), os.path.join(a.out, b, "build")
    builds.append((d, os.path.join(out, "build.log"), "build", 1, sb, None, sb + "/sim.vvp"))
    for t in var(d, "TESTS"):
        if a.only and not re.search(a.only, t):
            continue
        for s in var(d, "SEEDS") or ["1", "2", "3"]:
            jobs.append((b, d, os.path.join(out, "%s_s%s.log" % (t, s)), t, int(s), sb, None))
    if not a.no_bugs:
        for bug in var(d, "BUGS"):
            jobs.append((b, d, os.path.join(out, "bug_%s.log" % bug), "bug_" + bug, 1, sb + "_" + bug, bug))

t0 = time.time()
with ThreadPoolExecutor(a.j) as ex:
    list(ex.map(lambda x: make(*x), builds))

    def run(j):
        b, d, log, t, s, sb, bug = j
        txt = make(d, log, t, s, sb, bug)
        ok = "FAIL=0" in txt and "PASS=1" in txt
        if bug:
            ok = "TESTS=" in txt and "FAIL=0" not in txt        # the bench ran and something failed: caught
        return b, t, s, bug, ok, log

    # the slowest benches first, so the last seconds are not one long run
    res = list(ex.map(run, sorted(jobs, key=lambda j: j[0], reverse=True)))
bad = 0
for b in sorted({r[0] for r in res}):
    t = [r for r in res if r[0] == b and not r[3]]
    g = [r for r in res if r[0] == b and r[3]]
    print("%-14s tests %d/%d   planted bugs caught %d/%d" % (b, sum(r[4] for r in t), len(t), sum(r[4] for r in g), len(g)))
for r in res:
    if not r[4]:
        bad = 1
        print("FAILED", r[0], r[1], "seed", r[2], r[5])
print("%.0f s" % (time.time() - t0))
sys.exit(bad)
