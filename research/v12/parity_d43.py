"""POST HOC (DECLARE-5.md section 1): D-9 under spec decision D43, a design change made after D-9's declared miss
(DECLARE-3's run of parity.py, results/parity.json) and after DECLARE-4's post-hoc A5 result. parity.py and parity.json
are unchanged; this script imports parity.py. The D-9 tolerances are unchanged. Nothing is tuned.

    cd research && .venv/bin/python v12/parity_d43.py      # writes v12/results/parity_d43.json (a few minutes)

D43 as implemented here:
- every committed forecast lane (CP1, CP2, CP3, ESN, LIN) and the mixed ensemble lane are committed with Q.q15Wide:
  0 at or below 0, 65,535 at or above 65,535 * 2^9 (Q24), else rshift_halfEven(q, 9); so a lane lies in [0, 65,535]
  in Q15, about [0, 2). mix = q15Wide(udivHE((sum m_i q_i) << 9, sum m_i) + theta_ENS);
- labels stay in [0, 32,768]; the ACI miss tests, the Hedge losses loss10(y, lane) and the ensemble ACI use the lane
  values unchanged;
- the value sent to the store is min(lane, 32,768) (reported, never fed back);
- FRZ keeps q15Clamped (D43 does not list it). Its ACI path is the same under either clamp (below), so FRZ under
  q15Wide is also reported ("esn_frz_wide", information).

Modes (one loop, `run_tape_q`, parity.run_tape's chain branch with the commit function as a parameter):
- **off**: parity.py's float mode; must equal S0.1c's twin bit for bit (stop rule 1).
- **chain** (spec D24): `run_tape_q` with q15Clamped; must equal parity.run_tape's chain mode bit for bit (stop rule 2)
  and give parity.json's declared chain-vs-off numbers exactly (stop rule 3).
- **d43**: `run_tape_q` with q15Wide (experts and ENS), FRZ q15Clamped.
- **d43_hcap** (information): d43 with the Hedge losses on min(lane, 32,768), the way S0.1c's float Hedge scored
  experts clipped to [0, 1]; it locates any difference left between d43 and the float design.

Metrics:
- **declared** (primary; DECLARE-3 section 2 unchanged): parity.compare_set (L90 +-0.1% and pooled coverage
  +-0.2 pp per predictor and set), parity.ratio_check (ESN/ESN-FRZ +-0.1%), parity.gate_ticks (KelpDAO tier-change
  ticks of B and D under boards (a) and (b)) and parity.eproc_paths (scaled-Delta e-process of ENS against CP1 within
  0.05 log10 E at every step), d43 against off. S0.1c's scoring clips every forecast to [0, 1], so under this metric a
  lane and its store value min(lane, 1) score identically (checked).
- **lane** (information): d43 scored on its lane values unclipped (what ForesightScore scores under D43) against off as
  S0.1c scored it (clipped): L90, coverage, tier ticks, e-process.
- **store**: per predictor and set, the market-ticks whose lane exceeds 1, where the store value differs from the lane.

Derivation (checked in the run, not assumed): for one expert, q15Wide and q15Clamped differ only where the lane exceeds
32,768 >= y_Q15, and there neither commit is a miss; so the ACI path is the same and min(wide, 32,768) equals the
clamped value. Under the declared metric every expert and FRZ in d43 therefore equals chain, and their D-9 rows are
parity.json's chain rows.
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
Q15_WIDE_MAX = 65_535
ONE_Q15 = PA.Q15
KEY_TICKS = (331, 347, 358, 367)
LATER = 375
TIER_KEYS = ("B|a", "B|b", "D|a", "D|b")
STUDY = "S0.1e (chain-semantics recomputation in Python, spec D43, seen data, descriptive; POST HOC design change)"


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


# ---------------------------------------------------------------------------------------------------------------------
# D43's commit and the chain loop with the commit as a parameter
# ---------------------------------------------------------------------------------------------------------------------

def q15_wide_np(q24) -> np.ndarray:
    """Q.q15Wide (spec D43): 0 at or below 0, 65,535 at or above 65,535 * 2^9, else rshift_halfEven(q, 9)."""
    return PA.rshift_he_np(np.clip(np.asarray(q24, np.int64), 0, Q15_WIDE_MAX << 9), 9)


def aci_q(qr_q24: np.ndarray, yq: np.ndarray, yok: np.ndarray, th0: np.ndarray, gamma_q24: int, commit, h: int = PA.H):
    """parity.aci_q24 with the commit function as a parameter. Returns (committed Q15 (K, M), theta_end, clamp hits)."""
    K, M = qr_q24.shape
    th = np.asarray(th0, np.int64).copy()
    qc = np.zeros((K, M), np.int64)
    hits = 0
    up, dn = PA.rshift_he(gamma_q24 * (PA.Q24 - PA.TENTH_Q24), 24), PA.rshift_he(gamma_q24 * -PA.TENTH_Q24, 24)
    for k in range(K):
        qc[k] = commit(qr_q24[k] + th)
        j = k - h
        if j >= 0:
            ok = yok[j]
            if ok.any():
                miss = ok & (yq[j] > qc[j])
                t = np.where(ok, th + np.where(miss, up, dn), th)
                hits += int(((t < PA.THETA_LO_Q24) | (t > PA.THETA_HI_Q24)).sum())
                th = np.clip(t, PA.THETA_LO_Q24, PA.THETA_HI_Q24)
    return qc, th, hits


def halla_q(Qq: np.ndarray, y: np.ndarray, ids: list, book: dict, beta: int, gamma: int, commit, hedge_cap=None,
            h: int = PA.H) -> dict:
    """parity.halla_tape's chain branch with the commit function as a parameter. Qq: (5, K, M) committed Q15 lanes.
    hedge_cap: None (the Hedge scores the lanes, D43) or a Q15 cap (the Hedge scores min(lane, cap))."""
    n, K, M = Qq.shape
    Qq = np.asarray(Qq, np.int64)
    Qs = Qq if hedge_cap is None else np.minimum(Qq, hedge_cap)
    yq, yok = PA.labels_q15(y)
    V = np.stack([np.asarray(book["v"].get(i, [0] * n), np.int64) for i in ids])  # (M, n) log-weights, max 0
    Mc = np.stack([np.asarray(book["m"].get(i, [PA.Q15] * n), np.int64) for i in ids])  # (M, n) Q15 weights
    th = np.array([book["th"].get(i, 0) for i in ids], np.int64)
    up, dn = PA.rshift_he(gamma * (PA.Q24 - PA.TENTH_Q24), 24), PA.rshift_he(gamma * -PA.TENTH_Q24, 24)
    raw = np.empty((K, M), np.int64)
    pub = np.empty((K, M), np.int64)
    P = np.empty((K, M, n))
    hits = 0
    for k in range(K):
        den = Mc.sum(1)
        num = (Mc * Qq[:, k, :].T).sum(1) << 9  # Q39
        raw[k] = PA.udiv_he_np(num, den)  # Q24
        pub[k] = commit(raw[k] + th)
        P[k] = Mc / den[:, None]
        j = k - h
        if j >= 0:
            ok = yok[j]
            if ok.any():
                for m in np.nonzero(ok)[0]:
                    L = PA.loss10_np(yq[j, m], Qs[:, j, m])  # (n,)
                    x = PA.udiv_he_np(beta * (L - L.min()), PA.LOSS_SCALE)
                    a = V[m] - x
                    v = np.maximum(a - a.max(), PA.INT32_MIN)
                    V[m] = v
                    Mc[m] = [PA.cache_weight(int(vi)) for vi in v]
                miss = ok & (yq[j] > pub[j])
                t = np.where(ok, th + np.where(miss, up, dn), th)
                hits += int(((t < PA.THETA_LO_Q24) | (t > PA.THETA_HI_Q24)).sum())
                th = np.clip(t, PA.THETA_LO_Q24, PA.THETA_HI_Q24)
    for i, mid in enumerate(ids):
        book["v"][mid] = [int(x) for x in V[i]]
        book["m"][mid] = [int(x) for x in Mc[i]]
        book["th"][mid] = int(th[i])
    return {"q": pub, "raw": raw, "P": P, "hits": hits}


def run_tape_q(c, st: dict, par: dict, P_mod, design, commit, frz_commit=PA.q15_clamped_np, hedge_cap=None) -> dict:
    """parity.run_tape's chain branch (st from parity.new_state(..., "chain")) with the commit functions as parameters.
    Returns {name: committed Q15 (K, M)}; when frozen also "esn_frz_wide" (FRZ under q15Wide, information) and
    "frz_theta_same" (FRZ's theta path under q15Wide equals the one under frz_commit)."""
    ids, y, u = list(c.ids), c.y, c.u
    yq, yok = PA.labels_q15(y)
    out = {}

    def aci(name, qr, gamma, theta0=0, cm=commit, save=True):
        book = st["th"][name]
        th0 = np.array([book.get(i, int(theta0)) for i in ids], np.int64)
        q, th, _ = aci_q(PA.to_q24(qr), yq, yok, th0, gamma, cm)
        if save:
            for i, v in zip(ids, th):
                book[i] = int(v)
        return q, th

    Zc, F = design(c, "esn"), design(c, "lin")
    qr, st["w"]["esn"] = P_mod.head_run(Zc, y, st["w"]["esn"], par["eta"], st["freeze_bias"])
    out["esn"] = aci("esn", qr, par["gamma_net"])[0]
    qr, st["w"]["lin"] = P_mod.head_run(F, y, st["w"]["lin"], par["eta_lin"], st["freeze_bias"])
    out["lin"] = aci("lin", qr, par["gamma_lin"])[0]
    for i, g in enumerate(par["gamma_cp"]):
        out[f"cp{i + 1}"] = aci(f"cp{i + 1}", u, g, par["theta0_cp"])[0]
    Q = np.stack([out[e] for e in PA.EXPERTS])
    r = halla_q(Q, y, ids, st["hedge"], par["beta"], par["gamma_ens"], commit, hedge_cap)
    out["halla"], out["halla_raw"], out["P_halla"] = r["q"], r["raw"], r["P"]
    if st["frozen"]:
        qf = Zc @ st["w_frz"]
        out["esn_frz_wide"], th_w = aci("esn_frz", qf, par["gamma_net"], cm=q15_wide_np, save=False)
        out["esn_frz"], th_f = aci("esn_frz", qf, par["gamma_net"], cm=frz_commit)
        out["frz_theta_same"] = bool(np.array_equal(th_w, th_f))
    return out


LANES = PA.PREDS + ("esn_frz_wide",)


def as_float_q(fc: dict) -> dict:
    return {k: (v / PA.Q15 if k in LANES else v) for k, v in fc.items()}


# ---------------------------------------------------------------------------------------------------------------------
# Scoring helpers (lane metric, store value, A5 split)
# ---------------------------------------------------------------------------------------------------------------------

def l90_lane(y: np.ndarray, q: np.ndarray) -> float:
    """L90 on the lane value, unclipped (ForesightScore's loss10 / 10 under D43, with float labels)."""
    ok = ~np.isnan(y)
    d = y[ok] - q[ok]
    return float((d * (PA.TAU - (d < 0))).sum())


def coverage_lane(y: np.ndarray, q: np.ndarray) -> float:
    ok = ~np.isnan(y)
    return float(np.mean(y[ok] <= q[ok]))


def compare_lane(y: np.ndarray, ref: dict, alt: dict, preds) -> dict:
    """ref (off) scored as S0.1c scored it (clipped to [0, 1], parity.l90 / parity.coverage); alt on its lane."""
    out = {}
    for p, pr in preds:
        if pr not in ref or p not in alt:
            continue
        Lr, cr = PA.l90(y, ref[pr])[0], PA.coverage(y, ref[pr])
        La, ca = l90_lane(y, alt[p]), coverage_lane(y, alt[p])
        rel = La / Lr - 1
        out[p] = {"ref": pr, "L90_ref": Lr, "L90_alt": La, "rel": rel, "cov_ref": cr, "cov_alt": ca,
                  "cov_diff_pp": 100 * (ca - cr), "l90_ok": abs(rel) <= PA.TOL["l90_rel"],
                  "cov_ok": abs(100 * (ca - cr)) <= PA.TOL["coverage_pp"]}
    return out


def stream_lane(EV, ctx, preds: dict):
    """S0.1c's build_stream, then the forecasts replaced by their unclipped values (same label order)."""
    st = EV.build_stream([NS(y=ctx.y, u=ctx.u)], {n: [v] for n, v in preds.items()})
    ks, ms = np.nonzero(~np.isnan(ctx.y))
    for n, v in preds.items():
        st.q[n] = np.asarray(v, float)[ks, ms]
    return st


def streams_lane(EV, ctxs: dict, fcs: dict) -> dict:
    s = {k: stream_lane(EV, ctxs[k], {"halla": fcs[k]["halla"], "cp1": fcs[k]["cp1"]}) for k in SETS}
    s["kelp_b"] = EV.concat_streams(s["train"], s["kelp"])
    return s


def store_value(fc: dict) -> dict:
    """The value the store would receive: min(lane, 1) (Q15 32,768)."""
    return {k: (np.minimum(v, 1.0) if k in LANES else v) for k, v in fc.items()}


def store_counts(y: np.ndarray, fc: dict) -> dict:
    ok = ~np.isnan(y)
    lk = ok & (np.nan_to_num(y) >= 1.0)
    out = {}
    for p in LANES:
        if p not in fc:
            continue
        q = fc[p]
        gt = q > 1.0
        out[p] = {"market_ticks": int(q.size), "lane_gt_1": int(gt.sum()), "share_lane_gt_1": float(gt.mean()),
                  "labelled_lane_gt_1": int((gt & ok).sum()), "locked_labels": int(lk.sum()),
                  "locked_labels_lane_gt_1": int((gt & lk).sum()), "max_lane": float(q.max())}
    return out


def locked_split(y: np.ndarray, q: np.ndarray) -> dict:
    """parity_posthoc.locked_split (A5): coverage at market-ticks whose label is 1 and at the rest."""
    ok = ~np.isnan(y)
    lk = ok & (np.nan_to_num(y) >= 1.0)
    rest = ok & ~lk
    cov = lambda m: float(np.mean(y[m] <= np.clip(q[m], 0, 1))) if m.any() else None  # noqa: E731
    return {"labels_at_100pct": int(lk.sum()), "labels_other": int(rest.sum()), "cov_at_100pct": cov(lk),
            "cov_other": cov(rest)}


def tier_rows(gt: dict, ref: str = "off") -> dict:
    """Tier-change ticks per mode against `ref`, open state at 347, 358, 367, and the changes after tick 375."""
    out = {}
    for key in TIER_KEYS:
        r = {"change_ticks": {m: gt[m][key]["change_ticks"] for m in gt}}
        for m in gt:
            if m == ref:
                continue
            r[f"{m}_equal"] = gt[m][key]["change_ticks"] == gt[ref][key]["change_ticks"]
            r[f"{m}_ticks_differing_state"] = int(np.sum(gt[m][key]["open"] != gt[ref][key]["open"]))
        r["open_at_347_358_367"] = {m: [bool(gt[m][key]["open"][k]) for k in (347, 358, 367)] for m in gt}
        r[f"changes_after_{LATER}"] = {m: [t for t in gt[m][key]["change_ticks"] if t > LATER] for m in gt}
        out[key] = r
    return out


def eproc_rows(EV, ep: dict, ss: dict, ref: str = "off") -> dict:
    """Per set and mode: log10 E max and end, max |delta log10 E| against `ref`, steps beyond 0.05; on KelpDAO the
    per-tick path at the key ticks and the tick of the peak."""
    out = {}
    for s in SETS:
        r = {"steps": int(len(ep[ref][s]))}
        for m in ep:
            path = ep[m][s] / math.log(10)
            r[m] = {"log10E_max": float(path.max()), "log10E_end": float(path[-1])}
            if m != ref:
                d = np.abs(ep[m][s] - ep[ref][s]) / math.log(10)
                r[m].update({"max_abs_diff_log10E": float(d.max()),
                             "steps_beyond_tol": int(np.sum(d > PA.TOL["log10E"])),
                             "ok": bool(d.max() <= PA.TOL["log10E"])})
            if s == "kelp":
                tick = EV.per_tick(ss[m]["kelp"], ep[m][s])[0] / math.log(10)
                r[m]["log10E_at_tick"] = {str(k): float(tick[k]) for k in KEY_TICKS}
                r[m]["peak_tick"] = int(np.argmax(tick))
        out[s] = r
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------------------------------

def main():
    lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "twin.py"), os.path.join(HERE, "parity.py"))
    import twin  # noqa: E402
    import ens_common as C  # noqa: E402
    import evidence as EV  # noqa: E402
    import predictors as P  # noqa: E402

    C.CACHE = os.path.join(VC.CACHE, "ens_reservoir")  # S0.1c's reservoir cache, redirected (as twin.py)
    tw = twin.load()
    ch = C.unlock_oos()
    chosen = ch["chosen"]
    qp = PA.q24_params(chosen)
    data = C.load(SETS)
    ctxs = {k: data.sets[k][0] for k in SETS}
    log("loaded july-train, july-holdout, KelpDAO")
    st0 = P.init_state(P.Cfg.from_choice(ch), data.scaler)
    par_f = {"eta": chosen["esn"][0], "eta_lin": chosen["lin"][0], "gamma_cp": tuple(chosen["cp_gammas"]),
             "gamma_net": chosen["esn"][1], "gamma_lin": chosen["lin"][1], "beta": chosen["halla"][0],
             "gamma_ens": chosen["halla"][2], "theta0_cp": chosen["cp_theta0"]}
    par_q = {"eta": qp["eta"] / PA.Q24, "eta_lin": qp["eta_lin"] / PA.Q24, "gamma_cp": qp["gamma_cp"],
             "gamma_net": qp["gamma_net"], "gamma_lin": qp["gamma_lin"], "beta": qp["beta"],
             "gamma_ens": qp["gamma_ens"], "theta0_cp": qp["theta0_cp"]}

    def run_order(tape_fn, mode_label):
        """parity.main's order: july-train cold, freeze, holdout continues, KelpDAO from the end-of-train state."""
        st = PA.new_state(st0.w["esn"], st0.w["lin"], "off" if mode_label == "off" else "chain")
        fc = {"train": tape_fn(ctxs["train"], st)}
        PA.freeze(st)
        s_train = copy.deepcopy(st)
        fc["hold"] = tape_fn(ctxs["hold"], st)
        fc["kelp"] = tape_fn(ctxs["kelp"], copy.deepcopy(s_train))
        log(f"mode {mode_label} done")
        return fc

    fc_off = run_order(lambda c, st: PA.run_tape(c, st, par_f, P, P.design), "off")
    # stop rule 1: off equals S0.1c's twin bit for bit
    eq_off = {}
    for s in SETS:
        for p in PA.PREDS:
            if p in tw[s]["fc"][0]:
                eq_off[f"{s}|{p}"] = bool(np.array_equal(fc_off[s][p], tw[s]["fc"][0][p]))
        eq_off[f"{s}|P_halla"] = bool(np.array_equal(fc_off[s]["P_halla"], tw[s]["fc"][0]["P_halla"]))
    log("off equals S0.1c's twin:", all(eq_off.values()))
    if not all(eq_off.values()):
        raise SystemExit(f"off mode does not reproduce S0.1c's twin: {eq_off}")
    # stop rule 2: run_tape_q with q15Clamped equals parity.run_tape's chain mode bit for bit
    fc_pa = run_order(lambda c, st: PA.run_tape(c, st, par_q, P, P.design), "chain (parity.run_tape)")
    fc_cq = run_order(lambda c, st: run_tape_q(c, st, par_q, P, P.design, PA.q15_clamped_np), "chain (run_tape_q)")
    eq_chain = {}
    for s in SETS:
        for p in PA.PREDS + ("halla_raw", "P_halla"):
            if p in fc_pa[s]:
                eq_chain[f"{s}|{p}"] = bool(np.array_equal(fc_pa[s][p], fc_cq[s][p]))
    log("run_tape_q(q15Clamped) equals parity.run_tape chain:", all(eq_chain.values()))
    if not all(eq_chain.values()):
        raise SystemExit(f"run_tape_q with q15Clamped does not reproduce parity.py's chain mode: {eq_chain}")
    fc_d43 = run_order(lambda c, st: run_tape_q(c, st, par_q, P, P.design, q15_wide_np), "d43")
    fc_hcap = run_order(lambda c, st: run_tape_q(c, st, par_q, P, P.design, q15_wide_np, hedge_cap=ONE_Q15),
                        "d43_hcap")
    # derivation check: experts and FRZ under d43, capped at 1, equal chain's; FRZ's theta path is the same
    deriv = {}
    for name, fc in (("d43", fc_d43), ("d43_hcap", fc_hcap)):
        for s in SETS:
            for p in PA.EXPERTS + (("esn_frz",) if "esn_frz" in fc[s] else ()):
                deriv[f"{name}|{s}|{p}"] = bool(np.array_equal(np.minimum(fc[s][p], ONE_Q15), fc_cq[s][p]))
            if "esn_frz_wide" in fc[s]:
                deriv[f"{name}|{s}|esn_frz_wide_capped"] = bool(
                    np.array_equal(np.minimum(fc[s]["esn_frz_wide"], ONE_Q15), fc_cq[s]["esn_frz"]))
                deriv[f"{name}|{s}|frz_theta_same"] = bool(fc[s]["frz_theta_same"])
    log("derivation (experts and FRZ capped at 1 equal chain):", all(deriv.values()))
    fl = {"off": fc_off, "chain": {s: as_float_q(fc_cq[s]) for s in SETS},
          "d43": {s: as_float_q(fc_d43[s]) for s in SETS}, "d43_hcap": {s: as_float_q(fc_hcap[s]) for s in SETS}}
    # stop rule 3: the declared chain-vs-off numbers (parity.json) come out identical
    with open(os.path.join(VC.RESULTS, "parity.json")) as f:
        declared = json.load(f)
    same = True
    for s in SETS:
        again = PA.compare_set(ctxs[s].y, fl["off"][s], fl["chain"][s])
        for p, v in declared["sets"][s]["chain"].items():
            same &= again[p]["rel"] == v["rel"] and again[p]["cov_diff_pp"] == v["cov_diff_pp"]
    log("parity.json's declared chain-vs-off numbers reproduced:", same)
    if not same:
        raise SystemExit("parity_d43.py does not reproduce parity.json's declared chain numbers")

    res = {"created_utc": VC.now_utc(), "lock": lock, "study": STUDY, "definitions": __doc__,
           "q24_params": qp, "tolerances": PA.TOL,
           "stop_rules": {"off_equals_s01c": eq_off, "run_tape_q_clamped_equals_parity_chain": eq_chain,
                          "declared_chain_numbers_reproduced": same},
           "derivation_check": {"all": all(deriv.values()), "rows": deriv}, "sets": {}}

    # ---- declared metric (primary)
    ok_all, ok_ens = True, True
    store_same = True
    for s in SETS:
        y = ctxs[s].y
        row = {m: PA.compare_set(y, fl["off"][s], fl[m][s]) for m in ("chain", "d43", "d43_hcap")}
        st_cmp = PA.compare_set(y, fl["off"][s], store_value(fl["d43"][s]))
        store_same &= all(st_cmp[p]["L90_alt"] == row["d43"][p]["L90_alt"]
                          and st_cmp[p]["cov_alt"] == row["d43"][p]["cov_alt"] for p in st_cmp)
        if s != "train":
            row["esn_over_esn_frz"] = {m: PA.ratio_check(y, fl["off"][s], fl[m][s], "esn", "esn_frz")
                                       for m in ("chain", "d43", "d43_hcap")}
            ok_all &= row["esn_over_esn_frz"]["d43"]["ok"]
        ok_all &= all(v["l90_ok"] and v["cov_ok"] for v in row["d43"].values())
        ok_ens &= row["d43"]["halla"]["l90_ok"] and row["d43"]["halla"]["cov_ok"]
        row["ens_coverage"] = {m: (row["chain"]["halla"]["cov_ref"] if m == "off" else row[m]["halla"]["cov_alt"])
                               for m in ("off", "chain", "d43", "d43_hcap")}
        row["ens_L90"] = {m: (row["chain"]["halla"]["L90_ref"] if m == "off" else row[m]["halla"]["L90_alt"])
                          for m in ("off", "chain", "d43", "d43_hcap")}
        res["sets"][s] = {"declared": row}
    res["store_equals_lane_under_declared_metric"] = bool(store_same)
    ss = {m: PA.streams(EV, ctxs, fl[m]) for m in fl}
    gt = {m: PA.gate_ticks(EV, v) for m, v in ss.items()}
    ep = {m: PA.eproc_paths(EV, v) for m, v in ss.items()}
    tiers = tier_rows(gt)
    eps = eproc_rows(EV, ep, ss)
    for key in TIER_KEYS:
        ok_all &= tiers[key]["d43_equal"]
        ok_ens &= tiers[key]["d43_equal"]
    for s in SETS:
        ok_all &= eps[s]["d43"]["ok"]
        ok_ens &= eps[s]["d43"]["ok"]
    res["kelpdao_tier_change_ticks"] = tiers
    res["eprocess_scaled_ens_vs_cp1"] = eps
    res["all_within_tolerance"] = bool(ok_all)
    res["ens_subset_within_tolerance"] = bool(ok_ens)
    misses = []
    for s in SETS:
        row = res["sets"][s]["declared"]
        for p, v in row["d43"].items():
            if not v["l90_ok"]:
                misses.append(f"{s}|{p}|L90 {100 * v['rel']:+.3f}%")
            if not v["cov_ok"]:
                misses.append(f"{s}|{p}|coverage {v['cov_diff_pp']:+.3f} pp")
        if "esn_over_esn_frz" in row and not row["esn_over_esn_frz"]["d43"]["ok"]:
            misses.append(f"{s}|ESN/ESN-FRZ {100 * row['esn_over_esn_frz']['d43']['rel']:+.3f}%")
    misses += [f"tier ticks {k}" for k in TIER_KEYS if not tiers[k]["d43_equal"]]
    misses += [f"e-process {s}" for s in SETS if not eps[s]["d43"]["ok"]]
    res["misses"] = misses

    # ---- lane metric (information): d43 on its lanes, unclipped, against off as S0.1c scored it
    lane_preds = [(p, p) for p in PA.PREDS] + [("esn_frz_wide", "esn_frz")]
    for s in SETS:
        y = ctxs[s].y
        row = {m: compare_lane(y, fl["off"][s], fl[m][s], lane_preds) for m in ("d43", "d43_hcap")}
        if s != "train":
            r = {}
            for m in ("d43", "d43_hcap"):
                for frz in ("esn_frz", "esn_frz_wide"):
                    a = l90_lane(y, fl[m][s]["esn"]) / l90_lane(y, fl[m][s][frz])
                    b = PA.l90(y, fl["off"][s]["esn"])[0] / PA.l90(y, fl["off"][s]["esn_frz"])[0]
                    r[f"{m}|esn/{frz}"] = {"ref": b, "alt": a, "rel": a / b - 1,
                                           "ok": abs(a / b - 1) <= PA.TOL["esn_frz_rel"]}
            row["esn_over_esn_frz"] = r
        res["sets"][s]["lane"] = row
    sl = {"off": ss["off"], "d43": streams_lane(EV, ctxs, fl["d43"]), "d43_hcap": streams_lane(EV, ctxs, fl["d43_hcap"])}
    gl = {m: PA.gate_ticks(EV, v) for m, v in sl.items()}
    el = {m: PA.eproc_paths(EV, v) for m, v in sl.items()}
    res["lane_kelpdao_tier_change_ticks"] = tier_rows(gl)
    res["lane_eprocess_scaled_ens_vs_cp1"] = eproc_rows(EV, el, sl)

    # ---- store value and A5 (where clamping bites)
    res["store_value_differs"] = {s: {m: store_counts(ctxs[s].y, fl[m][s]) for m in ("d43", "d43_hcap")} for s in SETS}
    res["A5_locked"] = {s: {m: {p: locked_split(ctxs[s].y, fl[m][s][p]) for p in ("halla", "cp1")} for m in fl}
                        for s in SETS}
    bets = {}
    for label, st in (("off", ss["off"]["kelp"]), ("chain", ss["chain"]["kelp"]), ("d43", ss["d43"]["kelp"]),
                      ("d43_hcap", ss["d43_hcap"]["kelp"]), ("d43_lane", sl["d43"]["kelp"])):
        x = EV.x_scaled(st, "halla", "cp1")
        v = x[~np.isnan(x)]
        bets[label] = {"steps": int(len(x)), "bets": int(len(v)), "d_le_-0.999": int(np.sum(v <= -0.999)),
                       "d_ge_0.999": int(np.sum(v >= 0.999)), "mean_d": float(v.mean()) if len(v) else None,
                       "log10E_max": float(EV.lanes(x, st.lane).max() / math.log(10))}
    res["A5_kelpdao_eprocess_bets"] = bets

    p = VC.write_json("parity_d43.json", res)
    log("written", p)
    print("declared metric, d43 against off: all within tolerance:", res["all_within_tolerance"],
          "| ENS subset:", res["ens_subset_within_tolerance"])
    print("misses:", misses)
    for s in SETS:
        r = res["sets"][s]["declared"]
        print(s, "ENS coverage", {m: round(v, 4) for m, v in r["ens_coverage"].items()},
              "| d43 rows", {q: (round(100 * v["rel"], 3), round(v["cov_diff_pp"], 3)) for q, v in r["d43"].items()})
    print({k: (tiers[k]["d43_equal"], tiers[k]["d43_ticks_differing_state"], tiers[k][f"changes_after_{LATER}"])
           for k in TIER_KEYS})
    print({s: {m: round(eps[s][m]["log10E_max"], 3) for m in fl} for s in SETS},
          {s: round(eps[s]["d43"]["max_abs_diff_log10E"], 3) for s in SETS})
    print(json.dumps(VC.clean(res["A5_locked"]["kelp"]), indent=0))
    print(json.dumps(VC.clean(bets), indent=0))


if __name__ == "__main__":
    main()
