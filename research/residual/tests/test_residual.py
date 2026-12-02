"""Unit tests for the S0.1b predictors. Run from research/:

    .venv/bin/python -m unittest discover -s residual/tests

They use a 900-tick slice of july-train (the tape's own cache or tape/raw) and synthetic data only.
"""
from __future__ import annotations

import copy
import os
import sys
import unittest
from dataclasses import replace

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.abspath(os.path.join(HERE, "..")))

import common as C  # noqa: E402
from model import Q24, labels  # noqa: E402
from predictors import HedgeBook, Spec, hedge_run, nlms_run, run_variant  # noqa: E402

E = C.E
K_SLICE = 900

SPECS = [
    Spec("D0E", eta=0.005, feat="core", gamma=0.0005),
    Spec("D0L", eta=0.005, feat="full", gamma=0.001),
    Spec("R1", eta=0.0025, feat="full", gamma=None),
    Spec("R1", eta=0.0025, feat="core", gamma=0.001),
    Spec("R2", eta=0.0025, feat="full", gamma=0.0005),
    Spec("S1", eta=0.005, feat="core", res=True, gamma=0.0005),
    Spec("S1", eta=0.005, feat="full", res=False, gamma=0.001),
]
H1S = [Spec("H1", beta=30, alpha=0.01, scope="market", gamma=None), Spec("H1", beta=100, alpha=0.0, scope="pooled", gamma=0.001)]


def _slice_tf(tf, K):
    return replace(tf, t=tf.t[:K], u=tf.u[:K], uh=tf.uh[:K], tsa=tf.tsa[:K], tba=tf.tba[:K], ua=tf.ua[:K], f=tf.f[:K],
                   events=tf.events[:K])


class _Data:
    def __init__(self, ctx, scaler, res):
        self.sets = {"train": [ctx]}
        self.scaler, self.res = scaler, res


def build(perturb_after: int | None = None, seed: int = 0):
    """A one-tape data object on the first K_SLICE ticks of july-train. With perturb_after = t, every input and every
    label that is not yet known at tick t is replaced by noise: uHist, u, features and reservoir states after t."""
    scaler = C.FeatureScaler.fit([E.tape_features("july-train").f])
    res = C.Reservoir.from_seed(C.Mdl.PROVISIONAL_SEED)
    tf = _slice_tf(E.tape_features("july-train"), K_SLICE)
    X = C.Mdl.run_reservoir(tf, res, scaler, C.LEAK)
    if perturb_after is not None:
        rng = np.random.default_rng(seed)
        t = perturb_after
        tf = copy.deepcopy(tf)
        tf.uh[t + 1:] = rng.uniform(0.5, 1.0, tf.uh[t + 1:].shape)
        tf.u[t + 1:] = rng.uniform(0.5, 1.0, tf.u[t + 1:].shape)
        tf.f[t + 1:] = rng.normal(0, 1, tf.f[t + 1:].shape)
        X = X.copy()
        X[t + 1:] = rng.uniform(-1, 1, X[t + 1:].shape)
    ctx = C.Ctx(tf, labels(tf.uh, C.H), scaler(tf.f), X)
    C.run_cp({"train": [ctx]})
    return _Data(ctx, scaler, res)


def forecasts(spec: Spec, data) -> np.ndarray:
    ex = None
    if spec.family == "H1":
        ex = {"esn": run_variant(Spec("D0E", eta=0.005, feat="core", gamma=0.0005), data),
              "lin": run_variant(Spec("D0L", eta=0.005, feat="core", gamma=0.0005), data)}
    return run_variant(spec, data, ("train",), ex)["train"]["q"][0]


class TestNoLookAhead(unittest.TestCase):
    """The forecast committed at tick t must not change when anything after t (labels maturing later, future inputs)
    is altered."""

    @classmethod
    def setUpClass(cls):
        cls.base = build()

    def test_labels_after_t_do_not_move_forecasts_up_to_t(self):
        for t in (40, 333, 700):
            pert = build(perturb_after=t, seed=t)
            # the perturbation really changes later labels and later CP*
            self.assertFalse(np.allclose(np.nan_to_num(pert.sets["train"][0].y), np.nan_to_num(self.base.sets["train"][0].y)))
            np.testing.assert_array_equal(pert.sets["train"][0].cp[: t + 1], self.base.sets["train"][0].cp[: t + 1])
            for s in SPECS + H1S:
                with self.subTest(spec=s.name, t=t):
                    qa, qb = forecasts(s, self.base), forecasts(s, pert)
                    np.testing.assert_array_equal(qa[: t + 1], qb[: t + 1])
                    self.assertFalse(np.array_equal(qa[t + 1:], qb[t + 1:]))

    def test_nothing_is_learned_before_the_first_label_matures(self):
        """Test-then-train: the first H + 1 forecasts use the initial state (the first label matures at tick H)."""
        c = self.base.sets["train"][0]
        for s in (Spec("R1", eta=0.0025, feat="full"), Spec("R2", eta=0.0025, feat="core")):
            q = forecasts(s, self.base)
            np.testing.assert_allclose(q[: C.H + 1], c.cp[: C.H + 1], atol=0, rtol=0)
            self.assertFalse(np.allclose(q[C.H + 2:], c.cp[C.H + 2:]))


class TestFallbackToCP(unittest.TestCase):
    def test_residual_with_zero_step_is_cp_exactly(self):
        d = build()
        c = d.sets["train"][0]
        for fam in ("R1", "R2"):
            q = forecasts(Spec(fam, eta=0.0, feat="full", gamma=None), d)
            np.testing.assert_array_equal(q, c.cp)

    def test_stacked_init_is_cp(self):
        d = build()
        c = d.sets["train"][0]
        for res in (True, False):
            q = forecasts(Spec("S1", eta=0.0, feat="core", res=res, gamma=None), d)
            np.testing.assert_allclose(q, c.cp, atol=1e-12)


class TestS01Reproduction(unittest.TestCase):
    def test_d0_full_is_the_s01_head(self):
        """D0-ESN with the S0.1 hyperparameters runs the S0.1 code path bit for bit (experiments.run_head + ACI)."""
        d = build()
        c = d.sets["train"][0]
        Z, F = E.design(c.tf, c.X, d.scaler)
        y = c.y
        qr, _ = E.run_head([Z], [y], C.H, C.Mdl.persistence_init(d.scaler, C.Mdl.N_RES), 0.01, freeze_from=1)
        ref = E.ThetaBook().run(c.tf.ids, qr[0], y, C.H, 0.001)
        np.testing.assert_array_equal(forecasts(Spec("D0E", eta=0.01, feat="full", gamma=0.001), d), ref)
        qr, _ = E.run_head([F], [y], C.H, C.Mdl.persistence_init(d.scaler, 0), 0.005, freeze_from=1)
        ref = E.ThetaBook().run(c.tf.ids, qr[0], y, C.H, 0.001)
        np.testing.assert_array_equal(forecasts(Spec("D0L", eta=0.005, feat="full", gamma=0.001), d), ref)


class TestHeadAndHedge(unittest.TestCase):
    def test_nlms_base_shifts_forecast_and_update(self):
        """With a constant base b and a bias-only input, the residual head is the plain head shifted by b."""
        rng = np.random.default_rng(1)
        K, M = 300, 2
        Z = np.ones((K, M, 1))
        y = rng.uniform(0.4, 0.6, (K, M))
        q0, w0 = nlms_run(Z, None, y - 0.3, np.zeros(1), 0.05, False, h=3)
        q1, w1 = nlms_run(Z, np.full((K, M), 0.3), y, np.zeros(1), 0.05, False, h=3)
        np.testing.assert_allclose(q1, q0 + 0.3, atol=1e-12)
        np.testing.assert_allclose(w1, w0, atol=1e-12)

    def test_frozen_bias_lane_stays(self):
        rng = np.random.default_rng(2)
        Z = np.concatenate([rng.normal(size=(200, 3, 4)), np.ones((200, 3, 1))], axis=2)
        y = rng.uniform(0, 1, (200, 3))
        w0 = np.full(5, 0.1)
        _, w = nlms_run(Z, None, y, w0, 0.02, True, h=5)
        self.assertEqual(w[-1], 0.1)
        self.assertFalse(np.allclose(w[:-1], 0.1))

    def test_hedge_with_identical_experts_returns_them(self):
        rng = np.random.default_rng(3)
        q = rng.uniform(0.5, 1, (100, 3))
        y = rng.uniform(0.5, 1, (100, 3))
        Q = np.stack([q, q, q])
        out, _ = hedge_run(Q, y, ["a", "b", "c"], HedgeBook(3, "market"), 100.0, 0.01, h=4)
        np.testing.assert_allclose(out, q, atol=1e-12)

    def test_hedge_moves_to_the_better_expert(self):
        rng = np.random.default_rng(4)
        K = 3000
        y = rng.uniform(0.5, 0.9, (K, 1))
        good = y + 0.001  # covers, tiny loss
        bad = y - 0.2  # misses by 0.2
        Q = np.stack([bad, good, bad])
        book = HedgeBook(3, "market")
        out, P = hedge_run(Q, y, ["m"], book, 100.0, 0.0, h=4)
        self.assertGreater(P[-1, 0, 1], 0.99)
        self.assertAlmostEqual(P[0, 0, 0], 1 / 3)

    def test_fixed_hedge_tracks_float_hedge(self):
        from fixed_residual import hedge_fixed
        rng = np.random.default_rng(5)
        K, M = 400, 3
        y = rng.uniform(0.6, 1.0, (K, M))
        Q = np.stack([y + rng.normal(0, s, (K, M)) for s in (0.01, 0.02, 0.05)])
        Qq = np.round(Q * Q24).astype(np.int64)
        ctx = C.Ctx(None, y, None, None)
        ctx.tf = type("TF", (), {"ids": ["a", "b", "c"]})()
        qx = hedge_fixed([Qq], [ctx], {}, 30, 0.01, "market")[0]
        qf, _ = hedge_run(Qq / Q24, y, ["a", "b", "c"], HedgeBook(3, "market"), 30.0, 0.01)
        self.assertLess(np.abs(qx - qf).max(), 1e-5)


if __name__ == "__main__":
    unittest.main()
