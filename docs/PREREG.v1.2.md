# Foresight pre-registration v1.2 (the ensemble reframe)

**Status: frozen at F1, 2026-12-03 15:32 UTC** (git; the user's go). Drafted 2026-12-02; **revised 2026-12-03** after red-team Pass 2 and the S0.1d floor study
(`docs/design/v1.2-redteam-log.md`, Pass 2), and again after phase A (Pass 3: the v12 declaration hashes, the
bootstrap scheme and week grouping actually used, D38's measured values), and after phase B (Pass 4: D-9's declared
miss, spec D43 made post hoc before F1, DECLARE-3/4, the C8 and C9 seen-data rows), and after phase C (Pass 5:
DECLARE-5 and the D43 rerun, spec D44 made post hoc before F1, ADDENDUM-D44, DECLARE-6, R-TAPE's chain expectation,
R-GATE reconciled with a warm start that ends CLOSED), and in phase E (Pass 6: the code made to match spec §4.1's
closed-gate rule, the warm start rerun with every hash unchanged, R-PARITY in S0.1e §16's wording, the F1 checklist
brought up to date), and in phase F (Pass 7: the closed-gate rule on the keeper channel, D-2 and W5 named as the
network with the linear head, R-PARITY in spec §11's wording, the F1 checklist after phase E's commits), and in phase
G (phase F committed, `b74985d` … `522a652`: the keeper channel judged at the send in D-8 and §10, the F1 checklist
after phase F's commits), and in phase H (phase G committed, `95d8baf` … `a333302`, with the on-chain record
`2f94bf3`: O2 and S0.2 passed on chain, so nothing in this file waits for O2 and the Mini does not use the keeper
fallback; D-8, §10, §12). It supersedes
`docs/PREREG.draft.md`, whose DECIDE-1…6 it settles (§3).
F1 is done: the F1 commit adds only this file, `reports/prereg/v1.2.sha256` and `reports/prereg/warmstart-compare-d44.json` on top of the code commit `e020a63`. The freeze points:

| Freeze point | When | What happens |
|---|---|---|
| **F1** (git) | before the first full-day v1.2 KelpDAO run in Foundry (spec v1.2 D29) | the `[fill …]` items (§1.3, §2) are filled and the §12 checklist is complete; the file is renamed `docs/PREREG.v1.2.md`; its sha256 is recorded in `reports/prereg/v1.2.sha256` |
| **F2** (chain) | before any `lockConfig()` of FR-LAB (Mini), FR-BASE, FR-E or FR-MAIN | `PreRegistry.commit(PREREG, sha256, uri)` on Lasna. The deployment scripts refuse to lock until the commitments are mined: FR-MAIN's PHASE=init needs PREREG, CONFIG ×2, MODEL and STATE, and the Mini's wire-lasna needs PREREG, CONFIG ×2 and STATE (spec §5.5, §5.6) |
| **Later** | | anything changed after F1 is a disclosed deviation (§10), never a silent edit |

**Companions.**
- `docs/spec-v1.2.md`: configuration, gate, arms, budgets, the user decisions U1–U3 and the decisions D1–D44 cited
  here. Its §11 holds the claim wording and the canonical study labels.
- `docs/design/v1.2-build-plan.md`: who builds what, and the on-chain order.
- `docs/design/v1.2-redteam-log.md`: every red-team finding and what was done with it.

**Sources.**
- `docs/research/S0.1c-ensemble-report.md` (S0.1c; sha256 `09f04c0f…9b44` at the time of writing).
- Its pre-declaration `research/ensemble/VARIANTS.md` (sha256 `8ac33379…885d`).
- `research/ensemble/train_choice.json` (`21c020bc…de16`), `results.json` (`996c9fbf…158e`) and `vault.json`
  (`8a458799…5fb9`).
- `docs/research/S0.1d-floor-report.md` (S0.1d; `a9543dae…c7a1`), its pre-declaration `research/floor/VARIANTS.md`
  (`b6077a65…1577`), `results.json` (`0b92a9fc…509c`) and the post-hoc `ADDENDUM-2.md` (`caca324d…6011`).
- Pass 2 statistics red team (numbers tagged [RT2 Sn]): scripts outside the repo; `research/v12/` (P6) reproduces
  each number before it is quoted. S0.1e (`docs/research/S0.1e-v12-tooling.md`) reproduced the 14 CIs, the gate
  intervals and the onset rates; the vault sign tests wait for `vault_v12.py`.
- S0.1e, the first v12 analyses (D-2, W5, D-3, the bootstraps): float twin, seen data, descriptive, under
  `research/v12/DECLARE.md` (§2) and the post-hoc `DECLARE-2.md` (§10). Its next items (S0.1e §9–§11: D-9 parity, the
  vault sketch with E_chain and D at 0.15, W0) ran under `DECLARE-3.md`, declared before they ran, with the post-hoc
  `DECLARE-4.md` (§10). Then, post hoc: the D-9 rerun under spec D43 (S0.1e §14, `DECLARE-5.md`, declared before it
  ran), spec D44's numbers taken from that rerun with no new computation (S0.1e §16, `ADDENDUM-D44.md`), and the
  warm-start cross-check (S0.1e §17, `DECLARE-6.md`, declared before it ran). Canonical labels (spec §11): "S0.1e
  (chain-semantics recomputation, spec D24, seen data, descriptive)" for §9's declared chain rows, and "S0.1e
  (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)" for §14, §16 and §17.

## 0. What is already known, and what is not

**Already seen.** These sets are not clean for any new claim.

| Set | Seen by |
|---|---|
| july-train | every study; the tuning set |
| july-holdout | S0.1, S0.1b, S0.1c, S0.1d |
| KelpDAO | every study since S0.1; the † features were designed after studying it [S0.1] |
| bank-v0 (bank-old, bank-clean and bank-causal are re-protocols of the same 702 episodes) | S0.1, S0.1b, both verifiers, S0.1c, S0.1d, the Pass 2 statistics red team |

- Every S0.1c and S0.1d verdict was decided by its VARIANTS.md rules before that study loaded the test tapes. They are
  recorded as they came out and are **not** re-decided here.
- S0.1c disclosed that its grids were shaped by earlier results on the same sets [C §10]. Its report prints about 110
  ratio CIs; only its pre-declared verdicts are cited as verdicts here. Favourable single-set observations (KelpDAO,
  bank-causal) are cited as observations [RT2 S10].
- Bank-clean is calendar-overlap-free, not causal: about 492 of its 687 episodes predate July and are forecast from a
  state that learned on July [RT2 S13].

**Not yet seen.** These are the evidence sources this file pre-registers claim rules for:
1. **MAIN-FORWARD:** live FR-MAIN on Ethereum Morpho M1, M2 and L, from its `lockConfig()` block.
2. **BANK-FORWARD:** stress episodes with onset after 2026-11-30, mined by the v1.1 rule (spec v1.1 §7.3).

**Implementation and replay checks on seen data** (never evidence for a claim; Pass 2, S9):
3. **TAPE-TEST (fixed point):** the first full-day v1.2 KelpDAO run in Foundry, through the identical bytecode and the
   real Omni system contract (`make reproduce`, after F1). The float outcomes on this tape are already known (§1.3); the
   run checks that the implementation reproduces them. An official on-chain lab run, if one is ever made, must
   reproduce its trace; if it differs (lost hops, timing), both are reported and the chain's numbers decide.
4. **Twin re-analyses** run after this draft: the chain-faithful arm E, D at floor 0.15, W0 blind minutes, the
   marginal effect of the network with the linear head (D-2, W5), gate behaviour at bank onsets, and the fixed-point
   parity check (D-9: the declared run under spec D24's clamp missed; post hoc, the rerun under spec D43 (DECLARE-5)
   and its D44 rows (ADDENDUM-D44) missed too), and the warm-start cross-check (DECLARE-6, post hoc). They run on seen
   data and are **descriptive** (§1.4).

## 1. Claims

The published predictor is **ENS**, the S0.1c configuration HALLA: a Hedge mix of CP1 = CPg (γ 2.5e-4), CP2, CP3,
ESN and LIN, plus the ensemble ACI. Ratios are L90 (summed q90 pinball loss) of the first predictor over the second;
below 1 means the first is better.

The "Claim" columns below state **hypotheses** with the rule that would decide them; they are not findings. Their
seen-data status is recorded next to them, and spec v1.2 §11 governs every quote of them in judge-facing text.

### 1.1 Primary (the only confirmatory claim; Pass 2, S10)

| ID | Claim | Evidence (rule in §5) | Seen-data values (not evidence) |
|---|---|---|---|
| **C1** (the AI learns online) | ENS has lower loss than its own fully frozen copy ENS-FRZ (end-of-warm-up Hedge log-weights over frozen experts, ensemble θ live) | MAIN-FORWARD at its checkpoint; BANK-FORWARD at its single look | S0.1c (float twin; ENS/ENS-FRZ was not computed under the chain's semantics, D43+D44): bank-clean 0.943, week-block [0.931, 0.953]; KelpDAO 0.955, joint-256 blocks [0.918, 0.968]. Network alone (ESN/ESN-FRZ): 0.797, 0.854. **Reading:** the frozen copy is itself ≈ 6–7% worse than CPg on bank-clean (implied HALLA-FRZ/CPg ≈ 1.066), so C1 means recovering parity with the rule, not skill over it [RT2 S15]. Every quote of C1 carries "much of the gain is re-fitting away from July weights" |

### 1.2 Secondary (forward only; reported against their rules; not family-wise controlled; never a headline)

| ID | Claim | Rule source | Seen-data status (recorded, not re-decided) |
|---|---|---|---|
| **C2** (precondition, descriptive) | ENS's pooled coverage is in [0.86, 0.94] for each kind. A property of the ACI wrapper: every predictor shares it | every kind | 0.903–0.905 on every out-of-sample set (V5) |
| **C4a** | Whether ENS has lower loss than the tuned rule CPg | **CI only** (the e-process route is deleted, D33): BANK-FORWARD at its look | Not met (V1): holdout 0.985 [0.968, 1.004]; bank-clean 1.005 [0.998, 1.012]; bank-causal 0.976 [0.960, 0.990] (a single favourable set, not a verdict) |
| **C4b** (no-harm check) | ENS is not worse than CPg by more than 2% | MAIN-FORWARD (only with ≥ 1,000 stressed labels) and BANK-FORWARD | not evaluable on seen sets. Label: "no-harm check". In calm markets it passes almost automatically, because ENS contains CPg and every expert sits near u + θ (HCP/CPg on bank-clean 1.001 [1.001, 1.001]) [RT2 S15] |
| **C5** (the network, ESN) | Whether ESN has lower loss than CPg | **CI only:** BANK-FORWARD at its look. C5(b) (e-process) is deleted (D33) | Not met (V3): holdout 0.969 [0.930, 1.009]; bank-clean 1.005 [0.993, 1.015]; bank-causal 0.978 [0.951, 1.005] |
| **C6** | Adding ESN + LIN to the rule pool helps | descriptive only (D-1, D-2, W5) | Not met (V2): HALL/HCP holdout 0.992 [0.973, 1.014]; bank-clean 0.998 [0.991, 1.005]; bank-causal 0.968 [0.951, 0.984]. KelpDAO 0.908 [0.852, 0.988] is **withdrawn**: with joint-market blocks it is [0.827, 1.021] (64 ticks) to [0.834, 1.144] (256) [RT2 S7] |
| **C7** (S2) | Recurrence helps: ESN beats LIN | BANK-FORWARD at its look | Met in S0.1c, with a disclosure: bank-clean 0.944 [0.932, 0.955] (week-block [0.928, 0.958], ISO weeks per §5); bank-causal 0.971 [0.951, 0.990]; holdout 0.859 [0.806, 0.912]. The grids were designed knowing earlier bank results, so only BANK-FORWARD confirms |
| **C8** (vault) | Three named questions by the winner rule: does reacting help (E vs A), does forecasting add to reacting (B vs E), does the ensemble add to the tuned rule (B vs D) | BANK-FORWARD only (twin vault sketch, frozen at F1) | Seen data, descriptive: no forecast arm wins at the idle tolerance; E − A +199 [−76, +501] at 1× (3 of 8 differing episodes favour E, sign test p = 0.73); B and D@0.15 identical in 397 of 398 episodes [C §8], [RT2 S5, S6]. **S0.1e §10** (`vault_v12.py`, DECLARE-3; every S0.1c and red-team number reproduced): with the chain-faithful trigger, E_chain − A +152 at 1× (3 of 8 differing episodes favour E_chain, p = 0.73; ISO-week CI [−97, +448]), +21 at 5× (9 of 16, p = 0.80); B − E_chain −257 at 1× (6 of 7, p = 0.13) at +0.92 pp idle, so not a win; B − D@0.15 +60 at 1× (0 of 1). The only comparison that meets every condition of this file's C8 rule on seen data is C2 − C2T at 5× (−384, 8 of 8, p = 0.008, idle +0.36 pp): the same static floor with and without the pull-back, a comparison of action sets, not of forecasting. TAPE-TEST and these re-analyses are descriptive (S9) |
| **C9** (D9 gap, no AI; descriptive) | Minutes from crunch onset to the vault's first executed run: team default (no market watching) vs market watching on vs with Foresight's trigger | twin, bank-clean | **S0.1e §11** (`w0_blind.py`, DECLARE-3; 395 of 398 episodes): median 1.3 min [1.3, 1.3] with the trigger against 61.3 [61.3, 61.3] for the team default; watching on 61.3 [49.3, 61.3]. The 61.3 is a sketch-schedule artefact: the stand-in depositor's withdrawals set the default's next own-flow run (316 of 395 episodes land on exactly 61.3 min), so it is not the real team vault's delay. In 84.6% [80.8, 87.9] of crunches the first run with the trigger still comes at or after u ≥ 0.99 (team default 88.4%). Always paired with C8's E_chain − A (+152, 3 of 8, p = 0.73) |

### 1.3 Implementation and replay checks (deterministic; not claims)

| ID | Check | Where | Expected (seen; recorded for parity, S9; each value labelled float twin or chain) |
|---|---|---|---|
| **R-GATE** (was C3; D33) | FR-LAB's tier is CALIBRATED or EARNED at ticks 347 (Aave ≥ 99%), 358 (L locks) and 367 (M2 locks) of the first full-day v1.2 Foundry run | TAPE-TEST | B open 77–226 and 333–375 under (b); 327–370 under (a); D 141–247 and 333–375. The crunch window is the same under (a) and (b) [RT2 S2], and D-9's chain-semantics runs kept it: open at 347, 358 and 367 in every mode under D24 (S0.1e §9) and, post hoc, under D43+D44 (S0.1e §16, where B's board-(b) interval after the crunch opens at 909 instead of 930). **The start is a CLOSED board.** Board (b) runs the gate continuously over july-train, then KelpDAO, so these intervals already start from the end-of-july-train board. The Solidity warm start under D43 (`612bb0c`) ends july-train with FR-LAB CLOSED, MISCALIBRATED since tick 5,342, window coverage 401/512 = 0.783 (below the 0.86 open bound), and FR-BASE CLOSED, MISCALIBRATED since 5,363, 398/512; on the same july-train lanes the recomputation's port of the chain's board also ends CLOSED, MISCALIBRATED since 5,342, at 400/512 (post hoc, S0.1e §17), and the board-(b) intervals above (77–226, 333–375) come from a gate run on from those lanes into KelpDAO, opening as KelpDAO's labels replace July's in the window. The D44 warm start's end state, read from `reports/warmstart/summary.json`: FR-LAB `CLOSED, MISCALIBRATED since tick 5,342, window coverage 401/512 = 0.783`; FR-BASE `CLOSED, MISCALIBRATED since tick 5,363, window coverage 398/512 = 0.777`. (Known before F1, spec §5.3: the D44 warm start committed in `9ab6f56` has D43's 24 tier changes and end windows in both instances, the phase E rerun (`68083bd`) changed only the `pokes` counts, and phase F does not touch the warm start; the fields are still filled from the file committed at F1.) Pass criterion: the three crunch ticks only; the earlier intervals may move with the carried board. It says nothing about when the gate opens relative to crunch onsets (D-3 reports the bank onset rate) |
| **R-TAPE** | The fixed-point TAPE-TEST run reproduces the expected values within the D-9 tolerances | TAPE-TEST | **Float-twin values (S0.1c design, unclamped mixing; not the chain's expectation):** ENS/ENS-FRZ 0.955; ENS coverage 0.903; ENS/CPg 0.847; the HALLA scaled-Δ e-process against CPg from E = 1 peaks at E ≈ 73 (log10 1.86) [RT2 S9]; vault at 1×: every arm within one 80 s tick. **Chain expectation (post hoc; "S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)", S0.1e §16):** the D44 rows of P6's D-9 rerun (DECLARE-5's `d43_hcap` mode, `parity_d43.json`; ADDENDUM-D44), which score the store value as the chain now does: ENS coverage 0.901 (float 0.903); ENS/CP1 = ENS/CPg 0.850 (float 0.847); the e-process (ENS against CP1, from E = 1) peaks at log10 E 1.77 at tick 1,063 (float 1.86, the same tick); ESN/ESN-FRZ 0.851 (float 0.854). **ENS/ENS-FRZ was not computed** under the chain's semantics (the frozen ensemble is not in the rerun), so it has no chain expectation; the Foundry run reports it against the float 0.955. The recomputation uses the float brain (S0.1e §17), so the ESN-dependent values may differ in Foundry; every difference is reported, nothing is tuned. (Under spec D24's superseded [0, 1] clamp the chain gave ENS coverage 0.833 and peak log10 E 0.19: "S0.1e (chain-semantics recomputation, spec D24, seen data, descriptive)", §9) |
| **R-PARITY** (D-9) | The chain's ensemble (Q15 lanes, integer Hedge and ACI, Q24-rounded parameters) against S0.1c's float HALLA | july-train, holdout, KelpDAO | spec D24 tolerances. In spec §11's "Fixed-point parity" wording, verbatim (S0.1e §16 carries the same text), the declared result first. **Declared** ("S0.1e (chain-semantics recomputation, spec D24, seen data, descriptive)"; DECLARE-3, `research/v12/results/parity.json`, `all_within_tolerance: false`): "Our first fixed-point check of the ensemble (D-9) missed its tolerances: on the KelpDAO replay the clamped ensemble covered 0.833 against 0.903 in the float twin, because clamping every learner's forecast at 100% made the published forecast sit just under markets locked at 100%." **Post hoc** ("S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)"; DECLARE-5's `d43_hcap` rows in `parity_d43.json`, which are spec D44's numbers, ADDENDUM-D44, no new computation): "After seeing that, we changed the design post hoc (spec D43 and D44: a forecast may exceed 1 inside the chain, and the chain scores and stores the value capped at 1). In our Python recomputation of that post-hoc design, the ensemble covers 0.901 on the KelpDAO replay against 0.903 in the float twin (post hoc), within the 0.2 pp tolerance, and its e-process against the tuned rule peaks at E ≈ 59 against ≈ 73 in the float twin. Post hoc, D-9's tolerances are still not met (ensemble L90 +0.22% on july-train and +0.11% on KelpDAO against ±0.1%, within it on the holdout at +0.03%; the e-process path off by up to 0.27 in log10 E against 0.05, on every set; one later gate change at tick 909 instead of 930); the gate's crunch window is unchanged (open at 347, 358 and 367)." The post-hoc rows in full, post hoc: ENS L90 +0.223% (july-train), +0.028% (holdout, within ±0.1%), +0.106% (KelpDAO) against ±0.1%; ENS coverage within ±0.2 pp on every set (KelpDAO 0.9014 against 0.9026 in float); the e-process path off by up to 0.256, 0.273 and 0.222 in log10 E against 0.05; B's board-(b) tier change at 909 instead of 930; ESN/ESN-FRZ −0.41% against ±0.1%; the experts' declared misses unchanged. Post-hoc diagnosis of the declared run: `parity_posthoc.json` (DECLARE-4). Reported as missed, the declared run first |

### 1.4 Descriptive (always reported, never claimed)

| ID | What |
|---|---|
| D-1 | Hedge weights per kind, **ESN and LIN separately** (equal share 0.20 each; Pass 2, J12): mean, p5/p50/p95, max, share of market-ticks above 0.3, and the KelpDAO onset (17:00–20:15 UTC). S0.1c: ESN mean 0.201–0.207, LIN 0.195–0.200; combined max 0.42 (equal 0.40); unchanged through the onset |
| D-2 | The network's marginal effect (the network with the linear head: mix\_{−net} keeps only CP1..CP3, spec §7.8) on the published q90 per tick, signed and absolute, in bp: median, p95, max per kind and per market, and the KelpDAO onset ticks 331–367 (spec §7.8, D38). **S0.1e (float twin, seen):** bank-clean median 7.5 (p95 49, max 418); KelpDAO 0.5 (p95 77, max 210), low because 48.9% of its market-ticks are locked at 100% where both values clamp to 1 (16 bp without them, post hoc); before the locks (ticks 331–355) a downward pull on M1 and M2 (median −16 and −9 bp) |
| W5 | Decisions flipped by removing the network's share (the network with the linear head, as in D-2): runs whose plan differs, and material publishes whose poke decision differs, as "N of M" (spec §7.8), always side by side. Twin (KelpDAO, bank-clean), `make reproduce`, the Mini, FR-MAIN. **S0.1e (float twin, seen):** run plans 0 of 26 (KelpDAO 1×, board b) and 14 of 3,206 (bank-clean 1×); material publishes 5 of 22 and 643 of 2,248 (declared: against the last published value, which includes the network), 6 of 22 and 144 of 2,248 against the network-free value's own last publish (post hoc, DECLARE-2) |
| D-3 | Gate: open intervals (never only the first-open tick), open share, switches per day, reason shares (NO_EVIDENCE, MISCALIBRATED, INTEGRITY), per kind. **Plus (Pass 2, S3, S4):** the share of bank-clean onsets at which B's and D's gates are open, against their open share over the same episodes (S0.1c float: B 41.5% at onset, 63.0% overall; D 47.5%); the share of onsets in over-coverage lockout; B/D agreement; the open share and switch rate of an i.i.d. calibrated synthetic stream with the same label counts. S0.1e reproduced every one of these (B 41.5% at onset, ISO-week CI [35.9%, 47.4%]; 63.0% overall; D 47.5%; lockout 26.4%; agreement 0.84–0.90; synthetic 0.96 open, 0.14 switches a day) |
| D-4 | P2-S: coverage per market and per stratum for every predictor, under both stratum definitions (chain: u ≥ 0.95 at commit, drain ≥ 10% in the commit tick; research: drain ≥ 25% at any of k−3..k) |
| D-5 | E-process paths: min_j ln E_j over time for the gate's process (ENS vs CP1), and off chain ESN vs CP1, per kind; EARNED status. Worded only as "conditionally better at some times (anytime-valid)", never as doing better than the rule overall. Never computed on BANK or TAPE-TEST for any headline (S1) |
| D-6 | Vault: every arm's stuck-minutes, the number of episodes with stuck time, the number that differ per comparison and an exact sign test on them (S5), time-weighted idle and withdrawable, stuck-vs-idle frontiers across floors (S6), runs, forecast→run latency and the share of material publishes that led to an executed run (J4), externality (one-sided and net), at 1× (Foundry, chain) and 1×/5× (twin) |
| D-7 | S3, the lead-time test (recall at ≥ 12 min lead, median lead, false-alarm hours at τ ∈ {0.95, 0.99}), if it is run. The lead-time wording that spec §11 item 8 forbids stays forbidden unless recall is higher **and** false-alarm hours are no higher than the comparator's |
| D-8 | Operations: lost hops B and C (`LabelDropped(HOP_LOST)`, `LearnLost`), publish timeouts, `PublishStalled`, debt, poke outcomes (`RRPoked`, `RRPokeSkipped` reasons), any `RRPoked` or `RRPokeSkipped` of FR-LAB or FR-BASE while its tier is CLOSED (expected zero: a closed gate never pokes, at the send or at the ack, spec §4.1), any publish of FR-LAB or FR-BASE sent with `FLAG_KEEPER` while its tier is CLOSED and any store `KeeperPoked` that follows one (expected zero when the keeper fallback is on: only a material publish carries the flag, spec §4.1, phase F, `b74985d`), any `KeeperPoked` for a publish sent while the gate was open whose callback executed after the instance closed (possible, at most once per such publish: the keeper channel is judged at the send, spec §4.1), any `rrCall` inside a window (expected zero), and any `FlagsSet` after `lockConfig` (reported with its value; the keeper fallback would need one, spec §7.9; expected zero for the Mini, which does not use the fallback since O1 passed, spec §9.4) |
| D-9 | Fixed-point parity (R-PARITY): L90 ±0.1% per predictor, pooled coverage ±0.2 pp, tier-change ticks on KelpDAO under (a) and (b), the e-process path within 0.05 in log10 E, ESN/ESN-FRZ ±0.1% (spec D24). **Declared run (S0.1e §9, DECLARE-3; spec D24's [0, 1] clamp): missed.** ENS coverage on KelpDAO 0.903 → 0.833, e-process peak log10 E 1.86 → 0.19, ENS L90 +1.29% (july-train) and +0.78% (holdout), B's tier changes after tick 375, experts' coverage up to −0.46 pp and L90 up to +0.58%; the crunch window held. Post hoc (DECLARE-4): grid scoring still misses (A4); clamping at locked labels is the main cause (A5). **Published as declared.** Post hoc, beside it ("S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)", S0.1e §14, §16): under spec D43+D44 D-9 is still not met: ENS L90 +0.223% / +0.028% / +0.106% (july-train / holdout / KelpDAO), coverage within on every set (KelpDAO 0.901), the e-process path up to 0.273 in log10 E, B's board-(b) change at 909 instead of 930, ESN/ESN-FRZ −0.41%; scoring the raw lanes (D43 as first written) instead puts the e-process up to 0.97 off and betting at all 1,075 KelpDAO steps (float twin 633). The crunch window held in every mode |
| D-10 | KelpDAO-only ratios (HALLA/CPg 0.847, ESN/CPg 0.801, CP3/CPg 0.814), labelled "one day, a shock in which the fast rule CP3 also wins" |
| D-11 | Sabotage test (spec D37): ticks until the gate leaves CALIBRATED, and ticks until ESN's Hedge weight is below 5%, with a broken network. Foundry, synthetic fixture (`reports/sabotage.json`, unchanged by D44): the gate leaves CALIBRATED after 30 ticks; ESN's weight is below 5% after 162, 189 and 167 ticks (per market) |
| D-12 | Cost per day by mode (MODEL ≈ 119 REACT, rule-only ≈ 51) next to D-2 (spec D40) |
| D-13 | S0.1d (recorded, seen data): no dynamic floor beat the static frontier at matched idle; with the configuration fixed, current utilization matched both forecasts on stuck-minutes with 0.12–0.34 pp less idle than the tuned rule and 0.15–0.36 pp less than the ensemble (post hoc); utilization-driven floors held back more liquidity from crunching markets than a static floor of equal idle. Its pre-declared test had little power at 1× [FL] |

## 2. Frozen artefacts

| Artefact | Value |
|---|---|
| Spec | `docs/spec-v1.2.md` at F1 (sha256 `4be588d0a12b2e6c11e37093fe5ea057d8f6a82aeb0e32ce3fcdd360ce4b9a9e`) |
| Code | the git commit at F1 `e020a63578e917acfd0f85fe1af021c2d9701bff`: the last commit before the F1 commit, holding all code, D44, phase E's closed-gate poke fix (spec §4.1, `68083bd`, with the warm start rerun on it), phase F's keeper-channel fix (spec §4.1, `b74985d`) and `make warmstart-check` passing on it (the F1 commit itself adds only this file, `reports/prereg/v1.2.sha256` and `reports/prereg/warmstart-compare-d44.json`); brain generated by `gen/brain.ts --seed 0x5718…5435` |
| Reservoir seed | keccak256("foresight/research/provisional-seed-v1") = `0x5718ce975eefc2bef2e5aa53df6077f3b8420f6d454bc8fed0a371d97c215435`: research's provisional seed, used by every research number (spec D11, **approved by the user 2026-12-02**). It replaces the v1.1 seed-block commitment. The SEED_BLOCK kind of PreRegistry is not used |
| Configuration | `ModelParams`, `EnsParams` and `TierParams` of spec §3.2 and §4.4. `keccak256(abi.encode(tierParams))` = `0x10f84ab2ea4b85b71030ff01e634a95c7ec8fbf389e37463505bd705dec3fc7c` and `keccak256(abi.encode(modelParams, ensParams))` = `0x7e6915646be1504c47492227994820471fc148d562d947c742e68d02dff82d77`, as reported by `ConfigLocked` (the `configLocked` fields of each instance, equal across FR-LAB, FR-BASE and FR-E) |
| Feature constants | `research/results/v2/config.json` (sha256 `68113f50b544477ff5d723cb5819019c9aa0cabb06ca3d70b59076f5233ef394`), equal to `train_choice.json` `scaler` |
| Research choice | `research/ensemble/train_choice.json` sha256 `21c020bc24e6666154afd511d96d56b340d5ca0a4ea411b57bec2e3fb588de16`; VARIANTS.md `8ac33379379b3030da3bd79eff90a65cd79f05d5df8657fba3f9070bacc0885d`; ADDENDUM.md `4ddf9c57a3c4f5ed8e6ef5ebf6f10c7f690b44e3f9df5ecdc777566b7faa2132` |
| Floor study (S0.1d) | `research/floor/VARIANTS.md` `b6077a65a24247ea7b8688354e2d0860248a474b3490f5565d5bdcbe976d1577`; `train_choice.json` `fc70082c8ecedbadcbc6fe7f3e3f4e5b83901d7f9364ff71c1bf41ac8e691670`; `results.json` `0b92a9fc795c7fd32bfbe8081d2460312c3406e4db3e59c4b7275fcb36fa509c`; `ADDENDUM-2.md` (post hoc) `caca324dd8fbe51a97347e8a1f75f37ac9fb4043a495b42080fb0e197ea36011` |
| v12 analysis declaration | `research/v12/DECLARE.md` sha256 `1d75f63f0e38533528351f271dcb7a225fe4a7f7bc126c7ba16d1c679414c021` (recorded 2026-12-03 00:45:04 UTC, before any v12 script ran on a tape or a cached forecast), with the sha256 of every `research/v12/*.py` script at that time listed inside it (FV5). Post-hoc addendum `research/v12/DECLARE-2.md` sha256 `9736e3127a2a8a1b494953a33b9dcf1046dd6dfc6f6d2ec832a9709f749f073f` (§10). **`DECLARE-3.md`** sha256 `42a6a9953adc8828233130dd044d45805420d3b6de805561fddcfb9170ad9f5d` (recorded 2026-12-03 01:47:45 UTC, **declared before** `parity.py`, `vault_v12.py`, `w0_blind.py` and the changed `twin.py` ran on seen data). **`DECLARE-4.md`** sha256 `a395488de8229d3578eaaeea5df9f4255293213874b34605fdc8ed7d0f7a1183` (recorded 01:52:22 UTC, **post hoc**, disclosed in §10: written after `parity.py`'s declared output was seen, hashed before `parity_posthoc.py` ran). **`DECLARE-5.md`** sha256 `8e5947ac494013f9152e8784f243e38ebc38b5df7d43b3a7c671fb4a1e4b3ebf` (recorded 2026-12-03 03:59:37 UTC, **post hoc**: the D-9 rerun under spec D43, a design change made after D-9's declared miss; hashed before `parity_d43.py` and `echain_excl.py` touched seen data, D-9's tolerances unchanged). **`ADDENDUM-D44.md`** sha256 `9333701bb7b5ce7ed0b68e142ba7f0ad4fdca8f3aa22f992ad8fbc0b427c2c1c` (recorded 06:32:16 UTC, **post hoc**, no new computation: spec D44 and its numbers, DECLARE-5's `d43_hcap` rows; D44 was chosen after those numbers were seen). **`DECLARE-6.md`** sha256 `b7a872a2c065a095449f0217d45404765faaae67e8248d3ce09094bcaaca3412` (recorded 06:21:33 UTC, **post hoc**: the warm-start cross-check; the D43 Solidity warm start at `612bb0c` had been read, so its part (i) is a reproduction check; hashed before `warmstart_predict.py` loaded a tape and before any Solidity warm start under D44 existed). All are in `research/v12/declare_record.json`. A script not yet declared (the event decoders, `bank_forward.py`) is hashed in a further addendum before it touches seen data; DECLARE.md already fixes their definitions |
| Parity result (D-9) | `research/v12/results/parity.json` sha256 `10855b20dc098192d53253e7761e041913b5bda21f0c52f350bfc7f296f673e5` (declared run: misses); `research/v12/results/parity_posthoc.json` `d1df86028a12e824d282e35ef64d4756d6e78932a7e6818dfa3e039d1389a04d` (post hoc, DECLARE-4); `research/v12/results/parity_d43.json` `b62944fa5169efdca20551ec773fb4b703636191ab7ba7fc887ecd6100163045` (post hoc, DECLARE-5; its `d43_hcap` rows are D44's numbers, ADDENDUM-D44). All three are attached at F1 (§12) |
| Warm-start prediction (post hoc) | `research/v12/results/warmstart_predict.json` `a2ab0cfded42d8c0c5b99fedd7d0287a55515a1590ff14516732ee4c059d17a4` (DECLARE-6; created 2026-12-03 06:21:37 UTC, before any Solidity warm start under D44). At F1 its D44 prediction is compared with the D44 warm start (`warmstart_predict.py --compare … --mode d44`) and the comparison attached, whatever it shows. The comparison has already run once, on `9ab6f56`'s summary, post hoc (S0.1e §17): FR-BASE equal in every field; FR-LAB 23 of 24 tier changes equal (the 5th at 1,310 against 1,288), window 400 against 401 of 512, the float brain being the left-out cause. The phase E rerun changed no field the prediction covers. **At F1** (on the code commit `e020a63`): `reports/prereg/warmstart-compare-d44.json` sha256 `44b558f68d8aa31587fc489018e5a0c913f7c04ed0a8a970f8738577ebd3e81c`, attached as it is: FR-BASE equal in every field; FR-LAB 23 of 24 tier changes equal (the first difference the 5th, at 1,310 in Python against 1,288 in Solidity), window 400 against 401 of 512 |
| Warm start | `make warmstart` output from code that includes spec D44: FR-LAB `stateHash` `0xcb9141ae63eed4796ff8d8e362d1c11b5c1abffdffed81b038c2908ba55815ec`, `modelHash` `0x207dcc9349e982d016b6e939fab54682a0639fffdcf31eb56fbae64c0a188e41`, `weightsHash` (end of july-train) `0x16882df73eb02c87c902c4e291474aa112a218a26edc1342f15cc41501b0abdb`; FR-BASE `stateHash` `0x6479bcedcaa876d4627668140cc20be596fdf524510b667386c550e6b13f16b7`; FR-E `stateHash` `0xed715158ded94c7686b792032a780c2adfe37633d4c762bee6a25b5da0c588f7`. The D43 warm start committed at `612bb0c` (FR-LAB `stateHash` `0x2b86cb50…be43`) is superseded and is not pre-registered. The D44 warm start is committed in `9ab6f56`; P4's phase E rerun with P1's poke fix (committed in `68083bd`) left every hash and every `InitState` file unchanged and changed only `summary.json`'s `pokes` (spec §5.3); phase F's keeper fix runs with `F_KEEPER` off there and changes nothing; these fields are filled from the code commit at F1. FR-MAIN's `stateHash` is committed at its deployment (its mirrors come from block b0); its `modelHash` must equal FR-LAB's |
| Initial weights (before the warm-up) | persistence + 0.02, weightsHash `0x1e42f5da3061331c258b84be84b0a911017ffaa16336f8f9df850b3045d92007` (unchanged) |
| Tapes | july-train logs `bc49d509…4b44` / truth `14048563…892d`; july-holdout `b3a3adad…230f` / `58cf13b9…d078`; KelpDAO `a2ab0261…91e6` / `9cc35e46…41ab` (full values in `docs/PREREG.draft.md` §2), plus the TapeDriver schedule hash of each replayed tape [RV R7] |
| Bank | `tape/raw/bank-v0/manifest.json` sha256 `b8577f4602b3ff2e64989bb944c745bfe8d83b17c6cb0589420833fd22fb016d` (702 episodes); bank-clean and bank-causal membership as in `results.json` `bank_protocols` |
| Research code for verdicts | `research/ensemble/` (S0.1c), `research/floor/` (S0.1d) and `research/v12/` (the build plan's P6) at the F1 commit |

## 3. Settled decisions (were DECIDE-1…6)

| Was | Settled as | Basis |
|---|---|---|
| DECIDE-1 († features) | B: the model uses the core features f1–f5 and f9. f6, f7, f8 and f10 are not model inputs (f8 still defines a stratum) | july-train choice [C §9] |
| DECIDE-2 (η grid) | B, extended: η = 0.000625 for the head and LIN, re-tuned on july-train over an extended grid | [C §1] |
| DECIDE-3 (CALIBRATED loss gate) | B: integrity + label floor 100·H + loss floor + coverage band with hysteresis; no ratio test | [C §7a] (G1) |
| DECIDE-4 (e-process scaling) | B: scaled Δ, here of ENS against CP1 = CPg. It drives the on-chain EARNED gate only; no claim uses it (D33) | [C §7c] (the pre-declared rule) |
| DECIDE-5 (gate on KelpDAO) | H = 8 + G1 + TAPE-TEST kind 3 + Foundry warm start + the july-train **coverage** board carried; e-process restarted at E = 1. Disclosed as pooling for CALIBRATED only. **Pass 2 disclosure (S12):** the rule chose (b) by 10/13 = 0.77 against a 0.80 threshold, and one restart opened 2 ticks late (11/13 would have chosen (a)). (a) and (b) give the same crunch window; (b) adds only the 13:45–17:03 UTC opening. (b) is kept as chosen | [C §7b] train-only rule (b); spec D9 |
| DECIDE-6 (v2) | A: H = 8, s = 1 and the v2 feature constants everywhere | [C §9] |

## 4. Data kinds and order

| Kind | Source | Use |
|---|---|---|
| TAPE-TRAIN (kind 1) | july-train | warm-up and all tuning; in Foundry only (`make warmstart`) |
| TAPE-HOLDOUT | july-holdout | twin only |
| TAPE-TEST (kind 3, new) | KelpDAO, blocks 24,906,625–24,913,825, at 1× | R-GATE, R-TAPE, R-PARITY; descriptive rows. **No claim** (S9) |
| BANK | bank-v0: bank-clean and bank-causal (twin) | recorded S0.1c and S0.1d verdicts; descriptive re-analyses |
| BANK-FORWARD | onset after 2026-11-30, the v1.1 miner rule | C1, C4a, C4b, C5, C7, C8 (twin), one look (§6) |
| MAIN-FORWARD (kind 0) | live FR-MAIN | C1, C2 (descriptive), C4b; e-processes descriptive only (D-5) |
| DEMO (kind 2) | the Mini (ticks 250–370), `make demo`, and `make demo-loop` (the synthetic fixture with the gate relaxed: a harness check) | never used for claims |

**Order (chain and Foundry).**
1. july-train warm-up from the persistence init (Foundry), then freeze the head bias and take FROZEN (F = W,
   θ_FRZ = θ_ESN).
2. Install with `initState`: for TAPE-TEST, with the coverage board under kind 3; for MAIN-FORWARD, with a fresh
   board.
3. The reservoir, EWMAs and ring reset at every tape change; weights, θ and the Hedge carry over.
4. The e-process starts at 1 in every kind.

## 5. Verdict rules (decided now)

**Common** (Pass 2, spec D39).
- **MAIN-FORWARD:** joint-market block bootstrap with **non-overlapping** blocks (the tape's commit ticks cut into
  consecutive blocks of **256 ticks**, the same time-aligned blocks for all three markets; each resample draws
  ⌈K/256⌉ of them with replacement), 2,000 resamples, numpy `default_rng(7)`, percentile 95% CI. This is
  `research/v12/boot.py` `joint_block_ci(..., scheme="fixed")`, which produced every joint-block CI quoted in this
  file. Blocks of 64 and 512 are reported beside it. A verdict that changes with block length is reported as "not
  robust" and is not claimed. The moving-block variant (`scheme="moving"`: overlapping blocks of exactly 256 ticks) is
  reported beside it as information; it is not part of the verdict. (S0.1's per-market 64-tick blocks broke the
  cross-market shock and were too narrow [RT2 S7].) The same procedure gives TAPE-TEST's descriptive CIs.
- **BANK-FORWARD (and any bank CI):** the verdict CI is a **calendar-week block bootstrap**: episodes grouped by the
  UTC ISO week (year, week) of their onset (`boot.py` `week_key_iso`), groups resampled with replacement, 2,000
  resamples, seed 7. The calendar-cluster bootstrap of §6 is reported beside it. (Adjacent clusters are correlated,
  lag-1 0.25–0.41, and week blocks widen bank CIs 1.3–1.6× [RT2 S8].) **Grouping note (phase A):** the red team's
  week-block CIs grouped episodes by the epoch week (Thursday-based) of their calendar cluster's start. Under this
  section's rule the bank-clean values are HALLA/CPg [0.990, 1.016] (red team [0.994, 1.016]), ESN/CPg [0.983, 1.019]
  ([0.988, 1.018]), ESN/LIN [0.928, 0.958] ([0.929, 0.958]) and ENS/ENS-FRZ [0.931, 0.953] (the same); no reading
  changes [S0.1e §2]. This file quotes the ISO-week values.
- "UB" is the upper bound and "LB" the lower bound. Forecasts are scored clamped to [0, 1] in every verdict and
  descriptive ratio computed off chain, as in S0.1c. (Under spec D43 the chain's lanes may exceed 1; under spec D44
  the chain scores min(lane, 1), so its own board and the off-chain computation score the same values. The off-chain
  computation from `Committed`/`Scored` clamps each lane to [0, 1] first. Coverage is the same either way, because
  y ≤ 1.)
- **Stressed label:** u ≥ 0.95 at commit.

| ID | Rule (on unseen evidence only) |
|---|---|
| C1 | Holds on a source if ENS/ENS-FRZ has **UB < 1 at the one-sided 0.0125 level** (the upper end of a two-sided 97.5% CI). C1 holds if it holds on at least one forward source; two sources, Bonferroni: family-wise ≤ 0.025 (§7). MAIN-FORWARD: one look at the checkpoint (7 × 24 h after FR-MAIN's `lockConfig` block), only if n/H ≥ 100 there; otherwise "insufficient". If FR-MAIN is not live through the checkpoint (its REACT budget depends on the judging window, not yet confirmed), MAIN-FORWARD is reported as "not reached", and C1 rests on BANK-FORWARD at the same one-sided 0.0125 level. BANK-FORWARD: one look (§6). ENS-FRZ is computed off chain from `Committed`/`Scored` and the committed `InitState` (build plan P6). ESN/ESN-FRZ, which is on chain directly, is reported next to it as descriptive |
| C2 | Descriptive: ENS's pooled coverage against [0.86, 0.94] per kind, with every predictor's coverage printed next to it. MAIN-FORWARD at the checkpoint with n/H ≥ 100 |
| C4a | Met only if ENS/CPg has UB < 1 (one-sided 0.025, week-block CI) on BANK-FORWARD at its look. MAIN-FORWARD's ratio is reported next to it. **No e-process route** (D33) |
| C4b | No-harm check: met on a source if ENS/CPg has UB < 1.02 there. MAIN-FORWARD is evaluable only with ≥ 1,000 stressed labels at the checkpoint; otherwise "not evaluable (calm)". Margin 2% [DC] and the stressed-label minimum were set before either source exists |
| C5 | Met only if ESN/CPg has UB < 1 (one-sided 0.025, week-block CI) on BANK-FORWARD at its look. C5(b) is deleted. Otherwise no network-skill claim is made anywhere |
| C6 | Recorded from S0.1c (not met). Forward: descriptive only (D-1, D-2, W5) |
| C7 | Recorded from S0.1c (met, disclosed). Confirmed only if ESN/LIN has UB < 1 on BANK-FORWARD at its look |
| C8 | On BANK-FORWARD only, in the S0.1c vault sketch frozen at F1, first episode of each calendar cluster: X beats Y iff stuck(X) < stuck(Y), idle(X) ≤ idle(Y) + 0.5 pp (time-weighted), the week-block CI of the paired stuck-minute difference excludes 0, **and** an exact two-sided sign test on the differing episodes has p < 0.05. "Reacting helps" only if E beats A; "forecasting adds to reacting" only if B beats E; "the ensemble adds to the tuned rule" only if B beats D. Everything else, including TAPE-TEST and the seen bank, is descriptive (D-6). Expected outcome: no forecast arm wins |
| C9 | Descriptive: the median and p90 minutes with week-block CIs on bank-clean, and the share of crunches where the first run comes after u ≥ 0.99. No AI is involved, and the claim wording pairs it with C8's E-vs-A result (spec §11) |
| R-GATE | Deterministic: FR-LAB's `tierView` (or the tier carried in the last `TierChanged` at or before each tick) is CALIBRATED or EARNED at ticks 347, 358 and 367. **If it fails, no parameter is changed:** the result is reported and the pitch uses the fallback wording (spec §11) |

## 6. Bank protocol

Unchanged from S0.1c [VAR §4, C §2]; it applies to every bank number from now on.

- **Episodes.** The v1.1 miner rule: the first time u ≥ 0.99 after ≥ 3 h below 0.95, with a window from −6 h to
  +2 h; Ethereum Morpho WETH markets with ≥ 1,000 WETH, plus Aave Core WETH; KelpDAO and the training window excluded.
- **Clusters.** Connected components of episodes whose 8 h windows overlap in calendar time (any market), so
  clusters are time-disjoint. **Week blocks** (§5) group episodes by the UTC ISO week of their onset.

| Protocol | Episodes | Clusters | Labels scored | Start state | Use |
|---|---|---|---|---|---|
| bank-old | 702, onset order, state carried, every label scored | — | all (replays counted twice) | S_hold | comparability only; block CIs, too narrow [C §2] |
| **bank-clean** | 687 (the 15 overlapping the July span dropped); calendar-overlap-free, **not causal** | 398 | 552,419 fresh of 724,768 | S_hold | recorded verdicts, re-analyses |
| **bank-causal** | 195 (window starts after the holdout's end; first onset 2025-07-29) | 135 | 170,908 fresh | S_hold | recorded verdicts, re-analyses |
| **BANK-FORWARD** | onset after 2026-11-30 | as mined | fresh only | S_hold | confirmatory (C1) and secondary rules |

- **Within a cluster**, every episode starts from the cluster's entry state.
- **Exit state:**
  - head weights come from the episode that ends last;
  - each market's θ books and Hedge state come from the latest-ending episode covering that market;
  - markets not touched keep their entry values.
- **Fresh labels.** A label is scored only if no earlier-starting episode of the same cluster covers that market at
  that commit time.
- **The gate and the e-processes** run over the fresh-label stream in run order. The timing caveat is disclosed
  [VAR §4]: within-cluster order gives the gate and e-process steps calendar-later labels from other markets.
- **BANK-FORWARD's single look.**
  - The miner runs weekly from 2026-12-07.
  - The verdict is computed **once**, on the first weekly run that finds ≥ 30 clusters spread over ≥ 6 calendar weeks
    [DC], with the week-block CI as the verdict CI.
  - Before that the set is reported as "insufficient (n clusters, w weeks)".
  - No look is taken before the threshold.
- **Episodes after 2026-11-30** are the only clean bank evidence for new claims.

## 7. False-claim rates

Nominal, under the corrected bootstraps of §5 (joint-market 256-tick blocks; week blocks). The earlier draft's rates
were computed from per-market 64-tick blocks and calendar clusters, both shown to be anti-conservative [RT2 S7, S8].

| Claim family | Test | Rate |
|---|---|---|
| **C1, the only confirmatory claim** | UB < 1 at one-sided 0.0125 on each of two forward sources (MAIN-FORWARD, BANK-FORWARD), one look each; Bonferroni | **≤ 0.025 family-wise** |
| Secondary forward rules C4a, C4b, C5, C7, C8 | one-sided 0.025 each (C8 adds an exact sign test), not adjusted for multiplicity | stated per rule, not controlled jointly. A met secondary rule is reported as "met its pre-registered secondary rule (not multiplicity-controlled)" and is never a pitch headline |
| E-processes (D-5) | descriptive. Worded "conditionally better at some times (anytime-valid)". Never on BANK or TAPE-TEST for any headline | no claim |
| On-chain EARNED gate (PREPOSITION authority) | E ≥ 10 per instance and kind | ≤ 0.10 false opening per instance and kind (Ville) **under the conditional null**. It is not a test of total-loss superiority: on seen data ESN's scaled-Δ process against CPg reaches E ≈ 3.8e9 on bank-clean, where ESN/CPg = 1.005 [RT2 S1] |
| C2 (calibration band) and the CALIBRATED gate | not a test of skill. Its false-pass rate under mild miscalibration is **not** controlled: window coverage varies 7–47× more than a binomial (n_eff ≈ 11–73 labels) [RT2 S4] | stated, not bounded |
| R-GATE, R-TAPE, R-PARITY | deterministic checks | none |
| S0.1c's and S0.1d's recorded verdicts | VARIANTS' rules on seen sets; the sets were re-analysed by several studies | nominal, not confirmatory |

**Validity notes (Pass 2, S11).**
- N1 (random signs of the observed bets) only simulates Ville's inequality on a symmetric sequence; it cannot fail, and
  it is not cited as evidence of validity.
- N2 (block-resampled bets) is not an instance of the conditional null, and (i) and (ii) failed it [C §7c]; the
  chosen (iii) also fails N2 on bank-old (0.110) and bank-causal (0.115) and was reported, not checked.
- Neither null probes the gap between conditional and total-loss superiority. The ESN bank-clean case above is the
  marginal-null counterexample, and it is why no "beats" claim may rest on an e-process.

## 8. Arms and the vault protocol

Spec v1.2 §8 is normative.

- **Arms.** A (team Equalize), E (team Equalize + TRIGGER poke), C2 (our `ForesightStrategy` in its static mode, no
  forecast: static floor 1100 bps, PREPOSITION by rule),
  D (CPg, gated TRIM, floor 1500), B (ENS, gated TRIM, PREPOSITION only if EARNED, floor 1500).
- **Same in every arm:** frames, vault sizes (50 tWETH), starting split, allocator and Equalize parameters (team
  `example.json`, converted to Lasna blocks), and depositor requests.
- **Probe.** WithdrawProbe replays the pre-registered depositor stand-in (the vault's pro-rata share of mainnet
  lenders' withdrawals on the three markets, as in `make reproduce`), scaled and in mainnet order. Every request hits
  every vault in one transaction.
- **No floor or threshold is tuned on TAPE-TEST or any bank set.** No FLOOR action is built (spec D32).
- **Disclosed asymmetries:**
  - A and C2 share RR-AC, while E, D and B each have their own RR [RV R21];
  - the lab's RRs watch clone Borrow/Repay/Liquidate, unlike the team's shipped `watchMarkets: []` (spec D26); the
    Mini (DEMO) uses `watchMarkets: []` (spec D34);
  - E exists in Foundry run 2 only (spec D14);
  - **action sets differ:** C2 may deallocate toward its floor (PREPOSITION by rule), B and D are TRIM-only unless
    EARNED. The same static floor restricted to TRIM had 152 stuck-minutes against C2's 47 at 1× in the sketch
    [RT2 S6]. C2-vs-B therefore compares the action set as well as the floor's source.
- **Externality** (the shortfall of the triplet's exogenous withdrawers, one-sided and net) is shown next to every
  verdict.
- **Frontiers.** Stuck-vs-idle across floors is reported for C2, D and B, instead of single tuned points (S6).

## 9. Published regardless of outcome

- Every table of §1 and §5, with N, CIs (both block lengths or both bank bootstraps) and which source each came from.
  That includes every unmet claim (C4a, C5, C6) and C8's "no forecast arm wins".
- **The negative result, in the README results section:**
  - the network alone does not beat a tuned conformal rule;
  - the Hedge does not reweight at the July-tuned rate;
  - in the vault sketch neither reacting alone nor the forecast beats a static floor or the tuned rule;
  - **S0.1d:** sizing the withdrawable floor by a forecast showed no benefit over a static floor of the same idle,
    and the forecasts matched current utilization (D-13).
- Hedge weight trajectories (D-1), the marginal effect of the network with the linear head (D-2) and decisions flipped
  (W5), including the shape of "near-uniform" where it holds and any negative pull before the KelpDAO locks.
- Gate timelines with intervals and reasons, the bank-onset open share (D-3), R-GATE's outcome, and EARNED status.
- The vault table for every arm, with episode counts, sign tests, frontiers, externality and the runs that executed.
- The fixed-point parity result (D-9), even if it misses tolerance: the declared run under spec D24 (missed) **and**
  the post-hoc rerun under spec D43 with its D44 rows (missed), side by side, the declared one first, each with its
  canonical label; the warm-start cross-check (DECLARE-6) and its comparison with the D44 warm start; the sabotage
  test (D-11); cost by mode (D-12).
- Operational failures (D-8): lost hops, timeouts, debt, skipped pokes, any `rrCall` in a window.
- Every deviation from this file (§10), with its date and which data had been seen.
- The Foundry trace hash, the warm-start hashes, and (once §10 of the spec passes) the twin's matching trace hash.

## 10. Decided after seeing which data (disclosures)

**From S0.1c** [C §10], carried over unchanged:
- its grids were shaped by every earlier result;
- HALLA-b30 and D@0.15 were added after the july-train choice and before any other tape (information only);
- after its first out-of-sample run, three reporting fixes were made (no choice changed);
- an N1-only validity rule would have picked non-inferiority; the pre-declared choice was kept.

**From S0.1d** [FL], carried over:
- it ran after S0.1c, on the same seen sets; VARIANTS.md was hashed before any non-train tape was loaded;
- the pre-declared objective tuned every primary floor arm to about 8.5% train idle (its 1× term was 0), so the
  primary comparisons test a high-idle regime;
- ADDENDUM-2 (the driver swap at a fixed configuration) is post hoc, hashed before it ran;
- its matched-protection Δidle measure also penalises static floors (C2 scores +0.70 pp), so it is not used as a
  forecasting cost; the @C2 analog shows a 2–5 bp idle difference in the forecasts' favour, confounded by
  configuration (information only).

**Made in spec v1.2 after S0.1c's out-of-sample results were known:**

| Decision | Spec ref | Direction |
|---|---|---|
| E-process lanes reset at the TAPE-TEST start (research's (b) carried them) | D9 | conservative: EARNED becomes harder; no CALIBRATED number changes |
| Loss floor kept, as research ran G1 (arch had deleted it) | D6 | fidelity; no data-driven change |
| D's floor = B's 0.15, after D@0.15's out-of-sample result (165 vs B's 225) was seen | D13 | conservative: a stronger comparator for B |
| D's Aave hand rule disabled (research's D had none) | D12 | fidelity |
| E redefined for the chain as the TRIGGER poke (research's E poked on ≥ 10% flow events) | D14 | mechanism, not outcome |
| Reservoir seed fixed to research's provisional seed instead of a future Lasna block | D11 (approved by the user) | the seed was fixed before any result; 24 other seeds reported in S0.1 |
| Variants not chosen by the train rule not built (α > 0, pooled, floors, CAL, NI margin, G2) | D3, D4 | removes unchosen options; no effect on the chosen configuration |
| C4b's 2% margin and BANK-FORWARD's single-look threshold | §5, §6 | set before any forward data, with seen data in mind |
| The claim wording of spec §11, which overrides the pitch draft | D15, D16 | the research decides the wording |

**Made in Pass 2 (2026-12-03), after S0.1c, S0.1d and the red teams' re-analyses of seen data:**

| Decision | Ref | Direction |
|---|---|---|
| No FLOOR action (forecast-sized floor not built) | spec D32 | follows the negative S0.1d result |
| C3 demoted to the R-GATE replay check, after seeing that the gate is open at bank onsets less often than elsewhere | D33, S3 | conservative: removes a claim |
| The e-process route of C4a and C5(b) deleted, after seeing HALLA vs CPg reach E ≈ 9,188 on seen BANK | D33, S1 | conservative: removes a route by which seen data already met a "beats" rule |
| TAPE-TEST and seen BANK removed from all claim evidence; C1 the only confirmatory claim; C8 on BANK-FORWARD only | D33, S9, S10 | conservative |
| Joint-market 256-tick blocks; week-block bank CIs; BANK-FORWARD look also needs ≥ 6 weeks | D39, S7, S8 | conservative: wider CIs |
| D-9 tolerances tightened and extended to coverage, tier ticks, e-process path | D24, S14 | stricter check |
| C4b relabelled a no-harm check, with a stressed-label minimum on MAIN-FORWARD | §5, S15 | set before forward data |
| (b) kept; its 2-tick margin and "buys only 13:45–17:03" disclosed | D9, S12 | disclosure; no change |
| The Mini's RRs use `watchMarkets: []` (DEMO only, no claims) | D34, J6 | presentation; no claim depends on it |
| C6's KelpDAO observation withdrawn (not robust to joint blocks) | S7 | conservative |

**Made in phase A (2026-12-03), after the first v12 outputs (S0.1e) were seen:**

| Decision | Ref | Direction |
|---|---|---|
| **Post-hoc addendum `research/v12/DECLARE-2.md`** (sha256 `9736e3127a2a8a1b494953a33b9dcf1046dd6dfc6f6d2ec832a9709f749f073f`, recorded 00:50:16 UTC): written after the declared `netmarg.py` and `gate_onsets.py` outputs were seen, hashed before the changed `netmarg.py` ran. It adds the own-reference material-publish flips (144 of 2,248; 6 of 22), split gained/lost counts and the not-both-clamped D-2 row (KelpDAO 16 bp). The declared outputs are unchanged and kept (`research/v12/results/netmarg.declared-run1.json`) | D38; S0.1e §3, §4, §7 | information only: every post-hoc number is labelled "post hoc"; the declared numbers are the ones quoted first |
| The bootstrap scheme named (non-overlapping joint blocks, `scheme="fixed"`), because "moving-block" described a scheme no quoted number used | §5, D39 | wording: the scheme that produced the quoted CIs; no number changes |
| Bank week blocks quoted with §5's own ISO-week grouping instead of the red team's epoch-week grouping (HALLA/CPg [0.990, 1.016] instead of [0.994, 1.016]) | §5, D39 | fidelity to the rule as written; every CI keeps its side of 1 |
| P1's hop work starts before the O2 spike reports, behind one seam for the label word | spec D42 | implementation order only; no claim, rule or configuration changes |

**Made in phase B (2026-12-03), after D-9's declared output and the vault and W0 outputs (S0.1e §9–§11) were seen:**

| Decision | Ref | Direction |
|---|---|---|
| `research/v12/DECLARE-3.md` (sha256 `42a6a995…9f5d`) was **declared before** `parity.py`, `vault_v12.py` and `w0_blind.py` ran on seen data; their numbers (D-9, C8's E_chain rows, C9) are its declared outputs | §2 | as declared |
| **Post-hoc addendum `research/v12/DECLARE-4.md`** (sha256 `a395488d…1183`): written after `parity.py`'s declared output was seen, hashed before `parity_posthoc.py` ran. It adds A4 (scoring on the chain's Q15 grid) and A5 (where clamping bites). The declared D-9 numbers are untouched and printed first | D-9; S0.1e §9 | information only: every A4/A5 number is labelled "post hoc" |
| **Spec D43 (a design change made post hoc):** after D-9's declared run missed on seen data (KelpDAO, july-train, holdout), and before F1, the chain's forecast lanes were widened from [0, 1] to [0, 65,535] Q15 (≈ [0, 2)); only the value sent to the store is clamped to [0, 1]. It restores the float design's mixing (S0.1c mixes unclamped experts), which A5 identified as the main cause of the ENS miss at locked markets. No parameter changes and nothing is re-tuned. D-9's declared result stays published (§9). P6 reruns D-9 under D43 with a script declared and hashed before it runs (`DECLARE-5.md`, §2), and R-TAPE's chain expectation is that rerun's output | spec D43, D24; §1.3 | toward fidelity with the float design every research number used; **disclosed as a change made after seeing a result on seen data**. As first written, the chain's loss-based scoring (Hedge losses, e-process, loss floor) still differed from S0.1c where a lane exceeds 1 (spec D43, last clause); superseded by spec D44 (below) |
| R-TAPE's float-twin values labelled as float values; the chain expectation comes from the rerun (filled in phase C, below) | §1.3 | labelling; no rule changes |

**Made in phases C and D (2026-12-03), after DECLARE-5's D43 rerun and the D43 Solidity warm start had been seen:**

| Decision | Ref | Direction |
|---|---|---|
| `research/v12/DECLARE-5.md` (sha256 `8e5947ac…3ebf`, recorded 03:59:37 UTC) was hashed **before** `parity_d43.py` and `echain_excl.py` ran on seen data; it is itself **post hoc**, since it declares a rerun of a design changed after D-9's declared miss. Its numbers: D-9 still missed under D43 (§1.3) | §2; S0.1e §14 | as declared; the declared D24 result stays first |
| **Spec D44 (a design change made post hoc):** after DECLARE-5's numbers were seen (≈ 06:15 UTC) and before F1, the chain scores the store value: every lane it scores (the seven losses, hence the block sums, the window ratio, the loss floor and the Hedge losses, and the e-process `den`) is read as min(lane, 1), and q\*_FRZ at maturity goes on the wide grid. The commits, the mix, the ACI offsets, the events and `predictNow` stay wide. It is S0.1c's float semantics exactly (S0.1c scored forecasts clipped to [0, 1]). It resolves Pass 4's escalation P0-1 and the phase C verifiers' FRZ finding. Its numbers are DECLARE-5's `d43_hcap` rows, chosen after they were seen: KelpDAO ENS L90 +0.106%, coverage 0.9014 against 0.9026, e-process gap 0.222; july-train +0.223%, 0.9098 against 0.9107, 0.256; holdout +0.028%, 0.9034 against 0.9049, 0.273. D-9 is still missed and is reported as missed. No parameter changes and nothing is re-tuned | spec D44; §1.3; S0.1e §16 | toward fidelity with S0.1c's scoring; **disclosed as a change made after seeing a result on seen data** (post hoc). Scoring the raw lanes instead would have left the e-process up to 0.97 off the float twin's in log10 E |
| **`research/v12/ADDENDUM-D44.md`** (sha256 `9333701b…2c1c`, recorded 06:32:16 UTC): **post hoc**, no new computation; it records D44 and quotes DECLARE-5's `d43_hcap` rows, each checked by `tests/test_d44_numbers.py` | §2; S0.1e §16 | information only; every D44 number says "post hoc" |
| **`research/v12/DECLARE-6.md`** (sha256 `b7a872a2…3412`, recorded 06:21:33 UTC): **post hoc**; the D43 Solidity warm start (`612bb0c`) had been read, so its part (i) is a reproduction check; its part (ii), the D44 warm start's tier changes and end state, was written before any D44 warm start existed. Result of (i): FR-BASE equal in every field; FR-LAB 23 of 24 tier changes equal (the 5th at tick 1,310 against 1,288), the float brain being the left-out cause | §2; S0.1e §17 | a cross-check of the recomputation, not a skill result |
| R-TAPE's chain expectation filled from the D44 rows (ENS coverage 0.901, ENS/CP1 0.850, e-process peak log10 E 1.77, ESN/ESN-FRZ 0.851); ENS/ENS-FRZ left without a chain expectation (not computed) | §1.3 | filled from rows chosen post hoc, labelled so |
| R-GATE reconciled with a warm start that ends CLOSED (FR-LAB MISCALIBRATED since tick 5,342 under D43, window 0.783): board (b) already starts from the end-of-july-train board; the pass criterion stays the three crunch ticks; the D44 warm start's end state is filled at F1 | §1.3; spec §5.3 | no rule changes; nothing tuned |
| Canonical study labels for the chain-semantics recomputation (spec §11); hash-locked DECLARE files keep their text | spec §11 | wording |
| C4a and C5 stated as questions ("Whether …"), so the hypothesis columns cannot be read as findings | §1.2 | wording; no rule changes |
| The Mini windows (mini-state ticks 0–249; the Mini and `make demo` ticks 250–370 from the end-of-249 state, with an adjacency check) and FR-MAIN's install order (paused until `lockConfig`) and funding guard | spec §5.5, §5.6 | DEMO and deployment only; no claim depends on them |

**Made in phase E (2026-12-03), after the D44 warm start and its DECLARE-6 comparison had been seen:**

| Decision | Ref | Direction |
|---|---|---|
| **The code made to match spec §4.1's closed-gate rule** (found by review, not by data: red-team log Pass 5, P7D-5). A tier or windDown publish is material only if the gate is open at the send (or in TRIGGER), a resend is judged again at its own tier, and an ack pokes only if the gate is still open at the ack. On july-train it removes the poke attempt at each instance's 12 downgrades to CLOSED (`summary.json` `pokes`: FR-LAB 56 → 46, FR-BASE 64 → 53) and changes no hash, score, tier or `InitState` (spec §5.3). The orchestrator chose the code fix over rewording the spec | spec §4.1, §7.11; §1.4 D-8 | conservative: fewer pokes, and none from a closed gate; nothing tuned |
| The deployment scripts refuse `lockConfig` until O3's commitments are mined (FR-MAIN: PREREG, CONFIG ×2, MODEL, STATE; the Mini: PREREG, CONFIG ×2, STATE) | spec §5.5, §5.6; §0 F2 | enforces F2's order; no claim depends on it |
| R-PARITY quoted in S0.1e §16's wording, the declared D24 result first; spec §11's parity row adds the float comparator (0.903) and the holdout (+0.03%, post hoc, within tolerance); spec §11's "how soon the vault runs" row carries the ungated-trigger qualifier in its wording | §1.3; spec §11 | wording; no number or rule changes |

**Made in phase F (2026-12-03), after phase E's commits (`68083bd` … `9246f12`); no new data seen:**

| Decision | Ref | Direction |
|---|---|---|
| **The closed-gate rule on the keeper channel** (found by review, not by data: the keeper fallback set `FLAG_KEEPER` on every publish, so with `F_KEEPER` on the store could poke the allocator on a CLOSED status or a downgrade's windDown). `_publish` now sets `FLAG_KEEPER` and the keeper gas limit only on a material publish. The keeper fallback is used only if O1 fails; the warm start runs with it off, so no hash, score, tier, `InitState` or `summary.json` field changes | spec §4.1, §7.11; §1.4 D-8 | conservative: no keeper poke from a closed gate; nothing tuned |
| R-PARITY quoted in spec §11's "Fixed-point parity" wording, verbatim (S0.1e §16 carries the same text), instead of S0.1e §16's earlier sentences | §1.3; spec §11 | wording; no number or rule changes |
| D-2, W5 and the PREREG sentences that quote their numbers name the quantity as the network with the linear head (mix\_{−net} keeps only CP1..CP3, spec §7.8; spec §11 "What the AI changes" rule (iv)) | §1.4, §11 | wording: the definition was always this; no number changes |
| C2 named as our `ForesightStrategy` in its static mode, with no forecast (spec §8; spec §11 "What protected", J6-8) | §8 | wording; C8's rule and its expected outcome unchanged |

**Made in phase G (2026-12-03), after phase F's commits (`b74985d` … `522a652`); no new data seen:**

| Decision | Ref | Direction |
|---|---|---|
| **The keeper channel's timing stated** (found by review, not by data). The keeper channel is judged at the send: the store pokes when the callback executes, so a material publish sent with the gate open whose callback executes on Base after the instance closed (late delivery, or a timed-out send that lands before its resend) still pokes once; the RR channel re-checks at the ack. No code or flag changes (`b74985d`'s behaviour), and the keeper is used only if O1 fails. D-8 reports any such poke | spec §4.1, §11 "Worst case"; §1.4 D-8 | disclosure and reporting; no rule, number or code changes |
| Spec §11 "Safety rail" may give D37's second count (the echo-state network's Hedge weight below 5% after 162–189 ticks) after the gate's (30 ticks), with the Foundry label | §1.4 D-11; spec §11 | wording; D-11's numbers unchanged |

**Made in phase H (2026-12-03), after phase G's commits (`95d8baf` … `a333302`) and the on-chain record `2f94bf3`; no
tape data seen:**

| Decision | Ref | Direction |
|---|---|---|
| **O2 passed on Lasna** (On-chain test, O2: TickContinueProbe `0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3`, deploy tx `0xd939def5145f37124d76132a384405cdd76246018ca3c7f13ae5417768d312cf`, stop tx `0xd7c7f78511d1f34a9b3ee8ab265d9b28459a5f0fcbb91be4687960cab1a96ba0`; 20 of 20 self-subscribed `TickContinue` deliveries with the data word intact, every hop-C-sized and hop-A-sized reaction completed). Spec D42's accepted risk (phase A row above) did not occur: split mode keeps the label word in `TickContinue`'s data and no `yPending` fallback is built. No precondition of this file names O2; F2's commits come after F1 | spec D42, §7.1, §7.11, §9.4 | none on any claim, rule or configuration: a transport check of the implementation |
| **O1 passed** (S0.2: of 11 pings, 10 of 10 poked loops closed with a passing status, 1 skipped by the test poker's own min gap, none failed; `reports/s02-loops.json`). The keeper fallback stays in the code and is not used for the Mini, so its FR-LAB keeps its installed flags and no `setFlags` is planned; D-8 still reports any `FlagsSet`, any publish with `FLAG_KEEPER` and any `KeeperPoked` | spec §4.1, §7.9, §9.4; §1.4 D-8 | operations; no claim, rule or number changes |

## 11. Known weaknesses, disclosed in advance

- **No method claim from KelpDAO.** It is one day, three markets, has shaped the design since S0.1, and has been seen
  by the float version of everything here. TAPE-TEST confirms the implementation, not the method.
- **The bank has been re-analysed by six studies and two red teams.** Only BANK-FORWARD is clean, and it may hold few
  or no episodes for months. Bank-clean is calendar-overlap-free, not causal.
- **The Hedge does not learn at the July-tuned rate.** The online gain comes from the experts (ENS vs ENS-FRZH, the
  copy with only the Hedge weights frozen, is 1.000) [C §4]. The effect of the network, with the linear head, on the
  published q90 is small: a median 7.5 bp on bank-clean and 0.5 bp on KelpDAO (16 bp where the clamp does not bind,
  post hoc), against a 2 pp threshold; removing them changes 14 of 3,206 and 0 of 26 run plans, while 643 of 2,248 and
  5 of 22 material publishes flip, counted against the last published value (S0.1e, float twin, seen data; D-2,
  W5).
- **The CALIBRATED gate is a weak test and mostly a regime indicator.** It flaps 4–8 times a day; window coverage is
  7–47× noisier than binomial; B's and D's gates agree 84–90% of the time. On KelpDAO it opens because the forecaster
  starts to miss. Across bank onsets it is open less often than on ordinary ticks (41.5% against 63%) [RT2 S3, S4].
- **No lead time.** H = 8 ticks (10.7 min) is shorter than the team's 12-min min gap, and 633 of 701 bank onsets go
  from u < 0.95 to ≥ 0.99 within one min gap; no predictor warns on them [S0.1].
- **The research numbers are float.** Every on-chain or Foundry number may differ (D-9), and the parity check missed
  twice: under spec D24's clamp the chain-semantics recomputation's ENS coverage on KelpDAO was 0.833 against the
  float 0.903 (declared); post hoc, under spec D43+D44, coverage is within tolerance (0.901) but ENS L90 (+0.22% on
  july-train, +0.11% on KelpDAO) and the e-process path (up to 0.27 in log10 E) are not. D43 and D44 were both
  chosen after seeing results on seen data. They do not touch the experts' own shifts (Q24 parameters, integer ACI).
  The recomputation's brain is float, so R-TAPE's ESN-dependent expectations are approximate. Twin first-open ticks
  may be one tick early [C §10].
- **The warm start ends CLOSED.** Under D43 and under D44 (`9ab6f56`, the same tier history) both FR-LAB and FR-BASE
  end july-train MISCALIBRATED with window coverage about 0.78, below the open band, and the KelpDAO run starts from
  that board (b-cov). The crunch-window expectation already assumes this start; the earlier intervals may move.
- **The vault evidence is a rough sketch plus one replay.** Stuck time sits in 2–22 of 398 tapes; stuck-minutes are
  close to count data, and exact tests are weaker than the bootstrap CIs suggest (C2 − A at 1×: p = 0.125) [RT2 S5].
  The lab is a replay with disclosed physics (carve-out, run demand, true-up, the depositor stand-in).
- **The floor study had little power** at 1×: bank-causal 1× has no stuck time in any arm, and bank-clean 1× has an
  irreducible 32 minutes from one tape for every floor from 0.14 to 0.50 [FL verification].
- **MAIN-FORWARD is likely calm.** At u ≈ 0.81, FR-MAIN may sit at NO_EVIDENCE (the loss floor) for its whole window,
  and C4b may be "not evaluable (calm)".
- **The FR-level twin is partial** (R12 open). The TypeScript twin reproduces `make warmstart`'s hashes and its
  per-tick storage dump in both semantics modes, and its event chains over the model path's 11 event types equal
  Foundry's on july-train for all three instances (`d0b77a8`, spec §10); its publish path is not twinned. Until R12
  closes, spec §11 item 5's twin wording is not used for FR-level quantities; the wording is "state computed by the
  identical bytecode in Foundry".
- **Externality.** TRIM withholds supply from crunching markets: part of the protection is paid by other lenders.
  Floors that rise with utilization hold back more than a static floor of equal idle [FL].

## 12. Checklist before F1

The exact commands, the order and the field-by-field fill table are in `docs/design/v1.2-build-plan.md` §3 step 4
(4a preconditions, 4b edits, 4c freeze). F1 waits for the user's go.

- [x] user decisions recorded: test first (S0.1d run; done), D11 approved, D20 approved (spec U1–U3)
- [x] red-team Pass 2 logged and applied (`docs/design/v1.2-redteam-log.md`)
- [x] `research/v12/DECLARE.md` written and hashed, with the script hashes (FV5): `1d75f63f…c021` (§2); post-hoc
      addendum `DECLARE-2.md` `9736e312…073f` disclosed (§10)
- [x] an addendum hashing `parity.py`, `vault_v12.py` and `w0_blind.py` before they ran: `DECLARE-3.md`
      `42a6a995…9f5d` (declared before running); post-hoc `DECLARE-4.md` `a395488d…1183` disclosed (§10)
- [x] parity check D-9 run on july-train, the holdout and KelpDAO with the extended tolerances: **missed** (declared;
      S0.1e §9); attach `research/v12/results/parity.json` (`10855b20…73e5`) and `parity_posthoc.json`
      (`d1df8602…a04d`) to F1
- [x] spec D43 recorded as a post-hoc design change (§10)
- [x] `DECLARE-5.md` (the D-9 rerun under spec D43) hashed before the rerun: `8e5947ac…3ebf`, 03:59:37 UTC (§2)
- [x] the D43 rerun run (`parity_d43.json`, `b62944fa…3045`; missed, post hoc) and listed for F1 beside the declared
      run (§2); R-TAPE's chain expectation filled from its D44 rows (§1.3)
- [x] spec D44 recorded as a post-hoc design change (§10); `ADDENDUM-D44.md` `9333701b…2c1c` and `DECLARE-6.md`
      `b7a872a2…3412` hashed (§2)
- [x] R-GATE reconciled with a warm start that ends CLOSED (§1.3)
- [x] D44 committed (`9ab6f56`: reactive 267 of 267, forge 527 passed with 2 env-gated skips, every spec §9.1 and
      §9.2 gate met), with the D44 warm start
- [x] phase E's closed-gate poke fix (spec §4.1) committed together with P4's warm-start rerun (`summary.json`):
      `68083bd`, then `d0b77a8`, `00fb5d4`, `27b162e`, `b3c318e`, `23f56b4`, `9246f12`; on `9246f12` the orchestrator's
      rerun gave reactive 275 of 275, forge default 539 passed with 3 env-gated skips, vitest 214 passed (3 skipped),
      the app's 98, the v12 suite's 113, claims lint 0
- [x] phase F committed (2026-12-03 12:38 UTC): P1's keeper-channel fix `b74985d` (spec §4.1; every spec §9 gas and
      size gate met, `reports/sabotage.json` byte-identical), P5's `miniArms` and `test/e2e/RRGas.t.sol` `bb872d8`,
      P4's `make demo-loop`, the Mini's topology and the closed-gate poke record `39c5c30` (the warm start re-checked
      byte-identical), P5's driver `2f722a1`, P6 `104c649`, P7 and P7-app `40bde79`, P0 `522a652`; on `522a652` the
      orchestrator's rerun gave reactive 284 of 284, forge default 554 passed with 3 env-gated skips, vitest 238
      passed (3 skipped), the app's 99, claims lint 0
- [x] the phase F commit's hash (`b74985d`) written in place of the placeholder in spec §11 "Worst case", pitch K3b
      and the build plan's §7 (phase G, P0), before the spec's sha256 is taken (build plan §3 step 4b)
- [x] phase G committed (2026-12-03 14:06 UTC): P1's keeper-channel NatSpec (comments only, bytecode unchanged) and
      `ClosedGatePoke.t.sol` 17 → 19 tests `95d8baf`, P4's quiet `make demo-loop` and the Mini's FR fees at spec
      §9.1's phase F column `0604a23`, P7 `c815059`, P0 `57c2ac7`, P8's video draft `a333302`; the on-chain record
      `2f94bf3` (S0.2 passed 10 of 10; O2 passed, 20 of 20 deliveries; both torn down)
- [x] no O2 condition left: O2 passed on Lasna (On-chain test, O2; spec D42 resolved, §10 phase H); nothing in this
      file waits for an on-chain step before F1
- [x] phase H committed, the orchestrator's README count restamp last, with the suites and gates green on it; its
      last commit is the code commit at F1 (build plan §3 step 4a)
- [x] `make warmstart` and `make warmstart-check` rerun from that commit (expected byte-identical: the warm start runs
      with `F_KEEPER` off; on the phase E tree every hash was unchanged and only `pokes` moved); the hashes
      filled from `reports/warmstart/hashes.json` (§2) and the end states from `reports/warmstart/summary.json` (§1.3
      R-GATE)
- [x] DECLARE-6's D44 prediction compared with that warm start (`warmstart_predict.py --compare … --mode d44`) and the
      comparison attached, whatever it shows (§2; already run once on `9ab6f56`'s summary, S0.1e §17)
- [x] the configuration hashes from the warm start's `lockConfig` of FR-LAB, FR-BASE and FR-E filled (equal
      `tierParamsHash`; `hashes.json` `configLocked`)
- [x] `npx tsx ops/claims_lint.ts` at 0 findings on the tree to be frozen
- [x] code commit and spec sha256 filled; this file renamed `PREREG.v1.2.md`; its sha256 recorded in
      `reports/prereg/v1.2.sha256` (build plan §3 step 4 gives the exact steps)
- [ ] only then: the first full-day v1.2 KelpDAO run (`make reproduce`), `make mini-state`, `make mini`, `make demo`
