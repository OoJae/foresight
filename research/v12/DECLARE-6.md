# research/v12 declaration addendum 6: the warm-start cross-check of the recomputation (spec D43 and D44; POST HOC)

**Date:** 2026-12-03. **Package:** build plan v1.2, P6. **Status: declared before running; POST HOC.** Spec decision D44
(orchestrator, 2026-12-03, about 06:15 UTC) was chosen after DECLARE-5's numbers (`results/parity_d43.json`) were seen;
it is disclosed as post hoc wherever it is quoted (`ADDENDUM-D44.md`). This addendum and `warmstart_predict.py` were
written and hashed into `declare_record.json` before the script loaded a tape or a cached forecast; the script was
tested on synthetic data only (`tests/test_warmstart_predict.py`). Nothing in DECLARE.md to DECLARE-5.md changes; no
hash-locked script or result is edited.

It is a **cross-check of the Python chain-semantics recomputation** (parity.py, parity_d43.py) against the Solidity
warm start (`make warmstart`, `test/integration/WarmStart.t.sol`): july-train replayed in Foundry, kind 1, split mode,
from the persistence init of each constructor with `deploy/fr-params.json`, 5,400 ticks. It is not a skill result and
nothing is tuned. The tape is a REPLAY of Ethereum mainnet july-train, not live.

## 0. What was known when this was written (disclosed)

- **The committed Solidity warm start under D43** (`git show 612bb0c:reports/warmstart/summary.json`), read before this
  file and the script were written (the task asked for it): FR-LAB 24 tier changes (first at tick 307), ending CLOSED,
  MISCALIBRATED since tick 5342, window coverage 401/512, eMinQ24 8,699,904, 14,729 of 16,176 labels covered;
  FR-BASE 24 tier changes (first at 371), MISCALIBRATED since 5363, 398/512, eMinQ24 0, 14,449 of 16,176 covered; no
  strike, no dropped label, holdUntil 0; the end theta and Hedge book per market. **So prediction (i) is not blind**:
  it is a reproduction check. The script reads none of these numbers before its prediction is written; it reads the
  summary only afterwards, to compare (§4).
- `results/parity_d43.json` (DECLARE-5's run) and every number DECLARE-5 and D44 quote, in particular on july-train:
  ENS coverage 0.9098 under both d43 and d43_hcap, and the market-ticks whose lane exceeds 1 (CP1 460, ENS 447).
- D44's text (`ADDENDUM-D44.md`).
- **No Solidity warm start under D44 exists when this is hashed.** Prediction (ii) is a prediction of it; the Sol
  verifier checks it against the D44 rerun.

## 1. What is predicted

For FR-LAB (MODEL, published lane = ENS) and FR-BASE (BASELINE, published lane = CP1), under
**(i) D43 as committed** (parity_d43's mode d43: the Hedge losses and the board score the committed lanes, up to
65,535 in Q15) and **(ii) D44** (parity_d43's mode d43_hcap: the Hedge losses and the board score min(lane, 2^15);
coverage tests unchanged):

- every tier change: tick (the tick whose hop B made it), from, to, reason; with the window ratio, window coverage and
  eMin that `TierChanged` reports (information);
- the end tier and reason;
- the end window coverage n/N (`windowCovered` / `windowLabels`);
- the e-process's end minimum (`eMinQ24` = eMinQ10 x 2^14; 0 when no bet was ever made);
- information, not part of the agreement test: blocksDone, scored and covered labels, coverageBps,
  firstCalibratedTick, ticksCalibratedOrAbove, window coverage and ratio in Q24, and per market the end theta (Q24,
  [ESN, CP1, LIN, FRZ, CP2, CP3, ENS]; FRZ not computed), the Hedge book, n and covered.

FR-E (TRIGGER) has no tier and is not predicted; its CP1 path is FR-BASE's.

## 2. How (`warmstart_predict.py`; its docstring is the full definition)

- **Lanes.** `parity_d43.run_tape_q` (imported, not edited) on july-train, cold from S0.1c's persistence init (theta 0,
  a uniform Hedge), commit `q15_wide_np`, with the Q24 parameters; mode (i) `hedge_cap=None`, mode (ii)
  `hedge_cap=2^15`. FR-BASE publishes its CP1 lane (`commitBaseline`: the Aave hand rule is off, handA = 2.0), which is
  the same function of u and y as FR-LAB's CP1.
- **Ticks.** S0.1c row k is chain tick k + 1 (TapeTick 0 is the init tick and commits nothing); the label of row k is
  scored at tick k + 1 + H; ticks 1..5,400 are played.
- **Board** (a port of ForesightScore.scoreV12, closeBlockV12, windowStatsV12, eprocessV12 and evaluateV12, in
  integers, with the tier parameters read from `deploy/fr-params.json`): per scored tick the labels in slot order
  (M1, M2, L: `tape/tapelib.ts` ROLES), each adding 10 rho of the published lane and of CP1 and the covered bit to the
  open block; a block of 64 labels closes when it fills (mid-tick too), rolls the window (the last 8 blocks) and
  sets its bits (loss floor on CP1: L_CP1 x 512 >= lossMin x 10 x n; coverage in the open band; in the stay band);
  after the tick's labels, e-process lane T mod H with num = sum (L_CP1 - L_pub) and den = sum 9 |q_pub - q_CP1| (no
  bet when den = 0); then the tier rule with hysteresis (NO_EVIDENCE before 8 blocks or 800 labels or without the loss
  floor; MISCALIBRATED outside the open band from CLOSED, outside the stay band otherwise; EARNED at ln E >= ln 10,
  kept while >= ln 5). Under (ii) every lane the board scores (the losses and den) is read as min(lane, 2^15).
- **Stop rules** (otherwise nothing is written): the recomputation's Q24 parameters equal `deploy/fr-params.json`'s
  (H, the gammas, beta, alpha, eta) and the hand rule is off; S0.1c's rows are ticks 1..5,400 at fromTime + 80 k;
  in each mode the ENS and CP1 lanes reproduce parity_d43.json's declared july-train rows (L90 and coverage, exactly).
- **Unit tests (synthetic):** the ln(1 + x) port gives EProcess.t.sol's 15 pinned values (never above, within one
  ulp); d = 1 gives A = 2, lambda capped at 1/2; growth when better, none when worse; den = 0 moves nothing; the
  board's evidence, band and loss-floor rules; a block closing mid-tick; the cap; the tick numbering; the comparison.

## 3. What the Python leaves out

1. **The fixed-point brain.** ESN and LIN come from S0.1c's float reservoir and features and a float NLMS head (eta
   at its Q24 value), started from S0.1c's float persistence init, not from the chain's Q14/Q12 reservoir, Q24 NLMS
   and ForesightDefaults' w0 and v0. FR-LAB's ESN and LIN lanes, hence its Hedge book, ENS lane, coverage and
   e-process, are approximate. FR-BASE does not use them.
2. **u and y as the chain rounds them.** Here u in Q24 is rint(float u x 2^24) and y in Q15 is rint(float peak x
   2^15), from S0.1c's float mirror; the chain divides the wei totals half to even into Q24, rounds to Q15 and takes
   the in-tick peak from its own mirror. A value can differ by one unit; this touches CP1 and the labels in both
   instances.
3. **FRZ** is not computed: it enters only the block's FRZ sum, which no tier quantity reads.
4. **Integrity**: no tick gap, drift strike, dropped label or lost hop is modelled; the integrity test always passes.
   If the D44 rerun records any, the prediction does not cover it.
5. The publish path (material changes, pokes, publishes), FR-E, clamp hits and the board's FRZ and ESN sums are not
   predicted.

**Expectation, stated before running:** FR-BASE's lanes depend only on u, y and integer ACI, so its tier changes should
equal the Solidity's unless a one-unit rounding difference (item 2) moves a window across a band edge or the loss floor;
FR-LAB's are not expected to be exact (item 1).

## 4. The comparison

- **(i) against the committed Solidity warm start** (`git show 612bb0c:reports/warmstart/summary.json`), run by the
  script only after its prediction is written: **agreement** = every tier change equal (tick, from, to, reason), and
  the end tier, reason, window n/N and eMinQ24 equal. Otherwise the **first disagreement** (its index and both rows) is
  reported, with the other fields, the end theta and Hedge per market as information. The cause is read from those
  fields; any diagnosis written after seeing the comparison is post hoc and says so. Nothing in the script or the
  prediction changes after the comparison.
- **(ii)** is checked by the Sol verifier against the D44 rerun: `cd research && .venv/bin/python
  v12/warmstart_predict.py --compare <summary.json> --mode d44` reads the stored prediction and that summary only (no
  tape) and prints the same comparison.

Study label: "S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)", with the check
named "warm-start cross-check of the recomputation (DECLARE-6), july-train REPLAY, not a skill result".

## 5. Script hashes at the time of hashing (FV5)

| Script | sha256 | Role |
|---|---|---|
| `research/v12/warmstart_predict.py` | `d6c081d2f50de40da169bb2ab4d9adc06a918b19375d5b248ad6c6998bbdd8af` | §1–§4 |

Imported and unchanged: `parity_d43.py` `03560907…d637` (DECLARE-5), `parity.py` `88bd313e…ed14` and `v12_common.py`
`d2ecd843…df32` (DECLARE-3).
