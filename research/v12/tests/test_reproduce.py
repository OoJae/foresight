"""Seen-data reproduction checks (need the twin cache, research/v12/cache/twin.pkl, written by `v12/twin.py`; skipped
without it): boot.py reproduces the red team's joint-block and week-block CIs on HALLA/CPg (build plan P6), and
netmarg.py gives 0 bp on the real twin when ESN and LIN are replaced by the rule mix."""
import os
import pickle
import sys
import unittest

import numpy as np

HERE = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, HERE)
import v12_common as VC  # noqa: E402

TWIN = os.path.join(VC.CACHE, "twin.pkl")


@unittest.skipUnless(os.path.exists(TWIN), "twin cache missing: run `.venv/bin/python v12/twin.py` first")
class Reproduce(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        VC.unlock(os.path.join(HERE, "boot.py"), os.path.join(HERE, "netmarg.py"), os.path.join(HERE, "twin.py"),
                  VC.__file__)
        cls.tw = pickle.load(open(TWIN, "rb"))

    def test_rt_cis_halla_cpg(self):
        import boot as B

        La, Lb = B.tape_pair(self.tw, "hold", "halla", "cp1")
        r = B.joint_block_ci(La, Lb, 256)
        self.assertEqual((round(r["lo"], 3), round(r["hi"], 3)), (0.961, 1.016))
        S = self.tw["bank_clean"]
        la, lb = B.bank_pair(self.tw, "bank_clean", "halla", "cp1")
        r = B.group_ci(la, lb, B.bank_groupings(S)["week_rt"])
        self.assertEqual((round(r["lo"], 3), round(r["hi"], 3)), (0.994, 1.016))

    def test_all_rt_targets(self):
        import boot as B

        chk = B.check_targets(B.reproduce(self.tw))
        bad = {k: v for k, v in chk.items() if not v["equal"]}
        self.assertEqual(bad, {})

    def test_netmarg_zero_on_twin_when_net_is_rule_mix(self):
        import netmarg as N

        fc = dict(self.tw["kelp"]["fc"][0])
        Q = np.stack([fc[e] for e in ("cp1", "cp2", "cp3", "esn", "lin")])
        mix_cp = N.mix_without_net(Q, fc["P_halla"])
        fc["esn"] = fc["lin"] = mix_cp
        theta = fc["halla"] - fc["halla_raw"]
        Q2 = np.stack([fc[e] for e in ("cp1", "cp2", "cp3", "esn", "lin")])
        fc["halla_raw"] = N.raw_mix(Q2, fc["P_halla"])
        fc["halla"] = fc["halla_raw"] + theta
        self.assertLess(float(np.max(np.abs(N.effect(fc)["e_bp"]))), 1e-8)

    def test_twin_parity_recorded(self):
        self.assertTrue(all(self.tw["parity_with_s01c"].values()))


if __name__ == "__main__":
    unittest.main()
