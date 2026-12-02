# Foresight

**A recurrent network that trains inside `react()` and steers the Reactive team's Morpho Vault V2 allocator,
deployed unmodified, under authority it has to earn on-chain.**

Foresight forecasts the q90 of the peak utilization the Morpho WETH markets will reach over the next 16 minutes. An
echo-state reservoir with an NLMS quantile head is stepped on every exogenous Morpho event, scored against the best
simple rule (CP\*), its linear twin and its own frozen copy, and trained, all inside one reactive contract
(`ForesightReactive`). It acts only through the team's `ReallocationReactive` and `ReactiveAllocator`, through a
strategy that can never leave a vault less liquid than the team's bot would.

Built for the Reactive Omni Buildathon, "Reactive Meets AI" track. Credits: **Reactive Network** for
[`morpho-vault-v2-reallocation`](https://github.com/Reactive-Network/morpho-vault-v2-reallocation) (pinned at
`bf6f162`, deployed unmodified), reactive-lib-omni and reactive-test-lib (omni branch); Morpho for Vault V2 and Morpho
Blue. Licenses: [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

> **Status, 2026-12-02: Phase 1 (built and tested locally).** Nothing is deployed yet. Every result below is from
> Foundry on the real Omni system contract, or from the offline research twin, and says so. On-chain results are
> marked **pending deployment**.

## Who holds the key, and how is it limited?

| Key / actor | Can | Cannot |
|---|---|---|
| FR-LAB's owner | Configure FR-LAB, **including the tier gate's thresholds, the learning rates and the weights** (`setTierParams`, `setModelParams`, `initState`: each emits a public event) until the one-way `lockConfig()`; `rrCall` on RR-B (curator-equivalent over vault B's scheduler only); pause it | Through FR-LAB: touch vaults A, C2, D or their schedulers; move funds; change any cap; make vault B less liquid than the bot's executable plan. After `lockConfig()`: open the gate without evidence. (In the lab every role is one key: see the last row) |
| FR-LAB itself (the network) | Publish clamped q90s for B's three markets (TTL ≤ 15 min); after a Stored ack, poke RR-B **only if RR-B is idle** (no request in flight, no failures or attempts, its min gap passed) | Choose amounts or markets; skip the allocator's cooldown, maxMove, reserve or headroom; pre-position liquidity unless EARNED (never reached, see Results) |
| `ForecastStore` owner | Allow or revoke a source (revocation = the bot plan at the next run); set `maxTtl` ≤ 1 day | Write or edit a forecast (only the callback proxy carrying an allowed rvmId) |
| RR-AC (control arms A, C2) | Nothing but the team's own triggers: it is owned by `RevivableLock`, whose only function, `revive()`, settles its debt (anyone may call it) | Be reconfigured or steered by anyone |
| The allocators' owner (curator) | Everything in the team's table (their `docs/architecture.md` 6.1) | — |
| Anyone | Move mainnet features with real, costly flows; `revive()`, `coverDebt()`. **Emit a lab vault's `Withdraw` event for free** (`withdraw(0, vault, self)` needs no token and no share), each a paid reaction of the team RR scheduling that vault: enough of them drain an RR into debt. Bounded by RR headroom, `ops/health.ts` burn-rate and debt alerts, and the revive / coverDebt runbooks | Hold lab tokens (so: supply, borrow or repay on the clone markets, or deposit); `forceDeallocate` an arm's funds (non-zero penalty on every lab vault); call `setForecast`, `poke` or `rebalance` |
| The callback proxy's owner and operators | Deliver callbacks, and therefore (they submit the rvmId word, and the owner can upgrade the proxy) write as any allowed source or trigger a run as RR-B/RR-D | Exceed what a source can do: the strategy's caps, the TTL and revocation still bind (as in the team's own trust table) |
| The lab operator key (`--account deployer`) | **Holds every lab role today**: FR-LAB and FR-BASE owner, ForecastStore owner, owner of all three allocators, curator of every vault (timelock 0), TapeDriver and PreRegistry owner; so it can change caps or strategies of A, C2, D and steer the replay | Act unseen: every admin action is an on-chain event, and "zero admin events inside the official window" (spec section 6) is the control. Before the official window, allocator ownership and curatorship move to a separate key or multisig with a non-zero vault timelock (docs/operations.md) |

Worst case from a wrong or hostile forecast: TRIM withholds the bot's allocations (yield drag only). Liquidity after
every run is at least the bot's executable outcome (fuzzed through the team's real `_shape` and `execute` on real
Morpho, 32,768 runs). The exposure ends at the forecast's TTL or at revocation. Details:
[`docs/architecture.md`](docs/architecture.md) section 6.

## How it fits together

```mermaid
flowchart LR
 E["Ethereum Morpho M1, M2, L + Aave WETH"] --> FM["FR-MAIN (Reactive mainnet, shadow)"]
 FM -- setForecast --> SM["ForecastStore (Base)"] -- ForecastAck --> FM
 subgraph LAB["Lab: Lasna + Base Sepolia (REPLAY of mainnet)"]
  TD["TapeDriver: byte-identical mainnet logs + TapeTick truth"]
  FL["FR-LAB (network, tiered)"]
  FB["FR-BASE (CP* + Aave rule)"]
  FS["ForecastStore"]
  RB["RR-B (team)"]
  RD["RR-D (team)"]
  RAC["RR-AC (team), owned by RevivableLock"]
  AL["Allocators AC, B, D (team)"]
  ST["ForesightStrategy -> team Equalize"]
  V["Vaults A, C2, B, D on 4 clone triplets"]
 end
 TD --> FL & FB
 FL & FB -- setForecast --> FS -- ForecastAck --> FL & FB
 FL -- "poke, same reactive tx" --> RB
 FB -- "poke, same reactive tx" --> RD
 RAC & RB & RD -- rebalance --> AL --> V
 AL -. strategy .-> ST -. getMany .-> FS
```

Two tiers: **CALIBRATED** (calibrated and loss ≤ 1.05 × min(CP\*, LIN)) may only TRIM; **EARNED** (an anytime-valid
e-process against CP\* reaches 10) may also PREPOSITION capped liquidity. A downgrade winds down; an expired, closed or
unreadable forecast is the bot's plan, exactly.

## Proven live vs not

| What | Status | Evidence |
|---|---|---|
| A callback requested by an RC that another RC's `react()` called is delivered, with rvmId = the inner RC | Observed on Lasna → Base Sepolia (third-party transactions, read-only) | spec section 1 (`0xf1aecfbc…` → `0x4bcb4755…`) |
| The full loop: tape log → FR react (3 hops) → setForecast → ForecastAck → poke of the team RR inside the same reactive tx → team allocator → ForesightStrategy → `RebalanceProcessed` | **Local** (Foundry, real Omni system contract and proxy, real Morpho and Vault V2) | `test/e2e/FullLoop.t.sol` |
| Lost callback, Stale, wind-down, Cooldown, skipped poke, debt (RC and store) | **Local** | `test/e2e/UnhappyPaths.t.sol` |
| Cold setForecast at the live proxy parameters (extraGas 80k, maxCharge 50k, ×1.1) within 600k | **Local**: 182,678 gas | `test/e2e/ColdPublishAndFrames.t.sol` |
| The four-arm KelpDAO experiment | **Local** (`make reproduce`): not the official run | Results below |
| The team's contracts are unmodified | **Local**: our build = the submodule's standalone build, immutables masked; also on anvil forks after a rehearsal deployment. On-chain diff: pending deployment | `test/integration/TeamBytecode.t.sol`, `script/verify_team_bytecode.sh` |
| The deployment runbook (DeployBaseLab, DeployLasna, Wire) | **Rehearsed on anvil forks** of Base Sepolia and Lasna (canonical factories, real system contract), keyless; not broadcast to any network | `reports/phase1.md` section 8 |
| S0.2 nested poke on our exact setup (10/10) | Pending deployment (script ready) | `script/00_SpikeNestedPoke.s.sol` |
| S0.3 Ethereum → Reactive mainnet → Base path | Pending deployment (script ready) | `script/00_SpikeMainnetPath.s.sol` |
| FR-MAIN forward scoreboard (days, N, ratio, coverage, E) | Pending deployment | — |
| July warm-up on chain reproducing the committed weights hash | Pending deployment | — |
| Official KelpDAO lab run at 1× | Pending deployment | — |

## Addresses

Pending deployment. Public constants the deployment uses (callback proxies, canonical Morpho and Vault V2 factories,
the tape markets), read on 2026-12-02, are in [`docs/operations.md`](docs/operations.md) section 1.

## Loops

| Loop | Status |
|---|---|
| MAIN: Ethereum log → FR-MAIN → Base store ack | Pending deployment |
| LAB with the poke: TapeTick → FR-LAB (A, B, C hops) → store → ack → RR-B poke → allocator B → `RebalanceProcessed` | Local: passes end to end, order and rvmIds asserted (`test_fullLoop_frLab_tierChange_publishAckPokeRebalance`) |
| Unhappy paths | Local: 8 end-to-end tests (lost, late/Stale, stall + expiry, wind-down, Cooldown, skipped poke, FR debt, store debt) |
| Withdrawals across the four vaults | Local: 100 depositor requests per vault over the KelpDAO day (table below) |
| Training | Local: FR-LAB's `weightsHash` after the KelpDAO day is `0xdbf66334e6a149f4fe2817df93cf23c58088fb20bf6f35fb2b6cd46d537d2f97` (reservoir seed `0xd93b84d7…1832`); an on-chain run of the same tape must reproduce it |

## Results

### Research twin (offline; S0.1, `docs/research/S0.1-skill-report.md`)

L90 loss ratios with 95% block-bootstrap CIs (blocks of 64 labels, stratified by market). Lower is better for the
first predictor.

| Claim | bank-v0 (702 mined stress episodes, 2024–2026) | July holdout | KelpDAO | Verdict |
|---|---|---|---|---|
| Model / CP\* (the best simple rule) | 1.254 [1.236, 1.273] | 1.120 [1.052, 1.194] | 0.912 [0.686, 1.242] | **No edge.** 25% worse on the bank, in all 31 markets |
| Model / FROZEN (online learning) | 0.870 [0.860, 0.881] | 0.917 [0.873, 0.962] | 0.666 [0.520, 0.888] | **Online beats frozen** (across seeds, η and H) |
| Model / LIN (recurrence) | 1.169 [1.156, 1.182] | 1.098 [1.048, 1.153] | 1.001 [0.829, 1.191] | Recurrence does not help |
| Coverage of q90 | 0.895–0.901 pooled on every tape | | | Calibrated, **as every ACI-wrapped predictor is** (CP\*, LIN and FROZEN also sit at 0.90): a property of the wrapper, not evidence about the network. The model under-covers in the 4 ticks after a large flow (0.77–0.84) |
| E-process reaches 10 (EARNED) | never above 1 on any set | | | Not reachable as specified (0% power) |

The honest headline is therefore **online learning beats its own frozen copy, and the forward record will be
published**; not skill against the best rule (calibration holds for every predictor by construction). Much of the
online gain is the model re-fitting away from July weights that do not transfer (FROZEN is 1.22–1.44 × CP\*).

> **These twin numbers are v1.** The 2026-12 review found that S0.1 ran with a reservoir the chain cannot instantiate
> (different column and sign rule) and with f5/f6 and the Aave merge defined differently from the chain. `research/` now
> matches the chain bit for bit on the reservoir (tested). The v2 rerun keeps every verdict above but re-tunes to H = 8,
> s = 1 and moves the effect sizes (bank model/FROZEN 0.704 at the new choice, 0.925 at H = 12); adopting it is a
> pre-registration blocker (`research/results/v2/README.md`, [`docs/reviews/2026-12-review.md`](docs/reviews/2026-12-review.md)).

**Disclosure.** Features f6, f7, f8 and f10 were designed after studying KelpDAO. Dropping them *improves* the model
on every set (−6.8% loss on July-train itself), so they are not why KelpDAO looks good; PREREG decision DECIDE-1 is
to drop them.

### `make reproduce` (Foundry, the KelpDAO day 2026-04-18/19, every reaction through the real system contract)

Default parameters everywhere; FR-LAB starts from the persistence initialisation (no July warm-up). 100 depositor
requests per vault (19.0 tWETH of 50) follow a disclosed stand-in rule: the vault's pro-rata share of the mainnet
lenders' withdrawals on the three markets.

| Arm | First-try failures | Stuck minutes | Idle | Withdrawable | Runs executed / no-op |
|---|---|---|---|---|---|
| A: team Equalize (RR-AC) | 3 | 15 | 6.03% | 9.14% | 19 / 46 |
| C2: static floor (RR-AC) | 1 | 7 | 9.37% | 12.38% | 45 / 20 |
| B: Foresight, FR-LAB (RR-B) | 2 | 8 | 6.45% | 9.59% | 19 / 46 |
| D: CP\* + Aave rule, FR-BASE (RR-D) | 0 | 0 | 13.42% | 16.25% | 46 / 20 |

Pre-registered verdict rule: **B does not win** (rival D: 0 stuck minutes). **This outcome is structural, not
empirical.** With the default evidence floor (n/H ≥ 100, H = 12, three markets) FR-LAB's gate cannot open on a fresh
scoreboard before tick 412 (21:11 UTC; Aave hits 99% at tick 347 and the markets lock at 358 and 367;
`test_gate_defaultEvidenceFloor_firstOpensAtTick412`); here it first opened at tick 503 (23:13 UTC), so B ran the bot
plan through the crunch. D (FR-BASE, BASELINE) has **no gate** and publishes with PREPOSITION from tick 1. The arms are
also not alike: D held 13.42% idle against B's 6.45% (the pre-registered matched-idle tuning has not been done), and A
and C2 share one scheduler (RR-AC) while B and D each have their own. B's difference from A comes from scheduling
(2 pokes, RR-B serving one vault), not from the network. How the official run avoids this is an open pre-registration
decision (PREREG DECIDE-5). On chain, FR-LAB scored 3,213 labels: coverage 88.5%,
model/CP\* 0.68, model/FROZEN 0.69, model/LIN 1.00 (one tape, cold start, no CI: not comparable to the twin and not a
claim). Full table and every count: `reports/reproduce.json`; run it yourself with `make reproduce`.

## Cost

| Item | Measured |
|---|---|
| Tick, split in three hops (A, B ≤ 300k each; C only on publish ticks) | 291k + 288k (+ 81k), ≈ 0.078 (+ 0.018) REACT |
| Morpho event (reservoir step) / Aave update | 65–74k / 28k gas |
| ForecastAck + synchronous RR poke | 92k gas |
| Cold setForecast through the live Base proxy (8 ids) | 271,868 gas (limit 600k) |
| Rebalance with Foresight PREPOSITION through the proxy | 806,655 gas (team limit 3.0M) |
| FR-MAIN per day (estimate) | ≈ 97 REACT |
| Official lab run (estimate) | ≈ 160 lREACT; the July warm-up ≈ 420 lREACT |

Sizes: every artifact is under 24,576 bytes (largest: ForesightReactive 23,362 B). Full tables:
[`docs/architecture.md`](docs/architecture.md) section 8 and [`reports/phase1.md`](reports/phase1.md).

## Limits

- **Externality.** Foresight does not create liquidity: TRIM withholds supply from crunching markets and PREPOSITION
  takes capped liquidity, so part of a protected vault's exits is paid by other lenders. The meter reports the
  exogenous shortfall per arm.
- **No edge against CP\*** (above). B is TRIM-only and mostly runs the bot plan.
- **Most fast onsets are unforecastable at this horizon:** 633 of 701 bank onsets go from u < 0.95 to ≥ 0.99 within one
  RR min gap.
- **RR's own triggers often pre-empt the poke** (FR-LAB 2 pokes and 11 skipped, FR-BASE 3 and 38, every skip because RR
  had just run within its min gap), by design: FR never overrides RR's own schedule.
- **The lab is a replay.** Carve-out seeding, the run-demand rule, the interest true-up and the depositor stand-in are
  builder choices, switchable and bounded by the null-vault rehearsal (0.056 bp tracking on KelpDAO).

## Differences from the bot (Morpho's reallocation bot and the team's port)

| Bot / team port | Foresight | Why |
|---|---|---|
| Acts on current utilization | Acts on a forecast q90, gated by on-chain calibration | Exits fail when markets lock, after the fact |
| RR ignores Morpho Supply/Withdraw (D9) | FR watches the *mainnet* Supply/Withdraw stream with a self-influence guard and pokes RR when its forecast moves | A supply run is otherwise seen only at the heartbeat |
| Equalize may move L's funds into hot markets | TRIM never cuts allocations into L and withholds the bot's allocations into markets forecast to lock | Withdrawals come only from idle + L |
| — | Everything else is the team's: snapshot, `_shape`, cooldown, maxMove, reserve, headroom, execution, retries | Zero lines changed |

## Build, reproduce, deploy

```bash
git submodule update --init --recursive
npm ci
forge build                 # Foundry 1.x, solc 0.8.29+ (0.8.35 resolved), cancun, via_ir
forge test                  # every package; e2e on reactive-test-lib (omni)
npx vitest run              # the bit-exact TypeScript twin, generator and tape tools
make reproduce              # the four-arm KelpDAO experiment; writes reports/reproduce.json
script/verify_team_bytecode.sh
```

Deployment, funding, monitoring and runbooks: [`docs/operations.md`](docs/operations.md). Design:
[`docs/architecture.md`](docs/architecture.md). Spec: [`docs/spec.md`](docs/spec.md). Phase 1 report:
[`reports/phase1.md`](reports/phase1.md).

License: MIT ([`LICENSE`](LICENSE)). The team's code is MIT by SPDX header and is used from its pinned submodule,
unmodified; reactive-lib-omni is UNLICENSED and not vendored; Vault V2 and Morpho Blue cores are GPL and test-only.
