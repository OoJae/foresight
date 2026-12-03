"""parity_d43.py (POST HOC, DECLARE-5) and echain_excl.py on synthetic data: Q.q15Wide, D43 equals the chain mode with D43
off (spec D24, q15Clamped) bit for bit when no lane exceeds [0, 1] after rounding, the generalised loop equals
parity.py's chain mode with q15Clamped, the locked-market case (D24 misses a label at 1, D43 covers it and the store
value is 1), the experts' ACI path under either clamp, the lane-scored stream, and the exclusive-poke count."""
import copy
import os
import sys
import unittest

import numpy as np

HERE = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(__file__))
import v12_common as VC  # noqa: E402,F401  (research/ and research/ensemble on sys.path)
import parity as PA  # noqa: E402
import parity_d43 as PD  # noqa: E402
from test_parity import synth_ctx  # noqa: E402

BETA, GAMMA = 207_126, 131


def cfg_par():
    import predictors as P
    import model as Mdl

    cfg = P.Cfg((0.004, 0.008, 0.016), 0.0, (0.002, 0.003), (0.002, 0.003), (30.0, 0.0), (1 / 3, 0.0),
                (0.05, 0.0, 0.002))
    scaler = Mdl.FeatureScaler(np.full(10, 0.5), np.full(10, 0.3))
    q = lambda x: int(round(x * PA.Q24))  # noqa: E731
    par = {"eta": q(cfg.esn[0]) / PA.Q24, "eta_lin": q(cfg.lin[0]) / PA.Q24,
           "gamma_cp": tuple(q(g) for g in cfg.cp_gammas), "gamma_net": q(cfg.esn[1]), "gamma_lin": q(cfg.lin[1]),
           "beta": q(cfg.halla[0]), "gamma_ens": q(cfg.halla[2]), "theta0_cp": 0}
    return cfg, scaler, par


def run_two(a, b, tape_fn, cfg, scaler):
    import predictors as P

    st = PA.new_state(P.init_state(cfg, scaler).w["esn"], P.init_state(cfg, scaler).w["lin"], "chain")
    r1 = tape_fn(a, st)
    PA.freeze(st)
    r2 = tape_fn(b, st)
    return r1, r2


class Q15Wide(unittest.TestCase):
    def test_boundaries(self):
        Q = PA.Q24
        x = [-5, 0, 256, 257, Q, Q + 256, Q + 257, Q + 768, 65_535 * 512 - 256, 65_535 * 512 - 255, 65_535 * 512,
             65_535 * 512 + 1, 10**12]
        np.testing.assert_array_equal(PD.q15_wide_np(x), [0, 0, 0, 1, 32768, 32768, 32769, 32770, 65534, 65535, 65535,
                                                         65535, 65535])

    def test_equals_round_then_clamp_and_q15clamped_below_one(self):
        rng = np.random.default_rng(1)
        x = rng.integers(-2 * PA.Q24, 3 * PA.Q24, 20000)
        want = np.clip(PA.rshift_he_np(x, 9), 0, 65_535)
        np.testing.assert_array_equal(PD.q15_wide_np(x), want)
        np.testing.assert_array_equal(np.minimum(PD.q15_wide_np(x), 32768), PA.q15_clamped_np(x))
        below = x[x <= PA.Q24 + 256]  # rounds to at most 32,768: the two commits agree
        np.testing.assert_array_equal(PD.q15_wide_np(below), PA.q15_clamped_np(below))


class D43OffWhenNoLaneAboveOne(unittest.TestCase):
    def test_hedge_loop_equal_when_lanes_within_one(self):
        rng = np.random.default_rng(7)
        K, M = 400, 3
        c = synth_ctx(K, M, seed=5)
        Qq = np.stack([PA.q15_clamped_np(PA.to_q24(np.clip(c.u * 0.9 + 0.03 * rng.random((K, M)), 0, 1)))
                       for _ in range(5)])
        b1, b2, b3 = PA.new_hbook("chain"), PA.new_hbook("chain"), PA.new_hbook("chain")
        ref = PA.halla_tape(Qq, c.y, c.ids, b1, BETA, GAMMA, "chain")
        wide = PD.halla_q(Qq, c.y, c.ids, b2, BETA, GAMMA, PD.q15_wide_np)
        clamped = PD.halla_q(Qq, c.y, c.ids, b3, BETA, GAMMA, PA.q15_clamped_np)
        self.assertLessEqual(int(wide["q"].max()), 32768)  # precondition: no lane above 1
        for r in (wide, clamped):
            np.testing.assert_array_equal(r["q"], ref["q"])
            np.testing.assert_array_equal(r["raw"], ref["raw"])
            np.testing.assert_array_equal(r["P"], ref["P"])
        self.assertEqual(b1, b2)
        self.assertEqual(b1, b3)

    def test_full_loop_equal_when_lanes_within_one(self):
        import predictors as P

        cfg, scaler, par = cfg_par()
        a, b = synth_ctx(seed=1, ids=["x", "y", "z"]), synth_ctx(seed=2, ids=["y", "z", "w"])
        for c in (a, b):
            c.u = np.clip(c.u * 0.6, 0, 0.7)  # CP lanes stay well below 1
            c.y = np.clip(c.y * 0.6, 0, 0.7)
        w1, w2 = run_two(a, b, lambda c, st: PD.run_tape_q(c, st, par, P, P.design, PD.q15_wide_np), cfg, scaler)
        r1, r2 = run_two(a, b, lambda c, st: PA.run_tape(c, st, par, P, P.design), cfg, scaler)
        for got in (w1, w2):
            for p in PA.PREDS:
                if p in got:
                    self.assertLessEqual(int(got[p].max()), 32768, p)  # precondition
        for ref, got in ((r1, w1), (r2, w2)):
            for p in PA.PREDS + ("halla_raw", "P_halla"):
                if p in ref:
                    np.testing.assert_array_equal(got[p], ref[p], p)


class GeneralisedLoopIsParityChain(unittest.TestCase):
    def test_q15clamped_reproduces_parity_chain_with_lanes_above_one(self):
        import predictors as P

        cfg, scaler, par = cfg_par()
        a, b = synth_ctx(seed=1, ids=["x", "y", "z"]), synth_ctx(seed=2, ids=["y", "z", "w"])
        a.u[100:140, 0] = 1.2  # experts above 1
        b.u[50:90, 1] = 0.999
        g1, g2 = run_two(a, b, lambda c, st: PD.run_tape_q(c, st, par, P, P.design, PA.q15_clamped_np), cfg, scaler)
        r1, r2 = run_two(a, b, lambda c, st: PA.run_tape(c, st, par, P, P.design), cfg, scaler)
        for ref, got in ((r1, g1), (r2, g2)):
            for p in PA.PREDS + ("halla_raw", "P_halla"):
                if p in ref:
                    np.testing.assert_array_equal(got[p], ref[p], p)
        self.assertTrue(g2["frz_theta_same"])
        # D43 differs from D24 there, and only where a lane is above 1 or through the mix and the Hedge
        w1, w2 = run_two(a, b, lambda c, st: PD.run_tape_q(c, st, par, P, P.design, PD.q15_wide_np), cfg, scaler)
        self.assertGreater(int(w1["cp1"].max()), 32768)
        for p in PA.EXPERTS:  # the experts' ACI path is the same under either clamp
            np.testing.assert_array_equal(np.minimum(w1[p], 32768), g1[p], p)
            np.testing.assert_array_equal(np.minimum(w2[p], 32768), g2[p], p)
        np.testing.assert_array_equal(np.minimum(w2["esn_frz_wide"], 32768), g2["esn_frz"])
        self.assertTrue(w2["frz_theta_same"])

    def test_aci_path_same_under_either_clamp(self):
        rng = np.random.default_rng(3)
        K, M = 500, 4
        y = np.clip(0.9 + np.cumsum(rng.normal(0, 0.01, (K, M)), 0), 0, 1)
        y[rng.random((K, M)) < 0.05] = np.nan
        yq, yok = PA.labels_q15(y)
        qr = PA.to_q24(np.clip(np.nan_to_num(y, nan=0.9) + rng.normal(0.02, 0.05, (K, M)), -0.5, 1.8))
        th0 = np.array([0, -3_000_000, 5_000_000, 100], np.int64)
        qc, thc, hc = PD.aci_q(qr, yq, yok, th0, 16_777, PA.q15_clamped_np)
        qw, thw, hw = PD.aci_q(qr, yq, yok, th0, 16_777, PD.q15_wide_np)
        self.assertGreater(int(qw.max()), 32768)
        np.testing.assert_array_equal(thc, thw)
        self.assertEqual(hc, hw)
        np.testing.assert_array_equal(np.minimum(qw, 32768), qc)
        q0, th0_, h0 = PA.aci_q24(qr, yq, yok, th0, 16_777)  # parity.py's own
        np.testing.assert_array_equal(q0, qc)
        np.testing.assert_array_equal(th0_, thc)


class LockedMarket(unittest.TestCase):
    """Every expert at or above 1, the label locked at 1, theta_ENS slightly negative: under D24 the experts are capped at
    exactly 1 and the published value sits one ulp under the label (a miss); under D43 the experts keep their lane above
    1, the published value stays at or above the label (covered) and the store value is exactly 1."""

    def setUp(self):
        K, M = 30, 1
        self.y = np.ones((K, M))  # locked at 100%
        self.lanes = np.full((5, K, M), 33_000, np.int64)  # experts committed under q15Wide: about 1.007
        self.book = lambda: {"mode": "chain", "lw": {}, "v": {}, "m": {}, "th": {"a": -500}}

    def test_d24_misses_d43_covers(self):
        d24 = PD.halla_q(np.minimum(self.lanes, 32768), self.y, ["a"], self.book(), BETA, GAMMA, PA.q15_clamped_np)
        d43 = PD.halla_q(self.lanes, self.y, ["a"], self.book(), BETA, GAMMA, PD.q15_wide_np)
        self.assertEqual(int(d24["q"][0, 0]), 32767)  # q15Clamped(2^24 - 500): just under the label
        self.assertEqual(int(d43["q"][0, 0]), 32999)  # q15Wide(33,000 * 2^9 - 500)
        # D24 misses until theta_ENS has climbed above -256 Q24 (three matured misses, +118 each): ticks 0-10
        np.testing.assert_array_equal(d24["q"][:11, 0], [32767] * 11)
        self.assertEqual(int(d24["q"][11, 0]), 32768)
        yq = 32768
        cov24 = float(np.mean(yq <= d24["q"]))
        cov43 = float(np.mean(yq <= d43["q"]))
        self.assertAlmostEqual(cov24, 19 / 30)
        self.assertEqual(cov43, 1.0)  # D43 covers the locked label at every tick
        self.assertGreaterEqual(int(d43["q"].min()), 32768)
        store = np.minimum(d43["q"], 32768)
        self.assertTrue(np.all(store == 32768))  # what the store receives: exactly 1
        # the float design scores clipped forecasts: the lane and the store value score the same
        y = self.y
        f = d43["q"] / PA.Q15
        self.assertEqual(PA.l90(y, f)[0], PA.l90(y, np.minimum(f, 1.0))[0])
        self.assertEqual(PA.coverage(y, f), PA.coverage(y, np.minimum(f, 1.0)))
        # scored on the lane (D43's own scoring), a lane above a locked label pays 0.1 per unit above it
        self.assertAlmostEqual(PD.l90_lane(y, f), float(np.sum(0.1 * (f - 1.0))))

    def test_locked_split(self):
        y = np.array([[1.0, 0.5], [1.0, np.nan]])
        q = np.array([[0.99997, 0.6], [1.02, 0.1]])
        r = PD.locked_split(y, q)
        self.assertEqual((r["labels_at_100pct"], r["labels_other"], r["cov_at_100pct"], r["cov_other"]), (2, 1, 0.5, 1.0))

    def test_hedge_cap_scores_min_lane(self):
        # with experts equal at the cap and above it, hcap sees no loss differences; D43's own Hedge does
        K, M = 20, 1
        y = np.ones((K, M))
        lanes = np.stack([np.full((K, M), v, np.int64) for v in (32768, 33000, 34000, 40000, 32768)])
        b1, b2 = self.book(), self.book()
        PD.halla_q(lanes, y, ["a"], b1, BETA, GAMMA, PD.q15_wide_np, hedge_cap=32768)
        PD.halla_q(lanes, y, ["a"], b2, BETA, GAMMA, PD.q15_wide_np)
        self.assertEqual(b1["m"]["a"], [32768] * 5)
        self.assertEqual(b2["m"]["a"][0], 32768)
        self.assertLess(b2["m"]["a"][3], b2["m"]["a"][1])


class LaneStream(unittest.TestCase):
    def test_lane_stream_keeps_values_above_one(self):
        import evidence as EV

        c = synth_ctx(K=60, M=2, seed=3)
        q = np.clip(c.u + 0.05, 0, 1.2)
        q[10:20, 0] = 1.3
        ref = EV.build_stream([c], {"halla": [q], "cp1": [q]})
        got = PD.stream_lane(EV, c, {"halla": q, "cp1": q})
        np.testing.assert_array_equal(got.y, ref.y)
        np.testing.assert_array_equal(got.lab_step, ref.lab_step)
        np.testing.assert_array_equal(np.clip(got.q["halla"], 0, 1), ref.q["halla"])
        self.assertGreater(float(got.q["halla"].max()), 1.0)
        q2 = np.clip(q, 0, 1)
        np.testing.assert_array_equal(PD.stream_lane(EV, c, {"halla": q2, "cp1": q2}).q["halla"], ref.q["halla"])


class ExclusivePoke(unittest.TestCase):
    def test_sim_x_equals_sim_and_counts(self):
        import vault_e as VE
        import vault_sim as V
        import echain_excl as EX
        import vault_v12 as VV
        from test_netmarg import synth_tape

        tot_excl, tot_exec = 0, 0
        for seed in (5, 6, 8):
            tf = synth_tape(seed=seed)
            rng = np.random.default_rng(seed)
            q = np.clip(tf.u + 0.02 + 0.03 * rng.random(tf.u.shape), 0, 1.05)
            ec = VV.echain(q)
            ep = {"poke": ec["poke"], "material": ec["material"]}
            L = 2
            tr = V.flow_triggers(tf)
            for mult in (1, 5):
                arm = VV.make_arm(VE, "E_chain", None, ep)
                rx = EX.sim_x(tf, arm, L, tr, 0.0125 * mult)
                rs = VV.sim(tf, arm, L, tr, 0.0125 * mult)
                self.assertTrue(EX.same_as_sim(rx, rs))
                r = rx["rec"]
                self.assertLessEqual(r["extra_exec_excl"], r["extra_exec"])
                self.assertLessEqual(r["extra_run_excl"], r["extra_run"])
                self.assertEqual(len(r["extra_exec_ticks_excl"]), r["extra_exec_excl"])
                self.assertTrue(set(r["extra_exec_ticks_excl"]) <= set(r["exec"]))
                tot_excl += r["extra_exec_excl"]
                tot_exec += r["extra_exec"]
            # with arm A's triggers (no poke) every count is 0
            rA = EX.sim_x(tf, VV.make_arm(VE, "A", None, ep), L, tr)
            self.assertEqual((rA["rec"]["extra_run_excl"], rA["rec"]["extra_exec_excl"]), (0, 0))
        self.assertGreater(tot_exec, 0)  # the test has pokes to count

    def test_exclusive_excludes_heartbeat_and_flow_ticks(self):
        import vault_e as VE
        import vault_sim as V
        import echain_excl as EX
        import vault_v12 as VV
        from test_netmarg import synth_tape

        tf = synth_tape(seed=6)
        K = len(tf.t)
        tr = np.zeros(K, bool)
        poke = np.zeros(K, bool)
        poke[0] = True  # the heartbeat is due at the first tick: coincident, not exclusive
        poke[300] = True  # nothing else due: exclusive (no flows, no withdrawal at 300, gap and cooldown elapsed)
        tr[600] = True
        poke[600] = True  # a watched-market flow at the same tick: coincident
        ep = {"poke": poke, "material": poke}
        r = EX.sim_x(tf, VV.make_arm(VE, "E_chain", None, ep), 2, tr, own_flows=False)["rec"]
        self.assertEqual(r["extra_exec"], 3)
        self.assertEqual(r["extra_exec_excl"], 1)
        self.assertEqual(r["extra_exec_ticks_excl"], [300])


RES = lambda n: os.path.join(VC.RESULTS, n)  # noqa: E731


@unittest.skipUnless(os.path.exists(RES("parity_d43.json")), "parity_d43.py has not run")
class D43Result(unittest.TestCase):
    """The recorded run keeps its own stop rules, and the derivation's consequence holds in it: under the declared metric
    every expert's and FRZ's D43 row is parity.json's chain row."""

    @classmethod
    def setUpClass(cls):
        import json

        with open(RES("parity_d43.json")) as f:
            cls.r = json.load(f)
        with open(RES("parity.json")) as f:
            cls.p = json.load(f)

    def test_stop_rules_and_checks(self):
        r = self.r
        for name, rows in r["stop_rules"].items():
            self.assertTrue(rows if isinstance(rows, bool) else all(rows.values()), name)
        self.assertTrue(r["derivation_check"]["all"])
        self.assertTrue(r["store_equals_lane_under_declared_metric"])
        self.assertIsInstance(r["all_within_tolerance"], bool)
        self.assertIsInstance(r["ens_subset_within_tolerance"], bool)
        self.assertIn("POST HOC", r["study"])

    def test_experts_rows_equal_parity_chain(self):
        for s in ("train", "hold", "kelp"):
            got, want = self.r["sets"][s]["declared"]["d43"], self.p["sets"][s]["chain"]
            for p in ("cp1", "cp2", "cp3", "esn", "lin", "esn_frz"):
                if p in want:
                    self.assertEqual(got[p]["L90_alt"], want[p]["L90_alt"], (s, p))
                    self.assertEqual(got[p]["cov_alt"], want[p]["cov_alt"], (s, p))

    def test_d24_rows_reproduce_parity_json(self):
        for s in ("train", "hold", "kelp"):
            got, want = self.r["sets"][s]["declared"]["chain"], self.p["sets"][s]["chain"]
            for p, v in want.items():
                self.assertEqual(got[p]["rel"], v["rel"], (s, p))


@unittest.skipUnless(os.path.exists(RES("echain_excl.json")), "echain_excl.py has not run")
class EChainExclResult(unittest.TestCase):
    def test_reproduces_and_bounds(self):
        import json

        with open(RES("echain_excl.json")) as f:
            r = json.load(f)
        self.assertTrue(r["reproduces_vault_v12"]["all"])
        for key, v in r["sets"].items():
            self.assertLessEqual(v["exclusive_executed_runs"], v["pokes_led_to_executed_run"], key)
            self.assertEqual(v["exclusive_executed_runs"] + v["coincident_executed_runs"], v["pokes_led_to_executed_run"])


if __name__ == "__main__":
    unittest.main()
