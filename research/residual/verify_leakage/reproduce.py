"""Recompute the champion's numbers from research/residual code, without the champion_runs.pkl cache.

    cd research && .venv/bin/python residual/verify_leakage/reproduce.py
"""
from __future__ import annotations

import os
import pickle
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vl_common import C, MT, champions, fmt, run_h1_stack  # noqa: E402

t0 = time.time()
data = C.load(C.SETS)
ch = champions()
print({k: v.name for k, v in ch.items()}, f"[{time.time()-t0:.0f}s]", flush=True)
r = run_h1_stack(data, C.SETS, ch)
print(f"fresh runs done [{time.time()-t0:.0f}s]", flush=True)
cache = pickle.load(open(os.path.join(C.CACHE, "champion_runs.pkl"), "rb"))["runs"]
for fam in ("D0E", "D0L", "H1"):
    for s in C.SETS:
        d = max(float(np.abs(a - b).max()) for a, b in zip(r[fam][s]["q"], cache[fam][s]["q"]))
        print(f"cache vs fresh {fam} {s}: max|dq| = {d:.3g}")
for s in C.SETS:
    ctxs = data.sets[s]
    q = r["H1"][s]["q"]
    print(s, "H1/CP*", fmt(MT.ratio_ci(ctxs, q, [c.cp for c in ctxs])), "| H1/CPw", fmt(MT.ratio_ci(ctxs, q, [c.cpw for c in ctxs])),
          "| CPw/CP*", fmt(MT.ratio_ci(ctxs, [c.cpw for c in ctxs], [c.cp for c in ctxs])), flush=True)
print(f"done [{time.time()-t0:.0f}s]")

# the July/KelpDAO reservoir states S0.1b read from research/cache (unversioned names) vs a fresh HEAD-code run
from vl_common import HEAD_MODE, RESEARCH  # noqa: E402
if HEAD_MODE:
    for s in ("train", "hold", "kelp"):
        c = data.sets[s][0]
        p = os.path.join(RESEARCH, "cache", f"X_main_{data.res.seed[2:10]}_s{C.LEAK}_{c.tf.name}.npy")
        if os.path.exists(p):
            print(f"X {c.tf.name}: fresh HEAD-code reservoir vs research/cache file: max|dX| = {float(np.abs(np.load(p) - c.X).max()):.3g}")
