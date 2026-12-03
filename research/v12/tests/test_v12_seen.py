"""Seen-data checks for the DECLARE-3 analyses (need research/v12/cache/twin.pkl and the results files; each class skips
without them): parity.py's loop reproduces S0.1c's HALLA exactly on the real twin with clamping and rounding off
(build plan P6), the twin cache carries its provenance, E_chain has no look-ahead on KelpDAO's real CPg forecasts, and
the recorded results keep their own gate checks."""
import json
import os
import pickle
import sys
import unittest

import numpy as np

HERE = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, HERE)
import v12_common as VC  # noqa: E402

TWIN = os.path.join(VC.CACHE, "twin.pkl")
RES = lambda n: os.path.join(VC.RESULTS, n)  # noqa: E731


@unittest.skipUnless(os.path.exists(TWIN), "twin cache missing: run `.venv/bin/python v12/twin.py` first")
class ParityOnTwin(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        VC.unlock(os.path.join(HERE, "parity.py"), os.path.join(HERE, "twin.py"), VC.__file__)
        with open(TWIN, "rb") as f:
            cls.tw = pickle.load(f)

    def test_off_mode_reproduces_halla_exactly(self):
        import parity as PA

        with open(os.path.join(VC.ENSEMBLE, "train_choice.json")) as f:
            beta, alpha, gamma = json.load(f)["chosen"]["halla"]
        self.assertEqual(alpha, 0.0)
        book = PA.new_hbook("off")
        book_train = None
        for s in ("train", "hold", "kelp"):
            fc, y = self.tw[s]["fc"][0], self.tw[s]["ctx"][0]["y"]
            Q = np.stack([fc[e] for e in PA.EXPERTS])
            b = PA.copy.deepcopy(book_train) if s == "kelp" else book
            r = PA.halla_tape(Q, y, self.tw[s]["ctx"][0]["ids"], b, beta, gamma, "off")
            np.testing.assert_array_equal(r["q"], fc["halla"], s)
            np.testing.assert_array_equal(r["P"], fc["P_halla"], s)
            if s == "train":
                book_train = PA.copy.deepcopy(book)

    def test_twin_provenance_recorded(self):
        import twin

        self.assertEqual(twin.stale(self.tw), [])

    def test_echain_no_look_ahead_on_kelpdao_cpg(self):
        import vault_v12 as VV

        q = self.tw["kelp"]["fc"][0]["cp1"]
        ref = VV.echain(q)
        rng = np.random.default_rng(5)
        for cut in (100, 331, 347, 600):
            q2 = q.copy()
            q2[cut + 1:] = rng.random(q2[cut + 1:].shape)
            got = VV.echain(q2)
            np.testing.assert_array_equal(got["material"][:cut + 1], ref["material"][:cut + 1])
            np.testing.assert_array_equal(got["poke"][:cut + 2], ref["poke"][:cut + 2])


@unittest.skipUnless(os.path.exists(RES("parity.json")), "parity.py has not run")
class ParityResult(unittest.TestCase):
    def test_gate_and_shape(self):
        with open(RES("parity.json")) as f:
            r = json.load(f)
        self.assertTrue(all(r["off_equals_s01c"].values()))
        for s in ("train", "hold", "kelp"):
            self.assertEqual(set(r["sets"][s]["chain"]), {"cp1", "cp2", "cp3", "esn", "lin", "halla"} | (
                {"esn_frz"} if s != "train" else set()))
        self.assertEqual(set(r["kelpdao_tier_change_ticks"]), {"B|a", "B|b", "D|a", "D|b"})
        self.assertIsInstance(r["all_within_tolerance"], bool)


@unittest.skipUnless(os.path.exists(RES("vault_v12.json")), "vault_v12.py has not run")
class VaultResult(unittest.TestCase):
    def test_sketch_parity_and_quotes(self):
        import boot as BT

        with open(RES("vault_v12.json")) as f:
            r = json.load(f)
        self.assertTrue(r["sketch_parity_with_s01c_vault_json"]["equal"])
        for key in ("bank-clean_x1", "bank-clean_x5"):
            for name, c in r["sets"][key]["comparisons"].items():
                self.assertAlmostEqual(c["sign_p"], BT.sign_test(c["x_better"], c["differ"]), 12, name)
                self.assertEqual(c["x_better"] + c["x_worse"], c["differ"])
                self.assertIn("ci_week_iso", c)
                self.assertIn("ci_week_rt", c)
        self.assertIn("all_equal", r["red_team_reproduction"])


@unittest.skipUnless(os.path.exists(RES("w0_blind.json")), "w0_blind.py has not run")
class W0Result(unittest.TestCase):
    def test_shape(self):
        with open(RES("w0_blind.json")) as f:
            r = json.load(f)
        self.assertEqual(r["episodes_with_k95"] + len(r["excluded_no_k95"]), 398)
        for v in r["variants"].values():
            self.assertEqual(v["episodes"], r["episodes_with_k95"])


if __name__ == "__main__":
    unittest.main()
