"""The float twin's forecasts for the v12 analyses: S0.1c's predictors (HALLA = the published ENS), re-run in S0.1c's
order with S0.1c's code, cached in research/v12/cache/twin.pkl.

    cd research && .venv/bin/python v12/twin.py      # about 2 minutes; netmarg.py and gate_onsets.py call load()

Order (S0.1c's evaluate.py, imported, not edited):
- july-train cold, frozen into S_train; july-holdout from S_train (ends in S_hold);
- KelpDAO from S_train (the on-chain order: FR-LAB's warm start is july-train);
- bank-clean and bank-causal by S0.1c's calendar-cluster protocol from S_hold (`evaluate.run_clusters`).

It stops unless HALLA and CPg equal, bit for bit, the forecasts S0.1c cached for its vault
(`research/ensemble/cache/eval_runs.pkl`: july-train, KelpDAO, the first-starting episode of every bank-clean cluster).
S0.1c's reservoir cache is redirected to research/v12/cache so that nothing is written under research/ensemble.

Cache provenance (DECLARE-3.md section 1): the pickle records the sha256 of this file and of its inputs (`PROV_INPUTS`:
S0.1c's choice, VARIANTS.md, cached vault forecasts and the code that computes the forecasts). `load()` uses the cache
only if every recorded hash equals the current file's; otherwise it rebuilds (and logs why). A cache written by an
earlier twin.py has no record and is rebuilt once. The tapes themselves are checked by `experiments.tape_features`
(manifest sha256), not here.
"""
from __future__ import annotations

import copy
import importlib.util
import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402

T0 = time.time()
OUT = os.path.join(VC.CACHE, "twin.pkl")
KEEP = ["cp1", "cp2", "cp3", "esn", "lin", "halla", "halla_raw", "P_halla", "halla_frz", "esn_frz"]
KEEP_CAUSAL = ["cp1", "halla"]
EXPERTS = ("cp1", "cp2", "cp3", "esn", "lin")  # predictors.EXPERTS order (the Hedge's)
PROV_INPUTS = ("research/ensemble/train_choice.json", "research/ensemble/VARIANTS.md",
               "research/ensemble/cache/eval_runs.pkl", "research/ensemble/ens_common.py",
               "research/ensemble/predictors.py", "research/ensemble/evaluate.py", "research/model.py",
               "research/experiments.py", "research/v12/v12_common.py")


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


def _ctxinfo(c) -> dict:
    return {"name": c.name, "y": c.y, "u": c.u, "t": c.t, "ids": list(c.ids), "meta": dict(c.meta)}


def _slim(fc: dict, keep) -> dict:
    return {k: fc[k] for k in keep if k in fc}


def _evaluate_module():
    spec = importlib.util.spec_from_file_location("ens_evaluate", os.path.join(VC.ENSEMBLE, "evaluate.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def build() -> dict:
    VC.require_unlocked()
    import ens_common as C  # noqa: E402
    import predictors as P  # noqa: E402

    C.CACHE = os.path.join(VC.CACHE, "ens_reservoir")  # S0.1c's reservoir cache, redirected
    EVAL = _evaluate_module()
    ch = C.unlock_oos()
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

    out = {"created_utc": VC.now_utc(),
           "inputs": {"ensemble/train_choice.json": VC.sha256(C.CHOICE), "ensemble/VARIANTS.md": VC.sha256(C.VARIANTS)},
           "experts": list(EXPERTS), "halla_cfg": list(cfg.halla), "floors": ch["vault_floors"]}
    for key, s, fc in (("train", "train", fc_train), ("hold", "hold", fc_hold), ("kelp", "kelp", fc_kelp)):
        out[key] = {"ctx": [_ctxinfo(S[s][0])], "fc": [_slim(fc, KEEP)], "masks": None, "groups": [0], "first": [True]}
    for key, r, keep in (("bank_clean", rc, KEEP), ("bank_causal", ru, KEEP_CAUSAL)):
        out[key] = {"ctx": [_ctxinfo(bank[i]) for i in r["order"]], "fc": [_slim(f, keep) for f in r["fc"]],
                    "masks": r["masks"], "groups": r["groups"], "first": r["first"], "n_clusters": r["n_clusters"]}

    # ---- parity with S0.1c's cached vault forecasts (bit for bit)
    vin = pickle.load(open(os.path.join(VC.ENSEMBLE, "cache", "eval_runs.pkl"), "rb"))
    bc = out["bank_clean"]
    sel = [j for j, f in enumerate(bc["first"]) if f]
    chk = {"train_halla": np.array_equal(vin["train"]["q_b"], fc_train["halla"]),
           "train_cpg": np.array_equal(vin["train"]["q_d"], fc_train["cp1"]),
           "kelp_halla": np.array_equal(vin["kelp"]["q_b"], fc_kelp["halla"]),
           "kelp_cpg": np.array_equal(vin["kelp"]["q_d"], fc_kelp["cp1"]),
           "bank_names": vin["bank"]["names"] == [bc["ctx"][j]["name"] for j in sel],
           "bank_halla": all(np.array_equal(a, bc["fc"][j]["halla"]) for a, j in zip(vin["bank"]["q_b"], sel)),
           "bank_cpg": all(np.array_equal(a, bc["fc"][j]["cp1"]) for a, j in zip(vin["bank"]["q_d"], sel)),
           "bank_groups": list(vin["bank"]["groups"]) == [bc["groups"][j] for j in sel]}
    log("parity with S0.1c eval_runs.pkl:", chk)
    if not all(chk.values()):
        raise SystemExit("twin forecasts differ from S0.1c's cached vault forecasts")
    out["parity_with_s01c"] = chk
    out["provenance"] = provenance()
    os.makedirs(VC.CACHE, exist_ok=True)
    pickle.dump(out, open(OUT, "wb"), protocol=pickle.HIGHEST_PROTOCOL)
    log("written", OUT)
    return out


def provenance() -> dict:
    """sha256 of this file and of every input in PROV_INPUTS, as they are now."""
    return {"twin.py": VC.sha256(os.path.abspath(__file__)),
            "inputs": {p: VC.sha256(os.path.join(VC.ROOT, p)) for p in PROV_INPUTS}}


def stale(obj: dict, want: dict | None = None) -> list[str]:
    """Why a cached twin may not be used (empty: it may). `want` defaults to the current provenance."""
    want = want or provenance()
    got = obj.get("provenance")
    if not got:
        return ["no provenance record (written by an earlier twin.py)"]
    why = []
    if got.get("twin.py") != want["twin.py"]:
        why.append("twin.py changed")
    for p, h in want["inputs"].items():
        if got.get("inputs", {}).get(p) != h:
            why.append(f"{p} changed")
    if not all(obj.get("parity_with_s01c", {}).values()) or not obj.get("parity_with_s01c"):
        why.append("no parity record")
    return why


def load() -> dict:
    """The cached twin if its provenance matches (DECLARE-3 section 1); otherwise rebuilt. Requires the lock."""
    VC.require_unlocked()
    if os.path.exists(OUT):
        obj = pickle.load(open(OUT, "rb"))
        why = stale(obj)
        if not why:
            return obj
        log("twin cache not used, rebuilding:", "; ".join(why))
    return build()


def main():
    VC.unlock(__file__, VC.__file__)
    build()


if __name__ == "__main__":
    main()
