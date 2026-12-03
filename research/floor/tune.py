"""S0.1d tuning on july-train ONLY (VARIANTS.md section 3). Writes research/floor/train_choice.json.

    cd research && .venv/bin/python floor/tune.py      # about 3 minutes on 6 processes

Loads july-train alone (ens_common.load refuses any other tape), re-runs S0.1c's predictors on it from a cold start
(its tuned configuration, research/ensemble/train_choice.json), traces the static frontier on july-train at 1x and
5x, grid-searches each floor family by the at-risk objective J with S0.1c's edge rule, and records the choices with the
sha256 of VARIANTS.md.
"""
from __future__ import annotations

import datetime as dt
import itertools
import json
import multiprocessing as mp
import os
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import floor_common as FC  # noqa: E402
import ens_common as C  # noqa: E402
import predictors as P  # noqa: E402
import sim as S  # noqa: E402
import vault_sim as V  # noqa: E402

T0 = time.time()
GRID = {"scope": ["all", "L"], "u_thr": [0.90, 0.93, 0.95, 0.97, 0.98, 0.99],
        "f_lo": [round(0.01 * i, 2) for i in range(0, 21)], "delta": [0.05, 0.10, 0.15, 0.20, 0.30, 0.40]}
DRIVERS = ["ens", "cpg", "now", "esn"]
FW_DRIVERS = ["ens", "cpg"]
MAX_EXT = 3
L_TRAIN = 2  # role L (july-train manifest order M1, M2, L; vault_run.l_index gives the same)
WORKERS = 6
_G: dict = {}


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


def train_inputs() -> dict:
    """july-train context and the four drivers (S0.1c predictors from a cold start). Loads july-train only."""
    ch = json.load(open(C.CHOICE))
    cfg = P.Cfg.from_choice(ch)
    data = C.load(("train",))
    assert set(data.sets) == {"train"}
    c = data.sets["train"][0]
    st = P.init_state(cfg, data.scaler)
    fc = P.run_tape(c, st)
    drv = {"ens": fc["halla"], "cpg": fc["cp1"], "esn": fc["esn"], "now": c.u.copy()}
    return {"tf": c.tf, "L": L_TRAIN, "trig": V.flow_triggers(c.tf), "drv": drv, "fc_check": {k: fc[k] for k in ("halla", "cp1")}}


def ar_of(r: dict, m: int) -> float:
    """At-risk minutes for a request uniform on (0, Dmax_m] (VARIANTS.md section 3)."""
    D = FC.DMAX[m]
    return float(np.maximum(0.0, D - r["_W"]).sum() / D * FC.TICK_MIN)


def run_one(tf, L, trig, floor, m, q_w=None) -> dict:
    r = S.simulate(tf, L, trig, floor, FC.REQ * m, keep_pos=False, q_w=q_w)
    return {"idle": r["idle_pct"], "ar": ar_of(r, m), "stuck": r["stuck_min"]}


def static_frontier(tf, L, trig, grid=FC.STATIC_GRID) -> dict:
    K = len(tf.t)
    out = {}
    for m in FC.MULTS:
        rows = [run_one(tf, L, trig, np.full(K, f), m) for f in grid]
        out[m] = {k: np.array([r[k] for r in rows]) for k in ("idle", "ar", "stuck")}
    return out


def J_of(res: dict, fr: dict) -> tuple[float, bool]:
    """Sum over multipliers of the at-risk excess over the static frontier at the arm's idle, normalised by S(0)."""
    J, ok = 0.0, True
    for m in FC.MULTS:
        at, inside = FC.frontier_at(fr[m]["idle"], fr[m]["ar"], res[m]["idle"])
        ok = ok and inside
        J += (res[m]["ar"] - at) / fr[m]["ar"][0]
    return J, ok


def _init(g):
    _G.update(g)


def _eval_cfg(args):
    driver, cfg = args
    g = _G
    tf, L, trig = g["tf"], g["L"], g["trig"]
    if driver.startswith("fw_"):
        K = len(tf.t)
        q = g["drv"][driver[3:]]
        res = {m: run_one(tf, L, trig, np.full(K, cfg["f"]), m, q_w=q) for m in FC.MULTS}
    else:
        x = S.stress(g["drv"][driver], L, cfg["scope"])
        fp = S.floor_path(x, cfg["f_lo"], cfg["delta"], cfg["u_thr"])
        res = {m: run_one(tf, L, trig, fp, m) for m in FC.MULTS}
    J, ok = J_of(res, g["fr"])
    return driver, tuple(sorted(cfg.items())), {"J": J, "admissible": ok, "res": res}


def extend(dim: str, vals: list, pos: str) -> list:
    v = sorted(vals)
    if dim == "f_lo" and pos == "hi":
        add = [round(v[-1] + 0.05, 4), round(v[-1] + 0.10, 4)]
    elif dim == "delta" and pos == "hi":
        add = [round(v[-1] + 0.10, 4), round(v[-1] + 0.20, 4)]
    elif dim == "delta" and pos == "lo":
        add = [v[0] / 2, v[0] / 4]
    elif dim == "u_thr" and pos == "lo":
        add = [round(v[0] - 0.05, 4), round(v[0] - 0.10, 4)]
    else:
        return v
    return sorted(set(v + add))


NATURAL = {("f_lo", "lo"), ("u_thr", "hi")}  # delta -> 0 (static) is reported, but the grid is still extended toward it


def key_order(cfg: dict, idle1: float):
    return (idle1, cfg.get("f_lo", 0), cfg.get("delta", 0), cfg.get("u_thr", 0), 0 if cfg.get("scope", "all") == "all" else 1,
            cfg.get("f", 0))


def best_of(rows: dict, idle_cap: float | None = None) -> tuple:
    """Lowest J among admissible configurations (and, for the addendum's @C2 arms only, 1x train idle <= idle_cap)."""
    adm = [(dict(k), v) for k, v in rows.items() if v["admissible"] and (idle_cap is None or v["res"][1]["idle"] <= idle_cap)]
    if not adm:
        return None, None
    Jmin = min(v["J"] for _, v in adm)
    tied = [(c, v) for c, v in adm if v["J"] <= Jmin + 1e-9]
    tied.sort(key=lambda cv: key_order(cv[0], cv[1]["res"][1]["idle"]))
    return tied[0]


def tune_family(pool, driver: str, dims: dict, idle_cap: float | None = None) -> dict:
    cache = {}
    exts = []
    for it in range(MAX_EXT + 1):
        keys = list(dims)
        todo = []
        for combo in itertools.product(*[sorted(dims[k]) for k in keys]):
            cfg = dict(zip(keys, combo))
            kk = tuple(sorted(cfg.items()))
            if kk not in cache:
                todo.append((driver, cfg))
        for _, kk, v in pool.imap_unordered(_eval_cfg, todo, chunksize=8):
            cache[kk] = v
        rows = {k: v for k, v in cache.items() if all(dict(k)[d] in dims[d] for d in dims)}
        cfg, v = best_of(rows, idle_cap)
        edge = []
        for d in keys:
            g = sorted(dims[d])
            if len(g) < 2 or d == "scope":
                continue
            if cfg[d] == g[0] and (d, "lo") not in NATURAL:
                edge.append((d, "lo"))
            elif cfg[d] == g[-1] and (d, "hi") not in NATURAL:
                edge.append((d, "hi"))
        edge = [(d, p) for d, p in edge if extend(d, dims[d], p) != sorted(dims[d])]
        if not edge or it == MAX_EXT:
            break
        for d, p in edge:
            dims[d] = extend(d, dims[d], p)
        exts.append({"iteration": it + 1, "extended": [f"{d}:{p}" for d, p in edge]})
        log(f"  {driver}: optimum {cfg} on edge {edge}; extending")
    final_edges = []
    for d in dims:
        g = sorted(dims[d])
        if d != "scope" and len(g) >= 2 and cfg[d] in (g[0], g[-1]):
            pos = "lo" if cfg[d] == g[0] else "hi"
            final_edges.append({"dim": d, "value": cfg[d], "edge": pos, "natural_bound": (d, pos) in NATURAL})
    n_adm = sum(1 for k, x in cache.items() if x["admissible"] and (idle_cap is None or x["res"][1]["idle"] <= idle_cap))
    allrows = sorted(({"cfg": dict(k), "J": x["J"], "admissible": x["admissible"],
                       "idle_1x": x["res"][1]["idle"], "idle_5x": x["res"][5]["idle"], "ar_1x": x["res"][1]["ar"],
                       "ar_5x": x["res"][5]["ar"], "stuck_1x": x["res"][1]["stuck"], "stuck_5x": x["res"][5]["stuck"]}
                      for k, x in cache.items() if idle_cap is None or x["res"][1]["idle"] <= idle_cap), key=lambda r: r["J"])
    log(f"{driver}: {len(cache)} configs ({n_adm} admissible), chosen {cfg}, J {v['J']:.4f}, "
        f"idle 1x {v['res'][1]['idle']:.2f} 5x {v['res'][5]['idle']:.2f}, edges {final_edges}")
    return {"chosen": cfg, "J": v["J"], "train": {str(m): v["res"][m] for m in FC.MULTS}, "grid_final": {k: sorted(x) for k, x in dims.items()},
            "extensions": exts, "edges_at_end": final_edges, "n_configs": len(cache), "n_admissible": n_adm,
            "top10": allrows[:10], "J_quantiles": {q: float(np.percentile([r["J"] for r in allrows if r["admissible"]], q))
                                                    for q in (0, 5, 25, 50)}}


def main():
    g = train_inputs()
    tf, L, trig = g["tf"], g["L"], g["trig"]
    log(f"july-train loaded: K {len(tf.t)}, markets {len(tf.ids)}, L {L}")
    fr = static_frontier(tf, L, trig)
    g["fr"] = fr
    log("static frontier (train):", {m: list(zip(FC.STATIC_GRID[::10], np.round(fr[m]["idle"][::10], 2),
                                                 np.round(fr[m]["ar"][::10], 1))) for m in FC.MULTS})
    out = {"created_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
           "variants_md_sha256": FC.sha256(FC.VARIANTS), "note": "chosen on july-train only; no other tape was loaded",
           "ensemble_choice_sha256": FC.sha256(C.CHOICE), "L_train": L, "dmax": FC.DMAX,
           "static_frontier_train": {str(m): {k: v.tolist() for k, v in fr[m].items()} | {"f": FC.STATIC_GRID} for m in FC.MULTS}}
    ctx = mp.get_context("fork")
    with ctx.Pool(WORKERS, initializer=_init, initargs=(g,)) as pool:
        fam = {}
        for d in DRIVERS:
            fam[f"F-{d.upper()}"] = tune_family(pool, d, {k: list(v) for k, v in GRID.items()})
        for d in FW_DRIVERS:
            fam[f"FW-{d.upper()}"] = tune_family(pool, f"fw_{d}", {"f": list(FC.STATIC_GRID)})
    out["families"] = fam
    out["chosen"] = {k: v["chosen"] for k, v in fam.items()}
    json.dump(FC.strip(out), open(FC.CHOICE, "w"), indent=1)
    log("written", FC.CHOICE)
    log("chosen:", json.dumps(out["chosen"]))


if __name__ == "__main__":
    main()
