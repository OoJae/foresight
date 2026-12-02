"""Metrics for S0.1b, with S0.1's definitions (research/experiments.py) wherever S0.1 had one.

- L90 ratios: S0.1's block bootstrap (blocks of 64 commit ticks per market, strata = market id, 2,000 resamples,
  numpy seed 7), via experiments.unit_losses and experiments.boot_ratio.
- Coverage: pooled, per market id, u >= 0.95 at forecast, and "a flow of >= 25% of free liquidity in the last 4
  ticks" (raw f8 >= 0.25 at any of ticks k-3..k).
- Event metrics: experiments.decision_metrics, and the bank onset recall on the episode market (as
  experiments.episode_metrics, for any predictor).
- Gate (a): rolling 8 x 64-label windows and a hysteresis state machine (VARIANTS.md).
- Gate (b): the scaled-Delta e-process (S0.1 DECIDE-4), its first passage and its false-open rate under nulls.
"""
from __future__ import annotations

import json
import math
import os

import numpy as np

from common import E, H, Mdl
from model import clamp_q, ons_lanes, pinball

LOG10 = math.log(10)


def ys_of(ctxs):
    return [c.y for c in ctxs]


def loss(ctxs, qs) -> tuple[float, int]:
    return E.loss_sum(qs, ys_of(ctxs))


def ratio_ci(ctxs, qa, qb) -> dict:
    return E.boot_ratio(E.unit_losses([c.tf for c in ctxs], ys_of(ctxs), qa, qb))


def coverage(ctxs, qs, min_n: int = 200) -> dict:
    cov = {"all": [0, 0], "u>=0.95": [0, 0], "u<0.95": [0, 0], "large_flow": [0, 0]}
    pm = {}
    for c, q in zip(ctxs, qs):
        y = c.y
        ok = ~np.isnan(y)
        covd = (y <= clamp_q(q)) & ok
        fl = c.tf.f[..., 7]
        big = np.zeros_like(ok)
        for k in range(len(c.tf.t)):
            big[k] = (fl[max(0, k - 3): k + 1] >= 0.25).any(0)
        for key, msk in (("all", ok), ("u>=0.95", ok & (c.tf.u >= 0.95)), ("u<0.95", ok & (c.tf.u < 0.95)),
                         ("large_flow", ok & big)):
            cov[key][0] += int(covd[msk].sum())
            cov[key][1] += int(msk.sum())
        for m, mid in enumerate(c.tf.ids):
            a = pm.setdefault(mid, [0, 0])
            a[0] += int(covd[:, m].sum())
            a[1] += int(ok[:, m].sum())
    out = {k: {"cov": v[0] / v[1] if v[1] else None, "n": v[1]} for k, v in cov.items()}
    per = {mid: v[0] / v[1] for mid, v in pm.items() if v[1] >= min_n}
    out["per_market_min"] = min(per.values()) if per else None
    out["per_market_max"] = max(per.values()) if per else None
    out["per_market_n"] = len(per)
    return out


def decisions(ctxs, qs) -> dict:
    tfs = [c.tf for c in ctxs]
    return {str(t): E.decision_metrics(tfs, qs, t) for t in (0.95, 0.99)}


def onset_recall(ctxs, names, qs) -> dict:
    """Bank episodes on the episode market (role E), as experiments.episode_metrics, for one predictor."""
    rows = []
    for c, nm, q in zip(ctxs, names, qs):
        man = json.load(open(os.path.join(E.ROOT, "tape", "raw", nm, "manifest.json")))
        roles = [m["role"] for m in man["markets"]]
        if "E" not in roles:
            continue
        m = roles.index("E")
        onset = man["episode"]["onset"]
        tf = c.tf
        k0 = None
        for k in range(len(tf.t)):
            if tf.uh[k, m] >= 0.99 and abs(tf.t[k] - onset) <= 900:
                k0 = k
                break
        if k0 is None or k0 < 2:
            continue
        last_low = max([k for k in range(k0) if tf.u[k, m] < 0.95], default=-10**9)
        fast = (k0 - last_low) <= E.MIN_LEAD_TICKS
        row = {"fast": bool(fast)}
        for tau in (0.95, 0.99):
            al = q[:, m] >= tau
            n, j = 0, k0 - 1
            while j >= 0 and al[j] and n < 45:
                n += 1
                j -= 1
            row[tau] = n * E.TICK / 60
        rows.append(row)
    out = {}
    for strat in ("all", "fast", "slow"):
        rr = [r for r in rows if strat == "all" or r["fast"] == (strat == "fast")]
        for tau in (0.95, 0.99):
            leads = np.array([r[tau] for r in rr]) if rr else np.array([])
            out[f"{strat}|{tau}"] = {"n": len(rr), "recall_lead12": float((leads >= 12).mean()) if len(rr) else None,
                                     "recall_any": float((leads > 0).mean()) if len(rr) else None}
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Gate (a): rolling windows and hysteresis
# ---------------------------------------------------------------------------------------------------------------------

def label_stream(ctxs, qm, qc, ql=None):
    """Pooled labels in maturity order (commit order within a tape; markets in manifest order). Returns arrays of the
    model, CP* and (optional) LIN losses, model coverage, and the total tape time in days."""
    Lm, Lc, Ll, cv = [], [], [], []
    ticks = 0
    for i, c in enumerate(ctxs):
        y = c.y
        ticks += len(y)
        ok = ~np.isnan(y)  # boolean indexing flattens row-major: commit tick first, then market
        yy = y[ok]
        a = clamp_q(qm[i])[ok]
        Lm.append(pinball(yy, a))
        Lc.append(pinball(yy, clamp_q(qc[i])[ok]))
        Ll.append(pinball(yy, clamp_q(ql[i])[ok]) if ql is not None else np.full(len(yy), np.nan))
        cv.append((yy <= a).astype(float))
    cat = (lambda v: np.concatenate(v) if v else np.array([]))
    return cat(Lm), cat(Lc), cat(Ll), cat(cv), ticks * E.TICK / 86400


def gate_analysis(ctxs, qm, qc, ql=None, block=64, nwin=8, ncov=20, loss_tol=1.05,
                  open_at=1.00, close_at=1.10, band_open=(0.86, 0.94), band_close=(0.83, 0.97)) -> dict:
    Lm, Lc, Ll, cv, days = label_stream(ctxs, qm, qc, ql)
    nb = len(Lm) // block
    bm = Lm[: nb * block].reshape(nb, block).sum(1)
    bc = Lc[: nb * block].reshape(nb, block).sum(1)
    bl = Ll[: nb * block].reshape(nb, block).sum(1) if ql is not None else None
    bv = cv[: nb * block].reshape(nb, block).sum(1)
    ratios, ratios_min, covs = [], [], []
    for b in range(nwin - 1, nb):
        sm, sc = bm[b - nwin + 1: b + 1].sum(), bc[b - nwin + 1: b + 1].sum()
        ratios.append(sm / sc if sc > 0 else np.inf)
        if bl is not None:
            sl = bl[b - nwin + 1: b + 1].sum()
            ratios_min.append(sm / min(sc, sl) if min(sc, sl) > 0 else np.inf)
        covs.append(bv[max(0, b - ncov + 1): b + 1].sum() / (block * min(ncov, b + 1)) if b + 1 >= ncov else np.nan)
    ratios, covs = np.array(ratios), np.array(covs)
    rmin = np.array(ratios_min) if bl is not None else None

    def machine(hyst: bool):
        state, sw, open_n = False, 0, 0
        for r, cvv in zip(ratios, covs):
            if np.isnan(cvv):
                continue  # n/H < 100: closed (NO_EVIDENCE)
            if hyst:
                if not state and r <= open_at and band_open[0] <= cvv <= band_open[1]:
                    state, sw = True, sw + 1
                elif state and (r > close_at or not (band_close[0] <= cvv <= band_close[1])):
                    state, sw = False, sw + 1
            else:
                new = (r <= loss_tol) and (band_open[0] <= cvv <= band_open[1])
                if new != state:
                    sw += 1
                state = new
            open_n += int(state)
        n_eval = int((~np.isnan(covs)).sum())
        return {"switches": sw, "switches_per_day": sw / days if days else None,
                "open_share": open_n / n_eval if n_eval else None, "windows": n_eval}

    return {"labels": int(len(Lm)), "blocks": int(nb), "days": days, "windows": int(len(ratios)),
            "share_loss_le_1.05cp": float(np.mean(ratios <= loss_tol)) if len(ratios) else None,
            "share_loss_le_1.00cp": float(np.mean(ratios <= 1.0)) if len(ratios) else None,
            "share_loss_le_1.05min_cp_lin": float(np.mean(rmin <= loss_tol)) if rmin is not None and len(rmin) else None,
            "ratio_window_median": float(np.median(ratios)) if len(ratios) else None,
            "share_cov_in_open_band": float(np.mean((covs[~np.isnan(covs)] >= band_open[0]) & (covs[~np.isnan(covs)] <= band_open[1])))
            if (~np.isnan(covs)).any() else None,
            "share_cov_above_open_band": float(np.mean(covs[~np.isnan(covs)] > band_open[1])) if (~np.isnan(covs)).any() else None,
            "share_cov_outside_close_band": float(np.mean((covs[~np.isnan(covs)] < band_close[0]) | (covs[~np.isnan(covs)] > band_close[1])))
            if (~np.isnan(covs)).any() else None,
            "no_hysteresis": machine(False), "hysteresis": machine(True)}


# ---------------------------------------------------------------------------------------------------------------------
# Gate (b): the scaled-Delta e-process
# ---------------------------------------------------------------------------------------------------------------------

def delta_series(ctxs, qc, qm) -> tuple[np.ndarray, np.ndarray, int]:
    """Indexed by maturity tick (k + H) within each tape, tapes concatenated: raw Delta (mean over markets of
    rho(CP*) - rho(model)) and its predictable scale c = 0.9 mean |q_CP* - q_model| (fixed at commit)."""
    dl, dn = [], []
    for c, a0, b0 in zip(ctxs, qc, qm):
        y = c.y
        K = len(y)
        d = np.full(K, np.nan)
        n = np.full(K, np.nan)
        for k in range(K - H):
            ok = ~np.isnan(y[k])
            if ok.any():
                a, b = clamp_q(a0[k][ok]), clamp_q(b0[k][ok])
                d[k + H] = float(np.mean(pinball(y[k][ok], a) - pinball(y[k][ok], b)))
                n[k + H] = 0.9 * float(np.mean(np.abs(a - b)))
        dl.append(d)
        dn.append(n)
    return np.concatenate(dl), np.concatenate(dn), sum(len(c.y) for c in ctxs)


def scaled(delta, den):
    with np.errstate(invalid="ignore", divide="ignore"):
        return np.where(den > 1e-12, delta / den, np.nan)


def ons_batch_nan(seqs: np.ndarray, h: int = H, lam_max: float = 0.5) -> np.ndarray:
    """experiments.ons_lanes_batch with NaN = no bet (factor 1, lambda unchanged); lanes = t mod H on the maturity
    index. Returns the running max over t of min_j log E_j for each replicate."""
    B, T = seqs.shape
    logE = np.zeros((B, h))
    lam = np.zeros((B, h))
    A = np.ones((B, h))
    c = 2 / (2 - math.log(3))
    best = np.full(B, -np.inf)
    first = np.full(B, -1)
    for t in range(T):
        j = t % h
        d = np.nan_to_num(seqs[:, t], nan=0.0)
        fac = 1 + lam[:, j] * d
        logE[:, j] += np.log(fac)
        z = d / fac
        A[:, j] += z * z
        lam[:, j] = np.clip(lam[:, j] + c * z / A[:, j], 0.0, lam_max)
        mn = logE.min(1)
        best = np.maximum(best, mn)
        hit = (first < 0) & (mn >= LOG10)
        first[hit] = t
    return best, first


def eprocess_report(ctxs, qc, qm, B: int = 200, seed: int = 5) -> dict:
    delta, den, K = delta_series(ctxs, qc, qm)
    sc = scaled(delta, den)
    out = {}
    for key, seq in (("spec_raw", delta), ("scaled", sc)):
        ep = ons_lanes(seq, H)
        path = ep["logE_min_path"]
        hit = np.nonzero(path >= LOG10)[0]
        out[key] = {"labels": int((~np.isnan(seq)).sum()), "mean": float(np.nanmean(seq)) if np.isfinite(seq).any() else None,
                    "log10E_min_end": float(ep["logE_end"].min() / LOG10),
                    "log10E_min_running_max": float(path.max() / LOG10),
                    "reached_10": bool(len(hit)), "first_tick_10": int(hit[0]) if len(hit) else None,
                    "days_to_10": float(hit[0] * E.TICK / 86400) if len(hit) else None}
    # nulls: (i) model == CP*: c = 0 everywhere, no bet, E = 1 forever -> false-open rate 0 by construction;
    # (ii) exchangeability: random sign of each scaled Delta, full set length, B replicates
    rng = np.random.default_rng(seed)
    T = len(sc)
    s = np.where(np.isnan(sc), np.nan, sc)
    seqs = np.tile(s, (B, 1)) * rng.choice([-1.0, 1.0], (B, T))
    best, first = ons_batch_nan(seqs)
    out["null_model_equals_cp"] = {"false_open_rate": 0.0, "why": "c_t = 0 at every tick, so no bet is placed and E stays 1"}
    out["null_sign_flip"] = {"replicates": B, "false_open_rate": float(np.mean(best >= LOG10)),
                             "ticks": int(T), "days": float(T * E.TICK / 86400)}
    unit = None
    L, n = loss(ctxs, qc)
    unit = L / max(1, n)
    out["power_s01_method"] = E.eprocess_power(delta, den, H, [1080, 5000, 20000], [0.0, 0.05, 0.10, 0.20], unit=unit)
    out["_delta"], out["_den"] = delta, den
    return out
