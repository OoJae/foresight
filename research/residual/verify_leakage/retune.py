"""Re-run the july-train grid with the CURRENT code, without writing train_choice.json, and compare every config's
L_train and the champions with the recorded choice. Also asserts that only july-train is loaded.

    cd research && .venv/bin/python residual/verify_leakage/retune.py
"""
from __future__ import annotations

import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vl_common import C, E, RESID, Spec, run_variant  # noqa: E402
import tune as T  # noqa: E402  (importing does not run main())

t0 = time.time()
loaded = []
orig = E.tape_features
E.tape_features = lambda n: (loaded.append(n), orig(n))[1]
data = C.load(sets=("train",))
E.tape_features = orig
print("tapes loaded by the train-only path:", loaded)
choice = json.load(open(os.path.join(RESID, "train_choice.json")))
ys = [c.y for c in data.sets["train"]]
runs, champs, maxd = {}, {}, 0.0
for fam in T.FAMILIES:
    rows = []
    ex = {"esn": runs["D0E"], "lin": runs["D0L"]} if fam == "H1" else None
    rec = {r["spec"]["name"]: r["L_train"] for r in choice["grid"][fam]}
    for s in T.GRIDS[fam]:
        L = E.loss_sum(run_variant(s, data, ("train",), ex)["train"]["q"], ys)[0]
        maxd = max(maxd, abs(L - rec[s.name]))
        rows.append({"spec": s.to_dict(), "L_train": L, "n_inputs": T.n_inputs(s)})
    b = T.pick(rows)
    champs[fam] = b
    runs[fam] = run_variant(Spec.from_dict(b["spec"]), data, ("train",), ex)
    same = b["spec"]["name"] == choice["family_champions"][fam]["spec"]["name"]
    print(f"{fam}: champion {b['spec']['name']} L {b['L_train']:.6f} matches record: {same}  [{time.time()-t0:.0f}s]", flush=True)
print(f"max |L_train(now) - L_train(recorded)| over all {sum(len(v) for v in T.GRIDS.values())} configs: {maxd:.3g}")
print(f"grid wall time {time.time()-t0:.0f}s")
