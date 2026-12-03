"""boot.py on synthetic data: the exact sign test, the joint-market block bootstrap against the red team's procedure
(re-implemented here as the reference), the group bootstraps and the week keys."""
import math
import os
import sys
import unittest

import numpy as np

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))
import boot as B  # noqa: E402


def rt_block_ci(La, Lb, blk, joint, Bn=2000, seed=7):
    """The red team's analysis.py block_ci, verbatim apart from the inputs."""
    K, M = La.shape
    nb = math.ceil(K / blk)
    sa = np.array([[La[i * blk:(i + 1) * blk, m].sum() for m in range(M)] for i in range(nb)])
    sb = np.array([[Lb[i * blk:(i + 1) * blk, m].sum() for m in range(M)] for i in range(nb)])
    rng = np.random.default_rng(seed)
    if joint:
        idx = rng.integers(0, nb, (Bn, nb))
        rs = sa[idx].sum((1, 2)) / sb[idx].sum((1, 2))
    else:
        idx = rng.integers(0, nb, (Bn, nb, M))
        ar = np.arange(M)
        rs = sa[idx, ar].sum((1, 2)) / sb[idx, ar].sum((1, 2))
    lo, hi = np.percentile(rs, [2.5, 97.5])
    return sa.sum() / sb.sum(), lo, hi


def rt_grouped_ci(la, lb, g, Bn=2000, seed=7):
    u = np.unique(g)
    A_ = np.array([la[g == x].sum() for x in u])
    B_ = np.array([lb[g == x].sum() for x in u])
    rng = np.random.default_rng(seed)
    idx = rng.integers(0, len(u), (Bn, len(u)))
    rs = A_[idx].sum(1) / B_[idx].sum(1)
    lo, hi = np.percentile(rs, [2.5, 97.5])
    return A_.sum() / B_.sum(), lo, hi


class SignTest(unittest.TestCase):
    def test_known_values(self):
        # values quoted in spec 11 / PREREG (S0.1c vault sketch): 3 of 8, 6 of 7, 9 of 10
        self.assertAlmostEqual(B.sign_test(3, 8), 2 * 93 / 256, places=12)
        self.assertAlmostEqual(round(B.sign_test(3, 8), 2), 0.73)
        self.assertAlmostEqual(B.sign_test(6, 7), 0.125, places=12)
        self.assertAlmostEqual(round(B.sign_test(9, 10), 3), 0.021)
        self.assertEqual(B.sign_test(0, 0), 1.0)
        self.assertEqual(B.sign_test(2, 4), 1.0)

    def test_symmetric(self):
        for n in range(1, 30):
            for k in range(n + 1):
                self.assertAlmostEqual(B.sign_test(k, n), B.sign_test(n - k, n), places=12)

    def test_paired_sign(self):
        r = B.paired_sign([0, 1, 2, -3, 0, 5])
        self.assertEqual((r["differ"], r["x_more"], r["x_less"]), (4, 3, 1))
        self.assertAlmostEqual(r["p"], B.sign_test(3, 4))


class BlockBootstrap(unittest.TestCase):
    def setUp(self):
        rng = np.random.default_rng(1)
        K, M = 1083, 3
        shock = (np.arange(K) > 330) & (np.arange(K) < 380)
        self.La = rng.gamma(2.0, 1e-3, (K, M)) * (1 + 5 * shock[:, None])
        self.Lb = rng.gamma(2.0, 1e-3, (K, M)) * (1 + 6 * shock[:, None])

    def test_joint_fixed_equals_red_team_procedure(self):
        for blk in (64, 256, 512):
            r = B.joint_block_ci(self.La, self.Lb, blk)
            ref = rt_block_ci(self.La, self.Lb, blk, joint=True)
            self.assertAlmostEqual(r["ratio"], ref[0], places=12)
            self.assertAlmostEqual(r["lo"], ref[1], places=12)
            self.assertAlmostEqual(r["hi"], ref[2], places=12)

    def test_independent_equals_red_team_procedure(self):
        r = B.independent_block_ci(self.La, self.Lb, 64)
        ref = rt_block_ci(self.La, self.Lb, 64, joint=False)
        self.assertAlmostEqual(r["lo"], ref[1], places=12)
        self.assertAlmostEqual(r["hi"], ref[2], places=12)

    def test_equal_losses_degenerate(self):
        for s in ("fixed", "moving"):
            r = B.joint_block_ci(self.La, self.La, 64, scheme=s)
            self.assertEqual((r["ratio"], r["lo"], r["hi"]), (1.0, 1.0, 1.0))

    def test_constant_ratio_degenerate(self):
        r = B.joint_block_ci(self.La, 2 * self.La, 256, scheme="moving")
        self.assertAlmostEqual(r["lo"], 0.5, places=12)
        self.assertAlmostEqual(r["hi"], 0.5, places=12)

    def test_deterministic_seed(self):
        a = B.joint_block_ci(self.La, self.Lb, 256, scheme="moving")
        b = B.joint_block_ci(self.La, self.Lb, 256, scheme="moving")
        self.assertEqual(a, b)

    def test_block_table_robust_flag(self):
        t = B.block_table(self.La, self.La * 1.5)
        self.assertTrue(t["robust"])
        self.assertEqual(t["side"], "below")
        self.assertIn("fixed256", t)
        self.assertIn("moving512", t)


class GroupBootstrap(unittest.TestCase):
    def test_group_equals_red_team_procedure(self):
        rng = np.random.default_rng(2)
        la, lb = rng.gamma(2, 1, 400), rng.gamma(2, 1, 400)
        g = rng.integers(0, 120, 400)
        r = B.group_ci(la, lb, list(g))
        ref = rt_grouped_ci(la, lb, g)
        self.assertAlmostEqual(r["ratio"], ref[0], places=12)
        self.assertAlmostEqual(r["lo"], ref[1], places=12)
        self.assertAlmostEqual(r["hi"], ref[2], places=12)
        self.assertEqual(r["groups"], len(np.unique(g)))

    def test_paired_and_share(self):
        d = np.array([1.0, -2.0, 0.0, 3.0])
        r = B.paired_group_ci(d, [0, 0, 1, 2])
        self.assertEqual(r["diff"], 2.0)
        s = B.share_group_ci([1, 0, 1, 1], [0, 0, 1, 1])
        self.assertEqual(s["mean"], 0.75)
        self.assertLessEqual(s["lo"], s["hi"])

    def test_week_keys(self):
        import datetime as dt
        ts = dt.datetime(2026, 12, 3, 12, tzinfo=dt.timezone.utc).timestamp()
        self.assertEqual(B.week_key_iso(ts), (2026, 49))
        mon = dt.datetime(2026, 11, 30, 0, 0, 1, tzinfo=dt.timezone.utc).timestamp()
        sun = dt.datetime(2026, 11, 29, 23, 59, 59, tzinfo=dt.timezone.utc).timestamp()
        self.assertNotEqual(B.week_key_iso(mon), B.week_key_iso(sun))
        self.assertEqual(B.week_key_epoch(604799), 0)
        self.assertEqual(B.week_key_epoch(604800), 1)

    def test_wilson(self):
        lo, hi = B.wilson(0, 10)
        self.assertAlmostEqual(lo, 0.0, places=12)
        lo, hi = B.wilson(165, 398)
        self.assertLess(lo, 165 / 398)
        self.assertGreater(hi, 165 / 398)


if __name__ == "__main__":
    unittest.main()
