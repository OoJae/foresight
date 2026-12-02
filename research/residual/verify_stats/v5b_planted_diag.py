"""Follow-up to v5: why does R1 not exploit a planted lane-j offset?

  oracle    : q = CP*' + delta * sig (the planted part known exactly) -> how much is there to gain?
  R1-only-j : R1 with every lane zeroed except f_j and the bias (a 2-weight problem)
  R1-only-j, bias frozen from the start
  synthetic : Z ~ N(0,1) (3 lanes + bias), base = 0, y = 0.02 z_1 + eps (eps skewed, point mass at 0 like y-u);
              the target 0.9-quantile weight on z_1 is 0.02. Long run (100k ticks).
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
from model import N_F, clamp_q, pinball  # noqa: E402
from predictors import Spec, nlms_run, run_variant  # noqa: E402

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
    j = 1
    C.FEATSETS["only_j"] = [i for i in range(N_F) if i != j]  # runtime-only key, used by predictors.design
    sig = np.clip(c0.fs[..., j], -2, 2) / 2
    d0 = c0.y - c0.tf.u
    ok = ~np.isnan(d0)
    print(f"y - u on july-train: share == 0: {np.mean(d0[ok] == 0):.3f}; share < 1e-4: {np.mean(d0[ok] < 1e-4):.3f}; "
          f"q90 {np.quantile(d0[ok], 0.9):.4f}")
    for delta in (0.01, 0.03, 0.1):
        c = copy.copy(c0)
        c.y = c0.y + delta * sig
        C.run_cp({"train": [c]})
        d = _D(c, data.scaler)
        Lcp = loss_half(c.y, c.cp)
        print(f"delta {delta}: oracle (CP*' + planted) / CP*' = {loss_half(c.y, c.cp + delta * sig) / Lcp:.4f}")
        for eta in (0.0003125, 0.0025, 0.01, 0.04):
            s = Spec("R1", eta=eta, feat="only_j", gamma=None)
            r = run_variant(s, d, ("train",))
            w = r["w_warm"]
            print(f"   R1-only-f{j + 1} eta {eta:<9g}: L/CP*' {loss_half(c.y, r['train']['q'][0]) / Lcp:.4f}  w_j {w[j]:+.4f} "
                  f"(target {delta / 2:+.4f}) bias {w[-1]:+.4f}", flush=True)
            Z = np.concatenate([np.where(np.arange(N_F) == j, c.fs, 0.0), np.ones(c.y.shape + (1,))], axis=2)
            q, w2 = nlms_run(Z, c.cp, c.y, np.zeros(N_F + 1), eta, freeze_bias=True)
            print(f"   ... bias frozen at 0          : L/CP*' {loss_half(c.y, q) / Lcp:.4f}  w_j {w2[j]:+.4f}", flush=True)
    # synthetic
    rng = np.random.default_rng(0)
    K, M = 100_000, 1
    Z = np.concatenate([rng.normal(size=(K, M, 3)), np.ones((K, M, 1))], axis=2)
    eps = np.where(rng.uniform(size=(K, M)) < 0.7, 0.0, rng.exponential(0.01, (K, M)))
    y = 0.02 * Z[..., 0] + eps
    qtrue = 0.02 * Z[..., 0] + np.quantile(eps, 0.9)
    for eta in (0.0003125, 0.0025, 0.01):
        q, w = nlms_run(Z, np.zeros((K, M)), y, np.zeros(4), eta, freeze_bias=False)
        Ls = float(pinball(y[K // 2:].ravel(), q[K // 2:].ravel()).sum())
        Lt = float(pinball(y[K // 2:].ravel(), qtrue[K // 2:].ravel()).sum())
        print(f"synthetic eta {eta:<9g}: w {np.round(w, 4)} (target [0.02, 0, 0, {np.quantile(eps, 0.9):.4f}])  L/L_true {Ls / Lt:.4f}")


if __name__ == "__main__":
    main()
