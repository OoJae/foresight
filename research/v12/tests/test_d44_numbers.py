"""Spec D44 (POST HOC; ADDENDUM-D44.md): every D44 number quoted in docs/research/S0.1e-v12-tooling.md section 16, in
ADDENDUM-D44.md and in prereg_numbers.json equals DECLARE-5's rows in results/parity_d43.json (d43_hcap under the
declared metric; the float twin's `off` rows and parity.json's declared D24 rows where they are quoted beside them; the
raw-lane rows where they are quoted as information). No number is recomputed from a tape."""
import json
import math
import os
import re
import sys
import unittest

HERE = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
sys.path.insert(0, HERE)
import v12_common as VC  # noqa: E402

PD = os.path.join(VC.RESULTS, "parity_d43.json")
PY = os.path.join(VC.RESULTS, "parity.json")
S01E = os.path.join(VC.ROOT, "docs", "research", "S0.1e-v12-tooling.md")
ADD = os.path.join(HERE, "ADDENDUM-D44.md")
PN = os.path.join(HERE, "prereg_numbers.json")
LABEL = "S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)"
SETS = ("kelp", "train", "hold")


def _t(p: str) -> str:
    with open(p) as f:
        return f.read()


def _j(p: str):
    return json.loads(_t(p))


def norm(t: str) -> str:
    return t.replace("−", "-").replace(" ", " ")


def section(text: str, n: int) -> str:
    m = re.search(rf"^## {n}\. .*?(?=^## {n + 1}\. |\Z)", text, re.M | re.S)
    return m.group(0) if m else ""


def expected() -> dict:
    """text -> where it comes from, each formatted from parity_d43.json (and parity.json) here."""
    d = _j(PD)
    py = _j(PY)
    dec = {s: d["sets"][s]["declared"] for s in SETS}
    h = {s: dec[s]["d43_hcap"] for s in SETS}
    ep = d["eprocess_scaled_ens_vs_cp1"]
    out = {}
    for s in SETS:
        out[f"{100 * h[s]['halla']['rel']:+.3f}%"] = f"{s} ENS L90 change"
        out[f"{h[s]['halla']['cov_alt']:.4f}"] = f"{s} ENS coverage"
        out[f"{h[s]['halla']['cov_ref']:.4f}"] = f"{s} ENS coverage, float"
        out[f"{ep[s]['d43_hcap']['max_abs_diff_log10E']:.3f}"] = f"{s} e-process gap"
    k = "kelp"
    r = dec[k]["esn_over_esn_frz"]["d43_hcap"]
    out[f"{r['alt']:.4f}"] = "KelpDAO ESN/ESN-FRZ"
    out[f"{r['ref']:.4f}"] = "KelpDAO ESN/ESN-FRZ, float"
    out[f"{100 * r['rel']:+.2f}%"] = "KelpDAO ESN/ESN-FRZ change"
    rh = dec["hold"]["esn_over_esn_frz"]["d43_hcap"]
    out[f"{rh['alt']:.4f}"] = "holdout ESN/ESN-FRZ"
    out[f"{rh['ref']:.4f}"] = "holdout ESN/ESN-FRZ, float"
    out[f"{h[k]['halla']['L90_alt'] / h[k]['cp1']['L90_alt']:.4f}"] = "KelpDAO ENS/CP1"
    out[f"{h[k]['halla']['L90_ref'] / h[k]['cp1']['L90_ref']:.4f}"] = "KelpDAO ENS/CP1, float"
    out[f"{ep[k]['d43_hcap']['log10E_max']:.3f}"] = "KelpDAO peak log10 E"
    out[f"{ep[k]['off']['log10E_max']:.3f}"] = "KelpDAO peak log10 E, float"
    # the R-PARITY sentence's roundings of the same rows (spec section 11 "Fixed-point parity"), and the declared D24
    # result quoted before them
    out[f"{h[k]['halla']['cov_alt']:.3f}"] = "KelpDAO ENS coverage, 3 decimals"
    out[f"{100 * h['train']['halla']['rel']:+.2f}%"] = "july-train ENS L90, 2 decimals"
    out[f"{100 * h[k]['halla']['rel']:+.2f}%"] = "KelpDAO ENS L90, 2 decimals"
    out[f"{100 * h['hold']['halla']['rel']:+.2f}%"] = "holdout ENS L90, 2 decimals"
    out[f"{max(ep[s]['d43_hcap']['max_abs_diff_log10E'] for s in SETS):.2f}"] = "largest e-process gap, 2 decimals"
    out[f"{py['sets']['kelp']['chain']['halla']['cov_alt']:.3f}"] = "KelpDAO ENS coverage under D24 (declared run)"
    out[f"{py['sets']['kelp']['chain']['halla']['cov_ref']:.3f}"] = "KelpDAO ENS coverage, float"
    out[f"{d['lane_eprocess_scaled_ens_vs_cp1'][k]['d43']['max_abs_diff_log10E']:.2f}"] = "raw-lane e-process gap"
    # the Hedge-cap sensitivity (D43 against D44's Hedge): upper bounds, checked in test_hedge_cap_bounds
    for t in ("0.008", "0.005", "0.03", "0.029"):
        out[t] = "Hedge-cap sensitivity bound"
    # tolerances (DECLARE-3 section 2)
    for t in ("0.1%", "0.2", "0.05"):
        out[t] = "D-9 tolerance"
    return out


def expected_ints() -> dict:
    d = _j(PD)
    bets = d["A5_kelpdao_eprocess_bets"]
    tiers = d["kelpdao_tier_change_ticks"]["B|b"]["change_ticks"]
    ep = d["eprocess_scaled_ens_vs_cp1"]["kelp"]
    return {f"{bets['d43_hcap']['bets']:,d}": "D44 bets", f"{bets['off']['bets']:,d}": "float bets",
            f"{bets['d43_lane']['bets']:,d}": "raw-lane bets", f"{bets['off']['steps']:,d}": "KelpDAO steps",
            f"{ep['d43_hcap']['peak_tick']:,d}": "peak tick", f"{ep['off']['peak_tick']:,d}": "float peak tick",
            f"{tiers['d43_hcap'][6]:,d}": "B board b late open", f"{tiers['off'][6]:,d}": "float B board b open",
            f"{round(10 ** ep['d43_hcap']['log10E_max']):d}": "E at the D44 peak",
            f"{round(10 ** ep['off']['log10E_max']):d}": "E at the float peak"}


@unittest.skipUnless(os.path.exists(PD) and os.path.exists(PY), "needs results/parity_d43.json and parity.json")
class D44Numbers(unittest.TestCase):
    def test_s01e_section16_numbers_are_d44_rows(self):
        sec = norm(section(_t(S01E), 16))
        self.assertIn("## 16. Spec D44", sec)
        exp = expected()
        for t in re.findall(r"(?<![\w.^])[+-]?\d+\.\d+%?", sec):
            self.assertIn(t, exp, f"S0.1e section 16 quotes {t}, which is not a D44 row of parity_d43.json")
        for t, what in exp.items():
            if what in ("D-9 tolerance", "Hedge-cap sensitivity bound", "holdout ESN/ESN-FRZ",
                        "holdout ESN/ESN-FRZ, float", "KelpDAO ENS coverage, float", "raw-lane e-process gap"):
                continue
            self.assertIn(t, sec, f"{what} ({t}) is not quoted in S0.1e section 16")
        for t in expected_ints():
            self.assertIn(t, sec)

    def test_addendum_numbers_are_d44_rows(self):
        txt = norm(_t(ADD))
        exp = expected()
        body = txt.split("## 2.", 1)[1].split("## 3.", 1)[0]
        for t in re.findall(r"(?<![\w.^])[+-]?\d+\.\d+%?", body):
            self.assertIn(t, exp, f"ADDENDUM-D44 quotes {t}, which is not a D44 row")
        for t in ("+0.106%", "+0.223%", "+0.028%", "0.9014", "0.9026", "0.8508", "0.8543", "-0.41%", "0.8501", "0.8468",
                  "0.222", "0.256", "0.273", "1.772", "1.865", "0.97"):
            self.assertIn(t, exp)
            self.assertIn(t, body)

    def test_prereg_d44_entries(self):
        d = _j(PD)
        pn = _j(PN)
        rows = [e for e in pn["numbers"] if e["id"].startswith("parity_d44.")]
        self.assertGreaterEqual(len(rows), 25)
        for e in rows:
            self.assertTrue(e["matches"], e["id"])
            src, ptr = e["source"].split("#/", 1)
            self.assertEqual(src, "research/v12/results/parity_d43.json", e["id"])
            keys = ptr.split("/")
            if e["id"].endswith("_float"):
                self.assertIn("float twin", e["study"], e["id"])
                self.assertTrue("off" in keys or "d43_hcap" in keys, e["id"])
            else:
                self.assertEqual(e["study"], LABEL, e["id"])
                self.assertIn("POST HOC", e["note"].upper() + e["study"], e["id"])
                if "raw_lane" in e["id"]:
                    self.assertTrue("d43" in keys or "d43_lane" in keys, e["id"])
                else:
                    self.assertIn("d43_hcap", keys, e["id"])
            # the value at the pointer is the value recorded (scalar rows)
            v = d
            for k in keys:
                v = v[int(k)] if isinstance(v, list) else v[k]
            if isinstance(v, (int, float)):
                self.assertEqual(v, e["value"], e["id"])
        # every D44 text in prereg_numbers is one of this test's own formatted rows
        exp = dict(expected())
        exp.update(expected_ints())
        for e in rows:
            self.assertIn(e["text"], exp, e["id"])

    def test_hedge_cap_bounds(self):
        """S0.1e's 'at most 0.008 pp of L90, 0.005 pp of coverage and 0.03 in log10 E' (d43 against d43_hcap)."""
        d = _j(PD)
        l90 = max(abs(100 * (d["sets"][s]["declared"]["d43"][p]["rel"] - d["sets"][s]["declared"]["d43_hcap"][p]["rel"]))
                  for s in SETS for p in ("halla",))
        cov = max(abs(d["sets"][s]["declared"]["d43"]["halla"]["cov_alt"] - d["sets"][s]["declared"]["d43_hcap"]["halla"]
                      ["cov_alt"]) * 100 for s in SETS)
        ep = d["eprocess_scaled_ens_vs_cp1"]
        e = max(abs(ep[s]["d43"][k] - ep[s]["d43_hcap"][k]) for s in SETS
                for k in ("log10E_max", "log10E_end", "max_abs_diff_log10E"))
        self.assertLessEqual(l90, 0.008)
        self.assertLessEqual(cov, 0.005)
        self.assertLessEqual(e, 0.03)
        self.assertGreater(e, 0.02)  # the old "0.02" was too small
        self.assertTrue(math.isclose(round(e, 3), 0.029))


if __name__ == "__main__":
    unittest.main()
