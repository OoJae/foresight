# research/v12 analysis declaration (S0.1e): written and hashed before any v12 run on seen data

**Date:** 2026-12-03. **Package:** build plan v1.2, P6 (research tooling). **Governs:** every analysis in
`research/v12/` that loads a tape, a cached forecast or an S0.1c/S0.1d output (PREREG v1.2 §2 "v12 analysis
declaration", §12; spec D38, D39; red-team FV5).

**Status.** Frozen once its sha256 is recorded in `research/v12/declare_record.json`. Every v12 script that touches seen
data calls `v12_common.unlock()`, which stops unless (i) every recorded declaration still has its recorded sha256 and
(ii) the script's current sha256 is listed in a recorded declaration (§7). A change to a declared script, or a new
script that touches seen data, needs an addendum (`DECLARE-2.md`, ...) hashed into `declare_record.json` **before** it
runs; an addendum written after any v12 output was seen says so and is labelled post hoc.

**What these analyses are.** Descriptive re-analyses of seen data (PREREG §0 item 4, §1.4). No result here is evidence
for any claim. Every number is reported whatever it shows, nothing is tuned on it, and its wording follows spec §11.
Every number that reaches judges carries the study label **"S0.1e (float twin, seen data, descriptive)"** and is listed
in `research/v12/prereg_numbers.json`.

## 0. What was known when this was written (disclosed)

- Everything in `docs/research/S0.1c-ensemble-report.md` and `docs/research/S0.1d-floor-report.md` and their outputs
  (`research/ensemble/{results,vault,train_choice}.json`, `research/floor/results.json`), spec v1.2 and PREREG v1.2
  draft, including every number tagged [RT2 Sn] or [RT2 Jn].
- The statistics red team's scripts and printed output (`/private/tmp/claude-501/foresight-rt-stats/`: `analysis.py`,
  `gate_onset.py`, `run_fc.py`, `analysis.out`) were read before this file was written, to match their procedures;
  their numbers are the reproduction targets of §3 and §5.
- The red team's estimate of the network's marginal effect (median near 11 bp; a pull of 8–30 bp on M1/M2 at KelpDAO
  ticks 331–355) was known [RT2 J1]. D-2 has not been computed by anyone in this repo.
- S0.1c's cached outputs (`research/ensemble/cache/eval_runs.pkl`, `vault.json`, `results.json`) were opened for their
  structure only (keys, shapes, the arm-B totals the sketch copy must reproduce). No v12 code had been run on any tape or
  cached forecast when this file was hashed; the v12 unit tests used synthetic data only.

## 1. Data: the float twin (`twin.py`)

- **Forecasts.** S0.1c's predictors and configuration (`research/ensemble/predictors.py`, `train_choice.json`), run by
  import in S0.1c's order: july-train cold, frozen into S_train; july-holdout from S_train (S_hold); KelpDAO from
  S_train (FR-LAB's order); bank-clean (687 episodes, 398 calendar clusters) and bank-causal (195, 135) by
  `ensemble/evaluate.run_clusters` from S_hold, with S0.1c's fresh-label masks.
- **Parity.** `twin.py` stops unless HALLA and CPg equal, bit for bit, the forecasts S0.1c cached for its vault
  (`eval_runs.pkl`: july-train, KelpDAO, the 398 first-of-cluster episodes, cluster ids). Every analysis that
  recomputes S0.1c's gates stops unless they equal the cached gate arrays.
- **Published predictor** = HALLA (q\*_ENS). Forecasts are scored and published clamped to [0, 1].
- Nothing is written under `research/ensemble` or `research/floor` (bytecode off; S0.1c's reservoir cache redirected to
  `research/v12/cache`).

## 2. Common rules

- Seeds: bootstraps numpy `default_rng(7)`, 2,000 resamples; the synthetic stream `default_rng(3)`.
- A failed parity or reproduction check is reported; a failed parity check stops the script (no number is produced
  from an unverified twin).
- No threshold, block length, window, tolerance or definition in this file is changed after seeing a v12 output except
  by a post-hoc addendum, and the original definition's result is reported next to it.

## 3. Bootstraps and tests (PREREG §5, spec D39): `boot.py`

- **Tape or live stream (TAPE-TEST, MAIN-FORWARD, KelpDAO, holdout):** the ratio sum(L_a)/sum(L_b) of clamped pinball
  losses over scored market-ticks, with a **joint-market block bootstrap**: the same blocks of commit ticks are drawn
  for every market. Block length **256** (the verdict length), with 64 and 512 reported beside it.
  - scheme `fixed`: the ceil(K/b) non-overlapping blocks (last one shorter), drawn ceil(K/b) times with replacement.
    This is the red team's procedure behind every [RT2 S7] number the PREREG quotes.
  - scheme `moving`: ceil(K/b) overlapping windows of exactly b ticks, start ticks uniform on 0..K−b (the moving-block
    bootstrap the PREREG's wording names). Reported beside `fixed`.
  - A result is **"not robust"** unless every CI (both schemes, b ∈ {64, 256, 512}) lies on the same side of 1 (or
    every CI includes 1). S0.1's per-market blocks are printed for comparison only.
- **Bank (bank-clean, bank-causal, BANK-FORWARD):** per-episode loss sums (fresh labels), resampled by **calendar
  week**: the UTC ISO week of each episode's onset (PREREG §5). Beside it: the calendar-cluster bootstrap (§6), and the
  red team's grouping (episode weeks counted from 1970-01-01, keyed by the start of the episode's calendar cluster),
  which reproduces the quoted [RT2 S8] numbers. If the ISO-week CI and the red team's differ, both are printed.
- **Exact sign test:** two-sided binomial at p = ½ over the episodes that differ, p = min(1, 2·P(X ≤ min(k, n−k))).
  Every winner-rule sum is printed with its differing-episode count and this p.
- **Paired differences** (vault): the week-block CI of the summed per-episode difference.
- **Reproduction targets** (rounded to 3 decimals; a miss is reported, never tuned): july-holdout HALLA/CPg fixed-256
  [0.961, 1.016], fixed-64 [0.965, 1.009], fixed-512 [0.957, 1.024], per-market-64 [0.968, 1.004]; KelpDAO
  HALLA/HALLA-FRZ fixed-256 [0.918, 0.968], ESN/ESN-FRZ fixed-256 [0.676, 0.933]; bank-clean HALLA/CPg red-team week
  [0.994, 1.016] and cluster [0.998, 1.012], HALLA/HALLA-FRZ week [0.931, 0.953] and cluster [0.934, 0.950], ESN/CPg
  week [0.988, 1.018] and cluster [0.993, 1.015], ESN/LIN week [0.929, 0.958] and cluster [0.932, 0.955].

## 4. D-2 and W5, the network's marginal effect (spec D38, §7.8; PREREG §1.4): `netmarg.py`

- **mix\_−net** at tick k, market m: the Hedge mix over CP1, CP2, CP3 only, renormalised, with the weights HALLA used at
  tick k and the same ensemble θ: mix\_−net = Σ_{i≤3} p_i Q_i / Σ_{i≤3} p_i + θ_ENS, where q\*_ENS = Σ_{i≤5} p_i Q_i +
  θ_ENS. "The network" is ESN and LIN together, as spec §7.8 removes both.
- **D-2:** e = clamp01(q\*_ENS) − clamp01(mix\_−net) in bp of utilization (1 bp = 10⁻⁴; the material threshold 2 pp =
  200 bp). Signed and absolute: median, p95, max (absolute); mean, median, p5, p95, min, max (signed); share of |e| ≥
  200 bp; share below one Q15 ulp (0.305 bp). The unclamped difference is printed beside it.
  - KelpDAO: every tick of the tape (forecasts from S_train), all markets; per market; split by B's gate (option b,
    the chosen board); the onset ticks **331–367** per market, tick by tick; and the M1/M2 pull over ticks **331–355**.
  - Bank-clean: every fresh market-tick of the 687 episodes; per market id; split by B's gate (G1 on HALLA's board over
    the fresh-label stream); the 398 first-of-cluster episodes separately.
  - July-holdout: printed as information.
- **W5, material publishes** (the chain's publish rule, in the twin; per tape, B's gate per tick, q = clamp01(q\*_ENS)):
  while open, DELTA (max_m |q − last published q| ≥ 2 pp) or HEARTBEAT (4 ticks since the last publish: TTL 8 × 80 s,
  heartbeat at TTL/2); a tier change publishes TIER (+ WIND on a downgrade, which re-sends the last q90); while closed,
  STATUS every 30 ticks. Material ⇔ DELTA or TIER. The first publish of a tape has no reference and is not material on
  DELTA. Acks are taken as immediate. At every tick the decision is recomputed with clamp01(mix\_−net) against the same
  last published value. Reported: material publishes M, flipped N (lost: material → not; gained: not → material),
  "N of M". Venues: KelpDAO (boards b and a), bank-clean first-of-cluster episodes.
- **W5, runs and pokes** (S0.1c's vault sketch, arm B, floor 0.15, TRIM only; KelpDAO boards b and a; bank-clean
  first-of-cluster; 1× and 5×): the sketch is run with clamp01(q\*_ENS). At every executed run with the gate open, the
  plan (Equalize → TRIM → `_shape`) is recomputed from the same snapshot with clamp01(mix\_−net); **a run is flipped** if
  any per-market deallocation or allocation differs by more than 10⁻⁹ of total assets. At every tick with the gate
  open, a reference q and the min gap elapsed, the sketch's forecast poke (max_m |q − q at the last run| ≥ 2 pp) is
  recomputed with mix\_−net: a **poke is flipped** if the decision differs, and a **run trigger is flipped** if no
  other trigger fired at that tick. Reported "N of M" with M = executed runs with the gate open.
- All recomputations are local (one tick or one run from the actual state); the path is never re-run without the
  network. The sketch copy (`netmarg.simulate_w5`) must reproduce S0.1c's arm-B totals (stuck-minutes, runs, idle)
  exactly with S0.1c's unclamped forecasts; otherwise the script stops.
- **What fills spec §11's sentence** ("moves the published forecast by a median X bp (p95 Y, max Z) …; removing it
  changes N of M run decisions"): X, Y, Z from the absolute effect, quoted for KelpDAO (all ticks) and bank-clean (all
  fresh market-ticks) separately; N of M = runs flipped / runs with the gate open, KelpDAO 1× board b and bank-clean
  1×; material publishes flipped printed beside. **The pull before the locks** is disclosed whatever it is: the signed
  median and min on M1 and M2 over ticks 331–355; "pulled down" is said if a market's signed median there is negative.

## 5. D-3 additions, the gate at bank onsets (PREREG §1.4; spec §4.5): `gate_onsets.py`

- **Gates:** B = G1 on HALLA's board (loss floor on CPg), D = G1 on CPg's board, S0.1c's `evidence.gate_run`; per tick,
  the state after the last scored step with maturity tick ≤ k (`evidence.per_tick`).
- **Onsets:** the first-starting episode of each of the 398 bank-clean clusters; k0 = the first tick with
  t ≥ the miner's onset (u ≥ 0.99 after ≥ 3 h below 0.95). At onset: gate[k0]. Hour before: mean of gate[k0−45..k0].
  Next 30 min: mean of gate[k0..k0+22]. Overall: each episode's open share over its ticks, averaged over episodes
  (tick-weighted beside it). CIs: ISO-week block bootstrap and Wilson. Paired: (at onset − overall) per episode, week
  CI and exact sign test.
- **Over-coverage lockout:** B's window coverage (last 8 blocks of 64 labels) at k0 above 0.94; also below 0.86, the
  median, and closed-with-lockout.
- **Agreement:** share of scored steps with B and D in the same state; july-holdout, KelpDAO fresh board (a),
  bank-clean, bank-causal. Open shares, switches per day, P(B open | D open/closed).
- **Synthetic calibrated stream:** july-holdout's step and label structure, y ~ U(0, 1) i.i.d., q = 0.9, reference
  0.5; G1's open share and switches per day, `default_rng(3)`, 3 replicates in sequence (KelpDAO's and bank-clean's
  structures as information).
- **Dispersion:** variance of the 512-label window coverage at block closes over the binomial p(1−p)/512.
- **KelpDAO intervals:** from the per-tick gate arrays S0.1c cached (boards a and b, B and D), checked against
  `results.json kelp_crunch_gate` and against a recomputation from the twin; intervals [s, e) with UTC times; the state
  at ticks 347, 358, 367. Targets (spec §5.3, §4.5; reproduced or reported as different): B (b) open 77–226 and
  333–375; D (b) 141–247 and 333–375; B (a) 327–370; B at onset 41.5%, hour before 40.9%, overall 63.0%; D at onset
  47.5%; lockout 26%; agreement 0.84–0.90; synthetic open 0.96 with 0.14 switches a day.

## 6. Later analyses: definitions fixed now; scripts written and hashed in an addendum before they run

- **`parity.py` (D-9, spec D24):** HALLA recomputed with chain semantics: experts clamped to [0, 1] and quantised to Q15;
  Hedge losses `loss10` in Q15 units; log-weights int32 Q24 with max 0; cached weights
  `rshift_halfEven(expNegQ24(−v), 9)`; the mix `udivHE(num ≪ 9, den) + θ_ENS`, Q15-clamped; parameters at their Q24
  values (β 207,126; γ_E 131; γ_CP 4,194, 8,389, 16,777; γ_ESN = γ_LIN = γ_FRZ 1,049; η 10,486; all /2²⁴). Sets
  july-train, july-holdout, KelpDAO. Tolerances: L90 ±0.1% per predictor; pooled coverage ±0.2 pp; KelpDAO tier-change
  ticks equal under (a) and (b); the scaled-Δ e-process path within 0.05 in log10 E (max over steps); ESN/ESN-FRZ
  ±0.1%. With clamping and rounding off it must reproduce S0.1c's HALLA exactly. A miss is reported, never re-tuned.
- **`vault_v12.py` (D-6, C8 descriptive):** **E_chain** = arm A plus FR-E's poke: at tick k, a TRIGGER publish is
  material if max_m |clamp01(q_CP1) − last published CP1 q90| ≥ 2 pp (CPg, no gate); STATUS every 30 ticks is not
  material and only moves the reference; the ack arrives at k + 1, and the poke at k + 1 runs Equalize only if the
  min gap has elapsed (the sketch's `extra` trigger) and the cooldown allows a run. **D at floor 0.15** = S0.1c's D
  (CPg, G1 on CPg's board, TRIM only, forecast poke) with B's floor. Sets: bank-clean first-of-cluster 1× and 5×,
  KelpDAO board b 1× and 5×. Per arm: stuck-minutes, idle, episodes with stuck time; per comparison: differing
  episodes, exact sign test, ISO-week CI of the paired difference; stuck-vs-idle frontiers over floors {0.05, 0.10,
  0.11, 0.15, 0.20, 0.25, 0.30} for C2, C2T (static floor, TRIM only), D and B.
- **`w0_blind.py` (C9):** onset k95 = the first tick in the 3 h before the miner's onset at which the episode's onset
  market (manifest `market`) has u ≥ 0.95; minutes from k95 to the vault's first executed run, for (i) the team default
  (the vault's own flows + the 4.8 h heartbeat, min gap 12 min, no watched markets), (ii) watching on (+ Borrow/Repay
  ≥ 0.5 WETH on the episode's markets), (iii) the team default + E_chain's poke; Equalize vault (arm A physics);
  bank-clean first-of-cluster at 1×; median and p90 with ISO-week block CIs; the share whose first run comes after
  u ≥ 0.99. The sketch's heartbeat phase (a run at the window's first tick) is disclosed.
- **`events.py`, `ensfrz.py`, `eproc.py`:** D-2 and W5 from events with the same definitions on chain values
  (mix\_−net from `Committed(T)` Q15 lanes and `EnsembleStep(T−1)` cached weights, θ_ENS as committed); ENS-FRZ per
  spec §3.6 from events and the committed `InitState`; C1's ratio ENS/ENS-FRZ with §3's joint-256 blocks; e-processes
  descriptive only.
- **`bank_forward.py`:** PREREG §6's single look (≥ 30 clusters over ≥ 6 ISO weeks; week-block verdict CI).
- **`prereg_numbers.py`** collects published numbers with their source paths; it touches no tape and needs no addendum.

## 7. Script hashes at the time of hashing (FV5)

| Script | sha256 | Role |
|---|---|---|
| `research/v12/v12_common.py` | `d2ecd84312d5b04f3eb81aa4ff541369817098086c1ccfeaaccedda9da3fdf32` | paths, the lock, JSON |
| `research/v12/twin.py` | `5183b0b415d82d4d608cb98bb64644b2bfb922eeccc58f164ca5b0d1c1d8a02a` | §1 |
| `research/v12/boot.py` | `1f8b0038cf083b0de9a9dd843e9e05b08071f917d523631f1e95f01ba452e085` | §3 |
| `research/v12/netmarg.py` | `b2a5cc8bac6ceab553eb67d7da6ae950f500c198ecd630809290107ce3a629cf` | §4 |
| `research/v12/gate_onsets.py` | `62e386ce8547b8388c4a7deb4654ee0164d9222762cdfb5675c4e0db6bd1cbfa` | §5 |
