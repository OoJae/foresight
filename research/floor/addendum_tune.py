"""S0.1d ADDENDUM item 1 (information only): the @C2 arms, tuned on july-train ONLY.

    cd research && .venv/bin/python floor/addendum_tune.py      # writes research/floor/addendum_choice.json

The same families, grids, objective J, tie-breaks and edge rule as tune.py, restricted to configurations whose
july-train 1x idle is at most C2's july-train idle (S(0.11) in train_choice.json) + 0.5 pp. Refuses to run unless
ADDENDUM.md still has the sha256 recorded in addendum_record.json. Loads july-train only.
"""
from __future__ import annotations

import datetime as dt
import json
import multiprocessing as mp
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import floor_common as FC  # noqa: E402
import tune as TU  # noqa: E402

OUT = os.path.join(HERE, "addendum_choice.json")
TOL = 0.5


def main():
    rec = json.load(open(FC.ADDENDUM_REC))
    assert rec["addendum_md_sha256"] == FC.sha256(FC.ADDENDUM), "ADDENDUM.md changed after it was recorded"
    ch = json.load(open(FC.CHOICE))
    assert ch["variants_md_sha256"] == FC.sha256(FC.VARIANTS), "VARIANTS.md changed"
    fr1 = ch["static_frontier_train"]["1"]
    c2_idle = fr1["idle"][fr1["f"].index(0.11)]
    cap = c2_idle + TOL
    g = TU.train_inputs()
    g["fr"] = {m: {k: np.array(v) for k, v in ch["static_frontier_train"][str(m)].items() if k != "f"} for m in FC.MULTS}
    TU.log(f"C2 train idle {c2_idle:.4f}% -> cap {cap:.4f}%")
    out = {"created_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
           "addendum_md_sha256": rec["addendum_md_sha256"], "variants_md_sha256": ch["variants_md_sha256"],
           "c2_train_idle_1x": c2_idle, "idle_cap_1x": cap, "note": "information only; july-train only"}
    fam = {}
    with mp.get_context("fork").Pool(TU.WORKERS, initializer=TU._init, initargs=(g,)) as pool:
        for d in TU.DRIVERS[:3]:
            fam[f"F-{d.upper()}@C2"] = TU.tune_family(pool, d, {k: list(v) for k, v in TU.GRID.items()}, idle_cap=cap)
        for d in TU.FW_DRIVERS:
            fam[f"FW-{d.upper()}@C2"] = TU.tune_family(pool, f"fw_{d}", {"f": list(FC.STATIC_GRID)}, idle_cap=cap)
    out["families"] = fam
    out["chosen"] = {k: v["chosen"] for k, v in fam.items()}
    json.dump(FC.strip(out), open(OUT, "w"), indent=1)
    TU.log("written", OUT, json.dumps(out["chosen"]))


if __name__ == "__main__":
    main()
