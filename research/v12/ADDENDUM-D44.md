# research/v12 addendum D44: the chain scores the store value (spec D44; POST HOC, no new computation)

**Date:** 2026-12-03. **Package:** build plan v1.2, P6. **Status: POST HOC.** Spec decision D44 was taken by the
orchestrator on 2026-12-03 at about 06:15 UTC, **after** DECLARE-5's D-9 rerun under D43 (`results/parity_d43.json`)
and its numbers had been seen, and before the PREREG freeze (F1). It resolves P0's escalation P0-1 and the question of
q\*_FRZ's grid. **It was chosen after seeing the numbers below.** No script was written or run for this addendum: its
numbers are rows DECLARE-5's run already wrote. `tests/test_d44_numbers.py` checks that every D44 number quoted here,
in `docs/research/S0.1e-v12-tooling.md` §16 and in `prereg_numbers.json` equals those rows. Study label:
"S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)".

## 1. What D44 is

1. **The chain scores the store value.** Every lane the chain scores is read as min(lane, 2^15): the seven losses in
   `ForesightScore.labelV12` (pub, CP1, ESN, FRZ, LIN, CP2, CP3), hence the block sums, the gate's window ratio and the
   Hedge losses; and the e-process denominator in `ForesightScore._scoreOne`,
   den += 9 |min(q_pub, 2^15) − min(q_CP1, 2^15)| (the numerator already comes from the capped losses). The ACI miss
   tests are unchanged in effect: y ≤ 2^15, so y > lane exactly when y > min(lane, 2^15). The lanes themselves stay on
   D43's wide grid [0, 65,535]: the commits, the ACI offsets, the mix, the `Committed` and `Scored` events and
   `predictNow`.
2. **q\*_FRZ at maturity goes on the wide grid** like every other lane (`Q.q15Wide` in `ForesightTick._mature` and
   `ForesightViews.predictNow`). With item 1 this changes no score.

This is S0.1c's float semantics: S0.1c scored forecasts clipped to [0, 1] (`research/ensemble/predictors.py`,
`hedge_tape`'s clipped losses, and `evidence.py`'s stream clip). Under D44 the chain scores exactly the number it
publishes.

## 2. Its numbers are DECLARE-5's `d43_hcap` rows under the declared metric

DECLARE-5 declared a mode `d43_hcap` (information): D43 with the Hedge losses on min(lane, 2^15). Its declared metric
(DECLARE-3 §2) scores every forecast clipped to [0, 1], which is the store value. So `d43_hcap` under the declared
metric is D44's design, scored the way D44 makes the chain score. The rows, from `results/parity_d43.json`
(`sets.<set>.declared.d43_hcap`, `eprocess_scaled_ens_vs_cp1.<set>.d43_hcap`, `kelpdao_tier_change_ticks`), against
the float twin (`off`):

| | KelpDAO | july-train | july-holdout |
|---|---|---|---|
| ENS L90 change | +0.106% | +0.223% | +0.028% |
| ENS coverage, D44 against float | 0.9014 against 0.9026 | 0.9098 against 0.9107 | 0.9034 against 0.9049 |
| ESN/ESN-FRZ, D44 against float | 0.8508 against 0.8543 (-0.41%) | (no FRZ on july-train) | 0.8184 against 0.8174 |
| ENS/CP1 L90 ratio, D44 against float | 0.8501 against 0.8468 | | |
| E-process ENS vs CP1: largest gap in log10 E | 0.222 | 0.256 | 0.273 |
| E-process peak log10 E, D44 against float | 1.772 against 1.865, both at tick 1,063 | | |

- **Tier changes on KelpDAO** (B: G1 on ENS's board; D: G1 on CP1's board): B under board (a), D under boards (a) and
  (b) equal the float twin's. B under board (b) changes at tick 909 instead of 930 (its last interval opens earlier;
  every other change is the same). B is open at ticks 347, 358 and 367 in every mode.
- **For contrast (D43 as first written, scoring the raw lanes; `lane_*` rows and `A5_kelpdao_eprocess_bets.d43_lane`):**
  the e-process path differs from the float twin's by up to 0.97 in log10 E (KelpDAO), and it bets at all 1,075
  KelpDAO steps, where the float twin bets at 633 (D44: 635).
- **D-9 is still not met.** Its declared tolerances (L90 within 0.1%, coverage within 0.2 pp, log10 E within 0.05 at
  every step, ESN/ESN-FRZ within 0.1%) are unchanged and missed: ENS L90 on july-train and KelpDAO, the e-process path
  on every set, B's board-(b) tick, and the experts' and ESN/ESN-FRZ misses of DECLARE-3's declared run. D-9 is
  reported as missed, with the declared D24 result first.

## 3. What this addendum does not do

- It runs nothing and changes no hash-locked file. DECLARE.md to DECLARE-5.md, `parity.py`, `parity_d43.py` and their
  results keep their text and hashes; parity_d43.json keeps its own study label.
- It is a parity result about the recomputation, not a skill result, and it says nothing about depositors.
- The warm-start cross-check of the recomputation under D43 and D44 is declared separately (DECLARE-6.md,
  `warmstart_predict.py`).
