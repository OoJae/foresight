# Operations

How to reproduce, deploy, fund, size, monitor and operate Foresight. The design is in
[`architecture.md`](architecture.md); section numbers below refer to it unless they say "spec" ([`spec.md`](spec.md)).
The team's own operations guide for RR and the allocator is `lib/morpho-vault-v2-reallocation/docs/operations.md`;
everything there applies unchanged to RR-AC/B/D and allocators AC/B/D.

**Keys.** No script reads, stores or prints a key. Every command below that sends a transaction signs with the
encrypted keystore account `deployer` (`--account deployer`, which asks for its password); no command here puts a key
on the command line or in the environment. Every address a later step needs is read from
`reports/deployments/<profile>-<side>.json`, written by the step before. Section 1 lists public chain constants only;
our own deployments so far are in `reports/deployments/` (the Mini on Base Sepolia and Lasna, which ran on
2026-12-03, the S0.2 spike and the O2 probe; both spikes are wound down).

**Commands.** Every command block is meant to be pasted into a shell as it is: the blocks hold no comments, and each
explanation is in the text around them. Run them from the repository root.

> **v1.2 (2026-12-03).** Section 0 is the v1.2 on-chain sequence (build plan §4, spec v1.2 §9), with its commands.
> Sections 1–9 are the v1.1 runbook, kept for its addresses, monitoring, runbooks and the scripts that v1.2 reuses;
> where a v1.1 value differs from section 0 (FR-MAIN's daily cost and commands, the Mini's window and funding, the
> on-chain July warm-up, which v1.2 drops), section 0 wins. Nothing here has been run unless its status says so.

## 0. v1.2 on-chain sequence (build plan §4; run by the operator)

**Status, 2026-12-04 (F1 at `eedcf1e`; step 5 at `0318e8b`; the spikes at `2f94bf3`; O3 and O4 at `c4ab0b3` and
`b23a4e6`, run on 2026-12-03).** Done:

- **F1, the pre-registration frozen** (`eedcf1e`): `docs/PREREG.v1.2.md`, its sha256 in `reports/prereg/v1.2.sha256`
  (code commit `e020a63`). Anything changed after it is a disclosed deviation.
- **Step 5, the KelpDAO runs in Foundry** (`0318e8b`; no key, no RPC; a REPLAY, not live): `make reproduce` (runs 1
  and 2: `reports/reproduce.json`, `reports/reproduce-run2.json`, `reports/reproduce/`), `make mini-state`
  (`reports/mini-state/`: FR-LAB's state at the end of tick 249, stateHash `0xdb813f7e…28d6`), `make mini`
  (`reports/mini/`: FR-LAB CALIBRATED at source ticks 347, 358 and 367, one loop with a poke, the scan lists 0 of 4
  runs, `frLabTraceHash` `0xa0246e73…fa78`) and `make demo` (`reports/demo/demo.json`). Scored against the frozen
  PREREG in `docs/research/RESULTS-v1.2.md`: the vault verdict "B wins" is false (B ties D), R-TAPE and R-PARITY
  missed, R-GATE was met.
- **The Mini's Base Sepolia side** (`reports/deployments/mini-base.json`; rehearsal cost 0.0254 ETH).
- **O1, the S0.2 nested poke: passed, then torn down.** Of 11 pings, 10 of 10 poked loops closed with a passing
  status (`NoOp` or `Cooldown`, the ack seen, 1–2 s from ping to callback), 1 ping was skipped by the test poker's
  own min-gap gate, and none failed (`reports/deployments/spike-s02.json`, `reports/s02-loops.json`,
  `npx tsx ops/loops.ts`). Teardown done: the spike RR is paused and owned by `deployer` again. O1's fail path (the
  keeper fallback, below) is therefore not needed for the Mini.
- **O2, the TickContinue spike: passed, then stopped** (Lasna, 2026-12-03; by Lasna block time: deployed 13:36:55, deliveries 13:38:13 to 13:54:49, the probe's own cron
  release 13:56:36, stopped 14:02:40 UTC). The probe
  `0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3` (`reports/deployments/spike-o2.json`; deployed in block 9,857,829 by
  `0xd939def5145f37124d76132a384405cdd76246018ca3c7f13ae5417768d312cf`) ran Cron100 ticks 1–10: `received` = 20,
  `bad` = 0 (the data word intact every time). The least gas burned was 183,113 for the hop-C-sized reaction (target
  180,000) and 293,357 for the hop-A-sized one (target 290,000), with about 832,578 gas available at the entry of each
  reaction; both deliveries of a tick landed in one Lasna block, two blocks after the tick's Cron100 log (Cron100 in
  block N00, the emitting reaction in N01, both deliveries in N02: 9,857,902 to 9,858,802, one tick every 100 blocks).
  The probe emitted both continuations from its cron reaction; a continuation emitted from a continuation's own reaction
  (hop B to hop C) first ran on chain in the Mini (O4, 2026-12-03: 113 `TrainStep` events, 0 of 551 reactions
  failed, no `LabelDropped` or `LearnLost`), and PREREG D-8 reports lost hops. Stopped by `0xd7c7f78511d1f34a9b3ee8ab265d9b28459a5f0fcbb91be4687960cab1a96ba0`: cron off,
  the rest of its funding returned less the 0.05 lREACT margin. Spec v1.2 D42's accepted risk is resolved: split
  mode's `TickContinue` seam with a data word works on Lasna, and the `yPending` fallback (spec v1.2 §7.1, §7.11) is
  not taken.

- **O3 and O4, the Mini on chain: run on 2026-12-03 (On-chain replay; a REPLAY of Ethereum mainnet, not live; no
  claims).** Lasna side (`PHASE=lasna`, 17:22 UTC; `reports/deployments/mini-lasna.json`): FR-LAB
  `0x968D886fB53D0c145C3e6512e793b0a4bb6B3471`, RR-A `0x0245AdbEbD66DB09224E3Ff0e815D269D76b6811` (owned by
  RevivableLock `0x992D9E64A05CE779C8856fBf9079Ac3AdB9190CF`), RR-B `0x5d0fC470DB288F6b997b2fa20A102000fa42e255` (owned
  by FR-LAB), PreRegistry `0x0357fc8eF0342FCfA149cFab04Fe954bCB7246E0`. O3's 12 commits (17:25 UTC, Lasna blocks
  9,870,370–9,870,392; the frozen PREREG's sha256 at index 0), then the wiring and FR-LAB's lock at block 9,870,744
  (17:31:59 UTC; `ConfigLocked` tierParams `0x10f84ab2…`, modelParams `0x7e691564…`), then addresses-mini's 2 commits
  (19:08 UTC; 14 entries in all). On chain the team's allocators, Equalize, RR-A and RR-B match the pin `bf6f162`,
  immutables masked (`script/verify_team_bytecode.sh`; record: `reports/team-bytecode-mini.json`). The probe's schedule
  was sealed at 19:10:20 UTC, and the tape ran from 19:13:09 to 21:54:42 UTC (122 ticks, 679 frames; `hashMatches` and
  `scheduleMatches` true). The reads:
  `reports/mini-onchain.json` (`npx tsx ops/mini_loops.ts`: 11 of 11 publish loops and 6 of 6 rebalance loops pass
  every check) and `reports/mini-replay/` (`make mini-replay`, a post-hoc Foundry replay of the recorded run). **O4's
  acceptance missed:** FR-LAB's trace on chain (949 events, `0x0c7a1cbe…fe85`) is not the rehearsal's (951 events,
  `0xa0246e73…fa78`), and FR-LAB's 3 pokes were all held back by RR-B's min gap, so no publish → poke → run loop
  exists on chain (`docs/research/RESULTS-v1.2.md` §10). Measured spend: FR-LAB 13.2065 lREACT, RR-A and RR-B 0.4125
  each to the run's end, the driver 0.003861 Base Sepolia ETH over 463 transactions.

Next: O5 (FR-MAIN, the mainnet shadow, ready to deploy; not live yet); then the Mini's fund recovery (section 0.4, after
O4). Not run yet: O5 (no FR-MAIN deployment exists) and O6. FR-LAB still holds about 16.79 lREACT and RR-B about 1.56,
recoverable; RR-A's balance burns on, by design (its lock can only revive it). The submission closes 2026-12-05 20:00
UTC.

### 0.1 Order

```mermaid
flowchart LR
  O0["O0 readiness: keys, balances"] --> O2["O2 TickContinue spike (Lasna): passed, stopped"]
  O1["O1 S0.2 nested poke: passed, torn down"] --> O4
  F1["F1 PREREG frozen: done"] --> S5["step 5 in Foundry: done"]
  S5 --> O3["O3 PreRegistry commits: done"]
  O2 --> O3
  O3 --> O4["O4 Mini: Lasna → Base Sepolia: ran; trace check missed"]
  O3 --> O5["O5 FR-MAIN: Reactive mainnet → Base: ready to deploy; not live yet"]
  O2 --> O4 & O5
  O4 & O5 --> SUB["submission"]
  SUB -.-> O6["O6 official lab (after the submission, if funded)"]
```

O2 came first and had to report before integration closed and before any v1.2 deployment (O3–O5); it has, and it
passed. O1 has passed too. F1 (the PREREG frozen, build plan §3; done at `eedcf1e`) comes before O3, and step 5's
Foundry runs (done at `0318e8b`) give O3 the Mini's STATE and TAPE values and O4 its acceptance hash
(`frLabTraceHash`). O4 and O5 are independent of each other once O3's matching commits are mined; O3 and O4 ran on
2026-12-03.

### 0.2 Readiness (O0): balances, with buffers

| Chain | Need | Breakdown |
|---|---|---|
| Lasna (lREACT) | **≥ 45** (O4: done) | Mini ≈ 38.1–38.6 (34 sent by `PHASE=lasna`: FR-LAB 30, RR-A 2, RR-B 2; plus the gas of lasna, o3 and wire-lasna, ≈ 40.8M gas at 100–112 gwei); buffer; plus about 1 per RR for each day RR-A and RR-B stay wired beyond about a day before the replay (below). O1 and O2 are done and need nothing more. O4 ran on 2026-12-03; FR-LAB spent 13.2065 of its 30 |
| Base Sepolia (ETH) | **≥ 0.15** after the Mini base deployment (O4: done) | Mini run ≈ 0.05 (budget 0.1); wire-base 0.55M gas ≈ 0.000003; buffer. Mini base already spent ≈ 0.025; O1 is done. The run spent 0.003861 (463 driver transactions) |
| Reactive mainnet (REACT) | **119 × days live + 10** | FR-MAIN ≈ 119 REACT/day (spec v1.2 §9.3); `PHASE=reactive` refuses less (0.4, O5) |
| Base mainnet (ETH) | **≥ 0.02** | store-main deposit 0.01 + deploy gas |

FR-MAIN's days live are set by the judging window, which the user has not confirmed; until then no row is the plan:

| FR-MAIN days live | REACT (incl. +10 for deploy and buffer) | What it buys |
|---|---|---|
| 2 (to submission) | ≈ 250 | the track rule (the AI runs live); no forward verdict |
| 3 | ≈ 370 | about one day of judging |
| 7 | ≈ 845 | PREREG C1's MAIN-FORWARD look (7 × 24 h after `lockConfig`); with fewer days MAIN-FORWARD is "not reached" |
| 14 | ≈ 1,680 | a two-week judging window |

**RR-A and RR-B burn while they wait.** From the moment it is wired, an idle team RR burns about 1.0 lREACT a day
(spec v1.2 §9.4 O4, P5's measured gas in `test/e2e/RRGas.t.sol`: about 80 Cron1000 reactions a day at ≈ 0.0117 each,
plus ≈ 0.0155 for each of its 5 heartbeat runs a day). Its Cron1000 reactions start earlier, at `PHASE=lasna`, because
the team's RR subscribes to its cron in its constructor, so from deployment to wiring it already burns about 0.9 a day.
The 2 lREACT each that `PHASE=lasna` sends (`deploy/mini.json`) therefore last about 2 days: run `PHASE=lasna` through
`PHASE=wire-lasna` at most about a day before the replay, or top RR-A and RR-B up (1 lREACT each per extra day). An RR
that runs dry can be blacklisted by the network until its `coverDebt` is paid (section 6). The top-up, with `RR_A` and
`RR_B` read from the Lasna deployment file (RR-A is the file's `rrAC`):

```bash
RR_A=$(jq -r .rrAC reports/deployments/mini-lasna.json)
RR_B=$(jq -r .rrB reports/deployments/mini-lasna.json)
cast send 0x8888888888888888888888888888888888888888 'depositTo(address)' $RR_A --value 1ether --rpc-url $LASNA_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
cast send 0x8888888888888888888888888888888888888888 'depositTo(address)' $RR_B --value 1ether --rpc-url $LASNA_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
```

Keys stay in the keystore, never on the command line. Faucets give about 0.1 Sepolia ETH a day; the REACT price and
how to acquire it are unverified. If lREACT is short, O4 waits; if REACT is short, O5 waits; neither replaces the
other.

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

| Step | Estimate (P5's fork rehearsals, 100–112 gwei on Lasna) |
|---|---|
| O1 S0.2 nested poke (10 pings) | Done (11 pings, torn down). Estimated 0.52 lREACT net after teardown (fork rehearsal); < 0.01 Base Sepolia ETH |
| O2 TickContinue spike | Done (stopped). 1.5 lREACT sent; ≈ 0.9 spent by the estimate; `stop` returned the rest less the 0.05 margin |
| O3 PreRegistry commits on Lasna | 1.23M gas (the PreRegistry itself is deployed by the Mini's `PHASE=lasna`) |
| O4 Mini (121 ticks; FR-LAB, RR-A, RR-B) | lasna 29.76M gas plus 34 lREACT of funding; wire-lasna 9.78M gas; ≈ 38.1–38.6 lREACT with O3; wire-base 0.55M gas on Base Sepolia; the run ≈ 0.05 Base Sepolia ETH (budget 0.1). The funding covers FR-LAB ≈ 12 (ticks) + 5–10 (events) + ≈ 1 (acks, pokes) and the RRs with `watchMarkets: []` (no Morpho reactions). The RRs, measured (P5, `test/e2e/RRGas.t.sol`, spec v1.2 §9.4 O4): over the window each sees about 9 Cron1000 reactions, ≈ 0.105 lREACT; each depositor withdrawal that triggers a run adds ≈ 0.027 (the flow and its ack) and each run of vault B that FR-LAB pokes ≈ 0.012 (RR-B's ack); from wiring, about 1.0 lREACT a day each, so RR-A and RR-B are wired at most about a day before the replay or topped up (section 0.2) |
| `make demo` | 0 (Foundry) |
| The Mini's window, as rehearsed in Foundry (`make mini`, `0318e8b`; `reports/mini/mini.json`) | an estimate at the fees above, not a measurement: FR-LAB 13.522 lREACT (487 reactions), RR-A 0.312, RR-B 0.325, 14.159 in all over ticks 250–370. It counts the window's reactions only: not the deployment, the commits, the wiring or the RRs' burn while they wait, which the O4 row covers |
| The Mini on chain, measured (O4, 2026-12-03; `reports/mini-onchain.json`) | FR-LAB 30 → 16.7934716 lREACT from the lock to the run's end: 13.2065 for 485 reactions, no top-up, debt 0. RR-A and RR-B 2 → 1.5874502 each: 0.4125 each, their Cron1000 burn between the lock (17:31 UTC) and the tape's start (19:13 UTC) included. Base Sepolia: 0.003861 ETH for the 463 driver transactions (the deployer's balance drop equals their summed fees) |
| O5 FR-MAIN | base 1.35M gas plus the 0.01 ETH deposit; reactive 30.3M gas ≈ 3.03 REACT plus the funding (≈ 119 REACT/day; 7 days ≈ 840); source 0.14M gas; init 1.07M gas ≈ 0.11 REACT |
| O6 official lab (after the submission) | ≈ 190 lREACT; ≈ 4B gas on Base Sepolia |
| Removed in v1.2: the on-chain July warm-up | saves ≈ 420 lREACT (the warm start is computed in Foundry, spec v1.2 D10) |

### 0.4 Steps

**Environment and files.** Set the RPCs once per shell:

```bash
export LASNA_RPC=https://lasna-rpc.rnk.dev BASE_SEPOLIA_RPC=https://sepolia.base.org REACTIVE_RPC=https://mainnet-rpc.rnk.dev
```

O5 also needs `BASE_RPC` (a Base mainnet RPC URL) and `ETH_RPC` (an Ethereum mainnet RPC URL; an archive node if `B0`
is an old block): export them the same way.

**Gas flags for every Lasna and Reactive mainnet broadcast.** The Reactive RPCs refuse a transaction whose fee cap
(gas limit × max fee per gas) is above 1.0 of the native token (1 lREACT, 1 REACT). Forge's defaults (its gas estimate
× 1.3 and a max fee of about twice the base fee) put FR-LAB's deployment over that cap, so in O4 the first two
`PHASE=lasna` runs (17:10 and 17:18 UTC) were refused before anything was mined, and the third, with the flags below,
went through (17:22 UTC; 101 gwei paid). Every `forge script … --broadcast` against `$LASNA_RPC` or `$REACTIVE_RPC`
therefore carries `--with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115`, and every
transaction `cast` sends there `--gas-price 105gwei --priority-gas-price 1gwei`. Base and Base Sepolia need neither.

**The v1.2 finish of every FR instance** (spec v1.2 §5.2 step 4, §7.9; `script/lib/FRConfig.sol`): after every other
setter (slots, clock, store, Aave, flags, RR), `setKind(kind, true)` (a fresh board for that kind), then
`initState(stateHash, state)` from a hash-checked InitState file, then `lockConfig()`, last. In the lab (DeployLasna,
Wire, Mini) the Lasna wiring does this per instance. FR-MAIN does it in `PHASE=init`, all while FR-MAIN is still
paused, and `resume` comes last (O5).

**The InitState file** (written by `make warmstart`, `make mini-state` and DeployMainnet `PHASE=mirrors`; read by
`FRConfig.loadInit`): JSON with `instance`, `mode`, `stateHash`, `modelHash` and `initState`. `initState` is the hex
of `abi.encode(InitState)`, a static tuple, so `stateHash` = keccak256 of those bytes, the `expectedHash` that
`initState` checks on chain; `modelHash` = keccak256(abi.encode(w, f, v, theta, hedge, freezeBias)) (spec v1.2 D30).
Both hashes are checked before anything is sent. The files: `reports/warmstart/{fr-lab,fr-base,fr-e}.initstate.json`
(FR-LAB TAPE-TEST, FR-BASE, FR-E), `reports/mini-state/initstate.json` (the Mini's FR-LAB, DEMO) and
`reports/mainnet/fr-main.initstate.json` (FR-MAIN).

**Profiles.** `deploy/lab.json` (the full lab; `"slot1": "C2"` by default, or `"slot1": "E"` to put arm E, the
trigger-only FR-E with RR-E, allocator-E and vault E on the team's Equalize, in slot 1), `deploy/mini.json` (the
Mini: arms A and B, `"slot1": "C2"` unused) and `deploy/mainnet.json` (FR-MAIN). Every instance reads its parameters
from `deploy/fr-params.json`, so all get the same `TierParams`.

| Variable | Read by | What it does |
|---|---|---|
| `DEPLOY_CFG` | DeployBaseLab, DeployLasna, Wire, Mini, DeployMainnet | A profile file other than `deploy/<profile>.json` (`deploy/mainnet.json`): to rehearse a profile variant, copy it under `reports/tmp/` and point here |
| `DEPLOY_OUT_DIR` | every deployment script, Commit | Where deployment files are written and read (default `reports/deployments/`). A rehearsal uses `reports/tmp/<dir>/`; for the Mini, copy `reports/deployments/mini-base.json` there first |
| `FR_NO_INIT=true` | DeployLasna, Wire, Mini | Skips both `initState` and `lockConfig` (`setKind` still runs): for fork rehearsals before `make warmstart` or `make mini-state` has written its file |
| `FR_INIT_LAB`, `FR_INIT_BASE`, `FR_INIT_E` | DeployLasna, Wire, Mini | Another InitState file for FR-LAB, FR-BASE or FR-E (rehearsals; under `reports/`) |
| `FR_TAPE_ID` | Mini | FR-LAB's clock tape id (default: the Mini window's tape, read from `reports/mini/tape.json`, which `make mini` writes) |
| `GROUP`, `COMMITS_CFG`, `REGISTRY`, `NEW_REGISTRY=true` | Commit | The group (`o3`, `main`, `addresses-mini`, `addresses-main`); a commit plan other than `deploy/commits.json`; the PreRegistry (default: `.registry` of `reports/deployments/mini-lasna.json`); deploy a separate PreRegistry first |
| `B0`, `FR_MAIN_INIT`, `FR_MODEL_FROM` | DeployMainnet | The Ethereum block of the mirrors (default: the latest); FR-MAIN's InitState path; the warm start whose model FR-MAIN installs (`reports/warmstart/fr-lab.initstate.json`) |
| `FR_MAIN_DAYS`, `FR_MAIN_FUND_WEI` | DeployMainnet `PHASE=reactive` | One of them is required, with no default: the days FR-MAIN should run, or the REACT to send in wei. The phase refuses less than (119 × days + 10) REACT and prints the runway the funding buys |
| `LASNA_RPC`, `REGISTRY`, `SKIP_COMMIT_CHECK=true` | DeployMainnet `PHASE=init` | Where its PreRegistry check reads; `SKIP_COMMIT_CHECK` is for rehearsals only |

Forge may read and write only under `reports/` (and read `deploy/`): every file a rehearsal makes up (an InitState, a
commit plan, a profile) goes under `reports/tmp/`.

**O2, TickContinue with a data word (first on-chain step; Lasna). Done: passed, then stopped** (status above).
What: `script/00_SpikeTickContinue.s.sol`, a probe RC self-subscribed to `TickContinue(uint64,uint8,uint256)` that
emits it with a data word from a Cron-triggered `react()`, checks the word on receipt and burns about hop C's and hop
A's gas (≈ 180k and ≈ 290k); details in section 8. Pass: 20 of 20 deliveries with the word intact and no out-of-gas at
either size (`received` = 20, `bad` = 0). It passed: `received` = 20, `bad` = 0, the least burned 183,113 and 293,357.
Had it failed on the data word only, P1 would have switched the seam to `yPending` (spec v1.2 §7.1, §7.11); on
delivery or gas, split mode would have stopped (pitch App. C). It was run as `PHASE=deploy`, about 18 minutes (ten
ticks), the reads, then `PHASE=stop`; the probe is stopped, so neither phase is run again. The reads still work,
read-only; the `Received` logs sit in the run's own blocks (deployment 9,857,829, stop 9,859,231), and Lasna refuses
`eth_getLogs` over more than 30,000 blocks, so `cast logs` names that range:

```bash
P=$(jq -r .probe reports/deployments/spike-o2.json)
cast call $P 'received()(uint64)' --rpc-url $LASNA_RPC
cast call $P 'bad()(uint64)' --rpc-url $LASNA_RPC
cast logs --rpc-url $LASNA_RPC --address $P --from-block 9857829 --to-block 9859231 'Received(uint64,uint8,bool,uint256,uint256)'
```

As it was run (for the record; not to be run again):

```bash
PHASE=deploy forge script script/00_SpikeTickContinue.s.sol --tc SpikeTickContinue --rpc-url $LASNA_RPC --account deployer --broadcast
PHASE=stop forge script script/00_SpikeTickContinue.s.sol --tc SpikeTickContinue --rpc-url $LASNA_RPC --account deployer --broadcast
```

**O1, S0.2 nested poke. Done: passed, then torn down** (status above). Prerequisite: the Mini's base side (done).
What: `script/00_SpikeNestedPoke.s.sol` phases ping-deploy → lasna → sender → pings → teardown (section 8);
`ops/loops.ts` tracks each loop read-only. It reads the logs in spans each RPC accepts, oldest first (Lasna refuses
more than 30,000 blocks per `eth_getLogs`, Base Sepolia's public node more than 50,000; `--lasna-range` and
`--base-range` set smaller spans, and a span a node still refuses is halved). Pass: 10 of 10 `RebalanceProcessed` with
the spike RR's request ids. It passed: 11 pings, 10 of 10 poked loops passing, 1 ping skipped by the poker's own
min-gap gate, 0 failed (`reports/s02-loops.json`, verdict "S0.2: pass"); the spike RR is paused and back with
`deployer`.

**O1's fail path: the keeper fallback for vault B in the Mini** (spec v1.2 §4.1, §7.9). **Not needed: O1 passed, so
the Mini runs without it**; it stays here, unchanged, in case a later check of the nested poke fails. On this path the
store runs allocator B itself, inside the callback that writes a publish carrying `FLAG_KEEPER`, and FR-LAB sets
`FLAG_KEEPER` (with the 3.0M keeper gas limit) on material publishes only, so no publish sent while the gate is closed
makes the store poke (phase F, `b74985d`; judged at the send, so a material publish whose callback lands after the
gate closed still pokes once). It takes all three calls; any one alone does nothing:

1. allocator B's owner (the curator; in the Mini, `deployer`): `allocB.setKeeper(store, true)`;
2. the store's owner: `store.setKeeperTarget(FR-LAB, allocB, vaultB)`;
3. FR-LAB's owner: `setFlags(21)`, that is `F_SPLIT | F_KEEPER | F_FREEZE_BIAS` (1 + 4 + 16, the bits of
   `src/reactive/lib/FRStorage.sol`).

`setFlags` replaces every settable bit, and after `initState` FR-LAB holds `F_SPLIT | F_FREEZE_BIAS` (17), the head
bias frozen by its state: `setFlags(5)` would unfreeze that bias, and `setFlags(4)` would also drop split mode (and
reset the slots). Read the bits back: the last `FlagsSet` carries 21, and `exportState().freezeBias` (the ninth value
`cast` prints below) is `true`. Set the flag before `lockConfig`: `setFlags` still works after the lock, but there it is
a public `FlagsSet` event after `lockConfig`, reported with the run (PREREG D-8). `PHASE=wire-lasna` sends `initState`
and `lockConfig` in one run, so on the fail path O4's Lasna wiring runs from a copy of the profile with `.fr.lock`
false, and the flag and the lock follow by hand. With the lock off, `wire-lasna` does not check the PreRegistry, so
`PHASE=check` (the real profile) must first print that it holds PREREG, CONFIG × 2 and FR-LAB's STATE. In O4, after
`PHASE=wire-base` and in place of its `PHASE=wire-lasna` line:

```bash
ALLOC_B=$(jq -r .allocB reports/deployments/mini-base.json)
VAULT_B=$(jq -r '.vaults[2]' reports/deployments/mini-base.json)
STORE=$(jq -r .store reports/deployments/mini-base.json)
FR_LAB=$(jq -r .frLab reports/deployments/mini-lasna.json)
cast send $ALLOC_B 'setKeeper(address,bool)' $STORE true --rpc-url $BASE_SEPOLIA_RPC --account deployer
cast send $STORE 'setKeeperTarget(address,address,address)' $FR_LAB $ALLOC_B $VAULT_B --rpc-url $BASE_SEPOLIA_RPC --account deployer
mkdir -p reports/tmp
jq '.fr.lock = false' deploy/mini.json > reports/tmp/mini-keeper.json
PHASE=check forge script script/Mini.s.sol:MiniWire --rpc-url $LASNA_RPC
DEPLOY_CFG=reports/tmp/mini-keeper.json PHASE=wire-lasna forge script script/Mini.s.sol:MiniWire --rpc-url $LASNA_RPC --account deployer --broadcast --slow --with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115
cast send $FR_LAB 'setFlags(uint8)' 21 --rpc-url $LASNA_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
cast logs --rpc-url $LASNA_RPC --address $FR_LAB --from-block $(( $(cast block-number --rpc-url $LASNA_RPC) - 5000 )) 'FlagsSet(uint8)'
cast call $FR_LAB 'exportState()(uint256[6],uint256[6],uint256[2],uint128[4],uint128[4],int32[7][4],uint256[4],uint32,bool,bool,(uint256,uint256,uint256[9]))' --rpc-url $LASNA_RPC
cast send $FR_LAB 'lockConfig()' --rpc-url $LASNA_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
cast call $FR_LAB 'configLocked()(bool)' --rpc-url $LASNA_RPC
```

The `cast logs` line reads only the last 5,000 Lasna blocks (Lasna refuses `eth_getLogs` over more than 30,000), so
run it within about an hour and a half of `setFlags`, or give `--from-block` the block its transaction landed in. The last
`FlagsSet` must show `0x…15` (21), the ninth value of `exportState` `true` and `configLocked` `true`; the rest
of O4 (the address commitments and the bytecode checks) runs as written. The keeper publishes' callbacks are paid by
the store on Base Sepolia at up to 3.0M gas each, so keep its proxy balance funded (section 4).

**Before O3 and O4: done at step 5 (`0318e8b`).** `make warmstart` (done: `reports/warmstart/`) writes FR-LAB's,
FR-BASE's and FR-E's InitState files. `make mini-state` replays KelpDAO ticks 0–249 in Foundry
(`prepare_tape --ticks 0-249`) and writes FR-LAB's state at the end of tick 249 to `reports/mini-state/initstate.json`.
`make mini` replays the Mini's window from that state: `prepare_tape --ticks 249-370`, whose row 249 is the opening
snapshot, so the run covers ticks 250–370; an adjacency assertion checks that the two windows meet at tick 249. It
writes `reports/mini/tape.json` (the window's tape id and schedule hashes) and the scan of every run where Foresight's
plan differs from the bot's. `make demo` replays the same window from the committed state for the zero-wallet demo.

What they write (build plan P4; `test/integration/MiniRehearsal.t.sol` and `Demo.t.sol`):

| File | Written by | What it holds |
|---|---|---|
| `reports/mini-state/initstate.json` | `make mini-state` | FR-LAB's `exportState()` at the end of tick 249, the state O4 installs (`initState`) and O3 commits (STATE) |
| `reports/mini-state/summary.json` | `make mini-state` | the window, the state's `stateHash` and `modelHash`, FR-LAB's tier and its tier changes over ticks 0–249 |
| `reports/mini-state/tape.json` | `make mini-state` | the tape summary of ticks 0–249, which the window's `--continues` check reads |
| `reports/mini/mini.json` | `make mini` | event and reaction counts, FR-LAB's tier at source ticks 347, 358 and 367, an lREACT estimate at spec v1.2 §9.3's fees (an estimate, not a measurement), the loops, arms A and B, and `frLabTraceHash` |
| `reports/mini/scan.json` | `make mini` | the J6 scan: every run of vault B where TRIM's need is above zero and Foresight's plan differs from the bot's, with its `explainVault` diff (none listed means the video's honest "no difference" row) |
| `reports/mini/fr-lab-trace.jsonl` | `make mini` | FR-LAB's decoded events in order, the list `frLabTraceHash` chains |
| `reports/mini/tape.json` | `make mini`, `make demo` | the window's tape id and schedule hashes (`deploy/mini.json` `tapeIdFrom`; every `Mini.s.sol` preflight reads it) |
| `reports/demo/demo.json` | `make demo` | the event hash chain, every `explainVault` diff and the hero chart's series (the site's chart reads its `hero` object) |

`frLabTraceHash` in `mini.json` is O4's acceptance check: it chains FR-LAB's decoded events (topics and data) with
`AckReceived`'s two timing fields, `landedAtMs` and `latencyBlocks`, left out, because an on-chain run cannot reproduce
them. All of these need F1, and they ran after it, at `0318e8b`. A rerun rewrites the committed files, which must come
out unchanged (`git status reports/mini-state reports/mini reports/demo` clean). The window's prepared tape in
`reports/tmp/mini-kelpdao/` (O4's probe schedule and the tape the driver sends) is not committed: on a fresh clone,
`make mini` prepares it again. Before F1, the synthetic fixture ran the same pipeline into
`reports/tmp/fixture-window/` (`make mini-state-fixture`, `make mini-fixture`, `make demo-fixture`; the last also
draws the hero chart with `npm --prefix app run hero-svg`): under the Mini's own gate the fixture's gate stays closed,
so they show no loop. `make demo-loop` runs the fixture with a relaxed gate (`DemoOpenGateFixtureTest` in
`test/integration/Demo.t.sol`) and prints one whole loop's event hash chain, labelled "synthetic fixture, relaxed gate:
a harness check, not the Mini's configuration"; it writes only under `reports/tmp/`. `make twin-check` prepares
july-train and checks the TypeScript twin against `reports/warmstart/` (spec v1.2 §10: the warm start's hashes; its
publish path is not covered yet). None of these needs a key or an RPC.

**O3, PreRegistry commits (Lasna). Done on 2026-12-03, inside O4:** 12 commits at Lasna blocks 9,870,370–9,870,392,
all mined before FR-LAB's `lockConfig` (block 9,870,744), then addresses-mini's 2 (14 entries; status above).
Prerequisites: F1 done
(`reports/prereg/v1.2.sha256`, `eedcf1e`); O2 passed (done); `make warmstart` (done), `make mini-state` and
`make mini` done (step 5, `0318e8b`). What: `script/Commit.s.sol` commits, from files and never by
hand (`deploy/commits.json`), the PREREG sha256, CONFIG (`tierParamsHash` and `modelParamsHash` of
`deploy/fr-params.json`), MODEL (FR-LAB's warm-start `modelHash`), STATE (FR-LAB TAPE-TEST, FR-BASE, FR-E and the
Mini's DEMO state), TAPE (the KelpDAO tape hash and schedule hash, the Mini window's), then the addresses after O4 and
O5. An entry already in the registry is skipped, so a re-run after a partial failure commits only the rest. The
registry is the one the Mini's `PHASE=lasna` deploys (`registryFrom` = `mini-lasna.json`), so O3 runs inside O4,
between `PHASE=lasna` and `PHASE=wire-lasna`; `NEW_REGISTRY=true` deploys a separate one instead. Pass: each
`Committed` is mined before the matching `lockConfig` and before the tape opens. The scripts enforce it: the Mini's
`PHASE=wire-lasna` refuses, before its broadcast, until the Mini's PreRegistry holds PREREG, CONFIG (both
`tierParamsHash` and `modelParamsHash` of `deploy/fr-params.json`) and FR-LAB's STATE, and FR-MAIN's `PHASE=init`
refuses until the Lasna PreRegistry holds PREREG, CONFIG, MODEL and STATE (O5). Its two commands, a dry run that
prints the table and then the broadcast, sit in O4's block right after `PHASE=lasna`. If O5 must go before O4, deploy
the registry first with `NEW_REGISTRY=true` (it writes `reports/deployments/prereg-lasna.json`) and pass its address
as `REGISTRY` to every later Commit run and to `PHASE=init`.

**O4, the Mini (Lasna → Base Sepolia; on-chain replay, no claims). Done on 2026-12-03, as written here** (status
above; `reports/mini-onchain.json`). Prerequisites: O1 and O2 passed (both done); the balances of section 0.2; F1,
`make mini-state` and `make mini` done (the rehearsal at `0318e8b` shows the counts and the scan: CALIBRATED at source
ticks 347, 358 and 367, one loop with a poke, 0 of 4 differing runs). What: `script/Mini.s.sol`; the Base side was
already deployed and `PHASE=base` refuses a second one. FR-LAB is funded with 30 lREACT and RR-A and RR-B with 2 each,
the RRs run the team's shipped `watchMarkets: []` (spec v1.2 D34), and FR-LAB is finished as `setKind(2 = DEMO, true)`
→ `initState` (its state at the end of tick 249) → `lockConfig`. `PHASE=wire-lasna` refuses until the Mini's
PreRegistry holds PREREG, CONFIG × 2 and FR-LAB's STATE, so O3's `GROUP=o3` commits run between `PHASE=lasna` and
`PHASE=wire-lasna`; `PHASE=check` prints what the registry still lacks (before `PHASE=lasna` it says no registry
exists yet). In order: the check (no broadcast: files, hashes, funding), the Lasna contracts (PreRegistry, RR-A, RR-B,
FR-LAB; 17:22 UTC), O3's commits (a dry run that prints the table, then the broadcast; 17:25 UTC), the check again (it
must report nothing missing), the Base wiring (17:28 UTC), the Lasna wiring (FR-LAB's finish and lock; the lock at
17:31:59 UTC), the address commitments (19:08 UTC), and the bytecode checks against both chains (every team contract
MATCH, immutables masked; record: `reports/team-bytecode-mini.json`). RR-A and RR-B burn about 1.0 lREACT a day each
from wiring (spec v1.2 §9.4 O4; their cron reactions start at `PHASE=lasna`), and the 2 each last about 2 days: run this
block at most about a day before the replay, or top them up (section 0.2); in O4 the replay started about 1 h 41 min
after the lock. O1 passed, so the block ran as written; only had it failed would the keeper fallback have replaced the
`PHASE=wire-lasna` line (O1's fail path, above). Every Lasna broadcast carries the gas flags above:

```bash
PHASE=check forge script script/Mini.s.sol:MiniWire --rpc-url $LASNA_RPC
PHASE=lasna forge script script/Mini.s.sol:Mini --rpc-url $LASNA_RPC --account deployer --broadcast --slow --with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115
GROUP=o3 forge script script/Commit.s.sol --rpc-url $LASNA_RPC
GROUP=o3 forge script script/Commit.s.sol --rpc-url $LASNA_RPC --account deployer --broadcast --slow --with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115
PHASE=check forge script script/Mini.s.sol:MiniWire --rpc-url $LASNA_RPC
PHASE=wire-base forge script script/Mini.s.sol:MiniWire --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast --slow
PHASE=wire-lasna forge script script/Mini.s.sol:MiniWire --rpc-url $LASNA_RPC --account deployer --broadcast --slow --with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115
GROUP=addresses-mini forge script script/Commit.s.sol --rpc-url $LASNA_RPC --account deployer --broadcast --with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115
RPC_URL=$BASE_SEPOLIA_RPC DEPLOYMENT=reports/deployments/mini-base.json script/verify_team_bytecode.sh
RPC_URL=$LASNA_RPC DEPLOYMENT=reports/deployments/mini-lasna.json script/verify_team_bytecode.sh
```

`LOCK_BLOCK`, the block of FR-LAB's `lockConfig` (9,870,744 in O4), comes from forge's own broadcast record of
`PHASE=wire-lasna` (read only; nothing under `broadcast/` is edited):

```bash
export LOCK_BLOCK=$(cast receipt $(jq -r '.transactions[] | select(.function=="lockConfig()") | .hash' broadcast/Mini.s.sol/5318007/run-latest.json) blockNumber --rpc-url $LASNA_RPC)
```

Then, as the lab operator on Base Sepolia, once `make mini` has prepared the window in `reports/tmp/mini-kelpdao/`:
`probe.schedule(times, assets)` from the window's `chunks/probe.hex` and `probe.seal()`, a read-only check that the
sealed schedule hash is the file's (the two hashes printed must be equal; in O4, `0x614c04e5…f1e6`, sealed at 19:10:20
UTC), then the window's tape through `tape/driver.ts` at 1× over KelpDAO ticks 250–370 (17:35–20:16 UTC, ≈ 2 h 41
min; in O4, 19:13:09 to 21:54:42 UTC). The driver signs with the same keystore account: `--account deployer` asks for
its password on the terminal, hidden, and needs a terminal for it (no pipe, file or variable). Its argument rules
(`tape/driver.ts` `parseArgs`): a key comes in only through `--account`, which takes a bare keystore name from
`~/.foundry/keystores` (`cast wallet list`), never a path or a key; it refuses `TAPE_DRIVER_PK` in the environment and
every raw-key flag (`--private-key`, `--pk`, `--key`, `--mnemonic`, their plural, `=` and glued forms, in any letter
case); `--driver` and `--from` take only a 0x address, `--rpc` and `--tape` refuse a value holding whitespace or 64 or
more hex digits, and an argument that is not a flag is refused. Any key-like value is refused unshown: no error prints
a value, only the flag's name or the argument's position. After any interruption, rerun the last line: it resumes from
the chain's `nextSeq` and `nextTickNo`. **The driver's gas cap:** Base Sepolia enforces EIP-7825's per-transaction cap
of 2^24 gas and refused `openTape` at the driver's earlier fixed 20M limit ("gas limit too high"); since `3e8bb2c`
the driver sends it at 16,700,000 (`TX_GAS_CAP`), and its batches stay under the same cap. O4 ran with that fix:

```bash
PROBE=$(jq -r .probe reports/deployments/mini-base.json)
DRIVER=$(jq -r .driver reports/deployments/mini-base.json)
cast send $PROBE --data $(cast concat-hex $(cast sig 'schedule(uint64[],uint128[])') $(cat reports/tmp/mini-kelpdao/chunks/probe.hex)) --rpc-url $BASE_SEPOLIA_RPC --account deployer
cast send $PROBE 'seal()' --rpc-url $BASE_SEPOLIA_RPC --account deployer
cast call $PROBE 'scheduleHash()(bytes32)' --rpc-url $BASE_SEPOLIA_RPC
cast keccak $(cat reports/tmp/mini-kelpdao/chunks/probe.hex)
npx tsx tape/driver.ts --rpc $BASE_SEPOLIA_RPC --driver $DRIVER --tape reports/tmp/mini-kelpdao/encoded.hex --speed 1 --open --close --rebase-after 60 --account deployer
```

Pass (build plan O4): at least one full loop (`TierChanged`/publish → `ForecastAck` → `RRPoked` →
`RebalanceProcessed`) with hashes, and FR-LAB's decoded-event trace (chain metadata excluded) equal to `make mini`'s:
the same hash as `frLabTraceHash` in `reports/mini/mini.json`, computed the same way (`AckReceived`'s `landedAtMs` and
`latencyBlocks` left out), or every difference explained by delivery timing. Abort: no `Committed`/`Scored`/`TrainStep`
within 20 ticks, or any `ReactFailed`: `setPaused(true)` to stop the burn, diagnose, report. If the gate is closed at
347, run on and report it as it is (DEMO, no claim). **Outcome: missed** (status above; `docs/research/RESULTS-v1.2.md`
§10): the traces differ (949 against 951 events, first at tick 1's publish ttl, which FR reads from the Lasna clock),
the model path first differs at tick 2 through FR-LAB's cross bit, which no Foundry run before the post-hoc clock replay
set (the test library delivers tx hash 0), and no `RRPoked` exists on chain (all 3 pokes `SKIP_MIN_GAP`). No abort
condition fired: 0 of 551 reactions failed. It was watched every 5 minutes, read-only, from FR-LAB's lock on, with
`LOCK_BLOCK` as above and a state file that did not exist yet, so the first run scanned every block since the lock
(section 5):

```bash
while true; do npx tsx ops/health.ts --rpc $LASNA_RPC --deploy reports/deployments/mini-lasna.json --state reports/tmp/health-mini.json --window $LOCK_BLOCK; sleep 300; done
```

**The reads after O4 (read-only, no key).** `npx tsx ops/mini_loops.ts` rebuilds every loop of the run from Lasna and
Base Sepolia and writes `reports/mini-onchain.json` and `reports/mini-onchain-trace.jsonl` (FR-LAB's decoded events
and their trace hash); it joins each leg by the Reactive receipt's `refTx`/`refEventIndex` and each callback by its
payload, never by time, in the spans each RPC accepts (Lasna 30,000 blocks, Base Sepolia 50,000), like
`npx tsx ops/loops.ts` for S0.2; its other options are in its header. `make mini-replay` (P4, post hoc) reads every
reaction after the lock from Lasna (pinned to block 9,885,784) into `reports/mini-replay/clock.json` and replays the
run in Foundry four ways, each adding one on-chain input (`reports/mini-replay/summary.json`):

```bash
npx tsx ops/mini_loops.ts
make mini-replay
```

**After the window: the Mini's fund recovery (Lasna; not run yet).** FR-LAB and RR-B still hold lREACT (about 16.79
and 1.56 at Lasna block 9,887,329). RR-B is owned by FR-LAB, so FR-LAB's `rrCall` pauses it and sends its balance to
the operator; then FR-LAB itself is paused (no more reactions or payments), its debt is checked and covered, and its
balance withdrawn. RR-A is owned by RevivableLock, whose only function revives it: by design nobody can pause or
drain it, so it burns its 2 lREACT on its own cron and then stops in debt. Every `rrCall` is a public event, reported
(after the window, not inside it). Each command reads its addresses from the deployment file or the chain; the
amounts are read just before they are sent:

```bash
FR_LAB=$(jq -r .frLab reports/deployments/mini-lasna.json)
RR_B=$(jq -r .rrB reports/deployments/mini-lasna.json)
OP=$(cast call $FR_LAB 'owner()(address)' --rpc-url $LASNA_RPC)
cast send $FR_LAB 'rrCall(bytes,uint256)' $(cast calldata 'pause()') 0 --rpc-url $LASNA_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
RR_B_BAL=$(cast balance $RR_B --rpc-url $LASNA_RPC)
cast send $FR_LAB 'rrCall(bytes,uint256)' $(cast calldata 'withdrawNative(address,uint256)' $OP $RR_B_BAL) 0 --rpc-url $LASNA_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
cast send $FR_LAB 'pause()' --rpc-url $LASNA_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
cast call 0x8888888888888888888888888888888888888888 'debt(address)(uint256)' $FR_LAB --rpc-url $LASNA_RPC
cast send $FR_LAB 'coverDebt()' --rpc-url $LASNA_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
FR_LAB_BAL=$(cast balance $FR_LAB --rpc-url $LASNA_RPC)
cast send $FR_LAB 'withdrawNative(address,uint256)' $OP $FR_LAB_BAL --rpc-url $LASNA_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
cast balance $FR_LAB --rpc-url $LASNA_RPC
cast balance $RR_B --rpc-url $LASNA_RPC
```

`coverDebt` is needed only if the `debt` call prints more than 0 (debt was 0 at block 9,887,329); a paused RC still owes
what it reacted before the pause. If RR-B is in debt, its own `coverDebt()` (anyone may call it) runs before its
withdrawal: `cast send $RR_B 'coverDebt()' --rpc-url $LASNA_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei`.

**O5, FR-MAIN (Reactive mainnet → Base; Live, a shadow that steers no vault). Not run yet: FR-MAIN, the mainnet
shadow, is ready to deploy; not live yet.**
Prerequisites: O2 passed (done); F1 and O3's PREREG, CONFIG and MODEL commits mined (done, in the Mini's PreRegistry);
REACT in hand for the chosen days. What: `script/DeployMainnet.s.sol`. `PHASE=base` deploys store-main on Base with
its 0.01 ETH deposit. `PHASE=reactive` deploys FR-MAIN (with its libraries) funded, pauses it at once (no tick, event
or publish is paid for before the committed model is in) and configures it; it needs `FR_MAIN_DAYS` or
`FR_MAIN_FUND_WEI`, refuses less than (119 × days + 10) REACT and prints the runway. `PHASE=source` allows FR-MAIN on
store-main. `PHASE=mirrors` (Ethereum, no broadcast; optional `B0=<block>`) builds FR-MAIN's InitState from FR-LAB's
committed model and the three markets' totals and the Aave rate read at b0, writes
`reports/mainnet/fr-main.initstate.json` and prints its `stateHash` and `modelHash`. `GROUP=main` commits that
`stateHash` on Lasna. `PHASE=init` checks, before any broadcast, the file's own hashes, no board, the mirrors set,
`modelHash` equal to FR-LAB's warm start (D30), and that the Lasna PreRegistry holds PREREG, CONFIG (`tierParamsHash`
and `modelParamsHash` of `deploy/fr-params.json`), MODEL = `modelHash` and STATE = `stateHash`; then, with FR-MAIN still
paused, `setKind(MAIN_FORWARD, true)` → `initState` → `lockConfig`, and `resume` last. The mirror is event-sourced, so
run mirrors, commit and init back to back (a few minutes).

**Verified on forks at `b23a4e6` (2026-12-03, keyless, the scratch redirect of section 0.6).** The list below ran end
to end on anvil forks of Base, Reactive mainnet and Lasna, recovery included. Funding it needs on the deployer: REACT on
Reactive mainnet (chain 1597) of at least 252 for 2 days, 371 for 3, 609 for 5 or 847 for 7 (PREREG C1's
MAIN-FORWARD look), and at least 0.012 ETH on Base. **Warnings:** never run `PHASE=base` or `PHASE=reactive` as a dry
run (without `--broadcast`): both write their deployment file even then, and a later step would read it; never
rerun either plainly after a partial failure (it would start again with new transactions): rerun the same line with
`--resume` added, which finishes the recorded ones; and give every Reactive mainnet and Lasna broadcast the gas flags
above. Choose the days first, and read the operator's address
(`OP`, the PreRegistry's owner) from the chain:

```bash
export BASE_RPC=https://mainnet.base.org ETH_RPC=https://ethereum-rpc.publicnode.com
export FR_MAIN_DAYS=7
export OP=$(cast call $(jq -r .registry reports/deployments/mini-lasna.json) 'owner()(address)' --rpc-url $LASNA_RPC)
cast balance $OP --rpc-url $REACTIVE_RPC --ether
cast balance $OP --rpc-url $BASE_RPC --ether
PHASE=base forge script script/DeployMainnet.s.sol:DeployMainnet --rpc-url $BASE_RPC --account deployer --broadcast --slow
export STORE=$(jq -r .store reports/deployments/mainnet-base.json)
cast call 0xCc780DdE33f56f55dE778D42c930959374a4a068 'reserves(address)(uint256)' $STORE --rpc-url $BASE_RPC
PHASE=reactive forge script script/DeployMainnet.s.sol:DeployMainnetReactive --rpc-url $REACTIVE_RPC --account deployer --broadcast --slow --with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115
export FR=$(jq -r .frMain reports/deployments/mainnet-reactive.json)
cast balance $FR --rpc-url $REACTIVE_RPC --ether
cast call $FR 'owner()(address)' --rpc-url $REACTIVE_RPC
cast call $FR 'configLocked()(bool)' --rpc-url $REACTIVE_RPC
PHASE=source forge script script/DeployMainnet.s.sol:DeployMainnet --rpc-url $BASE_RPC --account deployer --broadcast --slow
cast call $STORE 'isSource(address)(bool)' $FR --rpc-url $BASE_RPC
```

The store's callback deposit must read `10000000000000000` (0.01 ETH), FR-MAIN's owner `$OP`, `configLocked` `false`
(it locks in `PHASE=init`) and `isSource` `true`. Then back to back: the mirrors (no broadcast; it prints the
`modelHash`, which must be FR-LAB's warm start, `0x207dcc93…8e41`), the commit as a dry run that prints its table and
then broadcast, the init, `LOCK_BLOCK` from forge's broadcast record of `PHASE=init`, and the address commitments:

```bash
PHASE=mirrors forge script script/DeployMainnet.s.sol:DeployMainnet --rpc-url $ETH_RPC
GROUP=main forge script script/Commit.s.sol --rpc-url $LASNA_RPC --sender $OP
GROUP=main forge script script/Commit.s.sol --rpc-url $LASNA_RPC --account deployer --broadcast --slow --with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115
PHASE=init forge script script/DeployMainnet.s.sol:DeployMainnet --rpc-url $REACTIVE_RPC --account deployer --broadcast --slow --with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115
export LOCK_BLOCK=$(cast receipt $(jq -r '.transactions[] | select(.function=="lockConfig()") | .hash' broadcast/DeployMainnet.s.sol/1597/run-latest.json) blockNumber --rpc-url $REACTIVE_RPC)
GROUP=addresses-main forge script script/Commit.s.sol --rpc-url $LASNA_RPC --account deployer --broadcast --slow --with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115
```

If a broadcast stops part-way (an RPC error, a refused fee), rerun that same line with `--resume`; for example:

```bash
PHASE=reactive forge script script/DeployMainnet.s.sol:DeployMainnetReactive --rpc-url $REACTIVE_RPC --account deployer --broadcast --slow --resume --with-gas-price 105gwei --priority-gas-price 1gwei --gas-estimate-multiplier 115
```

The first hour is the S0.3 probe (spec v1.2 D22): Morpho and Aave event counts, three hops per Cron100 tick, publish →
ack latency, debt 0, and the mirror equal to an `eth_call` of `market(id)` at a checked block. Pass after 1 h: ticks
with hops A, B and C, `TrainStep` with a changing `weightsHash`, `debt = 0`, drift 0; then continuous. The `/live`
page shows the MAIN-FORWARD verdict date (lock + 7 days). Abort on debt, `ReactFailed` or routing gaps:
`setPaused(true)`, fix, and redeploy as a new instance with a new commitment (never edit the record). Watch it every 5
minutes, read-only (it also reports any `rrCall`, the J17 `RR_CALL` alert, counted from the lock), in the shell where
`LOCK_BLOCK` was exported, with a state file that does not exist yet:

```bash
while true; do npx tsx ops/health.ts --rpc $REACTIVE_RPC --deploy reports/deployments/mainnet-reactive.json --state reports/tmp/health-main.json --window $LOCK_BLOCK; sleep 300; done
```

**After FR-MAIN's window: recovery (rehearsed on the fork).** Pause FR-MAIN, check and cover its debt, and withdraw
what is left to the operator:

```bash
cast send $FR 'pause()' --rpc-url $REACTIVE_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
cast call 0x8888888888888888888888888888888888888888 'debt(address)(uint256)' $FR --rpc-url $REACTIVE_RPC
cast send $FR 'coverDebt()' --rpc-url $REACTIVE_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
FR_BAL=$(cast balance $FR --rpc-url $REACTIVE_RPC)
cast send $FR 'withdrawNative(address,uint256)' $OP $FR_BAL --rpc-url $REACTIVE_RPC --account deployer --gas-price 105gwei --priority-gas-price 1gwei
```

**O6, the official lab (after the submission, if funded).** ≈ 190 lREACT. `DeployBaseLab` / `DeployLasna` / `Wire`
(arms A, C2, D, B), `initState` (TAPE-TEST, July coverage carried), `lockConfig`, KelpDAO at 1× (24 h). Pass: the
trace equals the Foundry run's (PREREG §0). Commands: section 3 (with the v1.2 finish of section 0.4).

### 0.5 Never

- A second FR-MAIN version before the deadline (spec v1.2 D20).
- An on-chain July warm-up (spec v1.2 D10).
- Any admin event after `lockConfig` inside an official window.
- Any `rrCall` on RR-B inside a window, except to stop a fault (reported).
- A fork rehearsal without the scratch redirect of section 0.6; deleting or editing anything under `cache/` or
  `broadcast/`.

### 0.6 Rehearse on forks first (no key; nothing recorded under `cache/` or `broadcast/`)

Forge records every broadcast, fork runs included, under the real chain id in `broadcast/`, where the real Mini base
record lives (`broadcast/Mini.s.sol/84532`), and it rewrites `cache/`. A rehearsal therefore sends both to a scratch
folder first, with forge's own variables; nothing under `cache/` or `broadcast/` is deleted or edited. After
`anvil_setBalance`, mine a block (`anvil_mine`), or forge does not see the new balance. The Mini's Base side is
already deployed and owned by the deployer, so a Mini rehearsal impersonates that address (read from chain, never
typed), with the deployment files in `reports/tmp/` beside a copy of `mini-base.json`. Until `make mini` has written
`reports/mini/tape.json`, the rehearsal gives FR-LAB's clock the full tape's id from `deploy/mini.json`:

```bash
S=$(mktemp -d)
mkdir -p "$S/cache"
cp cache/solidity-files-cache.json "$S/cache/"
export FOUNDRY_BROADCAST="$S/broadcast" FOUNDRY_CACHE_PATH="$S/cache"
anvil --fork-url $BASE_SEPOLIA_RPC --port 18545 --silent &
anvil --fork-url $LASNA_RPC --port 18546 --silent &
OP=$(cast call $(jq -r .store reports/deployments/mini-base.json) 'owner()(address)' --rpc-url $BASE_SEPOLIA_RPC)
for p in 18545 18546; do
  cast rpc anvil_setBalance $OP 0x3635C9ADC5DEA00000 --rpc-url http://127.0.0.1:$p
  cast rpc anvil_mine --rpc-url http://127.0.0.1:$p
  cast rpc anvil_impersonateAccount $OP --rpc-url http://127.0.0.1:$p
done
mkdir -p reports/tmp/mini-rehearsal
cp reports/deployments/mini-base.json reports/tmp/mini-rehearsal/
export DEPLOY_OUT_DIR=reports/tmp/mini-rehearsal/ FR_NO_INIT=true
export FR_TAPE_ID=$(jq -r .tape.tapeId deploy/mini.json)
PHASE=check forge script script/Mini.s.sol:MiniWire --rpc-url http://127.0.0.1:18546
PHASE=lasna forge script script/Mini.s.sol:Mini --rpc-url http://127.0.0.1:18546 --broadcast --unlocked --sender $OP
PHASE=wire-base forge script script/Mini.s.sol:MiniWire --rpc-url http://127.0.0.1:18545 --broadcast --unlocked --sender $OP
PHASE=wire-lasna forge script script/Mini.s.sol:MiniWire --rpc-url http://127.0.0.1:18546 --broadcast --unlocked --sender $OP
```

A rehearsal of the commits points `COMMITS_CFG` at a plan under `reports/tmp/`
whose sources are made-up files under `reports/tmp/`. An FR-MAIN rehearsal forks Reactive mainnet and Base the same
way, sets `DEPLOY_OUT_DIR` and passes `--unlocked --sender $OP`. `PHASE=reactive` needs `FR_MAIN_DAYS` or
`FR_MAIN_FUND_WEI` in a rehearsal too (there is no default amount), and the fork's operator balance must cover it.
`PHASE=init` reads its commit check from `LASNA_RPC`, so it can rehearse that check against the local Lasna fork
(`LASNA_RPC=http://127.0.0.1:18546`, with `REGISTRY` set to the rehearsal's PreRegistry after a rehearsed
`GROUP=o3` and `GROUP=main`); `SKIP_COMMIT_CHECK=true` skips the check instead. When done, stop the two
anvils (`kill %1 %2`) and close the shell, so the redirect, `FR_NO_INIT` and `FR_TAPE_ID` end with it.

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
git submodule update --init --recursive
npm ci
forge build
make demo-loop
make warmstart
make twin-check
make test
script/verify_team_bytecode.sh
```

In order: the team repo at `bf6f162` and its own libraries; the TypeScript tools (viem, tsx, vitest: twin, generator,
tape); every package (default profile; the first via-IR build takes several minutes); one whole loop on the synthetic
fixture with a relaxed gate and its event hash chain (a harness check, not the Mini's configuration; section 0.4); the
v1.2 warm start in Foundry (about 82 s; it writes `reports/warmstart/`, an in-sample replay of the tuning set; `make
warmstart-check` reruns it and compares the files byte for byte); the TypeScript twin of that warm start (its hashes;
its publish path is not covered yet); `forge test` and vitest; and our build of the team's code against its
standalone build. `make reproduce` (the four-arm
KelpDAO day, or the lab's fixture without `tape/raw/kelpdao`) replays the KelpDAO tape; it runs since F1 and ran at
step 5 (`0318e8b`), and its results are scored in `docs/research/RESULTS-v1.2.md`.

`make reproduce` runs `script/reproduce/prepare_tape.ts` (window, depositor schedule, the unchanged encoder,
Foundry-sized chunks) into `reports/tmp/reproduce-kelpdao/`, then `test/integration/Reproduce.t.sol` with
`REPRODUCE_TAPE` set and a raised gas limit (the reactive-test-lib engine stores every log it routes; the full day uses
about 13.1B Foundry gas, 45 s). Results: `reports/reproduce.json` and the printed table. `REPRODUCE_WINDOW=crunch`
replays only the 6 hours around the first lock; `REPRODUCE_MAX_ITEMS=n` stops early.

On the KelpDAO tape, run 1 writes `reports/reproduce.json` and `reports/reproduce/events.jsonl`, and run 2
`reports/reproduce-run2.json` and `reports/reproduce/events-run2.jsonl`: the committed step-5 results. A rerun to
compare with them, or any other window, sends all four under `reports/tmp/` with the variables
`test/integration/Reproduce.t.sol` reads (`REPRODUCE_OUT`, `REPRODUCE_OUT_RUN2`, `REPRODUCE_EVENTS`,
`REPRODUCE_EVENTS_RUN2`):

```bash
REPRODUCE_OUT=reports/tmp/rerun/reproduce.json REPRODUCE_OUT_RUN2=reports/tmp/rerun/reproduce-run2.json REPRODUCE_EVENTS=reports/tmp/rerun/events.jsonl REPRODUCE_EVENTS_RUN2=reports/tmp/rerun/events-run2.jsonl make reproduce
```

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

In order: Base Sepolia (runbook steps 1–3); Lasna (runbook step 4: contracts); the wiring, Base side then Lasna side
(runbook step 4: wiring; in v1.2 the Lasna side ends with each FR's `setKind` → `initState` → `lockConfig`, section
0.4); then "unmodified", proven against both chains:

```bash
export BASE_SEPOLIA_RPC=https://sepolia.base.org LASNA_RPC=https://lasna-rpc.rnk.dev
PROFILE=lab forge script script/DeployBaseLab.s.sol --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
PROFILE=lab forge script script/DeployLasna.s.sol --rpc-url $LASNA_RPC --account deployer --broadcast
PROFILE=lab PHASE=base forge script script/Wire.s.sol --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
PROFILE=lab PHASE=lasna forge script script/Wire.s.sol --rpc-url $LASNA_RPC --account deployer --broadcast
RPC_URL=$BASE_SEPOLIA_RPC DEPLOYMENT=reports/deployments/lab-base.json script/verify_team_bytecode.sh
RPC_URL=$LASNA_RPC DEPLOYMENT=reports/deployments/lab-lasna.json script/verify_team_bytecode.sh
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
`DEPLOY_OUT_DIR` keeps the rehearsal's deployment files apart from real ones. Forge records fork runs under the real
chain ids, beside real records such as `broadcast/Mini.s.sol/84532`, so the broadcast and cache folders go to a scratch
folder first (section 0.6); nothing under `broadcast/` or `cache/` is ever deleted. A new lab has no owner yet, so any
address can play the operator; mine a block after funding it, or forge does not see the balance. `FR_NO_INIT=true`
skips the InitState files and the lock until `make warmstart` has run:

```bash
S=$(mktemp -d)
mkdir -p "$S/cache"
cp cache/solidity-files-cache.json "$S/cache/"
export FOUNDRY_BROADCAST="$S/broadcast" FOUNDRY_CACHE_PATH="$S/cache"
anvil --fork-url $BASE_SEPOLIA_RPC --port 18545 --silent &
anvil --fork-url $LASNA_RPC --port 18546 --silent &
OP=0x000000000000000000000000000000000000bEEF
for p in 18545 18546; do
  cast rpc anvil_setBalance $OP 0x3635C9ADC5DEA00000 --rpc-url http://127.0.0.1:$p
  cast rpc anvil_mine --rpc-url http://127.0.0.1:$p
  cast rpc anvil_impersonateAccount $OP --rpc-url http://127.0.0.1:$p
done
export DEPLOY_OUT_DIR=reports/tmp/rehearsal/ PROFILE=lab FR_NO_INIT=true
forge script script/DeployBaseLab.s.sol --rpc-url http://127.0.0.1:18545 --broadcast --unlocked --sender $OP
forge script script/DeployLasna.s.sol --rpc-url http://127.0.0.1:18546 --broadcast --unlocked --sender $OP
PHASE=base forge script script/Wire.s.sol --rpc-url http://127.0.0.1:18545 --broadcast --unlocked --sender $OP
PHASE=lasna forge script script/Wire.s.sol --rpc-url http://127.0.0.1:18546 --broadcast --unlocked --sender $OP
DEPLOYMENT=reports/tmp/rehearsal/lab-base.json forge script script/VerifyTeamBytecode.s.sol --rpc-url http://127.0.0.1:18545
DEPLOYMENT=reports/tmp/rehearsal/lab-lasna.json forge script script/VerifyTeamBytecode.s.sol --rpc-url http://127.0.0.1:18546
```

To rehearse a profile variant (for example `"slot1": "E"`), copy `deploy/lab.json` under `reports/tmp/`, edit the copy
and export `DEPLOY_CFG` with its path.

The rehearsal of 2026-12-02 is in [`reports/phase1.md`](../reports/phase1.md) section 8.

## 4. Funding and sizing

| Contract | Pays for | Token | How | Amount (lab) |
|---|---|---|---|---|
| FR-LAB, FR-BASE | every reaction: ticks (3 hops), Morpho and Aave events, acks | lREACT | constructor value, or, with `FR` and `AMOUNT` (such as `5ether`) exported, `cast send 0x8888888888888888888888888888888888888888 "depositTo(address)" $FR --value $AMOUNT --rpc-url $LASNA_RPC --account deployer` | 50 each (`deploy/lab.json`); top up per section 5 |
| RR-AC, RR-B, RR-D | vault flows, watched clone events, acks, Cron1000 | lREACT | the same | 15 each: headroom against zero-asset `Withdraw` spam (≈ 0.011 lREACT per event at 100 gwei; anyone can emit it), watched by `ops/health.ts` |
| ForecastStore | every delivered setForecast (including Stale and Malformed) | ETH (Base Sepolia) | with `PROXY` (the callback proxy, section 1) and `STORE` exported, `cast send $PROXY "depositTo(address)" $STORE --value 0.02ether --rpc-url $BASE_SEPOLIA_RPC --account deployer` | 0.02 ETH (spec 5.6) |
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

`ops/health.ts` (every 5 minutes; read-only) checks the lREACT or REACT balance, the system-contract debt and the
burn rate of every FR and RR in a deployment file (FR-LAB, FR-BASE, FR-E, FR-MAIN, RR-AC, RR-B, RR-D, RR-E, against
the v1.2 baselines), and exits non-zero on DEBT, LOW_BALANCE, BURN_SPIKE (an RR above 0.1 lREACT per minute, about 9
zero-asset `Withdraw` events a minute), LOW_RUNWAY (under 2 h for an RR), RR_CALL (any `rrCall` by the operator, J17;
counted from the FR's `ConfigLocked` block, or over `--window` from a block, optionally to a second one after a colon)
or SCAN_GAP (blocks of that window the scan has not read, so an `rrCall` there would go unseen).

- **Profiles** (`--profile lab|mini|main`; by default from the deployment file's name: `mini-*.json` is the Mini,
  `mainnet-*.json` FR-MAIN, anything else the lab). The Mini funds RR-A and RR-B with 2 lREACT each, the lab's RR floor,
  so its RRs alert below 0.5 lREACT and under 1 h of runway, and FR-LAB under 1 h of baseline burn; the lab's RRs alert
  below 2 lREACT and under 2 h; FR-MAIN under one day of its burn.
- **The J17 scan** reads every block after the last one it read, oldest first, at most `--max-blocks` a run, and keeps
  its place in `--state`; the `ConfigLocked` lookup reads logs in spans of at most `--log-range` blocks (30,000, Lasna's
  limit). A first run starts `--lookback` blocks back, so a lock older than that is a SCAN_GAP: the first run after a
  lock passes `--window $LOCK_BLOCK` (the lock's block) with a state file that does not exist yet, which covers every
  block since the lock.

One RPC per run, so the lab and FR-MAIN run separately (section 0.4 has both loops, with `LOCK_BLOCK` set as it says):

```bash
npx tsx ops/health.ts --rpc $LASNA_RPC --deploy reports/deployments/mini-lasna.json --state reports/tmp/health-mini.json --window $LOCK_BLOCK
npx tsx ops/health.ts --rpc $REACTIVE_RPC --deploy reports/deployments/mainnet-reactive.json --state reports/tmp/health-main.json --window $LOCK_BLOCK
```

The dashboard (not built yet) reads the rest; every value is an `eth_call` or a log.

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
- **The store or an allocator is in debt to the proxy.** With `PROXY` (the callback proxy, section 1), `CONTRACT` (the
  store or the allocator) and `AMOUNT` (such as `0.01ether`) exported, `cast send $PROXY "depositTo(address)" $CONTRACT
  --value $AMOUNT --rpc-url $BASE_SEPOLIA_RPC --account deployer`; the proxy refuses callbacks (`InDebt`) until then,
  and FR's resend carries the publish across (`test_debt_storeInDebtToTheProxy_…`).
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
- **Replay a tape at 1×.** `npx tsx tape/encode_frames.ts tape/raw/kelpdao --out reports/tmp/kelpdao-tape --pace 1`,
  then, with `DRIVER` exported as the TapeDriver's address (`jq -r .driver` of the stack's base deployment file),
  `npx tsx tape/driver.ts --rpc $BASE_SEPOLIA_RPC --driver $DRIVER --tape reports/tmp/kelpdao-tape/encoded.hex --speed 1
  --open --close --rebase-after 60 --account deployer` (the keystore's password is asked on the terminal, hidden).
  Rerun the same command after any interruption: it resumes from the chain's `nextSeq`/`nextTickNo`.

## 7. Mini profile (v1.2: KelpDAO ticks 250–370 from the end-of-249 state; commands in section 0.4, O4)

One FR (FR-LAB), two vaults (A: team Equalize via RR-A; B: ForesightStrategy via RR-B owned by FR-LAB). In v1.2
(`deploy/mini.json`, arms = 5) the Mini installs FR-LAB's state at the end of KelpDAO tick 249 (`make mini-state`:
ticks 0–249 in Foundry) and replays ticks 250–370 (17:35–20:16 UTC, 121 ticks; `make mini` prepares the window as
ticks 249–370, whose row 249 is the opening snapshot). RR-A and RR-B run the team's shipped `watchMarkets: []` (spec
v1.2 D34). `PHASE=lasna` funds FR-LAB with 30 lREACT and RR-A and RR-B with 2 each, 34 lREACT in all.

The Base Sepolia side is the one deployed on 2026-12-02 for v1.1's onset slice and is reused as it is: `PHASE=base`
prepaid 0.025 ETH of callback credit through the proxy (store 0.005, allocators A and B 0.01 each; not withdrawable),
plus about 0.0003 ETH of gas, and it now refuses to deploy a second one. Top a contract up with the proxy's
`depositTo(address)` (`0x476F44b11F5C942c58f4c8E3d0300E5710743585`), sent with `--account deployer`. v1.1's onset
slice (56 ticks, 19:00–20:15 UTC) still runs locally; it replays the KelpDAO tape (since F1), and without the
output variables it would overwrite the committed step-5 results (section 2), so it sends them under `reports/tmp/`:

```bash
REPRODUCE_WINDOW=onset REPRODUCE_DIR=reports/tmp/reproduce-onset REPRODUCE_OUT=reports/tmp/reproduce-onset-out/reproduce.json REPRODUCE_OUT_RUN2=reports/tmp/reproduce-onset-out/reproduce-run2.json REPRODUCE_EVENTS=reports/tmp/reproduce-onset-out/events.jsonl REPRODUCE_EVENTS_RUN2=reports/tmp/reproduce-onset-out/events-run2.jsonl make reproduce
```

## 8. Spikes (v1.1 text; S0.2 and O2 have since run on chain and passed; section 0)

**S0.2, nested poke** (`script/00_SpikeNestedPoke.s.sol`). Uses any team allocator and a vault it registered (the
Mini profile's allocator B and vault B). The file holds three contracts, so every `forge script` call needs
`--tc SpikeNestedPoke` (S0.3: `--tc SpikeMainnetPath`):

Run in full (O1, `2f94bf3`): ping-deploy, lasna, sender, 11 pings (10 of 10 poked loops passing, 1 ping skipped by the
poker's own min-gap gate, 0 failed) and teardown (the spike RR paused and back with `deployer`). The sequence, from
the deployment files, for the record (the run sent one ping more than the loop below, since one was skipped):
ping-deploy and lasna deploy new contracts, so it is not run again. The
90 s pause between pings is longer than the spike's 60-block min gap on Lasna. To read the loops again, run
`npx tsx ops/loops.ts`, which splits its log reads into spans each node accepts; a bare `cast logs` on Base Sepolia's
public node refuses more than 50,000 blocks, so the line below reads only the last 5,000:

```bash
ALLOC_B=$(jq -r .allocB reports/deployments/mini-base.json)
VAULT_B=$(jq -r '.vaults[2]' reports/deployments/mini-base.json)
PHASE=ping-deploy forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
ALLOCATOR=$ALLOC_B VAULT=$VAULT_B PHASE=lasna forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $LASNA_RPC --account deployer --broadcast
ALLOCATOR=$ALLOC_B PHASE=sender forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
FIRST_PING_BLOCK=$(cast block-number --rpc-url $BASE_SEPOLIA_RPC)
for i in $(seq 10); do
  PHASE=ping forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
  sleep 90
done
cast logs --rpc-url $BASE_SEPOLIA_RPC --address $ALLOC_B --from-block $FIRST_PING_BLOCK 'RebalanceProcessed(address,uint64,uint8,uint256,bytes)'
PHASE=teardown forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $LASNA_RPC --account deployer --broadcast
```

Only if allocator B already had an RR before the spike (otherwise the Mini's `wire-base` sets RR-B as its sender),
give it back that RR, after exporting `PREV` as that RR's address:

```bash
ALLOCATOR=$ALLOC_B PREVIOUS_SENDER=$PREV PHASE=restore forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
```

Pass: 10 acks whose request ids are the spike RR's (`lastRequestId` base = its deployment block << 24). The
allocator accepts only its reactive sender as rvmId, so each accepted run proves rvmId = RR. It passed (10 of 10,
section 0), so what follows was not needed. Otherwise, the keeper fallback, all three calls: the curator's `allocB.setKeeper(store, true)`, the store owner's
`store.setKeeperTarget(FR-LAB, allocB, vaultB)` and FR-LAB's `setFlags(21)` = `F_SPLIT | F_KEEPER | F_FREEZE_BIAS`
(`setFlags(5)` would unfreeze the head bias, `setFlags(4)` would also drop split mode), before FR-LAB's `lockConfig`
(after it, a public `FlagsSet` event, reported, PREREG D-8). FR then sets `FLAG_KEEPER` on material publishes only, so
the store never runs the allocator for a publish sent while the gate is closed. The commands, and how to read the bits
back from `FlagsSet` and `exportState().freezeBias`, are in section 0.4 (O1's fail path).

**O2, TickContinue with a data word** (`script/00_SpikeTickContinue.s.sol`, v1.2 build plan section 4). Lasna only;
needs no other deployment. A probe on Cron100 emits, per tick, two self-subscribed
`TickContinue(uint64,uint8,uint256)` logs (v1.2's topic0 `0x2bdc423a…`) whose data word is
`keccak256(probe, tick, hop)`; on receipt it checks the word and burns about hop C's gas (180k, hop 1) or hop A's
(290k, hop 2). Ten ticks (about 18 minutes) give 20 deliveries; after the last tick it tries to unsubscribe its own cron
from inside `react()` (`CronReleased(true|false)` records whether Lasna allows that).

The commands are in section 0.4 (O2).

Pass: `received` = 20, `bad` = 0, every `Received.burned` at least 180,000 (hop 1) or 290,000 (hop 2). Funding 1.5 lREACT;
about 0.9 is spent (20 continues and 10 cron reactions at 112 gwei); `stop` returns the rest less 0.05. Fail: stop;
v1.2's split mode is not deployable as specified (build plan: escalate; the fallback packs `yPacked` into storage).

Run on Lasna on 2026-12-03 and passed (section 0): Cron100 ticks 1–10, `received` = 20, `bad` = 0, the least burned
183,113 (hop 1) and 293,357 (hop 2), about 832,578 gas available at the entry of each reaction, and both deliveries of
each tick in one Lasna block, two blocks after the tick's Cron100 log. Stopped with `PHASE=stop` (cron off, 0.05 lREACT margin left), so split mode keeps
its `TickContinue` data word and the storage fallback is not taken.

**S0.3, mainnet path** (`script/00_SpikeMainnetPath.s.sol`, `deploy/mainnet.json`): `PHASE=reactive` (1597), then
`PHASE=base` (8453), then `PHASE=configure` (1597); measure for 24 h; `PHASE=stop`. Record event counts, REACT burn and
Cron100 → Base latency (`ProbeAck.landedAtMs` against the Reactive block time) in `docs/`.

## 9. Mainnet shadow (v1.2 commands in section 0.4, O5)

v1.1's four phases became six in v1.2, with two script contracts so that only `PHASE=reactive` deploys FR's
libraries: `PHASE=base`, `PHASE=reactive` (`DeployMainnetReactive`; it needs `FR_MAIN_DAYS` or `FR_MAIN_FUND_WEI`),
`PHASE=source`, `PHASE=mirrors` (no broadcast), Commit `GROUP=main`, then `PHASE=init`. v1.1's `deploy/mainnet-init.json`
no longer exists: `PHASE=mirrors` writes FR-MAIN's InitState to `reports/mainnet/fr-main.initstate.json` (FR-LAB's
warm-start model, the three markets' totals and the Aave rate read at block b0, no board), and `PHASE=init` installs it
with `initState(stateHash, state)`, which reverts unless the hash matches. Publish the b0 check (`eth_call` of
`market(id)` at b0 against `slotState`) with the address list.
