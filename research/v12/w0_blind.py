"""C9 / W0 "blind minutes" (PREREG v1.2 sections 1.2 and 5, descriptive; spec D26; no AI involved): minutes from a
crunch's onset (the onset market at u >= 0.95) to the vault's first executed run, in S0.1c's vault sketch on bank-clean.

    cd research && .venv/bin/python v12/w0_blind.py      # writes v12/results/w0_blind.json (about 1 minute)

Definitions (DECLARE.md section 6, made exact in DECLARE-3.md section 4):
- **Episodes:** bank-clean, the first-starting episode of each of the 398 calendar clusters, 1x withdrawals.
- **Onset market:** the episode manifest's `market` (its column of u; Aave's utilization `ua` for an Aave episode).
  k0 = the first tick whose close time is at or after the miner's onset (u >= 0.99 after >= 3 h below 0.95).
  **k95** = the first tick in [k0 - 135, k0] (the 3 h before the onset) at which the onset market's tick-close u is
  >= 0.95; an episode without one is excluded and counted.
- **Vault:** the team's Equalize vault (arm A physics, `vault_v12.sim`). Variants:
  (i) team default: the vault's own flows (served withdrawals) + the 4.8 h heartbeat, min gap 12 min, no watched
      markets; (ii) watching on: (i) + Borrow/Repay >= 0.5 WETH on the episode's markets; (iii) team default + FR
      trigger: (i) + E_chain's poke (vault_v12.echain on S0.1c's CPg forecasts). Information, declared before any run:
      (iv) watching on + FR trigger (the lab's arm E); (v) heartbeat only (i without the own-flow trigger), which shows
      how much of (i) comes from the sketch's synthetic withdrawal schedule (a request every 2 h from 1 h in).
- **Blind minutes:** (first executed run at a tick k >= k95, not failed) - k95, in 80 s ticks converted to minutes.
  None in the window: censored (counted as +infinity in quantiles; their share is reported).
- **Reported:** median and p90 (inverted-CDF quantiles), each with a calendar-week block CI (ISO week of the onset;
  2,000 resamples, seed 7; inverted-CDF percentiles); the share whose first run comes at or after k0 (after u >= 0.99),
  with its week-block CI; per pair of variants, episodes earlier / later / equal and an exact sign test.
- **Disclosed:** the sketch's heartbeat fires at a tape's first tick, then 216 ticks (4.8 h) after the last trigger;
  windows start 6 h before the onset, so the phase of both schedules relative to k95 is an artefact of the sketch.
"""
from __future__ import annotations

import json
import math
import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402
import boot as BT  # noqa: E402
import vault_v12 as VV  # noqa: E402

T0 = time.time()
PRE_TICKS = 135  # 3 h of 80 s ticks
U95 = 0.95
VARIANTS = {"team_default": (False, False, True), "watching_on": (True, False, True),
            "team_default_plus_fr_trigger": (False, True, True),
            "watching_on_plus_fr_trigger (information)": (True, True, True),
            "heartbeat_only (information)": (False, False, False)}  # (watch, FR trigger, own flows)
PAIRS = (("team_default_plus_fr_trigger", "team_default"), ("watching_on", "team_default"),
         ("watching_on_plus_fr_trigger (information)", "watching_on"),
         ("team_default", "heartbeat_only (information)"))


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


def onset_tick(t: np.ndarray, onset: float) -> int:
    return int(np.searchsorted(t, onset))


def k95_of(u_on: np.ndarray, k0: int, pre: int = PRE_TICKS, thr: float = U95):
    """First tick in [k0 - pre, k0] with u >= thr (None if none). Uses ticks <= k0 only."""
    lo, hi = max(0, k0 - pre), min(k0, len(u_on) - 1)
    hit = np.nonzero(np.asarray(u_on[lo:hi + 1]) >= thr)[0]
    return int(lo + hit[0]) if len(hit) else None


def first_run(exec_ticks: list, k95: int):
    for k in exec_ticks:
        if k >= k95:
            return int(k)
    return None


def quantile(x, q: float) -> float:
    return float(np.quantile(np.asarray(x, float), q, method="inverted_cdf"))


def quantile_week_ci(x, groups, q: float, B: int = VC.B_BOOT, seed: int = VC.SEED) -> dict:
    x = np.asarray(x, float)
    keys = sorted(set(groups))
    pos = {k: i for i, k in enumerate(keys)}
    gi = np.array([pos[g] for g in groups])
    members = [np.nonzero(gi == i)[0] for i in range(len(keys))]
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, len(keys), (B, len(keys)))
    vals = np.array([quantile(np.concatenate([x[members[g]] for g in row]), q) for row in idx])
    lo, hi = np.quantile(vals, [0.025, 0.975], method="inverted_cdf")
    v = quantile(x, q)
    # JSON writes infinity as null: the flags say which values are censored (no run in the window)
    return {"value": v, "lo": float(lo), "hi": float(hi), "groups": len(keys), "value_censored": math.isinf(v),
            "lo_censored": math.isinf(lo), "hi_censored": math.isinf(hi)}


def summarize(minutes, after, groups) -> dict:
    m = np.asarray(minutes, float)
    fin = np.isfinite(m)
    return {"episodes": int(len(m)), "censored": int((~fin).sum()), "share_censored": float(np.mean(~fin)),
            "median": quantile_week_ci(m, groups, 0.5), "p90": quantile_week_ci(m, groups, 0.9),
            "mean_uncensored": float(m[fin].mean()) if fin.any() else None,
            "share_first_run_at_or_after_onset": BT.share_group_ci(np.asarray(after, float), groups),
            "share_run_at_k95": float(np.mean(m == 0))}


def paired(a, b) -> dict:
    a, b = np.asarray(a, float), np.asarray(b, float)
    earlier = int(np.sum(a < b))
    later = int(np.sum(a > b))
    return {"earlier": earlier, "later": later, "equal": int(len(a) - earlier - later),
            "sign_p": BT.sign_test(earlier, earlier + later)}


def episode_inputs(tf, man_ep: dict, onset: float):
    """The onset market's u (Aave's ua for an Aave episode) and k0."""
    mk = man_ep["market"].lower()
    ids = [i.lower() for i in tf.ids]
    if mk in ids:
        u_on = tf.u[:, ids.index(mk)]
        col = "morpho"
    elif man_ep.get("kind") == "aave":
        u_on = np.asarray(tf.ua, float)
        col = "aave"
    else:
        raise KeyError(f"onset market {mk} not in the tape")
    return u_on, onset_tick(tf.t, onset), col


def main():
    lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "boot.py"), os.path.join(HERE, "vault_v12.py"))
    import experiments as E  # noqa: E402
    import vault_e as VE  # noqa: E402
    import vault_run as VR  # noqa: E402
    import vault_sim as V  # noqa: E402

    vin = pickle.load(open(os.path.join(VC.ENSEMBLE, "cache", "eval_runs.pkl"), "rb"))
    man = json.load(open(os.path.join(VC.ROOT, "tape", "raw", "bank-v0", "manifest.json")))
    by_name = {f"bank-v0/{e['episode']}": e for e in man["episodes"]}
    b = vin["bank"]
    names = b["names"]
    rows, excluded = [], []
    out_min = {v: [] for v in VARIANTS}
    out_after = {v: [] for v in VARIANTS}
    groups = []
    for i, n in enumerate(names):
        tf = E.tape_features(n)
        ep = by_name[n]
        u_on, k0, col = episode_inputs(tf, ep, ep["onset"])
        k95 = k95_of(u_on, k0)
        if k95 is None:
            excluded.append({"episode": n, "k0": k0, "u_at_k0": float(u_on[min(k0, len(u_on) - 1)])})
            continue
        L = VR.l_index(n, tf)
        flows = V.flow_triggers(tf)
        poke = VV.echain(b["q_d"][i])["poke"]
        none = np.zeros(len(tf.t), bool)
        row = {"episode": n, "k0": k0, "k95": k95, "k95_at_window_start": k95 == max(0, k0 - PRE_TICKS) and
               k0 - PRE_TICKS > 0 and bool(u_on[k0 - PRE_TICKS - 1] >= U95), "market_kind": col}
        for v, (watch, fr, own) in VARIANTS.items():
            arm = VE.Arm(v, "bot", extra=poke if fr else None)
            r = VV.sim(tf, arm, L, flows if watch else none, 0.0125, own_flows=own)
            kr = first_run(r["rec"]["exec"], k95)
            mins = (kr - k95) * V.TICK / 60 if kr is not None else math.inf
            out_min[v].append(mins)
            out_after[v].append(kr is None or kr >= k0)
            row[v] = {"first_run_tick": kr, "minutes": None if kr is None else mins}
        groups.append(BT.week_key_iso(ep["onset"]))
        rows.append(row)
    log(f"{len(rows)} episodes with k95, {len(excluded)} without")
    res = {"created_utc": VC.now_utc(), "lock": lock, "study": "S0.1e (v12 tooling), seen data, descriptive (C9, W0)",
           "definitions": __doc__, "episodes_with_k95": len(rows), "excluded_no_k95": excluded,
           "k95_equals_k0": int(sum(r["k95"] == r["k0"] for r in rows)),
           "k95_truncated_at_window_start": int(sum(bool(r["k95_at_window_start"]) for r in rows)),
           "minutes_k95_to_k0": {"median": quantile([(r["k0"] - r["k95"]) * 80 / 60 for r in rows], 0.5),
                                 "p90": quantile([(r["k0"] - r["k95"]) * 80 / 60 for r in rows], 0.9)},
           "week_groups": len(set(groups)), "variants": {}, "pairs": {}, "per_episode": rows}
    for v in VARIANTS:
        res["variants"][v] = summarize(out_min[v], out_after[v], groups)
    for a, c in PAIRS:
        res["pairs"][f"{a} vs {c}"] = paired(out_min[a], out_min[c])
    p = VC.write_json("w0_blind.json", res)
    log("written", p)
    for v, s in res["variants"].items():
        print(f"{v:45s} median {s['median']['value']:6.1f} [{s['median']['lo']:.1f}, {s['median']['hi']:.1f}]  "
              f"p90 {s['p90']['value']:6.1f} [{s['p90']['lo']:.1f}, {s['p90']['hi']:.1f}]  after onset "
              f"{s['share_first_run_at_or_after_onset']['mean']:.3f}  censored {s['censored']}")
    for k, v in res["pairs"].items():
        print(f"  {k}: {v}")


if __name__ == "__main__":
    main()
