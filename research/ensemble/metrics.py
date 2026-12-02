"""L90 ratios with CIs, coverage and Hedge-weight summaries.

- Block bootstrap (S0.1): blocks of 64 commit ticks per market, strata = market id, 2,000 resamples, numpy seed 7
  (experiments.unit_losses / boot_ratio). Used for july-train, july-holdout, KelpDAO and the old bank protocol.
- Cluster bootstrap (bank-clean, bank-causal): resample calendar clusters (connected components of overlapping
  episode windows) with replacement, 2,000 resamples, seed 7; the ratio is sum(L_a) / sum(L_b) over the resampled
  clusters' scored (fresh) labels.
"""
from __future__ import annotations

import numpy as np

from ens_common import E, pinball


def masked_y(ctxs, masks):
    if masks is None:
        return [c.y for c in ctxs]
    return [np.where(m, c.y, np.nan) if m is not None else c.y for c, m in zip(ctxs, masks)]


def L(ys, qs) -> tuple[float, int]:
    return E.loss_sum(qs, ys)


def ratio_block(ctxs, ys, qa, qb) -> dict:
    return E.boot_ratio(E.unit_losses([c.tf for c in ctxs], ys, qa, qb))


def tape_losses(ys, qa, qb):
    la, lb = [], []
    for y, a, b in zip(ys, qa, qb):
        ok = ~np.isnan(y)
        la.append(float(pinball(y[ok], np.clip(a[ok], 0, 1)).sum()))
        lb.append(float(pinball(y[ok], np.clip(b[ok], 0, 1)).sum()))
    return np.array(la), np.array(lb)


def ratio_cluster(ys, qa, qb, groups, B: int = 2000, seed: int = 7) -> dict:
    la, lb = tape_losses(ys, qa, qb)
    g = np.asarray(groups)
    u = np.unique(g)
    A = np.array([la[g == x].sum() for x in u])
    Bb = np.array([lb[g == x].sum() for x in u])
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, len(u), (B, len(u)))
    rs = A[idx].sum(1) / Bb[idx].sum(1)
    lo, hi = np.percentile(rs, [2.5, 97.5])
    return {"ratio": float(A.sum() / Bb.sum()), "lo": float(lo), "hi": float(hi), "p_ratio_lt_1": float(np.mean(rs < 1)),
            "clusters": int(len(u))}


def coverage(ctxs, ys, qs, min_n: int = 200) -> dict:
    acc = {"all": [0, 0], "u>=0.95": [0, 0], "u<0.95": [0, 0], "large_flow": [0, 0]}
    pm = {}
    for c, y, q in zip(ctxs, ys, qs):
        ok = ~np.isnan(y)
        cv = (y <= np.clip(q, 0, 1)) & ok
        for key, msk in (("all", ok), ("u>=0.95", ok & (c.u >= 0.95)), ("u<0.95", ok & (c.u < 0.95)),
                         ("large_flow", ok & c.big)):
            acc[key][0] += int(cv[msk].sum())
            acc[key][1] += int(msk.sum())
        for m, mid in enumerate(c.ids):
            a = pm.setdefault(mid, [0, 0])
            a[0] += int(cv[:, m].sum())
            a[1] += int(ok[:, m].sum())
    out = {k: {"cov": v[0] / v[1] if v[1] else None, "n": v[1]} for k, v in acc.items()}
    per = {mid: v[0] / v[1] for mid, v in pm.items() if v[1] >= min_n}
    out["per_market_min"] = min(per.values()) if per else None
    out["per_market_max"] = max(per.values()) if per else None
    out["per_market_n"] = len(per)
    return out


def weight_summary(Ps: list, ys=None, idx=(3, 4)) -> dict:
    """Hedge weights P (K, M, n) per tape: the weight on the learned experts (ESN = 3, LIN = 4) over all market-ticks."""
    w = np.concatenate([P[..., list(idx)].sum(-1).ravel() for P in Ps]) if Ps else np.array([])
    we = np.concatenate([P[..., idx[0]].ravel() for P in Ps]) if Ps else np.array([])
    wl = np.concatenate([P[..., idx[1]].ravel() for P in Ps]) if Ps else np.array([])
    wc = [np.concatenate([P[..., i].ravel() for P in Ps]) for i in range(3)] if Ps else []
    if not len(w):
        return {}
    uni = len(idx) / Ps[0].shape[-1]
    return {"n": int(len(w)), "uniform_share": uni,
            "net_mean": float(w.mean()), "net_p05": float(np.percentile(w, 5)), "net_p50": float(np.median(w)),
            "net_p95": float(np.percentile(w, 95)), "net_max": float(w.max()),
            "share_net_above_uniform": float(np.mean(w > uni)), "share_net_above_0.6": float(np.mean(w > 0.6)),
            "esn_mean": float(we.mean()), "lin_mean": float(wl.mean()), "esn_max": float(we.max()), "lin_max": float(wl.max()),
            "cp_means": [float(x.mean()) for x in wc]}
