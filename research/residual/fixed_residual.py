"""Fixed-point emulation of the S0.1b overall champion (H1, a Hedge mix of CP*, D0-ESN and D0-LIN) in the brain formats.

- The experts D0-ESN and D0-LIN run through research/fixed_twin.py: run_fixed (FixedBrain: Q14 state, Q12 inputs,
  Q8.24 weights, Q24 forecasts, ACI theta in Q24, round half to even). The `core` feature set is applied by zeroing
  the dagger lanes before quantization (DropScaler), which is what FR would do by writing 0 to those lanes.
- CP*: u in Q24 plus a Q24 ACI theta (gamma 0.001 in Q24).
- Hedge: per-market log-weights in Q24. exp and ln are evaluated in float and rounded to Q24 (they stand in for
  solady's expWad / lnWad, which are exact to about 1e-18, so rounding to Q24 is the binding quantization). The mix,
  the pinball losses and the fixed share are integer, with round half to even.
Labels are y in Q24. The run order is the float one: july-train (bias learns) -> july-holdout -> kelpdao, and
july-train -> july-holdout -> bank-v0.
"""
from __future__ import annotations

import math

import numpy as np

from common import E, H, Mdl  # noqa: F401
from fixed_twin import ONE_MINUS_TAU_Q, THETA_HI_Q, THETA_LO_Q, run_fixed
from model import Q24, FeatureScaler, labels, persistence_init, rhe_div, rhe_shift
from common import FEATSETS


class DropScaler(FeatureScaler):
    """FeatureScaler that also zeroes the dropped feature lanes (the event inputs use c/s of f1, f2 only)."""

    def __init__(self, base: FeatureScaler, drop: list[int]):
        super().__init__(base.c, base.s)
        self.drop = list(drop)

    def __call__(self, f):
        out = super().__call__(f)
        if self.drop:
            out = out.copy()
            out[..., self.drop] = 0.0
        return out


def _q(v: float) -> int:
    return int(round(v * Q24))


def _expq(xq: int) -> int:
    return int(round(math.exp(xq / Q24) * Q24))


def _lnq(pq: int) -> int:
    return int(round(math.log(max(pq, 1) / Q24) * Q24))


def experts_fixed(data, esn_spec, lin_spec) -> dict:
    """Fixed-point D0-ESN and D0-LIN (calibrated, Q24 -> float) on every set, in the float run order."""
    assert esn_spec.feat == lin_spec.feat, "one fixed run serves both experts only if their feature sets agree"
    sc = DropScaler(data.scaler, FEATSETS[esn_spec.feat])
    cfg = {"H": H, "leakShift": 2, "eta": esn_spec.eta, "lin_eta": lin_spec.eta, "gamma_model": esn_spec.gamma,
           "gamma_lin": lin_spec.gamma}
    w0 = persistence_init(data.scaler, Mdl.N_RES)
    v0 = persistence_init(data.scaler, 0)
    S = data.sets
    tfs_main = [c.tf for c in S["train"] + S["hold"] + S["kelp"]]
    fx = run_fixed(tfs_main, sc, data.res, cfg, w0, v0, 1, labels)
    out = {"train": {"esn": fx["esn"][:1], "lin": fx["lin"][:1]}, "hold": {"esn": fx["esn"][1:2], "lin": fx["lin"][1:2]},
           "kelp": {"esn": fx["esn"][2:3], "lin": fx["lin"][2:3]}}
    if "bank" in S:
        fb = run_fixed([c.tf for c in S["train"] + S["hold"] + S["bank"]], sc, data.res, cfg, w0, v0, 1, labels)
        out["bank"] = {"esn": fb["esn"][2:], "lin": fb["lin"][2:]}
    return out


def cp_fixed(data) -> dict:
    """CP* = u + theta in Q24, theta per market id carried in the S0.1 order."""
    g = _q(0.001)

    def run(ctxs, th):
        outs = []
        for c in ctxs:
            K, M = c.y.shape
            uq = np.round(c.tf.u * Q24).astype(np.int64)
            yq = np.where(np.isnan(c.y), -1, np.round(np.nan_to_num(c.y) * Q24)).astype(np.int64)
            t = [th.get(i, 0) for i in c.tf.ids]
            qs = np.zeros((K, M), dtype=np.int64)
            for k in range(K):
                for m in range(M):
                    qs[k, m] = int(uq[k, m]) + t[m]
                j = k - H
                if j >= 0:
                    for m in range(M):
                        if np.isnan(c.y[j, m]):
                            continue
                        miss = Q24 if int(yq[j, m]) > int(qs[j, m]) else 0
                        t[m] = max(THETA_LO_Q, min(THETA_HI_Q, t[m] + rhe_shift(g * (miss - ONE_MINUS_TAU_Q), 24)))
            for i, mid in enumerate(c.tf.ids):
                th[mid] = t[i]
            outs.append(qs)
        return outs

    S = data.sets
    th = {}
    out = {"train": run(S["train"], th), "hold": run(S["hold"], th)}
    after_hold = dict(th)
    out["kelp"] = run(S["kelp"], th)
    if "bank" in S:
        out["bank"] = run(S["bank"], dict(after_hold))
    return out


def hedge_fixed(Qs: list[np.ndarray], ctxs, books: dict, beta: float, alpha: float, scope: str) -> list[np.ndarray]:
    """Qs[i]: (3, K, M) int Q24 expert forecasts for tape i. Returns float forecasts (Q24 / 2^24)."""
    aq = _q(alpha)
    n = 3
    bq = int(beta)
    assert bq == beta, "integer beta keeps the log-weight update exact"
    outs = []
    for Q, c in zip(Qs, ctxs):
        _, K, M = Q.shape
        yq = np.where(np.isnan(c.y), -1, np.round(np.nan_to_num(c.y) * Q24)).astype(np.int64)
        q = np.zeros((K, M))
        Qc = np.clip(Q, 0, Q24)
        for k in range(K):
            for m in range(M):
                key = c.tf.ids[m] if scope == "market" else "*"
                lw = books.get(key, [0] * n)
                mx = max(lw)
                e = [_expq(v - mx) for v in lw]
                s = sum(e)
                p = [rhe_div(v * Q24, s) for v in e]
                q[k, m] = rhe_shift(sum(pi * int(Q[i, k, m]) for i, pi in enumerate(p)), 24) / Q24
            j = k - H
            if j >= 0:
                for m in range(M):
                    if np.isnan(c.y[j, m]):
                        continue
                    key = c.tf.ids[m] if scope == "market" else "*"
                    lw = list(books.get(key, [0] * n))
                    yy = int(yq[j, m])
                    for i in range(n):
                        d = yy - int(Qc[i, j, m])
                        rho = rhe_div(9 * d, 10) if d >= 0 else rhe_div(-d, 10)
                        lw[i] -= bq * rho
                    mx = max(lw)
                    if aq > 0:
                        e = [_expq(v - mx) for v in lw]
                        s = sum(e)
                        p = [rhe_div(v * Q24, s) for v in e]
                        p = [rhe_shift((Q24 - aq) * pi, 24) + rhe_div(aq, n) for pi in p]
                        lw = [_lnq(pi) for pi in p]
                    else:
                        lw = [v - mx for v in lw]
                    books[key] = lw
        outs.append(q)
    return outs


def run_fixed_h1(data, spec, esn_spec, lin_spec) -> dict:
    """Fixed-point H1 forecasts on every set (float arrays), plus the fixed experts and CP*."""
    ex = experts_fixed(data, esn_spec, lin_spec)
    cp = cp_fixed(data)
    S = data.sets

    def stack(s):
        return [np.stack([cp[s][i], np.round(ex[s]["esn"][i] * Q24).astype(np.int64),
                          np.round(ex[s]["lin"][i] * Q24).astype(np.int64)]) for i in range(len(S[s]))]

    books: dict = {}
    out = {"train": hedge_fixed(stack("train"), S["train"], books, spec.beta, spec.alpha, spec.scope)}
    out["hold"] = hedge_fixed(stack("hold"), S["hold"], books, spec.beta, spec.alpha, spec.scope)
    after_hold = {k: list(v) for k, v in books.items()}
    out["kelp"] = hedge_fixed(stack("kelp"), S["kelp"], books, spec.beta, spec.alpha, spec.scope)
    if "bank" in S:
        out["bank"] = hedge_fixed(stack("bank"), S["bank"], after_hold, spec.beta, spec.alpha, spec.scope)
    if spec.gamma is not None:
        raise NotImplementedError("H1 with its own ACI: not the train-chosen champion")
    return {"h1": out, "experts": ex, "cp": {s: [v / Q24 for v in cp[s]] for s in cp}}
