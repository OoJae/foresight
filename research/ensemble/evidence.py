"""Label stream, the CALIBRATED gate (board with hysteresis) and the EARNED e-processes, as pure functions of the
committed forecasts and the labels. Nothing here feeds back into a forecast.

Stream. Labels in maturity order: tapes in run order, then the maturity tick T = k + H of each commitment k, then the
markets in manifest order (as FR scores them slot by slot). A "step" is one maturity tick with at least one scored
label. Lane j = T mod H (FR's lane), so within a lane the label windows never overlap.

Board (FR's ForesightScore, with the reframed CALIBRATED rule). Blocks of 64 labels; at every block close the window
(the last W blocks) gives coverage of the published q*, the loss floor (mean reference loss >= loss_min) and, only for
the old rule, the ratio L_model / L_ref. After every step: evidence = W blocks done, n >= floor_per_h * H and the loss
floor; CLOSED -> OPEN needs evidence and coverage in the open band (and ratio <= ratio_open for the old rule); OPEN
stays while evidence holds and coverage is in the stay band (and ratio <= ratio_close).

E-processes (lane-wise ONS bets, lambda in [0, 1/2] from the lane's own past; the min over lanes is reported, which
inherits Ville's bound from any single lane). Each bet x_t is in [-1, 1]:
- (i)  calibration: x = (p0 - mbar) / (1 - p0), mbar = the step's miss rate of q*, H0: miss rate >= p0 = 0.10 + delta;
- (ii) non-inferiority against a reference CP with margin m: x = mean[(1 + m) rho_C - rho_E] / mean[0.9 |q_C - q_E| +
       m b_C], b_C = max(0.1 (q_C - u)^+, 0.9 (1 - q_C)) >= rho_C because y lies in [u_commit, 1]; H0: the ensemble's
       conditional loss >= (1 + m) times the reference's;
- (iii) scaled Delta (S0.1 DECIDE-4): x = mean(rho_C - rho_E) / (0.9 mean |q_C - q_E|); H0: not better than the reference.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field

import numpy as np

from ens_common import H, TAU, TICK

LN3 = math.log(3)
ONS_C = 2 / (2 - LN3)


def rho(y, q):
    d = y - q
    return d * (TAU - (d < 0))


# ---------------------------------------------------------------------------------------------------------------------
# Stream
# ---------------------------------------------------------------------------------------------------------------------

@dataclass
class Stream:
    step_tape: np.ndarray
    step_T: np.ndarray
    lab_step: np.ndarray
    lab_tape: np.ndarray
    lab_k: np.ndarray
    lab_m: np.ndarray
    y: np.ndarray
    u: np.ndarray
    q: dict = field(default_factory=dict)  # name -> (L,) forecasts clamped to [0, 1]
    n_tapes: int = 0
    tape_K: list = field(default_factory=list)

    @property
    def S(self):
        return len(self.step_T)

    @property
    def lane(self):
        return self.step_T % H

    @property
    def days(self):
        return self.S * TICK / 86400

    def counts(self):
        return np.bincount(self.lab_step, minlength=self.S)

    def step_mean(self, v):
        return np.bincount(self.lab_step, weights=v, minlength=self.S) / np.maximum(self.counts(), 1)


def build_stream(ctxs, preds: dict, masks=None) -> Stream:
    """preds: name -> list of (K, M) forecasts aligned with ctxs. masks: list of (K, M) bool (score only where True)."""
    cols = {k: [] for k in ("step_tape", "step_T")}
    lab = {k: [] for k in ("lab_step", "lab_tape", "lab_k", "lab_m", "y", "u")}
    qs = {n: [] for n in preds}
    s = 0
    for i, c in enumerate(ctxs):
        y = c.y
        ok = ~np.isnan(y)
        if masks is not None and masks[i] is not None:
            ok = ok & masks[i]
        K, M = y.shape
        ks, ms = np.nonzero(ok)  # row-major: commit tick, then market (manifest order)
        if len(ks) == 0:
            continue
        uk, inv = np.unique(ks, return_inverse=True)
        cols["step_tape"].append(np.full(len(uk), i))
        cols["step_T"].append(uk + H)
        lab["lab_step"].append(inv + s)
        lab["lab_tape"].append(np.full(len(ks), i))
        lab["lab_k"].append(ks)
        lab["lab_m"].append(ms)
        lab["y"].append(y[ks, ms])
        lab["u"].append(c.u[ks, ms])
        for n in preds:
            qs[n].append(np.clip(preds[n][i][ks, ms], 0.0, 1.0))
        s += len(uk)
    cat = (lambda v, dt=float: np.concatenate(v) if v else np.array([], dt))
    st = Stream(cat(cols["step_tape"], int), cat(cols["step_T"], int), cat(lab["lab_step"], int),
                cat(lab["lab_tape"], int), cat(lab["lab_k"], int), cat(lab["lab_m"], int), cat(lab["y"]), cat(lab["u"]),
                {n: cat(v) for n, v in qs.items()}, len(ctxs), [len(c.y) for c in ctxs])
    return st


def concat_streams(a: Stream, b: Stream) -> Stream:
    """b after a (tape indices of b shifted by a.n_tapes)."""
    off = a.S
    return Stream(np.concatenate([a.step_tape, b.step_tape + a.n_tapes]), np.concatenate([a.step_T, b.step_T]),
                  np.concatenate([a.lab_step, b.lab_step + off]), np.concatenate([a.lab_tape, b.lab_tape + a.n_tapes]),
                  np.concatenate([a.lab_k, b.lab_k]), np.concatenate([a.lab_m, b.lab_m]), np.concatenate([a.y, b.y]),
                  np.concatenate([a.u, b.u]), {n: np.concatenate([a.q[n], b.q[n]]) for n in a.q if n in b.q},
                  a.n_tapes + b.n_tapes, a.tape_K + b.tape_K)


def per_tick(st: Stream, values: np.ndarray, init=False) -> list[np.ndarray]:
    """Map a per-step state to per-tape, per-tick arrays: the value after the last step of that tape with T <= k,
    carried in from the previous steps of the stream before the tape's first step."""
    out = []
    last = init
    for i, K in enumerate(st.tape_K):
        arr = np.empty(K, dtype=np.asarray(values).dtype if len(values) else type(init))
        idx = np.nonzero(st.step_tape == i)[0]
        cur = last
        p = 0
        for k in range(K):
            while p < len(idx) and st.step_T[idx[p]] <= k:
                cur = values[idx[p]]
                p += 1
            arr[k] = cur
        last = cur
        out.append(arr)
    return out


# ---------------------------------------------------------------------------------------------------------------------
# CALIBRATED gate
# ---------------------------------------------------------------------------------------------------------------------

@dataclass(frozen=True)
class GateCfg:
    name: str = "G1"
    win_blocks: int = 8
    floor_per_h: int = 100
    open_band: tuple = (0.86, 0.94)
    stay_band: tuple = (0.83, 0.97)
    loss_min: float = 0.0005
    ratio_open: float | None = None  # None: the reframed rule (calibration only)
    ratio_close: float | None = None
    block: int = 64


def gate_run(st: Stream, qm: str, qref: str, cfg: GateCfg, qref2: str | None = None) -> dict:
    """Returns per-step open state and reason codes (0 open, 1 no evidence, 2 inferior, 3 miscalibrated)."""
    y = st.y
    cov = (y <= st.q[qm]).astype(float)
    Lm = rho(y, st.q[qm])
    Lr = rho(y, st.q[qref])
    Lr2 = rho(y, st.q[qref2]) if qref2 else None
    L = len(y)
    B = cfg.block
    nb = L // B
    bc = cov[: nb * B].reshape(nb, B).sum(1)
    bm = Lm[: nb * B].reshape(nb, B).sum(1)
    br = Lr[: nb * B].reshape(nb, B).sum(1)
    br2 = Lr2[: nb * B].reshape(nb, B).sum(1) if Lr2 is not None else None
    W = cfg.win_blocks
    cs = lambda v: np.concatenate([[0.0], np.cumsum(v)])  # noqa: E731
    Cc, Cm, Cr = cs(bc), cs(bm), cs(br)
    Cr2 = cs(br2) if br2 is not None else None
    # window stats after block b closes (b = 0..nb-1)
    b_idx = np.arange(nb)
    lo = np.maximum(0, b_idx - W + 1)
    n_w = (b_idx - lo + 1) * B
    w_cov = (Cc[b_idx + 1] - Cc[lo]) / n_w
    w_m = Cm[b_idx + 1] - Cm[lo]
    w_ref = Cr[b_idx + 1] - Cr[lo]
    if Cr2 is not None:
        w_ref = np.minimum(w_ref, Cr2[b_idx + 1] - Cr2[lo])
    w_ratio = np.where(w_ref > 0, w_m / np.maximum(w_ref, 1e-300), np.where(w_m > 0, np.inf, 1.0))
    loss_ok = w_ref / n_w >= cfg.loss_min
    # labels processed by the end of each step
    cnt = st.counts()
    done = np.cumsum(cnt)
    S = st.S
    open_ = np.zeros(S, bool)
    reason = np.zeros(S, np.int8)
    state = False
    for s in range(S):
        n = done[s]
        blocks = n // B
        ev = blocks >= W and n >= cfg.floor_per_h * H
        if ev:
            b = blocks - 1
            ev = bool(loss_ok[b])
        if not ev:
            state, r = False, 1
        else:
            c, rt = w_cov[b], w_ratio[b]
            if not state:
                okr = cfg.ratio_open is None or rt <= cfg.ratio_open
                okc = cfg.open_band[0] <= c <= cfg.open_band[1]
            else:
                okr = cfg.ratio_close is None or rt <= cfg.ratio_close
                okc = cfg.stay_band[0] <= c <= cfg.stay_band[1]
            if not okr:
                state, r = False, 2
            elif not okc:
                state, r = False, 3
            else:
                state, r = True, 0
        open_[s] = state
        reason[s] = r
    sw = int(np.sum(open_[1:] != open_[:-1]) + (1 if S and open_[0] else 0))
    first = int(np.argmax(open_)) if open_.any() else None
    evid = reason != 1
    return {"open": open_, "reason": reason, "first_open_step": first, "switches": sw,
            "switches_per_day": sw / st.days if st.days else None, "open_share": float(open_.mean()) if S else None,
            "open_share_with_evidence": float(open_[evid].mean()) if evid.any() else None,
            "share_no_evidence": float((reason == 1).mean()) if S else None,
            "share_miscalibrated": float((reason == 3).mean()) if S else None,
            "share_inferior": float((reason == 2).mean()) if S else None,
            "window_cov_mean": float(w_cov[W - 1:].mean()) if nb >= W else None,
            "window_cov_p05_p95": [float(x) for x in np.percentile(w_cov[W - 1:], [5, 95])] if nb >= W else None}


# ---------------------------------------------------------------------------------------------------------------------
# E-processes
# ---------------------------------------------------------------------------------------------------------------------

def x_calib(st: Stream, qm: str, p0: float) -> np.ndarray:
    miss = (st.y > st.q[qm]).astype(float)
    mbar = st.step_mean(miss)
    return (p0 - mbar) / (1 - p0)


def x_noninf(st: Stream, qe: str, qc: str, margin: float) -> np.ndarray:
    y, u, a, b = st.y, st.u, st.q[qc], st.q[qe]
    num = (1 + margin) * rho(y, a) - rho(y, b)
    bC = np.maximum(0.1 * np.maximum(a - u, 0.0), 0.9 * (1.0 - a))
    den = 0.9 * np.abs(a - b) + margin * bC
    N, D = st.step_mean(num), st.step_mean(den)
    with np.errstate(invalid="ignore", divide="ignore"):
        x = np.where(D > 1e-12, N / D, np.nan)
    return np.clip(x, -1.0, 1.0)


def x_scaled(st: Stream, qe: str, qc: str) -> np.ndarray:
    y, a, b = st.y, st.q[qc], st.q[qe]
    N = st.step_mean(rho(y, a) - rho(y, b))
    D = st.step_mean(0.9 * np.abs(a - b))
    with np.errstate(invalid="ignore", divide="ignore"):
        x = np.where(D > 1e-12, N / D, np.nan)
    return np.clip(x, -1.0, 1.0)


def lanes(x: np.ndarray, lane: np.ndarray, h: int = H, lam_max: float = 0.5) -> np.ndarray:
    """Min over lanes of log E after each step (NaN = no bet)."""
    logE = np.zeros(h)
    lam = np.zeros(h)
    A = np.ones(h)
    path = np.empty(len(x))
    for s in range(len(x)):
        d = x[s]
        if d == d:
            j = lane[s]
            fac = 1 + lam[j] * d
            logE[j] += math.log(fac)
            z = d / fac
            A[j] += z * z
            lam[j] = min(lam_max, max(0.0, lam[j] + ONS_C * z / A[j]))
        path[s] = logE.min()
    return path


def lanes_batch(X: np.ndarray, lane: np.ndarray, h: int = H, lam_max: float = 0.5) -> np.ndarray:
    """X: (B, S). Returns the running max over steps of min_j log E_j, per replicate."""
    Bn, S = X.shape
    logE = np.zeros((Bn, h))
    lam = np.zeros((Bn, h))
    A = np.ones((Bn, h))
    best = np.full(Bn, -np.inf)
    for s in range(S):
        j = lane[s]
        d = np.nan_to_num(X[:, s], nan=0.0)
        fac = 1 + lam[:, j] * d
        logE[:, j] += np.log(fac)
        z = d / fac
        A[:, j] += z * z
        lam[:, j] = np.clip(lam[:, j] + ONS_C * z / A[:, j], 0.0, lam_max)
        best = np.maximum(best, logE.min(1))
    return best


def first_passage(path: np.ndarray, thr: float):
    hit = np.nonzero(path >= math.log(thr))[0]
    return int(hit[0]) if len(hit) else None


def earned_state(path: np.ndarray, e_open: float = 10.0, e_close: float = 5.0) -> np.ndarray:
    """EARNED evidence with FR's hysteresis: on at E >= e_open, off below e_close (the CALIBRATED condition is
    applied by the caller)."""
    out = np.zeros(len(path), bool)
    on = False
    lo, hi = math.log(e_close), math.log(e_open)
    for s, v in enumerate(path):
        on = v >= hi if not on else v >= lo
        out[s] = on
    return out


def null_false_open(x: np.ndarray, lane: np.ndarray, kind: str, thrs=(10, 20, 40), B1: int = 1000, B2: int = 200,
                    counts: np.ndarray | None = None, p0: float | None = None, seed: int = 11, block: int = 64) -> dict:
    """False-open rates over the observed length under two nulls.
    N1 (exact boundary instance): calibration = the step's misses drawn i.i.d. Bernoulli(p0) with the observed label
       count; non-inferiority and scaled = random signs of the observed bets (exchangeability, mean 0).
    N2 (dependence kept): the observed bet sequence re-centred to the null boundary and resampled in blocks of 64
       steps (S0.1's power method; calibration re-centres the miss rate to p0)."""
    rng = np.random.default_rng(seed)
    S = len(x)
    out = {"steps": int(S)}
    if S == 0:
        return out
    if kind == "calib":
        n = np.maximum(counts, 1)
        mb = rng.binomial(np.tile(n, (B1, 1)), p0) / n
        X1 = (p0 - mb) / (1 - p0)
    else:
        X1 = np.tile(x, (B1, 1)) * rng.choice([-1.0, 1.0], (B1, S))
    best1 = lanes_batch(X1, lane)
    out["N1"] = {f"E>={t}": float(np.mean(best1 >= math.log(t))) for t in thrs}
    out["N1"]["replicates"] = B1
    if kind == "calib":
        mbar = p0 - x * (1 - p0)
        base = np.clip(mbar - np.nanmean(mbar) + p0, 0.0, 1.0)
        base = (p0 - base) / (1 - p0)
    else:
        base = x - np.nanmean(x)
    nb = max(1, S // block)
    Bk = base[: nb * block].reshape(nb, block) if S >= block else base.reshape(1, -1)
    idx = rng.integers(0, Bk.shape[0], (B2, S // Bk.shape[1] + 1))
    X2 = Bk[idx].reshape(B2, -1)[:, :S]
    best2 = lanes_batch(X2, np.arange(S) % H)
    out["N2"] = {f"E>={t}": float(np.mean(best2 >= math.log(t))) for t in thrs}
    out["N2"]["replicates"] = B2
    return out
