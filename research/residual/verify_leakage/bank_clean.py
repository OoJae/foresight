"""How much of the bank-v0 verdict rides on calendar look-ahead and duplicated labels between overlapping episodes?

    cd research && .venv/bin/python residual/verify_leakage/bank_clean.py

bank-v0 is run as one chronological sequence of 702 episodes (by onset), carrying the learner weights, the per-market
ACI thetas and the per-market Hedge weights from one episode to the next. Episode windows are 8 h and many overlap in
calendar time on the same markets, so episode B (run after A) starts with a state that has already learned from A's
labels at calendar times after B's ticks (perturb.py shows it), and the same (market, time) labels are scored twice.
15 episodes also fall inside the july-holdout week, which the state has already learned from.

Protocols (the champions and their hyperparameters are unchanged; nothing is re-tuned):
  P0  as published (carry over all 702, in onset order), and its split by "overlaps an earlier-run episode"
  P1  no carry: every episode starts from the end-of-holdout state (learners, Hedge and both CP* thetas)
  P1x P1 without the 15 holdout-week episodes
  P1post P1 restricted to onsets after the end of july-holdout (strictly later in calendar time than any training)
  P2  carry, but only over a calendar-disjoint subset (greedy in onset order), holdout-week episodes dropped
CIs: S0.1's block bootstrap (64-tick blocks, strata = market id) and a cluster bootstrap over calendar clusters
(connected components of overlapping windows).
"""
from __future__ import annotations

import copy
import json
import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vl_common import (C, E, MT, P, bank_meta, champions, cluster_boot, clusters, copy_ctx, ep_losses, fmt,  # noqa: E402
                       mkdata, overlap_flags, run_h1_stack)

H = C.H
t0 = time.time()
data = C.load(("train", "hold", "bank"))
ch = champions()
rows = bank_meta()
assert [r["name"] for r in rows] == data.bank_names
ov = np.array(overlap_flags(rows))
cl = np.array(clusters(rows))
hw = np.array([r["hw"] for r in rows])
HOLD_END = int(data.sets["hold"][0].tf.t[-1])
post = np.array([r["from"] > HOLD_END for r in rows])
print(f"loaded [{time.time()-t0:.0f}s]; episodes {len(rows)}, overlapped-by-earlier {ov.sum()}, calendar clusters "
      f"{len(set(cl))}, holdout-week {hw.sum()}, after holdout {post.sum()}", flush=True)
hold_ids = set(data.sets["hold"][0].tf.ids)
print("holdout-week episodes sharing a market with the july-holdout tape:",
      sum(1 for r in rows if r["hw"] and set(r["ids"]) & hold_ids), flush=True)
OUT = {}


def report(tag, ctxs, q_h1, sel=None, extra=None):
    sel = np.ones(len(ctxs), bool) if sel is None else sel
    cx = [c for c, s in zip(ctxs, sel) if s]
    qh = [q for q, s in zip(q_h1, sel) if s]
    cp = [c.cp for c in cx]
    cpw = [c.cpw for c in cx]
    groups = cl[sel] if len(sel) == len(cl) else None
    o = {"episodes": int(sel.sum())}
    for nm, a, b in (("H1/CP*", qh, cp), ("H1/CPw", qh, cpw), ("CPw/CP*", cpw, cp)):
        o[nm] = {"block": MT.ratio_ci(cx, a, b)}
        if groups is not None:
            la, lb = ep_losses(cx, a, b)
            o[nm]["cluster"] = cluster_boot(la, lb, groups)
    if extra:
        for nm, (a, b) in extra.items():
            o[nm] = {"block": MT.ratio_ci(cx, [x for x, s in zip(a, sel) if s], [x for x, s in zip(b, sel) if s])}
    o["coverage_H1"] = MT.coverage(cx, qh)["all"]["cov"]
    OUT[tag] = o
    line = f"{tag:<28} n={o['episodes']:<4}"
    for nm in ("H1/CP*", "H1/CPw", "CPw/CP*"):
        line += f" | {nm} {fmt(o[nm]['block'])}"
        if "cluster" in o[nm]:
            line += f" clu {fmt(o[nm]['cluster'])}"
    print(line, flush=True)
    for nm in (extra or {}):
        print(f"{'':<28} {nm} {fmt(o[nm]['block'])}", flush=True)


# ---------------- P0: as published
bank0 = [copy_ctx(c) for c in data.sets["bank"]]
sets0 = {"train": [copy_ctx(c) for c in data.sets["train"]], "hold": [copy_ctx(c) for c in data.sets["hold"]], "bank": bank0}
C.run_cp(sets0)
r0 = run_h1_stack(mkdata(data, sets0), ("train", "hold", "bank"), ch)
q0 = r0["H1"]["bank"]["q"]
ex0 = {"D0E/CP*": (r0["D0E"]["bank"]["q"], [c.cp for c in bank0])}
report("P0 published (all)", bank0, q0, extra=ex0)
report("P0 non-overlapped episodes", bank0, q0, ~ov, extra=ex0)
report("P0 overlapped episodes", bank0, q0, ov, extra=ex0)
report("P0 excl. holdout week", bank0, q0, ~hw)

# ---------------- end-of-holdout snapshots
tr = [copy_ctx(c) for c in data.sets["train"]]
ho = [copy_ctx(c) for c in data.sets["hold"]]
books = {}
for attr, g in (("cp", C.GAMMA_CP), ("cpw", C.GAMMA_CPW)):
    b = E.ThetaBook(0.0)
    for c in tr + ho:
        setattr(c, attr, b.run(c.tf.ids, c.tf.u, c.y, H, g))
    books[attr] = b
d_th = mkdata(data, {"train": tr, "hold": ho})


def head_snap(spec):
    st = {"w": P.init_weights(spec, data.scaler), "book": E.ThetaBook() if spec.gamma is not None else None}
    o_tr = P._run_head_tapes(spec, tr, st, freeze=False, scaler=data.scaler)
    o_ho = P._run_head_tapes(spec, ho, st, freeze=True, scaler=data.scaler)
    return st, o_tr, o_ho


st_e, e_tr, e_ho = head_snap(ch["D0E"])
st_l, l_tr, l_ho = head_snap(ch["D0L"])
# sanity: identical to run_variant's train/hold forecasts
assert all(np.array_equal(a, b) for a, b in zip(e_ho["q"], r0["D0E"]["hold"]["q"]))
assert all(np.array_equal(a, b) for a, b in zip(l_ho["q"], r0["D0L"]["hold"]["q"]))
sh = {"hb": P.HedgeBook(3, ch["H1"].scope), "book": None}
P._run_hedge_tapes(ch["H1"], tr, [e_tr["q"], l_tr["q"]], None, sh, learn=True)
h_ho = P._run_hedge_tapes(ch["H1"], ho, [e_ho["q"], l_ho["q"]], None, sh, learn=True)
assert all(np.array_equal(a, b) for a, b in zip(h_ho["q"], r0["H1"]["hold"]["q"]))
print(f"snapshots ready (train/hold forecasts identical to run_variant) [{time.time()-t0:.0f}s]", flush=True)

# ---------------- P1: every episode from the end-of-holdout state
bank1 = [copy_ctx(c) for c in data.sets["bank"]]
q1, qe1 = [], []
for c in bank1:
    for attr in ("cp", "cpw"):
        setattr(c, attr, copy.deepcopy(books[attr]).run(c.tf.ids, c.tf.u, c.y, H, C.GAMMA_CP if attr == "cp" else C.GAMMA_CPW))
    se = copy.deepcopy(st_e); se.pop("w_frz", None)
    sl = copy.deepcopy(st_l); sl.pop("w_frz", None)
    qe = P._run_head_tapes(ch["D0E"], [c], se, freeze=True, scaler=data.scaler)["q"][0]
    ql = P._run_head_tapes(ch["D0L"], [c], sl, freeze=True, scaler=data.scaler)["q"][0]
    qh = P._run_hedge_tapes(ch["H1"], [c], [[qe], [ql]], None, copy.deepcopy(sh), learn=True)["q"][0]
    q1.append(qh)
    qe1.append(qe)
print(f"P1 runs done [{time.time()-t0:.0f}s]", flush=True)
ex1 = {"D0E/CP*": (qe1, [c.cp for c in bank1])}
report("P1 reset (all)", bank1, q1, extra=ex1)
report("P1x reset excl. holdout week", bank1, q1, ~hw, extra=ex1)
report("P1 reset, non-overlapped", bank1, q1, ~ov)
report("P1post reset, after holdout", bank1, q1, post, extra=ex1)
report("P1pre reset, before July-25", bank1, q1, np.array([r["to"] < int(data.sets["train"][0].tf.t[0]) for r in rows]))

# ---------------- P2: carry over a calendar-disjoint subset
keep, end = [], -1
for i, r in enumerate(rows):
    if r["hw"]:
        continue
    if r["from"] >= end:
        keep.append(i)
        end = r["to"]
bank2 = [copy_ctx(data.sets["bank"][i]) for i in keep]
sets2 = {"train": [copy_ctx(c) for c in data.sets["train"]], "hold": [copy_ctx(c) for c in data.sets["hold"]], "bank": bank2}
C.run_cp(sets2)
d2 = mkdata(data, sets2)
d2.bank_names = [rows[i]["name"] for i in keep]
r2 = run_h1_stack(d2, ("train", "hold", "bank"), ch)
cl_save = cl
cl = cl_save[keep]  # clusters restricted (each kept episode is its own calendar cluster now)
report("P2 disjoint subset, carry", bank2, r2["H1"]["bank"]["q"], extra={"D0E/CP*": (r2["D0E"]["bank"]["q"], [c.cp for c in bank2])})
cl = cl_save
OUT["meta"] = {"episodes": len(rows), "overlapped_by_earlier": int(ov.sum()), "clusters": int(len(set(cl))),
               "holdout_week": int(hw.sum()), "after_holdout": int(post.sum()), "P2_kept": len(keep)}
json.dump(E.strip(OUT), open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "bank_clean.json"), "w"), indent=1,
          default=float)
print(f"done [{time.time()-t0:.0f}s]")
