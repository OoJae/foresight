"""Rough vault counterfactual (spec §5.5 and §7.2): stuck-minutes for arms A, C2, D and B at matched idle.

This is a tick-level (80 s) simulation along the real mainnet path, not the on-chain lab. It is deliberately simple
and every simplification is listed in docs/research/S0.1-skill-report.md:

- One small vault per arm (total assets TA = 4% of L's supply at the tape start), idle + positions in the tape's
  markets. L is the liquidity market (deposits and withdrawals go through it).
- No feedback on other lenders except through the vault's own position: the free liquidity the vault can use in a
  market is max(0, mainnet free + (vault position now - vault position at t0)) (carve-out seeding, spec §7.1).
- Depositor churn: a withdrawal request of 1.25% of the vault's current total assets every 2 h (starting 1 h in),
  all-or-nothing, served from idle then L's free liquidity and retried every tick; 1 h after a request is served the
  same amount is deposited back (through the liquidity adapter, into L), so total assets stay roughly constant over
  multi-day tapes. Stuck-minutes = sum over requests of minutes pending after the request.
- Scheduler: the team's RR triggers (Borrow/Repay >= 0.5 WETH on a watched market, and the vault's own withdrawals),
  minGap 720 s, allocator cooldown 600 s, heartbeat 4.8 h. Arms B and D also get the ack-gated poke on a material
  forecast change (|dq90| >= 2 pp on any market), under the same gap.
- Bot plan: EqualizeUtilizationsStrategy (minUtilizationDeltaBips 250, capBuffer 0.9999, relative cap 100%), then the
  allocator's _shape (maxMove 20% of TA, liquidity reserve 10%, deposit headroom 10% on L). A plan whose
  deallocation exceeds the market's free liquidity reverts (status Failed, nothing moves).
- ForesightStrategy: §5.5 steps 3-6 (W, need, TRIM highest-q90 first, PREPOSITION non-L markets in descending q90
  capped at outflowCap x free x (1 - liqSafety), total cap maxMove x TA - bot deallocations, clamp to free x 0.95).
  B: TRIM only (EARNED is not reached; see the e-process). B-PRE: B with PREPOSITION (what EARNED would allow).
  C2: STATIC, q90 := u_now with its own floor. D: FORECAST from CP* + hand rule, PREPOSITION always.
  C2's and D's floors are tuned on july-train so their time-weighted idle matches B's within 0.5 pp.
"""
from __future__ import annotations

from dataclasses import dataclass, field

import numpy as np

TICK = 80
MIN_GAP = 9  # ticks (720 s)
COOLDOWN = 8  # ticks (600 s, rounded up)
HEARTBEAT = 216  # ticks (4.8 h)
MAX_MOVE = 0.20
RESERVE = 0.10
HEADROOM = 0.10
MIN_DELTA = 0.025
CAP_BUFFER = 0.9999
OUTFLOW_CAP = 0.20
LIQ_SAFETY = 0.05
MAX_EXTRA = 0.30
REQ_FRAC = 0.0125
REQ_EVERY = 90  # ticks (2 h)
REQ_FIRST = 45
MIN_FLOW_WEI = 0.5e18


@dataclass
class Arm:
    name: str
    mode: str  # "bot" | "forecast" | "static"
    floor: float = 0.15
    preposition: bool = False
    q: np.ndarray | None = None  # (K, M) forecasts (calibrated q90*)
    poke: bool = False


@dataclass
class VaultState:
    idle: float
    a: np.ndarray
    a0: np.ndarray
    last_run: int = -10**9
    last_trigger: int = -10**9
    pending: list = field(default_factory=list)
    stuck_min: float = 0.0
    failed_first: int = 0
    served: int = 0
    runs: int = 0
    failed_runs: int = 0
    idle_tw: float = 0.0
    wd_tw: float = 0.0
    n_ticks: int = 0
    last_q: np.ndarray | None = None


def equalize(tsa, tba, a, idle, TA):
    """EqualizeUtilizationsStrategy.computeReallocation on float amounts. Returns (dealloc, alloc) per market."""
    M = len(tsa)
    total_b = tba.sum()
    total_s = idle + tsa.sum()
    dealloc, alloc = np.zeros(M), np.zeros(M)
    if total_s <= 0:
        return dealloc, alloc
    target = total_b / total_s
    if target <= 0:
        return dealloc, alloc
    u = np.where(tsa > 0, tba / np.maximum(tsa, 1e-30), 0)
    tot_d = tot_a = 0.0
    exceeded = False
    dep, wd = np.zeros(M), np.zeros(M)
    for i in range(M):
        if tsa[i] <= 0:
            continue
        if u[i] > target:
            dep[i] = min(tsa[i] * (u[i] / target - 1), max(0.0, TA * CAP_BUFFER - a[i]))
            tot_a += dep[i]
        else:
            wd[i] = min(tsa[i] * (1 - u[i] / target), a[i])
            tot_d += wd[i]
        exceeded = exceeded or abs(u[i] - target) > MIN_DELTA
    if min(tot_d, tot_a) <= 0 or not exceeded:
        return dealloc, alloc
    for i in range(M):
        if tsa[i] <= 0:
            continue
        if u[i] > target:
            x = min(dep[i], tot_a)
            tot_a -= x
            alloc[i] = x
        else:
            x = min(wd[i], tot_d)
            tot_d -= x
            dealloc[i] = x
        if tot_d <= 0 and tot_a <= 0:
            break
    return dealloc, alloc


def shape(dealloc, alloc, a, idle, TA, free_v, L):
    """ReactiveAllocator._shape on float amounts (feasibility, maxMove scaling, headroom, liquidity reserve)."""
    dealloc = np.minimum(dealloc, a)
    available = dealloc.sum() + idle
    room = available
    al = alloc.copy()
    for i in range(len(al)):
        al[i] = min(al[i], room)
        room -= al[i]
    larger = max(al.sum(), dealloc.sum())
    limit = TA * MAX_MOVE
    de = dealloc.copy()
    if larger > limit:
        al = al * limit / larger
        de = de * limit / larger
    # headroom on L (cap = TA with a 100% relative cap)
    ceiling = TA * (1 - HEADROOM)
    al[L] = min(al[L], max(0.0, ceiling - a[L]))
    # keep liquidity
    reserve = TA * RESERVE
    liquid = idle + min(a[L], max(0.0, free_v[L]))
    liquid += sum(de[i] for i in range(len(de)) if i != L)
    outflow = sum(al[i] for i in range(len(al)) if i != L)
    allowed = max(0.0, liquid - reserve)
    if outflow > allowed:
        excess = outflow - allowed
        for i in reversed(range(len(al))):
            if i == L or excess <= 0:
                continue
            cut = min(al[i], excess)
            al[i] -= cut
            excess -= cut
    return de, al


def foresight(bot_d, bot_a, q, a, idle, TA, tsa, free_v, L, floor, preposition):
    """ForesightStrategy §5.5 steps 3-6 on the raw bot plan."""
    d, al = bot_d.copy(), bot_a.copy()
    idle_p = idle + d.sum() - al.sum()
    vL = a[L] + al[L] - d[L]
    forecast_free_L = tsa[L] * (1 - min(1.0, q[L]))
    W = idle_p + max(0.0, min(vL, forecast_free_L + al[L] - d[L]))
    need = min(floor * TA - W, MAX_EXTRA * TA)
    if need > 0:
        for i in sorted(range(len(q)), key=lambda i: -q[i]):  # TRIM, hottest first
            if need <= 0:
                break
            cut = min(al[i], need)
            al[i] -= cut
            need -= cut
    if need > 0 and preposition:
        cap_total = max(0.0, MAX_MOVE * TA - bot_d.sum())
        order = [i for i in sorted(range(len(q)), key=lambda i: -q[i]) if i != L]
        if forecast_free_L < a[L]:
            order.append(L)
        for i in order:
            if need <= 0 or cap_total <= 0:
                break
            x = min(OUTFLOW_CAP * max(0.0, free_v[i]) * (1 - LIQ_SAFETY), a[i] - d[i], need, cap_total)
            if x > 0:
                d[i] += x
                need -= x
                cap_total -= x
    d = np.minimum(d, np.minimum(a, np.maximum(0.0, free_v) * (1 - LIQ_SAFETY)))  # clamp
    return d, al


def simulate(tf, arm: Arm, L: int, triggers: np.ndarray) -> dict:
    """tf: TapeFeatures; triggers[k] = True when a Borrow/Repay >= MIN_FLOW_WEI hit a watched market in tick k."""
    K, M = tf.u.shape
    TA = 0.04 * tf.tsa[0, L]
    a = np.full(M, 0.9 * TA / M)
    st = VaultState(idle=0.1 * TA, a=a.copy(), a0=a.copy())
    deposits: list[list] = []
    for k in range(K):
        tsa, tba = tf.tsa[k], tf.tba[k]
        while deposits and deposits[0][0] <= k:
            st.a[L] += deposits.pop(0)[1]  # deposit -> liquidity adapter -> L
        free_v = np.maximum(0.0, tsa - tba + (st.a - st.a0))
        # withdrawal requests (a fraction of current total assets)
        if k >= REQ_FIRST and (k - REQ_FIRST) % REQ_EVERY == 0:
            st.pending.append([k, REQ_FRAC * (st.idle + st.a.sum()), True])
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
                deposits.append([k + REQ_FIRST, req[1]])
                triggered = True  # the vault's Withdraw event triggers the team RR
            else:
                if req[2]:
                    st.failed_first += 1
                    req[2] = False
                break
        st.stuck_min += len(st.pending) * TICK / 60
        # scheduler
        run = False
        if (triggers[k] or triggered) and k - st.last_trigger >= MIN_GAP:
            run = True
        if k - st.last_trigger >= HEARTBEAT:
            run = True
        q = None
        if arm.mode == "forecast":
            q = arm.q[k]
            if arm.poke and st.last_q is not None and np.max(np.abs(q - st.last_q)) >= 0.02 and k - st.last_trigger >= MIN_GAP:
                run = True
        elif arm.mode == "static":
            q = tf.u[k]
        if run:
            st.last_trigger = k
            if arm.mode == "forecast":
                st.last_q = q.copy()
            if k - st.last_run >= COOLDOWN:
                st.last_run = k
                st.runs += 1
                bd, ba = equalize(tsa + (st.a - st.a0), tba, st.a, st.idle, TA)
                if arm.mode != "bot":
                    bd, ba = foresight(bd, ba, q, st.a, st.idle, TA, tsa, free_v, L, arm.floor, arm.preposition)
                d, al = shape(bd, ba, st.a, st.idle, TA, free_v, L)
                if np.any(d > free_v + 1e-9):
                    st.failed_runs += 1
                else:
                    st.a = st.a - d + al
                    st.idle = st.idle + d.sum() - al.sum()
        if arm.mode == "forecast" and st.last_q is None:
            st.last_q = arm.q[k].copy()
        st.idle_tw += st.idle / TA
        st.wd_tw += (st.idle + min(st.a[L], max(0.0, tsa[L] - tba[L] + st.a[L] - st.a0[L]))) / TA
        st.n_ticks += 1
    return {"stuck_min": st.stuck_min, "failed_first": st.failed_first, "requests": st.served + len(st.pending),
            "unserved_end": len(st.pending), "idle_pct": 100 * st.idle_tw / st.n_ticks,
            "withdrawable_pct": 100 * st.wd_tw / st.n_ticks, "runs": st.runs, "failed_runs": st.failed_runs}


def flow_triggers(tf) -> np.ndarray:
    K = len(tf.t)
    tr = np.zeros(K, bool)
    for k in range(K):
        for m, ev in tf.events[k]:
            if ev["kind"] in ("B", "R") and ev["assets"] >= MIN_FLOW_WEI / 1e18:  # team RR: Borrow/Repay >= minFlowAssets
                tr[k] = True
                break
    return tr
