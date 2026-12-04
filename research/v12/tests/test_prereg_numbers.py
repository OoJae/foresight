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

    def test_vault_pairs_by_the_rule(self):
        """Every ordered pair by spec 8's rule, from reproduce*.json: in run 1 only B and D against C2 meet it, in run 2
        only E against B and against D; the results document's section 6 says "meets" for exactly those rows."""
        import re

        beats = lambda x, y: x["stuckSeconds"] < y["stuckSeconds"] and x["idleBps"] <= y["idleBps"] + 50  # noqa: E731
        short = lambda k: k.split()[0]  # noqa: E731
        meets = set()
        for run, path in ((1, "reports/reproduce.json"), (2, "reports/reproduce-run2.json")):
            arms = PN._json(path)["arms"]
            meets |= {(run, short(a), short(b)) for a in arms for b in arms if a != b and beats(arms[a], arms[b])}
        self.assertEqual(meets, {(1, "B", "C2"), (1, "D", "C2"), (2, "E", "B"), (2, "E", "D")})
        sec = PN.md_section("docs/research/RESULTS-v1.2.md", "## 6.")
        rows = re.findall(r"^\| (\w+) vs (\w+)( \(run 2\))? \|.*\| ([^|]+) \|$", sec, re.M)
        self.assertGreaterEqual(len(rows), 11)
        for x, y, run2, verdict in rows:
            run = 2 if run2 else 1
            self.assertEqual(verdict.strip().startswith("meets"), (run, x, y) in meets, (x, y, verdict))
        e = {x["id"]: x for x in PN.build()["numbers"]}
        for i, t in (("reproduce.run1.b_minus_a.idle_pp", "+0.82"), ("reproduce.run1.d_minus_a.idle_pp", "+0.69"),
                     ("reproduce.run1.c2_minus_a.idle_pp", "+3.34"), ("reproduce.run1.b_minus_c2.idle_pp", "-2.52"),
                     ("reproduce.run1.d_minus_c2.idle_pp", "-2.65"), ("reproduce.run2.e_minus_b.idle_pp", "+0.25"),
                     ("reproduce.run2.e_minus_d.idle_pp", "+0.38")):
            self.assertTrue(e[i]["matches"], i)
            self.assertEqual(e[i]["text"], t)
            self.assertIn("not a C8 verdict", e[i]["note"], i)

    def test_coverage_four_decimals(self):
        """coverageBps 9007 is floored: 2,905 / 3,225 rounds to 0.9008, which the results document quotes."""
        e = {x["id"]: x for x in PN.build()["numbers"]}
        self.assertEqual(e["tapetest.frLab.coverage_4dp"]["text"], "0.9008")
        self.assertEqual(f"{2905 / 3225:.4f}", "0.9008")
        self.assertIn("FLOORED", e["reproduce.frLab.coverage"]["note"])
        doc = PN._text("docs/research/RESULTS-v1.2.md")
        self.assertNotIn("0.9007 (2,905", doc)
        self.assertIn("0.9008 (2,905 of 3,225", doc)

    def test_mini_onchain_entries(self):
        """The Mini on chain: onchain.* entries carry "On-chain, Mini (DEMO)", clockreplay.* the clock replay's POST HOC
        label; O4's miss, the recomputed trace hashes and the records' own fields agree."""
        e = {x["id"]: x for x in PN.build()["numbers"]}
        doc_ids = {d[0] for d in PN.DOC_CHECKS}
        on = [x for x in e.values() if x["id"].startswith("onchain.")]
        cr = [x for x in e.values() if x["id"].startswith("clockreplay.")]
        self.assertGreater(len(on), 100)
        self.assertGreater(len(cr), 30)
        for x in on:
            self.assertEqual(x["study"], "On-chain, Mini (DEMO)", x["id"])
            self.assertTrue(x["matches"], x["id"])
            if x["id"] not in doc_ids:
                self.assertIn("NOT live", x["note"], x["id"])
                self.assertIn("DEMO, no claims", x["note"], x["id"])
        for x in cr:
            self.assertTrue(x["study"].startswith("Foundry clock replay"), x["id"])
            self.assertIn("POST HOC", x["study"], x["id"])
            self.assertIn("DEMO, no claims", x["study"], x["id"])
            self.assertTrue(x["matches"], x["id"])
        # misses first: O4's acceptance
        self.assertIs(e["onchain.trace.equal_to_rehearsal"]["value"], False)
        self.assertEqual(e["onchain.trace.hash_recomputed"]["text"], e["onchain.trace.hash"]["text"])
        self.assertEqual(e["mini.trace.hash_recomputed"]["text"], e["mini.trace.hash"]["text"])
        self.assertNotEqual(e["onchain.trace.hash"]["text"], e["mini.trace.hash"]["text"])
        self.assertEqual(e["clockreplay.inputs.hash"]["text"], e["onchain.trace.hash"]["text"])
        self.assertEqual((e["onchain.trace.events"]["value"], e["mini.trace.events"]["value"]), (949, 951))
        oc = PN._json(PN.OC)
        self.assertEqual(sum(oc["trace"]["counts"].values()), 949)
        self.assertEqual((e["onchain.trace.first_difference.ttl"]["text"], e["mini.trace.first_difference.ttl"]["text"]),
                         ("648", "640"))
        self.assertEqual(e["onchain.trace.count.RRPoked"]["text"], "0")
        # the records' own fields: the skips' blocks short, the runs' request ids by index
        for i in range(3):
            self.assertEqual(e[f"onchain.skip.{i}.blocks_short"]["value"], oc["pokeSkips"][i]["rrB"]["blocksShort"])
        for i, (arm, rid, status, *_rest) in enumerate(PN.RUNS):
            r = oc["rebalanceLoops"][i]
            self.assertEqual((r["arm"], r["requestId"], r["callback"]["statusName"]), (arm, rid, status))
        self.assertEqual(e["onchain.registry.tape_hash"]["text"], "not a PreRegistry entry")
        self.assertEqual(e["onchain.o3.commits_match_sources"]["text"], "12 of 12")
        self.assertEqual(e["onchain.gate.source_tick"]["value"], PN._json(PN.MJ)["tierChanges"][0]["sourceTick"])

    def test_results_document(self):
        """RESULTS-v1.2.md: its registry count is the build's; section 10.4 gives every showcase leg's hash in order;
        the hashes section 9 lists under PREREG 9 are in their sources."""
        import hashlib
        import re

        n = PN.build()["numbers"]
        doc = PN._text("docs/research/RESULTS-v1.2.md")
        m = re.search(r"\((\d[\d,]*)\s+entries:\s+(\d[\d,]*)\s+checked\s+and\s+matching,\s+(\d+)\s+informational", doc)
        self.assertIsNotNone(m)
        self.assertEqual([int(g.replace(",", "")) for g in m.groups()],
                         [len(n), sum(1 for x in n if x["checked"] and x["matches"]), sum(1 for x in n if not x["checked"])])
        sec = PN.md_section("docs/research/RESULTS-v1.2.md", "### 10.4")
        for loop in PN._json(PN.OC)["showcase"]:
            pos = [sec.find(leg["tx"]) for leg in loop["legs"]]
            self.assertTrue(all(p >= 0 for p in pos), loop["label"])
            self.assertEqual(pos, sorted(pos), loop["label"])
        hashes = set(re.findall(r"`(?:0x)?([0-9a-f]{64})`", PN.md_section("docs/research/RESULTS-v1.2.md", "## 9.")))
        sources = " ".join(PN._text(p) for p in ("reports/warmstart/fr-lab.initstate.json",
                                                 "reports/warmstart/fr-base.initstate.json",
                                                 "reports/warmstart/fr-e.initstate.json", "reports/reproduce.json",
                                                 "reports/mini/mini.json", "reports/mini-state/initstate.json")).lower()
        for p in ("reports/reproduce/events.jsonl", "reports/reproduce/events-run2.jsonl"):
            with open(os.path.join(PN.VC.ROOT, p), "rb") as f:
                sources += " " + hashlib.sha256(f.read()).hexdigest()
        self.assertGreaterEqual(len(hashes), 13)
        for h in hashes:
            self.assertIn(h, sources, h)

    def test_mini_wording_in_results_and_submission(self):
        """Phase K (the orchestrator's decisions after the phase J verification): spec 11's "On-chain replay" labels
        the Mini (the internal name only as the registry's study name); every sentence that gives a clock-replay number
        says "post hoc", after O4's miss; the cross bit is "not set" only for the runs behind the pre-registered checks;
        FR-MAIN gets no promise; the clock replay's numbers are the registry's."""
        import re

        e = {x["id"]: x for x in PN.build()["numbers"]}
        res = PN._text("docs/research/RESULTS-v1.2.md")
        sub = PN._text("docs/SUBMISSION.md")
        flat = lambda t: re.sub(r"\s+", " ", t)  # noqa: E731
        self.assertNotIn("On-chain, Mini (DEMO)", sub)
        self.assertIn("On-chain replay (the Mini; no claims)", sub)
        # in RESULTS the internal name appears only where it is named as the registry's / record's study name
        for m in re.finditer(r"On-chain, Mini \(DEMO\)", flat(res)):
            ctx = flat(res)[max(0, m.start() - 160):m.start()]
            self.assertRegex(ctx, r"internal", ctx)
        for doc in (res, sub):
            self.assertNotIn("no Foundry run sets it", doc)
            self.assertNotIn("no Foundry run so far set", doc)
            self.assertNotIn("every Foundry replay so far", doc)
            self.assertNotIn("never overrides the team's schedule", doc)
        # FR-MAIN: conditional only (decision 3), in the pasted text (from the BUIDL name on; the usage note is not pasted)
        pasted = flat(sub[sub.index("**BUIDL name:**"):])
        self.assertIn("FR-MAIN, the mainnet shadow, is ready to deploy; not live yet.", pasted)
        self.assertNotRegex(pasted, r"(?i)(FR-MAIN|mainnet)[^.]*\bwill\b")
        self.assertNotRegex(pasted, r"(?i)once (it is |FR-MAIN is )?deployed")
        # the worst-case rule beside spec 11's Worst-case sentence (decision 2)
        self.assertIn("Foresight never overrides the team scheduler's own minimum gap. A poke can make the team's "
                      "strategy run sooner than its own schedule would, at most once per its minimum gap and only while "
                      "the gate is open.", flat(sub))

        def sentences_with(text, needle):
            out, i = [], text.find(needle)
            while i >= 0:
                a = max(text.rfind(". ", 0, i), text.rfind("| ", 0, i))
                b = [j for j in (text.find(". ", i), text.find(" |", i)) if j >= 0]
                out.append(text[a + 2: min(b) if b else len(text)])
                i = text.find(needle, i + 1)
            return out

        # SUBMISSION "Why the trace differs": the miss first, then each post-hoc number with "post hoc" in its sentence
        s = flat(sub)
        why = s[s.index("**Why the trace differs"):s.index("**In our simulations (S0.1c")]
        self.assertLess(why.index("stays MISSED"), why.index("949"))
        for n in ("949 on-chain events", "921 of 921", "2 events still differ", "ticks 68 and 84"):
            self.assertIn(n, why)
            for sent in sentences_with(why, n):
                self.assertRegex(sent, r"(?i)post hoc", (n, sent))
        # RESULTS 10.8: the miss first; its prose and table header say post hoc
        sec = flat(PN.md_section("docs/research/RESULTS-v1.2.md", "### 10.8"))
        self.assertLess(sec.index("stays MISSED"), sec.index("949"))
        self.assertIn("| Replay (Foundry clock replay; post hoc) |", sec)
        prose = sec[sec.index("**What this shows"):]
        self.assertLess(prose.index("stays MISSED"), prose.index("949"))
        for n in ("949 on-chain events", "921 of 921"):
            self.assertIn(n, prose)
            for sent in sentences_with(prose, n):
                self.assertRegex(sent, r"(?i)post hoc", (n, sent))
        # the numbers these sentences give are the registry's
        self.assertEqual(e["clockreplay.inputs.hash"]["text"], e["onchain.trace.hash"]["text"])
        self.assertTrue(e["onchain.trace.hash"]["text"].startswith("0x0c7a1cbe"))
        self.assertTrue(e["onchain.trace.hash"]["text"].endswith("fe85"))
        self.assertEqual(e["onchain.trace.events"]["value"], 949)

    def test_format_check_catches_drift(self):
        PN.JSON_ENTRIES.append(("_probe", PN.RES, ["bank_protocols", "old", "episodes"], PN.INT, "703", PN.S01C, ""))
        try:
            self.assertIn("_probe", PN.build()["mismatches"])
        finally:
            PN.JSON_ENTRIES.pop()


if __name__ == "__main__":
    unittest.main()
