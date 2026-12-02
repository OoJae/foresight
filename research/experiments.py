"""S0.1 experiments: tune on july-train only, then evaluate on july-holdout, kelpdao and bank-v0 with state carried over.

    .venv/bin/python experiments.py            # full run; writes research/results/*.json, config.json, weights_float.json

Every hyperparameter is chosen on july-train (prequential, test-then-train), with an equal budget of 24 evaluated
configurations per predictor family. Evaluation tapes are never used for any choice.
"""
from __future__ import annotations

import json
import math
import os
import pickle
import sys
import time
from dataclasses import dataclass

import numpy as np

import model as Mdl
from model import (D, DAGGER, FEATURE_NAMES, N_F, N_RES, FeatureScaler, HeadState, Reservoir, TapeFeatures, aci,
                   clamp_q, features, labels, nlms, ons_lanes, persistence_init, pinball, run_reservoir)
from tape import build_stream, load_tape

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
CACHE = os.path.join(HERE, "cache")
RESULTS = os.path.join(HERE, "results")
TICK = 80
HS = [8, 12, 16]
ETAS = [0.01, 0.02, 0.04]
LEAKS = [1, 2]
GAMMAS = [0.001, 0.002, 0.005, 0.01]
LIN_ETAS = [0.005, 0.01, 0.02, 0.04, 0.08, 0.16]  # 6 x 4 gammas = 24 configs (equal budget)
CP_GAMMAS_WIDE = [0.0005, 0.001, 0.002, 0.003, 0.005, 0.0075, 0.01, 0.02]  # x 3 theta0 = 24 configs
CP_THETA0 = [0.0, 0.01, 0.02]
HAND_A = [0.92, 0.94, 0.95, 0.96, 0.97, 0.98]
HAND_B = [0.01, 0.02, 0.04, 0.08]  # 6 x 4 = 24 configs
MIN_LEAD_TICKS = 9  # one RR minGap (~12 min) at 80 s ticks
EVENT_U = 0.99
SEEDS_EXTRA = 4


def log(*a):
    print(*a, flush=True)


# ---------------------------------------------------------------------------------------------------------------------
# Loading
# ---------------------------------------------------------------------------------------------------------------------

def tape_features(name: str) -> TapeFeatures:
    os.makedirs(CACHE, exist_ok=True)
    p = os.path.join(CACHE, name.replace("/", "_") + ".pkl")
    man_p = os.path.join(ROOT, "tape", "raw", name, "manifest.json")
    sha = json.load(open(man_p))["sha256"]
    if os.path.exists(p):
        obj = pickle.load(open(p, "rb"))
        if obj.get("sha") == sha and obj.get("v") == Mdl.FEATURES_VERSION:
            return obj["tf"]
    t = load_tape(name)
    ticks, info = build_stream(t)
    tf = features(name, t.ids, ticks, info["u0"], info["aave_u0"])
    pickle.dump({"sha": sha, "v": Mdl.FEATURES_VERSION, "tf": tf}, open(p, "wb"))
    return tf


def bank_names() -> list[str]:
    p = os.path.join(ROOT, "tape", "raw", "bank-v0", "manifest.json")
    if not os.path.exists(p):
        return []
    man = json.load(open(p))
    return [f"bank-v0/{e['episode']}" for e in sorted(man["episodes"], key=lambda e: e["onset"])]


# ---------------------------------------------------------------------------------------------------------------------
# Design matrices and sequential runs
# ---------------------------------------------------------------------------------------------------------------------

def design(tf: TapeFeatures, X: np.ndarray, scaler: FeatureScaler, drop: list[int] | None = None):
    fs = scaler(tf.f)
    if drop:
        fs = fs.copy()
        fs[..., drop] = 0.0
    K, M = tf.u.shape
    one = np.ones((K, M, 1))
    Z = np.concatenate([X, fs, one], axis=2)
    F = np.concatenate([fs, one], axis=2)
    return Z, F


def run_head(Zs: list[np.ndarray], ys: list[np.ndarray], H: int, w0: np.ndarray, eta: float, freeze_from: int) -> tuple[list[np.ndarray], list[np.ndarray]]:
    """Sequential NLMS pinball over a list of tapes. Bias frozen for tapes with index >= freeze_from.
    Returns raw predictions per tape and the weights at the end of each tape."""
    w = w0.copy()
    outs, ws = [], []
    for ti, (Z, y) in enumerate(zip(Zs, ys)):
        K, M, _ = Z.shape
        q = np.zeros((K, M))
        fb = ti >= freeze_from
        for k in range(K):
            q[k] = Z[k] @ w
            j = k - H
            if j >= 0:
                for m in range(M):
                    yy = y[j, m]
                    if yy != yy:
                        continue
                    z = Z[j, m]
                    qq = float(w @ z)
                    g = eta * (0.9 - (1.0 if yy < qq else 0.0)) / (Mdl.EPS + float(z @ z))
                    dw = g * z
                    if fb:
                        dw[-1] = 0.0
                    w = np.clip(w + dw, -8.0, 8.0)
        outs.append(q)
        ws.append(w.copy())
    return outs, ws


class ThetaBook:
    """Per-market-id ACI offsets carried across tapes."""

    def __init__(self, theta0: float = 0.0):
        self.th: dict[str, float] = {}
        self.theta0 = theta0
        self.hits = 0

    def run(self, ids: list[str], q_raw: np.ndarray, y: np.ndarray, H: int, gamma: float) -> np.ndarray:
        th0 = np.array([self.th.get(i, self.theta0) for i in ids])
        qs, th, hits = aci(q_raw, y, H, gamma, th0)
        for i, v in zip(ids, th):
            self.th[i] = float(v)
        self.hits += hits
        return qs


def calibrated(tfs: list[TapeFeatures], q_raws: list[np.ndarray], ys: list[np.ndarray], H: int, gamma: float,
               theta0: float = 0.0, book: ThetaBook | None = None) -> list[np.ndarray]:
    book = book or ThetaBook(theta0)
    return [book.run(tf.ids, q, y, H, gamma) for tf, q, y in zip(tfs, q_raws, ys)]


def loss_sum(qs: list[np.ndarray], ys: list[np.ndarray]) -> tuple[float, int]:
    tot, n = 0.0, 0
    for q, y in zip(qs, ys):
        ok = ~np.isnan(y)
        tot += float(pinball(y[ok], clamp_q(q[ok])).sum())
        n += int(ok.sum())
    return tot, n


def hand_rule(q_cp: np.ndarray, u: np.ndarray, ua: np.ndarray, a: float, b: float) -> np.ndarray:
    bump = np.where(ua[:, None] >= a, u + b, -np.inf)
    return np.maximum(q_cp, bump)


# ---------------------------------------------------------------------------------------------------------------------
# Decision metrics
# ---------------------------------------------------------------------------------------------------------------------

def crossing_events(uh: np.ndarray, level: float = EVENT_U, quiet_ticks: int = 45) -> list[tuple[int, int]]:
    """(tick, market) where uHist crosses `level` after at least `quiet_ticks` (1 h) strictly below it."""
    K, M = uh.shape
    out = []
    for m in range(M):
        below = 0
        for k in range(K):
            if uh[k, m] >= level:
                if below >= quiet_ticks:
                    out.append((k, m))
                below = 0
            else:
                below += 1
    return out


def decision_metrics(tfs: list[TapeFeatures], qs: list[np.ndarray], tau: float, horizon_ticks: int = 23) -> dict:
    """Recall: alarm (q* >= tau) on at the tick before the crossing and on for >= MIN_LEAD_TICKS. Lead: length of
    the alarm run ending at the crossing (capped at 60 min). False-alarm hours: alarm on while u < 0.99 now and u
    does not reach 0.99 within the next 30 min (horizon fixed across H)."""
    n_ev, hit, hit_min, leads, fa_ticks, ticks = 0, 0, 0, [], 0, 0
    for tf, q in zip(tfs, qs):
        K, M = tf.u.shape
        al = q >= tau
        for k, m in crossing_events(tf.uh):
            if k < 1:
                continue
            n_ev += 1
            run = 0
            j = k - 1
            while j >= 0 and al[j, m] and run < 45:
                run += 1
                j -= 1
            if run >= 1:
                hit += 1
            if run >= MIN_LEAD_TICKS:
                hit_min += 1
            leads.append(run * TICK / 60)
        fut = np.zeros((K, M), bool)
        for k in range(K):
            fut[k] = (tf.uh[k + 1 : k + 1 + horizon_ticks] >= EVENT_U).any(0) if k + 1 < K else False
        calm = tf.u < EVENT_U
        fa_ticks += int((al & calm & ~fut).sum())
        ticks += K * M
    days = ticks * TICK / 86400
    return {"events": n_ev, "recall_any": hit / n_ev if n_ev else float("nan"),
            "recall_lead12": hit_min / n_ev if n_ev else float("nan"),
            "lead_median_min": float(np.median(leads)) if leads else float("nan"),
            "lead_mean_min": float(np.mean(leads)) if leads else float("nan"),
            "false_alarm_hours": fa_ticks * TICK / 3600, "fah_per_market_day": (fa_ticks * TICK / 3600) / max(days, 1e-9),
            "market_days": days}


# ---------------------------------------------------------------------------------------------------------------------
# Bootstrap
# ---------------------------------------------------------------------------------------------------------------------

def unit_losses(tfs, ys, qa, qb, block: int = 64):
    """Per (market id, block of 64 commit ticks): sum of losses of predictors a and b. Strata = market id."""
    units = {}
    for tf, y, a, b in zip(tfs, ys, qa, qb):
        K, M = y.shape
        for m in range(M):
            mid = tf.ids[m]
            for s in range(0, K, block):
                yy = y[s : s + block, m]
                ok = ~np.isnan(yy)
                if ok.sum() == 0:
                    continue
                la = float(pinball(yy[ok], clamp_q(a[s : s + block, m][ok])).sum())
                lb = float(pinball(yy[ok], clamp_q(b[s : s + block, m][ok])).sum())
                units.setdefault(mid, []).append((la, lb))
    return {k: np.array(v) for k, v in units.items()}


def boot_ratio(units: dict, B: int = 2000, seed: int = 7) -> dict:
    rng = np.random.default_rng(seed)
    la = sum(v[:, 0].sum() for v in units.values())
    lb = sum(v[:, 1].sum() for v in units.values())
    r = la / lb if lb > 0 else float("nan")
    rs = np.empty(B)
    for i in range(B):
        sa = sb = 0.0
        for v in units.values():
            idx = rng.integers(0, len(v), len(v))
            sa += v[idx, 0].sum()
            sb += v[idx, 1].sum()
        rs[i] = sa / sb if sb > 0 else np.nan
    lo, hi = np.nanpercentile(rs, [2.5, 97.5])
    return {"ratio": r, "lo": float(lo), "hi": float(hi), "p_ratio_lt_1": float(np.mean(rs < 1)),
            "units": int(sum(len(v) for v in units.values())), "strata": len(units)}


# ---------------------------------------------------------------------------------------------------------------------
# Main pipeline
# ---------------------------------------------------------------------------------------------------------------------

@dataclass
class Data:
    train: TapeFeatures
    hold: TapeFeatures
    kelp: TapeFeatures
    bank: list[TapeFeatures]


def load_data() -> Data:
    t0 = time.time()
    train, hold, kelp = tape_features("july-train"), tape_features("july-holdout"), tape_features("kelpdao")
    bank = [tape_features(n) for n in bank_names()]
    log(f"loaded tapes in {time.time() - t0:.0f}s: train K={len(train.t)} hold K={len(hold.t)} kelp K={len(kelp.t)} "
        f"bank episodes={len(bank)}")
    return Data(train, hold, kelp, bank)


def reservoir_states(tfs: list[TapeFeatures], res: Reservoir, scaler: FeatureScaler, s: int, tag: str) -> list[np.ndarray]:
    out = []
    for tf in tfs:
        if tf.name.startswith("bank-v0/"):  # cheap to recompute; 702 files per run would bloat the cache
            out.append(run_reservoir(tf, res, scaler, s))
            continue
        v = f"r{Mdl.RESERVOIR_VERSION}f{Mdl.FEATURES_VERSION}"
        p = os.path.join(CACHE, f"X_{tag}_{v}_{res.seed[2:10]}_s{s}_{tf.name.replace('/', '_')}.npy")
        if os.path.exists(p):
            out.append(np.load(p))
            continue
        X = run_reservoir(tf, res, scaler, s)
        np.save(p, X)
        out.append(X)
    return out


def tune(d: Data, res: Reservoir, scaler: FeatureScaler) -> dict:
    """Everything on july-train, prequential from the persistence init."""
    tr = d.train
    Xs = {s: reservoir_states([tr], res, scaler, s, "main")[0] for s in LEAKS}
    out = {"model": {}, "lin": {}, "cp": {}, "cp_wide": {}, "hand": {}, "decision": {}}
    for H in HS:
        y = labels(tr.uh, H)
        # CP* (spec grid) and budget-matched wide grid
        cp = {}
        for g in GAMMAS:
            q = calibrated([tr], [tr.u], [y], H, g)
            cp[g] = loss_sum(q, [y])[0]
        out["cp"][H] = {str(g): v for g, v in cp.items()}
        wide = {}
        for g in CP_GAMMAS_WIDE:
            for t0 in CP_THETA0:
                q = calibrated([tr], [tr.u], [y], H, g, theta0=t0)
                wide[(g, t0)] = loss_sum(q, [y])[0]
        out["cp_wide"][H] = {f"{g}|{t0}": v for (g, t0), v in wide.items()}
        g_cp = min(cp, key=cp.get)
        q_cp = calibrated([tr], [tr.u], [y], H, g_cp)[0]
        hand = {}
        for a in HAND_A:
            for b in HAND_B:
                hand[(a, b)] = loss_sum([hand_rule(q_cp, tr.u, tr.ua, a, b)], [y])[0]
        out["hand"][H] = {f"{a}|{b}": v for (a, b), v in hand.items()}
        # model
        mres = {}
        for s in LEAKS:
            Z, F = design(tr, Xs[s], scaler)
            w0 = persistence_init(scaler, N_RES)
            for eta in ETAS:
                qr, _ = run_head([Z], [y], H, w0, eta, freeze_from=1)
                for g in GAMMAS:
                    q = calibrated([tr], qr, [y], H, g)
                    mres[(s, eta, g)] = loss_sum(q, [y])[0]
        out["model"][H] = {f"{s}|{e}|{g}": v for (s, e, g), v in mres.items()}
        Z, F = design(tr, Xs[1], scaler)
        lres = {}
        v0 = persistence_init(scaler, 0)
        for eta in LIN_ETAS:
            qr, _ = run_head([F], [y], H, v0, eta, freeze_from=1)
            for g in GAMMAS:
                q = calibrated([tr], qr, [y], H, g)
                lres[(eta, g)] = loss_sum(q, [y])[0]
        out["lin"][H] = {f"{e}|{g}": v for (e, g), v in lres.items()}
        # decision metrics for the tuned model at this H
        s_b, e_b, g_b = min(mres, key=mres.get)
        Zb, _ = design(tr, Xs[s_b], scaler)
        qr, _ = run_head([Zb], [y], H, persistence_init(scaler, N_RES), e_b, freeze_from=1)
        q = calibrated([tr], qr, [y], H, g_b)
        dm = decision_metrics([tr], q, 0.99)
        dm_cp = decision_metrics([tr], [q_cp], 0.99)
        out["decision"][H] = {"model": dm, "cp": dm_cp, "ratio_cp": mres[(s_b, e_b, g_b)] / cp[g_cp],
                              "best": {"s": s_b, "eta": e_b, "gamma": g_b}}
        log(f"H={H}: model best s={s_b} eta={e_b} gamma={g_b} L90={mres[(s_b, e_b, g_b)]:.4f} | CP* gamma={g_cp} "
            f"L90={cp[g_cp]:.4f} | LIN best {min(lres, key=lres.get)} {min(lres.values()):.4f} | "
            f"recall12 {dm['recall_lead12']:.2f} FAH/d {dm['fah_per_market_day']:.2f}")
    # H choice, lexicographic (pre-declared): recall with >= 12 min lead at tau 0.99, then fewer false-alarm hours,
    # then the lower L90 ratio to CP*.
    def key(H):
        dd = out["decision"][H]
        return (-round(dd["model"]["recall_lead12"], 6), round(dd["model"]["fah_per_market_day"], 3), dd["ratio_cp"])
    H_star = min(HS, key=key)
    mres = {tuple(float(x) if "." in x else int(x) for x in k.split("|")): v for k, v in out["model"][H_star].items()}
    s_b, e_b, g_b = min(mres, key=mres.get)
    lres = {tuple(float(x) for x in k.split("|")): v for k, v in out["lin"][H_star].items()}
    el_b, gl_b = min(lres, key=lres.get)
    cp = {float(k): v for k, v in out["cp"][H_star].items()}
    g_cp = min(cp, key=cp.get)
    wide = {tuple(float(x) for x in k.split("|")): v for k, v in out["cp_wide"][H_star].items()}
    gw, t0w = min(wide, key=wide.get)
    hand = {tuple(float(x) for x in k.split("|")): v for k, v in out["hand"][H_star].items()}
    a_b, b_b = min(hand, key=hand.get)
    out["chosen"] = {"H": H_star, "leakShift": int(s_b), "eta": e_b, "gamma_model": g_b, "lin_eta": el_b,
                     "gamma_lin": gl_b, "gamma_cp": g_cp, "cp_wide": {"gamma": gw, "theta0": t0w},
                     "hand": {"a": a_b, "b": b_b, "gamma_cp": g_cp}}
    log(f"chosen: {out['chosen']}")
    return out


def sequence(tfs: list[TapeFeatures], Xs: list[np.ndarray], scaler: FeatureScaler, cfg: dict, w0: np.ndarray, v0: np.ndarray,
             books: dict, freeze_from: int, w_frozen: np.ndarray | None, drop: list[int] | None = None) -> dict:
    """Run every predictor over a list of tapes, carrying weights and theta. Returns calibrated forecasts per tape."""
    H = cfg["H"]
    ys = [labels(tf.uh, H) for tf in tfs]
    ZF = [design(tf, X, scaler, drop) for tf, X in zip(tfs, Xs)]
    Zs = [z for z, _ in ZF]
    Fs = [f for _, f in ZF]
    q_esn, ws = run_head(Zs, ys, H, w0, cfg["eta"], freeze_from)
    q_lin, vs = run_head(Fs, ys, H, v0, cfg["lin_eta"], freeze_from)
    out = {"ys": ys, "w_end": ws, "v_end": vs}
    out["esn"] = [books["esn"].run(tf.ids, q, y, H, cfg["gamma_model"]) for tf, q, y in zip(tfs, q_esn, ys)]
    out["lin"] = [books["lin"].run(tf.ids, q, y, H, cfg["gamma_lin"]) for tf, q, y in zip(tfs, q_lin, ys)]
    out["cp"] = [books["cp"].run(tf.ids, tf.u, y, H, cfg["gamma_cp"]) for tf, y in zip(tfs, ys)]
    out["cpw"] = [books["cpw"].run(tf.ids, tf.u, y, H, cfg["cp_wide"]["gamma"]) for tf, y in zip(tfs, ys)]
    out["hand"] = [hand_rule(qc, tf.u, tf.ua, cfg["hand"]["a"], cfg["hand"]["b"]) for qc, tf in zip(out["cp"], tfs)]
    if w_frozen is not None:
        q_frz = [Z.reshape(-1, D) @ w_frozen for Z in Zs]
        q_frz = [q.reshape(Z.shape[:2]) for q, Z in zip(q_frz, Zs)]
        out["frz"] = [books["frz"].run(tf.ids, q, y, H, cfg["gamma_model"]) for tf, q, y in zip(tfs, q_frz, ys)]
    out["raw_esn"] = q_esn
    return out


def new_books(cfg) -> dict:
    return {"esn": ThetaBook(), "lin": ThetaBook(), "cp": ThetaBook(), "cpw": ThetaBook(cfg["cp_wide"]["theta0"]), "frz": ThetaBook()}


def static_hindsight(tfs, ys) -> tuple[float, list[np.ndarray]]:
    d = np.concatenate([(y - tf.u)[~np.isnan(y)] for tf, y in zip(tfs, ys)])
    c = float(np.quantile(d, 0.9))
    return c, [tf.u + c for tf in tfs]


PRED = ["esn", "lin", "frz", "cp", "cpw", "hand", "static"]


def evaluate_set(name: str, tfs: list[TapeFeatures], run: dict, H: int) -> dict:
    ys = run["ys"]
    c, st = static_hindsight(tfs, ys)
    run = dict(run)
    run["static"] = st
    res = {"name": name, "tapes": len(tfs), "static_offset": c, "loss": {}, "n_labels": None, "ratios": {}, "coverage": {},
           "per_market": {}, "decision": {}}
    for p in PRED:
        if p in run:
            res["loss"][p], res["n_labels"] = loss_sum(run[p], ys)
    for a, b in [("esn", "cp"), ("esn", "lin"), ("esn", "frz"), ("esn", "hand"), ("esn", "static"), ("esn", "cpw"),
                 ("lin", "cp"), ("frz", "cp"), ("hand", "cp"), ("cp", "static"), ("frz", "esn")]:
        if a in run and b in run:
            res["ratios"][f"{a}/{b}"] = boot_ratio(unit_losses(tfs, ys, run[a], run[b]))
    # coverage: overall, per market, strata
    for p in PRED:
        if p not in run:
            continue
        cov = {"all": [0, 0], "u>=0.95": [0, 0], "large_flow": [0, 0], "u<0.95": [0, 0]}
        pm = {}
        for tf, y, q in zip(tfs, ys, run[p]):
            ok = ~np.isnan(y)
            covd = (y <= clamp_q(q)) & ok
            big = np.zeros_like(ok)
            fl = tf.f[..., 7]
            for k in range(len(tf.t)):
                big[k] = (fl[max(0, k - 3) : k + 1] >= 0.25).any(0)
            for key, msk in [("all", ok), ("u>=0.95", ok & (tf.u >= 0.95)), ("u<0.95", ok & (tf.u < 0.95)), ("large_flow", ok & big)]:
                cov[key][0] += int(covd[msk].sum())
                cov[key][1] += int(msk.sum())
            for m, mid in enumerate(tf.ids):
                a = pm.setdefault(mid, [0, 0, 0.0])
                a[0] += int(covd[:, m].sum())
                a[1] += int(ok[:, m].sum())
                a[2] += float(pinball(y[ok[:, m], m], clamp_q(q[ok[:, m], m])).sum())
        res["coverage"][p] = {k: {"cov": v[0] / v[1] if v[1] else float("nan"), "n": v[1]} for k, v in cov.items()}
        res["per_market"][p] = {mid: {"cov": v[0] / v[1] if v[1] else float("nan"), "n": v[1], "loss": v[2]} for mid, v in pm.items()}
    for tau in (0.95, 0.99):
        res["decision"][str(tau)] = {p: decision_metrics(tfs, run[p], tau) for p in PRED if p in run}
    # e-process vs CP* (one sequence across the set's tapes; lanes by global tick index)
    deltas, deltas_s, dens = [], [], []
    for tf, y, qc, qm in zip(tfs, ys, run["cp"], run["esn"]):
        # label for commit k matures at k+H: shift so delta[t] is indexed by maturity tick
        K = len(tf.t)
        dl = np.full(K, np.nan)
        ds = np.full(K, np.nan)
        dn = np.full(K, np.nan)
        for k in range(K - H):
            ok = ~np.isnan(y[k])
            if ok.any():
                a, b = clamp_q(qc[k][ok]), clamp_q(qm[k][ok])
                num = float(np.mean(pinball(y[k][ok], a) - pinball(y[k][ok], b)))
                dl[k + H] = num
                den = 0.9 * float(np.mean(np.abs(a - b)))  # predictable: known when the forecasts are committed
                dn[k + H] = den
                if den > 1e-12:
                    ds[k + H] = num / den
        deltas.append(dl)
        deltas_s.append(ds)
        dens.append(dn)
    delta = np.concatenate(deltas) if deltas else np.array([])
    delta_s = np.concatenate(deltas_s) if deltas_s else np.array([])
    for key, dd in (("eprocess", delta), ("eprocess_scaled", delta_s)):
        ep = ons_lanes(dd, H)
        res[key] = {"log10E_min_end": float(ep["logE_end"].min() / math.log(10)),
                    "log10E_max_lane_end": float(ep["logE_end"].max() / math.log(10)),
                    "log10E_min_running_max": float(ep["logE_min_path"].max() / math.log(10)),
                    "reached_10": bool(ep["logE_min_path"].max() >= math.log(10)),
                    "first_tick_reached_10": int(np.argmax(ep["logE_min_path"] >= math.log(10))) if ep["logE_min_path"].max() >= math.log(10) else None,
                    "labels": int((~np.isnan(dd)).sum()), "mean_delta": float(np.nanmean(dd)) if len(dd) else float("nan"),
                    "path_min_log10": (ep["logE_min_path"][:: max(1, len(dd) // 400)] / math.log(10)).tolist()}
    res["_delta"] = delta
    res["_delta_s"] = delta_s
    res["_den"] = np.concatenate(dens) if dens else np.array([])
    return res


def ons_lanes_batch(seqs: np.ndarray, H: int, lam_max: float = 0.5) -> np.ndarray:
    """Vectorised ons_lanes over B replicate sequences (B, T). Returns the running max over t of min_j log E_j."""
    B, T = seqs.shape
    logE = np.zeros((B, H))
    lam = np.zeros((B, H))
    A = np.ones((B, H))
    c = 2 / (2 - math.log(3))
    best = np.full(B, -np.inf)
    for t in range(T):
        j = t % H
        d = seqs[:, t]
        fac = 1 + lam[:, j] * d
        logE[:, j] += np.log(fac)
        z = d / fac
        A[:, j] += z * z
        lam[:, j] = np.clip(lam[:, j] + c * z / A[:, j], 0.0, lam_max)
        best = np.maximum(best, logE.min(1))
    return best


def eprocess_power(delta: np.ndarray, den: np.ndarray, H: int, n_labels: list[int], edges: list[float], unit: float,
                   edges_scaled: tuple = (0.0, 0.01, 0.02, 0.05), B: int = 200, seed: int = 3) -> dict:
    """P(min_j E_j reaches 10 within n labels), by block-resampling the observed per-label sequences (blocks of 64).

    Spec variant: raw Delta re-centred to mean 0 (the null boundary) and shifted by edge * unit, unit = mean per-label
    CP* loss, so edge 0.10 = a model 10% better than CP*.
    Proposed variant: the scaled sequence Delta / (0.9 mean |q_CP* - q_model|) in [-1, 1], re-centred and shifted by
    an edge in its own units (its observed mean is reported next to it). 'observed' keeps the observed mean."""
    rng = np.random.default_rng(seed)
    ok = ~np.isnan(delta)
    d, c = delta[ok], den[ok]
    if len(d) < 128:
        return {"n": int(len(d)), "power": {}, "power_scaled": {}}
    sc = np.where(c > 1e-12, d / np.maximum(c, 1e-12), np.nan)
    sc = sc[~np.isnan(sc)]
    nmax = max(n_labels)
    out, out_s = {}, {}

    def blocks(x):
        nb = len(x) // 64
        return x[: nb * 64].reshape(nb, 64), nb

    Dd, nbd = blocks(d)
    Ds, nbs = blocks(sc)
    for edge in list(edges) + ["observed"]:
        idx = rng.integers(0, nbd, (B, nmax // 64 + 1))
        seq = Dd[idx].reshape(B, -1)[:, :nmax]
        if edge != "observed":
            seq = seq - d.mean() + edge * unit
        key = edge if edge == "observed" else f"{edge:+.2f}"
        for n in n_labels:
            out[f"{key},n={n}"] = float(np.mean(ons_lanes_batch(np.clip(seq[:, :n], -0.9, 0.9), H) >= math.log(10)))
    if nbs >= 2:
        for edge in list(edges_scaled) + ["observed"]:
            idx = rng.integers(0, nbs, (B, nmax // 64 + 1))
            seq = Ds[idx].reshape(B, -1)[:, :nmax]
            if edge != "observed":
                seq = seq - sc.mean() + edge
            key = edge if edge == "observed" else f"{edge:+.2f}"
            for n in n_labels:
                out_s[f"{key},n={n}"] = float(np.mean(ons_lanes_batch(np.clip(seq[:, :n], -1, 1), H) >= math.log(10)))
    return {"mean_delta": float(d.mean()), "mean_scaled": float(sc.mean()) if len(sc) else None, "unit": unit,
            "n": int(len(d)), "power": out, "power_scaled": out_s}


def strip(o):
    if isinstance(o, dict):
        return {str(k): strip(v) for k, v in o.items() if not str(k).startswith("_")}
    if isinstance(o, (list, tuple)):
        return [strip(v) for v in o]
    if isinstance(o, (np.floating, np.integer)):
        return o.item()
    if isinstance(o, np.ndarray):
        return o.tolist()
    if isinstance(o, float) and (math.isnan(o) or math.isinf(o)):
        return None
    return o


def episode_metrics(tfs: list[TapeFeatures], run: dict, names: list[str]) -> dict:
    """Bank episodes, on the episode market (role E): onset tick = first tick within +-15 min of the mined onset
    with uHist >= 0.99. For each predictor and threshold: recall (alarm on at the tick before the onset and for
    >= 12 min) and lead. Stratum 'fast' = the last tick with u < 0.95 is within one RR minGap (9 ticks) of onset."""
    out = {"episodes": 0, "fast": 0, "rows": []}
    for tf, nm, i in zip(tfs, names, range(len(tfs))):
        man = json.load(open(os.path.join(ROOT, "tape", "raw", nm, "manifest.json")))
        roles = [m["role"] for m in man["markets"]]
        if "E" not in roles:
            continue
        m = roles.index("E")
        onset = man["episode"]["onset"]
        k0 = None
        for k in range(len(tf.t)):
            if tf.uh[k, m] >= 0.99 and abs(tf.t[k] - onset) <= 900:
                k0 = k
                break
        if k0 is None or k0 < 2:
            continue
        last_low = max([k for k in range(k0) if tf.u[k, m] < 0.95], default=-10**9)
        fast = (k0 - last_low) <= MIN_LEAD_TICKS
        row = {"tape": nm, "market": tf.ids[m], "fast": bool(fast), "k0": k0}
        for p in ("esn", "lin", "frz", "cp", "hand"):
            for tau in (0.95, 0.99):
                al = run[p][i][:, m] >= tau
                n = 0
                j = k0 - 1
                while j >= 0 and al[j] and n < 45:
                    n += 1
                    j -= 1
                row[f"{p}@{tau}"] = n * TICK / 60
        out["rows"].append(row)
        out["episodes"] += 1
        out["fast"] += int(fast)
    summ = {}
    for strat in ("all", "fast", "slow"):
        rows = [r for r in out["rows"] if strat == "all" or (r["fast"] == (strat == "fast"))]
        if not rows:
            continue
        for p in ("esn", "lin", "frz", "cp", "hand"):
            for tau in (0.95, 0.99):
                leads = np.array([r[f"{p}@{tau}"] for r in rows])
                summ[f"{strat}|{p}|{tau}"] = {"n": len(rows), "recall_any": float((leads > 0).mean()),
                                              "recall_lead12": float((leads >= 12).mean()), "lead_median_min": float(np.median(leads)),
                                              "lead_mean_min": float(leads.mean())}
    out["summary"] = summ
    return out


def run_main_sequence(d: Data, res: Reservoir, scaler: FeatureScaler, cfg: dict, drop: list[int] | None = None, tag: str = "main"):
    """Warm-up on july-train, then july-holdout -> kelpdao; bank from the end-of-holdout state."""
    import copy
    H, s = cfg["H"], cfg["leakShift"]
    tf_main = [d.train, d.hold, d.kelp]
    X_main = reservoir_states(tf_main, res, scaler, s, tag)
    w0, v0 = persistence_init(scaler, N_RES), persistence_init(scaler, 0)
    if drop:
        w0[N_RES + np.array(drop)] = 0.0
        v0[np.array(drop)] = 0.0
    books = new_books(cfg)
    warm = sequence([d.train], X_main[:1], scaler, cfg, w0, v0, books, freeze_from=1, w_frozen=None, drop=drop)
    w_frozen, v_warm = warm["w_end"][-1], warm["v_end"][-1]
    books["frz"].th = dict(books["esn"].th)  # FROZEN = the end-of-warm-up model, theta included; theta stays live
    books_after_warm = copy.deepcopy(books)
    ev = sequence([d.hold, d.kelp], X_main[1:], scaler, cfg, w_frozen, v_warm, books, freeze_from=0, w_frozen=w_frozen, drop=drop)
    bank_run = None
    if d.bank:
        Xb = reservoir_states(d.bank, res, scaler, s, tag)
        books_b = copy.deepcopy(books_after_warm)
        # the holdout week first (as in deployment), then the bank episodes in chronological order
        pre = sequence([d.hold], X_main[1:2], scaler, cfg, w_frozen, v_warm, books_b, freeze_from=0, w_frozen=w_frozen, drop=drop)
        bank_run = sequence(d.bank, Xb, scaler, cfg, pre["w_end"][-1], pre["v_end"][-1], books_b, freeze_from=0,
                            w_frozen=w_frozen, drop=drop)
    return {"warm": warm, "ev": ev, "bank": bank_run, "w0": w0, "v0": v0, "w_frozen": w_frozen, "v_warm": v_warm,
            "books_after_warm": books_after_warm}


def split(r: dict, i: int) -> dict:
    return {k: [v[i]] for k, v in r.items() if isinstance(v, list)}


def quick_ratios(d: Data, runs: dict, H: int) -> dict:
    """L90 ratios (no bootstrap) on the evaluation sets, for sensitivity tables."""
    out = {}
    tr = runs["warm"]
    Lt = {p: loss_sum(tr[p], tr["ys"])[0] for p in ("esn", "lin", "cp")}
    out["july-train"] = {"esn/cp": Lt["esn"] / Lt["cp"], "esn/lin": Lt["esn"] / Lt["lin"], "esn/frz": float("nan"),
                         "cov_esn": float(np.mean([(y[~np.isnan(y)] <= clamp_q(q[~np.isnan(y)])).mean() for y, q in zip(tr["ys"], tr["esn"])])),
                         "L": Lt}
    sets = [("july-holdout", [d.hold], split(runs["ev"], 0)), ("kelpdao", [d.kelp], split(runs["ev"], 1))]
    if runs["bank"] is not None:
        sets.append(("bank-v0", d.bank, runs["bank"]))
    for name, tfs, r in sets:
        L = {p: loss_sum(r[p], r["ys"])[0] for p in ("esn", "lin", "frz", "cp") if p in r}
        cov = {}
        for p in ("esn",):
            n = c = 0
            for y, q in zip(r["ys"], r[p]):
                ok = ~np.isnan(y)
                n += int(ok.sum())
                c += int((y[ok] <= clamp_q(q[ok])).sum())
            cov[p] = c / n
        out[name] = {"esn/cp": L["esn"] / L["cp"], "esn/lin": L["esn"] / L["lin"], "esn/frz": L["esn"] / L["frz"],
                     "cov_esn": cov["esn"], "L": L}
    return out


def main():
    import copy
    os.makedirs(RESULTS, exist_ok=True)
    d = load_data()
    scaler = FeatureScaler.fit([d.train.f])
    res = Reservoir.from_seed(Mdl.PROVISIONAL_SEED)
    t0 = time.time()
    tuning = tune(d, res, scaler)
    cfg = tuning["chosen"]
    H = cfg["H"]
    log(f"tuning done in {time.time() - t0:.0f}s")
    runs = run_main_sequence(d, res, scaler, cfg)
    warm, ev, bank_run = runs["warm"], runs["ev"], runs["bank"]
    results = {"config": cfg, "tuning": tuning}
    results["july-train"] = evaluate_set("july-train", [d.train], warm, H)
    results["july-holdout"] = evaluate_set("july-holdout", [d.hold], split(ev, 0), H)
    results["kelpdao"] = evaluate_set("kelpdao", [d.kelp], split(ev, 1), H)
    if bank_run is not None:
        results["bank-v0"] = evaluate_set("bank-v0", d.bank, bank_run, H)
        # per-episode summary on the episode market (role E) or all markets (Aave episodes)
        eps = []
        man = json.load(open(os.path.join(ROOT, "tape", "raw", "bank-v0", "manifest.json")))
        for tf, y, qe, qc, qf, ql in zip(d.bank, bank_run["ys"], bank_run["esn"], bank_run["cp"], bank_run["frz"], bank_run["lin"]):
            ok = ~np.isnan(y)
            eps.append({"tape": tf.name, "L_esn": float(pinball(y[ok], clamp_q(qe[ok])).sum()),
                        "L_cp": float(pinball(y[ok], clamp_q(qc[ok])).sum()), "L_frz": float(pinball(y[ok], clamp_q(qf[ok])).sum()),
                        "L_lin": float(pinball(y[ok], clamp_q(ql[ok])).sum()), "n": int(ok.sum())})
        results["bank-v0"]["episodes"] = eps
        results["bank-v0"]["episode_events"] = episode_metrics(d.bank, bank_run, bank_names())
    log(f"evaluation done ({time.time() - t0:.0f}s)")
    results["power"] = {}
    for k in ["july-train", "july-holdout", "kelpdao", "bank-v0"]:
        if k in results:
            unit = results[k]["loss"]["cp"] / max(1, results[k]["n_labels"])  # mean per-label CP* loss (pooled)
            results["power"][k] = eprocess_power(results[k]["_delta"], results[k]["_den"], H, [1080, 5000, 20000],
                                                 [0.0, 0.05, 0.10, 0.20], unit=unit)
    log(f"power done ({time.time() - t0:.0f}s)")
    # twin test: per-tick |dq90*| at p95
    results["twin_dq90_p95_pp"] = {"july-train": float(np.percentile(np.abs(np.diff(warm["esn"][0], axis=0)), 95) * 100),
                                   "july-holdout": float(np.percentile(np.abs(np.diff(ev["esn"][0], axis=0)), 95) * 100),
                                   "kelpdao": float(np.percentile(np.abs(np.diff(ev["esn"][1], axis=0)), 95) * 100)}
    # ablation of the dagger features, together and one at a time (same hyperparameters, warm-up re-run)
    results["ablation"] = {"none": quick_ratios(d, runs, H)}
    for nm, drop in [("all_dagger", DAGGER)] + [(FEATURE_NAMES[i], [i]) for i in DAGGER]:
        r = run_main_sequence(d, res, scaler, cfg, drop=drop, tag="main")
        qr = quick_ratios(d, r, H)
        base = results["ablation"]["none"]
        for k in qr:
            qr[k]["esn_vs_full"] = qr[k]["L"]["esn"] / base[k]["L"]["esn"]
        results["ablation"][nm] = qr
    log(f"ablation done ({time.time() - t0:.0f}s)")
    # reservoir seed robustness (same hyperparameters)
    results["seeds"] = {}
    for i in range(SEEDS_EXTRA):
        sd = "0x" + Mdl.keccak256(f"foresight/research/seed-{i}".encode()).hex()
        r2 = Reservoir.from_seed(sd)
        rr = run_main_sequence(d, r2, scaler, cfg, tag=f"seed{i}")
        results["seeds"][sd] = quick_ratios(d, rr, H)
    log(f"seeds done ({time.time() - t0:.0f}s)")
    # eta outside the pre-registered grid (information only; never used for any choice)
    results["eta_sensitivity"] = {}
    for eta in [0.0025, 0.005, 0.01, 0.02, 0.04]:
        c2 = dict(cfg)
        c2["eta"] = eta
        results["eta_sensitivity"][str(eta)] = quick_ratios(d, run_main_sequence(d, res, scaler, c2), H)
    log(f"eta sensitivity done ({time.time() - t0:.0f}s)")
    # fixed point vs float on train -> holdout -> kelpdao
    from fixed_twin import run_fixed
    fx = run_fixed([d.train, d.hold, d.kelp], scaler, res, cfg, runs["w0"], runs["v0"], 1, labels)
    flt = {"esn": warm["esn"] + ev["esn"], "lin": warm["lin"] + ev["lin"]}
    ys = warm["ys"] + ev["ys"]
    groups = {"july-train": [0], "july-holdout": [1], "kelpdao": [2]}
    if bank_run is not None:
        fxb = run_fixed([d.train, d.hold] + d.bank, scaler, res, cfg, runs["w0"], runs["v0"], 1, labels)
        n0 = len(ys)
        for p in ("esn", "lin"):
            flt[p] = flt[p] + bank_run[p]
            fx[p] = fx[p] + fxb[p][2:]
        ys = ys + bank_run["ys"]
        groups["bank-v0"] = list(range(n0, len(ys)))

    def qstats(qa, qb, ix):
        La = Lb = 0.0
        ca = cb = n = 0
        mx = 0.0
        for i, a, b in zip(ix, qa, qb):
            y = ys[i]
            ok = ~np.isnan(y)
            La += float(pinball(y[ok], clamp_q(a[ok])).sum())
            Lb += float(pinball(y[ok], clamp_q(b[ok])).sum())
            ca += int((y[ok] <= a[ok]).sum())
            cb += int((y[ok] <= b[ok]).sum())
            n += int(ok.sum())
            mx = max(mx, float(np.abs(a - b).max()))
        return {"L_float": La, "L_fixed": Lb, "rel_loss_pct": 100 * (Lb / La - 1), "cov_float": ca / n, "cov_fixed": cb / n,
                "max_abs_dq": mx}

    qrep = {}
    for p in ("esn", "lin"):
        for nm, ix in groups.items():
            qrep[f"{p}/{nm}"] = qstats([flt[p][i] for i in ix], [fx[p][i] for i in ix], ix)
    results["quantization"] = qrep
    # path sensitivity of the float model itself: 1-2 LSB (Q8.24) perturbations of the initial weights
    rng = np.random.default_rng(11)
    sens = {nm: [] for nm in groups}
    for rep in range(5):
        r2 = dict(cfg)
        w_p = runs["w0"] + rng.choice([-1, 1], runs["w0"].shape) * 2.0**-24 * rng.integers(1, 3, runs["w0"].shape)
        bk = new_books(cfg)
        X_main = reservoir_states([d.train, d.hold, d.kelp], res, scaler, cfg["leakShift"], "main")
        wa = sequence([d.train], X_main[:1], scaler, cfg, w_p, runs["v0"], bk, freeze_from=1, w_frozen=None)
        eb = sequence([d.hold, d.kelp], X_main[1:], scaler, cfg, wa["w_end"][-1], wa["v_end"][-1], bk, freeze_from=0,
                      w_frozen=wa["w_end"][-1])
        alt = wa["esn"] + eb["esn"]
        for nm, ix in groups.items():
            if nm == "bank-v0":
                continue
            sens[nm].append(qstats([flt["esn"][i] for i in ix], [alt[i] for i in ix], ix)["rel_loss_pct"])
    results["float_path_sensitivity_pct"] = {k: v for k, v in sens.items() if v}
    results["weights_hash"] = {"init": Mdl.weights_hash(runs["w0"]), "end_of_warmup_float_q24": Mdl.weights_hash(runs["w_frozen"]),
                               "end_of_warmup_fixed": "0x" + Mdl.keccak256(b"".join(x.to_bytes(32, "big") for x in Mdl.pack_lanes(fx["w_q24_end"] if False else Mdl.weights_q24(fx["w_end"][0]), 32, 6))).hex()}
    log(f"quantization done ({time.time() - t0:.0f}s)")
    results["weights"] = {"w_init": runs["w0"].tolist(), "w_frozen": runs["w_frozen"].tolist(), "v_init": runs["v0"].tolist(),
                          "v_warm": runs["v_warm"].tolist(), "w_end_kelpdao": ev["w_end"][1].tolist()}
    results["theta_after_warmup"] = {k: b.th for k, b in runs["books_after_warm"].items()}
    results["scaler"] = {"c": scaler.c.tolist(), "s": scaler.s.tolist()}
    results["reservoir_seed"] = res.seed
    pickle.dump({"runs": runs, "cfg": cfg, "scaler": scaler, "fixed": fx}, open(os.path.join(CACHE, "runs.pkl"), "wb"))
    json.dump(strip(results), open(os.path.join(RESULTS, "main.json"), "w"), indent=1)
    log(f"main results written ({time.time() - t0:.0f}s)")


if __name__ == "__main__":
    main()
