#!/usr/bin/env python3
"""Do the protocol checks notice a wrong program? Each program gets single-word changes (delay, constant,
polarity, branch), and the check must fail. Changes that cannot matter are listed as survivors to read."""
import importlib, os, random, sys
from multiprocessing import get_context
from rig import run_model


def one(a):
    mod, name, k, bit = a
    c = getattr(importlib.import_module(mod), name)()
    p = c.engs[0].prog
    if k is None:
        return name, None, not c.check(run_model(c), c.peers)
    p.words[k] ^= 1 << bit
    try:
        bad = bool(c.check(run_model(c), c.peers))
    except Exception:
        bad = True
    return name, (k, bit, p.lines[k]), bad


if __name__ == "__main__":
    mod, n = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 8
    names = [f.__name__ for f in importlib.import_module(mod).CASES]
    if len(sys.argv) > 3:
        names = [x for x in names if x in sys.argv[3:]]
    rnd, jobs = random.Random(7), []
    for x in names:
        w = len(getattr(importlib.import_module(mod), x)().engs[0].prog.words)
        jobs += [(mod, x, rnd.randrange(w), rnd.choice([0, 1, 6, 8, 11, 12])) for _ in range(n)]
    with get_context("fork").Pool(8) as p:
        res = p.map(one, jobs, 1)
    tot = 0
    for x in names:
        r = [q for q in res if q[0] == x]
        tot += sum(q[2] for q in r)
        print("%-12s %d/%d noticed" % (x, sum(q[2] for q in r), len(r)), "; ".join("%d^%d %s" % (q[1][0], q[1][1], q[1][2].split(";")[0].strip()) for q in r if not q[2])[:170])
    print("total %d/%d" % (tot, len(res)))
