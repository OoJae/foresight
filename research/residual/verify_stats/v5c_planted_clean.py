"""Clean planted-offset test for R1/R2 on real july-train inputs.

v5/v5b planted the offset on the real f2 lane, which turned out to carry its own (negative) relation to y - u, so it
confounded the test. Here lane f2 is OVERWRITTEN by an independent synthetic AR(1) signal s (sd 1, persistence 0.99
per tick, like a slow feature), and y' = y + delta * clip(s, -2, 2) / 2. Everything else is the real tape.

  CP*'      : CP* (gamma 0.001) on y'
  oracle    : ACI (gamma 0.001) on top of u + delta * clip(s)/2  (the best this structure allows, live theta)
  R1/R2     : the residual code path unchanged, full features, ACI off and own ACI 0.001; eta grid incl. the champion's
Scored on the second half of the tape (after learning), as L / L_CP*'.
"""
from __future__ import annotations

import copy
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, RES)

import common as C  # noqa: E402
from model import N_RES, clamp_q, pinball  # noqa: E402
from predictors import Spec, run_variant  # noqa: E402

E = C.E


class _D:
    def __init__(self, ctx, scaler):
        self.sets = {"train": [ctx]}
        self.scaler = scaler


def loss_half(y, q):
    K = len(y)
    yy, qq = y[K // 2:], q[K // 2:]
    ok = ~np.isnan(yy)
    return float(pinball(yy[ok], clamp_q(qq[ok])).sum())


def main():
    data = C.load(sets=("train",))
    c0 = data.sets["train"][0]
    K, M = c0.y.shape
    rng = np.random.default_rng(11)
    s = np.zeros((K, M))
    e = rng.normal(size=(K, M)) * np.sqrt(1 - 0.99 ** 2)
    for k in range(1, K):
        s[k] = 0.99 * s[k - 1] + e[k]
    j = 1
    sig = np.clip(s, -2, 2) / 2
    for delta in (0.0, 0.01, 0.03):
        c = copy.copy(c0)
        c.fs = c0.fs.copy()
        c.fs[..., j] = s
        c.y = c0.y + delta * sig
        C.run_cp({"train": [c]})
        d = _D(c, data.scaler)
        Lcp = loss_half(c.y, c.cp)
        orc = E.ThetaBook().run(c.tf.ids, c.tf.u + delta * sig, c.y, C.H, 0.001)
        print(f"delta {delta}: oracle/CP*' {loss_half(c.y, orc) / Lcp:.4f}", flush=True)
        for fam in ("R1", "R2"):
            for g in (None, 0.001):
                for eta in (0.0003125, 0.0025, 0.01):
                    sp = Spec(fam, eta=eta, feat="full", gamma=g)
                    r = run_variant(sp, d, ("train",))
                    w = r["w_warm"]
                    nx = N_RES if fam == "R2" else 0
                    print(f"   {sp.name:<28}: L/CP*' {loss_half(c.y, r['train']['q'][0]) / Lcp:.4f}  w_s {w[nx + j]:+.4f} "
                          f"(target {delta / 2:+.4f}) bias {w[-1]:+.4f}", flush=True)


if __name__ == "__main__":
    main()
