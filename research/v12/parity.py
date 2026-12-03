"""D-9 / R-PARITY (spec D24; PREREG v1.2 sections 1.3, 1.4): S0.1c's HALLA recomputed with the chain's mixing semantics
(clamped Q15 experts, integer Hedge with Q15 cached weights, Q24 ensemble ACI) and Q24-rounded parameters, against
S0.1c's float HALLA, on july-train, july-holdout and KelpDAO.

    cd research && .venv/bin/python v12/parity.py      # writes v12/results/parity.json (a few minutes)

Definitions (DECLARE.md section 6, made exact in DECLARE-3.md section 2):
- **Modes of one loop** (`halla_tape`, `aci_tape`): "off" is S0.1c's float arithmetic line for line (unclamped experts
  in the mix, float log-weights, float ACI); "clamp" clamps the experts to [0, 1] in the mix, float otherwise
  (information); "chain" is spec 3.3-3.5 in integers: experts committed as q15Clamped(round(q_raw 2^24) + theta_Q24),
  ACI theta += rshift_halfEven(gamma_Q24 (2^24 1{y > q} - 1,677,722), 24) clamped to [-3,355,443, 5,033,165], labels
  rounded to Q15 for the losses and the miss tests; Hedge L_i = loss10 in Q15 units, x_i = udivHE(beta_Q24 (L_i -
  min L), 327,680), v' = max(v - x - max(v - x), INT32_MIN), cache m = rshift_halfEven(expNegQ24(-v'), 9); mix =
  udivHE((sum m_i q_i) << 9, sum m_i) in Q24; published q*_ENS = q15Clamped(mix + theta_ENS); theta_ENS by the same
  integer ACI on the published value. Parameters at their Q24 values (beta 207,126; gamma_E 131; gamma_CP 4,194,
  8,389, 16,777; gamma_ESN = gamma_LIN = gamma_FRZ 1,049; eta 10,486; all / 2^24). The NLMS heads stay in float with
  eta at its Q24 value (the chain's fixed-point NLMS is the FR-level twin's, spec section 10, not D-9).
- **Runs.** july-train cold, freeze (FRZ = end-of-train W, theta_FRZ = theta_ESN), july-holdout from the end-of-train
  state, KelpDAO from the end-of-train state (FR-LAB's order). Each mode carries its own state.
- **Gate check.** "off" must equal S0.1c's twin forecasts bit for bit (every expert, ESN-FRZ and HALLA, all three
  sets); otherwise the script stops.
- **Tolerances** (chain against off): L90 within +-0.1% per predictor (CP1, CP2, CP3, ESN, LIN, ENS = HALLA,
  FRZ = ESN-FRZ) per set; pooled coverage within +-0.2 pp per predictor per set; KelpDAO tier-change ticks of B (G1 on
  ENS's board, loss floor on CP1) and D (G1 on CP1's board) equal under board (a) fresh and (b) carried from
  july-train; the scaled-Delta e-process of ENS against CP1 (S0.1c's evidence.x_scaled + lanes, from E = 1 on each
  set) within 0.05 in log10 E at every step; ESN/ESN-FRZ within +-0.1% (holdout, KelpDAO). L90 and coverage use the
  float labels and the published values (Q15 / 2^15). A miss is reported, never re-tuned.
- **"mix only"** (information): S0.1c's float experts quantised to Q15, then the chain's Hedge and ensemble ACI; it
  separates the mixing semantics from the expert recomputation.
"""
from __future__ import annotations

import copy
import math
import os
import sys
import time
from types import SimpleNamespace as NS

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402

T0 = time.time()
H = 8
TAU = 0.9
THETA_LO, THETA_HI = -0.2, 0.3  # model.THETA_LO, THETA_HI (checked in the tests)
Q24 = 1 << 24
Q15 = 1 << 15
INT32_MIN = -(1 << 31)
LN2_Q24 = 11_629_080
TENTH_Q24 = 1_677_722
THETA_LO_Q24, THETA_HI_Q24 = -3_355_443, 5_033_165
LOSS_SCALE = 327_680  # 10 * 2^15
SPEC_Q24 = {"beta": 207_126, "gamma_ens": 131, "gamma_cp": (4_194, 8_389, 16_777), "gamma_net": 1_049, "eta": 10_486}
TOL = {"l90_rel": 0.001, "coverage_pp": 0.2, "log10E": 0.05, "esn_frz_rel": 0.001}
EXPERTS = ("cp1", "cp2", "cp3", "esn", "lin")
PREDS = ("cp1", "cp2", "cp3", "esn", "lin", "halla", "esn_frz")
MODES = ("off", "clamp", "chain")


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


# ---------------------------------------------------------------------------------------------------------------------
# Fixed-point primitives (spec 3.4, Q.sol)
# ---------------------------------------------------------------------------------------------------------------------

def rshift_he(v: int, s: int) -> int:
    """v / 2^s rounded half to even (Q.rshift)."""
    if s == 0:
        return v
    q = v >> s
    rem = v - (q << s)
    half = 1 << (s - 1)
    if rem > half or (rem == half and q & 1):
        q += 1
    return q


def rshift_he_np(v, s: int) -> np.ndarray:
    v = np.asarray(v, np.int64)
    q = v >> s
    rem = v - (q << s)
    half = np.int64(1) << np.int64(s - 1)
    return q + ((rem > half) | ((rem == half) & ((q & 1) == 1))).astype(np.int64)


def udiv_he(n: int, d: int) -> int:
    q, r = divmod(n, d)
    if 2 * r > d or (2 * r == d and q & 1):
        q += 1
    return q


def udiv_he_np(n, d) -> np.ndarray:
    n, d = np.asarray(n, np.int64), np.asarray(d, np.int64)
    q = n // d
    r = n - q * d
    return q + ((2 * r > d) | ((2 * r == d) & ((q & 1) == 1))).astype(np.int64)


def exp_neg_q24(x: int) -> int:
    """e^-x for x >= 0 in Q24 (spec 3.4): range reduction by LN2, Horner n = 10..1 in Q48, rshift_halfEven(t, 24 + k)."""
    if x < 0:
        raise ValueError("expNegQ24 takes x >= 0")
    if x >= 17 * Q24:
        return 0
    k = x // LN2_Q24
    r = (x - k * LN2_Q24) << 24
    one = 1 << 48
    t = one
    for n in range(10, 0, -1):
        t = one - ((r * t) >> 48) // n
    return rshift_he(t, 24 + k)


_M_CACHE: dict[int, int] = {}


def cache_weight(v: int) -> int:
    """m = rshift_halfEven(expNegQ24(-v), 9) for a log-weight v <= 0 (Q15; 32,768 at v = 0)."""
    m = _M_CACHE.get(v)
    if m is None:
        m = rshift_he(exp_neg_q24(-v), 9)
        _M_CACHE[v] = m
    return m


def q15_clamped_np(q24) -> np.ndarray:
    """Q.q15Clamped: 0 at or below 0, 32,768 at or above 1, else rshift_halfEven(q, 9)."""
    return rshift_he_np(np.clip(np.asarray(q24, np.int64), 0, Q24), 9)


def loss10_np(y, q) -> np.ndarray:
    """ForesightScore.loss10: 10 rho(y, q) in Q15 units (9 (y - q) if y >= q, else q - y)."""
    y, q = np.asarray(y, np.int64), np.asarray(q, np.int64)
    return np.where(y >= q, 9 * (y - q), q - y)


def to_q24(x) -> np.ndarray:
    return np.rint(np.asarray(x, float) * Q24).astype(np.int64)


def labels_q15(y: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    ok = ~np.isnan(y)
    return np.where(ok, np.rint(np.nan_to_num(y) * Q15), 0).astype(np.int64), ok


def q24_params(chosen: dict) -> dict:
    """The decimal configuration rounded half to even to Q24 (Python's round is half-even)."""
    r = lambda x: int(round(x * Q24))  # noqa: E731
    return {"beta": r(chosen["halla"][0]), "gamma_ens": r(chosen["halla"][2]),
            "gamma_cp": tuple(r(g) for g in chosen["cp_gammas"]), "gamma_net": r(chosen["esn"][1]),
            "gamma_lin": r(chosen["lin"][1]), "eta": r(chosen["esn"][0]), "eta_lin": r(chosen["lin"][0]),
            "theta0_cp": r(chosen["cp_theta0"]), "alpha": r(chosen["halla"][1])}


# ---------------------------------------------------------------------------------------------------------------------
# ACI (one expert or the ensemble), float or integer
# ---------------------------------------------------------------------------------------------------------------------

def aci_float(q_raw: np.ndarray, y: np.ndarray, th0: np.ndarray, gamma: float, h: int = H):
    """model.aci, line for line. Returns (q*, theta_end, clamp hits)."""
    K, M = q_raw.shape
    th = np.asarray(th0, float).copy()
    qs = np.zeros((K, M))
    hits = 0
    for k in range(K):
        qs[k] = q_raw[k] + th
        j = k - h
        if j >= 0:
            yy = y[j]
            ok = ~np.isnan(yy)
            miss = (yy > qs[j]) & ok
            th = th + gamma * np.where(ok, miss.astype(float) - (1 - TAU), 0.0)
            lo, hi = th < THETA_LO, th > THETA_HI
            hits += int(lo.sum() + hi.sum())
            th = np.clip(th, THETA_LO, THETA_HI)
    return qs, th, hits


def aci_q24(qr_q24: np.ndarray, yq: np.ndarray, yok: np.ndarray, th0: np.ndarray, gamma_q24: int, h: int = H):
    """The chain's ACI: commit q15Clamped(q_raw + theta) (Q15); at maturity theta += rshift_halfEven(gamma (1{y > q}
    2^24 - 0.1 in Q24), 24), clamped. Returns (committed Q15 (K, M), theta_end, clamp hits)."""
    K, M = qr_q24.shape
    th = np.asarray(th0, np.int64).copy()
    qc = np.zeros((K, M), np.int64)
    hits = 0
    up, dn = rshift_he(gamma_q24 * (Q24 - TENTH_Q24), 24), rshift_he(gamma_q24 * -TENTH_Q24, 24)
    for k in range(K):
        qc[k] = q15_clamped_np(qr_q24[k] + th)
        j = k - h
        if j >= 0:
            ok = yok[j]
            if ok.any():
                miss = ok & (yq[j] > qc[j])
                t = np.where(ok, th + np.where(miss, up, dn), th)
                hits += int(((t < THETA_LO_Q24) | (t > THETA_HI_Q24)).sum())
                th = np.clip(t, THETA_LO_Q24, THETA_HI_Q24)
    return qc, th, hits


# ---------------------------------------------------------------------------------------------------------------------
# HALLA: Hedge over the five experts + ensemble ACI, in one loop with three modes
# ---------------------------------------------------------------------------------------------------------------------

def new_hbook(mode: str) -> dict:
    return {"mode": mode, "lw": {}, "v": {}, "m": {}, "th": {}}


def halla_tape(Q: np.ndarray, y: np.ndarray, ids: list, book: dict, beta, gamma, mode: str, h: int = H) -> dict:
    """Q: (5, K, M) experts as committed (float for off/clamp, Q15 int for chain). Returns q (published: float, or Q15
    int for chain), raw (the mix), P (weights used at each tick). Mutates `book` (per market id)."""
    n, K, M = Q.shape
    if mode in ("off", "clamp"):
        LW = np.stack([book["lw"].get(i, np.zeros(n)) for i in ids]).astype(float)
        Qc = np.clip(Q, 0.0, 1.0)
        Qm = Qc if mode == "clamp" else Q
        th = np.array([book["th"].get(i, 0.0) for i in ids], float)
        raw = np.empty((K, M))
        qs = np.zeros((K, M))
        P = np.empty((K, M, n))
        hits = 0
        for k in range(K):
            p = np.exp(LW - LW.max(1, keepdims=True))
            p /= p.sum(1, keepdims=True)
            P[k] = p
            raw[k] = (p * Qm[:, k, :].T).sum(1)
            qs[k] = raw[k] + th
            j = k - h
            if j >= 0:
                yy = y[j]
                ok = ~np.isnan(yy)
                if ok.any():
                    d = np.where(ok, yy, 0.0)[None, :] - Qc[:, j, :]
                    loss = d * (TAU - (d < 0))
                    V = LW - beta * loss.T
                    V = V - V.max(1, keepdims=True)  # alpha = 0 (checked by the caller)
                    LW = np.where(ok[:, None], V, LW)
                miss = (yy > qs[j]) & ok
                th = th + gamma * np.where(ok, miss.astype(float) - (1 - TAU), 0.0)
                lo, hi = th < THETA_LO, th > THETA_HI
                hits += int(lo.sum() + hi.sum())
                th = np.clip(th, THETA_LO, THETA_HI)
        for i, mid in enumerate(ids):
            book["lw"][mid] = LW[i].copy()
            book["th"][mid] = float(th[i])
        return {"q": qs, "raw": raw, "P": P, "hits": hits}
    if mode != "chain":
        raise ValueError(mode)
    Qq = np.asarray(Q, np.int64)
    yq, yok = labels_q15(y)
    V = np.stack([np.asarray(book["v"].get(i, [0] * n), np.int64) for i in ids])  # (M, n) log-weights, max 0
    Mc = np.stack([np.asarray(book["m"].get(i, [Q15] * n), np.int64) for i in ids])  # (M, n) cached Q15 weights
    th = np.array([book["th"].get(i, 0) for i in ids], np.int64)
    up, dn = rshift_he(gamma * (Q24 - TENTH_Q24), 24), rshift_he(gamma * -TENTH_Q24, 24)
    raw = np.empty((K, M), np.int64)
    pub = np.empty((K, M), np.int64)
    P = np.empty((K, M, n))
    hits = 0
    for k in range(K):
        den = Mc.sum(1)
        num = (Mc * Qq[:, k, :].T).sum(1) << 9  # Q39
        raw[k] = udiv_he_np(num, den)  # Q24
        pub[k] = q15_clamped_np(raw[k] + th)
        P[k] = Mc / den[:, None]
        j = k - h
        if j >= 0:
            ok = yok[j]
            if ok.any():
                for m in np.nonzero(ok)[0]:
                    L = loss10_np(yq[j, m], Qq[:, j, m])  # (n,)
                    x = udiv_he_np(beta * (L - L.min()), LOSS_SCALE)
                    a = V[m] - x
                    v = np.maximum(a - a.max(), INT32_MIN)
                    V[m] = v
                    Mc[m] = [cache_weight(int(vi)) for vi in v]
                miss = ok & (yq[j] > pub[j])
                t = np.where(ok, th + np.where(miss, up, dn), th)
                hits += int(((t < THETA_LO_Q24) | (t > THETA_HI_Q24)).sum())
                th = np.clip(t, THETA_LO_Q24, THETA_HI_Q24)
    for i, mid in enumerate(ids):
        book["v"][mid] = [int(x) for x in V[i]]
        book["m"][mid] = [int(x) for x in Mc[i]]
        book["th"][mid] = int(th[i])
    return {"q": pub, "raw": raw, "P": P, "hits": hits}


# ---------------------------------------------------------------------------------------------------------------------
# Experts and the carried state (S0.1c's predictors.run_tape, restricted to what D-9 scores)
# ---------------------------------------------------------------------------------------------------------------------

def new_state(w_esn: np.ndarray, w_lin: np.ndarray, mode: str) -> dict:
    return {"mode": mode, "w": {"esn": w_esn.copy(), "lin": w_lin.copy()}, "w_frz": None, "freeze_bias": False,
            "frozen": False, "th": {e: {} for e in ("cp1", "cp2", "cp3", "esn", "lin", "esn_frz")},
            "hedge": new_hbook(mode)}


def freeze(st: dict) -> None:
    """End of warm-up (predictors.freeze, for what D-9 scores): FRZ keeps W, its theta starts at ESN's; bias frozen."""
    st["w_frz"] = st["w"]["esn"].copy()
    st["th"]["esn_frz"] = dict(st["th"]["esn"])
    st["freeze_bias"] = True
    st["frozen"] = True


def run_tape(c, st: dict, par: dict, P_mod, design) -> dict:
    """par: {'eta', 'eta_lin', 'gamma_cp' (3), 'gamma_net', 'gamma_lin', 'beta', 'gamma_ens', 'theta0_cp'} as floats
    (off/clamp) or Q24 ints (chain; eta stays a float). Returns {name: committed (K, M)} (Q15 ints for chain)."""
    mode = st["mode"]
    chain = mode == "chain"
    ids, y, u = list(c.ids), c.y, c.u
    yq, yok = labels_q15(y)
    out = {}

    def aci(name, qr, gamma, theta0=0.0):
        book = st["th"][name]
        if chain:
            th0 = np.array([book.get(i, int(theta0)) for i in ids], np.int64)
            q, th, _ = aci_q24(to_q24(qr), yq, yok, th0, gamma)
            for i, v in zip(ids, th):
                book[i] = int(v)
        else:
            th0 = np.array([book.get(i, theta0) for i in ids], float)
            q, th, _ = aci_float(qr, y, th0, gamma)
            for i, v in zip(ids, th):
                book[i] = float(v)
        return q

    Zc, F = design(c, "esn"), design(c, "lin")
    qr, st["w"]["esn"] = P_mod.head_run(Zc, y, st["w"]["esn"], par["eta"], st["freeze_bias"])
    out["esn"] = aci("esn", qr, par["gamma_net"])
    qr, st["w"]["lin"] = P_mod.head_run(F, y, st["w"]["lin"], par["eta_lin"], st["freeze_bias"])
    out["lin"] = aci("lin", qr, par["gamma_lin"])
    for i, g in enumerate(par["gamma_cp"]):
        out[f"cp{i + 1}"] = aci(f"cp{i + 1}", u, g, par["theta0_cp"])
    Q = np.stack([out[e] for e in EXPERTS])
    r = halla_tape(Q, y, ids, st["hedge"], par["beta"], par["gamma_ens"], mode)
    out["halla"], out["halla_raw"], out["P_halla"] = r["q"], r["raw"], r["P"]
    if st["frozen"]:
        out["esn_frz"] = aci("esn_frz", Zc @ st["w_frz"], par["gamma_net"])
    return out


def mix_only(fc_ref: dict, ctxs: dict, qp: dict) -> dict:
    """Information: the given float experts quantised to Q15 (q15Clamped of the Q24 value), then the chain's Hedge and
    ensemble ACI, in the run order (train cold; holdout continues; KelpDAO from the end-of-train book)."""
    book = new_hbook("chain")
    book_train = None
    out = {}
    for s in ("train", "hold", "kelp"):
        b = copy.deepcopy(book_train) if s == "kelp" else book
        Qq = np.stack([q15_clamped_np(to_q24(fc_ref[s][e])) for e in EXPERTS])
        r = halla_tape(Qq, ctxs[s].y, list(ctxs[s].ids), b, qp["beta"], qp["gamma_ens"], "chain")
        out[s] = {"halla": r["q"] / Q15}
        if s == "train":
            book_train = copy.deepcopy(book)
    return out


def as_float(fc: dict, mode: str) -> dict:
    if mode != "chain":
        return fc
    return {k: (v / Q15 if k in PREDS else v) for k, v in fc.items()}


# ---------------------------------------------------------------------------------------------------------------------
# Comparisons
# ---------------------------------------------------------------------------------------------------------------------

def l90(y: np.ndarray, q: np.ndarray) -> tuple[float, int]:
    ok = ~np.isnan(y)
    d = y[ok] - np.clip(q[ok], 0.0, 1.0)
    return float((d * (TAU - (d < 0))).sum()), int(ok.sum())


def coverage(y: np.ndarray, q: np.ndarray) -> float:
    ok = ~np.isnan(y)
    return float(np.mean(y[ok] <= np.clip(q[ok], 0.0, 1.0)))


def compare_set(y: np.ndarray, ref: dict, alt: dict, preds=PREDS) -> dict:
    out = {}
    for p in preds:
        if p not in ref or p not in alt:
            continue
        La, n = l90(y, alt[p])
        Lr, _ = l90(y, ref[p])
        ca, cr = coverage(y, alt[p]), coverage(y, ref[p])
        rel = La / Lr - 1
        out[p] = {"L90_ref": Lr, "L90_alt": La, "rel": rel, "labels": n, "cov_ref": cr, "cov_alt": ca,
                  "cov_diff_pp": 100 * (ca - cr), "l90_ok": abs(rel) <= TOL["l90_rel"],
                  "cov_ok": abs(100 * (ca - cr)) <= TOL["coverage_pp"],
                  "max_abs_diff": float(np.max(np.abs(np.clip(alt[p], 0, 1) - np.clip(ref[p], 0, 1))))}
    return out


def change_ticks(arr) -> list[int]:
    a = np.asarray(arr, bool)
    out = [0] if len(a) and a[0] else []
    return out + [int(k) for k in np.nonzero(a[1:] != a[:-1])[0] + 1]


def ratio_check(y, ref: dict, alt: dict, a: str, b: str) -> dict:
    rr = l90(y, ref[a])[0] / l90(y, ref[b])[0]
    ra = l90(y, alt[a])[0] / l90(y, alt[b])[0]
    return {"ref": rr, "alt": ra, "rel": ra / rr - 1, "ok": abs(ra / rr - 1) <= TOL["esn_frz_rel"]}


def streams(EV, ctxs: dict, fcs: dict) -> dict:
    """Streams of the published predictor (halla) and CP1 for train, hold, kelp; kelp_b = train then kelp."""
    s = {k: EV.build_stream([NS(y=ctxs[k].y, u=ctxs[k].u)], {"halla": [fcs[k]["halla"]], "cp1": [fcs[k]["cp1"]]})
         for k in ("train", "hold", "kelp")}
    s["kelp_b"] = EV.concat_streams(s["train"], s["kelp"])
    return s


def gate_ticks(EV, ss: dict) -> dict:
    out = {}
    for board, ti, s in (("a", 0, ss["kelp"]), ("b", 1, ss["kelp_b"])):
        for arm, (qm, qr) in (("B", ("halla", "cp1")), ("D", ("cp1", "cp1"))):
            g = EV.gate_run(s, qm, qr, EV.GateCfg("G1"))
            arr = EV.per_tick(s, g["open"])[ti]
            out[f"{arm}|{board}"] = {"change_ticks": change_ticks(arr), "open": arr}
    return out


def eproc_paths(EV, ss: dict) -> dict:
    return {k: EV.lanes(EV.x_scaled(ss[k], "halla", "cp1"), ss[k].lane) for k in ("train", "hold", "kelp")}


# ---------------------------------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------------------------------

def main():
    lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "twin.py"))
    import twin  # noqa: E402
    import ens_common as C  # noqa: E402
    import evidence as EV  # noqa: E402
    import model as Mdl  # noqa: E402
    import predictors as P  # noqa: E402

    assert (Mdl.THETA_LO, Mdl.THETA_HI, Mdl.TAU, C.H) == (THETA_LO, THETA_HI, TAU, H)
    C.CACHE = os.path.join(VC.CACHE, "ens_reservoir")  # S0.1c's reservoir cache, redirected (as twin.py)
    tw = twin.load()
    ch = C.unlock_oos()
    chosen = ch["chosen"]
    qp = q24_params(chosen)
    spec_ok = (qp["beta"], qp["gamma_ens"], qp["gamma_cp"], qp["gamma_net"], qp["eta"]) == (
        SPEC_Q24["beta"], SPEC_Q24["gamma_ens"], SPEC_Q24["gamma_cp"], SPEC_Q24["gamma_net"], SPEC_Q24["eta"])
    if not spec_ok or qp["alpha"] != 0 or qp["gamma_lin"] != qp["gamma_net"] or qp["eta_lin"] != qp["eta"]:
        raise SystemExit(f"Q24 rounding of train_choice.json does not give spec 3.2's values: {qp}")
    data = C.load(("train", "hold", "kelp"))
    ctxs = {k: data.sets[k][0] for k in ("train", "hold", "kelp")}
    log("loaded july-train, july-holdout, KelpDAO")
    st0 = P.init_state(P.Cfg.from_choice(ch), data.scaler)
    par_f = {"eta": chosen["esn"][0], "eta_lin": chosen["lin"][0], "gamma_cp": tuple(chosen["cp_gammas"]),
             "gamma_net": chosen["esn"][1], "gamma_lin": chosen["lin"][1], "beta": chosen["halla"][0],
             "gamma_ens": chosen["halla"][2], "theta0_cp": chosen["cp_theta0"]}
    par_q = {"eta": qp["eta"] / Q24, "eta_lin": qp["eta_lin"] / Q24, "gamma_cp": qp["gamma_cp"],
             "gamma_net": qp["gamma_net"], "gamma_lin": qp["gamma_lin"], "beta": qp["beta"],
             "gamma_ens": qp["gamma_ens"], "theta0_cp": qp["theta0_cp"]}

    def run_mode(mode, par):
        st = new_state(st0.w["esn"], st0.w["lin"], mode)
        fc = {"train": run_tape(ctxs["train"], st, par, P, P.design)}
        freeze(st)
        s_train = copy.deepcopy(st)
        fc["hold"] = run_tape(ctxs["hold"], st, par, P, P.design)
        fc["kelp"] = run_tape(ctxs["kelp"], copy.deepcopy(s_train), par, P, P.design)
        log(f"mode {mode} done")
        return {k: as_float(v, mode) for k, v in fc.items()}

    fc_off = run_mode("off", par_f)
    # gate check: "off" reproduces S0.1c's twin bit for bit
    eq = {}
    for s in ("train", "hold", "kelp"):
        for p in PREDS:
            if p in tw[s]["fc"][0]:
                eq[f"{s}|{p}"] = bool(np.array_equal(fc_off[s][p], tw[s]["fc"][0][p]))
        eq[f"{s}|P_halla"] = bool(np.array_equal(fc_off[s]["P_halla"], tw[s]["fc"][0]["P_halla"]))
        eq[f"{s}|y"] = bool(np.array_equal(ctxs[s].y, tw[s]["ctx"][0]["y"], equal_nan=True))
    log("off mode equals S0.1c's twin:", all(eq.values()))
    if not all(eq.values()):
        raise SystemExit(f"parity.py with clamping and rounding off does not reproduce S0.1c: {eq}")
    fc_clamp = run_mode("clamp", par_f)
    fc_chain = run_mode("chain", par_q)
    # information: S0.1c's float experts, chain mixing only
    fc_mix = mix_only(fc_off, ctxs, qp)
    log("mix-only done")

    res = {"created_utc": VC.now_utc(), "lock": lock, "study": "S0.1e (v12 tooling), seen data, descriptive (D-9)",
           "definitions": __doc__, "q24_params": qp, "tolerances": TOL, "off_equals_s01c": eq, "sets": {}}
    ok_all = True
    for s in ("train", "hold", "kelp"):
        y = ctxs[s].y
        row = {"chain": compare_set(y, fc_off[s], fc_chain[s]), "clamp": compare_set(y, fc_off[s], fc_clamp[s]),
               "mix_only": compare_set(y, fc_off[s], fc_mix[s], ("halla",))}
        if s != "train":
            row["esn_over_esn_frz"] = {"chain": ratio_check(y, fc_off[s], fc_chain[s], "esn", "esn_frz"),
                                       "clamp": ratio_check(y, fc_off[s], fc_clamp[s], "esn", "esn_frz")}
            ok_all &= row["esn_over_esn_frz"]["chain"]["ok"]
        ok_all &= all(v["l90_ok"] and v["cov_ok"] for v in row["chain"].values())
        res["sets"][s] = row
    # gates and e-process
    ss = {m: streams(EV, ctxs, f) for m, f in (("off", fc_off), ("chain", fc_chain), ("clamp", fc_clamp))}
    gt = {m: gate_ticks(EV, v) for m, v in ss.items()}
    ep = {m: eproc_paths(EV, v) for m, v in ss.items()}
    gates = {}
    for key in gt["off"]:
        ref = gt["off"][key]
        g = {"off": ref["change_ticks"]}
        for m in ("chain", "clamp"):
            alt = gt[m][key]
            g[m] = alt["change_ticks"]
            g[f"{m}_equal"] = alt["change_ticks"] == ref["change_ticks"]
            g[f"{m}_ticks_differing_state"] = int(np.sum(alt["open"] != ref["open"]))
        for k in (347, 358, 367):
            g[f"open_at_{k}"] = {m: bool(gt[m][key]["open"][k]) for m in gt}
        gates[key] = g
        ok_all &= g["chain_equal"]
    res["kelpdao_tier_change_ticks"] = gates
    eps = {}
    for s in ("train", "hold", "kelp"):
        r = {"steps": int(len(ep["off"][s])), "log10E_max_off": float(ep["off"][s].max() / math.log(10)),
             "log10E_end_off": float(ep["off"][s][-1] / math.log(10))}
        for m in ("chain", "clamp"):
            d = np.abs(ep[m][s] - ep["off"][s]) / math.log(10)
            r[f"max_abs_diff_log10E_{m}"] = float(d.max())
            r[f"log10E_max_{m}"] = float(ep[m][s].max() / math.log(10))
            r[f"{m}_ok"] = bool(d.max() <= TOL["log10E"])
        ok_all &= r["chain_ok"]
        eps[s] = r
    res["eprocess_scaled_ens_vs_cp1"] = eps
    res["all_within_tolerance"] = bool(ok_all)
    misses = []
    for s, row in res["sets"].items():
        for p, v in row["chain"].items():
            if not v["l90_ok"]:
                misses.append(f"{s}|{p}|L90 {100 * v['rel']:+.3f}%")
            if not v["cov_ok"]:
                misses.append(f"{s}|{p}|coverage {v['cov_diff_pp']:+.3f} pp")
        if "esn_over_esn_frz" in row and not row["esn_over_esn_frz"]["chain"]["ok"]:
            misses.append(f"{s}|ESN/ESN-FRZ {100 * row['esn_over_esn_frz']['chain']['rel']:+.3f}%")
    misses += [f"tier ticks {k}" for k, g in gates.items() if not g["chain_equal"]]
    misses += [f"e-process {s}" for s, r in eps.items() if not r["chain_ok"]]
    res["misses"] = misses
    p = VC.write_json("parity.json", res)
    log("written", p)
    print("all within tolerance:", res["all_within_tolerance"], "misses:", misses)
    for s, row in res["sets"].items():
        print(s, {p: (round(100 * v["rel"], 4), round(v["cov_diff_pp"], 3)) for p, v in row["chain"].items()})
    print({k: (g["chain_equal"], g["chain_ticks_differing_state"]) for k, g in gates.items()})
    print({s: round(r["max_abs_diff_log10E_chain"], 4) for s, r in eps.items()})


if __name__ == "__main__":
    main()
