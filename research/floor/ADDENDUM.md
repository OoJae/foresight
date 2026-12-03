# S0.1d addendum: information-only additions (written after the july-train choice, before any other tape was loaded)

**Date:** 2026-12-02. `train_choice.json` is final, and VARIANTS.md's rules and verdicts apply to its arms alone. The
items below were added after reading the july-train tuning output only (`cache/tune.log`, `train_choice.json`). They
are **information only**: none of them changes a verdict, a choice or the primary arms. This file's sha256 is recorded
in `addendum_record.json` before `addendum_tune.py` or any evaluation runs; `floor_common.unlock_oos` refuses to run
if it changes.

## What the july-train tuning showed (train only)

- **All four F drivers tuned to nearly the same configuration.** Each chose scope L, a ramp from u_thr 0.85-0.90,
  f_lo 0.10-0.20 and delta 0.3-0.4.
  - J ranged from -0.2411 (CPG) through -0.2425 (NOW) and -0.2443 (ENS) to -0.2444 (ESN).
  - Train idle was about 8.5% at 1x, nearly four times C2's 2.20%.
- **The whole gain in J is at 5x.** At 1x the static frontier's at-risk minutes are 0 for every idle above 4.5%, so
  the 1x term is 0. At 5x the train frontier is jagged: f = 0.27 gives 3.35% idle and 70.7 at-risk minutes, f = 0.30
  gives 3.92% and 26.4. The chosen arms sit at 3.5-3.6% idle with about 5 at-risk minutes.
- FW-ENS and FW-CPG both chose f = 0.30, with 7.1-7.2% idle at 1x.
- **What this means for the primary arms.** They test a high-idle regime and say little about the regime S0.1c's arms
  ran in (C2: 2.20% idle on july-train, 4.84% on bank-clean at 1x). The question also asks about "the static floor's
  protection with less idle", which is that lower regime.

## Additions (information only)

1. **@C2 arms:** F-ENS@C2, F-CPG@C2, F-NOW@C2, FW-ENS@C2 and FW-CPG@C2.
   - These are the same families, grids, objective J, tie-breaks and edge rule as VARIANTS.md section 3, restricted
     to configurations whose july-train 1x idle is at most C2's july-train idle + 0.5 pp. That is S(0.11)'s idle in
     `train_choice.json` plus S0.1c's idle tolerance, about 2.70%.
   - They are chosen on july-train by `addendum_tune.py` and recorded in `addendum_choice.json` (which repeats this
     file's sha256).
   - They are evaluated exactly like the primary arms: the section 4 statistics and the same paired cluster bootstrap.
2. **For information, the Q1-Q3 rules are applied to the @C2 arms.**
   - Q1: Δstuck of each @C2 arm.
   - Q2: F-CPG@C2 - F-NOW@C2 and F-ENS@C2 - F-NOW@C2.
   - Q3: F-ENS@C2 - F-CPG@C2.
   - These are labelled "addendum, information only" wherever they appear. The verdicts in the report are the
     primary arms'.
