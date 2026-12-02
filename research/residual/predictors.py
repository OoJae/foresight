"""S0.1b predictors (VARIANTS.md): D0-ESN, D0-LIN, R1 residual-LIN, R2 residual-ESN, S1 stacked, H1 Hedge selector.

All of them run in the same strict test-then-train order as research/experiments.py: at tick k every predictor
forecasts and commits with its current state; then the commitments made at k - H, whose labels mature now, are
scored and learned from, market by market in manifest order. A forecast at tick k therefore depends only on inputs
up to k and on labels of commitments made at or before k - H (which use uHist up to k).

The float NLMS step is S0.1's (research/experiments.py: run_head) with one addition: an optional per-tick *base*
(the committed cp_q90) added to the head output, both at commit and in the NLMS step. With base = None this is the
S0.1 head, bit for bit.
"""
from __future__ import annotations

import copy
import math
from dataclasses import dataclass

import numpy as np

from common import FEATSETS, H, E, Mdl  # noqa: F401
from model import EPS, N_F, N_RES, TAU, persistence_init, pinball

WCLIP = 8.0


# ---------------------------------------------------------------------------------------------------------------------
# Specs
# ---------------------------------------------------------------------------------------------------------------------

@dataclass(frozen=True)
class Spec:
    family: str  # D0E | D0L | R1 | R2 | S1 | H1
    eta: float = 0.0
    feat: str = "full"
    gamma: float | None = None  # own ACI; None = off
    res: bool = False  # reservoir state in z (S1 option; implied by D0E and R2)
    beta: float = 0.0  # H1
    alpha: float = 0.0  # H1 fixed share
    scope: str = "market"  # H1: market | pooled

    @property
    def name(self) -> str:
        g = "off" if self.gamma is None else f"{self.gamma:g}"
        if self.family == "H1":
            return f"H1|beta={self.beta:g}|alpha={self.alpha:g}|{self.scope}|aci={g}"
        r = "|res" if (self.family == "S1" and self.res) else ""
        return f"{self.family}|eta={self.eta:g}|{self.feat}{r}|aci={g}"

    @property
    def with_x(self) -> bool:
        return self.family in ("D0E", "R2") or (self.family == "S1" and self.res)

    @property
    def residual(self) -> bool:
        return self.family in ("R1", "R2")

    @property
    def with_c(self) -> bool:
        return self.family == "S1"

    def to_dict(self) -> dict:
        return {"name": self.name, "family": self.family, "eta": self.eta, "feat": self.feat, "gamma": self.gamma,
                "res": self.with_x, "beta": self.beta, "alpha": self.alpha, "scope": self.scope}

    @staticmethod
    def from_dict(d: dict) -> "Spec":
        return Spec(d["family"], d.get("eta", 0.0), d.get("feat", "full"), d.get("gamma"),
                    bool(d.get("res", False)) if d["family"] == "S1" else False, d.get("beta", 0.0), d.get("alpha", 0.0),
                    d.get("scope", "market"))


# ---------------------------------------------------------------------------------------------------------------------
# Designs and inits
# ---------------------------------------------------------------------------------------------------------------------

def cp_feature(cp: np.ndarray, scaler) -> np.ndarray:
    """cp_q90 scaled like f1: clip((4 cp - 2 - c1) / s1, -8, 8)."""
    return np.clip((4 * cp - 2 - scaler.c[0]) / scaler.s[0], -8, 8)


def design(c, spec: Spec, scaler) -> np.ndarray:
    fs = c.fs
    drop = FEATSETS[spec.feat]
    if drop:
        fs = fs.copy()
        fs[..., drop] = 0.0
    K, M = c.y.shape
    parts = []
    if spec.with_x:
        parts.append(c.X)
    parts.append(fs)
    if spec.with_c:
        parts.append(cp_feature(c.cp, scaler)[..., None])
    parts.append(np.ones((K, M, 1)))
    return np.concatenate(parts, axis=2)


def init_weights(spec: Spec, scaler) -> np.ndarray:
    nx = N_RES if spec.with_x else 0
    if spec.family in ("D0E", "D0L"):
        return persistence_init(scaler, nx)  # q = u + 0.02 (spec init)
    if spec.residual:
        return np.zeros(nx + N_F + 1)  # q = cp_q90
    if spec.family == "S1":
        w = np.zeros(nx + N_F + 2)
        w[nx + N_F] = scaler.s[0] / 4  # weight on c (scaled cp_q90)
        w[-1] = (scaler.c[0] + 2) / 4  # so that w.z = cp_q90 exactly
        return w
    raise ValueError(spec.family)


# ---------------------------------------------------------------------------------------------------------------------
# NLMS pinball head with an optional base offset
# ---------------------------------------------------------------------------------------------------------------------

def nlms_run(Z: np.ndarray, base: np.ndarray | None, y: np.ndarray, w: np.ndarray, eta: float, freeze_bias: bool,
             h: int = H) -> tuple[np.ndarray, np.ndarray]:
    """One tape. Returns the raw forecasts (base + w.z committed at every tick) and the weights at the end."""
    K, M, _ = Z.shape
    q = np.empty((K, M))
    w = w.copy()
    for k in range(K):
        q[k] = Z[k] @ w
        if base is not None:
            q[k] += base[k]
        j = k - h
        if j >= 0 and eta > 0:
            for m in range(M):
                yy = y[j, m]
                if yy != yy:
                    continue
                z = Z[j, m]
                qq = float(w @ z) + (float(base[j, m]) if base is not None else 0.0)
                g = eta * (TAU - (1.0 if yy < qq else 0.0)) / (EPS + float(z @ z))  # as S0.1, bit for bit
                dw = g * z
                if freeze_bias:
                    dw[-1] = 0.0
                w = np.clip(w + dw, -WCLIP, WCLIP)
    return q, w


# ---------------------------------------------------------------------------------------------------------------------
# Hedge (exponentially weighted mix of quantiles) with fixed share
# ---------------------------------------------------------------------------------------------------------------------

class HedgeBook:
    """Log-weights per market id (scope 'market') or one vector for all markets (scope 'pooled')."""

    def __init__(self, n: int, scope: str):
        self.n, self.scope = n, scope
        self.lw: dict[str, np.ndarray] = {}

    def get(self, mid: str) -> np.ndarray:
        key = mid if self.scope == "market" else "*"
        return self.lw.get(key, np.zeros(self.n))

    def put(self, mid: str, v: np.ndarray) -> None:
        self.lw[mid if self.scope == "market" else "*"] = v

    def weights(self, mid: str) -> np.ndarray:
        v = self.get(mid)
        p = np.exp(v - v.max())
        return p / p.sum()


def hedge_run(Q: np.ndarray, y: np.ndarray, ids: list[str], book: HedgeBook, beta: float, alpha: float,
              learn: bool = True, h: int = H) -> tuple[np.ndarray, np.ndarray]:
    """Q: (n_experts, K, M) calibrated expert forecasts. Returns the mixed forecast (K, M) and the weights used."""
    n, K, M = Q.shape
    q = np.empty((K, M))
    P = np.empty((K, M, n))
    Qc = np.clip(Q, 0.0, 1.0)
    for k in range(K):
        for m in range(M):
            p = book.weights(ids[m])
            P[k, m] = p
            q[k, m] = float(p @ Q[:, k, m])
        j = k - h
        if learn and j >= 0:
            for m in range(M):
                yy = y[j, m]
                if yy != yy:
                    continue
                d = yy - Qc[:, j, m]
                loss = d * (TAU - (d < 0))
                v = book.get(ids[m]) - beta * loss
                if alpha > 0:
                    p = np.exp(v - v.max())
                    p = (1 - alpha) * p / p.sum() + alpha / n
                    v = np.log(p)
                else:
                    v = v - v.max()
                book.put(ids[m], v)
    return q, P


# ---------------------------------------------------------------------------------------------------------------------
# Full runs: warm-up on july-train, then july-holdout, then kelpdao; bank from the end-of-holdout state
# ---------------------------------------------------------------------------------------------------------------------

def _run_head_tapes(spec: Spec, ctxs, st: dict, freeze: bool, scaler) -> dict:
    out = {"q": [], "raw": [], "frz": []}
    for c in ctxs:
        Z = design(c, spec, scaler)
        base = c.cp if spec.residual else None
        qraw, st["w"] = nlms_run(Z, base, c.y, st["w"], spec.eta, freeze)
        out["raw"].append(qraw)
        out["q"].append(st["book"].run(c.tf.ids, qraw, c.y, H, spec.gamma) if st["book"] is not None else qraw)
        if st.get("w_frz") is not None:
            qf = Z @ st["w_frz"]
            if base is not None:
                qf = qf + base
            out["frz"].append(st["book_frz"].run(c.tf.ids, qf, c.y, H, spec.gamma) if st["book_frz"] is not None else qf)
    return out


def _run_hedge_tapes(spec: Spec, ctxs, experts: list, experts_frz: list | None, st: dict, learn: bool) -> dict:
    out = {"q": [], "raw": [], "frz": [], "P": []}
    for i, c in enumerate(ctxs):
        Q = np.stack([c.cp] + [e[i] for e in experts])
        qraw, P = hedge_run(Q, c.y, c.tf.ids, st["hb"], spec.beta, spec.alpha, learn=learn)
        out["raw"].append(qraw)
        out["P"].append(P)
        out["q"].append(st["book"].run(c.tf.ids, qraw, c.y, H, spec.gamma) if st["book"] is not None else qraw)
        if st.get("hb_frz") is not None and experts_frz is not None:
            Qf = np.stack([c.cp] + [e[i] for e in experts_frz])
            qf, _ = hedge_run(Qf, c.y, c.tf.ids, st["hb_frz"], spec.beta, spec.alpha, learn=False)
            out["frz"].append(st["book_frz"].run(c.tf.ids, qf, c.y, H, spec.gamma) if st["book_frz"] is not None else qf)
    return out


def run_variant(spec: Spec, data, sets=("train",), experts: dict | None = None) -> dict:
    """Returns {set: {"q": [...], "frz": [...], "raw": [...]}} for the requested sets, plus "w" snapshots.

    experts (H1 only): {"esn": run_variant(D0E champion), "lin": run_variant(D0L champion)} over the same sets."""
    scaler = data.scaler
    S = data.sets
    out = {}
    if spec.family == "H1":
        st = {"hb": HedgeBook(3, spec.scope), "book": E.ThetaBook() if spec.gamma is not None else None}

        def ex(s, key):
            return [experts["esn"][s][key], experts["lin"][s][key]]

        out["train"] = _run_hedge_tapes(spec, S["train"], ex("train", "q"), None, st, learn=True)
        st["hb_frz"] = copy.deepcopy(st["hb"])
        st["book_frz"] = copy.deepcopy(st["book"])
        out["w_warm"] = {k: v.tolist() for k, v in st["hb"].lw.items()}
        if not (set(sets) - {"train"}):
            return out
        out["hold"] = _run_hedge_tapes(spec, S["hold"], ex("hold", "q"), ex("hold", "frz"), st, learn=True)
        snap = copy.deepcopy(st)
        if "kelp" in sets:
            out["kelp"] = _run_hedge_tapes(spec, S["kelp"], ex("kelp", "q"), ex("kelp", "frz"), st, learn=True)
        if "bank" in sets:
            out["bank"] = _run_hedge_tapes(spec, S["bank"], ex("bank", "q"), ex("bank", "frz"), copy.deepcopy(snap),
                                           learn=True)
        return out
    st = {"w": init_weights(spec, scaler), "book": E.ThetaBook() if spec.gamma is not None else None}
    out["w_init"] = st["w"].copy()
    out["train"] = _run_head_tapes(spec, S["train"], st, freeze=False, scaler=scaler)
    st["w_frz"] = st["w"].copy()
    st["book_frz"] = copy.deepcopy(st["book"])  # FROZEN starts with the end-of-warm-up theta, which stays live
    out["w_warm"] = st["w"].copy()
    if not (set(sets) - {"train"}):
        return out
    out["hold"] = _run_head_tapes(spec, S["hold"], st, freeze=True, scaler=scaler)
    snap = copy.deepcopy(st)
    if "kelp" in sets:
        out["kelp"] = _run_head_tapes(spec, S["kelp"], st, freeze=True, scaler=scaler)
        out["w_end_kelp"] = st["w"].copy()
    if "bank" in sets:
        stb = copy.deepcopy(snap)
        out["bank"] = _run_head_tapes(spec, S["bank"], stb, freeze=True, scaler=scaler)
        out["w_end_bank"] = stb["w"].copy()
    return out


def train_loss(spec: Spec, data, experts: dict | None = None) -> tuple[float, dict]:
    r = run_variant(spec, data, ("train",), experts)
    L, n = E.loss_sum(r["train"]["q"], [c.y for c in data.sets["train"]])
    return L, r


def pinball_sum(y, q) -> float:
    ok = ~np.isnan(y)
    return float(pinball(y[ok], np.clip(q[ok], 0, 1)).sum())


def softmax(v):
    p = np.exp(v - np.max(v))
    return p / p.sum()


__all__ = ["Spec", "design", "init_weights", "nlms_run", "hedge_run", "HedgeBook", "run_variant", "train_loss",
           "cp_feature", "math"]
