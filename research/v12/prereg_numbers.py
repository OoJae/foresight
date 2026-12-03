"""Every number the PREREG, README, docs/video.md and app/** quote, with its source and study label (spec 11, J13).

    cd research && .venv/bin/python v12/prereg_numbers.py

It writes research/v12/prereg_numbers.json. It touches no tape and no forecast: it reads published result files (S0.1c, S0.1e,
and the Foundry sabotage test's reports/sabotage.json, spec D37) and checks that each quoted text equals the source
value formatted as quoted. Numbers quoted from documents or the team's config are checked against
their source text and, where the source gives inputs, recomputed (DOC_CHECKS); the rest are listed with
`checked: false`. A quote that is found in its source but whose underlying fact is not recorded anywhere (UNVERIFIED:
docs/vault.md's per-fuzzer count, 32,768) is `checked: false`, `matches: null`, with `quote_in_source` and a note saying what is missing.
Rows from parity.py's chain mode carry the declared run's chain-semantics label (spec D24) and rows from parity_d43.py
the redesign's (spec D43+D44, POST HOC), not the float twin's; the D44 rows (`parity_d44.*`) are parity_d43.json's
d43_hcap rows under the declared metric (ADDENDUM-D44.md: no new computation). The claims lint (ops/claims_lint.ts,
P7) reads `numbers[].text`; a number in a judge-facing file that is not listed here must carry a study label.

Entry: id, text (as quoted, ASCII minus), value, source ("path#/json/pointer" or a document section), study, checked,
matches, note. `matches` is false when the source no longer gives the quoted text (the build reports it; nothing is
rewritten silently). An entry formatted from a source object or string whose text is not a plain number ("6 of 7",
"162-189", "564 of 564") has value null and keeps that object or string as `source_value`. A quoted maximum
(`max_over`) lists every pointer it was taken over; its source is the pointer that gives the maximum. The `d9.tolerance.*` entries are D-9's declared thresholds, not
results.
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
S01EPC = "S0.1e (float twin, seen data, descriptive; POST HOC count)"
# parity.py's chain mode and parity_d43.py are a Python recomputation of the chain's integer semantics (Q15 commits, Q24
# ACI, integer Hedge), not the float twin; their rows carry their own label (phase B verifier).
# The canonical labels (spec section 11, orchestrator 2026-12-03): the declared run (spec D24) and the redesign (spec D43
# with D44, POST HOC). parity_d43.json keeps its own label text (hash-locked); its rows are quoted with the redesign label.
S01E_D24 = "S0.1e (chain-semantics recomputation, spec D24, seen data, descriptive)"
S01E_D43 = "S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)"
S01E_D44 = S01E_D43
S01D_P = "S0.1d (floor study, seen data, descriptive; POST HOC same-configuration comparison, ADDENDUM-2)"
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


def max_over(ptrs):
    """A pointer set for a quoted maximum: build() reads every pointer, takes the largest value, records the pointer
    that gives it as the entry's source and lists all of them under `max_over`."""
    return {"max_over": [list(p) for p in ptrs]}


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
# S0.1c section 8, quoted at the README top (phase C verifier): the static floor with pull-back (C2) against the team bot
C2A = lambda m: [f"bank-clean_x{m}", "paired_ci", "C2-A"]  # noqa: E731
for m, (d, lo, hi) in ((1, ("-284", "-560", "-53")), (5, ("-375", "-724", "-64"))):
    add(f"vault.c2_minus_a.x{m}", VAULT, C2A(m) + ["diff"], F0, d, S01C,
        f"C2 (static floor 0.11 with pull-back) minus A (team bot), stuck-minutes, bank-clean {m}x; i.i.d. 95% CI below")
    add(f"vault.c2_minus_a.x{m}.lo", VAULT, C2A(m) + ["lo"], F0, lo, S01C)
    add(f"vault.c2_minus_a.x{m}.hi", VAULT, C2A(m) + ["hi"], F0, hi, S01C)
add("vault.c2.x5.stuck", VAULT, ["bank-clean_x5", "total", "C2", "stuck_min"], F0, "625", S01C, "stuck-minutes at 5x")
add("vault.a.x5.stuck", VAULT, ["bank-clean_x5", "total", "A", "stuck_min"], INT, "1,000", S01C, "stuck-minutes at 5x")
idle_pp = lambda d: f"{d['C2']['idle_pct'] - d['A']['idle_pct']:.1f}"  # noqa: E731
add("vault.c2_minus_a.x1.idle_pp", VAULT, ["bank-clean_x1", "total"], idle_pp, "1.0", S01C,
    "pp more time-weighted idle than the team bot, 1x (4.84% against 3.88%)")
add("vault.c2_minus_a.x5.idle_pp", VAULT, ["bank-clean_x5", "total"], idle_pp, "0.8", S01C,
    "pp more time-weighted idle than the team bot, 5x (2.99% against 2.17%)")
add("c1.bank_clean.lower_loss", RES, ["sets", "bank_clean", "ratio", "halla/halla_frz", "ratio"], lambda v: f"{1 - v:.1%}",
    "5.7%", S01C, "1 - 0.943: the ensemble's L90 below its frozen copy's on bank-clean (online learning vs frozen)")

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

# ---- S0.1e (DECLARE-3): the red team's vault numbers, reproduced by vault_v12.py ([RT2 S5, S6])
VV = "research/v12/results/vault_v12.json"
Q = ["quotes"]
of_the = lambda d: f"{d['x_better']} of the {d['differ']}"  # noqa: E731
of = lambda d: f"{d['x_better']} of {d['differ']}"  # noqa: E731
add("vault.e_minus_a.favour", VV, Q + ["e_minus_a_x1"], of_the, "3 of the 8", S01E,
    "bank-clean 1x: episodes that differ and favour E; reproduces [RT2 S5]")
add("vault.e_minus_a.p", VV, Q + ["e_minus_a_x1", "sign_p"], "{:.2f}", "0.73", S01E, "exact sign test")
add("vault.c2_vs_a.x5", VV, Q + ["c2_minus_a_x5"], of_the, "9 of the 10", S01E, "bank-clean 5x; reproduces [RT2 S5]")
add("vault.c2_vs_a.x5.p", VV, Q + ["c2_minus_a_x5", "sign_p"], F3, "0.021", S01E, "exact sign test")
add("vault.c2_vs_a.x1", VV, Q + ["c2_minus_a_x1"], of, "6 of 7", S01E, "bank-clean 1x")
add("vault.c2_vs_a.x1.p", VV, Q + ["c2_minus_a_x1", "sign_p"], F3, "0.125", S01E, "exact sign test, not significant")
add("vault.c2t.x1", VV, Q + ["c2t_x1_stuck"], F0, "152", S01E, "stuck-minutes, static floor TRIM only; reproduces [RT2 S6]")
add("vault.c2t.x5", VV, Q + ["c2t_x5_stuck"], "{:,.0f}", "1,009", S01E, "stuck-minutes at 5x")
add("vault.e_chain_minus_a.x1", VV, Q + ["e_chain_minus_a_x1", "diff"], "{:+.0f}", "+152", S01E,
    "E_chain (FR-E's TRIGGER poke) minus the team bot, stuck-minutes, bank-clean 1x")
add("vault.e_chain_minus_a.x1.favour", VV, Q + ["e_chain_minus_a_x1"], of, "3 of 8", S01E)
add("vault.e_chain_minus_a.x1.p", VV, Q + ["e_chain_minus_a_x1", "sign_p"], "{:.2f}", "0.73", S01E)
VEC = ["sets", "bank-clean_x1", "arms", "E_chain", "trigger"]
add("vault.e_chain.material_publishes", VV, VEC + ["material_publishes"], INT, "2,671", S01E,
    "material TRIGGER publishes over the 398 bank-clean episodes, 1x")
add("vault.e_chain.pokes_executed", VV, VEC + ["pokes_led_to_executed_run"], INT, "1,329", S01E,
    "UPPER BOUND on runs the poke caused: counts pokes at ticks where the vault's own flow, a watched-market flow or the "
    "heartbeat was also due; the exclusive count is vault.e_chain.exclusive_executed")
add("vault.e_chain.share_executed", VV, VEC + ["share_material_led_to_executed_run"], PCT1, "49.8%", S01E,
    "upper bound (see vault.e_chain.pokes_executed); exclusive share 47.8%")
VC5 = ["sets", "bank-clean_x5", "comparisons", "C2-C2T"]
add("vault.c2_minus_c2t.x5", VV, VC5 + ["diff"], F0, "-384", S01E,
    "the same static floor with and without the pull-back, stuck-minutes, bank-clean 5x: two static floors on seen data "
    "(C8 is a BANK-FORWARD rule), not a forecasting result (S0.1e section 10)")
add("vault.c2_minus_c2t.x5.p", VV, VC5 + ["sign_p"], F3, "0.008", S01E, "exact sign test, 8 of 8 differing episodes")
# S0.1d (ADDENDUM-2, POST HOC): with the floor configuration held fixed, current utilization held less idle than either
# forecast at the same stuck-minutes; the range over the four bank cells and both forecasts (CPg 0.12-0.34, HALLA
# 0.15-0.36)
FLP = "research/floor/posthoc_same_config.json"
now_idle = lambda d: [d[s][m]["totals"][a]["idle"] - d[s][m]["totals"]["F-NOW@cfgF"]["idle"]  # noqa: E731
                      for s in ("bank-clean", "bank-causal") for m in ("1", "5") for a in ("F-CPG", "F-ENS")]
add("floor.now_less_idle.lo", FLP, [], lambda d: f"{min(now_idle(d)):.2f}", "0.12", S01D_P,
    "pp less idle than the forecast floors at the same configuration (smallest of 8 cells)")
add("floor.now_less_idle.hi", FLP, [], lambda d: f"{max(now_idle(d)):.2f}", "0.36", S01D_P,
    "pp less idle (largest of 8 cells)")
EX = "research/v12/results/echain_excl.json"
add("vault.e_chain.exclusive_executed", EX, ["sets", "bank-clean_x1", "exclusive_executed_runs"], INT, "1,277", S01EPC,
    "executed poke runs at ticks where no other trigger was due (DECLARE-5 section 2); a count of ticks, not of runs "
    "caused (a poke-made run moves later runs)")
add("vault.e_chain.exclusive_share", EX, ["sets", "bank-clean_x1", "share_material_exclusive_executed_run"], PCT1, "47.8%",
    S01EPC, "of 2,671 material publishes")
W0R = "research/v12/results/w0_blind.json"
W0V = ["variants"]
add("w0.team_default.median_min", W0R, W0V + ["team_default", "median", "value"], F0, "61", S01E,
    "minutes from u >= 0.95 to the first run; set by the sketch's 2-hourly withdrawal schedule")
add("w0.fr_trigger.median_min", W0R, W0V + ["team_default_plus_fr_trigger", "median", "value"], F1, "1.3", S01E,
    "with FR-E's trigger poke")
add("w0.team_default.after_onset", W0R, W0V + ["team_default", "share_first_run_at_or_after_onset", "mean"], PCT0,
    "88%", S01E, "first run at or after u >= 0.99")
add("w0.fr_trigger.after_onset", W0R, W0V + ["team_default_plus_fr_trigger", "share_first_run_at_or_after_onset",
                                             "mean"], PCT0, "85%", S01E)
PY = "research/v12/results/parity.json"
add("parity.kelp.ens_coverage_off", PY, ["sets", "kelp", "chain", "halla", "cov_ref"], F3, "0.903", S01E,
    "KelpDAO ENS coverage, float twin")
add("parity.kelp.ens_coverage_chain", PY, ["sets", "kelp", "chain", "halla", "cov_alt"], F3, "0.833", S01E_D24,
    "KelpDAO ENS coverage with spec D24's clamped mixing in fixed point (D-9, declared run; misses the 0.2 pp tolerance)")
add("parity.kelp.log10E_max_chain", PY, ["eprocess_scaled_ens_vs_cp1", "kelp", "log10E_max_chain"], "{:.2f}", "0.19",
    S01E_D24, "scaled-Delta e-process ENS vs CP1 on KelpDAO under D24 (float twin: 1.86)")
add("parity.kelp.log10E_max_off", PY, ["eprocess_scaled_ens_vs_cp1", "kelp", "log10E_max_off"], "{:.2f}", "1.86", S01E,
    "scaled-Delta e-process ENS vs CP1 on KelpDAO, float twin (PREREG R-TAPE's E about 73)")
# ---- S0.1e (DECLARE-5, POST HOC design change): D-9 under spec D43 (lanes in [0, 65,535] Q15, store value min(lane, 1))
PD = "research/v12/results/parity_d43.json"
DD = ["sets"]
add("parity_d43.kelp.ens_coverage", PD, DD + ["kelp", "declared", "d43", "halla", "cov_alt"], F3, "0.901", S01E_D43,
    "KelpDAO ENS coverage under D43 (float 0.903, D24 0.833); declared D-9 metric")
add("parity_d43.kelp.log10E_max", PD, ["eprocess_scaled_ens_vs_cp1", "kelp", "d43", "log10E_max"], "{:.2f}", "1.77",
    S01E_D43, "scaled-Delta e-process ENS vs CP1 on KelpDAO under D43, peak (float 1.86, D24 0.19)")
add("parity_d43.kelp.E_peak", PD, ["eprocess_scaled_ens_vs_cp1", "kelp", "d43", "log10E_max"], lambda v: f"{10 ** v:.0f}",
    "59", S01E_D43, "E at the peak, 10^1.77 (float about 73)")
add("parity_d43.train.ens_l90", PD, DD + ["train", "declared", "d43", "halla", "rel"], lambda v: f"{100 * v:+.2f}%",
    "+0.22%", S01E_D43, "ENS L90 change against float, july-train (tolerance 0.1%: missed)")
add("parity_d43.kelp.ens_l90", PD, DD + ["kelp", "declared", "d43", "halla", "rel"], lambda v: f"{100 * v:+.2f}%",
    "+0.11%", S01E_D43, "ENS L90 change against float, KelpDAO (tolerance 0.1%: missed)")
add("parity_d43.eproc_max_diff", PD, ["eprocess_scaled_ens_vs_cp1", "train", "d43", "max_abs_diff_log10E"], "{:.2f}",
    "0.26", S01E_D43, "largest |delta log10 E| against float over the three sets (july-train; tolerance 0.05: missed)")
add("parity_d43.kelp.b_board_b_late_open", PD, ["kelpdao_tier_change_ticks", "B|b", "change_ticks", "d43", 6], INT, "909",
    S01E_D43, "B's last KelpDAO interval under board (b) opens at tick 909 (float 930); the crunch window is unchanged")
add("parity_d43.kelp.b_board_b_late_open_float", PD, ["kelpdao_tier_change_ticks", "B|b", "change_ticks", "off", 6], INT,
    "930", S01E, "the same interval in the float twin")
# scored on the lanes, as the chain scores them under D43 (R-TAPE's chain expectation; information rows of parity_d43)
l90_ratio = lambda a, b: lambda d: f"{d[a]['L90_alt'] / d[b]['L90_alt']:.3f}"  # noqa: E731
add("parity_d43.kelp.ens_cpg_lane", PD, DD + ["kelp", "lane", "d43"], l90_ratio("halla", "cp1"), "0.889", S01E_D43,
    "KelpDAO ENS/CPg L90 ratio scored on the lanes (float 0.847: S0.1c clipped forecasts to [0, 1]); raw-lane scoring, "
    "D43 as first written: under D44 the chain scores the store value (0.850)")
add("parity_d43.kelp.ens_cpg_declared", PD, DD + ["kelp", "declared", "d43"], l90_ratio("halla", "cp1"), "0.850",
    S01E_D43, "the same ratio under the declared (clipped) metric")
add("parity_d43.kelp.lane_log10E_max", PD, ["lane_eprocess_scaled_ens_vs_cp1", "kelp", "d43", "log10E_max"], "{:.2f}",
    "1.78", S01E_D43, "e-process ENS vs CP1 on KelpDAO scored on the lanes, peak; raw-lane scoring, D43 as first written (D44: 1.772)")
add("parity_d43.kelp.lane_E_peak", PD, ["lane_eprocess_scaled_ens_vs_cp1", "kelp", "d43", "log10E_max"],
    lambda v: f"{10 ** v:.0f}", "60", S01E_D43, "E at that peak")
add("parity_d43.kelp.esn_frz_wide_lane", PD, DD + ["kelp", "lane", "esn_over_esn_frz", "d43|esn/esn_frz_wide", "alt"],
    F3, "0.865", S01E_D43, "ESN/ESN-FRZ L90 ratio on KelpDAO, FRZ on the wide lane (spec D43), scored on the lanes; raw-lane scoring, "
    "D43 as first written (D44: 0.8508)")
add("parity_d43.kelp.esn_frz_float", PD, DD + ["kelp", "lane", "esn_over_esn_frz", "d43|esn/esn_frz_wide", "ref"], F3,
    "0.854", S01E, "the same ratio in the float twin")
# ---- spec D44 (POST HOC; ADDENDUM-D44.md, no new computation): the chain scores the store value min(lane, 1). Its
# numbers are DECLARE-5's d43_hcap rows under the declared metric (S0.1c's clipped scoring = the store value).
# tests/test_d44_numbers.py checks every row here against parity_d43.json and S0.1e section 16.
P3, F4 = lambda v: f"{100 * v:+.3f}%", "{:.4f}"  # noqa: E731
EP = "eprocess_scaled_ens_vs_cp1"
SETS3 = ("kelp", "train", "hold")
l90_ratio4 = lambda a, b, k: lambda d: f"{d[a][k] / d[b][k]:.4f}"  # noqa: E731
D44_NOTE = "spec D44 (store value scored), parity_d43.json d43_hcap under the declared metric; POST HOC"
for s, l90, cov, covf, gap in (("kelp", "+0.106%", "0.9014", "0.9026", "0.222"),
                               ("train", "+0.223%", "0.9098", "0.9107", "0.256"),
                               ("hold", "+0.028%", "0.9034", "0.9049", "0.273")):
    add(f"parity_d44.{s}.ens_l90", PD, DD + [s, "declared", "d43_hcap", "halla", "rel"], P3, l90, S01E_D44,
        f"ENS L90 change against float ({D44_NOTE}; D-9 tolerance 0.1%)")
    add(f"parity_d44.{s}.ens_coverage", PD, DD + [s, "declared", "d43_hcap", "halla", "cov_alt"], F4, cov, S01E_D44,
        f"ENS coverage ({D44_NOTE})")
    add(f"parity_d44.{s}.ens_coverage_float", PD, DD + [s, "declared", "d43_hcap", "halla", "cov_ref"], F4, covf, S01E,
        "ENS coverage in the float twin")
    add(f"parity_d44.{s}.eproc_max_diff", PD, [EP, s, "d43_hcap", "max_abs_diff_log10E"], "{:.3f}", gap, S01E_D44,
        f"largest |delta log10 E| of the ENS vs CP1 e-process against float ({D44_NOTE}; tolerance 0.05)")
add("parity_d44.hold.ens_l90_2dp", PD, DD + ["hold", "declared", "d43_hcap", "halla", "rel"], lambda v: f"{100 * v:+.2f}%",
    "+0.03%", S01E_D44,
    f"holdout ENS L90 change against float at two decimals, as spec section 11's 'Fixed-point parity' wording quotes it "
    f"('within it on the holdout at +0.03%'), the rounded parity_d44.hold.ens_l90 (+0.028%) ({D44_NOTE}; D-9 tolerance "
    f"0.1%)")
add("parity_d44.kelp.esn_frz", PD, DD + ["kelp", "declared", "esn_over_esn_frz", "d43_hcap", "alt"], F4, "0.8508",
    S01E_D44, f"ESN/ESN-FRZ L90 ratio, KelpDAO ({D44_NOTE})")
add("parity_d44.kelp.esn_frz_float", PD, DD + ["kelp", "declared", "esn_over_esn_frz", "d43_hcap", "ref"], F4, "0.8543",
    S01E, "the same ratio in the float twin")
add("parity_d44.kelp.esn_frz_rel", PD, DD + ["kelp", "declared", "esn_over_esn_frz", "d43_hcap", "rel"],
    lambda v: f"{100 * v:+.2f}%", "-0.41%", S01E_D44, f"ESN/ESN-FRZ change against float ({D44_NOTE}; tolerance 0.1%)")
add("parity_d44.kelp.ens_cp1", PD, DD + ["kelp", "declared", "d43_hcap"], l90_ratio4("halla", "cp1", "L90_alt"), "0.8501",
    S01E_D44, f"ENS/CP1 L90 ratio, KelpDAO ({D44_NOTE}); KelpDAO only, research section only")
add("parity_d44.kelp.ens_cp1_float", PD, DD + ["kelp", "declared", "d43_hcap"], l90_ratio4("halla", "cp1", "L90_ref"),
    "0.8468", S01E, "the same ratio in the float twin (0.847 at three decimals)")
add("parity_d44.eproc_max_diff_2dp", PD, max_over([EP, s, "d43_hcap", "max_abs_diff_log10E"] for s in SETS3), "{:.2f}",
    "0.27", S01E_D44,
    f"the largest |delta log10 E| of the ENS vs CP1 e-process against float over the three sets, at two decimals as "
    f"spec section 11's 'Fixed-point parity' wording (R-PARITY) quotes it ('off by up to 0.27 in log10 E against 0.05, "
    f"on every set'); the source is the set that gives "
    f"the maximum, max_over lists all three ({D44_NOTE}; tolerance 0.05)")
add("parity_d44.kelp.log10E_max", PD, [EP, "kelp", "d43_hcap", "log10E_max"], "{:.3f}", "1.772", S01E_D44,
    f"peak log10 E of the ENS vs CP1 e-process, KelpDAO ({D44_NOTE})")
add("parity_d44.kelp.log10E_max_float", PD, [EP, "kelp", "off", "log10E_max"], "{:.3f}", "1.865", S01E,
    "the float twin's peak")
add("parity.kelp.E_peak_float", PD, [EP, "kelp", "off", "log10E_max"], lambda v: f"{10 ** v:.0f}", "73", S01E,
    "E at the float twin's peak of the scaled-Delta e-process ENS vs CP1 on KelpDAO, 10^1.865 (spec section 11's "
    "'Fixed-point parity' wording (R-PARITY): E about 59 against about 73 in the float twin; PREREG R-TAPE's E about 73)")
add("parity_d44.kelp.peak_tick", PD, [EP, "kelp", "d43_hcap", "peak_tick"], INT, "1,063", S01E_D44,
    "the tick of that peak, the same as the float twin's")
add("parity_d44.kelp.b_board_b_late_open", PD, ["kelpdao_tier_change_ticks", "B|b", "change_ticks", "d43_hcap", 6], INT,
    "909", S01E_D44, f"B's last KelpDAO interval under board (b) opens at 909 (float 930) ({D44_NOTE})")
add("parity_d44.kelp.bets", PD, ["A5_kelpdao_eprocess_bets", "d43_hcap", "bets"], INT, "635", S01E_D44,
    f"KelpDAO steps with a bet (den > 0) of 1,075 ({D44_NOTE})")
add("parity_d44.kelp.bets_float", PD, ["A5_kelpdao_eprocess_bets", "off", "bets"], INT, "633", S01E,
    "KelpDAO steps with a bet in the float twin")
RAW = "raw-lane scoring (D43 as first written; not what the chain scores under D44), information"
add("parity_d44.kelp.raw_lane_eproc_gap", PD, ["lane_eprocess_scaled_ens_vs_cp1", "kelp", "d43", "max_abs_diff_log10E"],
    "{:.2f}", "0.97", S01E_D44, f"largest |delta log10 E| against float on KelpDAO, {RAW}")
add("parity_d44.kelp.raw_lane_bets", PD, ["A5_kelpdao_eprocess_bets", "d43_lane", "bets"], INT, "1,075", S01E_D44,
    f"KelpDAO steps with a bet, {RAW}: every step")
# ---- D-9's tolerances (spec D24, Pass 2 S14; declared in DECLARE-3 section 2 and unchanged by DECLARE-5), as the
# declared run recorded them; the README quotes them beside the post-hoc misses. Thresholds, not results.
TOL_STUDY = "D-9 tolerance (spec D24; declared in DECLARE-3 section 2 before parity.py ran; unchanged in DECLARE-5)"
add("d9.tolerance.l90", PY, ["tolerances", "l90_rel"], lambda v: f"{100 * v:.1f}%", "0.1%", TOL_STUDY,
    "L90 within +-0.1% per predictor on each set (also ESN/ESN-FRZ, tolerances.esn_frz_rel); parity_d43.json records "
    "the same")
add("d9.tolerance.coverage_pp", PY, ["tolerances", "coverage_pp"], "{:.1f}", "0.2", TOL_STUDY,
    "pooled coverage within +-0.2 pp per predictor on each set")
add("d9.tolerance.log10E", PY, ["tolerances", "log10E"], "{:.2f}", "0.05", TOL_STUDY,
    "the scaled-Delta e-process of ENS against CP1 within 0.05 in log10 E at every step")

# ---- D37, the sabotage test (spec D37, section 11 "Safety rail"): test/reactive/Sabotage.t.sol writes
# reports/sabotage.json. A healthy FR-LAB's warmed state installed through initState with a head clamped to 0; counts,
# with no pass threshold. Synthetic fixture, not a tape; venue Foundry.
SAB = "reports/sabotage.json"
SAB_STUDY = "Foundry (sabotage test, D37)"
SAB_NOTE = ("synthetic fixture, not a tape; ticks counted from initState (tick 1 is the init tick); no pass threshold "
            "(spec D37)")
add("sabotage.gate_leaves_calibrated_ticks", SAB, ["gateLeavesCalibratedAfterTicks"], INT, "30", SAB_STUDY,
    f"ticks until the gate leaves CALIBRATED with the broken head (to tier 0, reason 4 MISCALIBRATED); {SAB_NOTE}")
for i, t in enumerate(("162", "189", "167")):
    add(f"sabotage.esn_hedge_below_5pct_ticks.m{i}", SAB, ["hedgeWeightBelow5pctAfterTicks", i], INT, t, SAB_STUDY,
        f"ticks until ESN's Hedge weight is below 5%, market {i} (one count per market); {SAB_NOTE}")
add("sabotage.esn_hedge_below_5pct_ticks.range", SAB, ["hedgeWeightBelow5pctAfterTicks"],
    lambda v: f"{min(v)}-{max(v)}", "162-189", SAB_STUDY,
    f"the three per-market counts as a range (quoted as 162-189 or 162–189); {SAB_NOTE}")
add("sabotage.esn_committed_zero", SAB, ["esnCommittedZero"], "{}", "564 of 564", SAB_STUDY,
    f"ESN commitments checked after initState that were 0 (the broken head clamps to 0 at every commit); {SAB_NOTE}")

# ---- Step 5 (after F1): the first full-day v1.2 KelpDAO run in Foundry (TAPE-TEST; PREREG 1.3, 1.4), REPLAY on the
# real Reactive system contract, not live. reports/reproduce.json (run 1: A, C2, B, D) and reports/reproduce-run2.json
# (run 2: E in slot 1; no verdict by design) as Reproduce.t.sol wrote them; the rest scored from their events by
# tape_test.py (DECLARE-7, declared before it read the events; DECLARE-8 POST HOC for one field). Seen data: a check of
# the implementation, never claim evidence (PREREG 0 item 3, S9). docs/research/RESULTS-v1.2.md scores every row.
R1, R2, TT = "reports/reproduce.json", "reports/reproduce-run2.json", "research/v12/results/tape_test.json"
FR1 = "Foundry replay, TAPE-TEST, run 1 (make reproduce; seen data, descriptive)"
FR2 = "Foundry replay, TAPE-TEST, run 2 (make reproduce; seen data, descriptive)"
FR1T = "Foundry replay, TAPE-TEST, run 1 (make reproduce; scored from its events by tape_test.py, DECLARE-7; seen data, descriptive)"
FR1TP = ("Foundry replay, TAPE-TEST, run 1 (make reproduce; scored from its events by tape_test.py, DECLARE-8; seen data, "
         "descriptive; POST HOC)")
KELP_Q = ("KelpDAO only: one day, a shock where the fast rule CP3 also wins; parity numbers, not a skill comparison "
          "(spec 11 item 1, PREREG D-10; research section only)")
ARM = lambda run, a: ["arms", {"A": "A (Equalize)", "C2": "C2 (STATIC)", "B": "B (FR-LAB)", "D": "D (FR-BASE)",  # noqa: E731
                                "E": "E (FR-E trigger)"}[a]]
for a, (stuck_s, stuck_min, exit_s, idle, wd) in {"A": ("936", "15", "432", "603", "914"),
                                                  "C2": ("432", "7", "432", "937", "1,238"),
                                                  "B": ("72", "1", "36", "685", "968"),
                                                  "D": ("72", "1", "36", "672", "954")}.items():
    p = ARM(1, a)
    add(f"reproduce.run1.{a}.stuck_s", R1, p + ["stuckSeconds"], INT, stuck_s, FR1, "stuck seconds over the tape (arm " + a + ")")
    add(f"reproduce.run1.{a}.stuck_min", R1, p + ["stuckMinutes"], INT, stuck_min, FR1,
        "stuckMinutes as Reproduce.t.sol prints it (floor of stuck seconds / 60)")
    add(f"reproduce.run1.{a}.exit_max_s", R1, p + ["exitTimeMaxSeconds"], INT, exit_s, FR1, "longest wait of one request")
    add(f"reproduce.run1.{a}.idle_bps", R1, p + ["idleBps"], INT, idle, FR1, "time-weighted idle, bps of assets")
    add(f"reproduce.run1.{a}.withdrawable_bps", R1, p + ["withdrawableBps"], INT, wd, FR1, "time-weighted withdrawable, bps")
for a, (ff, runs) in {"A": ("3", "19"), "C2": ("1", "45"), "B": ("2", "19"), "D": ("2", "18")}.items():
    add(f"reproduce.run1.{a}.first_try_failures", R1, ARM(1, a) + ["firstTryFailures"], INT, ff, FR1, "of 100 requests")
    add(f"reproduce.run1.{a}.runs_executed", R1, ARM(1, a) + ["runsExecuted"], INT, runs, FR1)
add("reproduce.run1.requests", R1, ARM(1, "A") + ["requests"], INT, "100", FR1, "depositor requests per vault (the probe)")
for a, (stuck_s, exit_s, idle, wd) in {"E": ("0", "0", "710", "1,014"), "A": ("936", "432", "603", "914")}.items():
    p = ARM(2, a)
    add(f"reproduce.run2.{a}.stuck_s", R2, p + ["stuckSeconds"], INT, stuck_s, FR2, "run 2: E is compared only with run 2's A")
    add(f"reproduce.run2.{a}.exit_max_s", R2, p + ["exitTimeMaxSeconds"], INT, exit_s, FR2)
    add(f"reproduce.run2.{a}.idle_bps", R2, p + ["idleBps"], INT, idle, FR2)
    add(f"reproduce.run2.{a}.withdrawable_bps", R2, p + ["withdrawableBps"], INT, wd, FR2)
add("reproduce.run2.E.runs_executed", R2, ARM(2, "E") + ["runsExecuted"], INT, "22", FR2)
add("reproduce.run1.verdict_b_wins", R1, ["verdictBWins"], lambda v: str(v).lower(), "false", FR1,
    "spec 8 winner rule against the better of C2 and D (docs/lab.md 6): B ties D on stuck time (72 s each), so B does "
    "not win; descriptive (D-6), not a C8 result (C8 is BANK-FORWARD only)")
add("reproduce.run1.verdict_rival_arm", R1, ["verdictRivalArm"], lambda v: {1: "C2", 3: "D"}[v], "D", FR1,
    "the rival arm: D (72 s) has less stuck time than C2 (432 s)")
add("reproduce.run1.b_minus_d.idle_pp", R1, ["arms"],
    lambda d: f"{(d['B (FR-LAB)']['idleBps'] - d['D (FR-BASE)']['idleBps']) / 100:+.2f}", "+0.13", FR1,
    "pp idle, B against D (685 against 672 bps): within the 0.5 pp allowance; the stuck condition fails (a tie)")
add("reproduce.run2.e_minus_a.idle_pp", R2, ["arms"],
    lambda d: f"{(d['E (FR-E trigger)']['idleBps'] - d['A (Equalize)']['idleBps']) / 100:+.2f}", "+1.07", FR2,
    "pp idle, E against A (710 against 603 bps): above the 0.5 pp allowance, so E does not win by the rule although it "
    "had no stuck time; descriptive, not a C8 result")
for i, t in enumerate(("347", "358", "367")):
    add(f"rgate.tick.{i}", R1, ["rGateTicks", i], INT, t, FR1, "R-GATE tick (spec 5.4)")
    add(f"rgate.frLab.tier.{i}", R1, ["frs", "frLab", "tierAtRGateTicks", i], lambda v: TIER_NAME[v], "CALIBRATED", FR1,
        "FR-LAB's tier after this tick: R-GATE met (a replay check, not a claim)")
add("reproduce.frLab.coverage", R1, ["frs", "frLab", "coverageBps"], lambda v: f"{v / 1e4:.4f}", "0.9007", FR1,
    "coverage of the published q90 (floor of 2,905 / 3,225 in bps); 0.901 at three decimals (chain expectation 0.901, "
    "float twin 0.903)")
add("reproduce.frLab.coverage_3dp", TT, ["scores", "run1", "frLab", "pub", "coverage"], F3, "0.901", FR1T,
    "2,905 of 3,225 labels")
add("reproduce.frBase.coverage", R1, ["frs", "frBase", "coverageBps"], lambda v: f"{v / 1e4:.4f}", "0.8778", FR1,
    "FR-BASE (the tuned rule CP1) coverage")
add("reproduce.frLab.ens_cp1", R1, ["frs", "frLab", "lossRatioEnsOverCp1X1e4"], lambda v: f"{v / 1e4:.4f}", "0.8486", FR1,
    KELP_Q + "; L90 of the published ensemble over CP1, store values (D44); R-TAPE's chain expectation 0.8501, float 0.8468")
add("reproduce.frLab.ens_cp1_3dp", R1, ["frs", "frLab", "lossRatioEnsOverCp1X1e4"], lambda v: f"{v / 1e4:.3f}", "0.849",
    FR1, KELP_Q)
add("reproduce.frLab.ens_lin", R1, ["frs", "frLab", "lossRatioEnsOverLinX1e4"], lambda v: f"{v / 1e4:.4f}", "0.9361", FR1,
    "ENS over LIN, KelpDAO only")
add("reproduce.frLab.ens_frz_lane", R1, ["frs", "frLab", "lossRatioEnsOverFrzX1e4"], lambda v: f"{v / 1e4:.4f}", "0.8960",
    FR1, "ENS over FRZ, the FROZEN NETWORK lane (ESN-FRZ); NOT ENS/ENS-FRZ (C1's ratio, not computed); KelpDAO only")
add("reproduce.frLab.tier_changes", R1, ["frs", "frLab", "tierChanges"], INT, "9", FR1)
add("reproduce.frBase.tier_changes", R1, ["frs", "frBase", "tierChanges"], INT, "8", FR1)
for fr, (pub, pk, sk) in {"frLab": ("141", "3", "19"), "frBase": ("110", "4", "10")}.items():
    add(f"reproduce.{fr}.publishes", R1, ["frs", fr, "publishes"], INT, pub, FR1)
    add(f"reproduce.{fr}.pokes", R1, ["frs", fr, "pokes"], INT, pk, FR1)
    add(f"reproduce.{fr}.skipped_pokes", R1, ["frs", fr, "skippedPokes"], INT, sk, FR1, "all for the RR's min gap")
    add(f"reproduce.{fr}.timeouts", R1, ["frs", fr, "timeouts"], INT, "0", FR1)
add("reproduce.run2.frE.publishes", R2, ["frs", "frE", "publishes"], INT, "75", FR2)
add("reproduce.run2.frE.pokes", R2, ["frs", "frE", "pokes"], INT, "7", FR2, "TRIGGER mode pokes regardless of the tier")
add("reproduce.scored_labels", R1, ["frs", "frLab", "scoredLabels"], INT, "3,225", FR1, "1,075 scored ticks x 3 markets")
TL = ["tiers", "frLab", "intervals"]
hhmm = lambda v: v[:5]  # noqa: E731
for i, (o, c, ou, cu) in enumerate((("78", "227", "13:46", "17:05"), ("334", "376", "19:27", "20:23"),
                                    ("526", "632", "23:43", "02:05"), ("910", "1,038", "08:15", "11:06"))):
    add(f"tapetest.frLab.open.{i}.tick", TT, TL + [i, "open_fr"], INT, o, FR1T, "FR tick at which the gate opened")
    add(f"tapetest.frLab.open.{i}.close_tick", TT, TL + [i, "close_fr"], INT, c, FR1T, "FR tick at which it closed")
    add(f"tapetest.frLab.open.{i}.utc", TT, TL + [i, "open_utc"], hhmm, ou, FR1T, "UTC (tape row time of that tick)")
    add(f"tapetest.frLab.open.{i}.close_utc", TT, TL + [i, "close_utc"], hhmm, cu, FR1T,
        "UTC; spec 11 'Gate on the replay' quotes interval 1 (the crunch) with the bank onset rate"
        if i == 1 else "UTC")
add("tapetest.frLab.earned.from_tick", TT, ["tiers", "frLab", "earned_intervals_fr", 0, "from_fr"], INT, "944", FR1T,
    "CALIBRATED -> EARNED (reason EVIDENCE); EARNED is only ever 'conditionally better than the tuned rule at some times "
    "(anytime-valid)' (spec 4.3, 11 item 4); never an achievement or a skill result")
add("tapetest.frLab.earned.to_tick", TT, ["tiers", "frLab", "earned_intervals_fr", 0, "to_fr"], INT, "1,038", FR1T,
    "EARNED -> CLOSED (MISCALIBRATED)")
add("tapetest.frLab.preposition_publishes", TT, ["operations", "run1", "frLab", "flag_preposition"], INT, "28", FR1T,
    "FR-LAB publishes carrying FLAG_PREPOSITION while EARNED (ticks 944-1037): vault B had PREPOSITION authority then")
add("tapetest.frLab.earned_recomputed_from", TT, ["eprocess", "recomputed_earned_ticks_fr", 0, 0], INT, "944", FR1TP,
    "off-chain cross-check of the EARNED interval (DECLARE-8's corrected emulation); the declared field read 910")
add("tapetest.frLab.open_share", TT, ["tiers", "frLab", "open_share"], F3, "0.392", FR1T,
    "share of the 1,083 ticks with the gate open (float twin board (b): 0.37)")
add("tapetest.frLab.switches_per_day", TT, ["tiers", "frLab", "switches_per_day"], F1, "8.0", FR1T)
add("tapetest.frBase.open_share", TT, ["tiers", "frBase", "open_share"], F3, "0.274", FR1T)
add("tapetest.tier_ticks_equal_chain_expectation_twin_numbering", TT,
    ["tiers", "frLab", "vs_expected", "d43_hcap", "equal_in_twin_numbering"], lambda v: str(v).lower(), "true", FR1T,
    "every FR-LAB gate change is one tick after the chain expectation's (FR numbers ticks from 1, S0.1c 10); in the "
    "twin's numbering all 8 equal parity_d43.json d43_hcap B|b, including 909 (float twin 930)")
# R-TAPE against its chain expectation (parity_d43.json d43_hcap) and the float twin, D-9 tolerances
PP = ["r_tape", "per_predictor_frLab"]
rel2 = lambda v: f"{100 * v:+.2f}%"  # noqa: E731
add("rtape.ens_l90_vs_chain", TT, PP + ["pub", "chain_expectation", "l90_rel"], rel2, "-0.16%", FR1T,
    "ENS L90 against R-TAPE's chain expectation: outside D-9's 0.1% (missed)")
add("rtape.ens_l90_vs_float_twin", TT, PP + ["pub", "float_twin", "l90_rel"], rel2, "-0.06%", FR1T,
    "ENS L90 against the float twin: within 0.1%")
add("rtape.cp1_l90_vs_chain", TT, PP + ["cp1", "chain_expectation", "l90_rel"], rel2, "+0.01%", FR1T, "within 0.1%")
add("rtape.ens_coverage_vs_chain_pp", TT, PP + ["pub", "chain_expectation", "coverage_diff_pp"], "{:+.2f}", "-0.06",
    FR1T, "pp, ENS coverage against the chain expectation 0.9014: within 0.2 pp")
add("rtape.ens_coverage_vs_float_pp", TT, PP + ["pub", "float_twin", "coverage_diff_pp"], "{:+.2f}", "-0.19", FR1T,
    "pp, against the float twin's 0.9026: within 0.2 pp")
add("rtape.ens_cp1_vs_chain_rel", TT, ["r_tape", "ens_over_cp1", "chain_expectation", "rel"], rel2, "-0.17%", FR1T,
    "0.8486 against 0.8501")
add("rtape.esn_esn_frz", TT, ["r_tape", "esn_over_esn_frz", "foundry"], "{:.4f}", "0.8444", FR1T,
    "ESN/ESN-FRZ L90, KelpDAO only; chain expectation 0.8508, float 0.8543")
add("rtape.esn_esn_frz_vs_chain_rel", TT, ["r_tape", "esn_over_esn_frz", "chain_expectation", "rel"], rel2, "-0.75%", FR1T,
    "outside D-9's 0.1% (missed)")
EPT = ["eprocess"]
add("rtape.eproc.log10E_max", TT, EPT + ["log10E_max"], "{:.2f}", "1.75", FR1T,
    "peak log10 E of the scaled-Delta e-process, ENS against CP1, recomputed off chain on the Foundry run's store values "
    "(chain expectation 1.77, float 1.86); descriptive (D-5), never a headline")
add("rtape.eproc.E_peak", TT, EPT + ["log10E_max"], lambda v: f"{10 ** v:.0f}", "56", FR1T,
    "E at that peak (chain expectation about 59, float about 73)")
add("rtape.eproc.peak_tick_twin", TT, EPT + ["peak_tick_twin"], INT, "1,063", FR1T, "the same tick as both expectations")
add("rtape.eproc.max_diff_stored_points", TT, EPT + ["vs", "d43_hcap", "max_abs_diff_at_stored_points"], "{:.2f}",
    "0.07", FR1T, "largest |delta log10 E| at the points parity_d43.json stores (twin tick 367): outside 0.05 (missed)")
add("rtape.eproc.bets", TT, EPT + ["bets"], INT, "635", FR1T, "steps with a bet, of 1,075 (chain expectation 635)")
add("rtape.eproc.onchain_eMin_earned", TT, EPT + ["onchain_eMin_at_tier_changes", 7, "eMin_log10E"], "{:.3f}", "1.015",
    FR1T, "the chain's own min_j log10 E_j in TierChanged at 944 (E about 10.4 >= 10)")
# D-1, D-2, D-10 on the Foundry run
add("tapetest.d1.esn_mean", TT, ["d1_hedge_weights", "esn", "mean"], F3, "0.201", FR1T, "ESN's Hedge weight (equal share 0.20)")
add("tapetest.d1.lin_mean", TT, ["d1_hedge_weights", "lin", "mean"], F3, "0.200", FR1T)
add("tapetest.d1.esn_lin_max", TT, ["d1_hedge_weights", "esn_plus_lin", "max"], F3, "0.403", FR1T, "equal 0.40")
D2T = ["d2_network_effect"]
add("tapetest.d2.abs.median", TT, D2T + ["abs_bp", "median"], F1, "1.0", FR1T,
    "bp; the network with the linear head, on the published q90; about half the market-ticks are bound at 100%")
add("tapetest.d2.abs.p95", TT, D2T + ["abs_bp", "p95"], F0, "79", FR1T, "bp")
add("tapetest.d2.abs.max", TT, D2T + ["abs_bp", "max"], F0, "215", FR1T, "bp")
add("tapetest.d2.not_both_bound.median", TT, D2T + ["POSTHOC_not_both_bound_abs_bp", "median"], F0, "17", FR1T,
    "bp, DECLARE-2's post-hoc not-both-bound definition (post hoc)")
add("tapetest.d2.pull.m1.median", TT, D2T + ["pull_twin_331_355", "M1", "median"], F0, "-16", FR1T, "bp, twin ticks 331-355")
add("tapetest.d2.pull.m2.median", TT, D2T + ["pull_twin_331_355", "M2", "median"], F0, "-10", FR1T, "bp, twin ticks 331-355")
add("tapetest.d10.esn_cp1", TT, ["scores", "run1", "frLab"], lambda d: f"{d['esn']['L90'] / d['cp1']['L90']:.3f}", "0.800",
    FR1T, KELP_Q)
add("tapetest.d10.cp3_cp1", TT, ["scores", "run1", "frLab"], lambda d: f"{d['cp3']['L90'] / d['cp1']['L90']:.3f}", "0.818",
    FR1T, KELP_Q)
JB = ["ratios_joint_block", "pub/cp1", "fixed256"]
add("tapetest.ens_cp1.j256.lo", TT, JB + ["lo"], F3, "0.789", FR1T, KELP_Q + "; joint-market 256-tick blocks (PREREG 5)")
add("tapetest.ens_cp1.j256.hi", TT, JB + ["hi"], F3, "0.960", FR1T, KELP_Q)
add("tapetest.frLab.pokes_while_closed", TT, ["operations", "run1", "frLab", "pokes_while_closed"], INT, "0", FR1T,
    "D-8: no RRPoked or RRPokeSkipped of FR-LAB while CLOSED (FR-BASE also 0)")

# ---- Step 5: the Mini's Foundry rehearsal (make mini) and make demo. DEMO (kind 2): no claims (spec 5.5, 11).
MJ, SJ, DJ = "reports/mini/mini.json", "reports/mini/scan.json", "reports/demo/demo.json"
MINI = "Foundry replay of the Mini (make mini; KelpDAO ticks 250-370; DEMO, no claims)"
DEMO = "Foundry replay (make demo; KelpDAO ticks 250-370; DEMO, no claims)"
LR = ["lREACT"]
add("mini.lreact.frLab", MJ, LR + ["frLab", "lREACT"], "{:.3f}", "13.522", MINI,
    "lREACT for FR-LAB's 487 reactions over the window: an estimate at spec 9.3's fees, not a measurement")
add("mini.lreact.rrA", MJ, LR + ["rrA", "lREACT"], "{:.3f}", "0.312", MINI, "RR-A, 27 reactions; estimate")
add("mini.lreact.rrB", MJ, LR + ["rrB", "lREACT"], "{:.3f}", "0.325", MINI, "RR-B, 28 reactions; estimate")
add("mini.lreact.total", MJ, LR + ["totalLREACT"], "{:.3f}", "14.159", MINI, "estimate")
add("mini.lreact.frLab_reactions", MJ, LR + ["frLab", "reactions"], INT, "487", MINI)
add("mini.tier_change_tick", MJ, ["tierChanges", 0, "sourceTick"], INT, "342", MINI, "FR-LAB CLOSED -> CALIBRATED")
add("mini.publishes", MJ, ["events", "PublishRequested"], INT, "12", MINI)
add("mini.pokes", MJ, ["events", "RRPoked"], INT, "1", MINI, "one loop: the run it caused was a NoOp")
add("mini.armA.stuck_s", MJ, ["armA", "stuckSeconds"], INT, "1,617", MINI, "vaults A and B identical in this window")
add("mini.armA.served", MJ, ["armA"], lambda d: f"{d['served']} of {d['requests']}", "15 of 18", MINI)
add("scan.count", SJ, ["count"], INT, "0", MINI, "J6 scan: runs of vault B whose plan differs from the bot's (honest row)")
add("scan.runsB", SJ, ["runsB"], INT, "4", MINI, "runs of vault B in the window")
add("demo.counts.runsB", DJ, ["counts", "runsB"], INT, "4", DEMO, "the video's honest row: runs of the Foresight vault")
add("demo.counts.diffs", DJ, ["counts", "diffs"], INT, "0", DEMO, "runs whose plans differ")
add("demo.counts.publishes", DJ, ["counts", "publishes"], INT, "12", DEMO)
add("demo.counts.heroTicks", DJ, ["counts", "heroTicks"], INT, "121", DEMO, "ticks in the hero series")
HT = ["demo"]
add("demo.hero.netBp.median", TT, HT + ["netBp", "median"], "{:.1f}", "28.7", DEMO,
    "bp, the network with the linear head on market L's published q90 (hero series, 121 ticks)")
add("demo.hero.netBp.max", TT, HT + ["netBp", "max"], "{:.1f}", "48.2", DEMO, "bp")
add("demo.hero.netBp.min", TT, HT + ["netBp", "min"], "{:.1f}", "-18.9", DEMO, "bp")
add("demo.hero.ensMinusRuleBp.median", TT, HT + ["ensMinusRuleBp", "median"], "{:.1f}", "17.4", DEMO,
    "bp, published q90 minus the tuned rule's (CP1), market L")
add("demo.hero.ensMinusRuleBp.max", TT, HT + ["ensMinusRuleBp", "max"], "{:.1f}", "44.6", DEMO, "bp")
add("demo.hero.ensMinusRuleBp.min", TT, HT + ["ensMinusRuleBp", "min"], "{:.1f}", "-2.1", DEMO, "bp")
add("demo.hero.runs.team", TT, HT + ["runs", "team"], INT, "3", DEMO, "runs of the vault by the team's schedule")
add("demo.hero.runs.foresight", TT, HT + ["runs", "foresight"], INT, "1", DEMO, "runs after a Foresight poke")
for i, t in enumerate(("8.2", "0.7", "94.0", "39.9")):
    add(f"demo.hero.withdrawal.{i}", DJ, ["hero", "withdrawals", i, "eth"], F1, t, DEMO,
        "ETH, other lenders' withdrawals on market L in the window: the tape's mainnet Morpho Withdraw logs summed per "
        "frame (the hero chart's rug)")

# ---- quoted from documents, each checked against its source (DECLARE-3 section 5)
TIER_NAME = {0: "CLOSED", 1: "CALIBRATED", 2: "EARNED", 255: "not reached"}
TEAM_EX ="lib/morpho-vault-v2-reallocation/deploy/example.json"  # the team repo, pinned submodule bf6f162
REACTIVE_BLOCK_S = 0.8  # the team's own comment in example.json: "Reactive blocks (~0.8 s)"
LASNA_BLOCK_S = 1.083  # docs/architecture.md (unit conversions), deploy/lab.json _comment
SPEC = "docs/spec-v1.2.md"


def _text(path: str) -> str:
    with open(os.path.join(VC.ROOT, path)) as f:
        return f.read()


def _json(path: str):
    return json.loads(_text(path))


def md_section(path: str, heading: str) -> str:
    """The markdown section whose heading line starts with `heading` (e.g. "### 9.3"), up to the next heading of the
    same or a higher level."""
    lines = _text(path).splitlines()
    start = next(i for i, ln in enumerate(lines) if ln.startswith(heading + " "))
    level = len(heading.split()[0])
    end = next((j for j in range(start + 1, len(lines))
                if lines[j].startswith("#") and len(lines[j].split()[0]) <= level), len(lines))
    return "\n".join(lines[start:end])


def _sketch():
    import vault_sim as V  # research/vault_sim.py: constants only (no data)

    return V


def chk_heartbeat():
    ex = _json(TEAM_EX)["reactive"]
    lasna = [_json(p)["reactive"]["heartbeatBlocks"] for p in ("deploy/lab.json", "deploy/mini.json")]
    V = _sketch()
    h = [ex["heartbeatBlocks"] * REACTIVE_BLOCK_S / 3600] + [b * LASNA_BLOCK_S / 3600 for b in lasna] + [
        V.HEARTBEAT * V.TICK / 3600]
    ok = all(f"{x:.1f}" == "4.8" for x in h) and "heartbeatBlocks 21600 is ~4.8 h" in ex["_comment"]
    note = (f"team RR heartbeat: {TEAM_EX} reactive.heartbeatBlocks = {ex['heartbeatBlocks']} Reactive blocks x 0.8 s "
            f"(the file's own comment: ~4.8 h); our deploy/lab.json and deploy/mini.json store the same duration in "
            f"Lasna blocks, {lasna[0]} x 1.083 s; the sketch's HEARTBEAT is {V.HEARTBEAT} ticks of 80 s")
    return h[0], ok, note


def chk_min_gap():
    ex = _json(TEAM_EX)["reactive"]
    lasna = [_json(p)["reactive"]["minGapBlocks"] for p in ("deploy/lab.json", "deploy/mini.json")]
    V = _sketch()
    m = [ex["minGapBlocks"] * REACTIVE_BLOCK_S / 60] + [b * LASNA_BLOCK_S / 60 for b in lasna] + [V.MIN_GAP * V.TICK / 60]
    ok = all(f"{x:.0f}" == "12" for x in m) and _json(TEAM_EX)["settings"]["cooldownSeconds"] <= ex["minGapBlocks"] * 0.8
    note = (f"team RR minimum gap: {TEAM_EX} reactive.minGapBlocks = {ex['minGapBlocks']} Reactive blocks x 0.8 s "
            f"(at least the allocator cooldown); deploy/lab.json and deploy/mini.json {lasna[0]} Lasna blocks x 1.083 s; "
            f"the sketch's MIN_GAP is {V.MIN_GAP} ticks of 80 s")
    return m[0], ok, note


EVENTS_PER_DAY = 300 * 0.017 + 874 * 0.013  # spec 9.4: Morpho events and Aave updates per day at their fees
TICKS_PER_DAY = 1067


def chk_cost(kind: str):
    s93, s94 = md_section(SPEC, "### 9.3"), md_section(SPEC, "### 9.4")
    common = ["100 gwei", "1,067 ticks", "≈ 51 REACT/day, against FR-MAIN's ≈ 119"]
    if kind == "ensemble":
        gas = (248.1 + 242.7 + 170.3 + 300) * 1e3  # FR-MAIN tick, three hops, incl. 100k per reaction
        phrases = common + ["248.1k + 242.7k + 170.3k + 300k", "300 Morpho × 0.017 + 874 Aave × 0.013", "119 REACT/day"]
    else:
        gas = 326e3  # FR-BASE tick (one hop), incl. its 100k
        phrases = common + ["≈ 326k"]
    v = gas * 100e-9 * TICKS_PER_DAY + EVENTS_PER_DAY
    present = all(ph in s93 + s94 for ph in phrases)
    return v, present, (f"spec 9.3/9.4 text checked; arithmetic: {gas / 1e3:.1f}k gas x 100 gwei per tick x "
                        f"{TICKS_PER_DAY} ticks/day + events {EVENTS_PER_DAY:.2f} = {v:.2f} REACT/day (estimate)")


FUZZ_COUNT = 32768  # the per-fuzzer count docs/vault.md 2.3 quoted; never verified here


def chk_fuzz():
    """docs/vault.md 2.3 quoted a per-fuzzer fuzz count (FUZZ_COUNT; at phase D it no longer does), but no run at that
    count is recorded (phase B verifier): foundry.toml's profiles set fewer and no log or command exists. Listed with
    checked: false until a run is recorded. The note names the count apart from the word for runs (the claims lint's
    run-count rule)."""
    import re

    n = f"{FUZZ_COUNT:,d}"
    quote = "passed " + n + " runs each"
    sec = md_section("docs/vault.md", "### 2.3")
    prof = dict(re.findall(r"\[profile\.([A-Za-z0-9_]+)\.fuzz\]\s*\nruns\s*=\s*(\d+)", _text("foundry.toml")))
    where = (f"docs/vault.md 2.3 gives a per-fuzzer count of {n}" if quote in sec else
             f"docs/vault.md 2.3 NO LONGER gives the per-fuzzer count of {n} it gave when this entry was added (spec "
             "section 11 and reports/phase1.md still mention it)")
    note = (f"NOT VERIFIED: {where}, but no fuzz run at that count is recorded in this repository: foundry.toml sets "
            + ", ".join(f"{k} {int(v):,d}" for k, v in sorted(prof.items()))
            + " and no log or command at that count exists (reports/phase1.md says the vault package also reports "
              "it). Drop the number or qualify it as the vault package's own report until the run and its log are "
              "recorded under reports/.")
    return FUZZ_COUNT, quote in sec, note


KELP_SEC = "docs/spec.md"  # section 2, "KelpDAO, 2026-04-18 UTC (block level, from RPC)"


def _kelp_rows():
    """The section 2 table: (market, HH:MM:SS) in its order; Aave first, then the Morpho markets."""
    import re

    sec = md_section(KELP_SEC, "## 2.")
    return sec, [(m.group(1).strip(), m.group(2)) for m in re.finditer(r"^\|\s*([^|]+?)\s*\|\s*(\d\d:\d\d:\d\d)\b", sec, re.M)]


def chk_kelp_run():
    sec, _ = _kelp_rows()
    ok = "a 25,133 ETH supply run by curator vaults" in sec
    return 25133, ok, ("docs/spec.md section 2: 'a 25,133 ETH supply run by curator vaults, with 0 liquidations' (KelpDAO, "
                       "2026-04-18, block-level archive reads); the tape-level sum was not recomputed here (KelpDAO tape "
                       "runs wait for the user)")


def chk_kelp_minutes():
    _, rows = _kelp_rows()
    sec_of = lambda t: int(t[:2]) * 3600 + int(t[3:5]) * 60 + int(t[6:])  # noqa: E731
    aave = next(t for m, t in rows if m.startswith("Aave"))
    morpho = [(m, t) for m, t in rows if not m.startswith("Aave")]
    m4, t4 = morpho[3]
    v = (sec_of(t4) - sec_of(aave)) / 60
    ok = aave == "19:45:23" and t4 == "20:11:59" and len(morpho) == 4
    return v, ok, (f"docs/spec.md section 2 table: Aave Core WETH >= 99% at {aave} UTC, the fourth Morpho market ({m4}) "
                   f"at {t4} UTC: {v:.1f} minutes")


def chk_horizon():
    sec = md_section(SPEC, "### 3.2")
    return 8 * 80 / 60, "8 ticks (640 s at 80 s)" in sec, "spec 3.2: H = 8 ticks of 80 s = 640 s"


def chk_sabotage_threshold():
    """D37's reporting threshold (a definition, not a result): spec D37's row and Sabotage.t.sol's SHARE_BPS agree."""
    import re

    row = next(ln for ln in _text(SPEC).splitlines() if ln.startswith("| D37 |"))
    m = re.search(r"SHARE_BPS\s*=\s*(\d+)\s*;", _text("test/reactive/Sabotage.t.sol"))
    bps = int(m.group(1)) if m else None
    ok = "ticks until ESN's Hedge weight is below 5%" in row and bps == 500
    return (float("nan") if bps is None else bps / 10_000), ok, (
        f"spec D37: (ii) 'ticks until ESN's Hedge weight is below 5%'; test/reactive/Sabotage.t.sol SHARE_BPS = {bps} "
        f"bps; the definition behind sabotage.esn_hedge_below_5pct_ticks.*, not a result")


def chk_lead():
    t = _text("docs/research/S0.1-skill-report.md")
    return None, "633 of 701 episode onsets" in t, "S0.1 (v1 configuration): fast onsets within one RR minGap"


# (id, text, study, source, format of the value, check)
DOC_CHECKS = [
    ("rr.heartbeat_h", "4.8", "team code (pinned submodule bf6f162)", f"{TEAM_EX}#/reactive/heartbeatBlocks",
     "{:.1f}", chk_heartbeat),
    ("rr.min_gap_min", "12", "team code (pinned submodule bf6f162)", f"{TEAM_EX}#/reactive/minGapBlocks", "{:.0f}",
     chk_min_gap),
    ("cost.ensemble_react_per_day", "119", "spec estimate (fees at 100 gwei)", f"{SPEC} 9.3, 9.4", "{:.0f}",
     lambda: chk_cost("ensemble")),
    ("cost.rule_only_react_per_day", "51", "spec estimate (fees at 100 gwei)", f"{SPEC} 9.3", "{:.0f}",
     lambda: chk_cost("rule")),
    ("kelpdao.supply_run_eth", "25,133", "spec section 2 (KelpDAO 2026-04-18, archive reads)", f"{KELP_SEC} 2", "{:,d}",
     chk_kelp_run),
    ("kelpdao.minutes_aave99_to_fourth_morpho", "27", "spec section 2 (KelpDAO 2026-04-18, archive reads)",
     f"{KELP_SEC} 2", "{:.0f}", chk_kelp_minutes),
    ("horizon.minutes", "10.7", "spec 3.2 (H = 8 ticks of 80 s)", f"{SPEC} 3.2", "{:.1f}", chk_horizon),
    ("lead.crunches_faster_than_gap", "633 of 701", "S0.1 (v1 configuration)", "docs/research/S0.1-skill-report.md",
     None, chk_lead),
    ("sabotage.threshold.esn_hedge_weight_pct", "5%", "D37 threshold (spec D37; Foundry sabotage test, a definition)",
     f"{SPEC} D37; test/reactive/Sabotage.t.sol SHARE_BPS", PCT0, chk_sabotage_threshold),
]

# ---- quoted from documents, the quote found in its source but the underlying fact not verified (checked: false)
UNVERIFIED = [
    ("fuzz.runs", "32,768", "Foundry fuzz (vault package's own report; no run recorded)", "docs/vault.md 2.3", chk_fuzz),
]

# ---- quoted from documents, not checked here
DOC_ENTRIES = [
    ("hedge.beta30.l90", "1.015", "research/ensemble/train_choice.json grids, [C 3]", "against 0.968 x CPg, july-train"),
]


def get(obj, ptr):
    for k in ptr:
        obj = obj[k]
    return obj


def _as_number(text: str):
    """The number a formatted text shows ("0.850", "+0.106%", "1,075"), or None."""
    try:
        return float(text.replace(",", "").replace("%", "").replace("+", ""))
    except ValueError:
        return None


def build() -> dict:
    cache, out, sources = {}, [], {}
    for id_, src, ptr, fmt, text, study, note in JSON_ENTRIES:
        if src not in cache:
            p = os.path.join(VC.ROOT, src)
            with open(p) as f:
                cache[src] = json.load(f)
            sources[src] = VC.sha256(p)
        over = None
        if isinstance(ptr, dict):  # max_over(...): the quoted number is the largest of these values
            over = ptr["max_over"]
            ptr = max(over, key=lambda p_: get(cache[src], p_))
        v = get(cache[src], ptr)
        got = fmt(v) if callable(fmt) else fmt.format(round(v) if fmt == INT else v)
        got = got.replace("−", "-")
        src_obj = None
        if isinstance(v, (dict, list, str)):  # computed from a source object or string: keep the number, not the source
            src_obj, v = v, _as_number(got)
        e = {"id": id_, "text": text, "value": v, "source": f"{src}#/" + "/".join(map(str, ptr)), "study": study,
             "checked": True, "matches": got == text, "formatted": got, "note": note}
        if src_obj is not None and v is None:  # not a plain number ("6 of 7"): keep the object it was formatted from
            e["source_value"] = src_obj
        if over is not None:
            e["max_over"] = [f"{src}#/" + "/".join(map(str, p_)) for p_ in over]
        out.append(e)
    for id_, text, study, src, fmt, fn in DOC_CHECKS:
        v, ok, note = fn()
        got = text if fmt is None else fmt.format(v)
        out.append({"id": id_, "text": text, "value": v, "source": src, "study": study, "checked": True,
                    "matches": bool(ok and got == text), "formatted": got, "note": note})
    for id_, text, study, src, fn in UNVERIFIED:
        v, in_src, note = fn()
        out.append({"id": id_, "text": text, "value": v, "source": src, "study": study, "checked": False,
                    "matches": None, "quote_in_source": bool(in_src), "note": note})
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
