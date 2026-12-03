# Foresight

**Foresight watches the supply runs that the Reactive team's unmodified Morpho Vault V2 allocator never reacts to, and
can poke the team's own scheduler; an on-chain learner will be scored against a tuned rule, in public, on Reactive
mainnet.** In the sketch, the arm that helped is our own strategy contract (ForesightStrategy) in its static mode, with
no forecast and no AI (lab arm C2). It had the least stuck time in our simulations while holding 0.8 to 1.0 pp more
idle cash than the team's bot, which is not a win by our pre-declared rule (S0.1c).

> **On chain today (On-chain test, S0.2):** our test contract, inside its own `react()`, pokes the team's unmodified
> scheduler, whose callback reaches the team's allocator. Loop 1:
> [ping, Base Sepolia](https://sepolia.basescan.org/tx/0xec16008f9ad0655fdcb57b55fe7f6fd5281c8f65e9c0b328ef32500efb20f754) → [poke and the scheduler's request, Lasna](https://lasna.reactscan.net/tx/0xc6bf1ec28b500895470afd05b019f84ca1241b38b4f7bc2f2f373917633c6476) → [the allocator's callback, Base Sepolia](https://sepolia.basescan.org/tx/0xd6a1f9a6c2555097779a87b05c4848e166f8fb02b7b5bcb045de3e8d20443d7c) → [the scheduler's ack, Lasna](https://lasna.reactscan.net/tx/0x647f959a174a713696fb82afbeeaf7a664f1ad9106dfe5ed4d766d282d13d053).
The team allocator answered `NoOp` or `Cooldown`, so no funds moved; 10 of 10 poked loops passed (pass mark: 10 of 10).

> **Also on chain (On-chain test, O2):** v1.2's reactive contract splits each tick into hops, chained through its own
> `TickContinue` event, which carries a data word. On Lasna a probe contract did this on 10 cron ticks: 20 of 20
> deliveries arrived with the word intact, and each reaction burned at least the gas of the hop it stood in for
> ([probe](https://lasna.reactscan.net/address/0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3),
> [deploy](https://lasna.reactscan.net/tx/0xd939def5145f37124d76132a384405cdd76246018ca3c7f13ae5417768d312cf),
> [stop](https://lasna.reactscan.net/tx/0xd7c7f78511d1f34a9b3ee8ab265d9b28459a5f0fcbb91be4687960cab1a96ba0)). Like
> S0.2, it checks transport only.

**Status at `f4baa35` (2026-12-03).** The v1.2 contracts and their Foundry suites are in this repo and pass, the full
loop on v1.2 and the closed-gate tests among them ([Build, test, check](#build-test-check) has the counts). The
TypeScript twin reproduces the warm start's hashes; its publish path is not covered yet. On chain at `2f94bf3`: our
vault side and the team's allocator on Base Sepolia, and the two tests above, both passed and since wound down (S0.2's
test scheduler paused and back with our deployer key; O2's probe stopped). Not deployed yet: the v1.2 reactive
contract, the on-chain replay and the mainnet instance. Every row below says where its result comes from. The v1.1
build and its results are kept under [Earlier configuration (v1)](#earlier-configuration-v1-2026-12-02).

## Run it

```bash
make demo-loop
```

`make demo-loop` runs one whole loop in Foundry with no wallet, RPC or tokens (forecast → store → ack → poke of the
team's unmodified scheduler → the team's allocator → `RebalanceProcessed`) and prints the loop's event hash chain
under the header "synthetic fixture, relaxed gate: a harness check, not the Mini's configuration": a synthetic tape
with the gate relaxed so that it opens (`DemoOpenGateFixtureTest` in `test/integration/Demo.t.sol`). It needs the
submodules (`git submodule update --init --recursive`), and the first `forge build` takes several minutes (via-IR);
later runs reuse it. Then:

```bash
make test
```

`make test` runs the Solidity and TypeScript suites (after `npm ci`). After the pre-registration freeze, `make demo`
replays the KelpDAO crunch window in Foundry from the committed state and prints the event chain and every plan
difference; until then it exits with a message. Also read-only or local: `npx tsx ops/loops.ts` reads every S0.2 loop
on Lasna and Base Sepolia with each transaction hash, and `make warmstart` replays the July tuning tape in Foundry and
writes the three warm-start files (`make warmstart-check` reruns it and compares them byte for byte; what it prints is
an in-sample replay of the tuning set, not a result).

## In one minute

- **The gap.** The team's allocator never reacts to other lenders leaving its markets (D9); with its shipped config it
  reacts to the vault's own flows and a 4.8 h heartbeat.
- **The fix, with no AI.** Foresight watches those withdrawals with a self-influence guard and pokes the team's own
  scheduler, unmodified, at most once per its 12-minute minimum gap; in the v1.2 design a closed gate never pokes.
- **What the sketch showed** (S0.1c). Reacting alone did not reduce stuck time. Our strategy contract's static floor,
  with no forecast, had the least, at 1.0 pp more idle cash: not a win by our pre-declared rule.
- **What the AI changes** (S0.1c, S0.1e). The ensemble is not distinguishable from the tuned rule; in our bank
  simulation the network, with the linear head, moves the published forecast by a median 7.5 bp.
- **Cost** (estimate, spec §9.3). About 119 REACT a day on mainnet for the ensemble instance, more than twice what a
  rule-only instance would cost.

## Where each result comes from

**Live**: the mainnet instance (Reactive mainnet → Base), a shadow that steers no vault. **On-chain replay**: the
KelpDAO crunch window replayed on Lasna → Base Sepolia through the team's allocator in its shipped config ("the
Mini", a short testnet replay; no claims are drawn from it). **On-chain test**: a testnet check of one mechanism with
no tape (here S0.2's transport and O2's split tick); it says nothing about protection. **Foundry**: our bytecode run
locally against the real Reactive system contract, Morpho and Vault V2. **Twin**: the offline research simulation
(float, except the fixed-point row, a Python recomputation of the chain's arithmetic labelled by its study; on data
every study had seen).

| Label | What | Status, 2026-12-03 | Check it |
|---|---|---|---|
| Live | The mainnet instance: a forward record nobody can tune on | Not deployed yet | — |
| On-chain replay | The Mini: KelpDAO, 2026-04-18 17:35–20:16 UTC, vault A (the team's bot) against vault B (Foresight) | Base Sepolia side deployed; run pending | [`reports/deployments/mini-base.json`](reports/deployments/mini-base.json), [Addresses](#addresses) |
| On-chain test | S0.2: a reactive contract, inside its own `react()`, pokes the team's unmodified scheduler (RR); the RR's callback reaches the team's allocator on Base Sepolia | Of 11 pings, 10 of 10 poked loops closed with a passing status and 1 ping was skipped by our test poker's own min-gap gate (SpikePoker; pass mark: 10 of 10); the allocator answered "nothing to do" or "cooling down" (`NoOp`, `Cooldown`), so no funds moved (S0.2). Then wound down: the test scheduler paused and handed back to our deployer key | [`reports/s02-loops.json`](reports/s02-loops.json), `npx tsx ops/loops.ts`; loop 1 below |
| On-chain test | O2: v1.2's split tick on Lasna. A probe contract, on each cron tick, emits `TickContinue` with a data word to itself from inside `react()`; on each delivery it checks the word and burns about the gas of a hop C or a hop A reaction | Passed, then stopped: over 10 cron ticks, 20 of 20 deliveries arrived with the data word intact (0 bad), both of a tick's deliveries in one Lasna block, two blocks after the tick's Cron100 log; every reaction burned at least its hop's gas (the least burned: 183,113 against hop C's 180,000 and 293,357 against hop A's 290,000; On-chain test, O2) | [`reports/deployments/spike-o2.json`](reports/deployments/spike-o2.json); probe [`0x61C695eC…E3B55d3`](https://lasna.reactscan.net/address/0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3), [deploy](https://lasna.reactscan.net/tx/0xd939def5145f37124d76132a384405cdd76246018ca3c7f13ae5417768d312cf), [stop](https://lasna.reactscan.net/tx/0xd7c7f78511d1f34a9b3ee8ab265d9b28459a5f0fcbb91be4687960cab1a96ba0) |
| Foundry | The full loop: forecast → store → ack → poke of the team's scheduler → team allocator → `RebalanceProcessed` | Passes on v1.2 at `f4baa35`: the full loop (`test/e2e/FullLoop.t.sol`) and the closed-gate tests (`test/reactive/ClosedGatePoke.t.sol`: no poke at the send, at the ack or on a resend once the gate is closed), in the default suite; counts under [Build, test, check](#build-test-check) | `make demo-loop`, `forge test --match-path 'test/e2e/*'` |
| Foundry | Per run, the vault is at least as liquid as the team's bot would have left it from the same state | A fuzz property through the team's real `_shape` and `execute`, within the test's rounding allowance (`ROUNDING = 12` wei); it runs at the repo's default fuzz depth in `make test`, and no deeper run is recorded | [`docs/vault.md`](docs/vault.md) §2.3, `test/vault/ForesightDominance.t.sol` |
| Foundry | The team's contracts run unmodified | Bytecode equals the pinned submodule's own build (immutables masked); on-chain diff pending | `test/integration/TeamBytecode.t.sol` |
| Twin | The research results below | Done; every number carries its study | [S0.1c](docs/research/S0.1c-ensemble-report.md), [S0.1d](docs/research/S0.1d-floor-report.md), [S0.1e](docs/research/S0.1e-v12-tooling.md) |

S0.2 loop 1 (all ten are printed by `npx tsx ops/loops.ts` and recorded in
[`reports/s02-loops.json`](reports/s02-loops.json)):
- Base Sepolia, ping:
  [`0xec16008f9ad0655fdcb57b55fe7f6fd5281c8f65e9c0b328ef32500efb20f754`](https://sepolia.basescan.org/tx/0xec16008f9ad0655fdcb57b55fe7f6fd5281c8f65e9c0b328ef32500efb20f754)
- Lasna, poke and the team RR's request in the same transaction:
  [`0xc6bf1ec28b500895470afd05b019f84ca1241b38b4f7bc2f2f373917633c6476`](https://lasna.reactscan.net/tx/0xc6bf1ec28b500895470afd05b019f84ca1241b38b4f7bc2f2f373917633c6476)
- Base Sepolia, the team allocator's `RebalanceProcessed` (`NoOp`: nothing to do):
  [`0xd6a1f9a6c2555097779a87b05c4848e166f8fb02b7b5bcb045de3e8d20443d7c`](https://sepolia.basescan.org/tx/0xd6a1f9a6c2555097779a87b05c4848e166f8fb02b7b5bcb045de3e8d20443d7c)
- Lasna, the team RR's ack:
  [`0x647f959a174a713696fb82afbeeaf7a664f1ad9106dfe5ed4d766d282d13d053`](https://lasna.reactscan.net/tx/0x647f959a174a713696fb82afbeeaf7a664f1ad9106dfe5ed4d766d282d13d053)

## What we found (Twin)

The details behind "In one minute". The first two are facts about the code; every result after them names its study.

- **The gap, exactly.** The team's allocator runs at most once per 12-minute minimum gap, with a 4.8 h heartbeat (the
  team's [`deploy/example.json`](https://github.com/Reactive-Network/morpho-vault-v2-reallocation/blob/bf6f162/deploy/example.json):
  `heartbeatBlocks: 21600`, `minGapBlocks: 900`; design decision
  [D9](https://github.com/Reactive-Network/morpho-vault-v2-reallocation/blob/bf6f162/docs/architecture.md)).
- **The gate.** The forecast may act only while its recent coverage sits in a band around 90%
  ([`docs/gate.md`](docs/gate.md)). In the v1.2 design a closed gate never pokes, and once the last forecast's
  wind-down has expired at its short time-to-live, the vault runs exactly as the team designed it.
- **Depositors, in the vault sketch** (S0.1c, S0.1d, S0.1e; a rough sketch on data every study had seen; the bank sets
  and terms are defined under the table below):
  - Poking the team's rebalancing strategy (Equalize, which moves liquidity from markets below the vault's target
    utilization to markets above it) on supply runs, with no withdrawable floor, did not reduce stuck time: +199
    stuck-minutes (95% CI −76 to +501; 3 of the 8 episodes that differed favoured the poke), bank-clean 1× (S0.1c).
    Equalize moves the vault's liquidity into the market being drained.
  - A static withdrawable floor that can also pull liquidity back from other markets had the least stuck time: 47
    against the team bot's 331 stuck-minutes at 1× (paired difference −284, 95% CI −560 to −53) and 625 against 1,000
    at 5× withdrawals (−375, CI −724 to −64; less than the bot in 9 of the 10 episodes that differed, exact sign test
    p = 0.021; S0.1c). In the lab it is arm C2, our own `ForesightStrategy` in its static mode, with no forecast and no
    AI; at S0.1c's 1.0 and 0.8 pp more idle (1× and 5×) it is not a win by our pre-declared rule, which allows 0.5 pp
    of extra idle. Stuck time sits in only 2–22 of 398 tapes (at 1×: 2 for the floor, 7 for the bot), so these
    intervals are wide, and at 1× an exact sign test over the episodes that differed is not significant (6 of 7,
    p = 0.125; S0.1e §10).
  - Sizing that floor by our forecast, by the tuned rule's forecast or by current utilization showed no benefit over a
    static floor of the same idle (S0.1d).
- **The AI** (the v1.2 design; its numbers are Twin, S0.1c). Five learners train or adapt inside `react()`: three
  conformal rules, an echo-state network and a linear head. An on-chain Hedge combines them every tick and publishes
  its weights; at the rate chosen on July data it behaves as an equal average (the network's weight stayed at about
  0.20). The ensemble is calibrated and learns online, but in the twin it is not distinguishable from the tuned rule
  on the July holdout and bank-clean. It gives no warning: it looks 8 ticks of 80 s ahead (10.7 minutes), less than
  the team's 12-minute minimum gap between runs (S0.1c), and 633 of 701 bank crunches are faster than one gap (S0.1).
- **What the network changes, measured** (Twin, S0.1e: float, seen data, descriptive). "The network" here is the
  network with the linear head: the effect is the published forecast minus the same mix of the three conformal rules
  alone. In the bank twin it moves the published forecast by a median 7.5 bp (p95 49, max 418), against a 2 pp
  threshold for acting. On the KelpDAO replay the median is 0.5 bp (p95 77, max 210), low because about half of
  KelpDAO's market-ticks are locked at 100%, where the effect is 0 by clamping; without them the median is 16 bp (post
  hoc). Removing the network changes 14 of 3,206 run plans on the bank twin and 0 of 26 on the KelpDAO replay; next to
  that, 643 of 2,248 and 5 of 22 material publishes flip, counted against the last published value, which includes
  the network (144 of 2,248 against its own last value, post hoc). Before the KelpDAO locks it pulled the forecast down
  on two of the three markets (median −16 and −9 bp).
- **Cost** (estimate, spec §9.3): about 119 REACT a day on mainnet for the ensemble instance; a rule-only instance
  would cost about 51. In our bank simulation the network moves the forecast by a median 7.5 bp (S0.1e).

Loss ratios compare quantile losses; a ratio below one favours the first predictor, and a 95% CI that includes one is
a tie. Every row names its study; all are float, on data an earlier study had seen, except the fixed-point row, which
recomputes the chain's arithmetic in Python.

| Question | Answer | Numbers (95% CI) | Study |
|---|---|---|---|
| Does the network alone do better than a well-tuned conformal rule? | No: every CI includes 1 | July holdout 0.969 [0.930, 1.009], bank-clean 1.005 [0.993, 1.015], bank-causal 0.978 [0.951, 1.005] | S0.1c §3 |
| Does the ensemble? | Not distinguishable from the tuned rule on the July holdout and bank-clean | July holdout 0.985 [0.968, 1.004]; bank-clean 1.005 [0.998, 1.012] (week blocks [0.990, 1.016]) | S0.1c §3, S0.1e §2 |
| Does learning online help? | Against its own frozen copy, yes. The frozen copy is worse than the tuned rule, so online learning brings the ensemble back to the rule's level; it does not add skill over it | ensemble / frozen copy 0.943 [0.934, 0.950] on bank-clean (5.7% lower loss; week blocks [0.931, 0.953]); the network alone 0.797 | S0.1c §4, S0.1e §2 |
| Is the published forecast calibrated? | Yes, as every predictor with a conformal correction is: it is the license to act, not evidence of skill, and the license mostly tracks the market regime | coverage 0.903–0.905 on every out-of-sample set (target 0.90); the tuned rule's gate agrees with ours 84–90% of the time | S0.1c §5, S0.1e §5 |
| Does the Hedge move weight between learners? | No: at the July-tuned rate it is an equal average | network weight mean 0.201–0.207 (equal share 0.20); a faster Hedge (β = 30) went winner-take-all and was worse on July (1.015 against 0.968 × the tuned rule) | S0.1c §1, §3, §6 |
| How much does the network move the published forecast? | Little, against a 2 pp threshold for acting | median 7.5 bp (p95 49, max 418) on bank-clean; on KelpDAO 0.5 bp because half its market-ticks are clamped at 100% (16 bp without them, post hoc); run plans changed 14 of 3,206 (bank) and 0 of 26 (KelpDAO), material publishes flipped 643 of 2,248 and 5 of 22 (declared definition) | S0.1e §3, §4 |
| Is the gate open when crunches start? | Less often than otherwise: it is a revocable license, not a warning | open at 41.5% of 398 bank-crunch onsets, against 63% over the same episodes; on KelpDAO, in the float twin, open 19:26–20:22 UTC with July's coverage window carried (disclosed) and 19:18–20:15 when the gate starts with no carried history; the replay check of the fixed-point gate in Foundry (`make reproduce`) has not run | S0.1e §5 |
| Does the chain's fixed-point arithmetic reproduce the float twin? | No, twice. Our first fixed-point check of the ensemble, declared against spec D24, missed its tolerances: clamping every learner's forecast at 100% made the published forecast sit just under markets locked at 100%. After seeing this we changed the design, post hoc and disclosed (spec D43 and D44): a forecast may exceed 100% inside the chain, which scores and publishes it capped at 100%. Rerun post hoc under that design, the check missed its tolerances again, while the gate's crunch window held | Declared (spec D24): the ensemble's coverage on the KelpDAO replay fell from 0.903 to 0.833 in our Python recomputation of the chain's arithmetic. Post hoc (spec D43+D44): coverage 0.901 against 0.903 in float, within its 0.2 pp tolerance, but the ensemble's L90 is +0.22% on july-train and +0.11% on KelpDAO against a 0.1% tolerance, and its e-process path is off by up to 0.27 in log10 E against a 0.05 tolerance. Nothing was re-tuned | S0.1e §9 (chain-semantics recomputation, spec D24, seen data, descriptive); S0.1e §14, §16 and `parity_d43.json` (S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)) |
| Does reacting to supply runs alone protect depositors? | No | +199 stuck-minutes [−76, +501], bank-clean 1×; 3 of the 8 episodes that differed favoured the poke | S0.1c §8, S0.1e §10 |
| How soon does our trigger run the vault after a crunch starts? (no AI) | About a minute after a market's utilization crosses 95%, usually after it has reached 99%; reacting sooner did not reduce stuck time. The trigger acts after the move; it is no forecast and no protection | median 1.3 minutes to the first run, against 61 with the team's shipped config (a figure set by the simulated depositors' own two-hourly withdrawals); in 85% of crunches the first run still came after the market reached 99%; +152 stuck-minutes against the unpoked bot, 3 of the 8 episodes that differed favoured the poke, p = 0.73. The ungated trigger, as in the lab's trigger-only arm; in the gated vaults a poke also needs an open gate, open at 41.5% of bank onsets (S0.1e §5) | S0.1e §10, §11 |
| Does a withdrawable floor? | It had the least stuck time, at an idle cost; not a win by our pre-declared rule; the intervals are wide | floor minus bot: −284 [−560, −53] stuck-minutes at 1× (47 against 331, +1.0 pp idle) and −375 [−724, −64] at 5× (625 against 1,000, +0.8 pp idle); stuck time in only 2–22 of 398 tapes; at 1× an exact sign test over the differing episodes is not significant (6 of 7, p = 0.125); the same floor without pull-back had 152 stuck-minutes at 1×. At 5× the pull-back's difference (−384, 8 of 8 differing episodes, p = 0.008) compares two static floors on seen data; it is not a forecasting result | S0.1c §8, S0.1e §10 |
| Does sizing that floor by a forecast help? | No benefit shown over a static floor of the same idle; the test had little power at 1× | with the configuration held fixed (post hoc), current utilization gave the same stuck-minutes as either forecast with 0.12–0.36 pp less idle | S0.1d |
| Does the forecast give warning? | No | horizon 8 ticks of 80 s (10.7 min); 633 of 701 bank crunches go from below 95% to at least 99% utilization faster than one 12-minute gap | S0.1c §9 (H = 8), S0.1 (crunch speeds) |

The bank: bank-v0, 702 mined stress episodes from Ethereum Morpho and Aave WETH markets. **bank-clean** keeps the 687
that do not overlap the July tuning data (398 calendar clusters; overlap-free, not causal); **bank-causal** keeps the
195 that start after it (135 clusters). Each study pre-declared its variants and verdict rules before loading its test
sets, but every set here had been seen by an earlier study; the clean test is the forward mainnet record.

Terms used above, as the studies (S0.1c, S0.1e) use them. **The July holdout**: July 2025 data kept out of tuning. **A
tape**: one replayed stress episode. **Stuck-minutes**: minutes that depositors' exit requests waited unserved, summed
over requests and episodes. **1× and 5×**: the simulated depositors' withdrawals as replayed, and scaled five times. **A
material publish**: a forecast that moved by at least 2 percentage points since the last publish, or a change of the
gate; only these can lead to a poke, and in the v1.2 design only while the gate is open (the trigger-only arm E has no
gate), both when the forecast is published and when the store acknowledges it (the wind-down published as the gate
closes is not material). **Market-ticks**: one market at one 80-second tick. **The bank simulation (bank twin)**: the
research simulation run over the bank's episodes.

## Read the AI in two minutes

- The network: [`src/brain/ReferenceBrain.sol`](src/brain/ReferenceBrain.sol), the readable reference. The on-chain
  brain's six kernels match it bit for bit in the differential tests (`test/brain/Differential.t.sol`), which pass on
  the v1.2 build at `f4baa35`.
- The gate, in plain words: [`docs/gate.md`](docs/gate.md).
- The Hedge update: [`src/reactive/lib/ForesightScore.sol`](src/reactive/lib/ForesightScore.sol) (v1.2; its Foundry
  tests, `test/reactive/Hedge.t.sol` and `Score.t.sol`, pass at `f4baa35`).
- What a run holds back: our strategy contract (`ForesightStrategy`) cuts the team bot's allocations outside the
  liquidity market until a forecast-based withdrawable amount reaches a floor; after every run the vault is at least
  as liquid as the team's bot would have left it from the same state ([`docs/vault.md`](docs/vault.md) §2.2, §2.3).
- The studies: [S0.1c](docs/research/S0.1c-ensemble-report.md) (the ensemble),
  [S0.1d](docs/research/S0.1d-floor-report.md) (the forecast-sized floor), both negative where it matters, and
  [S0.1e](docs/research/S0.1e-v12-tooling.md) (the network's measured effect, the gate at crunch onsets, the
  fixed-point check, the vault sketch with our trigger, and how soon the vault runs).

<!-- claims-lint:top-end -->

---

## Who holds the key, and how is it limited?

| Key / actor | Can | Cannot |
|---|---|---|
| FR-LAB's owner | Configure FR-LAB, **including the tier gate's thresholds, the learning rates and the initial state** (`setTierParams`, `setModelParams`, `setEnsParams`, `initState`: each emits a public event) until the one-way `lockConfig()`; `rrCall` on RR-B (curator-equivalent over vault B's scheduler only); pause it | Through FR-LAB: touch vaults A, C2, D or their schedulers; move funds; change any cap; make vault B less liquid than the bot's executable plan. After `lockConfig()`: open the gate. (In the lab every role is one key: see the last row) |
| FR-LAB itself (the ensemble) | Publish clamped q90s for B's three markets (TTL ≤ 15 min); after a Stored or Clamped ack of a material publish, poke RR-B **only while its gate is open (when it publishes and when the ack arrives) and only if RR-B is idle** (no request in flight, no failures or attempts, its min gap passed); the wind-down it publishes as its gate closes never pokes | Choose amounts or markets; skip the allocator's cooldown, maxMove, reserve or headroom; pre-position liquidity unless EARNED (a second tier that, in the twin, opened on KelpDAO only after the crunch, on bank-causal after 39 days, and never on the July holdout or bank-clean, S0.1c) |
| `ForecastStore` owner | Allow or revoke a source (revocation = the bot plan at the next run); set `maxTtl` ≤ 1 day | Write or edit a forecast (only the callback proxy carrying an allowed rvmId) |
| RR-AC (control arms A, C2) | Nothing but the team's own triggers: it is owned by `RevivableLock`, whose only function, `revive()`, settles its debt (anyone may call it) | Be reconfigured or steered by anyone |
| The allocators' owner (curator) | Everything in the team's table (their `docs/architecture.md` 6.1) | — |
| Anyone | Move mainnet features with real, costly flows; `revive()`, `coverDebt()`. **Emit a lab vault's `Withdraw` event for free** (`withdraw(0, vault, self)` needs no token and no share), each a paid reaction of the team RR scheduling that vault: enough of them drain an RR into debt. Bounded by RR headroom, `ops/health.ts` burn-rate and debt alerts, and the revive / coverDebt runbooks | Hold lab tokens (so: supply, borrow or repay on the clone markets, or deposit); `forceDeallocate` an arm's funds (non-zero penalty on every lab vault); call `setForecast`, `poke` or `rebalance` |
| The callback proxy's owner and operators | Deliver callbacks, and therefore (they submit the rvmId word, and the owner can upgrade the proxy) write as any allowed source or trigger a run as RR-B/RR-D | Exceed what a source can do: the strategy's caps, the TTL and revocation still bind (as in the team's own trust table) |
| The lab operator key (`--account deployer`) | **Holds every lab role today**: FR-LAB and FR-BASE owner, ForecastStore owner, owner of all three allocators, curator of every vault (timelock 0), TapeDriver and PreRegistry owner; so it can change caps or strategies of A, C2, D and steer the replay | Act unseen: every admin action is an on-chain event, and "zero admin events inside the official window" is the control. Before the official window, allocator ownership and curatorship move to a separate key or multisig with a non-zero vault timelock ([`docs/operations.md`](docs/operations.md)) |

**Who can poke.** After `lockConfig` nobody can open the gate. The operator can still call `rrCall` on RR-B; any such
call in a window is a public event, reported (zero expected). To be poked, the team's RR is owned by FR; the upstream
note proposes a minimal "poker" role so that no ownership transfer is needed.

**Worst case.** Per run, the vault is at least as liquid as the team's bot would have left it from the same state. A
poke can make the team's strategy run sooner than its own schedule would, at most once per its minimum gap and only
while the gate is open; our arm E shows that sooner runs of plain Equalize can hurt; B and D apply a 15% floor on those
runs. A closed gate never pokes. The per-run guarantee compares with the bot's run from the same state, not with the
bot's own schedule; D41's property test has not been run, so no bound beyond the per-run guarantee is claimed. A wrong
forecast can also make TRIM withhold the bot's allocations, which costs yield; the exposure ends at the forecast's TTL
or at revocation. Details: [`docs/architecture.md`](docs/architecture.md) §6 and [`docs/vault.md`](docs/vault.md) §3.

**Safety rail** (Foundry, spec D37's sabotage test). If the network breaks, the coverage gate is what stops the vault
acting on it: in a Foundry test with a broken network the gate left CALIBRATED for CLOSED after 30 ticks, and the
echo-state network's Hedge weight fell below 5% only after 162–189 ticks, depending on the market
([`reports/sabotage.json`](reports/sabotage.json); a synthetic fixture, not a tape; D37 sets no pass threshold).

## How it fits together (design; the status table above says what is deployed)

```mermaid
flowchart LR
 E["Ethereum Morpho M1, M2, L + Aave WETH"] --> FM["FR-MAIN (Reactive mainnet, shadow)"]
 FM -- setForecast --> SM["ForecastStore (Base)"] -- ForecastAck --> FM
 subgraph LAB["Lab: Lasna + Base Sepolia (REPLAY of mainnet)"]
  TD["TapeDriver: byte-identical mainnet logs + TapeTick truth"]
  FL["FR-LAB (the ensemble, gated)"]
  FB["FR-BASE (the tuned rule, same gate)"]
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

Every tick runs in three hops: commit the forecast, then score and publish, then learn. Two tiers: **CALIBRATED** (the
forecast's recent coverage sits in a band around 90%, with enough labels and a minimum loss) may only TRIM; **EARNED**
(an anytime-valid e-process of the ensemble against the tuned rule reaches 10) may also PREPOSITION capped liquidity.
FR-BASE runs the identical gate on the tuned rule alone. A downgrade winds down; an expired, closed or unreadable
forecast is the bot's plan, exactly. Spec: [`docs/spec-v1.2.md`](docs/spec-v1.2.md) (over
[`docs/spec.md`](docs/spec.md) v1.1); pre-registration, frozen at F1 (`eedcf1e`, 2026-12-03): [`docs/PREREG.v1.2.md`](docs/PREREG.v1.2.md), its sha256 in
[`reports/prereg/v1.2.sha256`](reports/prereg/v1.2.sha256).

## Internal names

| Name | Meaning |
|---|---|
| the ensemble (HALLA) | a per-market Hedge over the five learners below, plus an ensemble conformal correction (ACI); the published forecast |
| the tuned rule (CPg = CP1) | the best single conformal rule tuned on July data (an offset on current utilization, ACI step 2.5·10⁻⁴) |
| CP2, CP3 (= CP\*) | the same rule at ACI steps 5·10⁻⁴ and 10⁻³ |
| ESN | the echo-state network: a 32-unit reservoir with an NLMS quantile head |
| LIN | a linear head on the same core features |
| G1 | the CALIBRATED rule: coverage band over 8 blocks, label floor and loss floor, no loss-ratio test |
| b-cov, "July coverage carried" | the warm start: FR-LAB's state after July, computed in Foundry; the July coverage board is carried, the e-process starts fresh |
| TAPE-TEST, DEMO | the kinds of a replay of a seen tape (KelpDAO) and of the Mini; neither is ever claim evidence |
| the Mini | the on-chain replay: KelpDAO ticks 250–370 (17:35–20:16 UTC) replayed at 1× on Lasna → Base Sepolia from FR-LAB's state at the end of tick 249, vault A (team bot) against vault B (Foresight), with the team's shipped `watchMarkets: []`; no claims |
| TRIM, PREPOSITION | what `ForesightStrategy` may do to a run: TRIM cuts the bot's allocations outside the liquidity market until the forecast withdrawable reaches the floor (needs CALIBRATED); PREPOSITION also adds capped deallocations (needs EARNED) |
| Equalize | the team's `EqualizeUtilizationsStrategy`: moves liquidity from markets below the vault's target utilization to markets above it |
| `NoOp`, `Cooldown` | `RebalanceProcessed` statuses of the team allocator: nothing to move; inside the allocator's cooldown (600 s with the team defaults) |
| FR-LAB, FR-BASE, FR-E, FR-MAIN | instances: the ensemble in the lab (arm B), the tuned rule in the lab (arm D), trigger only (arm E, Foundry), the mainnet shadow |
| Arms A, E, C2, D, B | the team bot; the bot poked on supply runs; a static floor with pull-back; the tuned rule with gated TRIM; the ensemble with gated TRIM |

## Addresses

**Base Sepolia (84532), the Mini's vault side** ([`reports/deployments/mini-base.json`](reports/deployments/mini-base.json)):

| Contract | Address |
|---|---|
| ForecastStore | `0x6961d8c49bd5cD9c1Ce8f02352bFcA638ab7ad75` |
| ForesightStrategy | `0xA1351E534292287b4140f9c4495C37C9D6996A43` |
| Team Equalize strategy | `0xD05FEFE8734eDb828E5F9cB1ea3aa874ee5C43c6` |
| Team ReactiveAllocator (arms A, C2), vault A | `0xC3E8fe5932f19904c04bcF28dE409a1b556348d1` |
| Team ReactiveAllocator, vault B | `0x6b350aDc35A094cACA440E7a6165df43ee5680C6` |
| Vault A (team bot) | `0xd3c461F4fe3584DEA1172794F1450E07D25656eb` |
| Vault B (Foresight) | `0x6e35DB90d9B28381511Cd3FdcDCaF03b4A67bE03` |
| TapeDriver | `0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583` |

**S0.2 nested poke** ([`reports/deployments/spike-s02.json`](reports/deployments/spike-s02.json)): SpikePing on Base
Sepolia `0x52397CAf51910F18e7D5F2502c6B758961b039e5`; on Lasna, SpikePoker `0x4E50d2A1a5EB127033d2dd69dDA8B91ed0354678`
and the team's ReallocationReactive `0xD99A08E72be2437d73f11AAcc8965Da2c78064e0`; it targets the vault-B allocator
above. Wound down after the test (`2f94bf3`): that ReallocationReactive is paused and owned by our deployer key again.

**O2 TickContinue probe** ([`reports/deployments/spike-o2.json`](reports/deployments/spike-o2.json)): on Lasna,
`0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3`, stopped after its ten ticks (cron off; the rest of its funding returned
less a 0.05 lREACT margin).

Mainnet and the v1.2 reactive contracts: not deployed yet. Public constants the deployment uses (callback proxies,
canonical Morpho and Vault V2 factories, the tape markets) are in [`docs/operations.md`](docs/operations.md) §1.

## Limits

- **Externality.** Foresight does not create liquidity: TRIM withholds supply from crunching markets and PREPOSITION
  takes capped liquidity, so part of a Foresight vault's exits is paid by other lenders. Floors that rise with
  utilization hold back more than a static floor of equal idle (S0.1d). The meter reports the exogenous shortfall per
  arm.
- **No edge against the tuned rule** (above). The forward mainnet record and new bank episodes are the only clean test.
- **No lead time.** 633 of 701 bank crunches are faster than one scheduler gap (S0.1); the forecast only sizes what a
  run holds back.
- **The research numbers are float.** Our first fixed-point check of the ensemble missed its tolerances (declared,
  spec D24). After a design change made post hoc (spec D43 and D44: a forecast may exceed 100% inside the chain, which
  scores and publishes it capped at 100%), the rerun, also post hoc, missed them again (S0.1e (chain-semantics
  recomputation, spec D43+D44, seen data, descriptive; POST HOC); the fixed-point row of "What we found"). No parameter
  was re-tuned.
- **The team's RR often runs on its own triggers first,** so many pokes are skipped by design: Foresight never
  overrides the RR's schedule.
- **The lab is a replay.** Carve-out seeding, the run-demand rule, the interest true-up and the depositor stand-in are
  builder choices, switchable and bounded by the null-vault rehearsal.
- **One lab key** holds every lab role until the hand-over (table above). Zero-asset `Withdraw` events can drain any
  RR into debt, the team's included.

## Differences from the bot (Morpho's reallocation bot and the team's port)

| Bot / team port | Foresight | Why |
|---|---|---|
| Acts on current utilization | Sizes what a run holds back by a forecast q90, gated by on-chain calibration | Sizes what a run holds back; the studies found no lead time and no gain over current utilization (S0.1c, S0.1d) |
| Never reacts to other lenders' Supply/Withdraw (D9); reacts to the vault's own flows and borrower-side events if watching is on | FR watches the *mainnet* Supply/Withdraw stream with a self-influence guard and pokes RR on a material forecast change while its gate is open | A supply run otherwise reaches the scheduler only through the vault's own flows or the heartbeat |
| Equalize may move the vault's liquidity into hot markets | TRIM cuts the bot's allocations outside the liquidity market until the forecast withdrawable reaches the floor; it acts only when there is a shortfall | Withdrawals come only from idle + the liquidity market |
| — | Everything else is the team's: snapshot, `_shape`, cooldown, maxMove, reserve, headroom, execution, retries | Zero lines changed |

## Build, test, check

```bash
git submodule update --init --recursive
npm ci
forge build
forge test
npx vitest run
npx tsx ops/claims_lint.ts
make demo-loop
make warmstart
make warmstart-check
npx tsx twin/warmStart.ts --check --tape reports/tmp/warmstart-july-train
script/verify_team_bytecode.sh
```

**At `f4baa35` (2026-12-03), Foundry and the other suites:** `forge test` (default profile) 556 passed, with 3 skipped
that need an environment variable; the reactive profile 286 of 286; `npx vitest run` 252 passed, 3 skipped; the app's
tests (`npm --prefix app test`) 105; the research's v12 Python suite 115; the claims lint 0 findings. Among them: the
full loop on v1.2 (`test/e2e/FullLoop.t.sol`), the closed-gate tests (`test/reactive/ClosedGatePoke.t.sol`) and the
brain's differential tests (`test/brain/Differential.t.sol`).

- `forge build`: Foundry 1.x, solc 0.8.29+ (0.8.35 resolved), cancun, via_ir; the first build takes several minutes.
  `forge test` runs every package, the end-to-end tests on reactive-test-lib (omni).
- `npx vitest run`: the TypeScript suites (brain kernels bit-exact with ReferenceBrain, the generator, the tape tools,
  ops).
- `npx tsx ops/claims_lint.ts`: the claims lint (spec v1.2 §11) over the judge-facing text; it also runs in CI.
- `make warmstart`: about 82 s, no key, no RPC. It replays the July tuning tape in Foundry through FR-LAB, FR-BASE and
  FR-E and writes `reports/warmstart/` (the three InitState files, their hashes, a summary and the tape's hashes).
  Every number in `reports/warmstart/summary.json` is an in-sample Foundry replay of the tuning set, not a result.
  `make warmstart-check` runs it again into `reports/tmp/` and compares every file byte for byte.
- `twin/warmStart.ts`, a TypeScript replay of the july-train warm start, gives the same stateHash, modelHash and
  weightsHash as `make warmstart` for FR-LAB, FR-BASE and FR-E (REPLAY, not live); its publish path is not covered
  yet. The command above (about 25 s; `make twin-check` prepares the tape itself) reads the tape `make warmstart`
  prepared and writes its comparison to `reports/twin/warmstart-check.json`, the committed record, which a rerun
  rewrites unchanged. Since it does not replay the publish path, spec §10's FR-level twin check (R12) stays open: the
  FR state is computed by the identical bytecode in Foundry, and the brain kernels are bit-exact with ReferenceBrain.
- `make demo-loop`: the synthetic fixture with a relaxed gate, one whole loop and its event hash chain (see "Run it");
  a harness check, not the Mini's configuration. `make demo`, `make mini-state` and `make mini` wait for the
  pre-registration freeze. `make mini-state-fixture`, `make mini-fixture` and `make demo-fixture` run the Mini's
  pipeline on the synthetic fixture now, into `reports/tmp/fixture-window/`; under the Mini's own gate the fixture's
  gate stays closed, so they show no loop.
- `script/verify_team_bytecode.sh`: our build of the team's contracts equals the pinned submodule's standalone build;
  with `RPC_URL` and `DEPLOYMENT` set it compares a deployment instead ([`docs/operations.md`](docs/operations.md)).

**The site** (`app/`: the overview, the live page and the pre-registration page). `npm --prefix app run build`
writes `app/dist/`, which any static host can serve. `.github/workflows/pages.yml` publishes it to GitHub Pages on a
push to `main`; it does nothing until the repository is public and Settings → Pages → Build and deployment → Source is
set to **GitHub Actions** ([`app/README.md`](app/README.md)).

Deployment, funding, monitoring and runbooks: [`docs/operations.md`](docs/operations.md). Design:
[`docs/architecture.md`](docs/architecture.md). Build plan: [`docs/design/v1.2-build-plan.md`](docs/design/v1.2-build-plan.md).

## Earlier configuration (v1, 2026-12-02)

Everything in this section is from the v1.1 build and the v1 research configuration (H = 12, the earlier reservoir,
all ten features, a fresh scoreboard). It is kept as the record of that configuration. The v1.2 results above replace
it; none of its numbers are v1.2 numbers.

### What v1.1 proved, as of 2026-12-02

| What | Status | Evidence |
|---|---|---|
| A callback requested by an RC that another RC's `react()` called is delivered, with rvmId = the inner RC | Observed on Lasna → Base Sepolia (third-party transactions, read-only) | spec v1.1 §1 (`0xf1aecfbc…` → `0x4bcb4755…`) |
| The full loop: tape log → FR react (hops) → setForecast → ForecastAck → poke of the team RR inside the same reactive tx → team allocator → ForesightStrategy → `RebalanceProcessed` | **Local** (Foundry, real Omni system contract and proxy, real Morpho and Vault V2) | `test/e2e/FullLoop.t.sol` |
| Lost callback, Stale, wind-down, Cooldown, skipped poke, debt (RC and store) | **Local** | `test/e2e/UnhappyPaths.t.sol` |
| Cold setForecast at the live proxy parameters (extraGas 80k, maxCharge 50k, ×1.1) within 600k | **Local**: 182,678 gas | `test/e2e/ColdPublishAndFrames.t.sol` |
| The four-arm KelpDAO experiment | **Local** (`make reproduce`): not the official run | below |
| The team's contracts are unmodified | **Local**: our build = the submodule's standalone build, immutables masked; also on anvil forks after a rehearsal deployment | `test/integration/TeamBytecode.t.sol`, `script/verify_team_bytecode.sh` |
| The deployment runbook (DeployBaseLab, DeployLasna, Wire) | **Rehearsed on anvil forks** of Base Sepolia and Lasna, keyless | `reports/phase1.md` §8 |
| S0.2 nested poke | Then: script ready. It has since run on chain (top table) | `script/00_SpikeNestedPoke.s.sol` |
| July warm-up on chain | Dropped in v1.2: the warm start is computed in Foundry (spec v1.2 D10) | — |

### v1 research twin (S0.1, [`docs/research/S0.1-skill-report.md`](docs/research/S0.1-skill-report.md))

L90 loss ratios with 95% block-bootstrap CIs (blocks of 64 labels, stratified by market). Lower is better for the
first predictor. CP\* was the spec's simple rule then; v1.2 compares with the tuned rule instead.

| Claim (S0.1) | bank-v0 (702 mined stress episodes, 2024–2026) | July holdout | KelpDAO | Verdict |
|---|---|---|---|---|
| Model / CP\* | 1.254 [1.236, 1.273] | 1.120 [1.052, 1.194] | 0.912 [0.686, 1.242] | No edge: worse on the bank, in all 31 markets |
| Model / FROZEN (online learning) | 0.870 [0.860, 0.881] | 0.917 [0.873, 0.962] | 0.666 [0.520, 0.888] | Online better than frozen (across seeds, η and H) |
| Model / LIN (recurrence) | 1.169 [1.156, 1.182] | 1.098 [1.048, 1.153] | 1.001 [0.829, 1.191] | Recurrence did not help in v1. In S0.1c ESN beat LIN on every set (bank-clean 0.944 [0.932, 0.955]); that configuration was chosen after earlier bank results were known |
| Coverage of q90 | 0.895–0.901 pooled on every tape | | | Calibrated, as every ACI-wrapped predictor is |
| E-process reaches 10 (EARNED) | never above 1 on any set | | | Not reachable as specified then |

The 2026-12 review found that S0.1 ran with a reservoir the chain cannot instantiate and with some features defined
differently from the chain; the v2 rerun and S0.1c (the v1.2 numbers above) use the chain's reservoir and features
([`docs/reviews/2026-12-review.md`](docs/reviews/2026-12-review.md)). Features f6, f7, f8 and f10 were designed after
studying KelpDAO; dropping them improved the v1 model on every set, and v1.2 drops them.

### v1.1 `make reproduce` (Foundry, the KelpDAO day 2026-04-18/19)

Default v1.1 parameters everywhere; FR-LAB starts from the persistence initialisation. 100 depositor requests per vault
follow a disclosed stand-in rule: the vault's pro-rata share of the mainnet lenders' withdrawals on the three markets.

| Arm (v1.1) | First-try failures | Stuck minutes | Idle | Withdrawable | Runs executed / no-op |
|---|---|---|---|---|---|
| A: team Equalize (RR-AC) | 3 | 15 | 6.03% | 9.14% | 19 / 46 |
| C2: static floor (RR-AC) | 1 | 7 | 9.37% | 12.38% | 45 / 20 |
| B: Foresight, FR-LAB (RR-B) | 2 | 8 | 6.45% | 9.59% | 19 / 46 |
| D: CP\* + Aave rule, FR-BASE (RR-D) | 0 | 0 | 13.42% | 16.25% | 46 / 20 |

Verdict rule then: **B does not win** (rival D: 0 stuck minutes), and structurally so: with v1.1's evidence floor
(H = 12) FR-LAB's gate could not open on a fresh scoreboard before tick 412, after Aave hit 99% at tick 347 and the
markets locked at 358 and 367; it first opened at tick 503, so B ran the bot plan through the crunch. D had no gate in
v1.1 and held 13.42% idle against B's 6.45%. v1.2 fixes the gate timing (H = 8, a coverage-only gate, the warm start)
and gives FR-BASE the same gate. FR-LAB pokes in this run: 2 sent, 11 skipped because the RR had just run (v1.1). Full
table: `reports/reproduce.json`.

### v1.1 cost (measured)

| Item (v1.1 build) | Measured |
|---|---|
| Tick, split in hops (A, B ≤ 300k each; C only on publish ticks) | 291k + 288k (+ 81k) gas |
| Morpho event (reservoir step) / Aave update | 65–74k / 28k gas |
| ForecastAck + synchronous RR poke | 92k gas |
| Cold setForecast through the live Base proxy (8 ids) | 271,868 gas (limit 600k) |
| Rebalance with Foresight PREPOSITION through the proxy | 806,655 gas (team limit 3.0M) |

Sizes: every artifact under 24,576 bytes (largest then: ForesightReactive 23,362 B). Full tables:
[`docs/architecture.md`](docs/architecture.md) §8 and [`reports/phase1.md`](reports/phase1.md).

## Credits and licenses

Built for the Reactive Omni Buildathon, "Reactive Meets AI" track. **Reactive Network** for
[`morpho-vault-v2-reallocation`](https://github.com/Reactive-Network/morpho-vault-v2-reallocation) (pinned at
`bf6f162`, deployed unmodified), reactive-lib-omni and reactive-test-lib (omni branch); Morpho for Vault V2 and Morpho
Blue. License: MIT ([`LICENSE`](LICENSE)). The team's code is MIT by SPDX header and is used from its pinned
submodule, unmodified; reactive-lib-omni is UNLICENSED and not vendored; Vault V2 and Morpho Blue cores are GPL and
test-only. Details: [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
