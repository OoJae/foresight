# Foresight v1.2: delta spec over spec v1.1 (the ensemble reframe)

**Status:** for implementation, 2026-12-02; **revised 2026-12-03** after red-team Pass 2 and the S0.1d floor study
(`docs/design/v1.2-redteam-log.md`, Pass 2), and again after phase A (M0 `625f2cc`, P6 early `e6731b6`, P7·R1
`73ed024`; red-team log Pass 3): D38's measured numbers, D42, M0's layout confirmed (§7.11), the seed's gas and size
(§9). **Revised again after phase B** (reactive core `1ba95eb`, P6 `c30907f`, P7 `28bac15`; red-team log Pass 4): D-9's
declared miss and **D43** (wide expert lanes, post hoc, before F1), the measured v1.2 gas and sizes (§9), the
implementation details confirmed in §7.11, the hop-B event order (§3.7). **Revised again after phase C** (`24a4dca`,
`450883b`, `3928b4c`, `5ba911f`, `612bb0c`; red-team log Pass 5): **D44** (the chain scores the store value; q\*_FRZ on
the wide grid; post hoc, before F1), the gas and sizes measured after D44 (§9), the canonical study labels (§11), and a
clarification that a downgrade's windDown never pokes (§4.1). **Revised again in phase E** (after phase D's commits
`0315601`, `9ab6f56`, `d527cae`, `90c97a7`, `8a9a91f`, `16d898e`, `96e4d15`; red-team log Pass 6): the code now
implements §4.1's closed-gate rule (P1), the gas and sizes after that fix (§9), the warm start rerun on the phase E tree
(§5.3), the Mini's window and lock check (D21, §5.5, §5.6), the twin's warm-start reproduction (§10), and two §11
wording rows. **Revised again in phase F** (after phase E's commits `68083bd`, `d0b77a8`, `00fb5d4`, `27b162e`,
`b3c318e`, `23f56b4`, `9246f12`; red-team log Pass 7): the closed-gate rule on the keeper channel (§4.1, §7.11; P1),
the gas and size after it (§9.1, §9.2), the team RRs' measured reaction gas and the Mini's RR budget (§9.3, §9.4 O4;
P5), the twin's event-hash comparison (§10; P3), and three §11 rows (J6-5's naming, J6-8's "What protected", the
commits behind "Worst case"). **Revised again in phase G** (after phase F's commits `b74985d`, `bb872d8`, `39c5c30`,
`2f722a1`, `104c649`, `40bde79`, `522a652`): the keeper channel judged at the send (§4.1, §11 "Worst case", which
now cites `b74985d`), the Mini's topology and the RR fees per class in `make mini` and `make demo` and the
`make demo-loop` target as committed (§5.5, §9.4 O4), the closed-gate poke record (§4.1), and D37's second count in
§11 "Safety rail". **Revised again in phase H** (after phase G's commits `95d8baf`, `0604a23`, `c815059`, `57c2ac7`,
`a333302` and the on-chain record `2f94bf3`): O2 passed on Lasna, so D42's accepted risk is resolved and no data-word
fallback is taken (D42, §7.1, §7.11, §9.1, §9.4 O2); O1 (S0.2) passed 10 of 10, so the keeper fallback stays in the
code and is not used for the Mini (§4.1, §7.9, §9.4 O1, §11 "Worst case"); `make demo-loop`'s quiet build and its
measured cold builds, and `make mini`'s FR-LAB fees at §9.1's phase F column (§5.5); O2 as a second On-chain test
(§11 "Labels"). **Base:** `dev` at `7b46380`, spec v1.1
(`docs/spec.md`). **Role:** spec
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

**User decisions, 2026-12-02** (recorded as U1–U3 in §2):
- **U1, "test first":** the forecast-sized floor study (S0.1d) runs before the v1.2 build starts. Done; its consequence
  is D32 (no FLOOR action).
- **U2, D11 approved:** the fixed research reservoir seed, disclosed.
- **U3, D20 approved:** FR-MAIN runs the v1.2 build only, live through judging.

**How the binding input reaches judges (Pass 2).** The decision's words "earns weight only if it helps" and
"authority is earned" state the design intent. Measured, the Hedge holds equal weights at the July-tuned rate
[C §6], and the gate is a coverage license that every ACI-wrapped predictor passes and that mostly tracks the market
regime (§4.5). Judge-facing text uses §11's wording, not these phrases (red-team J2, J9).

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
| [FL] | `docs/research/S0.1d-floor-report.md` (sha256 `a9543dae…c7a1`) and `research/floor/` (VARIANTS.md `b6077a65…1577`, results.json `0b92a9fc…509c`, ADDENDUM-2.md `caca324d…6011`, post hoc). Its adversarial verification reproduced every output and did not refute it; its wording corrections FV1–FV6 apply here |
| [FO] | `docs/design/v1.2-floor-onchain.md` (sha256 `e9ec914d…9bd0` before the 2026-12-03 banner; deleting the banner, lines 3–7, reproduces it): the on-chain FLOOR design and prototype. Not built (D32) |
| [RT2 Jn], [RT2 Sn] | red-team Pass 2: judge (J1–J19) and statistics (S1–S15) findings, `docs/design/v1.2-redteam-log.md`. Numbers tagged [RT2 Sn] come from the statistics red team's scripts outside the repo (`/private/tmp/claude-501/foresight-rt-stats/`); P6 reproduces each in `research/v12/` before any judge-facing use. **Status:** S0.1e reproduced every [RT2 S2–S4, S7, S8] number used here (the 14 CIs to 3 decimals, the gate intervals and onset rates); the vault sign tests and C2T ([RT2 S5, S6]) wait for `vault_v12.py` |
| [S0.1e §n] | `docs/research/S0.1e-v12-tooling.md` and `research/v12/` (P6; `DECLARE.md` sha256 `1d75f63f…c021`, post-hoc `DECLARE-2.md` `9736e312…073f`; `DECLARE-3.md` `42a6a995…9f5d`, declared before `parity.py`, `vault_v12.py` and `w0_blind.py` ran; post-hoc `DECLARE-4.md` `a395488d…1183`; `DECLARE-5.md` `8e5947ac…3ebf`, post hoc (D43), declared before `parity_d43.py` ran; `ADDENDUM-D44.md` `9333701b…2c1c`, post hoc, no new computation; `DECLARE-6.md` `b7a872a2…3412`, post hoc, declared before `warmstart_predict.py` ran): D-2, W5, D-3, the bootstraps (§2–§8), D-9 parity (§9), the vault sketch with E_chain (§10), W0 (§11), D-9 under D43 (§14) and D44 (§16), the warm-start cross-check (§17). Float twin, seen data, descriptive; the chain-semantics rows carry §11's canonical labels: "S0.1e (chain-semantics recomputation, spec D24, seen data, descriptive)" (§9) and "S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)" (§14, §16, §17) |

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
- **Calibrated:** pooled coverage is 0.903–0.905 on every out-of-sample set. Every ACI-wrapped predictor shares this.
- **Learns online:** −5.7% L90 against its own frozen copy on bank-clean (week-block 95% CI −6.9% to −4.7% [RT2 S8]),
  −4.5% on KelpDAO. The frozen copy is itself about 6–7% worse than the tuned rule on the bank, so this recovers parity
  with the rule; it is not skill over it [RT2 S15].
- **Not distinguishable from the tuned rule** on the July holdout and bank-clean.
- **Replay check of the gate:** in the float twin B's gate is open through ticks 347–367. Under option (b) it is open
  77–226 and 333–375; from a fresh board (option (a)) 327–370, the same crunch window [C §7b], [RT2 S2]. This is one
  seen tape. It is not evidence that the gate opens ahead of crunches: across 398 bank-clean onsets B's gate was open
  at the onset tick 41.5% of the time, against 63% averaged over the same episodes [RT2 S3].

**What the research says it does not buy** [C Verdicts 2, 3, 6], [FL].
- Neither the network nor the Hedge beats the tuned rule.
- The Hedge does not reweight: its train-only tuning picked β = 0.012, which is equal weights.
- In the vault sketch, neither reactivity alone (arm E) nor the forecast (arm B) beats a static floor (C2) or the
  tuned rule with the same floor (D@0.15). B and D@0.15 differ in 1 of 398 bank-clean episodes [RT2 S6].
- **S0.1d (forecast-sized floor):** sizing the withdrawable floor by the ensemble's q90, the tuned rule's q90 or
  current utilization showed no benefit over a static floor of the same idle. No interval favoured a dynamic floor,
  and the test had little power at 1×. With the configuration held fixed, current utilization gave the same
  stuck-minutes as either forecast with 0.12–0.36 pp less idle (post hoc) [FL]. No FLOOR action is built (D32).
- **Lead time:** the horizon (H = 8 ticks, 10.7 min) is shorter than the team's 12-min min gap; 633 of 701 bank
  crunches are faster than one gap [S01]. The forecast gives no warning (§4.5).
- **The effect of the network, with the linear head, on the published q90 is small** (D38, measured in the float twin
  [S0.1e §3, §4]; mix\_{−net} keeps only CP1..CP3, §7.8): a median 7.5 bp on bank-clean (p95 49, max 418) and 0.5 bp
  on KelpDAO (p95 77, max 210), against the 2 pp material threshold.
  KelpDAO's median is low because about half its market-ticks are locked at 100%, where both values clamp to 1; without
  them it is 16 bp (post hoc). Removing both changes 14 of 3,206 run plans on bank-clean and 0 of 26 on KelpDAO,
  while 643 of 2,248 and 5 of 22 material publishes flip (declared definition, which counts a steady offset from the
  last published value). Before the locks it pulled q90 down on M1 and M2 (median −16 and −9 bp).
- **Fixed-point parity (D-9) is not met.** Declared under D24's clamp, it missed (KelpDAO ENS coverage 0.833 against
  0.903 in float). Post hoc, under the redesign D43+D44, coverage is within tolerance on every set (KelpDAO 0.901) but
  ENS L90 (+0.22% on july-train, +0.11% on KelpDAO) and the e-process path (up to 0.27 in log10 E) are not
  [S0.1e §9, §16].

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
| Forecast lanes on chain | uint16 Q15 clamped to [0, 1] | uint16 Q15 in [0, 65,535] (≈ [0, 2)), q\*_FRZ included; the chain scores and stores min(lane, 1) | §2 D43, D44 (both post hoc) |

---

## 2. Decisions and conflict resolutions

Where the three inputs disagree, the research wins over the pitch. A measured result wins over an estimate.

**User decisions (2026-12-02).**

| ID | Decision | Status |
|---|---|---|
| U1 | **Test first:** run the forecast-sized floor study (S0.1d) before building v1.2 | Done 2026-12-02. Result: no benefit shown over a static floor; verification did not refute it. Consequence: D32 |
| U2 | **D11 approved:** fixed research reservoir seed, disclosed | Binding; the seed-block reveal is not done. Applied in M0 (`625f2cc`) |
| U3 | **D20 approved:** FR-MAIN runs the v1.2 build only, live through judging | Binding; no v1.1 shadow |

**Design decisions.**

| ID | Decision | Conflict resolved | Rationale |
|---|---|---|---|
| D1 | Expert pool {CP1 = CPg γ 2.5e-4, CP2 5e-4, CP3 1e-3, ESN, LIN}; the published predictor is HALLA (Hedge + ensemble ACI) | none | S0.1c's july-train choice [C §1, §9; VAR §2] |
| D2 | **Keep the on-chain Hedge** at β = 0.012 (= 1/81), α = 0, per market, although it does not reweight | Research: "the Hedge does not learn; keep it or ship a plain average?" Pitch: "Hedge decides whose forecast it is; the network keeps the weight it earns" | The user's decision requires an on-chain Hedge learner, and β = 0.012 is the train-only choice. The reweighting variant β = 30 was worse on july-train (L90 1.015 against 0.968 × CPg [C §3]) and goes winner-take-all [C §6]; it stays information only. The research wins on wording: no claim that the Hedge reweights, promotes or "decides". The weights are published every tick (D18). Pass 2 (J2, J11, J16): also no "earns its vote", "earn it back", "probation" or regret-bound wording; it is described as "behaves as an equal average at the July-tuned rate" |
| D3 | α > 0 (fixed share) is **not supported**: `setEnsParams` reverts on α ≠ 0 | Pitch: "a fixed share keeps every learner above a floor, so it can earn its weight back". Arch: a linear representation for α > 0 | α = 0 is the july-train choice, a natural bound [C §1]. This removes ≈ 300 B and a test surface [A §0.3]. With α = 0 the log-weights floor at e^−128, never 0 [A §3.2], but at β = 0.012 nothing moves, so "can earn it back" is not claimed |
| D4 | Not built: pooled Hedge, the expert floors at u, `keepF8`, the CAL e-process, NI with a margin > 0, the configurable coverage window (G2, 8–16 blocks) | Arch built them as config options | None was chosen by the train-only rule [C §7]. Each is unvalidated configuration surface. The arch's growing-window G2 differs from what research ran, which waited for all 16 blocks [A §3.4.1] |
| D5 | Three hops: A commit, B score + Hedge + tier + publish, C learn; per-hop gate stays ≤ 300k | Pitch: "raise the hop budget or add a fourth hop" | Measured: every hop ≤ 287k on the prototype [A §0.2]. A fourth hop costs one more 100k-base reaction per publish tick [A §2.1] |
| D6 | **CALIBRATED = G1, including the loss floor** (mean reference loss ≥ 0.0005 per label over the window, reference CP1). Window fixed at 8 blocks; ratio test removed | Arch deletes the loss floor (`lossMinQ24`) | Research's G1 includes it (`evidence.py` `GateCfg.loss_min = 0.0005`, reference CPg [VAR §5]). Every gate number in [C §7] was computed with it, and v1.1 already computes it |
| D7 | EARNED = scaled-Δ e-process of ENS against CP1, open at E ≥ 10, close below 5 | Research: an N1-only check would have picked non-inferiority, a choice stated after seeing data | The pre-declared rule was applied as written [C §7c], so it stands. Consequence: PREPOSITION stays effectively shut (it opens on KelpDAO only after the crunch) |
| D8 | SKILL badge removed | none (all three agree) | An E ≥ 20 badge would read as a skill claim |
| D9 | **DECIDE-5 fix, option "b-cov":** H = 8, G1 and TAPE-TEST kind 3; warm start; the july-train **coverage** board is carried; the **e-process lanes are reset** to E = 1 by `initState`, always | Research's (b) also carried the july-train e-process wealth. The PREREG rule says "E restarts at 1 for each kind". Pitch: "option A (start earlier) as backup" | (b) was chosen by the pre-declared train-only rule [C §7b]. July is the tuning set, so e-process wealth earned there is in-sample, not evidence. Resetting it is conservative and changes no CALIBRATED number, because CALIBRATED does not read the e-process. EARNED on KelpDAO becomes research's fresh-start value (tick 775, after the crunch) [C §7c]. No vault arm changes: B-PRE = B on KelpDAO [C §8]. Option A (a new, earlier tape) is rejected: new tapes and hashes, no need. There is no contingency tuning (§5.4). **Pass 2 (S2, S12):** the rule chose (b) by 10/13 = 0.77 against a 0.80 threshold; one restart opened 2 ticks late, and 11/13 would have chosen (a). (a) and (b) give the same crunch window (open 327 or 333 to 370 or 375); (b) adds only the 13:45–17:03 UTC opening. (b) is kept: switching now would change a train-only choice after seeing test data, and the board-install path is needed by the Mini (D21) anyway. Disclosed |
| D10 | **Warm start = the identical bytecode run in Foundry over july-train** (`make warmstart`), installed by `initState` with a committed hash. The on-chain July warm-up is removed | Arch: the FR-level TypeScript twin computes `InitState`. Pitch: a Foundry warm-up | Foundry gives bit-exactness by construction, with no dependency on the twin, and sooner. It saves ≈ 420 lREACT [OPS §4]. The twin must later reproduce the same `stateHash` before any "recomputed locally" claim (D23, §10) |
| D11 | **Reservoir seed = research's provisional seed** keccak256("foresight/research/provisional-seed-v1") = `0x5718ce975eefc2bef2e5aa53df6077f3b8420f6d454bc8fed0a371d97c215435` | Spec v1.1 §3.1: an unpredictable Lasna seed block (R8) | Every S0.1, S0.1b and S0.1c number used this seed, so research numbers apply to the deployed reservoir. It is the hash of a fixed string set before any result. S0.1 reported 24 other seeds with the same verdicts, and this seed is "one of the less favourable on KelpDAO" [S01 §3.8]. It also removes the reveal → regenerate → rerun step from the critical path. Disclosed. **Approved by the user on 2026-12-02 (U2).** **Provenance in generated files:** `BrainSeed.sol` states that the seed is keccak256("foresight/research/provisional-seed-v1"), research's provisional seed (spec-v1.2 D11), not v1.1's seed-block sentence; `gen/brain.ts` and `twin/vectors.ts` default to this seed, so a run without `--seed` cannot regenerate the dev seed (build plan §1 assigns both) |
| D12 | FR-BASE (arm D): the same `TierParams` and gate in every mode; the BASELINE-as-EARNED override is deleted. D's predictor = **CPg with the Aave hand rule disabled** | Arch's open question: CPg or CP\* for D? v1.1's D was CP\* + hand rule | This is research's D [C §8, VAR §6], the "tuned rule" in every claim. The hand rule is not part of S0.1c and is disabled: `handAQ24` = 2.0, never reached |
| D13 | D's strategy floor = **B's (1500 bps)**, with the same ForesightStrategy parameters | S0.1c's pre-declared D floor came from closest idle and was degenerate (0.01) [ADD] | Same TRIM rule, different forecaster. Decided after seeing D@0.15 out of sample (165 against B's 225 stuck-minutes at 1×) [C §8]. It is conservative: it makes B's comparator stronger. Disclosed |
| D14 | **Arm E** = a FR instance in the new **TRIGGER** mode: BASELINE commit (CPg), no gate, a material Δq ≥ 2 pp → ack → poke. Its vault runs the team Equalize directly | Pitch: "arm E = a second BASELINE instance", but v1.2 gates BASELINE (D12) | E isolates "reactivity alone" [C §8]. The lab has four clone triplets (`TapeDriver` `N_TRIPLETS = 4`), so `src/lab` is unchanged: E runs in Foundry in a second `make reproduce` configuration (slot 1 = E instead of C2). S0.1c's twin E (a poke on any ≥ 10% flow event) is reported as run. A chain-faithful twin E is added as information (build plan P6) |
| D15 | **The pitch's D9 lead is reworded by the research.** Lead with the blind spot as a measured fact and with the finding that closing it naively does not help. Never claim the trigger or the forecast protects depositors better than the team bot, a static floor or the tuned rule | Pitch §2.2: "a supply run … is invisible to it … Foresight … pokes the team's own scheduler" as the benefit | Research: E against A, bank-clean 1×: +199 [−76, +501] stuck-minutes (worse in the point estimate). B beats neither E, D nor C2 by the winner rule. A static floor wins: C2 47 against B 225 [C §8]. The research wins (§11) |
| D16 | Pitch numbers for the network are replaced by S0.1c's numbers at the shipped configuration | Pitch K9 "4–13% worse", K10 "≈ 30% better than frozen" (v1/v2 configurations) | The shipped network: ESN/CPg CIs all include 1; ESN/ESN-FRZ 0.797 on bank-clean [C §3, §4]. Older configurations are cited only as such |
| D17 | S2 ("recurrence helps"): reportable with a leakage disclosure, not in the pitch headline; BANK-FORWARD confirms | Pitch: "do not claim recurrence helps (1.17–1.19)". S0.1c: ESN beats LIN on every set | The S0.1c grids were designed knowing earlier bank results [VAR preamble], so this is not a clean confirmation |
| D18 | `Committed` (per tick) replaces `Forecast` + `contrib`. `EnsembleStep(tick, hx[])` is emitted in hop B on every scored tick. The network's marginal effect is computed off chain | none (arch recommends, pitch S3) | +2.7k gas (E) in hop B, which has ≥ 27k headroom [A §3.2]. It makes the network's marginal effect a published number (D38). Pass 2: the chart strip shows that effect in bp against the 2 pp threshold, not the weight (J6) |
| D19 | The pitch's "lock veto" (cut allocations into markets with q90 ≥ 0.99) is **not built** | Pitch §1.4 S2 | No evidence; it changes `src/vault` and needs a re-fuzz; the sketch shows the forecast adds nothing over a tuned rule or a static floor [C §8]. A future study, july-train first |
| D20 | **FR-MAIN deploys v1.2 only**; no v1.1 shadow on mainnet | Pitch A2: "deploy whatever is green at Dec 3 12:00 UTC, v1.1 if needed" | One model, one record, one REACT spend. FR-MAIN steers nothing, so a later start loses live hours, not claims. A v1.1 shadow would publish the network alone, against the ensemble pitch. "Live through judging" replaces "72 h before the deadline". **Approved by the user on 2026-12-02 (U3).** PREREG C1's MAIN-FORWARD look needs 7 × 24 h live after `lockConfig` (≈ 840 REACT at §9.3's rate) |
| D21 | **Mini = KelpDAO ticks 250–370 at 1× (17:35–20:16 UTC), kind DEMO**, from the Foundry-computed **state at the end of tick 249** (model + coverage board; `make mini-state`), the window prepared as `prepare_tape --ticks 249-370 --continues reports/mini-state/tape.json` (row 249 is the opening snapshot; §5.5); vaults A and B | Pitch A3: ticks 0–260 at 10×, then 1× | About 121 ticks instead of 370, with no 10× disclosure. The gate state at 17:35 equals the official run's by construction (except the reservoir and EWMA restart). DEMO is never used for claims. The window and its adjacency check are the orchestrator's phase D decision (red-team log Pass 5, SOLC-2) |
| D22 | S0.3 (mainnet path probe) is folded into the FR-MAIN deployment | none (pitch agrees) | Saves a separate REACT spend; FR-MAIN's first hour is the probe (build plan O5) |
| D23 | The FR-level TypeScript twin (R12) is built, off the critical path | Arch: the twin is the warm-start source | Deployment needs Foundry (D10). The twin closes R12 and unlocks "bit-exact FR twin" wording only when its traces pass (§10) |
| D24 | Chain mixing semantics are normative: committed Q15 experts, Q15 cached weights, Q24-rounded parameters. As first written, every expert lane was **clamped to [0, 1]**; **D43 amends this** (lanes in [0, 65,535] Q15; only the store value is clamped to [0, 1]), and **D44** makes the chain score the store value min(lane, 1) | Research mixes unclamped float experts [A §3.2] | The chain cannot carry unbounded lanes (uint16). A parity rerun (HALLA in the chain's arithmetic) on july-train, the holdout and KelpDAO is reported. **Tolerances (Pass 2, S14):** L90 ±0.1% per predictor; pooled coverage ±0.2 pp; the tier-change ticks on KelpDAO equal under (a) and (b); the e-process path within 0.05 in log10 E; ESN/ESN-FRZ within ±0.1%. Coverage moves about 0.35 pp per Q15 ulp of bias, so ±0.5% L90 alone would not see a coverage shift [RT2 S14]. A miss is reported, never re-tuned (build plan P6). **D-9 ran under the [0, 1] clamp and missed (declared, DECLARE-3; [S0.1e §9]):** ENS coverage on KelpDAO 0.903 (float) against 0.833 ("S0.1e (chain-semantics recomputation, spec D24, seen data, descriptive)"), its e-process peak log10 E 1.86 against 0.19, ENS L90 +1.29% (july-train) and +0.78% (holdout), B's tier changes after tick 375, and the experts' coverage by up to 0.46 pp and L90 by up to 0.58%. The crunch window (open at 347, 358 and 367) held in every mode. That result stays published (PREREG §9); D43 and D44 follow from it, and post hoc they still miss (D44) |
| D25 | Two "large flow" strata are reported, each labelled: research's (drain ≥ 25% of free liquidity at any of ticks k−3..k) and the chain's (drain ≥ 10% in the commit tick) | Definitions differ ([VAR §3] against [S11 §4.3]) | Both are descriptive (P2-S) |
| D26 | The lab's RRs keep watching clone Borrow/Repay/Liquidate, as v1.1 deploys them | Pitch: the team ships `watchMarkets: []`, so the lab understates the gap | A better-informed team bot is the conservative comparator. Disclosed. The twin study W0 measures both (PREREG C9). **Exception:** the Mini (DEMO, no claims) uses the team's shipped `watchMarkets: []` (D34) |
| D27 | Theta word repacked (7 × int24 θ); the big-flow counters leave storage | none | [A §2.4]; the chain's stratum bit stays in the committed word, so P2-S can be computed from `Scored` |
| D28 | `KIND_TAPE_TEST = 3` (`N_KINDS = 4`) | none | [A §3.5 e2]; the vault side does not read the kind |
| D29 | **Config freeze.** Every value in §3–§6 is fixed now. None may change after any v1.2 run touches KelpDAO; a change after that is a disclosed deviation | none | KelpDAO is the showcase tape. The PREREG hash is recorded in git before the first full-day v1.2 KelpDAO run in Foundry |
| D30 | `initState` emits a `modelHash` over (W, F, V, θ, Hedge, freezeBias). PreRegistry commits it | new [DC] | Proves FR-LAB and FR-MAIN installed the same committed model, even though their full state hashes differ (mirrors, board) |
| D31 | New view `exportState()` returns the instance's state as an `InitState` | new [DC] | The warm-start dump becomes trivial, and anyone can check an installed state with `eth_call` |
| D32 | **No FLOOR action in v1.2.** `src/vault/**` stays unchanged. The forecast-sized floor design [FO] is deferred to v1.3 and is built only after a study meeting [FO §8] shows a gain: the exact on-chain rule in the sketch, arms C2-F, P-F, D-F, B-F and B-T idle-matched on july-train, and a CI excluding no difference against both C2-F and P-F on forward or new data | Feasibility study: FLOOR is buildable (22 prototype tests pass through the team's real allocator; +1,467 B runtime; +153k in-plan gas unpacked) | U1's test came out negative [FL]: no dynamic floor beat the static frontier at matched idle in any bank cell, and current utilization matched both forecasts on stuck-minutes at a fixed configuration. The verification did not refute it (wording corrections only). Shipping FLOOR would need `src/vault` edits and a re-run of the vault package's fuzzers for no measured gain, and utilization-driven floors hold back more liquidity from crunching markets than a static floor of equal idle [FL] |
| D33 | **Claims and verdicts (Pass 2).** C3 becomes a replay check (R-GATE), not a claim. "Beats the tuned rule" is CI-only, on forward sources only: the e-process route (C4a's clause, C5(b)) is deleted. TAPE-TEST and seen BANK are never claim evidence. C1 is the only confirmatory claim | PREREG draft: C3 primary; C4a/C5(b) by E ≥ 80; TAPE-TEST in C1/C8 evidence | [RT2 S1, S3, S9, S10]. Seen data already met the old e-process rule (HALLA vs CPg E ≈ 9,188 on bank-causal), and ESN vs CPg reached E ≈ 3.8e9 on bank-clean where ESN's total loss is higher (1.005): the scaled-Δ test measures conditional, not total-loss, superiority |
| D34 | **The Mini's RR-A and RR-B use the team's shipped `watchMarkets: []`** (DEMO only) | D26 (watch on everywhere) | [RT2 J6]: with watching on, the team bot sees the crunch through Borrow events and the blind spot never appears on screen. DEMO makes no claims; every claim venue (Foundry `make reproduce`, twin, official lab) keeps D26's watch-on comparator. Labelled on screen. Also lowers the RRs' lREACT use |
| D35 | **Zero-wallet path `make demo`:** a Foundry replay of KelpDAO ticks 250–370 from the committed Mini state; it prints the event hash chain (`TierChanged` → `setForecast` → `ForecastAck` → `RRPoked` → `RebalanceProcessed`), every `explainVault` diff and the hero-chart data. No key, no tokens, ≤ 2 min once the forge build exists (a cold via-IR build alone takes longer, phase E; the README says so). The first command in the README; until F1, `make demo-fixture` runs the same pipeline on the synthetic fixture (§5.5) | — | [RT2 J5]: judges get something to run, as rivals offer |
| D36 | **Read-only `/live` page** (`app/`) over FR-MAIN's views: tier with its reason and one plain sentence ("NO_EVIDENCE is the expected state on calm markets"), coverage with N, last `TrainStep` age, debt, the network's marginal effect in bp (client-side from `predictNow` and `SlotView.mix`/`thetaQ24`), and the MAIN-FORWARD verdict date. README rows are labelled Live (mainnet shadow), On-chain replay (the Mini), **On-chain test** (added in phase A: a testnet check of one mechanism with no tape, such as S0.2's transport), Foundry or Twin (§11 "Labels") | Pitch: "a `/live` page only if time is left" | [RT2 J5, J18]. No contract change. The fifth label was proposed by P7·R1 for S0.2, which is neither a replay nor mainnet; approved |
| D37 | **Sabotage test.** A Foundry test installs, through `initState`, a head whose output clamps to 0, runs FR-LAB at u ≈ 0.85, and reports (i) ticks until the gate leaves CALIBRATED and (ii) ticks until ESN's Hedge weight is below 5%. The trust story cites (i) | Pitch: "probation" as the safety rail | [RT2 J16]: at β = 0.012 the Hedge needs hundreds of ticks to mute a broken expert (red-team arithmetic); the clamp, the coverage gate, the TTL and the per-run guarantee are the rails |
| D38 | **The network's effect is measured before it is described** (the network with the linear head: the mix's learned share, removed together, §7.8; §11 rule (iv)). P6 computes, exactly in the twin on KelpDAO and bank-clean, and from events of `make reproduce`, the Mini and FR-MAIN: D-2 (\|q\*_ENS − mix_{−net}\| in bp: median, p95, max) and W5 (runs whose plan, and material publishes whose poke decision, flip when the network's share is removed; §7.8). The pitch's AI section leads with these numbers. If the network pulled q90 down on M1/M2 before the locks, that is disclosed. **Ran in the float twin on 2026-12-03** [S0.1e §3, §4]: median 7.5 bp on bank-clean, 0.5 bp on KelpDAO (16 bp where the clamp does not bind, post hoc); run plans flipped 14 of 3,206 and 0 of 26; material publishes flipped 643 of 2,248 and 5 of 22 (declared); M1/M2 pulled down before the locks (median −16 and −9 bp). The wording is §11's. The venue numbers (`make reproduce`, the Mini, FR-MAIN) follow from events | — | [RT2 J1]. The red team's estimate (median near 11 bp, 8–30 bp pull) is retired |
| D39 | **Bootstrap.** MAIN-FORWARD (and TAPE-TEST, descriptive): a joint-market block bootstrap with **non-overlapping** blocks of 256 ticks (the same time-aligned blocks for every market; `research/v12/boot.py` `scheme="fixed"`, which produced every quoted CI), with 64 and 512 reported; a verdict that changes with block length is "not robust". Moving blocks (`scheme="moving"`) are reported beside it as information. BANK and BANK-FORWARD: a calendar-week block bootstrap, episodes grouped by the **UTC ISO week of their onset**, is the verdict CI; the cluster bootstrap is reported beside it | S0.1's per-market 64-tick blocks; clusters only | [RT2 S7, S8]: per-market blocks break the cross-market shock; KelpDAO HALL/HCP [0.851, 0.986] becomes [0.827, 1.021] with joint blocks; week blocks widen bank CIs 1.3–1.6×. **Phase A [S0.1e §2]:** the red team grouped by the epoch week (Thursday-based) of each cluster's start; with ISO weeks of onset HALLA/CPg on bank-clean is [0.990, 1.016] (red team [0.994, 1.016]) and ESN/CPg [0.983, 1.019] ([0.988, 1.018]); ENS/ENS-FRZ is [0.931, 0.953] under both. No reading changes. Judge-facing text quotes the ISO-week values |
| D40 | **Cost is shown with the effect.** Every judge-facing cost line puts FR-MAIN's ≈ 119 REACT/day next to a rule-only (BASELINE) instance's ≈ 51 REACT/day (§9.3) and the measured marginal effect (D38) | — | [RT2 J15]. Whether to present rule-only as the production default is the user's call (escalated in the red-team log) |
| D41 | **The worst case includes the poke channel** (§11 "Worst case"). Optional property test in `test/vault/ForesightStrategy.t.sol`: after a poke-induced run, is W_after ≥ min(W_now, floor target) under TRIM? Its margin, or the counterexample, is reported either way | Pitch: "the worst case is yield drag" | [RT2 J7]: the per-run guarantee compares with the bot's run from the same snapshot, not with the bot's own schedule; arm E shows sooner runs of plain Equalize can hurt |
| D42 | **P1's hop work starts before O2 reports** (2026-12-03). Hop C reads its label word through **one seam**: a single internal function that returns `yPacked` (today from `TickContinue`'s `arg`; under §7.1's data-word fallback from the storage word of §7.11). Only that function and hop B's write change if the fallback is taken. A delivery or gas failure in O2 still stops split mode and escalates (build plan §4) | Build plan (J10): "hop work starts only after O2 has reported" | O2 needs the operator, who was not available when M0 landed; waiting would idle the critical path for hours. The seam keeps the data-word fallback local (≈ +5k gas in hop B, re-measured if taken). Accepted risk: if deliveries or ≈ 290k reactions fail on Lasna, the split-mode hop work is lost and pitch App. C applies. No claim or configuration changes. **Resolved (phase H): O2 passed** (On-chain test, O2; Lasna, 2026-12-03; TickContinueProbe `0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3`, deploy tx `0xd939def5145f37124d76132a384405cdd76246018ca3c7f13ae5417768d312cf`, stop tx `0xd7c7f78511d1f34a9b3ee8ab265d9b28459a5f0fcbb91be4687960cab1a96ba0`): 20 of 20 self-subscribed `TickContinue` deliveries with the data word intact, and every hop-C-sized and hop-A-sized reaction completed (§9.4 O2). The risk did not occur: the seam keeps reading `TickContinue`'s `arg`, no `yPending` word is added and the split-mode hop work stands. The probe emitted both continuations from its cron reaction; a continuation emitted from a continuation's own reaction (hop B to hop C) first runs on chain in the Mini (O4), and PREREG D-8 reports lost hops. |
| D43 | **Wide forecast lanes** (decided 2026-12-03, **post hoc**: after D-9's declared miss on seen data, before F1). Every committed forecast lane (CP1, CP2, CP3, ESN and LIN in MODEL; CP1 and the published lane in BASELINE and TRIGGER), q\*_FRZ written into lane 240 at maturity, and the mixed ensemble lane 192 are uint16 Q15 clamped to **[0, 65,535]** (= [0, 65,535/32,768] ≈ [0, 2)), half to even, by the new `Q.q15Wide(int256 qQ24)` next to `Q.q15Clamped`. `mixQ15` = `q15Wide(udivHE(num ≪ 9, den) + θ_ENS)` (§3.5). Labels y stay in [0, 32,768] (u ≤ 1). As first written, scoring (loss10, ACI, coverage, the Hedge losses, the e-process, `evaluate`) ran unchanged on these lane values; **D44 replaces this: the chain scores min(lane, 32,768)**. **Only the value that leaves the chain is clamped to [0, 1]:** the q90 sent to ForecastStore (and anything the Base side reads) is min(lane, 32,768) × `WAD_PER_Q15`; `_material`'s delta test and `lastQ90` use that value too, so `ForecastStore`, `ForesightStrategy`, `src/vault/**` and the publish and poke decisions are unchanged for any lane at or above 1. Views that return a lane (`predictNow`) return the committed lane value, which may exceed 1 WAD. FRZ's int16 θ lane at commit and the brain input `w2 & FEAT_MASK` are unchanged | D24 as first written: every expert lane clamped to [0, 1] | D-9 missed (D24 above), and the post-hoc A5 (DECLARE-4; [S0.1e §9]) located the main cause in that clamp: with experts capped at exactly 1 and a slightly negative θ_ENS, q\*_ENS sits just under a locked label (u = 1), so ENS misses at locked market-ticks where the float design, which mixes unclamped experts, covers (at KelpDAO's locked ticks ENS covers 0.96 in float and 0.80 in the chain-semantics recomputation under D24; pooled 0.903 against 0.833). D43 restores the float design's mixing semantics on the Q15 grid; it changes no parameter and re-tunes nothing. **Disclosed (PREREG §10):** a design change made after D-9's declared result on seen data (KelpDAO, july-train, holdout) and before F1. D-9's declared result stays published. P6 reruns D-9 under D43 with a script declared and hashed before it runs (`research/v12/DECLARE-5.md`), and R-TAPE's chain expectation comes from that rerun. D43 does not address the experts' own shifts (Q24-rounded parameters and the integer ACI path, A4), so the rerun may still miss; it is reported either way (it did miss, post hoc: D44). **Superseded by D44 (this last clause no longer holds):** as first written, D43 kept a difference from S0.1c. S0.1c computed the Hedge losses, the e-process and the loss floor on forecasts clipped to [0, 1] (`research/ensemble/predictors.py` `hedge_tape`, `evidence.py`), while the chain scored a lane above 1 as it is (e.g. CP1 = 1 + θ_CP1 on a locked market was charged θ_CP1, and the e-process could bet where the float twin had den = 0). Coverage and the ACI steps are the same either way, because y ≤ 1. The DECLARE-5 rerun modelled both (modes `d43` and `d43_hcap`); D44 adopts the clipped scoring |
| D44 | **The chain scores the store value** (decided by the orchestrator 2026-12-03 ≈ 06:15 UTC, **post hoc**: after DECLARE-5's D43 rerun had been seen, before F1; it resolves the Pass 4 escalation P0-1 and the FRZ question, red-team log Pass 5). **(1)** Every lane the chain scores is read as min(lane, 2^15 = 32,768): the seven losses in `ForesightScore.labelV12` (pub, CP1, ESN, FRZ, LIN, CP2, CP3), hence the block sums, the window ratio, the loss floor and the Hedge losses; and the e-process denominator in `ForesightScore._scoreOne`, den += 9·\|min(q_pub, 2^15) − min(q_CP1, 2^15)\| (the numerator already comes from the capped losses). The ACI miss tests are unchanged in effect: y ≤ 2^15, so y > lane exactly when y > min(lane, 2^15). The lanes themselves stay wide: the commits, the ACI offsets, the mix, the `Committed` and `Scored` events and `predictNow`. **(2)** q\*_FRZ at maturity goes on the wide grid like every other lane: `Q.q15Wide` in `ForesightTick._mature` and `ForesightViews.predictNow`. With (1) this changes no score. Nothing in production calls `Q.q15Clamped` any more | D43 as first written (the chain scored a lane above 1 as it is); the phase C code, which kept q\*_FRZ on `q15Clamped` against D43's text (§7.2), so that ESN and ESN-FRZ were scored on unlike values | (1) is S0.1c's float semantics exactly (S0.1c scored forecasts clipped to [0, 1]: `research/ensemble/predictors.py` `hedge_tape` `Qc`, and `evidence.py`'s stream clip), and the chain now scores exactly the number it publishes. **Evidence, computed before D44 was chosen; no new run:** DECLARE-5's results (`research/v12/results/parity_d43.json`) hold this design as mode `d43_hcap` under the declared (store-value) metric (`research/v12/ADDENDUM-D44.md`, post hoc; [S0.1e §16]). Post hoc, against the float twin: KelpDAO ENS L90 +0.106%, ENS coverage 0.9014 against 0.9026, ESN/ESN-FRZ 0.8508 against 0.8543 (−0.41%), ENS/CP1 0.8501 against 0.8468, e-process largest \|Δ log10 E\| 0.222 (peak 1.772 against 1.865, the same tick 1,063); july-train ENS L90 +0.223%, coverage 0.9098 against 0.9107, e-process gap 0.256; holdout +0.028%, 0.9034 against 0.9049, gap 0.273. Tier changes equal the float twin's on boards B(a), D(a) and D(b); B(b) changes at 909 instead of 930; the gate is open at 347, 358 and 367 in every mode. Scoring the raw lanes instead (D43 as first written) gives e-process gaps up to 0.97 and bets on all 1,075 KelpDAO steps (float twin 633). **D-9 still misses its declared tolerances** (L90 ±0.1%, coverage ±0.2 pp, log10 E 0.05; post hoc) and is reported as missed, beside the declared D24 result. **Disclosed (PREREG §10):** D44 was chosen after seeing these numbers. Implemented in phase D (P1/P2 files, Sol-A; committed in `9ab6f56`): reactive suites 267 of 267; `reports/sabotage.json` unchanged; gas and sizes in §9. The warm-start hashes come from code that includes D44 (`9ab6f56`, §5.3) |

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

| Expert | Committed value (uint16 Q15 by `q15Wide`, in [0, 65,535] ≈ [0, 2); D43) | Own ACI |
|---|---|---|
| CP1 (CPg) | u_T + θ_CP1 | γ_CP |
| CP2 | u_T + θ_CP2 | γ_CP2 |
| CP3 (CP\*) | u_T + θ_CP3 | γ_CP3 |
| ESN | head(z_T) + θ_ESN, with z = [x(32); f_core; 1] | γ_model |
| LIN | lin([f_core; 1]) + θ_LIN | γ_LIN |
| FRZ (not in the Hedge) | head_F(z_T) + θ_FRZ, F = the end-of-warm-up W; written into lane 240 at maturity by `q15Wide` (D43, D44 (2)) | γ_FRZ |

**ACI**, the v1.1 `aci`, unchanged: θ ← clamp(θ + γ·(1{y > q\*} − 0.1), −0.2, 0.3). It runs in Q24 with one
half-to-even rounding, and clamp hits are counted. The miss test reads the wide lane; because y ≤ 1 it gives the same
result on min(lane, 1) (D44).

**What is scored (D44).** Every loss, every block sum, the window ratio, the loss floor, the Hedge losses and the
e-process read each lane as min(lane, 32,768), the value the store receives (§3.4, §4.2, §4.3). This is S0.1c's
scoring of forecasts clipped to [0, 1].

### 3.4 Hedge (per market; the research's `HedgeBook` in integers)

**State.** The `hx` word (§7.4) holds:
- the log-weights v_i (int32 Q24, normalised so that max_i v_i = 0) over [CP1, CP2, CP3, ESN, LIN];
- the cached mixing weights m_i (uint16 Q15).

The initial value is v_i = 0, m_i = 32,768 (uniform).

**Update** (hop B, once per valid label of market m; this is the twin's reference [A §3.2]):

```
L_i  = loss10(y, min(q*_i, 32,768))                  // 10·ρ in Q15 units, an exact integer; the store value (D44)
x_i  = udivHE(betaQ24 · (L_i − min_j L_j), 327,680)  // β·(ρ_i − ρ_min) in Q24; 327,680 = 10·2^15
a_i  = v_i − x_i;   M = max_i a_i
v_i' = max(a_i − M, INT32_MIN)                       // the max lane is exactly 0; floor e^−128
m_i' = rshift_halfEven(expNegQ24(−v_i'), 9)          // Q15; the max lane is exactly 32,768
```

- `loss10(y, q)` is v1.1's: 9(y − q) if y ≥ q, else (q − y), in Q15. Under D44 its q is the lane capped at 32,768,
  so a lane above a locked label (y = 1) pays nothing, as in S0.1c's `hedge_tape` on clipped experts.
- `udivHE` is unsigned division, rounding half to even.
- **`expNegQ24(x)`**, for x ≥ 0 in Q24, returns e^{−x} in Q24:
  - x ≥ 17·2^24 returns 0;
  - otherwise let k = ⌊x / LN2⌋ with LN2 = 11,629,080, and r = (x − k·LN2) ≪ 24 (Q48);
  - run Horner from n = 10 down to 1: t ← 2^48 − ⌊⌊r·t / 2^48⌋ / n⌋, starting from t = 2^48;
  - return `rshift_halfEven(t, 24 + k)`.
  - The truncation error is below 2^−31 [A §3.2].
- Weights move **only** on matured labels, H ticks after the commitment. Ordering matches research's `hedge_run`: mix
  with the current book, then update with the label k − H [A §2.1].

### 3.5 Ensemble mix and ensemble ACI (the published q90; D43 lanes)

**Mix** (hop A, `_commit`; no `exp` in hop A). The inputs are the committed Q15 expert values in [0, 65,535] (D43; hop B
scores the same lanes capped at 32,768, D44) and the cached weights from hop B(T−1):

```
num   = (m0·qCP1 + m1·qCP2 + m2·qCP3 + m3·qESN + m4·qLIN) ≪ 9   // Q39
den   = m0 + m1 + m2 + m3 + m4                                   // ≥ 32,768 for every written cache
q*_ENS = q15Wide(udivHE(num, den) + θ_ENS)                       // → lane 192 (D43)
store  = min(q*_ENS, 32,768) × WAD_PER_Q15                       // the q90 sent to ForecastStore
```

- **`Q.q15Wide(q)`** for a Q24 value q: 0 if q ≤ 0, otherwise min(rshift_halfEven(q, 9), 65,535). It replaces
  `q15Clamped` (cap 32,768) for every forecast lane (D43). The CP lanes stay at or below 1.3 (u ≤ 1, θ ≤ 0.3); ESN,
  LIN, FRZ and the ensemble can reach the cap.
- **An all-zero cache** (an `hx` word never written; its log-weights are all 0) is read as the uniform book it encodes
  (m_i = 1, den = 5). It cannot occur for an active slot, because `setSlot` and `initState` always write the cache.
- **What leaves the chain, and what is scored.** The publish payload and `lastQ90` carry the store value above, and
  `_material`'s 2 pp delta test compares store values, so the vault never sees more than 1 WAD and a lane that moves
  only above 1 is never material. Hop B scores the same store value (D44), so the chain scores exactly the number it
  publishes. `Committed`, `Scored` and `predictNow` carry the lane value, which may exceed 32,768 (1 WAD).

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
2. **Hop B(T).** Events in this order (§7.1; decoders depend on it, and `test_split_isEquivalentToOneHop` pins it):
   - Mature the commitments of T − H; y = max `uHist` over T−H+1..T.
   - FROZEN predicts on `w2 & FEAT_MASK`.
   - Per slot: score 7 predictors and run 7 ACI updates, run the Hedge update and refresh the cache, update the
     counters and the block sums; emit `Scored` (or `LabelDropped`).
   - Run the e-process, then `evaluate` (tier; `TierChanged` on a change).
   - Emit `EnsembleStep` (MODEL; every active slot's hx, also for a slot whose label was dropped).
   - Decide `F_MATERIAL` on ring[T] with the tier after scoring.
   - Emit `TickContinue(T, 2, yPacked)` if any label was valid (MODEL).
   - Then publish when due (`_afterTick`: the publish and its events come last).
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
| MODEL (FR-LAB, FR-MAIN) | all experts + ENS | yes | yes | only while tier ≥ CALIBRATED, both at the send and at the ack (phase E); `FLAG_KEEPER` only on a material publish (phase F) | tier-based (v1.1) |
| BASELINE (FR-BASE, arm D) | CP1 (+ hand rule, disabled) in lanes 192 and 208 | yes | **yes (new)** | **only while tier ≥ CALIBRATED (new)**, both at the send and at the ack (phase E); `FLAG_KEEPER` only on a material publish (phase F) | tier-based |
| TRIGGER (FR-E, arm E; new, `MODE_TRIGGER = 2`) | as BASELINE | yes | **no** (tier stays CLOSED) | Δq ≥ 2 pp regardless of the tier (its material publishes carry `FLAG_KEEPER` when `F_KEEPER` is on) | gateOpen = 0 always |

A CLOSED MODEL or BASELINE instance never pokes, through either channel: neither the ack's poke of its RR (phase E,
`68083bd`; judged at the send and again at the ack) nor, with the keeper fallback on, the store's keeper poke of the
allocator (phase F, `b74985d`), since no publish it sends while CLOSED carries `FLAG_KEEPER`. The keeper channel is
judged at the send only: a material publish sent while the gate was open whose callback executes after the instance
closed still pokes once (the keeper bullet below). Once the last forecast's wind-down has expired (its TTL, at most
15 minutes; TRIM only until then, v1.1 §4.3), its vault runs the team's plan, schedule included. A test pins zero
`RRPoked` while CLOSED [P K3b].

**A downgrade to CLOSED, and an ack after the gate closed (clarified in phase D, red-team log Pass 5; implemented in
phase E).** The tier change publishes windDown (§4.5), but that publish is not material and its Stored or Clamped ack
does not poke: with the tier CLOSED, the rule above holds without exception. This overrides v1.1 §5.4's "a tier change
or windDown" poke trigger for that case only. A downgrade from EARNED to CALIBRATED still publishes windDown with the
gate open, is material and may poke as in v1.1, and TRIGGER is unchanged (§6).

**The code (phase E, P1; normative detail in §7.11).**
- `ForesightReactive._publish` marks a publish material (`P_MATERIAL`) only when a delta, tier or windDown trigger sends
  it **and** the tier at the send is not CLOSED or the mode is TRIGGER.
- A publish given up by a timeout or `resetPublish` is resent through `_publish` (`_requeue`). Its materiality is
  therefore decided again at the tier of the resend: a material publish resent after the gate closed is not material.
- `_onAck` pokes on a material Stored or Clamped ack only if the tier is still not CLOSED at the ack, or the mode is
  TRIGGER. Otherwise it attempts nothing, so it emits neither `RRPoked` nor `RRPokeSkipped`.
- **The keeper channel (phase F, P1, `b74985d`).** With the keeper fallback on (`F_KEEPER`; used only if O1 fails,
  build plan §4; O1 passed 10 of 10 on 2026-12-03, §9.4, so the Mini runs with it off and the code stays), the
  store pokes the allocator inside the callback that writes the publish whenever the publish carries `FLAG_KEEPER`.
  **The keeper channel is judged at the send** (stated in phase G): the store pokes when the callback executes, so a material publish sent with the gate open whose callback executes on Base after the instance
  closed (late delivery, or a timed-out send that lands before its resend) still pokes once; the RR channel re-checks
  at the ack. A timed-out send that lands after its resend writes nothing (its epoch is below the resend's, so the
  store acks it `Stale`) and pokes nothing. `_publish` now computes `material` before the flags,
  and sets `FLAG_KEEPER`, with the 3.0M `KEEPER_GAS` callback limit, only when `material` is true and `F_KEEPER` is on.
  A status, a heartbeat, the windDown of a downgrade to CLOSED and a material publish resent after the gate closed carry
  neither and use the publish gas limit of `setStore` (the Mini's `publishGas`, 600,000). A gate-open material publish,
  the windDown of EARNED → CALIBRATED and TRIGGER's material publishes (resends included) keep both. `ForecastStore` is
  unchanged: it pokes only on `FLAG_KEEPER` (never on a Stale or Malformed write) and does not read `GATE_OPEN`, so
  TRIGGER's material publishes, whose gate flag is clear, still poke. `P_MATERIAL` is unchanged, so the RR channel
  behaves as in phase E. "A closed gate never pokes" therefore holds for the store's keeper poke at the send: no
  publish sent while CLOSED makes the store poke. The keeper is used only if O1 fails; O1 passed (phase H), so the
  Mini does not use it.
- **Tests.** `test/reactive/ClosedGatePoke.t.sol` (8 tests in phase E, 17 in phase F, 19 since phase G; a real idle RR past its min
  gap at every ack):
  - a downgrade's windDown acked Stored, and acked Clamped (MODEL; since phase F also BASELINE);
  - a material publish sent while CALIBRATED and acked after the gate closed, with the windDown that follows it (MODEL;
    since phase F also BASELINE);
  - a material publish resent with the gate closed, after a timeout and after `resetPublish`;
  - EARNED → CALIBRATED still pokes;
  - TRIGGER pokes while CLOSED, a resend included;
  - (phase F, with `F_KEEPER` on, 6 tests) no `FLAG_KEEPER` on a CLOSED status, nor on a downgrade's windDown (each in
    MODEL and BASELINE), nor on a material publish resent after the gate closed; `FLAG_KEEPER` and `KEEPER_GAS` on the
    opening tier change and on a gate-open delta, neither on a gate-open heartbeat; the windDown of EARNED →
    CALIBRATED keeps `FLAG_KEEPER`; TRIGGER's material publish and its timeout resend keep it;
  - (phase G, 2 tests) a material publish resent after the gate closed carries no `FLAG_KEEPER` in BASELINE too; a
    MODEL material publish that times out while the gate stays open is resent material, with `FLAG_KEEPER` and
    `KEEPER_GAS`.

  Against the phase D code the five MODEL tests of the first three bullets fail and the other three phase E tests
  pass. Against `9246f12` (phase E) the four keeper negatives fail; the two keeper controls (EARNED → CALIBRATED,
  TRIGGER) and the three BASELINE runs pass. `test_noPokeWhileClosed_modelAndBaseline` is kept.
  `test/e2e/UnhappyPaths.t.sol`'s windDown test asserts the windDown acked Stored (the ack whose epoch is that of the
  `PublishRequested` carrying `FLAG_WIND_DOWN`, exactly one), with no `RRPoked`, no `RRPokeSkipped` and no run of
  vault B. Also new in phase F, each failing against `9246f12`:
  - `Publish.t.sol` `test_keeperFlag_raisesTheGasLimitAndFlags`, on a permissive gate: the first CLOSED status has no
    flag and the publish gas limit, the opening tier change has `FLAG_KEEPER` and `KEEPER_GAS`;
  - `test/e2e/UnhappyPaths.t.sol` `test_keeperFallback_windDownAfterAnIntegrityStrike_storeNeverPokes`, FR → store →
    allocator B end to end on the lab stack: as a control, the opening tier change carries `FLAG_KEEPER` at 3.0M and
    the store's `KeeperPoked` runs vault B once; after an integrity strike the windDown is acked Stored, with no
    `KeeperPoked`, no keeper run of vault B, no `FLAG_KEEPER` and the 600,000 limit (the old code's store
    keeper-poked allocator B there).

  The store-level case, `test/vault/ForecastStore.t.sol` `test_keeper_closedGatePublishesAsFrSendsThem_neverPoke`,
  passes on both codes (the store did not change).
- **Effect on the warm start** (july-train, §5.3): each instance's 12 downgrades to CLOSED no longer attempt a poke.
  Under the old code FR-LAB had poked on 10 of them and skipped 2 for the min gap, and FR-BASE 11 and 1. No hash
  changes. The record is `reports/warmstart/closed-gate-pokes.json` (P4, committed in `39c5c30`), written by
  `script/reproduce/closed_gate_pokes.ts` from two `make warmstart` traces, one with the old code (`9ab6f56`'s
  `src/reactive`) and one with the new (whose `src/reactive` files equal `b74985d`'s); the script refuses unless both
  runs hold the same downgrades and windDown epochs and the new code attempts no poke on any of them. It is a REPLAY
  in Foundry, outside `make warmstart-check`'s byte-identity set (its old side is not rerun there). Phase F changes
  nothing in the warm start: the warm start runs with `F_KEEPER` off (`LabStack` sets `F_SPLIT |
  F_SYNTH_INDEX`).

### 4.2 CALIBRATED (TRIM) = research's G1

At every scored tick, on the scoreboard of the current kind:

```
integrity = T ≥ holdUntil  &&  nDropped·10⁴ ≤ dropMaxBps·(nLabels + nDropped)            // unchanged
evidence  = blocksDone ≥ 8  &&  nLabels ≥ minLabelsPerH·H  &&  B_LOSS_OK                   // loss floor kept (D6)
B_LOSS_OK = (window loss of block-sum lane 1 = CP1) / (window labels) ≥ lossMin            // set at block close; D44 losses
window    = the last 8 completed blocks of 64 labels (512 labels), pooled over markets      // unchanged
coverage  = window covered / window labels, of the PUBLISHED predictor (ENS; D: CP1)
CALIBRATED ⇐ integrity && evidence && (tier == CLOSED ? coverage ∈ [covOpenLo, covOpenHi]
                                                      : coverage ∈ [covCloseLo, covCloseHi])
reasons: INTEGRITY, NO_EVIDENCE, MISCALIBRATED   (INFERIOR retired; the code stays reserved)
```

The ratio L_pub/L_ref is still computed by `windowStats`. It is reported in `TierChanged` and `tierView`, and it
plays no part in the gate. Every block-sum loss (lanes pub, CP1, ESN, FRZ) is loss10 on min(lane, 32,768) (D44), as in
G1's float computation; coverage reads the lane, which gives the same count because y ≤ 1.

### 4.3 EARNED (PREPOSITION) = scaled Δ against CP1

At every scored tick T (MODEL and BASELINE) with valid markets k:

```
num = Σ_k (L_CP1,k − L_pub,k)              // 10ρ-Q15 units; L = loss10(y, min(q, 32,768)) (D44)
den = Σ_k 9·|min(q_CP1,k, 32,768) − min(q_pub,k, 32,768)|   // Q15; the 0.9-Lipschitz bound, fixed at commit (D44)
d   = num / den ∈ [−1, 1];  den = 0 → no bet
lane j = T mod H:  E_j ← E_j·(1 + λ_j·d),  λ_j ∈ [0, ½] by v1.1's online Newton step on lane j's past
EARNED ⇐ CALIBRATED && min_{j<H} ln E_j ≥ eOpen (ln 10);  back to CALIBRATED when min_j ln E_j < eClose (ln 5)
```

- This is research's (iii), `evidence.x_scaled` + `lanes` [C §7c]; arch NI with margin 0 [A §3.4.2].
- In integers: d = ⌊2^24·num / den⌋ (Q24, floor), clamped to [−2^24, 2^24]; the clamp never binds, because
  |num| ≤ den. The losses and q values are the store values min(lane, 32,768) (D44), as S0.1c's clipped forecasts
  [S0.1e §16]. So a market where both lanes sit at or above a locked label adds 0 to den, and a tick whose den is 0
  does not bet, as in the float twin. Post hoc, scoring the raw lanes instead (D43 as first written) bet at all 1,075 KelpDAO steps against the float
  twin's 633, with paths up to 0.97 apart in log10 E.
- v1.1's `ln1pQ24`, the shadow word (int16 ⌊ln E·2^10⌋ per lane) and the lane packing are unchanged.
- For D the published predictor *is* CP1, so `den = 0` at every tick and D never becomes EARNED. D is TRIM-only, as in
  research's D [C §8].
- **Validity.** Under H0 ("the published predictor is not better than CP1 in conditional expected pinball loss") each
  lane is a test supermartingale. So P(∃t: min_j E_j ≥ 10) ≤ 0.10 per instance and kind (Ville) [S11 §4.4].
  - Research's N2 failures do not test this bound [C §7c]. N1 (random signs of the observed bets) cannot fail by
    construction and is not cited as evidence [RT2 S11].
- **What EARNED means (Pass 2, D33).** The null is conditional: it is rejected by frequent small local wins even when
  total pinball loss is higher. On seen data ESN's scaled-Δ process against CPg reaches E ≈ 3.8e9 on bank-clean, where
  ESN/CPg = 1.005 [RT2 S1]. EARNED is therefore worded only as "conditionally better than the tuned rule at some
  times (anytime-valid)". It is never evidence that the published predictor beats the tuned rule.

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
- **It mostly tracks the market regime** [RT2 S4]. The 512-label window coverage varies 7–47× more than a binomial
  would (holdout ×24, bank-clean ×13, KelpDAO ×38). An i.i.d. calibrated stream with the holdout's label counts would
  be open 96% of the time with 0.14 switches a day, against 64% and 5.0 observed. B's and D's gates agree 84–90% of
  the time. "License" is therefore close to "the market is in a regime the window has seen".
- **It does not anticipate crunches** [RT2 S3]. On KelpDAO it opens because coverage falls from calm over-coverage into
  the band as the forecaster starts to miss (window coverage 0.957 at tick 306, 0.912 at 327, 0.863 at 349, 0.814 at
  370), and it closes as misses pile up. Across 398 bank-clean onsets B's gate was open at the onset tick 41.5%
  (about [37%, 46%]) of the time and 40.9% in the hour before, against 63.0% averaged over the same episodes; D 47.5%.
  26% of onsets fall in an over-coverage lockout (window coverage > 0.94). The gate design (H, label floor, window,
  thresholds) was set knowing KelpDAO's timeline.
- **It buys no lead time** [RT2 J4]. H = 8 ticks (10.7 min) is shorter than the team's 12-min min gap, so at most one
  run follows a forecast, and only if the RR has not just run; 633 of 701 bank crunches go from < 0.95 to ≥ 0.99 inside
  one gap [S01]. The forecast's only role in a run is sizing what TRIM withholds, at whatever time the run happens,
  and the sketch shows no gain from that over current utilization [FL]. D-6 reports forecast-to-run latency and the
  share of material publishes that led to an executed run.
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
4. **Order.** `setKind(3, true)` → `initState(expectedHash, st)` → `lockConfig()`. A `setKind(3, true)` (reset) after
   `initState` erases the snapshot (a test pins this); `setKind(k, false)` and a reset of another kind keep it.

### 5.3 Expected timing (float twin, twin indexing; on chain possibly one tick later [C §10])

Tick n opens at 12:02:22 UTC + 80n s. Report open **intervals**, never a first-open tick on its own (Pass 2, S2, J9).
An interval a–b gives change ticks: open from tick a, closed again at tick b, so open through tick b − 1.

| Instance (board) | CALIBRATED intervals around the crunch (ticks; UTC) | Open at 347, 358, 367 | E ≥ 10 first reached (EARNED also needs CALIBRATED then) |
|---|---|---|---|
| FR-LAB, b-cov (= research (b) for CALIBRATED) | 77–226 (13:45–17:03), closed 226–333, 333–375 (19:26–20:22) | yes (open 100% of 347–367) | tick 775 (05:16 UTC next day; research (a), because the e-process starts at 1) |
| FR-BASE, b-cov | 141–247 (15:10–17:31), closed 247–333, 333–375 (19:26–20:22) | yes (100%) | never (den = 0) |
| Reference: a fresh board, S_train model (research (a)) | B and D: 327–370 (19:18–20:15) | yes | B: 775 |

- (a) and (b) give the same crunch window. Carrying July's coverage board buys only the 13:45–17:03 opening, so the
  replay check does not depend on pooling [RT2 S2].
- Open share over the whole tape: 0.37 under (b), 0.24 under (a); 8.0 switches a day under (b) [C §7a], [RT2 S2].
- What opens the gate at 327–333 is the forecaster starting to miss (§4.5).

Sources: [C §7b, §7c]; `results.json kelp_crunch_gate` (`kelp_b|G1|B`: 77, `kelp_b|G1|D`: 141, both
`share_open_347_367 = 1.0`); switch ticks from `cache/eval_runs.pkl` (`kelp_b gate_b` [77, 226, 333, 375, …],
`kelp_b gate_d` [141, 247, 333, 375, …], `kelp_a gate_b` [327, 370, …]) [RT2 S2]. P6 re-derived the intervals from
`results.json`: equal [S0.1e §5]. D-9's chain-semantics recomputation under D24's [0, 1] clamp gives the same intervals
through tick 375, open at 347, 358 and 367, and differs after it [S0.1e §9]. Under D43+D44 (post hoc; DECLARE-5's
`d43_hcap` rows, [S0.1e §16]) B under board (a) and D under both boards equal the float twin's; B under board (b) is
equal except that its last interval opens at 909 instead of 930; B is open at 347, 358 and 367 in every mode.

**The carried board starts CLOSED.** Board (b) runs the gate continuously over july-train and then KelpDAO, so its
KelpDAO intervals start from the end-of-july-train board, whatever its tier. The Solidity warm start under D43
(`612bb0c`, `reports/warmstart/summary.json`) ends july-train with FR-LAB CLOSED, MISCALIBRATED since tick 5,342,
window coverage 401/512 = 0.783 (below `covOpenLo` 0.86), and FR-BASE CLOSED, MISCALIBRATED since 5,363, 398/512.
`initState` installs that board as it is (tier = min(snapshot, CALIBRATED) = CLOSED, §5.2). On the same july-train
lanes, the recomputation's port of the chain's board also ends CLOSED, MISCALIBRATED since 5,342, at 400/512 (post
hoc, [S0.1e §17]), and the board-(b) intervals above come from a gate run on from those lanes into KelpDAO, where it
opens as KelpDAO's labels replace July's in the 512-label window. A closed start is therefore what the board-(b)
expectation already assumes.

**The D44 warm start** (`9ab6f56`, committed): the same 24 tier changes in each instance as D43's and the same end
states (FR-LAB CLOSED, MISCALIBRATED since 5,342, 401/512; FR-BASE CLOSED, MISCALIBRATED since 5,363, 398/512). Only
FR-LAB's e-process end minimum moved (`eMinQ24` 8,699,904 → 11,239,424). The DECLARE-6 comparison against it ran,
post hoc [S0.1e §17]: FR-BASE equal in every field; FR-LAB 23 of 24 tier changes equal (the 5th at 1,310 in the
recomputation against 1,288), window 400 against 401 of 512 (cause: the float brain, which DECLARE-6 leaves out).

**Rerun on the phase E tree (P4, P1's poke fix, §4.1).**
- `make warmstart` reran (≈ 2 min 40 s) and `make warmstart-check` wrote every file byte-identical.
- Every hash is unchanged: FR-LAB `stateHash` `0xcb9141ae…15ec` and `modelHash` `0x207dcc93…8e41`; FR-BASE
  `0x6479bced…16b7` and `0x49e87d97…787b`; FR-E `0xed715158…88f7` and `0x49e87d97…787b`. P4 recomputed each with
  `cast keccak`, and each equals `hashes.json` and the `ConfigLocked` hashes.
- In `summary.json` only `pokes` changed: FR-LAB 56 → 46 and FR-BASE 64 → 53. Every other field is unchanged: the
  publishes (947 and 976), FR-E's 240 publishes and 68 pokes, and every tier field.
- That `summary.json` is committed with P1's fix (`68083bd`). Phase F's keeper fix does not touch the warm start (it
  runs with `F_KEEPER` off); `make warmstart-check` is still rerun on the code commit at F1 (PREREG §2, build plan §3
  step 4a.2), which holds both.

The end states are copied into PREREG §1.3 at F1.

### 5.4 Requirement and confirmation

- **R-GATE (a replay check, not a claim; D33).** In the first full-day v1.2 Foundry run (`make reproduce`, after the
  PREREG freeze, D29), FR-LAB's tier is CALIBRATED at ticks 347, 358 and 367. `Reproduce.t.sol` prints every
  tier-change tick for B and D and the tier at those three ticks. R-GATE confirms that the fixed-point implementation
  reproduces the float gate on a seen tape. It says nothing about whether the gate opens ahead of crunches (§4.5). The
  instances start from the warm start's board, which ends july-train CLOSED (§5.3); the crunch-window ticks are the
  only pass criterion, and the earlier intervals (77–226 under (b)) may move with the carried board by a block or more.
- **If R-GATE fails, nothing is tuned.** The result is reported, and the pitch uses the fallback wording of §11
  ("Gate on the replay"). Research's numbers are float. The fixed-point run is the reference for every on-chain
  statement [A §7].

### 5.5 Mini and DEMO (D21)

- **State.** `make mini-state` runs the warm start, then KelpDAO ticks 0–249 under kind 3, and exports FR-LAB's state
  at the end of tick 249 (model and coverage board).
- **Windows (orchestrator decision, phase D).** `make mini-state` prepares KelpDAO with `prepare_tape --ticks 0-249`;
  the Mini and `make demo` prepare `--ticks 249-370`, whose row 249 is the opening snapshot, so they replay ticks
  250–370 from the end-of-249 state. An adjacency assertion refuses a window that does not open on mini-state's last
  row, and `deploy/mini.json` says "state at the end of tick 249".
- **Run.** The Mini installs that state under kind DEMO and replays ticks 250–370 at 1×.
  - The reservoir, EWMAs and ring restart at tick 250 (tape-change semantics).
  - 63 ticks (250–312, about 84 min) pass before 19:00 UTC, where v1.1's onset slice began (19:00 falls in tick 313,
    which opens at 18:59:42). The earlier "about 40 ticks" was an arithmetic slip.
  - RR-A and RR-B run the team's shipped `watchMarkets: []` (D34), so the team bot sees only the vault's own flows and
    its heartbeat, as shipped. On screen: "team default configuration".
- **The lock is gated like FR-MAIN's (P5, `d527cae`).** `Mini.s.sol` PHASE=wire-lasna refuses, before its broadcast,
  unless the Mini's PreRegistry holds PREREG, CONFIG ×2 (the `tierParamsHash` and `modelParamsHash` of `.fr.params`)
  and STATE (the `stateHash` of FR-LAB's InitState file) (`script/lib/PreRegCheck.sol`). That is the check FR-MAIN's
  PHASE=init makes (§5.6), without MODEL. So PREREG, CONFIG ×2 and STATE are committed (O3) before wire-lasna sends
  `lockConfig`. `SKIP_COMMIT_CHECK=true` skips the check, for rehearsals only.
- **Zero-wallet replay.** `make demo` (D35) runs the same window in Foundry from the committed state.
- **Rehearsal on the fixture (P4, phase E).** `make mini-state`, `make mini` and `make demo` (`MiniRehearsal.t.sol`,
  `Demo.t.sol`) refuse before preparing anything while `reports/prereg/v1.2.sha256` is absent (F1).
  `make mini-state-fixture`, `make mini-fixture` and `make demo-fixture` run the same pipeline now on the synthetic
  fixture (state after ticks 0–45, window `--ticks 45-90 --continues`) and write only under
  `reports/tmp/fixture-window/`. They exercise the code path and carry no result.
- **One loop before F1 (P4, phase F, `39c5c30`; red-team J6-2).** `make demo-loop` runs `DemoOpenGateFixtureTest`
  (`test/integration/Demo.t.sol`): the whole synthetic fixture (ticks 1–90; never the KelpDAO tape) from the warm
  start's FR-LAB file under kind DEMO, on the Mini's topology, with the tier gate relaxed (`LabStack`'s test-only
  `permissiveLabTiers`) so that publishes reach the poke. It prints one whole loop's event hash chain (`TierChanged`
  → `setForecast` → `ForecastAck` → `RRPoked` → `RebalanceProcessed`) under the header "synthetic fixture, relaxed
  gate: a harness check, not the Mini's configuration". It is the README's first command. **Since phase G (P4,
  `0604a23`) it builds quietly:** `forge build --no-lint --quiet`, after one line saying that a first build takes
  about 6 minutes, so the compiler's warnings (about 330 lines on a first build) no longer bury the loop; a compile
  error still prints and stops `make` (checked on a cold copy). About 6 minutes from a cold build (349 s and 355 s
  measured on cold copies in phase G; 338 s in phase F), then about 10 s. It carries no result; after F1, `make demo`
  replays the KelpDAO window.
- **The Mini's topology in Foundry (P5, phase F).** `LabStack`'s `StackConfig.miniArms` (default off) deploys
  `deploy/mini.json`'s topology: vaults A and B only, allocators AC and B, the store with FR-LAB as its only source,
  RR-AC on vault A alone (handed to the RevivableLock, the Mini's RR-A), RR-B owned by FR-LAB, the Mini's funding; no
  C2, D, RR-D or FR-BASE (`test_miniArms_matchesDeployMiniJson` checks it field by field). One difference stays: FR-LAB
  keeps `F_SPLIT | F_SYNTH_INDEX` there (the test library delivers log index 0), where the Mini sets `F_SPLIT`.
  `miniArms` is committed in `bb872d8` (P5) and set in `MiniWindow._setUpWindow` in `39c5c30` (P4), so `make mini`
  and `make demo` (their fixture targets and `make demo-loop` too) run `deploy/mini.json`'s topology. `make mini`'s
  lREACT estimate prices FR-LAB's reactions at §9.1's gas, since phase G (P4, `0604a23`) its phase F column (hop A
  277,357, hop B 207,411, hop C 175,765, ack 27,367, ack + poke 92,746; phase E's values before), with each
  `PublishRequested` priced by its `FLAG_GATE_OPEN`: a publishing hop B at 236,560 without the flag (a CLOSED status or
  a windDown) and 241,758 with it (the gate-open publish); before, every publish was priced as phase E's gate-open
  publish (241,830). Each team RR reaction is priced by its class at
  `test/e2e/RRGas.t.sol`'s measured gas (`_rrGas`; §9.3, §9.4 O4); on the fixtures the tests assert
  `rrClassMismatch` = 0 (every RR reaction classed consistently with the RRs' own logs). Before phase F both targets
  ran the four-arm lab and reported A and B only.
- **Claims.** None. Captions read "REPLAY, no claims: state at 17:35 UTC computed by the identical bytecode in
  Foundry, hash committed". The kind name DEMO stays below the README fold (§11 "Labels").

### 5.6 FR-MAIN

- **Start state.** MAIN_FORWARD kind, a fresh board, and FR-LAB's committed model (`modelHash` equal).
- **Install order (orchestrator decision, phase D).** `DeployMainnet` PHASE=init sends `setKind`, then `initState`,
  then `lockConfig`, all while FR-MAIN is still paused, and `resume` last, so no Cron tick or Morpho event runs on the
  constructor's state.
- **Hash check before the lock (P5, `d527cae`).** PHASE=init refuses, before any broadcast, unless the Lasna PreRegistry
  holds every commitment the lock refers to (`script/lib/PreRegCheck.sol`):
  - PREREG (the frozen document's sha256);
  - CONFIG ×2: the `ConfigLocked` hashes of `.fr.params`, `tierParamsHash` and `modelParamsHash`;
  - MODEL: the `modelHash`, which must equal FR-LAB's warm start (D30);
  - STATE: FR-MAIN's `stateHash`.

  `SKIP_COMMIT_CHECK=true` skips the check, for rehearsals only. The Mini's wire-lasna makes the same check without
  MODEL (§5.5).
- **Funding (orchestrator decision, phase D).** PHASE=reactive requires `FR_MAIN_FUND_WEI` or `FR_MAIN_DAYS`, refuses
  less than (119 × days + 10) REACT and prints the runway. There is no default amount (the days are the user's choice,
  build plan §4 O0).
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
| `ForesightReactive._afterTick` / `_publish` | `tr = c.tier` in every mode; the `baseline ? TIER_EARNED : tr` branch is deleted. CLOSED publishes the 30-tick status with gateOpen = 0. Since phase E, `_publish` decides `P_MATERIAL` at the tier of the send, and `_onAck` pokes only while the tier is not CLOSED (TRIGGER at any tier); since phase F, `FLAG_KEEPER` goes only on a material publish (§4.1, §7.11) |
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
- **O2 fallback (Pass 2, J10; build plan §4).** If the O2 spike shows that the data word does not survive delivery
  while deliveries and gas are fine, `yPacked` moves to one storage word (`yPending`, §7.11; written in hop B, read and
  cleared in hop C; ≈ +5k gas in hop B, to be measured) and `TickContinue` keeps its ABI with `arg = 0`. Hop C reads
  the word through one seam, so the switch is local (D42). If deliveries or ≈ 290k reactions fail, split mode is not
  deployable and the step is escalated. **Not taken: O2 passed (phase H; On-chain test, O2, §9.4).** On Lasna 20 of
  20 self-subscribed deliveries arrived with the data word intact and every hop-C-sized and hop-A-sized reaction
  completed, so `TickContinue` carries `yPacked` in `arg` as above.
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
| 192..207 | **q\*_pub**: ENS (MODEL); CP1 (BASELINE, TRIGGER). The store receives min(q\*_pub, 32,768) (D43) |
| 208..223 | q\*_CP1 |
| 224..239 | q\*_LIN |
| 240..255 | θ_FRZ at commit; q\*_FRZ after maturity |

- Every forecast lane (80, 96, 144, 192, 208, 224, and 240 once q\*_FRZ is written) holds a `q15Wide` value in
  [0, 65,535] (D43); lane 240 holds θ_FRZ as int16 until maturity, as before. The code writes q\*_FRZ on the wide grid
  since D44 (2) (`ForesightTick._mature`); at `612bb0c` it still used `q15Clamped` there, against this row.
- Hop B scores every lane as min(lane, 32,768) (D44); the word itself, and so `Committed` and `Scored`, keep the wide
  lanes.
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
  `EnsParamsSet`. The constructor validates `Deployment.ens` the same way and emits `EnsParamsSet` (phase B). The
  β bound holds for every uint32, so that check never fires; it is kept.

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

**Choices made in phase B (P1, `1ba95eb`; confirmed, normative):**
- `exportState` writes the board header normalised as `initState` installs it, so `initState(exportState())` is a fixed
  point;
- the hold remainder is capped at `holdTicks`; a snapshot tier EARNED is installed as CALIBRATED with reason OK;
- the θ range is checked on all 4 markets, and `hedge` bits above 159 must be 0 (else revert);
- in TRIGGER the core tier stays CLOSED whatever the board says;
- `ConfigLocked`'s model hash encodes `ModelParams` rebuilt from storage (P5's `Commit.s.sol` must hash the same
  struct);
- **`initState` is not a continuation.** It restarts the ring, x, the flows and the EWMAs, drops pending labels, resets
  the e-process and does not carry the θ coverage counters. A warm start cut into chunks with `exportState`/`initState`
  between them therefore follows a different trajectory from one run (build plan §7).

### 7.8 Events and ABI

| v1.1 | v1.2 | Hop |
|---|---|---|
| `Forecast(tick, slot, q90, int64[5] contrib)` × M | **`Committed(uint64 indexed tick, uint256[] committed)`**: ring word 2 of each active slot, in slot order | A |
| `Scored(tick, slot, kind, y, qModel, qCP, qLIN, qFRZ, covered)` | **`Scored(uint64 indexed tick, uint8 indexed slot, uint8 kind, uint64 y, uint256 committed, bool covered)`**: the committed word with q\*_FRZ in lane 240, every lane raw (wide); the scores behind it use min(lane, 32,768) (D44) | B |
| — | **`EnsembleStep(uint64 indexed tick, uint256[] hx)`**: each active slot's hx after the update (MODEL) | B |
| `TickContinue(tick, hop)` | `TickContinue(tick, hop, uint256 arg)` | A, B |
| — | `LearnLost(uint64 indexed tick)` | A |
| `TierChanged(from, to, reason, ratio, coverage, eMin)` | unchanged ABI; ratio is report-only; INFERIOR never emitted. The WAD fields saturate at their type's bounds (see below) | B |
| `StateInitialized(stateHash, weightsHash)` | `StateInitialized(stateHash, modelHash, weightsHash)` | owner |
| `ConfigLocked(tierParamsHash, modelParamsHash, weightsHash)` | `ConfigLocked(tierParamsHash, keccak256(abi.encode(modelParams, ensParams)), stateHash)` | owner |
| — | `EnsParamsSet(EnsParams)` | owner |
| `TierView.skill` | removed | view |
| `ScoreView.loss{Model,Cp,Lin,Frz}Wad` | `loss{Pub,Ref,Esn,Frz}Wad`; block-sum lanes [pub, CP1, ESN, FRZ] | view |
| `SlotView.thetaQ24 int32[4]`, big-flow counters | `thetaQ24 int32[7]`, `hedge int32[5]`, `mix uint16[5]`; big-flow counters removed | view |
| `predictNow(i)` → (model, CP, LIN, FRZ) | → (ENS, CP1, CP2, CP3, ESN, LIN, FRZ), via the same `_commit` math; must equal `Committed`. WAD lane values, which may exceed 1e18 (D43), FRZ included (D44) | view |

**Lane values above 1 (D43, D44).** `Committed`, `Scored` and `predictNow` carry the lane values, up to 65,535 Q15
(≈ 2.0 WAD), q\*_FRZ included. Decoders must not assume a lane ≤ 32,768. Anything that stands for what the vault reads
(the publish payload, `lastQ90`, the `/live` page's published q90, D-2 and W5 below) uses min(lane, 32,768), and so
does every score: a decoder that recomputes losses, ratios, coverage or the e-process from `Scored` caps each lane at
32,768 first (min(lane, 1) in WAD), as the chain does (D44). Coverage is the same either way.

**`TierChanged`'s WAD fields.** `ratio` is uint64(ratio_Q24·10^18 ≫ 24) and `eMin` is int64(eMin_Q24·10^18 ≫ 24).
The v1.1 casts wrap silently: `eMin` above ln E ≈ 9.22 (E ≈ 10^4), `ratio` above ≈ 18.4. §4.3 cites E ≈ 3.8e9 on seen
data, so FR-MAIN can reach it. **Normative:** both saturate at their type's bounds before the cast (P2, in the D43
change). Until that lands, decoders (P6 `events.jsonl`, the `/live` page) read `eMinQ24` and `ratioQ24` from
`tierView`, never from the event.

**Matching events during the transition.** Until P1's hop work deletes the v1.1 declarations, `TickContinue` and
`StateInitialized` are overloaded and v1.2 `Scored` is declared at file level in `FRStorage.sol` (§7.11). Decoders and
tests match these three events by topic0 (keccak256 of the full signature, e.g. `FR.TICK_CONTINUE_V12`), never by name
or `.selector`.

**The network's marginal effect** at tick T (off chain, D18). Let mix\_{−net} be the same formula over CP1..CP3 only,
renormalised, with the same θ_ENS. The effect is |min(q\*_ENS, 1) − min(mix\_{−net}, 1)| in bp, both as the store
would receive them (D43; the twin's definition, [S0.1e §3]), from `Committed(T)` and the `EnsembleStep` of tick T−1.
Its sign is kept as well (a negative pull before a lock is disclosed, D38).

**Decisions flipped (W5, off chain, D38).**
- A **run** is flipped if ForesightStrategy's plan, recomputed from the run's snapshot with every q90 replaced by
  mix\_{−net} (clamped to [0, 1] as the store receives it, D43), differs in any per-market action.
- A **material publish** is flipped if `_material`, recomputed with mix\_{−net}, gives a different publish or poke
  decision.
- Reported as "N of M" per venue, next to D-2.

The vault side (`IForecastStore`, `ForecastStore`, `ForesightStrategy`) is unchanged, with no FLOOR action (D32).
Only the constant `KIND_TAPE_TEST = 3` is added.

### 7.9 Owner functions and the lock

- **Locked by `lockConfig()`:** `setTierParams`, `setModelParams`, `setEnsParams`, `initState`.
- **Allowed after the lock**, as in v1.1 [RV R20]: `freezeTwin`, `setKind`, `resetSlots`, `setFlags`, pause, and the
  RR calls.
- **`setFlags` replaces every settable bit** (`F_SPLIT`, `F_SYNTH_INDEX`, `F_KEEPER`, `F_FREEZE_BIAS`;
  `ForesightAdmin.setFlags`), so a call that turns on `F_KEEPER` must repeat the bits already set. `initState` sets
  `F_FREEZE_BIAS` when its state has a frozen head bias, as every FR-LAB state from the warm start does (`hashes.json`
  `freezeBias: true`). The Mini's FR-LAB therefore holds `F_SPLIT | F_FREEZE_BIAS` (17) after its install, and its
  keeper fallback (build plan O1) is `setFlags(21)` = `F_SPLIT | F_KEEPER | F_FREEZE_BIAS`; `setFlags(5)` would unfreeze
  the head bias of a locked instance. Read the bit back from `exportState().freezeBias` and the `FlagsSet` event. Any
  `setFlags` after the lock is a public event and is reported with the run (P0, phase F; red-team log Pass 7). O1
  passed (phase H, §9.4), so the Mini's FR-LAB keeps 17 and no `setFlags` is planned for it; the rule stands for any
  later use of the fallback.
- New owner functions go to ForesightState or ForesightViews. ForesightReactive has 1,534 B left under EIP-170 after
  phase F's keeper fix (23,042 B; 23,080 B after phase E, 22,961 B after D44), 358 B under its soft gate (§9.2).

### 7.10 Library boundary (ForesightScore/Q against the rest)

These signatures let two packages build in parallel (build plan P1/P2):
- `ForesightScore.score(uint256 T, uint256[4] memory w2s, uint256[4] memory info) internal returns (uint256 out)`.
  The signature is unchanged. Inside: losses, 7 ACI, Hedge, counters, blocks, e-process, evaluate, `Scored` and
  `EnsembleStep`.
- `ForesightScore.mixQ15(uint256 hx, uint256 w2, int256 thetaEnsQ24) internal pure returns (uint256 qEnsQ15)`: the
  §3.5 mix, returning a `q15Wide` value (D43). It is used by `_commit` and `predictNow`.
- `Q.q15Wide(int256 qQ24) internal pure returns (uint256)` (new, D43; P2), and `Q.storeWad(uint256 laneQ15)` =
  min(lane, 32,768) × `WAD_PER_Q15` (the publish payload, `lastQ90`, `_material`). Since D44 no lane uses
  `Q.q15Clamped`; it stays only as the D24 witness in tests.
- Inside `ForesightScore.labelV12` each of the seven lanes is capped at 32,768 right after it is read, and
  `_scoreOne` caps q_pub and q_CP1 before `den` (D44). The signatures above do not change.
- `ForesightScore.hedgeInit() internal pure returns (uint256 hx)` and
  `ForesightScore.hedgeRebuildCache(uint256 hx) internal pure returns (uint256)`: used by `setSlot` and `initState`.
- `ForesightScore.resetBoard(ScoreBoard storage)` (unchanged) and `resetLanes(ScoreBoard storage)` (new; b-cov).
- `Q.expNegQ24(uint256 xQ24) internal pure returns (uint256)` and
  `Q.udivHE(uint256 n, uint256 d) internal pure returns (uint256)`.

### 7.11 Layout and ABI details fixed by M0 (`625f2cc`) and phase B (`1ba95eb`; confirmed by the spec owner)

§7.1–§7.8 left these open. M0 and phase B chose them and `test/reactive/Layout.t.sol` and the P1/P2 suites pin them;
they are now normative. The FR-level twin (§10, P3) mirrors every row: its state digest depends on them.

| Item | Decision |
|---|---|
| `Layout` slot offsets from `FRStorage.SLOT` | `ens` +8 (right after `tp`; the v1.1 and v1.2 `TierParams` are both 2 slots, so `ens` does not move at the type flip); `wHash` +32 and `stateHash` +33 (right after `V`); `mk` +34 (4 × 62-slot `Market`); `boards` +282 (4 × `ScoreBoard`, one per kind, `N_KINDS = 4`) |
| `Scored` v1.2 `y` | `uint64` in WAD (10^18 = utilization 1.0), as in v1.1; §7.8 fixes only the type |
| `SlotView` v1.2 field order | v1.1's order, with `thetaQ24 int32[7]` in place of `int32[4]` (order [ESN, CP1, LIN, FRZ, CP2, CP3, ENS], as §7.3 and `InitState.theta`), followed by `hedge int32[5]` and `mix uint16[5]` (order [CP1, CP2, CP3, ESN, LIN], as §7.4), then `n`, `covered`, `nHighU`, `coveredHighU` (the published predictor's counters); the big-flow counters are dropped |
| O2 fallback word | M0 declares none. If §7.1's data-word fallback is taken, `yPending` (uint256, the pending hop C's `yPacked`) is appended as the **last** field of `Layout`, after `configLocked`, so that no offset above moves; `Layout.t.sol` adds its slot. **Not taken (phase H):** O2 passed (§7.1, §9.4 O2), so `Layout` has no `yPending` and hop C's seam reads `TickContinue`'s `arg` |
| Transition names | v1.2 types carry a `V12` suffix (`TierParamsV12`, `InitStateV12`, `SlotViewV12`, `TierViewV12`, `ScoreViewV12`, `ThetaV12`) until P1's hop work deletes the v1.1 declarations; the flip is a rename with no layout or ABI change. Events are matched by topic0 meanwhile (§7.8) |
| Ring length (phase B) | `ringLen = H + 1` in **both** tick modes (v1.1 used H): hop C, or a one-hop tick's learning step after the publish, still reads the matured commitment of T − H after ring slot T is written. `Market.ring` is declared with 17 entries (H ≤ 16); the 62-slot `Market` of §7.4 is unchanged |
| `mixQ15`'s empty cache (phase B) | an all-zero m cache is read as uniform (m_i = 1, den = 5), §3.5; unreachable for an active slot. The twin needs nothing for it |
| `hx` cache rebuild (phase B) | `hedgeRebuildCache` reads a lane with v ≥ 0 as 0 (m = 32,768) and writes bits 240..255 as 0 |
| Theta word spare bits (phase B) | `labelV12` keeps bits 248..255 of the theta word as they are |
| `EnsembleStep` (phase B) | emitted inside `score` (MODEL) for every active slot, with the slot's stored hx when its label was dropped; order in §3.7 |
| Store value (phase C, D43) | `Q.storeWad(lane)` = min(lane, 32,768) × `WAD_PER_Q15` is the only setForecast payload (`ForesightReactive._publish`); the windDown path resends `lastQ90`, which is only ever written from store values; `_material` (TRIGGER's 2 pp test included) compares `storeWad(lane)` with `lastQ90` |
| Scoring cap (phase D, D44) | `labelV12` reads each lane and applies `if gt(q, 0x8000) { q := 0x8000 }` before any use: pub (bit 192), CP1 (208), ESN (144), FRZ (240), LIN (224), CP2 (80), CP3 (96); `_scoreOne` caps qP and qC before `den += 9·\|qP − qC\|`. `Scored` still carries the raw word (lane 240 = the wide q\*_FRZ); the commits, `mixQ15`, the ACI offsets, `storeWad`, `lastQ90` and `_material` are unchanged. Pinned by `test_d44_lockedMarket_noLossAtOrAboveOne` and `testFuzz_d44_scoreIsTheStoreValueScore` (`Score.t.sol`) and `test_d44_frzWide` (`Commit.t.sol`) |
| q\*_FRZ (phase D, D44 (2)) | `ForesightTick._mature` and `ForesightViews.predictNow` use `Q.q15Wide`; a frozen head with bias 1.5 gives `predictNow` FRZ = 1.5e18 and `Scored` lane 240 = 49,152 |
| The FR-level twin's switch (phase D) | `twin/frq.ts` mirrors D44 behind a switch whose default is D44 (scoring cap and wide FRZ on), to match the bytecode (§10); done in `90c97a7`, with a d43 mode for `612bb0c`'s files |
| Publish materiality, the ack's poke and the keeper flag (phases E and F, P1; §4.1) | `_publish` computes `material` before the flags (phase F; phase E computed it just before its `try`): the trigger includes `P_DELTA`, `P_TIER` or `P_WIND`, and (`tr ≠ TIER_CLOSED` or `mode == MODE_TRIGGER`), with `tr` the tier at the send. `P_MATERIAL` is set from it. `_requeue` keeps its triggers (a publish sent material is resent with `P_DELTA`, a windDown with `P_TIER \| P_WIND`) and the resend goes back through `_publish`, so it is judged at the tier of the resend. `_onAck` keeps its early returns; only a material Stored or Clamped ack reads the tier and mode (one warm SLOAD of the core word, `Pack.tierAndMode`) and calls `_poke` only if `tr ≠ TIER_CLOSED` or `mode == MODE_TRIGGER`; otherwise nothing is attempted (no `RRPoked`, no `RRPokeSkipped`). No new `RRPokeSkipped` reason and no interface change. **Phase F (P1, `b74985d`):** `FLAG_KEEPER` and the `KEEPER_GAS` callback limit are set only when `material` is true and `F_KEEPER` is on (the gas limit reads `flags & FLAG_KEEPER ? KEEPER_GAS : st.gasLimit`); every other publish carries no `FLAG_KEEPER` and uses `st.gasLimit`. `ForecastStore` is unchanged and does not read `GATE_OPEN`; it pokes when the callback executes, so the keeper channel is judged at the send only (a gate-open material publish whose callback executes after the instance closed still pokes once; §4.1). Pinned by `test/reactive/ClosedGatePoke.t.sol` (19 tests since phase G), `Publish.t.sol`'s `test_keeperFlag_raisesTheGasLimitAndFlags`, `Pack.t.sol`'s fuzz of `tierAndMode` against Solidity's layout, `test/e2e/UnhappyPaths.t.sol` (the windDown test and `test_keeperFallback_windDownAfterAnIntegrityStrike_storeNeverPokes`) and `test/vault/ForecastStore.t.sol`'s `test_keeper_closedGatePublishesAsFrSendsThem_neverPoke` |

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
  (time-weighted idle). **Every winner-rule outcome is a point estimate** (Pass 2, S5). Stuck-minutes are close to
  count data: each episode is capped near 60 min, and per-episode values fall in {8, 15, 32, 45, 51, 59, 60}. Each
  comparison is reported with the number of episodes with stuck time, the number that differ, and an exact sign test
  on the differing episodes [RT2 S5].
- **Externality** is shown next to every verdict, one-sided and net [C §8].
- **Action sets differ** (Pass 2, S6, [FO]). C2 runs STATIC with PREPOSITION by rule, so it may deallocate toward its
  floor. B and D are TRIM-only unless EARNED, which does not open. In the sketch the same static floor restricted to
  TRIM (C2T) had 152 stuck-minutes against C2's 47 at 1× (1,009 against 625 at 5×) [RT2 S6]. "C2 against B" therefore
  compares the action set as well as the floor's source. The arms test the gate, PREPOSITION and the floor, not
  forecasting: B and D@0.15 are identical in 397 of 398 bank-clean episodes [RT2 S6]. Stuck-vs-idle frontiers across
  floors are reported instead of single tuned points (PREREG D-6).

**Venues.**

| Venue | Arms | Status |
|---|---|---|
| Research twin (vault sketch) | A, E (twin), C2, D (0.01), B, B-PRE, D@0.15 | done [C §8]. **Re-run with E_chain and D at 0.15 as information: done** [S0.1e §10] (`vault_v12.py`, DECLARE-3): every S0.1c and red-team number reproduced; E_chain − A +152 stuck-minutes at 1×, 3 of 8 differing episodes favour E_chain, p = 0.73; no forecast arm meets the winner rule; B and D@0.15 differ in 1 of 398 episodes. The only comparison meeting every condition of C8's rule, C2 − C2T at 5× (−384, 8 of 8, p = 0.008), compares two static floors (action sets), not forecasting; seen data, descriptive. D@0.01 is dropped from verdicts (a degenerate idle match) [RT2 S6] |
| Research twin, S0.1d floor study | A, E, C2, static frontier S(0–0.50), F-ENS, F-CPG, F-NOW, FW-ENS, FW-CPG | done [FL]: no dynamic floor beat the static frontier at matched idle; seen data, descriptive |
| Foundry `make reproduce` (full KelpDAO day, 1×) | run 1: slots {A, C2, D, B}; run 2: slot 1 = **E** instead of C2 | build plan P4. E is compared with run 2's A |
| Mini (Lasna → Base Sepolia, DEMO, ticks 250–370) | A, B; RRs on the team's `watchMarkets: []` (D34) | build plan O4 |
| `make demo` (Foundry, zero wallet) | A, B, as the Mini | build plan P4 (D35) |
| Official on-chain lab (post-deadline, if funded) | A, C2, D, B (v1.1 topology; E needs a fifth triplet, which is v1.3) | build plan O6 |

---

## 9. On-chain budgets

### 9.1 Gas gates (M = 3; asserted in `test/reactive/Gas.t.sol`; prototype values [A §0.2, §9.3])

Measured columns: **after D44** (phase D, Sol-A, committed in `9ab6f56`), **phase E** (P1's closed-gate poke fix,
§4.1, committed in `68083bd`) and **phase F** (P1's keeper-flag fix, §4.1, committed in `b74985d`; measured by P1 on
the phase F tree and re-run by P0 with the same values; the current values). Phase C's values (`612bb0c`, D43) are in
this table as committed at `96e4d15`, and phase B's (`1ba95eb`) as committed at `5ba911f`.

| Path | Gate | Target | Prototype (H = 8) | After D44 (phase D, `9ab6f56`) | Phase E (poke fix, `68083bd`) | Phase F (keeper flag, `b74985d`) |
|---|---|---|---|---|---|---|
| Hop A max (lab clock) / gate open | ≤ 300,000 | ≤ 290,000 | 284,481 (M) | 277,357 / 276,211 | 277,369 / 276,223 | **277,357 / 276,211** |
| Hop A after a missing tick | ≤ 300,000 | | 286,680 (M) | 283,192 | 283,204 | **283,192** |
| Hop B, no publish / completing a block | ≤ 300,000 | ≤ 285,000 | 226,011 (M, with CAL; NI cheaper ≈ −4k E; + `EnsembleStep` +2.7k E) | 207,378 / 207,378 | 207,454 / 207,454 | **207,411 / 207,411** |
| Hop B with publish / opening tick / gate-open publish | ≤ 300,000 | ≤ 285,000 | 268,067 (M) + 2.7k (E) | 236,554 / 258,558 / 241,800 | 236,638 / 258,588 / 241,830 | **236,560 / 258,554 / 241,758** |
| Hop B downgrade + windDown: gap path (no labels) / coverage downgrade at a block close (3 labels, `closeBlock`, `TierChanged`, windDown; asserted against 285,000 since phase C) | ≤ 300,000 | ≤ 285,000 | 117,886 (M) | 132,071 / 254,543 | 132,160 / 254,632 | **132,092 / 254,564** |
| Hop C / first learning hop C / first scoring hop B | ≤ 300,000 / < 760,000 / < 760,000 | | 177,330 / 237,669 (M) / — | 175,765 / 240,267 / 237,907 | 175,777 / 240,279 / 237,983 | **175,765 / 240,267 / 237,940** |
| Cron100 A / B / C (FR-MAIN) | ≤ 300,000 each | | 248,141 / 242,715 / 170,314 (M) | 248,646 / 237,365 / 170,110 | 248,658 / 237,449 / 170,122 | **248,646 / 237,371 / 170,110** |
| FR-BASE one-hop, gated / opening tick | ≤ 456,000 | | 226,282 (M) | 215,571 / 244,532 | 215,656 / 244,563 | **215,577 / 244,528** |
| FR-E one-hop (TRIGGER) | ≤ 456,000 | | ≈ 220k (E: BASELINE without `evaluate` and e-process) | 219,394 | 219,460 | **219,422** |
| One-hop MODEL, M = 3 (tests only) | < 760,000 | | 551,923 (M) | 564,605 | 564,690 | **564,611** |
| One-hop MODEL, M = 2: steady / gate open | report (≤ 456,000 if supported) | | ≈ 427k (E) | 435,417 / 442,157 | 435,527 / 442,213 | **435,449 / 442,141** |
| One-hop MODEL, M = 2: opening tick (block close, tier change and publish in one reaction; **report-only row**) | report; < 760,000 asserted | | — | 459,031, 3,031 over 456,000 (phase B: 457,495, 1,495 over; phase C: 461,273, 5,273 over) | 459,087, 3,087 over | **459,053, 3,053 over 456,000** |
| ForecastAck + RR poke / plain ack | ≤ 150,000 / ≤ 40,000 | | 96,836 (M) / 27,104 (v1.1) | 92,524 / 27,366 | 92,759 / 27,379 | **92,746 / 27,367** |
| Morpho event (max, Supply) / Aave update | ≤ 100,000 / ≤ 40,000 | | unchanged code | 71,491 / 27,882 | 71,503 / 27,894 | **71,491 / 27,882** |

**Phase E (P1, measured; every gate holds).** The fix adds one local in `_publish` and, on the ack path that may poke,
one warm SLOAD of the core word (`Pack.tierAndMode`): ForecastAck + RR poke +235, plain ack +13. Hop B's rows (Cron100
B included) move by +30 to +89 and the one-hop rows by +31 to +110. Hop A, hop C and the event rows move by +12 or +13
(own-adapter Supply 29,646 → 29,658, AccrueInterest 42,822 → 42,834), and the unrouted log by +7 (5,722 → 5,729). The
uniform +12 on paths the change does not touch, and
ForesightTick's +12 B, come from the via-IR compiler's layout, not from new logic (P1: putting the tier check in `_poke`
instead gave the same numbers within 3 gas and 2 B).

**Phase F (P1, `b74985d`; every gate holds; P0's re-run of `Gas.t.sol` and `Sizes.t.sol` on the phase F tree gave the
same values).** `material` moves before the flags and the callback gas limit reads `FLAG_KEEPER`. Against phase E:
ForecastAck + RR poke −13 (92,746), plain ack −12 (27,367); hop B's rows −34 to −78 (Cron100 B −78); the one-hop rows
−34 to −79 (FR-BASE gated −79, FR-E −38, the M = 2 opening tick −34, now 3,053 over 456,000). Hop A, hop C, Cron100 A
and C and the event rows move by −12 or −13 (Morpho first after a tick 69,823, Borrow 65,652, Withdraw 67,716, Repay
69,542, Liquidate 66,071, own-adapter Supply 29,646, AccrueInterest 42,822) and the unrouted log by −7 (5,722): the
paths the change does not touch are back at their after-D44 values, so the uniform +12 that phase E's via-IR layout
added is gone (ForesightTick's size stays at 20,114 B). `Gas.t.sol` runs with `F_KEEPER` off, so no keeper-on publish (the 3.0M callback) has a measured
figure; a reaction's gas does not depend on the callback gas limit it requests. **A bias of the method, upward only
(P5, phase F):** `Gas.t.sol`'s `_deliver` ABI-encodes the record inside the measured window, so a figure can include
the test frame's own memory growth. In P5's RR harness the same pattern added about 1k gas, and about 48 more per
measurement as a loop went on, until the calldata was encoded before the window (its calibration residual fell to 353
gas; `test_gas_harnessCalibration` here reports 1,294). It can only overstate FR gas, so every gate above stands;
moving the encoding out is an optional request to P1.

**Library gates (P2; `ScoreHarness`, per call; build plan P2).**

| Call | Gate | Phase C (`612bb0c`) | After D44 (phase D) |
|---|---|---|---|
| Per valid label, MODEL (`labelV12` + Hedge + the theta and hx words' cold SLOAD/SSTORE) | ≤ 17,500 (regression bound, Pass 4) | 17,075 | **17,209** (291 to spare). The original ≤ 14,000 is not met; accepted at SOL-V2 (Pass 4): 10,109 of it is the two words the §7.3/§7.4 layout fixes |
| Per valid label, BASELINE | ≤ 14,000 | 5,813 | **5,840** |
| E-process step, per scored tick | ≤ 13,000 | 12,466 | **12,466** |
| `evaluate` / with a tier change (report: includes the `TierChanged` emit) | ≤ 6,000 / report | 3,370 / 8,505 | **3,370 / 8,505** |
| `mixQ15` | ≤ 1,000 | 792 | **792** |
| `scoreV12` with 3 labels (report) | — | 99,163 | **99,705** |

Phases E and F change no library code (`Q`, `ForesightScore`), so these rows were not re-reported in either phase.

**Phases B–F (measured).** Every gated row is met with no cut, so the cut orders below were not applied. D43 (phase C)
swapped `q15Clamped` for `q15Wide` and added one `min` at the publish; D44 (phase D) adds the scoring cap (one `min` per
scored lane in `labelV12`, two in `_scoreOne`) and puts q\*_FRZ on the wide grid: about +400 gas on hop B, +3 on hop A
and hop C, and +134 per MODEL label. P1 re-measured every row after each change landed (done). **The one-hop M = 2
path stays the second O2 fallback only with the hop-B cut order below applied** (consolidate `Scored`; make
`EnsembleStep` view-only), re-measured under 456,000 before it is used. It is not needed: O2 passed (phase H, §9.4);
its measurements stay recorded. As measured after D44, its opening tick is over
by 3,031; it moved from 461,273 because the fixture's path changes when the scored losses change. After phase E's poke
fix it is over by 3,087 (459,087), and after phase F's keeper fix by 3,053 (459,053).

**The D11 seed's gas (M0, measured).** The prototype values above predate the seed. With the D11 seed the brain's step
frame went from 11,673 to 11,884 gas, which adds ≈ +630 to +660 gas to hop A at M = 3. On the v1.1 code (H = 16) hop
A's max went from 291,175 to 291,808 and hop A after a missing tick from 299,036 to 299,698, 302 gas under the 300k
gate; hop B did not change. P1 budgets ≈ +650 gas over the prototype's hop A values against the 290k target, and
applies the cut order below early if the v1.2 hop A approaches it. (For reference, v1.1's one-hop path at H = 16 is
526,123 at M = 3 and 406,128 at M = 2; the v1.2 one-hop M = 2 values are in the table above.)

**If hop A passes 290k**, apply the cut order of [A §9.3]:
1. inline f2's log2;
2. stop the `ns`/`pj` work in `Mirror`;
3. drop the below-tolerance `MirrorDrift` event (lab).

**If hop B passes 285k:**
1. consolidate `Scored` per tick;
2. make `EnsembleStep` view-only (D18 then falls back to views).

### 9.2 Sizes (EIP-170, 24,576 B)

| Artifact | v1.1 (M) | After M0 (M, `625f2cc`; v1.1 code + the seed and stubs) | v1.2 estimate | Phase C (`612bb0c`, D43) | After D44 (phase D, `9ab6f56`) | Phase E (poke fix, `68083bd`) | Phase F (keeper flag, `b74985d`) | Soft gate |
|---|---|---|---|---|---|---|---|---|
| ForesightReactive | 23,362 | 23,362 | ≈ 23,250 | 22,961 | 22,961 | 23,080 | **23,042** | ≤ 23,400 |
| ForesightTick (includes ForesightScore) | 18,580 | 18,580 | ≈ 20,000 (≈ 20,900 in [A §0.3], minus the D3/D4 cuts) | 20,040 | 20,102 | 20,114 | **20,114** | ≤ 22,500 |
| ForesightAdmin | 22,468 | 22,414 | ≈ 23,150 | 22,301 | 22,301 | 22,301 | **22,301** | ≤ 23,400 |
| ForesightState | 4,156 | 4,156 | ≈ 6,500 (+ modelHash, b-cov) | 6,253 | 6,253 | 6,253 | **6,253** | ≤ 12,000 |
| ForesightViews | 5,064 | 5,064 | ≈ 7,000 (+ `exportState`) | 7,477 | 7,436 | 7,436 | **7,436** | ≤ 12,000 |
| ForesightBrain | 11,330 | **11,359** (+29 B: the D11 seed's immediates are longer) | 11,359 (no v1.2 change) | 11,359 | 11,359 | 11,359 | **11,359** | — |
| Mirror | — | — | — | 4,761 | 4,761 | 4,761 | **4,761** | — |

Every artifact is under EIP-170 and every soft gate holds after phase F: ForesightReactive is 358 B under its soft
gate and 1,534 B under EIP-170 (phase E: 320 B and 1,496 B). Phase F changes only ForesightReactive (−38 B). Phase B's
column (`1ba95eb`) is in this table as committed at `96e4d15`.

### 9.3 Fees (100 gwei × (gas + 100k) per reaction)

| Item | Gas-equivalent | Fee |
|---|---|---|
| Lab tick (A + B + C), no publish | 284.5k + 226.0k + 177.3k + 300k ≈ 988k | ≈ 0.099 lREACT (v1.1 ≈ 0.079; +26% [A §0.2]) |
| Lab tick with a publish | ≈ 1,030k | ≈ 0.103 |
| FR-MAIN tick (Cron100) | 248.1k + 242.7k + 170.3k + 300k ≈ 961k | ≈ 0.096 REACT |
| FR-BASE / FR-E tick (one hop) | ≈ 326k / ≈ 320k | ≈ 0.033 / 0.032 |
| Morpho event / Aave update / ack + poke | 66–74k / 28k / 97k (+100k) | ≈ 0.017 / 0.013 / 0.020 |
| Comparison only (D40): a rule-only (BASELINE) mainnet instance, per day | ≈ 0.033 × 1,067 ticks + ≈ 16 events | ≈ 51 REACT/day, against FR-MAIN's ≈ 119 |
| Team RR reaction (the Mini's RR-A and RR-B, the team's unmodified `ReallocationReactive`; measured in phase F, P5, `test/e2e/RRGas.t.sol`) | 5.5k (a dust flow) to 78.9k (an ack timeout and resend) (+100k) | ≈ 0.0106 to 0.0179 lREACT; typically 0.0117 (a quiet Cron1000), 0.0146 (a vault flow that sends), 0.0121 (an ack) |

With the hops measured after phase F (§9.1) the lab tick is 277.4k + 207.4k + 175.8k + 300k ≈ 961k (≈ 0.096 lREACT)
and the FR-MAIN tick 248.6k + 237.4k + 170.1k + 300k ≈ 956k (≈ 118 REACT/day with events), within the estimates'
rounding (phases B to E gave the same). FR-LAB's poke of RR-B (47,917 gas when it sends, 14,973 with a request in
flight; P5) runs inside FR-LAB's ack reaction, so it is part of §9.1's ack + poke row and has no fee of its own. The quoted ≈ 119 and ≈ 51 stay until FR-MAIN's burn is measured (pitch K20).

### 9.4 Token budgets per step (details and pass criteria: build plan §4)

| Step | Estimate | Basis |
|---|---|---|
| O1 S0.2 nested poke (10 pings) | 0.52 lREACT net after teardown (fork rehearsal, measured); < 0.01 Base Sepolia ETH. **Passed on chain (2026-12-03; On-chain test, S0.2):** of 11 pings, 10 of 10 poked loops closed with a passing status (`NoOp` or `Cooldown`, the ack seen; 1–2 s from ping to callback, 5–9 Base Sepolia blocks of 200 ms), 1 ping was skipped by SpikePoker's own min gap, and none failed or stayed open (`reports/s02-loops.json`: "S0.2: pass (10 passing, 10 needed)."). Torn down in Lasna block 9,859,197: the spike RR paused and owned by the deployer again; 1.1076523 lREACT withdrawn from the RR and 1.7593775 from the poker to the deployer. The keeper fallback (build plan §4, O1's fail path) is not needed for the Mini; it stays in the code (§4.1) | [OPS §0, §8], `reports/deployments/spike-s02.json`, `reports/s02-loops.json`, `ops/loops.ts`; teardown: `broadcast/00_SpikeNestedPoke.s.sol/5318007/run-1796306526496.json` |
| Mini base on Base Sepolia (allocators, vaults, store) | 0.0254 ETH (rehearsal); **deployed** (`reports/deployments/mini-base.json`) | commit `96c5dbb`, `e9d502f` |
| O2 TickContinue-with-data spike | Estimate < 1 lREACT. **Passed on chain (On-chain test, O2; Lasna, 2026-12-03; block times: deploy 13:36:55, deliveries 13:38:13 to 13:54:49, stop 14:02:40 UTC):** TickContinueProbe `0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3` (`reports/deployments/spike-o2.json`), deploy tx `0xd939def5145f37124d76132a384405cdd76246018ca3c7f13ae5417768d312cf` (block 9,857,829), Cron100 ticks 1–10: `received` 20, `bad` 0 (the data word intact every time); the least gas burned was 183,113 by the hop-C-sized reaction (target 180,000) and 293,357 by the hop-A-sized one (target 290,000), with about 832,578 gas available at each reaction's entry; both deliveries of a tick landed in one Lasna block (9,857,902 to 9,858,802, every 100 blocks), two blocks after that tick's Cron100 log. After tick 10 the probe unsubscribed its own cron inside `react()` (`CronReleased(true)`, block 9,858,901). Stop tx `0xd7c7f78511d1f34a9b3ee8ab265d9b28459a5f0fcbb91be4687960cab1a96ba0` (block 9,859,231): the self-subscription dropped, 0.6144937 lREACT returned to the deployer, the 0.05 margin left in the probe. **Measured cost:** deploy gas 805,811 at 100 gwei ≈ 0.08 lREACT, stop 44,179 gas ≈ 0.004; of the 1.5 lREACT sent with the deploy, ≈ 0.84 paid the reactions; net ≈ 0.97 lREACT out of the deployer, 0.05 of it still in the probe. P1's hop work did not wait for it (D42). The probe emitted both continuations from its cron reaction; a continuation emitted from a continuation's own reaction (hop B to hop C) first runs on chain in the Mini (O4), and PREREG D-8 reports lost hops. No v1.2 contract is deployed yet (O3–O5) | `broadcast/00_SpikeTickContinue.s.sol/5318007/` (`run-1796305017522.json`, the deploy; `run-1796306562285.json`, the stop); the probe's `received()`, `bad()`, `emitted()`, `cronOn()` and its `Received` logs, read back without a key in phase H; [OPS §0.4] O2. The estimate: 3 reactions per tick × ~20 ticks at ≈ 0.04 |
| O3 PreRegistry + commits on Lasna | < 1 lREACT | v1.1 contract |
| O4 Mini (121 ticks; FR-LAB, RR-A, RR-B) | FR-LAB ≈ 12 (ticks) + 5–10 (events) + ≈ 1 (acks/pokes); **fund 35 lREACT**; ≈ 0.05 Base Sepolia ETH for the run (budget 0.1). **The RRs, measured (phase F; P5; fee by §9.3's rule):** a Cron1000 with no send 17,268–19,996 gas (≈ 0.0117–0.0120 lREACT), one that sends 51,062–51,334 (≈ 0.0151), an ack timeout and resend 78,901 (≈ 0.0179); a vault flow that sends 43,778–46,048 (≈ 0.0144–0.0146), one that only marks dirty 13,288 (≈ 0.0113), a dust flow 5,522 (≈ 0.0106); the ack of the request in flight 20,928, or 26,228 after a timeout (≈ 0.0121 / 0.0126), a repeated ack 10,002 (≈ 0.0110). With `watchMarkets: []` (D34) the Mini's RRs get no Morpho reactions. Over the window (≈ 8,938 Lasna blocks) each RR sees about 9 Cron1000 reactions, ≈ 0.105 lREACT; each depositor withdrawal that triggers a run adds ≈ 0.027 (the flow and its ack), and each run of vault B that FR-LAB pokes ≈ 0.012 (RR-B's ack). **From the moment it is wired, an idle RR burns about 1.0 lREACT a day** (P5's count: 79.8 Cron1000 reactions a day at ≈ 0.0117, plus ≈ 0.0155 more for each of the 5 heartbeat runs a day, the sending cron and its ack), so the 2 lREACT per RR in `deploy/mini.json` lasts about 2 days: wire RR-A and RR-B at most about a day before the window, or top them up; an RR that runs dry can be blacklisted by the network until its `coverDebt` is paid. `make mini`'s estimate (P4) assumed 50,000 gas (0.0150 lREACT) for every RR reaction in phase E: quiet crons, flows and acks cost less, a sending cron a little more and a timeout 0.0179. Since phase F (`39c5c30`) `make mini` prices each RR reaction class at the measured figure (`MiniRehearsal.t.sol` `_rrGas`; a late ack and an ack that resends, not measured, at 26,228 and 78,901), on `deploy/mini.json`'s topology (`miniArms`, `bb872d8`); on the fixtures the tests assert `rrClassMismatch` = 0 | §9.3; `test/e2e/RRGas.t.sol` (the method of §9.1: each log delivered in its own transaction, intrinsic and calldata gas subtracted, calibration residual 353 gas; RR-A and RR-B give the same figures; Foundry, not Lasna); v1.1 Mini: ≈ 5.6 lREACT of events in 56 onset ticks [OPS §7]; frames ≈ 1M gas each [LAB §9] |
| `make demo` (D35) | 0 | Foundry |
| O5 FR-MAIN | ≈ 0.096 × 1,067 ticks/day ≈ 103 + events (≈ 300 Morpho × 0.017 + 874 Aave × 0.013 ≈ 16) ≈ **119 REACT/day**; 7 days (PREREG C1's MAIN-FORWARD look) ≈ 840 REACT; store-main 0.01 ETH on Base. **The number of days is conditional:** it is set by the judging window, which the user has not yet confirmed (build plan §4 O0). `DeployMainnet` PHASE=reactive refuses less than (119 × days + 10) REACT and has no default (§5.6) | §9.3; event counts [S11 header] |
| O6 Official lab (A, C2, D, B; post-deadline) | FR-LAB ≈ 1,080 × 0.099 + ≈ 17 ≈ 124; FR-BASE ≈ 52; RRs ≈ 10–15: **≈ 190 lREACT**; ≈ 4B gas on Base Sepolia | §9.3; [ARC §8.3], [LAB §9] |
| Removed: on-chain July warm-up | −≈ 420 lREACT | [OPS §4], D10 |

---

## 10. The FR-level twin (R12)

**Goal.** Given the same reaction log, the twin reproduces every event FR emits and every state word FR stores, bit
for bit. It reuses `twin/brain.ts` for the six brain kernels [A §3.7].

**Files:** `twin/fr.ts`, `twin/frq.ts`, `twin/frTrain.ts`, `twin/warmStart.ts` (a cross-check of `make warmstart`,
not the source of the hash), `test/twin/FRTraceWarmStart.t.sol`, `test/twin/FRTraceEvents.t.sol` (phase E),
`test/ts/fr.test.ts`; still to write:
`twin/frVectors.ts`, `twin/frReplay.ts`.

**Scope**, everything between the LogRecord and storage, in v1.2's built configuration only:

| Area | Covered |
|---|---|
| Event path | `Mirror` decode, the mirror, the guard, the accumulators and the event word |
| Hop A | init, resync, EWMAs, core features, step, predict, `_commit` with the mix, strata, ring |
| Hop B | mature, FROZEN on `FEAT_MASK`, loss10, 7 ACI, Hedge, counters, blocks, e-process, evaluate, `_material`, `yPacked`; the §3.7 event order |
| D43, D44 | `q15Wide` lanes (lane 240's q\*_FRZ included), the wide `mixQ15`, the store value min(lane, 32,768) in the publish payload, `lastQ90` and `_material`, and the scores on that value (the seven losses, block sums, Hedge losses, e-process `den`); `twin/frq.ts`'s D44 switch on by default |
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

**Status (phase D, `90c97a7`; phase E, `d0b77a8`).**
- **The warm start is reproduced.** `twin/warmStart.ts --check` (`make twin-check`) replays july-train (5,400 ticks)
  in both semantics modes: d44, the default and the bytecode's, and d43, against `612bb0c`'s files kept in
  `reports/twin/d43-612bb0c`. It compares the result with that mode's Foundry reference
  (`reports/twin/warmstart-check.json`, `allEqual: true` in both modes):
  - every hash equal: the configuration, seed and tape hashes, and each instance's `stateHash`, `modelHash`,
    `weightsHash` and its `StateInitialized` and `ConfigLocked` hashes. P3's "35 of 35 checks per mode" (`90c97a7`)
    counts the checker's hash comparisons: the 6 shared ones (`tierParamsHash`, `modelParamsHash`, the seed, the tape
    id, the tape hash and its schedule hash), 9 per instance for each of the three instances (`stateHash`,
    `modelHash`, `weightsHash`, the three `StateInitialized` hashes and the three `ConfigLocked` hashes) and the
    storage dump's line count and chain hash (recounted from `reports/twin/warmstart-check.json`: 34 of the 35 are
    hashes). The d43 mode still has these 35; since `d0b77a8` the d44 mode has 47, all equal, the 12 more being the
    event chains below (per instance: the window's event count and hash, the install chain's count and hash);
  - each instance's 68 `InitState` words;
  - 48 of 48 compared `summary.json` fields per instance (`pokes` and `publishes` are not twinned);
  - the per-tick storage dump: 16,203 of 16,203 lines (`F_MATERIAL` masked), with an equal chain hash.

  So this section's warm-start item ("`twin/warmStart.ts` must give the same `stateHash` and `modelHash` as
  `make warmstart`") is met. P4's phase E rerun changed only `summary.json`'s `pokes`, which the twin does not cover,
  and `make twin-check` still passes (§5.3).
- **TrainSteps.** `twin/frTrain.ts` recomputes all 5,392 july-train `TrainStep`s given the reservoir state x read from
  storage. A `TrainStep` cannot be recomputed from logs alone: x is in no event. It is a function of every event the
  instance saw, and outside the full twin it can be read only from the ring slot in storage.
- **The model path's events are reproduced on july-train (phase E, P3, `d0b77a8`; d44 mode).** Per instance, from
  h = 0, h ← keccak256(h ‖ topics ‖ data) over the logs of 11 event types (`Committed`, `EnsembleStep`, `Scored`,
  `TierChanged`, `TrainStep`, `TickContinue`, `LabelDropped`, `IntegrityStrike`, `MirrorDrift`, `ReorgSuspected`,
  `LearnLost`) in emission order, from `openTape` (TapeTick 0 and every reaction it causes) through the tape's last
  `advance()` and its reactions. The twin's chains equal Foundry's (`test/twin/FRTraceEvents.t.sol`, which runs only
  with `TWIN_EVENTS=1`; fixture `reports/twin/foundry-events-julytrain-d44.json`, made on the phase E code) for all
  three instances, with equal counts per type: FR-LAB 43,181 events, FR-BASE 27,005, FR-E 26,981. The install chains
  are equal too (FR-LAB's `freezeTwin`, then each instance's exported state installed on itself: 29, 28 and 28 events).
  The publish path's logs (`PublishRequested`, `AckReceived`, `RRPoked`, `RRPokeSkipped`, the timeouts, the Callback
  requests) and `RebalanceObserved` are counted on the Foundry side and never folded (2,011, 2,083 and 655); no
  `ReactFailed`. Phase F changes only the publish path's flags and gas limit with `F_KEEPER` on, which the warm start
  does not set, so no model-path event moves.
- **Not covered yet.** The publish path (triggers, materiality, timeouts, the ack and the poke, and since phase F the
  keeper flag) is not twinned (**R12 stays open**); the kernel vector sets and the fault traces are not written;
  `frReplay --trace-hash` does not exist.
- **Wording until R12 closes.** Judge-facing text may state the scoped fact, with its scope in the same sentence: "the
  TypeScript twin reproduces the warm start's hashes; its publish path is not covered yet". It never says "bit-exact
  twin" or "recomputed locally" for an FR-level quantity (§11, item 5).

---

## 11. Claims policy (binding for README, video, dashboard, pitch and PREREG prose)

The research overrides the pitch [P §3] where they disagree (D15, D16). PREREG `docs/PREREG.v1.2.draft.md` holds the
verdict rules; this table holds the wording. **Pass 2 (2026-12-03)** rewrote this section after the judge and
statistics red teams and the S0.1d floor study ([RT2], [FL]; red-team log Pass 2).

**Numbers.** Every number quoted to judges also appears in `research/v12/prereg_numbers.json` with its source path or
transaction hash, and the claims lint checks it (J13). Numbers from older configurations (v1, v2, S0.1b) carry their
study label or are left out of judge-facing text. The bank is "bank-v0, 702 mined episodes"; the v1.2 numbers use
bank-clean (687 episodes, 398 calendar clusters) and bank-causal (195, 135). Bank-clean is calendar-overlap-free, not
causal: about 492 of its episodes predate July and are forecast from a state that learned on July [RT2 S13]. Bank
week-block CIs are quoted with §5's ISO-week grouping (D39). Twin numbers carry "in our simulation(s)" or their study
label (S0.1c, S0.1d, S0.1e). **Canonical labels for the chain-semantics recomputation** (binding in every file;
hash-locked DECLARE files keep the text they were hashed with): "S0.1e (chain-semantics recomputation, spec D24, seen
data, descriptive)" for the declared D-9 run (S0.1e §9: 0.833, log10 E 0.19; it describes the superseded clamp), and
"S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)" for the redesign (S0.1e §14,
§16, §17). Never the float-twin label on either. Every post-hoc number also says "post hoc" in its own sentence.

**Labels (D36, J19).** Every judge-facing result row carries one of five labels: **Live** (the mainnet shadow),
**On-chain replay** (the Mini), **On-chain test** (a testnet check of one mechanism with no tape, such as S0.2's
transport or O2's split-tick delivery, "On-chain test, O2"; it says nothing about protection), **Foundry** or
**Twin**. Internal names stay below the README fold and out of the video: HALLA, b-cov, G1, CP1–CP3, TAPE-TEST,
DEMO, TRIM, FR-E. Above the fold the wording is plain: "the ensemble", "the tuned rule", "the replay (no claims)",
"what a run holds back".

**May be said** (with the numbers and their sources):

| Claim | Wording and numbers |
|---|---|
| The blind spot (fact about the team code) | "The team's allocator never reacts to other lenders leaving its markets (D9); with its shipped config it reacts to the vault's own flows and a 4.8 h heartbeat." [TEAM via P §1.1]. Never "the RR ignores Supply/Withdraw" |
| What Foresight adds mechanically | "It watches those withdrawals with a self-influence guard and pokes the team's own scheduler, unmodified. This part needs no AI." Gated in B and D (no poke while CLOSED); always in E (lab only). Never "the AI sees supply runs" (J12) |
| Lead time (J4) | "The forecast looks about 11 minutes ahead, less than the team's 12-minute minimum gap between runs, so it gives no warning; 633 of 701 bank crunches are faster than one gap. Its only role in a run is how much the run holds back." [S01], §4.5 |
| What reacting alone did | "In our bank simulation, poking the team's Equalize on supply runs, with no withdrawable floor, did not reduce stuck time: +199 stuck-minutes (95% CI −76 to +501; 3 of the 8 episodes that differed favoured the poke), bank-clean 1×. Equalize moves the vault's liquidity into the market being drained." [C §8], [RT2 S5] |
| How soon the vault runs (C9, W0; no AI) | Only with C8's E vs A in the same sentence and the schedule caveat: "In our simulation, Foresight's trigger ran the team's vault about a minute after a market's utilization crossed 95% (median 1.3 minutes, against 61 with the team's shipped config, a figure set by the simulated depositors' own withdrawals); in 85% of crunches the first run still came after the market reached 99%, and reacting sooner did not reduce stuck time (+152 stuck-minutes, 3 of the 8 episodes that differed favoured the poke, p = 0.73). This is the ungated trigger, as in the lab's trigger-only arm; in the gated vaults a poke also needs an open gate, open at 41.5% of bank onsets (S0.1e §5)." [S0.1e §5, §10, §11]. The trigger acts after the move; it is no forecast and no protection. **The ungated-trigger qualifier is part of the wording** (its last sentence, phase E; P7C-10): it may also sit in the cell beside the number, never further away. The 41.5% is B's gate open at the onset tick in 165 of 398 bank-clean onsets [S0.1e §5] |
| What protected (S5, S6) | "In the sketch, the arm with a static withdrawable floor that may also pull liquidity back from other markets (C2) had the least stuck time. At 5× withdrawals it had less than the team's bot in 9 of the 10 episodes that differed (exact sign test p = 0.021), holding about 0.8 pp more idle (2.99% against 2.17%). At 1× it had 47 against 331 stuck-minutes, better in 6 of 7 differing episodes (p = 0.125, not significant), at +1.0 pp idle. The same floor without the pull-back had 152 minutes at 1×." [C §8], [RT2 S5, S6]. **Whose arm it is (J6-8, approved by the orchestrator in phase F):** "In the sketch, the arm that helped is our own strategy contract (`ForesightStrategy`) in its static mode, with no forecast and no AI (lab arm C2). It held about 0.8–1.0 pp more idle cash than the team's bot, so it is not a win by our pre-declared rule." The two sentences stay together; the second may also give the idle as 2.99% against 2.17% at 5× and +1.0 pp at 1×. Spec §8: C2 is `ForesightStrategy` STATIC (q := u_now, PREPOSITION by rule, floor 1100 bps). Never without the idle cost; never "beats the bot": by the winner rule it does not, because its idle is 0.8–1.0 pp higher than A's |
| Forecast-sized floor (S0.1d; FV1, FV2, FV6) | "Sizing that floor by the ensemble's forecast, by the tuned rule's forecast or by current utilization showed no benefit over a static floor of the same idle. No interval favoured a dynamic floor, though the test had little power at 1×. With the configuration held fixed, current utilization gave the same stuck-minutes as either forecast with 0.12–0.36 pp less idle. Floors that rise with utilization also held back more liquidity from crunching markets than a static floor of equal idle." [FL]. Never "the forecast floors need 1.6–2.9 pp more idle for the same protection": that measure also penalises static floors (C2 itself scores +0.70) [FL verification] |
| What the AI changes, measured (J1, D38) | D38 ran in the float twin [S0.1e §3, §4, §6]. Wording: "In our simulations the network, with the linear head, moves the published forecast by a median 7.5 bp on the bank twin (p95 49, max 418) and 0.5 bp on the KelpDAO replay (p95 77, max 210), against a 2 pp threshold for acting. Removing them changes 14 of 3,206 run plans on the bank twin and 0 of 26 on the KelpDAO replay; next to that, 643 of 2,248 and 5 of 22 material publishes flip, counted against the last published value, which includes the network. Before the KelpDAO locks it pulled the forecast down on M1 and M2 (median −16 and −9 bp)." Four rules go with it: (i) the KelpDAO median always carries "about half of KelpDAO's market-ticks are locked at 100%, where the effect is 0 by clamping; without them the median is 16 bp (post hoc)", or the bank's 7.5 bp leads alone; (ii) the run-plan count is never quoted without the material-publish count beside it; the own-reference counts (144 of 2,248; 6 of 22) are post hoc and say so; (iii) replay and chain numbers (`make reproduce`, the Mini, FR-MAIN) are added with their venue label when their events exist; (iv) (Pass 6) "the network" in this wording is the mix's learned share, the network and the linear head together: mix\_{−net} keeps only the three conformal rules (§7.8), and the learned share's Hedge weight is about 0.40 [S0.1e §3]. The first sentence that gives one of these numbers says so once (for example "the network, with the linear head", as the wording above does since phase F), so the README, the video and the `/live` page (which already says "without the network and the linear head") name the same quantity. The red-team estimate is retired: never "≈ 11 bp" |
| On-chain learners (J1, J2, J12) | "Five learners train or adapt inside `react()`: three conformal rules, an echo-state network and a linear head. An on-chain Hedge combines them every tick and publishes its weights. At the rate chosen on July data it behaves as an equal average: the network's weight has stayed at about 0.20 (mean 0.201–0.207; equal share 0.20), the linear head's at 0.195–0.200. A faster Hedge (β = 30) went winner-take-all and was worse on July (L90 1.015 against 0.968 × the tuned rule)." [C §1, §3, §6] |
| Measured cost of carrying the network (J11) | "Carrying the network is not distinguishable from the tuned rule: 0.985 [0.968, 1.004] on the July holdout, 1.005 [0.998, 1.012] on bank-clean (week-block [0.990, 1.016])." [C §4], [S0.1e §2] (ISO-week grouping, D39; the red team's grouping gave [0.994, 1.016]). Replaces any regret bound |
| Online learning (C1) | "The ensemble beats its own frozen copy: −5.7% loss on bank-clean (95% CI −6.9% to −4.7%, week blocks); the network alone −20%. Much of the gain is re-fitting away from July weights, and the frozen copy is itself about 6–7% worse than the tuned rule, so online learning brings it back to the rule's level; it does not add skill over it. The forward record (MAIN-FORWARD, BANK-FORWARD) is the test." [C §4], [RT2 S8, S15] |
| Calibration | "Coverage 0.903–0.905 on every out-of-sample set. Every ACI-wrapped predictor is calibrated, so it is the license to act, not evidence of skill, and the license mostly tracks the market regime: the tuned rule's gate agrees with ours 84–90% of the time." [C §5], [RT2 S4] |
| The negative result | "Alone, the network does not beat a well-tuned conformal rule: every 95% CI includes 1 (holdout 0.969 [0.930, 1.009], bank-clean 1.005 [0.993, 1.015], bank-causal 0.978 [0.951, 1.005]). The ensemble is not distinguishable from the tuned rule on the holdout and bank-clean (0.985 [0.968, 1.004], 1.005 [0.998, 1.012])." [C §3]. If the S0.1 configuration's 1.354 is quoted, attach: "the tie came from grids designed knowing earlier bank results, so only BANK-FORWARD tests the retune" [RT2 S13] |
| Gate on the replay (R-GATE; J9, S2, S3) | Only after R-GATE passes in Foundry: "On the KelpDAO replay the gate was open from HH:MM to HH:MM UTC, covering Aave's 99% at 19:45 and the locks at 19:59 and 20:11. It opened because the forecaster began to miss, and it is a revocable license: across 398 bank crunches it was open at the onset 41.5% of the time, less than on ordinary ticks (63%)." Fallback (before R-GATE, or if it fails): "In the float twin the gate was open 19:26–20:22 UTC with July's coverage window carried (disclosed), and 19:18–20:15 from a fresh board." Always with the bank onset rate |
| Fixed-point parity (D-9, D43, D44) | README research section and PREREG results only, the declared result first and the post-hoc one beside it, each with its canonical label (above). Declared, "S0.1e (chain-semantics recomputation, spec D24, seen data, descriptive)": "Our first fixed-point check of the ensemble (D-9) missed its tolerances: on the KelpDAO replay the clamped ensemble covered 0.833 against 0.903 in the float twin, because clamping every learner's forecast at 100% made the published forecast sit just under markets locked at 100%." Post hoc, "S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)": "After seeing that, we changed the design post hoc (spec D43 and D44: a forecast may exceed 1 inside the chain, and the chain scores and stores the value capped at 1). In our Python recomputation of that post-hoc design, the ensemble covers 0.901 on the KelpDAO replay against 0.903 in the float twin (post hoc), within the 0.2 pp tolerance, and its e-process against the tuned rule peaks at E ≈ 59 against ≈ 73 in the float twin. Post hoc, D-9's tolerances are still not met (ensemble L90 +0.22% on july-train and +0.11% on KelpDAO against ±0.1%, within it on the holdout at +0.03%; the e-process path off by up to 0.27 in log10 E against 0.05, on every set; one later gate change at tick 909 instead of 930); the gate's crunch window is unchanged (open at 347, 358 and 367)." [S0.1e §9, §16; `research/v12/prereg_numbers.json` `parity.kelp.*`, `parity_d43.*`, `parity_d44.*`]. Every sentence that carries a D43 or D44 number says "post hoc"; that the redesign meets D-9 or reproduces the float twin is not said. Phase E added the float comparator (0.903) and the holdout (+0.03%, the rounded `parity_d44.hold.ens_l90` +0.028%) to S0.1e §16's wording |
| Liquidity per run | "After every run the vault is at least as liquid as the team's bot would have left it from the same state" [P K14]. Evidence: the vault package's fuzzers through the team's real `_shape` and `execute` (tightest margin 0 wei over 256 deterministic worlds, `docs/vault.md` §2.3). Quote no run count: the 32,768 runs per fuzzer in `docs/vault.md` §2.3 have no recorded command or log, and the repo's profiles run 512 (default) and 4,096 (CI). A count may be quoted once its run is recorded under `reports/` with the command. Never shortened to "never less liquid than the bot" |
| Worst case (J7, D41) | "Per run, at least as liquid as the team's bot from the same state. A poke can make the team's strategy run sooner than its own schedule would, at most once per its minimum gap and only while the gate is open; our arm E shows that sooner runs of plain Equalize can hurt; B and D apply a 15% floor on those runs. A closed gate never pokes." If D41's property is run, add its margin or say that no such bound holds. "A closed gate never pokes" holds in the code on both channels: the ack's poke of the RR since phase E (commit `68083bd`), at the send and at the ack, a resend after the gate closed included; and the store's keeper poke (the keeper fallback, used only if O1 fails) since phase F (commit `b74985d`), where only a material publish carries `FLAG_KEEPER` (§4.1; `test/reactive/ClosedGatePoke.t.sol`, `test/e2e/UnhappyPaths.t.sol`). The keeper channel is judged at the send: the store pokes when the callback executes, so a material publish sent with the gate open whose callback executes on Base after the instance closed (late delivery, or a timed-out send that lands before its resend) still pokes once; the RR channel re-checks at the ack. The keeper is used only if O1 fails, and O1 passed (S0.2, 10 of 10; §9.4), so the Mini does not use it and its judge-facing text needs no keeper sentence. If the fallback is ever used, judge-facing text that says "A closed gate never pokes" of the Mini adds in the same paragraph: "With the keeper fallback, a forecast sent while the gate was open can still run the vault once if it lands after the gate closed." |
| Safety rail (J16, D37) | "If the network breaks, the coverage gate is what stops the vault acting on it: in a Foundry test with a broken network the gate closed after N ticks." Only with D37's number: N = 30, the gate leaving CALIBRATED for CLOSED (`research/v12/prereg_numbers.json` `sabotage.gate_leaves_calibrated_ticks`). **D37's second count may follow it (phase G):** "…and the echo-state network's Hedge weight fell below 5% only after 162–189 ticks, depending on the market" (`sabotage.esn_hedge_below_5pct_ticks.range`; per market `sabotage.esn_hedge_below_5pct_ticks.m0`, `.m1`, `.m2` = 162, 189, 167). It is given only after the gate's count, since the Hedge is too slow to be the rail (D37, J16). Both counts carry the Foundry label and "a synthetic fixture, not a tape; D37 sets no pass threshold" [`reports/sabotage.json`]. "The network's Hedge weight" may stand for the echo-state network's: it is the network alone, not the learned share of rule (iv) above |
| Who can poke (J17) | "After `lockConfig` nobody can open the gate. The operator can still call `rrCall` on RR-B; any such call in a window is a public event, reported (zero expected)." |
| Cost (J15, D40) | "The ensemble instance costs about 119 REACT a day on mainnet; a rule-only instance would cost about 51. In our bank simulation the network, with the linear head, moves the forecast by a median 7.5 bp." [S0.1e §6]. Once FR-MAIN's events give a live value, it replaces the twin's, labelled Live |
| Pre-registration (J18) | "Configuration locked on chain before the run; the KelpDAO replay checks the implementation; the clean test is the forward mainnet record, first verdict on <date>." |
| Recurrence | README results section only, with the disclosure: "ESN beat LIN on every set in S0.1c (bank-clean 0.944 [0.932, 0.955]); the configuration was chosen after earlier bank results were known." [C §4] |

**Must not be said, in any form.** The claims lint fails on the phrases in quotes (matched case-insensitively,
except that the upper-case tier names CALIBRATED and EARNED are exempt; lines between `<!-- claims-lint:off -->` and
`<!-- claims-lint:on -->` are skipped, for lists like this one):
1. That the network or the ensemble beats a tuned rule ("beats the tuned rule", "beats the rule", "outperforms"). KelpDAO-only ratios
   (HALLA/CPg 0.847, ESN 0.801) are reported in the research section only, labelled "one day, a shock where the fast
   rule CP3 also wins". An e-process crossing is never evidence of this (D33).
2. That the Hedge "reweights", selects, "promotes" or "decides whose forecast it is" / "decides who" forecasts; that the
   network "earns its vote", "earns weight", can "earn it back" or "keeps only the weight" its losses buy; a "fixed
   share" (α = 0, D3); "probation" unless the same sentence gives the measured weight; any regret bound ("O(√",
   "Hedge regret") (J2, J11, J16).
3. That forecasting, the trigger, or a forecast-sized floor protects depositors better than the team bot, a static
   floor or the tuned rule, or gives the same protection with less idle. This holds unless PREREG C8 is met on forward
   data [FL].
4. Anything about EARNED or PREPOSITION as an achievement. EARNED is only ever "conditionally better at some times".
5. "Bit-exact twin" or "recomputed locally" for FR-level quantities before §10 passes.
6. "Solves D9". Say instead: "closes the gap for a vault steered by Foresight, while it has authority; the guard is
   offered upstream".
7. "Independent audit". The verification passes are by separate agents in this repo.
8. "Earlier warning", or that the gate or the forecast anticipates crunches ("anticipates", "ahead of the crunch")
   (J4, S3). S3 was not run in S0.1c, and 633 of 701 bank crunches are faster than one RR min gap [S01].
9. That authority is earned ("authority is earned", "earned authority", "earns authority"), or a first-open tick on
   its own ("opened at 13:45", "tick 77") (J9, S2).
10. That the AI sees supply runs ("learns to see", "sees supply runs", "AI sees") (J12).
11. Any method claim from KelpDAO (TAPE-TEST) or any new claim from the seen bank (S9).
12. "Worst case is yield drag" without the poke channel (J7).
13. "Pre-registered on chain" as evidence that a result is confirmed (J18).
14. Older-configuration numbers without their study label: 1.131, 1.254, 1.286, "4–13% worse", 0.704, 0.870, "about
    30%", "702 episodes, 402 clusters" as v1.2 numbers (J13).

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
| W0 "blind minutes" (D9 gap, no AI) | research package P6, descriptive; **done** [S0.1e §11] | PREREG C9; §11 "How soon the vault runs" |
| v1.1 FR-MAIN shadow fallback | not done | D20 |
| Upstream D9 note | drafted by P7; only the user posts it. Pass 2: it also carries the sketch's static-floor result with its idle cost, and proposes a minimal "poker" role in the team's RR so that no ownership transfer is needed (J3, J17) | [P A5] |
| FLOOR action (a forecast-sized floor at CALIBRATED, [FO]) | deferred to v1.3; built only if a study meeting [FO §8] shows a gain | D32, [FL] |
| C3 as a primary claim; the e-process route of C4a and C5(b); TAPE-TEST as claim evidence | removed: R-GATE is a replay check; "beats" is CI-only on forward data | D33 |
| Every expert lane clamped to [0, 1] (D24 as first written); scoring a lane above 1 as it is (D43 as first written); q\*_FRZ on `q15Clamped` | replaced (post hoc): wide lanes, scored and stored as min(lane, 1); q\*_FRZ wide | D43, D44 |
| "On probation", "earns its vote", "earn it back", the regret bound; the Hedge-weight strip on the chart | removed from judge-facing text; replaced by the marginal-effect strip (D38) and the measured tie | §11, [RT2 J1, J2, J6, J11] |
