"""TAPE-TEST scoring (PREREG v1.2 sections 1.3, 1.4, 5; DECLARE-7.md): the first full-day v1.2 KelpDAO run in Foundry
(`make reproduce`, runs 1 and 2, step 5 after F1) and the Mini rehearsal and demo (DEMO, no claims), scored as the
frozen PREREG declares, from the committed outputs only. Nothing is rerun and nothing is tuned.

    cd research && .venv/bin/python v12/tape_test.py      # writes v12/results/tape_test.json
    cd research && .venv/bin/python v12/tape_test.py --fixture OUT.json
        # the same code on the synthetic fixture's events (reports/tmp/reproduce-fixture*), no seen data, no lock

Inputs: reports/reproduce.json, reports/reproduce-run2.json, reports/reproduce/events.jsonl, events-run2.jsonl (the
decoded FR events Reproduce.t.sol wrote), research/v12/results/parity_d43.json (R-TAPE's chain expectation, its
`d43_hcap` rows, and the float twin's values, its `L90_ref`/`cov_ref`/`off` rows), research/ensemble/results.json and
vault.json (S0.1c's float values), reports/mini/mini.json, scan.json and reports/demo/demo.json.

Definitions (DECLARE-7.md section 2; PREREG and spec v1.2 where they fix them):
- **Lanes** (spec 7.2, ring word 2 as `Scored` carries it at maturity): pub (bits 192..207; ENS for FR-LAB, CP1 for
  FR-BASE and FR-E), CP1 208, CP2 80, CP3 96, ESN 144, LIN 224, FRZ 240 (q*_FRZ after maturity); commit tick 160..183;
  strata 184 (u >= 0.95 at commit) and 185 (drain >= 10% in the commit tick). y is the event's WAD label; it is an
  exact Q15 multiple (checked).
- **Scored value** (spec D44, PREREG section 5): min(lane, 1). L90 = sum of the pinball loss rho_0.9(y, min(q, 1)) over
  the scored labels; the chain's own integer sum, sum loss10(y_Q15, min(lane, 32,768)), is recomputed and must equal
  `loss10PublishedWad` (stop rule). Coverage = share of labels with y <= lane (the event's `covered` flag for pub,
  checked). Ratios are L90 ratios.
- **Comparisons** (R-TAPE, R-PARITY): against R-TAPE's chain expectation (parity_d43.json `d43_hcap`, declared metric,
  "alt") and the float twin (S0.1c, "ref"), with D-9's tolerances as parity_d43.json records them (L90 +-0.1% per
  predictor, coverage +-0.2 pp, ESN/ESN-FRZ +-0.1%, e-process 0.05 in log10 E, tier-change ticks equal).
- **Tick numbering.** FR's tick T is the twin's T - 1 (S0.1c section 10: the twin's commitment at tick 0 is FR's at
  tick 1; spec 5.3 "on chain possibly one tick later"). Both are printed; nothing is shifted silently. FR's tick T runs
  at the tape row time 12:02:22 UTC + 80 T s (`UTC` below).
- **E-process** (D-5, descriptive; R-TAPE's chain-expectation row): S0.1c's scaled-Delta process of the published
  predictor against CP1 (`evidence.x_scaled` per step, `evidence.lanes`: lane j = T mod 8, ONS bets, the min over
  lanes), computed on FR-LAB's scored store values. It is the off-chain recomputation that parity_d43.py ran on its own
  lanes, so the two are compared like for like. The chain's own integer process is read only where events carry it:
  `TierChanged.eMin` (min_j ln E_j at each tier change).
- **Tier timeline** (R-GATE, D-3): from `TierChanged` (state after each event, in file order); the gate is open while
  the tier is CALIBRATED or EARNED.
- **D-1** Hedge weights: the cached weights m_i of `EnsembleStep` (spec 7.4), shares m_i / sum m.
- **D-2** the network's marginal effect (DECLARE.md section 4 on chain values): at commit tick T, mix over CP1..CP3
  with EnsembleStep(T - 1)'s cached weights, plus theta_ENS read off the committed ENS lane (q_ENS - full mix); e =
  min(q_ENS, 1) - clamp01(mix_-net) in bp. Ticks without EnsembleStep(T - 1) (T <= 9: the warm start's cache, not in
  the events) are left out and counted.
- **D-6** vault rows are reproduce*.json's as written; the winner rule (spec 8) is applied to them as point estimates
  on one tape (no CI or sign test exists for one episode).
- **D-8** operations: pokes and skips by reason, publish flags, any poke or gate-open publish while CLOSED, read from
  the events in file order.
"""
from __future__ import annotations

import argparse
import json
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402

WAD = 10**18
Q15_ONE = 1 << 15
WAD_PER_Q15 = 30_517_578_125_000  # FRStorage.WAD_PER_Q15
H = 8
T0 = 1776513742  # tape/raw/kelpdao/manifest.json fromTime: 2026-04-18 12:02:22 UTC (spec 5.1)
TICK = 80
LANE_BITS = {"pub": 192, "cp1": 208, "cp2": 80, "cp3": 96, "esn": 144, "lin": 224, "frz": 240}
PREDS_LAB = ("pub", "cp1", "cp2", "cp3", "esn", "lin", "frz")
PREDS_BASE = ("pub",)
TWIN_NAME = {"pub": "halla", "cp1": "cp1", "cp2": "cp2", "cp3": "cp3", "esn": "esn", "lin": "lin", "frz": "esn_frz"}
MARKETS = ("M1", "M2", "L")  # slot order (tape manifest)
TIER = {0: "CLOSED", 1: "CALIBRATED", 2: "EARNED"}
REASON = {0: "OK", 1: "INTEGRITY", 2: "NO_EVIDENCE", 3: "INFERIOR", 4: "MISCALIBRATED", 5: "EVIDENCE",
          6: "EVIDENCE_LOST"}
SKIP = {1: "NOT_SET", 2: "READ_FAILED", 3: "RR_PAUSED", 4: "IN_FLIGHT", 5: "FAILURES", 6: "ATTEMPTS", 7: "MIN_GAP",
        8: "POKE_FAILED"}
P_TRIG = {1: "DELTA", 2: "TIER", 4: "WIND", 8: "HEARTBEAT", 16: "STATUS", 32: "RESEND"}
FLAG_GATE_OPEN, FLAG_PREPOSITION, FLAG_WIND_DOWN, FLAG_KEEPER = 1, 2, 4, 32
TAU = 0.9
R_GATE = (347, 358, 367)  # spec 5.4 (the twin's numbering, spec 5.1); Reproduce.t.sol reads FR ticks 347, 358, 367
ONSET_D2 = (331, 367)  # DECLARE.md section 4, twin commit ticks
PULL_D2 = (331, 355)
ONSET_D1_UTC = ("17:00:00", "20:15:00")  # PREREG D-1: the KelpDAO onset 17:00-20:15 UTC


def utc(T: int) -> str:
    return VC.utc(T0 + TICK * T, "%H:%M:%S")


def rho(y, q):
    d = np.asarray(y, float) - np.asarray(q, float)
    return d * (TAU - (d < 0))


def loss10_q15(yq, lane):
    """v1.1 loss10 on the store value, Q15 integers: 9 (y - q) if y >= q else (q - y)."""
    q = np.minimum(np.asarray(lane, np.int64), Q15_ONE)
    y = np.asarray(yq, np.int64)
    return np.where(y >= q, 9 * (y - q), q - y)


# ---------------------------------------------------------------------------------------------------------------------
# Decoding
# ---------------------------------------------------------------------------------------------------------------------

def read_events(path: str) -> list[dict]:
    with open(path) as f:
        return [json.loads(ln) for ln in f if ln.strip()]


def word_lane(w: int, bit: int) -> int:
    return (w >> bit) & 0xFFFF


def scored(rows: list[dict], fr: str) -> dict:
    """Every Scored row of one FR as arrays (file order = hop B order)."""
    sel = [r for r in rows if r["fr"] == fr and r["event"] == "Scored"]
    n = len(sel)
    out = {"T": np.empty(n, np.int64), "m": np.empty(n, np.int64), "c": np.empty(n, np.int64),
           "yq": np.empty(n, np.int64), "covered": np.empty(n, bool), "s95": np.empty(n, bool),
           "drain": np.empty(n, bool), "kind": np.empty(n, np.int64)}
    lanes = {k: np.empty(n, np.int64) for k in LANE_BITS}
    y_exact = True
    for i, r in enumerate(sel):
        w = int(r["committed"], 16)
        y = int(r["y"])
        if y % WAD_PER_Q15:
            y_exact = False
        out["T"][i], out["m"][i] = r["tick"], r["slot"]
        out["c"][i] = (w >> 160) & 0xFFFFFF
        out["yq"][i] = y // WAD_PER_Q15
        out["covered"][i] = bool(r["covered"])
        out["s95"][i] = bool((w >> 184) & 1)
        out["drain"][i] = bool((w >> 185) & 1)
        out["kind"][i] = r.get("kind", -1)
        for k, b in LANE_BITS.items():
            lanes[k][i] = word_lane(w, b)
    out["lanes"] = lanes
    out["y"] = out["yq"] / Q15_ONE
    out["y_exact_q15"] = y_exact
    out["n"] = n
    return out


def store(lane) -> np.ndarray:
    return np.minimum(np.asarray(lane, float) / Q15_ONE, 1.0)


# ---------------------------------------------------------------------------------------------------------------------
# Scores
# ---------------------------------------------------------------------------------------------------------------------

def score_fr(S: dict, preds) -> dict:
    out = {}
    for p in preds:
        lane = S["lanes"][p]
        q = store(lane)
        out[p] = {"L90": float(rho(S["y"], q).sum()), "loss10_q15": int(loss10_q15(S["yq"], lane).sum()),
                  "coverage": float(np.mean(S["yq"] <= lane)), "covered": int(np.sum(S["yq"] <= lane)),
                  "labels": int(S["n"]), "lane_above_1": int(np.sum(lane > Q15_ONE))}
    return out


def chain_checks(S: dict, sc: dict, fr_json: dict) -> dict:
    """The recomputed scores against Reproduce.t.sol's own summary fields (stop rule: they must equal)."""
    pub = sc["pub"]
    chk = {
        "labels_equal": pub["labels"] == fr_json["scoredLabels"],
        "loss10_wad_equal": str(pub["loss10_q15"] * WAD_PER_Q15) == str(fr_json["loss10PublishedWad"]),
        "coverage_bps_equal": pub["covered"] * 10_000 // pub["labels"] == fr_json["coverageBps"],
        "covered_flag_equal": bool(np.all(S["covered"] == (S["yq"] <= S["lanes"]["pub"]))),
        "y_exact_q15": S["y_exact_q15"],
        "maturity_is_commit_plus_H": bool(np.all(S["T"] - S["c"] == H)),
    }
    for key, (a, b) in (("lossRatioEnsOverCp1X1e4", ("pub", "cp1")), ("lossRatioEnsOverLinX1e4", ("pub", "lin")),
                        ("lossRatioEnsOverFrzX1e4", ("pub", "frz"))):
        if key in fr_json:
            got = sc[a]["loss10_q15"] * 10_000 // sc[b]["loss10_q15"]
            chk[f"{key}_equal"] = got == fr_json[key]
    return chk


def loss_matrix(S: dict, p: str) -> np.ndarray:
    """(commit ticks, markets) pinball losses of predictor p for the joint-market block bootstrap (PREREG 5)."""
    cs = np.unique(S["c"])
    idx = {c: i for i, c in enumerate(cs)}
    L = np.zeros((len(cs), len(MARKETS)))
    loss = rho(S["y"], store(S["lanes"][p]))
    for c, m, v in zip(S["c"], S["m"], loss):
        L[idx[c], m] += v
    return L


def ratio_cis(S: dict, pairs) -> dict:
    import boot as B

    out = {}
    for a, b in pairs:
        t = B.block_table(loss_matrix(S, a), loss_matrix(S, b))
        out[f"{a}/{b}"] = t
    return out


def compare_expected(sc: dict, exp_rows: dict, tol: dict) -> dict:
    """Each predictor against R-TAPE's chain expectation (alt) and the float twin (ref), with D-9's tolerances."""
    out = {}
    for p, v in sc.items():
        r = exp_rows.get(TWIN_NAME[p])
        if not r:
            continue
        row = {"foundry_L90": v["L90"], "foundry_coverage": v["coverage"]}
        for tag, lk, ck in (("chain_expectation", "L90_alt", "cov_alt"), ("float_twin", "L90_ref", "cov_ref")):
            rel = v["L90"] / r[lk] - 1
            dpp = 100 * (v["coverage"] - r[ck])
            row[tag] = {"L90": r[lk], "coverage": r[ck], "l90_rel": rel, "coverage_diff_pp": dpp,
                        "l90_within": abs(rel) <= tol["l90_rel"], "coverage_within": abs(dpp) <= tol["coverage_pp"]}
        out[p] = row
    return out


def ratio_vs(sc: dict, a: str, b: str, chain_exp: float | None, float_ref: float | None, tol: float | None) -> dict:
    r = sc[a]["L90"] / sc[b]["L90"]
    row = {"foundry": r}
    for tag, e in (("chain_expectation", chain_exp), ("float_twin", float_ref)):
        if e is not None:
            row[tag] = {"value": e, "rel": r / e - 1, "within": None if tol is None else abs(r / e - 1) <= tol}
    return row


# ---------------------------------------------------------------------------------------------------------------------
# E-process (D-5; R-TAPE)
# ---------------------------------------------------------------------------------------------------------------------

def eprocess(S: dict, qe: str = "pub", qc: str = "cp1") -> dict:
    import evidence as EV

    steps, inv = np.unique(S["T"], return_inverse=True)
    a, b = store(S["lanes"][qc]), store(S["lanes"][qe])
    cnt = np.bincount(inv, minlength=len(steps))
    N = np.bincount(inv, weights=rho(S["y"], a) - rho(S["y"], b), minlength=len(steps)) / np.maximum(cnt, 1)
    D = np.bincount(inv, weights=0.9 * np.abs(a - b), minlength=len(steps)) / np.maximum(cnt, 1)
    with np.errstate(invalid="ignore", divide="ignore"):
        x = np.clip(np.where(D > 1e-12, N / D, np.nan), -1.0, 1.0)
    path = EV.lanes(x, steps % H)
    return {"steps": steps, "x": x, "path": path}


def path_at(steps: np.ndarray, path: np.ndarray, T: int) -> float:
    """min_j ln E_j after the last step with tick <= T (0 before the first step)."""
    i = np.searchsorted(steps, T, side="right") - 1
    return float(path[i]) if i >= 0 else 0.0


def eproc_summary(ep: dict, exp: dict | None, tier_after: dict) -> dict:
    import evidence as EV

    steps, path, x = ep["steps"], ep["path"], ep["x"]
    ln10 = math.log(10)
    k = int(np.argmax(path))
    first10 = EV.first_passage(path, 10)
    open_ = np.array([tier_after.get(int(T), 0) >= 1 for T in steps])
    # DECLARE-8 (POST HOC): FR's EARNED (spec 4.3) needs CALIBRATED; the hysteresis (on at ln 10, off below ln 5) runs
    # only while the gate is open, and a CLOSED tier ends it. The declared run applied S0.1c's earned_state to the
    # evidence alone, carrying it through CLOSED ticks (results/tape_test.declared-run1.json).
    earned = np.zeros(len(steps), bool)
    on, lo, hi = False, math.log(5), math.log(10)
    for s in range(len(steps)):
        on = False if not open_[s] else (path[s] >= lo if on else path[s] >= hi)
        earned[s] = on
    out = {"steps": int(len(steps)), "bets": int(np.sum(~np.isnan(x))),
           "log10E_max": float(path[k] / ln10), "peak_tick_fr": int(steps[k]), "peak_tick_twin": int(steps[k]) - 1,
           "log10E_end": float(path[-1] / ln10),
           "first_E_ge_10_tick_fr": None if first10 is None else int(steps[first10]),
           "recomputed_earned_ticks_fr": intervals_from_bool(steps, earned),
           "log10E_at_twin_tick": {str(t): path_at(steps, path, t + 1) / ln10 for t in (331, 347, 358, 367)}}
    if exp:
        cmp = {}
        for tag in ("d43_hcap", "off"):
            e = exp[tag]
            pts = {"peak": (out["log10E_max"], e["log10E_max"]), "end": (out["log10E_end"], e["log10E_end"])}
            for t, v in e["log10E_at_tick"].items():
                pts[f"tick_{t}"] = (out["log10E_at_twin_tick"][t], v)
            diffs = {kk: a - b for kk, (a, b) in pts.items()}
            cmp[tag] = {"expected_log10E_max": e["log10E_max"], "expected_peak_tick_twin": e.get("peak_tick"),
                        "peak_tick_equal_twin_numbering": e.get("peak_tick") == out["peak_tick_twin"],
                        "diff_log10E_at_stored_points": diffs,
                        "max_abs_diff_at_stored_points": max(abs(d) for d in diffs.values()),
                        "within_0.05_at_stored_points": all(abs(d) <= 0.05 for d in diffs.values())}
        out["vs"] = cmp
        out["full_path_comparison"] = ("not computed: parity_d43.json stores the expected path only at its peak, its end "
                                       "and twin ticks 331, 347, 358 and 367, not step by step")
    return out


def intervals_from_bool(ticks: np.ndarray, on: np.ndarray) -> list[list[int]]:
    """[first, last] tick runs where on is True."""
    out, start = [], None
    for T, v in zip(ticks, on):
        if v and start is None:
            start = int(T)
        if not v and start is not None:
            out.append([start, prev])
            start = None
        prev = int(T)
    if start is not None:
        out.append([start, prev])
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Tiers (R-GATE, D-3)
# ---------------------------------------------------------------------------------------------------------------------

def tier_changes(rows: list[dict], fr: str) -> list[dict]:
    out = []
    for r in rows:
        if r["fr"] == fr and r["event"] == "TierChanged":
            out.append({"tick": r["tick"], "twin_tick": r["tick"] - 1, "utc": utc(r["tick"]), "from": r["from"],
                        "to": r["to"], "reason": REASON.get(r["reason"], r["reason"]),
                        "coverage": int(r["coverage"]) / WAD, "ratio": int(r["ratio"]) / WAD,
                        "eMin_lnE": int(r["eMin"]) / WAD, "eMin_log10E": int(r["eMin"]) / WAD / math.log(10)})
    return out


def tier_after_tick(changes: list[dict], last_tick: int) -> dict:
    """Tier after each tick's hop B (initial CLOSED: the warm start ends CLOSED, spec 5.3)."""
    cur, j, out = 0, 0, {}
    for T in range(0, last_tick + 1):
        while j < len(changes) and changes[j]["tick"] == T:
            cur = changes[j]["to"]
            j += 1
        out[T] = cur
    return out


def gate_summary(changes: list[dict], last_tick: int, expected: dict | None) -> dict:
    ta = tier_after_tick(changes, last_tick)
    open_changes, prev = [], False
    for T in range(1, last_tick + 1):
        o = ta[T] >= 1
        if o != prev:
            open_changes.append(T)
        prev = o
    ivs = []
    for i in range(0, len(open_changes), 2):
        a = open_changes[i]
        b = open_changes[i + 1] if i + 1 < len(open_changes) else None
        ivs.append({"open_fr": a, "close_fr": b, "open_utc": utc(a), "close_utc": None if b is None else utc(b),
                    "twin": [a - 1, None if b is None else b - 1]})
    earned = [[c["tick"], None] for c in changes if c["to"] == 2]
    for e in earned:
        nxt = next((c["tick"] for c in changes if c["tick"] > e[0] and c["from"] == 2), None)
        e[1] = nxt
    ticks = range(1, last_tick + 1)
    open_share = float(np.mean([ta[T] >= 1 for T in ticks]))
    days = last_tick * TICK / 86400
    # the reason in force per tick, as the last TierChanged gave it (the warm start ends CLOSED, MISCALIBRATED: PREREG
    # 1.3); a reason change inside CLOSED emits no event, so this is the reason at the last tier change
    rs, cur, j = {}, "MISCALIBRATED", 0
    for T in ticks:
        while j < len(changes) and changes[j]["tick"] == T:
            cur = changes[j]["reason"]
            j += 1
        rs[cur] = rs.get(cur, 0) + 1
    out = {"tier_at_rgate_fr_ticks": [ta.get(t) for t in R_GATE],
           "tier_at_rgate_twin_ticks": [ta.get(t + 1) for t in R_GATE],
           "open_change_ticks_fr": open_changes, "open_change_ticks_twin": [t - 1 for t in open_changes],
           "intervals": ivs,
           "earned_intervals_fr": [{"from_fr": a, "to_fr": b, "from_utc": utc(a), "to_utc": None if b is None else utc(b)}
                                   for a, b in earned],
           "open_share": open_share, "switches": len(open_changes), "switches_per_day": len(open_changes) / days,
           "reason_share_at_last_change": {k: v / len(ticks) for k, v in rs.items()},
           "changes": changes, "last_tick": last_tick}
    if expected:
        cmp = {}
        for mode in ("d43_hcap", "off"):
            e = expected["change_ticks"][mode]
            tw = out["open_change_ticks_twin"]
            cmp[mode] = {"expected_twin": e, "equal_as_raw_ticks": open_changes == e, "equal_in_twin_numbering": tw == e,
                         "differences_twin_numbering": [[a, b] for a, b in zip(tw, e) if a != b]
                         + ([["length", len(tw), len(e)]] if len(tw) != len(e) else [])}
        out["vs_expected"] = cmp
    return out


# ---------------------------------------------------------------------------------------------------------------------
# D-1, D-2, D-4
# ---------------------------------------------------------------------------------------------------------------------

def hx_weights(rows: list[dict]) -> dict:
    """{tick: (M, 5) cached Hedge weights m_i over [CP1, CP2, CP3, ESN, LIN]} from FR-LAB's EnsembleStep."""
    out = {}
    for r in rows:
        if r["fr"] == "frLab" and r["event"] == "EnsembleStep":
            out[r["tick"]] = np.array([[(int(h, 16) >> (160 + 16 * i)) & 0xFFFF for i in range(5)] for h in r["hx"]],
                                      float)
    return out


def stats(v: np.ndarray, signed: bool = False) -> dict:
    v = np.asarray(v, float)
    if not len(v):
        return {"n": 0}
    o = {"n": int(len(v)), "mean": float(v.mean()), "median": float(np.median(v)), "p5": float(np.percentile(v, 5)),
         "p95": float(np.percentile(v, 95)), "max": float(v.max())}
    if signed:
        o["min"] = float(v.min())
    return o


def d1_weights(W: dict) -> dict:
    ticks = np.array(sorted(W))
    A = np.stack([W[t] for t in ticks])  # (S, M, 5)
    share = A / A.sum(2, keepdims=True)
    lo, hi = [T0 // 86400 * 86400 + sum(int(x) * f for x, f in zip(s.split(":"), (3600, 60, 1))) for s in ONSET_D1_UTC]
    on = (T0 + TICK * ticks >= lo) & (T0 + TICK * ticks <= hi)
    out = {"steps": int(len(ticks)), "equal_share": 0.2}
    for name, i in (("cp1", 0), ("cp2", 1), ("cp3", 2), ("esn", 3), ("lin", 4)):
        v = share[:, :, i]
        out[name] = {**stats(v.ravel()), "share_above_0.3": float(np.mean(v > 0.3)),
                     "per_market_mean": {MARKETS[m]: float(v[:, m].mean()) for m in range(v.shape[1])},
                     "onset_17_00_20_15": stats(v[on].ravel())}
    net = share[:, :, 3] + share[:, :, 4]
    out["esn_plus_lin"] = {**stats(net.ravel()), "onset_17_00_20_15": stats(net[on].ravel())}
    out["onset_ticks_fr"] = [int(ticks[on][0]), int(ticks[on][-1])] if on.any() else None
    return out


def committed(rows: list[dict], fr: str = "frLab") -> dict:
    """{tick: (M, lanes)} of the commitments (hop A), lane order pub, cp1, cp2, cp3, esn, lin."""
    out = {}
    for r in rows:
        if r["fr"] == fr and r["event"] == "Committed":
            ws = [int(w, 16) for w in r["committed"]]
            out[r["tick"]] = {k: np.array([word_lane(w, LANE_BITS[k]) for w in ws], float)
                              for k in ("pub", "cp1", "cp2", "cp3", "esn", "lin")}
    return out


def d2_effect(C: dict, W: dict, tier_after: dict) -> dict:
    rows = []
    skipped = 0
    capped = 0
    for T in sorted(C):
        if T - 1 not in W:
            skipped += len(C[T]["pub"])
            continue
        m = W[T - 1]  # (M, 5)
        Q = np.stack([C[T][k] for k in ("cp1", "cp2", "cp3", "esn", "lin")], 1) / Q15_ONE  # (M, 5)
        mix = (m * Q).sum(1) / m.sum(1)
        mix3 = (m[:, :3] * Q[:, :3]).sum(1) / m[:, :3].sum(1)
        q = C[T]["pub"] / Q15_ONE
        for k in range(len(q)):
            if C[T]["pub"][k] in (0, 65535):
                capped += 1
            theta = q[k] - mix[k]
            nonet = mix3[k] + theta
            e = (min(q[k], 1.0) - min(max(nonet, 0.0), 1.0)) * VC.BP
            both = (q[k] >= 1 and nonet >= 1) or (q[k] <= 0 and nonet <= 0)  # netmarg.py's both_bound
            rows.append((T, k, e, (q[k] - nonet) * VC.BP, both, tier_after.get(T - 1, 0) >= 1))
    T_ = np.array([r[0] for r in rows])
    M_ = np.array([r[1] for r in rows])
    e = np.array([r[2] for r in rows])
    un = np.array([r[3] for r in rows])
    both = np.array([r[4] for r in rows])
    gate = np.array([r[5] for r in rows])
    out = {"market_ticks": int(len(e)), "left_out_market_ticks": skipped, "ens_lane_at_0_or_cap": capped,
           "abs_bp": stats(np.abs(e)), "signed_bp": stats(e, True), "unclamped_abs_bp": stats(np.abs(un)),
           "share_abs_ge_200bp": float(np.mean(np.abs(e) >= 200)), "share_below_q15_ulp": float(np.mean(np.abs(e) < 0.305)),
           "share_both_bound": float(np.mean(both)),
           "POSTHOC_not_both_bound_abs_bp": stats(np.abs(e[~both])),
           "per_market_abs_bp": {MARKETS[k]: stats(np.abs(e[M_ == k])) for k in range(len(MARKETS))},
           "gate_open_abs_bp": stats(np.abs(e[gate])), "gate_closed_abs_bp": stats(np.abs(e[~gate]))}
    on = (T_ >= ONSET_D2[0] + 1) & (T_ <= ONSET_D2[1] + 1)
    pl = (T_ >= PULL_D2[0] + 1) & (T_ <= PULL_D2[1] + 1)
    out["onset_twin_331_367"] = {MARKETS[k]: {"abs": stats(np.abs(e[on & (M_ == k)])), "signed": stats(e[on & (M_ == k)], True)}
                                 for k in range(len(MARKETS))}
    out["pull_twin_331_355"] = {MARKETS[k]: stats(e[pl & (M_ == k)], True) for k in range(len(MARKETS))}
    return out


def d4_strata(S: dict, preds) -> dict:
    out = {}
    for p in preds:
        lane = S["lanes"][p]
        cov = S["yq"] <= lane
        row = {"per_market": {MARKETS[k]: float(cov[S["m"] == k].mean()) for k in range(len(MARKETS))}}
        for name, mask in (("u_ge_0.95_at_commit", S["s95"]), ("u_lt_0.95_at_commit", ~S["s95"]),
                           ("drain_ge_10pct", S["drain"]), ("drain_lt_10pct", ~S["drain"])):
            row[name] = {"coverage": float(cov[mask].mean()) if mask.any() else None, "n": int(mask.sum())}
        out[p] = row
    out["research_stratum"] = "not computed: drain >= 25% at any of k-3..k needs the tape's flows, not in the events"
    return out


# ---------------------------------------------------------------------------------------------------------------------
# D-8 operations
# ---------------------------------------------------------------------------------------------------------------------

def operations(rows: list[dict], fr: str) -> dict:
    tier = 0
    o = {"publishes": 0, "by_trigger": {}, "flag_gate_open": 0, "flag_preposition": 0, "flag_wind_down": 0,
         "flag_keeper": 0, "acks_by_status": {}, "pokes": 0, "skips_by_reason": {}, "pokes_while_closed": 0,
         "skips_while_closed": 0, "gate_open_publish_while_closed": 0, "keeper_publish_while_closed": 0,
         "preposition_publish_ticks": []}
    for r in rows:
        if r["fr"] != fr:
            continue
        ev = r["event"]
        if ev == "TierChanged":
            tier = r["to"]
        elif ev == "PublishRequested":
            o["publishes"] += 1
            trig = "|".join(v for k, v in P_TRIG.items() if r["trigger"] & k) or str(r["trigger"])
            o["by_trigger"][trig] = o["by_trigger"].get(trig, 0) + 1
            f = r["flags"]
            o["flag_gate_open"] += bool(f & FLAG_GATE_OPEN)
            o["flag_wind_down"] += bool(f & FLAG_WIND_DOWN)
            o["flag_keeper"] += bool(f & FLAG_KEEPER)
            if f & FLAG_PREPOSITION:
                o["flag_preposition"] += 1
                o["preposition_publish_ticks"].append(r["tick"])
            if tier == 0 and f & FLAG_GATE_OPEN:
                o["gate_open_publish_while_closed"] += 1
            if tier == 0 and f & FLAG_KEEPER:
                o["keeper_publish_while_closed"] += 1
        elif ev == "AckReceived":
            s = str(r["status"])
            o["acks_by_status"][s] = o["acks_by_status"].get(s, 0) + 1
        elif ev == "RRPoked":
            o["pokes"] += 1
            o["pokes_while_closed"] += tier == 0
        elif ev == "RRPokeSkipped":
            k = SKIP.get(r["reason"], str(r["reason"]))
            o["skips_by_reason"][k] = o["skips_by_reason"].get(k, 0) + 1
            o["skips_while_closed"] += tier == 0
    o["not_in_events"] = ("LabelDropped(HOP_LOST), LearnLost, PublishStalled, KeeperPoked, rrCall and FlagsSet are not "
                          "among the decoded events (Reproduce.t.sol); timeouts are reproduce.json's")
    return o


# ---------------------------------------------------------------------------------------------------------------------
# D-6 vault (winner rule as point estimates)
# ---------------------------------------------------------------------------------------------------------------------

ARM_KEYS = {"A": "A (Equalize)", "C2": "C2 (STATIC)", "B": "B (FR-LAB)", "D": "D (FR-BASE)", "E": "E (FR-E trigger)"}


def beats(x: dict, y: dict) -> dict:
    """spec 8 winner rule on one tape: stuck(X) < stuck(Y) and idle(X) <= idle(Y) + 0.5 pp (50 bps)."""
    s = x["stuckSeconds"] < y["stuckSeconds"]
    i = x["idleBps"] <= y["idleBps"] + 50
    return {"stuck_s": [x["stuckSeconds"], y["stuckSeconds"]], "stuck_diff_s": x["stuckSeconds"] - y["stuckSeconds"],
            "idle_bps": [x["idleBps"], y["idleBps"]], "idle_diff_pp": (x["idleBps"] - y["idleBps"]) / 100,
            "stuck_lower": s, "idle_within_0.5pp": i, "x_beats_y": s and i,
            "ci_or_sign_test": "not applicable: one tape (one episode); C8 is a BANK-FORWARD rule"}


def vault(run1: dict, run2: dict, vj: dict) -> dict:
    a1 = {k: run1["arms"][v] for k, v in ARM_KEYS.items() if v in run1["arms"]}
    a2 = {k: run2["arms"][v] for k, v in ARM_KEYS.items() if v in run2["arms"]}
    rival = min(("C2", "D"), key=lambda k: (a1[k]["stuckSeconds"], k != "D"))
    b_wins = a1["B"]["stuckSeconds"] < a1[rival]["stuckSeconds"] and a1["B"]["idleBps"] <= a1[rival]["idleBps"] + 50
    out = {"run1": a1, "run2": a2,
           "foundry_verdict": {"rival": rival, "b_wins": b_wins, "equals_reproduce_json": (
               b_wins == run1["verdictBWins"] and {"C2": 1, "D": 3}[rival] == run1["verdictRivalArm"])},
           "comparisons_run1": {f"{x}_vs_{y}": beats(a1[x], a1[y]) for x, y in
                                (("B", "D"), ("B", "C2"), ("B", "A"), ("D", "A"), ("C2", "A"), ("D", "B"))},
           "comparisons_run2": {"E_vs_A": beats(a2["E"], a2["A"])},
           "run2_A_B_D_equal_run1": all(a1[k] == a2[k] for k in ("A", "B", "D"))}
    tw = vj["kelpdao_x1|board_b"]["total"]
    sk ={k: tw[k]["stuck_min"] * 60 for k in ("A", "E", "C2", "D", "B")}
    fd = {k: a1[k]["stuckSeconds"] for k in ("A", "C2", "D", "B")} | {"E": a2["E"]["stuckSeconds"]}
    out["float_twin_kelpdao_x1_board_b"] = {
        "stuck_s": sk, "idle_pct": {k: tw[k]["idle_pct"] for k in sk},
        "spread_s": max(sk.values()) - min(sk.values()),
        "every_arm_within_one_80s_tick": max(sk.values()) - min(sk.values()) <= TICK}
    out["foundry_spread"] = {"stuck_s": fd, "spread_s": max(fd.values()) - min(fd.values()),
                             "every_arm_within_one_80s_tick": max(fd.values()) - min(fd.values()) <= TICK,
                             "note": "the sketch had 12 depositor requests on KelpDAO at 1x; the Foundry probe 100 "
                                     "(the pre-registered stand-in, scaled; PREREG 8): the venues' physics differ"}
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Mini and demo (DEMO, no claims)
# ---------------------------------------------------------------------------------------------------------------------

def demo_summary(demo: dict) -> dict:
    h = demo["hero"]
    num = lambda k: np.array([v for v in h[k] if v is not None], float)  # noqa: E731
    net, em = num("netBp"), num("ensMinusRuleBp")
    return {"ticks": len(h["t"]), "market": h["market"], "venue": h["venue"],
            "netBp": {"median": float(np.median(net)), "min": float(net.min()), "max": float(net.max()),
                      "abs_median": float(np.median(np.abs(net))), "abs_max": float(np.abs(net).max()),
                      "nulls": sum(v is None for v in h["netBp"])},
            "ensMinusRuleBp": {"median": float(np.median(em)), "min": float(em.min()), "max": float(em.max())},
            "q90": {"min": float(min(h["q90"])), "max": float(max(h["q90"]))},
            "uPeak": {"min": float(min(h["uPeak"])), "max": float(max(h["uPeak"]))},
            "gate_utc": [[VC.utc(a), VC.utc(b)] for a, b in h["gate"]],
            "runs": {"team": sum(r["by"] == "team" for r in h["runs"]),
                     "foresight": sum(r["by"] == "foresight" for r in h["runs"]),
                     "utc": [[VC.utc(r["t"]), r["by"]] for r in h["runs"]]},
            "withdrawals_eth": [w["eth"] for w in h["withdrawals"]],
            "withdrawals_utc": [VC.utc(w["t"]) for w in h["withdrawals"]],
            "markers": [[VC.utc(m["t"]), m["label"]] for m in h["markers"]]}


# ---------------------------------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------------------------------

def run(paths: dict, seen: bool) -> dict:
    rep1, rep2 = (json.load(open(os.path.join(VC.ROOT, paths[k]))) for k in ("rep1", "rep2"))
    ev1, ev2 = (read_events(os.path.join(VC.ROOT, paths[k])) for k in ("ev1", "ev2"))
    pd = json.load(open(os.path.join(VC.ROOT, "research/v12/results/parity_d43.json")))
    tol = pd["tolerances"]
    kexp = pd["sets"]["kelp"]["declared"]["d43_hcap"]
    vj = json.load(open(os.path.join(VC.ROOT, "research/ensemble/vault.json")))
    res = json.load(open(os.path.join(VC.ROOT, "research/ensemble/results.json")))
    out = {"created_utc": VC.now_utc(), "definitions": __doc__, "inputs": {k: v for k, v in paths.items()},
           "inputs_sha256": {k: VC.sha256(os.path.join(VC.ROOT, v)) for k, v in paths.items()},
           "seen_data": seen, "tolerances": tol}
    S = {fr: scored(ev1, fr) for fr in ("frLab", "frBase")}
    S2 = {fr: scored(ev2, fr) for fr in ("frLab", "frBase", "frE")}
    sc = {"frLab": score_fr(S["frLab"], PREDS_LAB), "frBase": score_fr(S["frBase"], PREDS_BASE)}
    sc2 = {fr: score_fr(S2[fr], PREDS_LAB if fr == "frLab" else PREDS_BASE) for fr in S2}
    checks = {fr: chain_checks(S[fr], sc[fr], rep1["frs"][fr]) for fr in S}
    checks.update({f"run2.{fr}": chain_checks(S2[fr], sc2[fr], rep2["frs"][fr]) for fr in S2})
    checks["frBase_pub_equals_frLab_cp1"] = bool(np.array_equal(S["frBase"]["lanes"]["pub"], S["frLab"]["lanes"]["cp1"]))
    checks["run2_scored_equal_run1"] = {fr: all(np.array_equal(S[fr][k], S2[fr][k]) for k in ("T", "m", "yq"))
                                        and all(np.array_equal(S[fr]["lanes"][p], S2[fr]["lanes"][p]) for p in LANE_BITS)
                                        for fr in S}
    bad = {k: v for k, v in checks.items() if isinstance(v, dict) and not all(v.values())}
    out["checks"] = checks
    if bad:
        out["stop"] = f"recomputed scores differ from Reproduce.t.sol's summary: {bad}"
        return out
    out["scores"] = {"run1": sc, "run2": sc2}
    out["r_tape"] = {
        "per_predictor_frLab": compare_expected(sc["frLab"], kexp, tol),
        "ens_coverage": {"foundry": sc["frLab"]["pub"]["coverage"], "chain_expectation": kexp["halla"]["cov_alt"],
                         "float_twin": kexp["halla"]["cov_ref"]},
        "ens_over_cp1": ratio_vs(sc["frLab"], "pub", "cp1", kexp["halla"]["L90_alt"] / kexp["cp1"]["L90_alt"],
                                 kexp["halla"]["L90_ref"] / kexp["cp1"]["L90_ref"], None),
        "esn_over_esn_frz": ratio_vs(sc["frLab"], "esn", "frz",
                                     pd["sets"]["kelp"]["declared"]["esn_over_esn_frz"]["d43_hcap"]["alt"],
                                     pd["sets"]["kelp"]["declared"]["esn_over_esn_frz"]["d43_hcap"]["ref"],
                                     tol["esn_frz_rel"]),
        "ens_over_ens_frz": {"foundry": None, "float_twin": res["sets"]["kelp"]["ratio"]["halla/halla_frz"]["ratio"],
                             "note": "not computed: the frozen ensemble (ENS-FRZ, spec 3.6 off chain) needs the frozen "
                                     "Hedge weights from the committed InitState and LIN-FRZ from the committed words; no "
                                     "script computes it yet (ensfrz.py, DECLARE.md section 6). reproduce.json's "
                                     "lossRatioEnsOverFrzX1e4 is ENS over the FROZEN network lane (ESN-FRZ), a different "
                                     "quantity, and is not used in its place"},
        "ens_over_frz_lane": {"foundry": sc["frLab"]["pub"]["L90"] / sc["frLab"]["frz"]["L90"],
                              "note": "ENS over FRZ = the frozen network (ESN-FRZ), not over ENS-FRZ; reported because "
                                      "reproduce.json prints it; the PREREG names no expectation for it"},
    }
    out["r_tape"]["ens_over_cp1"]["per_predictor_l90_within_chain_expectation"] = {
        p: out["r_tape"]["per_predictor_frLab"][p]["chain_expectation"]["l90_within"] for p in ("pub", "cp1")}
    # tiers
    last = int(max(r["tick"] for r in ev1 if r["fr"] == "frLab"))
    gexp = pd["kelpdao_tier_change_ticks"]
    tl = {"frLab": gate_summary(tier_changes(ev1, "frLab"), last, gexp["B|b"]),
          "frBase": gate_summary(tier_changes(ev1, "frBase"), last, gexp["D|b"])}
    for fr in tl:
        tl[fr]["tier_at_rgate_equals_reproduce_json"] = tl[fr]["tier_at_rgate_fr_ticks"] == rep1["frs"][fr][
            "tierAtRGateTicks"]
    tl["run2_changes_equal_run1"] = {fr: tier_changes(ev2, fr) == tier_changes(ev1, fr) for fr in ("frLab", "frBase")}
    out["tiers"] = tl
    ta = tier_after_tick(tier_changes(ev1, "frLab"), last)
    ep = eprocess(S["frLab"])
    out["eprocess"] = eproc_summary(ep, pd["eprocess_scaled_ens_vs_cp1"]["kelp"], ta)
    out["eprocess"]["expected_bets"] = {k: pd["A5_kelpdao_eprocess_bets"][k]["bets"] for k in ("d43_hcap", "off")}
    out["eprocess"]["onchain_eMin_at_tier_changes"] = [
        {"tick": c["tick"], "to": c["to"], "eMin_log10E": c["eMin_log10E"],
         "recomputed_log10E": path_at(ep["steps"], ep["path"], c["tick"]) / math.log(10)}
        for c in tl["frLab"]["changes"]]
    out["d1_hedge_weights"] = d1_weights(hx_weights(ev1))
    out["d2_network_effect"] = d2_effect(committed(ev1), hx_weights(ev1), ta)
    out["d4_coverage"] = {"frLab": d4_strata(S["frLab"], PREDS_LAB), "frBase": d4_strata(S["frBase"], PREDS_BASE)}
    out["ratios_joint_block"] = ratio_cis(S["frLab"], (("pub", "cp1"), ("esn", "cp1"), ("cp3", "cp1"), ("esn", "frz"),
                                                        ("esn", "lin"), ("pub", "lin")))
    out["ratios_joint_block"]["d10_label"] = ("KelpDAO only: one day, a shock where the fast rule CP3 also wins "
                                              "(research section only; spec 11 item 1, PREREG D-10)")
    out["ratios_joint_block"]["cp3_also_wins"] = sc["frLab"]["cp3"]["L90"] < sc["frLab"]["cp1"]["L90"]
    out["ratios_float_twin"] = {p: res["sets"]["kelp"]["ratio"][p]["ratio"] for p in
                                ("halla/cp1", "esn/cp1", "cp3/cp1", "esn/esn_frz", "esn/lin")}
    out["operations"] = {"run1": {fr: operations(ev1, fr) for fr in ("frLab", "frBase")},
                         "run2": {fr: operations(ev2, fr) for fr in ("frLab", "frBase", "frE")},
                         "timeouts": {fr: rep1["frs"][fr]["timeouts"] for fr in ("frLab", "frBase")},
                         "timeouts_run2_frE": rep2["frs"]["frE"]["timeouts"]}
    out["vault"] = vault(rep1, rep2, vj)
    if paths.get("demo"):
        out["demo"] = demo_summary(json.load(open(os.path.join(VC.ROOT, paths["demo"]))))
    return out


REAL = {"rep1": "reports/reproduce.json", "rep2": "reports/reproduce-run2.json",
        "ev1": "reports/reproduce/events.jsonl", "ev2": "reports/reproduce/events-run2.jsonl",
        "demo": "reports/demo/demo.json"}
FIXTURE = {"rep1": "reports/tmp/reproduce-fixture.json", "rep2": "reports/tmp/reproduce-fixture-run2.json",
           "ev1": "reports/tmp/reproduce-fixture-events.jsonl", "ev2": "reports/tmp/reproduce-fixture-events-run2.jsonl"}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--fixture", help="score the synthetic fixture (no seen data) and write here")
    a = ap.parse_args()
    if a.fixture:
        res = run(FIXTURE, seen=False)
        dst = a.fixture
    else:
        lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "boot.py"))
        res = run(REAL, seen=True)
        res["lock"] = lock
        dst = os.path.join(VC.RESULTS, "tape_test.json")
    with open(dst, "w") as f:
        json.dump(VC.clean(res), f, indent=1)
        f.write("\n")
    print("stop:" if "stop" in res else "checks pass;", res.get("stop", ""), "written", dst)


if __name__ == "__main__":
    main()
