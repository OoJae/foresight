# Foresight v1.2: delta spec over spec v1.1 (the ensemble reframe)

**Status:** for implementation, 2026-12-02. **Base:** `dev` at `7b46380`, spec v1.1 (`docs/spec.md`). **Role:** spec
owner. This file changes spec v1.1 only where it says so; every v1.1 section it does not name stands. Sections 3–10
are normative and self-contained for implementers. Companions:
- `docs/PREREG.v1.2.draft.md`: claims, verdict rules decided before data, false-claim rates, bank protocol, what is
  published regardless;
- `docs/design/v1.2-build-plan.md`: packages with file ownership, acceptance tests, gas and size gates, the order and
  cost of the on-chain steps.

**Binding input (the user's decision, "Reframe Foresight").**
- Keep everything built.
- The vault is steered by a live-learning **ensemble**: tuned conformal rules plus the network and LIN, reweighted
  online by an on-chain Hedge learner. The network is on probation and earns weight only if it helps.
- Authority is earned by staying **CALIBRATED**, not by beating the rule.
- The pitch leads with the team allocator's supply-run blind spot (team decision D9).
- The negative result (the network alone does not beat a tuned rule) is published.
- The gate blocker is fixed so that authority can open in time for the KelpDAO crunch. Then go on chain.
- Never claim the network has skill against a tuned rule unless data shows it.

**Source tags.** Every number below carries one. **[DC]** marks a design choice made in this file; its rationale is
in §2.

| Tag | Source |
|---|---|
| [C §n] | `docs/research/S0.1c-ensemble-report.md` and its data (`research/ensemble/train_choice.json`, `results.json`, `vault.json`) |
| [VAR] | `research/ensemble/VARIANTS.md`, sha256 `8ac33379379b3030da3bd79eff90a65cd79f05d5df8657fba3f9070bacc0885d` (S0.1c's pre-declaration) |
| [ADD] | `research/ensemble/ADDENDUM.md`, sha256 `4ddf9c57…2132` (information-only additions) |
| [A §n] | `docs/design/v1.2-onchain.md` (gas and size: **M** measured on a prototype, **E** estimated) |
| [P §n] | `docs/design/v1.2-pitch.md` |
| [S11 §n] | `docs/spec.md` v1.1 |
| [PR] | `docs/PREREG.draft.md` (DECIDE-1…6) |
| [RV Rn] | `docs/reviews/2026-12-review.md` |
| [V2] | `research/results/v2/README.md`, `config.json` |
| [S01] | `docs/research/S0.1-skill-report.md` |
| [OPS], [ARC], [LAB] | `docs/operations.md`, `docs/architecture.md`, `docs/lab.md` |
| [TEAM] | the team repo `lib/morpho-vault-v2-reallocation` at `bf6f162` (quoted in [P §1.1]) |

S0.1b's numbers (`docs/research/S0.1b-residual-report.md`) are v1 (H = 12, the old reservoir) [C §10]. No v1.2 value
is taken from them.

---

## 0. Summary

**What v1.2 is.** Every tick, inside `react()`, five learners commit a q90 of each market's peak utilization over the
next H = 8 ticks (≈ 10.7 min):
- three conformal rules: CP1 = CPg, the tuned rule; CP2; CP3 = CP\*;
- the network (ESN, on the core features);
- LIN.

A per-market Hedge learner mixes them, and an ensemble ACI re-centres the mix. The mix (ENS) is the published
forecast.
- **TRIM.** Authority to TRIM (CALIBRATED) depends on coverage only: the G1 rule, with the loss-ratio test removed.
- **PREPOSITION.** Authority to PREPOSITION (EARNED) depends on the scaled-Δ e-process against CPg.
- **Hops.** Every tick runs three hops: commit, then score and publish, then learn.
- **Start state.** FR-LAB starts from a warm state: the identical bytecode run in Foundry over july-train. That state
  is loaded by `initState` under a new TAPE-TEST kind, with the july-train coverage board carried and the e-process
  reset.
- **Arms.** FR-BASE (arm D, the tuned rule CPg) runs the identical gate. A new TRIGGER mode gives arm E: reactivity
  alone.

**What the research says this buys** [C Verdicts].
- **Calibrated:** pooled coverage is 0.903–0.905 on every out-of-sample set.
- **Learns online:** −5.7% L90 against its own frozen copy on bank-clean, −4.5% on KelpDAO.
- **Not distinguishable from the tuned rule** on the July holdout and bank-clean.
- **Has TRIM authority before the crunch** in the float twin: first open at tick 77, open through ticks 347–367.

**What the research says it does not buy** [C Verdicts 2, 3, 6].
- Neither the network nor the Hedge beats the tuned rule.
- The Hedge does not reweight: its train-only tuning picked β = 0.012, which is equal weights.
- In the vault sketch, neither reactivity alone (arm E) nor the forecast (arm B) beats a static floor (C2) or the
  tuned rule with the same floor (D@0.15).

v1.2 ships the system and publishes both lists. §11 binds the wording.

---

## 1. What changes, at a glance

| Area | v1.1 | v1.2 | Source |
|---|---|---|---|
| Published forecast | the network's q90 (+ its ACI) | **ENS**: Hedge mix of {CP1, CP2, CP3, ESN, LIN} + ensemble ACI | [C §1, §9] |
| Experts scored on chain | model, CP\*, LIN, FROZEN | CP1, CP2, CP3, ESN, LIN, FRZ (ESN's frozen copy), ENS | [C §1], [A §3.1] |
| Features into the brain | f1–f10 | core: f1–f5, f9 (f6, f7, f8, f10 lanes zero) | DECIDE-1 B [C §9] |
| H, leak shift | 12, 2 | **8, 1** | DECIDE-6 A [C §9], [V2] |
| η (head, LIN) / γ (head, LIN, FRZ) | 0.01, 0.005 / 0.001 | 0.000625 / 6.25e-5 | [C §1, §9] |
| CP γ | 0.001 (CP\*) | 2.5e-4, 5e-4, 1e-3 | [C §1] |
| Tick hops | A + B (+ C only to publish) | **A commit, B score + Hedge + tier + publish, C learn** | [A §2] |
| CALIBRATED | integrity + 100·H labels + loss floor + **ratio ≤ 1.05** + coverage band | integrity + 100·H labels + loss floor + coverage band (G1) | DECIDE-3 B [C §7a] |
| EARNED | raw Δ e-process vs CP\* (zero power) | scaled Δ of ENS vs CP1 (= CPg), E ≥ 10 / < 5 | DECIDE-4 B [C §7c] |
| SKILL badge | E ≥ 20 | **removed** | [A §3.4.3] |
| FR-BASE (arm D) | CP\* + hand rule, no gate, PREPOSITION from tick 1 | CPg, hand rule off, **same gate as B** | [A §3.6], [C §8], §2 D12 |
| Arm E | — | new **TRIGGER** mode (no gate; poke on material Δq) | [C §8], §2 D14 |
| Start of TAPE-TEST | fresh board, persistence weights or on-chain July warm-up | Foundry warm start + kind 3 + carried coverage board (e-process reset) | DECIDE-5 [C §7b], §2 D9–D10 |
| Reservoir seed | a future Lasna block | research's provisional seed `0x5718ce97…5435` | §2 D11 |
| Events | per-market `Forecast` with `contrib[5]` | per-tick `Committed`, per-tick `EnsembleStep` | [A §4] |

---

## 2. Decisions and conflict resolutions

Where the three inputs disagree, the research wins over the pitch. A measured result wins over an estimate.

| ID | Decision | Conflict resolved | Rationale |
|---|---|---|---|
| D1 | Expert pool {CP1 = CPg γ 2.5e-4, CP2 5e-4, CP3 1e-3, ESN, LIN}; the published predictor is HALLA (Hedge + ensemble ACI) | none | S0.1c's july-train choice [C §1, §9; VAR §2] |
| D2 | **Keep the on-chain Hedge** at β = 0.012 (= 1/81), α = 0, per market, although it does not reweight | Research: "the Hedge does not learn; keep it or ship a plain average?" Pitch: "Hedge decides whose forecast it is; the network keeps the weight it earns" | The user's decision requires an on-chain Hedge learner, and β = 0.012 is the train-only choice. The reweighting variant β = 30 was worse on july-train (L90 1.015 against 0.968 × CPg [C §3]) and goes winner-take-all [C §6]; it stays information only. The research wins on wording: no claim that the Hedge reweights, promotes or "decides". The weights are published every tick (D18) |
| D3 | α > 0 (fixed share) is **not supported**: `setEnsParams` reverts on α ≠ 0 | Pitch: "a fixed share keeps every learner above a floor, so it can earn its weight back". Arch: a linear representation for α > 0 | α = 0 is the july-train choice, a natural bound [C §1]. This removes ≈ 300 B and a test surface [A §0.3]. With α = 0 the log-weights floor at e^−128, never 0 [A §3.2], but at β = 0.012 nothing moves, so "can earn it back" is not claimed |
| D4 | Not built: pooled Hedge, the expert floors at u, `keepF8`, the CAL e-process, NI with a margin > 0, the configurable coverage window (G2, 8–16 blocks) | Arch built them as config options | None was chosen by the train-only rule [C §7]. Each is unvalidated configuration surface. The arch's growing-window G2 differs from what research ran, which waited for all 16 blocks [A §3.4.1] |
| D5 | Three hops: A commit, B score + Hedge + tier + publish, C learn; per-hop gate stays ≤ 300k | Pitch: "raise the hop budget or add a fourth hop" | Measured: every hop ≤ 287k on the prototype [A §0.2]. A fourth hop costs one more 100k-base reaction per publish tick [A §2.1] |
| D6 | **CALIBRATED = G1, including the loss floor** (mean reference loss ≥ 0.0005 per label over the window, reference CP1). Window fixed at 8 blocks; ratio test removed | Arch deletes the loss floor (`lossMinQ24`) | Research's G1 includes it (`evidence.py` `GateCfg.loss_min = 0.0005`, reference CPg [VAR §5]). Every gate number in [C §7] was computed with it, and v1.1 already computes it |
| D7 | EARNED = scaled-Δ e-process of ENS against CP1, open at E ≥ 10, close below 5 | Research: an N1-only check would have picked non-inferiority, a choice stated after seeing data | The pre-declared rule was applied as written [C §7c], so it stands. Consequence: PREPOSITION stays effectively shut (it opens on KelpDAO only after the crunch) |
| D8 | SKILL badge removed | none (all three agree) | An E ≥ 20 badge would read as a skill claim |
| D9 | **DECIDE-5 fix, option "b-cov":** H = 8, G1 and TAPE-TEST kind 3; warm start; the july-train **coverage** board is carried; the **e-process lanes are reset** to E = 1 by `initState`, always | Research's (b) also carried the july-train e-process wealth. The PREREG rule says "E restarts at 1 for each kind". Pitch: "option A (start earlier) as backup" | (b) was chosen by the pre-declared train-only rule [C §7b]. July is the tuning set, so e-process wealth earned there is in-sample, not evidence. Resetting it is conservative and changes no CALIBRATED number, because CALIBRATED does not read the e-process. EARNED on KelpDAO becomes research's fresh-start value (tick 775, after the crunch) [C §7c]. No vault arm changes: B-PRE = B on KelpDAO [C §8]. Option A (a new, earlier tape) is rejected: new tapes and hashes, no need. There is no contingency tuning (§5.4) |
| D10 | **Warm start = the identical bytecode run in Foundry over july-train** (`make warmstart`), installed by `initState` with a committed hash. The on-chain July warm-up is removed | Arch: the FR-level TypeScript twin computes `InitState`. Pitch: a Foundry warm-up | Foundry gives bit-exactness by construction, with no dependency on the twin, and sooner. It saves ≈ 420 lREACT [OPS §4]. The twin must later reproduce the same `stateHash` before any "recomputed locally" claim (D23, §10) |
| D11 | **Reservoir seed = research's provisional seed** keccak256("foresight/research/provisional-seed-v1") = `0x5718ce975eefc2bef2e5aa53df6077f3b8420f6d454bc8fed0a371d97c215435` | Spec v1.1 §3.1: an unpredictable Lasna seed block (R8) | Every S0.1, S0.1b and S0.1c number used this seed, so research numbers apply to the deployed reservoir. It is the hash of a fixed string set before any result. S0.1 reported 24 other seeds with the same verdicts, and this seed is "one of the less favourable on KelpDAO" [S01 §3.8]. It also removes the reveal → regenerate → rerun step from the critical path. Disclosed. **The user may override:** a Lasna seed block costs about ½ day plus an information-only rerun of `research/ensemble/evaluate.py` at the new seed |
| D12 | FR-BASE (arm D): the same `TierParams` and gate in every mode; the BASELINE-as-EARNED override is deleted. D's predictor = **CPg with the Aave hand rule disabled** | Arch's open question: CPg or CP\* for D? v1.1's D was CP\* + hand rule | This is research's D [C §8, VAR §6], the "tuned rule" in every claim. The hand rule is not part of S0.1c and is disabled: `handAQ24` = 2.0, never reached |
| D13 | D's strategy floor = **B's (1500 bps)**, with the same ForesightStrategy parameters | S0.1c's pre-declared D floor came from closest idle and was degenerate (0.01) [ADD] | Same TRIM rule, different forecaster. Decided after seeing D@0.15 out of sample (165 against B's 225 stuck-minutes at 1×) [C §8]. It is conservative: it makes B's comparator stronger. Disclosed |
| D14 | **Arm E** = a FR instance in the new **TRIGGER** mode: BASELINE commit (CPg), no gate, a material Δq ≥ 2 pp → ack → poke. Its vault runs the team Equalize directly | Pitch: "arm E = a second BASELINE instance", but v1.2 gates BASELINE (D12) | E isolates "reactivity alone" [C §8]. The lab has four clone triplets (`TapeDriver` `N_TRIPLETS = 4`), so `src/lab` is unchanged: E runs in Foundry in a second `make reproduce` configuration (slot 1 = E instead of C2). S0.1c's twin E (a poke on any ≥ 10% flow event) is reported as run. A chain-faithful twin E is added as information (build plan P6) |
| D15 | **The pitch's D9 lead is reworded by the research.** Lead with the blind spot as a measured fact and with the finding that closing it naively does not help. Never claim the trigger or the forecast protects depositors better than the team bot, a static floor or the tuned rule | Pitch §2.2: "a supply run … is invisible to it … Foresight … pokes the team's own scheduler" as the benefit | Research: E against A, bank-clean 1×: +199 [−76, +501] stuck-minutes (worse in the point estimate). B beats neither E, D nor C2 by the winner rule. A static floor wins: C2 47 against B 225 [C §8]. The research wins (§11) |
| D16 | Pitch numbers for the network are replaced by S0.1c's numbers at the shipped configuration | Pitch K9 "4–13% worse", K10 "≈ 30% better than frozen" (v1/v2 configurations) | The shipped network: ESN/CPg CIs all include 1; ESN/ESN-FRZ 0.797 on bank-clean [C §3, §4]. Older configurations are cited only as such |
| D17 | S2 ("recurrence helps"): reportable with a leakage disclosure, not in the pitch headline; BANK-FORWARD confirms | Pitch: "do not claim recurrence helps (1.17–1.19)". S0.1c: ESN beats LIN on every set | The S0.1c grids were designed knowing earlier bank results [VAR preamble], so this is not a clean confirmation |
| D18 | `Committed` (per tick) replaces `Forecast` + `contrib`. `EnsembleStep(tick, hx[])` is emitted in hop B on every scored tick. The network's marginal effect is computed off chain | none (arch recommends, pitch S3) | +2.7k gas (E) in hop B, which has ≥ 27k headroom [A §3.2]. It makes "on probation" a published number |
| D19 | The pitch's "lock veto" (cut allocations into markets with q90 ≥ 0.99) is **not built** | Pitch §1.4 S2 | No evidence; it changes `src/vault` and needs a re-fuzz; the sketch shows the forecast adds nothing over a tuned rule or a static floor [C §8]. A future study, july-train first |
| D20 | **FR-MAIN deploys v1.2 only**; no v1.1 shadow on mainnet | Pitch A2: "deploy whatever is green at Dec 3 12:00 UTC, v1.1 if needed" | One model, one record, one REACT spend. FR-MAIN steers nothing, so a later start loses live hours, not claims. A v1.1 shadow would publish the network alone, against the ensemble pitch. "Live through judging" replaces "72 h before the deadline" |
| D21 | **Mini = KelpDAO ticks 250–370 at 1× (17:35–20:16 UTC), kind DEMO**, from the Foundry-computed state at tick 250 (model + coverage board); vaults A and B | Pitch A3: ticks 0–260 at 10×, then 1× | About 121 ticks instead of 370, with no 10× disclosure. The gate state at 17:35 equals the official run's by construction (except the reservoir and EWMA restart). DEMO is never used for claims |
| D22 | S0.3 (mainnet path probe) is folded into the FR-MAIN deployment | none (pitch agrees) | Saves a separate REACT spend; FR-MAIN's first hour is the probe (build plan O5) |
| D23 | The FR-level TypeScript twin (R12) is built, off the critical path | Arch: the twin is the warm-start source | Deployment needs Foundry (D10). The twin closes R12 and unlocks "bit-exact FR twin" wording only when its traces pass (§10) |
| D24 | Chain mixing semantics are normative: committed **clamped** Q15 experts, Q15 cached weights, Q24-rounded parameters | Research mixes unclamped float experts [A §3.2] | The chain cannot carry unclamped lanes. A parity rerun (HALLA, clamped and Q24-rounded) on july-train and the holdout is reported. Tolerance ±0.5% L90; a miss is reported, never re-tuned (build plan P6) |
| D25 | Two "large flow" strata are reported, each labelled: research's (drain ≥ 25% of free liquidity at any of ticks k−3..k) and the chain's (drain ≥ 10% in the commit tick) | Definitions differ ([VAR §3] against [S11 §4.3]) | Both are descriptive (P2-S) |
| D26 | The lab's RRs keep watching clone Borrow/Repay/Liquidate, as v1.1 deploys them | Pitch: the team ships `watchMarkets: []`, so the lab understates the gap | A better-informed team bot is the conservative comparator. Disclosed. The twin study W0 measures both (PREREG C9) |
| D27 | Theta word repacked (7 × int24 θ); the big-flow counters leave storage | none | [A §2.4]; the chain's stratum bit stays in the committed word, so P2-S can be computed from `Scored` |
| D28 | `KIND_TAPE_TEST = 3` (`N_KINDS = 4`) | none | [A §3.5 e2]; the vault side does not read the kind |
| D29 | **Config freeze.** Every value in §3–§6 is fixed now. None may change after any v1.2 run touches KelpDAO; a change after that is a disclosed deviation | none | KelpDAO is the showcase tape. The PREREG hash is recorded in git before the first full-day v1.2 KelpDAO run in Foundry |
| D30 | `initState` emits a `modelHash` over (W, F, V, θ, Hedge, freezeBias). PreRegistry commits it | new [DC] | Proves FR-LAB and FR-MAIN installed the same committed model, even though their full state hashes differ (mirrors, board) |
| D31 | New view `exportState()` returns the instance's state as an `InitState` | new [DC] | The warm-start dump becomes trivial, and anyone can check an installed state with `eth_call` |

---

## 3. The forecaster

### 3.1 Inputs and features

The event path (`Mirror`), the self-influence guard, the reservoir step per exogenous event and per tick, the
tick close and `uHist` are unchanged from v1.1 [S11 §4.1, §5.2].

**Features.** The brain sees the core lanes only. The tick computes f1–f5 and f9 as in v1.1, with the v2 definitions
(f5 per event over the supply before it; Aave merged in (block, logIndex) order) [RV R13, R14]. f6, f7 and f10 are no
longer computed. f8 is still computed by `Mirror`, but it feeds only the big-flow stratum bit. The brain input is
`w2 & FEAT_MASK` (§7.2). Weights on the zero lanes stay at their initial value 0, because NLMS moves only along
non-zero inputs [A §2.3].

**Centre and scale.** Take `features.centreQ24` and `features.invScaleQ24` from `research/results/v2/config.json`.
- They are `round(c·2^24)` and `round(2^24/s)` of the `scaler` block of `research/ensemble/train_choice.json`; a test
  asserts the equality.
- Against v1.1's defaults only f5 and f6 change. f1's constants are identical.
- Lanes 5, 6, 7 and 9 get centre 0 and inverse scale 0. The tick does not compute them; this is a guard.

**Initial weights.** Persistence + 0.02, unchanged: w[f1] = s1/4, bias = (c1 + 2)/4 + 0.02. f1's v2 constants equal
v1's, so `w0`, `v0` and weightsHash `0x1e42f5da…2007` are unchanged [PR §2].

### 3.2 Configuration (all chosen on july-train only)

| Parameter | Value | On chain (Q24 unless noted) | Train-only basis | Source |
|---|---|---|---|---|
| H | 8 ticks (640 s at 80 s) | `ModelParams.H = 8` | S0.1 rule on the v2 twin: H 8/12/16 tie on recall (0.25); H = 8 has the fewest false-alarm hours (0.84/market-day) | [C §9], [V2] |
| Leak shift s | 1 | `leakShift = 1` | tie at H = 8 (s = 1: 29.291, s = 2: 29.308) goes to 1 | [C §9] |
| Head η | 0.000625 | `etaQ24 = 10,486` | interior after one grid extension | [C §1, §9] |
| LIN η | 0.000625 | `linEtaQ24 = 10,486` | same | [C §1, §9] |
| ESN, LIN, FRZ ACI γ | 6.25e-5 | `gammaModelQ24 = gammaLinQ24 = gammaFrzQ24 = 1,049` | interior after one extension; FRZ uses ESN's γ ("theta live") | [C §1, §9], [VAR §1] |
| CP1 = CPg γ, θ0 | 2.5e-4, 0 | `gammaCpQ24 = 4,194` | interior over 10 values × 3 θ0 (θ0 grid fixed) | [C §1] |
| CP2 γ | 5e-4 | `EnsParams.gammaCp2Q24 = 8,389` | ratio r = 2 (natural lower bound), chosen jointly with HCP | [C §1] |
| CP3 γ (= CP\*) | 1e-3 | `EnsParams.gammaCp3Q24 = 16,777` | r² × CPg | [C §1] |
| Hedge β | 0.012345679 (= 1/81) | `EnsParams.betaQ24 = 207,126` | interior after three extensions; L90 flat within 0.0006 for β ≤ 0.33 | [C §1], `train_choice.json` |
| Hedge α | 0 | `EnsParams.alphaQ24 = 0` (validated = 0) | natural bound | [C §1] |
| Ensemble ACI γ_E | 7.8125e-6 | `EnsParams.gammaEnsQ24 = 131` (= 7.808e-6 after rounding) | tuned jointly with β | [C §1, §9] |
| Hedge scope | per market | — | VARIANTS fixed | [VAR §2] |
| θ clamp, ACI target | [−0.2, 0.3], miss target 0.1 | unchanged | spec | [S11 §4.3] |
| Head bias | frozen after warm-up | `F_FREEZE_BIAS` via `InitState.freezeBias = true` | spec, research protocol | [VAR §1] |
| Hand rule (BASELINE, TRIGGER) | disabled | `handAQ24 = 33,554,432` (2.0), `handBQ24 = 0` | D12 | [DC] |

The Q24 values round half to even. The FR-level twin and any parity rerun use the Q24 values, not the decimal ones.

### 3.3 Experts (per market m, committed at tick T with the state before tick T's updates)

| Expert | Committed value (clamped to [0, 1], uint16 Q15) | Own ACI |
|---|---|---|
| CP1 (CPg) | u_T + θ_CP1 | γ_CP |
| CP2 | u_T + θ_CP2 | γ_CP2 |
| CP3 (CP\*) | u_T + θ_CP3 | γ_CP3 |
| ESN | head(z_T) + θ_ESN, with z = [x(32); f_core; 1] | γ_model |
| LIN | lin([f_core; 1]) + θ_LIN | γ_LIN |
| FRZ (not in the Hedge) | head_F(z_T) + θ_FRZ, F = the end-of-warm-up W | γ_FRZ |

**ACI**, the v1.1 `aci`, unchanged: θ ← clamp(θ + γ·(1{y > q\*} − 0.1), −0.2, 0.3). It runs in Q24 with one
half-to-even rounding, and clamp hits are counted.

### 3.4 Hedge (per market; the research's `HedgeBook` in integers)

**State.** The `hx` word (§7.4) holds:
- the log-weights v_i (int32 Q24, normalised so that max_i v_i = 0) over [CP1, CP2, CP3, ESN, LIN];
- the cached mixing weights m_i (uint16 Q15).

The initial value is v_i = 0, m_i = 32,768 (uniform).

**Update** (hop B, once per valid label of market m; this is the twin's reference [A §3.2]):

```
L_i  = loss10(y, q*_i)                               // 10·ρ in Q15 units, an exact integer
x_i  = udivHE(betaQ24 · (L_i − min_j L_j), 327,680)  // β·(ρ_i − ρ_min) in Q24; 327,680 = 10·2^15
a_i  = v_i − x_i;   M = max_i a_i
v_i' = max(a_i − M, INT32_MIN)                       // the max lane is exactly 0; floor e^−128
m_i' = rshift_halfEven(expNegQ24(−v_i'), 9)          // Q15; the max lane is exactly 32,768
```

- `loss10(y, q)` is v1.1's: 9(y − q) if y ≥ q, else (q − y), in Q15.
- `udivHE` is unsigned division, rounding half to even.
- **`expNegQ24(x)`**, for x ≥ 0 in Q24, returns e^{−x} in Q24:
  - x ≥ 17·2^24 returns 0;
  - otherwise let k = ⌊x / LN2⌋ with LN2 = 11,629,080, and r = (x − k·LN2) ≪ 24 (Q48);
  - run Horner from n = 10 down to 1: t ← 2^48 − ⌊⌊r·t / 2^48⌋ / n⌋, starting from t = 2^48;
  - return `rshift_halfEven(t, 24 + k)`.
  - The truncation error is below 2^−31 [A §3.2].
- Weights move **only** on matured labels, H ticks after the commitment. Ordering matches research's `hedge_run`: mix
  with the current book, then update with the label k − H [A §2.1].

### 3.5 Ensemble mix and ensemble ACI (the published q90)

**Mix** (hop A, `_commit`; no `exp` in hop A). The inputs are the committed, clamped Q15 expert values (the same values
hop B scores) and the cached weights from hop B(T−1):

```
num   = (m0·qCP1 + m1·qCP2 + m2·qCP3 + m3·qESN + m4·qLIN) ≪ 9   // Q39
den   = m0 + m1 + m2 + m3 + m4                                   // ≥ 32,768
q*_ENS = q15Clamped(udivHE(num, den) + θ_ENS)                    // → lane 192 (published)
```

**Ensemble ACI.** θ_ENS ← clamp(θ_ENS + γ_E·(1{y > q\*_ENS} − 0.1), −0.2, 0.3).
- At γ_E = 131 (Q24) a label moves θ_ENS by +118 Q24 ulps on a miss and −13 on a cover [A §3.3].
- Its purpose is to fix the mix's over-coverage: 0.938 → 0.905 on the holdout [C §5].
- It costs 0.6–1.4% L90 outside the holdout [C §4].

**Cached weights.** The 15-bit cache moves q\*_ENS by at most about 1 Q15 ulp against exact weights [A §3.2].

**Model tag.** The publish's `modelTag` is the cached `wHash = keccak256(abi.encode(W))`. It is written by
`initialize`, `initState`, hop C and `freezeTwin`. `weightsHash()` is unchanged [A §3.3].

### 3.6 FROZEN (P1's control)

- **On chain:** FRZ is the network's frozen copy. F = W at the end of the warm-up, and θ_FRZ = θ_ESN at the freeze
  (R10), then live. It is scored, not mixed.
- **Off chain:** the ensemble's frozen copy, HALLA-FRZ, is computed from on-chain events:
  - the frozen Hedge weights come from the committed `InitState`;
  - LIN-FRZ = V_frozen·[f; 1], with f read from the committed word, plus its own live ACI;
  - the build plan's P6 owns this computation (PREREG C1).

### 3.7 Order inside a tick (test, then train; three hops)

1. **Hop A(T).**
   - Close the tick, step the reservoir, compute the core features.
   - Commit CP1, CP2, CP3, ESN, LIN and ENS (the mix uses `hx` after B(T−1); W, V after C(T−1)).
   - Write ring slot T, emit `Committed`, emit `TickContinue(T, 1, 0)`.
2. **Hop B(T).**
   - Mature the commitments of T − H; y = max `uHist` over T−H+1..T.
   - FROZEN predicts on `w2 & FEAT_MASK`.
   - Score 7 predictors and run 7 ACI updates.
   - Run the Hedge update and refresh the cache; update the counters and the block sums.
   - Run the e-process, then `evaluate` (tier).
   - Make the publish decision on ring[T] and the tier after scoring, and publish when due.
   - Emit `EnsembleStep`, then `TickContinue(T, 2, yPacked)` if any label was valid (MODEL).
3. **Hop C(T).** Run the NLMS updates of W and V on the matured labels (`brain.update`, `updateLin`, freeze-bias bit),
   refresh `wHash`, emit `TrainStep`.

`test_split_isEquivalentToOneHop` stays the guard: the one-hop path runs the same sequence in one reaction.

### 3.8 What was not chosen (information only; not built)

| Item | Status | Source |
|---|---|---|
| HALL (no ensemble ACI), HCP (CP-only Hedge, β 30) | twin comparators only | [C §1, §4] |
| HALLA-b30 (β 30, γ_E 2.5e-4) | information only; winner-take-all per market | [ADD], [C §6] |
| G0, G2, G3, G4 gates | twin comparators only | [C §7a] |
| Calibration (i) and non-inferiority (ii) e-processes | failed the pre-declared N2 check | [C §7c] |

---

## 4. Tiers

### 4.1 Per mode

| Mode | Commits | Scores and ACI | Gate (`evaluate`) | `_material` (poke trigger) | Publish flags |
|---|---|---|---|---|---|
| MODEL (FR-LAB, FR-MAIN) | all experts + ENS | yes | yes | only while tier ≥ CALIBRATED | tier-based (v1.1) |
| BASELINE (FR-BASE, arm D) | CP1 (+ hand rule, disabled) in lanes 192 and 208 | yes | **yes (new)** | **only while tier ≥ CALIBRATED (new)** | tier-based |
| TRIGGER (FR-E, arm E; new, `MODE_TRIGGER = 2`) | as BASELINE | yes | **no** (tier stays CLOSED) | Δq ≥ 2 pp regardless of the tier | gateOpen = 0 always |

A CLOSED MODEL or BASELINE instance never pokes. Its vault runs the team's plan, schedule included. A test pins zero
`RRPoked` while CLOSED [P K3b].

### 4.2 CALIBRATED (TRIM) = research's G1

At every scored tick, on the scoreboard of the current kind:

```
integrity = T ≥ holdUntil  &&  nDropped·10⁴ ≤ dropMaxBps·(nLabels + nDropped)            // unchanged
evidence  = blocksDone ≥ 8  &&  nLabels ≥ minLabelsPerH·H  &&  B_LOSS_OK                   // loss floor kept (D6)
B_LOSS_OK = (window loss of block-sum lane 1 = CP1) / (window labels) ≥ lossMin            // set at block close
window    = the last 8 completed blocks of 64 labels (512 labels), pooled over markets      // unchanged
coverage  = window covered / window labels, of the PUBLISHED predictor (ENS; D: CP1)
CALIBRATED ⇐ integrity && evidence && (tier == CLOSED ? coverage ∈ [covOpenLo, covOpenHi]
                                                      : coverage ∈ [covCloseLo, covCloseHi])
reasons: INTEGRITY, NO_EVIDENCE, MISCALIBRATED   (INFERIOR retired; the code stays reserved)
```

The ratio L_pub/L_ref is still computed by `windowStats`. It is reported in `TierChanged` and `tierView`, and it
plays no part in the gate.

### 4.3 EARNED (PREPOSITION) = scaled Δ against CP1

At every scored tick T (MODEL and BASELINE) with valid markets k:

```
num = Σ_k (L_CP1,k − L_pub,k)              // 10ρ-Q15 units
den = Σ_k 9·|q_CP1,k − q_pub,k|            // Q15; the 0.9-Lipschitz bound of pinball loss, fixed at commit
d   = num / den ∈ [−1, 1];  den = 0 → no bet
lane j = T mod H:  E_j ← E_j·(1 + λ_j·d),  λ_j ∈ [0, ½] by v1.1's online Newton step on lane j's past
EARNED ⇐ CALIBRATED && min_{j<H} ln E_j ≥ eOpen (ln 10);  back to CALIBRATED when min_j ln E_j < eClose (ln 5)
```

- This is research's (iii), `evidence.x_scaled` + `lanes` [C §7c]; arch NI with margin 0 [A §3.4.2].
- v1.1's `ln1pQ24`, the shadow word (int16 ⌊ln E·2^10⌋ per lane) and the lane packing are unchanged.
- For D the published predictor *is* CP1, so `den = 0` at every tick and D never becomes EARNED. D is TRIM-only, as in
  research's D [C §8].
- **Validity.** Under H0 ("the published predictor is not better than CP1 in conditional expected pinball loss") each
  lane is a test supermartingale. So P(∃t: min_j E_j ≥ 10) ≤ 0.10 per instance and kind (Ville) [S11 §4.4].
  - Research's N2 failures do not test this bound [C §7c].

### 4.4 Thresholds (`TierParams` v1.2; identical for FR-LAB, FR-BASE, FR-E and FR-MAIN)

| Field | Value | Q24 / raw | Source |
|---|---|---|---|
| `eOpenQ24` | ln 10 | 38,630,968 | [S11 §4.3] |
| `eCloseQ24` | ln 5 | 27,001,888 | [S11 §4.3] |
| `dropMaxBps` | 10% | 1000 | [S11 §4.3] |
| `holdTicks` | 32 | 32 | v1.1 default |
| `minLabelsPerH` | 100 | 100 (800 labels at H = 8) | G1 [VAR §5] |
| `lossMinQ24` | 0.0005 per label | 8,389 | G1 [VAR §5], D6 |
| `covOpenLoQ24`, `covOpenHiQ24` | 0.86, 0.94 | 14,428,406, 15,770,583 | G1 |
| `covCloseLoQ24`, `covCloseHiQ24` | 0.83, 0.97 | 13,925,089, 16,273,900 | G1 |
| `driftTolQ24` | 1e-5 in u | 168 | v1.1 |
| `maxTickGapSecs` | 0 (off) | 0 | v1.1 |

Removed fields: `eSkillQ24`, `ratioOpenQ24`, `ratioCloseQ24`.

### 4.5 What the gate is, and what it is not

- **It is a license, not evidence of skill.** Every ACI-wrapped predictor is calibrated [C §5], [RV R16].
- **It is a weak test.** Window coverage over 512 labels has p5–p95 of 0.80–0.98 [C §7a, A §6 row 9].
- **It flaps.** G1 switches 4–8 times a day on every set; with option (b) KelpDAO sees 8.0 switches a day and is open
  38% of ticks [C §7a]. Every tier change publishes, and a downgrade publishes windDown. The RR's own min gap
  throttles runs.
- Downgrade and windDown semantics are unchanged [S11 §4.3].

---

## 5. DECIDE-5: authority in time for the crunch

### 5.1 Arithmetic at H = 8 (three markets, KelpDAO tape)

- **The tape clock.** Tick n falls at 12:02:22 UTC + 80n s.
- **The crunch.** Aave reaches 99% at 19:45:23, inside tick 347. L and M2 lock at ticks 358 and 367 [S11 §2],
  [P App. B].
- **A fresh board** holds 3(T − H) labels at tick T [A §3.5].

| Condition on a fresh board | First possible tick | UTC |
|---|---|---|
| 8 blocks (512 labels) | 179 | 16:01:02 |
| 100·H = 800 labels (G1) | 275 | 18:09:02 |
| v1.1 at H = 12 (1,200 labels) | 412 | 21:11 |

### 5.2 The fix (D9, D10)

1. **TAPE-TEST kind** `KIND_TAPE_TEST = 3`.
   - FR-LAB, FR-BASE and FR-E run KelpDAO under kind 3.
   - The july-train board is never mixed into another kind except by the explicit snapshot below.
2. **Warm start (Foundry).** `make warmstart` replays july-train through the **identical bytecode** (same brain library
   and seed, §2 D11) with the v1.2 configuration, from the persistence init. It writes one `InitState` JSON per
   instance, plus `stateHash` and `modelHash`:
   - **FR-LAB:** W, F (= W at the end of july-train), V, the 7 θ per market, Hedge log-weights, `freezeBias = true`,
     and the coverage board.
   - **FR-BASE:** θ_CP1 per market and its own coverage board (CPg's).
   - **FR-E:** θ_CP1 per market; no board.
   - **FR-MAIN:** FR-LAB's model part; tsa/tba from an archive read at block b0; no board.
3. **Carried coverage board ("b-cov").** `initState` with `hasBoard` writes the board header, window and blocks into
   `boards[core.kind]`, normalised:
   - `lastGapTick` = 0;
   - `holdUntil` = the remaining hold (≤ `holdTicks`), re-anchored at the init tick (R9);
   - `tier` = min(snapshot tier, CALIBRATED);
   - and, **unconditionally**, every e-process lane and the shadow word are set to their initial values (E = 1), with
     `eMinQ10 = 0`.

   The kind stays TAPE-TEST, so every publish carries kind 3, and PREREG discloses "TAPE-TEST board = july-train
   coverage board + KelpDAO labels; e-process from E = 1".
4. **Order.** `setKind(3, true)` → `initState(expectedHash, st)` → `lockConfig()`. A `setKind` after `initState` erases
   the snapshot (a test pins this).

### 5.3 Expected timing (float twin, twin indexing; on chain possibly one tick later [C §10])

| Instance (board) | First CALIBRATED | Open at 347, 358, 367 | E ≥ 10 first reached (EARNED also needs CALIBRATED then) |
|---|---|---|---|
| FR-LAB, b-cov (= research (b) for CALIBRATED) | tick 77 (13:45 UTC) | yes (open 100% of 347–367) | tick 775 (05:16 UTC next day; research (a), because the e-process starts at 1) |
| FR-BASE, b-cov | tick 141 (15:10 UTC) | yes (100%) | never (den = 0) |
| Reference: a fresh board, S_train model (research (a)) | tick 327 for B and D | yes | B: 775 |

Sources: [C §7b, §7c]; `results.json kelp_crunch_gate` (`kelp_b|G1|B`: 77, `kelp_b|G1|D`: 141, both
`share_open_347_367 = 1.0`).

### 5.4 Requirement and confirmation

- **R-GATE.** In the first full-day v1.2 Foundry run (`make reproduce`, after the PREREG freeze, D29), FR-LAB's tier is
  CALIBRATED at ticks 347, 358 and 367. `Reproduce.t.sol` prints the first-open tick and the tier at those ticks for B
  and D.
- **If R-GATE fails, nothing is tuned.** The result is reported, and the pitch uses claim K12's fallback wording
  (§11). Research's numbers are float. The fixed-point run is the reference for every on-chain statement [A §7].

### 5.5 Mini and DEMO (D21)

- **State.** `make mini-state` runs the warm start, then KelpDAO ticks 0–249 under kind 3, and exports FR-LAB's state
  at the end of tick 249 (model and coverage board).
- **Run.** The Mini installs that state under kind DEMO and replays ticks 250–370 at 1×.
  - The reservoir, EWMAs and ring restart at tick 250 (tape-change semantics).
  - About 40 ticks pass before the onset at 19:00 UTC.
- **Claims.** None. Captions read "DEMO: state at 17:35 UTC computed by the identical bytecode in Foundry, hash
  committed".

### 5.6 FR-MAIN

- **Start state.** MAIN_FORWARD kind, a fresh board, and FR-LAB's committed model (`modelHash` equal).
- **Gate.** FR-MAIN steers nothing. On calm markets the loss floor may hold it at NO_EVIDENCE, which is correct
  behaviour [S11 App. A].

---

## 6. FR-BASE gate parity and TRIGGER mode

**v1.1 gaps:**
- `_afterTick` and `_publishHop` published BASELINE as EARNED;
- `score()` ran the e-process and `evaluate` only in MODEL;
- `_material` skipped the gate in BASELINE [A §3.6].

**v1.2 changes:**

| Code point | Change |
|---|---|
| `ForesightScore.score` | e-process and `evaluate` run in MODEL and BASELINE on the published lane 192. TRIGGER skips both (tier stays CLOSED) |
| `ForesightTick._scored` | `c.tier` follows the board in MODEL and BASELINE |
| `ForesightTick._material` | `tier == CLOSED → no delta` in MODEL and BASELINE. TRIGGER: the delta test (\|Δq90\| ≥ 2 pp against the last publish) ignores the tier |
| `ForesightReactive._afterTick` / `_publish` | `tr = c.tier` in every mode; the `baseline ? TIER_EARNED : tr` branch is deleted. CLOSED publishes the 30-tick status with gateOpen = 0 |
| Deployment | FR-LAB, FR-BASE and FR-E get the same `TierParams` (equal `tierParamsHash` in `ConfigLocked`, asserted by the e2e test) and the same TAPE-TEST kind |

**A TRIGGER delta publish** sets `P_DELTA` and `P_MATERIAL` although the tier is CLOSED. It carries gateOpen = 0,
and its Stored ack runs the v1.1 poke check. TRIGGER status heartbeats stay non-material and never poke.

**Arm E's vault** is registered on the team Equalize, not on ForesightStrategy. Its publishes are inert for the
vault, and only FR-E's ack-gated poke differs from arm A. The poke is unchanged from v1.1 [S11 §5.4]: it is made only
when RR-E is idle and its min gap has elapsed.

---

## 7. On-chain interface (the contract between implementers)

Everything here is a fresh-deployment layout. FR is not upgradeable, so no migration is needed.

### 7.1 Hops and the Core word

| Bit / constant | v1.1 | v1.2 |
|---|---|---|
| `flags` bit 5 `F_MATERIAL` | set by hop A | split mode: decided in hop B on ring[T] after scoring; one-hop: unchanged |
| `flags` bit 6 | `F_PUB_DUE` | **`F_LEARN_DUE`**: hop B handed tick `pendingB` to hop C |
| `flags` bit 7 | `F_TIER_PENDING` | reserved (free) |
| `pendingB` | tick whose hop B is due | tick whose hop B (`!F_LEARN_DUE`) or hop C (`F_LEARN_DUE`) is due |
| Hop codes | B = 1, PUBLISH 2/3/4 | `HOP_B = 1`, `HOP_LEARN = 2`; `HOP_PUBLISH*` deleted |
| Mode constants | MODEL 0, BASELINE 1 | + `MODE_TRIGGER = 2` |

**Sequencing.**

| Event | Rule |
|---|---|
| Hop A(T) with `pendingB ≠ 0` | If `F_LEARN_DUE`: emit `LearnLost(pendingB)`; W and V keep their values. Otherwise: v1.1's `_dropLostHop` (`LabelDropped(HOP_LOST)`). Clear both, then run the tick |
| Hop B(T) | Runs iff `pendingB == T && !F_LEARN_DUE`. After scoring: if MODEL and any label is valid, set `F_LEARN_DUE` and emit `TickContinue(T, HOP_LEARN, yPacked)`; else `pendingB = 0`. Then `_afterTick(T, out \| OUT_PREDICTED)` |
| Hop C(T) | Runs iff `pendingB == T && F_LEARN_DUE`. Learn, then clear both. Duplicate and late deliveries are no-ops |

- `yPacked` = y_m (uint16 Q15) at bits 16m, with a valid bit at 240 + m.
- **`TickContinue(uint64 indexed tick, uint8 indexed hop, uint256 arg)`**, topic0
  `0x2bdc423aeed6d55a8f12a627db5bfa1137312ef81a22ac54c46e9c421d474f78` (checked: keccak256 of the signature). The
  route checks `contractAddress == this`. The old topic `0x1f3dc3ee…7176` is unsubscribed and ignored.

### 7.2 Ring word 2 (the commitment)

| Bits | v1.2 content |
|---|---|
| 0..79 | f1..f5 (int16 Q12) |
| 80..95 | q\*_CP2 (uint16 Q15) |
| 96..111 | q\*_CP3 |
| 112..127 | 0 (spare; was f8) |
| 128..143 | f9 (int16 Q12) |
| 144..159 | q\*_ESN (θ_ESN applied) |
| 160..183 | tick |
| 184..191 | strata (bit 184 u ≥ 0.95; bit 185 drain ≥ 10% of free liquidity in the tick) |
| 192..207 | **q\*_pub**: ENS (MODEL); CP1 (BASELINE, TRIGGER) |
| 208..223 | q\*_CP1 |
| 224..239 | q\*_LIN |
| 240..255 | θ_FRZ at commit; q\*_FRZ after maturity |

- `FEAT_MASK = ((1 << 80) − 1) | (0xffff << 128)`.
- Every brain call on a ring word uses `w2 & FEAT_MASK`: FROZEN's predict in hop B, and predict/update/LIN in hop C. A
  test checks that the results equal those on the pure feature word [A §2.3].
- In BASELINE and TRIGGER, lanes 80..159 are 0 except f9.

### 7.3 Theta word (per market; replaces v1.1's four int32 offsets and six counters)

| Bits | Content |
|---|---|
| 0..23 | θ_ESN |
| 24..47 | θ_CP1 |
| 48..71 | θ_LIN |
| 72..95 | θ_FRZ |
| 96..119 | θ_CP2 |
| 120..143 | θ_CP3 |
| 144..167 | θ_ENS |
| 168..191 | n (uint24) |
| 192..215 | cov (uint24) |
| 216..231 | nHi (uint16, saturating) |
| 232..247 | covHi (uint16, saturating) |
| 248..255 | spare |

- All θ are int24 Q24; the range ±0.5 covers the clamp.
- The counters count the **published** predictor.
- The big-flow counters are removed from storage. P2-S computes them from `Scored` (strata bits) [A §2.4].

### 7.4 `hx` word (per market, new `Market.hx` after `Market.th`)

| Bits | Content |
|---|---|
| 0..159 | v_0..v_4: int32 Q24 log-weights over [CP1, CP2, CP3, ESN, LIN], with max = 0 |
| 160..239 | m_0..m_4: uint16 Q15 cached mixing weights (written in hop B, read in hop A) |
| 240..255 | spare |

`Market` becomes 62 slots, and the ring moves to slot offsets +11..+61. A layout test pins every offset, because the
twin's state digest depends on it [A §2.4].

### 7.5 `EnsParams` (new `Layout.ens` word)

```solidity
struct EnsParams {
    uint32 gammaCp2Q24;   // 8,389
    uint32 gammaCp3Q24;   // 16,777
    uint32 gammaEnsQ24;   // 131
    uint32 betaQ24;       // 207,126 (β < 256)
    uint32 alphaQ24;      // must be 0 in v1.2 (D3)
}
```

- Packed into bits 0..159 of `Layout.ens`; the rest is reserved.
- `setEnsParams` validates γ ≤ 2^24, `alphaQ24 == 0` and β < 256·2^24. It is locked by `lockConfig()` and emits
  `EnsParamsSet`.

### 7.6 `TierParams` v1.2

```solidity
struct TierParams {
    int64  eOpenQ24;  int64 eCloseQ24;
    uint16 dropMaxBps; uint16 holdTicks; uint16 minLabelsPerH; uint16 lossMinQ24;
    uint32 covOpenLoQ24; uint32 covOpenHiQ24; uint32 covCloseLoQ24; uint32 covCloseHiQ24;
    uint16 driftTolQ24; uint16 maxTickGapSecs;
}
```

- Validation: band ordering (`covCloseLo ≤ covOpenLo ≤ covOpenHi ≤ covCloseHi`) and `eClose ≤ eOpen`.
- Board bits: `B_COV_OPEN`, `B_COV_STAY` and `B_LOSS_OK` are kept; `B_SKILL` and `B_RATIO_*` are retired (numbers
  reserved).

### 7.7 `InitState` v1.2, `initState`, `exportState`

```solidity
struct BoardSnapshot { uint256 header; uint256 window; uint256[9] blocks; }   // lanes/shadow are never carried
struct InitState {
    uint256[6] w;  uint256[6] f;  uint256[2] v;
    uint128[4] tsa; uint128[4] tba;        // lab: 0 (the init tick reads the truth); FR-MAIN: archive at b0
    int32[7][4] theta;                     // per market [ESN, CP1, LIN, FRZ, CP2, CP3, ENS], each in [−0.2, 0.3]
    uint256[4] hedge;                      // per market: bits 0..159 of hx (max v = 0); the cache is rebuilt on chain
    uint32 aaveUQ24;
    bool freezeBias;
    bool hasBoard;
    BoardSnapshot board;                   // installed into boards[core.kind] per §5.2 (b-cov)
}
```

**`initState(bytes32 expectedHash, InitState st)`** (owner, before `lockConfig`):
1. Checks `keccak256(abi.encode(st)) == expectedHash`, the θ range, and that max v = 0 per active market.
2. Rebuilds the m cache.
3. Sets `wHash` and `stateHash`; sets `F_FREEZE_BIAS` if asked.
4. Applies the board rules of §5.2.
5. Emits `StateInitialized(stateHash, modelHash, weightsHash)`, with
   `modelHash = keccak256(abi.encode(st.w, st.f, st.v, st.theta, st.hedge, st.freezeBias))` (D30).

**`exportState() view returns (InitState)`** (in ForesightViews) returns the current state in this format, with the
current kind's board (D31).

### 7.8 Events and ABI

| v1.1 | v1.2 | Hop |
|---|---|---|
| `Forecast(tick, slot, q90, int64[5] contrib)` × M | **`Committed(uint64 indexed tick, uint256[] committed)`**: ring word 2 of each active slot, in slot order | A |
| `Scored(tick, slot, kind, y, qModel, qCP, qLIN, qFRZ, covered)` | **`Scored(uint64 indexed tick, uint8 indexed slot, uint8 kind, uint64 y, uint256 committed, bool covered)`**: the committed word with q\*_FRZ in lane 240 | B |
| — | **`EnsembleStep(uint64 indexed tick, uint256[] hx)`**: each active slot's hx after the update (MODEL) | B |
| `TickContinue(tick, hop)` | `TickContinue(tick, hop, uint256 arg)` | A, B |
| — | `LearnLost(uint64 indexed tick)` | A |
| `TierChanged(from, to, reason, ratio, coverage, eMin)` | unchanged ABI; ratio is report-only; INFERIOR never emitted | B |
| `StateInitialized(stateHash, weightsHash)` | `StateInitialized(stateHash, modelHash, weightsHash)` | owner |
| `ConfigLocked(tierParamsHash, modelParamsHash, weightsHash)` | `ConfigLocked(tierParamsHash, keccak256(abi.encode(modelParams, ensParams)), stateHash)` | owner |
| — | `EnsParamsSet(EnsParams)` | owner |
| `TierView.skill` | removed | view |
| `ScoreView.loss{Model,Cp,Lin,Frz}Wad` | `loss{Pub,Ref,Esn,Frz}Wad`; block-sum lanes [pub, CP1, ESN, FRZ] | view |
| `SlotView.thetaQ24 int32[4]`, big-flow counters | `thetaQ24 int32[7]`, `hedge int32[5]`, `mix uint16[5]`; big-flow counters removed | view |
| `predictNow(i)` → (model, CP, LIN, FRZ) | → (ENS, CP1, CP2, CP3, ESN, LIN, FRZ), via the same `_commit` math; must equal `Committed` | view |

**The network's marginal effect** at tick T (off chain, D18). Let mix\_{−net} be the same formula over CP1..CP3 only,
renormalised, with the same θ_ENS. The effect is |q\*_ENS − mix\_{−net}| in bp, from `Committed(T)` and the
`EnsembleStep` of tick T−1.

The vault side (`IForecastStore`, `ForecastStore`, `ForesightStrategy`) is unchanged. Only the constant
`KIND_TAPE_TEST = 3` is added.

### 7.9 Owner functions and the lock

- **Locked by `lockConfig()`:** `setTierParams`, `setModelParams`, `setEnsParams`, `initState`.
- **Allowed after the lock**, as in v1.1 [RV R20]: `freezeTwin`, `setKind`, `resetSlots`, `setFlags`, pause, and the
  RR calls.
- New owner functions go to ForesightState or ForesightViews. ForesightReactive has ≈ 1.3k B left [A §0.3].

### 7.10 Library boundary (ForesightScore/Q against the rest)

These signatures let two packages build in parallel (build plan P1/P2):
- `ForesightScore.score(uint256 T, uint256[4] memory w2s, uint256[4] memory info) internal returns (uint256 out)`.
  The signature is unchanged. Inside: losses, 7 ACI, Hedge, counters, blocks, e-process, evaluate, `Scored` and
  `EnsembleStep`.
- `ForesightScore.mixQ15(uint256 hx, uint256 w2, int256 thetaEnsQ24) internal pure returns (uint256 qEnsQ15)`: the
  §3.5 mix. It is used by `_commit` and `predictNow`.
- `ForesightScore.hedgeInit() internal pure returns (uint256 hx)` and
  `ForesightScore.hedgeRebuildCache(uint256 hx) internal pure returns (uint256)`: used by `setSlot` and `initState`.
- `ForesightScore.resetBoard(ScoreBoard storage)` (unchanged) and `resetLanes(ScoreBoard storage)` (new; b-cov).
- `Q.expNegQ24(uint256 xQ24) internal pure returns (uint256)` and
  `Q.udivHE(uint256 n, uint256 d) internal pure returns (uint256)`.

---

## 8. Lab experiment: arms A, E, C2, D, B

| Arm | Vault strategy | Scheduler and trigger | Forecast | Gate | Floor |
|---|---|---|---|---|---|
| A | team Equalize (unmodified) | RR-AC: team triggers (vault flows, watched clone Borrow/Repay/Liquidate, heartbeat) | — | — | — |
| E | team Equalize (unmodified) | RR-E team triggers + FR-E poke (TRIGGER: material Δq_CP1 ≥ 2 pp, ack-gated, RR idle) | FR-E (CPg), not read by the vault | none | — |
| C2 | ForesightStrategy STATIC (q := u_now; PREPOSITION by rule) | RR-AC | — | — | 1100 bps |
| D | ForesightStrategy FORECAST | RR-D team triggers + FR-BASE poke (gated) | FR-BASE: CPg, hand rule off | G1 on its own board; EARNED never (den = 0) | 1500 bps |
| B | ForesightStrategy FORECAST | RR-B team triggers + FR-LAB poke (gated) | FR-LAB: ENS | G1; EARNED by scaled Δ against CPg | 1500 bps |

- **Strategy parameters, B and D:** floor 1500, maxExtra 3000, outflowCap 2000, liqSafety 500 [OPS §4] (D13).
- **C2's floor** is research's july-train idle match (0.11 against B's july-train idle of 2.30%) [C §8,
  `train_choice.json vault_floors`]. No floor is tuned on any test tape.
- **Winner rule** (spec P3, extended) [VAR §6]: X beats Y iff stuck(X) < stuck(Y) and idle(X) ≤ idle(Y) + 0.5 pp
  (time-weighted idle).
- **Externality** is shown next to every verdict, one-sided and net [C §8].

**Venues.**

| Venue | Arms | Status |
|---|---|---|
| Research twin (vault sketch) | A, E (twin), C2, D (0.01), B, B-PRE, D@0.15 | done [C §8]. Re-run with E_chain and D at 0.15 as information (P6) |
| Foundry `make reproduce` (full KelpDAO day, 1×) | run 1: slots {A, C2, D, B}; run 2: slot 1 = **E** instead of C2 | build plan P4. E is compared with run 2's A |
| Mini (Lasna → Base Sepolia, DEMO, ticks 250–370) | A, B | build plan O4 |
| Official on-chain lab (post-deadline, if funded) | A, C2, D, B (v1.1 topology; E needs a fifth triplet, which is v1.3) | build plan O6 |

---

## 9. On-chain budgets

### 9.1 Gas gates (M = 3; asserted in `test/reactive/Gas.t.sol`; prototype values [A §0.2, §9.3])

| Path | Gate | Target | Prototype (H = 8) |
|---|---|---|---|
| Hop A max (lab clock, gate open) | ≤ 300,000 | ≤ 290,000 | 284,481 (M) |
| Hop A after a missing tick | ≤ 300,000 | | 286,680 (M) |
| Hop B, no publish | ≤ 300,000 | ≤ 285,000 | 226,011 (M, with CAL; NI cheaper ≈ −4k E; + `EnsembleStep` +2.7k E) |
| Hop B with publish / opening tick | ≤ 300,000 | ≤ 285,000 | 268,067 (M) + 2.7k (E) |
| Hop B downgrade + windDown | ≤ 300,000 | | 117,886 (M) |
| Hop C / first learning hop | ≤ 300,000 / < 760,000 | | 177,330 / 237,669 (M) |
| Cron100 A / B / C (FR-MAIN) | ≤ 300,000 each | | 248,141 / 242,715 / 170,314 (M) |
| FR-BASE one-hop, gated | ≤ 456,000 | | 226,282 (M) |
| FR-E one-hop (TRIGGER) | ≤ 456,000 | | ≈ 220k (E: BASELINE without `evaluate` and e-process) |
| One-hop MODEL, M = 3 (tests only) | < 760,000 | | 551,923 (M) |
| One-hop MODEL, M = 2 | report (≤ 456,000 if supported) | | ≈ 427k (E; must be measured) |
| ForecastAck + RR poke / plain ack | ≤ 150,000 / ≤ 40,000 | | 96,836 (M) / 27,104 (v1.1) |
| Morpho event / Aave update | ≤ 100,000 / ≤ 40,000 | | unchanged code |

**If hop A passes 290k**, apply the cut order of [A §9.3]:
1. inline f2's log2;
2. stop the `ns`/`pj` work in `Mirror`;
3. drop the below-tolerance `MirrorDrift` event (lab).

**If hop B passes 285k:**
1. consolidate `Scored` per tick;
2. make `EnsembleStep` view-only (D18 then falls back to views).

### 9.2 Sizes (EIP-170, 24,576 B)

| Artifact | v1.1 (M) | v1.2 estimate | Soft gate |
|---|---|---|---|
| ForesightReactive | 23,362 | ≈ 23,250 | ≤ 23,400 |
| ForesightTick (includes ForesightScore) | 18,580 | ≈ 20,000 (≈ 20,900 in [A §0.3], minus the D3/D4 cuts) | ≤ 22,500 |
| ForesightAdmin | 22,468 | ≈ 23,150 | ≤ 23,400 |
| ForesightState | 4,156 | ≈ 6,500 (+ modelHash, b-cov) | ≤ 12,000 |
| ForesightViews | 5,064 | ≈ 7,000 (+ `exportState`) | ≤ 12,000 |
| ForesightBrain | 11,330 | 11,330 (immediates change with the seed, size does not) | — |

### 9.3 Fees (100 gwei × (gas + 100k) per reaction)

| Item | Gas-equivalent | Fee |
|---|---|---|
| Lab tick (A + B + C), no publish | 284.5k + 226.0k + 177.3k + 300k ≈ 988k | ≈ 0.099 lREACT (v1.1 ≈ 0.079; +26% [A §0.2]) |
| Lab tick with a publish | ≈ 1,030k | ≈ 0.103 |
| FR-MAIN tick (Cron100) | 248.1k + 242.7k + 170.3k + 300k ≈ 961k | ≈ 0.096 REACT |
| FR-BASE / FR-E tick (one hop) | ≈ 326k / ≈ 320k | ≈ 0.033 / 0.032 |
| Morpho event / Aave update / ack + poke | 66–74k / 28k / 97k (+100k) | ≈ 0.017 / 0.013 / 0.020 |

### 9.4 Token budgets per step (details and pass criteria: build plan §4)

| Step | Estimate | Basis |
|---|---|---|
| O1 S0.2 nested poke (10 pings) | 1–2 lREACT, < 0.01 Base Sepolia ETH | [P §5.3], [OPS §8] |
| O2 TickContinue-with-data spike | < 1 lREACT | 3 reactions per tick × ~20 ticks at ≈ 0.04 |
| O3 PreRegistry + commits on Lasna | < 1 lREACT | v1.1 contract |
| O4 Mini (121 ticks; FR-LAB, RR-A, RR-B) | FR-LAB ≈ 12 (ticks) + 5–10 (events) + ≈ 1 (acks/pokes); RRs ≈ 2–4; **fund 35 lREACT**; ≈ 0.05 Base Sepolia ETH (budget 0.1) | §9.3; v1.1 Mini: ≈ 5.6 lREACT of events in 56 onset ticks [OPS §7]; frames ≈ 1M gas each [LAB §9] |
| O5 FR-MAIN | ≈ 0.096 × 1,067 ticks/day ≈ 103 + events (≈ 300 Morpho × 0.017 + 874 Aave × 0.013 ≈ 16) ≈ **119 REACT/day**; store-main 0.01 ETH on Base | §9.3; event counts [S11 header] |
| O6 Official lab (A, C2, D, B; post-deadline) | FR-LAB ≈ 1,080 × 0.099 + ≈ 17 ≈ 124; FR-BASE ≈ 52; RRs ≈ 10–15: **≈ 190 lREACT**; ≈ 4B gas on Base Sepolia | §9.3; [ARC §8.3], [LAB §9] |
| Removed: on-chain July warm-up | −≈ 420 lREACT | [OPS §4], D10 |

---

## 10. The FR-level twin (R12)

**Goal.** Given the same reaction log, the twin reproduces every event FR emits and every state word FR stores, bit
for bit. It reuses `twin/brain.ts` for the six brain kernels [A §3.7].

**Files:** `twin/fr.ts`, `twin/frq.ts`, `twin/frVectors.ts`, `twin/frReplay.ts`, `twin/warmStart.ts` (a cross-check
of `make warmstart`, not the source of the hash).

**Scope**, everything between the LogRecord and storage, in v1.2's built configuration only:

| Area | Covered |
|---|---|
| Event path | `Mirror` decode, the mirror, the guard, the accumulators and the event word |
| Hop A | init, resync, EWMAs, core features, step, predict, `_commit` with the mix, strata, ring |
| Hop B | mature, FROZEN on `FEAT_MASK`, loss10, 7 ACI, Hedge, counters, blocks, e-process, evaluate, `_material`, `yPacked` |
| Hop C | NLMS, `wHash` |
| Publish | triggers, payload, timeout and backoff |
| Admin ops that change state | `setSlot`, `resetSlots`, `initState`, `freezeTwin`, `setKind`, `setFlags` |
| Modes | MODEL, BASELINE, TRIGGER |

**Vectors and traces** (100% exact equality; any mismatch fails):
- kernel sets `q`, `ln1p`, `expneg`, `features`, `label`, `hedge`, `commit`, `eprocess`, `evaluate`;
- traces: synthetic fixture, KelpDAO onset slice from the warm start, KelpDAO ticks 150–420, the first 200 july-train
  ticks, and faults (lost hop B or C, a gap tick, drift, a reorg, duplicates, own-adapter flows, Cron clock, BASELINE
  gate, TRIGGER, publish timeout, windDown).
- Replayed in Solidity by `test/reactive/FRDifferential.t.sol` and `FRTrace.t.sol` [A §3.7].

**Trace hash.** keccak over the ordered decoded events. `npx tsx twin/frReplay.ts <tape> --trace-hash` must equal the
hash of the Foundry (or on-chain) events over the same run.

**What it unlocks**, and only then:
- R12 closes;
- "bit-exact FR twin" and "recomputed locally" may be said for exactly the quantities the traces cover;
- `twin/warmStart.ts` must give the same `stateHash` and `modelHash` as `make warmstart`.

Until then the wording is: "state computed by the identical bytecode in Foundry; brain kernels bit-exact with
ReferenceBrain".

---

## 11. Claims policy (binding for README, video, dashboard and PREREG prose)

The research overrides the pitch [P §3] where they disagree (D15, D16). PREREG `docs/PREREG.v1.2.draft.md` holds the
verdict rules; this table holds the wording.

**May be said** (with the numbers and their sources):

| Claim | Wording and numbers |
|---|---|
| The blind spot (fact about the team code) | "The team's allocator never reacts to other lenders leaving its markets (D9); with its shipped config it reacts to the vault's own flows and a 4.8 h heartbeat." [TEAM via P §1.1]. Never "the RR ignores Supply/Withdraw" |
| What Foresight adds mechanically | It watches those withdrawals with a self-influence guard and pokes the team's own scheduler, unmodified, only when it has authority (B, D) or always (E, lab only) |
| What reacting alone did | "In our bank simulation, poking the team's Equalize on supply runs, without a withdrawable floor, did not reduce stuck time (+199 stuck-minutes, 95% CI −76 to +501, bank-clean 1×): Equalize moves the vault's liquidity into the market being drained." [C §8] |
| What protected | "A withdrawable floor is what protected depositors in the sketch, and a static floor did as well as the forecast (C2 47 against B 225 stuck-minutes at 1×)." [C §8] |
| Five on-chain learners | "Five learners train or adapt inside `react()`; an on-chain Hedge learner weights them every tick and the weights are public. At the rate chosen on July data the weights stay near equal: the network's share has been 0.40–0.44 (equal share 0.40)." [C §6] |
| Probation | "By construction its weight follows its losses; so far it has not earned more than an equal vote." |
| Online learning | "The ensemble beats its own frozen copy: −5.7% loss on 687 bank episodes (95% CI −6.6% to −5.0%), −4.5% on KelpDAO; the network alone −20% against its frozen copy (bank-clean)." [C §4]. Add: "much of the gain is re-fitting away from July weights." |
| Calibration | "Coverage 0.903–0.905 on every out-of-sample set; every ACI-wrapped predictor is calibrated, so it is the license to act, not evidence of skill." [C §5] |
| The negative result | "Alone, the network does not beat a well-tuned conformal rule: every 95% CI includes 1 (holdout 0.969 [0.930, 1.009], bank-clean 1.005 [0.993, 1.015], bank-causal 0.978 [0.951, 1.005]). The ensemble is not distinguishable from the tuned rule on the holdout and bank-clean (0.985 [0.968, 1.004], 1.005 [0.998, 1.012]). The S0.1 configuration of the network was 35% worse on bank-clean (1.354)." [C §3] |
| Authority in time | Only after R-GATE passes in Foundry: "On the KelpDAO replay authority opened at HH:MM UTC, before Aave hit 99% at 19:45." Fallback (R-GATE fails, or before it is run): "In the float twin the gate opened at 13:45 UTC (tick 77) with the July coverage window carried (disclosed pooling)." |
| Liquidity per run | "After every run the vault is at least as liquid as the team's bot would have left it from the same state" (32,768 fuzz runs) [P K14]. Never shortened to "never less liquid than the bot" |
| Recurrence | README results section only, with the disclosure: "ESN beat LIN on every set in S0.1c (bank-clean 0.944 [0.932, 0.955]); the configuration was chosen after earlier bank results were known." [C §4] |

**Must not be said, in any form:**
1. That the network or the ensemble beats a tuned rule. KelpDAO-only ratios (HALLA/CPg 0.847, ESN 0.801) are reported
   in the research section only, labelled "one day, a shock where the fast rule CP3 also wins".
2. That the Hedge reweights, selects, promotes or "decides whose forecast it is".
3. That forecasting, or the trigger, protects depositors better than the team bot, a static floor or the tuned rule.
   This holds unless PREREG C8 is met.
4. Anything about EARNED or PREPOSITION as an achievement.
5. "Bit-exact twin" or "recomputed locally" for FR-level quantities before §10 passes.
6. "Solves D9". Say instead: "closes the gap for a vault steered by Foresight, while it has authority; the guard is
   offered upstream".
7. "Independent audit". The verification passes are by separate agents in this repo.
8. "Earlier warning". S3 was not run in S0.1c, and 633 of 701 bank crunches are faster than one RR min gap [S01].

---

## 12. Removed and deferred

| Item | Status | Why |
|---|---|---|
| SKILL badge, ratio test, R_INFERIOR emission | removed | D6, D8 |
| BASELINE-as-EARNED (D's PREPOSITION from tick 1) | removed | D12 |
| v1.1 hop C (`_publishHop`), `F_PUB_DUE`, `F_TIER_PENDING`, `HOP_PUBLISH*`, the defer path | removed | D5 |
| `Forecast` with `contrib[5]`; the "why" bar; the weight heatmap | removed | D18, [P §6] |
| f6, f7, f10 computation; m6/m7 EWMAs; the f10 cross-market loop | removed | DECIDE-1 B |
| Big-flow counters in storage | removed (off chain) | D27 |
| On-chain July warm-up | removed | D10 |
| FR-DEMO instance, daily DEMO replays, the 8-page dashboard | cut | [P §6] |
| The seed-block reveal | replaced by the fixed research seed | D11 (user may override) |
| α > 0, pooled Hedge, expert floors, `keepF8`, CAL and NI-margin e-processes, G2 window | not built | D3, D4 |
| Lock veto | not built | D19 |
| Arm E on chain beyond Foundry (a fifth triplet) | deferred to v1.3 | D14 |
| W0 "blind minutes" (D9 gap, no AI) | research package P6, descriptive | PREREG C9 |
| v1.1 FR-MAIN shadow fallback | not done | D20 |
| Upstream D9 note | drafted by P7; only the user posts it | [P A5] |
