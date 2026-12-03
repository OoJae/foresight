"""DECLARE-6.md: a warm-start cross-check of the Python chain-semantics recomputation against the Solidity. It predicts
what `make warmstart` (test/integration/WarmStart.t.sol) ends with for FR-LAB (MODEL) and FR-BASE (BASELINE) on
july-train, under (i) spec D43 as committed (the Hedge and the board score the raw lanes) and (ii) spec D44 (the
Hedge and the board score the store value min(lane, 2^15)). POST HOC (D44 was chosen after DECLARE-5's numbers were
seen). A cross-check of the recomputation, not a skill result; nothing is tuned.

    cd research && .venv/bin/python v12/warmstart_predict.py        # writes v12/results/warmstart_predict.json
    cd research && .venv/bin/python v12/warmstart_predict.py --compare <summary.json> --mode d44
        # compares a stored prediction with a warm-start summary (reads no tape)

What is emulated (DECLARE-6 section 2):
- the lanes: parity_d43.run_tape_q on july-train, cold from S0.1c's persistence init (theta 0, a uniform Hedge),
  with the Q24 parameters of deploy/fr-params.json (checked), commit Q.q15Wide; mode (i) is parity_d43's "d43"
  (hedge_cap None), mode (ii) its "d43_hcap" (hedge_cap 2^15). FR-BASE publishes CP1 (BASELINE's lane 192 is CP1:
  the Aave hand rule is off with handA = 2.0), and its CP1 is the same function of u and y as FR-LAB's;
- the chain's tick numbering: S0.1c row k is chain tick k + 1 (TapeTick 0 is the init tick and commits nothing), so
  the label of row k matures and is scored at tick k + 1 + H;
- the board (ForesightScore.scoreV12, closeBlockV12, windowStatsV12, eprocessV12, evaluateV12), in integers: per
  scored tick, the labels in slot order (the tape's roles M1, M2, L), each adding 10 rho of the published lane and of
  CP1 and the covered bit to the open block of 64 labels (a block closes mid-tick when it fills); at a block close the
  window (the last 8 blocks) and its bits (loss floor on CP1, coverage in the open band and in the stay band); after
  the tick's labels, the scaled-Delta e-process lane T mod H (num = sum (L_CP1 - L_pub), den = sum 9 |q_pub - q_CP1|;
  no bet when den = 0), then the tier rule with hysteresis. Under (i) the losses and den use the lanes as committed
  (up to 65,535); under (ii) every lane the board scores is read as min(lane, 2^15). Coverage (y <= lane) is the same
  under both.

What is left out (DECLARE-6 section 3): the fixed-point brain (ESN and LIN come from S0.1c's float reservoir, float
features and float NLMS with eta at its Q24 value), u and y as the chain rounds them (here rint of S0.1c's float u and
per-tick peak; the chain divides the wei totals half to even into Q24 and then rounds to Q15), FRZ (scored into the
block's FRZ sum, which no tier quantity reads), and every integrity input (gaps, drift strikes, dropped labels, lost
hops: none is modelled, so the integrity test always passes here).
"""
from __future__ import annotations

import argparse
import copy
import json
import os
import subprocess
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402
import parity as PA  # noqa: E402
import parity_d43 as PD  # noqa: E402

T0 = time.time()
STUDY = "S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)"
CHECK = "warm-start cross-check of the recomputation (DECLARE-6), july-train REPLAY, not a skill result"
PARAMS = os.path.join(VC.ROOT, "deploy", "fr-params.json")
SOL_REF = "612bb0c"  # the committed Solidity warm start (spec D43 as committed)
SOL_PATH = "reports/warmstart/summary.json"
ROLES = ("M1", "M2", "L")  # tape/tapelib.ts ROLES: slot order of the warm start

# FRStorage constants (src/reactive/lib/FRStorage.sol)
H = 8
Q15 = 1 << 15
Q24 = 1 << 24
BLOCK_LABELS = 64
WINDOW_BLOCKS = 8
TIER_CLOSED, TIER_CALIBRATED, TIER_EARNED = 0, 1, 2
R_OK, R_INTEGRITY, R_NO_EVIDENCE, R_MISCALIBRATED, R_EVIDENCE, R_EVIDENCE_LOST = 0, 1, 2, 4, 5, 6
B_LOSS_OK, B_COV_OPEN, B_COV_STAY = 1 << 1, 1 << 4, 1 << 5
ONS_C_Q24 = 37_225_304
LAMBDA_MAX_Q24 = 1 << 23
LOGE_MAX, LOGE_MIN = (1 << 47) - 1, -(1 << 47)
A_MAX = (1 << 56) - 1
MODES = {"d43": {"hedge_cap": None, "score_cap": None}, "d44": {"hedge_cap": Q15, "score_cap": Q15}}
MODE_TEXT = {"d43": "(i) spec D43 as committed: parity_d43 mode d43, the Hedge and the board score the raw lanes",
             "d44": "(ii) spec D44: parity_d43 mode d43_hcap, the Hedge and the board score min(lane, 2^15)"}


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


# ---------------------------------------------------------------------------------------------------------------------
# The e-process (ForesightScore.eprocessV12), in integers
# ---------------------------------------------------------------------------------------------------------------------

def sdiv(a: int, b: int) -> int:
    """EVM sdiv: truncation toward zero."""
    q = abs(a) // abs(b)
    return q if (a >= 0) == (b > 0) else -q


def ln1p_q24(x48: int) -> int:
    """Q.ln1pQ24 / eprocessV12's written-out series: x = x48 << 16 (Q64), t = x / (2 + x) truncated, odd terms t^k / k
    to k = 23 (each truncated), floor(2 sum / 2^40)."""
    x = x48 << 16
    t = sdiv(x << 64, (1 << 65) + x)
    t2 = (t * t) >> 64
    term = t
    s = t
    for k in range(3, 24, 2):
        term = (term * t2) >> 64
        s += sdiv(term, k)
    return (s << 1) >> 40


def eproc_step(lane: tuple, num: int, den: int) -> tuple:
    """One lane step (den > 0): d = floor(2^24 num / den) clamped to [-1, 1]; ln E += ln1p(lambda d); z = floor(d 2^24 /
    (2^24 + floor(lambda d / 2^24))); A += floor(z^2 / 2^24); lambda <- clamp(lambda + floor(c z / A), 0, 1/2)."""
    logE, lam, A = lane
    d = (num << 24) // den
    d = max(-Q24, min(Q24, d))
    x48 = lam * d
    logE += ln1p_q24(x48)
    z = (d << 24) // (Q24 + (x48 >> 24))
    A += (z * z) >> 24
    lam = max(0, min(LAMBDA_MAX_Q24, lam + (ONS_C_Q24 * z) // A))
    logE = max(LOGE_MIN, min(LOGE_MAX, logE))
    A = min(A, A_MAX)
    return logE, lam, A


class EProcess:
    """Sixteen lanes (E = 1, lambda = 0, A = 1) and the shadow word (floor(ln E 2^10), offset binary)."""

    def __init__(self, h: int = H):
        self.h = h
        self.lanes = [(0, 0, Q24) for _ in range(16)]
        self.shadow = [32_768] * 16

    def emin_q10(self) -> int:
        return min(self.shadow[: self.h]) - 32_768

    def step(self, j: int, num: int, den: int) -> int:
        if den == 0:
            return self.emin_q10()
        self.lanes[j] = eproc_step(self.lanes[j], num, den)
        self.shadow[j] = max(-32_768, min(32_767, self.lanes[j][0] >> 14)) + 32_768
        return self.emin_q10()


# ---------------------------------------------------------------------------------------------------------------------
# The board (blocks, window, bits, evaluate)
# ---------------------------------------------------------------------------------------------------------------------

def loss10(y: int, q: int) -> int:
    return 9 * (y - q) if y >= q else q - y


def window_stats(win: list) -> tuple:
    """windowStatsV12: (ratio Q24, coverage Q24 floored, n, CP1 loss)."""
    l_pub, l_ref, cov_n, n = win
    if l_ref == 0:
        ratio = Q24 if l_pub == 0 else (1 << 32) - 1
    else:
        ratio = min((l_pub << 24) // l_ref, (1 << 32) - 1)
    cov = 0 if n == 0 else (cov_n << 24) // n
    return ratio, cov, n, l_ref


class Board:
    """One scoreboard of ForesightScore (kind 1), from resetBoard."""

    def __init__(self, tp: dict, h: int = H):
        self.tp, self.h = tp, h
        self.tier, self.reason = TIER_CLOSED, R_NO_EVIDENCE
        self.blocks_done = self.n_labels = self.bits = self.e_min_q10 = 0
        self.blk = [0, 0, 0, 0]  # 10-rho sums of pub and CP1, covered, labels
        self.done: list = []
        self.win = [0, 0, 0, 0]
        self.ep = EProcess(h)
        self.changes: list = []
        self.covered = self.scored = 0
        self.ticks_open = 0
        self.first_calibrated = 0

    def _close_block(self):
        self.done.append(tuple(self.blk[:3]))
        last = self.done[-WINDOW_BLOCKS:]
        self.win = [sum(b[0] for b in last), sum(b[1] for b in last), sum(b[2] for b in last),
                    BLOCK_LABELS * len(last)]
        self.blocks_done += 1
        _, cov, n, l_ref = window_stats(self.win)
        tp = self.tp
        bits = 0
        if l_ref * 512 >= tp["lossMinQ24"] * 10 * n:
            bits |= B_LOSS_OK
        if tp["covOpenLoQ24"] <= cov <= tp["covOpenHiQ24"]:
            bits |= B_COV_OPEN
        if tp["covCloseLoQ24"] <= cov <= tp["covCloseHiQ24"]:
            bits |= B_COV_STAY
        self.bits = bits
        self.blk = [0, 0, 0, 0]

    def score_tick(self, T: int, labels: list, cap) -> None:
        """labels: [(y, q_pub, q_cp1)] in slot order (Q15 ints). cap: None (lanes as committed) or 2^15."""
        num = den = 0
        for y, qp, qc in labels:
            covered = int(y <= qp)
            if cap is not None:
                qp, qc = min(qp, cap), min(qc, cap)
            lp, lc = loss10(y, qp), loss10(y, qc)
            b = self.blk
            b[0] += lp
            b[1] += lc
            b[2] += covered
            b[3] += 1
            if b[3] == BLOCK_LABELS:
                self._close_block()
            num += lc - lp
            den += 9 * abs(qp - qc)
            self.n_labels += 1
            self.covered += covered
            self.scored += 1
        if den != 0:
            self.e_min_q10 = self.ep.step(T % self.h, num, den)
        self._evaluate(T)

    def _evaluate(self, T: int) -> None:
        tp = self.tp
        e_min = self.e_min_q10 << 14
        frm, to = self.tier, TIER_CLOSED
        if self.blocks_done < WINDOW_BLOCKS or self.n_labels < tp["minLabelsPerH"] * self.h or not self.bits & B_LOSS_OK:
            reason = R_NO_EVIDENCE
        elif not self.bits & (B_COV_OPEN if frm == TIER_CLOSED else B_COV_STAY):
            reason = R_MISCALIBRATED
        elif frm == TIER_EARNED:
            to = TIER_CALIBRATED if e_min < tp["eCloseQ24"] else TIER_EARNED
            reason = R_OK if to == TIER_EARNED else R_EVIDENCE_LOST
        else:
            to = TIER_EARNED if e_min >= tp["eOpenQ24"] else TIER_CALIBRATED
            reason = R_EVIDENCE if to == TIER_EARNED else R_OK
        if to != frm:
            ratio, cov, _, _ = window_stats(self.win)
            self.changes.append({"tick": T, "from": frm, "to": to, "reason": reason, "ratioQ24": ratio,
                                 "coverageQ24": cov, "eMinQ24": e_min})
            if to >= TIER_CALIBRATED and not self.first_calibrated:
                self.first_calibrated = T
        self.tier, self.reason = to, reason

    def summary(self) -> dict:
        ratio, cov, n, _ = window_stats(self.win)
        ch = self.changes
        return {"tier": self.tier, "reason": self.reason, "blocksDone": self.blocks_done, "scoredLabels": self.scored,
                "coveredLabels": self.covered, "coverageBps": (self.covered * 10_000) // max(self.scored, 1),
                "windowCovered": self.win[2], "windowLabels": n, "windowCoverageQ24": cov,
                "windowRatioPubOverCp1Q24": ratio, "eMinQ10": self.e_min_q10, "eMinQ24": self.e_min_q10 << 14,
                "firstCalibratedTick": self.first_calibrated, "ticksCalibratedOrAbove": self.ticks_open,
                "reachedCalibrated": any(c["to"] >= TIER_CALIBRATED for c in ch),
                "reachedEarned": any(c["to"] == TIER_EARNED for c in ch),
                "tierChangeTick": [c["tick"] for c in ch], "tierChangeFrom": [c["from"] for c in ch],
                "tierChangeTo": [c["to"] for c in ch], "tierChangeReason": [c["reason"] for c in ch],
                "tierChanges": ch}


def replay_board(tp: dict, yq: np.ndarray, yok: np.ndarray, pub: np.ndarray, cp1: np.ndarray, order: list, cap,
                 n_ticks: int, h: int = H) -> dict:
    """Rows k of (K, M) arrays are chain ticks k + 1; the label of row k is scored at tick k + 1 + h. Ticks 1..n_ticks
    are played; `order` gives the rows' market columns in slot order."""
    b = Board(tp, h)
    for T in range(1, n_ticks + 1):
        k = T - 1 - h
        if k >= 0:
            labels = [(int(yq[k, m]), int(pub[k, m]), int(cp1[k, m])) for m in order if yok[k, m]]
            if labels:
                b.score_tick(T, labels, cap)
        if b.tier >= TIER_CALIBRATED:
            b.ticks_open += 1
    return b.summary()


# ---------------------------------------------------------------------------------------------------------------------
# Comparison with a Solidity warm-start summary
# ---------------------------------------------------------------------------------------------------------------------

INSTANCES = (("frLab", "MODEL"), ("frBase", "BASELINE"))


def compare(pred: dict, sol: dict) -> dict:
    """pred: replay_board's summary; sol: WarmStart.t.sol's summary block of the same instance."""
    rows = lambda s: list(zip(s["tierChangeTick"], s["tierChangeFrom"], s["tierChangeTo"], s["tierChangeReason"]))  # noqa: E731
    a, b = rows(pred), rows(sol)
    first = None
    for i in range(max(len(a), len(b))):
        x = a[i] if i < len(a) else None
        y = b[i] if i < len(b) else None
        if x != y:
            first = {"index": i, "python": x, "solidity": y}
            break
    keys = ("tier", "reason", "windowCovered", "windowLabels", "eMinQ24", "blocksDone", "scoredLabels",
            "coveredLabels", "firstCalibratedTick", "ticksCalibratedOrAbove", "windowCoverageQ24",
            "windowRatioPubOverCp1Q24")
    eq = {k: {"python": pred.get(k), "solidity": sol.get(k), "equal": pred.get(k) == sol.get(k)} for k in keys}
    return {"tier_changes_equal": a == b, "n_changes": {"python": len(a), "solidity": len(b)},
            "first_disagreement": first, "fields": eq,
            "agree": a == b and all(eq[k]["equal"] for k in ("tier", "reason", "windowCovered", "windowLabels",
                                                              "eMinQ24"))}


def compare_markets(pm: dict, sm: dict) -> dict:
    """End theta (Q24, [ESN, CP1, LIN, FRZ, CP2, CP3, ENS]) and Hedge (log-weights, cached weights) per market."""
    out = {}
    for role, p in pm.items():
        s = sm.get(role, {})
        r = {}
        for i, name in enumerate(("esn", "cp1", "lin", "frz", "cp2", "cp3", "ens")):
            pv, sv = p["thetaQ24"][i], (s.get("thetaQ24") or [None] * 7)[i]
            r[f"theta_{name}"] = {"python": pv, "solidity": sv, "equal": pv == sv}
        for k in ("hedgeLogWeightsQ24", "hedgeMixQ15", "n", "covered"):
            r[k] = {"python": p.get(k), "solidity": s.get(k), "equal": p.get(k) == s.get(k)}
        out[role] = r
    return out


def sol_summary(ref: str = SOL_REF, path: str | None = None) -> dict:
    if path:
        with open(path) as f:
            return json.load(f)
    txt = subprocess.run(["git", "show", f"{ref}:{SOL_PATH}"], cwd=VC.ROOT, check=True, capture_output=True,
                         text=True).stdout
    return json.loads(txt)


def compare_file(pred_path: str, sol: dict, mode: str) -> dict:
    with open(pred_path) as f:
        pred = json.load(f)
    out = {}
    for inst, _ in INSTANCES:
        p = pred["predictions"][mode][inst]
        out[inst] = compare(p["board"], sol[inst])
        out[inst]["markets"] = compare_markets(p["markets"], sol[inst].get("markets", {}))
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------------------------------

def load_params() -> dict:
    with open(PARAMS) as f:
        return json.load(f)


def check_params(fp: dict, qp: dict) -> dict:
    """The recomputation's Q24 parameters equal deploy/fr-params.json's, and the hand rule is off."""
    m, e = fp["model"], fp["ens"]
    rows = {"H": (m["H"], H), "gammaCpQ24": (m["gammaCpQ24"], qp["gamma_cp"][0]),
            "gammaCp2Q24": (e["gammaCp2Q24"], qp["gamma_cp"][1]), "gammaCp3Q24": (e["gammaCp3Q24"], qp["gamma_cp"][2]),
            "gammaModelQ24": (m["gammaModelQ24"], qp["gamma_net"]), "gammaLinQ24": (m["gammaLinQ24"], qp["gamma_lin"]),
            "gammaEnsQ24": (e["gammaEnsQ24"], qp["gamma_ens"]), "betaQ24": (e["betaQ24"], qp["beta"]),
            "alphaQ24": (e["alphaQ24"], qp["alpha"]), "etaQ24": (m["etaQ24"], qp["eta"]),
            "linEtaQ24": (m["linEtaQ24"], qp["eta_lin"]), "theta0_cp": (0, qp["theta0_cp"]),
            "handAQ24_off": (m["handAQ24"] > Q24, True)}
    return {k: {"params": a, "recomputation": b, "equal": a == b} for k, (a, b) in rows.items()}


def markets_block(ids: list, roles: dict, st: dict, model: bool) -> dict:
    """End theta per market in the chain's order [ESN, CP1, LIN, FRZ, CP2, CP3, ENS] (FRZ: not computed, None) and the
    Hedge book [CP1, CP2, CP3, ESN, LIN]; FR-BASE keeps only theta_CP1 (the others stay 0) and a uniform book."""
    out = {}
    for mid in ids:
        th = st["th"]
        if model:
            t = [th["esn"].get(mid, 0), th["cp1"].get(mid, 0), th["lin"].get(mid, 0), None, th["cp2"].get(mid, 0),
                 th["cp3"].get(mid, 0), st["hedge"]["th"].get(mid, 0)]
            v = st["hedge"]["v"].get(mid, [0] * 5)
            mm = st["hedge"]["m"].get(mid, [Q15] * 5)
        else:
            t = [0, th["cp1"].get(mid, 0), 0, 0, 0, 0, 0]
            v, mm = [0] * 5, [Q15] * 5
        out[roles[mid]] = {"marketId": mid, "thetaQ24": t, "hedgeLogWeightsQ24": list(v), "hedgeMixQ15": list(mm)}
    return out


def main():
    lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "parity.py"), os.path.join(HERE, "parity_d43.py"))
    import ens_common as C  # noqa: E402
    import predictors as P  # noqa: E402

    C.CACHE = os.path.join(VC.CACHE, "ens_reservoir")  # S0.1c's reservoir cache, redirected (as twin.py)
    ch = C.unlock_oos()
    chosen = ch["chosen"]
    qp = PA.q24_params(chosen)
    fp = load_params()
    tp = fp["tiers"]
    pchk = check_params(fp, qp)
    if not all(r["equal"] for r in pchk.values()):
        raise SystemExit(f"the recomputation's parameters differ from deploy/fr-params.json: {pchk}")
    data = C.load(("train",))
    ctx = data.sets["train"][0]
    ids = [i.lower() for i in ctx.ids]
    with open(os.path.join(VC.ROOT, "tape", "raw", "july-train", "manifest.json")) as f:
        man = json.load(f)
    role_of = {m["id"].lower(): m["role"] for m in man["markets"]}
    order = [ids.index(next(i for i in ids if role_of[i] == r)) for r in ROLES]
    K = len(ctx.t)
    log(f"loaded july-train: K = {K} rows, markets {[role_of[i] for i in ids]}, slot order {ROLES} -> columns {order}")
    # stop rule: row k is chain tick k + 1 (tapeTime fromTime + 80 (k + 1)); 5,400 ticks as the warm start plays
    times_ok = K == 5400 and all(int(ctx.t[k]) == int(man["fromTime"]) + VC.TICK * (k + 1) for k in range(K))
    if not times_ok:
        raise SystemExit("july-train rows do not map to chain ticks 1..5400")
    st0 = P.init_state(P.Cfg.from_choice(ch), data.scaler)
    par_q = {"eta": qp["eta"] / PA.Q24, "eta_lin": qp["eta_lin"] / PA.Q24, "gamma_cp": qp["gamma_cp"],
             "gamma_net": qp["gamma_net"], "gamma_lin": qp["gamma_lin"], "beta": qp["beta"],
             "gamma_ens": qp["gamma_ens"], "theta0_cp": qp["theta0_cp"]}
    yq, yok = PA.labels_q15(ctx.y)
    with open(os.path.join(VC.RESULTS, "parity_d43.json")) as f:
        declared = json.load(f)["sets"]["train"]["declared"]

    res = {"created_utc": VC.now_utc(), "lock": lock, "study": STUDY, "check": CHECK, "definitions": __doc__,
           "params_check": pchk, "tier_params": tp, "ticks": K, "slot_order": list(ROLES),
           "tick_map": "S0.1c row k = chain tick k + 1; the label of row k is scored at tick k + 1 + H",
           "modes": MODE_TEXT, "stop_rules": {"rows_are_chain_ticks_1_to_5400": bool(times_ok)}, "predictions": {}}
    lanes = {}
    for mode, cfg in MODES.items():
        st = PA.new_state(st0.w["esn"], st0.w["lin"], "chain")
        fc = PD.run_tape_q(ctx, st, par_q, P, P.design, PD.q15_wide_np, hedge_cap=cfg["hedge_cap"])
        lanes[mode] = fc
        # stop rule: the lanes are parity_d43's train lanes (its declared train rows reproduced exactly)
        pm = "d43" if mode == "d43" else "d43_hcap"
        again = PA.compare_set(ctx.y, {"halla": fc["halla"] / PA.Q15, "cp1": fc["cp1"] / PA.Q15},
                               {"halla": fc["halla"] / PA.Q15, "cp1": fc["cp1"] / PA.Q15}, preds=("halla", "cp1"))
        same = all(again[p]["L90_alt"] == declared[pm][p]["L90_alt"] and again[p]["cov_alt"] == declared[pm][p]["cov_alt"]
                   for p in ("halla", "cp1"))
        res["stop_rules"][f"{mode}_lanes_equal_parity_d43_train_{pm}"] = bool(same)
        if not same:
            raise SystemExit(f"mode {mode}: the train lanes do not reproduce parity_d43.json's {pm} rows")
        pred = {}
        for inst, kind in INSTANCES:
            pub = fc["halla"] if kind == "MODEL" else fc["cp1"]
            board = replay_board(tp, yq, yok, pub, fc["cp1"], order, cfg["score_cap"], K)
            mk = markets_block(ids, role_of, st, kind == "MODEL")
            for m_i, mid in enumerate(ids):
                ok = yok[:, m_i]
                mk[role_of[mid]]["n"] = int(ok.sum())
                mk[role_of[mid]]["covered"] = int((ok & (yq[:, m_i] <= pub[:, m_i])).sum())
            pred[inst] = {"mode": kind, "board": board, "markets": mk}
            log(f"{mode} {inst}: {len(board['tierChangeTick'])} tier changes, end tier {board['tier']} reason "
                f"{board['reason']}, window {board['windowCovered']}/{board['windowLabels']}, eMinQ24 {board['eMinQ24']}")
        pred["lanes_gt_one"] = {p: int((fc[p] > PA.Q15).sum()) for p in PA.EXPERTS + ("halla",)}
        res["predictions"][mode] = pred
    # (i) and (ii) differ only through lanes above 2^15: where they differ, information
    res["d43_vs_d44_lanes"] = {p: int((lanes["d43"][p] != lanes["d44"][p]).sum()) for p in PA.EXPERTS + ("halla",)}
    p = VC.write_json("warmstart_predict.json", res)
    log("prediction written", p)

    # ---- (i) against the committed Solidity warm start (after the prediction is on disk)
    sol = sol_summary()
    res["check_i_against_solidity"] = {"ref": f"git show {SOL_REF}:{SOL_PATH}",
                                       "result": compare_file(p, sol, "d43")}
    VC.write_json("warmstart_predict.json", res)
    for inst, _ in INSTANCES:
        r = res["check_i_against_solidity"]["result"][inst]
        log(f"(i) {inst}: agree {r['agree']}, changes equal {r['tier_changes_equal']} {r['n_changes']}, "
            f"first disagreement {r['first_disagreement']}")
        log("    ", {k: (v["python"], v["solidity"]) for k, v in r["fields"].items() if not v["equal"]})


def cli():
    ap = argparse.ArgumentParser()
    ap.add_argument("--compare", help="a warm-start summary.json to compare with the stored prediction")
    ap.add_argument("--mode", default="d44", choices=tuple(MODES))
    a = ap.parse_args()
    if a.compare:
        r = compare_file(os.path.join(VC.RESULTS, "warmstart_predict.json"), sol_summary(path=a.compare), a.mode)
        print(json.dumps(VC.clean(r), indent=1))
        return
    main()


if __name__ == "__main__":
    cli()
