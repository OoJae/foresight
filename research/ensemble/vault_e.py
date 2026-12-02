"""Rough vault counterfactual for S0.1c: research/vault_sim.py's simulator (same vault, depositors, scheduler, Equalize
port, _shape and ForesightStrategy steps 3-6), extended with the tier gate, an event-driven poke and an externality
proxy. vault_sim.py itself is unchanged; its primitives (equalize, shape, foresight) are imported.

Arms (VARIANTS.md):
- A: the team bot. RR triggers: Borrow/Repay >= 0.5 WETH on a watched market and the vault's own withdrawals, minGap
  720 s, cooldown 600 s, heartbeat 4.8 h. Supply/Withdraw by others are ignored (the team's D9).
- E: A plus an event-driven poke (same minGap) on every large Supply or Withdraw on a watched market: assets >= 10% of
  the market's free liquidity just before the event and >= 0.5 WETH. No forecast; isolates reactivity.
- C2: STATIC, q90 := u_now, PREPOSITION by rule, floor tuned on july-train to B's idle (as S0.1).
- D: CPg forecasts, TRIM only, the same CALIBRATED gate on CPg's own board, the same forecast poke as B; floor tuned on
  july-train to B's idle.
- B: HALLA forecasts, TRIM only while CALIBRATED; floor 0.15.
- B-PRE: B plus PREPOSITION while EARNED (CALIBRATED and the recommended e-process >= 10, off below 5).
Forecast arms with the gate closed run the bot plan and do not poke. With the gate open they poke (ack-gated, minGap)
when |dq90| >= 2 pp on any market since the last run, and once when the gate opens or closes.

Externality proxy: supply the arm holds below arm A in markets at u >= 0.95, summed over ticks, in TA-hours
(sum_k sum_{m: u_km >= 0.95} max(0, a_A,km - a_arm,km) / TA * 80 s / 3600 s). It is what other lenders in a crunching
market lose in free liquidity relative to the bot vault. The spec's on-chain measure (served shortfall of exogenous
withdrawers) needs feedback this sketch does not model.
"""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

import vault_sim as V

MIN_FLOW = V.MIN_FLOW_WEI / 1e18
BIG_FRAC = 0.10


@dataclass
class Arm:
    name: str
    mode: str  # bot | static | forecast
    floor: float = 0.15
    q: np.ndarray | None = None
    gate: np.ndarray | None = None  # (K,) CALIBRATED open; None = always open (C2)
    earned: np.ndarray | None = None  # (K,) EARNED; PREPOSITION only where True (B-PRE)
    preposition: str = "never"  # never | always | earned
    extra: np.ndarray | None = None  # (K,) extra triggers (arm E)


def big_supply_withdraw(tf) -> np.ndarray:
    K = len(tf.t)
    tr = np.zeros(K, bool)
    for k in range(K):
        for m, ev in tf.events[k]:
            if ev["kind"] in ("S", "W") and abs(ev["size"]) >= BIG_FRAC and ev["assets"] >= MIN_FLOW:
                tr[k] = True
                break
    return tr


def simulate(tf, arm: Arm, L: int, triggers: np.ndarray, req_frac: float = 0.0125) -> dict:
    K, M = tf.u.shape
    TA = 0.04 * tf.tsa[0, L]
    a = np.full(M, 0.9 * TA / M)
    st = V.VaultState(idle=0.1 * TA, a=a.copy(), a0=a.copy())
    deposits: list[list] = []
    pos = np.empty((K, M))
    gate_prev = False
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
        if arm.extra is not None and arm.extra[k] and gap_ok:
            run = True
        q = None
        is_open = True
        if arm.mode == "forecast":
            is_open = bool(arm.gate[k]) if arm.gate is not None else True
            if is_open:
                q = arm.q[k]
                if st.last_q is not None and np.max(np.abs(q - st.last_q)) >= 0.02 and gap_ok:
                    run = True
            if is_open != gate_prev and gap_ok:
                run = True  # tier change (or windDown) is published and acked: one poke
            gate_prev = is_open
        elif arm.mode == "static":
            q = tf.u[k]
        if run:
            st.last_trigger = k
            if arm.mode == "forecast" and is_open:
                st.last_q = q.copy()
            if k - st.last_run >= V.COOLDOWN:
                st.last_run = k
                st.runs += 1
                bd, ba = V.equalize(tsa + (st.a - st.a0), tba, st.a, st.idle, TA)
                if q is not None:
                    pre = arm.preposition == "always" or (arm.preposition == "earned" and arm.earned is not None
                                                          and bool(arm.earned[k]))
                    bd, ba = V.foresight(bd, ba, q, st.a, st.idle, TA, tsa, free_v, L, arm.floor, pre)
                d, al = V.shape(bd, ba, st.a, st.idle, TA, free_v, L)
                if np.any(d > free_v + 1e-9):
                    st.failed_runs += 1
                else:
                    st.a = st.a - d + al
                    st.idle = st.idle + d.sum() - al.sum()
        if arm.mode == "forecast" and st.last_q is None and is_open:
            st.last_q = arm.q[k].copy()
        st.idle_tw += st.idle / TA
        st.wd_tw += (st.idle + min(st.a[L], max(0.0, tsa[L] - tba[L] + st.a[L] - st.a0[L]))) / TA
        st.n_ticks += 1
        pos[k] = st.a
    return {"stuck_min": st.stuck_min, "failed_first": st.failed_first, "requests": st.served + len(st.pending),
            "unserved_end": len(st.pending), "idle_pct": 100 * st.idle_tw / st.n_ticks,
            "withdrawable_pct": 100 * st.wd_tw / st.n_ticks, "runs": st.runs, "failed_runs": st.failed_runs,
            "_pos": pos, "_TA": TA}


def externality(tf, pos_arm, pos_a, TA, signed: bool = False) -> float:
    """One-sided (default): supply held below arm A in hot markets; signed: the net of below minus above, so pure path
    differences between the two vaults cancel."""
    hot = tf.u >= 0.95
    gap = (pos_a - pos_arm) if signed else np.maximum(0.0, pos_a - pos_arm)
    return float((gap * hot).sum() / TA * V.TICK / 3600)


ARMS = ["A", "E", "C2", "D", "B", "B-PRE"]


def run_set(tfs, Ls, q_b, q_d, gate_b, gate_d, earned_b, floors: dict, req_mult: float = 1.0) -> dict:
    """tfs: TapeFeatures; Ls: L index per tape; q_*: per-tape (K, M) forecasts; gate_*/earned_b: per-tape (K,) bool."""
    agg = {a: {"stuck_min": 0.0, "failed_first": 0, "requests": 0, "unserved_end": 0, "idle_pct": 0.0,
               "withdrawable_pct": 0.0, "runs": 0, "failed_runs": 0, "ticks": 0, "ext_ta_hours": 0.0, "ext_net_ta_hours": 0.0,
               "tapes_with_stuck": 0} for a in ARMS}
    per = {a: [] for a in ARMS}
    rf = 0.0125 * req_mult
    for i, (tf, L) in enumerate(zip(tfs, Ls)):
        trig = V.flow_triggers(tf)
        arms = {
            "A": Arm("A", "bot"),
            "E": Arm("E", "bot", extra=big_supply_withdraw(tf)),
            "C2": Arm("C2", "static", floor=floors["C2"], preposition="always"),
            "D": Arm("D", "forecast", floor=floors["D"], q=q_d[i], gate=gate_d[i]),
            "B": Arm("B", "forecast", floor=floors["B"], q=q_b[i], gate=gate_b[i]),
            "B-PRE": Arm("B-PRE", "forecast", floor=floors["B"], q=q_b[i], gate=gate_b[i], earned=earned_b[i],
                         preposition="earned"),
        }
        res = {n: simulate(tf, a, L, trig, rf) for n, a in arms.items()}
        K = len(tf.t)
        for n, r in res.items():
            g = agg[n]
            for k in ("stuck_min", "failed_first", "requests", "unserved_end", "runs", "failed_runs"):
                g[k] += r[k]
            g["idle_pct"] += r["idle_pct"] * K
            g["withdrawable_pct"] += r["withdrawable_pct"] * K
            g["ticks"] += K
            g["tapes_with_stuck"] += int(r["stuck_min"] > 0)
            ext = externality(tf, r["_pos"], res["A"]["_pos"], r["_TA"])
            g["ext_ta_hours"] += ext
            g["ext_net_ta_hours"] += externality(tf, r["_pos"], res["A"]["_pos"], r["_TA"], signed=True)
            per[n].append({"stuck_min": r["stuck_min"], "idle_pct": r["idle_pct"], "ext": ext, "K": K})
    for g in agg.values():
        g["idle_pct"] /= max(1, g["ticks"])
        g["withdrawable_pct"] /= max(1, g["ticks"])
    return {"total": agg, "per_tape": per}


def tune_floor(tf, L, q, gate, target: float, mode: str, floors) -> tuple[float, list]:
    """Closest idle to target on july-train (S0.1's rule)."""
    trig = V.flow_triggers(tf)
    rows = []
    for f in floors:
        if mode == "static":
            arm = Arm("C2", "static", floor=f, preposition="always")
        else:
            arm = Arm("D", "forecast", floor=f, q=q, gate=gate)
        rows.append([f, simulate(tf, arm, L, trig)["idle_pct"]])
    best = min(rows, key=lambda r: (abs(r[1] - target), r[0]))
    return best[0], rows
