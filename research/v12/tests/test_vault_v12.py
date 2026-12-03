"""vault_v12.py and w0_blind.py on synthetic data: E_chain has no look-ahead (build plan P6), its publish cadence and
poke timing, the sketch copy equals S0.1c's vault_e.simulate for every arm kind, and the statistics helpers."""
import math
import os
import sys
import unittest

import numpy as np

HERE = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(__file__))
import v12_common as VC  # noqa: E402,F401
import vault_v12 as VV  # noqa: E402
import w0_blind as W0  # noqa: E402
from test_netmarg import synth_tape  # noqa: E402


class EChain(unittest.TestCase):
    def test_no_look_ahead(self):
        rng = np.random.default_rng(11)
        K, M = 400, 3
        q = np.clip(0.8 + np.cumsum(rng.normal(0, 0.006, (K, M)), 0), 0, 1.1)
        ref = VV.echain(q)
        self.assertGreater(int(ref["material"].sum()), 3)  # the test has something to catch
        for cut in (0, 37, 150, 299, K - 2):
            q2 = q.copy()
            q2[cut + 1:] = rng.random((K - cut - 1, M))
            got = VV.echain(q2)
            np.testing.assert_array_equal(got["publish"][:cut + 1], ref["publish"][:cut + 1])
            np.testing.assert_array_equal(got["material"][:cut + 1], ref["material"][:cut + 1])
            np.testing.assert_array_equal(got["poke"][:cut + 2], ref["poke"][:cut + 2])  # poke at k + 1 uses q <= k

    def test_cadence_and_ack_delay(self):
        q = np.full((100, 2), 0.5)
        r = VV.echain(q)
        self.assertEqual(list(np.nonzero(r["publish"])[0]), [0, 30, 60, 90])  # STATUS only
        self.assertEqual(int(r["material"].sum()), 0)
        q[10:, 1] = 0.52  # exactly 2 pp against the last publish: material
        r = VV.echain(q)
        self.assertTrue(r["material"][10])
        self.assertTrue(r["poke"][11])
        self.assertFalse(r["poke"][10])
        self.assertEqual(list(np.nonzero(r["publish"])[0]), [0, 10, 40, 70])  # a DELTA publish restarts STATUS

    def test_status_moves_the_reference(self):
        q = np.full((70, 1), 0.5)
        q[20:] = 0.515  # 1.5 pp: not material; the STATUS publish at 30 moves the reference to 0.515
        q[40:] = 0.53  # 1.5 pp against 0.515: not material (it would be 3 pp against 0.5)
        r = VV.echain(q)
        self.assertEqual(int(r["material"].sum()), 0)

    def test_clamped(self):
        q = np.full((10, 1), 1.0)
        q[5:] = 1.5  # above 1: clamped, no change
        self.assertEqual(int(VV.echain(q)["material"].sum()), 0)


class SketchCopy(unittest.TestCase):
    def test_equals_vault_e_for_every_arm(self):
        import vault_e as VE
        import vault_sim as V

        stuck_seen = 0.0
        for seed in (5, 6, 8):
            tf = synth_tape(seed=seed)
            rng = np.random.default_rng(seed)
            K = len(tf.t)
            if seed == 8:  # L drained just before a request, no flow triggers: requests get stuck (at 5x)
                tf.u[:314, 2] = 0.3
                tf.u[:314, :2] = 0.99
                tf.u[314:700, 2] = 0.9999
                tf.tba = tf.u * tf.tsa
                tf.events = [[] for _ in tf.t]
            q = np.clip(tf.u + 0.02 + 0.03 * rng.random(tf.u.shape), 0, 1.05)
            gate = np.zeros(K, bool)
            gate[100:300] = True
            gate[380:700] = True
            ep = {"q_b": q, "q_d": np.clip(tf.u + 0.01, 0, 1), "gate_b": gate, "gate_d": ~gate,
                  "big": VE.big_supply_withdraw(tf), "poke": VV.echain(q)["poke"]}
            trig = V.flow_triggers(tf)
            for kind, floor in (("A", None), ("E", None), ("E_chain", None), ("C2", 0.11), ("C2T", 0.11), ("D", 0.01),
                                ("D", 0.15), ("B", 0.15), ("B", 0.3)):
                for mult in (1, 5):
                    arm = VV.make_arm(VE, kind, floor, ep)
                    ref = VE.simulate(tf, arm, 2, trig, 0.0125 * mult)
                    got = VV.sim(tf, arm, 2, trig, 0.0125 * mult)
                    for k in ("stuck_min", "idle_pct", "withdrawable_pct", "runs", "failed_runs", "requests",
                              "unserved_end", "failed_first", "_TA"):
                        self.assertEqual(got[k], ref[k], (kind, floor, mult, k))
                    np.testing.assert_array_equal(got["_pos"], ref["_pos"])
                    rec = got["rec"]
                    self.assertEqual(len(rec["exec"]) + len(rec["failed"]), got["runs"])
                    self.assertLessEqual(rec["extra_exec"], rec["extra_run"])
                    self.assertLessEqual(rec["extra_run"], rec["extra_seen"])
                    if kind == "E_chain":
                        self.assertEqual(rec["extra_seen"], int(ep["poke"].sum()))
                    stuck_seen += got["stuck_min"]
        self.assertGreater(stuck_seen, 0)  # the comparison covered stuck requests

    def test_heartbeat_only(self):
        import vault_e as VE
        import vault_sim as V

        tf = synth_tape(seed=7)
        K = len(tf.t)
        r = VV.sim(tf, VE.Arm("x", "bot"), 2, np.zeros(K, bool), 0.0125, own_flows=False)
        runs = sorted(r["rec"]["exec"] + r["rec"]["failed"])
        self.assertEqual(runs, list(range(0, K, V.HEARTBEAT)))


class Stats(unittest.TestCase):
    def test_sign_tests_of_the_red_team(self):
        import boot as BT

        self.assertEqual(round(BT.sign_test(3, 8), 3), 0.727)
        self.assertEqual(round(BT.sign_test(9, 10), 3), 0.021)
        x = {"stuck": [0, 10, 0, 5], "stuck_min": 15, "idle_pct": 4.0}
        y = {"stuck": [0, 0, 8, 5], "stuck_min": 13, "idle_pct": 3.0}
        c = VV.compare(x, y, {"week_iso": [1, 1, 2, 3]})
        self.assertEqual((c["differ"], c["x_better"], c["x_worse"]), (2, 1, 1))
        self.assertAlmostEqual(c["diff"], 2.0)
        self.assertFalse(c["winner_rule"])
        self.assertIn("ci_week_iso", c)
        self.assertIn("ci_iid", c)

    def test_iid_ci_matches_s01c(self):
        d = np.array([-60.0, -32.0, -8.0, 59.0, 60.0, 60.0, 60.0, 60.0] + [0.0] * 390)
        rng = np.random.default_rng(7)
        idx = rng.integers(0, len(d), (2000, len(d)))
        lo, hi = np.percentile(d[idx].sum(1), [2.5, 97.5])
        r = VV.iid_ci(d)
        self.assertEqual((r["lo"], r["hi"]), (float(lo), float(hi)))


class Blind(unittest.TestCase):
    def test_k95(self):
        u = np.full(400, 0.9)
        u[250:] = 0.96
        u[270:] = 0.995
        self.assertEqual(W0.k95_of(u, 270), 250)
        self.assertEqual(W0.k95_of(np.full(400, 0.9), 270), None)
        u2 = np.full(400, 0.97)
        self.assertEqual(W0.k95_of(u2, 270), 135)  # truncated at the window start
        u3 = u.copy()
        u3[271:] = 0.0  # later ticks are never read
        self.assertEqual(W0.k95_of(u3, 270), 250)

    def test_first_run_and_quantiles(self):
        self.assertEqual(W0.first_run([3, 9, 20], 9), 9)
        self.assertEqual(W0.first_run([3, 9, 20], 21), None)
        self.assertEqual(W0.quantile([1, 2, math.inf], 0.5), 2.0)
        self.assertEqual(W0.quantile([1, 2, math.inf], 0.9), math.inf)
        r = W0.quantile_week_ci([1.0, 2.0, 3.0, 4.0], ["a", "a", "b", "c"], 0.5)
        self.assertEqual(r["value"], 2.0)
        self.assertLessEqual(r["lo"], r["hi"])

    def test_paired(self):
        r = W0.paired([1, 2, math.inf, 5], [2, 2, math.inf, 4])
        self.assertEqual((r["earlier"], r["later"], r["equal"]), (1, 1, 2))

    def test_censored_flags_and_summary(self):
        r = W0.quantile_week_ci([1.0, math.inf, math.inf], ["a", "b", "c"], 0.9)
        self.assertTrue(r["value_censored"])
        s = W0.summarize([0.0, 5.0, math.inf], [False, True, True], [("w", 1), ("w", 1), ("w", 2)])
        self.assertEqual((s["censored"], s["share_run_at_k95"]), (1, 1 / 3))
        self.assertAlmostEqual(s["share_first_run_at_or_after_onset"]["mean"], 2 / 3)

    def test_episode_inputs(self):
        from types import SimpleNamespace as NS

        tf = NS(ids=["0xabc", "0xdef"], u=np.array([[0.1, 0.2], [0.3, 0.4]]), ua=np.array([0.5, 0.6]),
                t=np.array([100.0, 180.0]))
        u, k0, col = W0.episode_inputs(tf, {"market": "0xDEF", "kind": "morpho"}, 150.0)
        np.testing.assert_array_equal(u, [0.2, 0.4])
        self.assertEqual((k0, col), (1, "morpho"))
        u, k0, col = W0.episode_inputs(tf, {"market": "aave-weth", "kind": "aave"}, 100.0)
        np.testing.assert_array_equal(u, [0.5, 0.6])
        self.assertEqual((k0, col), (0, "aave"))
        with self.assertRaises(KeyError):
            W0.episode_inputs(tf, {"market": "0x999", "kind": "morpho"}, 0.0)


if __name__ == "__main__":
    unittest.main()
