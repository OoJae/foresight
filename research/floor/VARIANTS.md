# S0.1d: pre-declared design (written before any tape other than july-train was loaded)

**Date:** 2026-12-02. **Status:** frozen once `tune.py` has recorded this file's sha256 in `train_choice.json`.
`forecasts.py`, `evaluate.py` and `report_tables.py` refuse to load july-holdout, KelpDAO or bank-v0 (or to read any
forecast of them) unless the hash still matches (`floor_common.unlock_oos`). Any later addition goes in `ADDENDUM.md`,
is hashed into `addendum_record.json` before it is run, and is information only.

**Question.** Can a withdrawable floor whose size follows a calibrated forecast give depositors the static floor's
protection with less idle cash, or more protection at the same idle? If so, is the gain due to the learned ensemble
(HALLA), the tuned rule (CPg) or current utilization alone?

## 0. What was known when this was written (disclosed leakage)

- Everything in docs/research/S0.1c-ensemble-report.md, including its out-of-sample vault numbers. Bank-clean 1x:
  A 331 stuck-minutes / 3.88% idle, E 529 / 3.78%, C2 (static floor 0.11) 47 / 4.84%, D 500 / 3.84%, B 225 / 4.69%,
  D@0.15 165 / 4.78%. 5x: A 1,000, C2 625, B 792, D@0.15 783. Also: no expert's q90 anticipates the KelpDAO jump (every
  q90 within about 3 pp above u through the onset), HALLA ties CPg on L90, and the Hedge tunes to equal weights.
- src/vault/ForesightStrategy.sol (read only). The floor is `floorBps` (FORECAST mode) or `staticFloorBps` (STATIC mode),
  both fixed in the allocator's `Settings.params`, which only the owner can change (`configureVault`). STATIC mode
  measures W at current utilization and always allows PREPOSITION. FORECAST mode measures L's part of W at q90_L, and
  PREPOSITION needs the publish's PREPOSITION flag (EARNED under S0.1c's rule, which almost never opens).
- A train-only exploration, run before this file existed, in a scratch directory (no file of this package depended on
  it):
  - the S0.1c predictors re-run on july-train;
  - the static floor at f in {0, 0.05, 0.1, 0.15, 0.2, 0.3, 0.4} at 1x, 5x, 10x, 20x and 40x;
  - 10 floor configurations of the family below at 1x and 5x for each driver.

  What it showed:
  - On july-train, stuck-minutes are 0 or 1.3 (one tick) for every static floor at 1x and 5x, and degenerate
    (thousands of minutes) from 10x up. So **stuck-minutes cannot tune anything on july-train**. Hence the at-risk
    objective below.
  - The few dynamic configurations tried held more idle than a static floor with the same at-risk minutes.
  - The simulator in `sim.py` reproduces `vault_e.simulate` bit for bit for arms A and C2.
- Nothing of this study had been run on any non-train tape when this file was written.

## 1. Fixed protocol (S0.1c's, reused by import)

- **Forecasts.** S0.1c's predictors (`research/ensemble/predictors.py`, the configuration in
  `research/ensemble/train_choice.json`), run in S0.1c's order by `forecasts.py`:
  - july-train from a cold start, frozen into S_train, then july-holdout from S_train (ending in S_hold);
  - KelpDAO from S_train (S0.1c's on-chain order);
  - bank-clean and bank-causal by S0.1c's cluster protocol from S_hold (`ensemble/evaluate.run_clusters`).

  `forecasts.py` stops unless its HALLA and CPg forecasts equal, bit for bit, those S0.1c cached for the vault
  (`ensemble/cache/eval_runs.pkl`: july-train, KelpDAO, bank-clean first-of-cluster episodes).
- **Drivers.** ENS = HALLA's q\* (the published predictor); CPG = CP1 (CPg, gamma 2.5e-4); ESN = the network alone;
  NOW = current utilization u_k (no forecast). The driver at tick k is the forecast committed at tick k, which uses
  inputs up to k and labels matured by k (S0.1c's strict test-then-train). The floor at tick k uses only the driver at
  tick k.
- **Vault.** S0.1's tick-level sketch with S0.1c's arm loop (`research/vault_sim.py` primitives, `vault_e.py` loop),
  through `sim.simulate`. Same vault (TA = 4% of L's supply at the start, 10% idle), withdrawal stream (1.25% of total
  assets every 2 h from 1 h, redeposited 1 h after service; 5x = 6.25%), scheduler (the team's RR triggers: Borrow or
  Repay >= 0.5 WETH on a watched market and the vault's own withdrawals; minGap 720 s, cooldown 600 s, heartbeat
  4.8 h) and allocator bounds (Equalize, then `_shape`: maxMove 20% of TA, liquidity reserve 10%, headroom 10%).
  **No arm gets any extra poke.** The scheduler is identical for every floor arm, so the floor is the only thing that
  differs.
- **Sets** (each at 1x and 5x withdrawals):
  - july-train: tuning only, shown in-sample;
  - july-holdout (one tape);
  - KelpDAO (one tape, forecasts from S_train). The floor arms are ungated, so S0.1c's board options (a)/(b) do not
    affect them; they only touch S0.1c's gated arms B and D, which are not re-run here.
  - bank-clean: the first-starting episode of each of S0.1c's 398 calendar clusters (calendar-disjoint, as S0.1c's
    vault);
  - bank-causal: the first-starting episode of each of the 135 bank-causal clusters, with the forecasts of the
    bank-causal run.

  L = `vault_run.l_index` (the role-L market).

## 2. Arms

All floor arms are STATIC-mode semantics. W_k = idle + min(a_L, tsa_L (1 - u_L)) and the hottest-first order use
current utilization, PREPOSITION is allowed, and every cap is ForesightStrategy's as ported in `vault_sim.foresight`:
- TRIM highest first;
- PREPOSITION non-L markets hottest first, then L if its free liquidity is below the vault's position;
- per market at most outflowCap 20% x free x (1 - liqSafety 5%);
- in total at most maxMove 20% x TA minus the bot's deallocations, and need at most maxExtra 30% x TA;
- every deallocation clamped to min(position, free x 0.95).

Only the floor's size differs between them. It is read at the tick of each run.

| Arm | Floor at a run at tick k | Role |
|---|---|---|
| **S(f)** | f, for every f in {0.00, 0.01, ..., 0.50} | the static frontier (C2 = S(0.11)) |
| **F-ENS** | floor(x_k), x from HALLA | primary |
| **F-CPG** | floor(x_k), x from CPg | primary |
| **F-NOW** | floor(x_k), x from u_k | primary (no forecast) |
| F-ESN | floor(x_k), x from ESN | information only |
| FW-ENS, FW-CPG | fixed f, but W's L part and the order use the driver's q90 (FORECAST mode with PREPOSITION) | secondary |
| A, E, C2 | S0.1c's team bot, bot + supply-run poke (`vault_e`), static floor 0.11 | reference rows |

**The family.** floor(x) = clamp(f_lo + k (x - u_thr)+, f_lo, f_hi), with f_hi = f_lo + delta and
k = delta / (1 - u_thr). That is a linear ramp from f_lo at x = u_thr to f_hi at x = 1; x is clamped to [0, 1] first,
as the strategy clamps q90 to 1 WAD. The stress x_k is one of two scopes, chosen on july-train:
- 'all': max over the vault's markets of the driver;
- 'L': the driver on L only.

**FW family (secondary).** This is what the deployed contract can run today (FORECAST mode, fixed `floorBps`, the
PREPOSITION flag set). The forecast enters through W = idle + min(a_L, tsa_L (1 - q90_L)), not through the floor's
size. FW-NOW would be S(f) itself.

**Executability.** Every action a floor arm takes is one ForesightStrategy computes for some floor value, within its
caps; `vault_sim.foresight` is S0.1's float port of steps 3-6, as used in S0.1c, not a bit-exact port. A floor that
changes per run is **not** executable by the deployed contract: the floor is a fixed param, settable only by the owner.
Running F-x on chain needs either the floor in the publish (a contract change), a per-epoch owner `configureVault`, or
a keeper's `executePlan` with an off-chain plan. The report says this.

## 3. Tuning on july-train only (`tune.py`)

**At-risk minutes** (a dense train-side proxy for stuck time):

AR(run) = (80 s / 60) x sum over ticks of max(0, Dmax - W_k) / Dmax, with W_k in units of TA.

That is the expected number of minutes during which a request of size D, drawn uniformly from (0, Dmax], could not be
served at once. Dmax is twice the scheduled request: 2.5% of TA at 1x, 12.5% at 5x.

**Static frontier on july-train.** The points (idle_m(f), AR_m(f)) for the f grid, at m = 1x and 5x. idle is
time-weighted idle as a % of TA (S0.1c's idle_pct). Interpolation is the rule of section 4.

**Objective.** For a configuration theta:

J(theta) = sum over m in {1x, 5x} of [AR_m(theta) - AR_S,m(idle_m(theta))] / AR_m(S(0))

This is the at-risk excess over the static frontier at the arm's own idle, normalised so that 1x and 5x weigh equally.
A configuration is admissible only if idle_m(theta) lies within the static frontier's idle range at both m. Lowest J
wins. Ties (1e-9) go to the lower 1x idle, then to smaller f_lo, delta and u_thr, then to scope 'all'.

**Grids** (each driver ENS, CPG, NOW and ESN separately):
- scope in {all, L};
- u_thr in {0.90, 0.93, 0.95, 0.97, 0.98, 0.99};
- f_lo in {0.00, 0.01, ..., 0.20};
- delta in {0.05, 0.10, 0.15, 0.20, 0.30, 0.40}.

**Edge rule.** As S0.1c: an optimum on an edge that is not a natural bound is extended by two more steps, up to 3
times; whatever remains on an edge is reported. The steps are:
- f_lo upward: +0.05, +0.10;
- delta upward: 0.50, 0.60; delta downward: 0.025, 0.0125;
- u_thr downward: 0.85, 0.80.

Natural bounds: f_lo = 0; u_thr = 0.99, the narrowest ramp; delta -> 0, the static floor. A delta still on its lower
edge after the extensions means "july-train prefers a static floor". That arm is still evaluated as chosen.

**FW family.** f in the static grid, chosen by the same J.

## 4. Metrics

**Static frontier on a set and multiplier.**
- Points: (idle(f), stuck(f)) for the f grid, in order of f.
- Any point whose idle does not exceed the idle of every smaller f is dropped, so idle is strictly increasing.
- stuck_S(i) is linear interpolation in idle between the remaining points, flat beyond either end. An arm outside the
  range is flagged.

**(i) PRIMARY: matched idle.** Δstuck(X) = stuck(X) - stuck_S(idle(X)), in stuck-minutes. Negative means X protects
better than the static frontier at X's own idle.

**(ii) Matched protection** (secondary). Δidle(X) = idle(X) - min{idle(f) : stuck(f) <= stuck(X)}, in pp. Negative
means less idle than the cheapest static floor that protects at least as well. If no f reaches stuck(X), the term is
idle(S(0.50)) and the cell is flagged.

**(iii) At-risk** (secondary). ΔAR(X) = AR(X) - AR_S(idle(X)), the same interpolation with AR in place of stuck, and
Dmax as in section 3.

**(iv) Externality** (S0.1c's proxy, `sim.externality`). Supply held below arm A in markets at u >= 0.95, in TA-hours,
one-sided and signed (below minus above). Positive means the vault took free liquidity from other lenders in crunching
markets. Reported per arm, plus the matched-idle difference against the static frontier's signed externality
(interpolated the same way).

**(v) Sensitivity.** (i) against the Pareto envelope of the static points: for each idle, the least stuck of any f
with no more idle. That is an ex post best static floor, so it favours static.

**Descriptive.**
- Raw stuck-minutes, idle, tapes with stuck time, runs, at-risk at D = the request size.
- Mean floor at runs, and the share of runs with the floor above f_lo.
- On KelpDAO: the first tick at which each arm's floor exceeds f_lo + delta / 2, against the crunch ticks (Aave 99%
  at 347, L and M2 lock at 358 and 367).

**CIs.** bank-clean and bank-causal use the cluster bootstrap S0.1c recommends:
- resample calendar clusters with replacement (each contributes its one vault episode), 2,000 resamples, numpy
  default_rng seed 7;
- inside each resample, recompute every sum: the frontier, each arm's stuck, AR and externality, and its tick-weighted
  idle;
- the same resample indices for every arm, so the comparisons are paired;
- percentile 95% intervals.

july-holdout and KelpDAO are single tapes: point values only.

## 5. Verdict rules (fixed now)

The **bank cells** are bank-clean 1x, bank-clean 5x, bank-causal 1x and bank-causal 5x. The **single-tape cells** are
july-holdout 1x and 5x and KelpDAO 1x and 5x.

**Q1. Does any dynamic floor beat the static frontier?**
- X in {F-ENS, F-CPG, F-NOW} beats the static frontier if the upper 95% bound of Δstuck(X) is < 0 in all four bank
  cells, and its point Δstuck is <= +1.33 min (one tick) in every single-tape cell.
- X is worse if the lower bound is > 0 in any bank cell.
- Otherwise the verdict is "not distinguishable".
- Q1 is yes if any of the three beats it. The arm is named, and the multiplicity (three arms) is stated.

**Q2. Does a forecast beat current utilization?** For X in {F-CPG, F-ENS}: the paired Δstuck(X) - Δstuck(F-NOW),
under the same rule (upper bound < 0 in all four bank cells, point <= +1.33 in every single-tape cell). Worse if the
lower bound is > 0 in any bank cell.

**Q3. Does the ensemble beat the tuned rule?** The paired Δstuck(F-ENS) - Δstuck(F-CPG), under the same rule.

**Secondary statements.**
- "The same protection with less idle" is claimed for X only if Δidle(X) has an upper bound < 0 in all four bank
  cells.
- The FW family gets the same statistics. It is reported next to the verdicts and cannot change them.
- F-ESN is information only.
- No claim of the forms "forecasting protects depositors better than a static floor", "the ensemble beats the rule"
  or "the network beats the rule" is made unless the corresponding rule above holds.

## 6. Tests (`tests/test_floor.py`, july-train slices and synthetic data only)

- **No look-ahead.**
  - floor_path is pointwise: floor[k] depends on x_k alone.
  - The simulated vault up to tick t is unchanged when the drivers and floors after t are changed.
  - End to end: HALLA and CPg on a july-train slice perturbed after t leave the floor up to t unchanged.
- **Parity.** A constant floor reproduces `vault_e.simulate` arm C2 bit for bit, and floor=None reproduces arm A.
- **Frontier.** Interpolation, monotone pruning, flat extrapolation, matched protection and the Pareto envelope on
  synthetic frontiers with known answers. A frontier point is its own match (Δ = 0).
- **Idle accounting.**
  - idle_pct equals 100 x the mean of the recorded idle path.
  - Time-weighting by ticks across tapes is pooled correctly.
  - At-risk minutes equal the definition computed by hand.
- **Tuning touches only july-train.** The loader refuses any other tape before unlock, and a tuning call records only
  'july-train' among the tapes it loads.
- **Bootstrap.** Paired resampling: an arm compared with itself gives exactly 0.
