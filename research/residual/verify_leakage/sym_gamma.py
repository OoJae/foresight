"""Information only: the champion H1 with its experts' ACI step set to CP*'s (gamma 0.001) instead of 0.0005.
The gamma = 0.0005 option was added to the learners' grids after S0.1's tables had shown the gamma-0.0005 CP* (CPw)
out of sample, while the comparator CP* stayed at 0.001. If the edge over CP* vanishes with symmetric gamma, the
EDGE verdict is a product of that OOS-informed asymmetry, not of learning.

    cd research && .venv/bin/python residual/verify_leakage/sym_gamma.py
"""
from __future__ import annotations

import os
import sys
from dataclasses import replace

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vl_common import C, MT, champions, fmt, run_variant  # noqa: E402

data = C.load(C.SETS)
ch = champions()
ys = [c.y for c in data.sets["train"]]
for g in (0.0005, 0.001):
    e = run_variant(replace(ch["D0E"], gamma=g), data, C.SETS)
    l = run_variant(replace(ch["D0L"], gamma=g), data, C.SETS)
    h = run_variant(ch["H1"], data, C.SETS, {"esn": e, "lin": l})
    line = f"experts gamma {g}: train L {C.E.loss_sum(h['train']['q'], ys)[0]:.3f}"
    for s in ("train", "hold", "kelp", "bank"):
        ctxs = data.sets[s]
        line += f" | {s} H1/CP* {fmt(MT.ratio_ci(ctxs, h[s]['q'], [c.cp for c in ctxs]))}"
    print(line, flush=True)
