"""netmarg.py on synthetic data: 0 bp when ESN and LIN equal the rule mix (build plan P6), the sign and size of the
effect, the publish-rule flips, and the vault-sketch copy against S0.1c's vault_e.simulate."""
import os
import sys
import unittest
from types import SimpleNamespace as NS

import numpy as np

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))
import netmarg as N  # noqa: E402
import v12_common as VC  # noqa: E402,F401  (sets sys.path for research/ and research/ensemble)


def synth_fc(K=200, M=3, seed=0, net_offset=None):
    rng = np.random.default_rng(seed)
    cps = [np.clip(0.5 + 0.3 * rng.random((K, M)), 0, 1.2) for _ in range(3)]
    P = rng.dirichlet(np.ones(5), (K, M))
    Qcp = np.stack(cps)
    mix_cp = N.mix_without_net(np.concatenate([Qcp, Qcp[:2]]), P)
    esn = mix_cp if net_offset is None else mix_cp + net_offset
    lin = mix_cp if net_offset is None else mix_cp + net_offset
    Q = np.stack(cps + [esn, lin])
    raw = N.raw_mix(Q, P)
    theta = rng.uniform(-0.05, 0.05, (K, M))
    fc = {"cp1": cps[0], "cp2": cps[1], "cp3": cps[2], "esn": esn, "lin": lin, "P_halla": P, "halla_raw": raw,
          "halla": raw + theta}
    return fc, P


class Effect(unittest.TestCase):
    def test_zero_when_net_equals_rule_mix(self):
        fc, _ = synth_fc()
        ef = N.effect(fc)
        self.assertLess(np.max(np.abs(ef["e_bp"])), 1e-9)
        self.assertLess(np.max(np.abs(ef["e_raw_bp"])), 1e-9)
        s = N.summarize(ef["e_bp"])
        self.assertLess(s["abs"]["max"], 1e-9)

    def test_sign_and_size(self):
        fc, P = synth_fc(net_offset=0.01)
        ef = N.effect(fc)
        w = P[..., 3:5].sum(-1)
        np.testing.assert_allclose(ef["e_raw_bp"], 1e4 * 0.01 * w, atol=1e-9)
        self.assertTrue(np.all(ef["e_raw_bp"] > 0))
        fc2, _ = synth_fc(net_offset=-0.02)
        self.assertTrue(np.all(N.effect(fc2)["e_raw_bp"] < 0))

    def test_clamped_effect_zero_when_both_above_one(self):
        fc, _ = synth_fc(net_offset=0.01)
        fc["halla"] = fc["halla_raw"] + 2.0  # both values far above 1
        ef = N.effect(fc)
        self.assertEqual(np.max(np.abs(ef["e_bp"])), 0.0)
        self.assertGreater(np.min(np.abs(ef["e_raw_bp"])), 0.0)

    def test_mix_without_net_ignores_net_weights(self):
        fc, P = synth_fc()
        P2 = P.copy()
        P2[..., 3:5] *= 7.0
        Q = np.stack([fc[e] for e in ("cp1", "cp2", "cp3", "esn", "lin")])
        np.testing.assert_allclose(N.mix_without_net(Q, P), N.mix_without_net(Q, P2), atol=1e-15)


class PublishFlips(unittest.TestCase):
    def test_identical_alt_no_flip(self):
        rng = np.random.default_rng(3)
        q = np.clip(0.8 + np.cumsum(rng.normal(0, 0.01, (300, 3)), 0), 0, 1)
        g = np.zeros(300, bool)
        g[50:200] = True
        r = N.publish_flips(q, q, g)
        self.assertEqual(r["flipped"], 0)
        self.assertGreater(r["material"], 0)

    def test_heartbeat_and_status_cadence(self):
        q = np.full((100, 2), 0.5)
        r = N.publish_flips(q, q, np.ones(100, bool))
        self.assertEqual(r["publishes"], 25)  # every 4 ticks
        self.assertEqual(r["material"], 0)
        r = N.publish_flips(q, q, np.zeros(100, bool))
        self.assertEqual(r["publishes"], 4)  # ticks 0, 30, 60, 90

    def test_lost_and_gained(self):
        q = np.full((20, 1), 0.5)
        alt = q.copy()
        q[10] = 0.53  # material against the last publish (0.5)
        alt[10] = 0.515  # not material
        r = N.publish_flips(q, alt, np.ones(20, bool))
        self.assertEqual((r["flipped_lost"], r["flipped_gained"]), (1, 0))
        self.assertEqual(r["ticks_lost"], [10])
        r = N.publish_flips(alt, q, np.ones(20, bool))
        self.assertEqual((r["flipped_lost"], r["flipped_gained"]), (0, 1))

    def test_level_offset_flips_only_against_shared_reference(self):
        q = np.full((40, 2), 0.5)
        alt = q - 0.02  # a constant 2 pp level difference, no movement
        r = N.publish_flips(q, alt, np.ones(40, bool))
        self.assertEqual(r["material"], 0)
        self.assertEqual(r["flipped_gained"], 39)  # declared: every tick after the first publish
        self.assertEqual(r["posthoc_own_ref"]["flipped"], 0)  # post hoc: mix_-net never moves against itself

    def test_tier_change_is_material_both_ways(self):
        q = np.full((20, 1), 0.5)
        alt = q + 0.1
        g = np.zeros(20, bool)
        g[5:] = True
        r = N.publish_flips(q, alt, g)
        self.assertGreaterEqual(r["material"], 1)
        self.assertEqual(r["flipped_lost"], 0)  # the tier change at tick 5 is material with either value


def synth_tape(K=900, M=3, seed=5):
    rng = np.random.default_rng(seed)
    tsa = np.full((K, M), 1e4) * (1 + 0.1 * rng.random(M))
    u = np.clip(0.85 + np.cumsum(rng.normal(0, 0.004, (K, M)), 0), 0.5, 0.999)
    u[400:460, 0] = np.linspace(u[399, 0], 0.999, 60)
    tba = u * tsa
    events = []
    for k in range(K):
        ev = []
        if rng.random() < 0.3:
            ev.append((int(rng.integers(0, M)), {"kind": "B" if rng.random() < 0.5 else "R", "assets": 1.0, "size": 0.01}))
        if rng.random() < 0.05:
            ev.append((int(rng.integers(0, M)), {"kind": "W", "assets": 5.0, "size": 0.2}))
        events.append(ev)
    return NS(t=np.arange(K) * 80.0, u=u, tsa=tsa, tba=tba, events=events)


class VaultSketchCopy(unittest.TestCase):
    def test_equals_vault_e_simulate(self):
        import vault_e as VE
        import vault_sim as V

        tf = synth_tape()
        rng = np.random.default_rng(9)
        q = np.clip(tf.u + 0.02 + 0.03 * rng.random(tf.u.shape), 0, 1.05)
        gate = np.zeros(len(tf.t), bool)
        gate[100:300] = True
        gate[380:700] = True
        trig = V.flow_triggers(tf)
        for mult in (1, 5):
            ref = VE.simulate(tf, VE.Arm("B", "forecast", floor=0.15, q=q, gate=gate), 2, trig, 0.0125 * mult)
            got = N.simulate_w5(tf, 2, trig, q, gate, 0.15, 0.0125 * mult)
            for k in ("stuck_min", "idle_pct", "withdrawable_pct", "runs", "failed_runs", "requests", "unserved_end"):
                self.assertEqual(got[k], ref[k], k)
            same = N.simulate_w5(tf, 2, trig, q, gate, 0.15, 0.0125 * mult, q_alt=q.copy())
            self.assertEqual(same["w5"]["runs_flipped"], 0)
            self.assertEqual(same["w5"]["pokes_flipped"], 0)
            self.assertEqual(same["w5"]["ph_own_pokes_flipped_gained"] + same["w5"]["ph_own_pokes_flipped_lost"], 0)
            off = N.simulate_w5(tf, 2, trig, q, gate, 0.15, 0.0125 * mult, q_alt=q - 0.0625)  # exact in binary: differences are unchanged
            self.assertEqual(off["runs"], ref["runs"])  # the counterfactual never changes the path
            self.assertEqual(off["w5"]["ph_own_pokes_flipped_gained"] + off["w5"]["ph_own_pokes_flipped_lost"], 0)
            self.assertGreater(same["w5"]["runs_open"], 0)
            self.assertEqual(same["runs"], ref["runs"])

    def test_large_alt_flips_something(self):
        import vault_sim as V

        tf = synth_tape(seed=6)
        q = np.clip(tf.u + 0.02, 0, 1)
        gate = np.ones(len(tf.t), bool)
        alt = np.clip(q + 0.25, 0, 1)
        r = N.simulate_w5(tf, 2, V.flow_triggers(tf), q, gate, 0.5, 0.0625, q_alt=alt)
        self.assertGreater(r["w5"]["pokes_flipped"] + r["w5"]["runs_flipped"], 0)


if __name__ == "__main__":
    unittest.main()
