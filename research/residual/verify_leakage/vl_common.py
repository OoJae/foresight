"""Shared helpers for the independent leakage review of S0.1b (verify_leakage/). Read-only use of research/residual."""
from __future__ import annotations

import copy
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RESID = os.path.abspath(os.path.join(HERE, ".."))
RESEARCH = os.path.abspath(os.path.join(RESID, ".."))
if RESID not in sys.path:
    sys.path.insert(0, RESID)

# research/{model,experiments,tape}.py were changed in the working tree by another workflow on 2026-12-02 ~19:37Z
# (features v2, reservoir v2). S0.1b was produced with the committed versions (HEAD 6534e2e). VL_HEAD=1 (default)
# imports verbatim copies of the committed files from s01_head/ and keeps every cache in a private scratch folder, so
# nothing under research/cache is read or rewritten.
HEAD_MODE = os.environ.get("VL_HEAD", "1") == "1"
SCRATCH_CACHE = os.environ.get("VL_CACHE", "/private/tmp/claude-501/-Users-oluwademilade-Desktop-reactive-/"
                               "920d7499-5e9a-4dc7-a535-5643740ec3ed/scratchpad/s01_head_cache")
if HEAD_MODE:
    sys.path.insert(0, os.path.join(HERE, "s01_head"))
    if RESEARCH not in sys.path:
        sys.path.append(RESEARCH)  # present (so common.py does not put it first), but after s01_head (chain.py lives there)

import common as C  # noqa: E402
import metrics as MT  # noqa: E402
import predictors as P  # noqa: E402
from predictors import Spec, run_variant  # noqa: E402

E = C.E
ROOT = E.ROOT
if HEAD_MODE:
    assert os.path.dirname(os.path.abspath(E.__file__)).endswith("s01_head"), E.__file__
os.makedirs(SCRATCH_CACHE, exist_ok=True)
E.CACHE = SCRATCH_CACHE  # never read or write research/cache (with VL_HEAD=0 set VL_CACHE to a separate folder)


def champions():
    ch = json.load(open(os.path.join(RESID, "train_choice.json")))
    f = ch["family_champions"]
    return {k: Spec.from_dict(f[k]["spec"]) for k in ("D0E", "D0L", "H1")}


def copy_ctx(c):
    """Shallow copy with private copies of the arrays that a perturbation or a CP* re-run may overwrite."""
    d = copy.copy(c)
    d.tf = copy.copy(c.tf)
    d.y = c.y.copy()
    return d


def mkdata(data, sets: dict):
    return C.Data(data.scaler, data.res, sets, data.bank_names)


def run_h1_stack(data, sets, ch):
    """CP*/CPw are assumed to be on the ctxs already. Returns {D0E, D0L, H1} run_variant outputs over `sets`."""
    r = {}
    r["D0E"] = run_variant(ch["D0E"], data, sets)
    r["D0L"] = run_variant(ch["D0L"], data, sets)
    r["H1"] = run_variant(ch["H1"], data, sets, {"esn": r["D0E"], "lin": r["D0L"]})
    return r


def bank_meta():
    man = json.load(open(os.path.join(ROOT, "tape", "raw", "bank-v0", "manifest.json")))
    eps = sorted(man["episodes"], key=lambda e: e["onset"])  # the order E.bank_names() uses
    rows = []
    for e in eps:
        mm = json.load(open(os.path.join(ROOT, "tape", "raw", "bank-v0", e["episode"], "manifest.json")))
        rows.append({"name": f"bank-v0/{e['episode']}", "from": mm["fromTime"], "to": mm["toTime"], "onset": e["onset"],
                     "ids": [m["id"] for m in mm["markets"]], "hw": bool(e["inHoldoutWeek"])})
    return rows


def overlap_flags(rows):
    """overlapped[i] = the window of episode i overlaps (in calendar time, sharing a market) an episode run BEFORE it."""
    n = len(rows)
    ov = [False] * n
    for j in range(n):
        for i in range(j):
            if rows[i]["to"] > rows[j]["from"] and set(rows[i]["ids"]) & set(rows[j]["ids"]):
                ov[j] = True
                break
    return ov


def clusters(rows):
    """Connected components of calendar-overlapping episodes (union-find)."""
    n = len(rows)
    par = list(range(n))

    def f(a):
        while par[a] != a:
            par[a] = par[par[a]]
            a = par[a]
        return a
    order = sorted(range(n), key=lambda i: rows[i]["from"])
    end, cur = -1, None
    for i in order:
        if rows[i]["from"] < end:
            par[f(i)] = f(cur)
            end = max(end, rows[i]["to"])
        else:
            cur, end = i, rows[i]["to"]
    return [f(i) for i in range(n)]


def ep_losses(ctxs, qa, qb):
    la, lb = [], []
    for c, a, b in zip(ctxs, qa, qb):
        ok = ~np.isnan(c.y)
        la.append(float(MT.pinball(c.y[ok], MT.clamp_q(a[ok])).sum()))
        lb.append(float(MT.pinball(c.y[ok], MT.clamp_q(b[ok])).sum()))
    return np.array(la), np.array(lb)


def cluster_boot(la, lb, groups, B=2000, seed=7):
    g = np.asarray(groups)
    u = np.unique(g)
    A = np.array([la[g == x].sum() for x in u])
    Bb = np.array([lb[g == x].sum() for x in u])
    rng = np.random.default_rng(seed)
    rs = np.empty(B)
    for i in range(B):
        ix = rng.integers(0, len(u), len(u))
        rs[i] = A[ix].sum() / Bb[ix].sum()
    lo, hi = np.percentile(rs, [2.5, 97.5])
    return {"ratio": float(A.sum() / Bb.sum()), "lo": float(lo), "hi": float(hi), "clusters": int(len(u))}


def fmt(r):
    return f"{r['ratio']:.3f} [{r['lo']:.3f}, {r['hi']:.3f}]"
