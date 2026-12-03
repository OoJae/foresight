# Foresight: implementation spec (final, v1.1, 2026-12-02)

> **Banner, 2026-12-03: superseded in part by [`docs/spec-v1.2.md`](spec-v1.2.md).** Spec v1.2 changes this spec only
> where it says so; every section it does not name stands, and where the two differ, v1.2 wins. Its §11 binds the
> wording of every claim. The text below this banner is unchanged (sha256 of the file before the banner:
> `cec3f22d7c12eabaa4cfae02242f7c62e98079323df2cf8055fdff02ec056b48`).

**Track:** Reactive Meets AI.

**Core networks:**
- **The lab:** Lasna 5318007 with Base Sepolia 84532.
- **The live forward shadow:** Reactive mainnet 1597, with Ethereum 1 as origin and Base 8453 as destination.

A loop never mixes mainnet and testnet. Unichain is out of scope.

**Re-verified today (read-only):**
- **Nested callbacks work.** A callback requested by an RC that another RC's `react()` called synchronously was delivered (Lasna `0xf1aecfbc…` → Base Sepolia `0x4bcb4755…`), and the rvmId was the inner RC.
- **Team repo** is still the single commit `bf6f162`. Its `deploy/example.json` sets:
  - cooldown 600 s, maxMoveBps 2000, reserve 1000, headroom 1000;
  - minGapBlocks 900, ackTimeoutBlocks 2500, heartbeatBlocks 21,600, maxAttempts 3;
  - callbackGasLimit 3.0M and Cron1000, with blocks sized at 0.8 s.
- **Team code behaviour:**
  - RR keeps one `allocatorOf[chainId]`.
  - `poke` resets `attempts`.
  - `_maybeSend` needs `inFlight == 0`, `attempts < max` and a gap of `minGapBlocks << failures`.
  - `_shape` runs `_assertDistinct` before `_nonZero` and scales every action by limit/larger.
- **Base Sepolia Morpho** enables LLTV 0.945/0.965, the ACI IRM and IRM `address(0)`. But `MorphoMarketV1AdapterV2` enforces the ACI IRM (`IrmMismatch`), so clone markets use ACI.
- **Ethereum, last 24 h:**
  - about 300 subscribable Morpho logs across the three tape markets (u ≈ 0.81; supply 37.8k / 4.7k / 8.0k ETH);
  - 874 Aave Core WETH `ReserveDataUpdated`.
- **Block times:** Reactive mainnet 0.808 s, so Cron100 ≈ 81 s; Lasna 1.083 s.
- **Base mainnet:** the callback proxy `0xCc780DdE…a068` (extraGas 80k) and BaseTime have code.

## 1. Pitch and the wow moment

**Pitch.** Foresight is a recurrent neural network that trains inside `react()`. It forecasts the q90 of the maximum Morpho utilization will reach over the next 11–21 minutes.

It earns authority on-chain, in two tiers:
- **CALIBRATED**: calibrated, and not worse than the best simple rule. It may only *withhold* the bot's allocations into markets forecast to lock. This is non-extractive.
- **EARNED**: an anytime-valid e-process against that rule reaches 10. It may also pre-position capped liquidity into idle.

It acts only through the Reactive team's allocator and reallocation RC, deployed unmodified. It never leaves a vault less liquid than Morpho's bot would.

It runs live on Reactive mainnet against real Ethereum Morpho WETH markets. It also runs once, in real time, against a labelled replay of the KelpDAO crunch.

**Wow moment (the video opens on one chart).**
- **The chart.** The KelpDAO clock, labelled "REPLAY of mainnet", shows:
  - actual utilization (dashed);
  - Foresight's q90 (solid);
  - the best simple rule's q90 (thin);
  - a marker: "Aave WETH ≥99% @ 19:45:23".
- **The withdrawal row.** Below the chart, the same scheduled withdrawal appears in three vaults: vault A (team default), the best-rule vault and vault B. Each has its Base Sepolia transaction hash.
  - The row shows the first pre-registered request whose outcomes differ, chosen from logs after the run.
  - If no outcomes differ, the row says so.
- **The weights.** The weights at that tick are read with `eth_call` and recomputed by the TypeScript twin ("recomputed locally ✓").

## 2. Problem and who benefits

**Exit risk.**
- **Withdrawals come only from idle funds and the liquidity market L.** The team's own doc says "a strategy that drains the liquidity market makes the next withdrawal revert".
- **The allocator's reserve vanishes when markets lock.** It counts L's free liquidity and only trims allocations. `forceDeallocate` needs free liquidity too.
- **RR ignores Morpho Supply/Withdraw**, by design (team decision D9). A supply run by other lenders is seen only at the heartbeat (about 4.8 h) or on an incidental Borrow/Repay.

**KelpDAO, 2026-04-18 UTC (block level, from RPC).**

| Market | Reached ≥99% |
|---|---|
| Aave Core WETH | 19:45:23 (block 24,908,930) |
| Morpho savETH/WETH | 19:51:59 |
| wstETH/WETH-94.5 (L; 1,172 ETH supplied at tape start) | 19:59:47 |
| wstETH/WETH-96.5 (M1; 40.1k ETH) | 20:02:35 |
| weETH/WETH-94.5 (M2; 28.2k ETH) | 20:11:59 |

- **What happened:** a 25,133 ETH supply run by curator vaults, with 0 liquidations.
- **Precursors:** curator withdrawals at 19:05 and 19:27, and L jumping from 0.882 to 0.962 at 19:34.
- **July 2025, by contrast, was borrow-driven.** Aave WETH drifted from 0.889 to 0.967, and wstETH/WETH-94.5 sat at 100% for about 10 h.

**Status quo.**
- Morpho's bot and the team's port react to current utilization only.
- Equalize moves nothing when every market heats up together.
- Equalize moves cold L funds into hot markets.

**Who benefits:**
- **Depositors:** their exits succeed.
- **Curators:** a keyless, bounded, auditable forecast feed and strategy.
- **Reactive:** the first model that learns on-chain on its network, and a practical answer to D9. Our self-influence guard makes Supply/Withdraw safe to watch.

**Limits:**
- Foresight only times one vault's exit; it does not create liquidity.
- Part of the protection is paid for by other lenders. We measure this cost (§7), and the trim-only default keeps it small.

## 3. Architecture

```mermaid
flowchart LR
 subgraph M["Reactive mainnet 1597"]
  FM["FR-MAIN (shadow)"]
 end
 E["Ethereum Morpho x3 + Aave WETH"] --> FM
 FM -- setForecast --> SM["Base: ForecastStore-main"] -- ForecastAck --> FM
 subgraph L["Lasna 5318007"]
  FL["FR-LAB"]
  FB["FR-BASE"]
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

### 3.1 Reactive side

**`ForesightReactive` (FR)** is an `AbstractReactive`. The same bytecode runs as several instances. Each instance keeps a separate scoreboard per data kind, and kinds are never pooled.

| Instance | Chain | Mode | Clock | Inputs | Acts on |
|---|---|---|---|---|---|
| FR-MAIN | 1597 | MODEL | Cron100 ≈ 81 s | Ethereum Morpho M1, M2, L and Aave Core WETH | Base mainnet store (shadow) |
| FR-LAB | 5318007 | MODEL | TapeTick (80 s of tape) | mainnet-id logs re-emitted by TapeDriver | vault B via RR-B |
| FR-BASE | 5318007 | BASELINE | TapeTick | same as FR-LAB | vault D via RR-D (no tiers) |
| FR-DEMO | 5318007 | MODEL | TapeTick | public onset replays; weights from FR-LAB via `initState` | demo vault pair |

**Storage.**

Per market:
- config: chainId, emitter, marketId, publishId, slotKind, ownAdapter;
- the mirror (uint128 tsa | uint128 tba), flow lanes and EWMA features;
- `x`: the reservoir state, 32×int16 in Q14;
- `uHist`: per-tick utilization maxima, 16×uint16 in Q15;
- `ring[H]`, holding per tick:
  - two slots of x;
  - one slot of features as int16 **Q12** (range ±8);
  - one meta slot {tick, uThen, q_model, q_cp, q_lin, q_frz}, each uint32 Q32;
- θ for each predictor.

Global:
- **Weights:** `W[6]` (the q90 head, D = 43), `F[6]` (FROZEN), `V[2]` (LIN).
- **Scores:**
  - exact loss sums in uint128 WAD, one per non-overlapping block of 64 labels, kept in a ring of W = 8 blocks;
  - coverage counters;
  - H e-process lanes, stored as int64 log-wealth.
- `pub`: {epoch, inFlight, sentAt, attempts, lastQ90, tier, ttl}.
- `cursor[source]`: (block, logIndex, low 64 bits of blockHash, lastTxHash).
- `subs[]`.

**Functions.**
- **`react`** is `onlySystem`. It routes on (chainId, emitter, topic0) and never reverts.
- **Optional split tick.** FR self-subscribes to `TickContinue(uint64,uint8)` (`0x1f3dc3ee…7176`). The second half runs about 1 block later with a fresh 900k budget.
- **Owner-only:**
  - `setSlot`;
  - `resetSlots`: clears x, ring, uHist, flows and cursor, and emits `LabelDropped`. Used at tape changes.
  - `setClock`, `setStore`, `setTierParams`;
  - `setRR`, `acceptRrOwnership`, `rrCall`;
  - `initState(expectedHash, …)`: reverts if the hash does not match;
  - `resyncMirror`, `freezeTwin`;
  - `pause`/`resume`, `coverDebt`, and two-step ownership.
- **Views:** weights, scores, tier, slot state, `predictNow`, `weightsHash`, `seed`.

**Events.**
- `TrainStep`.
- `Scored(tick, id, kind, y, qModel, qCP, qLIN, qFRZ, covered)`.
- `Forecast(tick, id, q90, contrib[5])`: the linear readout split into reservoir, level, flows, Aave and peers.
- `TierChanged(from, to, reason, ratio, coverage, eMin)`.
- `PublishRequested`, `AckReceived`, `LateAck`, `PublishStalled`.
- `RRPoked`/`RRPokeSkipped(reason)`.
- `MirrorDrift`, `ReorgSuspected`, `LabelDropped`.

**Libraries.** These are linked and called by DELEGATECALL, so each artifact stays under 24,576 bytes.
- **`ForesightBrain`** is generated by `gen/brain.ts` as straight-line Yul. The reservoir weights are bytecode immediates, and the readout and NLMS are unrolled 8 lanes per word.
- **`ForesightScore`** holds scoring, ACI, tiers and the e-process.
- **`ReferenceBrain.sol`** uses plain, readable loops in the same number formats. It is the specification and is never deployed.

**Build settings.**
- Everything compiles for **cancun**, as the team's toolchain and reactive-test-lib@omni require.
- log2 uses a de Bruijn lookup (about 60 gas), not CLZ.
- The seed is `keccak256(blockhash(Lasna block X))`. X is committed in a `PreRegistry` transaction mined before block X.
- CI regenerates the library and diffs it against the committed one.

**Team RCs, deployed unmodified, one per arm.** One per arm is required: RR has a single allocator per chain, and the allocator has a single `reactiveSender`.
- **RR-AC** (vaults A and C2) is owned by `RevivableLock`. Its only function is `revive()`, which runs `pause()` then `resume{value}()` to recover from debt. Anyone may call it.
- **RR-B** is owned by FR-LAB and **RR-D** by FR-BASE, via `transferOwnership` then `acceptRrOwnership()`.
- **Parameters** are the team defaults, converted to Lasna blocks so the durations in seconds are unchanged:
  - minGap 665, ackTimeout 1,847, heartbeat 15,956;
  - maxAttempts 3, callbackGasLimit 3.0M, Cron1000;
  - minFlowAssets 0.5 tWETH.

**`PreRegistry`** emits `Committed(kind, hash, uri)` for:
- the seed block;
- the tape hashes;
- PREREG;
- the config hash;
- the initial weights hash;
- the official addresses.

Block order proves each commitment was made first.

### 3.2 Base side

**Team contracts**, from the pinned submodule and unmodified:
- `ReactiveAllocator(0x476F…3585, RR-x, curator)`, three times (AC, B, D);
- one `EqualizeUtilizationsStrategy`.

**`ForecastStore`.** There is one on Base Sepolia and one on Base mainnet. Each is an `AbstractPayer` that keeps its allowed sources in storage.
- `setSource` primes every slot with a non-zero sentinel.
- `setForecast(address rvmId, uint64 epoch, uint32 ttl, uint8 flags, bytes32[] ids, uint64[] q90, bytes32 modelTag)`, selector `0x36a79db6`. It reverts only on authentication.
- **Statuses:** Stored, Cleared, Stale, Clamped, Malformed (more than 8 ids). `validUntil = block.timestamp + min(ttl, maxTtl)`.
- **Flags:**
  - bit0: gateOpen;
  - bit1: mode (TRIM or PREPOSITION);
  - bit2: windDown;
  - bits 3–4: data kind;
  - bit5: keeper fallback.
- **Ack.** It emits `ForecastAck(address indexed rc, uint64 indexed epoch, uint8 status, uint64 landedAtMs, uint8 flags, bytes32 modelTag, (bytes32,uint128,uint128)[] states)` (`0x851ff6b2…1b07`). The ack carries BaseTime milliseconds and the clone market totals; on mainnet the totals are empty.

**`ForesightStrategy`** implements the submodule's `IReallocationStrategy` and holds no state.
- **Params:** {base, baseParams, allocator, mode FORECAST|STATIC, store, source, floorBps, maxExtraBps, outflowCapBps, liqSafetyBps, staticFloorBps}.
- It finds L the same way the allocator does: `liquidityAdapter() == snapshot.adapter` and 160-byte data.
- It reads maxMoveBps from `allocator.vaultConfig`.
- `explain()` returns the bot plan, the Foresight plan and the differences.

**Lab:**
- **Mock tokens:** tWETH, mwstETH and mweETH. Transfers are allowlisted (Morpho, vaults, adapters, driver, probe), so nobody else can spam the clone markets.
- **Markets:** 12 `OracleMock`s and 12 ACI markets, in four triplets {M1 0.965, M2 0.945, L 0.945}.
- **Vaults and adapters** come from the canonical factories `0xE3a2…2ea0` and `0xa246…a3D5`. Each vault holds **50 tWETH**, about 4% of L.
- TapeDriver, WithdrawProbe and ExperimentMeter are described in §7.

## 4. The model

### 4.1 Champion

| Item | Value |
|---|---|
| Reservoir | N = 32 leaky units (fallback N = 24); K = 4 recurrent non-zeros per row with magnitude 0.225 (‖W‖∞ ≤ 0.9); K_in = 2 inputs of ±0.5; bias in {−0.1, 0, 0.1}; all from the seed |
| Update | x ← x + (rtanh(Wx + W_in e + b) − x) >> s, with s ∈ {1, 2}. It is a contraction (≤ 0.975), so the echo-state property holds for any seed. rtanh(p) = p(27+p²)/(27+9p²), clamped at \|p\| ≥ 3 |
| Stepping | Once per **exogenous Morpho event** on the market, and once per tick |
| Event input e (Q12) | signed size ÷ prior free liquidity (clipped to ±4); a supply flag; a borrow flag; a same-transaction cross-market flag; f1; f2; Aave Δu since the last event; a tick flag |
| Head | One q90 head on z = [x(32); f(10); 1], pooled across markets. No q50 head: decisions use q90, and L50 against persistence is biased |
| Formats | Weights int32 Q8.24, clipped to ±8; x in Q14; snapshot features in Q12; 256-bit arithmetic; round half to even; zero is never written to storage |
| Init | Persistence (q90 = u + 0.02), then the July warm-up |
| Horizon | H ∈ {8, 12, 16} ticks (about 11, 16 or 21 min), chosen on July by decision metrics |

**Features.** They are centred and scaled with constants fitted on July and frozen in the config hash. Δu_ex excludes our own adapter's flows. A † marks features designed after studying KelpDAO; they are disclosed and ablated.

| Feature | Definition |
|---|---|
| f1 | 4u − 2 |
| f2 | −½·log2(max(1−u, 2⁻¹⁶)) |
| f3, f4 | 32·EWMA of Δu_ex, at rates ¼ and 1/32 |
| f5 | 16·EWMA¼(net borrow / tsa) |
| f6† | 16·EWMA¼(net supply / tsa) |
| f7† | 32·EWMA¼(positive Δu_ex jumps) |
| f8† | largest exogenous withdrawal or borrow ÷ prior free liquidity, in [0, 4] |
| f9 | 32·EWMA¼(Δu of Aave WETH), where u = liquidityRate / (variableBorrowRate·(1−RF)) |
| f10† | max over j≠k of f3_j |

### 4.2 Labels and training (test, then train)

- **Label:** y_T = max(uHist over ticks T−H+1..T).
- **Maturation:**
  - The ring slot is T mod H.
  - A label is accepted only if T − meta.tick = H; otherwise `LabelDropped` is emitted.
  - A `lastTick` guard rejects duplicate ticks.
- **Order at each tick, per market:**
  1. Close the features.
  2. Take a tick step.
  3. Predict with every predictor and commit the predictions.
  4. Score matured commitments.
  5. Update on z_{T−H}.
  6. Overwrite the ring slot.
- **NLMS pinball update:** w ← clip(w + η·(0.9 − 1{y < ŷ})·z / (ε + ‖z‖²), ±8).
  - η is constant, chosen on July from {0.01, 0.02, 0.04}, so the model keeps tracking change.
  - The head bias is frozen after warm-up, so ACI's θ is the only fast offset integrator.
  - A twin test requires per-tick |Δq90\*| < 2 pp at p95 on July.

**Predictors scored in the same `react()`:**
- **CP\*** (the best simple rule): u + θ_k, with per-market ACI and γ tuned on July from {0.001, 0.002, 0.005, 0.01}.
- **LIN:** NLMS on [f; 1]. Its inputs are a subset of the champion's, so ESN − LIN isolates the value of recurrence.
- **FROZEN:** the end-of-warm-up weights with live θ. It isolates the value of online learning.
- **FR-BASE** runs **CP\* + an Aave hand rule**: max(CP\*, u + b if u_Aave ≥ a), with a and b tuned on July.

### 4.3 Scoring, calibration, tiers

- **Loss:** ρ(y, q) = (y − q)(0.9 − 1{y<q}). It is summed exactly per block, and ratios use the last 8 blocks.
- **Calibration:** ACI per market and per predictor: θ += γ(1{y > q\*} − 0.1), clamped to [−0.2, 0.3]. Clamp hits are published.
- **Coverage** is reported per market and per stratum (u ≥ 0.95; a recent large flow). It is used for gating only once n/H ≥ 100.

| Tier | Requires | Allows |
|---|---|---|
| CLOSED | the default; reason ∈ {INTEGRITY, NO_EVIDENCE, INFERIOR, MISCALIBRATED} | the bot plan |
| CALIBRATED | integrity (drift within tolerance, < 10% dropped labels, healthy clock); n/H ≥ 100; reference loss ≥ ℓ_min; ΣL_model ≤ 1.05·min(ΣL_CP\*, ΣL_LIN); coverage enters [0.86, 0.94] to open and closes outside [0.83, 0.97] | TRIM |
| EARNED | CALIBRATED, and min_j E_j ≥ 10 against CP\* | PREPOSITION |

- **SKILL badge:** shown at min_j E_j ≥ 20. It is a claim, not extra authority.
- **No snap-back.** Any downgrade publishes **windDown**. The last q90 stays in force under TRIM until its TTL, then the bot plan resumes.
- **Decision D7 (why two tiers):**
  - TRIM can only raise idle relative to the bot, so calibrated non-inferiority is enough.
  - Pre-positioning takes liquidity from other lenders, so it needs evidence.

### 4.4 Evidence process (core; replaces S1)

- **Lanes.** Lane j holds the labels with T ≡ j mod H. Within a lane the label windows do not overlap, and each forecast is fixed when the previous label in that lane matures.
- **Update.** E_j ← E_j·(1 + λ_j·Δ), where:
  - Δ = ρ(y, q_CP\*) − ρ(y, q_model), averaged over markets, so Δ ∈ [−0.9, 0.9];
  - λ_j ∈ [0, ½] is set by online Newton step from lane j's past only.
  - So λ is predictable, the factor stays ≥ 0.55, and no clipping is needed.
- **Validity.** The null hypothesis is that the model is not better than CP\* in conditional expected loss. Under it, each lane is a test supermartingale, so by Ville's inequality P(∃t: E_j ≥ 10) ≤ 0.10. min_j E_j inherits this bound.
- **Documentation.** `docs/model.md` cites Henzi & Ziegel (2022) for the lag-H construction.
- **Timing.** The July power analysis is published before the gate is frozen. E restarts at 1 for each evaluation kind.

### 4.5 Gas

Fee = 100 gwei × (gas + 100k). S0.4 measures every row.

| Reaction | Gas | Fee |
|---|---|---|
| Exogenous Morpho event, with reservoir step | ~40k (12.8k measured without the step) | 0.014 |
| Accrue (mainnet) or Aave update | ~12k | 0.011 |
| Tick, M = 3: all predictors, NLMS, scores, e-process, tier, publish | ~400–440k estimated (378k two-head prototype, −50k for one head, +60k for the additions) | ~0.053 |
| Split tick, if needed (A: predict and publish; B: mature, learn, tier) | ≤ 300k each | 0.075 total |
| BASELINE tick | ~150k | 0.025 |
| Ack plus RR poke | ≤ 115k | 0.022 |

CI asserts ≤ 456k per path; otherwise we use the split build, with 750k as a hard limit. Code size is the binding constraint, hence the FR/Brain/Score split.

## 5. The control loop

### 5.1 Subscriptions

**Topics:**
- **Morpho:** Supply `0xedf88704…`, Withdraw `0xa56fc0ad…`, Borrow `0x57095454…`, Repay `0x52acb05c…`, AccrueInterest `0x9d9bd501…`, Liquidate `0xa4946ede…`.
- **Aave:** ReserveDataUpdated `0x804c9b84…`.
- **Cron100** `0xb49937fb…`: the block number is in topic1 and the data is empty, so the data is never decoded.
- **TapeTick:** `TapeTick(bytes32 indexed tapeId, uint64 indexed tickNo, uint64 tapeTime, uint256[] truth)`, `0xa0760130…9eab`.
- **RebalanceProcessed** `0xee0cdc02…`.

**Decoding.** Withdraw and Borrow carry the caller in word0 and the assets in word1. Supply and Repay carry the assets in word0.

| Instance | Filters |
|---|---|
| FR-MAIN | (1, Morpho, 6 topics × 3 ids); (1, Aave Pool `0x87870Bca…`, RDU, WETH); (1597, cron, Cron100); (8453, store-main, ForecastAck, FR-MAIN) |
| FR-LAB | (84532, TapeDriver, 5 Morpho topics without Accrue × 3 mainnet ids); (84532, TapeDriver, RDU, mainnet WETH); (84532, TapeDriver, TapeTick, tapeId); (84532, store, ForecastAck, FR-LAB); (84532, allocator-B, RebalanceProcessed, B) |
| FR-BASE | as FR-LAB, but with allocator-D and vault D |
| RR-AC/B/D | the team's own: vault Deposit/Withdraw, clone Borrow/Repay/Liquidate, ack, Cron1000 |

- **FR-LAB never subscribes to clone markets.** It learns and is scored only on the exogenous mainnet path, so B's own actions cannot leak into its labels.
- **The lab replaces AccrueInterest** with TapeTick's `truth`: mainnet totals at each tick boundary, from archive reads.
- **At a tape change:** `setClock(tapeId)` and `resetSlots()`. Weights, θ and scores are kept.

### 5.2 Event handling and idempotency

**Dedup.**
- A cursor of (block, logIndex) drops logs at or below it.
- A log with the same block but a different hash triggers `ReorgSuspected`, an integrity strike and a resync.
- In the lab the resync comes from the next TapeTick. On mainnet it is done by ops through `resyncMirror`, and anyone can check it with `eth_call`.

**Self-influence guard.** Supply/Withdraw events from our own adapter update only the mirror. The guard is unit-tested and kept for the production path.

**Mirror rules** (verified to the wei on Base Sepolia over 24 h, and over the KelpDAO week on mainnet):
- Supply adds to tsa; Withdraw subtracts from tsa.
- Borrow adds to tba; Repay subtracts from tba, flooring at zero.
- Accrue adds the interest to both totals.
- Liquidate subtracts the repaid amount from tba, then subtracts bad debt from both.

**Initialization.**
- The lab starts from the `TapeOpened` snapshot, with no integrity strike.
- Mainnet starts from `initState` at block b0, and ops publishes the check.
- Per-tick drift against `truth` is published. Its expected value is the interest accrued within 80 s, below 1e-6.

### 5.3 Publish, ack, timeout

**Publish triggers** (at most one publish in flight):
- |Δq90\*| ≥ 2 pp;
- a tier change or windDown;
- a heartbeat at TTL/2 while the tier is above CLOSED;
- a status heartbeat every 30 ticks while CLOSED.

**Payload.** `setForecast(address(0), ++epoch, ttl, flags, publishIds, q90, weightsHash)` at gasLimit **600k**. TTL = min(15 min, 8 measured ticks).

**Acks.**
- `epoch == inFlight` clears the in-flight state.
- An older epoch counts as `LateAck`.
- Stale means the store already holds newer data.

**Timeout and backoff.**
- After sentAt + 20 blocks (Lasna) or + 40 (mainnet), FR resends under a new epoch.
- After 3 consecutive timeouts it emits `PublishStalled` and backs off 2^k ticks (k ≤ 3).
- Learning continues meanwhile, and Base-side expiry returns the vault to the bot plan.

### 5.4 Ack-gated synchronous poke

When a Stored ack arrives carrying a material change, a tier change or windDown, FR-LAB does three things:
1. It reads `rr.paused()` and `rr.vaultInfo(84532, B)`.
2. It calls `try rr.poke(84532, B)` only if `inFlight == 0 && failures == 0 && attempts == 0 && block.number ≥ sentAt + (minGap << failures)`.
3. It emits `RRPoked` or `RRPokeSkipped(reason)`.

FR-BASE does the same for vault D.

**Why gate it this way.**
- Gating on the ack removes the race between the forecast and the run.
- Reading RR's own state keeps its backoff and `RetriesExhausted` intact.
- With team defaults and D9, this poke is the only trigger that sees a supply run. D gets the identical trigger without a neural network.

**Fallback (if S0.2 fails).** Call `setKeeper(store, true)` on that arm's allocator. `setForecast` then ends with `try allocator.poke(vault)` at 3.0M gas.

### 5.5 ForesightStrategy algorithm

1. **Bot plan.** `bot = base.computeReallocation(s, baseParams)`. If it reverts, the revert propagates, as it would in vault A.
2. **Read forecasts.** FORECAST mode calls `store.getMany` inside try/catch. If the call fails, the forecast has expired or gateOpen = 0, the strategy returns `bot` unchanged. Parity therefore holds by construction.
3. **Compute the need.**
   - W = idle′ + max(0, min(vA_L′, tsa_L·(1−q90_L) + A_L − D_L)).
   - need = min(floor·TA − W, maxExtra·TA).
   - STATIC mode (vault C2) uses q90 := u_now and `staticFloorBps`.
4. **TRIM.** Cut the bot's allocations, highest-q90 markets first. A fully trimmed entry is *removed*, not left at zero, because `_assertDistinct` runs before `_nonZero`.
5. **PREPOSITION.** Allowed for B only when EARNED; C2 and D always apply it, by rule.
   - Merge deallocations to idle, one per market: non-L markets in descending q90, then L only if its forecast free liquidity is below the vault's position.
   - Cap each deallocation at outflowCap × free × (1 − liqSafety).
   - Cap the total at max(0, maxMove·TA − Σbot deallocations), so `_shape`'s proportional scaling never dilutes the bot's own entries.
6. **Clamp.** Clamp every merged deallocation, including the bot's, to min(vaultAssets, free × (1 − liqSafety)). The strategy never reverts.

**Invariant.** It is fuzzed through the real `_shape` and `execute` on real Morpho, including locked markets:
- (a) After the run, F's idle and withdrawable liquidity are at least those of the bot's *executable* outcome. A bot plan that would fail counts as a no-op.
- (b) F's status is Executed, NoOp or Cooldown.
- (c) Per market, F's proposed allocations are at most the bot's, and its deallocations at least the bot's.

We do not claim per-market dominance after shaping. A bench test checks stuck-minutes(B) ≤ stuck-minutes(A) over random paths, including tier flapping.

**Parameters:**
- the allocator and Equalize use the team's `example.json`;
- B and D: floor 1500, maxExtra 3000, outflowCap 2000, liqSafety 500.

### 5.6 Fail-safes and trust

**Fail-safes:**
- Each of these returns the vault to the bot plan: expiry, CLOSED, a store revert, debt, an integrity strike.
- If a poke fails, RR's heartbeat still runs the vault.
- Reverts are never used as filters.

| Actor | Can | Cannot |
|---|---|---|
| FR-LAB and its owner | publish clamped forecasts for B; poke RR-B (≤ 1 run per minGap/cooldown); `rrCall` on RR-B (curator-equivalent over B only) | touch A, C2, D or their RCs; exceed caps; leave B less liquid than the bot's executable outcome; take custody |
| FR-BASE | the same, for D | the same |
| RevivableLock (owns RR-AC) | `revive()` | anything else, so the control arms' scheduler is inert |
| FR-MAIN | publish to the Base mainnet store | steer any vault |
| Allocator owners (curator) | everything in the team's table; the dashboard shows zero admin events inside the official window | |
| Anyone | move mainnet features with real, costly flows | spam the clones; call `setForecast`, `poke` or `rebalance` |

**Worst case.**
- Yield drag of up to 30% × the supply APY, and only in EARNED.
- Balances the proxy can draw are kept small: 0.02 ETH per store and 0.05 ETH per allocator.

## 6. Integration (license-safe)

- **Pin.**
  - Fork the team repo at `bf6f162f4f839d9b67341cab1589f781a7a4d93f` and tag it `foresight-pin-bf6f162`.
  - Add the fork as the submodule `lib/morpho-vault-v2-reallocation`, with the upstream recorded.
- **Nothing redistributed.**
  - No vendored or reimplemented files.
  - Remappings point into the submodule.
  - The team's sources compile under their own settings via `compilation_restrictions`.
- **"Unmodified", proven:**
  - `VerifyTeamBytecode` builds the submodule standalone, with its own `foundry.toml` and a pinned solc.
  - It diffs the runtime code (immutables masked) against `eth_getCode` for every RR, allocator and Equalize.
  - All contracts are verified on Sourcify (5318007, 84532, 1597, 8453).
  - Parity is checked on the team's 500 `equalize.json` vectors, read in place.
- **Licensing.**
  - The team's `src/` is SPDX MIT, but the repo has no LICENSE file.
  - We ship MIT plus `THIRD_PARTY_NOTICES.md`, listing each pin and its license:
    - reactive-lib-omni `3ade0dcf`: UNLICENSED, not vendored;
    - vault-v2 and morpho-blue: GPL, test-only.
  - The README header credits the pin, and we ask upstream for a LICENSE file.
- **Upstream contributions:**
  - a reactive-test-lib@omni PR giving each transaction its own `logIndex` and `txHash`; our fork is used until it merges;
  - a note on D9 describing the guard.
- **Contingency.** The store and strategy work with any allocator that uses `IReallocationStrategy`.

## 7. Data and experiment

### 7.1 Kinds and the tape lab

| Kind | Source | Use |
|---|---|---|
| MAIN-FORWARD | live Ethereum Morpho M1/M2/L and Aave WETH | a forward scoreboard and e-process nobody tuned on |
| TAPE-TRAIN | Jul 14 00:00–Jul 19 00:00 2025, from block 22,913,695 (end block set by timestamp); Jul 19–26 held out in the twin | on-chain warm-up |
| TAPE-TEST | KelpDAO, blocks 24,906,625–24,913,825, **at 1×** (24 h) | the one on-chain showcase |
| BANK | episodes mined by rule (§7.3) | statistical claims (twin, plus an on-chain subset) |
| DEMO | the 19:00–20:15 onset slice | fresh loops on any day; never used for claims |

**Provenance.**
- `build_tape.ts` reads keyless from tenderly, falling back to publicnode or BigQuery. It also reads archive `market()` totals at every 80 s boundary.
- It hash-chains (chain, srcTxHash, logIndex, topics, data) and commits the chain on-chain before any run.
- `verify_tape.ts` regenerates everything, and every replayed log links to Etherscan.

**TapeDriver** (labelled REPLAY).
- **One frame per mainnet transaction.** Each frame:
  - re-emits that transaction's logs byte-identical;
  - applies each action to all four triplets in try/catch, in an order permuted per frame by keccak;
  - emits `TapeAction(seq, srcTxHash, kind, requested, served)`.
- **TapeTick** fires every 80 s of tape time and carries the truth totals.
- **Aave updates** are re-emitted only on a change of at least 0.25 pp, or every 5 min.
- **Carve-out seeding.** Exogenous supply = mainnet tsa minus the vault's allocation, so the clone totals equal mainnet at t0.
- **Run-demand rule** (a disclosed assumption). While mainnet u ≥ 99%, the exogenous lender withdraws max(mainnet-served, clone free − mainnet free). Unserved amounts carry forward.
- **Interest true-up.** If the interest gap exceeds 0.5 bp, a labelled borrow+supply (or repay+withdraw) restores the totals.
- **Null-vault rehearsal.** With rebalancing off, clone u must stay within 1 bp of mainnet over the whole window.

### 7.2 Arms (PREREG.md, hash committed on-chain)

| Arm | Strategy | Scheduler |
|---|---|---|
| A | team Equalize | RR-AC, team triggers |
| C2 | STATIC withdrawable floor from current state | RR-AC |
| D | FORECAST from FR-BASE (CP\* + hand rule), no tiers | RR-D, with B's poke rule |
| B | FORECAST from FR-LAB (the neural network, tiered) | RR-B |

**Controls:**
- identical frames, vault sizes and parameters;
- C2's floor and D's (a, b) are tuned in the bench so their July idle% matches B's within 0.5 pp;
- KelpDAO is run once; rehearsals use a separate stack;
- run counts and forecast→run latency are reported per arm.

**Depositors.**
- WithdrawProbe replays the actual Withdraw events of the ETH vault most exposed to the triplet at t0. The selection rule is pre-registered.
- The events are scaled and kept in mainnet order.
- Each request hits all four vaults in one transaction. Failed requests retry every frame.

**ExperimentMeter**, per arm:
- exact failure counts and exit times;
- stuck-minutes;
- time-weighted idle% and withdrawable%;
- yield at the tape's APYs, and yield drag against A;
- **externality**: the served shortfall of the triplet's exogenous withdrawers against mainnet.

**Verdict.**
- B wins only if stuck-minutes(B) < min(C2, D), with idle(B) at most that arm's idle + 0.5 pp.
- Externality is shown alongside.
- Everything is published regardless of outcome.

### 7.3 Statistical claims (twin and bench; block bootstrap grouped by market)

**Episode miner.**
- **Scope:** every Ethereum Morpho market with a WETH loan and ≥ 1,000 WETH supplied, plus Aave Core WETH, from 2024-01-01 to 2026-11-30.
- **Episode:** the first time u ≥ 0.99 after at least 3 h below 0.95, with a window from −6 h to +2 h.
- **Exclusions:** the KelpDAO day and the training window.
- **Stratum:** onsets that reach 0.99 within one RR minGap.

**Claims:**
1. Online learning against FROZEN.
2. ESN against LIN.
3. The model against CP\* and the hand rule, on recall, lead time and false-alarm hours.
4. Counterfactual vaults through the real contracts:
   - B, B-LIN, B-FROZEN, B-ungated, C2, D, and the C1 static-idle family (0–40%);
   - a shared-triplet A+B arm to measure externality;
   - sensitivity at 1×, 5× and 10×.
5. Ablation of f6, f7, f8 and f10.

**Forward.** MAIN-FORWARD ratios, coverage and E, with N, are published continuously.

## 8. LLM role

There is no LLM in the running system (decision D-LLM).
- The network inside `react()` is the AI the track rule asks for.
- An LLM proposer would have zero authority.
- Its challenger test was underpowered, so S1 is dropped.
- It diluted the story.

Reactive MCP (`get_rc_health`, `estimate_cost`, `list_subscriptions`, `trace_reactive_tx`) is used deterministically by `ops/health.ts`. LLM proposals gated by the e-process are future work.

## 9. Dashboard

Built with Vite, React, viem and visx, and hosted statically. Every value is stamped "eth_call @ block N".

| Page | Shows |
|---|---|
| / | tiers with reasons, age of the last training transaction, reserves and debt |
| /forecast | the hero chart and the "why" contributions |
| /live | MAIN-FORWARD ratios, coverage, E, N and days live |
| /brain | weights at blocks N and N+1 with the training transaction, and "recomputed locally ✓" |
| /experiment | arms, withdrawals with hashes, externality and the verdict |
| /bench | bank results with confidence intervals |
| /loops | per-leg tables and a latency CSV with p50/p95 |
| /tape, /prereg, /ops | the tape manifest; the on-chain commitments; MCP verdicts, `rnk_getFilters` and burn rate |

## 10. Repository, stack, tests, deployment, ops

**Layout:**
- `src/reactive/`: FR; `brain/` (generated and reference); `lib/` (Score, Mirror, Q).
- `src/vault/`: store and strategy.
- `src/lab/`: replayer, driver, probe, meter, mocks, RevivableLock, PreRegistry.
- `gen/`, `twin/` (bit-exact TypeScript), `research/` (Python), `tape/`, `ops/`, `app/`.
- `script/`: `00_Spike*`, `Deploy*`, `Wire`, `VerifyTeamBytecode`, `Mini`.
- `test/`: unit, differential, fuzz, invariant, integration, e2e, gas, bench.
- `docs/`: `architecture.md` §1–11 with G#/D# numbering, `operations.md`, `model.md`, PREREG and RESULTS, reviews, loop proofs.

**Stack:** Foundry 1.x, solc 0.8.29, cancun, via_ir; reactive-lib-omni; reactive-test-lib@omni (our fork); Node 22, viem, vitest; Python 3.12.

**CI:** 4,096-run fuzzing, a gas snapshot, a vector diff, slither, and weekly gambit mutation testing.

**`make reproduce`** runs the four-arm KelpDAO experiment in Foundry, against the real system contract and the team's imports. It prints the results table and the `weightsHash` that the chain must match.

**Mini profile:** 1 FR, 2 vaults, the onset slice, under 30 lREACT. An outsider can deploy it from `operations.md`.

**Tests (150 or more):**
- **Unit:** routing, mirror, dedup and reorg, maturity, tiers, publish and timeout, poke gating, the guard, clamps.
- **Differential:**
  - 500/500 equalize parity;
  - 2,000+ vectors across twin ⇄ ReferenceBrain ⇄ Brain, including u = 1.0, 0.999 and 0.996, and 1 − u = 2⁻¹⁶;
  - exact Q12 round-trips;
  - agreement with float64 within 2% loss and 1 pp coverage.
- **Fuzz and invariant:**
  - the §5.5 invariant;
  - no revert after authentication;
  - monotonic epochs;
  - `react` never reverts;
  - weights stay within ±8;
  - e-lanes stay ≥ 0.
- **End-to-end** (reactive-test-lib@omni):
  - the full loop, with sender checks;
  - unhappy paths: lost callback, Stale, windDown, Cooldown, skipped poke, debt;
  - a cold `setForecast` at the live proxy parameters (extraGas 80k, maxCharge 50k, coefficient 1.1);
  - same-block multi-log frames.
- **Gas:** `test_gas_*`.
- **Mutation:** at least 90% of mutants killed.

**Runbook** (exact `forge` commands, rehearsed on an anvil fork):
1. **Base Sepolia contracts:** mocks, oracles and markets; allocators AC, B and D; Equalize and the strategy; vaults and adapters.
2. **Vault wiring:**
   - `registerVault` and `addMarket` come *before* the allocator pass-throughs (`setLiquidityAdapterAndData(L)`, `setMaxRate`).
   - With timelock 0: `setIsAllocator` and `addAdapter`.
   - Then `increaseAbsoluteCap` and `increaseRelativeCap(1e18)` on the adapter, collateral and market ids of every market, before any deposit.
   - Then `configureVault`.
3. **Store and lab:** the store with `setSource`; the lab contracts; carve-out seeding and deposits.
4. **Lasna:** PreRegistry, the libraries, RR-AC/B/D, FR-LAB and FR-BASE; wiring; ownership handed to the Lock, FR-LAB and FR-BASE.
5. **Commitments:** post all on-chain commitments.
6. **Mainnet (Phase 2):** store-main with 0.01 ETH, then FR-MAIN's `initState`.
7. **Fallback:** `setKeeper(store)`, only if S0.2 fails.

**Budget:**
- **lREACT ≈ 1,150** (about 11.5 Sepolia ETH; a grant from the team has been requested):

  | Item | lREACT |
  |---|---|
  | July warm-up | ~330 |
  | Rehearsal | ~150 |
  | Official run | ~150 |
  | DEMO replays | ~6 per day |
  | Tests | ~150 |
  | Reserve | +20% |

- **REACT on mainnet:** FR-MAIN costs about 75 REACT/day (1,067 ticks × 0.053, plus about 300 Morpho and 874 Aave events). The price is checked before buying.
- **ETH:** about 0.2 on Base Sepolia and 0.01 on Base mainnet.

**Ops.**
- `health.ts` runs every 5 minutes. It checks:
  - MCP `get_rc_health`;
  - debt and reserves;
  - proxy debts;
  - the mainnet mirror against `eth_call`;
  - tick age.
- **Alerts:** low reserves, any debt, 2 or more timeouts, drift, tier flapping.
- **Runbooks:**
  - debt: `depositTo` plus `coverDebt`;
  - deactivated RR: `revive()` or `rrCall`;
  - drift: `resyncMirror`.

## 11. Phased build plan

**Phase 0: spikes, in order of residual risk.**

| Spike | What it checks | Pass condition |
|---|---|---|
| S0.1 Skill (twin first) | July, KelpDAO and bank-v0 tapes; float and fixed-point twins of the per-event ESN with NLMS, against CP\* (γ grid), LIN, FROZEN and the hand rule; choice of H, η, γ; e-process power; a rough vault counterfactual | A report and a draft PREREG. It fixes the claims and the initial weights hash. The build proceeds either way |
| S0.2 Nested poke | An FR-like RC owns the team RR; `poke` → `rebalance` reaches the team allocator; `vaultInfo` gating | 10/10 delivered, with rvmId = RR; otherwise use the keeper flag |
| S0.3 Mainnet path | A probe RC on 1597 subscribed to Ethereum Morpho, Aave and Cron100, sending a callback to a Base mainnet ack | Delivered; event counts, gas, REACT/day and latency measured |
| S0.4 Gas and size | The full tick at M = 3, H = 16 (reactive-test-lib plus a Lasna state override) | ≤ 456k, or ≤ 300k per hop if split; every artifact < 24,576 bytes; otherwise N = 24 |
| S0.5 Replay physics | Carve-out, run demand and true-up on a fork, then a 2 h slice live at 1×; bursts at 20× (50 logs per tx, 10 txs per block) | Tracking within 1 bp; 0 order violations and 0 drops |
| S0.6 Callback gas and plan shapes | A cold `setForecast` at 600k; a 3.0M rebalance; TRIM and PREPOSITION with a locked market | No CallbackFailure; status Executed or NoOp |
| S0.7 Toolchain | Standalone bytecode diff; canonical-factory vault and adapter; runbook on a fork; the test-lib fork | Empty diff; all green |
| S0.8 Bit-exactness | twin ⇄ ReferenceBrain ⇄ Brain | 1k vectors match, edge cases included |

**Phase 1: core, built locally.**
- Build all contracts and `make reproduce`.
- Acceptance:
  - tests green;
  - 500/500 parity;
  - 2k bit-exact vectors;
  - invariants at 4,096 runs;
  - gas gates met;
  - mutation score ≥ 90%;
  - unhappy-path end-to-end tests pass.

**Phase 2: mainnet shadow (start early).**
- Deploy FR-MAIN with the twin's July weights (hash committed).
- Acceptance:
  - at least 72 h with debt 0;
  - at least 30 loops in a table;
  - mirror drift 0 against `eth_call`;
  - `weightsHash` reproduced from logs;
  - dashboard v1.

**Phase 3: lab.**
1. Deploy the official and rehearsal stacks.
2. Run the July warm-up on-chain. It must reproduce the committed weights hash bit-exactly.
3. Run the null-vault rehearsal.
4. Run a July enacted rehearsal at 1×.
5. Run the bench: tuning C2 and D, the frontier, counterfactuals, sensitivity.
6. Commit PREREG on-chain.
7. Run KelpDAO at 1×, once.

Acceptance:
- at least 30 loops through the RR-B poke;
- meter results;
- the verdict computed by the pre-registered rule;
- the bench matches on-chain B and D within 1 pp.

**Phase 4: evidence and polish.**
- The episode bank with confidence intervals; the dashboard; docs and reviews (each finding closed by a named test); README; Sourcify; the video.
- Acceptance: an outsider deploys the mini profile from `operations.md`.

**Phase 5: stretch.** Every flag is off by default, and none of this appears in the video.
- Steer a dust-sized real Base Vault V2 from Base Morpho slots. The team code is unaudited, so only builder funds are used.
- A burn-rate breaker.
- Upstream PRs merged.

**Phase 6: keep-alive.** Funding, alerts, daily DEMO replays and a status page.

## 12. Demo video (2:50) and submission package

| Time | Shot |
|---|---|
| 0:00–0:15 | The chart: KelpDAO actual utilization vs q90 vs the best simple rule, labelled as a replay |
| 0:15–0:35 | Exits come only from idle + L; the crossing times; RR does not watch supply runs |
| 0:35–0:55 | A simple diagram: "zero lines of the team's code changed"; the two tiers |
| 0:55–1:20 | A TrainStep transaction on Reactscan; "recomputed locally ✓"; the model vs the best rule vs its frozen self, with N |
| 1:20–1:45 | TierChanged → setForecast → ForecastAck → the poke inside the same Lasna transaction → rebalance Executed (the first successful poke, found from logs) |
| 1:45–2:10 | The withdrawal row with hashes, or the honest result; externality; the "why" bar |
| 2:10–2:35 | Live: the Reactive mainnet scoreboard on Ethereum Morpho WETH (days, N, ratio, coverage, E) |
| 2:35–2:50 | The proof wall and the trust line |

**README**, in the team's order:
1. Pitch and credits.
2. "Who holds the key, and how is it limited?"
3. Mermaid diagram.
4. A "proven live vs not" table.
5. Addresses, with the date read.
6. Loop tables: MAIN; LAB with the poke; unhappy paths; withdrawals; training.
7. Results per kind with N and confidence intervals, plus the disclosure of what was designed after KelpDAO.
8. Cost.
9. Limits, including externality.
10. Differences from the bot.
11. Build, `make reproduce`, deploy, license.

## 13. Beating the top AI-track rivals

| Rival | Their best | Foresight's answer |
|---|---|---|
| Defib (6→8→1 on 90k real events; live; an honest table of the network vs a rule) | Real data, honesty, liveness | On-chain learning; a forward mainnet scoreboard; per-claim tables against the best rule, a frozen copy and LIN, with N and confidence intervals; live on mainnet with debt 0 |
| Greenlight | Heuristic earned limits | Tiers built on calibration and an anytime-valid e-process; 150+ tests plus mutation testing |
| Delivery Court | A one-sided property | Dominance over the bot's executable outcome, fuzzed through the team's allocator |
| OnCall | Uses the team's tooling | reactive-test-lib@omni end-to-end tests plus an upstream fix to it |
| Badutitem, NeuroLock, SynapseAMM | Frozen models, synthetic data | The gap between online and frozen learning, measured on real mainnet data |

## 14. Risks and mitigations

| Risk | Mitigation |
|---|---|
| No skill against CP\* or LIN, so EARNED never opens | TRIM still acts when CALIBRATED; claims rest on the bank and forward data; S0.1 fixes honest claims before the build |
| No A✗/B✓ pair | The chart plus the honest row, selected after the run from the pre-registered schedule |
| The nested poke fails for the team's RR | S0.2; the keeper flag |
| Mainnet path (Ethereum origin, buying REACT, keys) | S0.3; a low-balance deployer; FR-MAIN cannot steer |
| Gas or code size | Split tick; N = 24; library split |
| The lab rules look constructed | Null-vault check within 1 bp; every rule disclosed and toggled in the bench |
| lREACT supply | ~1,150 budget; grant request |
| Externality critique | Trim-only default; the externality metric; a shared-triplet bench arm |
| Feature look-ahead | Disclosure, ablation and the forward test |
| Upstream force-push or license change | Forked pin; notices |
| Signer FIFO latency | Ack gating; TTL in seconds |


## Appendix A. Residual risks (from the hardening pass)

- **Predictive skill may not show.** The ML replication found no out-of-sample edge on KelpDAO (ratios 1.00–1.21 against the weak spec CP; the tuned CP* is stronger still). EARNED may therefore never open, and B may stay TRIM-only and lose to C2 or D at matched idle. The headline would then rest on online learning beating FROZEN, calibration, and the forward mainnet record.
- **The wow pair may not happen.** The A✗/B✓ withdrawal pair may not occur in the single KelpDAO run. The hero would then be the forecast chart plus an honest row.
- **The nested poke is untested on our exact setup.** Delivery of a callback that the team's ReallocationReactive requests while owned and called by our RC is unspiked; S0.2 covers it, with the keeper flag as fallback.
- **The mainnet path is unproven end to end.** Ethereum-origin subscriptions on Reactive mainnet have not been tested. The REACT price and how to acquire it are unverified (the last quote is from Sep 2026). Real keys and funds must be operated.
- **Full-tick gas and code size are only estimated.** The estimate is about 400–440k with NLMS, Mondrian θ, exact sums and the e-process, but it is unmeasured. A two-hop split adds about 0.02 lREACT per tick, and N=24 may be needed.
- **The July warm-up hash may not reproduce.** The on-chain warm-up must reproduce the committed twin weights hash, which needs identical event ordering and no drops. A mismatch is diagnosable but publicly visible.
- **Lab modelling choices could look constructed.** Carve-out seeding, the run-demand rule, the interest true-up and redemption-tape scaling are builder choices. The null-vault check and toggles in the bench mitigate this but do not remove it.
- **FR-MAIN's tick length varies.** It ticks on Cron100 (≈81 s, varying with Reactive mainnet block time), while the tapes used 80 s ticks. This is a small distribution shift for the transferred weights.
- **Ethereum markets are calm today.** At u≈0.81, FR-MAIN may sit at NO_EVIDENCE/CLOSED for the whole judging window. That is correct behaviour, but less visually exciting.
- **The e-process has limits.** Its validity relies on the stated null (conditional expected pinball loss) and the lag-H lane construction. Power over one 24-hour test is low, so any SKILL claim is likely to come only from forward mainnet data.
- **Testnet budget is tight.** About 1,150 lREACT (≈11.5 Sepolia ETH) is needed, and faucets give about 0.1 ETH per day. The team grant is unconfirmed.
- **Upstream dependencies are uncertain.** The reactive-test-lib fork and PR may not be accepted. The team repo has no LICENSE file, and reactive-lib-omni is UNLICENSED.
- **Canonical factory bytecode is unchecked.** It is not yet verified that the canonical Base Sepolia VaultV2Factory and adapter factory bytecode matches vault-v2@0c853532 (S0.7).
- **Externality remains.** TRIM withholds supply from crunching markets, and PREPOSITION extracts capped liquidity. Some of B's protection is still paid by other lenders.
- **Feature look-ahead cannot be fully removed.** f6/f7/f8/f10 were designed after studying KelpDAO. Ablation and the forward test mitigate this.
- **Concept load is still high.** Four arms, two tiers and three RC instances are a lot. The video must stay disciplined around one chart.
