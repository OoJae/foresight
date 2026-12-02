"""Foresight float twin (spec §4) and a fixed-point emulation of the brain formats (docs/brain-api.md).

Pipeline (each stage is a pure function of the previous one, so the hyperparameter grid is cheap):
1. ``features(stream)``: per tick and market, the raw features f1..f10, the tick-close utilization u_T, the per-tick
   maximum uHist, the Aave utilization, and the per-event inputs needed by the reservoir.
2. ``FeatureScaler``: centring and scaling constants fitted on july-train, then frozen.
3. ``run_reservoir``: the per-exogenous-event leaky reservoir (N=32, K=4, rtanh, leak shift s), stepped on every
   exogenous Morpho event and once per tick; reset at every tape change (resetSlots).
4. ``run_heads``: test-then-train NLMS pinball q90 heads (champion on z=[x;f;1], LIN on [f;1]) pooled across
   markets, with the head bias frozen after warm-up, and FROZEN = end-of-warm-up weights.
5. ``calibrate``: per-market Mondrian ACI offsets theta for every predictor (CP* = persistence + theta).
6. ``eprocess``: lane-wise e-process with ONS lambda (spec §4.4).

Float64 throughout, except ``FixedBrain``, which reproduces the int formats (Q14 state, Q12 inputs, Q8.24 weights,
Q24 forecasts, round-half-even shifts, saturation) to measure the quantization cost.
"""
from __future__ import annotations

import math
from dataclasses import dataclass, field

import numpy as np
from Crypto.Hash import keccak as _keccak

from tape import Tick

# Cache versions (research/experiments.py keys its feature and reservoir-state caches on them): bump when the feature
# definitions or the reservoir derivation change, so a stale cache is never reused.
FEATURES_VERSION = 2  # 2: f5/f6 per-event normalisation and (block, logIndex) Aave merge, as on chain
RESERVOIR_VERSION = 2  # 2: the deployed brain's derivation (linear probing, sign bit 255)
N_RES = 32
K_REC = 4
K_IN = 2
W_MAG = 0.225
WIN_MAG = 0.5
BIAS_LEVELS = (-0.1, 0.0, 0.1)
N_E = 8
N_F = 10
D = N_RES + N_F + 1  # 43
TAU = 0.9
EPS = 2.0**-4
WCLIP = 8.0
THETA_LO, THETA_HI = -0.2, 0.3
FEATURE_NAMES = ["f1_level", "f2_logfree", "f3_ewma_du_fast", "f4_ewma_du_slow", "f5_net_borrow", "f6_net_supply",
                 "f7_pos_jumps", "f8_max_flow_over_free", "f9_aave_du", "f10_peer_stress"]
DAGGER = [5, 6, 7, 9]  # f6, f7, f8, f10 (0-based)
PROVISIONAL_SEED = "0x" + _keccak.new(digest_bits=256, data=b"foresight/research/provisional-seed-v1").hexdigest()


# ---------------------------------------------------------------------------------------------------------------------
# Reservoir generation from a seed: the deployed brain's derivation (ReferenceBrain.reservoirRow), bit for bit
# ---------------------------------------------------------------------------------------------------------------------

def keccak256(b: bytes) -> bytes:
    return _keccak.new(digest_bits=256, data=b).digest()


def _abi_encode_seed(seed: bytes, tag: str, r: int, k: int) -> bytes:
    """abi.encode(bytes32 seed, string tag, uint256 r, uint256 k)."""
    t = tag.encode()
    head = seed + (128).to_bytes(32, "big") + r.to_bytes(32, "big") + k.to_bytes(32, "big")
    tail = len(t).to_bytes(32, "big") + t + b"\x00" * ((32 - len(t) % 32) % 32)
    return head + tail


def _h(seed: bytes, tag: str, r: int, k: int) -> int:
    return int.from_bytes(keccak256(_abi_encode_seed(seed, tag, r, k)), "big")


@dataclass
class Reservoir:
    seed: str
    cols: np.ndarray  # (N, K) column index
    signs: np.ndarray  # (N, K) +-1
    in_cols: np.ndarray  # (N, K_IN)
    in_signs: np.ndarray
    bias: np.ndarray  # (N,)
    W: np.ndarray = field(init=False)
    Win: np.ndarray = field(init=False)

    def __post_init__(self):
        self.W = np.zeros((N_RES, N_RES))
        self.Win = np.zeros((N_RES, N_E))
        for r in range(N_RES):
            for k in range(K_REC):
                self.W[r, self.cols[r, k]] += self.signs[r, k] * W_MAG
            for k in range(K_IN):
                self.Win[r, self.in_cols[r, k]] += self.in_signs[r, k] * WIN_MAG

    @staticmethod
    def from_seed(seed_hex: str) -> "Reservoir":
        """The derivation of the deployed brain (ReferenceBrain.reservoirRow, twin/brain.ts deriveReservoir), bit for
        bit. Row r, slot k: h = keccak256(abi.encode(seed, "W", r, k)); column = h & 31, then linear probing
        (c + 1) mod 32 to the first column not already used by the row's earlier slots, so every row has K distinct
        columns; sign = - if bit 255 of h is set. Inputs: tag "Win", lane = h & 7 with the same probing over 8 lanes,
        sign from bit 255. Bias: h = keccak256(abi.encode(seed, "b", r, 0)), b = (-0.1, 0, +0.1)[h % 3].

        Until 2026-12 this function used column = h % 32 with collisions adding up and the sign from bit 8, a reservoir
        the chain cannot instantiate (review finding; tests/test_twin.py now checks equality with the twin)."""
        seed = bytes.fromhex(seed_hex[2:])
        cols = np.zeros((N_RES, K_REC), int)
        signs = np.zeros((N_RES, K_REC), int)
        ic = np.zeros((N_RES, K_IN), int)
        isg = np.zeros((N_RES, K_IN), int)
        b = np.zeros(N_RES)
        for r in range(N_RES):
            used: list[int] = []
            for k in range(K_REC):
                h = _h(seed, "W", r, k)
                c = h & (N_RES - 1)
                while c in used:
                    c = (c + 1) % N_RES
                used.append(c)
                cols[r, k] = c
                signs[r, k] = -1 if h >> 255 else 1
            used_in: list[int] = []
            for k in range(K_IN):
                h = _h(seed, "Win", r, k)
                d = h & (N_E - 1)
                while d in used_in:
                    d = (d + 1) % N_E
                used_in.append(d)
                ic[r, k] = d
                isg[r, k] = -1 if h >> 255 else 1
            b[r] = BIAS_LEVELS[_h(seed, "b", r, 0) % 3]
        return Reservoir(seed_hex, cols, signs, ic, isg, b)


def rtanh(p):
    """p(27+p^2)/(27+9p^2), clamped to +-1 for |p| >= 3."""
    p = np.asarray(p, dtype=float)
    out = p * (27 + p * p) / (27 + 9 * p * p)
    return np.where(p >= 3, 1.0, np.where(p <= -3, -1.0, out))


# ---------------------------------------------------------------------------------------------------------------------
# Features
# ---------------------------------------------------------------------------------------------------------------------

@dataclass
class TapeFeatures:
    """Per tape: K ticks x M markets."""
    name: str
    ids: list[str]
    t: np.ndarray  # (K,)
    u: np.ndarray  # (K, M) tick-close utilization (truth)
    uh: np.ndarray  # (K, M) per-tick max utilization
    tsa: np.ndarray  # (K, M) wei as float
    tba: np.ndarray
    ua: np.ndarray  # (K,) Aave u at tick close (latest filtered update)
    f: np.ndarray  # (K, M, 10) raw features
    events: list  # per tick: list of (m, e_raw dict) for exogenous events, in chain order
    n_events: int = 0


def u_of(tsa: int, tba: int) -> float:
    return (tba / tsa) if tsa > 0 else 0.0


def f2_of(u: float) -> float:
    return -0.5 * math.log2(max(1.0 - u, 2.0**-16))


def features(name: str, ids: list[str], ticks: list[Tick], u0: list[float], ua0: float) -> TapeFeatures:
    """Raw features f1..f10 at every tick close, and the per-event raw inputs. Δu_ex = all mainnet flows (no own
    adapter on mainnet). EWMAs are per tick; jumps, flows and f8 aggregate the events inside the tick."""
    K, M = len(ticks), len(ids)
    u = np.zeros((K, M))
    uh = np.zeros((K, M))
    tsa = np.zeros((K, M))
    tba = np.zeros((K, M))
    ua = np.zeros(K)
    f = np.zeros((K, M, N_F))
    m3 = np.zeros(M)
    m4 = np.zeros(M)
    m5 = np.zeros(M)
    m6 = np.zeros(M)
    m7 = np.zeros(M)
    m9 = 0.0
    u_prev = np.array(u0, float)
    ua_prev = ua0
    ua_cur = ua0
    ev_out = []
    n_ev = 0
    for k, tk in enumerate(ticks):
        u_cur = u_prev.copy()
        hmax = u_prev.copy()
        nb = np.zeros(M)
        ns = np.zeros(M)
        pj = np.zeros(M)
        f8 = np.zeros(M)
        tick_ev = []
        # Merge Aave updates and Morpho events in chain order (block, logIndex), as the TapeDriver re-emits them and
        # FR-LAB receives them: an Aave update later in the same block is not seen by an earlier Morpho event. (Until
        # 2026-12 the merge was by timestamp with Aave first, a small look-ahead: review finding.)
        ai = 0
        tx_markets: dict[str, set] = {}
        for ev in tk.events:
            while ai < len(tk.aave) and (tk.aave[ai][2], tk.aave[ai][3]) < (ev.block, ev.log_index):
                ua_cur = tk.aave[ai][1]
                ai += 1
            m = ev.m
            free0 = ev.tsa0 - ev.tba0
            u0e = u_of(ev.tsa0, ev.tba0)
            u1e = u_of(ev.tsa1, ev.tba1)
            u_cur[m] = u1e
            hmax[m] = max(hmax[m], u1e)
            drain = ev.kind in ("W", "B")
            sign = 1.0 if drain else -1.0
            size = sign * ev.assets / max(free0, 1)
            # f5, f6 as the chain computes them (Mirror.onMorpho): each event's assets over the supply just before it,
            # summed over the tick. (Until 2026-12: the tick's net assets over the close supply; review finding.)
            frac = ev.assets / ev.tsa0 if ev.tsa0 > 0 else 0.0
            if ev.kind == "S":
                ns[m] += frac
            elif ev.kind == "W":
                ns[m] -= frac
            elif ev.kind == "B":
                nb[m] += frac
            elif ev.kind in ("R", "L"):
                nb[m] -= frac
            pj[m] += max(0.0, u1e - u0e)
            if drain:
                f8[m] = max(f8[m], min(4.0, ev.assets / max(free0, 1)))
            seen = tx_markets.setdefault(ev.tx, set())
            cross = 1.0 if any(x != m for x in seen) else 0.0
            seen.add(m)
            tick_ev.append((m, {"size": float(np.clip(size, -4, 4)), "supply": 1.0 if ev.kind in ("S", "W") else 0.0,
                                "borrow": 1.0 if ev.kind in ("B", "R", "L") else 0.0, "cross": cross, "u": u1e,
                                "ua": ua_cur, "kind": ev.kind, "assets": ev.assets / 1e18}))
            n_ev += 1
        while ai < len(tk.aave):
            ua_cur = tk.aave[ai][1]
            ai += 1
        for m in range(M):
            ts_, tb_ = tk.truth[m]
            uT = u_of(ts_, tb_)
            hmax[m] = max(hmax[m], uT)
            du = uT - u_prev[m]
            m3[m] += 0.25 * (du - m3[m])
            m4[m] += (1 / 32) * (du - m4[m])
            m5[m] += 0.25 * (nb[m] - m5[m])
            m6[m] += 0.25 * (ns[m] - m6[m])
            m7[m] += 0.25 * (pj[m] - m7[m])
            u[k, m], uh[k, m], tsa[k, m], tba[k, m] = uT, hmax[m], ts_, tb_
            f[k, m, 0] = 4 * uT - 2
            f[k, m, 1] = f2_of(uT)
            f[k, m, 2] = 32 * m3[m]
            f[k, m, 3] = 32 * m4[m]
            f[k, m, 4] = 16 * m5[m]
            f[k, m, 5] = 16 * m6[m]
            f[k, m, 6] = 32 * m7[m]
            f[k, m, 7] = f8[m]
        dua = ua_cur - ua_prev
        m9 += 0.25 * (dua - m9)
        f[k, :, 8] = 32 * m9
        for m in range(M):
            others = [f[k, j, 2] for j in range(M) if j != m]
            f[k, m, 9] = max(others) if others else 0.0
        ua[k] = ua_cur
        ua_prev = ua_cur
        u_prev = u[k].copy()
        ev_out.append(tick_ev)
    return TapeFeatures(name, ids, np.array([tk.t for tk in ticks]), u, uh, tsa, tba, ua, f, ev_out, n_ev)


@dataclass
class FeatureScaler:
    c: np.ndarray
    s: np.ndarray

    @staticmethod
    def fit(fs: list[np.ndarray]) -> "FeatureScaler":
        """Centre = July mean. Scale = max(std, max|f - c| / 4) so July's extremes land within +-4 (half the Q12
        range); f1 and f2 additionally keep their whole design range (u in [0, 1]) inside +-8."""
        X = np.concatenate([x.reshape(-1, N_F) for x in fs])
        c = X.mean(0)
        s = np.maximum(X.std(0), np.abs(X - c).max(0) / 4)
        s[0] = max(s[0], (c[0] + 2) / 8, (2 - c[0]) / 8)
        s[1] = max(s[1], (8 - c[1]) / 8, c[1] / 8)
        s = np.maximum(s, 1e-6)
        return FeatureScaler(c, s)

    def __call__(self, f: np.ndarray) -> np.ndarray:
        return np.clip((f - self.c) / self.s, -8, 8)


# ---------------------------------------------------------------------------------------------------------------------
# Reservoir pass
# ---------------------------------------------------------------------------------------------------------------------

def event_input(ev: dict, fs_scaled_level: tuple[float, float], dua: float) -> np.ndarray:
    return np.array([ev["size"], ev["supply"], ev["borrow"], ev["cross"], fs_scaled_level[0], fs_scaled_level[1],
                     float(np.clip(32 * dua, -4, 4)), 0.0])


def run_reservoir(tf: TapeFeatures, res: Reservoir, scaler: FeatureScaler, s: int, use_events: bool = True) -> np.ndarray:
    """x after the tick step at every tick close: (K, M, N). x resets to 0 at the tape start."""
    K, M = tf.u.shape
    X = np.zeros((K, M, N_RES))
    x = np.zeros((M, N_RES))
    ua_last = np.full(M, tf.ua[0] if K else 0.0)
    fsc = scaler(tf.f)
    leak = 2.0**-s
    c0, s0, c1, s1 = scaler.c[0], scaler.s[0], scaler.c[1], scaler.s[1]
    for k in range(K):
        if use_events:
            for m, ev in tf.events[k]:
                ue = ev["u"]
                lv = (float(np.clip((4 * ue - 2 - c0) / s0, -8, 8)), float(np.clip((f2_of(ue) - c1) / s1, -8, 8)))
                e = event_input(ev, lv, ev["ua"] - ua_last[m])
                ua_last[m] = ev["ua"]
                p = res.W @ x[m] + res.Win @ e + res.bias
                x[m] = x[m] + (rtanh(p) - x[m]) * leak
        for m in range(M):
            e = np.array([0, 0, 0, 0, fsc[k, m, 0], fsc[k, m, 1], float(np.clip(32 * (tf.ua[k] - ua_last[m]), -4, 4)), 1.0])
            ua_last[m] = tf.ua[k]
            p = res.W @ x[m] + res.Win @ e + res.bias
            x[m] = x[m] + (rtanh(p) - x[m]) * leak
            X[k, m] = x[m]
    return X


# ---------------------------------------------------------------------------------------------------------------------
# Heads: test-then-train NLMS pinball
# ---------------------------------------------------------------------------------------------------------------------

def persistence_init(scaler: FeatureScaler, dim_x: int, offset: float = 0.02) -> np.ndarray:
    """Weights such that w.z = u + offset, through the centred and scaled f1 (spec: init = persistence + 0.02)."""
    w = np.zeros(dim_x + N_F + 1)
    w[dim_x + 0] = scaler.s[0] / 4
    w[-1] = (scaler.c[0] + 2) / 4 + offset
    return w


def labels(uh: np.ndarray, H: int) -> np.ndarray:
    """y[k] = max(uh[k+1 .. k+H]) for the commitment made at tick k; NaN where it would cross the tape end."""
    K, M = uh.shape
    y = np.full((K, M), np.nan)
    for k in range(K - H):
        y[k] = uh[k + 1 : k + H + 1].max(0)
    return y


@dataclass
class HeadState:
    w: np.ndarray
    v: np.ndarray
    w_frozen: np.ndarray | None = None
    freeze_bias: bool = False
    n_updates: int = 0


def nlms(w: np.ndarray, z: np.ndarray, y: float, eta: float, freeze_bias: bool) -> np.ndarray:
    q = float(w @ z)
    g = eta * (TAU - (1.0 if y < q else 0.0)) / (EPS + float(z @ z))
    dw = g * z
    if freeze_bias:
        dw[-1] = 0.0
    return np.clip(w + dw, -WCLIP, WCLIP)


def run_heads(Z: np.ndarray, F: np.ndarray, y: np.ndarray, H: int, st: HeadState, eta_w: float, eta_v: float,
              mask: np.ndarray | None = None) -> dict:
    """One tape. Z: (K, M, 43); F: (K, M, 11) = [f;1]; y: labels for commits (K, M).

    Order at each tick (spec §4.2): predict and commit with the current weights, then score and learn on the
    commitments that mature now (made at k-H), market by market in a fixed order.
    Returns raw (uncalibrated) head outputs per tick and market: q_esn, q_lin, q_frz.
    """
    K, M, _ = Z.shape
    q_esn = np.zeros((K, M))
    q_lin = np.zeros((K, M))
    q_frz = np.zeros((K, M))
    for k in range(K):
        q_esn[k] = Z[k] @ st.w
        q_lin[k] = F[k] @ st.v
        if st.w_frozen is not None:
            q_frz[k] = Z[k] @ st.w_frozen
        j = k - H
        if j >= 0:
            for m in range(M):
                yy = y[j, m]
                if np.isnan(yy) or (mask is not None and not mask[j, m]):
                    continue
                st.w = nlms(st.w, Z[j, m], yy, eta_w, st.freeze_bias)
                st.v = nlms(st.v, F[j, m], yy, eta_v, st.freeze_bias)
                st.n_updates += 1
    return {"q_esn": q_esn, "q_lin": q_lin, "q_frz": q_frz}


# ---------------------------------------------------------------------------------------------------------------------
# Calibration (Mondrian ACI per market and predictor), scoring, e-process
# ---------------------------------------------------------------------------------------------------------------------

def pinball(y, q):
    d = np.asarray(y) - np.asarray(q)
    return d * (TAU - (d < 0))


def aci(q_raw: np.ndarray, y: np.ndarray, H: int, gamma: float, theta0: np.ndarray | None = None,
        clamp=(THETA_LO, THETA_HI)) -> tuple[np.ndarray, np.ndarray, int]:
    """theta per market, updated when a commitment matures (H ticks later), using q* = q_raw + theta at commit time.
    Returns (q_star (K, M), theta_end (M,), clamp_hits)."""
    K, M = q_raw.shape
    th = np.zeros(M) if theta0 is None else theta0.copy()
    qs = np.zeros((K, M))
    hits = 0
    for k in range(K):
        qs[k] = q_raw[k] + th
        j = k - H
        if j >= 0:
            yy = y[j]
            ok = ~np.isnan(yy)
            miss = (yy > qs[j]) & ok
            th = th + gamma * np.where(ok, miss.astype(float) - (1 - TAU), 0.0)
            lo, hi = th < clamp[0], th > clamp[1]
            hits += int(lo.sum() + hi.sum())
            th = np.clip(th, clamp[0], clamp[1])
    return qs, th, hits


def clamp_q(q):
    """Forecasts are scored clamped to [0, 1]: labels are utilizations in [0, 1], so clamping can only lower the
    pinball loss, and the store clamps q90 to 1e18 anyway. It also gives the spec's bound |Delta| <= 0.9."""
    return np.clip(q, 0.0, 1.0)


def ons_lanes(delta: np.ndarray, H: int, lam_max: float = 0.5) -> dict:
    """Lane-wise e-process (spec §4.4). delta[t] = mean over markets of rho(y, q_CP*) - rho(y, q_model) for the label
    maturing at t (NaN = no label). Lane j = t mod H; within a lane, lambda is set by ONS from the lane's past only.
    Returns log-wealth paths per lane and min over lanes."""
    T = len(delta)
    logE = np.zeros(H)
    lam = np.zeros(H)
    A = np.ones(H)
    c = 2 / (2 - math.log(3))
    path_min = np.zeros(T)
    path = np.zeros((T, H))
    for t in range(T):
        j = t % H
        d = delta[t]
        if not np.isnan(d):
            fac = 1 + lam[j] * d
            logE[j] += math.log(fac)
            z = d / fac
            A[j] += z * z
            lam[j] = min(lam_max, max(0.0, lam[j] + c * z / A[j]))
        path[t] = logE
        path_min[t] = logE.min()
    return {"logE_end": logE.copy(), "logE_min_path": path_min, "logE_path": path, "lam_end": lam.copy()}


# ---------------------------------------------------------------------------------------------------------------------
# Fixed-point emulation of docs/brain-api.md
# ---------------------------------------------------------------------------------------------------------------------

def rhe_shift(v: int, s: int) -> int:
    """Arithmetic right shift with round-half-to-even."""
    if s <= 0:
        return v << (-s)
    q, r = divmod(v, 1 << s)
    half = 1 << (s - 1)
    if r > half or (r == half and (q & 1)):
        q += 1
    return q


def rhe_div(a: int, b: int) -> int:
    """a / b rounded half to even, b > 0."""
    q, r = divmod(a, b)
    if 2 * r > b or (2 * r == b and (q & 1)):
        q += 1
    return q


def sat(v: int, bits: int) -> int:
    lo, hi = -(1 << (bits - 1)), (1 << (bits - 1)) - 1
    return lo if v < lo else hi if v > hi else v


Q14, Q12, Q24 = 1 << 14, 1 << 12, 1 << 24
W_MAX = 8 * Q24


class FixedBrain:
    """Integer reference of step/predict/update. x: Q14 int16; e, f: Q12 int16; w: Q8.24 int32 clipped to +-8;
    q, y: Q24. 256-bit intermediate arithmetic (Python ints), round half to even, saturation on write."""

    def __init__(self, res: Reservoir):
        self.Wq = [[(int(res.cols[r, k]), int(res.signs[r, k]) * round(W_MAG * Q14)) for k in range(K_REC)] for r in range(N_RES)]
        self.Winq = [[(int(res.in_cols[r, k]), int(res.in_signs[r, k]) * round(WIN_MAG * Q14)) for k in range(K_IN)] for r in range(N_RES)]
        self.bq = [round(float(b) * Q14) for b in res.bias]

    @staticmethod
    def q(v: float, one: int, bits: int = 16) -> int:
        return sat(int(round(v * one)), bits) if math.isfinite(v) else 0

    @staticmethod
    def rtanh_q14(p: int) -> int:
        if p >= 3 * Q14:
            return Q14
        if p <= -3 * Q14:
            return -Q14
        p2 = p * p  # Q28
        num = p * (27 * (1 << 28) + p2)  # Q42
        den = 27 * (1 << 28) + 9 * p2  # Q28
        return rhe_div(num, den)  # Q14

    def step(self, x: list[int], e: list[int], s: int) -> list[int]:
        out = []
        for r in range(N_RES):
            acc = 0
            for c, wv in self.Wq[r]:
                acc += wv * x[c]  # Q28
            for c, wv in self.Winq[r]:
                acc += (wv * e[c]) << 2  # Q26 -> Q28
            acc += self.bq[r] << 14
            p = rhe_shift(acc, 14)  # Q14
            a = self.rtanh_q14(p)
            out.append(sat(x[r] + rhe_shift(a - x[r], s), 16))
        return out

    @staticmethod
    def predict(w: list[int], x: list[int], f: list[int]) -> int:
        acc = 0
        for i in range(N_RES):
            acc += w[i] * x[i]  # Q38
        for i in range(N_F):
            acc += (w[N_RES + i] * f[i]) << 2  # Q36 -> Q38
        acc += w[-1] << 14
        return rhe_shift(acc, 14)  # Q24

    @staticmethod
    def update(w: list[int], x: list[int], f: list[int], yq: int, qq: int, eta_q24: int, freeze_bias: bool) -> list[int]:
        n2 = sum(v * v for v in x) + (sum(v * v for v in f) << 4) + (1 << 28) + (1 << 24)  # Q28 (+ eps = 2^-4)
        c = (round(TAU * Q24) - (Q24 if yq < qq else 0))  # Q24
        coef = eta_q24 * c  # Q48
        out = list(w)
        for i in range(N_RES):
            out[i] = max(-W_MAX, min(W_MAX, w[i] + rhe_div(coef * x[i], n2 << 10)))  # Q48*Q14/Q28 = Q34 -> Q24
        for i in range(N_F):
            out[N_RES + i] = max(-W_MAX, min(W_MAX, w[N_RES + i] + rhe_div(coef * f[i], n2 << 8)))  # Q32 -> Q24
        if not freeze_bias:
            out[-1] = max(-W_MAX, min(W_MAX, w[-1] + rhe_div(coef * Q14, n2 << 10)))
        return out

    @staticmethod
    def predict_lin(v: list[int], f: list[int]) -> int:
        acc = 0
        for i in range(N_F):
            acc += v[i] * f[i]  # Q36
        acc += v[-1] << 12
        return rhe_shift(acc, 12)

    @staticmethod
    def update_lin(v: list[int], f: list[int], yq: int, qq: int, eta_q24: int, freeze_bias: bool) -> list[int]:
        n2 = (sum(x * x for x in f) << 4) + (1 << 28) + (1 << 24)
        c = (round(TAU * Q24) - (Q24 if yq < qq else 0))
        coef = eta_q24 * c
        out = list(v)
        for i in range(N_F):
            out[i] = max(-W_MAX, min(W_MAX, v[i] + rhe_div(coef * f[i], n2 << 8)))
        if not freeze_bias:
            out[-1] = max(-W_MAX, min(W_MAX, v[-1] + rhe_div(coef * Q14, n2 << 10)))
        return out


def weights_q24(w: np.ndarray) -> list[int]:
    return [max(-W_MAX, min(W_MAX, int(round(v * Q24)))) for v in w]


def pack_lanes(vals: list[int], lane_bits: int, words: int) -> list[int]:
    """Two's-complement lanes, lane i at bits [lane_bits*i, lane_bits*(i+1)) of word i // (256/lane_bits)."""
    per = 256 // lane_bits
    out = [0] * words
    mask = (1 << lane_bits) - 1
    for i, v in enumerate(vals):
        out[i // per] |= (v & mask) << (lane_bits * (i % per))
    return out


def weights_hash(w: np.ndarray) -> str:
    """Provisional weightsHash: keccak256(abi.encode(uint256[6] W)) of the Q8.24 lanes (brain-api packing)."""
    words = pack_lanes(weights_q24(w), 32, 6)
    return "0x" + keccak256(b"".join(x.to_bytes(32, "big") for x in words)).hex()
