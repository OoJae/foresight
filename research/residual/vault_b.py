"""Rough vault counterfactual (research/vault_sim.py, research/vault_run.py) with the S0.1b overall champion as arm B.

    cd research && .venv/bin/python residual/vault_b.py      # needs residual/cache/champion_runs.pkl (evaluate.py)

Run only because the pre-declared verdict rule returned EDGE (VARIANTS.md). Same simulator, rules and arms as S0.1:
A (bot), C2 (static floor), D (CP* + hand rule, PREPOSITION), B (champion, TRIM only), B-PRE (champion with
PREPOSITION). C2's and D's floors are re-tuned on july-train to B's idle (floor 0.15), as in S0.1. For context, the
same B and B-PRE rules are also run on CPw (CP* with gamma 0.0005), the simple rule that the champion does not beat
on the bank. Writes research/residual/vault_b.json.
"""
from __future__ import annotations

import json
import os
import pickle
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import common as C  # noqa: E402

import vault_run as VR  # noqa: E402  (research/ is on sys.path through common)

E = C.E


def main():
    t0 = time.time()
    data = C.load(C.SETS, with_x=False)
    obj = pickle.load(open(os.path.join(C.CACHE, "champion_runs.pkl"), "rb"))
    choice = json.load(open(os.path.join(HERE, "train_choice.json")))
    fam = choice["overall_champion"]["family"]
    run = obj["runs"][fam]
    S = data.sets
    names = {"train": ["july-train"], "hold": ["july-holdout"], "kelp": ["kelpdao"], "bank": data.bank_names}

    def arms(s, src="champion"):
        q = run[s]["q"] if src == "champion" else [c.cpw for c in S[s]]
        return {"esn": q, "hand": [c.s01["hand"] for c in S[s]]}

    tr = [c.tf for c in S["train"]]
    base = VR.run_set(tr, names["train"], arms("train"), {"B": 0.15, "C2": 0.15, "D": 0.15})
    target = base["B"]["total"]["idle_pct"]
    tuned, tuning = {"B": 0.15}, {}
    for arm in ("C2", "D"):
        best = None
        for f in VR.FLOORS:
            r = VR.run_set(tr, names["train"], arms("train"), {"B": 0.15, "C2": f, "D": f})[arm]["total"]["idle_pct"]
            tuning.setdefault(arm, []).append([f, r])
            if best is None or abs(r - target) < abs(best[1] - target):
                best = (f, r)
        tuned[arm] = best[0]
    print(f"floors {tuned}, B idle (train) {target:.2f}  [{time.time() - t0:.0f}s]", flush=True)
    res = {"champion": choice["overall_champion"]["spec"]["name"], "B_idle_train": target, "floors": tuned,
           "floor_tuning": tuning}
    jobs = [("july-train", "train", 1), ("july-holdout", "hold", 1), ("kelpdao", "kelp", 1), ("kelpdao_x5", "kelp", 5),
            ("bank-v0", "bank", 1), ("bank-v0_x5", "bank", 5)]
    for key, s, mult in jobs:
        tfs = [c.tf for c in S[s]]
        r = VR.run_set(tfs, names[s], arms(s), tuned, req_mult=mult)
        rc = VR.run_set(tfs, names[s], arms(s, "cpw"), tuned, req_mult=mult)
        r["CPw-TRIM"], r["CPw-PRE"] = rc["B"], rc["B-PRE"]
        for a in r.values():
            a["per_tape"] = None
        res[key] = r
        print(key, {a: (round(v["total"]["stuck_min"], 1), round(v["total"]["idle_pct"], 2), v["total"].get("episodes_with_stuck"))
                    for a, v in r.items()}, f"[{time.time() - t0:.0f}s]", flush=True)
    json.dump(E.strip(res), open(os.path.join(HERE, "vault_b.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
