# Operations

How to reproduce, deploy, fund, size, monitor and operate Foresight. The design is in
[`architecture.md`](architecture.md); section numbers below refer to it unless they say "spec" ([`spec.md`](spec.md)).
The team's own operations guide for RR and the allocator is `lib/morpho-vault-v2-reallocation/docs/operations.md`;
everything there applies unchanged to RR-AC/B/D and allocators AC/B/D.

**Keys.** No script reads, stores or prints a key. Every `forge script` below takes the signer from the command
line (`--account <keystore>`, `--ledger`, or `--private-key $PK` from your shell), and every address a later step needs
is read from `reports/deployments/<profile>-<side>.json`, written by the step before. Section 1 lists public chain
constants only; our own deployments so far are in `reports/deployments/` (the Mini's Base Sepolia side and the S0.2
spike).

> **v1.2 (2026-12-03).** Section 0 is the v1.2 on-chain sequence (build plan §4, spec v1.2 §9). Sections 1–9 are the
> v1.1 runbook, kept for its addresses, monitoring, runbooks and the scripts that v1.2 reuses; where a v1.1 value
> differs from section 0 (FR-MAIN's daily cost, the Mini's window, the on-chain July warm-up, which v1.2 drops), section
> 0 wins. Exact v1.2 commands are marked **TODO (P5)** until P5's deployment report gives them; nothing here has been
> run unless its status says so.

## 0. v1.2 on-chain sequence (build plan §4; run by the operator)

**Status, 2026-12-03.** Done: the Mini's Base Sepolia side (`reports/deployments/mini-base.json`; rehearsal cost
0.0254 ETH). Running: O1, the S0.2 nested poke (5 of 5 poked loops passing after 6 pings, one ping skipped by the
team RR's min-gap gate; `reports/deployments/spike-s02.json`, `npx tsx ops/loops.ts`). Not run yet: O2, O3, O4, O5,
O6. The submission closes 2026-12-05 20:00 UTC.

### 0.1 Order

```mermaid
flowchart LR
  O0["O0 readiness: keys, balances"] --> O2["O2 TickContinue spike (Lasna)"]
  O1["O1 S0.2 nested poke (running)"] --> O4
  O2 --> O3["O3 PreRegistry commits (after F1)"]
  O3 --> O4["O4 Mini: Lasna → Base Sepolia"]
  O3 --> O5["O5 FR-MAIN: Reactive mainnet → Base"]
  O2 --> O4 & O5
  O4 & O5 --> SUB["submission"]
  SUB -.-> O6["O6 official lab (after the submission, if funded)"]
```

O2 comes first and must report before integration closes and before any v1.2 deployment (O3–O5). F1 (the PREREG
frozen, build plan §3) comes before O3. O4 and O5 are independent of each other once O3's matching commits are mined.

### 0.2 Readiness (O0): balances, with buffers

| Chain | Need | Breakdown |
|---|---|---|
| Lasna (lREACT) | **≥ 45** | Mini 35 (FR-LAB ≈ 18–23 + RRs ≈ 1–2 with `watchMarkets: []` + buffer); O1 remainder < 1 (0.52 net measured on the rehearsal); O2 < 1; O3 commits < 1; deploy gas ≈ 5 |
| Base Sepolia (ETH) | **≥ 0.15** after the Mini base deployment | Mini run ≈ 0.05 (budget 0.1); O1 < 0.01; buffer. Mini base already spent ≈ 0.025 |
| Reactive mainnet (REACT) | **119 × days live + 10** | FR-MAIN ≈ 119 REACT/day (spec v1.2 §9.3) |
| Base mainnet (ETH) | **≥ 0.02** | store-main deposit 0.01 + deploy gas |

FR-MAIN's days live are set by the judging window, which the user has not confirmed; until then no row is the plan:

| FR-MAIN days live | REACT (incl. +10 for deploy and buffer) | What it buys |
|---|---|---|
| 2 (to submission) | ≈ 250 | the track rule (the AI runs live); no forward verdict |
| 3 | ≈ 370 | about one day of judging |
| 7 | ≈ 845 | PREREG C1's MAIN-FORWARD look (7 × 24 h after `lockConfig`); with fewer days MAIN-FORWARD is "not reached" |
| 14 | ≈ 1,680 | a two-week judging window |

Keys stay in a keystore, never on the command line. Faucets give about 0.1 Sepolia ETH a day; the REACT price and how
to acquire it are unverified. If lREACT is short, O4 waits; if REACT is short, O5 waits; neither replaces the other.

### 0.3 Budgets (spec v1.2 §9.3, §9.4; 100 gwei × (gas + 100k) per reaction)

| Item | Fee |
|---|---|
| Lab tick in three hops, no publish (≈ 988k gas-equivalent) | ≈ 0.099 lREACT; ≈ 0.103 with a publish |
| FR-MAIN tick on Cron100 (≈ 961k) | ≈ 0.096 REACT |
| FR-BASE / FR-E tick (one hop) | ≈ 0.033 / 0.032 |
| Morpho event / Aave update / ack + poke | ≈ 0.017 / 0.013 / 0.020 |
| FR-MAIN per day | ≈ 0.096 × 1,067 ticks ≈ 103 + events (≈ 300 Morpho × 0.017 + 874 Aave × 0.013 ≈ 16) ≈ **119 REACT** |
| A rule-only mainnet instance per day (comparison only, D40) | ≈ 51 REACT |

Phase B's measured hops (spec v1.2 §9.1, before D43) give a lab tick of ≈ 960k and an FR-MAIN tick of ≈ 956k, within
the estimates' rounding; the quoted 119 and 51 stay until FR-MAIN's burn is measured.

| Step | Estimate |
|---|---|
| O1 S0.2 nested poke (10 pings) | 0.52 lREACT net after teardown (fork rehearsal); < 0.01 Base Sepolia ETH |
| O2 TickContinue spike | < 1 lREACT |
| O3 PreRegistry and commits on Lasna | < 1 lREACT |
| O4 Mini (121 ticks; FR-LAB, RR-A, RR-B) | FR-LAB ≈ 12 (ticks) + 5–10 (events) + ≈ 1 (acks, pokes); RRs ≈ 1–2; **fund 35 lREACT**; ≈ 0.05 Base Sepolia ETH (budget 0.1) |
| `make demo` | 0 (Foundry) |
| O5 FR-MAIN | ≈ 119 REACT/day; 7 days ≈ 840 REACT; store-main 0.01 ETH on Base |
| O6 official lab (after the submission) | ≈ 190 lREACT; ≈ 4B gas on Base Sepolia |
| Removed in v1.2: the on-chain July warm-up | saves ≈ 420 lREACT (the warm start is computed in Foundry, spec v1.2 D10) |

### 0.4 Steps

**O2, TickContinue with a data word (first on-chain step; Lasna).** Prerequisites: none (independent of the v1.2
code); the probe is written and rehearsed. What: `script/00_SpikeTickContinue.s.sol`, a probe RC self-subscribed to
`TickContinue(uint64,uint8,uint256)` that emits it with a data word from a Cron-triggered `react()`, checks the word on
receipt and burns about hop C's and hop A's gas (≈ 180k and ≈ 290k). Pass: 20 of 20 deliveries with the word intact
and no out-of-gas at either size. Fail on the data word only: P1 switches the seam to `yPending` (spec v1.2 §7.1,
§7.11). Fail on delivery or gas: stop split mode and escalate (pitch App. C lists the claims that drop). Commands: the
v1.1 form is in section 8 ("O2"); v1.2 command: **TODO (P5)**.

**O1, S0.2 nested poke (running).** Prerequisite: the Mini's base side (done). What:
`script/00_SpikeNestedPoke.s.sol` phases ping-deploy → lasna → sender → 10 × ping → restore (section 8); `ops/loops.ts`
tracks each loop read-only. Pass: 10 of 10 `RebalanceProcessed` with the spike RR's request ids. Fail: the keeper flag
for B in the Mini (`setKeeper(store, true)`, `F_KEEPER`).

**O3, PreRegistry commits (Lasna).** Prerequisites: F1 done; O2 passed; `make warmstart` and `make mini-state` done.
What: deploy PreRegistry on Lasna if not yet; commit the PREREG sha256, CONFIG (tier and model+ens hashes), MODEL
(`modelHash`), STATE (FR-LAB TAPE-TEST, FR-BASE, FR-E and the Mini DEMO state hashes), TAPE (the KelpDAO hash and the
Mini window's schedule hash), and the addresses after O4/O5. Pass: each `Committed` is mined before the matching
`lockConfig` and before the tape opens. Command (`Commit.s.sol`): **TODO (P5)**.

**O4, the Mini (Lasna → Base Sepolia; on-chain replay, no claims).** Prerequisites: O1 and O2 passed; O3's Mini
commits mined; `make mini`'s rehearsal shows the counts and the scan. What: `Mini.s.sol` PHASE=lasna → wire-base →
wire-lasna (the base side is deployed; the RRs use the team's shipped `watchMarkets: []`); on FR-LAB `setKind(2)`,
`initState(mini-state)`, `lockConfig`; `probe.schedule` and `seal`; then `tape/driver.ts --speed 1` over KelpDAO ticks
250–370 (17:35–20:16 UTC, ≈ 2 h 41 min). Pass: at least one full loop (`TierChanged`/publish → `ForecastAck` →
`RRPoked` → `RebalanceProcessed`) with hashes, and FR-LAB's decoded-event trace (chain metadata excluded) equal to
`make mini`'s, or every difference explained by delivery timing. Abort: no `Committed`/`Scored`/`TrainStep` within 20
ticks, or any `ReactFailed`: `setPaused(true)` to stop the burn, diagnose, report. If the gate is closed at 347, run on
and report it as it is (DEMO, no claim). Commands: the v1.1 Mini (a different window) is in section 7; v1.2 commands:
**TODO (P5)**.

**O5, FR-MAIN (Reactive mainnet → Base; Live, a shadow that steers no vault).** Prerequisites: O2 passed; O3's MODEL
commit mined; REACT in hand for the chosen days. What: `DeployMainnet.s.sol` PHASE=base (store-main + 0.01 ETH) →
reactive (libraries and FR-MAIN, funded) → source → init (`initState` with the committed model and the b0 mirrors; its
`stateHash` committed on Lasna first) → `lockConfig`. The first hour is the S0.3 probe (spec v1.2 D22): Morpho and Aave
event counts, three hops per Cron100 tick, publish → ack latency, debt 0, the mirror equal to an `eth_call` at a
checked block. Pass after 1 h: ticks with hops A, B and C, `TrainStep` with a changing `weightsHash`, `debt = 0`, drift
0; then continuous. The `/live` page shows the MAIN-FORWARD verdict date (lock + 7 days). Abort on debt,
`ReactFailed` or routing gaps: `setPaused(true)`, fix, and redeploy as a new instance with a new commitment (never
edit the record). Commands: the v1.1 phases are in section 9; v1.2 commands, including `lockConfig` and the probe's
checks: **TODO (P5)**.

**O6, the official lab (after the submission, if funded).** ≈ 190 lREACT. `DeployBaseLab` / `DeployLasna` / `Wire`
(arms A, C2, D, B), `initState` (TAPE-TEST, July coverage carried), `lockConfig`, KelpDAO at 1× (24 h). Pass: the
trace equals the Foundry run's (PREREG §0). Commands: section 3 (v1.1 form); v1.2 changes: **TODO (P5)**.

### 0.5 Never

- A second FR-MAIN version before the deadline (spec v1.2 D20).
- An on-chain July warm-up (spec v1.2 D10).
- Any admin event after `lockConfig` inside an official window.
- Any `rrCall` on RR-B inside a window, except to stop a fault (reported).

## 1. Addresses (public constants, read 2026-12-02)

| Network | Chain id | Role | Address |
|---|---|---|---|
| Reactive Lasna | 5318007 | System contract (fund RCs here) | `0x8888888888888888888888888888888888888888` |
| Reactive Lasna | 5318007 | Cron emitter | `0x0000000000000000000000000000000000fffFfF` |
| Base Sepolia | 84532 | Callback proxy | `0x476F44b11F5C942c58f4c8E3d0300E5710743585` |
| Base Sepolia | 84532 | Morpho Blue | `0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb` |
| Base Sepolia | 84532 | AdaptiveCurveIrm (the adapter enforces it) | `0x46415998764C29aB2a25CbeA6254146D50D22687` |
| Base Sepolia | 84532 | VaultV2Factory / MorphoMarketV1AdapterV2Factory | `0xE3a2CEbca662d99D0F279aF13a6bb8c9825D2ea0` / `0xa24674Cc2c603FBA8AE6b442E3dB05f3dDaAa3D5` |
| Reactive mainnet | 1597 | System contract | `0x8888888888888888888888888888888888888888` |
| Base | 8453 | Callback proxy (extraGas 80k) | `0xCc780DdE33f56f55dE778D42c930959374a4a068` |
| Ethereum | 1 | Morpho Blue / Aave v3 Pool / WETH | `0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb` / `0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2` / `0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2` |
| Ethereum | 1 | Tape markets M1 / M2 / L | `0xb8fc70e8…a85e` / `0x37e7484d…2ba7` / `0xd0e50cda…9ec5d` (full ids in `deploy/mainnet.json`) |

Callback proxies and fee parameters can change: read them again (Reactive MCP `get_network_info`, or
https://dev.reactive.network) and update `deploy/*.json` before deploying.

## 2. Reproduce locally (no keys, no network)

```bash
git submodule update --init --recursive        # the team repo at bf6f162 and its own libs
npm ci                                          # TypeScript: viem, tsx, vitest (twin, gen, tape)
forge build                                     # every package (default profile)
make reproduce                                  # the four-arm KelpDAO day (or the fixture without tape/raw/kelpdao)
make test                                       # forge test + vitest
script/verify_team_bytecode.sh                  # our build of the team's code == its standalone build
```

`make reproduce` runs `script/reproduce/prepare_tape.ts` (window, depositor schedule, the unchanged encoder,
Foundry-sized chunks) into `reports/tmp/reproduce-kelpdao/`, then `test/integration/Reproduce.t.sol` with
`REPRODUCE_TAPE` set and a raised gas limit (the reactive-test-lib engine stores every log it routes; the full day uses
about 13.1B Foundry gas, 45 s). Results: `reports/reproduce.json` and the printed table. `REPRODUCE_WINDOW=crunch`
replays only the 6 hours around the first lock; `REPRODUCE_MAX_ITEMS=n` stops early.

## 3. Deployment order (the lab)

The allocator and the RR each need the other's address; the allocator's reactive sender is a storage variable, so the
Base contracts go first, as in the spec runbook, and `Wire` sets the senders. Wire Lasna only after the Base phase
of `Wire`: an RR wired to a vault whose allocator does not accept it yet would see its first run answered `Failed`
and back the vault off.

```mermaid
sequenceDiagram
  autonumber
  participant Op as Operator
  participant B as Base Sepolia
  participant L as Lasna
  Op->>B: DeployBaseLab: mocks, 12 clone markets, driver, probe, meter, vaults + adapters (canonical factories),<br/>Equalize, ForesightStrategy, ForecastStore, allocators AC/B/D; vault wiring (runbook step 2)
  Op->>L: DeployLasna: PreRegistry, RR-AC/B/D (Cron1000), FR-LAB, FR-BASE (+ libraries), funded
  Op->>B: Wire PHASE=base: setReactiveSender x3, configureVault B/D (FORECAST), store.setSource x2
  Op->>L: Wire PHASE=lasna: RR setAllocator/addVault/watchMarket; RR-AC -> RevivableLock;<br/>RR-B -> FR-LAB, RR-D -> FR-BASE (acceptRrOwnership); FR slots, clock, store, Aave, split
  Op->>L: PreRegistry commits: seed block (once), tape hashes + tape schedule hashes, PREREG, config hash, weights hash, addresses
  Op->>L: FR-LAB / FR-BASE lockConfig() (tier and model parameters, weights frozen)
  Op->>B: allocator ownership + curatorship to a separate key or multisig, vault timelock > 0
  Op->>B: probe.schedule + seal (schedule hash committed), TapeDriver.setExpectedSchedule, openTape, tape/driver.ts --speed 1
```

```bash
export BASE_SEPOLIA_RPC=https://sepolia.base.org LASNA_RPC=https://lasna-rpc.rnk.dev
# 1. Base Sepolia (runbook steps 1-3)
PROFILE=lab forge script script/DeployBaseLab.s.sol --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
# 2. Lasna (runbook step 4: contracts)
PROFILE=lab forge script script/DeployLasna.s.sol --rpc-url $LASNA_RPC --account deployer --broadcast
# 3. Wire, Base side, then Lasna side (runbook step 4: wiring)
PROFILE=lab PHASE=base  forge script script/Wire.s.sol --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
PROFILE=lab PHASE=lasna forge script script/Wire.s.sol --rpc-url $LASNA_RPC --account deployer --broadcast
# 4. Prove "unmodified" against the chain
RPC_URL=$BASE_SEPOLIA_RPC DEPLOYMENT=reports/deployments/lab-base.json  script/verify_team_bytecode.sh
RPC_URL=$LASNA_RPC        DEPLOYMENT=reports/deployments/lab-lasna.json script/verify_team_bytecode.sh
```

**Vault wiring** (runbook step 2, `script/lib/LabDeploy.sol` `_wireVault`), per vault:
1. `allocator.registerVault(vault, adapter, Equalize settings)` and `addMarket` x3, **before** the pass-throughs;
2. with timelock 0, the curator's `addAdapter(adapter)` and `setIsAllocator(allocator, true)` (submit, then execute);
3. `increaseAbsoluteCap(max)` and `increaseRelativeCap(1e18)` on the adapter id, both collateral ids and the three
   market ids, **before any deposit**; then `setForceDeallocatePenalty(adapter, 2%)`: with VaultV2's default of 0,
   anyone holding no share could `forceDeallocate` any arm's funds into idle (review 2026-12; `test/lab/LockDown.t.sol`);
4. the pass-throughs `allocator.setLiquidityAdapterAndData(vault, adapter, L)` and `setMaxRate`;
5. the probe deposits 50 tWETH; the operator, as a temporary allocator, sets the common starting split (M1 40%,
   M2 20%, L 40%) and removes its own role;
6. `configureVault` with the arm's settings (C2 here; B and D in `Wire`, once FR-LAB and FR-BASE exist).

Re-running a step is not idempotent (new contracts): deploy once, keep the deployment files. A rehearsal stack uses
another `PROFILE` (copy `deploy/lab.json` to `deploy/rehearsal.json`).

**Rehearse first, on anvil forks, with no key** (spec 10: "rehearsed on an anvil fork"). Two local forks of the real
chains, an impersonated operator funded only on the forks, and the same four commands with `--unlocked`;
`DEPLOY_OUT_DIR` keeps the rehearsal's deployment files apart from real ones:

```bash
anvil --fork-url $BASE_SEPOLIA_RPC --port 18545 --silent &
anvil --fork-url $LASNA_RPC --port 18546 --silent &
OP=0x000000000000000000000000000000000000bEEF
for p in 18545 18546; do
  cast rpc anvil_setBalance $OP 0x3635C9ADC5DEA00000 --rpc-url http://127.0.0.1:$p
  cast rpc anvil_impersonateAccount $OP --rpc-url http://127.0.0.1:$p
done
export DEPLOY_OUT_DIR=reports/tmp/rehearsal/ PROFILE=lab
forge script script/DeployBaseLab.s.sol --rpc-url http://127.0.0.1:18545 --broadcast --unlocked --sender $OP
forge script script/DeployLasna.s.sol   --rpc-url http://127.0.0.1:18546 --broadcast --unlocked --sender $OP
PHASE=base  forge script script/Wire.s.sol --rpc-url http://127.0.0.1:18545 --broadcast --unlocked --sender $OP
PHASE=lasna forge script script/Wire.s.sol --rpc-url http://127.0.0.1:18546 --broadcast --unlocked --sender $OP
DEPLOYMENT=reports/tmp/rehearsal/lab-base.json  forge script script/VerifyTeamBytecode.s.sol --rpc-url http://127.0.0.1:18545
DEPLOYMENT=reports/tmp/rehearsal/lab-lasna.json forge script script/VerifyTeamBytecode.s.sol --rpc-url http://127.0.0.1:18546
rm -rf broadcast/*/84532 broadcast/*/5318007   # forge records fork runs under the real chain ids: never commit them
```

The rehearsal of 2026-12-02 is in [`reports/phase1.md`](../reports/phase1.md) section 8.

## 4. Funding and sizing

| Contract | Pays for | Token | How | Amount (lab) |
|---|---|---|---|---|
| FR-LAB, FR-BASE | every reaction: ticks (3 hops), Morpho and Aave events, acks | lREACT | constructor value, or `cast send 0x8888…8888 "depositTo(address)" <fr> --value <x>` | 50 each (`deploy/lab.json`); top up per section 5 |
| RR-AC, RR-B, RR-D | vault flows, watched clone events, acks, Cron1000 | lREACT | the same | 15 each: headroom against zero-asset `Withdraw` spam (≈ 0.011 lREACT per event at 100 gwei; anyone can emit it), watched by `ops/health.ts` |
| ForecastStore | every delivered setForecast (including Stale and Malformed) | ETH (Base Sepolia) | `cast send <proxy> "depositTo(address)" <store> --value 0.02ether` | 0.02 ETH (spec 5.6) |
| Allocators AC, B, D | every delivered rebalance | ETH (Base Sepolia) | proxy `depositTo` | 0.05 ETH each |
| FR-MAIN | as FR-LAB, on Cron100 | REACT | system contract `depositTo` | ≈ 97 REACT/day in v1.1 (architecture 8.3); v1.2 ≈ 119 (section 0.3) |
| ForecastStore-main | FR-MAIN's publishes | ETH (Base) | proxy `depositTo` | 0.01 ETH |

**lREACT budget** (spec 10, re-estimated from measured gas at 100 gwei): KelpDAO official run ≈ 99 (FR-LAB) + 52
(FR-BASE) + 10 (RRs); July warm-up on chain ≈ 5,400 ticks × 0.078 ≈ 420 for FR-LAB alone (the spec's 330 assumed a
one-hop tick); rehearsal as the official run. Ask the Reactive team for the grant before Phase 3.

| Parameter | Value | Where | Sizing |
|---|---|---|---|
| FR publish gas | 600,000 | `setStore` | A cold 8-id publish needs ≈ 330k at the live proxy; 600k leaves room for BaseTime and totals |
| FR timeout | 20 Lasna blocks / 40 mainnet | `setStore` | Above Base Sepolia delivery latency; a too-short timeout resends a publish that landed (its late ack is Stale, harmless) |
| TTL | min(900 s, 8 measured ticks) | FR, store `maxTtl` | Bounds how long a forecast acts without a fresh publish |
| RR min gap / ack timeout / heartbeat | 665 / 1,847 / 15,956 Lasna blocks | `Wire` | The team defaults in seconds (720 s ≥ cooldown 600 s; 33 min; 4.8 h) |
| RR callback gas | 3,000,000 | `Wire` | A PREPOSITION run measured 806,655 through the proxy |
| Strategy B, D | floor 1500, maxExtra 3000, outflowCap 2000, liqSafety 500 | `deploy/lab.json` | spec 5.5 |
| C2 static floor | 1100 | `deploy/lab.json` | research's rough idle match; re-tune in the bench (spec 7.2) and commit before the run |

## 5. Monitoring

`ops/health.ts` (every 5 minutes; read-only) checks the lREACT balance, the system-contract debt and the burn rate of
FR-LAB, FR-BASE, RR-AC, RR-B and RR-D, and exits non-zero on DEBT, LOW_BALANCE, BURN_SPIKE (an RR above 0.1 lREACT per
minute, about 9 zero-asset `Withdraw` events a minute) or LOW_RUNWAY (under 2 h for an RR):
`npx tsx ops/health.ts --rpc $LASNA_RPC --deploy reports/deployments/lab-lasna.json`. The dashboard (not built yet)
reads the rest; every value is an `eth_call` or a log.

| Signal | Source | Meaning / alert |
|---|---|---|
| `PublishRequested` / `AckReceived(epoch, status, landedAtMs, latencyBlocks)` | FR | The publish loop. Alert on 2+ `PublishTimedOut` in a row, any `PublishStalled` |
| `RRPoked` / `RRPokeSkipped(reason)` | FR | Whether forecasts reach the vault; reasons 4 IN_FLIGHT, 5 FAILURES, 6 ATTEMPTS, 7 MIN_GAP, 8 POKE_FAILED |
| `TierChanged(from, to, reason, ratio, coverage, eMin)` | FR | Alert on flapping (more than 2 changes in 64 labels) |
| `MirrorDrift`, `IntegrityStrike`, `ReorgSuspected`, `LabelDropped` | FR | Integrity; any strike closes the gate 32 ticks |
| `ReactFailed(route, reason)` | FR | Must never fire; investigate at once |
| `TierParamsSet`, `ModelParamsSet`, `StateInitialized`, `ConfigLocked`, `PublishReset` | FR | Admin actions; after the PREREG commit only `ConfigLocked` is expected, and nothing at all inside the official window |
| `TapeClosed(hashMatches)`, `TapeAttested(scheduleMatches)` | TapeDriver | Both must be true: the logs, and the truth and timing, are the committed ones |
| `ForecastAck(rc, epoch, status, …)` | store | Stored 0, Cleared 1, Stale 2, Clamped 3, Malformed 4 |
| `RebalanceProcessed(vault, id, status, moved, reason)` | allocators | Every run; Failed carries the revert reason |
| `RequestTimedOut`, `RetriesExhausted` | RRs | The team's own retry path |
| `debt(address)` on 0x8888 (Lasna/mainnet) and on the proxy (Base) | system, proxy | Any debt stops reactions or callbacks |
| `get_rc_health`, `list_subscriptions`, `trace_reactive_tx` | Reactive MCP | Subscriptions active, reserves, the path of one log |
| `strategy.explainVault(allocator, vault)` | Base, view | Bot plan, Foresight plan, outcome, why |

## 6. Runbooks

- **An RC is in debt (FR, RR-B, RR-D).** Fund it (`depositTo` on the system contract), then `coverDebt()` (anyone; FR
  and RR expose it). The system contract re-activates its subscriptions on settlement. Meanwhile the store's last
  forecast expires and the vault runs the bot plan (`test_debt_frBaseInDebt_…`).
- **RR-AC is in debt (control arms).** `RevivableLock.revive{value: x}()`, from anyone: pause then resume with the
  value, which settles the debt and restores every subscription.
- **An RR burns fast (BURN_SPIKE): zero-asset `Withdraw` spam.** Confirm on Base Sepolia (`Withdraw` events of 0
  assets from non-lab senders on that vault). Top the RR up before it reaches debt (`depositTo`); if it is already in
  debt, the debt runbooks above, then for RR-B/RR-D `fr.rrCall(abi.encodeCall(resume, ()), value)` if it was paused.
  Nothing on chain can stop the events themselves; record the window in the run's report.
- **The publish loop is stalled (`PublishStalled`, timeouts climbing).** Find the cause first (store or allocator in
  debt to the proxy, a revoked source, the proxy down). The loop keeps resending every 2^3 ticks by itself and the
  ticks keep training and scoring (the count saturates at 255); once the cause is fixed, `fr.resetPublish()` (owner)
  clears the count and the backoff so the next tick resends at once.
- **The store or an allocator is in debt to the proxy.** `cast send <proxy> "depositTo(address)" <contract>
  --value <x>`; the proxy refuses callbacks (`InDebt`) until then, and FR's resend carries the publish across
  (`test_debt_storeInDebtToTheProxy_…`).
- **Drift on mainnet (FR-MAIN).** Read the three markets' `market(id)` at the latest block, compare with
  `slotState(i)`, then `resyncMirror(i, tsa, tba)` (owner); it emits `MirrorDrift` with both values. In the lab the
  next TapeTick resyncs by itself.
- **Stop a source now.** Store owner: `setSource(fr, false, [])`. Every strategy reading it returns the bot plan from
  the next run (revocation reads as expired and closed). Then `pause()` the FR (owner) to stop its reactions and cost.
- **Stop a vault now.** As in the team runbook: a sentinel or the curator calls `allocator.setPaused(vault, true)`.
- **Hand an RR back.** `fr.rrCall(abi.encodeCall(transferOwnership, (newOwner)), 0)`, then `acceptOwnership` from the
  new owner; FR's later pokes report `POKE_FAILED`, never revert.
- **Tape change.** Owner: `setClock(CLOCK_TAPE, 84532, driver, newTapeId)` and `resetSlots()`; weights, θ and scores
  are kept. The gap marker is cleared and a running integrity hold keeps only its remainder, from the next tape's first
  tick. Then `setExpectedSchedule(<encoded.meta.json scheduleHash>)` and `openTape` on Base Sepolia (`tape/driver.ts
  --open` does both).
- **End of warm-up.** `freezeTwin()`: FROZEN = the head, θ_F = θ_model per market, every unmatured commitment dropped
  (RESET). Then `lockConfig()` once the configuration hash is committed.
- **Replay a tape at 1×.** `npx tsx tape/encode_frames.ts tape/raw/kelpdao --out <dir> --pace 1`, then
  `npx tsx tape/driver.ts --rpc $BASE_SEPOLIA_RPC --driver <TapeDriver> --tape <dir>/encoded.hex --speed 1 --open
  --close --rebase-after 60` with `TAPE_DRIVER_PK` in the environment (never on the command line). Rerun the same
  command after any interruption: it resumes from the chain's `nextSeq`/`nextTickNo`.

## 7. Mini profile (v1.1: the onset slice; v1.2's Mini replays ticks 250–370, section 0.4)

One FR (FR-LAB), two vaults (A: team Equalize via RR-A; B: ForesightStrategy via RR-B owned by FR-LAB), the KelpDAO
onset slice (the first lock − 60 min to + 15 min, about 19:00–20:15 UTC: 56 ticks of 80 s, 561 frames). `deploy/mini.json` (arms = 5) funds FR-LAB with 15 lREACT and
each RR with 3, 21 lREACT in all. On Base Sepolia, `PHASE=base` prepays 0.025 ETH of callback credit through the
proxy (store 0.005, allocators A and B 0.01 each; not withdrawable, top up with
`cast send 0x476F44b11F5C942c58f4c8E3d0300E5710743585 "depositTo(address)" <contract> --value <x>`), plus about 0.0003 ETH
of gas (rehearsed on a fork, 2026-12-02). Expected burn at the measured gas: FR-LAB 56 split ticks × 0.078 ≈ 4.4, plus about
0.017 per routed Morpho event (a few hundred in the slice) and its publishes, ≈ 10 lREACT; each RR about 1.

```bash
PHASE=base       forge script script/Mini.s.sol --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
PHASE=lasna      forge script script/Mini.s.sol --rpc-url $LASNA_RPC --account deployer --broadcast
PHASE=wire-base  forge script script/Mini.s.sol --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
PHASE=wire-lasna forge script script/Mini.s.sol --rpc-url $LASNA_RPC --account deployer --broadcast
npx tsx script/reproduce/prepare_tape.ts tape/raw/kelpdao --out reports/tmp/mini-tape --window onset
npx tsx tape/driver.ts --rpc $BASE_SEPOLIA_RPC --driver $(jq -r .driver reports/deployments/mini-base.json) \
  --tape reports/tmp/mini-tape/encoded.hex --speed 1 --open --close
```

Before `--open`, as the lab operator: `probe.schedule(times, assets)` from `reports/tmp/mini-tape/chunks/probe.hex`,
then `probe.seal()`. The same slice runs locally with
`REPRODUCE_WINDOW=onset REPRODUCE_DIR=reports/tmp/reproduce-onset make reproduce`.

## 8. Spikes (v1.1 text: S0.2 has since run, and O2 is v1.2's first step; section 0)

**S0.2, nested poke** (`script/00_SpikeNestedPoke.s.sol`). Uses any team allocator and a vault it registered (the
Mini profile's allocator B and vault B). The file holds three contracts, so every `forge script` call needs
`--tc SpikeNestedPoke` (S0.3: `--tc SpikeMainnetPath`):

```bash
PHASE=ping-deploy forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
ALLOCATOR=<allocB> VAULT=<vaultB> PHASE=lasna \
  forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $LASNA_RPC --account deployer --broadcast
ALLOCATOR=<allocB> PHASE=sender forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
for i in $(seq 10); do
  PHASE=ping forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
  sleep 90   # > the spike's 60-block min gap on Lasna
done
cast logs --rpc-url $BASE_SEPOLIA_RPC --address <allocB> 'RebalanceProcessed(address,uint64,uint8,uint256,bytes)'
PHASE=teardown forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $LASNA_RPC --account deployer --broadcast
# only if allocator B already had an RR before the spike (otherwise Mini's wire-base sets RR-B as its sender):
ALLOCATOR=<allocB> PREVIOUS_SENDER=<RR-B> PHASE=restore \
  forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
```

Pass: 10 acks whose request ids are the spike RR's (`lastRequestId` base = its deployment block << 24). The
allocator accepts only its reactive sender as rvmId, so each accepted run proves rvmId = RR. Otherwise: the keeper
flag (`allocator.setKeeper(store, true)`, `store.setKeeperTarget`, FR `F_KEEPER`).

**O2, TickContinue with a data word** (`script/00_SpikeTickContinue.s.sol`, v1.2 build plan section 4). Lasna only;
needs no other deployment. A probe on Cron100 emits, per tick, two self-subscribed
`TickContinue(uint64,uint8,uint256)` logs (v1.2's topic0 `0x2bdc423a…`) whose data word is
`keccak256(probe, tick, hop)`; on receipt it checks the word and burns about hop C's gas (180k, hop 1) or hop A's
(290k, hop 2). Ten ticks (about 18 minutes) give 20 deliveries; after the last tick it tries to unsubscribe its own cron
from inside `react()` (`CronReleased(true|false)` records whether Lasna allows that).

```bash
PHASE=deploy forge script script/00_SpikeTickContinue.s.sol --tc SpikeTickContinue --rpc-url $LASNA_RPC --account deployer --broadcast
P=$(jq -r .probe reports/deployments/spike-o2.json)
cast call $P 'received()(uint64)' --rpc-url $LASNA_RPC; cast call $P 'bad()(uint64)' --rpc-url $LASNA_RPC
cast logs --rpc-url $LASNA_RPC --address $P 'Received(uint64,uint8,bool,uint256,uint256)'
PHASE=stop forge script script/00_SpikeTickContinue.s.sol --tc SpikeTickContinue --rpc-url $LASNA_RPC --account deployer --broadcast
```

Pass: `received` = 20, `bad` = 0, every `Received.burned` at least 180,000 (hop 1) or 290,000 (hop 2). Funding 1.5 lREACT;
about 0.9 is spent (20 continues and 10 cron reactions at 112 gwei); `stop` returns the rest less 0.05. Fail: stop;
v1.2's split mode is not deployable as specified (build plan: escalate; the fallback packs `yPacked` into storage).

**S0.3, mainnet path** (`script/00_SpikeMainnetPath.s.sol`, `deploy/mainnet.json`): `PHASE=reactive` (1597), then
`PHASE=base` (8453), then `PHASE=configure` (1597); measure for 24 h; `PHASE=stop`. Record event counts, REACT burn and
Cron100 → Base latency (`ProbeAck.landedAtMs` against the Reactive block time) in `docs/`.

## 9. Mainnet shadow (v1.1 phases; v1.2 adds `lockConfig` and the first-hour probe, section 0.4)

```bash
PHASE=base     forge script script/DeployMainnet.s.sol --rpc-url $BASE_RPC     --account deployer --broadcast
PHASE=reactive forge script script/DeployMainnet.s.sol --rpc-url https://mainnet-rpc.rnk.dev --account deployer --broadcast
PHASE=source   forge script script/DeployMainnet.s.sol --rpc-url $BASE_RPC     --account deployer --broadcast
PHASE=init     forge script script/DeployMainnet.s.sol --rpc-url https://mainnet-rpc.rnk.dev --account deployer --broadcast
```

`PHASE=init` reads `deploy/mainnet-init.json` (the twin's committed July weights, θ, and an archive read of the three
markets and Aave at block b0) and calls `initState(expectedHash, state)`, which reverts unless the hash matches.
Publish the b0 check (`eth_call` of `market(id)` at b0 against `slotState`) with the address list.
