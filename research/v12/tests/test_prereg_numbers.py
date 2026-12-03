"""prereg_numbers.py: every checked number still equals its source as quoted, and every entry carries a study label."""
import os
import sys
import unittest

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))
import prereg_numbers as PN  # noqa: E402


class PreregNumbers(unittest.TestCase):
    def test_no_mismatch_and_labels(self):
        res = PN.build()
        self.assertEqual(res["mismatches"], [])
        ids = [e["id"] for e in res["numbers"]]
        self.assertEqual(len(ids), len(set(ids)))
        for e in res["numbers"]:
            self.assertTrue(e["study"], e["id"])
            self.assertTrue(e["source"], e["id"])

    def test_chain_rows_carry_a_chain_label(self):
        res = PN.build()
        for e in res["numbers"]:
            if e["id"].startswith("parity.") and e["id"].endswith("_chain"):
                self.assertIn("chain-semantics", e["study"], e["id"])
                self.assertIn("spec D24", e["study"], e["id"])
            if e["id"].startswith("parity_d43.") and not e["id"].endswith("_float"):
                self.assertIn("spec D43", e["study"], e["id"])
                self.assertIn("POST HOC", e["study"], e["id"])
            if e["id"].endswith("_off") or e["id"].endswith("_float"):
                self.assertIn("float twin", e["study"], e["id"])

    def test_fuzz_runs_not_verified(self):
        e = {x["id"]: x for x in PN.build()["numbers"]}["fuzz.runs"]
        self.assertFalse(e["checked"])
        self.assertIsNone(e["matches"])
        self.assertIn("NOT VERIFIED", e["note"])

    def test_e_chain_share_is_labelled_an_upper_bound(self):
        e = {x["id"]: x for x in PN.build()["numbers"]}
        self.assertIn("UPPER BOUND", e["vault.e_chain.pokes_executed"]["note"])
        self.assertLessEqual(e["vault.e_chain.exclusive_executed"]["value"], e["vault.e_chain.pokes_executed"]["value"])

    def test_non_numeric_quotes_keep_their_source_object(self):
        e = {x["id"]: x for x in PN.build()["numbers"]}
        for i in ("vault.e_minus_a.favour", "vault.c2_vs_a.x5", "vault.c2_vs_a.x1", "vault.e_chain_minus_a.x1.favour"):
            self.assertIsNone(e[i]["value"], i)
            sv = e[i]["source_value"]
            self.assertIsInstance(sv, dict, i)
            self.assertTrue(e[i]["text"].startswith(f"{sv['x_better']} of"), i)
            self.assertTrue(e[i]["text"].endswith(f" {sv['differ']}"), i)
        # a plain number formatted from an object keeps the number only
        self.assertNotIn("source_value", e["vault.c2_minus_a.x1.idle_pp"])
        self.assertIsInstance(e["vault.c2_minus_a.x1.idle_pp"]["value"], float)

    def test_max_over(self):
        e = {x["id"]: x for x in PN.build()["numbers"]}["parity_d44.eproc_max_diff_2dp"]
        self.assertEqual(len(e["max_over"]), 3)
        self.assertIn(e["source"], e["max_over"])
        d = PN._json("research/v12/results/parity_d43.json")
        vals = [PN.get(d, p.split("#/", 1)[1].split("/")) for p in e["max_over"]]
        self.assertEqual(e["value"], max(vals))
        self.assertEqual(f"{max(vals):.2f}", e["text"])
        self.assertIn("d43_hcap", e["source"])
        self.assertEqual(e["study"], PN.S01E_D44)

    def test_float_e_peak(self):
        e = {x["id"]: x for x in PN.build()["numbers"]}["parity.kelp.E_peak_float"]
        self.assertTrue(e["matches"])
        self.assertIn("float twin", e["study"])
        self.assertIn("/off/", e["source"])

    def test_d9_tolerances(self):
        """The thresholds the README quotes; parity.json (declared run) and parity_d43.json (DECLARE-5) record the same."""
        a = PN._json("research/v12/results/parity.json")["tolerances"]
        b = PN._json("research/v12/results/parity_d43.json")["tolerances"]
        self.assertEqual(a, b)
        e = {x["id"]: x for x in PN.build()["numbers"]}
        for i, t in (("d9.tolerance.l90", "0.1%"), ("d9.tolerance.coverage_pp", "0.2"), ("d9.tolerance.log10E", "0.05")):
            self.assertTrue(e[i]["matches"], i)
            self.assertEqual(e[i]["text"], t)
            self.assertIn("D-9 tolerance", e[i]["study"])

    def test_holdout_l90_two_decimals(self):
        """Spec section 11's 'Fixed-point parity' wording quotes the holdout at +0.03%: parity_d44.hold.ens_l90 rounded."""
        e = {x["id"]: x for x in PN.build()["numbers"]}
        r, full = e["parity_d44.hold.ens_l90_2dp"], e["parity_d44.hold.ens_l90"]
        self.assertTrue(r["matches"])
        self.assertEqual(r["text"], "+0.03%")
        self.assertEqual(r["source"], full["source"])
        self.assertEqual(r["value"], full["value"])
        self.assertEqual(f"{100 * full['value']:+.2f}%", r["text"])
        self.assertEqual(r["study"], PN.S01E_D44)
        self.assertIn("POST HOC", r["study"])

    def test_sabotage_counts(self):
        """D37's counts are reports/sabotage.json's values as written there, with the Foundry sabotage label."""
        s = PN._json("reports/sabotage.json")
        e = {x["id"]: x for x in PN.build()["numbers"]}
        g = e["sabotage.gate_leaves_calibrated_ticks"]
        self.assertEqual(g["value"], s["gateLeavesCalibratedAfterTicks"])
        self.assertEqual(g["text"], str(s["gateLeavesCalibratedAfterTicks"]))
        w = s["hedgeWeightBelow5pctAfterTicks"]
        self.assertEqual(len(w), 3)
        for i, ticks in enumerate(w):
            m = e[f"sabotage.esn_hedge_below_5pct_ticks.m{i}"]
            self.assertEqual(m["value"], ticks)
            self.assertEqual(m["text"], str(ticks))
            self.assertTrue(m["source"].endswith(f"/hedgeWeightBelow5pctAfterTicks/{i}"))
        rg = e["sabotage.esn_hedge_below_5pct_ticks.range"]
        self.assertEqual(rg["text"], f"{min(w)}-{max(w)}")
        self.assertIsNone(rg["value"])
        self.assertEqual(rg["source_value"], w)
        z = e["sabotage.esn_committed_zero"]
        self.assertEqual(z["text"], s["esnCommittedZero"])
        self.assertIsNone(z["value"])
        self.assertEqual(z["source_value"], s["esnCommittedZero"])
        for x in (g, rg, z, *(e[f"sabotage.esn_hedge_below_5pct_ticks.m{i}"] for i in range(3))):
            self.assertTrue(x["matches"], x["id"])
            self.assertEqual(x["study"], "Foundry (sabotage test, D37)", x["id"])
            self.assertTrue(x["source"].startswith("reports/sabotage.json#/"), x["id"])
            self.assertIn("synthetic fixture", x["note"], x["id"])
        t = e["sabotage.threshold.esn_hedge_weight_pct"]
        self.assertTrue(t["matches"])
        self.assertEqual(t["text"], "5%")

    def test_step5_entries_carry_their_venue(self):
        """Step 5's numbers (Foundry replay, TAPE-TEST runs 1 and 2; the Mini and the demo, DEMO) carry the venue in
        their label; KelpDAO-only ratios carry spec 11's qualifier; the verdict is reproduce.json's."""
        e = {x["id"]: x for x in PN.build()["numbers"]}
        step5 = [x for x in e.values() if x["id"].split(".")[0] in
                 ("reproduce", "rgate", "tapetest", "rtape", "mini", "scan", "demo")]
        self.assertGreater(len(step5), 100)
        for x in step5:
            self.assertIn("Foundry", x["study"], x["id"])
            if x["id"].split(".")[0] in ("mini", "scan", "demo"):
                self.assertIn("DEMO, no claims", x["study"], x["id"])
            else:
                self.assertIn("TAPE-TEST", x["study"], x["id"])
                self.assertIn("seen data, descriptive", x["study"], x["id"])
            self.assertTrue(x["matches"], x["id"])
        for i in ("reproduce.frLab.ens_cp1", "reproduce.frLab.ens_cp1_3dp", "tapetest.d10.esn_cp1", "tapetest.d10.cp3_cp1",
                  "tapetest.ens_cp1.j256.lo", "tapetest.ens_cp1.j256.hi"):
            self.assertIn("one day, a shock where the fast rule CP3 also wins", e[i]["note"], i)
        r1 = PN._json("reports/reproduce.json")
        self.assertEqual(e["reproduce.run1.verdict_b_wins"]["text"], str(r1["verdictBWins"]).lower())
        self.assertEqual(e["reproduce.run1.B.stuck_s"]["value"], 72)
        self.assertEqual(e["reproduce.frLab.ens_cp1"]["text"], f"{r1['frs']['frLab']['lossRatioEnsOverCp1X1e4'] / 1e4:.4f}")
        self.assertIn("NOT ENS/ENS-FRZ", e["reproduce.frLab.ens_frz_lane"]["note"])
        self.assertIn("POST HOC", e["tapetest.frLab.earned_recomputed_from"]["study"])
        self.assertIn("conditionally better", e["tapetest.frLab.earned.from_tick"]["note"])
        self.assertIn("estimate", e["mini.lreact.frLab"]["note"])

    def test_format_check_catches_drift(self):
        PN.JSON_ENTRIES.append(("_probe", PN.RES, ["bank_protocols", "old", "episodes"], PN.INT, "703", PN.S01C, ""))
        try:
            self.assertIn("_probe", PN.build()["mismatches"])
        finally:
            PN.JSON_ENTRIES.pop()


if __name__ == "__main__":
    unittest.main()
