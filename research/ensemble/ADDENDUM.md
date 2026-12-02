# S0.1c addendum: information-only additions (written after the july-train choice, before any other tape was loaded)

**Date:** 2026-12-02. `train_choice.json` is final and VARIANTS.md's rules apply to it alone. The items below were
added after reading the july-train tuning output only. They are **information only**: none of them changes a verdict,
a choice or the arms that the winner rule compares. `evaluate.py` records this file's sha256 next to its results.

What the july-train tuning showed (train only):
- HALL and HALLA tune to beta at the bottom of the useful range (HALL 0.33, HALLA 0.012 after three extensions; L90 is
  flat within 0.0006 for every beta <= 0.33), alpha 0, and HALLA's ensemble ACI to gamma_E = 7.8e-6. On july-train the
  loss-optimal Hedge is therefore an equal-weight average of the five calibrated experts whose weights barely move:
  over a whole set a weight can drift by only a few percent. HCP (CPs only) does tune to a reweighting beta of 30.
- D's july-train idle is not monotone in its floor (2.07% at 0, 1.52% at 0.02, 1.66% at 0.14, never above 1.92% for
  floors >= 0.02), so S0.1's "closest idle" rule picks floor 0.01 (idle closest to B's 2.30%), which is almost no TRIM.

Additions (information only):
1. **HALLA-b30**: HALLA with beta = 30 (HCP's july-train choice for the same Hedge code), alpha = 0 and gamma_E = 2.5e-4
   (the CPg optimum, so the ensemble ACI actually moves). It answers "what would a Hedge that does reweight do, and does
   it ever up-weight the net?" L90 against CPg, coverage and the weight summaries are reported next to HALLA. It never
   enters V1-V7, the gate or the vault arms.
2. **D@0.15**: arm D with B's floor (0.15), i.e. literally the same TRIM rule as B, reported next to the pre-declared D
   (floor 0.01) in the vault tables. The winner rule uses the pre-declared D.
