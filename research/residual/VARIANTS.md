# S0.1b: pre-declared variants (written before any evaluation outside july-train)

**Date:** 2026-12-02. **Status:** frozen. `tune.py` records the sha256 of this file in `train_choice.json`; if the
two do not match, the choice is void.

**Question.** Does ANY forecaster that ForesightReactive can run on-chain beat CP\* (per-market ACI on persistence,
gamma = 0.001) out of sample? The idea under test: learn a *correction on top of* CP\* instead of competing with it,
so that the learner can, at worst, fall back to CP\*.

**What was known when this was written.** The S0.1 report (all sets, including the out-of-sample ones). It told us
that small eta helps out of sample and that the four dagger features hurt. The grids below use that knowledge, which
is a mild form of leakage, disclosed here. No residual, stacked or Hedge variant had been run on any tape when this
file was written.

## Verdict rule (fixed now)

An **EDGE** exists only if the overall champion, chosen on july-train, has a Model/CP\* L90 ratio whose 95%
block-bootstrap upper bound is **< 1.00 on both july-holdout and bank-v0**. The bootstrap uses blocks of 64 labels,
stratified by market, 2,000 resamples, numpy seed 7, as in S0.1. KelpDAO is reported but does not enter the rule,
because 3 markets x 1 day cannot carry it.

## Fixed protocol (same as S0.1)

- H = 12 ticks (16 min). It is not re-tuned: S0.1 picked it with a pre-declared rule, and changing H changes the
  labels, so the CP\* comparison would no longer be like for like with S0.1.
- Leak shift s = 2 (S0.1's july-train choice), the provisional reservoir seed, and the July feature centring and
  scaling from `research/config.json`.
- Strict test-then-train order: at each tick, predict and commit with the current state, then learn from the
  commitments made H ticks ago, market by market in manifest order.
- NLMS pinball (tau = 0.9, eps = 2^-4, clip +-8). The NLMS step uses the prediction recomputed with the current
  weights on the commit-time inputs. For a residual variant, that prediction is the committed cp_q90 plus the
  current correction.
- The bias lane learns during the july-train warm-up and is frozen afterwards.
- Run order: warm-up on july-train, then july-holdout, then kelpdao. bank-v0 runs from the end-of-holdout state, in
  chronological order. Weights, theta and Hedge weights carry over; the reservoir and EWMAs reset at every tape.
- FROZEN copy of a variant: its end-of-warm-up weights (and, for H1, its end-of-warm-up mixing weights and FROZEN
  experts), with every theta live.
- Forecasts are scored clamped to [0, 1].

## Feature sets (tuning option for every learned variant: S0.1 DECIDE-1)

- `full`: f1..f10, as in the spec.
- `core`: f1, f2, f3, f4, f5, f9. The dagger features f6, f7, f8 and f10 are dropped (lanes set to 0).

## Variant families and their july-train grids

cp_q90 below means the calibrated CP\* forecast u + theta_CP at commit time (gamma_CP = 0.001). FR already computes
it in `react()`.

| Family | Forecast | Init | Grid (july-train only) | Configs |
|---|---|---|---|---|
| **D0-ESN** (spec head with the DECIDE fixes) | q = w·[x; f; 1], with its own ACI | persistence + 0.02 | eta {0.00125, 0.0025, 0.005, 0.01} x features {full, core} x gamma {0.0005, 0.001} | 16 |
| **D0-LIN** | q = v·[f; 1], with its own ACI | persistence + 0.02 | eta {0.00125, 0.0025, 0.005, 0.01} x features x gamma {0.0005, 0.001} | 16 |
| **R1 residual-LIN** | q = cp_q90 + v·[f; 1], with optional own ACI theta_R on top | v = 0 (q = CP\*) | eta {0.0003125, 0.000625, 0.00125, 0.0025, 0.005} x features x own ACI {off, 0.0005, 0.001} | 30 |
| **R2 residual-ESN** | q = cp_q90 + w·[x; f; 1], with optional own ACI | w = 0 (q = CP\*) | same grid as R1 | 30 |
| **S1 stacked** | q = w·[x?; f; c; 1] with c = the scaled cp_q90 (scaled like f1), with its own ACI | the c weight and bias set so q = cp_q90 exactly; all else 0 | eta {0.000625, 0.00125, 0.0025, 0.005, 0.01} x features x reservoir {on, off} x gamma {0.0005, 0.001} | 40 |
| **H1 online selector** | per-market (or pooled) Hedge mix of the calibrated quantiles of {CP\*, D0-ESN champion, D0-LIN champion} on pinball loss, with fixed share alpha and optional own ACI | uniform weights | beta {10, 30, 100, 300, 1000} x alpha {0, 0.01} x scope {per-market, pooled} x own ACI {off, 0.001} | 40 |

Notes:
- "Optionally the persistence level" in S1: f1 = 4u - 2 is already in z, so u is always present; c adds theta_CP.
- In S1 with the `core` set, c can sit in a freed dagger lane (f6), so the pinned `predict(w, x, f)` is unchanged.
- H1's experts are fixed by the D0 tuning (on july-train) before H1 is tuned. Hedge: log-weights l_i -= beta·rho(y,
  q_i) at maturity, then fixed share p <- (1 - alpha)·p + alpha/3; the forecast is sum_i p_i q_i at commit.

## Choice rules (fixed now)

1. **Family champion:** the configuration with the lowest prequential july-train L90 (sum of pinball losses).
   Ties within 1e-9 go to the smaller eta, then to fewer inputs.
2. **Overall champion:** the family champion with the lowest july-train L90. All six families above are eligible.
3. The choice is written to `research/residual/train_choice.json` (with this file's sha256) before any other tape is
   run.

## What is reported (for every family champion, not only the overall one)

- L90 ratios with CIs against CP\*, against the budget-matched CP\* grid (gamma 0.0005, "CPw"), against the variant's
  own FROZEN copy, and against the S0.1 model, on july-holdout, kelpdao and bank-v0 (july-train in-sample too).
- Coverage of q90\*: pooled, the per-market range, and the stratum "a flow of >= 25% of free liquidity in the last 4
  ticks".
- Event metrics as S0.1: recall with >= 12 min lead and false-alarm hours per market-day at tau 0.95 and 0.99, and
  recall on the bank's episode onsets.
- On-chain cost: gas and code, and fit with the pinned brain API.
- **Information only, never used for any choice:** the out-of-sample point ratio to CP\* of every grid configuration,
  so that nothing is capped silently.

## Champion-only analyses (fixed now)

- **Fixed point:** the brain formats (Q12 features, Q14 state, Q8.24 weights, Q24 forecasts and theta), against
  float, on all four sets.
- **Gate (a):** rolling windows of the last 8 blocks of 64 labels (labels pooled over markets in maturity order;
  blocks run across tapes within a set). Reported: the share of window ends where L_model <= 1.05·L_CP\* (and
  <= 1.05·min(L_CP\*, L_D0-LIN)), and switches per day under two rules:
  - no hysteresis: open iff ratio <= 1.05 and coverage in [0.86, 0.94];
  - hysteresis: open at ratio <= 1.00 with coverage in [0.86, 0.94]; close at ratio > 1.10 or coverage outside
    [0.83, 0.97].
  Coverage for the gate is taken over the last 20 blocks (1,280 labels, so n/H >= 100).
- **Gate (b):** the scaled-Delta e-process (S0.1 DECIDE-4): Delta_t / c_t with c_t = 0.9·mean_k |q_CP\* - q_model|,
  lanes j = t mod H, ONS lambda in [0, 1/2]. Reported: time to min_j E_j >= 10 on each set, if ever. False-open
  rate under two nulls: (i) the model equals CP\* exactly (c_t = 0, so no bet is placed); (ii) exchangeability: each
  scaled Delta's sign flipped at random (200 replicates, full set length). The S0.1 re-centred block resampling at
  n in {1080, 5000, 20000} is reported too.
- **Vault counterfactual** (`research/vault_sim.py`, champion as arm B): only if the verdict is EDGE. Otherwise it is
  skipped, and the report says so.
