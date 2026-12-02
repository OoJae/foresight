"""Unit tests for the S0.1 twin. Run: .venv/bin/python -m unittest discover -s tests (from research/)."""
from __future__ import annotations

import math
import os
import sys
import unittest

import numpy as np

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

import model as M  # noqa: E402
from chain import BlockClock, dec_aggregate3, enc_aggregate3, pad32  # noqa: E402
from mine_bank import onsets  # noqa: E402
from tape import apply_event  # noqa: E402
import vault_sim as V  # noqa: E402


class TestRtanh(unittest.TestCase):
    def test_rtanh_bounded_monotone_and_close_to_tanh(self):
        p = np.linspace(-5, 5, 20001)
        r = M.rtanh(p)
        self.assertTrue(np.all(np.abs(r) <= 1.0))
        self.assertTrue(np.all(np.diff(r) >= -1e-15))
        self.assertLess(np.max(np.abs(r - np.tanh(p))), 0.0236)

    def test_rtanh_slope_at_most_one(self):
        p = np.linspace(-3, 3, 60001)
        slope = np.diff(M.rtanh(p)) / np.diff(p)
        self.assertLessEqual(slope.max(), 1.0 + 1e-9)


class TestReservoir(unittest.TestCase):
    def setUp(self):
        self.res = M.Reservoir.from_seed(M.PROVISIONAL_SEED)

    def test_row_sums_bounded_by_point_nine(self):
        self.assertLessEqual(np.abs(self.res.W).sum(1).max(), 0.9 + 1e-12)
        self.assertTrue(np.all(np.isin(self.res.bias, M.BIAS_LEVELS)))

    def test_derivation_equals_the_deployed_brain(self):
        """Review finding: the research reservoir must be the one the chain instantiates. test/vectors/brain/
        reservoir.json is written by twin/vectors.ts (deriveReservoir), which is checked bit for bit against
        ReferenceBrain and ForesightBrain (test/brain/Differential.t.sol, test/ts/brain.test.ts)."""
        import json
        path = os.path.join(os.path.dirname(__file__), "..", "..", "test", "vectors", "brain", "reservoir.json")
        with open(path) as fh:
            v = json.load(fh)
        r = M.Reservoir.from_seed(v["seed"])
        self.assertEqual(r.cols.reshape(-1).tolist(), v["cols"])
        self.assertEqual((r.signs.reshape(-1) < 0).tolist(), v["negative"])
        self.assertEqual(r.in_cols.reshape(-1).tolist(), v["inputs"])
        self.assertEqual((r.in_signs.reshape(-1) < 0).tolist(), v["inputNegative"])
        self.assertEqual([int(round(x * 10)) for x in r.bias], [int(b) for b in v["bias"]])
        # Every row has K distinct recurrent columns and K_IN distinct input lanes (no collisions adding up).
        for row in range(M.N_RES):
            self.assertEqual(len(set(r.cols[row])), M.K_REC)
            self.assertEqual(len(set(r.in_cols[row])), M.K_IN)

    def test_derivation_is_deterministic(self):
        r2 = M.Reservoir.from_seed(M.PROVISIONAL_SEED)
        self.assertTrue(np.array_equal(self.res.W, r2.W) and np.array_equal(self.res.Win, r2.Win))

    def test_leaky_update_is_a_contraction(self):
        rng = np.random.default_rng(0)
        for s in (1, 2):
            leak = 2.0**-s
            for _ in range(200):
                a, b = rng.uniform(-1, 1, 32), rng.uniform(-1, 1, 32)
                e = rng.uniform(-4, 4, 8)
                fa = a + (M.rtanh(self.res.W @ a + self.res.Win @ e + self.res.bias) - a) * leak
                fb = b + (M.rtanh(self.res.W @ b + self.res.Win @ e + self.res.bias) - b) * leak
                self.assertLessEqual(np.abs(fa - fb).max(), (1 - leak + leak * 0.9) * np.abs(a - b).max() + 1e-12)


class TestFeaturesMatchTheChain(unittest.TestCase):
    """Review findings: f5/f6 normalisation and the Aave merge order must be the chain's (Mirror.onMorpho)."""

    @staticmethod
    def _tick(events, aave, truth):
        from tape import Tick
        return Tick(1, 80, events, aave, truth, 0.0)

    def test_f6_is_each_events_assets_over_the_supply_just_before_it(self):
        from tape import Ev
        E = 10**18
        # One withdrawal of half the supply: on chain frac = -0.5 (prior supply 100), not -1.0 (close supply 50).
        ev = Ev(10, 1, 0, "0xa", 0, "W", 50 * E, 100 * E, 40 * E, 50 * E, 40 * E)
        tf = M.features("t", ["m"], [self._tick([ev], [], [(50 * E, 40 * E)])], [0.4], 0.0)
        self.assertAlmostEqual(tf.f[0, 0, 5], 16 * 0.25 * -0.5)
        # Two borrows of 10 each: 10/100 + 10/100, each over the supply before it (supply unchanged by borrows).
        b1 = Ev(10, 1, 0, "0xa", 0, "B", 10 * E, 100 * E, 40 * E, 100 * E, 50 * E)
        b2 = Ev(11, 2, 0, "0xb", 0, "B", 10 * E, 100 * E, 50 * E, 100 * E, 60 * E)
        tf = M.features("t", ["m"], [self._tick([b1, b2], [], [(100 * E, 60 * E)])], [0.4], 0.0)
        self.assertAlmostEqual(tf.f[0, 0, 4], 16 * 0.25 * 0.2)

    def test_aave_update_later_in_the_same_block_is_not_seen_by_an_earlier_event(self):
        from tape import Ev
        E = 10**18
        ev = Ev(10, 7, 3, "0xa", 0, "S", E, 100 * E, 40 * E, 101 * E, 40 * E)
        # Same timestamp and block, but the Aave log comes after the Morpho log (logIndex 9 > 3).
        later = (10, 0.95, 7, 9)
        tf = M.features("t", ["m"], [self._tick([ev], [later], [(101 * E, 40 * E)])], [0.4], 0.5)
        self.assertEqual(tf.events[0][0][1]["ua"], 0.5, "no look-ahead")
        self.assertEqual(tf.ua[0], 0.95, "the tick close sees it")
        earlier = (10, 0.95, 7, 1)
        tf = M.features("t", ["m"], [self._tick([ev], [earlier], [(101 * E, 40 * E)])], [0.4], 0.5)
        self.assertEqual(tf.events[0][0][1]["ua"], 0.95)


class TestFixedPoint(unittest.TestCase):
    def test_round_half_even_shift(self):
        self.assertEqual(M.rhe_shift(3, 1), 2)  # 1.5 -> 2
        self.assertEqual(M.rhe_shift(5, 1), 2)  # 2.5 -> 2
        self.assertEqual(M.rhe_shift(-3, 1), -2)  # -1.5 -> -2
        self.assertEqual(M.rhe_shift(-5, 1), -2)  # -2.5 -> -2
        self.assertEqual(M.rhe_shift(7, 2), 2)  # 1.75 -> 2
        self.assertEqual(M.rhe_div(5, 2), 2)
        self.assertEqual(M.rhe_div(-5, 2), -2)
        self.assertEqual(M.rhe_div(7, 2), 4)

    def test_fixed_step_tracks_float_step(self):
        res = M.Reservoir.from_seed(M.PROVISIONAL_SEED)
        fb = M.FixedBrain(res)
        rng = np.random.default_rng(1)
        x = np.zeros(32)
        xq = [0] * 32
        for _ in range(500):
            e = np.round(rng.uniform(-4, 4, 8) * 4096) / 4096
            x = x + (M.rtanh(res.W @ x + res.Win @ e + res.bias) - x) * 0.5
            xq = fb.step(xq, [int(v * 4096) for v in e], 1)
        self.assertLess(np.abs(x - np.array(xq) / 16384).max(), 2e-3)

    def test_fixed_rtanh_saturates_and_is_odd(self):
        self.assertEqual(M.FixedBrain.rtanh_q14(3 * 16384), 16384)
        self.assertEqual(M.FixedBrain.rtanh_q14(-3 * 16384), -16384)
        for p in (1, 100, 5000, 30000, 49151):
            self.assertEqual(M.FixedBrain.rtanh_q14(-p), -M.FixedBrain.rtanh_q14(p))

    def test_fixed_update_matches_float_nlms(self):
        rng = np.random.default_rng(2)
        x = rng.uniform(-1, 1, 32)
        f = rng.uniform(-3, 3, 10)
        w = rng.uniform(-0.5, 0.5, 43)
        z = np.concatenate([x, f, [1.0]])
        xq = [int(round(v * 16384)) for v in x]
        fq = [int(round(v * 4096)) for v in f]
        zq = np.concatenate([np.array(xq) / 16384, np.array(fq) / 4096, [1.0]])
        wq = M.weights_q24(w)
        qf = float(np.array(wq) / 2**24 @ zq)
        self.assertLess(abs(M.FixedBrain.predict(wq, xq, fq) / 2**24 - qf), 1e-6)
        for y in (qf - 0.05, qf + 0.05):
            w_new = M.nlms(np.array(wq) / 2**24, zq, y, 0.02, False)
            wq_new = M.FixedBrain.update(wq, xq, fq, int(y * 2**24), M.FixedBrain.predict(wq, xq, fq), round(0.02 * 2**24), False)
            self.assertLess(np.abs(np.array(wq_new) / 2**24 - w_new).max(), 1e-6)

    def test_bias_lane_frozen_when_flagged(self):
        wq = [0] * 43
        out = M.FixedBrain.update(wq, [1000] * 32, [500] * 10, 0, 2**24, round(0.04 * 2**24), True)
        self.assertEqual(out[-1], 0)
        self.assertNotEqual(out[0], 0)

    def test_weights_clip_at_eight(self):
        wq = [M.W_MAX] * 43
        out = M.FixedBrain.update(wq, [16384] * 32, [4096] * 10, 2**25, 0, round(0.04 * 2**24), False)
        self.assertTrue(all(v <= M.W_MAX for v in out))
        self.assertEqual(len(M.pack_lanes(M.weights_q24(np.full(43, -8.0)), 32, 6)), 6)


class TestHeads(unittest.TestCase):
    def test_nlms_moves_prediction_by_eta_tau(self):
        z = np.array([0.3, -0.2, 1.0])
        w = np.zeros(3)
        eta = 0.02
        w2 = M.nlms(w, z, y=1.0, eta=eta, freeze_bias=False)  # a miss: y > q
        dq = w2 @ z - w @ z
        self.assertAlmostEqual(dq, eta * 0.9 * (z @ z) / (M.EPS + z @ z), places=12)

    def test_persistence_init_is_u_plus_two_pp(self):
        sc = M.FeatureScaler(np.array([1.6] + [0.0] * 9), np.array([0.5] + [1.0] * 9))
        w = M.persistence_init(sc, 32)
        for u in (0.3, 0.9, 0.999):
            f = np.zeros(10)
            f[0] = 4 * u - 2
            z = np.concatenate([np.zeros(32), sc(f), [1.0]])
            self.assertAlmostEqual(w @ z, u + 0.02, places=12)

    def test_labels_are_forward_path_max(self):
        uh = np.array([[0.1], [0.5], [0.3], [0.9], [0.2]])
        y = M.labels(uh, 2)
        self.assertEqual(y[0, 0], 0.5)
        self.assertEqual(y[1, 0], 0.9)
        self.assertEqual(y[2, 0], 0.9)
        self.assertTrue(np.isnan(y[3, 0]) and np.isnan(y[4, 0]))

    def test_aci_raises_theta_after_misses_and_clamps(self):
        q = np.zeros((50, 1))
        y = np.ones((50, 1))
        qs, th, hits = M.aci(q, y, 1, 0.05)
        self.assertAlmostEqual(th[0], M.THETA_HI)
        self.assertGreater(hits, 0)
        self.assertTrue(np.all(np.diff(qs[:, 0]) >= 0))

    def test_pinball(self):
        self.assertAlmostEqual(float(M.pinball(1.0, 0.5)), 0.45)
        self.assertAlmostEqual(float(M.pinball(0.5, 1.0)), 0.05)


class TestEProcess(unittest.TestCase):
    def test_no_growth_under_null(self):
        rng = np.random.default_rng(5)
        reach = 0
        for _ in range(100):
            d = np.clip(rng.normal(-0.0001, 0.01, 3000), -0.9, 0.9)
            ep = M.ons_lanes(d, 12)
            reach += ep["logE_min_path"].max() >= math.log(10)
        self.assertLessEqual(reach, 10)  # Ville: P <= 0.1 (here far smaller)

    def test_grows_under_strong_edge_and_factor_bounded(self):
        d = np.full(4000, 0.05)
        ep = M.ons_lanes(d, 8)
        self.assertGreater(ep["logE_end"].min(), math.log(10))
        self.assertTrue(np.all(ep["lam_end"] <= 0.5))
        self.assertGreaterEqual(1 + 0.5 * -0.9, 0.55)


class TestData(unittest.TestCase):
    def test_mirror_rules(self):
        st = {"tsa": 100, "tss": 1000, "tba": 50, "tbs": 500, "lastUpdate": 0}
        apply_event(st, "S", [10, 100])
        apply_event(st, "W", [0, 5, 50])
        apply_event(st, "B", [0, 20, 200])
        apply_event(st, "R", [100, 10])
        self.assertEqual((st["tsa"], st["tba"]), (105, 0))  # repay floors at zero
        apply_event(st, "A", [0, 3, 7], ts=42)
        self.assertEqual((st["tsa"], st["tba"], st["tss"], st["lastUpdate"]), (108, 3, 1057, 42))
        apply_event(st, "L", [1, 1, 9, 2, 2])
        self.assertEqual((st["tsa"], st["tba"]), (106, 0))

    def test_aggregate3_roundtrip(self):
        cd = enc_aggregate3([("0x" + "11" * 20, "0x5c60e39a" + pad32("0x1234"))])
        self.assertTrue(cd.startswith("0x82ad56cb"))
        # return payload: one (true, 0x..32 bytes) tuple
        ret = "0x" + pad32("0x20") + pad32("0x1") + pad32("0x20") + pad32("0x1") + pad32("0x40") + pad32("0x20") + pad32("0xabc")
        self.assertEqual(dec_aggregate3(ret), [(True, "0x" + pad32("0xabc"))])

    def test_onset_rule(self):
        h = 3600
        s = [(0, 0.90), (int(3.5 * h), 0.96), (4 * h, 0.995), (5 * h, 0.90), (5 * h + 60, 0.995), (9 * h, 0.80), (12.5 * h, 0.991)]
        self.assertEqual(onsets(s, 0, 10**9), [4 * h, int(12.5 * h)])

    def test_block_clock_clean_and_missed_slots(self):
        ts = {b: 1000 + 12 * (b - 100) + (12 if b >= 110 else 0) for b in range(100, 130)}  # slot missed after 109

        class FakeRpc:
            def call_many(self, calls):
                return [hex(ts[int(c[1][1], 16)]) for c in calls]

        clk = BlockClock(FakeRpc())
        clk.add([(100, ts[100]), (120, ts[120])])
        got = clk.resolve([1000, 1011, 1012, 1000 + 12 * 9 + 11, 1000 + 12 * 10 + 5, ts[115]], 100, 129)
        self.assertEqual(got, [100, 100, 101, 109, 109, 115])


class TestScaledEProcess(unittest.TestCase):
    def test_scaled_variant_keeps_size_under_conditional_null(self):
        """Delta_t / c_t with a predictable c_t: under E[Delta | past] = 0 the lanes must not reach 10 often."""
        rng = np.random.default_rng(13)
        reach = 0
        for _ in range(200):
            c = rng.uniform(0.001, 0.05, 2000)  # predictable bound
            d = c * rng.uniform(-1, 1, 2000)  # conditional mean 0, |d| <= c
            ep = M.ons_lanes(d / c, 12)
            reach += ep["logE_min_path"].max() >= math.log(10)
        self.assertLessEqual(reach / 200, 0.10)


class TestVaultSim(unittest.TestCase):
    def test_trim_never_allocates_more_than_bot(self):
        rng = np.random.default_rng(9)
        for _ in range(300):
            M_ = 3
            tsa = rng.uniform(100, 1000, M_)
            tba = tsa * rng.uniform(0.5, 1.0, M_)
            a = rng.uniform(0, 10, M_)
            idle = rng.uniform(0, 5)
            TA = a.sum() + idle
            free = tsa - tba
            bd, ba = V.equalize(tsa, tba, a, idle, TA)
            q = rng.uniform(0.5, 1.0, M_)
            d, al = V.foresight(bd, ba, q, a, idle, TA, tsa, free, 2, 0.15, False)
            self.assertTrue(np.all(al <= ba + 1e-12))
            self.assertTrue(np.all(d <= np.minimum(a, free * 0.95) + 1e-9))


if __name__ == "__main__":
    unittest.main()
