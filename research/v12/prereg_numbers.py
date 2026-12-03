"""Every number the PREREG, README, docs/video.md and app/** quote, with its source and study label (spec 11, J13).

    cd research && .venv/bin/python v12/prereg_numbers.py      # writes research/v12/prereg_numbers.json

It touches no tape and no forecast: it reads published result files (S0.1c, S0.1e) and checks that each quoted text
equals the source value formatted as quoted. Entries whose source is a document, not a result file, are listed with
`checked: false`. The claims lint (ops/claims_lint.ts, P7) reads `numbers[].text`; a number in a judge-facing file that
is not listed here must carry a study label.

Entry: id, text (as quoted, ASCII minus), value, source ("path#/json/pointer" or a document section), study, checked,
matches, note. `matches` is false when the source no longer gives the quoted text (the build reports it; nothing is
rewritten silently).
"""
from __future__ import annotations

import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import v12_common as VC  # noqa: E402

S01C = "S0.1c (float twin, seen data)"
S01E = "S0.1e (float twin, seen data, descriptive)"
S01EP = "S0.1e (float twin, seen data, descriptive; POST HOC)"
RES = "research/ensemble/results.json"
VAULT = "research/ensemble/vault.json"
NM = "research/v12/results/netmarg.json"
GO = "research/v12/results/gate_onsets.json"
BO = "research/v12/results/boot.json"

F3, F1, F0, PCT1, PCT0, INT = "{:.3f}", "{:.1f}", "{:.0f}", "{:.1%}", "{:.0%}", "{:,d}"


def ratio(set_, pair, tag):
    p = ["sets", set_, "ratio", pair]
    return [(f"{tag}", p + ["ratio"], F3), (f"{tag}.lo", p + ["lo"], F3), (f"{tag}.hi", p + ["hi"], F3)]


# (id, source file, pointer, format, quoted text, study, note)
JSON_ENTRIES = []


def add(id_, src, ptr, fmt, text, study, note=""):
    JSON_ENTRIES.append((id_, src, ptr, fmt, text, study, note))


def add_ratio(set_, pair, tag, texts, note=""):
    for (i, p, f), t in zip(ratio(set_, pair, tag), texts):
        add(i, RES, p, f, t, S01C, note)


# ---- S0.1c (spec 11 "May be said"; PREREG 1)
add_ratio("hold", "halla/cp1", "ens_cpg.holdout", ("0.985", "0.968", "1.004"), "ensemble vs tuned rule, not distinguishable")
add_ratio("bank_clean", "halla/cp1", "ens_cpg.bank_clean", ("1.005", "0.998", "1.012"), "cluster bootstrap")
add_ratio("bank_causal", "halla/cp1", "ens_cpg.bank_causal", ("0.976", "0.960", "0.990"), "a single favourable set, not a verdict")
add_ratio("hold", "esn/cp1", "esn_cpg.holdout", ("0.969", "0.930", "1.009"), "the network alone vs the tuned rule")
add_ratio("bank_clean", "esn/cp1", "esn_cpg.bank_clean", ("1.005", "0.993", "1.015"))
add_ratio("bank_causal", "esn/cp1", "esn_cpg.bank_causal", ("0.978", "0.951", "1.005"))
add_ratio("bank_clean", "halla/halla_frz", "c1.bank_clean", ("0.943", "0.934", "0.950"), "C1 seen value; cluster CI")
add_ratio("bank_clean", "esn/esn_frz", "c1_net.bank_clean", ("0.797", "0.779", "0.815"))
add_ratio("bank_clean", "esn/lin", "recurrence.bank_clean", ("0.944", "0.932", "0.955"), "with the leakage disclosure")
add_ratio("hold", "hall/hcp", "c6.holdout", ("0.992", "0.973", "1.014"))
add_ratio("bank_clean", "hall/hcp", "c6.bank_clean", ("0.998", "0.991", "1.005"))
add("c1.kelpdao", RES, ["sets", "kelp", "ratio", "halla/halla_frz", "ratio"], F3, "0.955", S01C)
add("kelp_only.ens_cpg", RES, ["sets", "kelp", "ratio", "halla/cp1", "ratio"], F3, "0.847", S01C,
    "KelpDAO only: one day, a shock in which the fast rule CP3 also wins (research section only)")
for s, t in (("hold", "0.905"), ("kelp", "0.903"), ("bank_clean", "0.903"), ("bank_causal", "0.904")):
    add(f"coverage.{s}", RES, ["sets", s, "coverage", "halla", "all", "cov"], F3, t, S01C, "range quoted as 0.903-0.905")
for s, te, tl in (("hold", "0.202", "0.199"), ("kelp", "0.201", "0.200"), ("bank_clean", "0.207", "0.195"),
                  ("bank_causal", "0.205", "0.199")):
    add(f"weight_esn_mean.{s}", RES, ["sets", s, "weights_halla", "esn_mean"], F3, te, S01C, "range quoted as 0.201-0.207")
    add(f"weight_lin_mean.{s}", RES, ["sets", s, "weights_halla", "lin_mean"], F3, tl, S01C, "range quoted as 0.195-0.200")
for k, t in (("old", "702"), ("clean", "687"), ("causal", "195")):
    add(f"bank.{k}.episodes", RES, ["bank_protocols", k, "episodes"], INT, t, S01C)
add("bank.clean.clusters", RES, ["bank_protocols", "clean", "clusters"], INT, "398", S01C)
add("bank.causal.clusters", RES, ["bank_protocols", "causal", "clusters"], INT, "135", S01C)
add("vault.e_minus_a.x1", VAULT, ["bank-clean_x1", "paired_ci", "E-A", "diff"], "{:+.0f}", "+199", S01C, "stuck-minutes")
add("vault.e_minus_a.x1.lo", VAULT, ["bank-clean_x1", "paired_ci", "E-A", "lo"], F0, "-76", S01C)
add("vault.e_minus_a.x1.hi", VAULT, ["bank-clean_x1", "paired_ci", "E-A", "hi"], F0, "501", S01C)
add("vault.e_minus_a.x1.differ", VAULT, ["bank-clean_x1", "paired_ci", "E-A", "episodes_differ"], INT, "8", S01C)
add("vault.c2.x1.stuck", VAULT, ["bank-clean_x1", "total", "C2", "stuck_min"], F0, "47", S01C)
add("vault.a.x1.stuck", VAULT, ["bank-clean_x1", "total", "A", "stuck_min"], F0, "331", S01C)
add("vault.b.x1.stuck", VAULT, ["bank-clean_x1", "total", "B", "stuck_min"], F0, "225", S01C)
add("vault.c2.x5.idle", VAULT, ["bank-clean_x5", "total", "C2", "idle_pct"], "{:.2f}%", "2.99%", S01C)
add("vault.a.x5.idle", VAULT, ["bank-clean_x5", "total", "A", "idle_pct"], "{:.2f}%", "2.17%", S01C)

# ---- S0.1e: D-2, W5 (spec D38)
H = ["headline"]
add("d2.kelpdao.abs.median", NM, H + ["kelpdao_abs_bp", "median"], F1, "0.5", S01E, "bp; half the market-ticks are locked at 100%")
add("d2.kelpdao.abs.p95", NM, H + ["kelpdao_abs_bp", "p95"], F0, "77", S01E, "bp")
add("d2.kelpdao.abs.max", NM, H + ["kelpdao_abs_bp", "max"], F0, "210", S01E, "bp")
add("d2.bank_clean.abs.median", NM, H + ["bank_clean_abs_bp", "median"], F1, "7.5", S01E, "bp")
add("d2.bank_clean.abs.p95", NM, H + ["bank_clean_abs_bp", "p95"], F0, "49", S01E, "bp")
add("d2.bank_clean.abs.max", NM, H + ["bank_clean_abs_bp", "max"], F0, "418", S01E, "bp")
add("d2.kelpdao.not_both_bound.median", NM, H + ["POSTHOC_kelpdao_not_both_bound_abs_bp", "median"], F0, "16", S01EP, "bp")
P = ["D2", "kelpdao_onset", "per_market"]
add("d2.pull.m1.median", NM, P + ["M1", "pull_331_355", "signed", "median"], F0, "-16", S01E, "bp, ticks 331-355")
add("d2.pull.m2.median", NM, P + ["M2", "pull_331_355", "signed", "median"], F0, "-9", S01E, "bp, ticks 331-355")
add("d2.pull.m1.min", NM, P + ["M1", "pull_331_355", "signed", "min"], F0, "-34", S01E, "bp")
add("d2.pull.m2.min", NM, P + ["M2", "pull_331_355", "signed", "min"], F0, "-39", S01E, "bp")
W = ["W5_runs_and_pokes"]
add("w5.kelpdao.runs_flipped", NM, W + ["kelpdao_x1|board_b", "runs_flipped"], INT, "0", S01E, "of 26")
add("w5.kelpdao.runs_open", NM, W + ["kelpdao_x1|board_b", "runs_open"], INT, "26", S01E)
add("w5.bank_clean.runs_flipped", NM, W + ["bank-clean_x1", "runs_flipped"], INT, "14", S01E, "of 3,206")
add("w5.bank_clean.runs_open", NM, W + ["bank-clean_x1", "runs_open"], INT, "3,206", S01E)
MP = ["W5_material_publishes"]
add("w5.kelpdao.material_flipped", NM, MP + ["kelpdao|board_b", "flipped"], INT, "5", S01E, "of 22, declared definition")
add("w5.kelpdao.material", NM, MP + ["kelpdao|board_b", "material"], INT, "22", S01E)
add("w5.bank_clean.material_flipped", NM, MP + ["bank-clean|first_of_cluster", "flipped"], INT, "643", S01E,
    "of 2,248, declared definition (shared reference)")
add("w5.bank_clean.material", NM, MP + ["bank-clean|first_of_cluster", "material"], INT, "2,248", S01E)
add("w5.bank_clean.material_flipped_own_ref", NM, MP + ["bank-clean|first_of_cluster", "posthoc_own_ref", "flipped"], INT,
    "144", S01EP, "of 2,248")

# ---- S0.1e: D-3 (spec 4.5)
O = ["bank_clean_onsets"]
add("d3.b_at_onset", GO, O + ["B_at", "mean"], PCT1, "41.5%", S01E, "398 onsets")
add("d3.b_hour_before", GO, O + ["B_pre60", "mean"], PCT1, "40.9%", S01E)
add("d3.b_overall", GO, O + ["B_all", "mean"], PCT0, "63%", S01E)
add("d3.d_at_onset", GO, O + ["D_at", "mean"], PCT1, "47.5%", S01E)
add("d3.lockout", GO, O + ["lockout", "share_wcov_gt_0.94"], PCT0, "26%", S01E)
add("d3.onsets", GO, O + ["onsets"], INT, "398", S01E)
for s, t in (("july-holdout", "89%"), ("kelpdao_a", "90%"), ("bank-clean", "86%"), ("bank-causal", "84%")):
    add(f"d3.agreement.{s}", GO, ["agreement", s, "agreement"], PCT0, t, S01E, "range quoted as 84-90%")
add("d3.synthetic.open", GO, ["synthetic_iid_calibrated", "july-holdout", "open_share_mean"], PCT0, "96%", S01E)
add("d3.synthetic.switches", GO, ["synthetic_iid_calibrated", "july-holdout", "switches_per_day_mean"], "{:.2f}", "0.14", S01E)

# ---- S0.1e: bootstraps (PREREG 5)
BT, BB = ["results", "tapes"], ["results", "bank"]
add("boot.holdout.ens_cpg.j256.lo", BO, BT + ["hold|halla/cp1", "fixed256", "lo"], F3, "0.961", S01E)
add("boot.holdout.ens_cpg.j256.hi", BO, BT + ["hold|halla/cp1", "fixed256", "hi"], F3, "1.016", S01E)
add("boot.kelp.c1.j256.lo", BO, BT + ["kelp|halla/halla_frz", "fixed256", "lo"], F3, "0.918", S01E)
add("boot.kelp.c1.j256.hi", BO, BT + ["kelp|halla/halla_frz", "fixed256", "hi"], F3, "0.968", S01E)
add("boot.bank_clean.ens_cpg.week.lo", BO, BB + ["bank_clean|halla/cp1", "week_rt", "lo"], F3, "0.994", S01E, "red team's week grouping")
add("boot.bank_clean.ens_cpg.week.hi", BO, BB + ["bank_clean|halla/cp1", "week_rt", "hi"], F3, "1.016", S01E)
add("boot.bank_clean.ens_cpg.week_iso.lo", BO, BB + ["bank_clean|halla/cp1", "week_iso", "lo"], F3, "0.990", S01E, "PREREG's ISO-week grouping")
add("boot.bank_clean.c1.week.lo", BO, BB + ["bank_clean|halla/halla_frz", "week_rt", "lo"], F3, "0.931", S01E)
add("boot.bank_clean.c1.week.hi", BO, BB + ["bank_clean|halla/halla_frz", "week_rt", "hi"], F3, "0.953", S01E)

# ---- quoted from documents (not recomputed here)
DOC_ENTRIES = [
    ("cost.ensemble_react_per_day", "119", "docs/spec-v1.2.md 9.3", "spec estimate (fees at 100 gwei)"),
    ("cost.rule_only_react_per_day", "51", "docs/spec-v1.2.md 9.3", "spec estimate"),
    ("lead.crunches_faster_than_gap", "633 of 701", "docs/research/S0.1-skill-report.md", "S0.1 (v1 configuration)"),
    ("horizon.minutes", "10.7", "docs/spec-v1.2.md 3.2", "H = 8 ticks of 80 s"),
    ("fuzz.runs", "32,768", "docs/design/v1.2-pitch.md K14", "Foundry fuzz"),
    ("vault.e_minus_a.favour", "3 of the 8", "[RT2 S5], docs/design/v1.2-redteam-log.md", "not yet reproduced in v12 (vault_v12.py)"),
    ("vault.e_minus_a.p", "0.73", "[RT2 S5]", "exact sign test; not yet reproduced in v12"),
    ("vault.c2_vs_a.x5", "9 of the 10", "[RT2 S5]", "p = 0.021; not yet reproduced in v12"),
    ("vault.c2t.x1", "152", "[RT2 S6]", "stuck-minutes, static floor TRIM-only; not yet reproduced in v12"),
    ("hedge.beta30.l90", "1.015", "research/ensemble/train_choice.json grids, [C 3]", "against 0.968 x CPg, july-train"),
]


def get(obj, ptr):
    for k in ptr:
        obj = obj[k]
    return obj


def build() -> dict:
    cache, out, sources = {}, [], {}
    for id_, src, ptr, fmt, text, study, note in JSON_ENTRIES:
        if src not in cache:
            p = os.path.join(VC.ROOT, src)
            cache[src] = json.load(open(p))
            sources[src] = VC.sha256(p)
        v = get(cache[src], ptr)
        got = fmt.format(round(v) if fmt == INT else v).replace("−", "-")
        out.append({"id": id_, "text": text, "value": v, "source": f"{src}#/" + "/".join(ptr), "study": study,
                    "checked": True, "matches": got == text, "formatted": got, "note": note})
    for id_, text, src, note in DOC_ENTRIES:
        out.append({"id": id_, "text": text, "value": None, "source": src, "study": note, "checked": False,
                    "matches": None, "note": note})
    return {"created_utc": VC.now_utc(), "doc": __doc__, "sources_sha256": sources, "numbers": out,
            "mismatches": [e["id"] for e in out if e["matches"] is False]}


def main():
    res = build()
    p = os.path.join(HERE, "prereg_numbers.json")
    with open(p, "w") as f:
        json.dump(VC.clean(res), f, indent=1)
        f.write("\n")
    print(f"{len(res['numbers'])} numbers, mismatches: {res['mismatches']}")
    print("written", p)


if __name__ == "__main__":
    main()
