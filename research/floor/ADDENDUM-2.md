# S0.1d addendum 2: a POST-HOC diagnostic (written after the first out-of-sample run)

**Date:** 2026-12-02. **Status:** post hoc, information only. This file was written **after** reading `results.json`.
Its sha256 is recorded in `posthoc_record.json` before `posthoc_same_config.py` runs; the script refuses to run if
the file changes. It changes no verdict, no choice and no primary arm, and `results.json` is not rewritten.

## Why

- **The Q2 verdict on stuck-minutes is "not distinguishable".** On the secondary at-risk measure, F-CPG and F-ENS beat
  F-NOW at 5x on both bank sets: F-CPG - F-NOW is -1,664 [-2,350, -993] on bank-clean and -576 [-970, -214] on
  bank-causal.
- **But the arms differ in two ways, not one.** F-NOW was tuned to a different configuration (scope L, u_thr 0.85,
  f_lo 0.10, delta 0.40) from F-CPG and F-ENS (scope L, u_thr 0.90, f_lo 0.20, delta 0.30). On july-train the four
  drivers' optima were within 0.0033 in J, so the configurations they ended at are close to a tie.
- **So the gap could come from the configuration, not the forecast.** The task asks whether any gain is due to the
  ensemble, the tuned rule or current utilization, and this separates the two.

## Diagnostic

A driver swap at fixed configurations, on every set and multiplier, under the section 4 statistics and the same paired
cluster bootstrap:

| Arm | Driver | Configuration |
|---|---|---|
| F-NOW@cfgF | u_now | F-CPG's (scope L, u_thr 0.90, f_lo 0.20, delta 0.30) |
| F-CPG@cfgN | CPg | F-NOW's (scope L, u_thr 0.85, f_lo 0.10, delta 0.40) |
| F-ENS@cfgN | HALLA | F-NOW's |

**Pairs.** Each isolates the driver, with the configuration held fixed:
- F-CPG - F-NOW@cfgF and F-ENS - F-NOW@cfgF;
- F-CPG@cfgN - F-NOW and F-ENS@cfgN - F-NOW.

Reported: Δstuck, Δidle and ΔAR for each pair. Nothing here is a verdict, and nothing is tuned on any tape.
