"""S0.1c vault counterfactual (VARIANTS.md section 6; ADDENDUM item 2). Needs cache/eval_runs.pkl (evaluate.py).

    cd research && .venv/bin/python ensemble/vault.py      # writes research/ensemble/vault.json

Arms A, E, C2, D, B, B-PRE (vault_e.py) on july-train (the tuning set), KelpDAO (forecasts from S_train; gate and
EARNED states from the pre-registered board option, and from the other option for information) and bank-clean (the
first-starting episode of each calendar cluster), at 1x and 5x withdrawals. D@0.15 (ADDENDUM) is run next to them.
"""
from __future__ import annotations

import json
import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import ens_common as C  # noqa: E402
import vault_e as VE  # noqa: E402
import vault_run as VR  # noqa: E402

E = C.E
T0 = time.time()


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


def summarize(r: dict) -> dict:
    return {a: {k: v for k, v in g.items()} for a, g in r["total"].items()}


def paired_ci(per: dict, a: str, b: str, B: int = 2000, seed: int = 7) -> dict:
    da = np.array([p["stuck_min"] for p in per[a]])
    db = np.array([p["stuck_min"] for p in per[b]])
    d = da - db
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, len(d), (B, len(d)))
    s = d[idx].sum(1)
    lo, hi = np.percentile(s, [2.5, 97.5])
    return {"diff": float(d.sum()), "lo": float(lo), "hi": float(hi), "episodes_differ": int(np.sum(d != 0))}


def winner_table(tot: dict) -> dict:
    """X beats Y iff stuck(X) < stuck(Y) and idle(X) <= idle(Y) + 0.5 pp."""
    out = {}
    for x in tot:
        for y in tot:
            if x == y:
                continue
            out[f"{x}>{y}"] = bool(tot[x]["stuck_min"] < tot[y]["stuck_min"] and tot[x]["idle_pct"] <= tot[y]["idle_pct"] + 0.5)
    return out


def main():
    ch = C.unlock_oos()
    vin = pickle.load(open(os.path.join(C.CACHE, "eval_runs.pkl"), "rb"))
    fl = ch["vault_floors"]
    floors = {"B": fl["B"], "C2": fl["C2"], "D": fl["D"]}
    floors_d15 = dict(floors, D=0.15)
    opt = ch["gate_option"]["chosen"]
    other = "a" if opt == "b" else "b"
    res = {"floors": floors, "B_idle_train": fl["B_idle_train"], "gate_option": opt, "earned_process": vin["earned_process"],
           "rules": VE.__doc__}

    def run(tfs, Ls, d, mult, fl_):
        return VE.run_set(tfs, Ls, d["q_b"], d["q_d"], d["gate_b"], d["gate_d"], d["earned_b"], fl_, req_mult=mult)

    # july-train (tuning set)
    tr = E.tape_features("july-train")
    dtr = {k: [v] for k, v in vin["train"].items()}
    r = run([tr], [2], dtr, 1, floors)
    res["july-train"] = {"total": summarize(r), "D@0.15": run([tr], [2], dtr, 1, floors_d15)["total"]["D"]}
    log("july-train", {a: (round(v["stuck_min"], 1), round(v["idle_pct"], 2)) for a, v in r["total"].items()})
    # KelpDAO
    kf = E.tape_features("kelpdao")
    for o in (opt, other):
        g = vin["kelp"][f"kelp_{o}"]
        d = {"q_b": [vin["kelp"]["q_b"]], "q_d": [vin["kelp"]["q_d"]], "gate_b": [g["gate_b"]], "gate_d": [g["gate_d"]],
             "earned_b": [g["earned_b"]]}
        for mult in (1, 5):
            key = f"kelpdao_x{mult}|board_{o}"
            r = run([kf], [2], d, mult, floors)
            res[key] = {"total": summarize(r), "winners": winner_table(r["total"]),
                        "D@0.15": run([kf], [2], d, mult, floors_d15)["total"]["D"],
                        "gate_open_share": {"B": float(np.mean(g["gate_b"])), "D": float(np.mean(g["gate_d"])),
                                            "B_earned": float(np.mean(g["earned_b"]))}}
            log(key, {a: (round(v["stuck_min"], 1), round(v["idle_pct"], 2), round(v["ext_ta_hours"], 3))
                      for a, v in r["total"].items()})
    # bank-clean, first episode of each calendar cluster
    b = vin["bank"]
    tfs = [E.tape_features(n) for n in b["names"]]
    Ls = [VR.l_index(n, tf) for n, tf in zip(b["names"], tfs)]
    for mult in (1, 5):
        key = f"bank-clean_x{mult}"
        r = run(tfs, Ls, b, mult, floors)
        rd = run(tfs, Ls, b, mult, floors_d15)
        res[key] = {"total": summarize(r), "winners": winner_table(r["total"]), "D@0.15": rd["total"]["D"],
                    "paired_ci": {f"{x}-{y}": paired_ci(r["per_tape"], x, y) for x, y in
                                  (("B", "A"), ("B", "E"), ("B", "D"), ("B", "C2"), ("B-PRE", "E"), ("B-PRE", "D"),
                                   ("B-PRE", "C2"), ("E", "A"), ("D", "A"), ("D", "E"), ("C2", "A"))},
                    "episodes": len(tfs),
                    "gate_open_share": {"B": float(np.mean(np.concatenate(b["gate_b"]))),
                                        "D": float(np.mean(np.concatenate(b["gate_d"]))),
                                        "B_earned": float(np.mean(np.concatenate(b["earned_b"])))}}
        log(key, {a: (round(v["stuck_min"], 1), round(v["idle_pct"], 2), v["tapes_with_stuck"], round(v["ext_ta_hours"], 2))
                  for a, v in r["total"].items()})
    json.dump(E.strip(res), open(os.path.join(HERE, "vault.json"), "w"), indent=1, default=float)
    log("written vault.json")


if __name__ == "__main__":
    main()
