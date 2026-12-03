"""S0.1d out-of-sample evaluation (VARIANTS.md sections 2, 4 and 5; ADDENDUM.md). Writes research/floor/results.json
and cache/eval_per.pkl (per-episode rows, for re-analysis without re-simulating).

    cd research && .venv/bin/python floor/evaluate.py      # about 3 minutes on 6 processes

Refuses to run unless VARIANTS.md and ADDENDUM.md still have their recorded sha256 (floor_common.unlock_oos). Needs
cache/forecasts.pkl (forecasts.py), train_choice.json (tune.py) and addendum_choice.json (addendum_tune.py).
"""
from __future__ import annotations

import datetime as dt
import json
import multiprocessing as mp
import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import floor_common as FC  # noqa: E402

CH = FC.unlock_oos()

import ens_common as C  # noqa: E402
import sim as S  # noqa: E402
import vault_e as VE  # noqa: E402
import vault_sim as V  # noqa: E402

E = C.E
T0 = time.time()
WORKERS = 6
ADD = json.load(open(os.path.join(HERE, "addendum_choice.json")))
assert ADD["addendum_md_sha256"] == FC.sha256(FC.ADDENDUM)
SETS = ["july-train", "july-holdout", "kelpdao", "bank-clean", "bank-causal"]
BANK = ["bank-clean", "bank-causal"]
PRIMARY = ["F-ENS", "F-CPG", "F-NOW"]
INFO = ["F-ESN"]
FW = ["FW-ENS", "FW-CPG"]
ADDA = ["F-ENS@C2", "F-CPG@C2", "F-NOW@C2", "FW-ENS@C2", "FW-CPG@C2"]
REF = ["A", "E", "C2"]
DYN = PRIMARY + INFO + FW + ADDA
STAT_ARMS = REF + DYN
PAIRS = [("F-CPG", "F-NOW"), ("F-ENS", "F-NOW"), ("F-ENS", "F-CPG"), ("F-ESN", "F-CPG"), ("F-ESN", "F-NOW"),
         ("FW-ENS", "FW-CPG"),
         ("F-CPG@C2", "F-NOW@C2"), ("F-ENS@C2", "F-NOW@C2"), ("F-ENS@C2", "F-CPG@C2"), ("FW-ENS@C2", "FW-CPG@C2"),
         ("F-ENS", "C2"), ("F-CPG", "C2"), ("F-NOW", "C2"), ("F-ENS@C2", "C2"), ("F-CPG@C2", "C2"), ("F-NOW@C2", "C2"),
         ("C2", "A"), ("E", "A")]
DRV_OF = {"ENS": "ens", "CPG": "cpg", "NOW": "now", "ESN": "esn"}
BANK_CELLS = [("bank-clean", 1), ("bank-clean", 5), ("bank-causal", 1), ("bank-causal", 5)]
SINGLE_CELLS = [("july-holdout", 1), ("july-holdout", 5), ("kelpdao", 1), ("kelpdao", 5)]
_G: dict = {}


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


def arm_specs() -> dict:
    """name -> ('S', f) | ('A',) | ('E',) | ('F', driver, cfg) | ('FW', driver, f). C2 is S(0.11) (not re-run)."""
    sp = {FC.s_name(f): ("S", f) for f in FC.STATIC_GRID}
    sp["A"] = ("A",)
    sp["E"] = ("E",)
    for name, cfg in list(CH["chosen"].items()) + list(ADD["chosen"].items()):
        fam, rest = name.split("-", 1)
        drv = DRV_OF[rest.split("@")[0]]
        sp[name] = ("F", drv, cfg) if fam == "F" else ("FW", drv, cfg["f"])
    return sp


def floor_of(spec, drv: dict, L: int, K: int) -> np.ndarray | None:
    if spec[0] == "S":
        return np.full(K, spec[1])
    if spec[0] == "F":
        c = spec[2]
        return S.floor_path(S.stress(drv[spec[1]], L, c["scope"]), c["f_lo"], c["delta"], c["u_thr"])
    if spec[0] == "FW":
        return np.full(K, spec[2])
    return None


def _init(g):
    _G.update(g)


def _episode(args):
    """Every arm on one episode at one multiplier. Returns per-arm scalars."""
    set_name, i, m = args
    fs = _G["fc"][set_name]
    name, L = fs["names"][i], fs["L"][i]
    tf = E.tape_features(name)
    K = len(tf.t)
    drv = {k: fs["drv"][k][i] for k in ("ens", "cpg", "esn")}
    drv["now"] = tf.u
    trig = V.flow_triggers(tf)
    rf = FC.REQ * m
    req_key = f"at_risk_{rf:g}"
    rows = {}
    res_a = S.simulate(tf, L, trig, None, rf)
    for arm, spec in _G["specs"].items():
        if arm == "A":
            r = res_a
        elif spec[0] == "E":
            r = S.simulate(tf, L, trig, None, rf, extra=VE.big_supply_withdraw(tf))
        else:
            fl = floor_of(spec, drv, L, K)
            r = S.simulate(tf, L, trig, fl, rf, q_w=drv[spec[1]] if spec[0] == "FW" else None)
        D = FC.DMAX[m]
        row = {"stuck": r["stuck_min"], "idle_ticks": r["idle_pct"] * K, "K": K,
               "ar": float(np.maximum(0.0, D - r["_W"]).sum() / D * FC.TICK_MIN), "ar_req": r[req_key],
               "ext": S.externality(tf, r["_pos"], res_a["_pos"], r["_TA"]),
               "ext_net": S.externality(tf, r["_pos"], res_a["_pos"], r["_TA"], signed=True),
               "runs": r["runs"], "failed_runs": r["failed_runs"], "unserved_end": r["unserved_end"]}
        if spec[0] == "F":
            fr = np.array([f for _, f in r["_floor_runs"]])
            row["floor_runs_sum"] = float(fr.sum())
            row["floor_runs_n"] = int(len(fr))
            row["floor_runs_above_lo"] = int((fr > spec[2]["f_lo"] + 1e-12).sum())
            fl = floor_of(spec, drv, L, K)
            row["floor_ticks_above_lo"] = int((fl > spec[2]["f_lo"] + 1e-12).sum())
        rows[arm] = row
    return set_name, i, m, rows


def collect(pool, set_name: str, m: int, n: int) -> dict:
    per_ep = [None] * n
    for _, i, _, rows in pool.imap_unordered(_episode, [(set_name, i, m) for i in range(n)], chunksize=2):
        per_ep[i] = rows
    arms = list(per_ep[0])
    per = {}
    for a in arms:
        keys = per_ep[0][a].keys()
        per[a] = {k: np.array([per_ep[i][a][k] for i in range(n)], float) for k in keys}
    per["C2"] = per[FC.s_name(0.11)]
    return per


def summary(per: dict) -> dict:
    tot = FC.totals(per)
    out = {}
    for a, t in tot.items():
        d = per[a]
        o = dict(t)
        o["tapes_with_stuck"] = int((d["stuck"] > 0).sum())
        o["ar_req"] = float(d["ar_req"].sum())
        o["runs"] = int(d["runs"].sum())
        o["failed_runs"] = int(d["failed_runs"].sum())
        o["unserved_end"] = int(d["unserved_end"].sum())
        if "floor_runs_n" in d:
            n = d["floor_runs_n"].sum()
            o["mean_floor_at_runs"] = float(d["floor_runs_sum"].sum() / n) if n else None
            o["share_runs_floor_above_lo"] = float(d["floor_runs_above_lo"].sum() / n) if n else None
            o["share_ticks_floor_above_lo"] = float(d["floor_ticks_above_lo"].sum() / d["K"].sum())
        out[a] = o
    return out


def kelp_timing(fc: dict) -> dict:
    """When does each F arm's floor first exceed f_lo + delta / 2 on KelpDAO (crunch: 347 Aave 99%; 358, 367 locks)?"""
    tf = E.tape_features("kelpdao")
    L = fc["kelpdao"]["L"][0]
    drv = {k: fc["kelpdao"]["drv"][k][0] for k in ("ens", "cpg", "esn")}
    drv["now"] = tf.u
    out = {"L": L, "u_L_first_ge_0.99": int(np.argmax(tf.u[:, L] >= 0.99)) if (tf.u[:, L] >= 0.99).any() else None,
           "u_max_first_ge_0.99": int(np.argmax(tf.u.max(1) >= 0.99)) if (tf.u.max(1) >= 0.99).any() else None}
    for name, spec in arm_specs().items():
        if spec[0] != "F":
            continue
        c = spec[2]
        fl = floor_of(spec, drv, L, len(tf.t))
        thr = c["f_lo"] + c["delta"] / 2
        hit = np.nonzero(fl > thr)[0]
        out[name] = {"first_tick_above_mid": int(hit[0]) if len(hit) else None,
                     "first_tick_above_mid_after_300": int(hit[hit >= 300][0]) if (hit >= 300).any() else None,
                     "floor_at": {str(k): float(fl[k]) for k in (300, 330, 340, 347, 350, 358, 367) if k < len(fl)}}
    return out


def verdict(res: dict, arm: str | None = None, pair: tuple | None = None, stat: str = "d_stuck") -> dict:
    his, los, pts = {}, {}, {}
    for s, m in BANK_CELLS:
        b = res[s][str(m)]["boot"]
        ci = b["arms"][arm][stat] if arm else b["pairs"][f"{pair[0]}-{pair[1]}"][stat]
        his[f"{s} {m}x"], los[f"{s} {m}x"] = ci["hi"], ci["lo"]
    for s, m in SINGLE_CELLS:
        fs = res[s][str(m)]["frontier_stats"]
        pts[f"{s} {m}x"] = fs[arm][stat] if arm else fs[pair[0]][stat] - fs[pair[1]][stat]
    tol = FC.ONE_TICK if stat == "d_stuck" else 0.0
    beats = all(h < 0 for h in his.values()) and (stat != "d_stuck" or all(p <= tol for p in pts.values()))
    worse = any(lo > 0 for lo in los.values())
    v = "beats" if beats else ("worse" if worse else "not distinguishable")
    return {"verdict": v, "upper": his, "lower": los, "single_tape_points": pts}


def main():
    fc = pickle.load(open(os.path.join(FC.CACHE, "forecasts.pkl"), "rb"))
    assert fc["variants_md_sha256"] == CH["variants_md_sha256"]
    specs = arm_specs()
    res = {"created_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
           "variants_md_sha256": CH["variants_md_sha256"], "addendum_md_sha256": ADD["addendum_md_sha256"],
           "chosen": CH["chosen"], "addendum_chosen": ADD["chosen"], "static_grid": FC.STATIC_GRID,
           "episodes": {s: len(fc[s]["names"]) for s in SETS}, "parity_with_s01c": fc["parity_with_s01c"]}
    per_all = {}
    with mp.get_context("fork").Pool(WORKERS, initializer=_init, initargs=({"fc": fc, "specs": specs},)) as pool:
        for s in SETS:
            res[s] = {}
            for m in FC.MULTS:
                n = len(fc[s]["names"])
                per = collect(pool, s, m, n)
                per_all[(s, m)] = per
                tot = summary(per)
                fs = FC.frontier_stats(FC.totals(per), STAT_ARMS)
                cell = {"totals": {a: tot[a] for a in STAT_ARMS},
                        "frontier": {"f": FC.STATIC_GRID, **{k: [tot[FC.s_name(f)][k] for f in FC.STATIC_GRID]
                                                             for k in ("idle", "stuck", "ar", "ext_net", "tapes_with_stuck")}},
                        "frontier_stats": fs}
                if s in BANK:
                    cell["boot"] = FC.bootstrap(per, STAT_ARMS, PAIRS)
                res[s][str(m)] = cell
                log(s, f"{m}x", {a: (round(tot[a]["stuck"], 1), round(tot[a]["idle"], 2), round(fs[a]["d_stuck"], 1))
                                 for a in REF + PRIMARY + FW})
    res["kelp_timing"] = kelp_timing(fc)
    v = {"Q1": {a: verdict(res, arm=a) for a in PRIMARY},
         "Q2": {f"{a}-{b}": verdict(res, pair=(a, b)) for a, b in (("F-CPG", "F-NOW"), ("F-ENS", "F-NOW"))},
         "Q3": {"F-ENS-F-CPG": verdict(res, pair=("F-ENS", "F-CPG"))},
         "less_idle": {a: verdict(res, arm=a, stat="d_idle") for a in PRIMARY},
         "info": {"F-ESN": verdict(res, arm="F-ESN"), "FW-ENS": verdict(res, arm="FW-ENS"), "FW-CPG": verdict(res, arm="FW-CPG"),
                  "FW-ENS-FW-CPG": verdict(res, pair=("FW-ENS", "FW-CPG"))},
         "addendum": {**{a: verdict(res, arm=a) for a in ADDA},
                      **{f"{a}-{b}": verdict(res, pair=(a, b)) for a, b in
                         (("F-CPG@C2", "F-NOW@C2"), ("F-ENS@C2", "F-NOW@C2"), ("F-ENS@C2", "F-CPG@C2"))},
                      **{f"{a} less idle": verdict(res, arm=a, stat="d_idle") for a in ADDA[:3]}}}
    v["answers"] = {"Q1": "yes: " + ", ".join(a for a in PRIMARY if v["Q1"][a]["verdict"] == "beats")
                    if any(v["Q1"][a]["verdict"] == "beats" for a in PRIMARY) else "no",
                    "Q2": "yes: " + ", ".join(k for k, x in v["Q2"].items() if x["verdict"] == "beats")
                    if any(x["verdict"] == "beats" for x in v["Q2"].values()) else "no",
                    "Q3": "yes" if v["Q3"]["F-ENS-F-CPG"]["verdict"] == "beats" else "no"}
    res["verdicts"] = v
    log("verdicts:", json.dumps({k: {kk: vv["verdict"] for kk, vv in x.items()} for k, x in v.items() if k != "answers"}))
    log("answers:", v["answers"])
    pickle.dump({f"{s}|{m}": p for (s, m), p in per_all.items()}, open(os.path.join(FC.CACHE, "eval_per.pkl"), "wb"))
    json.dump(FC.strip(res), open(os.path.join(HERE, "results.json"), "w"), indent=1)
    log("written results.json")


if __name__ == "__main__":
    main()
