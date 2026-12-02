"""S0.1c predictors: the expert pool, the Hedge ensembles and their FROZEN copies, run over tapes with carried state.

Expert pool (VARIANTS.md):
- CP1, CP2, CP3: per-market ACI on persistence (q* = u + theta) at gammas (g*, r g*, r^2 g*), slow to fast, where g*
  is the CPg optimum on july-train and r is chosen on july-train with HCP;
- ESN: NLMS pinball head on z = [x; f_core; 1] (core features: dagger lanes f6, f7, f8, f10 set to 0) with its own ACI;
- LIN: NLMS pinball head on [f_core; 1] with its own ACI.
Ensembles: HCP = Hedge over {CP1, CP2, CP3}; HALL = Hedge over all five; HALLA = HALL plus an ensemble-level ACI on its
output. Hedge is per market id with fixed share alpha: at maturity, log-weights l_i -= beta rho(y, q_i) (q_i clamped to
[0, 1]), then p <- (1 - alpha) p + alpha / n. Baselines: CP* (spec, gamma 0.001), CPg (= CP1), persistence (q = u).
Reference (information only): the S0.1 v2 spec head (all ten features, eta 0.01, gamma 0.001).

Order (strict test-then-train, as research/experiments.py): at tick k every predictor commits with its current state;
then the commitments made at k - H, whose labels mature at k, are scored and learned from. A forecast at tick k depends
only on inputs up to k and on labels that matured by k - 1 (Hedge, NLMS) or by k (ACI theta used at k + 1).

FROZEN copies (P1): ESN-FRZ and LIN-FRZ keep the end-of-warm-up weights with a live theta (theta starts from the
end-of-warm-up value); HCP-FRZ, HALL-FRZ and HALLA-FRZ keep the end-of-warm-up Hedge log-weights (a market id never
seen in July stays at uniform weights) over the frozen experts, with the ensemble theta live; HALLA-FRZH freezes only
the Hedge weights (live experts), which isolates the value of the Hedge learner itself.
"""
from __future__ import annotations

import copy
from dataclasses import dataclass, field

import numpy as np

from ens_common import CORE_DROP, H, E, Mdl
from model import EPS, N_RES, TAU, persistence_init

WCLIP = 8.0
EXPERTS = ("cp1", "cp2", "cp3", "esn", "lin")


# ---------------------------------------------------------------------------------------------------------------------
# Designs
# ---------------------------------------------------------------------------------------------------------------------

def design(c, kind: str) -> np.ndarray:
    """kind: 'esn' = [x; f_core; 1]; 'lin' = [f_core; 1]; 'spec' = [x; f_all; 1] (S0.1 v2 head)."""
    fs = c.fs
    if kind in ("esn", "lin"):
        fs = fs.copy()
        fs[..., CORE_DROP] = 0.0
    K, M = c.y.shape
    one = np.ones((K, M, 1))
    if kind == "lin":
        return np.concatenate([fs, one], axis=2)
    return np.concatenate([c.X, fs, one], axis=2)


def head_run(Z: np.ndarray, y: np.ndarray, w: np.ndarray, eta: float, freeze_bias: bool, h: int = H):
    """One tape of experiments.run_head (bit for bit): predict with the current weights, then NLMS on the commitments
    maturing now, market by market in manifest order. Returns raw forecasts (K, M) and the end weights."""
    K, M, _ = Z.shape
    q = np.empty((K, M))
    w = w.copy()
    for k in range(K):
        q[k] = Z[k] @ w
        j = k - h
        if j >= 0 and eta > 0:
            for m in range(M):
                yy = y[j, m]
                if yy != yy:
                    continue
                z = Z[j, m]
                qq = float(w @ z)
                g = eta * (0.9 - (1.0 if yy < qq else 0.0)) / (Mdl.EPS + float(z @ z))
                dw = g * z
                if freeze_bias:
                    dw[-1] = 0.0
                w = np.clip(w + dw, -WCLIP, WCLIP)
    return q, w


# ---------------------------------------------------------------------------------------------------------------------
# Hedge with fixed share, per market id (vectorised over the markets of a tape)
# ---------------------------------------------------------------------------------------------------------------------

@dataclass
class HedgeState:
    n: int
    lw: dict = field(default_factory=dict)  # market id -> log-weights (n,)

    def weights(self, mid: str) -> np.ndarray:
        v = self.lw.get(mid, np.zeros(self.n))
        p = np.exp(v - v.max())
        return p / p.sum()


def hedge_tape(Q: np.ndarray, y: np.ndarray, ids: list, hs: HedgeState, beta: float, alpha: float,
               learn: bool = True, h: int = H):
    """Q: (n, K, M) calibrated expert forecasts as committed. Returns the mix (K, M) and the weights used (K, M, n).
    Same arithmetic as research/residual/predictors.hedge_run with scope 'market'."""
    n, K, M = Q.shape
    LW = np.stack([hs.lw.get(i, np.zeros(n)) for i in ids]).astype(float)  # (M, n)
    Qc = np.clip(Q, 0.0, 1.0)
    q = np.empty((K, M))
    P = np.empty((K, M, n))
    for k in range(K):
        p = np.exp(LW - LW.max(1, keepdims=True))
        p /= p.sum(1, keepdims=True)
        P[k] = p
        q[k] = (p * Q[:, k, :].T).sum(1)
        j = k - h
        if learn and j >= 0:
            yy = y[j]
            ok = ~np.isnan(yy)
            if ok.any():
                d = np.where(ok, yy, 0.0)[None, :] - Qc[:, j, :]  # (n, M)
                loss = d * (TAU - (d < 0))
                V = LW - beta * loss.T
                if alpha > 0:
                    pp = np.exp(V - V.max(1, keepdims=True))
                    pp = (1 - alpha) * pp / pp.sum(1, keepdims=True) + alpha / n
                    V = np.log(pp)
                else:
                    V = V - V.max(1, keepdims=True)
                LW = np.where(ok[:, None], V, LW)
    for i, mid in enumerate(ids):
        hs.lw[mid] = LW[i].copy()
    return q, P


# ---------------------------------------------------------------------------------------------------------------------
# Configuration and carried state
# ---------------------------------------------------------------------------------------------------------------------

@dataclass
class Cfg:
    cp_gammas: tuple  # (slow = CPg optimum, mid, fast)
    cp_theta0: float
    esn: tuple  # (eta, gamma)
    lin: tuple
    hcp: tuple  # (beta, alpha)
    hall: tuple
    halla: tuple  # (beta, alpha, gamma_ensemble)
    gamma_cpstar: float = 0.001
    spec: tuple = (0.01, 0.001)  # S0.1 v2 head (information only)
    b30: tuple | None = (30.0, 0.0, 2.5e-4)  # ADDENDUM item 1: HALLA-b30 (information only)

    @staticmethod
    def from_choice(ch: dict) -> "Cfg":
        c = ch["chosen"]
        return Cfg(tuple(c["cp_gammas"]), c["cp_theta0"], tuple(c["esn"]), tuple(c["lin"]), tuple(c["hcp"]),
                   tuple(c["hall"]), tuple(c["halla"]), c.get("gamma_cpstar", 0.001), tuple(c.get("spec", (0.01, 0.001))))


@dataclass
class State:
    cfg: Cfg
    w: dict
    books: dict
    hedge: dict
    w_frz: dict = field(default_factory=dict)
    freeze_bias: bool = False
    frozen: bool = False


def init_state(cfg: Cfg, scaler) -> State:
    w = {"esn": persistence_init(scaler, N_RES), "lin": persistence_init(scaler, 0), "spec": persistence_init(scaler, N_RES)}
    books = {"cpstar": E.ThetaBook(0.0), "esn": E.ThetaBook(0.0), "lin": E.ThetaBook(0.0), "spec": E.ThetaBook(0.0),
             "halla": E.ThetaBook(0.0)}
    for i in range(3):
        books[f"cp{i + 1}"] = E.ThetaBook(cfg.cp_theta0)
    hedge = {"hcp": HedgeState(3), "hall": HedgeState(5), "halla": HedgeState(5)}
    if cfg.b30 is not None:
        hedge["halla_b30"] = HedgeState(5)
        books["halla_b30"] = E.ThetaBook(0.0)
    return State(cfg, w, books, hedge)


def freeze(st: State) -> None:
    """End of warm-up: FROZEN copies, bias frozen from now on (S0.1 protocol)."""
    st.w_frz = {"esn": st.w["esn"].copy(), "lin": st.w["lin"].copy()}
    for k in ("esn", "lin"):
        st.books[f"{k}_frz"] = copy.deepcopy(st.books[k])
    for k in ("hcp", "hall", "halla"):  # HALLA-b30 (information only) has no FROZEN copy
        st.hedge[f"{k}_frz"] = copy.deepcopy(st.hedge[k])
    st.hedge["halla_frzh"] = copy.deepcopy(st.hedge["halla"])
    st.books["halla_frz"] = copy.deepcopy(st.books["halla"])
    st.books["halla_frzh"] = copy.deepcopy(st.books["halla"])
    st.freeze_bias = True
    st.frozen = True


def run_tape(c, st: State, with_spec: bool = True) -> dict:
    """Every predictor over one tape, carrying st. Returns {name: (K, M) committed q*} and Hedge weights 'P_*'."""
    cfg, ids, y, u = st.cfg, c.ids, c.y, c.u
    out = {"persist": u.copy()}
    Zc, F = design(c, "esn"), design(c, "lin")
    qr, st.w["esn"] = head_run(Zc, y, st.w["esn"], cfg.esn[0], st.freeze_bias)
    out["esn"] = st.books["esn"].run(ids, qr, y, H, cfg.esn[1])
    qr, st.w["lin"] = head_run(F, y, st.w["lin"], cfg.lin[0], st.freeze_bias)
    out["lin"] = st.books["lin"].run(ids, qr, y, H, cfg.lin[1])
    if with_spec:
        Zs = design(c, "spec")
        qr, st.w["spec"] = head_run(Zs, y, st.w["spec"], cfg.spec[0], st.freeze_bias)
        out["spec"] = st.books["spec"].run(ids, qr, y, H, cfg.spec[1])
    out["cpstar"] = st.books["cpstar"].run(ids, u, y, H, cfg.gamma_cpstar)
    for i, g in enumerate(cfg.cp_gammas):
        out[f"cp{i + 1}"] = st.books[f"cp{i + 1}"].run(ids, u, y, H, g)
    Q = np.stack([out[e] for e in EXPERTS])
    out["hcp"], out["P_hcp"] = hedge_tape(Q[:3], y, ids, st.hedge["hcp"], *cfg.hcp)
    out["hall"], out["P_hall"] = hedge_tape(Q, y, ids, st.hedge["hall"], *cfg.hall)
    qm, out["P_halla"] = hedge_tape(Q, y, ids, st.hedge["halla"], cfg.halla[0], cfg.halla[1])
    out["halla_raw"] = qm
    out["halla"] = st.books["halla"].run(ids, qm, y, H, cfg.halla[2])
    if cfg.b30 is not None:
        qb, out["P_halla_b30"] = hedge_tape(Q, y, ids, st.hedge["halla_b30"], cfg.b30[0], cfg.b30[1])
        out["halla_b30"] = st.books["halla_b30"].run(ids, qb, y, H, cfg.b30[2])
    if st.frozen:
        out["esn_frz"] = st.books["esn_frz"].run(ids, Zc @ st.w_frz["esn"], y, H, cfg.esn[1])
        out["lin_frz"] = st.books["lin_frz"].run(ids, F @ st.w_frz["lin"], y, H, cfg.lin[1])
        Qf = np.stack([out["cp1"], out["cp2"], out["cp3"], out["esn_frz"], out["lin_frz"]])
        out["hcp_frz"], _ = hedge_tape(Q[:3], y, ids, st.hedge["hcp_frz"], *cfg.hcp, learn=False)
        out["hall_frz"], _ = hedge_tape(Qf, y, ids, st.hedge["hall_frz"], *cfg.hall, learn=False)
        qf, _ = hedge_tape(Qf, y, ids, st.hedge["halla_frz"], cfg.halla[0], cfg.halla[1], learn=False)
        out["halla_frz"] = st.books["halla_frz"].run(ids, qf, y, H, cfg.halla[2])
        qh, _ = hedge_tape(Q, y, ids, st.hedge["halla_frzh"], cfg.halla[0], cfg.halla[1], learn=False)
        out["halla_frzh"] = st.books["halla_frzh"].run(ids, qh, y, H, cfg.halla[2])
    return out


def run_seq(ctxs, st: State, with_spec: bool = True) -> list[dict]:
    return [run_tape(c, st, with_spec) for c in ctxs]


# ---------------------------------------------------------------------------------------------------------------------
# State merge for the calendar-clean bank protocol
# ---------------------------------------------------------------------------------------------------------------------

def merge_cluster(entry: State, ends: list, metas: list) -> State:
    """Exit state of a cluster of calendar-overlapping episodes that each ran from the same entry state.
    Pooled parts (head weights) come from the episode that ends last; per-market parts (every theta book and every
    Hedge state) come, for each market id, from the latest-ending episode that covers that id; ids the cluster did not
    touch keep the entry values. Every part has learned only from labels that matured before the cluster's end."""
    order = sorted(range(len(ends)), key=lambda i: (metas[i]["to"], i))
    last = ends[order[-1]]
    out = copy.deepcopy(last)
    out.books = copy.deepcopy(entry.books)
    out.hedge = copy.deepcopy(entry.hedge)
    for i in order:  # later-ending episodes overwrite earlier ones
        st = ends[i]
        for mid in metas[i]["ids"]:
            for k, b in st.books.items():
                if mid in b.th:
                    out.books[k].th[mid] = b.th[mid]
            for k, hs in st.hedge.items():
                if mid in hs.lw:
                    out.hedge[k].lw[mid] = hs.lw[mid].copy()
    return out
