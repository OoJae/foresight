"""Information only: the S0.1b pipeline on the CURRENT working-tree twin (research/model.py etc. as changed by the other
workflow: features v2, reservoir v2), with every cache rebuilt in a private folder (so no stale v1 reservoir state is
mixed in). Re-tunes on july-train with tune.py's grids and rules (nothing written), then evaluates the H1 champion.

    cd research && VL_HEAD=0 VL_CACHE=<private dir> .venv/bin/python residual/verify_leakage/v2_rerun.py
"""
from __future__ import annotations

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vl_common import C, E, HEAD_MODE, MT, Spec, fmt, run_variant  # noqa: E402
import tune as T  # noqa: E402

assert not HEAD_MODE
print("model.py in use:", C.Mdl.__file__, "FEATURES_VERSION", getattr(C.Mdl, "FEATURES_VERSION", None),
      "RESERVOIR_VERSION", getattr(C.Mdl, "RESERVOIR_VERSION", None), flush=True)
data = C.load(C.SETS)
ys = [c.y for c in data.sets["train"]]
runs, champs = {}, {}
for fam in ("D0E", "D0L", "H1"):
    ex = {"esn": runs["D0E"], "lin": runs["D0L"]} if fam == "H1" else None
    rows = [{"spec": s.to_dict(), "L_train": E.loss_sum(run_variant(s, data, ("train",), ex)["train"]["q"], ys)[0],
             "n_inputs": T.n_inputs(s)} for s in T.GRIDS[fam]]
    b = T.pick(rows)
    champs[fam] = Spec.from_dict(b["spec"])
    runs[fam] = run_variant(champs[fam], data, C.SETS, ex)
    print(f"v2 {fam} champion (july-train): {champs[fam].name} L {b['L_train']:.4f}", flush=True)
for s in C.SETS:
    ctxs = data.sets[s]
    q = runs["H1"][s]["q"]
    print(f"v2 {s}: H1/CP* {fmt(MT.ratio_ci(ctxs, q, [c.cp for c in ctxs]))} | H1/CPw {fmt(MT.ratio_ci(ctxs, q, [c.cpw for c in ctxs]))}"
          f" | CPw/CP* {fmt(MT.ratio_ci(ctxs, [c.cpw for c in ctxs], [c.cp for c in ctxs]))}", flush=True)
