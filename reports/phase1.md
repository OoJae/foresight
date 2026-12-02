# Phase 1 report (core, built locally)

Date: 2026-12-02. Scope: spec section 11, Phase 1 ("Build all contracts and `make reproduce`") and its acceptance
list. Everything here ran locally: Foundry 1.8.3 (solc 0.8.35 resolved for ^0.8.29, cancun, via_ir), Node 26
(vitest 5.1.2), Python 3.12. **No deployment, transaction or key was used.** Raw logs: `reports/tmp/` (git-ignored;
regenerate with `make phase1`).

> **Updated after the 2026-12-02 review** ([`docs/reviews/2026-12-review.md`](../docs/reviews/2026-12-review.md)):
> 21 findings received. 11 are fixed in code with regression tests (R1, R2, R4, R7–R11, R13, R14, R20), 2 in
> configuration or text (R15, R19), and 6 by correcting false claims (R3 with ops alerts, R5, R6, R16, R17, R21).
> Deferred in whole or in part, with reasons in the review: the FR-level twin (R12), deployment (R18), the
> pre-registration choices on gate timing and the v2 config (R17, R11), the key hand-over script (R6) and an RR spend
> breaker (R3). Every count, gas figure and size below is from the rerun after the fixes.

## 1. Exact results

| Command | Result |
|---|---|
| `forge build` (default profile, every package, scripts included) | compiles; warnings only (lints, and initcode-size notes on test and script contracts, which are never deployed) |
| `forge test` (default profile, every package; fuzz 512 runs) | **339 passed, 0 failed, 0 skipped**, 38 suites, 23 s wall (`make phase1`) |
| `FOUNDRY_FUZZ_RUNS=4096 forge test --match-test testFuzz` (CI depth) | **32 passed, 0 failed**, 9 suites, 126 s (section 3) |
| `npx vitest run` | **49 passed, 0 failed**, 4 files (tape encoder and driver incl. the anvil end-to-end, brain twin/generator, `ops/health`) |
| `cd research && .venv/bin/python -m unittest discover -s tests` | **27 passed, 0 failed** |
| `make reproduce` (full KelpDAO day) | passes; 13,117,735,293 Foundry gas, about 25 s; `reports/reproduce.json` (log hash and schedule hash both match) |
| `script/verify_team_bytecode.sh` (local half) | 3/3 team contracts MATCH the submodule's standalone build, immutables masked |

`forge test` by package:

| Package | Suites | Tests |
|---|---|---|
| brain (`test/brain`) | 4 | 53 |
| reactive (`test/reactive`) | 12 | 119 |
| vault (`test/vault`) | 7 | 71 |
| lab (`test/lab`) | 10 | 76 |
| e2e (`test/e2e`, this package) | 3 | 18 |
| integration (`test/integration`, this package) | 2 | 2 |
| **Total** | **38** | **339** |

With vitest (49) and the research suite (27): **415 tests, all passing.** The 13 new Solidity tests are the review's
regressions (`test/reactive/ReviewRegressions.t.sol` 8, `test/lab/LockDown.t.sol` 2, `TapeReplay.t.sol` 2,
`PreRegistryAndToken.t.sol` 1).

## 2. Phase 1 acceptance (spec section 11)

| Item | Status | Evidence |
|---|---|---|
| Tests green | **Met** | Section 1 |
| 150+ tests | **Met** (415) | Section 1 |
| 500/500 Equalize parity | **Met** | `test/vault/ForesightStrategyParity.t.sol`: the team's 500 `equalize.json` vectors, read in place, for each fail-safe reason |
| 2k bit-exact vectors (twin ⇄ ReferenceBrain ⇄ Brain) | **Met** | 2,941 function vectors (step 698, update 692, predict 448, updateLin 404, levelFeatures 397, predictLin 302) + 416 reservoir entries, `test/brain/Differential.t.sol` and `test/ts/brain.test.ts` |
| Invariants at 4,096 runs | **Met** (32/32 fuzz properties) | Section 3 |
| Gas gates met | **Met** | Split hops ≤ 300k (max 299,036, hop A after a missing tick: 964 gas of margin), every path < 760k; `test/reactive/Gas.t.sol` asserts them (section 5) |
| Every artifact < 24,576 B | **Met** | `test/reactive/Sizes.t.sol`; largest ForesightReactive 23,362 B (section 6) |
| Unhappy-path end-to-end tests pass | **Met** | `test/e2e/UnhappyPaths.t.sol` 8/8 (section 4) |
| `make reproduce` | **Met** | Section 7 |
| Mutation score ≥ 90% | **Not done** | gambit is not installed in this environment and was not run; this item remains open |

## 3. Fuzz and invariants at the CI depth (4,096 runs)

Filled from `reports/tmp/fuzz4096.log` (`FOUNDRY_FUZZ_RUNS=4096 forge test --match-test testFuzz`):

**32 passed, 0 failed**, 9 suites, 126 s wall (758 s CPU), after the review's fixes. Every property is a stateful or stateless fuzz test
(the packages use no `invariant_*` harnesses):

| Suite | Properties at 4,096 runs |
|---|---|
| `test/vault/ForesightDominance.t.sol` | (a)+(b)+(c) dominance over the bot's executable outcome on random worlds through the real `_shape`/`execute` on real Morpho and Vault V2, locked markets included; an 8-run trajectory with tier flapping, checked at every run |
| `test/reactive/Fuzz.t.sol` | `react` never reverts and no handler fails (one hop and split); weights stay within ±8 under η = 1 and extreme flows |
| `test/reactive/Score.t.sol` | e-process lanes stay positive and bounded (a step never loses more than ln 0.55) |
| `test/reactive/Pack.t.sol` | one-word codecs of Core, Pub, Flow, Theta, Board equal Solidity's packing |
| `test/vault/ForecastStore.t.sol` | `setForecast` never reverts after authentication, exactly one ack, the right status |
| `test/brain/Differential.t.sol`, `ReferenceBrain.t.sol` | ReferenceBrain ≡ ForesightBrain for step, predict, update, predictLin, updateLin, levelFeatures; rtanh odd/monotone/bounded; step is a contraction; update keeps \|w\| ≤ 8 and moves q toward y |
| `test/lab/TapeDriverRules.t.sol`, `PreRegistryAndToken.t.sol` | triplet order is a permutation; token transfers conserve supply |

The vault package also reports 32,768 runs for its two dominance fuzzers (docs/vault.md).

## 4. End-to-end suites (this package; reactive-test-lib omni, the real Omni system contract)

`test/e2e/helpers/LabStack.sol` deploys the whole lab in the spec section 10 runbook order on one EVM split into Lasna
and Base Sepolia: real Morpho Blue + AdaptiveCurveIrm, 12 clone markets, four Vault V2 + adapters, the TapeDriver,
probe and meter, the team's RR x3 (RR-AC owned by `RevivableLock`, RR-B by FR-LAB, RR-D by FR-BASE), allocators x3 and
Equalize, ForecastStore, ForesightStrategy, FR-LAB and FR-BASE in split mode, and a callback proxy with the **live
Base parameters** (extraGas 80k, maxChargeGas 50k, coefficient 1.1) swapped into the library's registry.

| Test | Spec item |
|---|---|
| `test_fullLoop_frLab_tierChange_publishAckPokeRebalance` | The full loop for FR-LAB: TapeTick → hops A/B/C → TierChanged → setForecast (rvmId = FR-LAB, 600k) → ForecastAck(Stored, gate open, modelTag = weightsHash) → AckReceived → **CallbackRequest(sender RR-B), RebalanceRequested, RRPoked as consecutive logs of one reactive tx** → rebalance (rvmId = RR-B, 3.0M) → `RebalanceProcessed` → RR ack + `RebalanceObserved`; the strategy reads the stored epoch, TRIM only. Gate opened after 175 ticks (H = 4, relaxed tier parameters; the gate itself is tested in `Score.t.sol`) |
| `test_fullLoop_frBase_firstForecastPokesRrD` | The same loop for FR-BASE → RR-D → vault D, flags GATE_OPEN \| PREPOSITION \| kind |
| `test_fullLoop_frLab_closedStatusPublishesNeverPoke` | CLOSED status publishes are not material; vault B runs the bot plan (GateClosed) |
| `test_fullLoop_callbacksAuthenticateTheirSender` | Forged rvmIds: allocator and store refuse inside the proxy; no ack, nothing stored |
| `test_wiring_matchesTheRunbook` | Owners, reactive senders, strategies and params per arm; team defaults in Lasna blocks |
| `test_controlArms_runOnlyOnTheTeamsTriggers` | No Foresight trigger reaches RR-AC; a vault flow runs A through RR-AC and Equalize |
| `test_lostCallback_timesOutAndResendsUnderANewEpoch` | Lost callback: timeout after 20 blocks, resend under epoch + 1, materiality kept, poke |
| `test_lostCallback_lateDelivery_isAckedStale_andNeverPokes` | **Stale**: the lost publish delivered late is acked Stale → LateAck, no poke, RR untouched |
| `test_threeTimeouts_stall_andBaseExpiryReturnsTheBotPlan` | PublishStalled(3, 2); Base-side expiry → Equalize's plan, byte-identical |
| `test_windDown_afterAnIntegrityStrike_trimOnlyUntilTtlThenBotPlan` | **windDown**: CALIBRATED → drift strike → TierChanged(1→0, INTEGRITY) → last q90 re-sent with WIND_DOWN for the rest of its TTL → poke → TRIM-only → bot plan after expiry |
| `test_cooldown_pokeInsideTheAllocatorCooldown_rrResendsAfterMinGap` | **Cooldown** ack → RR-D stays dirty → its Cron1000 resend after 665 blocks executes |
| `test_skippedPoke_minGapAndInFlight_rrStateUntouched` | **Skipped poke** (MIN_GAP, IN_FLIGHT) with RR state untouched; RR's own timeout and resend |
| `test_debt_frBaseInDebt_stopsReacting_vaultFallsBack_coverDebtResumes` | **Debt** (Metered fees): FR stops reacting, D falls back on expiry, `coverDebt()` by anyone resumes it |
| `test_debt_storeInDebtToTheProxy_refusesCallbacks_untilDepositTo` | Store debt to the proxy: InDebt refusals until `depositTo`; FR's resend lands |
| `test_coldSetForecast_atLiveProxyParameters_landsWithin600k` | **Cold setForecast at the live proxy parameters**: FR-BASE's real CallbackRequest delivered by hand at exactly 600k, accounts cooled, Base-like fees, the store paying: **182,678 gas** |
| `test_coldSetForecast_tooLittleGas_failsCleanly_andTheResendLands` | At 200k: CallbackFailure, nothing stored; resend lands |
| `test_sameBlockMultiLogFrames_everyLogReachesBothFRs` | **Same-block multi-log frames**: two transactions (4 + 2 logs, Aave included) in one block; both FR mirrors equal the driver's; no drift at the next tick |
| `test_sameBlockFrames_withoutSynthIndex_laterLogsAreDropped_andTheTickCatchesIt` | Without `F_SYNTH_INDEX`, reactive-test-lib's zeroed logIndex/hash make later logs look duplicate; the tick's truth catches it (MirrorDrift, strike, resync) |

## 5. Gas (measured)

Reactive (`test/reactive/Gas.t.sol`, cold, intrinsic gas subtracted):

| Path | Gas |
|---|---|
| Hop A max / with publish due / gate open / after a missing tick | 291,175 / 290,049 / 297,624 / 299,036 |
| Hop B max / tier change / downgrade / first training hop B (one-time) | 288,174 / 296,327 / 89,588 / 394,045 |
| Hop C max / open gate / windDown | 81,365 / 84,112 / 75,334 |
| Cron100 hop A / hop B (FR-MAIN) | 266,887 / 287,084 |
| One-hop tick M = 2 / M = 3 / BASELINE M = 3 | 405,619 / 525,490 / 236,849 |
| Morpho event Borrow / Supply / Withdraw / Repay / Liquidate / first after a tick | 65,669 / 71,411 / 67,588 / 69,462 / 66,021 / 74,252 |
| Aave update / unrouted log | 28,005 / 5,875 |
| ForecastAck + synchronous RR poke / ack without poke | 92,499 / 27,104 |

The review's fixes cost 50 to 170 gas per reactive path (dispatch and the saturating timeout check); the init tick
after a reset reads the three scoreboards once more.

Brain (`test/brain/Gas.t.sol`, library frame / warm / cold; target): step 11,673 / 12,805 / 17,291 (12k); predict
3,166 / 4,500 / 9,047 (8k); update 16,132 / 18,135 / 22,706 (25k); predictLin 1,097; updateLin 4,725; levelFeatures
2,456.

Vault (`test/vault/*Gas.t.sol`, live-parameter proxy):

| Path | Gas |
|---|---|
| Cold setForecast, 8 ids, whole callback tx / minimum workable limit | 271,868 / 330,175 |
| Store execution: cold primed / later / cold unprimed (8 ids) | 178,009 / 172,709 / 312,309 |
| Equalize (3 markets) / ForesightStrategy gate closed / TRIM / PREPOSITION | 54,364 / 94,363 / 193,616 / 226,312 |
| Allocator plan with Equalize / with Foresight PREPOSITION | 291,570 / 436,111 |
| Full rebalance with PREPOSITION through the proxy | 806,655 (limit 3,000,000) |

Lab (`test/lab/LabGas.t.sol`): `openTape` 3,930,473; frame AccrueInterest + Withdraw (4 triplets, hooks) 1,057,996;
Aave frame re-emitted / filtered 673,342 / 499,048; tick with true-ups, tracking and meter 1,201,177; frame with a probe
request 2,200,028 (the schedule hash adds about 5.6k per frame and 5.7k per tick).

End to end (this package): cold 3-id setForecast through the live-parameter proxy 182,678; FR-LAB warm-up to the tier
change (175 ticks, every reaction through the system contract) 2.31B Foundry gas; `make reproduce` 13.1B
(13,117,735,293).

## 6. Sizes (runtime bytes; limit 24,576)

| Contract | Bytes | Contract | Bytes |
|---|---|---|---|
| ForesightReactive | 23,362 | TapeDriver | 22,133 |
| ForesightAdmin | 22,468 | ReactiveAllocator (team) | 19,053 |
| ForesightTick | 18,580 | ForesightStrategy | 13,620 |
| ForesightBrain | 11,330 | ReallocationReactive (team) | 12,234 |
| ForecastStore | 5,492 | ExperimentMeter | 9,292 |
| ForesightViews | 5,064 | WithdrawProbe | 4,926 |
| Mirror | 4,761 | EqualizeUtilizationsStrategy (team) | 3,314 |
| ForesightState | 4,156 | LabToken / PreRegistry / RevivableLock | 2,813 / 2,580 / 738 |
| ReferenceBrain (never deployed) | 4,927 | OracleMock | 106 |

## 7. `make reproduce`

The KelpDAO day (Ethereum blocks 24,906,625–24,913,823, 2026-04-18/19), 3,813 frames, 1,083 ticks, 5,153 logs; the
replayed hash equals the committed tape hash `0x9657…d2fa`. Every reaction and callback ran through the real system
contract (3,054 reactive cycles), and the driver's schedule hash (every TapeTick truth and frame time) equals the
encoder's `0x0418e215…1f96`. Defaults everywhere (tier gate not relaxed). Depositor: 100 requests per vault,
19.02 tWETH of 50, by the disclosed pro-rata rule (`script/reproduce/prepare_tape.ts`; schedule hash
`0xaeff38fa…56a9`).

| Arm | Requests / served | First-try fails | Failed attempts | Stuck min | Exit max (s) | Idle | Withdrawable | Yield drag vs A (per yr) | Externality (ETH·s / peak) | Runs exec / no-op |
|---|---|---|---|---|---|---|---|---|---|---|
| A Equalize (RR-AC) | 100 / 100 | 3 | 50 | 15 | 432 | 6.03% | 9.14% | — | 915,502 / 28.47 | 19 / 46 |
| C2 STATIC (RR-AC) | 100 / 100 | 1 | 4 | 7 | 432 | 9.37% | 12.38% | 0.157% | 920,295 / 29.73 | 45 / 20 |
| B FR-LAB (RR-B) | 100 / 100 | 2 | 46 | 8 | 252 | 6.45% | 9.59% | 0.016% | 915,349 / 28.47 | 19 / 46 |
| D FR-BASE (RR-D) | 100 / 100 | 0 | 0 | 0 | 0 | 13.42% | 16.25% | 0.295% | 920,627 / 29.80 | 46 / 20 |

- Verdict (pre-registered rule, `ExperimentMeter.verdict`): **B does not win**; rival D (0 stuck minutes, 13.42% idle).
  This outcome is structural (review R17, R21): FR-LAB's default gate cannot open before tick 412 on a fresh board
  (`test_gate_defaultEvidenceFloor_firstOpensAtTick412`), D has no gate, and the arms are not idle-matched.
- FR-LAB: 73 publishes, 73 acks, 2 pokes, 11 skipped (all MIN_GAP: RR-B had just run on its own triggers), 0 timeouts; 4 tier changes, first
  CALIBRATED at tick 503 (23:13 UTC, after the crunch), CLOSED (MISCALIBRATED) at the end. 3,213 labels scored on
  chain: coverage 88.51%, loss ratios model/CP\* 0.6788, model/LIN 0.9958, model/FROZEN 0.6922 (cold start, one tape,
  no CI: not a claim; the research twin, warm-started on July, reports KelpDAO model/CP\* 0.912 [0.686, 1.242]).
- FR-BASE: 288 publishes, 3 pokes, 38 skipped (all MIN_GAP).
- FR-LAB `weightsHash` at the end: `0xdbf66334e6a149f4fe2817df93cf23c58088fb20bf6f35fb2b6cd46d537d2f97` (seed
  `0xd93b84d7e0409e195f45475d3cd2a3b502678c54dfcb830de161978bb09b1832`). Three runs gave identical numbers and hash,
  and so did the two runs after the review's fixes (none of them changes the tick's arithmetic).
- The onset slice (`REPRODUCE_WINDOW=onset`: 56 ticks, 561 frames, 13 requests) and the synthetic fixture (the default
  for a plain `forge test`, 2.2B gas, 9.5 s) also replay end to end.

## 8. Deployment scripts

Written and compiled; **not executed against any network**: `script/00_SpikeNestedPoke.s.sol`,
`script/00_SpikeMainnetPath.s.sol`, `script/DeployBaseLab.s.sol`, `script/DeployLasna.s.sol`,
`script/DeployMainnet.s.sol`, `script/Wire.s.sol`, `script/Mini.s.sol`, `script/VerifyTeamBytecode.s.sol` (+
`script/verify_team_bytecode.sh`), shared logic in `script/lib/LabDeploy.sol`, configs `deploy/{lab,mini,mainnet}.json`.

**Rehearsed, keylessly, against forks of the real chains** (spec 10, "rehearsed on an anvil fork"; procedure in
docs/operations.md section 3). Nothing was broadcast to a network; forks read public state through read-only RPC.

1. Simulation only (`forge script` without `--broadcast`, public RPC fork, a funded address as `--sender`):
   `DeployBaseLab` on Base Sepolia, 108.1M gas estimated (≈ 0.0012 ETH at the 0.011 gwei quoted), and `DeployLasna` on
   Lasna, 48.6M gas estimated. Both ran to completion against the canonical Morpho, AdaptiveCurveIrm, VaultV2Factory and
   MorphoMarketV1AdapterV2Factory on Base Sepolia and the real system contract on Lasna.
2. The whole runbook on two local anvil forks (Base Sepolia and Lasna), with an impersonated operator funded only on
   the forks:

| Step | Fork | Transactions | Gas used |
|---|---|---|---|
| `DeployBaseLab` | Base Sepolia 84532 | 251 | 78,859,557 |
| `DeployLasna` (6 FR libraries, PreRegistry, RR x3, FR-LAB, FR-BASE) | Lasna 5318007 | 12 | 37,346,527 |
| `Wire PHASE=base` | Base Sepolia | 7 | 1,069,254 |
| `Wire PHASE=lasna` | Lasna | 41 | 24,755,911 |
| `VerifyTeamBytecode` (eth_getCode on the forks) | both | read-only | 3 allocators, Equalize and 3 RRs: **MATCH** |

   End state read back with `eth_call`: RR-AC owned by the RevivableLock, RR-B by FR-LAB, RR-D by FR-BASE; each
   allocator's reactive sender is its own RR and each RR's allocator its own allocator; the store allows FR-LAB and
   FR-BASE; vault B holds 50 tWETH; FR-LAB holds its 20 subscriptions (15 Morpho, clock, ack, Aave, RebalanceProcessed,
   TickContinue). Lasna deployment and wiring cost ≈ 62.1M gas, about 6.2 lREACT at 100 gwei, before the 115 lREACT of
   funding in `deploy/lab.json`.
3. **The rehearsal found one bug, now fixed:** `Wire PHASE=lasna` read the TapeDriver (a Base contract) for Morpho and
   the clone ids while running on Lasna, and reverted. The Base deployment file now carries `morpho` and the 12
   `cloneIds`; the second rehearsal above ran clean from scratch.

Not rehearsed: `DeployMainnet` and the spikes (their point is real Reactive delivery, which a fork cannot give);
`Mini` runs the same code with the arm mask A + B. Fork runs are recorded by forge under the real chain ids
(`broadcast/<script>/84532`, `…/5318007`); they were archived to `reports/tmp/rehearsal/anvil/broadcast/` and removed
from `broadcast/`, so no record there looks like a deployment.

## 9. Open items

- Mutation testing (≥ 90% killed) was not run (gambit not available here).
- Everything on chain is pending: S0.2, S0.3, the lab stacks, the July warm-up, FR-MAIN, the on-chain bytecode diff.
- The research twin's KelpDAO numbers and the chain's (above) are not comparable yet; run the twin from the same
  persistence initialisation and seed to reconcile them before any claim.
- The depositor schedule is a stand-in; research must produce the pre-registered most-exposed-vault schedule.
- C2's static floor (1,100 bps) and D's (a, b) are the research sketch's values, not the bench-tuned ones.
- PREREG DECIDE-1..6 (research) are open and change FR's defaults and gate. DECIDE-5 (FR-LAB's gate cannot open
  before tick 412 on KelpDAO) and DECIDE-6 (the v2 research rerun, with the chain's reservoir and features, tunes H = 8,
  s = 1) are pre-registration blockers from the review; `research/results/v2/` has the rerun.
- Review items deferred (docs/reviews/2026-12-review.md): the FR-level bit-exact twin (R12), the key hand-over script
  before the official window (R6), an RR spend breaker and a scheduler for `ops/health.ts` (R3), every on-chain item
  (R18).

## 10. Edits outside this package

- `vitest.config.ts` (repository root, new): excludes `lib/**` (and `research/`, `out/`, `cache/`, `reports/`).
  Without it `npx vitest run` collected 85 third-party Truffle/Hardhat test files from the submodule's own `lib/`,
  all failing; the repository's 3 files and 43 tests were unaffected.
