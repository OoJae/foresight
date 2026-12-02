"""Merge the vault counterfactual (vault_b.json) and the post-hoc CPw diagnostic (posthoc_cpw.json) into results.json,
and add the champion's scaled e-process against CPw (observed only, information).

    cd research && .venv/bin/python residual/finalize.py
"""
from __future__ import annotations

import json
import os
import pickle
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import common as C  # noqa: E402
import metrics as MT  # noqa: E402
from evaluate import Mdl_ons  # noqa: E402

E = C.E


def main():
    p = os.path.join(HERE, "results.json")
    R = json.load(open(p))
    for key, fn in (("vault", "vault_b.json"), ("posthoc_after_oos", "posthoc_cpw.json")):
        f = os.path.join(HERE, fn)
        if os.path.exists(f):
            R[key] = json.load(open(f))
    data = C.load(C.SETS, with_x=False)
    runs = pickle.load(open(os.path.join(C.CACHE, "champion_runs.pkl"), "rb"))["runs"]
    fam = R["choice"]["overall"]
    R["eprocess_vs_cpw"] = {"note": "information only: the champion's scaled e-process with CPw as the reference"}
    for s in C.SETS:
        ctxs = data.sets[s]
        d, den, _ = MT.delta_series(ctxs, [c.cpw for c in ctxs], runs[fam][s]["q"])
        R["eprocess_vs_cpw"][s] = Mdl_ons(MT.scaled(d, den))
        print(s, R["eprocess_vs_cpw"][s], flush=True)
    json.dump(E.strip(R), open(p, "w"), indent=1)
    print("results.json updated")


if __name__ == "__main__":
    main()
