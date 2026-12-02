"""Run the rough vault counterfactual (vault_sim.py) on the forecasts produced by experiments.py.

    .venv/bin/python vault_run.py      # needs research/cache/runs.pkl; writes research/results/vault.json
"""
from __future__ import annotations

import json
import os
import pickle

import numpy as np

import vault_sim as V
from experiments import CACHE, RESULTS, ROOT, ThetaBook, bank_names, strip, tape_features  # noqa: F401 (unpickling)

FLOORS = [round(0.01 * i, 2) for i in range(0, 41)]


def l_index(name: str, tf) -> int:
    man = json.load(open(os.path.join(ROOT, "tape", "raw", name, "manifest.json")))
    roles = [m["role"] for m in man["markets"]]
    if "L" in roles:
        return roles.index("L")
    if "E" in roles:
        return roles.index("E")
    return int(np.argmin(tf.tsa[0]))


def run_set(tfs, names, arms_q: dict, floors: dict, req_mult: float = 1.0) -> dict:
    out = {}
    V.REQ_FRAC = 0.0125 * req_mult
    for arm in ["A", "C2", "D", "B", "B-PRE"]:
        agg = {"stuck_min": 0.0, "failed_first": 0, "requests": 0, "unserved_end": 0, "idle_pct": 0.0, "withdrawable_pct": 0.0,
               "runs": 0, "failed_runs": 0, "ticks": 0}
        per = []
        for i, (tf, nm) in enumerate(zip(tfs, names)):
            L = l_index(nm, tf)
            if arm == "A":
                a = V.Arm("A", "bot")
            elif arm == "C2":
                a = V.Arm("C2", "static", floor=floors["C2"], preposition=True)
            elif arm == "D":
                a = V.Arm("D", "forecast", floor=floors["D"], preposition=True, q=arms_q["hand"][i], poke=True)
            elif arm == "B":
                a = V.Arm("B", "forecast", floor=floors["B"], preposition=False, q=arms_q["esn"][i], poke=True)
            else:
                a = V.Arm("B-PRE", "forecast", floor=floors["B"], preposition=True, q=arms_q["esn"][i], poke=True)
            r = V.simulate(tf, a, L, V.flow_triggers(tf))
            K = len(tf.t)
            per.append({"tape": nm, **r})
            for k in ("stuck_min", "failed_first", "requests", "unserved_end", "runs", "failed_runs"):
                agg[k] += r[k]
            agg["idle_pct"] += r["idle_pct"] * K
            agg["withdrawable_pct"] += r["withdrawable_pct"] * K
            agg["ticks"] += K
        agg["idle_pct"] /= agg["ticks"]
        agg["withdrawable_pct"] /= agg["ticks"]
        agg["episodes_with_stuck"] = sum(1 for p in per if p["stuck_min"] > 0)
        out[arm] = {"total": agg, "per_tape": per if len(per) > 1 else None}
    V.REQ_FRAC = 0.0125
    return out


def main():
    obj = pickle.load(open(os.path.join(CACHE, "runs.pkl"), "rb"))
    runs = obj["runs"]
    train, hold, kelp = tape_features("july-train"), tape_features("july-holdout"), tape_features("kelpdao")
    bn = bank_names()
    bank = [tape_features(n) for n in bn]
    warm, ev, br = runs["warm"], runs["ev"], runs["bank"]
    # matched idle on july-train: B's idle with floor 0.15 (TRIM only); C2 and D floors tuned to match within 0.5 pp
    q_train = {"esn": warm["esn"], "hand": warm["hand"]}
    base = run_set([train], ["july-train"], q_train, {"B": 0.15, "C2": 0.15, "D": 0.15})
    target = base["B"]["total"]["idle_pct"]
    tuned = {"B": 0.15}
    tuning = {}
    for arm in ("C2", "D"):
        best = None
        for f in FLOORS:
            r = run_set([train], ["july-train"], q_train, {"B": 0.15, "C2": f, "D": f})[arm]["total"]["idle_pct"]
            tuning.setdefault(arm, []).append([f, r])
            if best is None or abs(r - target) < abs(best[1] - target):
                best = (f, r)
        tuned[arm] = best[0]
    res = {"rules": V.__doc__, "B_idle_train": target, "floors": tuned, "floor_tuning": tuning}
    res["july-train"] = run_set([train], ["july-train"], q_train, tuned)
    res["july-holdout"] = run_set([hold], ["july-holdout"], {"esn": ev["esn"][:1], "hand": ev["hand"][:1]}, tuned)
    res["kelpdao"] = run_set([kelp], ["kelpdao"], {"esn": ev["esn"][1:], "hand": ev["hand"][1:]}, tuned)
    res["kelpdao_x5"] = run_set([kelp], ["kelpdao"], {"esn": ev["esn"][1:], "hand": ev["hand"][1:]}, tuned, req_mult=5)
    if br is not None:
        res["bank-v0"] = run_set(bank, bn, {"esn": br["esn"], "hand": br["hand"]}, tuned)
        res["bank-v0_x5"] = run_set(bank, bn, {"esn": br["esn"], "hand": br["hand"]}, tuned, req_mult=5)
    json.dump(strip(res), open(os.path.join(RESULTS, "vault.json"), "w"), indent=1)
    for k in ["july-train", "july-holdout", "kelpdao", "kelpdao_x5", "bank-v0", "bank-v0_x5"]:
        if k in res:
            print(k, {a: (round(v["total"]["stuck_min"], 1), round(v["total"]["idle_pct"], 2)) for a, v in res[k].items()})
    print("floors", tuned, "B idle (train)", round(target, 2))


if __name__ == "__main__":
    main()
