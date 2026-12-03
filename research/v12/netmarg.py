"""D-2 and W5 (spec D38, section 7.8; PREREG v1.2 section 1.4): the network's marginal effect on the published q90 and
the decisions it flips, exactly in the float twin (S0.1c's HALLA) on KelpDAO and bank-clean.

    cd research && .venv/bin/python v12/netmarg.py      # writes v12/results/netmarg.json (about 3 minutes)

Definitions (DECLARE.md section 4; copied here as the code's contract):
- **mix_-net** at tick k, market m: S0.1c's Hedge mix over CP1..CP3 only, renormalised, with the same Hedge weights and
  the same ensemble theta as the published q*_ENS:
      mix_-net = sum_{i<3} p_i Q_i / sum_{i<3} p_i + theta_ENS,   q*_ENS = sum_{i<5} p_i Q_i + theta_ENS
  (p = the weights HALLA used at tick k, Q = the experts as committed, theta_ENS = q*_ENS - the raw mix). The "network"
  is the learned pair ESN + LIN, as spec 7.8 removes both.
- **D-2 effect** e = clamp01(q*_ENS) - clamp01(mix_-net), in bp of utilization (1 bp = 1e-4; the material threshold
  2 pp = 200 bp). Both values clamped to [0, 1] as the chain publishes them. Reported signed and absolute: median,
  p95, max (and p5, min, mean signed), per set and per market; the unclamped difference is reported beside it.
  KelpDAO: every tick of the tape (forecasts from S_train); the onset ticks 331-367 per market, and the pull on M1/M2
  over 331-355 (D38's disclosure). Bank-clean: every fresh market-tick (S0.1c's mask) of all 687 episodes, and the
  398 first-of-cluster episodes separately. Each also restricted to ticks where B's CALIBRATED gate was open.
- **W5, material publishes** (the chain's publish rule in the twin; `ForesightReactive._afterTick`, `_material`):
  per tape, with B's gate per tick (S0.1c's G1 on HALLA's board) and q = clamp01(q*_ENS):
  while open, a publish is due on DELTA (max_m |q - last published| >= 2 pp) or HEARTBEAT (4 ticks since the last
  publish: TTL = 8 x 80 s, heartbeat at TTL/2); a tier change publishes (TIER, plus WIND on a downgrade, which keeps
  the last q90); while closed, a STATUS publish every 30 ticks. A publish is material iff it carries DELTA or TIER.
  The first publish of a tape has no reference and is never material on DELTA. Acks are taken as immediate (no
  publish in flight across ticks). At every tick the decision is recomputed with mix_-net against the same last
  published value: a material publish is flipped if it would not be material, and a tick is flipped the other way
  if mix_-net would have made a material publish where q*_ENS did not.
- **W5, runs and pokes** (S0.1c's vault sketch, arm B, gate option b on KelpDAO; bank-clean first-of-cluster
  episodes; 1x and 5x): the sketch is run with q = clamp01(q*_ENS) (as the store serves it). At every executed run
  with the gate open, ForesightStrategy's plan (Equalize, then TRIM, then `_shape`) is recomputed from the same
  snapshot with clamp01(mix_-net); the run is flipped if any per-market deallocation or allocation differs by more than
  1e-9 of total assets. At every tick with the gate open, a reference q and the min gap elapsed, the sketch's forecast
  poke (max_m |q - q at the last run| >= 2 pp) is recomputed with mix_-net; a poke is flipped if the decision differs,
  and a run is flipped if that changes whether the scheduler fires at that tick (no other trigger).
  Every recomputation is local: one tick or one run, from the actual state; the path is never re-run without the
  network.

POST HOC (DECLARE-2.md, hashed before this version ran; written after the declared run's output was seen):
- A1/A2 "own reference": the DELTA and poke decisions with mix_-net are also recomputed against mix_-net at the same
  reference tick (the last publish; the last run), so that a level difference between q*_ENS and mix_-net is not by
  itself a flip. Gained and lost flips are split for both references.
- A3: D-2 also over the market-ticks where the two clamped values are not both at the same bound (both 1 or both 0).
The declared section 4 numbers are unchanged and stay the declared ones.
"""
from __future__ import annotations

import json
import os
import pickle
import sys
import time
from types import SimpleNamespace as NS

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402

T0 = time.time()
HB_TICKS = 4  # heartbeat: TTL / 2 = (8 ticks x 80 s) / 2
STATUS_EVERY = 30  # FR.STATUS_EVERY
PLAN_TOL = 1e-9  # of total assets
ONSET = (331, 367)
PULL = (331, 355)
KELP_ROLES = ("M1", "M2", "L")


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


# ---------------------------------------------------------------------------------------------------------------------
# D-2: the marginal effect
# ---------------------------------------------------------------------------------------------------------------------

def mix_without_net(Q: np.ndarray, P: np.ndarray, rule: tuple = (0, 1, 2)) -> np.ndarray:
    """Q: (n, K, M) experts as committed; P: (K, M, n) Hedge weights used at each tick. The mix over `rule` only,
    renormalised (the raw mix, without the ensemble theta)."""
    r = list(rule)
    w = P[..., r]  # (K, M, len(r))
    num = (w * np.moveaxis(Q[r], 0, -1)).sum(-1)
    return num / w.sum(-1)


def raw_mix(Q: np.ndarray, P: np.ndarray) -> np.ndarray:
    return (P * np.moveaxis(Q, 0, -1)).sum(-1)


def effect(fc: dict, experts=("cp1", "cp2", "cp3", "esn", "lin")) -> dict:
    """Per tick and market: q*_ENS, mix_-net (both unclamped), and the effect in bp (clamped and unclamped)."""
    Q = np.stack([fc[e] for e in experts])
    P = fc["P_halla"]
    q = fc["halla"]
    theta = q - fc["halla_raw"]
    alt = mix_without_net(Q, P) + theta
    return {"q": q, "alt": alt, "e_bp": VC.BP * (np.clip(q, 0, 1) - np.clip(alt, 0, 1)), "e_raw_bp": VC.BP * (q - alt),
            "raw_mix_err": float(np.max(np.abs(raw_mix(Q, P) - fc["halla_raw"]))) if Q.size else 0.0,
            "w_net": P[..., 3:5].sum(-1),
            "both_bound": ((q >= 1) & (alt >= 1)) | ((q <= 0) & (alt <= 0))}


def summarize(e: np.ndarray) -> dict:
    e = np.asarray(e, float).ravel()
    e = e[~np.isnan(e)]
    if len(e) == 0:
        return {"n": 0}
    a = np.abs(e)
    return {"n": int(len(e)),
            "abs": {"median": float(np.median(a)), "p95": float(np.percentile(a, 95)), "max": float(a.max()),
                    "mean": float(a.mean())},
            "signed": {"mean": float(e.mean()), "median": float(np.median(e)), "p5": float(np.percentile(e, 5)),
                       "p95": float(np.percentile(e, 95)), "min": float(e.min()), "max": float(e.max())},
            "share_ge_200bp": float(np.mean(a >= 200)), "share_lt_1ulp": float(np.mean(a < VC.BP / 32768)),
            "share_negative": float(np.mean(e < 0))}


# ---------------------------------------------------------------------------------------------------------------------
# W5: material publishes (the chain's publish rule, local recomputation with mix_-net)
# ---------------------------------------------------------------------------------------------------------------------

def publish_flips(q: np.ndarray, q_alt: np.ndarray, gate: np.ndarray) -> dict:
    """q, q_alt: (K, M) clamped q90 and clamped mix_-net; gate: (K,) bool (tier >= CALIBRATED)."""
    K = len(gate)
    last = None
    last_alt = None  # POST HOC (A1): mix_-net at the last publish tick
    last_pub = None
    prev = bool(gate[0]) if K else False
    n_pub = n_mat = lost = gained = n_delta = 0
    lost_own = gained_own = 0
    ticks_lost, ticks_gained = [], []
    for k in range(K):
        op = bool(gate[k])
        tier = op != prev
        wind = prev and not op
        delta = delta_alt = False
        if op and last is not None:
            delta = bool(np.max(np.abs(q[k] - last)) >= VC.MATERIAL_PP)
            delta_alt = bool(np.max(np.abs(q_alt[k] - last)) >= VC.MATERIAL_PP)
        delta_own = bool(op and last_alt is not None and np.max(np.abs(q_alt[k] - last_alt)) >= VC.MATERIAL_PP)
        hb = op and (last_pub is None or k - last_pub >= HB_TICKS)
        status = (not op) and (last_pub is None or k - last_pub >= STATUS_EVERY)
        mat, mat_alt = tier or delta, tier or delta_alt
        if mat and not mat_alt:
            lost += 1
            ticks_lost.append(k)
        if mat_alt and not mat:
            gained += 1
            ticks_gained.append(k)
        mat_own = tier or delta_own
        lost_own += int(mat and not mat_own)
        gained_own += int(mat_own and not mat)
        if tier or delta or hb or status:
            n_pub += 1
            n_mat += int(mat)
            n_delta += int(delta)
            if not (wind and not op):  # a windDown to CLOSED re-sends the last q90
                last = q[k].copy()
                last_alt = q_alt[k].copy()
            last_pub = k
        prev = op
    return {"publishes": n_pub, "material": n_mat, "material_delta": n_delta, "flipped_lost": lost,
            "flipped_gained": gained, "flipped": lost + gained, "ticks_lost": ticks_lost, "ticks_gained": ticks_gained,
            "posthoc_own_ref": {"flipped_lost": lost_own, "flipped_gained": gained_own, "flipped": lost_own + gained_own}}


# ---------------------------------------------------------------------------------------------------------------------
# W5: runs and pokes (S0.1c's vault sketch, arm B; a copy of vault_e.simulate with the local recomputation added)
# ---------------------------------------------------------------------------------------------------------------------

def simulate_w5(tf, L: int, triggers: np.ndarray, q: np.ndarray, gate: np.ndarray, floor: float,
                req_frac: float = 0.0125, q_alt: np.ndarray | None = None) -> dict:
    """vault_e.simulate for a forecast arm without PREPOSITION (arm B), line for line, plus W5's counters when q_alt
    is given. q and q_alt are used as passed (the caller clamps them)."""
    import vault_sim as V

    K, M = tf.u.shape
    TA = 0.04 * tf.tsa[0, L]
    a = np.full(M, 0.9 * TA / M)
    st = V.VaultState(idle=0.1 * TA, a=a.copy(), a0=a.copy())
    deposits: list[list] = []
    gate_prev = False
    w5 = {"runs_open": 0, "runs_flipped": 0, "max_plan_diff_ta": 0.0, "poke_checks": 0, "pokes": 0,
          "pokes_flipped": 0, "run_trigger_flipped": 0, "executed_run_flipped": 0, "flip_ticks": [],
          "ph_pokes_flipped_gained": 0, "ph_pokes_flipped_lost": 0, "ph_own_pokes_flipped_gained": 0,
          "ph_own_pokes_flipped_lost": 0, "ph_own_run_trigger_flipped": 0}
    last_alt = None  # POST HOC (A2): mix_-net at the tick of the last run (when the sketch stored last_q)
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
        other = run
        qk = None
        is_open = bool(gate[k])
        poke = poke_alt = poke_own = False
        if is_open:
            qk = q[k]
            if st.last_q is not None and gap_ok:
                poke = bool(np.max(np.abs(qk - st.last_q)) >= 0.02)
                if q_alt is not None:
                    poke_alt = bool(np.max(np.abs(q_alt[k] - st.last_q)) >= 0.02)
                    poke_own = bool(last_alt is not None and np.max(np.abs(q_alt[k] - last_alt)) >= 0.02)
                    w5["poke_checks"] += 1
                    w5["pokes"] += int(poke)
            if poke:
                run = True
        tier_run = is_open != gate_prev and gap_ok
        if tier_run:
            run = True
        gate_prev = is_open
        if q_alt is not None and is_open:
            w5["ph_pokes_flipped_gained"] += int(poke_alt and not poke)
            w5["ph_pokes_flipped_lost"] += int(poke and not poke_alt)
            w5["ph_own_pokes_flipped_gained"] += int(poke_own and not poke)
            w5["ph_own_pokes_flipped_lost"] += int(poke and not poke_own)
            if poke != poke_own and not (other or tier_run):
                w5["ph_own_run_trigger_flipped"] += 1
        if q_alt is not None and is_open and poke != poke_alt:
            w5["pokes_flipped"] += 1
            if not (other or tier_run):
                w5["run_trigger_flipped"] += 1
                if k - st.last_run >= V.COOLDOWN:
                    w5["executed_run_flipped"] += 1
                w5["flip_ticks"].append(k)
        if run:
            st.last_trigger = k
            if is_open:
                st.last_q = qk.copy()
                if q_alt is not None:
                    last_alt = q_alt[k].copy()
            if k - st.last_run >= V.COOLDOWN:
                st.last_run = k
                st.runs += 1
                bd, ba = V.equalize(tsa + (st.a - st.a0), tba, st.a, st.idle, TA)
                if qk is not None:
                    fd, fa = V.foresight(bd, ba, qk, st.a, st.idle, TA, tsa, free_v, L, floor, False)
                    if q_alt is not None:
                        gd, ga = V.foresight(bd, ba, q_alt[k], st.a, st.idle, TA, tsa, free_v, L, floor, False)
                        d1, a1 = V.shape(fd, fa, st.a, st.idle, TA, free_v, L)
                        d2, a2 = V.shape(gd, ga, st.a, st.idle, TA, free_v, L)
                        diff = max(float(np.max(np.abs(d1 - d2))), float(np.max(np.abs(a1 - a2)))) / TA
                        w5["runs_open"] += 1
                        w5["max_plan_diff_ta"] = max(w5["max_plan_diff_ta"], diff)
                        if diff > PLAN_TOL:
                            w5["runs_flipped"] += 1
                    bd, ba = fd, fa
                d, al = V.shape(bd, ba, st.a, st.idle, TA, free_v, L)
                if np.any(d > free_v + 1e-9):
                    st.failed_runs += 1
                else:
                    st.a = st.a - d + al
                    st.idle = st.idle + d.sum() - al.sum()
        if st.last_q is None and is_open:
            st.last_q = q[k].copy()
            if q_alt is not None:
                last_alt = q_alt[k].copy()
        st.idle_tw += st.idle / TA
        st.wd_tw += (st.idle + min(st.a[L], max(0.0, tsa[L] - tba[L] + st.a[L] - st.a0[L]))) / TA
        st.n_ticks += 1
    return {"stuck_min": st.stuck_min, "failed_first": st.failed_first, "requests": st.served + len(st.pending),
            "unserved_end": len(st.pending), "idle_pct": 100 * st.idle_tw / st.n_ticks,
            "withdrawable_pct": 100 * st.wd_tw / st.n_ticks, "runs": st.runs, "failed_runs": st.failed_runs,
            "w5": w5}


def add_w5(acc: dict, r: dict) -> None:
    for k in ("stuck_min", "runs", "failed_runs"):
        acc[k] = acc.get(k, 0) + r[k]
    acc["ticks"] = acc.get("ticks", 0) + r["_K"]
    acc["idle_w"] = acc.get("idle_w", 0.0) + r["idle_pct"] * r["_K"]
    for k, v in r["w5"].items():
        if k == "flip_ticks":
            continue
        if k == "max_plan_diff_ta":
            acc[k] = max(acc.get(k, 0.0), v)
        else:
            acc[k] = acc.get(k, 0) + v
    acc["tapes_with_run_flip"] = acc.get("tapes_with_run_flip", 0) + int(r["w5"]["runs_flipped"] > 0)


def finish(acc: dict) -> dict:
    out = dict(acc)
    out["idle_pct"] = out.pop("idle_w") / max(1, out["ticks"])
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------------------------------

def d2_tape(c: dict, fc: dict, gate: np.ndarray | None, roles: list) -> dict:
    ef = effect(fc)
    e, er = ef["e_bp"], ef["e_raw_bp"]
    out = {"all": summarize(e), "all_unclamped": summarize(er), "raw_mix_max_err": ef["raw_mix_err"],
           "posthoc_not_both_bound": summarize(e[~ef["both_bound"]]),
           "per_market": {f"{roles[m]}:{c['ids'][m][:10]}": summarize(e[:, m]) for m in range(e.shape[1])},
           "w_net": {"mean": float(ef["w_net"].mean()), "min": float(ef["w_net"].min()), "max": float(ef["w_net"].max())}}
    if gate is not None:
        g = np.asarray(gate, bool)
        out["gate_open"] = summarize(e[g])
        out["gate_closed"] = summarize(e[~g])
    return out, ef


def kelp_onset(c: dict, ef: dict) -> dict:
    e = ef["e_bp"]
    t = c["t"]
    out = {"ticks": list(ONSET), "utc": [VC.utc(t[ONSET[0]]), VC.utc(t[ONSET[1]])], "per_market": {}}
    for m, role in enumerate(KELP_ROLES):
        seg = e[ONSET[0]:ONSET[1] + 1, m]
        pull = e[PULL[0]:PULL[1] + 1, m]
        out["per_market"][role] = {
            "summary": summarize(seg), "pull_331_355": summarize(pull),
            "per_tick_bp": {int(k): round(float(e[k, m]), 3) for k in range(ONSET[0], ONSET[1] + 1)},
            "q_ens": {int(k): round(float(np.clip(ef["q"][k, m], 0, 1)), 5) for k in range(ONSET[0], ONSET[1] + 1)},
            "w_net": {int(k): round(float(ef["w_net"][k, m]), 4) for k in range(ONSET[0], ONSET[1] + 1)}}
    return out


def main():
    lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "twin.py"))
    import twin  # noqa: E402
    import evidence as EV  # noqa: E402
    import experiments as E  # noqa: E402
    import vault_run as VR  # noqa: E402
    import vault_sim as V  # noqa: E402

    tw = twin.load()
    vin = pickle.load(open(os.path.join(VC.ENSEMBLE, "cache", "eval_runs.pkl"), "rb"))
    floor_b = tw["floors"]["B"]
    res = {"created_utc": VC.now_utc(), "lock": lock, "study": "S0.1e (v12 tooling), seen data, descriptive",
           "definitions": __doc__, "units": "bp of utilization (1 bp = 1e-4; 2 pp = 200 bp)", "floor_B": floor_b}

    # ---------------- D-2
    d2 = {}
    kc, kf = tw["kelp"]["ctx"][0], tw["kelp"]["fc"][0]
    gate_kb = np.asarray(vin["kelp"]["kelp_b"]["gate_b"], bool)
    gate_ka = np.asarray(vin["kelp"]["kelp_a"]["gate_b"], bool)
    d2["kelpdao"], ef_k = d2_tape(kc, kf, gate_kb, list(KELP_ROLES))
    d2["kelpdao"]["gate_option"] = "b (chosen board); gate_open/closed use option b"
    d2["kelpdao_onset"] = kelp_onset(kc, ef_k)
    hc, hf = tw["hold"]["ctx"][0], tw["hold"]["fc"][0]
    d2["july-holdout (information)"], _ = d2_tape(hc, hf, None, ["?"] * len(hc["ids"]))
    log("D-2 KelpDAO and holdout done")

    # bank-clean: B's gate per tick for every episode (S0.1c's G1 on HALLA's board over the fresh-label stream)
    S = tw["bank_clean"]
    ctxs = [NS(y=c["y"], u=c["u"]) for c in S["ctx"]]
    st = EV.build_stream(ctxs, {"halla": [f["halla"] for f in S["fc"]], "cp1": [f["cp1"] for f in S["fc"]]}, S["masks"])
    g = EV.gate_run(st, "halla", "cp1", EV.GateCfg("G1"))
    gate_ep = EV.per_tick(st, g["open"])
    sel = [j for j, f in enumerate(S["first"]) if f]
    gate_check = all(np.array_equal(gate_ep[j], np.asarray(vin["bank"]["gate_b"][i], bool)) for i, j in enumerate(sel))
    log("bank-clean gate recomputed; equals S0.1c's vault gates on first episodes:", gate_check)
    if not gate_check:
        raise SystemExit("recomputed bank-clean gates differ from S0.1c's eval_runs.pkl")
    e_all, e_raw, e_open, e_closed, e_first, e_unb = [], [], [], [], [], []
    per_mid: dict[str, list] = {}
    max_err = 0.0
    for j, (c, f, m) in enumerate(zip(S["ctx"], S["fc"], S["masks"])):
        ef = effect(f)
        max_err = max(max_err, ef["raw_mix_err"])
        e = ef["e_bp"]
        gg = np.broadcast_to(np.asarray(gate_ep[j], bool)[:, None], e.shape)
        e_all.append(e[m])
        e_raw.append(ef["e_raw_bp"][m])
        e_unb.append(e[m & ~ef["both_bound"]])
        e_open.append(e[m & gg])
        e_closed.append(e[m & ~gg])
        if S["first"][j]:
            e_first.append(e[m])
        for mi, mid in enumerate(c["ids"]):
            role = c["meta"]["roles"][mi] if "roles" in c["meta"] else "?"
            per_mid.setdefault(f"{role}:{mid[:10]}", []).append(e[:, mi][m[:, mi]])
    cat = np.concatenate
    d2["bank-clean"] = {"episodes": len(S["ctx"]), "clusters": S["n_clusters"], "all": summarize(cat(e_all)),
                        "all_unclamped": summarize(cat(e_raw)), "gate_open": summarize(cat(e_open)),
                        "gate_closed": summarize(cat(e_closed)), "first_of_cluster": summarize(cat(e_first)),
                        "raw_mix_max_err": max_err, "posthoc_not_both_bound": summarize(cat(e_unb)),
                        "per_market": {k: summarize(cat(v)) for k, v in sorted(per_mid.items())},
                        "gate_open_share_ticks": float(np.mean(cat([np.asarray(x, float) for x in gate_ep])))}
    res["D2"] = d2
    log("D-2 bank-clean done")

    # ---------------- W5: material publishes
    w5p = {}
    qk, ak = np.clip(ef_k["q"], 0, 1), np.clip(ef_k["alt"], 0, 1)
    for o, gk in (("b", gate_kb), ("a", gate_ka)):
        r = publish_flips(qk, ak, gk)
        r["ticks_lost_utc"] = [VC.utc(kc["t"][k], "%H:%M") for k in r["ticks_lost"]]
        r["ticks_gained_utc"] = [VC.utc(kc["t"][k], "%H:%M") for k in r["ticks_gained"]]
        w5p[f"kelpdao|board_{o}"] = r
    acc = {"publishes": 0, "material": 0, "material_delta": 0, "flipped_lost": 0, "flipped_gained": 0, "flipped": 0,
           "episodes_with_flip": 0, "posthoc_own_ref": {"flipped_lost": 0, "flipped_gained": 0, "flipped": 0}}
    flips_by_ep = []
    for i, j in enumerate(sel):
        ef = effect(S["fc"][j])
        r = publish_flips(np.clip(ef["q"], 0, 1), np.clip(ef["alt"], 0, 1), np.asarray(vin["bank"]["gate_b"][i], bool))
        for k in ("publishes", "material", "material_delta", "flipped_lost", "flipped_gained", "flipped"):
            acc[k] += r[k]
        acc["episodes_with_flip"] += int(r["flipped"] > 0)
        for k in ("flipped_lost", "flipped_gained", "flipped"):
            acc["posthoc_own_ref"][k] += r["posthoc_own_ref"][k]
        if r["flipped"]:
            flips_by_ep.append({"episode": S["ctx"][j]["name"], "lost": r["flipped_lost"], "gained": r["flipped_gained"]})
    acc["episodes"] = len(sel)
    acc["flips_by_episode"] = flips_by_ep
    w5p["bank-clean|first_of_cluster"] = acc
    res["W5_material_publishes"] = w5p
    log("W5 publishes done")

    # ---------------- W5: runs and pokes in the vault sketch (arm B)
    w5r, parity = {}, {}
    vj = json.load(open(os.path.join(VC.ENSEMBLE, "vault.json")))
    kt = E.tape_features("kelpdao")
    kL = VR.l_index("kelpdao", kt)
    ktr = V.flow_triggers(kt)
    for o, gk in (("b", gate_kb), ("a", gate_ka)):
        for mult in (1, 5):
            rf = 0.0125 * mult
            p0 = simulate_w5(kt, kL, ktr, kf["halla"], gk, floor_b, rf)  # S0.1c's semantics (unclamped), parity
            ref = vj[f"kelpdao_x{mult}|board_{o}"]["total"]["B"]
            parity[f"kelpdao_x{mult}|board_{o}"] = {"stuck_min": [p0["stuck_min"], ref["stuck_min"]],
                                                    "runs": [p0["runs"], ref["runs"]],
                                                    "idle_pct": [p0["idle_pct"], ref["idle_pct"]]}
            r = simulate_w5(kt, kL, ktr, qk, gk, floor_b, rf, ak)
            r["_K"] = len(kt.t)
            acc = {}
            add_w5(acc, r)
            acc = finish(acc)
            acc["flip_ticks_utc"] = [VC.utc(kt.t[k], "%H:%M") for k in r["w5"]["flip_ticks"]]
            w5r[f"kelpdao_x{mult}|board_{o}"] = acc
    log("W5 KelpDAO runs done")
    names = [S["ctx"][j]["name"] for j in sel]
    tfs = [E.tape_features(n) for n in names]
    Ls = [VR.l_index(n, tf) for n, tf in zip(names, tfs)]
    trs = [V.flow_triggers(tf) for tf in tfs]
    efs = [effect(S["fc"][j]) for j in sel]
    for mult in (1, 5):
        rf = 0.0125 * mult
        acc, acc0 = {}, {"stuck_min": 0.0, "runs": 0, "idle_w": 0.0, "ticks": 0}
        for i, (tf, L, tr, ef) in enumerate(zip(tfs, Ls, trs, efs)):
            gb = np.asarray(vin["bank"]["gate_b"][i], bool)
            p0 = simulate_w5(tf, L, tr, vin["bank"]["q_b"][i], gb, floor_b, rf)
            K = len(tf.t)
            acc0["stuck_min"] += p0["stuck_min"]
            acc0["runs"] += p0["runs"]
            acc0["idle_w"] += p0["idle_pct"] * K
            acc0["ticks"] += K
            r = simulate_w5(tf, L, tr, np.clip(ef["q"], 0, 1), gb, floor_b, rf, np.clip(ef["alt"], 0, 1))
            r["_K"] = K
            add_w5(acc, r)
        ref = vj[f"bank-clean_x{mult}"]["total"]["B"]
        parity[f"bank-clean_x{mult}"] = {"stuck_min": [acc0["stuck_min"], ref["stuck_min"]], "runs": [acc0["runs"], ref["runs"]],
                                         "idle_pct": [acc0["idle_w"] / acc0["ticks"], ref["idle_pct"]]}
        w5r[f"bank-clean_x{mult}"] = finish(acc)
        log(f"W5 bank-clean x{mult} done")
    ok = all(abs(v["stuck_min"][0] - v["stuck_min"][1]) < 1e-6 and v["runs"][0] == v["runs"][1]
             and abs(v["idle_pct"][0] - v["idle_pct"][1]) < 1e-9 for v in parity.values())
    res["vault_sketch_parity_with_s01c_B"] = {"equal": ok, "rows": parity}
    if not ok:
        raise SystemExit(f"the sketch copy does not reproduce S0.1c's arm B: {parity}")
    res["W5_runs_and_pokes"] = w5r

    # ---------------- headline rows (what D38 asks the pitch to quote; descriptive, seen data)
    kb = w5r["kelpdao_x1|board_b"]
    b1 = w5r["bank-clean_x1"]
    res["headline"] = {
        "kelpdao_abs_bp": d2["kelpdao"]["all"]["abs"], "kelpdao_signed_bp": d2["kelpdao"]["all"]["signed"],
        "bank_clean_abs_bp": d2["bank-clean"]["all"]["abs"], "bank_clean_signed_bp": d2["bank-clean"]["all"]["signed"],
        "kelpdao_runs_flipped": f"{kb['runs_flipped']} of {kb['runs_open']}",
        "bank_clean_runs_flipped_x1": f"{b1['runs_flipped']} of {b1['runs_open']}",
        "kelpdao_material_publishes_flipped": f"{w5p['kelpdao|board_b']['flipped']} of {w5p['kelpdao|board_b']['material']}",
        "bank_clean_material_publishes_flipped": (f"{w5p['bank-clean|first_of_cluster']['flipped']} of "
                                                  f"{w5p['bank-clean|first_of_cluster']['material']}"),
        "POSTHOC_kelpdao_material_publishes_flipped_own_ref": (f"{w5p['kelpdao|board_b']['posthoc_own_ref']['flipped']} of "
                                                               f"{w5p['kelpdao|board_b']['material']}"),
        "POSTHOC_bank_clean_material_publishes_flipped_own_ref": (
            f"{w5p['bank-clean|first_of_cluster']['posthoc_own_ref']['flipped']} of "
            f"{w5p['bank-clean|first_of_cluster']['material']}"),
        "POSTHOC_bank_clean_pokes_flipped_own_ref_x1": (f"{b1['ph_own_pokes_flipped_gained'] + b1['ph_own_pokes_flipped_lost']}"
                                                        f" of {b1['pokes']} pokes"),
        "POSTHOC_kelpdao_not_both_bound_abs_bp": d2["kelpdao"]["posthoc_not_both_bound"]["abs"],
        "POSTHOC_bank_clean_not_both_bound_abs_bp": d2["bank-clean"]["posthoc_not_both_bound"]["abs"]}
    p = VC.write_json("netmarg.json", res)
    log("written", p)
    print(json.dumps(VC.clean(res["headline"]), indent=1))


if __name__ == "__main__":
    main()
