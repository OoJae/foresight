# Vault side (Base): `ForecastStore` and `ForesightStrategy`

This document covers the two Foresight contracts that live on the vault chain (Base Sepolia for the lab, Base for the
mainnet shadow), their trust boundaries and their measured cost. Section numbers such as "spec 5.5" refer to
`docs/spec.md`. The Reactive Network team's `ReactiveAllocator`, `ReallocationReactive` and
`EqualizeUtilizationsStrategy` are used unmodified from the pinned submodule (`lib/morpho-vault-v2-reallocation`
at `bf6f162`); nothing here changes or copies them.

| Contract | Source | Size (runtime) | State |
|---|---|---|---|
| `ForecastStore` | `src/vault/ForecastStore.sol` | 5,492 B | forecasts per source, owner, keeper targets |
| `ForesightStrategy` | `src/vault/ForesightStrategy.sol` | 13,620 B | none (a pure `view` strategy) |

```mermaid
flowchart LR
  FR["ForesightReactive (Lasna / Reactive mainnet)"] -- "setForecast (callback, 600k)" --> P["Callback proxy"]
  P --> S["ForecastStore"]
  S -- "ForecastAck (BaseTime ms, Morpho totals)" --> FR
  RR["team ReallocationReactive"] -- "rebalance (callback, 3.0M)" --> P2["Callback proxy"] --> A["team ReactiveAllocator"]
  A -- "staticcall computeReallocation" --> F["ForesightStrategy"]
  F -- "staticcall" --> E["team Equalize (the bot)"]
  F -. "getMany (staticcall)" .-> S
  F -. "vaultConfig, markets (staticcall)" .-> A
  A -- "allocate / deallocate" --> V["Vault V2"]
  S -. "keeper fallback: poke(vault)" .-> A
```

## 1. `ForecastStore`

### 1.1 Authentication and payment

`setForecast(address rvmId, uint64 epoch, uint32 ttl, uint8 flags, bytes32[] ids, uint64[] q90, bytes32 modelTag)`
(selector `0x36a79db6`, the pinned `IForecastStore`) is a Reactive callback. It follows reactive-lib-omni's
`AbstractCallback` check, with the team allocator's twist of keeping the allowed senders in storage:

1. `msg.sender` must be the callback proxy passed to the constructor (`AbstractPayer.onlyServiceProvider`;
   Base Sepolia `0x476F44b11F5C942c58f4c8E3d0300E5710743585`, Base `0xCc780DdE33f56f55dE778D42c930959374a4a068`).
2. `rvmId`, which the network overwrites with the requesting reactive contract, must be an allowed source
   (`setSource`). Otherwise it reverts `UnknownSource(rvmId)`.

These are the only reverts. Everything after authentication is acknowledged with exactly one `ForecastAck` and never
reverted, so a bad publish can never look like a lost callback to the reactive side (its timeout and backoff stay
meaningful).

Payment follows `AbstractPayer`: the proxy charges each delivered callback by calling `pay(debt)`, and the store pays
from its own balance. Keep a small balance (0.02 ETH, spec 5.6), fund it by sending ETH (`receive`) or through the
proxy's `depositTo`, and recover the rest with the owner's `withdrawNative`. `coverDebt()` (anyone) settles a debt
from the store's balance.

### 1.2 Statuses

In order of precedence:

| Status | When | Writes |
|---|---|---|
| `Malformed` (4) | `ids.length != q90.length` or more than `MAX_IDS` (8) ids | nothing (the epoch is not consumed) |
| `Stale` (2) | `epoch <= ` stored epoch | nothing |
| `Cleared` (1) | no ids | header: new epoch, `validUntil = 0`, flags; every earlier q90 reads 0 |
| `Clamped` (3) | stored, but a q90 above WAD was cut to WAD or `ttl` above `maxTtl` was cut to `maxTtl` | header, tag, q90s |
| `Stored` (0) | otherwise | header, tag, q90s |

`validUntil = block.timestamp + min(ttl, maxTtl)` is computed on the vault chain, so expiry fails closed to the bot
plan with no callback at all. `maxTtl` is owner-set (0 < `maxTtl` ≤ 1 day; 15 minutes in the lab).

`getMany(source, ids)` returns the header and one q90 per id. A q90 counts only while its stored epoch equals the
source's current epoch, so ids left out of a later publish read 0 ("no forecast") without being cleared. A revoked
source reads as expired with a closed gate (its data and epoch are kept, so re-allowing it keeps epochs monotonic):
revocation is an immediate kill switch for every strategy reading it.

### 1.3 Storage and sentinel priming

Each source has one packed header slot (`epoch | validUntil << 64 | flags << 128 | allowed << 136 | primed << 137`),
one `modelTag` slot, and one packed slot per id (`q90 | epoch << 64 | primed << 128`). Every publish writes each of
those slots exactly once (`test_setSource_primesEverySlotACallbackWrites` checks the state diff: 1 + 1 + n SSTOREs).

`setSource(source, allowed, primeIds)` writes a non-zero sentinel into every slot a publish of `primeIds` will write
(the header's `primed` bit, a tag sentinel that reads back as 0 while the epoch is 0, and each cell's `primed` bit).
A cold first publish therefore pays 2.9k per slot instead of 22.1k, and fits the same gas limit as every later one
(spec 5.3; red-team issue "the first forecast is never stored"). `isPrimed(source, ids)` checks it. Call
`setSource` again to prime ids added later; it never touches data or epochs.

### 1.4 The ack

```
event ForecastAck(address indexed rc, uint64 indexed epoch, uint8 status, uint64 landedAtMs, uint8 flags,
                  bytes32 modelTag, (bytes32 id, uint128 totalSupplyAssets, uint128 totalBorrowAssets)[] states)
topic0 = 0x851ff6b28768713261ceeaa4ec99abd41eb1988dba525563e7d70d8530011b07
```

- `rc`, `epoch`, `flags` and `modelTag` echo the publish, whatever the status.
- `landedAtMs` is `BaseTime.timestampMs()` (`0x4200000000000000000000000000000000000030`) where the predeploy answers
  with a non-zero word, else `block.timestamp * 1000`. A staticcall to an address without code succeeds with no
  return data, so the size check covers chains without BaseTime; a reverting BaseTime falls back too.
- `states` holds `Morpho.market(id)` totals for each published id when the store was built with a Morpho address (the
  lab: the clone markets' totals, for the reactive side's drift check), and is empty when Morpho is zero (mainnet) or
  the publish carries more than `MAX_IDS` ids. Each read is gas-capped and a failed read reports zeros.

### 1.5 Keeper fallback (`FLAG_KEEPER`)

The fallback for spec 5.4 if the nested RR poke (spike S0.2) is unavailable. S0.2 passed on chain (10 of 10 poked
loops, 2026-12-03), so the Mini does not use it; it stays in the code. The store owner sets a per-source target
with `setKeeperTarget(source, allocator, vault)`, and the allocator's owner appoints the store with
`allocator.setKeeper(store, true)`. A publish with `FLAG_KEEPER` that wrote something (`Stored`, `Clamped`,
`Cleared`) then ends, after the ack, with `allocator.poke(vault)`, forwarding all gas but 30k. A failed poke never
reverts the publish. Its outcome is reported in
`KeeperPoked(source, allocator, vault, success, status)`. The run carries request id 0, which the team's RR ignores.
Use a 3.0M callback gas limit for keeper publishes.

The store itself does not read the gate: it pokes on `FLAG_KEEPER` alone. FR sets `FLAG_KEEPER` (and the 3.0M limit)
only on a material publish (spec v1.2 §4.1, phase F, `b74985d`), so the store never runs the allocator for a publish
sent while CLOSED: a CLOSED status, a downgrade's wind-down and a material publish resent after the gate closed carry
neither. The keeper channel is judged at the send, so a material publish whose callback lands after the gate closed
still pokes once (the store runs inside that callback; the RR channel, judged again at the ack, would not). On FR's
side the fallback needs `setFlags` with `F_KEEPER` and every bit already set (the Mini's FR-LAB: `setFlags(21)` =
`F_SPLIT | F_KEEPER | F_FREEZE_BIAS`, spec v1.2 §7.9; the commands are in
[`docs/operations.md`](operations.md) section 0.4, O1's fail path). Tests: `test/vault/ForecastStore.t.sol`'s
`test_keeper_*` (with `test_keeper_closedGatePublishesAsFrSendsThem_neverPoke`), `test/reactive/ClosedGatePoke.t.sol`'s
keeper tests and `test/e2e/UnhappyPaths.t.sol`'s
`test_keeperFallback_windDownAfterAnIntegrityStrike_storeNeverPokes` (FR-LAB → store → allocator B).

The trust argument (spec 5.6): only the callback proxy carrying an allowed `rvmId` can reach the poke, so it has the
same exposure as the reactive path (one deterministic run per cooldown), not the EOA keeper's atomic-sandwich risk
(team architecture.md 6.1).

## 2. `ForesightStrategy`

### 2.1 Parameters

`Settings.params` in the allocator is `abi.encode(ForesightStrategy.Params)`:

| Field | Meaning | B and D (spec 5.5) |
|---|---|---|
| `base`, `baseParams` | the bot strategy and its own params | team Equalize, `example.json` (250 bips, capBuffer 0.9999) |
| `allocator` | the `ReactiveAllocator` that calls this strategy | that arm's allocator |
| `mode` | `FORECAST` reads the store; `STATIC` uses current utilization (arm C2) | `FORECAST` |
| `store`, `source` | the `ForecastStore` and the publishing reactive contract | store, FR-LAB (B) / FR-BASE (D) |
| `floorBps` | forecast withdrawable floor, bps of total assets | 1500 |
| `maxExtraBps` | most one run may add to forecast withdrawable | 3000 |
| `outflowCapBps` | most PREPOSITION adds per market, bps of its free liquidity | 2000 |
| `liqSafetyBps` | share of a market's free liquidity Foresight's additions never take | 500 |
| `staticFloorBps` | the floor in STATIC mode | tuned for C2 (spec 7.2) |

`decodeParams` reverts `InvalidParams` on a zero base or any bps above 10,000: a configuration error, caught by the
team runbook's `computeReallocation(emptySnapshot, params)` pre-check (`RegisterVault.s.sol`), which this strategy
passes with any forecast (`test_emptySnapshot_neverReverts`).

### 2.2 Algorithm (spec 5.5)

1. **Bot plan.** `bot = base.computeReallocation(snapshot, baseParams)`. A revert propagates, as it would in arm A.
2. **Context.** In FORECAST mode, `store.getMany(source, snapshot ids)`; then `allocator.vaultConfig(vault)` for
   `maxMoveBps`, `allocator.markets(vault)` for the registered-market count, and the liquidity market L exactly as the
   allocator derives it (`vault.liquidityAdapter() == snapshot.adapter` and `keccak256(liquidityData)` when it is 160
   bytes). The bot plan is returned unchanged, with the reason in `explain`'s `Outcome`, when:
   - the store read fails or is not in its exact canonical encoding (`StoreUnavailable`);
   - `validUntil < block.timestamp` (`Expired`);
   - the flags carry neither `FLAG_GATE_OPEN` nor `FLAG_WIND_DOWN` (`GateClosed`);
   - an allocator or vault view fails (`ContextUnavailable`).
   A q90 of 0 ("no forecast") is read as persistence: the market's current utilization. STATIC mode uses current
   utilization for every market and `staticFloorBps`.
3. **Map and mirror.** The bot's actions are mapped onto snapshot markets, and the allocator's feasibility step is
   applied to them exactly (allocations to held-but-unregistered markets dropped, then allocations cut in order to
   deallocations + idle). That is what the allocator would execute for the bot anyway.
4. **Need.** Forecast withdrawable is evaluated on the plan **the allocator will execute**, including its maxMove
   scaling k = min(1, limit / max(allocated, deallocated)), with limit = totalAssets × maxMoveBps:

   W = idle + k (D_nL − A_nL) + max(k (D_L − A_L), min(vA_L, tsa_L (1 − q90_L)))

   This is spec 5.5's W = idle′ + max(0, min(vA_L′, tsa_L(1 − q90_L) + A_L − D_L)) with the primes taken after
   scaling (D/A: deallocated/allocated, nL: outside L). The target is min(floor, W_bot + maxExtra), and
   need = target − W_bot. If the need is 0, the bot plan is returned unchanged (`NoNeed`).
5. **TRIM.** The smallest cut from the bot's allocations outside L that reaches the target (bisection; W is
   non-decreasing in the cut), taken hottest forecast first. A fully trimmed entry is **removed**, not zeroed: the
   team's `_assertDistinct` runs before `_nonZero`.
6. **PREPOSITION** (only with `FLAG_PREPOSITION` and without `FLAG_WIND_DOWN`; always in STATIC mode). Deallocations
   to idle, one merged entry per market, never in a market the plan still allocates to:
   - outside L in descending q90, each addition at most outflowCap × free × (1 − liqSafety), and the merged total at
     most min(vaultAssets, free × (1 − liqSafety));
   - then L, which only adds withdrawable when L's forecast free liquidity is below the vault's position there;
   - all additions together at most max(0, limit − Σ bot deallocations), so `_shape`'s proportional scaling never
     dilutes the bot's own entries. Within that room k depends on allocations only, so W is linear in each addition
     and the amount is solved directly, with bisection as the fallback.
7. **Clamp.** The bot's own deallocations are clamped to min(vaultAssets, free), their exact executable bound (see 2.5).

`explain(snapshot, params)` returns the bot's plan, Foresight's plan, a `Trace` (mode, outcome, gate and tier
context, L, maxMoveBps, header, floor, W before and after, need, trimmed, added, repaired) and a per-market
`MarketDiff` (q90 used; the allocation and deallocation of each plan). `explainVault(allocator, vault)` does the same
on the allocator's own snapshot and configured params, in one `eth_call` for the dashboard.

### 2.3 Why, per run, the vault is at least as liquid as the team's bot would have left it from the same state

After a run, what the vault can pay out is idle + min(vA_L, free_L). Moves into or out of L leave it unchanged.
A run changes it by Δ = k (D_nL − A_nL), less whatever the allocator's reserve and headroom steps cut. Compare
Foresight's plan F with the bot's plan B, both shaped by the allocator from the same snapshot:

- **Per market, before shaping:** F allocates at most what B does (TRIM only cuts; the mirrored feasibility cut is
  the allocator's own) and deallocates at least what B does (additions only), with one action per market. This is
  property (c).
- **The move factor:** allocations into L are identical in F and B, and additions keep D_F ≤ max(limit, D_B). So
  max(A_F, D_F) ≤ max(A_B, D_B), and k_F ≥ k_B.
- **Monotonicity:** f = (D_nL − A_nL) · min(1, limit / max(A, D)) is non-increasing in A_nL
  (∂f/∂A_nL = −limit (A_L + D_nL) / A² ≤ 0 where scaling binds) and non-decreasing in D_nL. Additions in L cannot
  lower k because D stays within the limit. The reserve step cuts allocations outside L until
  idle + withdrawable + D_nL − A_nL ≥ reserve, which is monotone in (Δ, D_nL). The headroom step only touches L.
- **Executability:** every deallocation in F is at most min(vaultAssets, free) and every allocation at most the bot's
  feasible one, so whatever B executes, F executes. A B that fails counts as a no-op, and F's repair mode (2.5) never
  plans a net outflow.

Hence (a): idle + withdrawable(F) ≥ the bot's executable outcome, up to per-action rounding in `_shape` (allocations
rounded down, deallocations up) and Morpho share math. And (b): F's run is `Executed`, `NoOp` or `Cooldown`. Both are
fuzzed through the real `_shape` and `execute` on real Morpho and Vault V2, including locked markets (section 4).
The fuzzers allow 12 wei of rounding (`ROUNDING` in `test/vault/ForesightDominance.t.sol`). They run at the repo's
fuzz depth (512 runs by default, 4,096 with `FOUNDRY_PROFILE=ci`); a deeper pass reported during the v1.1 build has no
recorded command or log, so no run count is quoted (spec v1.2 §11 "Liquidity per run"). Over 256 deterministic worlds,
the tightest measured margin of (a) was 0 wei. Per-market dominance after shaping is not claimed (spec 5.5).

### 2.4 Never reverts, fails closed

Every read is a gas-capped `staticcall` (store 250k, each view 100k). Return data is copied only up to the size the
reader needs, and the encoding is shape-checked strictly: exact length, canonical offsets, every narrowed word in
range. A failed, short, oversized, non-canonical or gas-burning answer means "bot plan", never a revert. This is
tested with a hostile contract in each of those modes, standing in for the store, the allocator and the vault, and
also under the allocator's own staticcall. The only reverts are the base strategy's (propagated, as in arm A) and
`InvalidParams`.

### 2.5 Divergences from spec 5.5 (and why)

| Spec | Implementation | Reason |
|---|---|---|
| Clamp every merged deallocation, including the bot's, to min(vaultAssets, free × (1 − liqSafety)) | The bot's own amount is clamped to min(vaultAssets, free); everything Foresight adds, merged, to min(vaultAssets, free × (1 − liqSafety)) | Same-transaction snapshot and execution make min(vaultAssets, free) exactly executable (Morpho withdraw needs borrow ≤ supply after it). Cutting an executable bot deallocation further would leave F less liquid than the bot and break (a) and (c). The team's Equalize never exceeds that bound, since `withdrawableAmount` ≤ min(vaultAssets, free) |
| need = min(floor − W, maxExtra) with W after the bot plan | The same, with W evaluated on the plan the allocator executes (feasibility and maxMove scaling mirrored) | With the team defaults a deposit landing in L typically makes the bot's raw plan about 5 × maxMove, so k ≈ 0.2. A trim sized before scaling would deliver about a fifth of the floor. Sizing after scaling reaches it, and the guarantees above are unchanged |
| TRIM: cut the bot's allocations, hottest first | Allocations into L are never trimmed | Cutting them adds nothing withdrawable, and a smaller A_L could raise k for the bot's other allocations, which can lower Δ |
| "gate closed" returns the bot plan | Closed means neither `FLAG_GATE_OPEN` nor `FLAG_WIND_DOWN`; `FLAG_WIND_DOWN` forces TRIM-only | Spec 4.3 "no snap-back": after a downgrade the last q90 stays in force under TRIM until its TTL |
| (not specified) | q90 = 0 reads as persistence (current utilization) | The store's "no forecast for this id" |
| (not specified) | Repair: if the base plan has an out-of-scope, duplicate or zero-cap action, or a deallocation above min(vaultAssets, free), Foresight drops those, clamps, and drops allocations outside L (`Trace.repaired`) | Such a plan fails in the allocator (a no-op). The repaired plan is executable and never a net outflow, so (b) holds for any base. With Equalize this never happens; the fuzzer asserts it |

## 3. Trust (rows for docs/architecture.md section 6)

| Actor | Can | Cannot |
|---|---|---|
| `ForecastStore` owner | Allow or revoke sources (revocation takes effect for every reader at once); prime slots; set `maxTtl` (≤ 1 day); set or remove a source's keeper target; withdraw the store's native balance; hand over ownership (two-step) | Write or alter a forecast (only the callback proxy with an allowed `rvmId` can); move vault funds; change any vault's strategy or params |
| An allowed source (FR-LAB, FR-BASE, FR-MAIN), through the callback proxy | Publish at most 8 q90 values clamped to [0, 100%], valid at most `maxTtl`, with flags; with `FLAG_KEEPER` (store appointed keeper, target set) trigger `allocator.poke(vault)`, the same deterministic run as a reactive callback, at most one executed run per cooldown | Publish as another source; make a forecast outlive `maxTtl`; make the store revert after authentication (a bad publish is acked `Malformed`, `Stale` or `Clamped`); choose amounts or markets; make a vault less liquid than the bot's executable outcome; take custody |
| Callback proxy, its owner and operators | Charge the store's native balance through `pay` for every delivered callback (including `Stale` and `Malformed` acks) | Write as a source that is not allowed |
| `ForesightStrategy` (no owner, no state, `view`) | Under a valid forecast with the gate open (or wind-down): cut the bot's allocations outside L (TRIM); with PREPOSITION, add deallocations to idle within outflowCap × free × (1 − liqSafety) per market and the bot's unused maxMove room per run, aiming at most maxExtra of forecast withdrawable | Allocate where or more than the bot does; deallocate less than the bot's executable amount; act on an expired, closed or unreadable forecast (it returns the bot plan exactly); revert where the bot does not (except `InvalidParams`); hold funds |
| Allocator owner (curator) | Everything in the team's table, plus: choose `ForesightStrategy` and its `Params` (store, source, floor, caps) per vault; appoint the store as keeper | |
| Anyone | Fund the store; call `coverDebt`; read `getMany`, `isSource`, `explain`, `explainVault` | Call `setForecast` or `pay` |

**Worst case (spec v1.2 §11, J7; the poke channel).** Per run, at least as liquid as the team's bot from the same
state. A poke can make the team's strategy run sooner than its own schedule would, at most once per its minimum gap and
only while the gate is open; our arm E shows (in our simulation, S0.1e) that sooner runs of plain Equalize can hurt
(on the KelpDAO day in Foundry, E had 0 s stuck at +1.07 pp idle: one tape); B and D apply a 15% floor on those runs.
A closed gate never pokes. The per-run guarantee compares with the bot's run from the same state, not with
the bot's own schedule; spec D41's optional property test (after a poke-induced run, is the withdrawable amount at
least min(before, floor target) under TRIM?) has not been run, so no bound beyond the per-run guarantee is claimed.

**Within a run, from a wrong or hostile forecast.** TRIM only withholds the bot's allocations, which costs yield drag
on what stays idle. PREPOSITION's additions stay within the move room the bot leaves: max(0, maxMove × total assets −
bot deallocations), at most 20% of total assets per run with the team defaults. They are also capped per market at
outflowCap (20%) × free × (1 − liqSafety). The forecast-withdrawable gain each run aims for is capped at maxExtra
(30%). Liquidity after every run is at least the bot's executable outcome. A compromised source or store owner can do
no worse than these bounds before the TTL (≤ `maxTtl`) expires or the owner revokes it. The native balance at risk is
the store's (0.02 ETH).

## 4. Tests

Run `FOUNDRY_PROFILE=vault forge build`, then `FOUNDRY_PROFILE=vault forge test`: 71 tests across 7 suites, fuzz at
512 runs. For the CI depth of 4,096 runs, run `FOUNDRY_PROFILE=vault FOUNDRY_FUZZ_RUNS=4096 forge test`. A deeper
pass of the dominance and trajectory fuzzers was reported during the v1.1 build, but its command and log were not
recorded, so no count is quoted; a count can be quoted once its run is recorded under `reports/` with the command.

| Suite | Tests | What |
|---|---|---|
| `test/vault/ForecastStore.t.sol` | 34 | Auth (proxy, unknown and revoked source); every status and its precedence; TTL and expiry; `getMany` epoch semantics and revocation; sentinel priming checked on the state diff; ack contents (Morpho totals, real BaseTime bytecode, fallbacks, mainnet without totals); keeper fallback (ack then run, failed poke never reverts, only when flagged and written); owner, ownership and funding; fuzz: never reverts after auth, exactly one ack, the right status |
| `test/vault/ForecastStoreGas.t.sol` | 3 | Cold 8-id publish through the real Omni `CallbackProxy` with live Base parameters, cooled state, the store paying via `pay`; store execution primed and unprimed; the minimum workable callback gas limit |
| `test/vault/ForesightStrategyParity.t.sol` | 7 | All 500 team `equalize.json` vectors, read in place, equal to both the bot's expected answer and the Solidity Equalize, for each fail-safe reason (gate closed, expired, never published, revoked, store without code, store reverting, gate open but context unreadable), with the reason checked per vector |
| `test/vault/ForesightStrategy.t.sol` | 20 | Through the real allocator, Equalize, Morpho and Vault V2: TRIM hottest first with removal; L allocations kept; PREPOSITION when Equalize moves nothing (equal heat); only when flagged; the move room; locked markets; wind-down; expiry; gate closed equal to the bot run for run; L derived like the allocator; maxMoveBps from `vaultConfig`; STATIC; hostile store, allocator and vault; empty snapshot; base revert; params validation; repair; `explain` and `explainVault` |
| `test/vault/ForesightDominance.t.sol` | 3 | Fuzz (a), (b) and (c) on random worlds (supply, positions, idle, borrows with one draw in four locking a market, time, forecasts with missing ids, flags, both modes, all params and allocator bounds); a fuzzed 8-run trajectory with tier flapping, checking (a) and (b) at every step; a coverage test showing every branch fires and reporting the tightest margin |
| `test/vault/ForesightStrategyGas.t.sol` | 3 | Strategy cost against the bot (standalone and inside the allocator's plan); a full `rebalance` through the live-parameter proxy at the team's 3.0M callback gas limit; the minimum workable limit |
| `test/vault/_Smoke.t.sol` | 1 | The team fixture deploys |

## 5. Measured gas

The `ForecastStore` figures come from the real Omni `CallbackProxy` behind its ERC1967 proxy, with the live Base
parameters: extraGas 80k, maxChargeGas 50k, coefficient 1.1. Morpho holds 8 live markets, and BaseTime is the real
Base Sepolia predeploy bytecode, read with `eth_getCode` on 2026-12-02. Every account and slot is cooled with
`vm.cool` first. Transaction gas is 21,000, plus calldata at 16/4 per byte, plus execution measured from the test's
CALL. That CALL also pays a cold access to the proxy, which a real transaction does not, so the figure is
conservative.

| Path | Gas |
|---|---|
| Cold `setForecast`, 8 ids, whole callback transaction through the proxy (the store pays via `pay`) | **271,868** (budget 600,000) |
| Smallest callback gas limit at which that publish still lands (the proxy keeps 130k back) | ≈ 330,000 (±1k) |
| Store execution, cold primed publish, 8 ids | 178,009 |
| Store execution, later publish, 8 ids (cooled) | 172,709 |
| Store execution, cold **unprimed** publish, 8 ids | 312,309 |
| `Equalize.computeReallocation`, 3 markets | 54,364 |
| `ForesightStrategy` standalone (cold), gate closed | 94,363 |
| `ForesightStrategy` standalone (cold), TRIM path | 193,616 |
| `ForesightStrategy` standalone (cold), PREPOSITION, 3 additions | 226,312 |
| Allocator plan (`previewRebalance`) with Equalize / with Foresight PREPOSITION | 291,570 / 436,111 (+144.5k, including `_shape` on 3 more actions) |
| Full `rebalance` with Foresight PREPOSITION (3 deallocations) through the proxy | **806,655** (team callback gas limit 3,000,000) |
| Smallest callback gas limit at which that run still executes | ≈ 941,000 (±5k) |

Standalone strategy figures are cold: inside a run, the allocator has already read its own vault config and market
list for the snapshot. The store's 8 `Morpho.market` reads cost about 7k each. BaseTime costs about 7.9k (28,861 for
a whole Base Sepolia transaction).

## 6. Deployment and wiring

1. `new ForecastStore(callbackProxy, owner, morpho, 900)`. Pass Morpho `0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb`
   on Base Sepolia (the clones), or `address(0)` for the Base mainnet shadow. Fund it with 0.02 ETH.
2. `store.setSource(FR, true, publishIds)`, once per reactive instance, with the ids it will publish (at most 8),
   **before** its first publish.
3. Deploy `ForesightStrategy` once (stateless, shared by every arm).
4. Per arm, `allocator.configureVault(vault, Settings(strategy, abi.encode(Params), 600, 2000, 1000, 1000))`, after
   the team runbook's `registerVault`, `addMarket` and pass-throughs:
   - **B:** FORECAST, source FR-LAB.
   - **D:** FORECAST, source FR-BASE, which always publishes `FLAG_GATE_OPEN | FLAG_PREPOSITION`.
   - **C2:** STATIC, `store = address(0)`, `staticFloorBps` tuned.
   - **A:** keeps Equalize.
5. The reactive side publishes `setForecast(address(0), ++epoch, ttl, flags, ids, q90, weightsHash)` with a 600k
   callback gas limit (3.0M with `FLAG_KEEPER`).
6. Keeper fallback only: `allocator.setKeeper(store, true)` (allocator owner),
   `store.setKeeperTarget(FR, allocator, vault)` (store owner) and, on the reactive side, FR's `setFlags` with
   `F_KEEPER` added to the bits already set (the Mini's FR-LAB: `setFlags(21)`, before its `lockConfig`; §1.5).

## 7. Limits

- The floor is a forecast floor: borrowers or other lenders can still drain L between runs. Foresight times one
  vault's exit and does not create liquidity.
- Additions run only within the move room the bot leaves (limit − bot deallocations). When the bot's own plan
  already uses maxMove, PREPOSITION adds nothing that run.
- Amount arithmetic assumes totals below about 2^100 (Morpho's are uint128; real WETH markets are below 2^80). Larger
  values could overflow the checked signed products in the W evaluation, which would revert the strategy.
- Calldata the ABI decoder rejects reverts `setForecast` before its body runs. Only the proxy can call it, and the
  reactive side encodes canonically.
