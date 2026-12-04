# ForesightReactive: the reactive core

ForesightReactive (FR) is the recurrent network that trains inside `react()` (spec section 3.1). One bytecode runs as
several instances:

| Instance | Chain | Mode | Clock | Inputs |
|---|---|---|---|---|
| FR-MAIN | 1597 | MODEL | Cron100 | Ethereum Morpho (with AccrueInterest) and Aave WETH |
| FR-LAB | 5318007 | MODEL | TapeTick | the TapeDriver's mainnet-id logs |
| FR-BASE | 5318007 | BASELINE | TapeTick | the same logs |
| FR-DEMO | 5318007 | MODEL | TapeTick | onset replays, with FR-LAB's weights via `initState` |

This document covers the package `src/reactive/` and its tests in `test/reactive/`. Section numbers refer to
`docs/spec.md`; the numerics are pinned in `docs/brain-api.md`.

## 1. Files

| File | Role | Runtime size |
|---|---|---|
| `ForesightReactive.sol` | `AbstractReactive`. Contains `react()`: it routes, deduplicates, and runs the handler through a self-call wrapped in try/catch. Also holds publish, ack and RR poke, owner wrappers and views | 23,362 B |
| `IForesightReactive.sol` | Types, events, errors (the ABI) | — |
| `ForesightDefaults.sol` | The documented default deployment (research S0.1 values) | internal |
| `lib/ForesightTick.sol` | The tick: features, steps, predictions, commits, maturation, NLMS. `ForesightScore` compiles into it | 18,580 B |
| `lib/ForesightScore.sol` | Exact losses, ACI, coverage, loss blocks, e-process lanes and tiers. Its functions are internal and compile into ForesightTick | — |
| `lib/Mirror.sol` | The event path: Morpho and Aave decoding, the mirror, the self-influence guard, the per-event reservoir step | 4,761 B |
| `lib/ForesightAdmin.sol` | Configuration, subscriptions, pause and resume, `lockConfig`, the board rebase at resets | 22,468 B |
| `lib/ForesightState.sol` | `initState`, `resyncMirror`, `freezeTwin`, `setKind` | 4,156 B |
| `lib/ForesightViews.sol` | Read models (`scores`, `slotState`, `tier`, `predictNow`) | 5,064 B |
| `lib/BrainCall.sol` | Lean DELEGATECALLs into ForesightBrain (same selectors and bits, no generic ABI encoder) | internal |
| `lib/FRStorage.sol` | Constants, structs and the ERC-7201 namespaced layout | internal |
| `lib/Pack.sol` | One-word load and store of the hot structs | internal |
| `lib/Q.sol` | Fixed-point helpers: half-to-even shifts and divisions, lanes, `ln1p` | internal |
| `../brain/ForesightBrain.sol` | The generated numerics library (brain package) | 11,359 B (D11 seed) |

`test/reactive/Sizes.t.sol` checks that every artifact is under 24,576 bytes; the largest is ForesightReactive at 23,362
B (1,214 B of headroom after the 2026-12 review's `lockConfig`, `resetPublish` and `configLocked`). The size test has
already caught one regression: a one-line change in `setFlags` made the via-IR optimizer inline differently and pushed
ForesightAdmin from 23.9 KB to 25.2 KB, which is why ForesightState was split out. The contract and its linked libraries
share one storage layout at `keccak256(abi.encode(uint256(keccak256("foresight.reactive.v1")) - 1)) & ~0xff`. The
libraries are called by DELEGATECALL.

**Linking.** Deploy ForesightBrain, Mirror, ForesightTick, ForesightAdmin, ForesightState and ForesightViews first.
Then deploy FR with `--libraries` entries for those six libraries. ForesightTick and Mirror link ForesightBrain, and
ForesightState links ForesightAdmin.

## 2. Configuration and defaults

The constructor takes `Deployment{mode, kind, model, tiers, centreQ24[10], invScaleQ24[10], w0, v0}`. The feature
scaler constants are immutables, so they are part of the bytecode and the config hash. Everything else has an owner
setter.

`research/config.json` did not exist when this package was built. `ForesightDefaults` therefore takes its values from
the `config` and `scaler` blocks of `research/results/main.json`, the S0.1 choice tuned on july-train:

- **Model:** H = 12, leak shift 2, η = 0.01, LIN η = 0.005, γ = 0.001 for all four predictors, hand rule a = 0.94 and
  b = 0.01.
- **Weight init:** w0 = v0 = persistence + 0.02. `keccak256(abi.encode(w0))` equals the research's init hash
  `0x1e42f5da…2007`.
- **Tiers:** ratio 1.05 to open and 1.10 to close. Coverage must enter [0.86, 0.94] to open and closes outside
  [0.83, 0.97]. n/H ≥ 100. Fewer than 10% dropped labels. A strike holds the gate for 32 ticks. The mean reference loss
  must be at least 0.0005.
- **Evidence:** EARNED opens at E ≥ 10 and closes below 5. The SKILL badge needs E ≥ 20. The drift tolerance is 1e-5 in u.

## 3. `react()`

`react(LogRecord)` is `onlySystem`; a non-system caller gets the authentication revert. After that it never reverts.

1. **Load and pause check.** It loads `Core` and returns if the contract is paused.
2. **Classify on (chainId, emitter, topic0):**

| Route | Match |
|---|---|
| MORPHO | one of the 6 Morpho topic0s, and `route[keccak(chainId, emitter, topic1 = marketId)]` is set |
| AAVE | `ReserveDataUpdated` from the configured chain, emitter and reserve (topic1) |
| ACK | `ForecastAck` from the store, with topic1 = this contract |
| HOP_B | our own `TickContinue` (split mode only); topic2 is the hop code |
| REBALANCE | the allocator's `RebalanceProcessed` with topic1 = our vault |
| TICK | TapeTick with the 32-bit tag of the tapeId, or the configured cron topic0 from `0x…fffFfF`. Cron data is never decoded |

3. **Admit through the dedup cursor.** Our own `TickContinue` logs skip this step: hop B runs once per tick and hop C
   re-checks its triggers, so a repeat is harmless. The cursor is one word per origin chain: (block, logIndex, low 64
   bits of blockHash, low 64 bits of txHash, the slots touched by that transaction).
   - A log at or below the cursor is dropped.
   - The same block with another hash emits `ReorgSuspected` and an integrity strike. The cursor adopts the new hash; a
     log at an index already processed is dropped. The mirror is resynced by the next TapeTick (lab) or by `resyncMirror`
     (mainnet).
   - Test-harness-only flag `F_SYNTH_INDEX`: reactive-test-lib's omni branch sends logIndex, blockHash and txHash as 0.
     Under the flag such records get a running per-block index.
4. **Run the handler** in `try this.dispatch(...)`. A failure rolls back that handler only and emits
   `ReactFailed(route, selector)`. The log is still consumed. The never-revert fuzz (`test/reactive/Fuzz.t.sol`) asserts
   that no `ReactFailed` ever occurs on random logs.

## 4. Event path (`Mirror`)

**Decoding**, checked against Morpho Blue's EventsLib:

| Event | Assets | onBehalf |
|---|---|---|
| Supply | word 0 | topic3 |
| Withdraw | word 1 (word 0 is the non-indexed caller) | topic2 |
| Borrow | word 1 (word 0 is the non-indexed caller) | — |
| Repay | word 0 | — |
| AccrueInterest | interest in word 1 | — |
| Liquidate | repaid in word 0, bad debt in word 3 | — |

Short data is ignored and never reverts.

**Mirror rules** (spec 5.2):
- Supply adds to tsa; Withdraw subtracts from tsa.
- Borrow adds to tba; Repay subtracts from tba.
- Accrue adds the interest to both totals.
- Liquidate subtracts the repaid assets from tba, then the bad debt from both.
- Subtractions floor at 0. Additions saturate at 2^104 − 1, about 2·10^13 ETH.

**Self-influence guard.** Supply and Withdraw whose onBehalf is the slot's `ownAdapter` move the mirror and the own-flow
tally `ownDu` (Q15). Nothing else happens: no step, no flow features, no peak. The tick removes `ownDu` from du_ex.

**Exogenous event.**
- **Accumulators:** the peak u (Q15); net borrow and net supply, each as Σ ±assets/prior tsa (Q20); the positive jumps
  (Q16); the largest drain divided by prior free liquidity (f8, Q12).
- **Reservoir:** in MODEL mode, one reservoir step with the event input e (Q12):
  `[±assets/prior free clipped ±4, supply flag, borrow flag, cross flag, f1s, f2s, 32·Δu_Aave clipped ±4, 0]`.
  - The sign is + for Withdraw and Borrow, − for Supply, Repay and Liquidate.
  - The cross flag is 1 when an earlier log of the same origin transaction touched another slot.
  - f1s and f2s are scaled at the post-event u.
- **AccrueInterest** moves the mirror only.

## 5. The tick (`ForesightTick`)

The order follows spec 4.2, test then train:

1. Close the features, and resync the mirror from the TapeTick truth in the lab.
2. Take the tick step.
3. Predict with every predictor and commit. Every commitment uses the weights from before this tick's updates.
4. Score the commitments of T − H.
5. Run NLMS on z_{T−H} with the matured labels, market by market in slot order.
6. Overwrite the ring slot.

`test_testThenTrain_bitExactAgainstReferenceBrain` replays steps 3 to 5 with `ReferenceBrain` and matches the
commitments, W, V and FROZEN bit for bit. `test_split_isEquivalentToOneHop` checks that the split and one-hop builds end
with identical weights, losses, e-process and θ.

**Tick numbers.** T is the TapeTick's tickNo, or a counter for cron.
- The first tick after a reset initialises the market. It does not predict and is not scored.
  - In the lab, the mirror takes the truth without a strike.
  - uPrev and the peak are set to u_0, and the Aave reference to the truth or the last update.
- A repeated or older tick is ignored.
- A skipped tickNo is an integrity strike (GAP). Labels whose window spans it are dropped (`LabelDropped`, reason GAP).
- T must stay below 2^24.

**Features.** Raw values are in Q24, then scaled once: `clip(rshift((f − c)·invS, 36), int16)` gives Q12.
- f1 = 4u − 2.
- f2 = −½·log2(max(1 − u, 2⁻¹⁶)), from `ForesightBrain.levelFeatures`.
- du_ex = u_T − u_{T−1} − ownDu, in Q20.
- f3 = 32·m3 and f4 = 32·m4, where m3 = EWMA¼(du_ex) and m4 = EWMA1/32(du_ex).
- f5 = 16·EWMA¼(nb); f6 = 16·EWMA¼(ns).
- f7 = 32·EWMA¼(positive jumps).
- f8 = the largest drain / prior free in the tick.
- f9 = 32·EWMA¼(Δu_Aave per tick), in Q24.
- f10 = max over the other markets of f3.
- EWMA update: m ← m + rshift(x − m, k), saturated to int24.
- Aave u = liquidityRate / (variableBorrowRate·(1 − RF)), Q24, with RF set by `setAave` (1500 bps).
- **These are the normative on-chain definitions.** The TypeScript twin must follow them bit for bit. The research
  float twin now follows them too (2026-12 review: nb and ns are summed per event over the prior tsa there as well, and
  Aave updates are merged with Morpho events in (block, logIndex) order); it still differs in number format only (float
  instead of Q20 EWMAs).

**Predictors.**
- **model:** W·z + θ_M.
- **CP\*:** u_T + θ_C.
- **LIN:** V·[f;1] + θ_L.
- **FROZEN:** F·z + θ_F, where F is the head at `freezeTwin` and θ_F starts there from the model's θ_M (the
  end-of-warm-up model, θ included, as in the research protocol). `freezeTwin` also drops every unmatured commitment
  (RESET), so no FROZEN label committed before the freeze is scored with the frozen head.
  - FROZEN never trains, so its commitment is θ_F(T) in the ring. F·z_T is evaluated when the label matures, from the
    committed z_T. This gives identical numbers and keeps F out of hop A.
- Every commitment is stored as a Q15 lane. In v1.1 each was clamped to [0, 1]. Since v1.2 (spec v1.2 D43 and D44,
  decided after the first fixed-point check had missed, and disclosed) every forecast lane, the ensemble's mix and
  FROZEN's q\* at maturity sit on a wide grid, [0, 65,535/32,768] (about [0, 2); `Q.q15Wide`), and keep that value in
  the commitments, the ACI offsets, the mix, the `Committed` and `Scored` events and `predictNow`. The chain scores and
  publishes each lane as min(lane, 1) (`Q.storeWad`): the seven losses, the block sums, the gate's ratio, the Hedge
  losses and the e-process use the capped value, and so do the `setForecast` payload, `lastQ90` and the 2 pp
  materiality test. Labels stay in [0, 1], so a miss (y > lane) is the same either way.
- **BASELINE** (FR-BASE): no brain and no tiers. It uses CP\* and the hand rule max(CP\*, u + b if u_Aave ≥ a); its
  "model" column is the hand rule. It always publishes with GATE_OPEN | PREPOSITION.

**Labels.** uHist lane (t mod 16) holds the per-tick peak (Q15): the max of the previous close, every exogenous
post-event u and the close. A commitment made at Tc matures at Tc + H, with y = max(uHist lanes Tc+1..Tc+H). It is
accepted only if the ring slot still holds Tc (otherwise STALE) and the window has no missing tick (otherwise GAP).

**Split tick** (flag `F_SPLIT`, the production setting at M = 3). FR self-subscribes to `TickContinue(uint64 indexed
tick, uint8 indexed hop)`. On Lasna this works with a data word (On-chain test, O2, 2026-12-03): a probe that emits
`TickContinue` to itself from a cron-triggered `react()` received 20 of 20 deliveries over 10 ticks with the word
intact, each reaction burning at least hop C's or hop A's gas, both in one Lasna block two blocks after the tick's
Cron100 log. The probe emitted both continuations from its cron reaction; a continuation emitted from a continuation's
own reaction (hop B to hop C) first ran on chain in the Mini (O4, 2026-12-03; DEMO): 113 `TrainStep` events, 0 of 551
reactions failed, no `LabelDropped` or `LearnLost` (`reports/mini-onchain.json`;
[`docs/operations.md`](operations.md) section 0).
- **Hop A** (the clock log): steps 1 to 3, the commit, and the publish decision (`F_PUB_DUE`). It then emits
  `TickContinue(T, 1)`.
- **Hop B:** steps 4 and 5 and the tier evaluation. It emits `TickContinue(T, 2)` when a publish is due, `(T, 3)` after a
  tier change, or `(T, 4)` after a downgrade (windDown).
- **Hop C:** the publish only.
- **Ring length** is H + 1, so hop A never overwrites a commitment hop B still has to score.
- **Lost hops:**
  - If hop B never runs, the next hop A drops its labels (HOP_LOST).
  - If hop C never runs, the next hop A decides again. The `F_TIER_PENDING` flag keeps the tier trigger.

The cost of hop C is one extra reactive transaction, paid only on publish ticks. The spec's two-hop split put the
publish into hop A; measured, hop A with a publish came to about 336k.

**x in the ring.** The tick step writes x_T only into the ring and sets `Flow.f8` bit 15. The next event reads x from
`ring[lastTick % ringLen]` and moves it back to `Market.x`. This saves two SSTOREs per market per tick.

## 6. Scores, calibration, e-process, tiers (`ForesightScore`)

**Loss.** 10ρ(y, q) is computed in Q15, where ρ is the pinball loss at τ = 0.9:
- 9(y − q) when y ≥ q;
- q − y when y < q.

The value is an exact integer, so the sums carry no rounding at all.
- Per block of 64 labels, each sum is a uint56 (a block is at most 1.9·10^7).
- The window holds the last 8 completed blocks.
- Views convert to WAD. These are uint56/uint64 integer sums rather than the spec's uint128 WAD. They are exact and
  smaller, so a block fits one storage word.

**ACI.** θ += rshift(γ·(1{y > q*}·2²⁴ − 0.1·2²⁴), 24), clamped to [−0.2, 0.3], per market and per predictor. Clamp hits
are counted.

**Coverage.** Each market counts n and covered for the published predictor. The strata are u ≥ 0.95 at commit, and a
drain of at least 10% of free liquidity in the commit tick.

**E-process** (spec 4.4). There are H lanes, j = T mod H.
- Δ is the mean over the scored markets of ρ_CP\* − ρ_model, floored to Q24.
- Update: ln E += floor(ln(1 + λΔ)). `Q.ln1pQ24` computes it as an atanh series in Q64. It is within 1 ulp of a
  60-digit reference and never above it.
- ONS: z = Δ/(1 + λΔ); A += z²; λ ← clip(λ + c·z/A, 0, ½), with c = 2/(2 − ln 3).
- Since λ ≤ ½ and |Δ| ≤ 0.9, each factor is at least 0.55. The fuzz test checks that a step never loses more than
  ln 0.55.
- min_j E_j comes from a floored int16 shadow (Q10, offset binary), so the gate is conservative.

**Tiers** (spec 4.3). The ratio and coverage verdicts are recomputed only when a block completes; integrity and the
e-process are checked on every scored tick.

| From → to | Requires |
|---|---|
| CLOSED → CALIBRATED | integrity (no strike hold, dropped < 10%), evidence (8 blocks, n/H ≥ 100, reference loss ≥ floor), ratio ≤ 1.05, coverage in [0.86, 0.94] |
| stays CALIBRATED | ratio ≤ 1.10, coverage in [0.83, 0.97] |
| → EARNED | CALIBRATED and ln min E ≥ ln 10 |
| EARNED → CALIBRATED | ln min E < ln 5 |

The CLOSED reasons are INTEGRITY, NO_EVIDENCE, INFERIOR and MISCALIBRATED. A tier change emits
`TierChanged(from, to, reason, ratio, coverage, eMin)`; the ratio and coverage are WAD, and eMin is ln E in WAD. Each
data kind has its own scoreboard (`setKind`), so kinds are never pooled.

## 7. Publish, ack, timeout, poke

**Triggers** (spec 5.3). Every publish is `setForecast(address(0), ++epoch, ttl, flags, publishIds, q90 WAD,
keccak256(abi.encode(W)))`, sent with `requestCallbackV_1_0` at a 600k gas limit (3.0M for a keeper publish). TTL =
min(maxTtl = 900, 8 × the measured tick), measured in seconds on the Reactive chain. The triggers:
- **≥ 2 pp:** |Δq90| ≥ 2 pp against the last publish, while the gate is open (or in BASELINE).
- **Heartbeat:** at TTL/2 while the gate is open.
- **Status:** every 30 ticks while CLOSED, and on the first tick.
- **Tier change, and windDown on a downgrade.** A downgrade to CLOSED re-sends the last q90 with WIND_DOWN for the rest
  of its TTL ("no snap-back").
- **Resend** after a timeout. A windDown is resent as a windDown with the last q90s for the rest of their TTL
  (`P_WIND_SENT` marks a windDown in flight); a publish sent material is resent with `P_DELTA`, and its materiality
  is decided again at the resend, with the tier at that moment (`_requeue`, then `_publish`).

**Materiality** (spec v1.2 §4.1, phase E). A publish is material (`P_MATERIAL`: its ack may poke) only if a ≥ 2 pp,
tier or windDown trigger sends it **and** the gate is open at the send (tier ≥ CALIBRATED), or the instance is TRIGGER
(FR-E, no gate). So a downgrade to CLOSED publishes its windDown as not material, and so is a material publish resent
after the gate closed; a downgrade from EARNED to CALIBRATED publishes its windDown with the gate open, material.

The flags are the kind in bits 3–4, GATE_OPEN (tier ≥ CALIBRATED), PREPOSITION (EARNED), WIND_DOWN and KEEPER. At most
one publish is in flight; triggers that find one wait in `pending`.

**Keeper fallback** (`F_KEEPER`, spec v1.2 §4.1, phase F). With the keeper flag on, the store runs the allocator
itself, in the callback that writes a publish carrying `FLAG_KEEPER`, so the keeper channel is judged at the send. FR
therefore sets `FLAG_KEEPER` and the 3.0M keeper gas limit only on a material publish: a CLOSED status, a downgrade's
windDown, a material publish resent after the gate closed and a heartbeat carry neither, while a gate-open material
publish, EARNED → CALIBRATED's windDown and TRIGGER's material publish carry both. A closed gate makes no keeper run,
as it makes no RR poke (`test/reactive/ClosedGatePoke.t.sol`): no publish sent while CLOSED carries `FLAG_KEEPER`. The
keeper channel is judged at the send only, since the store pokes when the callback executes on Base: a material
publish sent with the gate open whose callback executes after the gate closed still pokes once, where the RR channel
re-checks at the ack. The fallback is not needed in the Mini: the nested poke passed on chain (S0.2, 10 of 10 poked
loops, 2026-12-03; [`docs/operations.md`](operations.md) section 0).

**Acks.**
- The epoch in flight clears it, and `timeouts` returns to 0.
- An older epoch emits `LateAck`.
- An unknown epoch is ignored.
- Stale and Malformed acks never poke.

**Timeout.** At each tick, once sentAt + `timeoutBlocks` (20 on Lasna, 40 on mainnet) has passed:
- the publish is resent under a new epoch;
- after the third consecutive timeout, `PublishStalled` is emitted and the contract backs off 2^k ticks, k = min(3,
  timeouts − 2);
- `timeouts` saturates at 255, so an outage of any length never reverts the tick (before the 2026-12 review the 256th
  timeout overflowed and every later tick rolled back);
- the owner's `resetPublish()` gives up the publish in flight as a timeout would, without counting, and clears
  `timeouts` and the backoff (`PublishReset`).

**RR poke** (spec 5.4). A Stored or Clamped ack of a material publish runs the poke only if the gate is still open when
the ack arrives (tier ≥ CALIBRATED, or TRIGGER); a material publish whose gate closed before its ack pokes nothing and
emits neither `RRPoked` nor `RRPokeSkipped`, so a closed gate never pokes. The poke runs three steps:
1. Read `rr.paused()` and `rr.vaultInfo(chainId, vault)`. The reads are gas-capped staticcalls that copy only the
   needed words: VaultParams words 0–5, then VaultState words 6–13.
2. Call `rr.poke` only if inFlight == 0, failures == 0, attempts == 0 and block ≥ sentAt + (minGap << failures).
3. Emit `RRPoked`, or `RRPokeSkipped` with reason NOT_SET, READ_FAILED, RR_PAUSED, IN_FLIGHT, FAILURES, ATTEMPTS,
   MIN_GAP or POKE_FAILED.

RR's own backoff and `RetriesExhausted` therefore stay intact (`test_poke_skippedAfterRrRetriesExhausted…`). A hostile
RR cannot break the ack (`test_poke_hostileRrCannotBreakTheAck`).

## 8. Storage layout

The whole state is one `Layout` struct at the namespaced slot. In declaration order:

| Field | Words | Content |
|---|---|---|
| `owner`, `pendingOwner` | 2 | two-step ownership |
| `core` | 1 | `Core`: mode, kind, clock, flags (SPLIT, SYNTH_INDEX, KEEPER, PAUSED, FREEZE_BIAS, MATERIAL, PUB_DUE, TIER_PENDING), activeMask, inited, H, ringLen, leakShift, tier (copy), lastTick u32, pendingB u32, lastTickTs u32, topicTag u32, tickSecs u16, driftTol u16, maxTickGap u16 |
| `clock`, `clockTopic` | 2 | clock chain and emitter; cron topic0 or tapeId |
| `params` | 1 | η, LIN η, γ×4, hand a, hand b (Q24) |
| `tp` | 2 | `TierParams`: word 0 is read every scored tick (eOpen, eClose, eSkill, dropMax, holdTicks, minLabelsPerH, lossMin); word 1 when a block completes |
| `store` | 1 | store, chainId u40, gasLimit u24, timeoutBlocks, maxTtl |
| `rr`, `rrVault`, `rrAllocator` | 3 | the owned team RR, its vault chain, vault and allocator |
| `aave`, `aaveReserve`, `aaveState` | 3 | emitter, chain, RF; reserve; {uaCur, uaPrevTick, m9} Q24 |
| `pub` | 1 | `Pub`: epoch, inFlight, sentAt (block), timeouts, pending (P_* bits), lastPubTick, lastPubTs, lastTtl, backoffUntil |
| `lastQ90` | 1 | 4 × uint64 WAD of the last publish |
| `W`, `F`, `V` | 6+6+2 | the q90 head, FROZEN, LIN (brain-api packing) |
| `mk[4]` | 4 × 61 | per market (below) |
| `boards[3]` | 3 × 20 | one scoreboard per data kind (below) |
| `cursor`, `route`, `filters`, `filterIndex` | mappings / array | dedup cursors, market routes, the subscription set |

**Per market** (`Market`):

| Word | Content |
|---|---|
| 0 | `SlotCfg`: chainId, emitter, accrue |
| 1, 2, 3 | marketId, publishId, ownAdapter |
| 4 | mirror: tsa u104, tba u104, ownDu i16 (Q15), idTag u32 |
| 5, 6 | x (32 × int16 Q14) |
| 7 | `Flow`: m3, m4, m5, m6, m7, nb, ns (int24 Q20), uPrev (u24 Q20), pj (u16 Q16), f8 (u16 Q12; bit 15 = X_IN_RING), hmax (u16 Q15), uaLast (u16 Q15) |
| 8 | uHist: 16 × uint16 Q15 |
| 9 | `Theta`: θ_M, θ_C, θ_L, θ_F (int32 Q24), n, covered (u32), nHi, covHi, nFlow, covFlow (u16) |
| 10–60 | `ring[17][3]`: x0, x1, w2 |

w2 is laid out as follows:
- bits 0–159: f lanes 0–9 (int16 Q12);
- bits 160–183: tick;
- bits 184–191: strata;
- bits 192–255: qModel, qCP, qLIN as uint16 Q15, then θ_F at commit (int16 Q15).

The brain ignores f lanes 10–15, so w2 is passed to it unchanged.

**Per kind** (`ScoreBoard`):

| Word | Content |
|---|---|
| `b` | `Board`: nLabels u40, nDropped, blocksDone, clampHits, strikes (u24), tier, reason, bits (SKILL, LOSS_OK, RATIO_OPEN, RATIO_STAY, COV_OPEN, COV_STAY), holdUntil, lastGapTick (u40), eMinQ10 (i16) |
| `window` | 4 × u56 sums, u16 covered, u16 n (bit 255 sentinel) |
| `shadow` | 16 × u16 offset-binary floor(ln E·2¹⁰) |
| `blocks[9]` | 4 × u56 sums, u8 covered, u8 n, bit 255 sentinel |
| `lanes[8]` | two lanes per word: {int48 ln E Q24, u24 λ Q24, u56 A Q24} |

**No zero writes on the hot path.** `setSlot` primes every ring word, and the block ring, window, shadow and e-lanes
have sentinels. `test/reactive/Pack.t.sol` checks the one-word codecs field by field against Solidity's own packing.

## 9. Events

| Event | When |
|---|---|
| `TrainStep(tick, labels, weightsHash)` | a tick trained the heads |
| `Scored(tick, slot, kind, y, qModel, qCP, qLIN, qFRZ, covered)` | a label was scored (WAD) |
| `Forecast(tick, slot, q90, contrib[5])` | a commitment: q90 is WAD; contrib (Q24) is reservoir+bias, level, flows, Aave and peers, and the parts sum exactly to the raw head output |
| `TierChanged(from, to, reason, ratio, coverage, eMin)` | tier transition |
| `PublishRequested(epoch, flags, ttl, trigger)` / `PublishFailed(epoch)` | callback requested / the system call failed |
| `AckReceived(epoch, status, landedAtMs, latencyBlocks)` / `LateAck(epoch, status)` | store acknowledgements |
| `PublishTimedOut(epoch, timeouts)` / `PublishStalled(timeouts, backoffTicks)` | timeout, 2^k backoff |
| `RRPoked(epoch)` / `RRPokeSkipped(epoch, reason)` | the ack-gated poke |
| `MirrorDrift(tick, id, mirrorTsa, mirrorTba, truthTsa, truthTba)` | lab truth differs by ≥ 1e-6 in u, or `resyncMirror` |
| `ReorgSuspected(chainId, block, logIndex, oldHashLow, newHashLow)` | same block, another hash |
| `LabelDropped(tick, id, reason)` | STALE 1, GAP 2, RESET 3, HOP_LOST 4 |
| `IntegrityStrike(tick, cause, holdUntil)` | REORG 1, DRIFT 2, GAP 3, CLOCK 4 |
| `TickContinue(tick, hop)` | split mode, self-subscribed |
| `RebalanceObserved(requestId, status, moved)` | the allocator ran our vault |
| `ReactFailed(route, reason)` | a handler failed (rolled back, reported) |
| Admin events | `SlotSet`, `SlotsReset`, `ClockSet`, `StoreSet`, `RRSet`, `AaveSet`, `ModelParamsSet`, `TierParamsSet`, `FlagsSet`, `KindSet`, `StateInitialized`, `TwinFrozen`, `PausedSet`, ownership |

`Forecast` and `Scored` identify the market by its slot index; `SlotSet` and `slotState(slot)` give the ids. This saves
one storage read per market in each hop.

## 10. Gas (measured, `test/reactive/Gas.t.sol`)

**Setup.**
- M = 3 markets and H = 16.
- Each delivery runs as its own transaction under forge isolation, so storage and libraries start cold as in
  production. The intrinsic and calldata gas, which the network pays outside `react()`, is subtracted; an empty
  `react()` measures 1.3k above zero.
- "Lab" ticks add realistic load: 3 exogenous events per tick, Aave updates, interest drift in the truth, and every
  publish acknowledged.

**Gates.**
- A split hop must be ≤ 300,000.
- A one-hop tick must be ≤ 456,000.
- Every path must stay below 760,000, the share of a reactive transaction that reaches `react()`.

| Path | Gas | Gate |
|---|---|---|
| Split hop A (close, step, predict, commit, decide), lab max | 291,102 | ≤ 300k ✓ |
| Hop A with a publish due | 289,976 | ✓ |
| Hop A, gate open (heartbeats, 2 pp) | 297,551 | ✓ |
| Hop A after a missing tick (strike) | 298,868 | ✓ |
| Hop B (mature, score, learn, tier), max, including block completion | 288,102 | ✓ |
| Hop B with a tier change | 296,255 | ✓ |
| Hop B with a downgrade | 89,516 | ✓ |
| Hop C (publish), max | 81,299 | ✓ |
| Hop C publishing the open gate / windDown | 84,054 / 75,283 | ✓ |
| Cron100 (FR-MAIN) hop A / hop B | 266,814 / 287,012 | ✓ |
| One-hop tick, M = 2 | 405,553 | ≤ 456k ✓ |
| One-hop tick, M = 3 | 525,424 | ✗ over 456k, < 760k (hence split at M = 3) |
| BASELINE one-hop tick, M = 3 | 236,795 | ✓ |
| First training hop B after deployment (one time: θ and the zero reservoir weights become non-zero) | 393,973 | < 760k |
| Morpho event (Borrow / Supply / Withdraw / Repay / Liquidate) | 65.6k / 71.3k / 67.5k / 69.4k / 65.9k | |
| First event after a tick (x read from the ring) | 74,180 | |
| Own-adapter Supply (mirror only) / AccrueInterest | 29,649 / 42,865 | |
| Aave ReserveDataUpdated | 27,933 | |
| ForecastAck + synchronous RR poke (RR requests its callback) | 92,402 | spec est. ≤ 115k ✓ |
| ForecastAck without a poke | 27,007 | |
| Unrouted log | 5,850 | |

**Fees** (100 gwei × (gas + 100k)):
- a split tick at M = 3 costs about 0.039 + 0.039 REACT, plus 0.018 on publish ticks;
- an event costs about 0.017 REACT.

The spec's ~40k for an event did not include the reservoir step plus the never-revert wrapper and the dedup cursor; the
measured figure is about 65–74k.

**How the budget was met.** The first build measured 622k for a one-hop tick and 409k / 323k for the two hops. The
reductions came from:
- lean brain calls;
- FROZEN evaluated at maturity;
- one flow word per market;
- x left in the ring;
- the tier and topic tag copied into `Core`;
- raw-word θ and flow handling;
- the scoring code compiled into the tick artifact;
- a publish hop C.

## 11. Failure modes

| Failure | Detection | Effect | Recovery |
|---|---|---|---|
| Duplicate log (at-least-once delivery) | cursor: (block, logIndex) at or below | dropped, no state change | none needed |
| Reorg of an origin block | same block, other hash | `ReorgSuspected`, strike: gate CLOSED for 32 ticks | lab: next TapeTick resync; mainnet: `resyncMirror` (ops check with eth_call) |
| Lost Morpho log | mirror ≠ truth at the TapeTick | `MirrorDrift` at ≥ 1e-6; strike above 1e-5; the mirror takes the truth | automatic in the lab; `resyncMirror` on mainnet |
| Missing TapeTick | tickNo gap | strike; labels spanning the gap dropped (GAP) | automatic: later labels are valid |
| Late clock (cron) | gap > `maxTickGapSecs` | strike | automatic |
| Lost hop B (split) | the next hop A sees `pendingB` | its labels dropped (HOP_LOST) | automatic |
| Lost hop C | `pending` triggers or `F_TIER_PENDING` remain | publish delayed one tick | the next hop A decides again |
| Lost callback or ack | sentAt + timeout passed | resend under a new epoch; after 3, `PublishStalled` and 2^k backoff | automatic; Base expiry returns the vault to the bot plan meanwhile |
| Store acks Stale / Malformed | ack status | no poke; in flight cleared | none / fix the configuration |
| RR busy, failing, exhausted or paused | `vaultInfo`, `paused()` | `RRPokeSkipped(reason)`; RR's own backoff untouched | RR's heartbeat still runs the vault |
| RR not owned or hostile | the poke call fails or returns garbage | `RRPokeSkipped(POKE_FAILED / READ_FAILED)` | `acceptRrOwnership`, `setRR` |
| A handler reverts or runs out of gas | try/catch around the self-call | `ReactFailed(route, selector)`, rolled back, log consumed | investigate (the fuzz finds none) |
| Debt to the system contract | network | reactions stop | `resume{value}` or `coverDebt` (ops runbook) |
| Tier downgrade | `TierChanged` | windDown publish; the last q90 stays in force until its TTL, then the bot plan | automatic |
| Owner error (bad params) | setter validation | revert (owner transaction only) | — |

## 12. Owner functions

| Function | Effect |
|---|---|
| `setSlot(i, cfg)` | configures a market and subscribes its 5 Morpho topics (6 with accrue); resets all slots |
| `resetSlots()` | drops pending labels (RESET), clears x, the ring, uHist, flows and cursors; the next tick initialises. Used at tape changes. Every scoreboard's gap marker is cleared and a running integrity hold keeps only its remainder, re-anchored on the next (init) tick, so a gap in one tape never drops labels of the next |
| `setClock(CRON\|TAPE, chain, emitter, topic)` | sets the clock |
| `setStore(chain, store, gas, timeout, maxTtl)` | sets the store and its ForecastAck subscription |
| `setAave(chain, emitter, reserve, rfBps)` | sets the Aave feed |
| `setTierParams(tp)`, `setModelParams(mp)` | a new H or leak shift resets the slots. Revert `ConfigIsLocked` after `lockConfig` |
| `lockConfig()` | one-way: `setTierParams`, `setModelParams` and `initState` revert from now on; emits `ConfigLocked(tierParamsHash, modelParamsHash, weightsHash)` |
| `resetPublish()` | gives up the publish in flight (as a timeout, not counted), clears `timeouts` and the backoff; the next tick resends |
| `setFlags(SPLIT\|SYNTH_INDEX\|KEEPER\|FREEZE_BIAS)` | replaces every settable bit (SPLIT 1, SYNTH_INDEX 2, KEEPER 4, FREEZE_BIAS 16), so turning KEEPER on repeats the bits already set: the Mini's FR-LAB holds SPLIT and FREEZE_BIAS (17) after `initState`, and its keeper fallback is `setFlags(21)` (5 would unfreeze the head bias). Allowed after `lockConfig`, where it is a public `FlagsSet`, reported (spec v1.2 §7.9). SPLIT (un)subscribes TickContinue and resets |
| `setKind(kind, reset)` | switches the scoreboard |
| `setRR(rr, chain, vault, allocator)`, `acceptRrOwnership()` | wire the owned team RR |
| `rrCall(data, value)` | curator-equivalent pass-through to the owned RR |
| `initState(expectedHash, st)` | reverts unless keccak256(abi.encode(st)) matches (and before `lockConfig`); installs W, F, V, the mirrors, θ and Aave u, and resets the slots |
| `resyncMirror(i, tsa, tba)` | ops repair; emits `MirrorDrift` |
| `freezeTwin()` | F := W, θ_F := θ_M per market, every unmatured commitment dropped (RESET); both biases frozen from then on |
| `pause()` / `resume()` | remove or restore every subscription |
| `coverDebt()` | anyone may call |
| `withdrawNative(to, amount)` | sends native funds from the contract |
| `transferOwnership` / `acceptOwnership` | two-step ownership |

**Views:** `weights()`, `weightsHash()`, `seed()`, `core()`, `pub()`, `tier()`, `scores()`, `slotState(i)`,
`predictNow(i)`, `ring(i, r)`, `config()`, `aave()`, `filters()`, `configLocked()`.

## 13. Tests

From the repository root:

```bash
FOUNDRY_PROFILE=reactive forge build
FOUNDRY_PROFILE=reactive forge test
```

| Suite | What it checks |
|---|---|
| Routing | subscriptions; routing; onlySystem; pause; dedup and reorg; the synthetic index; cron (data never decoded) |
| Mirror | decoding words; mirror rules; floors and saturation; the guard; per-event steps; x in the ring; the cross flag |
| Tick | init; commits; maturity at H; peak labels; test-then-train bit-exact with ReferenceBrain; FROZEN at maturity; gap; reset; drift; split ≡ one hop; lost hop B; BASELINE |
| Score | exact losses; ACI and clamps; ln1p against a 60-digit reference; e-lanes (fuzz); tiers and hysteresis; SKILL; loss floor |
| Publish | payload decoded from the system contract's CallbackRequest; 30-tick status; acks; timeout, resend, stall and 2^k backoff; BASELINE flags; keeper; hop C; tier publish and windDown |
| Poke | against a real team ReallocationReactive owned by FR: poke on a material Stored or Clamped ack, never on Stale or Malformed; never with the gate closed: a downgrade's windDown, an ack that arrives after the gate closed, a material publish resent after it closed (`ClosedGatePoke.t.sol`; EARNED → CALIBRATED and TRIGGER still poke); the keeper channel with `F_KEEPER` on (`ClosedGatePoke.t.sol`'s `test_keeper_*`: no `FLAG_KEEPER` on a CLOSED status, a downgrade's windDown or a material publish resent after the gate closed; `FLAG_KEEPER` and the 3.0M limit on a gate-open material publish, EARNED → CALIBRATED's windDown and TRIGGER's material publish; none on a heartbeat), and end to end FR-LAB → store → allocator B (`test/e2e/UnhappyPaths.t.sol`'s `test_keeperFallback_windDownAfterAnIntegrityStrike_storeNeverPokes`: the opening tier change pokes once, the windDown after an integrity strike does not); skips for in flight, min gap, failures, retries exhausted, paused, not owner, not set; a hostile RR; `rrCall`; RebalanceProcessed; the gas of the team RR's own reactions in a Mini run and of the `poke` FR-LAB calls inside its ack (`test/e2e/RRGas.t.sol`, default profile; spec v1.2 §9.4 O4) |
| Fuzz | react never reverts and no handler fails (one hop and split); epochs grow; \|w\| ≤ 8 under η = 1 and extreme flows |
| Gas, Sizes, Pack, Admin | section 10; EIP-170; storage codecs; owner-only, validation, initState, freezeTwin, kinds, pause/resume, views |

## 14. Deviations from the spec, and open points

**Deviations.**
- **Split tick has three hops.** Hop C carries the publish, only on publish ticks.
- **FROZEN is evaluated at maturity.** Its commitment is the same number.
- **Events identify markets by slot.** `Forecast` and `Scored` carry the slot index instead of the market id.
- **Loss sums are exact integers.** They are uint56/uint64 in units of 10ρ·2⁻¹⁵, not uint128 WAD.
- **MirrorDrift is published from 1e-6.** The mirror takes the truth whenever u differs.
- **The ring has H + 1 slots in split mode.**
- **Feature formats.** nb and ns are per-event sums over the prior tsa, and the EWMAs are Q20. Section 5 is normative for
  the twin.
- **E-process lanes store ln E as int48 (Q24)**, not int64, to fit two lanes with λ and A per word. The range is
  ±2^23 in ln E, and views return int64.
- **Defaults come from `research/results/main.json`**, because `research/config.json` was absent.

**Open points.**
- The first training tick after deployment costs about 394k once: the zero reservoir weights and θ become non-zero. It
  fits a reactive transaction but exceeds the 300k hop gate. Deployments that start from `initState` with non-zero
  weights avoid most of it.
- The margin of hop A under the 300k gate is small in the worst tested case (298.9k).
- The e2e tests driven by reactive-test-lib need `setFlags(F_SYNTH_INDEX)` until the upstream logIndex fix lands.
