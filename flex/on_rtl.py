#!/usr/bin/env python3
"""Run flex cases on the RTL, several at once: python3 flex/on_rtl.py [-j 6] probe roles [probe:swim ...]"""
import argparse, os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
OUT = os.path.join(HERE, "..", "runs", "flex")
VENV = os.path.join(HERE, "..", ".venv", "bin")
ap = argparse.ArgumentParser()
ap.add_argument("what", nargs="+")
ap.add_argument("-j", type=int, default=6)
a = ap.parse_args()
os.makedirs(OUT, exist_ok=True)
env = dict(os.environ, PATH=os.path.abspath(VENV) + ":" + os.environ["PATH"], VENV=os.path.abspath(VENV + "/.."))
cmd = ["make", "-s", "sim", "SIM_BUILD=" + os.path.join(OUT, "build")]
cases = []
for w in a.what:
    m = __import__(w.split(":")[0])
    cases += [w] if ":" in w else ["%s:%s" % (w, f.__name__) for f in m.CASES]


def run(c):
    n = c.replace(":", "_")
    r = subprocess.run(cmd + ["CASE=" + c, "COCOTB_RESULTS_FILE=" + os.path.join(OUT, n + ".xml")], cwd=os.path.join(HERE, "rtl"),
                       env=dict(env, CASE=c), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout
    open(os.path.join(OUT, n + ".log"), "w").write(r)
    m = re.search(r"FLEX (.*)", r)
    print("%-5s %s" % ("pass" if "PASS=1 FAIL=0" in r else "FAIL", m.group(1)[:220] if m else c + ": no result, see " + n + ".log"), flush=True)
    return "PASS=1 FAIL=0" in r


subprocess.run(["rm", "-rf", os.path.join(OUT, "build")])
ok = [run(cases[0])]                                  # compiles; the others share the build
with ThreadPoolExecutor(a.j) as p:
    ok += list(p.map(run, cases[1:]))
print("%d of %d pass on the RTL" % (sum(ok), len(ok)))
sys.exit(0 if all(ok) else 1)
