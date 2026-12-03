"""D-6 and C8 (descriptive, seen data; PREREG v1.2 sections 1.2, 1.4, 5, 8; spec section 8): S0.1c's vault sketch with
arm E_chain (FR-E's TRIGGER poke on CPg) and D at floor 0.15, with episode counts, exact sign tests and week-block CIs
next to every sum, and stuck-vs-idle frontiers across floors.

    cd research && .venv/bin/python v12/vault_v12.py      # writes v12/results/vault_v12.json (about 5 minutes)

Definitions (DECLARE.md section 6, made exact in DECLARE-3.md section 3):
- **The sketch** is S0.1c's `vault_e.simulate` (research/vault_sim.py physics), copied line for line in `sim` so that
  run ticks can be recorded; `sim` must reproduce S0.1c's published vault.json totals (A, E, C2, D, B, D@0.15;
  bank-clean 1x/5x, KelpDAO board b 1x/5x: stuck-minutes, runs, idle, episodes with stuck time, externality) or the
  script stops.
- **E_chain** = arm A plus FR-E's poke (`echain`): at tick k a TRIGGER publish is material iff
  max_m |clamp01(q_CP1[k]) - last published| >= 2 pp (CPg, no gate); STATUS every 30 ticks (and at the first tick) is
  not material and only moves the reference; a material publish at k is acked at k + 1, and the poke at k + 1 is the
  sketch's `extra` trigger: it makes a run only if the RR's min gap has elapsed (the RR is idle between ticks in the
  sketch), and the run executes only if the allocator's cooldown allows. A poke at k + 1 is dropped otherwise.
- **Arms:** A (team bot), E (S0.1c's supply-run poke), E_chain, C2 (static floor 0.11, PREPOSITION by rule), C2T (the
  same floor, TRIM only), D (CPg, G1 on CPg's board, TRIM only, S0.1c's floor 0.01), D@0.15, B (HALLA, floor 0.15).
  Forecasts and gates are S0.1c's cached vault inputs (eval_runs.pkl; twin.py checked them bit for bit).
- **Sets:** bank-clean first-of-cluster (398 episodes) at 1x and 5x withdrawals; KelpDAO board b at 1x and 5x.
- **Per arm:** stuck-minutes, episodes with stuck time, time-weighted idle and withdrawable, runs, failed runs,
  externality against A (one-sided and net, TA-hours).
- **Per comparison X - Y:** the summed per-episode stuck difference; episodes that differ and how many favour X; exact
  two-sided sign test; CIs of the summed difference by the ISO-week block bootstrap (PREREG section 5: ISO week of the
  episode's onset), by the red team's week grouping (epoch week of the cluster start) and by S0.1c's i.i.d. episode
  bootstrap (2,000, seed 7 each); the winner rule and C8's rule, labelled descriptive (C8 is a BANK-FORWARD rule).
- **Frontiers:** stuck, idle and episodes with stuck time for C2, C2T, D and B at floors {0.05, 0.10, 0.11, 0.15, 0.20,
  0.25, 0.30}, on every set.
- **Red team reproduction** ([RT2 S5, S6], /private/tmp/claude-501/foresight-rt-stats/vault_check.out): the totals,
  sign tests and C2T values in `RT_TARGETS`; reported either way, never tuned.
"""
from __future__ import annotations

import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402
import boot as BT  # noqa: E402

T0 = time.time()
STATUS_EVERY = 30
FLOORS = (0.05, 0.10, 0.11, 0.15, 0.20, 0.25, 0.30)
FRONTIER_ARMS = ("C2", "C2T", "D", "B")
BASE = {"A": ("A", None), "E": ("E", None), "E_chain": ("E_chain", None), "C2": ("C2", 0.11), "C2T": ("C2T", 0.11),
        "D": ("D", 0.01), "D@0.15": ("D", 0.15), "B": ("B", 0.15)}
COMPARISONS = (("E_chain", "A"), ("B", "E_chain"), ("B", "D@0.15"), ("E", "A"), ("C2", "A"), ("C2T", "A"),
               ("C2", "C2T"), ("B", "A"), ("B", "E"), ("B", "D"), ("B", "C2"), ("D@0.15", "A"), ("D@0.15", "C2"),
               ("E_chain", "E"), ("D", "A"))
S01C_KEYS = {"A": "A", "E": "E", "C2": "C2", "D": "D", "B": "B"}
RT_TARGETS = {  # (differ, X better, p rounded to 3 decimals); totals rounded to 0.1; frontier (stuck, idle %, episodes)
    "x1": {"totals": {"A": 330.7, "E": 529.3, "C2": 46.7, "D": 500.0, "B": 225.3, "D@0.15": 165.3},
           "sign": {"E-A": (8, 3, 0.727), "C2-A": (7, 6, 0.125), "B-E": (7, 6, 0.125), "B-D": (6, 6, 0.031),
                    "B-C2": (6, 2, 0.688), "B-D@0.15": (1, 0, 1.0), "D@0.15-C2": (5, 2, 1.0)},
           "frontier": {"C2T": {0.11: (152.0, 4.56, 3), 0.15: (92.0, 5.05, 2)},
                        "C2": {0.10: (46.7, 4.67, 2), 0.11: (46.7, 4.84, 2), 0.15: (32.0, 5.53, 1)},
                        "D": {0.10: (405.3, 4.27, 7), 0.15: (165.3, 4.78, 3), 0.20: (201.3, 5.30, 4)},
                        "B": {0.10: (345.3, 4.25, 6), 0.15: (225.3, 4.69, 4), 0.20: (225.3, 5.14, 4)}}},
    "x5": {"totals": {"A": 1000.0, "E": 989.3, "C2": 625.3, "D": 1108.0, "B": 792.0, "D@0.15": 782.7},
           "sign": {"E-A": (17, 11, 0.332), "C2-A": (10, 9, 0.021), "B-E": (14, 9, 0.424), "B-D": (12, 10, 0.039),
                    "B-C2": (19, 10, 1.0), "B-D@0.15": (7, 4, 1.0), "D@0.15-C2": (22, 11, 1.0)},
           "frontier": {"C2T": {0.11: (1009.3, 2.63, 22), 0.15: (861.3, 3.06, 17)},
                        "C2": {0.10: (702.7, 2.84, 17), 0.11: (625.3, 2.99, 15), 0.15: (469.3, 3.60, 9)},
                        "D": {0.10: (997.3, 2.51, 20), 0.15: (782.7, 2.97, 15), 0.20: (781.3, 3.44, 15)},
                        "B": {0.10: (925.3, 2.45, 17), 0.15: (792.0, 2.87, 14), 0.20: (880.0, 3.29, 17)}}},
}


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


# ---------------------------------------------------------------------------------------------------------------------
# FR-E's TRIGGER poke (E_chain)
# ---------------------------------------------------------------------------------------------------------------------

def echain(q_cp1: np.ndarray, thr: float = VC.MATERIAL_PP, status_every: int = STATUS_EVERY) -> dict:
    """Publishes of a TRIGGER instance on CPg, decided at each tick close from ticks <= k only. Returns the per-tick
    publish and material flags and `poke` (K,): True at k + 1 for a material publish at k (ack one tick later)."""
    q = np.clip(np.asarray(q_cp1, float), 0.0, 1.0)
    K = len(q)
    pub = np.zeros(K, bool)
    mat = np.zeros(K, bool)
    last, last_pub = None, None
    for k in range(K):
        delta = last is not None and bool(np.max(np.abs(q[k] - last)) >= thr)
        status = last_pub is None or k - last_pub >= status_every
        if delta or status:
            pub[k] = True
            mat[k] = delta
            last = q[k].copy()
            last_pub = k
    poke = np.zeros(K, bool)
    poke[1:] = mat[:-1]
    return {"publish": pub, "material": mat, "poke": poke}


# ---------------------------------------------------------------------------------------------------------------------
# The sketch (vault_e.simulate, line for line, with run ticks recorded)
# ---------------------------------------------------------------------------------------------------------------------

def sim(tf, arm, L: int, triggers: np.ndarray, req_frac: float = 0.0125, own_flows: bool = True) -> dict:
    """vault_e.simulate plus a record of run ticks: `exec` (executed, not failed), `failed`, `moved` (executed with a
    non-zero plan), and the arm's `extra` pokes (seen; made a run; executed). own_flows=False drops the vault's own
    withdrawals as a trigger (w0_blind.py's information variant only); True is S0.1c's sketch."""
    import vault_sim as V

    K, M = tf.u.shape
    TA = 0.04 * tf.tsa[0, L]
    a = np.full(M, 0.9 * TA / M)
    st = V.VaultState(idle=0.1 * TA, a=a.copy(), a0=a.copy())
    deposits: list[list] = []
    pos = np.empty((K, M))
    gate_prev = False
    rec = {"exec": [], "failed": [], "moved": [], "extra_seen": 0, "extra_run": 0, "extra_exec": 0}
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
        run = bool((triggers[k] or (triggered and own_flows)) and gap_ok)
        if k - st.last_trigger >= V.HEARTBEAT:
            run = True
        extra_run = False
        if arm.extra is not None and arm.extra[k]:
            rec["extra_seen"] += 1
            if gap_ok:
                run = True
                extra_run = True
        q = None
        is_open = True
        if arm.mode == "forecast":
            is_open = bool(arm.gate[k]) if arm.gate is not None else True
            if is_open:
                q = arm.q[k]
                if st.last_q is not None and np.max(np.abs(q - st.last_q)) >= 0.02 and gap_ok:
                    run = True
            if is_open != gate_prev and gap_ok:
                run = True
            gate_prev = is_open
        elif arm.mode == "static":
            q = tf.u[k]
        if run:
            st.last_trigger = k
            rec["extra_run"] += int(extra_run)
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
                    rec["failed"].append(k)
                else:
                    st.a = st.a - d + al
                    st.idle = st.idle + d.sum() - al.sum()
                    rec["exec"].append(k)
                    rec["extra_exec"] += int(extra_run)
                    if np.any(d > 0) or np.any(al > 0):
                        rec["moved"].append(k)
        if arm.mode == "forecast" and st.last_q is None and is_open:
            st.last_q = arm.q[k].copy()
        st.idle_tw += st.idle / TA
        st.wd_tw += (st.idle + min(st.a[L], max(0.0, tsa[L] - tba[L] + st.a[L] - st.a0[L]))) / TA
        st.n_ticks += 1
        pos[k] = st.a
    return {"stuck_min": st.stuck_min, "failed_first": st.failed_first, "requests": st.served + len(st.pending),
            "unserved_end": len(st.pending), "idle_pct": 100 * st.idle_tw / st.n_ticks,
            "withdrawable_pct": 100 * st.wd_tw / st.n_ticks, "runs": st.runs, "failed_runs": st.failed_runs,
            "_pos": pos, "_TA": TA, "rec": rec}


def make_arm(VE, kind: str, floor, ep: dict):
    """ep: per-episode inputs {q_b, q_d, gate_b, gate_d, big, poke}."""
    if kind == "A":
        return VE.Arm("A", "bot")
    if kind == "E":
        return VE.Arm("E", "bot", extra=ep["big"])
    if kind == "E_chain":
        return VE.Arm("E_chain", "bot", extra=ep["poke"])
    if kind == "C2":
        return VE.Arm("C2", "static", floor=floor, preposition="always")
    if kind == "C2T":
        return VE.Arm("C2T", "static", floor=floor, preposition="never")
    if kind == "D":
        return VE.Arm("D", "forecast", floor=floor, q=ep["q_d"], gate=ep["gate_d"])
    if kind == "B":
        return VE.Arm("B", "forecast", floor=floor, q=ep["q_b"], gate=ep["gate_b"])
    raise KeyError(kind)


# ---------------------------------------------------------------------------------------------------------------------
# Statistics
# ---------------------------------------------------------------------------------------------------------------------

def iid_ci(d, B: int = VC.B_BOOT, seed: int = VC.SEED) -> dict:
    """S0.1c's vault.paired_ci: episodes resampled i.i.d."""
    d = np.asarray(d, float)
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, len(d), (B, len(d)))
    lo, hi = np.percentile(d[idx].sum(1), [2.5, 97.5])
    return {"diff": float(d.sum()), "lo": float(lo), "hi": float(hi)}


def compare(x: dict, y: dict, groups: dict) -> dict:
    """x, y: per-arm results {'stuck': (n,), 'idle_pct': total, ...}; groups: {'week_iso': [...], 'week_rt': [...]}."""
    d = np.asarray(x["stuck"], float) - np.asarray(y["stuck"], float)
    sg = BT.paired_sign(d)
    out = {"diff": float(d.sum()), "episodes": int(len(d)), "differ": sg["differ"], "x_better": sg["x_less"],
           "x_worse": sg["x_more"], "sign_p": sg["p"], "x_better_of_differ": f"{sg['x_less']} of {sg['differ']}",
           "idle_x": x["idle_pct"], "idle_y": y["idle_pct"]}
    if len(d) > 1:
        for g, keys in groups.items():
            out[f"ci_{g}"] = BT.paired_group_ci(d, keys)
        out["ci_iid"] = iid_ci(d)
    win = bool(x["stuck_min"] < y["stuck_min"] and x["idle_pct"] <= y["idle_pct"] + 0.5)
    out["winner_rule"] = win
    out["c8_rule_descriptive"] = bool(win and "ci_week_iso" in out and out["ci_week_iso"]["hi"] < 0
                                      and sg["p"] < 0.05)
    return out


def total(per: list[dict], ext: list | None = None) -> dict:
    K = np.array([p["K"] for p in per], float)
    stuck = np.array([p["stuck_min"] for p in per])
    out = {"stuck_min": float(stuck.sum()), "episodes_with_stuck": int(np.sum(stuck > 0)), "episodes": len(per),
           "idle_pct": float(np.sum([p["idle_pct"] for p in per] * K) / K.sum()),
           "withdrawable_pct": float(np.sum([p["withdrawable_pct"] for p in per] * K) / K.sum()),
           "runs": int(sum(p["runs"] for p in per)), "failed_runs": int(sum(p["failed_runs"] for p in per)),
           "stuck": stuck}
    if ext is not None:
        out["ext_ta_hours"] = float(sum(e[0] for e in ext))
        out["ext_net_ta_hours"] = float(sum(e[1] for e in ext))
    return out


def rt_check(res_set: dict, tgt: dict) -> dict:
    out = {}
    for arm, v in tgt["totals"].items():
        got = round(res_set["arms"][arm]["stuck_min"], 1)
        out[f"total|{arm}"] = {"target": v, "got": got, "equal": got == v}
    for key, (n, k, p) in tgt["sign"].items():
        c = res_set["comparisons"][key]
        got = (c["differ"], c["x_better"], round(c["sign_p"], 3))
        out[f"sign|{key}"] = {"target": [n, k, p], "got": list(got), "equal": got == (n, k, p)}
    for arm, rows in tgt["frontier"].items():
        for f, (s, i, e) in rows.items():
            r = res_set["frontier"][arm][f"{f:.2f}"]
            got = (round(r["stuck_min"], 1), round(r["idle_pct"], 2), r["episodes_with_stuck"])
            out[f"frontier|{arm}@{f:.2f}"] = {"target": [s, i, e], "got": list(got), "equal": got == (s, i, e)}
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------------------------------------------------

def run_set(VE, V, tfs, Ls, eps, mult: float, groups: dict | None) -> dict:
    """Every base arm and every frontier floor on one set at one withdrawal multiple."""
    rf = 0.0125 * mult
    trig = [V.flow_triggers(tf) for tf in tfs]
    cache = {}

    def run(kind, floor):
        key = (kind, floor)
        if key not in cache:
            cache[key] = [sim(tf, make_arm(VE, kind, floor, ep), L, tr, rf) for tf, L, tr, ep in zip(tfs, Ls, trig, eps)]
            for r, tf in zip(cache[key], tfs):
                r["K"] = len(tf.t)
        return cache[key]

    resA = run("A", None)

    def ext_of(rs):
        return [(VE.externality(tf, r["_pos"], a["_pos"], r["_TA"]),
                 VE.externality(tf, r["_pos"], a["_pos"], r["_TA"], signed=True)) for tf, r, a in zip(tfs, rs, resA)]

    arms = {}
    for name, (kind, floor) in BASE.items():
        rs = run(kind, floor)
        arms[name] = total(rs, ext_of(rs))
    for key, rs in cache.items():  # positions are needed only for the externality against A
        if key != ("A", None):
            for r in rs:
                r.pop("_pos", None)

    _run = run

    def run(kind, floor):  # noqa: F811  (frontier runs keep no positions)
        rs = _run(kind, floor)
        for r in rs:
            r.pop("_pos", None)
        return rs
    ec = run("E_chain", None)
    mat = int(sum(int(ep["material"].sum()) for ep in eps))
    arms["E_chain"]["trigger"] = {"material_publishes": mat, "publishes": int(sum(int(ep["publish"].sum()) for ep in eps)),
                                  "pokes_delivered": int(sum(r["rec"]["extra_seen"] for r in ec)),
                                  "pokes_made_a_run": int(sum(r["rec"]["extra_run"] for r in ec)),
                                  "pokes_led_to_executed_run": int(sum(r["rec"]["extra_exec"] for r in ec))}
    arms["E_chain"]["trigger"]["share_material_led_to_executed_run"] = (
        arms["E_chain"]["trigger"]["pokes_led_to_executed_run"] / mat if mat else None)
    front = {}
    for kind in FRONTIER_ARMS:
        front[kind] = {}
        for f in FLOORS:
            t = total(run(kind, f))
            front[kind][f"{f:.2f}"] = {k: t[k] for k in ("stuck_min", "idle_pct", "episodes_with_stuck", "runs")}
    comps = {f"{x}-{y}": compare(arms[x], arms[y], groups or {}) for x, y in COMPARISONS}
    for a in arms.values():
        a["stuck_per_episode_nonzero"] = {int(i): float(s) for i, s in enumerate(a["stuck"]) if s}
        del a["stuck"]
    return {"arms": arms, "comparisons": comps, "frontier": front, "mult": mult}


def main():
    lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "boot.py"))
    import json

    import ens_common as C  # noqa: E402
    import experiments as E  # noqa: E402
    import vault_e as VE  # noqa: E402
    import vault_run as VR  # noqa: E402
    import vault_sim as V  # noqa: E402

    vin = pickle.load(open(os.path.join(VC.ENSEMBLE, "cache", "eval_runs.pkl"), "rb"))
    vj = json.load(open(os.path.join(VC.ENSEMBLE, "vault.json")))
    fl = vj["floors"]
    if (fl["C2"], fl["D"], fl["B"]) != (BASE["C2"][1], BASE["D"][1], BASE["B"][1]):
        raise SystemExit(f"S0.1c floors changed: {fl}")
    res = {"created_utc": VC.now_utc(), "lock": lock, "study": "S0.1e (v12 tooling), seen data, descriptive (D-6, C8)",
           "definitions": __doc__, "floors_base": {k: v[1] for k, v in BASE.items()}, "sets": {}}
    # bank-clean, first-starting episode of each calendar cluster
    b = vin["bank"]
    meta = {m["name"]: m for m in C.bank_meta()}
    names = b["names"]
    tfs = [E.tape_features(n) for n in names]
    Ls = [VR.l_index(n, tf) for n, tf in zip(names, tfs)]
    eps = []
    for i, tf in enumerate(tfs):
        ec = echain(b["q_d"][i])
        eps.append({"q_b": b["q_b"][i], "q_d": b["q_d"][i], "gate_b": b["gate_b"][i], "gate_d": b["gate_d"][i],
                    "big": VE.big_supply_withdraw(tf), "poke": ec["poke"], "publish": ec["publish"],
                    "material": ec["material"]})
    groups = {"week_iso": [BT.week_key_iso(meta[n]["onset"]) for n in names],
              "week_rt": [BT.week_key_epoch(meta[n]["from"]) for n in names]}
    log(f"bank-clean: {len(names)} episodes, {len(set(groups['week_iso']))} ISO weeks, "
        f"{len(set(groups['week_rt']))} red-team weeks")
    for mult in (1, 5):
        res["sets"][f"bank-clean_x{mult}"] = run_set(VE, V, tfs, Ls, eps, mult, groups)
        log(f"bank-clean x{mult} done")
    res["groupings"] = {"week_iso_groups": len(set(groups["week_iso"])), "week_rt_groups": len(set(groups["week_rt"]))}
    # KelpDAO, board b (FR-LAB's)
    kt = E.tape_features("kelpdao")
    kL = VR.l_index("kelpdao", kt)
    kb = vin["kelp"]["kelp_b"]
    ec = echain(vin["kelp"]["q_d"])
    kep = [{"q_b": vin["kelp"]["q_b"], "q_d": vin["kelp"]["q_d"], "gate_b": kb["gate_b"], "gate_d": kb["gate_d"],
            "big": VE.big_supply_withdraw(kt), "poke": ec["poke"], "publish": ec["publish"], "material": ec["material"]}]
    for mult in (1, 5):
        r = run_set(VE, V, [kt], [kL], kep, mult, None)
        r["e_chain_material_ticks"] = [int(k) for k in np.nonzero(ec["material"])[0]]
        res["sets"][f"kelpdao_x{mult}|board_b"] = r
    log("KelpDAO done")
    # parity with S0.1c's published vault.json (the sketch copy must reproduce it)
    par = {}
    for key in ("bank-clean_x1", "bank-clean_x5", "kelpdao_x1|board_b", "kelpdao_x5|board_b"):
        ref = vj[key]["total"]
        got = res["sets"][key]["arms"]
        rows = {a: (got[a], ref[s]) for a, s in S01C_KEYS.items()}
        rows["D@0.15"] = (got["D@0.15"], vj[key]["D@0.15"])
        for a, (g, r) in rows.items():
            par[f"{key}|{a}"] = bool(abs(g["stuck_min"] - r["stuck_min"]) < 1e-6 and g["runs"] == r["runs"]
                                     and abs(g["idle_pct"] - r["idle_pct"]) < 1e-9
                                     and g["episodes_with_stuck"] == r["tapes_with_stuck"]
                                     and abs(g["ext_ta_hours"] - r["ext_ta_hours"]) < 1e-9)
    res["sketch_parity_with_s01c_vault_json"] = {"equal": all(par.values()), "rows": par}
    log("sketch reproduces S0.1c's vault.json:", all(par.values()))
    if not all(par.values()):
        raise SystemExit(f"the sketch copy does not reproduce S0.1c's vault.json: {par}")
    # red team ([RT2 S5, S6])
    rt = {}
    for m in ("x1", "x5"):
        rt.update({f"{m}|{k}": v for k, v in rt_check(res["sets"][f"bank-clean_{m}"], RT_TARGETS[m]).items()})
    res["red_team_reproduction"] = {"all_equal": all(v["equal"] for v in rt.values()), "rows": rt}
    b1, b5 = res["sets"]["bank-clean_x1"], res["sets"]["bank-clean_x5"]
    res["quotes"] = {
        "e_minus_a_x1": {k: b1["comparisons"]["E-A"][k] for k in ("x_better", "differ", "sign_p", "diff")},
        "c2_minus_a_x5": {k: b5["comparisons"]["C2-A"][k] for k in ("x_better", "differ", "sign_p", "diff")},
        "c2_minus_a_x1": {k: b1["comparisons"]["C2-A"][k] for k in ("x_better", "differ", "sign_p", "diff")},
        "c2t_x1_stuck": b1["arms"]["C2T"]["stuck_min"], "c2t_x5_stuck": b5["arms"]["C2T"]["stuck_min"],
        "e_chain_minus_a_x1": {k: b1["comparisons"]["E_chain-A"][k] for k in ("x_better", "differ", "sign_p", "diff")},
        "e_chain_minus_a_x5": {k: b5["comparisons"]["E_chain-A"][k] for k in ("x_better", "differ", "sign_p", "diff")}}
    p = VC.write_json("vault_v12.json", res)
    log("written", p)
    print("red team reproduced:", res["red_team_reproduction"]["all_equal"])
    for k, v in rt.items():
        if not v["equal"]:
            print("  DIFF", k, v)
    for key in ("bank-clean_x1", "bank-clean_x5", "kelpdao_x1|board_b", "kelpdao_x5|board_b"):
        a = res["sets"][key]["arms"]
        print(key, {n: (round(v["stuck_min"], 1), round(v["idle_pct"], 2), v["episodes_with_stuck"]) for n, v in a.items()})
    for key in ("bank-clean_x1", "bank-clean_x5"):
        c = res["sets"][key]["comparisons"]
        for name in ("E_chain-A", "B-E_chain", "B-D@0.15", "E-A", "C2-A"):
            r = c[name]
            print(f"  {key} {name}: {r['diff']:+.1f}, {r['x_better_of_differ']} favour X, p {r['sign_p']:.3f}, "
                  f"ISO week [{r['ci_week_iso']['lo']:.0f}, {r['ci_week_iso']['hi']:.0f}]")


if __name__ == "__main__":
    main()
