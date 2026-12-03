"""D-3 additions (PREREG v1.2 section 1.4; spec 4.5, 5.3): the CALIBRATED gate at bank-clean crunch onsets, the
over-coverage lockout, B/D agreement, an i.i.d. calibrated synthetic stream, window-coverage dispersion, and the
KelpDAO open intervals, in the float twin (S0.1c's G1 gate on S0.1c's forecasts).

    cd research && .venv/bin/python v12/gate_onsets.py      # writes v12/results/gate_onsets.json (about 2 minutes)

Definitions (DECLARE.md section 5):
- **Gates.** B = G1 on HALLA's board (coverage of HALLA, loss floor on CPg); D = G1 on CPg's board. Per tick, the
  state after the last scored step with maturity tick T <= k (S0.1c's `evidence.per_tick`). Bank-clean gates run over
  the fresh-label stream of all 687 episodes in run order (S0.1c's protocol, board pooled across episodes).
- **Onsets.** The first-starting episode of each of the 398 bank-clean calendar clusters (S0.1c's vault episodes).
  The onset tick k0 is the first tick with t >= the miner's onset time (u >= 0.99 after >= 3 h below 0.95).
  At onset: gate[k0]. Hour before: mean of gate[k0-45 .. k0] (46 ticks). Next 30 min: mean of gate[k0 .. k0+22].
  Overall: each episode's open share over all its ticks; the comparison averages per episode (episode-weighted), with
  the tick-weighted share beside it. CIs: calendar-week block bootstrap (ISO week of the onset; 2,000, seed 7) and
  Wilson. Over-coverage lockout: B's window coverage (last 8 blocks of 64 labels) at k0 above 0.94.
- **Agreement.** Share of scored steps at which B's and D's gates are in the same state, per set (july-holdout,
  KelpDAO from a fresh board (a), bank-clean, bank-causal).
- **Synthetic stream.** The july-holdout stream's step and label structure with labels y ~ U(0, 1) i.i.d. and q = 0.9
  (misses i.i.d. Bernoulli(0.1)), reference q = 0.5 for the loss floor; numpy default_rng(3), 3 replicates in
  sequence; open share and switches per day of G1. Also with KelpDAO's and bank-clean's structure (information).
- **Dispersion.** The 512-label window coverage at every 64-label block close: its variance against the binomial
  variance p(1 - p)/512 at the pooled coverage p.
- **KelpDAO intervals.** The per-tick gate arrays S0.1c cached for its vault (eval_runs.pkl; options (a) fresh board
  and (b) july-train board carried), cross-checked against results.json `kelp_crunch_gate` and against a recomputation
  from the twin. An interval [s, e) is open from tick s up to the first closed tick e; tick n opens at
  t[0] + 80 n s (12:02:22 UTC).
"""
from __future__ import annotations

import json
import math
import os
import pickle
import sys
import time
from types import SimpleNamespace as NS

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402
import boot  # noqa: E402

T0 = time.time()
PRE = 45  # ticks: 60 min
POST = 22  # ticks: about 30 min
LOCKOUT = 0.94
CRUNCH_TICKS = (347, 358, 367)


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


# ---------------------------------------------------------------------------------------------------------------------
# Pure helpers
# ---------------------------------------------------------------------------------------------------------------------

def intervals(arr) -> list[list[int]]:
    """Open intervals [start, end) of a per-tick bool array (end = first closed tick, or len)."""
    a = np.asarray(arr, bool)
    out = []
    k, K = 0, len(a)
    while k < K:
        if a[k]:
            s = k
            while k < K and a[k]:
                k += 1
            out.append([s, k])
        else:
            k += 1
    return out


def onset_tick(t: np.ndarray, onset: float) -> int:
    return int(np.searchsorted(t, onset))


def window_coverage(st, qn: str, block: int = 64, win: int = 8) -> np.ndarray:
    """Per step: the coverage of q over the last `win` completed blocks of `block` labels (NaN before)."""
    cov = (st.y <= st.q[qn]).astype(float)
    nb = len(cov) // block
    bc = cov[: nb * block].reshape(nb, block).sum(1)
    cs = np.concatenate([[0.0], np.cumsum(bc)])
    done = np.cumsum(st.counts())
    out = np.full(st.S, np.nan)
    b = done // block
    ok = b >= win
    out[ok] = (cs[b[ok]] - cs[b[ok] - win]) / (block * win)
    return out


def dispersion(st, qn: str, block: int = 64, win: int = 8) -> dict:
    cov = (st.y <= st.q[qn]).astype(float)
    nb = len(cov) // block
    bc = cov[: nb * block].reshape(nb, block).sum(1)
    w = np.convolve(bc, np.ones(win), "valid") / (block * win)
    p = float(cov.mean())
    sd_b = math.sqrt(p * (1 - p) / (block * win))
    ratio = (float(w.std()) / sd_b) ** 2
    return {"pooled_cov": p, "window_sd": float(w.std()), "binomial_sd": sd_b, "variance_ratio": ratio,
            "n_eff": (block * win) / ratio, "share_outside_open_band": float(np.mean((w < 0.86) | (w > 0.94)))}


def synthetic(st, EV, seed: int = 3, reps: int = 3) -> dict:
    rng = np.random.default_rng(seed)
    rows = []
    for _ in range(reps):
        yy = rng.random(len(st.y))
        stf = EV.Stream(st.step_tape, st.step_T, st.lab_step, st.lab_tape, st.lab_k, st.lab_m, yy, st.u,
                        {"q": np.full(len(yy), 0.9), "r": np.full(len(yy), 0.5)}, st.n_tapes, st.tape_K)
        g = EV.gate_run(stf, "q", "r", EV.GateCfg("G1"))
        rows.append({"open_share": g["open_share"], "switches_per_day": g["switches_per_day"]})
    return {"replicates": rows, "open_share_mean": float(np.mean([r["open_share"] for r in rows])),
            "switches_per_day_mean": float(np.mean([r["switches_per_day"] for r in rows]))}


def interval_rows(arr, t) -> list[dict]:
    K = len(arr)
    out = []
    for s, e in intervals(arr):
        out.append({"ticks": [s, e], "utc": [VC.utc(t[s], "%H:%M:%S"), VC.utc(t[e], "%H:%M:%S") if e < K else "end"]})
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------------------------------

def main():
    lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "twin.py"), os.path.join(HERE, "boot.py"))
    import twin  # noqa: E402
    import evidence as EV  # noqa: E402

    tw = twin.load()
    vin = pickle.load(open(os.path.join(VC.ENSEMBLE, "cache", "eval_runs.pkl"), "rb"))
    rj = json.load(open(os.path.join(VC.ENSEMBLE, "results.json")))
    res = {"created_utc": VC.now_utc(), "lock": lock, "study": "S0.1e (v12 tooling), seen data, descriptive",
           "definitions": __doc__}

    def stream(key, names=("halla", "cp1")):
        S = tw[key]
        ctxs = [NS(y=c["y"], u=c["u"]) for c in S["ctx"]]
        return EV.build_stream(ctxs, {n: [f[n] for f in S["fc"]] for n in names}, S["masks"])

    streams = {"july-holdout": stream("hold"), "kelpdao_a": stream("kelp"), "bank-clean": stream("bank_clean"),
               "bank-causal": stream("bank_causal")}
    log("streams built")

    # ---------------- agreement, open shares, dispersion
    agree, disp = {}, {}
    gates = {}
    for nm, st in streams.items():
        gB = EV.gate_run(st, "halla", "cp1", EV.GateCfg("G1"))
        gD = EV.gate_run(st, "cp1", "cp1", EV.GateCfg("G1"))
        gates[nm] = (gB, gD)
        b, d = gB["open"], gD["open"]
        agree[nm] = {"open_share_B": float(b.mean()), "open_share_D": float(d.mean()), "agreement": float(np.mean(b == d)),
                     "P_B_open_given_D_open": float(b[d].mean()) if d.any() else None,
                     "P_B_open_given_D_closed": float(b[~d].mean()) if (~d).any() else None,
                     "switches_per_day_B": gB["switches_per_day"], "switches_per_day_D": gD["switches_per_day"],
                     "steps": int(st.S)}
        disp[nm] = {"B (HALLA)": dispersion(st, "halla"), "D (CPg)": dispersion(st, "cp1")}
    res["agreement"] = agree
    res["window_coverage_dispersion"] = disp
    log("agreement and dispersion done")
    res["synthetic_iid_calibrated"] = {"july-holdout": synthetic(streams["july-holdout"], EV),
                                       "kelpdao (information)": synthetic(streams["kelpdao_a"], EV),
                                       "bank-clean (information)": synthetic(streams["bank-clean"], EV)}
    log("synthetic done")

    # ---------------- bank-clean onsets
    S = tw["bank_clean"]
    st = streams["bank-clean"]
    gB, gD = gates["bank-clean"]
    gb_ep, gd_ep = EV.per_tick(st, gB["open"]), EV.per_tick(st, gD["open"])
    sel = [j for j, f in enumerate(S["first"]) if f]
    chk = {"B": all(np.array_equal(gb_ep[j], np.asarray(vin["bank"]["gate_b"][i], bool)) for i, j in enumerate(sel)),
           "D": all(np.array_equal(gd_ep[j], np.asarray(vin["bank"]["gate_d"][i], bool)) for i, j in enumerate(sel))}
    log("recomputed bank-clean gates equal S0.1c's vault gates:", chk)
    if not all(chk.values()):
        raise SystemExit("recomputed bank-clean gates differ from eval_runs.pkl")
    wtick = EV.per_tick(st, window_coverage(st, "halla"), init=np.nan)
    rows = []
    hot, cold = [], []
    for i, j in enumerate(sel):
        c = S["ctx"][j]
        gb = np.asarray(vin["bank"]["gate_b"][i], float)
        gd = np.asarray(vin["bank"]["gate_d"][i], float)
        k0 = onset_tick(c["t"], c["meta"]["onset"])
        uh = (c["u"] >= 0.95).any(1)
        hot.append(gb[uh])
        cold.append(gb[~uh])
        if k0 >= len(gb):
            continue
        rows.append({"episode": c["name"], "k0": k0, "K": len(gb), "onset": c["meta"]["onset"],
                     "week_iso": boot.week_key_iso(c["meta"]["onset"]), "B_at": gb[k0], "D_at": gd[k0],
                     "B_pre60": gb[max(0, k0 - PRE):k0 + 1].mean(), "B_post30": gb[k0:k0 + POST + 1].mean(),
                     "D_pre60": gd[max(0, k0 - PRE):k0 + 1].mean(), "B_all": gb.mean(), "D_all": gd.mean(),
                     "wcov_at": float(wtick[j][k0]), "B_ticks_open": gb.sum(), "D_ticks_open": gd.sum()})
    wk = [r["week_iso"] for r in rows]
    col = lambda k: np.array([r[k] for r in rows], float)  # noqa: E731
    n = len(rows)
    out = {"onsets": n, "episodes_first_of_cluster": len(sel), "skipped_onset_after_tape": len(sel) - n}
    for k in ("B_at", "D_at", "B_pre60", "D_pre60", "B_post30", "B_all", "D_all"):
        out[k] = boot.share_group_ci(col(k), wk)
    for k in ("B_at", "D_at"):
        kk = int(col(k).sum())
        out[k]["wilson"] = list(boot.wilson(kk, n))
        out[k]["k"] = kk
    ticks = col("K").sum()
    out["B_all_tick_weighted"] = float(col("B_ticks_open").sum() / ticks)
    out["D_all_tick_weighted"] = float(col("D_ticks_open").sum() / ticks)
    out["B_at_minus_B_all"] = boot.paired_group_ci(col("B_at") - col("B_all"), wk)
    out["B_at_minus_B_all"]["mean"] = float((col("B_at") - col("B_all")).mean())
    w = col("wcov_at")
    at = col("B_at")
    out["lockout"] = {"defined": int(np.sum(~np.isnan(w))), "share_wcov_gt_0.94": float(np.nanmean(w > LOCKOUT)),
                      "share_wcov_lt_0.86": float(np.nanmean(w < 0.86)), "median_wcov": float(np.nanmedian(w)),
                      "share_closed_and_wcov_gt_0.94": float(np.nanmean((at == 0) & (w > LOCKOUT))),
                      "share_closed": float(np.mean(at == 0))}
    out["B_open_share_ticks_any_u_ge_0.95"] = float(np.concatenate(hot).mean())
    out["B_open_share_ticks_all_u_lt_0.95"] = float(np.concatenate(cold).mean())
    out["sign_B_at_vs_B_all"] = boot.paired_sign(col("B_at") - col("B_all"))
    res["bank_clean_onsets"] = out
    log("onsets done")

    # ---------------- KelpDAO intervals
    kc = tw["kelp"]["ctx"][0]
    t = kc["t"]
    sk = streams["kelpdao_a"]
    stb = EV.concat_streams(stream("train"), sk)
    ga = {"B": EV.per_tick(sk, EV.gate_run(sk, "halla", "cp1", EV.GateCfg("G1"))["open"])[0],
          "D": EV.per_tick(sk, EV.gate_run(sk, "cp1", "cp1", EV.GateCfg("G1"))["open"])[0]}
    gbb = {"B": EV.per_tick(stb, EV.gate_run(stb, "halla", "cp1", EV.GateCfg("G1"))["open"])[1],
           "D": EV.per_tick(stb, EV.gate_run(stb, "cp1", "cp1", EV.GateCfg("G1"))["open"])[1]}
    kel = {}
    for o, rec in (("a", ga), ("b", gbb)):
        for arm, key in (("B", "gate_b"), ("D", "gate_d")):
            arr = np.asarray(vin["kelp"][f"kelp_{o}"][key], bool)
            ref = rj["kelp_crunch_gate"][f"kelp_{o}|G1|{arm}"]
            sw = int(np.sum(arr[1:] != arr[:-1]))
            days = len(arr) * VC.TICK / 86400
            kel[f"board_{o}|{arm}"] = {
                "intervals": interval_rows(arr, t), "open_share_tape": float(arr.mean()),
                "switches_per_day_ticks": sw / days,
                "open_at": {str(k): bool(arr[k]) for k in CRUNCH_TICKS},
                "share_open_347_367": float(arr[347:368].mean()),
                "equals_recomputed_twin": bool(np.array_equal(arr, rec[arm])),
                "results_json": ref,
                "matches_results_json": bool(ref["first_open_tick"] == (int(np.argmax(arr)) if arr.any() else None)
                                             and abs(ref["share_open_347_367"] - float(arr[347:368].mean())) < 1e-12
                                             and abs(ref["open_share_tape"] - float(arr.mean())) < 1e-12
                                             and ref["open_at_347"] == bool(arr[347]))}
    gr = rj["gates"]
    kel["results_json_gates (steps)"] = {o: {a: {k: gr[f"kelp_{o}"][f"G1|{a}"].get(k) for k in
                                                ("open_share", "switches_per_day", "share_no_evidence",
                                                 "share_miscalibrated")} for a in ("B", "D")} for o in ("a", "b")}
    kel["tick0_utc"] = VC.utc(t[0])
    res["kelpdao_intervals"] = kel
    res["checks"] = {"bank_gates_equal_eval_runs": chk,
                     "kelp_equal_recomputed": all(v["equals_recomputed_twin"] for k, v in kel.items() if "|" in k and "intervals" in v),
                     "kelp_match_results_json": all(v["matches_results_json"] for k, v in kel.items() if "|" in k and "intervals" in v)}
    p = VC.write_json("gate_onsets.json", res)
    log("written", p)
    o = res["bank_clean_onsets"]
    print(json.dumps(VC.clean({"B_at": o["B_at"], "B_pre60": o["B_pre60"]["mean"], "B_all": o["B_all"]["mean"],
                               "D_at": o["D_at"]["mean"], "lockout": o["lockout"]["share_wcov_gt_0.94"],
                               "agreement": {k: v["agreement"] for k, v in agree.items()},
                               "synthetic": res["synthetic_iid_calibrated"]["july-holdout"]["open_share_mean"],
                               "checks": res["checks"]}), indent=1))


if __name__ == "__main__":
    main()
