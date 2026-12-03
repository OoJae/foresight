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

    def test_format_check_catches_drift(self):
        PN.JSON_ENTRIES.append(("_probe", PN.RES, ["bank_protocols", "old", "episodes"], PN.INT, "703", PN.S01C, ""))
        try:
            self.assertIn("_probe", PN.build()["mismatches"])
        finally:
            PN.JSON_ENTRIES.pop()


if __name__ == "__main__":
    unittest.main()
