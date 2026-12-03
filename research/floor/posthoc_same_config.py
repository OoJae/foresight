"""S0.1d ADDENDUM-2 (POST HOC, information only): the driver swap at fixed configurations.

    cd research && .venv/bin/python floor/posthoc_same_config.py      # writes research/floor/posthoc_same_config.json

Refuses to run unless VARIANTS.md, ADDENDUM.md (floor_common.unlock_oos) and ADDENDUM-2.md (posthoc_record.json) are
unchanged. Reuses evaluate.py's per-episode simulation with a reduced arm list; results.json is not touched.
"""
from __future__ import annotations

import json
import multiprocessing as mp
import os
import pickle
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import floor_common as FC  # noqa: E402

REC = json.load(open(os.path.join(HERE, "posthoc_record.json")))
assert REC["addendum2_md_sha256"] == FC.sha256(os.path.join(HERE, "ADDENDUM-2.md")), "ADDENDUM-2.md changed"

import evaluate as EV  # noqa: E402  (runs unlock_oos on import)

ARMS = ["C2", "F-ENS", "F-CPG", "F-NOW", "F-NOW@cfgF", "F-CPG@cfgN", "F-ENS@cfgN"]
PAIRS = [("F-CPG", "F-NOW@cfgF"), ("F-ENS", "F-NOW@cfgF"), ("F-CPG@cfgN", "F-NOW"), ("F-ENS@cfgN", "F-NOW"),
         ("F-CPG", "F-NOW")]


def specs() -> dict:
    ch = EV.CH["chosen"]
    sp = {FC.s_name(f): ("S", f) for f in FC.STATIC_GRID}
    sp["A"] = ("A",)
    sp["F-ENS"] = ("F", "ens", ch["F-ENS"])
    sp["F-CPG"] = ("F", "cpg", ch["F-CPG"])
    sp["F-NOW"] = ("F", "now", ch["F-NOW"])
    sp["F-NOW@cfgF"] = ("F", "now", ch["F-CPG"])
    sp["F-CPG@cfgN"] = ("F", "cpg", ch["F-NOW"])
    sp["F-ENS@cfgN"] = ("F", "ens", ch["F-NOW"])
    return sp


def main():
    fc = pickle.load(open(os.path.join(FC.CACHE, "forecasts.pkl"), "rb"))
    out = {"addendum2_md_sha256": REC["addendum2_md_sha256"], "note": "POST HOC, information only",
           "configs": {k: v[2] for k, v in specs().items() if v[0] == "F"}}
    with mp.get_context("fork").Pool(EV.WORKERS, initializer=EV._init, initargs=({"fc": fc, "specs": specs()},)) as pool:
        for s in EV.SETS[1:]:
            out[s] = {}
            for m in FC.MULTS:
                per = EV.collect(pool, s, m, len(fc[s]["names"]))
                tot = EV.summary(per)
                fs = FC.frontier_stats(FC.totals(per), ARMS)
                cell = {"totals": {a: tot[a] for a in ARMS}, "frontier_stats": fs}
                if s in EV.BANK:
                    cell["boot"] = FC.bootstrap(per, ARMS, PAIRS)
                out[s][str(m)] = cell
                EV.log(s, f"{m}x", {a: (round(tot[a]["stuck"], 1), round(tot[a]["idle"], 2), round(fs[a]["d_stuck"], 1),
                                        round(fs[a]["d_ar"], 0)) for a in ARMS})
    json.dump(FC.strip(out), open(os.path.join(HERE, "posthoc_same_config.json"), "w"), indent=1)
    EV.log("written posthoc_same_config.json")


if __name__ == "__main__":
    main()
