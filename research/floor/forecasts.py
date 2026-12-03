"""S0.1d forecasts for every set (VARIANTS.md section 1). Writes research/floor/cache/forecasts.pkl.

    cd research && .venv/bin/python floor/forecasts.py      # about 3 minutes

Refuses to run unless floor/VARIANTS.md and floor/ADDENDUM.md still have their recorded sha256 (floor_common.unlock_oos,
which also checks S0.1c's lock). Re-runs S0.1c's predictors in S0.1c's order with S0.1c's code:
- july-train cold, frozen into S_train; july-holdout from S_train (S_hold);
- KelpDAO from S_train (on-chain order);
- bank-clean and bank-causal by ensemble/evaluate.run_clusters from S_hold.

It keeps HALLA, CPg (cp1) and ESN for the first-starting episode of each calendar cluster (the vault episodes), and
stops unless HALLA and CPg equal, bit for bit, the forecasts S0.1c cached for its vault (ensemble/cache/eval_runs.pkl).
"""
from __future__ import annotations

import copy
import importlib.util
import json
import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import floor_common as FC  # noqa: E402

FC.unlock_oos()

import ens_common as C  # noqa: E402
import predictors as P  # noqa: E402
import vault_run as VR  # noqa: E402

_spec = importlib.util.spec_from_file_location("ens_evaluate", os.path.join(FC.ENSEMBLE, "evaluate.py"))
EVAL = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(EVAL)

T0 = time.time()
KEEP = {"ens": "halla", "cpg": "cp1", "esn": "esn"}
OUT = os.path.join(FC.CACHE, "forecasts.pkl")


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


def first_of_clusters(bank, rc) -> dict:
    sel = [j for j, f in enumerate(rc["first"]) if f]
    names = [bank[rc["order"][j]].name for j in sel]
    return {"names": names, "groups": [rc["groups"][j] for j in sel],
            "drv": {k: [rc["fc"][j][v] for j in sel] for k, v in KEEP.items()},
            "L": [VR.l_index(n, bank[rc["order"][j]].tf) for n, j in zip(names, sel)],
            "n_episodes_all": len(rc["order"]), "n_clusters": rc["n_clusters"]}


def main():
    ch = json.load(open(C.CHOICE))
    cfg = P.Cfg.from_choice(ch)
    data = C.load(C.SETS)
    S = data.sets
    log(f"loaded: bank episodes {len(S['bank'])}")
    st = P.init_state(cfg, data.scaler)
    fc_train = P.run_tape(S["train"][0], st)
    P.freeze(st)
    S_train = copy.deepcopy(st)
    fc_hold = P.run_tape(S["hold"][0], st)
    S_hold = copy.deepcopy(st)
    fc_kelp = P.run_tape(S["kelp"][0], copy.deepcopy(S_train))
    log("july and KelpDAO runs done")
    bank = S["bank"]
    tr_from, ho_to = S["train"][0].meta["from"], S["hold"][0].meta["to"]
    metas = [c.meta for c in bank]
    clean_idx = [i for i, m in enumerate(metas) if m["to"] < tr_from or m["from"] > ho_to]
    causal_idx = [i for i in clean_idx if metas[i]["from"] > ho_to]
    rc = EVAL.run_clusters(bank, clean_idx, copy.deepcopy(S_hold))
    log(f"bank-clean done: {len(clean_idx)} episodes, {rc['n_clusters']} clusters")
    ru = EVAL.run_clusters(bank, causal_idx, copy.deepcopy(S_hold))
    log(f"bank-causal done: {len(causal_idx)} episodes, {ru['n_clusters']} clusters")

    out = {"variants_md_sha256": FC.sha256(FC.VARIANTS), "ensemble_choice_sha256": FC.sha256(C.CHOICE)}
    for key, name, fc in (("july-train", "july-train", fc_train), ("july-holdout", "july-holdout", fc_hold),
                          ("kelpdao", "kelpdao", fc_kelp)):
        c = S[{"july-train": "train", "july-holdout": "hold", "kelpdao": "kelp"}[key]][0]
        out[key] = {"names": [name], "groups": [0], "drv": {k: [fc[v]] for k, v in KEEP.items()},
                    "L": [VR.l_index(name, c.tf)], "n_episodes_all": 1, "n_clusters": 1}
    out["bank-clean"] = first_of_clusters(bank, rc)
    out["bank-causal"] = first_of_clusters(bank, ru)

    # ---- parity with S0.1c's cached vault forecasts (bit for bit)
    vin = pickle.load(open(os.path.join(C.CACHE, "eval_runs.pkl"), "rb"))
    chk = {"train_halla": np.array_equal(vin["train"]["q_b"], fc_train["halla"]),
           "train_cpg": np.array_equal(vin["train"]["q_d"], fc_train["cp1"]),
           "kelp_halla": np.array_equal(vin["kelp"]["q_b"], fc_kelp["halla"]),
           "kelp_cpg": np.array_equal(vin["kelp"]["q_d"], fc_kelp["cp1"]),
           "bank_names": vin["bank"]["names"] == out["bank-clean"]["names"],
           "bank_halla": all(np.array_equal(a, b) for a, b in zip(vin["bank"]["q_b"], out["bank-clean"]["drv"]["ens"])),
           "bank_cpg": all(np.array_equal(a, b) for a, b in zip(vin["bank"]["q_d"], out["bank-clean"]["drv"]["cpg"])),
           "bank_groups": list(vin["bank"]["groups"]) == list(out["bank-clean"]["groups"])}
    log("parity with S0.1c eval_runs.pkl:", chk)
    if not all(chk.values()):
        raise SystemExit("forecasts differ from S0.1c's cached vault forecasts")
    out["parity_with_s01c"] = chk
    causal_names = set(out["bank-causal"]["names"])
    out["bank-causal"]["subset_of_clean_first_episodes"] = causal_names <= set(out["bank-clean"]["names"])
    log("bank-causal first episodes are a subset of bank-clean's:", out["bank-causal"]["subset_of_clean_first_episodes"],
        len(causal_names))
    os.makedirs(FC.CACHE, exist_ok=True)
    pickle.dump(out, open(OUT, "wb"))
    log("written", OUT, {k: len(v["names"]) for k, v in out.items() if isinstance(v, dict) and "names" in v})


if __name__ == "__main__":
    main()
