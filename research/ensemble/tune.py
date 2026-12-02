"""S0.1c tuning on july-train ONLY (VARIANTS.md). Writes research/ensemble/train_choice.json.

    cd research && .venv/bin/python ensemble/tune.py

Loads july-train alone (ens_common.load refuses any other tape until unlock_oos()), reproduces four v2 july-train
losses as a check of the pipeline, runs every pre-declared grid prequentially from the init state (extending a grid
whose optimum sits on an edge, by the rule in VARIANTS.md), runs the train-only restart simulation that fixes the
KelpDAO gate option, tunes the vault floors of C2 and D to B's july-train idle, and records everything with the sha256
of VARIANTS.md.
"""
from __future__ import annotations

import datetime as dt
import itertools
import json
import math
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import ens_common as C  # noqa: E402
import evidence as EV  # noqa: E402
import predictors as P  # noqa: E402
import vault_e as VE  # noqa: E402
from model import N_RES, persistence_init  # noqa: E402

E = C.E
H = C.H
T0 = time.time()

CPG_GAMMAS = [3.125e-5, 6.25e-5, 1.25e-4, 2.5e-4, 5e-4, 1e-3, 2e-3, 4e-3, 8e-3, 1.6e-2]
CPG_THETA0 = [0.0, 0.01, 0.02]
HEAD_ETAS = [0.000625, 0.00125, 0.0025, 0.005, 0.01, 0.02]
HEAD_GAMMAS = [1.25e-4, 2.5e-4, 5e-4, 1e-3, 2e-3]
RATIOS = [2, 4, 8]
BETAS = [1, 3, 10, 30, 100, 300, 1000, 3000, 10000]
ALPHAS = [0.0, 0.001, 0.003, 0.01, 0.03, 0.1]
ENS_GAMMAS = [6.25e-5, 1.25e-4, 2.5e-4, 5e-4, 1e-3, 2e-3]
MAX_EXT = 3
RESTART_HOURS = list(range(24, 97, 6))
CRUNCH_TICK = 347
FLOORS = [round(0.01 * i, 2) for i in range(0, 41)]
EXPECTED_V2 = {"cpstar": 24.573596483921833, "cpw": 23.337247464117308, "spec_esn": 29.291254531400874,
               "spec_lin": 28.877622709068085}


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


def Ltr(qs, ys):
    return E.loss_sum(qs, ys)[0]


def extend(grid: list, pos: str, kind: str) -> list:
    """Two more geometric steps beyond an edge (alpha: linear doubling above 0.1; 0 is a natural lower bound)."""
    g = sorted(grid)
    if kind == "alpha":
        return sorted(set(g + [round(g[-1] * 2, 6), round(g[-1] * 4, 6)])) if pos == "hi" else g
    r = g[1] / g[0] if g[0] > 0 else 2.0
    if pos == "lo":
        return sorted(set(g + [g[0] / r, g[0] / r / r]))
    return sorted(set(g + [g[-1] * r, g[-1] * r * r]))


def tune_grid(name: str, dims: dict, kinds: dict, evaluate, bounded: dict | None = None) -> dict:
    """Full product over dims; extend any dimension whose optimum is on an unbounded edge, up to MAX_EXT times.
    Ties (1e-9) go to the earliest config in sorted-dimension order (smaller values first)."""
    bounded = bounded or {}
    cache = {}
    exts = []
    for it in range(MAX_EXT + 1):
        keys = list(dims)
        best = None
        for combo in itertools.product(*[sorted(dims[k]) for k in keys]):
            if combo not in cache:
                cache[combo] = evaluate(dict(zip(keys, combo)))
            v = cache[combo]
            if best is None or v < best[1] - 1e-9:
                best = (combo, v)
        chosen = dict(zip(keys, best[0]))
        edge = []
        for k in keys:
            g = sorted(dims[k])
            if len(g) < 2:
                continue
            if chosen[k] == g[0] and not bounded.get(k, {}).get("lo", False):
                edge.append((k, "lo"))
            elif chosen[k] == g[-1] and not bounded.get(k, {}).get("hi", False):
                edge.append((k, "hi"))
        if not edge or it == MAX_EXT:
            break
        for k, pos in edge:
            dims[k] = extend(dims[k], pos, kinds.get(k, "geo"))
        exts.append({"iteration": it + 1, "extended": [f"{k}:{p}" for k, p in edge]})
        log(f"  {name}: optimum on edge {edge}; extending")
    rows = [{"cfg": dict(zip(list(dims), c)), "L_train": v} for c, v in cache.items()]
    final_edges = []
    for k in dims:
        g = sorted(dims[k])
        if len(g) >= 2 and chosen[k] in (g[0], g[-1]):
            nat = bounded.get(k, {}).get("lo" if chosen[k] == g[0] else "hi", False)
            final_edges.append({"dim": k, "value": chosen[k], "edge": "lo" if chosen[k] == g[0] else "hi",
                                "natural_bound": nat})
    log(f"{name}: {len(rows)} configs, chosen {chosen}, L {best[1]:.4f}, edges at the end: {final_edges}")
    return {"chosen": chosen, "L_train": best[1], "grid_final": {k: sorted(v) for k, v in dims.items()},
            "extensions": exts, "edges_at_end": final_edges, "rows": rows}


def main():
    data = C.load(("train",))
    assert set(data.sets) == {"train"}
    c = data.sets["train"][0]
    ys = [c.y]
    ids, y, u = c.ids, c.y, c.u
    n = int((~np.isnan(y)).sum())
    out = {"created_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
           "variants_md_sha256": C.sha256(C.VARIANTS), "note": "chosen on july-train only; no other tape was loaded",
           "H": H, "leakShift": C.LEAK, "labels_train": n, "scaler": {"c": data.scaler.c.tolist(), "s": data.scaler.s.tolist()}}

    # ---- pipeline check against the v2 rerun (research/results/v2/main.json tuning)
    rep = {"cpstar": Ltr([E.ThetaBook(0.0).run(ids, u, y, H, 0.001)], ys),
           "cpw": Ltr([E.ThetaBook(0.0).run(ids, u, y, H, 0.0005)], ys)}
    qr, _ = P.head_run(P.design(c, "spec"), y, persistence_init(data.scaler, N_RES), 0.01, False)
    rep["spec_esn"] = Ltr([E.ThetaBook(0.0).run(ids, qr, y, H, 0.001)], ys)
    Ffull = np.concatenate([c.fs, np.ones(c.y.shape + (1,))], axis=2)
    qr, _ = P.head_run(Ffull, y, persistence_init(data.scaler, 0), 0.005, False)
    rep["spec_lin"] = Ltr([E.ThetaBook(0.0).run(ids, qr, y, H, 0.001)], ys)
    out["v2_reproduction"] = {k: {"here": rep[k], "v2": EXPECTED_V2[k], "abs_diff": abs(rep[k] - EXPECTED_V2[k])} for k in rep}
    log("v2 reproduction:", {k: round(v["abs_diff"], 12) for k, v in out["v2_reproduction"].items()})
    assert all(v["abs_diff"] < 1e-9 for v in out["v2_reproduction"].values()), "pipeline does not reproduce the v2 rerun"
    L_cpstar = rep["cpstar"]

    # ---- 1. CPg: gamma x theta0
    cp_cache = {}

    def cp_q(g, t0=0.0):
        if (g, t0) not in cp_cache:
            cp_cache[(g, t0)] = E.ThetaBook(t0).run(ids, u, y, H, g)
        return cp_cache[(g, t0)]

    cpg = tune_grid("CPg", {"gamma": list(CPG_GAMMAS), "theta0": list(CPG_THETA0)}, {},
                    lambda d: Ltr([cp_q(d["gamma"], d["theta0"])], ys), bounded={"theta0": {"lo": True, "hi": True}})
    g_star, th0 = cpg["chosen"]["gamma"], cpg["chosen"]["theta0"]

    # ---- 2. ESN and LIN experts (core features), each with its own ACI
    heads = {}
    for kind, init in (("esn", persistence_init(data.scaler, N_RES)), ("lin", persistence_init(data.scaler, 0))):
        Z = P.design(c, kind)
        raw = {}

        def ev(d, Z=Z, init=init, raw=raw):
            if d["eta"] not in raw:
                raw[d["eta"]] = P.head_run(Z, y, init, d["eta"], False)[0]
            return Ltr([E.ThetaBook(0.0).run(ids, raw[d["eta"]], y, H, d["gamma"])], ys)

        heads[kind] = tune_grid(kind.upper(), {"eta": list(HEAD_ETAS), "gamma": list(HEAD_GAMMAS)}, {}, ev)
        ch = heads[kind]["chosen"]
        heads[kind]["q"] = E.ThetaBook(0.0).run(ids, raw[ch["eta"]], y, H, ch["gamma"])
    q_esn, q_lin = heads["esn"]["q"], heads["lin"]["q"]

    # ---- 3. HCP: ratio r x beta x alpha (fixes the three CP experts)
    def hedge_L(Q, beta, alpha, gamma=None):
        q, _ = P.hedge_tape(Q, y, ids, P.HedgeState(Q.shape[0]), beta, alpha)
        if gamma is not None:
            q = E.ThetaBook(0.0).run(ids, q, y, H, gamma)
        return Ltr([q], ys)

    def cps(r):
        return [cp_q(g_star * r ** i, th0) for i in range(3)]

    hcp = tune_grid("HCP", {"r": list(RATIOS), "beta": list(BETAS), "alpha": list(ALPHAS)}, {"alpha": "alpha"},
                    lambda d: hedge_L(np.stack(cps(d["r"])), d["beta"], d["alpha"]),
                    bounded={"alpha": {"lo": True}, "r": {"lo": True}})
    r = hcp["chosen"]["r"]
    gammas = [g_star * r ** i for i in range(3)]
    Q5 = np.stack(cps(r) + [q_esn, q_lin])

    # ---- 4. HALL and 5. HALLA
    hall = tune_grid("HALL", {"beta": list(BETAS), "alpha": list(ALPHAS)}, {"alpha": "alpha"},
                     lambda d: hedge_L(Q5, d["beta"], d["alpha"]), bounded={"alpha": {"lo": True}})
    halla = tune_grid("HALLA", {"beta": list(BETAS), "alpha": list(ALPHAS), "gamma": list(ENS_GAMMAS)},
                      {"alpha": "alpha"}, lambda d: hedge_L(Q5, d["beta"], d["alpha"], d["gamma"]),
                      bounded={"alpha": {"lo": True}})

    chosen = {"cp_gammas": gammas, "cp_theta0": th0, "cpg": {"gamma": g_star, "theta0": th0}, "cp_ratio": r,
              "esn": [heads["esn"]["chosen"]["eta"], heads["esn"]["chosen"]["gamma"]],
              "lin": [heads["lin"]["chosen"]["eta"], heads["lin"]["chosen"]["gamma"]],
              "hcp": [hcp["chosen"]["beta"], hcp["chosen"]["alpha"]],
              "hall": [hall["chosen"]["beta"], hall["chosen"]["alpha"]],
              "halla": [halla["chosen"]["beta"], halla["chosen"]["alpha"], halla["chosen"]["gamma"]],
              "gamma_cpstar": 0.001, "spec": [0.01, 0.001]}
    out["chosen"] = chosen
    out["L_train"] = {"cpstar": L_cpstar, "cpg": cpg["L_train"], "esn": heads["esn"]["L_train"], "lin": heads["lin"]["L_train"],
                      "hcp": hcp["L_train"], "hall": hall["L_train"], "halla": halla["L_train"],
                      "persist": Ltr([u], ys), "spec_esn": rep["spec_esn"]}
    out["grids"] = {"cpg": cpg, "esn": {k: v for k, v in heads["esn"].items() if k != "q"},
                    "lin": {k: v for k, v in heads["lin"].items() if k != "q"}, "hcp": hcp, "hall": hall, "halla": halla}
    log("chosen:", json.dumps(chosen))
    log("train L:", {k: round(v, 4) for k, v in out["L_train"].items()})

    # ---- full warm-up run with the chosen configuration (the same code path evaluate.py uses)
    cfg = P.Cfg.from_choice(out)
    st = P.init_state(cfg, data.scaler)
    fc = P.run_tape(c, st)
    for k in ("halla", "hall", "hcp", "esn", "lin", "cp1"):
        ref = {"halla": halla["L_train"], "hall": hall["L_train"], "hcp": hcp["L_train"], "esn": heads["esn"]["L_train"],
               "lin": heads["lin"]["L_train"], "cp1": cpg["L_train"]}[k]
        assert abs(Ltr([fc[k]], ys) - ref) < 1e-9, (k, Ltr([fc[k]], ys), ref)

    # ---- 6. Gate option (KelpDAO): restart a fresh board inside july-train and time the first open (G1)
    g1 = EV.GateCfg()
    rows = []
    for hr in RESTART_HOURS:
        k0 = hr * 45
        mask = np.zeros_like(c.y, bool)
        mask[k0:] = True
        s = EV.build_stream([c], {"halla": [fc["halla"]], "cp1": [fc["cp1"]]}, [mask])
        g = EV.gate_run(s, "halla", "cp1", g1)
        first = None if g["first_open_step"] is None else int(s.step_T[g["first_open_step"]]) - k0
        rows.append({"restart_hour": hr, "restart_tick": k0, "first_open_ticks_after_restart": first,
                     "opens_by_347": first is not None and first < CRUNCH_TICK})
    share = float(np.mean([r["opens_by_347"] for r in rows]))
    option = "a" if share >= 0.8 else "b"
    out["gate_option"] = {"rule": ">= 80% of july-train restarts open (G1) within 347 ticks -> (a) fresh board; else (b)",
                          "restarts": rows, "share_open_by_347": share, "chosen": option,
                          "floor_tick_arithmetic": {"H": H, "labels_needed": 100 * H, "markets": 3,
                                                    "earliest_tick": int(math.ceil(100 * H / 3) + H - 1)}}
    log(f"gate option: share of restarts open within 347 ticks {share:.2f} -> ({option}); rows {[(r['restart_hour'], r['first_open_ticks_after_restart']) for r in rows]}")

    # ---- 7. Vault floors: C2 and D tuned to B's july-train idle (B: HALLA, floor 0.15, TRIM under G1)
    s_all = EV.build_stream([c], {"halla": [fc["halla"]], "cp1": [fc["cp1"]]})
    gb = EV.per_tick(s_all, EV.gate_run(s_all, "halla", "cp1", g1)["open"])[0]
    gd = EV.per_tick(s_all, EV.gate_run(s_all, "cp1", "cp1", g1)["open"])[0]
    L = 2  # role L (manifest order M1, M2, L)
    trig = VE.V.flow_triggers(c.tf)
    b_idle = VE.simulate(c.tf, VE.Arm("B", "forecast", floor=0.15, q=fc["halla"], gate=gb), L, trig)["idle_pct"]
    f_c2, rows_c2 = VE.tune_floor(c.tf, L, None, None, b_idle, "static", FLOORS)
    f_d, rows_d = VE.tune_floor(c.tf, L, fc["cp1"], gd, b_idle, "forecast", FLOORS)
    out["vault_floors"] = {"B": 0.15, "C2": f_c2, "D": f_d, "B_idle_train": b_idle, "C2_rows": rows_c2, "D_rows": rows_d,
                           "gate_open_share_train": {"B": float(gb.mean()), "D": float(gd.mean())}}
    log(f"vault floors: B 0.15 (idle {b_idle:.2f}%), C2 {f_c2}, D {f_d}")
    out["earned_predeclared"] = {"process": "noninf", "reference": "cp1 (CPg)", "margin": 0.05, "e_open": 10, "e_close": 5}
    json.dump(out, open(C.CHOICE, "w"), indent=1, default=float)
    log("written", C.CHOICE)


if __name__ == "__main__":
    main()
