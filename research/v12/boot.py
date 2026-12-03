"""Bootstraps and the exact sign test of PREREG v1.2 section 5 (spec D39).

    cd research && .venv/bin/python v12/boot.py      # reproduces the red team's CIs; writes v12/results/boot.json

Library (pure functions; nothing here loads data):
- `block_sums(L, blk)`: per-block loss sums of a (K, M) loss array over commit ticks, blocks of `blk` ticks (the last
  block may be shorter).
- `joint_block_ci(La, Lb, blk)`: **joint-market block bootstrap** of sum(La) / sum(Lb) on one tape or stream. The same
  time blocks are drawn for every market, so a cross-market shock stays inside a block. scheme "fixed" (default) draws
  ceil(K / blk) of the non-overlapping blocks with replacement: the red team's procedure behind every [RT2 S7] number
  the PREREG quotes. scheme "moving" draws ceil(K / blk) start ticks uniformly from 0..K-blk (overlapping blocks of
  exactly blk ticks; the moving-block bootstrap). Both: 2,000 resamples, numpy default_rng(7), percentile 95% CI.
- `independent_block_ci`: S0.1's per-market blocks (each market resampled on its own), for comparison only.
- `group_ci(la, lb, groups)`: resample groups of episodes (calendar weeks or calendar clusters) with replacement and
  take sum(la) / sum(lb) over the drawn groups. Groups are sorted by key; 2,000 resamples, seed 7.
- `week_key_iso(ts)`: the UTC ISO week (year, week) of a timestamp: PREREG section 5's week block (episodes grouped by
  the ISO week of their onset). `week_key_epoch(ts)`: ts // 604,800 s (weeks counted from 1970-01-01, a Thursday): the
  red team's grouping, keyed by the start of the episode's calendar cluster ([RT2 S8]); kept to reproduce its numbers.
- `paired_group_ci(d, groups)`: CI of the sum of a paired difference (e.g. stuck-minutes X - Y per episode) under the
  same group resampling.
- `sign_test(k, n)`: exact two-sided binomial test at p = 1/2, p = min(1, 2 P(X <= min(k, n - k))).
- `paired_sign(d)`: episodes that differ, how many favour each side, and the sign-test p.
"""
from __future__ import annotations

import datetime as dt
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402

TAU = 0.9


def rho(y, q):
    d = np.asarray(y) - np.asarray(q)
    return d * (TAU - (d < 0))


def loss_matrix(y: np.ndarray, q: np.ndarray, mask: np.ndarray | None = None) -> np.ndarray:
    """Pinball loss of q (clamped to [0, 1]) at every scored market-tick; 0 where the label is missing or masked."""
    ok = ~np.isnan(y)
    if mask is not None:
        ok &= mask
    return np.where(ok, rho(np.nan_to_num(y), np.clip(q, 0.0, 1.0)), 0.0)


# ---------------------------------------------------------------------------------------------------------------------
# Block bootstraps over ticks (one tape or one live stream)
# ---------------------------------------------------------------------------------------------------------------------

def block_sums(L: np.ndarray, blk: int) -> np.ndarray:
    K = L.shape[0]
    nb = math.ceil(K / blk)
    return np.stack([L[i * blk:(i + 1) * blk].sum(0) for i in range(nb)])  # (nb, M)


def _ci(rs: np.ndarray) -> tuple[float, float]:
    lo, hi = np.percentile(rs, [2.5, 97.5])
    return float(lo), float(hi)


def joint_block_ci(La: np.ndarray, Lb: np.ndarray, blk: int = 256, B: int = VC.B_BOOT, seed: int = VC.SEED,
                   scheme: str = "fixed") -> dict:
    La = np.asarray(La, float)
    Lb = np.asarray(Lb, float)
    if La.ndim == 1:
        La, Lb = La[:, None], Lb[:, None]
    K = La.shape[0]
    rng = np.random.default_rng(seed)
    nb = math.ceil(K / blk)
    if scheme == "fixed":
        sa, sb = block_sums(La, blk), block_sums(Lb, blk)
        idx = rng.integers(0, nb, (B, nb))
        rs = sa[idx].sum((1, 2)) / sb[idx].sum((1, 2))
    elif scheme == "moving":
        if K < blk:
            raise ValueError("moving blocks need K >= blk")
        ca = np.concatenate([[0.0], np.cumsum(La.sum(1))])
        cb = np.concatenate([[0.0], np.cumsum(Lb.sum(1))])
        wa = ca[blk:] - ca[:-blk]  # (K - blk + 1,) sums of every window of blk ticks
        wb = cb[blk:] - cb[:-blk]
        idx = rng.integers(0, K - blk + 1, (B, nb))
        rs = wa[idx].sum(1) / wb[idx].sum(1)
    else:
        raise ValueError(scheme)
    lo, hi = _ci(rs)
    return {"ratio": float(La.sum() / Lb.sum()), "lo": lo, "hi": hi, "blk": blk, "blocks": nb, "scheme": scheme,
            "p_ratio_lt_1": float(np.mean(rs < 1))}


def independent_block_ci(La: np.ndarray, Lb: np.ndarray, blk: int = 64, B: int = VC.B_BOOT,
                         seed: int = VC.SEED) -> dict:
    """S0.1's per-market blocks: every market's blocks are drawn independently (breaks cross-market shocks)."""
    sa, sb = block_sums(np.asarray(La, float), blk), block_sums(np.asarray(Lb, float), blk)
    nb, M = sa.shape
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, nb, (B, nb, M))
    ar = np.arange(M)
    rs = sa[idx, ar].sum((1, 2)) / sb[idx, ar].sum((1, 2))
    lo, hi = _ci(rs)
    return {"ratio": float(sa.sum() / sb.sum()), "lo": lo, "hi": hi, "blk": blk, "blocks": nb, "scheme": "independent"}


def block_table(La, Lb, blks=(256, 64, 512), schemes=("fixed", "moving")) -> dict:
    """The verdict block length (256) first, then the reported lengths; robust iff every CI agrees on the side of 1."""
    out = {}
    for s in schemes:
        for b in blks:
            if s == "moving" and np.asarray(La).shape[0] < b:
                continue
            out[f"{s}{b}"] = joint_block_ci(La, Lb, b, scheme=s)
    sides = {("below" if r["hi"] < 1 else "above" if r["lo"] > 1 else "includes") for r in out.values()}
    out["robust"] = len(sides) == 1
    out["side"] = sides.pop() if len(sides) == 1 else "differs"
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Group bootstraps (bank: calendar weeks, calendar clusters)
# ---------------------------------------------------------------------------------------------------------------------

def week_key_iso(ts: float) -> tuple[int, int]:
    y, w, _ = dt.datetime.fromtimestamp(int(ts), dt.timezone.utc).isocalendar()
    return int(y), int(w)


def week_key_epoch(ts: float) -> int:
    return int(ts) // (7 * 86400)


def _group_index(groups) -> tuple[np.ndarray, list]:
    keys = sorted(set(groups))
    pos = {k: i for i, k in enumerate(keys)}
    return np.array([pos[g] for g in groups]), keys


def group_ci(la, lb, groups, B: int = VC.B_BOOT, seed: int = VC.SEED) -> dict:
    la, lb = np.asarray(la, float), np.asarray(lb, float)
    gi, keys = _group_index(list(groups))
    n = len(keys)
    A = np.bincount(gi, weights=la, minlength=n)
    Bb = np.bincount(gi, weights=lb, minlength=n)
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, n, (B, n))
    rs = A[idx].sum(1) / Bb[idx].sum(1)
    lo, hi = _ci(rs)
    return {"ratio": float(A.sum() / Bb.sum()), "lo": lo, "hi": hi, "groups": n, "p_ratio_lt_1": float(np.mean(rs < 1))}


def paired_group_ci(d, groups, B: int = VC.B_BOOT, seed: int = VC.SEED) -> dict:
    d = np.asarray(d, float)
    gi, keys = _group_index(list(groups))
    n = len(keys)
    G = np.bincount(gi, weights=d, minlength=n)
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, n, (B, n))
    s = G[idx].sum(1)
    lo, hi = _ci(s)
    return {"diff": float(d.sum()), "lo": lo, "hi": hi, "groups": n}


def share_group_ci(x, groups, B: int = VC.B_BOOT, seed: int = VC.SEED) -> dict:
    """Mean of a per-unit value (e.g. 1 if a gate was open at an onset) with a group-resampled CI."""
    x = np.asarray(x, float)
    gi, keys = _group_index(list(groups))
    n = len(keys)
    S = np.bincount(gi, weights=x, minlength=n)
    N = np.bincount(gi, minlength=n).astype(float)
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, n, (B, n))
    rs = S[idx].sum(1) / N[idx].sum(1)
    lo, hi = _ci(rs)
    return {"mean": float(x.mean()), "lo": lo, "hi": hi, "groups": n, "n": int(len(x))}


def wilson(k: int, n: int, z: float = 1.959963984540054) -> tuple[float, float]:
    if n == 0:
        return (float("nan"), float("nan"))
    p = k / n
    den = 1 + z * z / n
    c = (p + z * z / (2 * n)) / den
    h = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / den
    return (c - h, c + h)


# ---------------------------------------------------------------------------------------------------------------------
# Exact sign test
# ---------------------------------------------------------------------------------------------------------------------

def sign_test(k: int, n: int) -> float:
    if n == 0:
        return 1.0
    m = min(k, n - k)
    tail = sum(math.comb(n, i) for i in range(m + 1)) / 2 ** n
    return min(1.0, 2 * tail)


def paired_sign(d) -> dict:
    d = np.asarray(d, float)
    pos, neg = int(np.sum(d > 0)), int(np.sum(d < 0))
    n = pos + neg
    return {"differ": n, "x_more": pos, "x_less": neg, "p": sign_test(pos, n)}


# ---------------------------------------------------------------------------------------------------------------------
# Reproduction of the red team's CIs (seen data; DECLARE.md section 3)
# ---------------------------------------------------------------------------------------------------------------------

PAIRS = (("halla", "cp1"), ("esn", "cp1"), ("halla", "halla_frz"), ("esn", "esn_frz"), ("esn", "lin"))


def tape_pair(tw: dict, set_: str, a: str, b: str):
    c, f = tw[set_]["ctx"][0], tw[set_]["fc"][0]
    return loss_matrix(c["y"], f[a]), loss_matrix(c["y"], f[b])


def bank_pair(tw: dict, set_: str, a: str, b: str):
    S = tw[set_]
    la = np.array([loss_matrix(c["y"], f[a], m).sum() for c, f, m in zip(S["ctx"], S["fc"], S["masks"])])
    lb = np.array([loss_matrix(c["y"], f[b], m).sum() for c, f, m in zip(S["ctx"], S["fc"], S["masks"])])
    return la, lb


def bank_groupings(S: dict) -> dict:
    """Per episode (in run order): its calendar cluster; the red team's week (epoch week of the cluster's first window
    start); PREREG's week (ISO week of the episode's onset)."""
    g = list(S["groups"])
    cl_start = {}
    for gg, c in zip(g, S["ctx"]):
        cl_start[gg] = min(cl_start.get(gg, c["meta"]["from"]), c["meta"]["from"])
    return {"cluster": g, "week_rt": [week_key_epoch(cl_start[gg]) for gg in g],
            "week_iso": [week_key_iso(c["meta"]["onset"]) for c in S["ctx"]]}


def reproduce(tw: dict) -> dict:
    out = {"tapes": {}, "bank": {}}
    for s in ("hold", "kelp"):
        for a, b in PAIRS:
            if a not in tw[s]["fc"][0] or b not in tw[s]["fc"][0]:
                continue
            La, Lb = tape_pair(tw, s, a, b)
            out["tapes"][f"{s}|{a}/{b}"] = {"independent64": independent_block_ci(La, Lb, 64), **block_table(La, Lb)}
    for s in ("bank_clean",):
        S = tw[s]
        gr = bank_groupings(S)
        for a, b in PAIRS:
            if a not in S["fc"][0] or b not in S["fc"][0]:
                continue
            la, lb = bank_pair(tw, s, a, b)
            out["bank"][f"{s}|{a}/{b}"] = {k: group_ci(la, lb, v) for k, v in gr.items()}
    return out


# The red team's numbers ([RT2 S7, S8], PREREG v1.2 section 1; build plan P6 tests), rounded to 3 decimals.
RT_TARGETS = {
    "tapes": {"hold|halla/cp1": {"fixed256": (0.961, 1.016), "fixed64": (0.965, 1.009), "fixed512": (0.957, 1.024),
                                 "independent64": (0.968, 1.004)},
              "kelp|halla/halla_frz": {"fixed256": (0.918, 0.968)},
              "kelp|esn/esn_frz": {"fixed256": (0.676, 0.933)}},
    "bank": {"bank_clean|halla/cp1": {"week_rt": (0.994, 1.016), "cluster": (0.998, 1.012)},
             "bank_clean|halla/halla_frz": {"week_rt": (0.931, 0.953), "cluster": (0.934, 0.950)},
             "bank_clean|esn/cp1": {"week_rt": (0.988, 1.018), "cluster": (0.993, 1.015)},
             "bank_clean|esn/lin": {"week_rt": (0.929, 0.958), "cluster": (0.932, 0.955)}},
}


def check_targets(rep: dict) -> dict:
    out = {}
    for part, rows in RT_TARGETS.items():
        for key, cols in rows.items():
            for col, (lo, hi) in cols.items():
                r = rep[part][key][col]
                got = (round(r["lo"], 3), round(r["hi"], 3))
                out[f"{key}|{col}"] = {"target": [lo, hi], "got": list(got), "equal": got == (lo, hi)}
    return out


def main():
    lock = VC.unlock(__file__, VC.__file__, os.path.join(HERE, "twin.py"))
    import twin  # noqa: E402

    tw = twin.load()
    rep = reproduce(tw)
    chk = check_targets(rep)
    res = {"created_utc": VC.now_utc(), "lock": lock, "study": "S0.1e (v12 tooling), seen data, descriptive",
           "procedure": __doc__, "reproduction_of_rt2": chk, "all_equal": all(v["equal"] for v in chk.values()),
           "results": rep}
    p = VC.write_json("boot.json", res)
    print("red-team CIs reproduced:", res["all_equal"])
    for k, v in chk.items():
        print(f"  {k:40s} target {v['target']} got {v['got']} {'OK' if v['equal'] else 'DIFF'}")
    print("written", p)


if __name__ == "__main__":
    main()
