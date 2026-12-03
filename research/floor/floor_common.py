"""S0.1d shared code: paths, the out-of-sample lock, the static-frontier arithmetic and the paired cluster bootstrap.

Nothing here learns or loads a tape. `unlock_oos()` checks that research/floor/VARIANTS.md (and ADDENDUM.md, if one
exists) still has the sha256 recorded by tune.py; forecasts.py and evaluate.py call it before touching any non-train
tape or forecast. The S0.1c lock (ensemble/ens_common.unlock_oos) is checked as well, since its loader is reused.
"""
from __future__ import annotations

import hashlib
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RESEARCH = os.path.abspath(os.path.join(HERE, ".."))
ENSEMBLE = os.path.join(RESEARCH, "ensemble")
for p in (RESEARCH, ENSEMBLE, HERE):  # HERE ends first: floor's tune/evaluate shadow ensemble's, never the reverse
    if p in sys.path:
        sys.path.remove(p)
    sys.path.insert(0, p)

CACHE = os.path.join(HERE, "cache")
CHOICE = os.path.join(HERE, "train_choice.json")
VARIANTS = os.path.join(HERE, "VARIANTS.md")
ADDENDUM = os.path.join(HERE, "ADDENDUM.md")
ADDENDUM_REC = os.path.join(HERE, "addendum_record.json")

STATIC_GRID = [round(0.01 * i, 2) for i in range(0, 51)]
MULTS = (1, 5)
REQ = 0.0125
DMAX = {1: 0.025, 5: 0.125}  # at-risk demand ceiling: twice the scheduled request
TICK_MIN = 80 / 60
ONE_TICK = TICK_MIN
B_BOOT = 2000
SEED = 7
_OOS = False


def sha256(p: str) -> str:
    return hashlib.sha256(open(p, "rb").read()).hexdigest()


def unlock_oos() -> dict:
    """Allow non-train tapes only if VARIANTS.md (and ADDENDUM.md, when present) are unchanged since recorded."""
    global _OOS
    if not os.path.exists(CHOICE):
        raise SystemExit("no train_choice.json: run tune.py (july-train only) first")
    ch = json.load(open(CHOICE))
    got = sha256(VARIANTS)
    if ch.get("variants_md_sha256") != got:
        raise SystemExit(f"floor VARIANTS.md sha256 {got} != recorded {ch.get('variants_md_sha256')}: the choice is void")
    if os.path.exists(ADDENDUM):
        if not os.path.exists(ADDENDUM_REC):
            raise SystemExit("ADDENDUM.md exists but was not hashed before running (addendum_record.json missing)")
        rec = json.load(open(ADDENDUM_REC))
        if rec.get("addendum_md_sha256") != sha256(ADDENDUM):
            raise SystemExit("ADDENDUM.md changed after it was recorded")
    import ens_common as C  # noqa: E402  (S0.1c's lock for its own loader)
    C.unlock_oos()
    _OOS = True
    return ch


def require_oos():
    if not _OOS:
        raise RuntimeError("non-train tapes are locked until floor_common.unlock_oos() has checked VARIANTS.md")


# ---------------------------------------------------------------------------------------------------------------------
# Static frontier (VARIANTS.md section 4)
# ---------------------------------------------------------------------------------------------------------------------

def prune(idle: np.ndarray, val: np.ndarray):
    """Keep, in f order, only points whose idle exceeds the idle of every smaller f (strictly increasing idle)."""
    keep = []
    best = -np.inf
    for i, x in enumerate(idle):
        if x > best:
            keep.append(i)
            best = x
    keep = np.array(keep, int)
    return idle[keep], val[keep]


def frontier_at(idle_f: np.ndarray, val_f: np.ndarray, x: float) -> tuple[float, bool]:
    """Static frontier value (stuck, AR or externality) at idle x: linear in idle between pruned points, flat beyond
    either end. Returns (value, inside_range)."""
    i, v = prune(np.asarray(idle_f, float), np.asarray(val_f, float))
    inside = bool(i[0] - 1e-12 <= x <= i[-1] + 1e-12)
    return float(np.interp(x, i, v)), inside


def matched_protection(idle_f: np.ndarray, stuck_f: np.ndarray, stuck_x: float) -> tuple[float, bool]:
    """Idle of the cheapest static floor with stuck <= stuck_x. Returns (idle, reached); if no f reaches it, the idle
    of the largest f and reached = False."""
    idle_f = np.asarray(idle_f, float)
    ok = np.asarray(stuck_f, float) <= stuck_x + 1e-9
    if not ok.any():
        return float(idle_f[-1]), False
    return float(idle_f[ok].min()), True


def pareto_at(idle_f: np.ndarray, stuck_f: np.ndarray, x: float) -> float:
    """Sensitivity (v): least stuck among static floors with idle <= x (step envelope); S(min idle) below the range."""
    idle_f = np.asarray(idle_f, float)
    stuck_f = np.asarray(stuck_f, float)
    ok = idle_f <= x + 1e-12
    if not ok.any():
        return float(stuck_f[np.argmin(idle_f)])
    return float(stuck_f[ok].min())


# ---------------------------------------------------------------------------------------------------------------------
# Per-episode tables and the paired cluster bootstrap
# ---------------------------------------------------------------------------------------------------------------------

def totals(per: dict, w: np.ndarray | None = None) -> dict:
    """per[arm] = dict of arrays over episodes: stuck, idle_ticks (idle_pct x K), K, ar, ext, ext_net.
    w: episode weights (bootstrap counts) or None. Returns pooled sums and the tick-weighted idle."""
    out = {}
    for a, d in per.items():
        ww = np.ones(len(d["K"])) if w is None else w
        K = float((ww * d["K"]).sum())
        out[a] = {"stuck": float((ww * d["stuck"]).sum()), "idle": float((ww * d["idle_ticks"]).sum() / K),
                  "ar": float((ww * d["ar"]).sum()), "ext": float((ww * d["ext"]).sum()),
                  "ext_net": float((ww * d["ext_net"]).sum())}
    return out


def frontier_stats(tot: dict, arms: list[str], grid=STATIC_GRID) -> dict:
    """Matched-idle and matched-protection statistics of each arm against the static frontier in `tot`."""
    names = [s_name(f) for f in grid]
    idle_f = np.array([tot[n]["idle"] for n in names])
    out = {}
    cols = {k: np.array([tot[n][k] for n in names]) for k in ("stuck", "ar", "ext_net")}
    for a in arms:
        t = tot[a]
        s_at, inside = frontier_at(idle_f, cols["stuck"], t["idle"])
        ar_at, _ = frontier_at(idle_f, cols["ar"], t["idle"])
        ex_at, _ = frontier_at(idle_f, cols["ext_net"], t["idle"])
        mp, reached = matched_protection(idle_f, cols["stuck"], t["stuck"])
        out[a] = {"d_stuck": t["stuck"] - s_at, "d_idle": t["idle"] - mp, "d_ar": t["ar"] - ar_at,
                  "d_ext_net": t["ext_net"] - ex_at, "d_stuck_pareto": t["stuck"] - pareto_at(idle_f, cols["stuck"], t["idle"]),
                  "frontier_stuck_at_idle": s_at, "inside": inside, "mp_reached": reached}
    return out


def s_name(f: float) -> str:
    return f"S({f:.2f})"


def bootstrap(per: dict, arms: list[str], pairs: list[tuple[str, str]], B: int = B_BOOT, seed: int = SEED) -> dict:
    """Paired cluster bootstrap (one vault episode per calendar cluster): resample episodes with replacement, recompute
    the frontier and every statistic, and return percentile 95% CIs for each arm's statistics and each pair's
    difference of Δstuck (and of Δidle and ΔAR)."""
    n = len(next(iter(per.values()))["K"])
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, n, (B, n))
    keys = ("d_stuck", "d_idle", "d_ar", "d_ext_net", "d_stuck_pareto")
    draws = {a: {k: np.empty(B) for k in keys + ("stuck", "idle", "ext", "ext_net")} for a in arms}
    pdraw = {f"{a}-{b}": {k: np.empty(B) for k in ("d_stuck", "d_idle", "d_ar", "stuck", "idle")} for a, b in pairs}
    flags = {a: {"outside": 0, "mp_unreached": 0} for a in arms}
    for r in range(B):
        w = np.bincount(idx[r], minlength=n).astype(float)
        tot = totals(per, w)
        fs = frontier_stats(tot, arms)
        for a in arms:
            for k in keys:
                draws[a][k][r] = fs[a][k]
            for k in ("stuck", "idle", "ext", "ext_net"):
                draws[a][k][r] = tot[a][k]
            flags[a]["outside"] += int(not fs[a]["inside"])
            flags[a]["mp_unreached"] += int(not fs[a]["mp_reached"])
        for a, b in pairs:
            for k in ("d_stuck", "d_idle", "d_ar"):
                pdraw[f"{a}-{b}"][k][r] = fs[a][k] - fs[b][k]
            for k in ("stuck", "idle"):
                pdraw[f"{a}-{b}"][k][r] = tot[a][k] - tot[b][k]

    def ci(v):
        lo, hi = np.percentile(v, [2.5, 97.5])
        return {"lo": float(lo), "hi": float(hi), "p_lt_0": float(np.mean(v < 0))}

    return {"arms": {a: {k: ci(v) for k, v in d.items()} | {"flags": flags[a]} for a, d in draws.items()},
            "pairs": {p: {k: ci(v) for k, v in d.items()} for p, d in pdraw.items()}, "B": B, "seed": seed, "n": n}


def strip(o):
    """JSON-safe copy (numpy scalars and arrays to Python)."""
    if isinstance(o, dict):
        return {str(k): strip(v) for k, v in o.items() if not str(k).startswith("_")}
    if isinstance(o, (list, tuple)):
        return [strip(v) for v in o]
    if isinstance(o, np.ndarray):
        return o.tolist()
    if isinstance(o, (np.floating,)):
        return float(o)
    if isinstance(o, (np.integer,)):
        return int(o)
    if isinstance(o, (np.bool_,)):
        return bool(o)
    return o
