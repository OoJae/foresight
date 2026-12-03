"""parity.py (D-9) on synthetic data: the fixed-point primitives of spec 3.4, the chain ACI step sizes, and the build plan
P6 test that the parity loop reproduces S0.1c's HALLA exactly with clamping and rounding off (here against S0.1c's own
predictors.run_tape on synthetic tapes; on the real twin in test_v12_seen.py)."""
import copy
import math
import os
import sys
import unittest
from types import SimpleNamespace as NS

import numpy as np

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))
import v12_common as VC  # noqa: E402,F401  (research/ and research/ensemble on sys.path)
import parity as PA  # noqa: E402


class Primitives(unittest.TestCase):
    def test_rshift_ties_to_even(self):
        for v, s, want in ((3, 1, 2), (5, 1, 2), (7, 1, 4), (-3, 1, -2), (-5, 1, -2), (-7, 1, -4), (1, 2, 0), (2, 2, 0),
                           (6, 2, 2), (10, 2, 2), (0, 9, 0)):
            self.assertEqual(PA.rshift_he(v, s), want, (v, s))
        rng = np.random.default_rng(1)
        v = rng.integers(-10**12, 10**12, 5000)
        for s in (1, 9, 24):
            np.testing.assert_array_equal(PA.rshift_he_np(v, s), [PA.rshift_he(int(x), s) for x in v])

    def test_udiv_ties_to_even(self):
        self.assertEqual([PA.udiv_he(5, 2), PA.udiv_he(7, 2), PA.udiv_he(9, 4), PA.udiv_he(10, 4)], [2, 4, 2, 2])
        rng = np.random.default_rng(2)
        n, d = rng.integers(0, 10**12, 5000), rng.integers(1, 10**6, 5000)
        np.testing.assert_array_equal(PA.udiv_he_np(n, d), [PA.udiv_he(int(a), int(b)) for a, b in zip(n, d)])

    def test_exp_neg(self):
        self.assertEqual(PA.exp_neg_q24(0), PA.Q24)
        self.assertEqual(PA.exp_neg_q24(17 * PA.Q24), 0)
        self.assertGreater(PA.exp_neg_q24(17 * PA.Q24 - 1), -1)
        rng = np.random.default_rng(3)
        xs = np.sort(np.concatenate([rng.integers(0, 17 * PA.Q24, 3000), PA.LN2_Q24 * np.arange(1, 17),
                                     PA.LN2_Q24 * np.arange(1, 17) - 1]))
        prev = None
        for x in xs:
            got = PA.exp_neg_q24(int(x))
            ref = math.exp(-int(x) / PA.Q24) * PA.Q24
            self.assertLessEqual(abs(got - ref), 1.0, int(x))
            if prev is not None:
                self.assertLessEqual(got, prev)
            prev = got
        self.assertEqual(PA.cache_weight(0), 32768)

    def test_q15_clamped_and_loss10(self):
        np.testing.assert_array_equal(PA.q15_clamped_np([-5, 0, 256, 257, PA.Q24, PA.Q24 + 9]), [0, 0, 0, 1, 32768, 32768])
        np.testing.assert_array_equal(PA.loss10_np([100, 100], [90, 110]), [90, 10])

    def test_spec_q24_values_from_choice(self):
        import json

        with open(os.path.join(VC.ENSEMBLE, "train_choice.json")) as f:
            ch = json.load(f)
        qp = PA.q24_params(ch["chosen"])
        self.assertEqual(qp["beta"], 207_126)
        self.assertEqual(qp["gamma_ens"], 131)
        self.assertEqual(qp["gamma_cp"], (4_194, 8_389, 16_777))
        self.assertEqual((qp["gamma_net"], qp["gamma_lin"], qp["eta"], qp["alpha"]), (1_049, 1_049, 10_486, 0))

    def test_model_constants(self):
        import model as Mdl

        self.assertEqual((Mdl.THETA_LO, Mdl.THETA_HI, Mdl.TAU), (PA.THETA_LO, PA.THETA_HI, PA.TAU))
        self.assertEqual(PA.to_q24(-0.2), PA.THETA_LO_Q24)
        self.assertEqual(PA.to_q24(0.3), PA.THETA_HI_Q24)
        self.assertEqual(PA.to_q24(0.1), PA.TENTH_Q24)

    def test_aci_q24_step_sizes(self):
        # gamma_E = 131: a miss moves theta by +118 Q24 ulps, a cover by -13 (spec 3.5)
        y = np.array([[0.9], [0.1]] + [[np.nan]] * 8)
        qr = np.full((10, 1), PA.Q24 // 2, np.int64)
        yq, yok = PA.labels_q15(y)
        _, th, _ = PA.aci_q24(qr, yq, yok, np.zeros(1, np.int64), 131, h=1)
        self.assertEqual(int(th[0]), 118 - 13)


def synth_ctx(K=300, M=3, seed=0, ids=None):
    import model as Mdl

    rng = np.random.default_rng(seed)
    u = np.clip(0.8 + np.cumsum(rng.normal(0, 0.01, (K, M)), 0), 0.3, 0.999)
    uh = np.clip(u + np.abs(rng.normal(0, 0.005, (K, M))), 0, 1)
    fs = np.clip(rng.normal(0, 1, (K, M, 10)), -8, 8)
    fs[..., 0] = (u - 0.5) / 0.3
    X = np.tanh(rng.normal(0, 0.5, (K, M, 32)))
    return NS(fs=fs, X=X, y=Mdl.labels(uh, 8), u=u, ids=ids or [f"m{seed}_{i}" for i in range(M)], t=np.arange(K) * 80.0)


class OffModeEqualsS01c(unittest.TestCase):
    """With clamping and rounding off, parity.run_tape gives S0.1c's predictors.run_tape bit for bit, state carried."""

    def test_two_tapes_with_freeze(self):
        import model as Mdl
        import predictors as P

        cfg = P.Cfg((0.004, 0.008, 0.016), 0.0, (0.002, 0.003), (0.002, 0.003), (30.0, 0.0), (1 / 3, 0.0),
                    (0.05, 0.0, 0.002))
        scaler = Mdl.FeatureScaler(np.full(10, 0.5), np.full(10, 0.3))
        a, b = synth_ctx(seed=1, ids=["x", "y", "z"]), synth_ctx(seed=2, ids=["y", "z", "w"])
        a.u[100:140, 0] = 1.2  # experts above 1: the unclamped mix differs from the clamped one
        ref = P.init_state(cfg, scaler)
        r1 = P.run_tape(a, ref)
        P.freeze(ref)
        r2 = P.run_tape(b, ref)
        st = PA.new_state(P.init_state(cfg, scaler).w["esn"], P.init_state(cfg, scaler).w["lin"], "off")
        par = {"eta": cfg.esn[0], "eta_lin": cfg.lin[0], "gamma_cp": cfg.cp_gammas, "gamma_net": cfg.esn[1],
               "gamma_lin": cfg.lin[1], "beta": cfg.halla[0], "gamma_ens": cfg.halla[2], "theta0_cp": 0.0}
        g1 = PA.run_tape(a, st, par, P, P.design)
        PA.freeze(st)
        g2 = PA.run_tape(b, st, par, P, P.design)
        for ref_fc, got in ((r1, g1), (r2, g2)):
            for p in PA.PREDS + ("P_halla", "halla_raw"):
                if p in ref_fc:
                    np.testing.assert_array_equal(got[p], ref_fc[p], p)
        self.assertIn("esn_frz", g2)
        # the clamp mode differs exactly where an expert left [0, 1]
        st2 = PA.new_state(P.init_state(cfg, scaler).w["esn"], P.init_state(cfg, scaler).w["lin"], "clamp")
        c1 = PA.run_tape(a, st2, par, P, P.design)
        self.assertGreater(np.max(np.abs(c1["halla"] - g1["halla"])), 0)
        np.testing.assert_array_equal(c1["cp1"], g1["cp1"])

    def test_aci_float_is_model_aci(self):
        import model as Mdl

        c = synth_ctx(seed=4)
        th0 = np.array([0.01, -0.19, 0.29])
        q1, t1, h1 = PA.aci_float(c.u, c.y, th0, 0.02)
        q2, t2, h2 = Mdl.aci(c.u, c.y, 8, 0.02, th0)
        np.testing.assert_array_equal(q1, q2)
        np.testing.assert_array_equal(t1, t2)
        self.assertEqual(h1, h2)


class ChainMode(unittest.TestCase):
    def test_hedge_invariants_and_closeness(self):
        rng = np.random.default_rng(7)
        K, M = 400, 3
        c = synth_ctx(K, M, seed=5)
        Qf = np.clip(np.stack([c.u + 0.02 + 0.03 * rng.random((K, M)) for _ in range(5)]), 0, 1)
        bf, bc = PA.new_hbook("off"), PA.new_hbook("chain")
        rf = PA.halla_tape(Qf, c.y, c.ids, bf, 207_126 / PA.Q24, 131 / PA.Q24, "off")
        Qq = np.stack([PA.q15_clamped_np(PA.to_q24(q)) for q in Qf])
        rc = PA.halla_tape(Qq, c.y, c.ids, bc, 207_126, 131, "chain")
        for mid in c.ids:
            self.assertEqual(max(bc["v"][mid]), 0)
            self.assertEqual(max(bc["m"][mid]), 32768)
            self.assertTrue(all(0 <= m <= 32768 for m in bc["m"][mid]))
        self.assertTrue(np.all((rc["q"] >= 0) & (rc["q"] <= 32768)))
        # on [0, 1] experts, chain and float agree within a few Q15 ulps
        d = np.abs(rc["q"] / PA.Q15 - np.clip(rf["q"], 0, 1))
        self.assertLess(float(d.max()), 8 / PA.Q15)

    def test_equal_losses_keep_weights(self):
        K, M = 40, 2
        Q = np.full((5, K, M), 16384, np.int64)
        y = np.full((K, M), 0.7)
        b = PA.new_hbook("chain")
        PA.halla_tape(Q, y, ["a", "b"], b, 207_126, 131, "chain")
        self.assertEqual(b["v"]["a"], [0] * 5)
        self.assertEqual(b["m"]["a"], [32768] * 5)

    def test_change_ticks(self):
        self.assertEqual(PA.change_ticks([False, True, True, False, True]), [1, 3, 4])
        self.assertEqual(PA.change_ticks([True, False]), [0, 1])

    def test_mix_only_carries_state_like_the_chain(self):
        c1, c2, c3 = (synth_ctx(M=1, seed=s, ids=["a"]) for s in (8, 9, 10))
        fc = {s: {e: np.clip(c.u + 0.01 * i, 0, 1) for i, e in enumerate(PA.EXPERTS)} for s, c in
              (("train", c1), ("hold", c2), ("kelp", c3))}
        qp = {"beta": 207_126, "gamma_ens": 131}
        out = PA.mix_only(fc, {"train": c1, "hold": c2, "kelp": c3}, qp)
        b = PA.new_hbook("chain")
        Qq = np.stack([PA.q15_clamped_np(PA.to_q24(fc["train"][e])) for e in PA.EXPERTS])
        PA.halla_tape(Qq, c1.y, ["a"], b, 207_126, 131, "chain")
        Qk = np.stack([PA.q15_clamped_np(PA.to_q24(fc["kelp"][e])) for e in PA.EXPERTS])
        rk = PA.halla_tape(Qk, c3.y, ["a"], copy.deepcopy(b), 207_126, 131, "chain")
        np.testing.assert_array_equal(out["kelp"]["halla"], rk["q"] / PA.Q15)


if __name__ == "__main__":
    unittest.main()


class PosthocGrid(unittest.TestCase):
    def test_grid_scoring(self):
        import parity_posthoc as PH

        q = np.array([[0.5, 1.2, -0.1, 0.30001]])
        np.testing.assert_array_equal(PH.to_grid(q), [[16384, 32768, 0, int(PA.q15_clamped_np(PA.to_q24(0.30001)))]])
        on_grid = np.array([[100, 2000, 32768]]) / PA.Q15
        np.testing.assert_array_equal(PH.to_grid(on_grid), [[100, 2000, 32768]])  # exact for committed values
        y = np.array([[0.5, 1.0, np.nan]])
        qq = np.array([[0.5 - 1 / PA.Q15, 1.0, 0.2]])
        L, cov, n = PH.grid_score(y, qq)
        self.assertEqual(n, 2)
        self.assertEqual(cov, 0.5)  # 0.5 > 0.5 - 1 ulp: a miss; 1.0 <= 1.0: covered
        self.assertAlmostEqual(L, 0.9 / PA.Q15)

    def test_locked_split(self):
        import parity_posthoc as PH

        y = np.array([[1.0, 0.5], [1.0, np.nan]])
        q = np.array([[0.999, 0.6], [1.0, 0.1]])
        r = PH.locked_split(y, q)
        self.assertEqual((r["labels_at_100pct"], r["labels_other"], r["cov_at_100pct"], r["cov_other"]), (2, 1, 0.5, 1.0))
