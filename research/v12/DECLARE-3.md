# research/v12 declaration addendum 3: D-9 parity, the vault re-analysis (D-6, C8) and W0 (C9)

**Date:** 2026-12-03. **Package:** build plan v1.2, P6 (next items). **Status: declared before running.** Written and
hashed into `declare_record.json` before `parity.py`, `vault_v12.py`, `w0_blind.py` or the changed `twin.py` touched a
tape, a cached forecast or an S0.1c output. It makes exact the definitions that DECLARE.md §6 fixed for these scripts;
where §6 left a detail open, the detail is chosen here, before any of their outputs exists. Nothing in DECLARE.md or
DECLARE-2.md changes.

## 0. What was known when this was written (disclosed)

- Everything DECLARE.md §0 lists, and every output of DECLARE.md and DECLARE-2.md (`docs/research/S0.1e-v12-tooling.md`
  §1–§8, `results/{boot,netmarg,netmarg.declared-run1,gate_onsets}.json`), and the phase A verifier's findings.
- S0.1c's published vault results (`research/ensemble/vault.json`; spec §8 and §11 quote them) and the statistics red
  team's vault check (`/private/tmp/claude-501/foresight-rt-stats/vault_check.py` and its printed `vault_check.out`),
  read to match their procedures; their numbers are the reproduction targets of §3. S0.1c's D-9 numbers do not exist
  (no fixed-point parity has been run by anyone). No W0 number exists.
- The new code was tested on synthetic data only. Metadata read before hashing (no tape, no forecast): the bank
  manifests (each episode's onset market is a column of its tape, except one Aave episode, ep613) and S0.1c's code.

## 1. Changes to declared code (verifier issues, phase A)

- **Twin cache provenance (`twin.py`).** The pickle now records the sha256 of `twin.py` and of its inputs
  (`research/ensemble/{train_choice.json, VARIANTS.md, cache/eval_runs.pkl, ens_common.py, predictors.py, evaluate.py}`,
  `research/{model.py, experiments.py}`, `research/v12/v12_common.py`). `twin.load()` uses the cache only if every
  recorded hash equals the current file's and the parity record is all true; otherwise it rebuilds, which re-runs the
  bit-for-bit check against `eval_runs.pkl`. No computation changes: the rebuilt forecasts must be identical. The cache
  written in phase A has no record, so the first load after this addendum rebuilds it. Tapes are not hashed here;
  `experiments.tape_features` checks each tape's manifest sha256 itself.
- **Lockout denominator (`gate_onsets.py`, D-3).** `share_wcov_gt_0.94` takes `np.nanmean` of a boolean array, so the
  one onset whose window coverage is undefined counts as "not locked out": 105 of 398. Over the 397 defined onsets it
  is 105 of 397. Both round to 26.4% (26%). No code change; the write-up states the denominator.

## 2. `parity.py` (D-9, R-PARITY; spec D24)

- **One loop, three modes.** `halla_tape` (Hedge + ensemble ACI) and the expert ACI run in one of:
  - **off**: S0.1c's float arithmetic line for line (unclamped experts in the mix, float log-weights normalised to max
    0, `model.aci`);
  - **clamp** (information): experts clamped to [0, 1] in the mix, float otherwise;
  - **chain**: spec §3.3–§3.5 in integers, exactly as the docstring of `parity.py` states: experts committed as
    `q15Clamped(round(q_raw·2^24) + θ_Q24)` (CP: q_raw = u; ESN/LIN/FRZ: the float head's output); ACI
    `θ += rshift_halfEven(γ_Q24·(2^24·1{y > q} − 1,677,722), 24)`, clamped to [−3,355,443, 5,033,165], with the miss
    test on the committed Q15 value against the label rounded half-even to Q15; Hedge `L_i = loss10` in Q15 units,
    `x_i = udivHE(β_Q24·(L_i − min L), 327,680)`, `v' = max(a − max a, INT32_MIN)`, cache
    `m = rshift_halfEven(expNegQ24(−v'), 9)` (spec's Horner expNegQ24, LN2 = 11,629,080); mix
    `udivHE((Σ m_i q_i) ≪ 9, Σ m_i)` in Q24; published `q*_ENS = q15Clamped(mix + θ_ENS)`; θ_ENS by the same integer
    ACI on the published value. Parameters: the decimal choice rounded half-even to Q24, which must equal spec §3.2
    (β 207,126; γ_E 131; γ_CP 4,194, 8,389, 16,777; γ_ESN = γ_LIN = γ_FRZ 1,049; η 10,486), α = 0, or the script stops.
    The NLMS heads stay in float with η at its Q24 value; the chain's fixed-point NLMS belongs to the FR-level twin
    (spec §10), not to D-9.
- **Runs:** july-train cold, then the freeze (FRZ = end-of-train W, θ_FRZ = θ_ESN), july-holdout continuing, KelpDAO
  from the end-of-train state; each mode carries its own state.
- **Gate check (stop rule):** mode off must equal S0.1c's twin bit for bit (CP1–CP3, ESN, LIN, HALLA, its weights,
  ESN-FRZ, on all three sets); otherwise no number is produced.
- **Tolerances (chain against off; spec D24):** L90 within ±0.1% per predictor (CP1, CP2, CP3, ESN, LIN, ENS, FRZ) on
  each set; pooled coverage within ±0.2 pp per predictor on each set; KelpDAO tier-change ticks of B (G1 on ENS's
  board, loss floor on CP1) and D (G1 on CP1's board) equal under (a) a fresh board and (b) the board carried from
  july-train; the scaled-Δ e-process of ENS against CP1 (S0.1c's `x_scaled` + `lanes`, from E = 1 on each set) within
  0.05 in log10 E at every step; ESN/ESN-FRZ within ±0.1% (holdout, KelpDAO). L90 and coverage use the float labels
  and the published values (Q15/2^15). **Mix only** (information): S0.1c's float experts quantised to Q15, then the
  chain's Hedge and θ_ENS. A miss is reported with its size and never re-tuned (build plan P6).

## 3. `vault_v12.py` (D-6; C8 descriptive)

- **The sketch** is `vault_e.simulate` copied line for line into `vault_v12.sim` (to record run ticks). Stop rule:
  `sim` must reproduce S0.1c's published `vault.json` (A, E, C2, D, B and D@0.15; bank-clean 1× and 5×, KelpDAO board b
  1× and 5×: stuck-minutes within 1e-6, runs equal, idle within 1e-9, episodes with stuck time equal, one-sided
  externality within 1e-9).
- **E_chain** (`vault_v12.echain`, FR-E in TRIGGER mode on CPg): at tick k a publish is due on DELTA (max over markets
  of |clamp01(q_CP1[k]) − the last published value| ≥ 0.02) or STATUS (the first tick, then 30 ticks after the last
  publish). Material ⇔ DELTA. Every publish moves the reference. A material publish at k is acked at k + 1; the poke at
  k + 1 is the sketch's `extra` trigger: it makes a run only if the RR's min gap (9 ticks) has elapsed since its last
  trigger, and the run executes only if the allocator's cooldown (8 ticks) allows; otherwise the poke is dropped. "RR
  idle" is the min gap: the sketch has no request in flight between ticks. E_chain keeps A's triggers. Reported beside
  it: material publishes, pokes delivered, pokes that made a run, pokes that led to an executed run, and their share of
  material publishes (J4).
- **Arms and floors:** A; E (S0.1c's supply-run poke); E_chain; C2 (static 0.11, PREPOSITION by rule); C2T (static
  0.11, TRIM only); D (S0.1c's floor 0.01); D@0.15; B (0.15). Forecasts and gates: S0.1c's `eval_runs.pkl` (bank-clean
  first-of-cluster episodes; KelpDAO board b).
- **Sets:** bank-clean first-of-cluster (398) at 1× and 5×; KelpDAO board b at 1× and 5×.
- **Per arm:** stuck-minutes, episodes with stuck time, time-weighted idle and withdrawable, runs, failed runs,
  externality against A (one-sided and net).
- **Comparisons X − Y** (bank-clean): E_chain−A, B−E_chain, B−D@0.15 (the three C8 questions with E_chain as the
  chain-faithful E), E−A, C2−A, C2T−A, C2−C2T, B−A, B−E, B−D, B−C2, D@0.15−A, D@0.15−C2, E_chain−E, D−A. Each: the
  summed difference, episodes that differ, how many favour X, the exact two-sided sign test, and three CIs of the sum
  (2,000 resamples, seed 7): **ISO-week** blocks (PREREG §5: ISO week of the episode's onset), the **red team's
  week** grouping (epoch week, `ts // 604,800`, of the cluster's first window start) and S0.1c's **i.i.d.** episode
  bootstrap. The winner rule and C8's full rule (winner, ISO-week CI below 0, sign p < 0.05) are printed and labelled
  descriptive: C8 is a BANK-FORWARD rule.
- **Frontiers:** C2, C2T, D and B at floors {0.05, 0.10, 0.11, 0.15, 0.20, 0.25, 0.30}, on all four sets.
- **Reproduction targets** (`vault_v12.RT_TARGETS`, from `vault_check.out`, [RT2 S5, S6]): bank-clean totals (1×: A
  330.7, E 529.3, C2 46.7, D 500.0, B 225.3, D@0.15 165.3; 5×: 1000.0, 989.3, 625.3, 1108.0, 792.0, 782.7); sign
  tests (differ, X better, p to 3 decimals) E−A 1× (8, 3, 0.727) and 5× (17, 11, 0.332), C2−A (7, 6, 0.125) and
  (10, 9, 0.021), B−E, B−D, B−C2, B−D@0.15, D@0.15−C2 as printed there; frontier rows including C2T@0.11 152.0 stuck,
  4.56% idle (1×) and 1009.3, 2.63% (5×). Each is reported as reproduced or not; nothing is tuned.

## 4. `w0_blind.py` (C9, W0; no AI)

- **Episodes:** the 398 bank-clean first-of-cluster episodes, 1×.
- **Onset:** k0 = the first tick whose close time is at or after the miner's onset. The onset market is the episode
  manifest's `market` (matched case-insensitively to the tape's ids; for the Aave episode, Aave's `ua`). **k95** = the
  first tick in [k0 − 135, k0] at which that market's tick-close u ≥ 0.95. Episodes without one are excluded and
  listed. Also counted: k95 = k0, and k95 truncated at the window start (u ≥ 0.95 already at k0 − 136).
- **Vault:** Equalize (arm A physics, `vault_v12.sim`), 1× withdrawals. Variants: (i) **team default** = the vault's
  own flows (served withdrawals) + the heartbeat (216 ticks, 4.8 h), min gap 9 ticks (12 min), no watched markets;
  (ii) **watching on** = (i) + `vault_sim.flow_triggers` (Borrow/Repay ≥ 0.5 WETH on the episode's markets);
  (iii) **team default + FR trigger** = (i) + E_chain's poke (§3) on S0.1c's CPg forecasts. Information, declared now:
  (iv) watching on + FR trigger (the lab's arm E); (v) heartbeat only = (i) without the own-flow trigger.
- **Blind minutes** = (k − k95) × 80 / 60 for the first executed (not failed) run at a tick k ≥ k95. No run in the
  window: censored, counted as +∞ in quantiles. **After u ≥ 0.99** ⇔ k ≥ k0 or censored.
- **Reported per variant:** median and p90 by the inverted-CDF rule, each with an ISO-week block CI (resample ISO weeks
  of the onset with replacement, the quantile of the pooled minutes; 2,000 resamples, seed 7; inverted-CDF 2.5% and
  97.5% points); the share after u ≥ 0.99 with its ISO-week CI (`boot.share_group_ci`); censored count; share with a
  run at k95. Per pair ((iii) vs (i), (ii) vs (i), (iv) vs (ii), (i) vs (v)): episodes earlier, later, equal, and the
  exact sign test.
- **Disclosed with the numbers:** the sketch's heartbeat fires at the tape's first tick and then 216 ticks after the
  last trigger; the depositor stand-in requests every 90 ticks from tick 45; windows start 6 h before the onset; so the
  phases of these schedules relative to k95 are artefacts of the sketch. C9's wording pairs the minutes with C8's E vs
  A result (spec §11).

## 5. `prereg_numbers.py` (no seen data; not locked)

It reads published result files and documents only and needs no declaration (DECLARE.md §6). After this addendum it
gains: the README-top numbers without a study label, each checked against its source (the team's heartbeat and min
gap from `lib/morpho-vault-v2-reallocation/deploy/example.json`, cross-checked against `deploy/{lab,mini}.json` in
Lasna blocks; 119 and 51 REACT/day from spec §9.3's text and arithmetic; 32,768 fuzz runs from `docs/vault.md` §2.3);
and the red team's vault numbers checked against `results/vault_v12.json`. Its sha256 at the time of hashing was
`5bfc219bfd9a6cca73ccf27f11033c75847f919d99da2c6098cdc8a11a574d9b`; it is not in the table below because it will change.

## 6. Script hashes at the time of hashing (FV5)

| Script | sha256 | Role |
|---|---|---|
| `research/v12/v12_common.py` | `d2ecd84312d5b04f3eb81aa4ff541369817098086c1ccfeaaccedda9da3fdf32` | unchanged |
| `research/v12/twin.py` | `e7c7f9dfa4eab9641c4cd33fd366336b9ffc3934157d04d9048ff9e0893b84aa` | §1 (provenance) |
| `research/v12/boot.py` | `1f8b0038cf083b0de9a9dd843e9e05b08071f917d523631f1e95f01ba452e085` | unchanged |
| `research/v12/netmarg.py` | `05adc612e04ea84d82824dc653a4a1b76b3dfc64573d0e7bb3d8b9d8abd5cd00` | unchanged (DECLARE-2) |
| `research/v12/gate_onsets.py` | `62e386ce8547b8388c4a7deb4654ee0164d9222762cdfb5675c4e0db6bd1cbfa` | unchanged |
| `research/v12/parity.py` | `88bd313ef0c6f4d280d34f34766c228f4c19b58654d8874423f0ac6a66f7ed14` | §2 |
| `research/v12/vault_v12.py` | `3035520a79bac68f3794abb73f09e46c220078b59cc4e1f11ac03487abd7dabc` | §3 |
| `research/v12/w0_blind.py` | `842e5ea479ba068ac81e78957b359125d658c128a8dd4941d6768f866eae7459` | §4 |
