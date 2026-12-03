"""tape_test.py on synthetic events (no tape, no seen data): the ring-word decoder, the chain's integer loss sum, coverage,
the tier timeline and its intervals, the winner rule, D-2's zero effect when the network lanes equal the rule mix, and
(when the synthetic fixture's Foundry outputs exist under reports/tmp/) that the recomputed scores equal Reproduce.t.sol's
own summary fields."""
import json
import os
import sys
import tempfile
import unittest

import numpy as np

HERE = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, HERE)
import tape_test as TT  # noqa: E402
import v12_common as VC  # noqa: E402


def word(c, lanes, s95=False, drain=False):
    w = (c & 0xFFFFFF) << 160
    w |= int(s95) << 184
    w |= int(drain) << 185
    for k, v in lanes.items():
        w |= (int(v) & 0xFFFF) << TT.LANE_BITS[k]
    return "0x%064x" % w


def scored_row(fr, T, m, y_q15, lanes, **kw):
    return {"run": 1, "fr": fr, "cycle": T, "tick": T, "event": "Scored", "slot": m, "kind": 3,
            "y": str(y_q15 * TT.WAD_PER_Q15), "committed": word(T - TT.H, lanes, **kw),
            "covered": y_q15 <= lanes["pub"]}


class Decode(unittest.TestCase):
    def test_lanes_and_scores(self):
        L = {"pub": 30000, "cp1": 29000, "cp2": 1, "cp3": 2, "esn": 40000, "lin": 3, "frz": 31000}
        rows = [scored_row("frLab", 9, 0, 29500, L, s95=True), scored_row("frLab", 9, 1, 32768, L, drain=True)]
        S = TT.scored(rows, "frLab")
        self.assertEqual(S["c"].tolist(), [1, 1])
        self.assertEqual(S["lanes"]["esn"].tolist(), [40000, 40000])
        self.assertEqual(S["lanes"]["frz"].tolist(), [31000, 31000])
        self.assertTrue(S["y_exact_q15"])
        self.assertEqual(S["s95"].tolist(), [True, False])
        self.assertEqual(S["drain"].tolist(), [False, True])
        sc = TT.score_fr(S, TT.PREDS_LAB)
        # loss10 on min(lane, 1): y 29500 vs pub 30000 -> 500; y 32768 vs 30000 -> 9 * 2768
        self.assertEqual(sc["pub"]["loss10_q15"], 500 + 9 * 2768)
        self.assertAlmostEqual(sc["pub"]["L90"], sc["pub"]["loss10_q15"] / 10 / TT.Q15_ONE, places=12)
        # ESN's lane above 1 is scored as 1: no loss at y = 1, 0.1 (1 - y) at y < 1
        self.assertEqual(sc["esn"]["loss10_q15"], 32768 - 29500)
        self.assertEqual(sc["esn"]["lane_above_1"], 2)
        self.assertEqual(sc["pub"]["coverage"], 0.5)
        self.assertEqual(sc["esn"]["coverage"], 1.0)

    def test_chain_checks(self):
        L = {"pub": 30000, "cp1": 29000, "cp2": 1, "cp3": 2, "esn": 3, "lin": 30500, "frz": 31000}
        rows = [scored_row("frLab", 9, 0, 29500, L), scored_row("frLab", 10, 0, 31000, L)]
        S = TT.scored(rows, "frLab")
        sc = TT.score_fr(S, TT.PREDS_LAB)
        l10 = sc["pub"]["loss10_q15"]
        fr = {"scoredLabels": 2, "loss10PublishedWad": str(l10 * TT.WAD_PER_Q15), "coverageBps": 5000,
              "lossRatioEnsOverCp1X1e4": l10 * 10_000 // sc["cp1"]["loss10_q15"]}
        self.assertTrue(all(TT.chain_checks(S, sc, fr).values()))
        fr["coverageBps"] = 5001
        self.assertFalse(TT.chain_checks(S, sc, fr)["coverage_bps_equal"])


class Tiers(unittest.TestCase):
    def test_intervals_and_rgate(self):
        rows = [{"fr": "frLab", "event": "TierChanged", "tick": t, "from": f, "to": to, "reason": r, "ratio": "0",
                 "coverage": "0", "eMin": "0"}
                for t, f, to, r in ((334, 0, 1, 0), (350, 1, 2, 5), (376, 2, 0, 4))]
        ch = TT.tier_changes(rows, "frLab")
        g = TT.gate_summary(ch, 400, {"change_ticks": {"d43_hcap": [333, 375], "off": [333, 375]}})
        self.assertEqual(g["open_change_ticks_fr"], [334, 376])
        self.assertEqual(g["tier_at_rgate_fr_ticks"], [1, 2, 2])
        self.assertEqual(g["tier_at_rgate_twin_ticks"], [1, 2, 2])  # FR ticks 348, 359, 368
        self.assertEqual(g["earned_intervals_fr"][0]["from_fr"], 350)
        self.assertEqual(g["earned_intervals_fr"][0]["to_fr"], 376)
        self.assertTrue(g["vs_expected"]["d43_hcap"]["equal_in_twin_numbering"])
        self.assertFalse(g["vs_expected"]["d43_hcap"]["equal_as_raw_ticks"])
        self.assertEqual(g["intervals"][0]["open_utc"], "19:27:42")  # 12:02:22 + 80 x 334 s
        self.assertEqual(TT.utc(0), "12:02:22")


class Earned(unittest.TestCase):
    def test_earned_needs_an_open_gate_and_resets_when_closed(self):
        """DECLARE-8: E >= 10 while CLOSED does not carry into the next open interval (spec 4.3)."""
        import math

        steps = np.arange(9, 19)
        lnE = np.log([1, 12, 12, 8, 8, 11, 6, 4, 11, 11])  # E >= 10 at 10-11 (closed), again at 14 and 17 (open)
        ep = {"steps": steps, "x": np.zeros(10), "path": lnE}
        tier = {int(t): (1 if t >= 12 else 0) for t in steps}
        out = TT.eproc_summary(ep, None, tier)
        self.assertEqual(out["first_E_ge_10_tick_fr"], 10)
        self.assertEqual(out["recomputed_earned_ticks_fr"], [[14, 15], [17, 18]])
        self.assertAlmostEqual(out["log10E_max"], math.log10(12))


class Vault(unittest.TestCase):
    def arm(self, stuck, idle):
        return {"stuckSeconds": stuck, "idleBps": idle}

    def test_winner_rule(self):
        self.assertFalse(TT.beats(self.arm(72, 685), self.arm(72, 672))["x_beats_y"])  # a tie on stuck time
        self.assertTrue(TT.beats(self.arm(0, 650), self.arm(72, 600))["x_beats_y"])  # +0.5 pp exactly is allowed
        self.assertFalse(TT.beats(self.arm(0, 651), self.arm(72, 600))["x_beats_y"])


class D2(unittest.TestCase):
    def test_zero_when_network_equals_rule_mix(self):
        m = np.array([[30000, 20000, 10000, 32768, 32768]], float)
        q = {"cp1": 28000, "cp2": 29000, "cp3": 30000}
        mix3 = (m[0, :3] * np.array([q["cp1"], q["cp2"], q["cp3"]])).sum() / m[0, :3].sum()
        C = {10: {"pub": np.array([round(mix3) + 100.0]), "cp1": np.array([28000.0]), "cp2": np.array([29000.0]),
                  "cp3": np.array([30000.0]), "esn": np.array([mix3]), "lin": np.array([mix3])}}
        out = TT.d2_effect(C, {9: m}, {9: 1})
        self.assertEqual(out["market_ticks"], 1)
        self.assertLess(out["abs_bp"]["max"], 1e-9)

    def test_left_out_without_previous_step(self):
        C = {9: {k: np.array([30000.0]) for k in ("pub", "cp1", "cp2", "cp3", "esn", "lin")},
             10: {k: np.array([30000.0]) for k in ("pub", "cp1", "cp2", "cp3", "esn", "lin")}}
        out = TT.d2_effect(C, {9: np.ones((1, 5))}, {})
        self.assertEqual(out["left_out_market_ticks"], 1)


FIX = os.path.join(VC.ROOT, "reports/tmp/reproduce-fixture-events.jsonl")


@unittest.skipUnless(os.path.exists(FIX) and os.path.exists(os.path.join(VC.ROOT, "reports/tmp/reproduce-fixture.json")),
                     "synthetic fixture outputs (reports/tmp/, git-ignored) missing")
class Fixture(unittest.TestCase):
    def test_fixture_scores_equal_reproduce_summary(self):
        res = TT.run(TT.FIXTURE, seen=False)
        self.assertNotIn("stop", res)
        for k, v in res["checks"].items():
            if isinstance(v, dict):
                self.assertTrue(all(v.values()), k)
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, "x.json"), "w") as f:
                json.dump(VC.clean(res), f)


if __name__ == "__main__":
    unittest.main()
