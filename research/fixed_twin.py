"""Fixed-point run of the chosen configuration (docs/brain-api.md formats) against the float twin.

Everything that the brain library computes is done in integers here: the reservoir step (Q14 state, Q12 inputs,
Q14 weights, rtanh with a rounded division), the q90 head and LIN predict/update (Q8.24 weights, Q24 forecasts,
NLMS with eps = 2^-4, clip +-8, bias lane frozen after warm-up) and the ACI offsets (theta and gamma in Q24).
Features and event inputs are computed in float and quantized to Q12 (that part belongs to ForesightReactive).
"""
from __future__ import annotations

import math

import numpy as np

from model import (N_E, N_F, N_RES, Q12, Q14, Q24, TAU, FeatureScaler, FixedBrain, Reservoir, TapeFeatures, f2_of,
                   rhe_shift, sat, weights_q24)

THETA_LO_Q, THETA_HI_Q = round(-0.2 * Q24), round(0.3 * Q24)
ONE_MINUS_TAU_Q = round((1 - TAU) * Q24)


def q12(v: float) -> int:
    return sat(int(round(v * Q12)), 16)


def run_fixed(tfs: list[TapeFeatures], scaler: FeatureScaler, res: Reservoir, cfg: dict, w0: np.ndarray, v0: np.ndarray,
              freeze_from: int, labels_fn, theta: dict | None = None) -> dict:
    fb = FixedBrain(res)
    H, s = cfg["H"], cfg["leakShift"]
    eta_w, eta_v = round(cfg["eta"] * Q24), round(cfg["lin_eta"] * Q24)
    g_w, g_v = round(cfg["gamma_model"] * Q24), round(cfg["gamma_lin"] * Q24)
    w, v = weights_q24(w0), weights_q24(v0)
    theta = theta if theta is not None else {"esn": {}, "lin": {}}
    out = {"esn": [], "lin": [], "w_end": [], "v_end": []}
    c0, s0, c1, s1 = scaler.c[0], scaler.s[0], scaler.c[1], scaler.s[1]
    for ti, tf in enumerate(tfs):
        fb_bias = ti >= freeze_from
        K, M = tf.u.shape
        y = labels_fn(tf.uh, H)
        yq = np.where(np.isnan(y), 0, np.round(y * Q24)).astype(np.int64)
        fs = scaler(tf.f)
        fq = [[[q12(fs[k, m, i]) for i in range(N_F)] for m in range(M)] for k in range(K)]
        x = [[0] * N_RES for _ in range(M)]
        ua_last = [tf.ua[0] if K else 0.0] * M
        xs = [[None] * M for _ in range(K)]
        q_e = np.zeros((K, M))
        q_l = np.zeros((K, M))
        th_e = [theta["esn"].get(i, 0) for i in tf.ids]
        th_l = [theta["lin"].get(i, 0) for i in tf.ids]
        qs_e = [[0] * M for _ in range(K)]
        qs_l = [[0] * M for _ in range(K)]
        for k in range(K):
            for m, ev in tf.events[k]:
                ue = ev["u"]
                e = [q12(ev["size"]), q12(ev["supply"]), q12(ev["borrow"]), q12(ev["cross"]),
                     q12(float(np.clip((4 * ue - 2 - c0) / s0, -8, 8))), q12(float(np.clip((f2_of(ue) - c1) / s1, -8, 8))),
                     q12(float(np.clip(32 * (ev["ua"] - ua_last[m]), -4, 4))), 0]
                ua_last[m] = ev["ua"]
                x[m] = fb.step(x[m], e, s)
            for m in range(M):
                e = [0, 0, 0, 0, fq[k][m][0], fq[k][m][1], q12(float(np.clip(32 * (tf.ua[k] - ua_last[m]), -4, 4))), Q12]
                ua_last[m] = tf.ua[k]
                x[m] = fb.step(x[m], e, s)
                xs[k][m] = list(x[m])
                qe = fb.predict(w, x[m], fq[k][m])
                ql = fb.predict_lin(v, fq[k][m])
                qs_e[k][m] = qe + th_e[m]
                qs_l[k][m] = ql + th_l[m]
                q_e[k, m] = qs_e[k][m] / Q24
                q_l[k, m] = qs_l[k][m] / Q24
            j = k - H
            if j >= 0:
                for m in range(M):
                    if np.isnan(y[j, m]):
                        continue
                    yy = int(yq[j, m])
                    # ACI (theta in Q24)
                    for th, qs, g in ((th_e, qs_e, g_w), (th_l, qs_l, g_v)):
                        miss = Q24 if yy > qs[j][m] else 0
                        th[m] = max(THETA_LO_Q, min(THETA_HI_Q, th[m] + rhe_shift(g * (miss - ONE_MINUS_TAU_Q), 24)))
                    qq = fb.predict(w, xs[j][m], fq[j][m])
                    w = fb.update(w, xs[j][m], fq[j][m], yy, qq, eta_w, fb_bias)
                    ql = fb.predict_lin(v, fq[j][m])
                    v = fb.update_lin(v, fq[j][m], yy, ql, eta_v, fb_bias)
        for i, mid in enumerate(tf.ids):
            theta["esn"][mid] = th_e[i]
            theta["lin"][mid] = th_l[i]
        out["esn"].append(q_e)
        out["lin"].append(q_l)
        out["w_end"].append(np.array(w) / Q24)
        out["v_end"].append(np.array(v) / Q24)
    out["theta"] = theta
    out["w_q24_end"] = w
    return out
