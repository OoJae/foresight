"""Does the headline CI survive more honest dependence assumptions?

S0.1/S0.1b bootstrap: units = (market id, block of 64 commit ticks), strata = market id, resampled independently per
market. That ignores (i) cross-market dependence within a tape at the same ticks, (ii) slow state (theta, Hedge
weights) that persists far beyond 64 ticks, and (iii) on bank-v0: overlapping episode windows (the same market-hours
replayed in several episodes, with state carried forward through the replay).

Alternatives computed here on the saved forecasts (verify_stats/cache/fc.pkl from v1_reproduce.py):
  A. joint-market time blocks (all markets of a tape together), B in {64, 256, 1024} ticks, unstratified;
  B. bank: whole-episode clusters (702), unstratified;
  C. bank: time-overlap clusters (episodes whose windows overlap in calendar time, any market), unstratified;
  D. bank: only "fresh" labels, i.e. (market, tick) not inside an earlier-run window of the same market
     (removes replayed hours, whose forecasts used state learned from those same hours' outcomes).
"""
from __future__ import annotations

import json
import os
import pickle
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, RES)

import common as C  # noqa: E402
from model import clamp_q, pinball  # noqa: E402

TICK = 80
B_BOOT = 2000


def pb(y, q):
    out = np.zeros_like(y)
    ok = ~np.isnan(y)
    out[ok] = pinball(y[ok], clamp_q(q[ok]))
    return out


def boot(units_a, units_b, seed=7, B=B_BOOT):
    ua, ub = np.asarray(units_a), np.asarray(units_b)
    r = ua.sum() / ub.sum()
    rng = np.random.default_rng(seed)
    n = len(ua)
    idx = rng.integers(0, n, (B, n))
    rs = ua[idx].sum(1) / ub[idx].sum(1)
    lo, hi = np.percentile(rs, [2.5, 97.5])
    return {"ratio": float(r), "lo": float(lo), "hi": float(hi), "units": int(n)}


def time_block_units(ys, qa, qb, block, mask=None):
    A, Bv = [], []
    for i, (y, a, b) in enumerate(zip(ys, qa, qb)):
        la, lb = pb(y, a), pb(y, b)
        if mask is not None:
            la, lb = la * mask[i], lb * mask[i]
        K = len(y)
        for s in range(0, K, block):
            sa, sb = la[s:s + block].sum(), lb[s:s + block].sum()
            if sb > 0 or sa > 0:
                A.append(sa)
                Bv.append(sb)
    return A, Bv


def fresh_mask(ts, ids):
    """1 where (market, tick) is NOT inside the window of an earlier-run episode for the same market."""
    last_end = {}
    masks = []
    for t, mids in zip(ts, ids):
        m = np.ones((len(t), len(mids)))
        for j, mid in enumerate(mids):
            e = last_end.get(mid, -np.inf)
            m[:, j] = (t > e).astype(float)
        for mid in mids:
            last_end[mid] = max(last_end.get(mid, -np.inf), float(t[-1]))
        masks.append(m)
    return masks


def overlap_clusters(ts):
    iv = sorted((float(t[0]), float(t[-1]) + TICK, i) for i, t in enumerate(ts))
    lab = np.empty(len(ts), int)
    c, ce = -1, None
    for s, e, i in iv:
        if ce is None or s > ce:
            c += 1
            ce = e
        else:
            ce = max(ce, e)
        lab[i] = c
    return lab


def main():
    fc = pickle.load(open(os.path.join(HERE, "cache", "fc.pkl"), "rb"))
    out = {}
    pairs = [("H1", "cp"), ("H1", "cpw"), ("cpw", "cp")]

    def get(name, s):
        return fc[name][s]

    for s in ("hold", "bank"):
        ys = fc["y"][s]
        res = {}
        for a, b in pairs:
            row = {}
            for blk in (64, 256, 1024) if s == "hold" else (64,):
                A, Bv = time_block_units(ys, get(a, s), get(b, s), blk)
                row[f"jointblock{blk}"] = boot(A, Bv)
            if s == "bank":
                # whole episodes
                A = [pb(y, qa).sum() for y, qa in zip(ys, get(a, s))]
                Bv = [pb(y, qb).sum() for y, qb in zip(ys, get(b, s))]
                row["episode_cluster"] = boot(A, Bv)
                lab = overlap_clusters(fc["t"][s])
                Ac = np.bincount(lab, weights=A)
                Bc = np.bincount(lab, weights=Bv)
                row["overlap_cluster"] = boot(Ac, Bc)
                row["n_overlap_clusters"] = int(lab.max() + 1)
                fm = fresh_mask(fc["t"][s], fc["ids"][s])
                Af = [(pb(y, qa) * m).sum() for y, qa, m in zip(ys, get(a, s), fm)]
                Bf = [(pb(y, qb) * m).sum() for y, qb, m in zip(ys, get(b, s), fm)]
                Afc, Bfc = np.bincount(lab, weights=Af), np.bincount(lab, weights=Bf)
                row["fresh_only_overlap_cluster"] = boot(Afc, Bfc)
                Ar = [(pb(y, qa) * (1 - m)).sum() for y, qa, m in zip(ys, get(a, s), fm)]
                Br = [(pb(y, qb) * (1 - m)).sum() for y, qb, m in zip(ys, get(b, s), fm)]
                Arc, Brc = np.bincount(lab, weights=Ar), np.bincount(lab, weights=Br)
                row["replayed_only_overlap_cluster"] = boot(Arc, Brc)
                nl = sum(int((~np.isnan(y)).sum()) for y in ys)
                nf = sum(int(((~np.isnan(y)) * m).sum()) for y, m in zip(ys, fm))
                row["fresh_label_share"] = nf / nl
            res[f"{a}/{b}"] = row
            print(s, f"{a}/{b}", {k: (round(v["ratio"], 4), round(v["lo"], 4), round(v["hi"], 4), v["units"])
                                  if isinstance(v, dict) else round(v, 4) for k, v in row.items()}, flush=True)
        out[s] = res
    json.dump(out, open(os.path.join(HERE, "cache", "v3_ci_dependence.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
