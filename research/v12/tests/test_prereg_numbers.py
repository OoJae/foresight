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

    def test_format_check_catches_drift(self):
        PN.JSON_ENTRIES.append(("_probe", PN.RES, ["bank_protocols", "old", "episodes"], PN.INT, "703", PN.S01C, ""))
        try:
            self.assertIn("_probe", PN.build()["mismatches"])
        finally:
            PN.JSON_ENTRIES.pop()


if __name__ == "__main__":
    unittest.main()
