"""Bootstrap design check for the two verdict ratios, plus a calendar-causal bank protocol.

    cd research && .venv/bin/python residual/verify_leakage/boot_check.py

S0.1's bootstrap resamples 64-tick blocks independently within each market (strata = market id). That treats the
markets of one tape as independent at the same time, and 64 ticks (85 min) may be short for crunch regimes. Here:
  - july-holdout: time blocks resampled JOINTLY across the 3 markets (cross-market dependence kept), non-overlapping
    and circular moving blocks, block lengths 64 .. 1024 ticks;
  - bank P2post: carry over the calendar-disjoint episodes whose windows start after july-holdout ends, i.e. strictly
    causal in calendar time (train -> holdout -> later episodes), with S0.1's and an episode-level bootstrap.
"""
from __future__ import annotations

import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vl_common import (C, MT, bank_meta, champions, cluster_boot, copy_ctx, ep_losses, fmt, mkdata,  # noqa: E402
                       run_h1_stack)

data = C.load(("train", "hold", "bank"))
ch = champions()
r = run_h1_stack(data, ("train", "hold", "kelp", "bank") if False else ("train", "hold", "bank"), ch)


def loss_mats(c, qa, qb):
    ok = ~np.isnan(c.y)
    la = np.where(ok, MT.pinball(np.nan_to_num(c.y), MT.clamp_q(qa)), 0.0).sum(1)
    lb = np.where(ok, MT.pinball(np.nan_to_num(c.y), MT.clamp_q(qb)), 0.0).sum(1)
    return la, lb  # per commit tick, summed over markets


def joint_boot(la, lb, b, moving, B=2000, seed=7):
    rng = np.random.default_rng(seed)
    K = len(la)
    if moving:
        ca, cb = np.concatenate([la, la[:b]]), np.concatenate([lb, lb[:b]])
        Sa = np.array([ca[s:s + b].sum() for s in range(K)])
        Sb = np.array([cb[s:s + b].sum() for s in range(K)])
        nb = int(np.ceil(K / b))
        rs = np.empty(B)
        for i in range(B):
            ix = rng.integers(0, K, nb)
            rs[i] = Sa[ix].sum() / Sb[ix].sum()
    else:
        nb = K // b
        Sa = la[: nb * b].reshape(nb, b).sum(1)
        Sb = lb[: nb * b].reshape(nb, b).sum(1)
        rs = np.empty(B)
        for i in range(B):
            ix = rng.integers(0, nb, nb)
            rs[i] = Sa[ix].sum() / Sb[ix].sum()
    lo, hi = np.percentile(rs, [2.5, 97.5])
    return {"ratio": float(la.sum() / lb.sum()), "lo": float(lo), "hi": float(hi)}


c = data.sets["hold"][0]
for nm, qb in (("H1/CP*", c.cp), ("H1/CPw", c.cpw)):
    la, lb = loss_mats(c, r["H1"]["hold"]["q"][0], qb)
    print(f"july-holdout {nm}: S0.1 bootstrap {fmt(MT.ratio_ci([c], [r['H1']['hold']['q'][0]], [qb]))}")
    for b in (64, 128, 256, 512, 1024):
        print(f"   joint-market blocks of {b:>4} ticks: non-overlapping {fmt(joint_boot(la, lb, b, False))}"
              f" | moving {fmt(joint_boot(la, lb, b, True))}", flush=True)

# bank P2post: strictly causal in calendar time
rows = bank_meta()
HOLD_END = int(c.tf.t[-1])
keep, end = [], -1
for i, rw in enumerate(rows):
    if rw["from"] <= HOLD_END or rw["hw"]:
        continue
    if rw["from"] >= end:
        keep.append(i)
        end = rw["to"]
bank = [copy_ctx(data.sets["bank"][i]) for i in keep]
sets = {"train": [copy_ctx(x) for x in data.sets["train"]], "hold": [copy_ctx(x) for x in data.sets["hold"]], "bank": bank}
C.run_cp(sets)
d = mkdata(data, sets)
r2 = run_h1_stack(d, ("train", "hold", "bank"), ch)
q = r2["H1"]["bank"]["q"]
for nm, qb in (("H1/CP*", [x.cp for x in bank]), ("H1/CPw", [x.cpw for x in bank]), ("CPw/CP*", None)):
    qa = q if qb is not None else [x.cpw for x in bank]
    qb = qb if qb is not None else [x.cp for x in bank]
    la, lb = ep_losses(bank, qa, qb)
    print(f"bank P2post (n={len(bank)} calendar-disjoint episodes after july-holdout, carry): {nm} "
          f"S0.1 {fmt(MT.ratio_ci(bank, qa, qb))} | episode bootstrap {fmt(cluster_boot(la, lb, np.arange(len(bank))))}",
          flush=True)
