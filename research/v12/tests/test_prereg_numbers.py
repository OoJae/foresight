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

    def test_format_check_catches_drift(self):
        PN.JSON_ENTRIES.append(("_probe", PN.RES, ["bank_protocols", "old", "episodes"], PN.INT, "703", PN.S01C, ""))
        try:
            self.assertIn("_probe", PN.build()["mismatches"])
        finally:
            PN.JSON_ENTRIES.pop()


if __name__ == "__main__":
    unittest.main()
