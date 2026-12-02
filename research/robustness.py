"""Extra robustness runs on the core tapes (information only; nothing here feeds any choice).

    .venv/bin/python robustness.py     # writes results/seeds_extra.json and results/h_sensitivity.json

- seeds_extra: 20 more reservoir seeds (keccak256("foresight/research/seed-extra-{i}")), same hyperparameters.
- h_sensitivity: H in {8, 12, 16}, each with its own July-tuned (s, eta, gamma) from results/main.json.
"""
from __future__ import annotations

import glob
import json
import os

import model as Mdl
from experiments import (CACHE, RESULTS, Data, FeatureScaler, Reservoir, quick_ratios, run_main_sequence,
                         tape_features)


def main():
    d = Data(tape_features("july-train"), tape_features("july-holdout"), tape_features("kelpdao"), [])
    sc = FeatureScaler.fit([d.train.f])
    r = json.load(open(os.path.join(RESULTS, "main.json")))
    cfg = r["config"]
    out = {}
    for i in range(20):
        sd = "0x" + Mdl.keccak256(f"foresight/research/seed-extra-{i}".encode()).hex()
        q = quick_ratios(d, run_main_sequence(d, Reservoir.from_seed(sd), sc, cfg, tag="xs"), cfg["H"])
        out[sd] = {k: {kk: q[k][kk] for kk in ("esn/cp", "esn/lin", "esn/frz")} for k in q}
    json.dump(out, open(os.path.join(RESULTS, "seeds_extra.json"), "w"), indent=1)
    res = Reservoir.from_seed(Mdl.PROVISIONAL_SEED)
    hs = {}
    for H in (8, 12, 16):
        best = r["tuning"]["decision"][str(H)]["best"]
        c = dict(cfg, H=H, leakShift=best["s"], eta=best["eta"], gamma_model=best["gamma"])
        lin = r["tuning"]["lin"][str(H)]
        e, g = min(lin, key=lin.get).split("|")
        c["lin_eta"], c["gamma_lin"] = float(e), float(g)
        cp = r["tuning"]["cp"][str(H)]
        c["gamma_cp"] = float(min(cp, key=cp.get))
        q = quick_ratios(d, run_main_sequence(d, res, sc, c, tag="hs"), H)
        hs[H] = {k: {kk: (round(v, 3) if isinstance(v, float) else None) for kk, v in q[k].items() if kk != "L"} for k in q}
    json.dump(hs, open(os.path.join(RESULTS, "h_sensitivity.json"), "w"), indent=1)
    for f in glob.glob(os.path.join(CACHE, "X_xs_*")) + glob.glob(os.path.join(CACHE, "X_hs_*")):
        os.remove(f)
    print("wrote seeds_extra.json and h_sensitivity.json")


if __name__ == "__main__":
    main()
