"""DECLARE.md and its record (FV5): the declaration is unchanged since it was hashed, every declared script still has a
declared hash, and every script that unlocks seen data is declared as it is now."""
import json
import os
import re
import sys
import tempfile
import unittest

HERE = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, HERE)
import v12_common as VC  # noqa: E402

CORE = ("v12_common.py", "twin.py", "boot.py", "netmarg.py", "gate_onsets.py")


class Declare(unittest.TestCase):
    def test_record_and_hash(self):
        rec = json.load(open(VC.DECLARE_REC))
        decl = rec["declarations"]
        self.assertEqual(decl[0]["file"], "research/v12/DECLARE.md")
        for d in decl:
            self.assertEqual(VC.sha256(os.path.join(VC.ROOT, d["file"])), d["sha256"], d["file"])
            self.assertRegex(d["created_utc"], r"^\d{4}-\d\d-\d\dT")

    def test_core_scripts_listed(self):
        listed = VC.declared_hashes(open(VC.DECLARE).read())
        for f in CORE:
            self.assertIn(f"research/v12/{f}", listed)

    def test_declared_scripts_unchanged(self):
        listed = VC.check_declarations()
        for path, hashes in listed.items():
            p = os.path.join(VC.ROOT, path)
            self.assertTrue(os.path.exists(p), path)
            self.assertIn(VC.sha256(p), hashes, f"{path} changed after it was declared")

    def test_every_unlocking_script_declared(self):
        listed = VC.check_declarations()
        for f in sorted(os.listdir(HERE)):
            if not f.endswith(".py"):
                continue
            text = open(os.path.join(HERE, f)).read()
            if re.search(r"VC\.unlock\(", text):
                self.assertIn(VC.sha256(os.path.join(HERE, f)), listed.get(f"research/v12/{f}", set()), f)

    def test_unlock_refuses_undeclared_script(self):
        with tempfile.NamedTemporaryFile("w", suffix=".py", dir=HERE, delete=False) as t:
            t.write("# not declared\n")
        try:
            with self.assertRaises(SystemExit):
                VC.unlock(t.name)
        finally:
            os.unlink(t.name)


if __name__ == "__main__":
    unittest.main()
