"""POST HOC (DECLARE-4.md): two variants of D-9 written after parity.py's declared output was seen. parity.py and its
declared result (results/parity.json) are unchanged; this script imports parity.py, re-runs its modes, checks that the
declared chain-vs-off numbers come out identical, and adds:

- **A4, scoring on the chain's grid.** On chain the labels are Q15 (`uHist` is uint16 Q15) and the published values are
  Q15, so ForesightScore scores loss10(y, q) and y <= q on the Q15 grid. The declared metric scores float labels
  against Q15 forecasts, which by itself moves coverage wherever y = u is off the grid. A4 puts both sides on the grid:
  labels rounded half-even to Q15, the float forecasts clamped and rounded half-even to Q15 (what the chain would
  publish if it computed the float value exactly), the chain's values as committed. L90 = sum loss10 / (10 2^15);
  coverage = share of y_Q15 <= q_Q15. Reported for every predictor, the KelpDAO tier-change ticks and the e-process
  (stream labels and forecasts on the grid), with the same tolerances.
- **A5, where clamping bites.** Coverage of ENS and CP1 split by market-ticks whose label is at 100% (y = 1) and the
  rest, per mode (off, clamp, chain), and the e-process bets of ENS against CP1 on KelpDAO: steps with d <= -0.999,
  d >= 0.999, the mean bet, per mode.

    cd research && .venv/bin/python v12/parity_posthoc.py      # writes v12/results/parity_posthoc.json
"""
from __future__ import annotations

import copy
import json
import math
import os
import sys
import time
from types import SimpleNamespace as NS

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402
import parity as PA  # noqa: E402

T0 = time.time()
SETS = ("train", "hold", "kelp")


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


def to_grid(q: np.ndarray) -> np.ndarray:
    """A forecast as the chain would publish it: clamped, Q24, then q15Clamped (exact for values already on Q15)."""
    return PA.q15_clamped_np(PA.to_q24(np.clip(np.asarray(q, float), 0.0, 1.0)))


def grid_score(y: np.ndarray, q: np.ndarray) -> tuple[float, float, int]:
    yq, ok = PA.labels_q15(y)
    qq = to_grid(q)
    L = float(PA.loss10_np(yq[ok], qq[ok]).sum()) / (10 * PA.Q15)
    return L, float(np.mean(yq[ok] <= qq[ok])), int(ok.sum())


def compare_grid(y, ref: dict, alt: dict, preds=PA.PREDS) -> dict:
    out = {}
    for p in preds:
        if p not in ref or p not in alt:
            continue
        Lr, cr, n = grid_score(y, ref[p])
        La, ca, _ = grid_score(y, alt[p])
        rel = La / Lr - 1
        out[p] = {"L90_ref": Lr, "L90_alt": La, "rel": rel, "labels": n, "cov_ref": cr, "cov_alt": ca,
                  "cov_diff_pp": 100 * (ca - cr), "l90_ok": abs(rel) <= PA.TOL["l90_rel"],
                  "cov_ok": abs(100 * (ca - cr)) <= PA.TOL["coverage_pp"]}
    return out


def grid_ctx(c):
    yq, ok = PA.labels_q15(c.y)
    return NS(y=np.where(ok, yq / PA.Q15, np.nan), u=c.u)


def grid_fc(fc: dict) -> dict:
    return {k: (to_grid(v) / PA.Q15 if k in PA.PREDS else v) for k, v in fc.items()}


def locked_split(y: np.ndarray, q: np.ndarray) -> dict:
    ok = ~np.isnan(y)
    lk = ok & (np.nan_to_num(y) >= 1.0)
    rest = ok & ~lk
    cov = lambda m: float(np.mean(y[m] <= np.clip(q[m], 0, 1))) if m.any() else None  # noqa: E731
    return {"labels_at_100pct": int(lk.sum()), "labels_other": int(rest.sum()), "cov_at_100pct": cov(lk),
            "cov_other": cov(rest)}


def main():
    lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "twin.py"), os.path.join(HERE, "parity.py"))
    import ens_common as C  # noqa: E402
    import evidence as EV  # noqa: E402
    import predictors as P  # noqa: E402

    C.CACHE = os.path.join(VC.CACHE, "ens_reservoir")
    ch = C.unlock_oos()
    chosen = ch["chosen"]
    qp = PA.q24_params(chosen)
    data = C.load(SETS)
    ctxs = {k: data.sets[k][0] for k in SETS}
    st0 = P.init_state(P.Cfg.from_choice(ch), data.scaler)
    par_f = {"eta": chosen["esn"][0], "eta_lin": chosen["lin"][0], "gamma_cp": tuple(chosen["cp_gammas"]),
             "gamma_net": chosen["esn"][1], "gamma_lin": chosen["lin"][1], "beta": chosen["halla"][0],
             "gamma_ens": chosen["halla"][2], "theta0_cp": chosen["cp_theta0"]}
    par_q = {"eta": qp["eta"] / PA.Q24, "eta_lin": qp["eta_lin"] / PA.Q24, "gamma_cp": qp["gamma_cp"],
             "gamma_net": qp["gamma_net"], "gamma_lin": qp["gamma_lin"], "beta": qp["beta"],
             "gamma_ens": qp["gamma_ens"], "theta0_cp": qp["theta0_cp"]}

    def run_mode(mode, par):  # parity.main's run order
        st = PA.new_state(st0.w["esn"], st0.w["lin"], mode)
        fc = {"train": PA.run_tape(ctxs["train"], st, par, P, P.design)}
        PA.freeze(st)
        s_train = copy.deepcopy(st)
        fc["hold"] = PA.run_tape(ctxs["hold"], st, par, P, P.design)
        fc["kelp"] = PA.run_tape(ctxs["kelp"], copy.deepcopy(s_train), par, P, P.design)
        return {k: PA.as_float(v, mode) for k, v in fc.items()}

    fcs = {"off": run_mode("off", par_f), "clamp": run_mode("clamp", par_f), "chain": run_mode("chain", par_q)}
    log("modes re-run")
    with open(os.path.join(VC.RESULTS, "parity.json")) as f:
        declared = json.load(f)
    same = True
    for s in SETS:
        again = PA.compare_set(ctxs[s].y, fcs["off"][s], fcs["chain"][s])
        for p, v in declared["sets"][s]["chain"].items():
            same &= again[p]["rel"] == v["rel"] and again[p]["cov_diff_pp"] == v["cov_diff_pp"]
    log("declared chain-vs-off numbers reproduced:", same)
    if not same:
        raise SystemExit("parity_posthoc.py does not reproduce parity.json's declared numbers")
    res = {"created_utc": VC.now_utc(), "lock": lock, "study": "S0.1e (v12 tooling), seen data, descriptive (D-9); POST HOC",
           "definitions": __doc__, "declared_numbers_reproduced": same, "A4_grid": {}, "A5_locked": {}}
    ok_all = True
    for s in SETS:
        y = ctxs[s].y
        row = {m: compare_grid(y, fcs["off"][s], fcs[m][s]) for m in ("chain", "clamp")}
        if s != "train":
            r = {}
            for m in ("chain", "clamp"):
                a = grid_score(y, fcs[m][s]["esn"])[0] / grid_score(y, fcs[m][s]["esn_frz"])[0]
                b = grid_score(y, fcs["off"][s]["esn"])[0] / grid_score(y, fcs["off"][s]["esn_frz"])[0]
                r[m] = {"ref": b, "alt": a, "rel": a / b - 1, "ok": abs(a / b - 1) <= PA.TOL["esn_frz_rel"]}
            row["esn_over_esn_frz"] = r
            ok_all &= r["chain"]["ok"]
        ok_all &= all(v["l90_ok"] and v["cov_ok"] for v in row["chain"].values())
        res["A4_grid"][s] = row
    gctx = {s: grid_ctx(ctxs[s]) for s in SETS}
    ss = {m: PA.streams(EV, gctx, {s: grid_fc(fcs[m][s]) for s in SETS}) for m in fcs}
    gt = {m: PA.gate_ticks(EV, v) for m, v in ss.items()}
    ep = {m: PA.eproc_paths(EV, v) for m, v in ss.items()}
    gates, eps = {}, {}
    for key in gt["off"]:
        g = {m: gt[m][key]["change_ticks"] for m in gt}
        g["chain_equal"] = g["chain"] == g["off"]
        g["chain_ticks_differing_state"] = int(np.sum(gt["chain"][key]["open"] != gt["off"][key]["open"]))
        g["open_at_347_358_367"] = {m: [bool(gt[m][key]["open"][k]) for k in (347, 358, 367)] for m in gt}
        gates[key] = g
        ok_all &= g["chain_equal"]
    for s in SETS:
        d = np.abs(ep["chain"][s] - ep["off"][s]) / math.log(10)
        eps[s] = {"log10E_max": {m: float(ep[m][s].max() / math.log(10)) for m in ep},
                  "max_abs_diff_log10E_chain": float(d.max()), "chain_ok": bool(d.max() <= PA.TOL["log10E"])}
        ok_all &= eps[s]["chain_ok"]
    res["A4_grid_tier_change_ticks"] = gates
    res["A4_grid_eprocess"] = eps
    res["A4_all_within_tolerance"] = bool(ok_all)
    # A5: where clamping bites
    for s in SETS:
        res["A5_locked"][s] = {m: {p: locked_split(ctxs[s].y, fcs[m][s][p]) for p in ("halla", "cp1")} for m in fcs}
    sk = {m: PA.streams(EV, ctxs, fcs[m])["kelp"] for m in fcs}
    bets = {}
    for m, s in sk.items():
        x = EV.x_scaled(s, "halla", "cp1")
        v = x[~np.isnan(x)]
        bets[m] = {"steps": int(len(x)), "bets": int(len(v)), "d_le_-0.999": int(np.sum(v <= -0.999)),
                   "d_ge_0.999": int(np.sum(v >= 0.999)), "mean_d": float(v.mean()) if len(v) else None,
                   "log10E_max": float(EV.lanes(x, s.lane).max() / math.log(10))}
    res["A5_kelpdao_eprocess_bets"] = bets
    p = VC.write_json("parity_posthoc.json", res)
    log("written", p)
    print("A4 (grid scoring) all within tolerance:", res["A4_all_within_tolerance"])
    for s, row in res["A4_grid"].items():
        print(s, {p: (round(100 * v["rel"], 3), round(v["cov_diff_pp"], 3)) for p, v in row["chain"].items()},
              row.get("esn_over_esn_frz", {}).get("chain", {}).get("rel"))
    print({k: (g["chain_equal"], g["chain_ticks_differing_state"]) for k, g in gates.items()})
    print({s: round(r["max_abs_diff_log10E_chain"], 3) for s, r in eps.items()})
    print(json.dumps(VC.clean(res["A5_locked"]["kelp"]), indent=0))
    print(json.dumps(VC.clean(bets), indent=0))


if __name__ == "__main__":
    main()
