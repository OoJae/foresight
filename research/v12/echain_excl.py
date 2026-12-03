"""POST HOC (DECLARE-5.md section 2): how many of E_chain's executed poke runs came at a tick where no other trigger was
due. vault_v12.py's counters `pokes_made_a_run` and `pokes_led_to_executed_run` count every poke that arrived when the
RR's minimum gap had elapsed, including ticks where the vault's own flow, a watched-market flow or the heartbeat would
have run the vault at that same tick. So "1,329 of 2,671 material publishes (49.8%) led to an executed run" is an upper
bound on runs the poke caused. This script adds the exclusive count. It changes no number in vault_v12.json.

    cd research && .venv/bin/python v12/echain_excl.py      # writes v12/results/echain_excl.json (about a minute)

Definitions:
- `sim_x` is vault_v12.sim (itself S0.1c's vault_e.simulate, line for line) with three counters added and nothing else
  changed. At tick k, **other** = the run decision before the arm's extra trigger is looked at: (a watched-market flow
  trigger or the vault's own served withdrawal) with the minimum gap elapsed, or the heartbeat due.
- **exclusive poke run**: a poke at k with the minimum gap elapsed and other false; **exclusive executed run**: such a
  run that executed (the allocator's cooldown allowed it and it did not fail). **Coincident**: the poke's executed runs
  at ticks where other was true (the vault would have run then anyway).
- Even an exclusive run is not a counterfactual effect: a poke-made run resets the minimum gap and the cooldown, which
  moves later runs. This is a count of ticks, not of runs caused.
- Sets and inputs: exactly vault_v12.py's E_chain (bank-clean first-of-cluster, 398 episodes, 1x and 5x; KelpDAO
  board b, 1x and 5x; S0.1c's CPg forecasts from eval_runs.pkl; vault_v12.echain).
- Stop rule: for every episode, sim_x gives vault_v12.sim's stuck-minutes, runs, failed runs, executed ticks and
  counters exactly, and the summed counters equal vault_v12.json's E_chain `trigger` block.
"""
from __future__ import annotations

import json
import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402
import vault_v12 as VV  # noqa: E402

T0 = time.time()
STUDY = "S0.1e (float twin, seen data, descriptive; POST HOC count)"


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


def sim_x(tf, arm, L: int, triggers: np.ndarray, req_frac: float = 0.0125, own_flows: bool = True) -> dict:
    """vault_v12.sim with the exclusive-poke counters (marked `# x`); every other line is vault_v12.sim's."""
    import vault_sim as V

    K, M = tf.u.shape
    TA = 0.04 * tf.tsa[0, L]
    a = np.full(M, 0.9 * TA / M)
    st = V.VaultState(idle=0.1 * TA, a=a.copy(), a0=a.copy())
    deposits: list[list] = []
    pos = np.empty((K, M))
    gate_prev = False
    rec = {"exec": [], "failed": [], "moved": [], "extra_seen": 0, "extra_run": 0, "extra_exec": 0,
           "extra_run_excl": 0, "extra_exec_excl": 0, "extra_exec_ticks_excl": []}  # x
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
        other = run  # x
        extra_run = False
        if arm.extra is not None and arm.extra[k]:
            rec["extra_seen"] += 1
            if gap_ok:
                run = True
                extra_run = True
        excl = extra_run and not other  # x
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
            rec["extra_run_excl"] += int(excl)  # x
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
                    rec["extra_exec_excl"] += int(excl)  # x
                    if excl:  # x
                        rec["extra_exec_ticks_excl"].append(k)  # x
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


SAME = ("stuck_min", "failed_first", "requests", "unserved_end", "idle_pct", "withdrawable_pct", "runs", "failed_runs")
REC = ("exec", "failed", "moved", "extra_seen", "extra_run", "extra_exec")


def same_as_sim(a: dict, b: dict) -> bool:
    """sim_x's result a equals vault_v12.sim's result b on every output sim gives."""
    return (all(a[k] == b[k] for k in SAME) and all(a["rec"][k] == b["rec"][k] for k in REC)
            and np.array_equal(a["_pos"], b["_pos"]))


def count_set(VE, V, tfs, Ls, eps, mult: float) -> dict:
    rf = 0.0125 * mult
    out = {"material_publishes": 0, "pokes_delivered": 0, "pokes_made_a_run": 0, "pokes_led_to_executed_run": 0,
           "exclusive_poke_runs": 0, "exclusive_executed_runs": 0, "episodes_with_exclusive_executed_run": 0}
    same = True
    for tf, L, ep in zip(tfs, Ls, eps):
        tr = V.flow_triggers(tf)
        arm = VV.make_arm(VE, "E_chain", None, ep)
        rx = sim_x(tf, arm, L, tr, rf)
        rs = VV.sim(tf, arm, L, tr, rf)
        same &= same_as_sim(rx, rs)
        r = rx["rec"]
        out["material_publishes"] += int(ep["material"].sum())
        out["pokes_delivered"] += r["extra_seen"]
        out["pokes_made_a_run"] += r["extra_run"]
        out["pokes_led_to_executed_run"] += r["extra_exec"]
        out["exclusive_poke_runs"] += r["extra_run_excl"]
        out["exclusive_executed_runs"] += r["extra_exec_excl"]
        out["episodes_with_exclusive_executed_run"] += int(r["extra_exec_excl"] > 0)
    m = out["material_publishes"]
    out["coincident_executed_runs"] = out["pokes_led_to_executed_run"] - out["exclusive_executed_runs"]
    out["share_material_led_to_executed_run"] = out["pokes_led_to_executed_run"] / m if m else None
    out["share_material_exclusive_executed_run"] = out["exclusive_executed_runs"] / m if m else None
    out["episodes"] = len(tfs)
    out["sim_x_equals_sim"] = bool(same)
    return out


def main():
    lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "vault_v12.py"), os.path.join(HERE, "boot.py"))
    import ens_common as C  # noqa: E402
    import experiments as E  # noqa: E402
    import vault_e as VE  # noqa: E402
    import vault_run as VR  # noqa: E402
    import vault_sim as V  # noqa: E402

    vin = pickle.load(open(os.path.join(VC.ENSEMBLE, "cache", "eval_runs.pkl"), "rb"))
    with open(os.path.join(VC.RESULTS, "vault_v12.json")) as f:
        declared = json.load(f)
    b = vin["bank"]
    names = b["names"]
    if len(names) != 398:
        raise SystemExit(f"expected 398 bank-clean first-of-cluster episodes, got {len(names)}")
    tfs = [E.tape_features(n) for n in names]
    Ls = [VR.l_index(n, tf) for n, tf in zip(names, tfs)]
    eps = []
    for i in range(len(tfs)):
        ec = VV.echain(b["q_d"][i])
        eps.append({"poke": ec["poke"], "material": ec["material"]})
    log(f"bank-clean: {len(names)} episodes")
    res = {"created_utc": VC.now_utc(), "lock": lock, "study": STUDY, "definitions": __doc__, "sets": {}}
    for mult in (1, 5):
        res["sets"][f"bank-clean_x{mult}"] = count_set(VE, V, tfs, Ls, eps, mult)
        log(f"bank-clean x{mult} done")
    kt = E.tape_features("kelpdao")
    kL = VR.l_index("kelpdao", kt)
    ec = VV.echain(vin["kelp"]["q_d"])
    for mult in (1, 5):
        res["sets"][f"kelpdao_x{mult}|board_b"] = count_set(VE, V, [kt], [kL], [{"poke": ec["poke"],
                                                                                "material": ec["material"]}], mult)
    log("KelpDAO done")
    # stop rule: sim_x reproduces vault_v12.sim per episode and vault_v12.json's E_chain counters in total
    chk = {}
    for key, r in res["sets"].items():
        t = declared["sets"][key]["arms"]["E_chain"]["trigger"]
        chk[key] = bool(r["sim_x_equals_sim"] and all(r[k] == t[k] for k in (
            "material_publishes", "pokes_delivered", "pokes_made_a_run", "pokes_led_to_executed_run")))
    res["reproduces_vault_v12"] = {"all": all(chk.values()), "rows": chk}
    log("reproduces vault_v12.sim and vault_v12.json's counters:", all(chk.values()))
    if not all(chk.values()):
        raise SystemExit(f"echain_excl.py does not reproduce vault_v12's E_chain counters: {chk}")
    p = VC.write_json("echain_excl.json", res)
    log("written", p)
    for key, r in res["sets"].items():
        print(key, {k: r[k] for k in ("material_publishes", "pokes_led_to_executed_run", "exclusive_executed_runs",
                                      "coincident_executed_runs", "share_material_led_to_executed_run",
                                      "share_material_exclusive_executed_run")})


if __name__ == "__main__":
    main()
