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
The Mini on chain (O4; DEMO, no claims) is read from its committed records, never from an RPC: `onchain.*` entries
(internal study name "On-chain, Mini (DEMO)"; the judge-facing label is spec 11's "On-chain replay") from
reports/mini-onchain.json, reports/mini-replay/clock.json and the Commit broadcast;
`clockreplay.*` ("Foundry clock replay", POST HOC) from reports/mini-replay/; P6's own checks (the trace hashes
recomputed from the JSONL traces, O3's commitments against their source files, the address files' keccak256) are
DOC_CHECKS.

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
# Every ordered pair by spec 8's rule (X beats Y iff stuck(X) < stuck(Y) and idle(X) <= idle(Y) + 0.5 pp), on this one
# tape, descriptive (D-6; C8 is BANK-FORWARD only). Run 1 holds A, C2, B, D; run 2 holds A, E, B, D (E is never compared
# across runs). Phase I verifier; orchestrator decision (disclose run 2's E against B and D).
PAIR_NOTE = "on this one tape, point estimates; descriptive, one tape, not a C8 verdict (C8 is BANK-FORWARD only)"
for run, src, study, (x, y), verdict in (
        (1, R1, FR1, ("B", "A"), "no: stuck lower, idle above the 0.5 pp allowance"),
        (1, R1, FR1, ("D", "A"), "no: stuck lower, idle above the 0.5 pp allowance"),
        (1, R1, FR1, ("C2", "A"), "no: stuck lower, idle above the 0.5 pp allowance"),
        (1, R1, FR1, ("B", "C2"), "meets both conditions on this one tape; D, with no ensemble, had the same 72 s"),
        (1, R1, FR1, ("D", "C2"), "meets both conditions on this one tape"),
        (2, R2, FR2, ("E", "B"), "meets both conditions within run 2: the ungated trigger had less stuck time than B "
                                 "within the 0.5 pp idle allowance; reacting without the gate did at least as well here"),
        (2, R2, FR2, ("E", "D"), "meets both conditions within run 2: the ungated trigger had less stuck time than D "
                                 "within the 0.5 pp idle allowance; reacting without the gate did at least as well here")):
    a, b = ARM(run, x)[1], ARM(run, y)[1]
    add(f"reproduce.run{run}.{x.lower()}_minus_{y.lower()}.idle_pp", src, ["arms"],
        lambda d, a=a, b=b: f"{(d[a]['idleBps'] - d[b]['idleBps']) / 100:+.2f}",
        {("B", "A"): "+0.82", ("D", "A"): "+0.69", ("C2", "A"): "+3.34", ("B", "C2"): "-2.52", ("D", "C2"): "-2.65",
         ("E", "B"): "+0.25", ("E", "D"): "+0.38"}[(x, y)], study,
        f"pp idle, {x} against {y} (run {run}); by the rule: {verdict}; {PAIR_NOTE}")
for a, (stuck_s, idle) in {"B": ("72", "685"), "D": ("72", "672")}.items():
    add(f"reproduce.run2.{a}.stuck_s", R2, ARM(2, a) + ["stuckSeconds"], INT, stuck_s, FR2,
        "run 2's B and D rows equal run 1's in every field; E is compared with them only within run 2")
    add(f"reproduce.run2.{a}.idle_bps", R2, ARM(2, a) + ["idleBps"], INT, idle, FR2)
for i, t in enumerate(("347", "358", "367")):
    add(f"rgate.tick.{i}", R1, ["rGateTicks", i], INT, t, FR1, "R-GATE tick (spec 5.4)")
    add(f"rgate.frLab.tier.{i}", R1, ["frs", "frLab", "tierAtRGateTicks", i], lambda v: TIER_NAME[v], "CALIBRATED", FR1,
        "FR-LAB's tier after this tick: R-GATE met (a replay check, not a claim)")
add("reproduce.frLab.coverage", R1, ["frs", "frLab", "coverageBps"], lambda v: f"{v / 1e4:.4f}", "0.9007", FR1,
    "coverageBps as Reproduce.t.sol stores it: 9007 is FLOORED (2,905 / 3,225 = 0.90078); quote 0.9008 "
    "(tapetest.frLab.coverage_4dp) everywhere; this entry only records the stored bps (chain expectation 0.901, "
    "float twin 0.903)")
add("tapetest.frLab.coverage_4dp", TT, ["scores", "run1", "frLab", "pub", "coverage"], "{:.4f}", "0.9008", FR1T,
    "coverage of the published q90, 2,905 of 3,225 labels (0.90078), rounded; the stored coverageBps 9007 is floored")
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

# ---- The Mini on chain (O4, 2026-12-03; DEMO, kind 2: no claims, PREREG 4, spec 5.5 and 11). The tape is a REPLAY of
# Ethereum mainnet (KelpDAO ticks 250-370, mainnet blocks 24,908,279-24,909,081) driven on Base Sepolia at 1x: NOT live.
# Label "On-chain, Mini (DEMO)": reports/mini-onchain.json (ops/mini_loops.ts, P5: read-only from Lasna and Base Sepolia;
# each leg joined by the Reactive receipt's refs and each callback by its payload, never by time), reports/mini-replay/
# clock.json (P4's read-only extractor: every reaction after the lock) and the Commit broadcast (read, never written).
# Label "Foundry clock replay": reports/mini-replay/summary.json and its replays (make mini-replay, P4), a POST HOC
# reproduction analysis of the recorded run, not pre-registered; it says nothing about skill. The rehearsal's own numbers
# keep MINI's label. docs/research/RESULTS-v1.2.md section 10 reports every row, misses first.
OC, OCK, OCS = "reports/mini-onchain.json", "reports/mini-replay/clock.json", "reports/mini-replay/summary.json"
O3B = "broadcast/Commit.s.sol/5318007/run-1796318742398.json"  # O3's 12 commits (GROUP=o3)
ADB = "broadcast/Commit.s.sol/5318007/run-1796324934610.json"  # addresses-mini's 2 commits
COO = "reports/mini-replay/clock-origin-order/"
ONC = "On-chain, Mini (DEMO)"  # internal study name; judge-facing text labels these "On-chain replay" (spec 11, phase K)
FCR = "Foundry clock replay (make mini-replay; POST HOC reproduction of the Mini's on-chain run; DEMO, no claims)"
ONC_TAG = "REPLAY of Ethereum mainnet KelpDAO ticks 250-370 on Lasna and Base Sepolia, NOT live; DEMO, no claims"


def onc(id_, src, ptr, fmt, text, note=""):
    add(f"onchain.{id_}", src, ptr, fmt, text, ONC, f"{note}; {ONC_TAG}" if note else ONC_TAG)


def fcr(id_, ptr, fmt, text, note="", src=OCS):
    add(f"clockreplay.{id_}", src, ptr, fmt, text, FCR, note)


tok = lambda n: lambda s: f"{float(s):.{n}f}"  # noqa: E731  (a decimal string, as the record keeps it)
word = lambda i: lambda h: str(int(h[2 + 64 * i: 2 + 64 * (i + 1)], 16))  # noqa: E731  (event data word i)
blk = lambda h: f"{int(h, 16):,d}"  # noqa: E731  (a receipt's hex block number)
low = lambda v: str(v).lower()  # noqa: E731
hms = lambda v: v[11:19]  # noqa: E731  (HH:MM:SS of an ISO UTC time)

# Misses first: O4's acceptance (build plan 4 O4), FR-LAB's decoded-event trace equal to the rehearsal's
T_, TF = ["trace"], ["trace", "foundry"]
onc("trace.equal_to_rehearsal", OC, TF + ["equal"], low, "false",
    "O4's acceptance: FR-LAB's decoded-event trace on chain (ConfigLocked left out, AckReceived reduced to its status) "
    "equal to the Foundry rehearsal's (make mini): MISSED")
onc("trace.events", OC, T_ + ["events"], INT, "949", "FR-LAB events after lockConfig (Lasna block 9,870,744)")
onc("trace.hash", OC, T_ + ["traceHash"], "{}", "0x0c7a1cbe4a82a374228feda36ae1ac2dfaedc17d541b8f8e655c26120a3afe85",
    "FR-LAB's trace hash on chain (MiniRehearsal.t.sol's rule); recomputed by P6 in onchain.trace.hash_recomputed")
add("mini.trace.events", OC, TF + ["events"], INT, "951", MINI, "the rehearsal's FR-LAB trace (reports/mini/fr-lab-trace.jsonl)")
add("mini.trace.hash", MJ, ["frLabTraceHash"], "{}", "0xa0246e73d6fd893e6f8cf1283cc9d27affe2e0e6cfee3f84dfb1e1bb81e4fa78",
    MINI, "the rehearsal's FR-LAB trace hash, the one O4's acceptance compared against")
add("mini.weights_hash", MJ, ["frLabWeightsHash"], "{}", "0x6869bcaf53a34d43aac8719f6cf86c96459e2429a8624583580a40a9a1c7be32",
    MINI, "FR-LAB's final weightsHash in the rehearsal")
FD = TF + ["firstDifference"]
onc("trace.first_difference.index", OC, FD + ["index"], INT, "2", "the first differing event: tick 1's PublishRequested")
onc("trace.first_difference.ttl", OC, FD + ["onchain", "data"], word(1), "648",
    "tick 1's publish ttl on chain (8 x tickSecs; tickSecs is the Lasna block.timestamp gap, ForesightTick.sol:83-85)")
onc("trace.first_difference.tick_secs", OC, FD + ["onchain", "data"], lambda h: str(int(word(1)(h)) // 8), "81",
    "tickSecs at tick 1 on chain (ttl / 8): the Lasna clock")
add("mini.trace.first_difference.ttl", OC, FD + ["foundry", "data"], word(1), "640", MINI, "tick 1's publish ttl in the rehearsal")
add("mini.trace.first_difference.tick_secs", OC, FD + ["foundry", "data"], lambda h: str(int(word(1)(h)) // 8), "80", MINI,
    "tickSecs at tick 1 in the rehearsal: 80 s of tape time")
for ev, t in (("Committed", "121"), ("Scored", "339"), ("EnsembleStep", "113"), ("TrainStep", "113"),
              ("TickContinue", "234"), ("TierChanged", "1"), ("PublishRequested", "11"), ("AckReceived", "11"),
              ("RebalanceObserved", "3"), ("RRPokeSkipped", "3")):
    onc(f"trace.count.{ev}", OC, T_ + ["counts", ev], INT, t, f"FR-LAB {ev} events on chain")
onc("trace.count.RRPoked", OC, T_ + ["counts"], lambda d: str(d.get("RRPoked", 0)), "0",
    "no FR-LAB poke reached RR-B: all 3 were skipped (SKIP_MIN_GAP); so no publish -> ForecastAck -> RRPoked -> "
    "RebalanceProcessed loop exists on chain")
for ev, t in (("PublishRequested", "12"), ("AckReceived", "12"), ("RRPoked", "1"), ("RRPokeSkipped", "1")):
    add(f"mini.trace.count.{ev}", MJ, ["events", ev], INT, t, MINI, f"the rehearsal's FR-LAB {ev} count")
onc("trace.model_events", OCK, ["frLabTrace", "modelLogs"], INT, "921",
    "the model path (Committed, EnsembleStep, Scored, TierChanged, TrainStep, TickContinue and the integrity events)")
onc("trace.model_hash", OCK, ["frLabTrace", "modelTraceHash"], "{}",
    "0xe970afc213192226d62e06d56da2cc6ebeb20d1e360bce3feb19acb1268afff8", "the model path's hash on chain (P4's extractor)")
onc("weights_hash", OCK, ["frLabViews", "weightsHash"], "{}",
    "0x50b52870887b336da431f5f0d79a646b6afbc6d8a44feaa16cd2c415c0042ed2", "FR-LAB's weightsHash read at Lasna block 9,885,784")
for k, t in (("total", "551"), ("frLab", "485"), ("rrA", "33"), ("rrB", "33"), ("failed", "0")):
    onc(f"reactions.{k}", OCK, ["reactions", k], INT, t,
        "Lasna reactions after the lock to block 9,885,784 (every trigger() of the system contract; P4's extractor); the "
        "rehearsal priced 487 for FR-LAB" if k == "frLab" else "Lasna reactions after the lock to block 9,885,784")
onc("cross.count", OCK, ["frLabAdmit", "crossCount"], INT, "24",
    "Morpho logs delivered to FR-LAB with the cross bit set (event input lane 3: an earlier log of the same origin tx "
    "touched another market); no Foundry run sets it (the test library delivers tx hash 0)")
onc("cross.from_one_mainnet_tx", OCK, ["frLabAdmit"], lambda d: f"{d['crossFromOneMainnetTx']} of {d['crossCount']}",
    "24 of 24", "cross-bit logs whose earlier other-market log came from the same mainnet transaction (genuine "
    "cross-market mainnet transactions)")
onc("admit.dropped", OCK, ["frLabAdmit", "dropped"], INT, "0", "on-chain deliveries dropped by FR-LAB's cursor")

# The lock and the pre-registration commits (O3, F2)
onc("lock.block", OC, ["lock", "block"], INT, "9,870,744", "FR-LAB's lockConfig (ConfigLocked)")
onc("lock.utc", OC, ["lock", "utc"], hms, "17:31:59", "Lasna block time of the lock, 2026-12-03")
onc("o3.commits", O3B, ["receipts"], lambda L: f"{sum(r['status'] == '0x1' for r in L)} of {len(L)}", "12 of 12",
    "O3's PreRegistry commits mined with status 1 (Commit.s.sol GROUP=o3)")
onc("o3.first_block", O3B, ["receipts", 0, "blockNumber"], blk, "9,870,370", "Lasna block of O3's first commit")
onc("o3.last_block", O3B, ["receipts", 11, "blockNumber"], blk, "9,870,392",
    "Lasna block of O3's last commit: every one mined before the lock at 9,870,744 (F2's order)")
onc("o3.prereg_sha256", O3B, ["transactions", 0, "arguments", 1], "{}",
    "0x081b3db4760c50830f7ad0add347fb38ae84c8de3fd2b7e46eb5f7c9a7ae6573",
    "PreRegistry index 0: the frozen PREREG's sha256 (reports/prereg/v1.2.sha256)")
onc("addresses.commits", ADB, ["receipts"], lambda L: f"{sum(r['status'] == '0x1' for r in L)} of {len(L)}", "2 of 2",
    "addresses-mini's commits (PreRegistry indices 12 and 13)")
PC = ["tape", "committed"]
onc("registry.entries", OC, PC + ["preRegistryEntries"], INT, "14", "PreRegistry entries: O3's 12 and addresses-mini's 2")
onc("registry.schedule_index", OC, PC + ["scheduleHashInPreRegistry"], INT, "10", "the Mini window's schedule hash")
onc("registry.probe_schedule_index", OC, PC + ["probeScheduleHashInPreRegistry"], INT, "11", "the probe's schedule hash")
onc("registry.tape_hash", OC, PC + ["tapeHashInPreRegistry"], lambda v: "not a PreRegistry entry" if v is None else str(v),
    "not a PreRegistry entry", "the tape hash is fixed by TapeOpened and attested by TapeClosed.hashMatches; text must "
    "not say it was committed in the PreRegistry")

# The tape (Base Sepolia)
TP = ["tape"]
onc("tape.opened.utc", OC, TP + ["opened", "utc"], hms, "19:13:09", "TapeOpened, Base Sepolia block time")
onc("tape.closed.utc", OC, TP + ["closed", "utc"], hms, "21:54:42", "TapeClosed and TapeAttested, the same tx")
onc("tape.mainnet_from_block", OC, TP + ["opened", "fromBlock"], INT, "24,908,279", "Ethereum mainnet block, the window's first")
onc("tape.mainnet_to_block", OC, TP + ["opened", "toBlock"], INT, "24,909,081", "Ethereum mainnet block, the window's last")
onc("tape.hash", OC, TP + ["opened", "tapeHash"], "{}", "0x70daa6781c3081aa61051e26b32092d78ef832e5ab35873df3909fe5aec911d5",
    "TapeOpened's tape hash, equal to the rehearsal's (reports/mini/mini.json tapeHash)")
onc("tape.hash_matches", OC, TP + ["closed", "hashMatches"], low, "true",
    "TapeClosed: the running hash over the frames equals the opened tape hash")
onc("tape.frames", OC, TP + ["closed", "frames"], INT, "679")
onc("tape.logs", OC, TP + ["closed", "logs"], INT, "824", "mainnet logs carried by the frames")
onc("tape.ticks", OC, TP + ["closed", "ticks"], INT, "122", "TapeTick 0-121 (tick 0 opens the window at source tick 249)")
onc("tape.schedule_hash", OC, TP + ["attested", "scheduleHash"], "{}",
    "0x679c399325dced23f450b0dec4484dd47fc4e5b2b9b86f365f3e40b8db6ca07f", "PreRegistry index 10")
onc("tape.schedule_matches", OC, TP + ["attested", "scheduleMatches"], low, "true",
    "TapeAttested: the driven schedule equals setExpectedSchedule's")
onc("tape.items_applied", OC, TP + ["itemsApplied"], INT, "801", "122 ticks + 679 frames")
onc("tape.reemitted_logs", OC, TP + ["reemitted", "logs"], INT, "184", "re-emitted mainnet logs")
onc("tape.reemitted_equal_frames", OC, TP + ["reemitted"], lambda d: low(d["logs"] == d["sumOfFrameNReemitted"]), "true",
    "the re-emitted logs equal the sum of the frames' nReemitted")
onc("tape.driver_txs", OC, TP + ["driverTxs"], INT, "463", "driver txs from setExpectedSchedule to the close")


def _span(d):
    import datetime as dt

    t = [dt.datetime.fromisoformat(d[k]["utc"].replace("Z", "+00:00")) for k in ("opened", "closed")]
    m = int((t[1] - t[0]).total_seconds()) // 60
    return f"{m // 60} h {m % 60} min"


onc("tape.duration", OC, TP, _span, "2 h 41 min", "from TapeOpened (19:13:09) to TapeClosed (21:54:42) UTC, at 1x")
PR = TP + ["probe"]
onc("probe.schedule_hash", OC, PR + ["scheduleSealed", "hash"], "{}",
    "0x614c04e5bafcfc5b3ef323696709ad5f63fefa0b0bd7108aa23e7f240b72f1e6", "the probe's sealed schedule (PreRegistry index 11)")
onc("probe.schedule_matches", OC, PR + ["scheduleSealed", "matchesCommitted"], low, "true")
onc("probe.scheduled", OC, PR + ["scheduleSealed", "count"], INT, "18", "scheduled withdrawals per vault")
onc("probe.attempts", OC, PR + ["events", "WithdrawAttempt"], INT, "36", "withdrawal attempts, 18 per vault (A and B)")
for arm, key in (("A", "0"), ("B", "2")):
    onc(f"probe.{arm}.served_first_try", OC, PR + ["withdrawAttemptsByArm", key],
        lambda d: f"{d['okFirstTry']} of {d['attempts']}", "15 of 18", f"vault {arm}: served at the first try (the "
        "rehearsal: 15 of 18 in each vault)")
    onc(f"probe.{arm}.refused", OC, PR + ["withdrawAttemptsByArm", key, "refused"], INT, "3", f"vault {arm}: first-try refusals")

# The loops (P5: every check holds)
SM = ["summary"]
onc("loops.publish", OC, SM + ["publishLoops"], INT, "11")
onc("loops.publish_verified", OC, SM, lambda d: f"{d['publishLoopsVerified']} of {d['publishLoops']}", "11 of 11",
    "publish loops passing every check (ops/mini_loops.ts)")
onc("loops.rebalance", OC, SM + ["rebalanceLoops"], INT, "6")
onc("loops.rebalance_verified", OC, SM, lambda d: f"{d['rebalanceLoopsVerified']} of {d['rebalanceLoops']}", "6 of 6",
    "rebalance loops passing every check")
onc("loops.showcase", OC, ["showcase"], lambda L: str(len(L)), "5", "the README's full loops (origin, reaction, callback, ack)")
onc("loops.acks_stored", OC, ["publishLoops"],
    lambda L: f"{sum(p['callback']['statusName'] == 'Stored' for p in L)} of {len(L)}", "11 of 11", "ForecastAck Stored")
onc("publish.ticks", OC, ["publishLoops"], lambda L: ", ".join(str(p["tick"]) for p in L),
    "1, 31, 61, 91, 93, 98, 103, 107, 110, 114, 118", "FR ticks of the 11 publishes (source tick = 249 + FR tick)")
onc("publish.gate_closed", OC, ["publishLoops"], lambda L: str(sum("GATE_OPEN" not in p["flagNames"] for p in L)), "4",
    "STATUS publishes with the gate closed (epochs 1-4)")
onc("publish.gate_open", OC, ["publishLoops"], lambda L: str(sum("GATE_OPEN" in p["flagNames"] for p in L)), "7",
    "publishes with the gate open (epochs 5-11: TIER, HEARTBEAT, DELTA)")
onc("publish.delta.tick", OC, ["publishLoops", 7, "tick"], INT, "107", "the material DELTA publish of the showcase (epoch 8)")
onc("publish.delta.epoch", OC, ["publishLoops", 7, "epoch"], INT, "8")
onc("publish.delta2.tick", OC, ["publishLoops", 8, "tick"], INT, "110", "the second DELTA publish (epoch 9; source tick 359)")
# Latency per chain (block timestamps, 1 s resolution); order is checked by blocks on each chain
LP = lambda k, s, agg: lambda L: str(agg(p["latency"][k][s] for p in L))  # noqa: E731
for i_, (k, s, mn, mx, what) in enumerate((
        ("base", "originToCallbackBlocks", "9", "15", "Base Sepolia blocks from TapeTick to the callback"),
        ("base", "originToCallbackSec", "2", "3", "s on Base Sepolia from TapeTick to the callback"),
        ("lasna", "reactionToAckBlocks", "2", "2", "Lasna blocks from hop A to the ack"),
        ("lasna", "reactionToAckSec", "2", "3", "s on Lasna from hop A to the ack"),
        ("lasna", "publishToAckBlocks", "1", "1", "Lasna blocks from hop B's publish to the ack"),
        ("crossChain", "pingToAckSec", "1", "2", "s from the Base origin to the Lasna ack across two chains' clocks "
                                                   "(reads low: Lasna's timestamps run about 1 s behind Base's)"))):
    onc(f"latency.publish.{k}.{s}.min", OC, ["publishLoops"], LP(k, s, min), mn, f"{what}, least over the 11 publish loops")
    onc(f"latency.publish.{k}.{s}.max", OC, ["publishLoops"], LP(k, s, max), mx, f"{what}, most over the 11 publish loops")
onc("latency.lasna_behind_base_s", OC, ["publishLoops"],
    lambda L: str(-min(p["latency"]["crossChain"]["originToReactionSec"] for p in L)), "1",
    "s: a Lasna reaction can carry an earlier second than its Base cause (originToReactionSec down to -1)")
FL = lambda s, agg: lambda L: str(agg(r["latency"]["base"][s] for r in L if r["latency"]["base"]))  # noqa: E731
onc("latency.flow.base_blocks.min", OC, ["rebalanceLoops"], FL("originToCallbackBlocks", min), "7",
    "Base Sepolia blocks from a vault flow to the allocator's callback (the 4 flow-triggered runs)")
onc("latency.flow.base_blocks.max", OC, ["rebalanceLoops"], FL("originToCallbackBlocks", max), "9")
onc("latency.flow.base_s.min", OC, ["rebalanceLoops"], FL("originToCallbackSec", min), "1")
onc("latency.flow.base_s.max", OC, ["rebalanceLoops"], FL("originToCallbackSec", max), "2")

# The gate on chain
G = ["gate", 0]
onc("gate.from_to", OC, G, lambda g: f"{g['from']} -> {g['to']} ({g['reason']})", "CLOSED -> CALIBRATED (OK)",
    "the run's only tier change")
onc("gate.tick", OC, G + ["tick"], INT, "93", "FR tick of the change (source tick 342: onchain.gate.source_tick)")
onc("gate.coverage", OC, G + ["coverage"], F3, "0.879", "the gate window's coverage at the change (0.87890625)")
onc("gate.ratio", OC, G + ["ratio"], F3, "0.982",
    "TierChanged's report-only ratio L_pub/L_ref over the gate window (spec 4.2: it plays no part in the gate); one "
    "window of KelpDAO only: one day, a shock where the fast rule CP3 also wins; not a skill comparison")
onc("gate.block", OC, G + ["block"], INT, "9,883,180", "Lasna block of the change")
onc("gate.utc", OC, G + ["utc"], hms, "21:17:11",
    "Lasna block time, 2026-12-03 (tape time: source tick 342, 19:38 UTC on 2026-04-18)")
onc("gate.publish_epoch", OC, G + ["publishEpoch"], INT, "5", "the same reaction published epoch 5 (TIER, GATE_OPEN)")

# The three RRPokeSkipped (SKIP_MIN_GAP), with RR-B's state read the block before each
onc("skip.reason", OC, ["pokeSkips"], lambda L: f"{sum(s['reasonName'] == 'SKIP_MIN_GAP' for s in L)} of {len(L)}",
    "3 of 3", "RRPokeSkipped with reason 7 (SKIP_MIN_GAP: the team RR had just run)")
onc("skip.min_gap_blocks", OC, ["pokeSkips", 0, "rrB", "minGapBlocks"], INT, "665", "RR-B's minGapBlocks")
for i, (ep, b, sent, end, short) in enumerate((("5", "9,883,181", "9,882,557", "9,883,222", "41"),
                                               ("8", "9,884,207", "9,884,001", "9,884,666", "459"),
                                               ("9", "9,884,429", "9,884,001", "9,884,666", "237"))):
    p = ["pokeSkips", i]
    onc(f"skip.{i}.epoch", OC, p + ["epoch"], INT, ep, "the publish whose ack tried the poke")
    onc(f"skip.{i}.block", OC, p + ["block"], INT, b, "Lasna block of the RRPokeSkipped")
    onc(f"skip.{i}.rrB_last_run", OC, p + ["rrB", "sentAt"], INT, sent, "RR-B's last run (sentAt), read the block before")
    onc(f"skip.{i}.gap_end", OC, p + ["rrB", "gapEndBlock"], INT, end, "the first block RR-B's min gap allows a run")
    onc(f"skip.{i}.blocks_short", OC, p, lambda s: str(s["rrB"]["gapEndBlock"] - s["block"]), short,
        "blocks short of RR-B's min gap (gap end minus the skip's block)")
    onc(f"skip.{i}.min_gap_holds", OC, p + ["minGapHolds"], low, "true", "FR's own min-gap condition holds")

# The team RRs' runs (vault A: RR-A and the team's Equalize; vault B: RR-B and allocator B); FR-LAB observes vault B's
RUNS = (("A", "165594578026497", "Executed", "9.67307372704699962", "9.673"),
        ("A", "165594578026498", "Executed", "9.234112069369427634", "9.234"),
        ("A", "165594578026499", "NoOp", None, None),
        ("B", "165594611580929", "Executed", "9.673073730062980532", "9.673"),
        ("B", "165594611580930", "Executed", "9.234112096150235041", "9.234"),
        ("B", "165594611580931", "NoOp", None, None))
for i, (arm, rid, status, moved, mv3) in enumerate(RUNS):
    p, r = ["rebalanceLoops", i], f"run.{arm}.{rid[-3:]}"
    onc(f"{r}.request_id", OC, p + ["requestId"], "{}", rid, f"RR-{arm}'s request id")
    onc(f"{r}.request_short", OC, p + ["requestId"], lambda s: "…" + s[-3:], "…" + rid[-3:], "the request id's last digits")
    onc(f"{r}.status", OC, p + ["callback", "statusName"], "{}", status, "the allocator's RebalanceProcessed status")
    if moved:
        onc(f"{r}.moved", OC, p + ["callback", "movedTokens"], "{}", moved, "tWETH moved by the run")
        onc(f"{r}.moved_3dp", OC, p + ["callback", "movedTokens"], tok(3), mv3, "tWETH moved by the run")
onc("run.B.observed", OC, ["rebalanceLoops"],
    lambda L: f"{sum(1 for r in L if r['arm'] == 'B' and r.get('observed', {}).get('moved') == r['callback']['moved'])} "
              f"of {sum(r['arm'] == 'B' for r in L)}", "3 of 3",
    "vault B's runs that FR-LAB observed (RebalanceObserved) with the allocator's moved amount")

# Cost (D-12 measured on one DEMO run; the rehearsal's estimates are mini.lreact.*)
CL, CB = ["cost", "lreact"], ["cost", "base"]
onc("cost.frLab.at_lock", OC, CL + ["frLab", "atLock", "balance"], "{}", "30", "lREACT")
onc("cost.frLab.at_run_end", OC, CL + ["frLab", "atRunEnd", "balance"], "{}", "16.7934716", "lREACT")
onc("cost.frLab.spent", OC, CL + ["frLab", "spentLockToRunEnd"], tok(4), "13.2065",
    "lREACT FR-LAB spent from the lock to the run's end, measured as its balance drop (no top-ups, debt 0); the "
    "rehearsal's estimate at spec 9.3's fees was 13.522")
onc("cost.frLab.spent_full", OC, CL + ["frLab", "spentLockToRunEnd"], "{}", "13.2065284", "lREACT")
onc("cost.frLab.spent_to_head", OC, CL + ["frLab", "spentLockToHead"], tok(4), "13.2065", "lREACT, unchanged to block 9,887,329")
onc("cost.frLab.top_ups", OC, CL + ["frLab", "topUpsSeen"], "{}", "0")
onc("cost.frLab.debt", OC, CL + ["frLab", "atRunEnd", "debt"], "{}", "0")
onc("cost.run_end_block", OC, CL + ["frLab", "atRunEnd", "block"], INT, "9,885,245", "Lasna block of the run's end")
onc("cost.head_block", OC, CL + ["frLab", "atHead", "block"], INT, "9,887,329", "Lasna block of the last balance read")
for rr in ("rrA", "rrB"):
    onc(f"cost.{rr}.at_lock", OC, CL + [rr, "atLock", "balance"], "{}", "2", "lREACT")
    onc(f"cost.{rr}.spent", OC, CL + [rr, "spentLockToRunEnd"], tok(4), "0.4125",
        "lREACT to the run's end, including the Cron1000 burn between the lock (17:31 UTC) and the tape's start (19:13 "
        "UTC); the rehearsal's window-only estimates were 0.312 (RR-A) and 0.325 (RR-B)")
    onc(f"cost.{rr}.spent_to_head", OC, CL + [rr, "spentLockToHead"], tok(4), "0.4379", "lREACT to block 9,887,329")
onc("cost.base.spent_eth", OC, CB + ["spentEth"], tok(6), "0.003861", "Base Sepolia ETH the deployer spent")
onc("cost.base.txs", OC, CB + ["txsSent"], INT, "463", "the deployer's nonce rose by 463, every one a driver tx")
onc("cost.base.fees_equal_drop", OC, CB + ["feesEqualBalanceDrop"], low, "true",
    "the driver txs' summed fees equal the balance drop")

# Base Sepolia at the open (P4's read): the clone markets' interest model state on chain
BO_ = ["baseAtOpen"]
for m, (idle, rate) in enumerate((("73,584", "1128432715"), ("73,579", "1128441592"), ("73,582", "1128448788"))):
    mk = ("M1", "M2", "L")[m]
    onc(f"base_open.{mk}.idle_s", OCK, BO_, lambda d, m=m: f"{d['baseTs'] - d['markets'][m]['lastUpdateBefore']:,d}", idle,
        f"s the clone market {mk} sat idle at zero utilization before the open's first accrual")
    onc(f"base_open.{mk}.rate_at_target", OCK, BO_ + ["markets", m, "rateAtTarget"], "{}", rate,
        f"AdaptiveCurveIrm rateAtTarget of clone market {mk} right after the open")
    fcr(f"base_open.{mk}.rate_at_target", BO_ + ["markets", m, "rateAtTarget"], "{}", "1267185639",
        f"rateAtTarget of clone market {mk} right after the open in Foundry (10 minutes idle)", src=COO + "replay.json")
onc("base_open.idle_s_about", OCK, BO_,
    lambda d: f"{round(sum(d['baseTs'] - x['lastUpdateBefore'] for x in d['markets']) / len(d['markets']), -1):,.0f}",
    "73,580", "s, about (the mean over the three clone markets, to the nearest 10 s; 73,579 to 73,584 each)")

# The Foundry clock replay (P4; POST HOC): the rehearsal and four replays, each adding one on-chain input
LD = ["ladder"]
fcr("rehearsal.events", LD + [0, "fullTrace", "events", "foundry"], INT, "951")
fcr("rehearsal.differing", LD + [0, "fullTrace", "differingEvents"], INT, "707", "positions that differ from the chain's")
fcr("rehearsal.model_first_difference_tick", LD + [0, "modelPath", "firstDifference", "tick"], INT, "2",
    "the rehearsal's model path first differs at tick 2's Committed")
for j, (name, ev, thru, diff, mthru) in enumerate((("clock", "949", "1", "642", "1"),
                                                  ("clock_origin", "948", "67", "149", "114"),
                                                  ("clock_origin_order", "949", "67", "2", "121"))):
    k = j + 1
    fcr(f"{name}.events", LD + [k, "fullTrace", "events", "foundry"], INT, ev)
    fcr(f"{name}.equal_through_tick", LD + [k, "fullTrace", "equalThroughTick"], INT, thru, "full trace equal through this tick")
    fcr(f"{name}.differing", LD + [k, "fullTrace", "differingEvents"], INT, diff, "positions that differ from the chain's")
    fcr(f"{name}.model_equal_through_tick", LD + [k, "modelPath", "equalThroughTick"], INT, mthru,
        "model path equal through this tick (121: the whole path)")
    fcr(f"{name}.weights_equal", LD + [k, "weightsHash", "equal"], low, "false" if name == "clock" else "true",
        "the final weightsHash equal to the chain's")
    for f_, t in (("publishes", "11"), ("pokes", "0"), ("pokesSkipped", "3")):
        fcr(f"{name}.{f_}", LD + [k, "publishPath", f_], INT, t, "the chain's publish path (the rehearsal: 12, 1, 1)")
fcr("clock_origin.cursor_regressions", LD + [2, "delivery", "originCursorRegressions"], INT, "2",
    "records delivered in another order than on chain (ticks 105 and 114)")
fcr("clock_origin_order.differing_ticks", LD + [3, "fullTrace", "differing"],
    lambda L: " and ".join(str(d["tick"]) for d in L), "68 and 84", "vault B's two RebalanceObserved (moved amounts)")
fcr("clock_origin_order.model_equal", LD + [3, "modelPath", "equal"], low, "true", "the whole model path equal")
fcr("clock_origin_order.model_events", LD + [3, "modelPath", "events", "foundry"], INT, "921")
fcr("clock_origin_order.held", LD + [3, "delivery", "heldForChainOrder"], INT, "7",
    "deliveries held back for the chain's order")
fcr("inputs.equal", LD + [4, "fullTrace", "equal"], low, "true",
    "the chain's own delivered records at the chain's clock: the full trace bit for bit")
fcr("inputs.events", LD + [4, "fullTrace", "events"], lambda d: f"{d['foundry']} of {d['onchain']}", "949 of 949")
fcr("inputs.hash", LD + [4, "fullTrace", "hash"], "{}", "0x0c7a1cbe4a82a374228feda36ae1ac2dfaedc17d541b8f8e655c26120a3afe85")
fcr("delivery.matched", LD + [1, "delivery", "matched"], INT, "521", "on-chain reactions matched by the replay")
fcr("delivery.chain_crons", LD + [1, "delivery", "chainCronsFired"], INT, "30", "the chain's Cron1000 fired at its blocks")
fcr("delivery.vault_flows_other_shares", LD + [1, "delivery", "vaultFlowMismatch"], INT, "30",
    "vault flows with the chain's exact assets but other shares (the share price holds the accrued interest)")
fcr("delivery.vault_flow_assets_mismatch", LD + [1, "delivery", "vaultFlowAssetsMismatch"], INT, "0")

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


# ---- The Mini on chain: P6's own read-only checks of the records (no RPC, no key; the files as committed or written)
def _keccak(b: bytes) -> bytes:
    from Crypto.Hash import keccak  # pycryptodome (research/requirements.txt)

    return keccak.new(digest_bits=256, data=b).digest()


def trace_hash(path: str) -> tuple[str, int]:
    """FR-LAB's trace hash by MiniRehearsal.t.sol's rule (`_onLabLog`): h = keccak256(abi.encode(h, topics, data)) over
    every log in order, ConfigLocked left out, AckReceived's data reduced to abi.encode(uint8(status))."""
    ack, locked = _keccak(b"AckReceived(uint64,uint8,uint64,uint64)"), _keccak(b"ConfigLocked(bytes32,bytes32,bytes32)")
    h, n = bytes(32), 0
    w = lambda x: int(x).to_bytes(32, "big")  # noqa: E731
    with open(os.path.join(VC.ROOT, path)) as f:
        for ln in f:
            if not ln.strip():
                continue
            e = json.loads(ln)
            topics = [bytes.fromhex(t[2:]) for t in e["topics"]]
            if topics[0] == locked:
                continue
            data = bytes.fromhex(e["data"][2:])
            if topics[0] == ack:
                data = w(data[31])  # uint8(uint256(bytes32(data))): the low byte of the first word
            enc = (h + w(96) + w(96 + 32 + 32 * len(topics)) + w(len(topics)) + b"".join(topics) + w(len(data)) + data
                   + bytes(-len(data) % 32))
            h, n = _keccak(enc), n + 1
    return "0x" + h.hex(), n


def chk_trace(path: str, expect_from: tuple[str, list]):
    got, n = trace_hash(path)
    want = get(_json(expect_from[0]), expect_from[1])
    return got, got == want, (f"recomputed by P6 from {path} ({n} events) with MiniRehearsal.t.sol's rule; equals "
                              f"{expect_from[0]}#/{'/'.join(map(str, expect_from[1]))}")


def chk_o3_sources():
    """Each of O3's 12 committed hashes (the broadcast's commit arguments) against the file it was computed from."""
    txs = _json(O3B)["transactions"]
    lock = _json(OC)["lock"]
    ws = lambda p, k="stateHash": _json(p)[k]  # noqa: E731
    src = [("reports/prereg/v1.2.sha256", "0x" + _text("reports/prereg/v1.2.sha256").split()[0]),
           ("ConfigLocked tierParamsHash (reports/mini-onchain.json lock)", lock["tierParamsHash"]),
           ("ConfigLocked modelParamsHash (reports/mini-onchain.json lock)", lock["modelParamsHash"]),
           ("reports/warmstart/fr-lab.initstate.json modelHash", ws("reports/warmstart/fr-lab.initstate.json", "modelHash")),
           ("reports/warmstart/fr-lab.initstate.json", ws("reports/warmstart/fr-lab.initstate.json")),
           ("reports/warmstart/fr-base.initstate.json", ws("reports/warmstart/fr-base.initstate.json")),
           ("reports/warmstart/fr-e.initstate.json", ws("reports/warmstart/fr-e.initstate.json")),
           ("reports/mini-state/initstate.json", ws("reports/mini-state/initstate.json")),
           ("reports/reproduce.json tapeHash", _json("reports/reproduce.json")["tapeHash"]),
           ("reports/reproduce.json tapeScheduleHash", _json("reports/reproduce.json")["tapeScheduleHash"]),
           ("reports/mini/tape.json scheduleHash", _json("reports/mini/tape.json")["scheduleHash"]),
           ("reports/mini/mini.json probeScheduleHash", _json(MJ)["probeScheduleHash"])]
    eq = [t["arguments"][1].lower() == h.lower() for t, (_, h) in zip(txs, src)]
    ok = len(txs) == len(src) and all(eq) and lock["stateHash"] == src[7][1]
    return None, ok, (f"{sum(eq)} of {len(txs)} O3 commitments ({O3B}) equal their sources, in order: "
                      + "; ".join(n for n, _ in src) + ". FR-LAB's installed stateHash at the lock equals the Mini's STATE")


def chk_address_commits():
    """addresses-mini's 2 commitments against keccak256 of the deployment files as they are."""
    txs = _json(ADB)["transactions"]
    files = ("reports/deployments/mini-base.json", "reports/deployments/mini-lasna.json")
    eq = []
    for t, p in zip(txs, files):
        with open(os.path.join(VC.ROOT, p), "rb") as f:
            eq.append(t["arguments"][1].lower() == "0x" + _keccak(f.read()).hex())
    return None, len(txs) == 2 and all(eq), f"{sum(eq)} of {len(txs)}: keccak256 of {' and '.join(files)} equal the commits"


def chk_gate_source_tick():
    g, m = _json(OC)["gate"], _json(MJ)
    v = g[0]["tick"] + m["openingSourceTick"]
    ok = len(g) == 1 and v == m["tierChanges"][0]["sourceTick"]
    return v, ok, (f"FR tick {g[0]['tick']} + the window's opening source tick {m['openingSourceTick']} "
                   f"(reports/mini/mini.json); the rehearsal's change came at source tick {m['tierChanges'][0]['sourceTick']}")


def chk_gate_rgate_ticks():
    """The tier after source ticks 347, 358 and 367 on chain: the run's tier changes, read in order."""
    g, m = _json(OC)["gate"], _json(MJ)
    names = {v: k for k, v in TIER_NAME.items()}
    tiers = []
    for s in (347, 358, 367):
        t, tier = s - m["openingSourceTick"], 0
        for c in g:
            if c["tick"] <= t:
                tier = names[c["to"]]
        tiers.append(tier)
    ok = all(x == 1 for x in tiers) and t <= m["lastSourceTick"] - m["openingSourceTick"]
    return None, ok, (f"tier after source ticks 347, 358, 367 (FR ticks 98, 109, 118): {tiers}; one TierChanged, at FR "
                      f"tick {g[0]['tick']}. DEMO: R-GATE is a TAPE-TEST row; this is not a second R-GATE")


def chk_residual_moved(index: int):
    """Vault B's moved amount in the clock-origin-order replay's RebalanceObserved at this trace position (data word 1)."""
    with open(os.path.join(VC.ROOT, COO + "fr-lab-trace.jsonl")) as f:
        e = json.loads(f.readlines()[index])
    wei = int(e["data"][2 + 64: 2 + 128], 16)
    s = f"{wei // 10**18}.{wei % 10**18:018d}"
    return s, e["topics"][0] == _json(COO + "compare.json")["full"]["firstDifference"]["foundry"]["topics"][0], (
        f"{COO}fr-lab-trace.jsonl line {index + 1}: RebalanceObserved, data word 1 (wei)")


MINI_RESIDUAL = {502: ("68", "9.673024007759130595"), 631: ("84", "9.234121319249870825")}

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
    # The Mini on chain (P6's checks of the records; DEMO, no claims)
    ("onchain.trace.hash_recomputed", "0x0c7a1cbe4a82a374228feda36ae1ac2dfaedc17d541b8f8e655c26120a3afe85", ONC,
     "reports/mini-onchain-trace.jsonl", "{}", lambda: chk_trace("reports/mini-onchain-trace.jsonl", (OC, ["trace", "traceHash"]))),
    ("mini.trace.hash_recomputed", "0xa0246e73d6fd893e6f8cf1283cc9d27affe2e0e6cfee3f84dfb1e1bb81e4fa78", MINI,
     "reports/mini/fr-lab-trace.jsonl", "{}", lambda: chk_trace("reports/mini/fr-lab-trace.jsonl", (MJ, ["frLabTraceHash"]))),
    ("onchain.o3.commits_match_sources", "12 of 12", ONC, f"{O3B}#/transactions", None, chk_o3_sources),
    ("onchain.addresses.commits_match_files", "2 of 2", ONC, f"{ADB}#/transactions", None, chk_address_commits),
    ("onchain.gate.source_tick", "342", ONC, f"{OC}#/gate/0/tick; {MJ}#/openingSourceTick", "{:d}", chk_gate_source_tick),
    ("onchain.gate.tier_at_rgate_ticks", "CALIBRATED", ONC, f"{OC}#/gate; {MJ}#/openingSourceTick", None,
     chk_gate_rgate_ticks),
    *((f"clockreplay.residual.tick{t}.foundry_moved", s, FCR, f"{COO}fr-lab-trace.jsonl", "{}",
       (lambda i=i: chk_residual_moved(i))) for i, (t, s) in MINI_RESIDUAL.items()),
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
