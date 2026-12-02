# S0.1c: pre-declared design (written before any tape other than july-train was loaded)

**Date:** 2026-12-02. **Status:** frozen. `tune.py` records the sha256 of this file in `train_choice.json`;
`evaluate.py` and `vault.py` refuse to load july-holdout, KelpDAO or bank-v0 unless the hash still matches
(`ens_common.unlock_oos`).

**Question.** The user's reframe: the vault is steered by a live-learning ensemble (tuned conformal rules plus the
neural net and LIN, reweighted online by an on-chain Hedge learner; the net is on probation and earns weight only if it
helps); authority is earned by staying CALIBRATED, not by beating the rule. This study quantifies that design on the
corrected (v2) twin, tuning on july-train only, and fixes the gate blocker (R17 / DECIDE-5).

**What was known when this was written (disclosed leakage).** The S0.1 report (v1) and its v2 rerun (all sets), the
S0.1b report (v1 twin, H = 12, all sets), both adversarial verifiers (CPg at gamma 2.5e-4 and HCP beat every learned
variant on the v1 bank; the bank-v0 calendar-overlap problem and its reset/causal reruns; P1post ratios), the
2026-12 review, and the KelpDAO timeline (Aave 99% at tick 347, locks at 358 and 367). The grids below were designed
knowing that small ACI steps, small eta and the core features did well out of sample in v1. The bank-clean protocol was
designed after reading the verifier's bank_clean results. The bank cluster construction uses manifest metadata only
(windows, onsets, market ids), no tape data. No S0.1c variant had been run on any tape when this file was written; the
only code run before it was a train-only check that the pipeline reproduces four v2 july-train losses.

## 1. Fixed protocol

- **Twin:** research/ v2 (chain reservoir derivation, chain f5/f6, (block, logIndex) Aave merge), provisional seed,
  feature centre and scale fitted on july-train (v2 features). **H = 8, leak shift s = 1**: the v2 july-train choice
  (`research/results/v2/config.json`). Labels y_k = max uHist over k+1..k+H.
- **Order:** strict test-then-train (commit at tick k with the current state; then learn from the commitments made at
  k - H). NLMS pinball (tau 0.9, eps 2^-4, clip +-8), pooled across markets, market by market in manifest order. Head
  bias learns on july-train and is frozen afterwards. Forecasts are scored clamped to [0, 1].
- **State runs.**
  - july-train: cold start (persistence + 0.02 init, theta = theta0, uniform Hedge weights). At its end: FROZEN copies
    are taken and the bias is frozen. Call this state S_train.
  - july-holdout: from S_train. End state: S_hold.
  - KelpDAO (primary, "on-chain order": FR-LAB warms up on july-train, then replays KelpDAO): from S_train.
    Also from S_hold ("S0.1 order"), L90 only, for comparability with S0.1/S0.1b.
  - bank-old: S0.1's protocol (all 702 episodes in onset order, state carried, every label scored), from S_hold.
  - bank-clean and bank-causal: section 4, from S_hold.
- **FROZEN** (P1): ESN-FRZ, LIN-FRZ = end-of-warm-up weights, theta live (starting from its end-of-warm-up value);
  HCP-FRZ, HALL-FRZ, HALLA-FRZ = end-of-warm-up Hedge log-weights (an id never seen in July keeps uniform weights) over
  the frozen experts, ensemble theta live; HALLA-FRZH = Hedge weights frozen, experts live.

## 2. Expert pool, ensembles and baselines (grids on july-train; prequential L90 = sum of pinball losses)

| Name | Forecast | July-train grid | Choice |
|---|---|---|---|
| **CPg** | per-market ACI on persistence, q = u + theta | gamma {3.125e-5, 6.25e-5, 1.25e-4, 2.5e-4, 5e-4, 1e-3, 2e-3, 4e-3, 8e-3, 1.6e-2} x theta0 {0, 0.01, 0.02} | lowest L90 -> g\*, theta0\* |
| **CP1, CP2, CP3** | CP at gammas g\*, r g\*, r^2 g\* (slow -> fast; CP1 = CPg), theta0\* | r {2, 4, 8}, chosen jointly with HCP's beta, alpha | by HCP's L90 |
| **ESN** | NLMS on z = [x; f_core; 1] (f6, f7, f8, f10 lanes = 0), own ACI | eta {0.000625, 0.00125, 0.0025, 0.005, 0.01, 0.02} x gamma {1.25e-4, 2.5e-4, 5e-4, 1e-3, 2e-3} | lowest L90 |
| **LIN** | NLMS on [f_core; 1], own ACI | same grid | lowest L90 |
| **HCP** | per-market Hedge over {CP1, CP2, CP3}, fixed share | r x beta {1, 3, 10, 30, 100, 300, 1000, 3000, 10000} x alpha {0, 0.001, 0.003, 0.01, 0.03, 0.1} | lowest L90 |
| **HALL** | per-market Hedge over {CP1, CP2, CP3, ESN, LIN}, fixed share | beta x alpha (as HCP) | lowest L90 |
| **HALLA** (= HALL+ACI) | HALL's mix plus an ensemble-level per-market ACI theta_E | beta x alpha x gamma_E {6.25e-5, 1.25e-4, 2.5e-4, 5e-4, 1e-3, 2e-3} (tuned jointly, separately from HALL) | lowest L90 |
| CP\* (baseline) | spec CP, gamma 0.001 (the v2 spec-grid choice) | none | |
| persistence (baseline) | q = u_T | none | |
| S0.1-v2 model (reference) | spec head on [x; f1..f10; 1], eta 0.01, own ACI gamma 0.001 | none (v2 choice) | information only |

- **Hedge** (as S0.1b, scope per market id): at maturity l_i -= beta rho(y, clamp(q_i\*)), then p <- (1 - alpha) p +
  alpha / n; the committed mix is sum_i p_i q_i\* with the weights before that tick's update.
- **Order of tuning:** CPg; ESN and LIN; HCP (fixes r and so the three CP experts); HALL and HALLA on those five experts.
- **Grid edges.** If a dimension's optimum is on an edge that is not a natural bound, that dimension is extended by two
  more geometric steps in that direction and the product re-run, up to 3 times; whatever remains on an edge is reported
  as such. Natural bounds: alpha = 0 (lower), r = 2 (lower: r -> 1 makes the experts identical), theta0 (grid fixed).
  alpha extends upward by doubling. A beta still on its lower edge after the extensions means "equal weights".
- **Ties** (1e-9) go to the smaller value of each dimension in order.
- **HALLA is the published predictor (arm B).** HALL exists to isolate the ensemble ACI; HCP exists to isolate the net.

## 3. Metrics (every predictor above, every set)

- L90 ratios with 95% CIs against **CPg** (the tuned rule), against **CP\***, and against the predictor's own **FROZEN**
  copy (ESN, LIN, HCP, HALL, HALLA, plus HALLA/HALLA-FRZH). Sets: july-train (in-sample), july-holdout, KelpDAO,
  bank-clean, bank-causal, and bank-old for comparability only.
- CIs: july-train, july-holdout, KelpDAO and bank-old use S0.1's block bootstrap (64-tick blocks per market, strata =
  market id, 2,000 resamples, seed 7). bank-clean and bank-causal use the cluster bootstrap (section 4).
- Coverage of q\*: pooled; per-market range (n >= 200); u >= 0.95 at commit; "large flow" (a drain >= 25% of free
  liquidity at any of ticks k-3..k).
- Hedge weights: the per-market weight on ESN + LIN (and each expert) in HALL and HALLA over every market-tick of every
  set: mean, p5/p50/p95, max, share of market-ticks above the uniform share 2/5 and above 0.6, when the maxima occur.
- KelpDAO onset: HALLA's per-market weights on every expert from 2 h before 19:00 UTC to 20:15 UTC, and the mean
  weight on CP3 (fastest) and on ESN + LIN over 19:00-20:15 against the 2 h before.

## 4. Bank protocol fix (bank-clean, bank-causal)

- **Episodes** are ordered by window start. **Clusters** = connected components of episodes whose 8 h windows overlap in
  calendar time (any market), so clusters are time-disjoint.
- **bank-clean** = every episode whose window does not intersect the July tapes' span [july-train start, july-holdout
  end] (the holdout-week episodes replay market-hours the state already learned from). **bank-causal** = the episodes
  whose window starts after july-holdout's end (every label the state learned from precedes every forecast it makes).
- **Run:** from S_hold, clusters in calendar order. Within a cluster every episode starts from the cluster's entry
  state (none sees another's labels). Exit state: head weights from the episode that ends last; each per-market part
  (every theta book, every Hedge state) from the latest-ending episode covering that market id; ids not touched keep
  the entry values. Every part of the exit state has learned only from labels that matured before the cluster ended.
- **Fresh market-hours only:** a label (episode B, commit tick k, market m) is scored only if no earlier-starting
  episode of the same cluster covers market m at B's commit time. Replayed labels are still learned from by B's own
  state (they are B's past), but never scored twice.
- **CI:** cluster bootstrap (resample clusters with replacement, 2,000, seed 7) of sum(L_a) / sum(L_b) over fresh
  labels.
- The gate and the e-processes on these sets run over the stream of fresh labels in run order (clusters in order;
  within a cluster, episodes by start; ticks in order). Within a cluster a later-starting episode's labels follow the
  earlier one's whole window in that stream (affects gate/e-process timing only, never a forecast); disclosed.

## 5. Gates

### CALIBRATED (TRIM): authority by calibration

The board is FR's (`ForesightScore`): blocks of 64 labels pooled over markets; window = last W blocks; window stats at
each block close; tier evaluated after each scored tick; evidence = W blocks done and n >= floor_per_h x H and the loss
floor (mean reference loss per label >= 0.0005, reference = CPg for the reframed rules); no integrity events in the twin.

| Rule | Ratio condition | Coverage open / stay | Window | Label floor |
|---|---|---|---|---|
| G0 (FR as deployed, for comparison) | L_model <= 1.05 min(L_CP\*, L_LIN) to open, <= 1.10 to stay | [0.86, 0.94] / [0.83, 0.97] | 8 blocks | 100 H; loss floor on min(CP\*, LIN) |
| **G1 (primary)** | none | [0.86, 0.94] / [0.83, 0.97] | 8 blocks (512) | 100 H (= 800 at H = 8) |
| G2 | none | as G1 | 16 blocks | 100 H |
| G3 | none | [0.85, 0.95] / [0.80, 0.98] | 8 blocks | 100 H |
| G4 (DECIDE-5 option C) | none | as G1 | 8 blocks | 8 blocks only |

Reported on every set, for HALLA (B's board) and CPg (D's board): open share, switches per day, share NO_EVIDENCE /
MISCALIBRATED. On KelpDAO: the first open tick from (a) a fresh board with S_train's model state (thetas, Hedge
weights, NLMS weights), (b) the warm state committed after july-train including the july-train board (disclosed as
pooling), and (a0, information) a cold start of everything.

**The KelpDAO option is fixed on july-train now, by rule:** restart a fresh G1 board inside the july-train warm-up
every 6 h from hour 24 to hour 96 (13 restarts) and time its first open. If >= 80% of the restarts open within 347
ticks, the pre-registered option is **(a) fresh board** (H = 8 makes the floor reachable at tick 274; no pooling, no new
kind); otherwise it is **(b) warm board**. **Requirement:** under the chosen option and G1, the gate opens before tick 347
on KelpDAO. If it does not, the report says the requirement failed.

### EARNED (PREPOSITION): three e-processes compared

Lane-wise ONS bets (lanes T mod H, lambda in [0, 1/2]), min over lanes; bets x in [-1, 1] (definitions in
`evidence.py`). Each is started fresh at each set's board start (KelpDAO: (a) and (b) as above).

- (i) **calibration**, H0: miss rate >= 0.10 + delta (under-coverage); delta = 0.02 (primary), 0.05.
- (ii) **non-inferiority** of HALLA against CPg with margin m: H0: E[rho_HALLA] >= (1 + m) E[rho_CPg]; m = 0.05
  (primary), 0.02. Scale c = mean[0.9 |q_C - q_E| + m b_C], b_C = max(0.1 (q_C - u)^+, 0.9 (1 - q_C)) >= rho_C.
- (iii) **scaled Delta** (S0.1 DECIDE-4) against CP\* (as S0.1b); against CPg for information.

Reported: first step with E >= 10, 20, 40 (in days or ticks), the end value, and the false-open rate (E >= 10, 20,
40 at any time over the set's length) under N1 (exact boundary instance: calibration = i.i.d. Bernoulli(p0) misses with
the observed label counts, B = 1,000; (ii)/(iii) = random signs of the observed bets, B = 1,000) and N2 (the observed
bets re-centred to the null boundary, resampled in 64-step blocks, B = 200). Thresholds: open at 10, close below 5 (FR).

**Recommendation rule (fixed now):** recommend (ii) m = 0.05 at E >= 10 if its false-open rate at E >= 10 is <= 0.10
under N1 and N2 on every set; else (i) delta = 0.02 under the same check; else (iii) against CPg. Reason: (ii) is the
reframe ("not worse than the tuned rule"), (i) duplicates CALIBRATED, (iii) rewards beating a comparator. The overall
false-claim rate is stated by Ville (<= 1/10 per kind) and the union over kinds.

## 6. Vault counterfactual (research/vault_sim.py primitives, idle-matched; `vault_e.py`)

Arms: **A** (team bot); **E** (A plus a poke on any Supply or Withdraw on a watched market with assets >= 10% of its
free liquidity and >= 0.5 WETH; no forecast); **C2** (static floor, PREPOSITION by rule); **D** (CPg, TRIM only, the
same G1 gate on its own board, the same forecast poke as B); **B** (HALLA, TRIM only under G1, floor 0.15); **B-PRE**
(B plus PREPOSITION while EARNED by the recommended e-process). C2's and D's floors are tuned on july-train to B's
july-train idle (closest, S0.1's rule). Gate closed: bot plan, no forecast poke. Sets: KelpDAO from S_train with the
chosen board option, and bank-clean (the first-starting episode of each cluster: calendar-disjoint), at 1x and 5x
withdrawals; july-train is shown as the tuning set. Reported: stuck-minutes, tapes with any stuck time, time-weighted
idle, the externality proxy (supply held below arm A in markets at u >= 0.95, TA-hours), runs; on the bank a paired
episode bootstrap CI (2,000, seed 7) of stuck(B) - stuck(X).

**Winner rule** (spec P3, extended): arm X beats arm Y if stuck(X) < stuck(Y) with idle(X) <= idle(Y) + 0.5 pp.
"Forecasting adds over reactivity" only if B (or B-PRE) beats E on KelpDAO 1x and on bank-clean at 1x and 5x;
"over the rule" only if B beats D on the same three.

## 7. Verdict rules (fixed now)

- **V1 (ensemble vs the tuned rule):** HALLA beats CPg only if the upper 95% bound of HALLA/CPg is < 1 on july-holdout,
  bank-clean and bank-causal; it is worse if the lower bound is > 1 on any of them.
- **V2 (the net on probation):** adding ESN + LIN helps only if HALL/HCP has an upper bound < 1 on july-holdout,
  bank-clean and bank-causal.
- **V3 (network skill):** the network is said to have skill against a tuned rule only if ESN/CPg has an upper bound < 1
  on july-holdout, bank-clean and bank-causal. Otherwise no such claim is made anywhere.
- **V4 (P1, online vs FROZEN):** holds for a predictor if its ratio to its FROZEN copy has an upper bound < 1 on
  bank-clean and KelpDAO.
- **V5 (calibration):** HALLA's pooled coverage in [0.86, 0.94] on every set; the ensemble ACI "fixes over-coverage"
  if |cov(HALLA) - 0.90| < |cov(HALL) - 0.90| on every out-of-sample set.
- **V6 (weights), V7 (KelpDAO onset):** descriptive, as section 3.
- **Gate:** the requirement in section 5; EARNED by the recommendation rule.
- **Vault:** section 6.
- **DECIDE-6:** recommend adopting the v2 tuned configuration (H = 8, s = 1) for the chain if (a) the pre-declared S0.1
  tuning rule picks it on july-train with the chain-faithful twin (it does, research/results/v2), and (b) the
  july-train run of this study shows no train-side reason against it (the experts and ensembles tune to interior or
  stated optima at H = 8, s = 1). Out-of-sample sets do not enter DECIDE-6.
