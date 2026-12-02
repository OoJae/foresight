"""Look-ahead tests on the FULL pipeline (CP*, CPw, D0-ESN, D0-LIN, H1 champion), on the real tapes.

    cd research && .venv/bin/python residual/verify_leakage/perturb.py

1. Within july-holdout, labels only: replace every label y[j] that matures after tick t (j > t - H) with noise
   (uHist untouched), re-run CP*/CPw and the stack from july-train; forecasts at ticks <= t must be identical.
2. Within july-holdout, labels and inputs: replace uHist, u, scaled features and reservoir states after t, rebuild
   the labels from uHist; same check.
3. Off-by-one probe: the label that matures exactly AT t (j = t - H) is perturbed; forecasts at ticks <= t must be
   unchanged and forecast t + 1 may change (it is learned from at the close of t, after q_t was committed).
4. Across bank episodes, in CALENDAR time: for overlapping pairs (A run before B, sharing markets), perturb A's labels
   and inputs at calendar times after B's first tick, run [A, B] from the end-of-holdout state, and test whether B's
   forecasts at calendar times BEFORE the perturbed region move. In a causal system they cannot.
"""
from __future__ import annotations

import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vl_common import C, bank_meta, champions, copy_ctx, mkdata, run_h1_stack  # noqa: E402
from model import labels  # noqa: E402

H = C.H
t0 = time.time()
data = C.load(("train", "hold", "bank"))
ch = champions()
print(f"loaded [{time.time()-t0:.0f}s]", flush=True)
FAMS = ("D0E", "D0L", "H1")


def stack(train, hold, bank=None):
    sets = {"train": train, "hold": hold}
    if bank is not None:
        sets["bank"] = bank
    C.run_cp(sets)
    d = mkdata(data, sets)
    return run_h1_stack(d, tuple(sets), ch), sets


tr = [copy_ctx(c) for c in data.sets["train"]]
ho = [copy_ctx(c) for c in data.sets["hold"]]
base, bsets = stack(tr, ho)
K = len(ho[0].y)
fails = 0


def check(name, pert, psets, t, later_should_move=True):
    global fails
    res = []
    for nm, a, b in [("cp", bsets["hold"][0].cp, psets["hold"][0].cp), ("cpw", bsets["hold"][0].cpw, psets["hold"][0].cpw)] + \
            [(f, base[f]["hold"]["q"][0], pert[f]["hold"]["q"][0]) for f in FAMS]:
        same = np.array_equal(a[: t + 1], b[: t + 1])
        moved = not np.array_equal(a[t + 1:], b[t + 1:])
        ok = same and (moved or not later_should_move)
        fails += (not ok)
        res.append(f"{nm}:{'ok' if ok else 'FAIL'}(<=t same={same}, >t moved={moved})")
    trs = all(np.array_equal(base[f]["train"]["q"][0], pert[f]["train"]["q"][0]) for f in FAMS)
    fails += (not trs)
    print(f"{name} t={t}: train unchanged={trs}; " + " ".join(res), flush=True)


rng = np.random.default_rng(11)
for t in (100, 2500, 5000, K - 200):
    # 1. labels only
    h2 = [copy_ctx(c) for c in data.sets["hold"]]
    y = h2[0].y
    j0 = t - H + 1
    msk = ~np.isnan(y[j0:])
    y[j0:][msk] = rng.uniform(0.3, 1.0, msk.sum())
    pert, psets = stack([copy_ctx(c) for c in data.sets["train"]], h2)
    check("labels-only", pert, psets, t)
    # 2. labels and inputs
    h3 = [copy_ctx(c) for c in data.sets["hold"]]
    c = h3[0]
    c.tf.uh = c.tf.uh.copy(); c.tf.u = c.tf.u.copy()
    c.fs = c.fs.copy(); c.X = c.X.copy()
    c.tf.uh[t + 1:] = rng.uniform(0.3, 1.0, c.tf.uh[t + 1:].shape)
    c.tf.u[t + 1:] = rng.uniform(0.3, 1.0, c.tf.u[t + 1:].shape)
    c.fs[t + 1:] = rng.normal(0, 1, c.fs[t + 1:].shape)
    c.X[t + 1:] = rng.uniform(-1, 1, c.X[t + 1:].shape)
    c.y = labels(c.tf.uh, H)
    pert, psets = stack([copy_ctx(x) for x in data.sets["train"]], h3)
    check("labels+inputs", pert, psets, t)

# 3. off-by-one probe: perturb ONLY the label maturing exactly at t (commit j = t - H)
t = 3000
h4 = [copy_ctx(c) for c in data.sets["hold"]]
h4[0].y[t - H] = 1.0 - h4[0].y[t - H] * 0.5  # a large change
pert, psets = stack([copy_ctx(c) for c in data.sets["train"]], h4)
check("only-label-maturing-at-t", pert, psets, t, later_should_move=False)
print("  forecast t+1 moved:", {f: bool(base[f]["hold"]["q"][0][t + 1].tolist() != pert[f]["hold"]["q"][0][t + 1].tolist()) for f in FAMS},
      "(allowed: that label is public at the close of t)")
print(f"within-tape look-ahead failures: {fails}", flush=True)

# 4. calendar look-ahead across bank episodes
rows = bank_meta()
names = [r["name"] for r in rows]
assert names == data.bank_names
idx = {n: i for i, n in enumerate(names)}
pairs = []
for j in range(len(rows)):
    for i in range(j):
        if rows[i]["to"] > rows[j]["from"] + 3600 and set(rows[i]["ids"]) & set(rows[j]["ids"]):
            pairs.append((i, j))
            break
print(f"pairs tested: first 6 of {len(pairs)} overlapping (A before B, >1 h overlap)")
leaks = 0
for (i, j) in pairs[:6]:
    A = copy_ctx(data.sets["bank"][i]); B = copy_ctx(data.sets["bank"][j])
    tB0 = B.tf.t[0]
    base_b, _ = stack([copy_ctx(c) for c in data.sets["train"]], [copy_ctx(c) for c in data.sets["hold"]], [A, B])
    A2 = copy_ctx(data.sets["bank"][i]); B2 = copy_ctx(data.sets["bank"][j])
    late = A2.tf.t > tB0  # A's ticks after B's first tick, in calendar time
    k0 = int(np.argmax(late))
    A2.tf.uh = A2.tf.uh.copy(); A2.tf.u = A2.tf.u.copy(); A2.fs = A2.fs.copy(); A2.X = A2.X.copy()
    A2.tf.uh[k0:] = rng.uniform(0.3, 1.0, A2.tf.uh[k0:].shape)
    A2.tf.u[k0:] = rng.uniform(0.3, 1.0, A2.tf.u[k0:].shape)
    A2.fs[k0:] = rng.normal(0, 1, A2.fs[k0:].shape)
    A2.X[k0:] = rng.uniform(-1, 1, A2.X[k0:].shape)
    A2.y = labels(A2.tf.uh, H)
    # labels committed before k0 that mature after B starts are also future information at B's start
    pert_b, _ = stack([copy_ctx(c) for c in data.sets["train"]], [copy_ctx(c) for c in data.sets["hold"]], [A2, B2])
    tA_pert = A2.tf.t[k0]
    early = B.tf.t < tA_pert  # B's ticks strictly before the first perturbed calendar time
    out = []
    # CP* and CPw
    _, s1 = None, None
    for nm, a, b in (("cp", B.cp, B2.cp), ("cpw", B.cpw, B2.cpw)):
        d = float(np.abs(a[early] - b[early]).max()) if early.any() else 0.0
        leaks += d > 0
        out.append(f"{nm} {d:.2e}")
    for f in FAMS:
        a, b = base_b[f]["bank"]["q"][1], pert_b[f]["bank"]["q"][1]
        d = float(np.abs(a[early] - b[early]).max()) if early.any() else 0.0
        leaks += d > 0
        out.append(f"{f} {d:.2e}")
    print(f"  {names[i]} -> {names[j]}: overlap {(rows[i]['to']-rows[j]['from'])/3600:.1f} h; B ticks before the perturbed "
          f"time: {int(early.sum())}; max|dq| on those ticks: " + ", ".join(out), flush=True)
print(f"calendar look-ahead instances (non-zero dq before the perturbed time): {leaks}")
print(f"done [{time.time()-t0:.0f}s]")
