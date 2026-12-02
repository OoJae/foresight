"""Would a NON-LEARNING CP baseline with a comparable july-train tuning budget erase H1's edge?

Reviewer's own forking paths, decided after reading the author's OOS results; every choice below is made on july-train
only, by the same rule as tune.py (lowest prequential july-train L90).

  CPg   : CP (per-market ACI on persistence) over gamma {6.25e-5 .. 0.01} x theta0 {0, 0.01, 0.02} (24 configs; S0.1's
          budget-matched grid stopped at 5e-4, its lower edge, which is where the optimum sat).
  HCP   : H1's exact Hedge code and its 40-config grid, with three NON-learning experts {CP* (g 0.001), CP g 0.0005,
          CP g 0.00025}.
  AVG3  : H1's experts {CP*, D0E, D0L} at fixed equal weights (beta = 0): does Hedge add anything over averaging?
  AVGCP : equal-weight average of {CP*, CP 0.0005, CP 0.00025} (no tuning at all).
Also checks that this chain code reproduces H1 bit for bit.
"""
from __future__ import annotations

import copy
import itertools
import json
import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, RES)

import common as C  # noqa: E402
import metrics as MT  # noqa: E402
from predictors import HedgeBook, hedge_run  # noqa: E402

E = C.E
H = C.H


def cp_chain(data, gamma, theta0=0.0, sets=C.SETS):
    book = E.ThetaBook(theta0)
    out = {}
    for s in ("train", "hold"):
        out[s] = [book.run(c.tf.ids, c.tf.u, c.y, H, gamma) for c in data.sets[s]]
    snap = copy.deepcopy(book)
    if "kelp" in sets:
        out["kelp"] = [book.run(c.tf.ids, c.tf.u, c.y, H, gamma) for c in data.sets["kelp"]]
    if "bank" in sets:
        b = copy.deepcopy(snap)
        out["bank"] = [b.run(c.tf.ids, c.tf.u, c.y, H, gamma) for c in data.sets["bank"]]
    return out


def hedge_chain(data, experts, beta, alpha, scope, gamma, sets=C.SETS):
    """experts: list of {set: [q per tape]}. Same order/state carry as predictors.run_variant for H1."""
    n = len(experts)
    st = {"hb": HedgeBook(n, scope), "book": E.ThetaBook() if gamma is not None else None}

    def run(s, st):
        qs = []
        for i, c in enumerate(data.sets[s]):
            Q = np.stack([e[s][i] for e in experts])
            q, _ = hedge_run(Q, c.y, c.tf.ids, st["hb"], beta, alpha, learn=True)
            if st["book"] is not None:
                q = st["book"].run(c.tf.ids, q, c.y, H, gamma)
            qs.append(q)
        return qs

    out = {"train": run("train", st)}
    if set(sets) == {"train"}:
        return out
    out["hold"] = run("hold", st)
    snap = copy.deepcopy(st)
    if "kelp" in sets:
        out["kelp"] = run("kelp", st)
    if "bank" in sets:
        out["bank"] = run("bank", copy.deepcopy(snap))
    return out


def avg(experts, sets=C.SETS, w=None):
    n = len(experts)
    w = np.full(n, 1 / n) if w is None else np.asarray(w)
    return {s: [sum(wi * e[s][i] for wi, e in zip(w, experts)) for i in range(len(experts[0][s]))] for s in sets}


def Ltrain(data, q):
    return E.loss_sum(q["train"], [c.y for c in data.sets["train"]])[0]


def report(data, name, q, fc):
    row = {}
    for s in ("train", "hold", "kelp", "bank"):
        ctxs = data.sets[s]
        r = {"vs_cp": MT.ratio_ci(ctxs, q[s], [c.cp for c in ctxs]),
             "vs_cpw": MT.ratio_ci(ctxs, q[s], [c.cpw for c in ctxs]),
             "vs_H1": MT.ratio_ci(ctxs, q[s], fc["H1"][s]),
             "cov": MT.coverage(ctxs, q[s])["all"]["cov"]}
        row[s] = r
        print(f"  {name} {s}: /CP* {r['vs_cp']['ratio']:.4f} [{r['vs_cp']['lo']:.4f},{r['vs_cp']['hi']:.4f}]"
              f"  /CPw {r['vs_cpw']['ratio']:.4f} [{r['vs_cpw']['lo']:.4f},{r['vs_cpw']['hi']:.4f}]"
              f"  /H1 {r['vs_H1']['ratio']:.4f} [{r['vs_H1']['lo']:.4f},{r['vs_H1']['hi']:.4f}]  cov {r['cov']:.3f}", flush=True)
    return row


def main():
    t0 = time.time()
    fc = pickle.load(open(os.path.join(HERE, "cache", "fc.pkl"), "rb"))
    data = C.load(C.SETS, with_x=False)
    out = {}
    # 0. chain code reproduces H1
    cpx = {s: [c.cp for c in data.sets[s]] for s in C.SETS}
    h1 = hedge_chain(data, [cpx, fc["D0E"], fc["D0L"]], 10.0, 0.01, "market", None)
    mx = max(float(np.abs(a - b).max()) for s in C.SETS for a, b in zip(h1[s], fc["H1"][s]))
    print("chain reproduces H1: max diff", mx, flush=True)
    out["h1_repro_maxdiff"] = mx

    # 1. CPg: wider CP grid, chosen on july-train
    grid = {}
    for g, t0_ in itertools.product([6.25e-5, 1.25e-4, 2.5e-4, 5e-4, 1e-3, 2e-3, 5e-3, 1e-2], [0.0, 0.01, 0.02]):
        grid[(g, t0_)] = Ltrain(data, cp_chain(data, g, t0_, sets=("train",)))
    best = min(grid, key=grid.get)
    print("CPg train grid (top 6):", sorted(((round(v, 4), k) for k, v in grid.items()))[:6], flush=True)
    out["CPg"] = {"grid": {f"{k[0]}|{k[1]}": v for k, v in grid.items()}, "chosen": list(best)}
    q_cpg = cp_chain(data, *best)
    out["CPg"]["report"] = report(data, f"CPg g={best[0]} th0={best[1]}", q_cpg, fc)

    # 2. HCP: H1's code and grid with three non-learning CP experts
    cpA = cpx
    cpB = {s: [c.cpw for c in data.sets[s]] for s in C.SETS}
    cpC = cp_chain(data, 2.5e-4, 0.0)
    exps = [cpA, cpB, cpC]
    hg = {}
    for b, a, sc, g in itertools.product([10, 30, 100, 300, 1000], [0.0, 0.01], ["market", "pooled"], [None, 0.001]):
        hg[(b, a, sc, g)] = Ltrain(data, hedge_chain(data, exps, b, a, sc, g, sets=("train",)))
    hb = min(hg, key=hg.get)
    print("HCP chosen on train:", hb, round(hg[hb], 4), "| H1 train L 29.4486", flush=True)
    out["HCP"] = {"chosen": [str(x) for x in hb], "L_train": hg[hb]}
    out["HCP"]["report"] = report(data, "HCP", hedge_chain(data, exps, *hb), fc)

    # 3. AVG3: H1's experts at equal fixed weights
    out["AVG3"] = report(data, "AVG3 {CP*,D0E,D0L}", avg([cpx, fc["D0E"], fc["D0L"]]), fc)
    # 4. AVGCP: equal average of three CPs, no tuning
    out["AVGCP"] = report(data, "AVGCP {CP .001,.0005,.00025}", avg(exps), fc)
    json.dump(E.strip(out), open(os.path.join(HERE, "cache", "v4_fair_cp.json"), "w"), indent=1)
    print(f"done {time.time() - t0:.0f}s")


if __name__ == "__main__":
    main()
