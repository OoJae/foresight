"""Shared data for S0.1b: tapes, labels, scaled features, reservoir states and the CP* forecasts, built exactly as in
S0.1 (research/experiments.py) and reused by tune.py, evaluate.py and the tests.

Nothing here learns. CP* (gamma 0.001) and the budget-matched CP* (gamma 0.0005, "CPw") are run with S0.1's
ThetaBook over the same tape order: july-train -> july-holdout -> kelpdao, and july-train -> july-holdout -> bank-v0.
"""
from __future__ import annotations

import copy
import os
import pickle
import sys
from dataclasses import dataclass, field

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RESEARCH = os.path.abspath(os.path.join(HERE, ".."))
if RESEARCH not in sys.path:
    sys.path.insert(0, RESEARCH)

import experiments as E  # noqa: E402
import model as Mdl  # noqa: E402
from model import DAGGER, FeatureScaler, Reservoir, TapeFeatures, labels  # noqa: E402

CACHE = os.path.join(HERE, "cache")
H = 12
LEAK = 2
GAMMA_CP = 0.001
GAMMA_CPW = 0.0005
FEATSETS = {"full": [], "core": list(DAGGER)}  # feature columns set to 0
SETS = ("train", "hold", "kelp", "bank")
SET_NAMES = {"train": "july-train", "hold": "july-holdout", "kelp": "kelpdao", "bank": "bank-v0"}


@dataclass
class Ctx:
    """One tape, everything a predictor may use. Arrays are (K, M) or (K, M, d)."""
    tf: TapeFeatures
    y: np.ndarray
    fs: np.ndarray  # centred and scaled f1..f10 (July constants)
    X: np.ndarray | None  # reservoir state after the tick step (s = 2)
    cp: np.ndarray | None = None  # CP* = u + theta (gamma 0.001), committed at each tick
    cpw: np.ndarray | None = None  # CP* with gamma 0.0005
    s01: dict = field(default_factory=dict)  # S0.1 forecasts (esn, lin, frz, hand) when available


@dataclass
class Data:
    scaler: FeatureScaler
    res: Reservoir
    sets: dict  # name -> list[Ctx]
    bank_names: list


def _ctx(tf: TapeFeatures, scaler, res, with_x: bool) -> Ctx:
    X = None
    if with_x:
        X = _reservoir(tf, scaler, res)
    return Ctx(tf, labels(tf.uh, H), scaler(tf.f), X)


def _reservoir(tf, scaler, res):
    if not tf.name.startswith("bank-v0/"):
        # Versioned like experiments.reservoir_states (tag "main"): the unversioned X_main_* files in research/cache are
        # v1 reservoir states and must never be mixed with the v2 twin (verify_leakage finding).
        v = f"r{Mdl.RESERVOIR_VERSION}f{Mdl.FEATURES_VERSION}"
        p = os.path.join(E.CACHE, f"X_main_{v}_{res.seed[2:10]}_s{LEAK}_{tf.name.replace('/', '_')}.npy")
        if os.path.exists(p):
            return np.load(p)
    return Mdl.run_reservoir(tf, res, scaler, LEAK)


def run_cp(sets: dict) -> None:
    """CP* and CPw over the S0.1 order. The bank continues from the end-of-holdout theta."""
    for key, gamma, attr in (("cp", GAMMA_CP, "cp"), ("cpw", GAMMA_CPW, "cpw")):
        book = E.ThetaBook(0.0)
        for c in sets["train"]:
            setattr(c, attr, book.run(c.tf.ids, c.tf.u, c.y, H, gamma))
        for c in sets.get("hold", []):
            setattr(c, attr, book.run(c.tf.ids, c.tf.u, c.y, H, gamma))
        after_hold = copy.deepcopy(book)
        for c in sets.get("kelp", []):
            setattr(c, attr, book.run(c.tf.ids, c.tf.u, c.y, H, gamma))
        bk = copy.deepcopy(after_hold)
        for c in sets.get("bank", []):
            setattr(c, attr, bk.run(c.tf.ids, c.tf.u, c.y, H, gamma))


def attach_s01(sets: dict) -> bool:
    """Attach S0.1's forecasts from research/cache/runs.pkl (read only) and check that our CP* reproduces S0.1's."""
    p = os.path.join(E.CACHE, "runs.pkl")
    if not os.path.exists(p):
        return False
    import __main__
    if not hasattr(__main__, "ThetaBook"):
        __main__.ThetaBook = E.ThetaBook  # runs.pkl was pickled from experiments.py run as __main__
    obj = pickle.load(open(p, "rb"))
    r = obj["runs"]
    src = {"train": (r["warm"], [0]), "hold": (r["ev"], [0]), "kelp": (r["ev"], [1])}
    if r.get("bank") is not None:
        src["bank"] = (r["bank"], list(range(len(r["bank"]["cp"]))))
    for s, (run, ix) in src.items():
        if s not in sets:
            continue
        for c, i in zip(sets[s], ix):
            c.s01 = {k: run[k][i] for k in ("esn", "lin", "frz", "hand", "cp", "cpw") if k in run}
            if c.cp is not None and "cp" in c.s01:
                assert np.allclose(c.cp, c.s01["cp"], atol=1e-12), f"CP* mismatch with S0.1 on {c.tf.name}"
    return True


def load(sets=SETS, with_x: bool = True) -> Data:
    scaler = FeatureScaler.fit([E.tape_features("july-train").f])
    res = Reservoir.from_seed(Mdl.PROVISIONAL_SEED)
    names = {"train": ["july-train"], "hold": ["july-holdout"], "kelp": ["kelpdao"], "bank": E.bank_names()}
    need = set(sets) | {"train"}
    if need & {"kelp", "bank"}:
        need.add("hold")  # CP* for kelp and bank continues from the end-of-holdout theta
    out = {}
    for s in ("train", "hold", "kelp", "bank"):
        if s in need:
            out[s] = [_ctx(E.tape_features(n), scaler, res, with_x) for n in names[s]]
    run_cp(out)
    attach_s01(out)
    return Data(scaler, res, {k: v for k, v in out.items() if k in sets}, names["bank"])


def flat_losses(ctxs, qs) -> tuple[float, int]:
    return E.loss_sum(qs, [c.y for c in ctxs])
