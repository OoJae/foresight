# Video script, draft (machine-read)

**Source:** [`docs/video.md`](../docs/video.md) (2:50, three beats), as P7 updated it after the Mini ran on chain
(2026-12-03, phase J). Beat two is on chain: the trace check's miss first, then the gate's opening as one publish loop
with its poke held back, and the run of the team's scheduler that held it back, every transaction from
`reports/mini-onchain.json` (`npx tsx ops/mini_loops.ts`, P5), labelled "On-chain replay" (a REPLAY of Ethereum
mainnet, not live; no claims). The proof wall shows the freeze in git, the PreRegistry commit of the frozen file's
sha256 and the Mini's lock on Lasna. The mainnet instance is not live: 2:25 says its shadow is ready to deploy and not
live yet, and promises nothing. `make demo`
has run (its output, `reports/demo/demo.json`, draws both charts) and `make mini`'s scan listed no differing run, so
1:15 is the honest row, on chain and in Foundry. `video/scripts/build.mjs` reads this file: the voice lines below are
spoken (macOS `say` for the draft) and shown as captions, and every on-screen string comes from the "On screen" table.
Nothing in the composition carries its own copy. Values in braces are read from the repo at build time (the README
lists each one and its file): `{n:ID}` is the `text` of entry ID in `research/v12/prereg_numbers.json` (the on-chain
numbers are its `onchain.*` entries, which the build checks against `reports/mini-onchain.json`), `{kelp:KEY}` the
KelpDAO day's archive reads (spec v1.1, `docs/spec.md` §2), `{mini:KEY}` a count the build takes from
`reports/mini-onchain.json`, `{demo:KEY}` the demo file given to the build (`reports/demo/demo.json`; the synthetic
fixture's only when it is passed), `{prereg:KEY}` the freeze (`reports/prereg/v1.2.sha256`, the frozen file and git),
`{spec:KEY}` a value quoted in spec v1.2 §11 and `{team:KEY}` the team repository at the pinned commit. A sentence that
states a fact about the data in words (the miss, the gate's opening at the rehearsal's moment, the poke held back
because the scheduler had just run, the runs on the team's own triggers, the honest row, the replay's verdict, the
lock before the run) is checked by the build before it is said, and `reports/video/build/checks.json` lists each
check. Internal names stay out (spec v1.2 §11 "Labels"): the on-chain shots say "On-chain replay", never the record's
internal label. The claims lint runs on this file (`npx tsx ops/claims_lint.ts video/script.md`), and the build also
lints the text with every value filled in (`reports/video/build/script.resolved.md`).

A Variant cell, when it is not empty, says when an entry is used: `fixture` and `real` say whether the demo file is
the synthetic fixture (a harness check, watermarked, never shown) or `make demo`'s own output.

## Rows

One row per shot of `docs/video.md`. The target is where the row's voice starts; a row may start later only when the
voice before it runs long, and a beat never runs into the next one.

| Row | Beat | Target | Shot (docs/video.md) | Evidence used in this draft |
|---|---|---|---|---|
| r1 | one | 0:00 | 0:00–0:05, the one-line title as a lower third; then the chart: dashed utilization and the rug of other lenders' withdrawals only | spec v1.2 §11 "What Foresight adds mechanically" (the title, in the words of `docs/video.md`); the demo file's hero series (watermarked, and its market called synthetic, while it is the fixture's); the KelpDAO day's archive reads (spec v1.1) |
| r2 | one | 0:15 | The D9 sentence quoted on screen; a grey "next heartbeat" arrow | the team repository at the pinned commit; the team's shipped configuration |
| r3 | two | 0:41 | Beat two, on chain: the three-box diagram, "0 lines of team code changed; on chain, its bytecode matches the team's pinned commit"; first, the trace check's miss as a caption, kept on screen; then the gate's opening as one publish loop, five short hashes in order (the tape's tick, Foresight's tick, TierChanged and the publish, setForecast and ForecastAck, the acknowledgement that holds the poke back), with the bank onset rate; below it, the run of the team's scheduler that held the poke back (vault B's request …930, five short hashes); "Foresight never overrides the team scheduler's own minimum gap" | `reports/mini-onchain.json` (`trace`, `gate`, `publishLoops`, `pokeSkips`, `rebalanceLoops`, `showcase`), each fact checked by the build and each number from `research/v12/prereg_numbers.json` (`onchain.*`, `mini.*`); the demo file's tier change (the rehearsal's opening); the bank onset rate (S0.1e) |
| r4 | two | 1:08 | The honest row, on chain: vault B's three runs, each on the team's own trigger, and Foresight's pokes that reached the team's scheduler, 0 of 3, all held back by its minimum gap (On-chain replay, no claims); under it, `make demo`'s count of runs whose plans differ from the bot's (Foundry replay of the Mini's window, no claims); then liquidity per run, and the rule "Foresight never overrides the team scheduler's own minimum gap" next to spec §11's Worst-case sentence | `reports/mini-onchain.json` (`rebalanceLoops`, `pokeSkips`, `trace.counts`); the demo file's `counts`, cross-checked against `reports/mini/scan.json`; Foundry fuzz (no run count, spec v1.2 §11); spec v1.2 §11 "Worst case" |
| r5 | three | 1:32 | Chart with the forecast line and the two strips; the strip is `make demo`'s own measurement, labelled "Foundry replay of the Mini's window, no claims" | the demo file's hero series (Foundry); the voice keeps the bank twin's numbers (S0.1e) |
| r6 | three | 2:05 | The vault table as one line each (the static floor named as our own strategy contract in its static mode), caption "no forecast arm wins by our rule", and under it, labelled "Foundry replay of the KelpDAO day", the replay's pre-registered verdict in spec v1.2 §11's words | S0.1c, S0.1d; `reports/reproduce.json` run 1 (the verdict; each part checked by the build) |
| r7 | three | 2:25 | No `/live` page (the mainnet instance is not live): "Reactive mainnet: the mainnet shadow is ready to deploy; not live yet" | docs/operations.md O5 (`script/DeployMainnet.s.sol`); no deployment record (`reports/deployments/mainnet-reactive.json` does not exist; checked by the build) |
| r8 | three | 2:40 | Proof wall: "Configuration locked on chain before the run" (the Mini's lock); the pre-registration frozen in git (commit and sha256 in full), the PreRegistry commit of that sha256 and the `ConfigLocked` transaction (Lasna, in full); "team bytecode: matches the team's pinned commit (immutables masked)"; the gate-open loop's five transactions in full, with latency per chain; the command `make demo`; the title line | `reports/prereg/v1.2.sha256` and git (the freeze, checked to come before the runs); `broadcast/Commit.s.sol/5318007/` (read only) and `reports/mini-onchain.json` `lock`, checked to come before the run; `reports/mini-onchain.json` `showcase` |

## Voice

One line per audio clip. The draft voice is generated from the Voice column; a re-recorded take uses the same line ids
(`video/README.md`). Row r4's second line and row r8's last line have two variants (`fixture` for the synthetic
fixture, `real` for `make demo`'s file).

| Line | Row | Variant | Voice | Source |
|---|---|---|---|---|
| r1.1 | r1 | | {kelp:date}: curator vaults pull {n:kelpdao.supply_run_eth} ETH out of Morpho WETH markets. | the KelpDAO day, from archive reads (docs/spec.md §2, spec v1.1) |
| r1.2 | r1 | | Within {n:kelpdao.minutes_aave99_to_fourth_morpho} minutes, Aave's WETH market and {kelp:morphoCountWord} Morpho WETH markets pass {kelp:threshold}. | the KelpDAO day, from archive reads (docs/spec.md §2, spec v1.1) |
| r1.3 | r1 | | A Vault V2 depositor can only exit through idle cash and one liquidity market. | team code (pinned submodule bf6f162) |
| r2.1 | r2 | | The Reactive team's allocator rebalances on the vault's own flows. | team code (pinned submodule bf6f162) |
| r2.2 | r2 | | By design it never reacts to other lenders leaving, because its own runs emit the same events. | team code (pinned submodule bf6f162), design decision D9 |
| r2.3 | r2 | | Foresight watches those withdrawals with a guard that filters out the vault's own adapter, and pokes the team's own scheduler. | spec v1.2 §11 "What Foresight adds mechanically" |
| r2.4 | r2 | | That part needs no AI. | spec v1.2 §11 |
| r3.1 | r3 | | This is Foresight and the team's unmodified scheduler on Lasna, with the team's allocator on Base Sepolia, in their shipped configuration, replaying the KelpDAO crunch: not live, every hash real. | docs/video.md 0:45 (P8 names each contract's chain: the team's scheduler runs on Lasna, its allocator on Base Sepolia); reports/deployments/mini-lasna.json, mini-base.json; reports/mini-onchain.json (the tape: REPLAY of Ethereum mainnet, NOT LIVE; checked by the build) |
| r3.2 | r3 | | Its trace differs from our Foundry rehearsal's, so that check missed. | docs/video.md 0:45; reports/mini-onchain.json `trace` (equal false, checked by the build); docs/research/RESULTS-v1.2.md §10.1 |
| r3.3 | r3 | | The gate opened on chain at the same moment of the crunch as in the rehearsal, and its poke was held back, because the team's scheduler had just run: Foresight never overrides the team scheduler's own minimum gap. | docs/video.md 0:45; reports/mini-onchain.json, each part checked by the build: the run's only tier change, CLOSED to CALIBRATED, at the rehearsal's source tick (the demo file's tier change; `mini.tier_change_tick`); its ack skipped the poke on SKIP_MIN_GAP, on RR-B's state the block before; RR-B's last run was vault B's request …930; src/reactive/ForesightReactive.sol `_poke` (it pokes only when the scheduler's own state allows) |
| r4.1 | r4 | | On chain, the team's scheduler ran Foresight's vault three times on its own triggers, and Foresight held back all three of its pokes. | docs/video.md 1:15 (P8: Foresight, not the scheduler, holds a poke back, `_poke`); reports/mini-onchain.json: vault B's 3 runs, each on a vault flow or the scheduler's cron; 3 skips, all SKIP_MIN_GAP; no RRPoked (checked by the build) |
| r4.2 | r4 | real | In our Foundry replay of the same window, its plan equalled the bot's on every run. | docs/video.md 1:15; the demo file (Foundry replay of the Mini's window, no claims): no differing run (`counts.diffs`; `reports/mini/scan.json` counts the same); checked by the build |
| r4.2 | r4 | fixture | In this harness check, its plan equalled the bot's on every run. | the fixture lists no differing run (a harness check, never shown) |
| r4.3 | r4 | | Per run, the vault is at least as liquid as the team's bot would leave it from the same state. | spec v1.2 §11 "Liquidity per run"; Foundry fuzz (test/vault/ForesightDominance.t.sol, on screen; no run count is quoted) |
| r4.4 | r4 | | A poke can make it run sooner, only while the gate is open. | spec v1.2 §11 "Worst case" |
| r5.1 | r5 | | Five learners train or adapt inside react(): three conformal rules, an echo-state network and a linear head. | S0.1c, spec v1.2 §11 "On-chain learners" |
| r5.2 | r5 | | An on-chain Hedge combines them and publishes its weights; at the rate July data chose, it is an equal average. | S0.1c |
| r5.3 | r5 | | In our bank simulation the network, with the linear head, moves the forecast by a median {n:d2.bank_clean.abs.median} basis points, against {spec:materialPp} percentage points for acting; without them, {n:w5.bank_clean.runs_flipped} of {n:w5.bank_clean.runs_open} run plans would change, and {n:w5.bank_clean.material_flipped} of {n:w5.bank_clean.material} material publishes would flip. | S0.1e (float twin, seen data, descriptive) |
| r5.4 | r5 | | It is calibrated, and it learns online, but that only brings it back to a well-tuned rule's level. | S0.1c |
| r5.5 | r5 | | It does not beat that rule, and we publish that. | S0.1c |
| r6.1 | r6 | | In our simulation, running the team's strategy sooner did not protect depositors. | S0.1c, S0.1e |
| r6.2 | r6 | | Our own strategy contract, in its static mode with no forecast and no AI, had the least stuck time, at about one percentage point more idle than the team's bot, and by our own pre-declared rule that is not a win. | S0.1c; spec v1.2 §8 (the static floor is ForesightStrategy in its static mode) and §11 "What protected" |
| r6.3 | r6 | | Sizing it by our forecast added nothing over current utilization. | S0.1d |
| r7.1 | r7 | | On Reactive mainnet, a shadow of the same contract is ready to deploy; it is not live yet. | docs/video.md 2:25 (no mainnet line promises a deployment); docs/operations.md O5 (`script/DeployMainnet.s.sol`); no deployment record (`reports/deployments/mainnet-reactive.json` does not exist; checked by the build) |
| r8.1 | r8 | | Configuration locked on chain before the run; the forward record is the test. | docs/video.md 2:40 and spec v1.2 §11 "Pre-registration" (no date: the mainnet instance is not locked yet; "the replay checks the implementation" is on screen, r8.locked: the row starts at 2:40 and its voice must end before the title's last 3 s); reports/mini-onchain.json `lock`: before Foresight's first event of the run and before the tape opened (checked by the build) |
| r8.2 | r8 | fixture | Run one loop yourself with make demo-loop. | the Makefile's demo-loop target (a build from the synthetic fixture only) |
| r8.2 | r8 | real | Run it yourself with make demo. | docs/video.md 2:40 (make demo runs since the freeze, F1); the Makefile's demo target |

## Spoken forms

How the draft voice says a written form (the captions keep the written form).

| Written | Spoken |
|---|---|
| react() | react |
| Vault V2 | Vault V two |
| WETH | weth |
| ETH | E T H |
| KelpDAO | Kelp DAO |
| make demo-loop | make demo loop |

## On screen

Every string the composition shows, by key. A key's row is the part before its first dot.

| Key | Variant | Text | Source |
|---|---|---|---|
| all.title | | Foresight | |
| all.fixture | fixture | FIXTURE DRAFT: a harness check, not the film | shown only while the demo file is the synthetic fixture |
| all.fixtureVenue | fixture | make demo-loop, Foundry: synthetic fixture, relaxed gate; no claims | the venue line under the demo file's data while it is the fixture |
| all.replay | real | REPLAY of Ethereum mainnet, {kelp:isoDate}, no claims; team default configuration | docs/video.md "Rules for the shoot"; the venue line under the demo file's chart at 0:00 |
| all.onchain | | On-chain replay: REPLAY of Ethereum mainnet, {kelp:isoDate}, not live; no claims; team default configuration | docs/video.md "Rules for the shoot": the REPLAY caption with "not live" and the label "On-chain replay" (spec v1.2 §11 "Labels"), on every on-chain shot |
| all.window | real | Foundry replay of the Mini's window, no claims | docs/video.md 1:15 and "Rules for the shoot": the label of `make demo`'s count at 1:15 and of the strip at 1:35 (make demo's own measurement) |
| all.base | | Base Sepolia | the chain of a leg, as reports/mini-onchain.json names it (checked by the build) |
| all.lasna | | Lasna | the chain of a leg, as reports/mini-onchain.json names it (checked by the build) |
| r1.beat | | The gap | docs/video.md beat one |
| r1.title | | Foresight: watches other lenders' withdrawals and pokes the Reactive team's own scheduler, unmodified | docs/video.md 0:00–0:05, in spec v1.2 §11's "What Foresight adds mechanically" words |
| r1.date | | {kelp:date} | the KelpDAO day (docs/spec.md §2, spec v1.1) |
| r1.eth | | {n:kelpdao.supply_run_eth} ETH | the KelpDAO day (docs/spec.md §2, spec v1.1) |
| r1.ethNote | | pulled out of Morpho WETH markets by curator vaults | the KelpDAO day (docs/spec.md §2, spec v1.1) |
| r1.lockTitle | | {kelp:threshold} reached in {kelp:marketCountWord} WETH markets | the KelpDAO day (docs/spec.md §2, spec v1.1) |
| r1.lockFirst | | {kelp:firstMarket} {kelp:firstTime} UTC | the KelpDAO day (docs/spec.md §2, spec v1.1) |
| r1.lockLast | | the fourth Morpho market {kelp:lastTime} UTC | the KelpDAO day (docs/spec.md §2, spec v1.1) |
| r1.span | | {kelp:span} apart | the KelpDAO day (docs/spec.md §2, spec v1.1) |
| r1.source | | Archive reads of the KelpDAO day (spec v1.1) | |
| r1.exit | | A depositor exits only through idle cash and one liquidity market. | team code (pinned submodule bf6f162) |
| r1.chartTitle | fixture | synthetic {demo:hero.market}: utilization, and other lenders' withdrawals | the fixture's hero series, its market called synthetic; the market's name as in docs/spec.md §2 (spec v1.1) |
| r1.chartTitle | real | {demo:hero.market}: utilization, and other lenders' withdrawals | the demo file's hero series; the market as in docs/spec.md §2 (spec v1.1) |
| r1.chartU | | utilization (dashed) | |
| r1.chartRug | | other lenders' withdrawals | |
| r1.chartRef | | {kelp:threshold} | the KelpDAO day (docs/spec.md §2, spec v1.1) |
| r2.beat | | The gap | docs/video.md beat one |
| r2.quoteSource | | The team's design decision D9, docs/architecture.md at {team:commit} | team code (pinned submodule bf6f162) |
| r2.flowLabel | | the vault's own flows: the allocator runs | |
| r2.leaveLabel | | other lenders leave | |
| r2.heartbeat | | next heartbeat: up to {n:rr.heartbeat_h} h | team code (pinned submodule bf6f162) |
| r2.guard | | Foresight: watches those withdrawals, filters out the vault's own adapter | spec v1.2 §11 |
| r2.poke | | pokes the team's own scheduler, unmodified | spec v1.2 §11 |
| r2.noAi | | This part needs no AI. | spec v1.2 §11 |
| r3.beat | | The loop, on chain | docs/video.md beat two (the Mini ran on chain) |
| r3.missTag | | Missed | docs/video.md 0:45 and "Rules for the shoot": the miss comes first |
| r3.miss | | the trace check against our Foundry rehearsal: {n:onchain.trace.events} events on chain against {n:mini.trace.events} | reports/mini-onchain.json `trace` (equal false); prereg_numbers.json `onchain.trace.events`, `mini.trace.events` (checked against the record) |
| r3.missWhy | | first difference: tick 1's publish, whose lifetime the chain's own clock sets: {n:onchain.trace.first_difference.ttl} s on chain against {n:mini.trace.first_difference.ttl} s in Foundry | reports/mini-onchain.json `trace.foundry.firstDifference` (the second data word of each PublishRequested, decoded by the build); RESULTS-v1.2 §10.1 (ttl = 8 × tickSecs, read from the Lasna block's timestamp) |
| r3.boxMarkets | | Morpho + Aave, replayed | the tape's re-emitted Morpho and Aave logs (reports/mini-onchain.json `tape`) |
| r3.boxForesight | | Foresight | |
| r3.boxScheduler | | the team's scheduler | |
| r3.boxAllocator | | the team's allocator | |
| r3.unchanged | | 0 lines of team code changed; on chain, its bytecode matches the team's pinned commit | Foundry (test/integration/TeamBytecode.t.sol); on chain, script/verify_team_bytecode.sh against the Mini's deployments, immutables masked (docs/research/RESULTS-v1.2.md §10.2, which the build checks states it; its record reports/team-bytecode-mini.json, which the build checks: the pin is the superproject's and every team contract the Mini deployed matches) |
| r3.gateTitle | | The gate opens on chain, at the same moment of the crunch as in our Foundry rehearsal | reports/mini-onchain.json `gate`, at the demo file's tier change's source tick (checked by the build) |
| r3.g1 | | the tape's tick | reports/mini-onchain.json `showcase`, the gate-open loop: TapeTick |
| r3.g2 | | Foresight's tick | the gate-open loop: hop A (Committed) |
| r3.g3 | | TierChanged and the publish | the gate-open loop: hop B (TierChanged CLOSED to CALIBRATED, PublishRequested) |
| r3.g4 | | setForecast and ForecastAck | the gate-open loop: the callback (ForecastAck, Stored) |
| r3.g5 | | acknowledged: poke held back | the gate-open loop: AckReceived and RRPokeSkipped |
| r3.held | | Poke held back: the team's scheduler had just run, with {n:onchain.skip.0.blocks_short} blocks of its {n:onchain.skip.min_gap_blocks}-block minimum gap to go | reports/mini-onchain.json `pokeSkips[0]` (SKIP_MIN_GAP; the gap arithmetic checked by the build) |
| r3.onset | | The gate is a revocable license: across {n:d3.onsets} bank crunches it was open at the onset {n:d3.b_at_onset} of the time, less than on ordinary ticks ({n:d3.b_overall}); in our bank simulation, S0.1e | spec v1.2 §11 "Gate on the replay": always with the bank onset rate (S0.1e §5) |
| r3.runTitle | | The run that had just happened: the team's scheduler runs vault B on a depositor's withdrawal | reports/mini-onchain.json: `pokeSkips[0].lastRun` is vault B's request …930, a vault Withdraw (checked by the build) |
| r3.v1 | | a withdrawal from vault B | the …930 showcase loop: the origin (vault Withdraw) |
| r3.v2 | | the scheduler's request | the …930 loop: RebalanceRequested |
| r3.v3 | | Executed: {n:onchain.run.B.930.moved_3dp} tWETH moved | the …930 loop: the callback (RebalanceProcessed, Executed); prereg_numbers.json `onchain.run.B.930.moved_3dp` (checked against the record) |
| r3.v4 | | its acknowledgement | the …930 loop: the scheduler's AckReceived |
| r3.v5 | | Foresight observes the run | the …930 loop: RebalanceObserved |
| r3.rule | | Foresight never overrides the team scheduler's own minimum gap. | src/reactive/ForesightReactive.sol `_poke` (it reads the scheduler's state and skips inside its minimum gap); the three skips, all SKIP_MIN_GAP |
| r4.beat | | The loop, on chain | docs/video.md beat two |
| r4.onchainTitle | | On chain, the team's scheduler ran Foresight's vault on its own triggers | docs/video.md 1:15; reports/mini-onchain.json `rebalanceLoops` |
| r4.runs | | runs of the Foresight vault: {mini:runsB}, each on the team's own trigger | reports/mini-onchain.json: vault B's verified loops, each started by a vault flow or the scheduler's cron (checked by the build) |
| r4.run929 | | {n:onchain.run.B.929.request_short} a depositor's withdrawal: Executed, {n:onchain.run.B.929.moved_3dp} tWETH moved | reports/mini-onchain.json `rebalanceLoops`; prereg_numbers.json `onchain.run.B.929.*` (checked against the record) |
| r4.run930 | | {n:onchain.run.B.930.request_short} a depositor's withdrawal: Executed, {n:onchain.run.B.930.moved_3dp} tWETH moved | reports/mini-onchain.json `rebalanceLoops`; prereg_numbers.json `onchain.run.B.930.*` |
| r4.run931 | | {n:onchain.run.B.931.request_short} the team's cron: NoOp, nothing to move | reports/mini-onchain.json `rebalanceLoops`; prereg_numbers.json `onchain.run.B.931.*` |
| r4.pokes | | Foresight's pokes that reached the team's scheduler: {n:onchain.trace.count.RRPoked} of {n:onchain.trace.count.RRPokeSkipped}, all held back by its minimum gap ({n:onchain.skip.0.blocks_short}, {n:onchain.skip.1.blocks_short} and {n:onchain.skip.2.blocks_short} blocks to go) | reports/mini-onchain.json `pokeSkips` and `trace.counts` (checked by the build) |
| r4.foundry | | runs whose plans differ from the bot's: {demo:counts.diffs} | docs/video.md 1:15, as make demo counts it (Foundry replay of the Mini's window, no claims); reports/mini/scan.json counts the same (checked by the build) |
| r4.perRun | | Per run: at least as liquid as the team's bot would leave it from the same state | Foundry fuzz, spec v1.2 §11 "Liquidity per run" |
| r4.fuzz | | Foundry fuzz through the team's own code: test/vault/ForesightDominance.t.sol | Foundry |
| r4.gate | | A poke can make the team's strategy run sooner than its own schedule would, at most once per its minimum gap and only while the gate is open. | spec v1.2 §11 "Worst case", in its words (docs/video.md 1:15); shown under the rule (r3.rule, the same string as at 0:45) |
| r5.beat | | What the AI does and does not do | docs/video.md beat three |
| r5.learners | | Five learners inside react(): three conformal rules, an echo-state network, a linear head | S0.1c |
| r5.hedge | | An on-chain Hedge combines them: at the rate July data chose, an equal average | S0.1c |
| r5.chartTitle | fixture | synthetic {demo:hero.market}: the published forecast (q90) | the fixture's hero series, its market called synthetic; the market's name as in docs/spec.md §2 (spec v1.1) |
| r5.chartTitle | real | {demo:hero.market}: the published forecast (q90) | the demo file's hero series; the market as in docs/spec.md §2 (spec v1.1) |
| r5.stripNet | | the network, with the linear head: its effect on the forecast, bp | the demo file's hero series |
| r5.stripThreshold | | threshold for acting: {spec:materialPp} pp | spec v1.2 §11, S0.1e |
| r5.stripEns | | the ensemble minus the tuned rule, bp | the demo file's hero series |
| r5.medianBig | | {n:d2.bank_clean.abs.median} bp | S0.1e (float twin, seen data, descriptive) |
| r5.median | | the median in our bank simulation, against {spec:materialPp} pp for acting | S0.1e (float twin, seen data, descriptive) |
| r5.flips | | without the network and the linear head, material publishes flipped: {n:w5.bank_clean.material_flipped} of {n:w5.bank_clean.material} (against the last published value); float twin, S0.1e | S0.1e (float twin, seen data, descriptive) |
| r5.level | | Calibrated, and it learns online: that brings it back to a well-tuned rule's level. | S0.1c |
| r5.notBeat | | It does not beat that rule, and we publish that. | S0.1c |
| r6.beat | | What the AI does and does not do | docs/video.md beat three |
| r6.title | | Stuck time in our simulation (S0.1c, bank-clean, 1x withdrawals) | S0.1c |
| r6.armBot | | the team's bot | S0.1c |
| r6.armPoked | | the team's bot, poked on supply runs | S0.1c |
| r6.armFloor | | a static floor: our own strategy contract in its static mode | S0.1c; spec v1.2 §8 (ForesightStrategy in its static mode) |
| r6.botValue | | {n:vault.a.x1.stuck} stuck-minutes | S0.1c |
| r6.pokedValue | | {n:vault.e_minus_a.x1} stuck-minutes against the bot (95% CI {n:vault.e_minus_a.x1.lo} to +{n:vault.e_minus_a.x1.hi}) | S0.1c |
| r6.floorValue | | {n:vault.c2.x1.stuck} stuck-minutes, at +{n:vault.c2_minus_a.x1.idle_pp} pp more idle than the bot | S0.1c |
| r6.caption | | no forecast arm wins by our rule | S0.1c, S0.1d |
| r6.verdictLabel | | Foundry replay of the KelpDAO day, no claims | docs/video.md 2:05 (the second caption's label) |
| r6.verdict | | By our pre-declared rule, Foresight's vault does not win: it ties the tuned-rule arm on stuck time at more idle | spec v1.2 §11's words (docs/video.md "Rules for the shoot"); reports/reproduce.json run 1: verdictBWins false, the rival arm is D (the tuned rule under the same gate), B's stuck seconds equal D's, B's idle is above D's (each checked by the build) |
| r6.sizing | | Sized by our forecast: nothing added over current utilization (S0.1d) | S0.1d |
| r7.beat | | What the AI does and does not do | docs/video.md beat three |
| r7.mainnet | | Reactive mainnet | |
| r7.line | | The mainnet shadow is ready to deploy; not live yet. | docs/video.md 2:25; no deployment record (checked by the build) |
| r7.source | | Its deployment script: script/DeployMainnet.s.sol. No deployment record yet. | docs/operations.md O5; the build checks that script/DeployMainnet.s.sol exists and reports/deployments/mainnet-reactive.json does not |
| r8.locked | | Configuration locked on chain before the run; the replay checks the implementation; the forward record is the test. | docs/video.md 2:40, spec v1.2 §11 "Pre-registration" (no date: the mainnet instance is not locked yet); checked by the build |
| r8.frozen | | Pre-registration frozen in git at {prereg:commit}, before the first run scored against it | reports/prereg/v1.2.sha256 and git: the frozen file's sha256 now and at that commit, and the commit comes before the ones that wrote reports/reproduce.json and the demo file (checked by the build) |
| r8.frozenCols | | commit, sha256 of the frozen file | |
| r8.registry | | Its sha256, committed to the PreRegistry on Lasna before the lock | broadcast/Commit.s.sol/5318007/ (the commit with receipt status 1, before the lock's block; checked by the build) |
| r8.registryCol | | commit (Lasna) | |
| r8.lock | | Configuration locked on Lasna at block {n:onchain.lock.block}, before the run | reports/mini-onchain.json `lock`; prereg_numbers.json `onchain.lock.block` |
| r8.lockCol | | ConfigLocked (Lasna) | |
| r8.bytecode | | team bytecode: matches the team's pinned commit (immutables masked), on chain and in Foundry | script/verify_team_bytecode.sh against the Mini's deployments (docs/research/RESULTS-v1.2.md §10.2, which the build checks states it; its record reports/team-bytecode-mini.json, checked by the build); Foundry (test/integration/TeamBytecode.t.sol); both mask the immutables |
| r8.loop | | The gate opens on chain: its publish loop, every transaction (On-chain replay, not live; no claims) | reports/mini-onchain.json `showcase` (the same loop as at 0:45) |
| r8.latency | | Latency, per chain: {n:onchain.latency.publish.base.originToCallbackBlocks.min}–{n:onchain.latency.publish.base.originToCallbackBlocks.max} Base Sepolia blocks ({n:onchain.latency.publish.base.originToCallbackSec.min}–{n:onchain.latency.publish.base.originToCallbackSec.max} s) from the tape's tick to the callback; {n:onchain.latency.publish.lasna.reactionToAckBlocks.min} Lasna blocks ({n:onchain.latency.publish.lasna.reactionToAckSec.min}–{n:onchain.latency.publish.lasna.reactionToAckSec.max} s) from Foresight's first reaction to its acknowledgement | docs/video.md "Rules for the shoot": latency per chain, never a subtraction across chains; reports/mini-onchain.json `publishLoops` (the ranges checked by the build) |
| r8.demo | | {demo:cmd} | the demo file: make demo for make demo's own file, make demo-loop for the fixture |
| r8.demoNote | fixture | synthetic fixture, relaxed gate: a harness check | the fixture's caption (a build from the fixture only) |
