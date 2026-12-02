"""Independent re-run of the S0.1b headline numbers (reviewer scratch; writes only under verify_stats/).

    cd research && PYTHONDONTWRITEBYTECODE=1 .venv/bin/python -W ignore residual/verify_stats/v1_reproduce.py

1. Re-runs the train-chosen D0E, D0L and H1 champions from scratch with the current code.
2. Checks the forecasts against residual/cache/champion_runs.pkl (read only).
3. Recomputes Model/CP*, Model/CPw, CPw/CP* with S0.1's bootstrap (experiments.boot_ratio).
Saves the forecasts to verify_stats/cache/fc.pkl for the other scratch scripts.
"""
from __future__ import annotations

import json
import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, RES)

import common as C  # noqa: E402
import metrics as MT  # noqa: E402
from predictors import Spec, run_variant  # noqa: E402

E = C.E
OUT = os.path.join(HERE, "cache")
os.makedirs(OUT, exist_ok=True)


def main():
    t0 = time.time()
    choice = json.load(open(os.path.join(RES, "train_choice.json")))
    ch = {f: Spec.from_dict(choice["family_champions"][f]["spec"]) for f in ("D0E", "D0L", "H1", "R1", "R2", "S1")}
    data = C.load(C.SETS)
    print("loaded", {k: len(v) for k, v in data.sets.items()}, f"{time.time() - t0:.0f}s", flush=True)
    runs = {}
    runs["D0E"] = run_variant(ch["D0E"], data, C.SETS)
    runs["D0L"] = run_variant(ch["D0L"], data, C.SETS)
    runs["H1"] = run_variant(ch["H1"], data, C.SETS, {"esn": runs["D0E"], "lin": runs["D0L"]})
    print("ran champions", f"{time.time() - t0:.0f}s", flush=True)
    # compare with the author's cached runs
    ref = pickle.load(open(os.path.join(RES, "cache", "champion_runs.pkl"), "rb"))["runs"]
    for f in ("D0E", "D0L", "H1"):
        for s in C.SETS:
            mx = max(float(np.max(np.abs(a - b))) for a, b in zip(runs[f][s]["q"], ref[f][s]["q"]))
            print(f"  {f} {s}: max |q_mine - q_author| = {mx:.3e}")
    out = {}
    for s in C.SETS:
        ctxs = data.sets[s]
        cp = [c.cp for c in ctxs]
        cpw = [c.cpw for c in ctxs]
        row = {}
        for f in ("D0E", "D0L", "H1"):
            row[f"{f}/cp"] = MT.ratio_ci(ctxs, runs[f][s]["q"], cp)
            row[f"{f}/cpw"] = MT.ratio_ci(ctxs, runs[f][s]["q"], cpw)
        row["cpw/cp"] = MT.ratio_ci(ctxs, cpw, cp)
        row["cov_H1"] = MT.coverage(ctxs, runs["H1"][s]["q"])["all"]["cov"]
        out[s] = row
        print(s, {k: (round(v["ratio"], 4), round(v["lo"], 4), round(v["hi"], 4)) for k, v in row.items() if isinstance(v, dict)},
              "covH1", round(row["cov_H1"], 4), flush=True)
    fc = {"cp": {s: [c.cp for c in data.sets[s]] for s in C.SETS},
          "cpw": {s: [c.cpw for c in data.sets[s]] for s in C.SETS},
          "y": {s: [c.y for c in data.sets[s]] for s in C.SETS},
          "u": {s: [c.tf.u for c in data.sets[s]] for s in C.SETS},
          "t": {s: [c.tf.t for c in data.sets[s]] for s in C.SETS},
          "ids": {s: [list(c.tf.ids) for c in data.sets[s]] for s in C.SETS},
          "bank_names": data.bank_names}
    for f in ("D0E", "D0L", "H1"):
        fc[f] = {s: runs[f][s]["q"] for s in C.SETS}
        fc[f + "_frz"] = {s: runs[f][s].get("frz") for s in C.SETS}
    fc["H1_P"] = {s: runs["H1"][s].get("P") for s in C.SETS}
    pickle.dump(fc, open(os.path.join(OUT, "fc.pkl"), "wb"))
    json.dump(E.strip(out), open(os.path.join(OUT, "v1_reproduce.json"), "w"), indent=1)
    print(f"done {time.time() - t0:.0f}s")


if __name__ == "__main__":
    main()
