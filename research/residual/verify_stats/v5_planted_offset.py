"""Sanity check: can the residual learners (R1, R2) recover a PLANTED, feature-dependent offset that CP* cannot see?

If R1/R2's null result were an artefact (wrong pinball subgradient sign, eta mis-scaled, bias/lanes frozen wrongly),
they would fail to learn a signal that is there by construction.

Construction (july-train, real inputs): y' = y + delta * clip(fs_j, -2, 2) / 2 for one scaled feature lane j. The
best residual weight on lane j is ~delta/2 (exact for |fs_j| <= 2); CP* = u + theta' is recomputed on y' and cannot
represent the lane-j dependence. Reported: R1/R2 L90 over CP*' on y' (second half of the tape, after learning), and the
learned weight on lane j, for delta in {0, 0.01, 0.03} and eta in {0.0003125 (the champion), 0.0025, 0.01}.
Uses the residual code path unchanged (predictors.run_variant).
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
from model import N_F, N_RES, clamp_q, pinball  # noqa: E402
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
    j = 1  # f2 lane (scaled); report its spread
    fj = c0.fs[..., j]
    print(f"lane f{j + 1}: mean {fj.mean():.3f} sd {fj.std():.3f} share |f|>2 {np.mean(np.abs(fj) > 2):.3f}")
    sig = np.clip(fj, -2, 2) / 2
    for delta in (0.0, 0.01, 0.03):
        c = copy.copy(c0)
        c.y = c0.y + delta * sig  # NaN labels stay NaN
        C.run_cp({"train": [c]})
        d = _D(c, data.scaler)
        Lcp = loss_half(c.y, c.cp)
        for fam in ("R1", "R2"):
            for eta in (0.0003125, 0.0025, 0.01):
                s = Spec(fam, eta=eta, feat="full", gamma=None)
                r = run_variant(s, d, ("train",))
                q = r["train"]["q"][0]
                w = r["w_warm"]
                nx = N_RES if fam == "R2" else 0
                print(f"delta {delta:.2f} {fam} eta {eta:<9g}: L/CP*' (2nd half) {loss_half(c.y, q) / Lcp:.4f}  "
                      f"w_lane{j + 1} {w[nx + j]:+.4f} (target {delta / 2:+.4f})  bias {w[-1]:+.4f}", flush=True)


if __name__ == "__main__":
    main()
