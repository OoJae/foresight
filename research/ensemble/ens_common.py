"""S0.1c shared data: the v2 twin (chain reservoir and features) at the v2 july-train choice H = 8, leak shift s = 1.

Nothing here learns. It loads tapes into per-tape contexts (labels, scaled features, reservoir states, the large-flow
stratum) and holds the out-of-sample lock: tune.py may load july-train only; evaluate.py and vault.py must first call
``unlock_oos()``, which checks that the sha256 of VARIANTS.md equals the one recorded in train_choice.json.

Caches: reservoir states of the July and KelpDAO tapes go to research/ensemble/cache (file names carry
RESERVOIR_VERSION and FEATURES_VERSION); bank states are recomputed (about 30 ms per episode). Feature pickles come
from research/cache through experiments.tape_features, which checks FEATURES_VERSION and the tape sha256.
"""
from __future__ import annotations

import hashlib
import json
import os
import sys
from dataclasses import dataclass, field

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RESEARCH = os.path.abspath(os.path.join(HERE, ".."))
if RESEARCH not in sys.path:
    sys.path.insert(0, RESEARCH)

import experiments as E  # noqa: E402
import model as Mdl  # noqa: E402
from model import DAGGER, TAU, FeatureScaler, Reservoir, TapeFeatures, labels  # noqa: E402

CACHE = os.path.join(HERE, "cache")
CHOICE = os.path.join(HERE, "train_choice.json")
VARIANTS = os.path.join(HERE, "VARIANTS.md")
H = 8  # v2 july-train choice (research/results/v2/config.json)
LEAK = 1
TICK = 80
SETS = ("train", "hold", "kelp", "bank")
SET_NAMES = {"train": "july-train", "hold": "july-holdout", "kelp": "kelpdao", "bank": "bank-v0"}
CORE_DROP = list(DAGGER)  # f6, f7, f8, f10 lanes set to 0 (DECIDE-1 option B)
_OOS_UNLOCKED = False


def sha256(p: str) -> str:
    return hashlib.sha256(open(p, "rb").read()).hexdigest()


def unlock_oos() -> dict:
    """Allow non-train tapes only if VARIANTS.md is unchanged since the july-train choice was recorded."""
    global _OOS_UNLOCKED
    ch = json.load(open(CHOICE))
    got = sha256(VARIANTS)
    if ch.get("variants_md_sha256") != got:
        raise SystemExit(f"VARIANTS.md sha256 {got} != recorded {ch.get('variants_md_sha256')}: the choice is void")
    _OOS_UNLOCKED = True
    return ch


@dataclass
class Ctx:
    """One tape. Arrays are (K, M) or (K, M, d)."""
    name: str
    tf: TapeFeatures
    y: np.ndarray  # labels for commitments made at each tick (NaN where the window crosses the tape end)
    fs: np.ndarray  # centred and scaled f1..f10 (july-train constants), all ten lanes
    X: np.ndarray  # reservoir state after the tick step (s = 1)
    big: np.ndarray  # stratum: a drain of >= 25% of free liquidity at any of ticks k-3..k (as S0.1b)
    meta: dict = field(default_factory=dict)

    @property
    def ids(self):
        return self.tf.ids

    @property
    def u(self):
        return self.tf.u

    @property
    def t(self):
        return self.tf.t


def big_flow(tf: TapeFeatures) -> np.ndarray:
    fl = tf.f[..., 7]
    K = len(tf.t)
    out = np.zeros(fl.shape, bool)
    for k in range(K):
        out[k] = (fl[max(0, k - 3): k + 1] >= 0.25).any(0)
    return out


def reservoir(tf: TapeFeatures, scaler: FeatureScaler, res: Reservoir) -> np.ndarray:
    if tf.name.startswith("bank-v0/"):
        return Mdl.run_reservoir(tf, res, scaler, LEAK)
    os.makedirs(CACHE, exist_ok=True)
    v = f"r{Mdl.RESERVOIR_VERSION}f{Mdl.FEATURES_VERSION}"
    p = os.path.join(CACHE, f"X_{v}_{res.seed[2:10]}_s{LEAK}_{tf.name.replace('/', '_')}_K{len(tf.t)}.npy")
    if os.path.exists(p):
        return np.load(p)
    X = Mdl.run_reservoir(tf, res, scaler, LEAK)
    np.save(p, X)
    return X


def make_ctx(tf: TapeFeatures, scaler, res, meta=None) -> Ctx:
    return Ctx(tf.name, tf, labels(tf.uh, H), scaler(tf.f), reservoir(tf, scaler, res), big_flow(tf), meta or {})


def bank_meta() -> list[dict]:
    """Episode metadata from the manifests only (no tape data): window, onset, markets, holdout-week flag."""
    root = os.path.join(E.ROOT, "tape", "raw", "bank-v0")
    man = json.load(open(os.path.join(root, "manifest.json")))
    rows = []
    for e in sorted(man["episodes"], key=lambda e: e["onset"]):  # E.bank_names() order (onset)
        mm = json.load(open(os.path.join(root, e["episode"], "manifest.json")))
        rows.append({"name": f"bank-v0/{e['episode']}", "from": int(mm["fromTime"]), "to": int(mm["toTime"]),
                     "onset": int(e["onset"]), "ids": [m["id"] for m in mm["markets"]],
                     "roles": [m["role"] for m in mm["markets"]], "hw": bool(e["inHoldoutWeek"])})
    return rows


def tape_window(name: str) -> tuple[int, int]:
    m = json.load(open(os.path.join(E.ROOT, "tape", "raw", name, "manifest.json")))
    return int(m["fromTime"]), int(m["toTime"])


@dataclass
class Data:
    scaler: FeatureScaler
    res: Reservoir
    sets: dict  # name -> list[Ctx]


def load(sets=("train",)) -> Data:
    if set(sets) - {"train"} and not _OOS_UNLOCKED:
        raise RuntimeError("non-train tapes are locked until unlock_oos() has checked VARIANTS.md")
    scaler = FeatureScaler.fit([E.tape_features("july-train").f])
    res = Reservoir.from_seed(Mdl.PROVISIONAL_SEED)
    out = {}
    for s in sets:
        if s == "bank":
            out[s] = [make_ctx(E.tape_features(r["name"]), scaler, res, r) for r in bank_meta()]
        else:
            nm = SET_NAMES[s]
            fr, to = tape_window(nm)
            out[s] = [make_ctx(E.tape_features(nm), scaler, res, {"name": nm, "from": fr, "to": to})]
    return Data(scaler, res, out)


def loss_sum(qs, ys) -> tuple[float, int]:
    return E.loss_sum(qs, ys)


def pinball(y, q):
    d = np.asarray(y) - np.asarray(q)
    return d * (TAU - (d < 0))
