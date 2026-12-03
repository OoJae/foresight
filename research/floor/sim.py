"""S0.1d vault simulator: S0.1c's arm loop (research/ensemble/vault_e.py) with a floor that may change every tick.

Nothing in research/vault_sim.py or research/ensemble/ is edited; the primitives (equalize, shape, foresight, the
scheduler constants, flow_triggers) are imported. `simulate` is vault_e.simulate's loop with three changes, each of
which is the identity for S0.1c's arms (tests/test_floor.py checks bit-for-bit parity with arms A and C2):

1. `floor` is an array (K,) read at the tick of each run, instead of one number. A constant array is C2's floor.
2. `gate` (K,) bool, optional: where False the run returns the bot's plan unchanged (the contract's GateClosed
   outcome: no TRIM, no PREPOSITION). None means always open (STATIC mode, as C2).
3. It also records, per tick, the vault's withdrawable amount W_k = idle + min(a_L, free_L) (the quantity behind
   S0.1's withdrawable_pct) so that at-risk minutes can be counted, and the positions (for the externality proxy).

Semantics of a floor arm (VARIANTS.md section 2): STATIC-mode semantics with a per-run floor. W and the
hottest-first order use current utilization (q := u_now, exactly as C2), PREPOSITION is allowed, and the caps are
the strategy's (maxMove 20% of TA per run net of the bot's deallocations, maxExtra 30% of TA, outflowCap 20% of the
market's free liquidity, liquidity safety 5%, the clamp of every deallocation to free x 0.95). Only the floor's size
follows the driver (a forecast or current utilization).
"""
from __future__ import annotations

import numpy as np

import vault_sim as V

TICK_MIN = V.TICK / 60.0


def simulate(tf, L: int, triggers: np.ndarray, floor: np.ndarray | None, req_frac: float = 0.0125,
             gate: np.ndarray | None = None, at_risk: tuple = (0.0125, 0.0625), keep_pos: bool = True,
             q_w: np.ndarray | None = None, extra: np.ndarray | None = None) -> dict:
    """One vault on one tape. floor=None is the team bot (arm A): Equalize then _shape, no Foresight step.

    floor: (K,) withdrawable floor in units of the initial total assets TA, read at each run's tick.
    gate: (K,) bool or None. at_risk: demand levels D (fractions of TA) for the at-risk minutes.
    q_w: (K, M) or None. None = STATIC-mode semantics (W and the hottest-first order at current utilization, as C2);
    an array = FORECAST-mode semantics (W's L part and the order at the driver's q90; the FW family), PREPOSITION on.
    extra: (K,) bool or None: S0.1c arm E's supply-run poke (vault_e.big_supply_withdraw), under the same minGap.
    """
    K, M = tf.u.shape
    TA = 0.04 * tf.tsa[0, L]
    a = np.full(M, 0.9 * TA / M)
    st = V.VaultState(idle=0.1 * TA, a=a.copy(), a0=a.copy())
    deposits: list[list] = []
    pos = np.empty((K, M)) if keep_pos else None
    W = np.empty(K)
    idle_path = np.empty(K)
    floor_used = []  # (tick, floor) at each executed run that applied a floor
    for k in range(K):
        tsa, tba = tf.tsa[k], tf.tba[k]
        while deposits and deposits[0][0] <= k:
            st.a[L] += deposits.pop(0)[1]
        free_v = np.maximum(0.0, tsa - tba + (st.a - st.a0))
        if k >= V.REQ_FIRST and (k - V.REQ_FIRST) % V.REQ_EVERY == 0:
            st.pending.append([k, req_frac * (st.idle + st.a.sum()), True])
        triggered = False
        while st.pending:
            req = st.pending[0]
            avail = st.idle + min(st.a[L], free_v[L])
            if req[1] <= avail + 1e-12:
                take = req[1]
                x = min(st.idle, take)
                st.idle -= x
                take -= x
                st.a[L] -= take
                free_v[L] -= take
                st.pending.pop(0)
                st.served += 1
                deposits.append([k + V.REQ_FIRST, req[1]])
                triggered = True
            else:
                if req[2]:
                    st.failed_first += 1
                    req[2] = False
                break
        st.stuck_min += len(st.pending) * V.TICK / 60
        gap_ok = k - st.last_trigger >= V.MIN_GAP
        run = bool((triggers[k] or triggered) and gap_ok)
        if k - st.last_trigger >= V.HEARTBEAT:
            run = True
        if extra is not None and extra[k] and gap_ok:
            run = True
        if run:
            st.last_trigger = k
            if k - st.last_run >= V.COOLDOWN:
                st.last_run = k
                st.runs += 1
                bd, ba = V.equalize(tsa + (st.a - st.a0), tba, st.a, st.idle, TA)
                if floor is not None and (gate is None or bool(gate[k])):
                    f = float(floor[k])
                    floor_used.append((k, f))
                    q = tf.u[k] if q_w is None else q_w[k]
                    bd, ba = V.foresight(bd, ba, q, st.a, st.idle, TA, tsa, free_v, L, f, True)
                d, al = V.shape(bd, ba, st.a, st.idle, TA, free_v, L)
                if np.any(d > free_v + 1e-9):
                    st.failed_runs += 1
                else:
                    st.a = st.a - d + al
                    st.idle = st.idle + d.sum() - al.sum()
        st.idle_tw += st.idle / TA
        wk = st.idle + min(st.a[L], max(0.0, tsa[L] - tba[L] + st.a[L] - st.a0[L]))
        st.wd_tw += wk / TA
        st.n_ticks += 1
        W[k] = wk / TA
        idle_path[k] = st.idle / TA
        if keep_pos:
            pos[k] = st.a
    out = {"stuck_min": st.stuck_min, "failed_first": st.failed_first, "requests": st.served + len(st.pending),
           "unserved_end": len(st.pending), "idle_pct": 100 * st.idle_tw / st.n_ticks,
           "withdrawable_pct": 100 * st.wd_tw / st.n_ticks, "runs": st.runs, "failed_runs": st.failed_runs,
           "K": K, "_TA": TA, "_W": W, "_idle": idle_path, "_floor_runs": floor_used}
    for D in at_risk:
        out[f"at_risk_{D:g}"] = float((W < D).sum() * TICK_MIN)
    if keep_pos:
        out["_pos"] = pos
    return out


def externality(tf, pos_arm, pos_a, TA, signed: bool = False) -> float:
    """S0.1c's proxy (vault_e.externality, same arithmetic): supply the arm holds below arm A in markets at u >= 0.95,
    TA-hours. One-sided by default; signed = below minus above (pure path differences cancel). Positive means the arm
    holds less supply than the bot vault in crunching markets, i.e. it took free liquidity from other lenders there."""
    hot = tf.u >= 0.95
    gap = (pos_a - pos_arm) if signed else np.maximum(0.0, pos_a - pos_arm)
    return float((gap * hot).sum() / TA * V.TICK / 3600)


def floor_path(x: np.ndarray, f_lo: float, delta: float, u_thr: float) -> np.ndarray:
    """The pre-declared family: floor = clamp(f_lo + k (x - u_thr)+, f_lo, f_hi) with f_hi = f_lo + delta and
    k = delta / (1 - u_thr), i.e. a linear ramp from f_lo at x = u_thr to f_hi at x = 1. x is clamped to [0, 1]
    first, as the strategy clamps q90 to 1 WAD."""
    x = np.clip(np.asarray(x, float), 0.0, 1.0)
    ramp = np.clip((x - u_thr) / (1.0 - u_thr), 0.0, 1.0)
    return f_lo + delta * ramp


def stress(q: np.ndarray, L: int, scope: str) -> np.ndarray:
    """x_k from a (K, M) driver: 'all' = max over the vault's markets; 'L' = the liquidity market only."""
    if scope == "all":
        return np.max(q, axis=1)
    if scope == "L":
        return q[:, L].copy()
    raise ValueError(scope)
