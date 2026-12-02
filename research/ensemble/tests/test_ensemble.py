"""Unit tests for S0.1c. Run from research/:

    .venv/bin/python -m unittest discover -s ensemble/tests

They use a slice of july-train and synthetic data only (no other tape is loaded).
"""
from __future__ import annotations

import copy
import math
import os
import sys
import unittest
from dataclasses import replace

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.abspath(os.path.join(HERE, "..")))

import ens_common as C  # noqa: E402
import evidence as EV  # noqa: E402
import predictors as P  # noqa: E402
import vault_e as VE  # noqa: E402
from evaluate import clusters_of, fresh_mask  # noqa: E402
from model import N_RES, labels, persistence_init  # noqa: E402

E = C.E
H = C.H
K_SLICE = 1200
CFG = P.Cfg(cp_gammas=(2.5e-4, 5e-4, 1e-3), cp_theta0=0.0, esn=(0.005, 5e-4), lin=(0.005, 5e-4), hcp=(30.0, 0.01),
            hall=(100.0, 0.003), halla=(30.0, 0.0, 5e-4))


def _slice(tf, K):
    return replace(tf, t=tf.t[:K], u=tf.u[:K], uh=tf.uh[:K], tsa=tf.tsa[:K], tba=tf.tba[:K], ua=tf.ua[:K], f=tf.f[:K],
                   events=tf.events[:K])


_BASE = {}


def base():
    if not _BASE:
        d = C.load(("train",))
        tf = _slice(d.sets["train"][0].tf, K_SLICE)
        _BASE.update(scaler=d.scaler, res=d.res, tf=tf, ctx=C.make_ctx(tf, d.scaler, d.res))
    return _BASE


def perturbed_ctx(t: int, seed: int = 0):
    """Everything not yet known at the close of tick t is replaced by noise: u, uHist, features, reservoir states after
    t, hence every label whose window ends after t (commitments j > t - H)."""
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


class TestReproduction(unittest.TestCase):
    def test_head_run_equals_s01_run_head(self):
        b = base()
        Z = P.design(b["ctx"], "spec")
        w0 = persistence_init(b["scaler"], N_RES)
        q1, w1 = P.head_run(Z, b["ctx"].y, w0, 0.01, False)
        (q2,), (w2,) = E.run_head([Z], [b["ctx"].y], H, w0, 0.01, freeze_from=1)
        self.assertTrue(np.array_equal(q1, q2))
        self.assertTrue(np.array_equal(w1, w2))

    def test_hedge_equals_s01b_hedge_run(self):
        import importlib.util
        if os.path.join(C.RESEARCH, "residual") not in sys.path:
            sys.path.append(os.path.join(C.RESEARCH, "residual"))  # for its `common` (names already imported stay ours)
        spec = importlib.util.spec_from_file_location("s01b_predictors",
                                                      os.path.join(C.RESEARCH, "residual", "predictors.py"))
        RP = importlib.util.module_from_spec(spec)
        sys.modules[spec.name] = RP
        spec.loader.exec_module(RP)
        rng = np.random.default_rng(1)
        K, M, n = 300, 3, 5
        Q = rng.uniform(0.6, 1.0, (n, K, M))
        y = labels(rng.uniform(0.6, 1.0, (K, M)), H)
        ids = ["a", "b", "c"]
        for beta, alpha in ((30.0, 0.01), (100.0, 0.0)):
            q1, P1 = P.hedge_tape(Q, y, ids, P.HedgeState(n), beta, alpha)
            q2, P2 = RP.hedge_run(Q, y, ids, RP.HedgeBook(n, "market"), beta, alpha, h=H)
            self.assertTrue(np.allclose(q1, q2, atol=1e-12))
            self.assertTrue(np.allclose(P1, P2, atol=1e-12))

    def test_zero_beta_hedge_is_the_equal_weight_average(self):
        rng = np.random.default_rng(2)
        Q = rng.uniform(0.6, 1.0, (5, 200, 3))
        y = labels(rng.uniform(0.6, 1.0, (200, 3)), H)
        q, Pw = P.hedge_tape(Q, y, ["a", "b", "c"], P.HedgeState(5), 0.0, 0.0)
        self.assertTrue(np.allclose(q, Q.mean(0)))
        self.assertTrue(np.allclose(Pw, 0.2))


class TestNoLookAhead(unittest.TestCase):
    def test_every_predictor_at_t_ignores_the_future(self):
        b = base()
        for t in (300, 700, 1100):
            st0 = P.init_state(CFG, b["scaler"])
            fa = P.run_tape(b["ctx"], st0)
            st1 = P.init_state(CFG, b["scaler"])
            fb = P.run_tape(perturbed_ctx(t, seed=t), st1)
            for k, v in fa.items():
                self.assertTrue(np.array_equal(v[: t + 1], fb[k][: t + 1]), f"{k} changed at or before t={t}")
            # and the perturbation does reach the forecasts later on
            self.assertFalse(np.array_equal(fa["halla"][t + H + 2:], fb["halla"][t + H + 2:]))

    def test_frozen_copies_ignore_the_future(self):
        b = base()
        t = 600
        out = []
        for c in (b["ctx"], perturbed_ctx(t, seed=3)):
            st = P.init_state(CFG, b["scaler"])
            P.run_tape(b["ctx"], st)  # warm-up on the true slice
            P.freeze(st)
            out.append(P.run_tape(c, st))
        for k in ("esn_frz", "lin_frz", "hcp_frz", "hall_frz", "halla_frz", "halla_frzh"):
            self.assertTrue(np.array_equal(out[0][k][: t + 1], out[1][k][: t + 1]), k)

    def test_hedge_weights_at_t_ignore_labels_after_t(self):
        rng = np.random.default_rng(4)
        K, M = 400, 3
        Q = rng.uniform(0.6, 1.0, (5, K, M))
        y = labels(rng.uniform(0.6, 1.0, (K, M)), H)
        for t in (50, 200, 390):
            y2 = y.copy()
            y2[t - H + 1:] = rng.uniform(0.0, 1.0, y2[t - H + 1:].shape)  # labels maturing after t
            q1, P1 = P.hedge_tape(Q, y, list("abc"), P.HedgeState(5), 300.0, 0.01)
            q2, P2 = P.hedge_tape(Q, y2, list("abc"), P.HedgeState(5), 300.0, 0.01)
            self.assertTrue(np.array_equal(P1[: t + 1], P2[: t + 1]))
            self.assertTrue(np.array_equal(q1[: t + 1], q2[: t + 1]))

    def _stream(self, c, fc):
        return EV.build_stream([c], {n: [fc[n]] for n in ("halla", "cp1", "cpstar", "lin")})

    def test_gate_and_eprocess_at_t_ignore_labels_after_t(self):
        b = base()
        st = P.init_state(CFG, b["scaler"])
        fc = P.run_tape(b["ctx"], st)
        gcfgs = [EV.GateCfg(floor_per_h=10, win_blocks=4), EV.GateCfg("G0", floor_per_h=10, win_blocks=4,
                                                                         ratio_open=1.05, ratio_close=1.10)]
        for t in (400, 800, 1100):
            c2 = copy.deepcopy(b["ctx"])
            rng = np.random.default_rng(t)
            c2.y[t - H + 1:] = rng.uniform(0.0, 1.0, c2.y[t - H + 1:].shape)  # every label not matured by t
            s1, s2 = self._stream(b["ctx"], fc), self._stream(c2, fc)
            n_known = int(np.sum(s1.step_T <= t))
            self.assertTrue(np.array_equal(s1.step_T[:n_known], s2.step_T[:n_known]))
            for g in gcfgs:
                o1 = EV.gate_run(s1, "halla", "cp1", g, "lin" if g.ratio_open else None)["open"]
                o2 = EV.gate_run(s2, "halla", "cp1", g, "lin" if g.ratio_open else None)["open"]
                self.assertTrue(np.array_equal(o1[:n_known], o2[:n_known]))
                p1 = EV.per_tick(s1, o1)[0]
                p2 = EV.per_tick(s2, o2)[0]
                self.assertTrue(np.array_equal(p1[: t + 1], p2[: t + 1]))
            for f in (lambda s: EV.x_calib(s, "halla", 0.12), lambda s: EV.x_noninf(s, "halla", "cp1", 0.05),
                      lambda s: EV.x_scaled(s, "halla", "cpstar")):
                a1, a2 = EV.lanes(f(s1), s1.lane), EV.lanes(f(s2), s2.lane)
                self.assertTrue(np.array_equal(a1[:n_known], a2[:n_known]))


class TestEvidence(unittest.TestCase):
    def test_noninferiority_bet_is_bounded_without_clipping(self):
        b = base()
        fc = P.run_tape(b["ctx"], P.init_state(CFG, b["scaler"]))
        s = EV.build_stream([b["ctx"]], {n: [fc[n]] for n in ("halla", "cp1")})
        y, u, a, q = s.y, s.u, s.q["cp1"], s.q["halla"]
        self.assertTrue(np.all(y >= u - 1e-12))  # the label includes u at commit
        bC = np.maximum(0.1 * np.maximum(a - u, 0), 0.9 * (1 - a))
        self.assertTrue(np.all(EV.rho(y, a) <= bC + 1e-12))
        num = 1.05 * EV.rho(y, a) - EV.rho(y, q)
        den = 0.9 * np.abs(a - q) + 0.05 * bC
        self.assertTrue(np.all(np.abs(num) <= den + 1e-12))

    def test_eprocess_false_open_under_an_exact_null_is_below_ville(self):
        rng = np.random.default_rng(5)
        S = 3000
        lane = np.arange(S) % H
        p0 = 0.12
        mb = rng.binomial(3, p0, (400, S)) / 3
        best = EV.lanes_batch((p0 - mb) / (1 - p0), lane)
        self.assertLessEqual(float(np.mean(best >= math.log(10))), 0.10)

    def test_eprocess_grows_under_the_alternative(self):
        rng = np.random.default_rng(6)
        S = 6000
        mb = rng.binomial(3, 0.05, S) / 3  # miss rate 0.05 against H0: >= 0.12
        path = EV.lanes((0.12 - mb) / 0.88, np.arange(S) % H)
        self.assertIsNotNone(EV.first_passage(path, 10))

    def test_earned_hysteresis(self):
        path = np.log(np.array([1, 5, 11, 8, 6, 4.9, 6, 9, 10.5]))
        self.assertEqual(EV.earned_state(path).tolist(), [False, False, True, True, True, False, False, False, True])

    def test_gate_opens_only_after_the_label_floor(self):
        b = base()
        fc = P.run_tape(b["ctx"], P.init_state(CFG, b["scaler"]))
        s = EV.build_stream([b["ctx"]], {n: [fc[n]] for n in ("halla", "cp1")})
        g = EV.gate_run(s, "halla", "cp1", EV.GateCfg())
        if g["first_open_step"] is not None:
            T = int(s.step_T[g["first_open_step"]])
            self.assertGreaterEqual(3 * (T - H + 1), 100 * H)
        fl = np.cumsum(s.counts())
        self.assertFalse(g["open"][fl < 800].any())


class TestBankProtocol(unittest.TestCase):
    def test_clusters_and_fresh_hours(self):
        metas = [{"from": 0, "to": 100, "ids": ["a", "b"]}, {"from": 50, "to": 150, "ids": ["b", "c"]},
                 {"from": 200, "to": 300, "ids": ["a"]}, {"from": 140, "to": 190, "ids": ["d"]}]
        self.assertEqual(clusters_of(metas, [0, 1, 2, 3]), [[0, 1, 3], [2]])

        class Cx:
            pass
        c = Cx()
        c.y = np.zeros((6, 2))
        c.t = np.array([40, 60, 80, 100, 120, 140])
        c.ids = ["b", "c"]
        m = fresh_mask(c, [metas[0]])
        self.assertEqual(m[:, 0].tolist(), [False, False, False, False, True, True])  # b covered by episode 0 to t=100
        self.assertTrue(m[:, 1].all())  # c is not in episode 0

    def test_merge_takes_per_market_state_from_the_latest_ending_episode(self):
        b = base()
        entry = P.init_state(CFG, b["scaler"])
        entry.books["cp1"].th = {"a": 0.0, "b": 0.0, "z": 0.5}
        e1, e2 = copy.deepcopy(entry), copy.deepcopy(entry)
        e1.books["cp1"].th.update({"a": 0.1, "b": 0.1})
        e2.books["cp1"].th.update({"b": 0.2, "c": 0.2})
        e1.w["esn"] = e1.w["esn"] + 1
        out = P.merge_cluster(entry, [e1, e2], [{"to": 100, "ids": ["a", "b"]}, {"to": 200, "ids": ["b", "c"]}])
        self.assertEqual(out.books["cp1"].th, {"a": 0.1, "b": 0.2, "c": 0.2, "z": 0.5})
        self.assertTrue(np.array_equal(out.w["esn"], e2.w["esn"]))


class TestVault(unittest.TestCase):
    def test_closed_gate_and_no_extra_trigger_reproduce_the_bot(self):
        b = base()
        tf = b["tf"]
        trig = VE.V.flow_triggers(tf)
        fc = P.run_tape(b["ctx"], P.init_state(CFG, b["scaler"]))
        ra = VE.simulate(tf, VE.Arm("A", "bot"), 2, trig)
        rb = VE.simulate(tf, VE.Arm("B", "forecast", q=fc["halla"], gate=np.zeros(len(tf.t), bool)), 2, trig)
        re = VE.simulate(tf, VE.Arm("E", "bot", extra=np.zeros(len(tf.t), bool)), 2, trig)
        for r in (rb, re):
            self.assertEqual(r["stuck_min"], ra["stuck_min"])
            self.assertAlmostEqual(r["idle_pct"], ra["idle_pct"], places=12)
            self.assertTrue(np.array_equal(r["_pos"], ra["_pos"]))

    def test_s01_simulator_is_reproduced_for_the_bot_arm(self):
        b = base()
        tf = b["tf"]
        trig = VE.V.flow_triggers(tf)
        r0 = VE.V.simulate(tf, VE.V.Arm("A", "bot"), 2, trig)
        r1 = VE.simulate(tf, VE.Arm("A", "bot"), 2, trig)
        for k in ("stuck_min", "idle_pct", "runs", "failed_runs", "requests"):
            self.assertAlmostEqual(r0[k], r1[k], places=12)


if __name__ == "__main__":
    unittest.main()
