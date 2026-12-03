# research/v12 addendum 7: the TAPE-TEST event scorer (`tape_test.py`)

**Date:** 2026-12-03, about 15:55 UTC, after F1 (PREREG v1.2 frozen at `eedcf1e`) and after step 5 (`0318e8b`).
**Package:** build plan v1.2, P6. **Governs:** `research/v12/tape_test.py`, the event decoder that PREREG v1.2 §2 says
is hashed "in a further addendum before it touches seen data" (its definitions are DECLARE.md §6's, made exact here).

## 0. What was seen when this was written (disclosed)

- **Seen:** the step-5 summaries `reports/reproduce.json`, `reports/reproduce-run2.json`, `reports/mini/mini.json`,
  `reports/mini/scan.json`, `reports/demo/demo.json` and the step-5 logs. They print, among others: FR-LAB coverage of
  the published q90 9007 bps; loss ratios ×1e4 (store values) ENS/CP1 8486, ENS/LIN 9361, ENS/FRZ 8960; FR-LAB tier
  changes 78 0>1, 227 1>0, 334 0>1, 376 1>0, 526 0>1, 632 1>0, 910 0>1, 944 1>2 (reason 5), 1038 2>0; FR-BASE 142,
  248, 334, 376, 547, 632, 910, 974; the tier at 347/358/367 = 1/1/1 for both; the vault rows of runs 1 and 2 and
  "B wins = false" (B 72 s, rival D 72 s; idle 685 vs 672 bps). Also R-TAPE's expectations in PREREG §1.3 and
  `research/v12/results/parity_d43.json` (seen since phase C).
- **Opened for structure only:** `reports/reproduce/events.jsonl` (event names, field names, the first rows of each
  event type), to write the decoder. No statistic of it was computed before this file was hashed.
- **Developed on synthetic data only:** the scorer was written and debugged on the synthetic fixture's Foundry
  outputs (`reports/tmp/reproduce-fixture*.json(l)`, "SYNTHETIC FIXTURE, not mainnet data"), where its stop rules
  (§2) pass, and on the synthetic unit tests `tests/test_tape_test.py`.
- So this is **declared before the scorer ran on the KelpDAO events, after the Foundry summaries were seen.** The
  numbers the summaries already print are re-derived (and must equal them, §2); everything else (per-predictor L90 and
  coverage, ESN/ESN-FRZ, the e-process path, D-1, D-2, D-4, the joint-block CIs, operations by reason) is computed
  here for the first time. Nothing in the PREREG, the spec, D-9's tolerances or any earlier declaration changes.

## 1. Definitions

As in `tape_test.py`'s docstring, which is part of this declaration. In short:
- **Lanes and scoring** (spec 7.2, D44, PREREG §5): every lane scored as min(lane, 1); L90 = summed q90 pinball loss;
  coverage = share of labels with y ≤ lane; ratios are L90 ratios.
- **R-TAPE** (PREREG §1.3) is reported value by value against its chain expectation (parity_d43.json `d43_hcap`,
  declared metric) and beside it the float twin, with D-9's tolerances as parity_d43.json records them. R-TAPE is
  **met only if every chain-expectation value it names is within tolerance**: ENS coverage (±0.2 pp); ENS/CP1 (D-9's
  per-predictor rule: ENS L90 and CP1 L90 each within ±0.1%; the ratio's own relative difference is printed beside
  it); the e-process (within 0.05 in log10 E; only at the points parity_d43.json stores, since it stores no full
  path); ESN/ESN-FRZ (±0.1%). ENS/ENS-FRZ has no chain expectation and is **not computed** here (no ENS-FRZ script
  exists; reproduce.json's ENS/FRZ is ENS over the frozen network lane and is never used in its place). The float
  twin's vault value ("every arm within one 80 s tick") is checked as written. A value not computed is reported as
  "not computed", never replaced.
- **Tick numbering.** FR's tick T is the twin's T − 1 (S0.1c §10; spec 5.3 "on chain possibly one tick later"), so
  tier-change ticks are compared both as raw numbers and in the twin's numbering, and both results are printed.
  R-GATE (PREREG §5) is read as `Reproduce.t.sol` reads it (FR ticks 347, 358, 367) and, beside it, at the twin's
  347, 358, 367 (FR 348, 359, 368).
- **E-process:** S0.1c's scaled-Δ process (`evidence.x_scaled`, `evidence.lanes`) on FR-LAB's scored store values,
  ENS against CP1, from E = 1 at the tape start, the same off-chain computation parity_d43.py made on its lanes. The
  chain's integer process is read only from `TierChanged.eMin`. Descriptive (D-5); EARNED is reported only in spec
  §4.3's words.
- **D-1, D-2, D-4, D-6, D-8:** as the docstring states; D-2's definition is DECLARE.md §4 on chain values; its
  "not both bound" row is DECLARE-2's post-hoc definition and is labelled post hoc.

## 2. Stop rules (no number is produced if one fails)

For FR-LAB and FR-BASE in run 1 and FR-LAB, FR-BASE and FR-E in run 2: the recomputed published-lane loss sum equals
`loss10PublishedWad`, the coverage equals `coverageBps`, the label count equals `scoredLabels`, the three loss ratios
equal `lossRatio*X1e4` (FR-LAB), the event's `covered` flag equals y ≤ pub lane, every label is an exact Q15 value,
and every maturity tick is the commit tick + 8.

## 3. Not computed by this script (reported as such)

ENS/ENS-FRZ (C1's ratio; needs `ensfrz.py`); W5 on `make reproduce` (run plans need vault snapshots, not in the events;
material-publish flips need a port of the chain's publish rule); D-4's research stratum (needs the tape's flows); D-7;
the full e-process path comparison; the Mini's DEMO-kind coverage (its trace is raw logs).

## 4. Script hashes at the time of hashing

| Script | sha256 | Role |
|---|---|---|
| `research/v12/tape_test.py` | `8ccdbbd9e453a34621f300c999590d418f72800e3d4ad4a6a402f472da88cd21` | §1–§3 |
