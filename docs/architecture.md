# Architecture: Foresight, a model that learns inside `react()` and steers the team's allocator

> **v1.2 (2026-12-03).** This document describes the v1.1 build. For v1.2 (the ensemble, the coverage-only gate, three
> hops, the warm start) [`spec-v1.2.md`](spec-v1.2.md) wins wherever they differ; the gate in plain words is
> [`gate.md`](gate.md). Section 6's worst case and section 8.1's costs are updated for v1.2's seed and wording.

Status: revision 1 (2026-12-02), Phase 1 (core, built and tested locally). Normative for this repository together with
[`spec.md`](spec.md) (v1.1), which it summarises and, where the implementation differs, overrides (section 10).
Package documents: [`reactive.md`](reactive.md) (ForesightReactive), [`brain-api.md`](brain-api.md) (numerics),
[`vault.md`](vault.md) (store and strategy), [`lab.md`](lab.md) (replay lab), [`research/S0.1-skill-report.md`](research/S0.1-skill-report.md).
Operating it: [`operations.md`](operations.md).

Nothing in this document is a live result. Everything measured below was measured in Foundry, on the real Omni system
contract and callback proxy from reactive-test-lib (omni branch), on real Morpho Blue and Vault V2 bytecode, or in
the offline research twin. Deployment is Phase 2 and 3 (section 11).

## 1. Context

Morpho Vault V2 serves withdrawals from two places only: idle assets and the liquidity market L. The Reactive
team's port of Morpho's reallocation bot (`lib/morpho-vault-v2-reallocation`, pinned at `bf6f162`) runs the bot's
strategies on-chain: `ReallocationReactive` (RR) on Reactive Network watches vault flows and borrower events and calls
back `ReactiveAllocator` on the vault chain, which snapshots the vault, asks a strategy (Equalize) what to move,
bounds the answer and executes it.

Three facts make exits fail in a supply run:

1. Equalize and the team's allocator react to **current** utilization. When every market heats up together Equalize
   moves nothing; when one is cold it moves the cold liquidity market's funds into the hot ones.
2. The allocator's liquidity reserve counts L's **free** liquidity. When L locks (u ≥ 99%) the reserve is gone, and
   `forceDeallocate` needs free liquidity too.
3. The team's allocator never reacts to other lenders leaving its markets (team decision D9: every run emits the same
   Supply/Withdraw events). With its shipped config a supply run by other lenders reaches it only through the vault's
   own flows or the heartbeat (about 4.8 h); with market watching on, also on an incidental Borrow/Repay.

KelpDAO, 2026-04-18 UTC, from archive reads: Aave Core WETH ≥ 99% at 19:45:23; L (wstETH/WETH-94.5) at 19:59:47;
M1 (wstETH/WETH-96.5) at 20:02:35; M2 (weETH/WETH-94.5) at 20:11:59. A 25,133 ETH supply run by curator vaults, with
no liquidations.

Foresight adds a forecast of the q90 of peak utilization over the next H ticks, made by a small recurrent network that
**trains inside `react()`**, and lets it act only through the team's own, unmodified contracts.

## 2. Goals and non-goals

Goals:

- G1. **The AI is part of the running system.** An echo-state reservoir with an NLMS q90 head is stepped, scored and
  trained on-chain, inside `react()`, on every exogenous Morpho event and every tick (spec 4.1–4.2).
- G2. **Authority is gated on-chain and bounded.** CALIBRATED (v1.1: calibrated and not worse than the best simple
  rule, CP\*; v1.2: a coverage license only, see [`gate.md`](gate.md)) may only withhold the bot's allocations (TRIM). EARNED (an anytime-valid e-process ≥ 10) may also
  pre-position capped liquidity (PREPOSITION). Every downgrade winds down; expiry returns the bot plan (spec 4.3).
- G3. **Per run, at least as liquid as the bot.** After every run, idle + withdrawable is at least what the team's
  bot would have left from the same state, its plan's *executable* outcome (vault.md 2.3; fuzzed through the real
  `_shape` and `execute`). A poke can still make a run happen sooner (section 6, "Worst case").
- G4. **Zero lines of the team's code changed.** RR, the allocator and Equalize compile from the pinned submodule and
  their runtime code equals the submodule's standalone build (section 8.4).
- G5. **Correct under Reactive's delivery model.** At-least-once delivery, zeroed or reorged origin coordinates, lost
  callbacks, debt: dedup cursor, never-revert `react()`, publish timeouts and resends, Base-side TTLs (section 7).
- G6. **Honest, reproducible claims.** `make reproduce` replays the four-arm experiment and prints the weights hash a
  chain run must reproduce; claims come from pre-registered rules and the research twin with CIs, never from a single
  run (spec 7, README "Results").
- G7. **No off-chain component in the loop.** Forecast, publish, ack, poke and rebalance are reactive transactions
  and callbacks. Off-chain code only replays tapes (the lab) and monitors (ops).

Non-goals:

- Creating liquidity. Foresight only times one vault's exit; part of the protection is paid by other lenders
  (externality, measured in section 8.3).
- Forecast skill against CP\* as a headline: the research twin refutes it (README "Results"). The headline is
  online-beats-frozen, calibration and the forward record.
- An LLM in the running system (decision D-LLM).

## 3. Components

```mermaid
flowchart LR
 subgraph M["Reactive mainnet 1597"]
  FM["FR-MAIN (shadow)"]
 end
 E["Ethereum Morpho x3 + Aave WETH"] --> FM
 FM -- setForecast --> SM["Base: ForecastStore-main"] -- ForecastAck --> FM
 subgraph L["Lasna 5318007"]
  FL["FR-LAB (MODEL)"]
  FB["FR-BASE (BASELINE)"]
  RB["RR-B (team)"]
  RD["RR-D (team)"]
  RAC["RR-AC (team), owned by RevivableLock"]
  PR["PreRegistry"]
 end
 subgraph B["Base Sepolia 84532"]
  TD["TapeDriver (REPLAY)"]
  CL["Morpho clones: 4 triplets"]
  FS["ForecastStore"]
  AL["Allocators AC, B, D (team)"]
  ST["ForesightStrategy -> team Equalize"]
  V["Vaults A, C2, B, D"]
 end
 TD -- "mainnet-id logs + TapeTick" --> FL & FB
 TD --> CL -- "Borrow/Repay" --> RAC & RB & RD
 FL & FB -- setForecast --> FS -- ForecastAck --> FL & FB
 FL -- "sync poke" --> RB
 FB -- "sync poke" --> RD
 RAC & RB & RD -- rebalance --> AL --> V
 AL --> ST -. view .-> FS
```

| Component | Chain | Source | Role | Runtime size |
|---|---|---|---|---|
| `ForesightReactive` (FR) | Lasna, Reactive mainnet | `src/reactive/` | Routes, dedups, mirrors, ticks, publishes, acks, pokes. One bytecode, instances FR-MAIN, FR-LAB, FR-BASE, FR-DEMO | 22,925 B |
| `ForesightTick` / `ForesightAdmin` / `Mirror` / `ForesightState` / `ForesightViews` | linked (DELEGATECALL) | `src/reactive/lib/` | The tick (with scores, ACI, e-process, tiers), configuration, event path, `initState`, read models | 18,418 / 21,366 / 4,761 / 3,920 / 5,064 B |
| `ForesightBrain` | linked | `src/brain/` (generated by `gen/brain.ts`) | Reservoir step, predict, NLMS update, level features; bit-exact with `ReferenceBrain.sol` and `twin/` | 11,359 B (D11 seed; 11,330 under the development seed) |
| `ForecastStore` | Base Sepolia, Base | `src/vault/` | Authenticated `setForecast` callback; statuses, TTL, `ForecastAck` with BaseTime ms and clone totals | 5,492 B |
| `ForesightStrategy` | Base Sepolia | `src/vault/` | Stateless `IReallocationStrategy` wrapping Equalize: TRIM, PREPOSITION, STATIC; `explain()` | 13,620 B |
| `ReallocationReactive` x3 | Lasna | team, unmodified | RR-AC (vaults A, C2; owned by `RevivableLock`), RR-B (owned by FR-LAB), RR-D (owned by FR-BASE) | 12,234 B |
| `ReactiveAllocator` x3, `EqualizeUtilizationsStrategy` | Base Sepolia | team, unmodified | One allocator per RR (an allocator has one reactive sender) | 19,053 / 3,314 B |
| `TapeDriver`, `WithdrawProbe`, `ExperimentMeter` | Base Sepolia | `src/lab/` | Replays the mainnet tape (labelled REPLAY), the depositor, the on-chain scoreboard | 21,601 / 4,926 / 9,292 B |
| `RevivableLock`, `PreRegistry`, `LabToken`, `OracleMock` | Lasna / Base Sepolia | `src/lab/` | RR-AC's owner (`revive()` only); commitments; allowlisted mocks | 738 / 2,300 / 2,813 / 106 B |

**Instances** (spec 3.1):

| Instance | Chain | Mode | Clock | Inputs | Acts on |
|---|---|---|---|---|---|
| FR-MAIN | 1597 | MODEL | Cron100 ≈ 81 s | Ethereum Morpho M1, M2, L (with AccrueInterest), Aave Core WETH | Base mainnet store (shadow: no vault reads it) |
| FR-LAB | 5318007 | MODEL | TapeTick (80 s of tape) | The TapeDriver's byte-identical mainnet-id logs | Vault B via RR-B |
| FR-BASE | 5318007 | BASELINE (CP\* + Aave hand rule, no tiers) | TapeTick | Same as FR-LAB | Vault D via RR-D |

**Arms** (spec 7.2): A = team Equalize via RR-AC; C2 = ForesightStrategy STATIC (a withdrawable floor from current
state) via RR-AC; D = FORECAST from FR-BASE; B = FORECAST from FR-LAB. FR-LAB never subscribes to the clone markets,
so B's own runs never leak into its labels.

## 4. Flows

### 4.1 The lab loop (one tick, split mode)

```mermaid
sequenceDiagram
  autonumber
  participant TD as TapeDriver (Base Sepolia)
  participant FR as FR-LAB (Lasna)
  participant S as ForecastStore (Base Sepolia)
  participant RR as RR-B (team, owned by FR-LAB)
  participant AL as Allocator B (team)
  participant ST as ForesightStrategy
  TD-->>FR: TapeTick(tapeId, T, truth)
  FR->>FR: hop A: close features, tick step, predict, commit, decide (TickContinue T,1)
  FR->>FR: hop B: mature T-H, score, NLMS, tier (TickContinue T,2|3|4 if a publish is due)
  FR->>S: hop C: setForecast(rvmId:=FR, ++epoch, ttl, flags, ids, q90, weightsHash) at 600k
  S-->>FR: ForecastAck(FR, epoch, Stored, BaseTime ms, totals)
  FR->>RR: same reactive tx: paused()? vaultInfo()? then poke(84532, B)
  RR->>AL: rebalance(rvmId:=RR, B, requestId) at 3.0M
  AL->>ST: computeReallocation(snapshot, params) [staticcall]
  ST->>S: getMany(FR-LAB, ids) [staticcall]
  AL-->>RR: RebalanceProcessed(B, requestId, status)
  AL-->>FR: RebalanceProcessed (observed)
```

The nested poke is the spec's answer to D9: FR's ack is the only trigger that reacts to a supply run. It runs only on
a Stored or Clamped ack of a material publish while the gate is open (spec v1.2 §4.1: a closed gate never pokes), and
it is gated on RR's own state (`inFlight == 0`, `failures == 0`, `attempts == 0`, min gap passed), so RR's backoff and
`RetriesExhausted` stay intact; otherwise FR emits `RRPokeSkipped(reason)` and RR's own triggers run the vault.
`test/e2e/FullLoop.t.sol` asserts this exact order and that the CallbackRequest, `RebalanceRequested` and `RRPoked`
are consecutive logs of one reactive transaction, with the callback's sender (rvmId) = RR-B.

### 4.2 Lost publish, Stale, expiry

```mermaid
sequenceDiagram
  autonumber
  participant FR as FR
  participant S as ForecastStore
  FR->>S: setForecast(epoch e), lost
  Note over FR: inFlight = e, sentAt = b
  FR->>FR: next tick, block >= b + 20: PublishTimedOut(e, 1), resend
  FR->>S: setForecast(e+1)
  S-->>FR: ForecastAck(e+1, Stored) (material: poke)
  S-->>FR: late delivery of e: ForecastAck(e, Stale) -> LateAck, no poke
  Note over FR: three timeouts in a row: PublishStalled, backoff 2^k ticks
  Note over S: no callback at all: validUntil passes, the strategy returns the bot plan
```

### 4.3 Tier change and wind-down

CLOSED → CALIBRATED publishes with `FLAG_GATE_OPEN` (material: poke). A downgrade (integrity strike, inferior ratio,
miscalibration) re-sends the last q90 with `FLAG_WIND_DOWN` for the rest of its TTL ("no snap-back"); the strategy
works TRIM-only until `validUntil`, then returns the bot plan. A downgrade to CLOSED sends that wind-down with the gate
already closed, so it is not material and never pokes; EARNED → CALIBRATED keeps the gate open, so its wind-down is
material and may poke (spec v1.2 §4.1: a closed gate never pokes). `test_windDown_afterAnIntegrityStrike_…` runs this
end to end; `test/reactive/ClosedGatePoke.t.sol` checks every closed-gate path.

## 5. State machines

**Publish (per FR).** `pub = {epoch, inFlight, sentAt, timeouts, pending, lastPubTick, lastPubTs, lastTtl,
backoffUntil}`. At most one publish in flight. Triggers: |Δq90| ≥ 2 pp (gate open, or BASELINE); heartbeat at TTL/2
(gate open); status every 30 ticks (CLOSED); tier change; wind-down; resend after a timeout (20 Lasna blocks, 40 on
mainnet). Material = Δ, tier or wind-down, sent while the gate is open (tier ≥ CALIBRATED; FR-E's TRIGGER mode at any
tier); only a Stored or Clamped ack of a material publish pokes, and only if the gate is still open when the ack
arrives (otherwise nothing is attempted: no `RRPoked`, no `RRPokeSkipped`). A resend keeps what the lost publish was,
except that its materiality is decided again at the resend: a publish resent after the gate closed is not material.
A wind-down is resent as a wind-down with the last q90s for the rest of their TTL (`P_WIND_SENT`). With the keeper
fallback on (`F_KEEPER`), the store runs the allocator itself when it writes a publish that carries `FLAG_KEEPER`, and
FR sets that flag (with the 3.0M keeper gas limit) only on a material publish, so a closed gate makes no keeper run
either: no publish sent while CLOSED makes the store poke (phase F, `b74985d`; `test/reactive/ClosedGatePoke.t.sol`).
The keeper channel is judged at the send only: a material publish sent with the gate open whose callback executes
after the gate closed still pokes once, where the RR channel re-checks at the ack. The consecutive-timeout count
saturates at 255 (the backoff is capped at 2^3 ticks), so an outage of any length never stops the ticks; an ack of the
epoch in flight resets it, and the owner's `resetPublish()` clears it and the backoff at once.

**Tier (per data kind).** CLOSED → CALIBRATED needs integrity (no strike hold, < 10% dropped labels), evidence
(8 complete blocks of 64 labels, n/H ≥ 100, reference loss ≥ floor), ratio ≤ 1.05 and coverage in [0.86, 0.94];
it stays while ratio ≤ 1.10 and coverage in [0.83, 0.97]. EARNED needs ln min_j E_j ≥ ln 10 and closes below ln 5.
The evidence floor alone means that on a fresh scoreboard with H = 12 and three markets the gate cannot open before
tick 412 (3 (T − 12) ≥ 1,200), about 9 h 9 min of tape: on the KelpDAO tape that is 21:11 UTC, after the crunch
(`test_gate_defaultEvidenceFloor_firstOpensAtTick412`). Integrity state survives tape changes correctly: at
`resetSlots` the gap marker is cleared and a running hold keeps only the ticks it had left, re-anchored on the next
tape's first tick (`test_tapeChange_*`). After `lockConfig()` the tier and model parameters and `initState` can no
longer change.

**RR (team, per vault).** Unchanged: `dirty`, `inFlight`, `attempts`, `failures`, min gap `minGapBlocks << failures`,
`ackTimeoutBlocks`, heartbeat. FR reads it and never writes it except through `poke`.

## 6. Trust model: who holds the key, and how it is limited

| Actor | Can | Cannot |
|---|---|---|
| FR-LAB and its owner | Publish clamped forecasts for B's ids (≤ 8 ids, q90 ≤ 100%, TTL ≤ `maxTtl`); poke RR-B, in v1.2 only while its gate is open and only if RR-B is idle (at most one run per min gap and allocator cooldown); `rrCall` on RR-B (curator-equivalent over B's scheduler only). The owner can also change the tier gate's thresholds (`setTierParams`), the learning rates (`setModelParams`) and the weights (`initState`), each with a public event (`TierParamsSet`, `ModelParamsSet`, `StateInitialized`), until it calls the one-way `lockConfig()` | Through FR-LAB itself: touch A, C2, D or their RCs; exceed the strategy's caps; leave B less liquid than the bot's executable outcome; choose amounts or markets; take custody. After `lockConfig()`: change the gate, the rates or the weights. (In the lab runbook the same key also holds every other role: see "One operator key" below) |
| FR-BASE and its owner | The same, for D | The same |
| `RevivableLock` (owns RR-AC) | `revive()`: pause then resume RR-AC with the caller's value (settles debt, restores subscriptions); anyone may call it | Anything else: no other function, no fallback, no receive. The control arms' scheduler is frozen at the hand-over |
| FR-MAIN and its owner | Publish to the Base mainnet store | Steer any vault (no strategy reads that store) |
| `ForecastStore` owner | Allow or revoke sources (revocation is an immediate kill switch); prime slots; set `maxTtl` ≤ 1 day; keeper targets; withdraw its balance | Write or alter a forecast (only the proxy with an allowed rvmId); move vault funds |
| Callback proxy, its owner and operators | Charge the store and allocators for delivered callbacks (`pay`). Because the rvmId is the first word of a payload the operators submit (`deliverCallback … onlyOperators`) and the owner can replace the implementation (`upgradeImpl`), they can also write as any allowed source (FR-LAB, FR-BASE) and trigger allocator runs as RR-B or RR-D, as the team's own trust table says of the proxy (team docs/architecture.md, 6.1) | Exceed what a source could do: forecasts stay bounded by the strategy's caps, the TTL (`maxTtl`) and revocation (`setSource(fr, false)`), and every run is still the team's allocator with its cooldown, maxMove and the bot-dominance guarantee. Mitigation: the store owner's revocation, and an ops check (to add to the dashboard) that every stored epoch matches a `PublishRequested` of the same epoch on Lasna |
| `ForesightStrategy` (no owner, no state) | Under a valid open forecast: cut the bot's allocations outside L (TRIM); with PREPOSITION, add capped deallocations to idle within the bot's unused move room | Allocate where or more than the bot does; deallocate less than the bot's executable amount; act on an expired, closed or unreadable forecast (bot plan exactly); revert where the bot does not |
| Allocator owners (curator) | Everything in the team's table (team architecture.md 6.1), plus choosing ForesightStrategy and its params per vault | — |
| TapeDriver owner (lab operator) | Open, advance, close tapes in order; shift pacing forward; supply the TapeTick truth and each frame's time and block (these are inputs, not logs) | Re-apply or skip a frame; alter a log (`TapeClosed.hashMatches` binds every log); alter a TapeTick truth or re-time a frame unnoticed (`TapeAttested.scheduleMatches` binds truth0, every tick's truth and time and every frame header against the schedule hash set before the open and committed in PreRegistry); touch vault funds |
| Anyone | Move mainnet features with real, costly flows; `revive()`; `coverDebt()`; fund contracts. **Emit a lab vault's `Withdraw` event at will** with a zero-asset `withdraw(0, vault, self)` (no token, no share needed; it passes VaultV2's gates): every such event is a paid reaction of the team RR that schedules that vault, so a looping caller can drain RR-AC, RR-B or RR-D into debt (`test_lockDown_zeroAssetWithdrawByAnOutsider_isNotBlocked_knownLimit`) | Hold lab tokens, so: supply, borrow, repay or flash-loan on the clone markets, or deposit into the vaults; `forceDeallocate` an arm's funds (every lab vault has a non-zero penalty, which an outsider has no shares to pay: `test_forceDeallocate_byAnOutsider_revertsOnEveryArm`); call `setForecast`, `poke` or `rebalance`. The RR drain is bounded operationally: RR balances with headroom (15 lREACT each), `ops/health.ts` burn-rate and debt alerts, the `revive()` / `depositTo` + `coverDebt()` / `rrCall(resume)` runbooks |
| One operator key (lab runbook, `--account deployer`) | Holds every lab role at once: FR-LAB and FR-BASE owner, ForecastStore owner, owner of the three allocators, curator of every vault with timelock 0, TapeDriver and PreRegistry owner. It can therefore change any vault's caps or strategy, `configureVault` or `executePlan` on A, C2 and D, and steer the replay | Do any of it silently: every such action is an on-chain admin event, and the spec's dashboard check ("zero admin events inside the official window", spec section 6; the dashboard is not built yet) is the control. Before the official window, hand allocator ownership and curatorship to a separate key or multisig with a non-zero vault timelock (docs/operations.md section 3) |

**Worst case (spec v1.2 §11, J7).** Per run, at least as liquid as the team's bot from the same state. A poke can
make the team's strategy run sooner than its own schedule would, at most once per its minimum gap and only while the
gate is open; our arm E shows (in our simulation, S0.1e) that sooner runs of plain Equalize can hurt (on the KelpDAO
day in Foundry, E had 0 s stuck at +1.07 pp idle: one tape); B and D apply a 15% floor on those runs. A closed gate
never pokes. The per-run guarantee compares with the bot's run from the same state, not with the bot's
own schedule; spec D41's optional property test (after a poke-induced run, is the withdrawable amount at least
min(before, floor target) under TRIM?) has not been run, so no bound beyond the per-run guarantee is claimed.

**Who can poke (spec v1.2 §11, J17).** After `lockConfig` nobody can open the gate. The operator can still call
`rrCall` on RR-B; any such call in a window is a public event, reported (zero expected). To be poked, the team's RR is
owned by FR; the upstream note ([`docs/upstream-d9-note.md`](upstream-d9-note.md)) proposes a minimal "poker" role so
that no ownership transfer is needed.

**Within a run, from a wrong or hostile forecast.** TRIM only withholds the bot's allocations (yield drag on what
stays idle). PREPOSITION's additions stay within max(0, maxMove × total assets − bot deallocations) per run (≤ 20%
with the team defaults), within outflowCap (20%) × free × (1 − liqSafety) per market, and aim at most maxExtra (30%)
of forecast withdrawable. Liquidity after every run is at least the bot's executable outcome. Exposure lasts until
`maxTtl` (900 s) or revocation. Native balances the proxy can draw: 0.02 ETH per store, 0.05 ETH per allocator.

## 7. Failure modes

Each row names the test that exercises it end to end (reactive-test-lib, real system contract) where one exists;
unit-level coverage is in the package documents.

| Failure | Detection | Effect | Recovery | End-to-end test |
|---|---|---|---|---|
| Lost setForecast callback | sentAt + 20 blocks | Resend under a new epoch; material again only if the gate is open at the resend | Automatic | `test_lostCallback_timesOutAndResendsUnderANewEpoch` |
| Lost callback delivered late | store epoch ≥ e | `ForecastAck(Stale)` → `LateAck`, no poke | None needed | `test_lostCallback_lateDelivery_isAckedStale_andNeverPokes` |
| Repeated timeouts | 3 in a row | `PublishStalled`, backoff 2^k ticks (k ≤ 3); Base TTL returns the bot plan; the count saturates at 255, so ticks keep training and scoring through any outage | Automatic on the next ack; `resetPublish()` (owner) clears count and backoff | `test_threeTimeouts_stall_andBaseExpiryReturnsTheBotPlan`, `test_timeoutCounter_saturatesAt255_andTicksKeepCommitting` |
| Wind-down publish lost | sentAt + 20 blocks | Resent as a wind-down: same last q90s, rest of their TTL, gate closed | Automatic | `test_windDownResend_keepsWindDownAndTheLastQ90` |
| Callback below its gas need | proxy keeps extraGas + maxChargeGas back | `CallbackFailure`, nothing stored, no ack | Timeout and resend | `test_coldSetForecast_tooLittleGas_failsCleanly_andTheResendLands` |
| Integrity strike (lost log, drift, gap, reorg) | TapeTick truth ≠ mirror | Gate CLOSED for 32 ticks; wind-down publish; mirror resynced | Automatic in the lab; `resyncMirror` on mainnet | `test_windDown_afterAnIntegrityStrike_trimOnlyUntilTtlThenBotPlan` |
| Same-block logs with zeroed coordinates | cursor (block, logIndex, hash) | Later logs look duplicate; the tick catches the drift | `F_SYNTH_INDEX` until the test-lib fix | `test_sameBlockFrames_withoutSynthIndex_laterLogsAreDropped_andTheTickCatchesIt` |
| Allocator cooldown | `RebalanceProcessed(Cooldown)` | RR-B/D keeps the vault dirty | RR's cron resend after its min gap | `test_cooldown_pokeInsideTheAllocatorCooldown_rrResendsAfterMinGap` |
| RR busy, within min gap, failing, exhausted, paused | `vaultInfo`, `paused()` | `RRPokeSkipped(reason)`; RR untouched | RR's own triggers and heartbeat | `test_skippedPoke_minGapAndInFlight_rrStateUntouched` |
| FR in debt (out of lREACT/REACT) | system contract debt | Subscriptions deactivated; no reactions; Base TTL → bot plan | Fund, `coverDebt()` (anyone) | `test_debt_frBaseInDebt_stopsReacting_vaultFallsBack_coverDebtResumes` |
| Store in debt to the proxy | proxy debt | Every later callback refused (`InDebt`) | `depositTo(store)`; FR's resend lands | `test_debt_storeInDebtToTheProxy_refusesCallbacks_untilDepositTo` |
| Forged callback (wrong rvmId) | store / allocator auth | Revert inside the proxy: `CallbackFailure`, no ack | None needed | `test_fullLoop_callbacksAuthenticateTheirSender` |
| RR-AC in debt | system contract debt | Control arms stop rebalancing | `RevivableLock.revive{value}()` (anyone) | `test/lab/RevivableLock.t.sol` |
| An RR drained by zero-asset `Withdraw` spam | `ops/health.ts` BURN_SPIKE / LOW_RUNWAY / DEBT | The RR pays one reaction per event; in debt it stops acks and cron, its vault's scheduler halts, FR's pokes skip (IN_FLIGHT) | Top up (`depositTo`), `coverDebt()`; RR-AC: `revive{value}()`; RR-B/D: `fr.rrCall(resume)` | `test/lab/LockDown.t.sol`, `test/e2e/UnhappyPaths.t.sol` (debt) |
| Tape change after an integrity strike | — | Gap marker cleared; a running hold keeps only its remainder from the next tape's first tick | Automatic | `test_tapeChange_gapAndHoldDoNotCarryIntoTheNextTape`, `test_tapeChange_runningHoldKeepsOnlyItsRemainder` |
| A handler reverts or runs out of gas | try/catch in `react` | `ReactFailed`, rolled back, log consumed | Investigate (never seen: fuzz and the full KelpDAO replay) | `Reproduce.t.sol` asserts 0 |
| Store or strategy context unreadable | gas-capped staticcalls | Bot plan, never a revert | None needed | `test/vault/ForesightStrategy.t.sol` (hostile store, allocator, vault) |

## 8. Costs (measured)

### 8.1 Reactive side (FR, `test/reactive/Gas.t.sol`; fee = 100 gwei × (gas + 100k))

**These are v1.1 numbers** (the v1.1 code at H = 16). Hop A, the one-hop tick and the brain were re-measured with the
D11 seed after M0 (`625f2cc`): the seed's longer immediates add about 630–660 gas to hop A at M = 3, which leaves hop A
after a missing tick 302 gas under the 300k gate; hop B did not change. The Cron100 rows were measured under the
development seed. The v1.2 hops are built and measured in the same test file, which passes at `f4baa35`; their
gates and the phase E values are in spec v1.2 §9.1.

| Path | Gas | Fee (REACT) |
|---|---|---|
| Split hop A (close, step, predict, commit, decide), lab max | 291,808 (299,698 after a missing tick) | 0.039 |
| Hop B (mature, score, learn, tier), max | 288,174 (296,327 with a tier change) | 0.039 |
| Hop C (publish) | 81,365 | 0.018 |
| Cron100 hop A / hop B (FR-MAIN) | 266,887 / 287,084 | 0.037 / 0.039 |
| One-hop tick, M = 3 (why the split exists) | 526,123 | — |
| BASELINE one-hop tick, M = 3 | 236,849 | 0.034 |
| Morpho event (Borrow / Supply / Withdraw) | 65.7k / 71.4k / 67.6k | ≈ 0.017 |
| Aave `ReserveDataUpdated` | 28,005 | 0.013 |
| ForecastAck + synchronous RR poke | 92,499 | 0.019 |

Budget per gate: split hop ≤ 300k (met), one-hop ≤ 456k (M = 2 only), every path < 760k (met).

### 8.2 Vault side (`test/vault/*Gas.t.sol`, `test/e2e/ColdPublishAndFrames.t.sol`)

| Path | Gas |
|---|---|
| Cold `setForecast`, 8 ids, whole callback tx through the live-parameter proxy (store pays via `pay`) | 271,868 (limit 600,000) |
| Cold `setForecast`, 3 ids, captured from FR's real CallbackRequest and delivered at exactly 600k, all accounts cooled (e2e) | 182,678 |
| Smallest workable callback gas limit for the 8-id cold publish | ≈ 330,000 |
| Full `rebalance` with Foresight PREPOSITION (3 deallocations) through the proxy | 806,655 (team limit 3,000,000) |
| `ForesightStrategy` standalone: gate closed / TRIM / PREPOSITION | 94,363 / 193,616 / 226,312 |

### 8.3 Lab and `make reproduce`

| Item | Measured |
|---|---|
| `openTape` (seed 12 clone markets) / frame / tick / frame with a probe request | 3.93M / 1.06M / 1.20M / 2.20M gas |
| KelpDAO day on Base Sepolia (≈ 3,800 frames, 1,083 ticks) | ≈ 4B gas (testnet) |
| `make reproduce`, full KelpDAO day, every reaction and callback through the real system contract | 13.1B Foundry gas, 44.5 s, 4,896 tape items, 3,054 reactive cycles |
| lREACT for the official KelpDAO run (estimate from 8.1) | FR-LAB ≈ 99, FR-BASE ≈ 52, RRs ≈ 10 |
| FR-MAIN per day (estimate from 8.1: 1,067 split ticks, ≈ 300 Morpho, 874 Aave events) | ≈ 97 REACT (spec estimate 75) |

### 8.4 "Unmodified", measured

`script/verify_team_bytecode.sh` builds the submodule standalone (its own foundry.toml, solc 0.8.35) and compares runtime
code with immutables masked. Locally, the three team contracts this repository deploys are byte-identical to the
standalone build: `ReactiveAllocator` 19,053 B, `ReallocationReactive` 12,234 B, `EqualizeUtilizationsStrategy`
3,314 B (`test/integration/TeamBytecode.t.sol`). The same check by `eth_getCode` passed on anvil forks of Base Sepolia
and Lasna after a full rehearsal of the deployment scripts (reports/phase1.md section 8). On the Mini's real
deployments (Base Sepolia and Lasna, 2026-12-03) both allocators, Equalize, RR-A and RR-B match the pinned commit
`bf6f162`, immutables masked ([`reports/team-bytecode-mini.json`](../reports/team-bytecode-mini.json)).

## 9. Decisions

- D1. **Two tiers** (spec D7). TRIM can only raise idle against the bot, so calibrated non-inferiority suffices;
  PREPOSITION takes liquidity from other lenders, so it needs anytime-valid evidence.
- D2. **One team RR and allocator per steering arm.** RR has one `allocatorOf[chainId]` and the allocator one
  `reactiveSender`; sharing them would let one arm's scheduler run another's vault.
- D3. **Ack-gated synchronous poke that reads RR's state.** Gating on the Stored ack removes the race between forecast
  and run; reading `vaultInfo` keeps RR's backoff and `RetriesExhausted` intact. The keeper flag is the fallback
  for a failed S0.2 (S0.2 passed on chain, 10 of 10 poked loops, so the Mini does not use it); it rides on material publishes
  only, so no publish sent while the gate is closed runs the allocator through it (judged at the send: a gate-open
  publish whose callback lands after the close still runs it once).
- D4. **Trim-only by default.** B is TRIM-only until EARNED; the research shows EARNED is not reachable as specified,
  so B never pre-positions in Phase 1–3 (section 11).
- D5. **Never revert after authentication** (FR `react`, store `setForecast`, strategy). A revert is
  indistinguishable from a lost callback and is still charged.
- D6. **Split tick in three hops.** One hop at M = 3 measures 525k, above the 456k gate; hops A/B/C fit ≤ 300k, and hop
  C is paid only on publish ticks.
- D7. **Libraries by DELEGATECALL, one storage layout** (ERC-7201 namespace): EIP-170 is the binding constraint.
- D8. **The lab replays real mainnet tapes, labelled REPLAY everywhere,** with byte-identical logs, a committed hash
  chain and a null-vault rehearsal (≤ 1 bp tracking, measured 0.056 bp on KelpDAO).
- D9. **TapeTick truth replaces AccrueInterest in the lab;** the mirror resyncs every tick and drift is an integrity
  strike.
- D10. **Controls are rules, not straw men:** C2 (static withdrawable floor) and D (CP\* + Aave hand rule, the same
  poke) share every parameter and frame with B.
- D11. **Team code pinned and unmodified,** compiled from the submodule through remappings; nothing vendored.
- D12. **e2e on reactive-test-lib with `F_SYNTH_INDEX`** until the upstream per-log `logIndex`/`txHash` fix lands; the
  live-parameter callback proxy replaces the library's default one (whose extraGas is 100k and coefficient 1.0).
- D-LLM. **No LLM in the running system** (spec 8).

## 10. Divergences

From the spec, collected from the package documents and this package. Each is documented where it is implemented.

| Spec | Implementation | Why | Where |
|---|---|---|---|
| Two-hop split tick | Three hops: A (predict, decide), B (score, learn, tier), C (publish only on publish ticks) | Hop A with a publish measured 336k (> 300k) | reactive.md 5 |
| FROZEN predicted at commit | Evaluated at maturity from the committed z | Same numbers; keeps F out of hop A | reactive.md 5 |
| `Forecast`/`Scored` carry the market id | Carry the slot index | One SLOAD per market per hop | reactive.md 9 |
| uint128 WAD loss sums, int64 e-lanes | Exact uint56/64 integer sums; int48 ln E lanes | Exact and smaller: a block fits one word | reactive.md 14 |
| Defaults from `research/config.json` | From `research/results/main.json` (H 12, s 2, η 0.01, γ 0.001, a 0.94, b 0.01) | config.json did not exist when FR was built | `ForesightDefaults.sol` |
| Clamp every merged deallocation to free × (1 − liqSafety) | The bot's own to min(vaultAssets, free); additions to free × (1 − liqSafety) | Cutting an executable bot deallocation would make F less liquid than the bot | vault.md 2.5 |
| need = min(floor − W, maxExtra), W before scaling | W on the plan the allocator executes (feasibility, maxMove scaling) | Sizing before scaling delivers about a fifth of the floor | vault.md 2.5 |
| TRIM cuts hottest first | Allocations into L are never trimmed | Cutting them adds nothing withdrawable | vault.md 2.5 |
| WithdrawProbe replays the most-exposed vault's Withdraw stream | `make reproduce` uses pro-rata lender redemptions: each mainnet Withdraw on the three markets × vaultAssets / supply(t0), merged to ≥ 0.05 tWETH (100 requests, 19.0 tWETH per vault on KelpDAO) | The research package has not produced the pre-registered schedule | `script/reproduce/prepare_tape.ts` |
| C2's floor tuned in the bench to B's July idle | 1,100 bps from the research sketch | Bench tuning is Phase 3 | `deploy/lab.json` |
| e2e on reactive-test-lib with per-log coordinates | `F_SYNTH_INDEX` on both FRs; a live-parameter proxy swapped into the library's registry | The library zeroes logIndex/blockHash/txHash and hard-codes its proxy parameters | `test/e2e/helpers/LabStack.sol` |
| Runbook: Base contracts, then Lasna | Allocators are deployed with a placeholder reactive sender, set in `Wire` (PHASE=base) | The allocator and the RR each need the other's address; the sender is a storage variable | `script/lib/LabDeploy.sol` |

From the team's defaults: only unit conversions (Reactive mainnet 0.8 s blocks → Lasna 1.083 s: minGap 900 → 665,
ackTimeout 2,500 → 1,847, heartbeat 21,600 → 15,956), `minFlowAssets` in tWETH (0.5), and the clone-market watches.

## 11. Risks and recorded decisions

- **No skill against CP\*.** The v1 twin's bank verdict (S0.1: 1.254 [1.236, 1.273], 25% worse) means CALIBRATED opens only
  intermittently (the loss condition holds in 14–51% of rolling windows) and EARNED never opens as specified. B is
  mostly the bot plan. Decisions DECIDE-1 to DECIDE-4 in `PREREG.draft.md` (drop † features, η grid, ratio
  hysteresis, e-process scaling) must be settled before PREREG is committed.
- **The research twin and the chain disagree on KelpDAO.** `make reproduce` scores FR-LAB on chain from the
  persistence initialisation (no July warm-up): model/CP\* 0.68, model/FROZEN 0.69, coverage 88.5% over 3,213 labels.
  The twin, warm-started on July, reports 0.912 [0.686, 1.242]. They answer different questions (cold start vs warm
  start, one tape vs CIs) and must be reconciled with the twin run from the same initial weights before any claim.
- **RR's own triggers pre-empt FR's poke.** With the team defaults and clone watches, most material acks in the
  KelpDAO replay found RR-B or RR-D within its min gap (FR-LAB 2 pokes, 11 skipped; FR-BASE 3 pokes, 38 skipped; every
  skip was MIN_GAP, none IN_FLIGHT, FAILURES or ATTEMPTS).
  This is the gate working as designed, and it limits how often a forecast can be acted on.
- **Nested poke on the real network** (S0.2): reactive-test-lib shows the callback's sender is the inner RC, as Lasna
  did in the spec's read-only check, and S0.2 has since run on Lasna → Base Sepolia and passed: 10 of 10 poked loops,
  pass mark 10 of 10 ([`reports/s02-loops.json`](../reports/s02-loops.json); torn down at `2f94bf3`). The keeper flag,
  on material publishes only, stays in the code as the fallback; the Mini does not need it.
- **The split tick's continuation on the real network** (On-chain test, O2): a probe on Lasna that emits
  `TickContinue` with a data word to itself received 20 of 20 deliveries over 10 cron ticks, the word intact, each
  reaction burning at least hop C's or hop A's gas (the least: 183,113 and 293,357 gas against 180,000 and 290,000),
  and both deliveries of a tick landed in one Lasna block, two blocks after the tick's Cron100 log; the probe emitted
  both continuations from its cron reaction, so a continuation emitted from a continuation's own reaction (hop B to hop
  C) first ran on chain in the Mini (O4, 2026-12-03; DEMO: 113 `TrainStep` events, 0 of 551 reactions failed)
  (`reports/deployments/spike-o2.json`; stopped at `2f94bf3`; `reports/mini-onchain.json`). The data-word fallback
  (`yPending`) is not taken.
- **The mainnet path, Ethereum origin to Base, is unproven** (S0.3). Script ready, not run.
- **The July warm-up hash** must be reproduced on chain bit-exactly; `make reproduce` prints the hash for its tape,
  and the same procedure applies to July.
- **Lab modelling choices** (carve-out, run demand, true-up, the depositor stand-in) are builder choices, each
  switchable, bounded by the null-vault rehearsal.
- **Externality.** TRIM withholds supply from crunching markets; part of B's protection is paid by other lenders.
  The meter reports it per arm.
