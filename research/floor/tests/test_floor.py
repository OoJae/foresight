"""Unit tests for S0.1d. Run from research/:

    .venv/bin/python -m unittest discover -s floor/tests

They use july-train (whole or sliced) and synthetic data only: no other tape is loaded, and the out-of-sample lock is
never opened in this process.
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

import floor_common as FC  # noqa: E402
import ens_common as C  # noqa: E402
import predictors as P  # noqa: E402
import sim as S  # noqa: E402
import vault_e as VE  # noqa: E402
import vault_sim as V  # noqa: E402
from model import labels  # noqa: E402

E = C.E
H = C.H
K_SLICE = 1200
CFG = P.Cfg(cp_gammas=(2.5e-4, 5e-4, 1e-3), cp_theta0=0.0, esn=(0.000625, 6.25e-5), lin=(0.000625, 6.25e-5),
            hcp=(30.0, 0.0), hall=(0.33, 0.0), halla=(0.012, 0.0, 7.8e-6))
L_TR = 2
_BASE = {}


def _slice(tf, K):
    return replace(tf, t=tf.t[:K], u=tf.u[:K], uh=tf.uh[:K], tsa=tf.tsa[:K], tba=tf.tba[:K], ua=tf.ua[:K], f=tf.f[:K],
                   events=tf.events[:K])


def base():
    if not _BASE:
        d = C.load(("train",))
        full = d.sets["train"][0].tf
        tf = _slice(full, K_SLICE)
        _BASE.update(scaler=d.scaler, res=d.res, full=full, tf=tf, ctx=C.make_ctx(tf, d.scaler, d.res))
    return _BASE


def perturbed_ctx(t: int, seed: int = 0):
    """As S0.1c's test: everything not yet known at the close of tick t is replaced by noise."""
    b = base()
    c = copy.deepcopy(b["ctx"])
    rng = np.random.default_rng(seed)
    K, M = c.y.shape
    c.tf.u[t + 1:] = rng.uniform(0.5, 1.0, (K - t - 1, M))
    c.tf.uh[t + 1:] = np.maximum(c.tf.u[t + 1:], rng.uniform(0.5, 1.0, (K - t - 1, M)))
    c.fs[t + 1:] = rng.normal(0, 1, c.fs[t + 1:].shape)
    c.X[t + 1:] = rng.uniform(-1, 1, c.X[t + 1:].shape)
    c.y = labels(c.tf.uh, H)
    return c


class TestParity(unittest.TestCase):
    """A constant floor is C2; floor=None is A; extra triggers are E; q_w is S0.1's FORECAST arm without a poke."""

    def test_constant_floor_reproduces_vault_e_static_arm(self):
        tf = base()["full"]
        K = len(tf.t)
        trig = V.flow_triggers(tf)
        for m in (1, 5):
            for f in (0.0, 0.11, 0.3):
                a = VE.simulate(tf, VE.Arm("C2", "static", floor=f, preposition="always"), L_TR, trig, 0.0125 * m)
                b = S.simulate(tf, L_TR, trig, np.full(K, f), 0.0125 * m)
                for k in ("stuck_min", "idle_pct", "withdrawable_pct", "runs", "failed_runs", "requests", "failed_first"):
                    self.assertEqual(a[k], b[k], (m, f, k))
                self.assertTrue(np.array_equal(a["_pos"], b["_pos"]))

    def test_no_floor_reproduces_the_bot_and_extra_reproduces_arm_e(self):
        tf = base()["full"]
        trig = V.flow_triggers(tf)
        ex = VE.big_supply_withdraw(tf)
        for m in (1, 5):
            a = VE.simulate(tf, VE.Arm("A", "bot"), L_TR, trig, 0.0125 * m)
            b = S.simulate(tf, L_TR, trig, None, 0.0125 * m)
            e1 = VE.simulate(tf, VE.Arm("E", "bot", extra=ex), L_TR, trig, 0.0125 * m)
            e2 = S.simulate(tf, L_TR, trig, None, 0.0125 * m, extra=ex)
            for x, y in ((a, b), (e1, e2)):
                for k in ("stuck_min", "idle_pct", "withdrawable_pct", "runs"):
                    self.assertEqual(x[k], y[k])
                self.assertTrue(np.array_equal(x["_pos"], y["_pos"]))

    def test_q_w_reproduces_the_s01_forecast_arm_without_a_poke(self):
        b = base()
        tf = b["tf"]
        K = len(tf.t)
        trig = V.flow_triggers(tf)
        q = P.run_tape(b["ctx"], P.init_state(CFG, b["scaler"]))["cp1"]
        for f in (0.05, 0.2):
            r0 = V.simulate(tf, V.Arm("D", "forecast", floor=f, preposition=True, q=q, poke=False), L_TR, trig)
            r1 = S.simulate(tf, L_TR, trig, np.full(K, f), q_w=q)
            for k in ("stuck_min", "idle_pct", "withdrawable_pct", "runs", "failed_runs"):
                self.assertEqual(r0[k], r1[k], (f, k))

    def test_a_closed_gate_is_the_bot(self):
        tf = base()["tf"]
        K = len(tf.t)
        trig = V.flow_triggers(tf)
        a = S.simulate(tf, L_TR, trig, None)
        g = S.simulate(tf, L_TR, trig, np.full(K, 0.3), gate=np.zeros(K, bool))
        self.assertTrue(np.array_equal(a["_pos"], g["_pos"]))
        self.assertEqual(a["idle_pct"], g["idle_pct"])


class TestNoLookAhead(unittest.TestCase):
    def test_floor_path_is_pointwise(self):
        rng = np.random.default_rng(0)
        x = rng.uniform(0.7, 1.05, 500)
        fp = S.floor_path(x, 0.05, 0.3, 0.9)
        for k in (0, 17, 250, 499):
            self.assertEqual(fp[k], S.floor_path(x[k:k + 1], 0.05, 0.3, 0.9)[0])
        x2 = x.copy()
        x2[300:] = rng.uniform(0.0, 1.0, 200)
        self.assertTrue(np.array_equal(S.floor_path(x2, 0.05, 0.3, 0.9)[:300], fp[:300]))
        q = rng.uniform(0.7, 1.0, (500, 3))
        q2 = q.copy()
        q2[300:] = 0.0
        for sc in ("all", "L"):
            self.assertTrue(np.array_equal(S.stress(q, 2, sc)[:300], S.stress(q2, 2, sc)[:300]))
        # family shape: f_lo below u_thr, f_lo + delta at x >= 1, linear in between
        self.assertEqual(S.floor_path(np.array([0.5, 0.9]), 0.05, 0.3, 0.9).tolist(), [0.05, 0.05])
        self.assertAlmostEqual(S.floor_path(np.array([1.2]), 0.05, 0.3, 0.9)[0], 0.35)
        self.assertAlmostEqual(S.floor_path(np.array([0.95]), 0.05, 0.3, 0.9)[0], 0.20)

    def test_vault_up_to_t_ignores_floors_and_forecasts_after_t(self):
        b = base()
        tf = b["tf"]
        K = len(tf.t)
        trig = V.flow_triggers(tf)
        rng = np.random.default_rng(1)
        q = rng.uniform(0.8, 1.0, (K, 3))
        f1 = S.floor_path(S.stress(q, L_TR, "all"), 0.05, 0.3, 0.9)
        for t in (200, 600, 1000):
            q2 = q.copy()
            q2[t + 1:] = rng.uniform(0.0, 1.0, q2[t + 1:].shape)
            f2 = S.floor_path(S.stress(q2, L_TR, "all"), 0.05, 0.3, 0.9)
            for kw1, kw2 in (({"floor": f1}, {"floor": f2}), ({"floor": f1, "q_w": q}, {"floor": f1, "q_w": q2})):
                r1 = S.simulate(tf, L_TR, trig, req_frac=0.0625, **kw1)
                r2 = S.simulate(tf, L_TR, trig, req_frac=0.0625, **kw2)
                for k in ("_W", "_idle", "_pos"):
                    self.assertTrue(np.array_equal(r1[k][: t + 1], r2[k][: t + 1]), (t, k))
            self.assertFalse(np.array_equal(f1[t + 1:], f2[t + 1:]))

    def test_forecast_floor_at_t_ignores_the_tape_after_t(self):
        """End to end: HALLA and CPg on a july-train slice whose future is replaced by noise give the same floor up to t."""
        b = base()
        for t in (300, 900):
            fa = P.run_tape(b["ctx"], P.init_state(CFG, b["scaler"]))
            fb = P.run_tape(perturbed_ctx(t, seed=t), P.init_state(CFG, b["scaler"]))
            for name in ("halla", "cp1", "esn"):
                for sc in ("all", "L"):
                    pa = S.floor_path(S.stress(fa[name], L_TR, sc), 0.05, 0.3, 0.9)
                    pb = S.floor_path(S.stress(fb[name], L_TR, sc), 0.05, 0.3, 0.9)
                    self.assertTrue(np.array_equal(pa[: t + 1], pb[: t + 1]), (t, name, sc))
            self.assertFalse(np.array_equal(fa["halla"][t + H + 2:], fb["halla"][t + H + 2:]))


class TestFrontier(unittest.TestCase):
    def test_interpolation_and_flat_ends(self):
        idle, stuck = np.array([1.0, 2.0, 3.0]), np.array([10.0, 4.0, 0.0])
        self.assertEqual(FC.frontier_at(idle, stuck, 1.5), (7.0, True))
        self.assertEqual(FC.frontier_at(idle, stuck, 2.75), (1.0, True))
        self.assertEqual(FC.frontier_at(idle, stuck, 0.5), (10.0, False))
        self.assertEqual(FC.frontier_at(idle, stuck, 4.0), (0.0, False))

    def test_prune_keeps_strictly_increasing_idle_in_f_order(self):
        i, v = FC.prune(np.array([1.0, 2.0, 1.5, 2.0, 3.0]), np.array([9.0, 5.0, 1.0, 0.0, 0.0]))
        self.assertEqual(i.tolist(), [1.0, 2.0, 3.0])
        self.assertEqual(v.tolist(), [9.0, 5.0, 0.0])

    def test_matched_protection_and_pareto(self):
        idle, stuck = np.array([1.0, 2.0, 3.0, 4.0]), np.array([10.0, 4.0, 6.0, 0.0])
        self.assertEqual(FC.matched_protection(idle, stuck, 5.0), (2.0, True))
        self.assertEqual(FC.matched_protection(idle, stuck, 4.0), (2.0, True))
        self.assertEqual(FC.matched_protection(idle, stuck, -1.0), (4.0, False))
        self.assertEqual(FC.pareto_at(idle, stuck, 3.5), 4.0)  # S at idle 3 has 6, but idle 2 has 4
        self.assertEqual(FC.pareto_at(idle, stuck, 0.5), 10.0)

    def test_a_frontier_point_is_its_own_match(self):
        per = synthetic_per(n=20, seed=3)
        per["X"] = per[FC.s_name(0.11)]
        fs = FC.frontier_stats(FC.totals(per), ["X"])
        self.assertAlmostEqual(fs["X"]["d_stuck"], 0.0, places=9)
        self.assertAlmostEqual(fs["X"]["d_ar"], 0.0, places=9)
        # matched protection is >= 0 for a frontier point, and 0 only if no cheaper static floor protects as well
        tot = FC.totals(per)
        idle = np.array([tot[FC.s_name(f)]["idle"] for f in FC.STATIC_GRID])
        stuck = np.array([tot[FC.s_name(f)]["stuck"] for f in FC.STATIC_GRID])
        by_hand = tot["X"]["idle"] - idle[stuck <= tot["X"]["stuck"] + 1e-9].min()
        self.assertGreaterEqual(fs["X"]["d_idle"], 0.0)
        self.assertAlmostEqual(fs["X"]["d_idle"], by_hand, places=12)


def synthetic_per(n: int, seed: int) -> dict:
    """Per-episode rows for the static grid: idle rises with f, stuck falls with f (noisy)."""
    rng = np.random.default_rng(seed)
    K = rng.integers(300, 400, n).astype(float)
    per = {}
    for f in FC.STATIC_GRID:
        idle = 1.0 + 20 * f + rng.uniform(0, 0.2, n)
        st = np.maximum(0.0, rng.poisson(max(0.0, 10 * (0.3 - f)), n) * 1.3333)
        per[FC.s_name(f)] = {"stuck": st, "idle_ticks": idle * K, "K": K, "ar": 2 * st, "ext": rng.uniform(0, 1, n),
                             "ext_net": rng.normal(0, 1, n)}
    return per


class TestAccounting(unittest.TestCase):
    def test_idle_pct_is_the_mean_idle_path_and_at_risk_matches_its_definition(self):
        tf = base()["full"]
        K = len(tf.t)
        trig = V.flow_triggers(tf)
        r = S.simulate(tf, L_TR, trig, np.full(K, 0.11), 0.0625, at_risk=(0.0125, 0.0625, 0.2))
        self.assertAlmostEqual(r["idle_pct"], 100 * r["_idle"].mean(), places=10)
        self.assertAlmostEqual(r["withdrawable_pct"], 100 * r["_W"].mean(), places=10)
        for D in (0.0125, 0.0625, 0.2):
            self.assertEqual(r[f"at_risk_{D:g}"], float((r["_W"] < D).sum()) * 80 / 60)
        # the uniform-demand at-risk of tune.py equals the average over a fine grid of D of the indicator count
        import tune as TU
        Dm = FC.DMAX[5]
        grid = (np.arange(4000) + 0.5) / 4000 * Dm
        avg = np.mean([(r["_W"] < d).sum() for d in grid]) * 80 / 60
        self.assertAlmostEqual(TU.ar_of(r, 5), avg, delta=0.01 * max(1.0, avg))

    def test_pooled_idle_is_tick_weighted(self):
        per = {"X": {"stuck": np.array([1.0, 0.0]), "idle_ticks": np.array([2.0 * 100, 6.0 * 300]),
                     "K": np.array([100.0, 300.0]), "ar": np.zeros(2), "ext": np.zeros(2), "ext_net": np.zeros(2)}}
        t = FC.totals(per)["X"]
        self.assertAlmostEqual(t["idle"], (2 * 100 + 6 * 300) / 400)
        t2 = FC.totals(per, np.array([2.0, 0.0]))["X"]  # a bootstrap draw with the first episode twice
        self.assertAlmostEqual(t2["idle"], 2.0)
        self.assertAlmostEqual(t2["stuck"], 2.0)


class TestTrainOnly(unittest.TestCase):
    def test_non_train_tapes_are_locked(self):
        self.assertFalse(FC._OOS)
        with self.assertRaises(RuntimeError):
            FC.require_oos()
        with self.assertRaises(RuntimeError):
            C.load(("train", "hold"))

    def test_tuning_loads_july_train_only(self):
        import tune as TU
        seen = []
        orig = E.tape_features

        def spy(name):
            seen.append(name)
            return orig(name)

        E.tape_features = spy
        try:
            g = TU.train_inputs()
        finally:
            E.tape_features = orig
        self.assertEqual(set(seen), {"july-train"})
        self.assertEqual(set(g["drv"]), {"ens", "cpg", "esn", "now"})
        for f in ("tune.py", "addendum_tune.py"):
            src = open(os.path.join(FC.HERE, f)).read()
            self.assertNotIn("unlock_oos", src, f)
            self.assertNotIn("forecasts.pkl", src, f)


class TestBootstrap(unittest.TestCase):
    def test_paired_resampling_gives_zero_for_an_arm_against_itself(self):
        per = synthetic_per(n=30, seed=5)
        per["X"] = {k: v.copy() for k, v in per[FC.s_name(0.2)].items()}
        per["Y"] = {k: v.copy() for k, v in per[FC.s_name(0.2)].items()}
        per["Y"]["stuck"] = per["Y"]["stuck"] + 1.3333
        b = FC.bootstrap(per, ["X", "Y"], [("X", "X"), ("Y", "X")], B=200)
        self.assertEqual(b["pairs"]["X-X"]["d_stuck"]["lo"], 0.0)
        self.assertEqual(b["pairs"]["X-X"]["d_stuck"]["hi"], 0.0)
        self.assertAlmostEqual(b["arms"]["X"]["d_stuck"]["hi"], 0.0, places=9)
        self.assertGreater(b["pairs"]["Y-X"]["stuck"]["lo"], 0.0)


if __name__ == "__main__":
    unittest.main()
