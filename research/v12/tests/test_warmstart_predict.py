"""warmstart_predict.py (DECLARE-6) on synthetic data: the e-process port against EProcess.t.sol's pinned values, the
board's blocks, window, bits and tier rule, the tick numbering, the store-value cap and the comparison."""
import os
import sys
import unittest

import numpy as np

HERE = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, HERE)
import v12_common as VC  # noqa: E402,F401
import warmstart_predict as W  # noqa: E402

TP = {"eOpenQ24": 38630968, "eCloseQ24": 27001888, "dropMaxBps": 1000, "holdTicks": 32, "minLabelsPerH": 100,
      "lossMinQ24": 8389, "covOpenLoQ24": 14428406, "covOpenHiQ24": 15770583, "covCloseLoQ24": 13925089,
      "covCloseHiQ24": 16273900}


class EProcessPort(unittest.TestCase):
    def test_ln1p_matches_the_solidity_reference(self):
        # test/reactive/EProcess.t.sol test_ln1p_matchesHighPrecisionReference: never above, within one ulp
        xs = [-(1 << 47), -126_663_739_519_795, -70_368_744_177_664, -56_294_995_342_131, -28_147_497_671_066,
              -28_147_497_671, -1, 1, 28_147_497_671, 14_073_748_835_533, 28_147_497_671_066, 56_294_995_342_131,
              70_368_744_177_664, 126_663_739_519_795, 1 << 47]
        want = [-11_629_080, -10_030_041, -4_826_505, -3_743_728, -1_767_657, -1678, -1, 0, 1677, 818_563, 1_599_039,
                3_058_848, 3_743_727, 6_233_802, 6_802_575]
        for x, w in zip(xs, want):
            g = W.ln1p_q24(x)
            self.assertLessEqual(g, w)
            self.assertGreaterEqual(g, w - 1)
        self.assertEqual(W.ln1p_q24(0), 0)

    def test_d_is_one(self):
        # EProcess.t.sol test_dIsOne_whenYIsAboveBoth: lambda 0 so ln E stays 0; A = 1 + z^2 with z = d = 1
        logE, lam, A = W.eproc_step((0, 0, W.Q24), 5, 5)
        self.assertEqual(logE, 0)
        self.assertEqual(A, 2 * W.Q24)
        self.assertEqual(lam, W.LAMBDA_MAX_Q24)

    def test_grows_when_better_not_when_worse(self):
        ep, T, e = W.EProcess(), 0, 0
        while (e << 14) < TP["eOpenQ24"] and T < 8 * 200:
            e = ep.step(T % 8, 9000, 18_000)
            T += 1
        self.assertGreaterEqual(e << 14, TP["eOpenQ24"])
        ep = W.EProcess()
        for T in range(8 * 50):
            e = ep.step(T % 8, -9000, 18_000)
        self.assertLessEqual(e, 0)
        self.assertEqual(ep.lanes[3][1], 0)

    def test_den_zero_is_no_bet(self):
        ep = W.EProcess()
        ep.step(0, 9000, 18_000)
        before = (list(ep.lanes), list(ep.shadow))
        self.assertEqual(ep.step(1, 0, 0), ep.emin_q10())
        self.assertEqual((list(ep.lanes), list(ep.shadow)), before)

    def test_matches_a_float_reference(self):
        # the integer lane follows the real-valued ONS recursion closely (an implementation check)
        rng = np.random.default_rng(3)
        lane = (0, 0, W.Q24)
        logE, lam, A = 0.0, 0.0, 1.0
        for _ in range(500):
            den = int(rng.integers(1, 4 * 9 * 32_768))
            num = int(rng.integers(-den // 3, den + 1))
            lane = W.eproc_step(lane, num, den)
            d = max(-1.0, min(1.0, num / den))
            logE += np.log1p(lam * d)
            z = d / (1 + lam * d)
            A += z * z
            lam = min(0.5, max(0.0, lam + W.ONS_C_Q24 / W.Q24 * z / A))
        self.assertAlmostEqual(lane[0] / W.Q24, logE, delta=1e-3)


class BoardRule(unittest.TestCase):
    def test_no_evidence_then_calibrated_then_miscalibrated(self):
        b = W.Board(TP)
        y, q = 1000, 2000  # covered, CP1 loss 1000 >= the floor
        T = 0
        while b.blocks_done < 8 or b.n_labels < 800:  # 8 blocks and minLabelsPerH * H labels
            T += 1
            b.score_tick(T, [(y, q, q)] * 3, None)
            if b.blocks_done < 8 or b.n_labels < 800:
                self.assertEqual((b.tier, b.reason), (W.TIER_CLOSED, W.R_NO_EVIDENCE))
        # coverage 1.0 is above the open band: MISCALIBRATED
        self.assertEqual((b.tier, b.reason), (W.TIER_CLOSED, W.R_MISCALIBRATED))
        # 90% coverage: 58 of 64 covered per block -> 0.906 in the open band
        b = W.Board(TP)
        T, i = 0, 0
        while b.tier == W.TIER_CLOSED and T < 1000:
            T += 1
            labs = []
            for _ in range(3):
                labs.append((3000 if i % 64 < 6 else 1000, 2000, 2000))
                i += 1
            b.score_tick(T, labs, None)
        self.assertEqual((b.tier, b.reason), (W.TIER_CALIBRATED, W.R_OK))
        self.assertEqual(b.changes[0]["tick"], T)
        self.assertEqual(b.first_calibrated, T)

    def test_loss_floor(self):
        b = W.Board(TP)
        for T in range(1, 200):
            b.score_tick(T, [(1000, 1000, 1000)] * 3, None)  # CP1 loss 0: below the floor
        self.assertEqual(b.reason, W.R_NO_EVIDENCE)
        self.assertFalse(b.bits & W.B_LOSS_OK)

    def test_block_closes_mid_tick(self):
        b = W.Board(TP)
        for T in range(1, 22):
            b.score_tick(T, [(1000, 2000, 2000)] * 3, None)  # 63 labels
        self.assertEqual((b.blocks_done, b.blk[3]), (0, 63))
        b.score_tick(22, [(1000, 2000, 2000)] * 3, None)
        self.assertEqual((b.blocks_done, b.blk[3], b.win[3]), (1, 2, 64))

    def test_store_value_cap(self):
        lab = [(W.Q15, 40_000, 40_000), (W.Q15, 40_000, 30_000), (1000, 2000, 1500)]
        a, c = W.Board(TP), W.Board(TP)
        a.score_tick(9, lab, None)
        c.score_tick(9, lab, W.Q15)
        self.assertEqual(a.blk[:3], [40_000 - W.Q15 + 40_000 - W.Q15 + 1000, 40_000 - W.Q15 + 9 * (W.Q15 - 30_000) + 500, 3])
        self.assertEqual(c.blk[:3], [0 + 0 + 1000, 0 + 9 * (W.Q15 - 30_000) + 500, 3])
        # no lane above 2^15: identical
        lab = [(1000, 2000, 1500), (3000, 2000, 2500)]
        a, c = W.Board(TP), W.Board(TP)
        for T in range(1, 400):
            a.score_tick(T, lab, None)
            c.score_tick(T, lab, W.Q15)
        self.assertEqual(a.summary(), c.summary())

    def test_replay_tick_numbering(self):
        K, M = 40, 3
        yq = np.full((K, M), 1000, np.int64)
        ok = np.ones((K, M), bool)
        ok[-W.H:] = False
        q = np.full((K, M), 2000, np.int64)
        s = W.replay_board(TP, yq, ok, q, q, [0, 1, 2], None, K)
        self.assertEqual(s["scoredLabels"], 3 * (K - W.H))  # rows 0..K-1-H, scored at ticks 9..K

    def test_compare(self):
        b = W.Board(TP)
        for T in range(1, 300):
            b.score_tick(T, [(3000 if T % 9 == 0 else 1000, 2000, 2000)] * 3, None)
        s = b.summary()
        r = W.compare(s, dict(s))
        self.assertTrue(r["agree"])
        t = dict(s)
        t["tierChangeTick"] = [x + 1 for x in s["tierChangeTick"]]
        r = W.compare(s, t)
        self.assertFalse(r["tier_changes_equal"])
        self.assertEqual(r["first_disagreement"]["index"], 0)


if __name__ == "__main__":
    unittest.main()
