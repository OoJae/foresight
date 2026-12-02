# Foresight pre-registration v1.2: DRAFT (the ensemble reframe)

**Status:** draft, 2026-12-02. It supersedes `docs/PREREG.draft.md`, whose DECIDE-1…6 it settles (§3). Nothing here
is committed. It becomes final in three steps:

| Freeze point | When | What happens |
|---|---|---|
| **F1** (git) | before the first full-day v1.2 KelpDAO run in Foundry (spec v1.2 D29) | the `[fill]` items of §12 are filled; the file is renamed `docs/PREREG.v1.2.md`; its sha256 is recorded in `reports/prereg/v1.2.sha256` |
| **F2** (chain) | before any `lockConfig()` of FR-LAB (Mini), FR-BASE, FR-E or FR-MAIN | `PreRegistry.commit(PREREG, sha256, uri)` on Lasna |
| **Later** | | anything changed after F1 is a disclosed deviation (§10), never a silent edit |

**Companions.**
- `docs/spec-v1.2.md`: configuration, gate, arms, budgets, and the decisions D1–D31 cited here.
- `docs/design/v1.2-build-plan.md`: who builds what, and the on-chain order.

**Sources.**
- `docs/research/S0.1c-ensemble-report.md` (S0.1c; sha256 `09f04c0f…9b44` at the time of writing).
- Its pre-declaration `research/ensemble/VARIANTS.md` (sha256 `8ac33379…885d`).
- `research/ensemble/train_choice.json` (`21c020bc…de16`), `results.json` (`996c9fbf…158e`) and `vault.json`
  (`8a458799…5fb9`).

## 0. What is already known, and what is not

**Already seen.** These sets are not clean for any new claim.

| Set | Seen by |
|---|---|
| july-train | every study; the tuning set |
| july-holdout | S0.1, S0.1b, S0.1c |
| KelpDAO | every study since S0.1; the † features were designed after studying it [S0.1] |
| bank-v0 (bank-old, bank-clean and bank-causal are re-protocols of the same 702 episodes) | S0.1, S0.1b, both verifiers, S0.1c |

- Every S0.1c verdict below was decided by VARIANTS.md's rules before S0.1c loaded any of those tapes. Those
  verdicts are recorded as they came out and are **not** re-decided here.
- S0.1c disclosed that its grids were shaped by earlier results on the same sets [C §10].

**Not yet seen.** These are the evidence sources this file pre-registers rules for:
1. **TAPE-TEST (fixed point):** the first full-day v1.2 KelpDAO run in Foundry, through the identical bytecode and the
   real Omni system contract (`make reproduce`, after F1).
   - It is a confirmation of the **implementation**, not of the method: the method's float version has already seen
     KelpDAO.
   - An official on-chain lab run, if one is ever made, must reproduce its trace. If it differs (lost hops, timing),
     both are reported and the chain's numbers decide.
2. **MAIN-FORWARD:** live FR-MAIN on Ethereum Morpho M1, M2 and L, from its `lockConfig()` block.
3. **BANK-FORWARD:** stress episodes with onset after 2026-11-30, mined by the v1.1 rule (spec v1.1 §7.3).
4. **Twin re-analyses** run after this draft: the chain-faithful arm E, D at floor 0.15, W0 blind minutes, and the
   clamped-mixing parity check. They run on seen data and are **descriptive** (§1, D-rows).

## 1. Claims

The published predictor is **ENS**, the S0.1c configuration HALLA: a Hedge mix of CP1 = CPg (γ 2.5e-4), CP2, CP3,
ESN and LIN, plus the ensemble ACI. Ratios are L90 (summed q90 pinball loss) of the first predictor over the second;
below 1 means the first is better.

### 1.1 Primary

| ID | Claim | Evidence (rule in §5) | Status from S0.1c (twin, float) |
|---|---|---|---|
| **C1** (P1, the AI learns online) | ENS has lower loss than its own fully frozen copy ENS-FRZ (end-of-warm-up Hedge log-weights over frozen experts, ensemble θ live) | TAPE-TEST from events; MAIN-FORWARD at its checkpoint; BANK-FORWARD at its look | **Holds**: bank-clean 0.943 [0.934, 0.950]; KelpDAO 0.955 [0.932, 0.976] (V4). Network alone (ESN/ESN-FRZ): 0.797, 0.854 |
| **C2** (P2, precondition, not an AI claim) | ENS's pooled coverage is in [0.86, 0.94] for each kind. A property of the ACI wrapper: every predictor shares it | every kind | **Holds**: 0.903–0.905 on every out-of-sample set (V5). The ensemble ACI fixed HALL's over-coverage (0.938 → 0.905 on the holdout) |
| **C3** (authority in time, the DECIDE-5 fix) | On the KelpDAO replay, B's gate (FR-LAB) is CALIBRATED at ticks 347 (Aave ≥ 99%), 358 (L locks) and 367 (M2 locks) | TAPE-TEST (Foundry; on chain if run) | **Holds in the float twin**: first open at tick 77, open 100% of 347–367 (option b). D: first open 141, open 100% |

### 1.2 Secondary (claimed only if the rule in §5 is met)

| ID | Claim | Status from S0.1c |
|---|---|---|
| **C4a** | ENS beats the tuned rule CPg | **Not met** (V1): holdout 0.985 [0.968, 1.004]; bank-clean 1.005 [0.998, 1.012]; bank-causal 0.976 [0.960, 0.990] |
| **C4b** | ENS is not worse than CPg by more than 2% (forward only) | not evaluable on seen sets; margin chosen now (§10) |
| **C5** | The network (ESN) beats the tuned rule CPg | **Not met** (V3): holdout 0.969 [0.930, 1.009]; bank-clean 1.005 [0.993, 1.015]; bank-causal 0.978 [0.951, 1.005] |
| **C6** | Adding ESN + LIN to the rule pool helps (probation) | **Not met** (V2): HALL/HCP holdout 0.992 [0.973, 1.014]; bank-clean 0.998 [0.991, 1.005]; bank-causal 0.968 [0.951, 0.984]; KelpDAO 0.908 [0.852, 0.988] |
| **C7** (S2) | Recurrence helps: ESN beats LIN | **Met in S0.1c, with a disclosure**: bank-clean 0.944 [0.932, 0.955]; bank-causal 0.971 [0.951, 0.990]; holdout 0.859 [0.806, 0.912]. The grids were designed knowing earlier bank results, so BANK-FORWARD is the confirmation |
| **C8** (P3, vault) | Pairwise arm wins by the winner rule, and three named questions: does reacting help (E vs A), does forecasting add to reacting (B vs E), does the ensemble add to the tuned rule (B vs D) | twin (seen): no forecast arm beats A, E or C2 at the idle tolerance; C2 beats B; E − A +199 [−76, +501] at 1× [C §8] |
| **C9** (D9 gap, no AI; descriptive) | Minutes from crunch onset to the vault's first executed run: team default (no market watching) vs market watching on vs with Foresight's trigger | not yet run (W0) |

### 1.3 Descriptive (always reported, never claimed)

| ID | What |
|---|---|
| D-1 | Hedge weights: the network's share (ESN + LIN; the equal share is 0.40) per kind: mean, p5/p50/p95, max, share of market-ticks above 0.6, and the KelpDAO onset (17:00–20:15 UTC). S0.1c: mean 0.400–0.404, max 0.42–0.44, unchanged through the onset |
| D-2 | The network's marginal effect on the published q90 per tick, in bp (spec §7.8) |
| D-3 | Gate: open share, switches per day, reason shares (NO_EVIDENCE, MISCALIBRATED, INTEGRITY), first-open tick of B and D, per kind |
| D-4 | P2-S: coverage per market and per stratum for every predictor, under both stratum definitions (chain: u ≥ 0.95 at commit, drain ≥ 10% in the commit tick; research: drain ≥ 25% at any of k−3..k) |
| D-5 | E-process paths: min_j ln E_j over time for the gate's process (ENS vs CP1), per kind; EARNED status. Expected shut |
| D-6 | Vault: every arm's stuck-minutes, tapes with stuck time, time-weighted idle and withdrawable, runs, forecast→run latency, externality (one-sided and net), at 1× (Foundry, chain) and 1×/5× (twin) |
| D-7 | S3 (earlier warning: recall ≥ 12 min lead, median lead, false-alarm hours at τ ∈ {0.95, 0.99}) if it is run; "earlier warning" may be said only if recall is higher **and** false-alarm hours are no higher than the comparator's |
| D-8 | Operations: lost hops B and C (`LabelDropped(HOP_LOST)`, `LearnLost`), publish timeouts, `PublishStalled`, debt, poke outcomes (`RRPoked`, `RRPokeSkipped` reasons) |
| D-9 | Fixed-point parity: ENS computed with clamped Q15 experts and Q24-rounded parameters against S0.1c's float HALLA on july-train and the holdout (tolerance ±0.5% L90) |
| D-10 | KelpDAO-only ratios (HALLA/CPg 0.847, ESN/CPg 0.801, CP3/CPg 0.814), labelled "one day, a shock in which the fast rule CP3 also wins" |

## 2. Frozen artefacts

| Artefact | Value |
|---|---|
| Spec | `docs/spec-v1.2.md` at F1 (sha256 `[fill]`) |
| Code | the git commit at F1 `[fill]`; brain generated by `gen/brain.ts --seed 0x5718…5435` |
| Reservoir seed | keccak256("foresight/research/provisional-seed-v1") = `0x5718ce975eefc2bef2e5aa53df6077f3b8420f6d454bc8fed0a371d97c215435`: research's provisional seed, used by every research number (spec D11). It replaces the v1.1 seed-block commitment. The SEED_BLOCK kind of PreRegistry is not used |
| Configuration | `ModelParams`, `EnsParams` and `TierParams` of spec §3.2 and §4.4. `keccak256(abi.encode(tierParams))` = `[fill]` and `keccak256(abi.encode(modelParams, ensParams))` = `[fill]`, as reported by `ConfigLocked` |
| Feature constants | `research/results/v2/config.json` (sha256 `68113f50b544477ff5d723cb5819019c9aa0cabb06ca3d70b59076f5233ef394`), equal to `train_choice.json` `scaler` |
| Research choice | `research/ensemble/train_choice.json` sha256 `21c020bc24e6666154afd511d96d56b340d5ca0a4ea411b57bec2e3fb588de16`; VARIANTS.md `8ac33379379b3030da3bd79eff90a65cd79f05d5df8657fba3f9070bacc0885d`; ADDENDUM.md `4ddf9c57a3c4f5ed8e6ef5ebf6f10c7f690b44e3f9df5ecdc777566b7faa2132` |
| Warm start | `make warmstart` output: FR-LAB `stateHash` `[fill]`, `modelHash` `[fill]`, `weightsHash` (end of july-train) `[fill]`; FR-BASE `stateHash` `[fill]`; FR-E `stateHash` `[fill]`. FR-MAIN's `stateHash` is committed at its deployment (its mirrors come from block b0); its `modelHash` must equal FR-LAB's |
| Initial weights (before the warm-up) | persistence + 0.02, weightsHash `0x1e42f5da3061331c258b84be84b0a911017ffaa16336f8f9df850b3045d92007` (unchanged) |
| Tapes | july-train logs `bc49d509…4b44` / truth `14048563…892d`; july-holdout `b3a3adad…230f` / `58cf13b9…d078`; KelpDAO `a2ab0261…91e6` / `9cc35e46…41ab` (full values in `docs/PREREG.draft.md` §2), plus the TapeDriver schedule hash of each replayed tape [RV R7] |
| Bank | `tape/raw/bank-v0/manifest.json` sha256 `b8577f4602b3ff2e64989bb944c745bfe8d83b17c6cb0589420833fd22fb016d` (702 episodes); bank-clean and bank-causal membership as in `results.json` `bank_protocols` |
| Research code for verdicts | `research/ensemble/` (S0.1c) and `research/v12/` (the build plan's P6) at the F1 commit |

## 3. Settled decisions (were DECIDE-1…6)

| Was | Settled as | Basis |
|---|---|---|
| DECIDE-1 († features) | B: the model uses the core features f1–f5 and f9. f6, f7, f8 and f10 are not model inputs (f8 still defines a stratum) | july-train choice [C §9] |
| DECIDE-2 (η grid) | B, extended: η = 0.000625 for the head and LIN, re-tuned on july-train over an extended grid | [C §1] |
| DECIDE-3 (CALIBRATED loss gate) | B: integrity + label floor 100·H + loss floor + coverage band with hysteresis; no ratio test | [C §7a] (G1) |
| DECIDE-4 (e-process scaling) | B: scaled Δ, here of ENS against CP1 = CPg | [C §7c] (the pre-declared rule) |
| DECIDE-5 (gate on KelpDAO) | H = 8 + G1 + TAPE-TEST kind 3 + Foundry warm start + the july-train **coverage** board carried; e-process restarted at E = 1. Disclosed as pooling for CALIBRATED only | [C §7b] train-only rule (b); spec D9 |
| DECIDE-6 (v2) | A: H = 8, s = 1 and the v2 feature constants everywhere | [C §9] |

## 4. Data kinds and order

| Kind | Source | Use |
|---|---|---|
| TAPE-TRAIN (kind 1) | july-train | warm-up and all tuning; in Foundry only (`make warmstart`) |
| TAPE-HOLDOUT | july-holdout | twin only |
| TAPE-TEST (kind 3, new) | KelpDAO, blocks 24,906,625–24,913,825, at 1× | C1, C2, C3, C8 (Foundry; chain if run) |
| BANK | bank-v0: bank-clean and bank-causal (twin) | recorded S0.1c verdicts; descriptive re-analyses |
| BANK-FORWARD | onset after 2026-11-30, the v1.1 miner rule | C1, C4b, C7 (twin), one look (§6) |
| MAIN-FORWARD (kind 0) | live FR-MAIN | C1, C2, C4b, and the e-process claims (§5) |
| DEMO (kind 2) | the Mini (ticks 250–370) | never used for claims |

**Order (chain and Foundry).**
1. july-train warm-up from the persistence init (Foundry), then freeze the head bias and take FROZEN (F = W,
   θ_FRZ = θ_ESN).
2. Install with `initState`: for TAPE-TEST, with the coverage board under kind 3; for MAIN-FORWARD, with a fresh
   board.
3. The reservoir, EWMAs and ring reset at every tape change; weights, θ and the Hedge carry over.
4. The e-process starts at 1 in every kind.

## 5. Verdict rules (decided now)

**Common.** Each ratio has a 95% CI.
- Block bootstrap: 64-tick blocks resampled within market, 2,000 resamples, numpy seed 7. Used for TAPE-TEST and
  MAIN-FORWARD.
- Cluster bootstrap: 2,000, seed 7, over calendar clusters (§6). Used for BANK and BANK-FORWARD.
- "UB" is the upper bound and "LB" the lower bound.
- Forecasts are scored clamped to [0, 1].

| ID | Rule (on unseen evidence) |
|---|---|
| C1 | Holds on a source if ENS/ENS-FRZ has UB < 1. TAPE-TEST: from the Foundry events (ENS-FRZ computed off chain from `Committed`/`Scored` and the committed `InitState`: build plan P6). MAIN-FORWARD: one look, at the checkpoint (7 × 24 h after FR-MAIN's `lockConfig` block), only if n/H ≥ 100 there; otherwise "insufficient". BANK-FORWARD: one look (§6). ESN/FRZ, which is on chain directly, is reported next to it, with the same rule |
| C2 | Holds for a kind if ENS's pooled coverage is in [0.86, 0.94]. MAIN-FORWARD is evaluated at the same checkpoint with n/H ≥ 100. Every predictor's coverage is printed next to it |
| C3 | Holds if FR-LAB's `tierView` (or the tier carried in the last `TierChanged` at or before each tick) is CALIBRATED or EARNED at ticks 347, 358 and 367 of the first full-day v1.2 Foundry run. It is a deterministic outcome, not a statistical test. **If it fails, no parameter is changed:** the result is reported and the pitch uses the fallback wording (spec §11) |
| C4a | Holds only if the scaled-Δ e-process of ENS against CPg reaches min_j E_j ≥ **80** at any time in some kind of {TAPE-TEST, MAIN-FORWARD, BANK-FORWARD, BANK} (Ville per kind at 0.10/8: four kinds × two e-process claims C4a and C5, Bonferroni). The on-chain EARNED threshold (E ≥ 10) is a per-kind gate, not this claim |
| C4b | Holds on MAIN-FORWARD (checkpoint) or BANK-FORWARD (its look) if ENS/CPg has UB < 1.02 there. Margin 2% [DC], chosen now, before either source exists |
| C5 | Holds only if (a) ESN/CPg has UB < 1 on the holdout, bank-clean **and** bank-causal (not met in S0.1c; recorded, not re-run), or (b) the scaled-Δ e-process of ESN against CP1, computed off chain from `Scored`, reaches E ≥ 80 in some kind (as C4a). Otherwise no network-skill claim is made anywhere |
| C6 | Recorded from S0.1c (not met). Forward: descriptive only (D-1, D-2) |
| C7 | Recorded from S0.1c (met, disclosed). Confirmed only if ESN/LIN has UB < 1 on BANK-FORWARD at its look |
| C8 | Winner rule: X beats Y iff stuck(X) < stuck(Y) and idle(X) ≤ idle(Y) + 0.5 pp (time-weighted idle). "Reacting helps" only if E beats A, "forecasting adds to reacting" only if B beats E, "the ensemble adds to the tuned rule" only if B beats D, each on **all** of: Foundry TAPE-TEST 1× (E from run 2, spec §8), and the twin bank-clean at 1× and 5× (the chain-faithful E and D at floor 0.15, build plan P6). v1.1's P3: B wins only if stuck(B) < min(stuck(C2), stuck(D)) with idle(B) ≤ that arm's idle + 0.5 pp. Expected outcome (S0.1c): no forecast arm wins |
| C9 | Descriptive: the median and p90 minutes with cluster CIs on bank-clean, and the share of crunches where the first run comes after u ≥ 0.99. No AI is involved, and the claim wording pairs it with C8's E-vs-A result (spec §11) |

## 6. Bank protocol

Unchanged from S0.1c [VAR §4, C §2]; it applies to every bank number from now on.

- **Episodes.** The v1.1 miner rule: the first time u ≥ 0.99 after ≥ 3 h below 0.95, with a window from −6 h to
  +2 h; Ethereum Morpho WETH markets with ≥ 1,000 WETH, plus Aave Core WETH; KelpDAO and the training window excluded.
- **Clusters.** Connected components of episodes whose 8 h windows overlap in calendar time (any market), so
  clusters are time-disjoint.

| Protocol | Episodes | Clusters | Labels scored | Start state | Use |
|---|---|---|---|---|---|
| bank-old | 702, onset order, state carried, every label scored | — | all (replays counted twice) | S_hold | comparability only; block CIs, too narrow [C §2] |
| **bank-clean** | 687 (the 15 overlapping the July span dropped) | 398 | 552,419 fresh of 724,768 | S_hold | recorded verdicts, re-analyses |
| **bank-causal** | 195 (window starts after the holdout's end; first onset 2025-07-29) | 135 | 170,908 fresh | S_hold | recorded verdicts, re-analyses |
| **BANK-FORWARD** | onset after 2026-11-30 | as mined | fresh only | S_hold | confirmatory |

- **Within a cluster**, every episode starts from the cluster's entry state.
- **Exit state:**
  - head weights come from the episode that ends last;
  - each market's θ books and Hedge state come from the latest-ending episode covering that market;
  - markets not touched keep their entry values.
- **Fresh labels.** A label is scored only if no earlier-starting episode of the same cluster covers that market at
  that commit time.
- **The gate and the e-processes** run over the fresh-label stream in run order. The timing caveat is disclosed
  [VAR §4].
- **BANK-FORWARD's single look.**
  - The miner runs weekly from 2026-12-07.
  - The verdict is computed **once**, on the first weekly run that finds ≥ 30 clusters [DC].
  - Before that the set is reported as "insufficient (n clusters)".
  - No look is taken before the threshold.
- **Episodes after 2026-11-30** are the only clean bank evidence for new claims.

## 7. False-claim rates

Nominal: the bootstrap CIs are approximate.

| Claim family | Test | Rate |
|---|---|---|
| Each CI claim requiring UB < 1 (or < 1.02) on a set | one-sided 0.025 per set; requiring several sets is an intersection | ≤ 0.025 per claim and source |
| New confirmatory CI claims: C1 (TAPE-TEST, MAIN-FORWARD, BANK-FORWARD), C4b (MAIN-FORWARD, BANK-FORWARD), C7 (BANK-FORWARD) | union bound over 6 | ≤ 0.15 |
| E-process claims C4a and C5(b) | E ≥ 80 per kind; 4 kinds × 2 claims; Ville and Bonferroni; anytime-valid | ≤ 0.10 combined |
| **Everything claimed on new evidence** | union of the two rows above | **≤ 0.25** |
| On-chain EARNED gate (PREPOSITION authority) | E ≥ 10 per instance and kind | ≤ 0.10 false opening per instance and kind (Ville); FR-LAB (TAPE-TEST) and FR-MAIN (MAIN-FORWARD) are separate |
| C2 (calibration band) and the CALIBRATED gate | not a test of skill. Its false-pass rate under mild miscalibration is **not** controlled (window coverage p5–p95 0.80–0.98 at 512 labels [C §7a]) | stated, not bounded |
| C3 | deterministic replay outcome | none |
| S0.1c's recorded verdicts | VARIANTS' rules on seen sets; the sets were re-analysed by several studies | stated as nominal, not confirmatory |

The research recorded that N2 (block-resampled bets) is not an instance of the conditional null, and that both
(i) and (ii) failed N2 [C §7c]. Ville's bound above holds under the stated conditional null. N1 (exact null) had 0
false opens in 1,000 replicates on every set.

## 8. Arms and the vault protocol

Spec v1.2 §8 is normative.

- **Arms.** A (team Equalize), E (team Equalize + TRIGGER poke), C2 (static floor 1100 bps), D (CPg, gated TRIM,
  floor 1500), B (ENS, gated TRIM, PREPOSITION only if EARNED, floor 1500).
- **Same in every arm:** frames, vault sizes (50 tWETH), starting split, allocator and Equalize parameters (team
  `example.json`, converted to Lasna blocks), and depositor requests.
- **Probe.** WithdrawProbe replays the pre-registered depositor stand-in (the vault's pro-rata share of mainnet
  lenders' withdrawals on the three markets, as in `make reproduce`), scaled and in mainnet order. Every request hits
  every vault in one transaction.
- **No floor or threshold is tuned on TAPE-TEST or any bank set.**
- **Disclosed asymmetries:**
  - A and C2 share RR-AC, while E, D and B each have their own RR [RV R21];
  - the lab's RRs watch clone Borrow/Repay/Liquidate, unlike the team's shipped `watchMarkets: []` (spec D26);
  - E exists in Foundry run 2 only (spec D14).
- **Externality** (the shortfall of the triplet's exogenous withdrawers, one-sided and net) is shown next to every
  verdict.

## 9. Published regardless of outcome

- Every table of §1 and §5, with N, CIs and which source each came from. That includes every unmet claim (C4a, C5,
  C6) and C8's "no forecast arm wins".
- **The negative result, in the README results section:**
  - the network alone does not beat a tuned conformal rule;
  - the Hedge does not reweight at the July-tuned rate;
  - in the vault sketch neither reacting alone nor the forecast beats a static floor or the tuned rule.
- Hedge weight trajectories (D-1) and the network's marginal effect (D-2), including the shape of "near-uniform" where
  it holds.
- Gate timelines with reasons and the first-open ticks of B and D, R-GATE's outcome (C3), and EARNED status.
- The vault table for every arm, with externality and the runs that executed.
- The fixed-point parity result (D-9), even if it misses tolerance.
- Operational failures (D-8): lost hops, timeouts, debt, skipped pokes.
- Every deviation from this file (§10), with its date and which data had been seen.
- The Foundry trace hash, the warm-start hashes, and (once §10 of the spec passes) the twin's matching trace hash.

## 10. Decided after seeing which data (disclosures)

**From S0.1c** [C §10], carried over unchanged:
- its grids were shaped by every earlier result;
- HALLA-b30 and D@0.15 were added after the july-train choice and before any other tape (information only);
- after its first out-of-sample run, three reporting fixes were made (no choice changed);
- an N1-only validity rule would have picked non-inferiority; the pre-declared choice was kept.

**Made in spec v1.2 after S0.1c's out-of-sample results were known:**

| Decision | Spec ref | Direction |
|---|---|---|
| E-process lanes reset at the TAPE-TEST start (research's (b) carried them) | D9 | conservative: EARNED becomes harder; no CALIBRATED number changes |
| Loss floor kept, as research ran G1 (arch had deleted it) | D6 | fidelity; no data-driven change |
| D's floor = B's 0.15, after D@0.15's out-of-sample result (165 vs B's 225) was seen | D13 | conservative: a stronger comparator for B |
| D's Aave hand rule disabled (research's D had none) | D12 | fidelity |
| E redefined for the chain as the TRIGGER poke (research's E poked on ≥ 10% flow events) | D14 | mechanism, not outcome |
| Reservoir seed fixed to research's provisional seed instead of a future Lasna block | D11 | the seed was fixed before any result; 24 other seeds reported in S0.1 |
| Variants not chosen by the train rule not built (α > 0, pooled, floors, CAL, NI margin, G2) | D3, D4 | removes unchosen options; no effect on the chosen configuration |
| C4b's 2% margin and BANK-FORWARD's single-look threshold (30 clusters) | §5, §6 | set before any forward data, with seen data in mind |
| The claim wording of spec §11, which overrides the pitch draft | D15, D16 | the research decides the wording |

## 11. Known weaknesses, disclosed in advance

- **No method claim from KelpDAO.** It is one day, three markets, has shaped the design since S0.1, and has been seen
  by the float version of everything here. TAPE-TEST confirms the implementation, not the method.
- **The bank has been re-analysed by five studies.** Only BANK-FORWARD is clean, and it may hold few or no episodes
  for months.
- **The Hedge does not learn at the July-tuned rate.** The online gain comes from the experts (ENS vs ENS-FRZH, the
  copy with only the Hedge weights frozen, is 1.000) [C §4].
- **The CALIBRATED gate is a weak test.** It flaps 4–8 times a day. Its KelpDAO opening relies on carrying the July
  coverage window (pooling).
- **The research numbers are float, without fixed-point ensemble emulation.** Every on-chain or Foundry number may
  differ (D-9). Twin first-open ticks may be one tick early [C §10].
- **The vault evidence is a rough sketch plus one replay.** Stuck time sits in 2–22 of 398 tapes, the CIs are wide,
  and the lab is a replay with disclosed physics (carve-out, run demand, true-up, the depositor stand-in).
- **Most crunches are too fast.** 633 of 701 bank onsets go from u < 0.95 to ≥ 0.99 within one RR min gap; no
  predictor warns on them [S0.1].
- **MAIN-FORWARD is likely calm.** At u ≈ 0.81, FR-MAIN may sit at NO_EVIDENCE (the loss floor) for its whole window.
- **No FR-level twin yet** (R12). Until it passes, no "bit-exact" or "recomputed locally" wording for FR-level
  quantities.
- **Externality.** TRIM withholds supply from crunching markets: part of the protection is paid by other lenders.

## 12. Checklist before F1

- [ ] spec v1.2 decisions accepted (the user may override D11, the seed, and D20, FR-MAIN v1.2 only)
- [ ] `make warmstart` hashes filled (§2)
- [ ] parity check D-9 run on july-train and the holdout (reported whatever it shows)
- [ ] the configuration hashes from a Foundry `lockConfig` of FR-LAB, FR-BASE and FR-E filled (equal `tierParamsHash`)
- [ ] code commit and spec sha256 filled; this file renamed `PREREG.v1.2.md`; sha256 recorded
- [ ] only then: the first full-day v1.2 KelpDAO run (`make reproduce`)
