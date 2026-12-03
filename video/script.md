# Video script, draft (machine-read)

**Source:** [`docs/video.md`](../docs/video.md) (2:50, three beats), with the fallback lines it lists for every shot
whose evidence does not exist yet: the Mini has not run, the mainnet instance is not live, the configuration is not
locked on chain and the pre-registration freeze (F1) has not happened. `video/scripts/build.mjs` reads this file: the
voice lines below are spoken (macOS `say` for the draft) and shown as captions, and every on-screen string comes from
the "On screen" table. Nothing in the composition carries its own copy. Values in braces are read from the repo at
build time (the README lists each one and its file): `{n:ID}` is the `text` of entry ID in
`research/v12/prereg_numbers.json`, `{kelp:KEY}` the KelpDAO day's archive reads (spec v1.1, `docs/spec.md` §2),
`{s02:KEY}` the S0.2 transport check (`reports/s02-loops.json`), `{o2:KEY}` the O2 transport check
(`reports/deployments/spike-o2.json`, its broadcast records and the probe's counters as `docs/operations.md` §0 records
them), `{demo:KEY}` the demo file given to the build (`reports/demo/demo.json`, or the fixture's until F1),
`{spec:KEY}` a value quoted in spec v1.2 §11 and `{team:KEY}` the team repository at the pinned commit. Internal names
stay out (spec v1.2 §11 "Labels"). The claims lint runs on this file (`npx tsx ops/claims_lint.ts video/script.md`),
and the build also lints the text with every value filled in (`reports/video/build/script.resolved.md`).

A Variant cell, when it is not empty, says when an entry is used; all its tags must hold. `diff` and `honest` pick
r4's row (the demo file lists a run whose plans differ, or none); `fixture` and `real` say whether the demo file is the
synthetic fixture (until F1) or `make demo`'s own output (after it).

## Rows

One row per shot of `docs/video.md`. The target is where the row's voice starts; a row may start later only when the
voice before it runs long, and a beat never runs into the next one.

| Row | Beat | Target | Shot (docs/video.md) | Evidence used in this draft |
|---|---|---|---|---|
| r1 | one | 0:00 | 0:00–0:05, the one-line title as a lower third; then the chart: dashed utilization and the rug of other lenders' withdrawals only | spec v1.2 §11 "What Foresight adds mechanically" (the title, in the words of `docs/video.md`); the demo file's hero series (watermarked, and its market called synthetic, while it is the fixture's); the KelpDAO day's archive reads (spec v1.1) |
| r2 | one | 0:15 | The D9 sentence quoted on screen; a grey "next heartbeat" arrow | the team repository at the pinned commit; the team's shipped configuration |
| r3 | two | 0:45 | Fallback (the Mini has not run), under beat two's fallback title: `make demo` footage (`make demo-loop` until F1), captioned "in Foundry, on the real Reactive system contract"; then the two on-chain transport checks, each with its own hashes and captioned "transport check, no tape": the nested poke and the split tick's continuation | the demo file's whole loop (Foundry; the fixture's, bannered, until F1); `reports/s02-loops.json` (S0.2); `reports/deployments/spike-o2.json`, its broadcast records and `docs/operations.md` §0 (O2) |
| r4 | two | 1:15 | The `explainVault` diff of a run, or the honest row when the demo file lists none | the demo file's `diffs`; Foundry fuzz (no run count, spec v1.2 §11) |
| r5 | three | 1:35 | Chart with the forecast line and the two strips | the demo file's hero series (watermarked, and its market called synthetic, while it is the fixture's); S0.1e |
| r6 | three | 2:05 | The vault table as one line each (the static floor named as our own strategy contract in its static mode), caption "no forecast arm wins by our rule" | S0.1c, S0.1d |
| r7 | three | 2:25 | Fallback: no `/live` page on screen | none (the mainnet instance is not live) |
| r8 | three | 2:40 | Proof wall, fallback lines: "team bytecode: identical", the command (`make demo-loop` until F1, captioned "synthetic fixture, relaxed gate: a harness check"; `make demo` after it), the transport checks' hashes; the title line | `reports/s02-loops.json` (S0.2); O2's broadcast records (O2); the demo file (Foundry) |

## Voice

One line per audio clip. The draft voice is generated from the Voice column; a re-recorded take uses the same line ids
(`video/README.md`). Row r4 has two variants (`diff` when the demo file lists a run whose plans differ, `honest` when
it lists none), and row r8's last line two (`fixture` until F1, `real` after it).

| Line | Row | Variant | Voice | Source |
|---|---|---|---|---|
| r1.1 | r1 | | {kelp:date}: curator vaults pull {n:kelpdao.supply_run_eth} ETH out of Morpho WETH markets. | the KelpDAO day, from archive reads (docs/spec.md §2, spec v1.1) |
| r1.2 | r1 | | Within {n:kelpdao.minutes_aave99_to_fourth_morpho} minutes, Aave's WETH market and {kelp:morphoCountWord} Morpho WETH markets pass {kelp:threshold}. | the KelpDAO day, from archive reads (docs/spec.md §2, spec v1.1) |
| r1.3 | r1 | | A Vault V2 depositor can only exit through idle cash and one liquidity market. | team code (pinned submodule bf6f162) |
| r2.1 | r2 | | The Reactive team's allocator rebalances on the vault's own flows. | team code (pinned submodule bf6f162) |
| r2.2 | r2 | | By design it never reacts to other lenders leaving, because its own runs emit the same events. | team code (pinned submodule bf6f162), design decision D9 |
| r2.3 | r2 | | Foresight watches those withdrawals with a guard that filters out the vault's own adapter, and pokes the team's own scheduler. | spec v1.2 §11 "What Foresight adds mechanically" |
| r2.4 | r2 | | That part needs no AI. | spec v1.2 §11 |
| r3.1 | r3 | | This is the team's unmodified allocator in Foundry, in its shipped configuration. | docs/video.md fallback line; Foundry |
| r3.2 | r3 | | One loop, end to end. | docs/video.md fallback line; Foundry |
| r4.1 | r4 | diff | Equalize planned {demo:diff.botWeth} WETH into a market that locked; Foresight held it back. | the demo file's first differing run (Foundry) |
| r4.1 | r4 | honest | In this replay the two vaults came out the same. Here is why. | the demo file lists no differing run (Foundry) |
| r4.2 | r4 | | Per run, the vault is at least as liquid as the team's bot would leave it from the same state; a fuzz test checks that through the team's own code. | Foundry fuzz (test/vault/ForesightDominance.t.sol; no run count is quoted, spec v1.2 §11) |
| r4.3 | r4 | | A poke can make it run sooner, only while the gate is open. | spec v1.2 §11 "Worst case" |
| r5.1 | r5 | | Five learners train or adapt inside react(): three conformal rules, an echo-state network and a linear head. | S0.1c, spec v1.2 §11 "On-chain learners" |
| r5.2 | r5 | | An on-chain Hedge combines them and publishes its weights; at the rate July data chose, it is an equal average. | S0.1c |
| r5.3 | r5 | | In our bank simulation the network, with the linear head, moves the forecast by a median {n:d2.bank_clean.abs.median} basis points, against {spec:materialPp} percentage points for acting; without them, {n:w5.bank_clean.runs_flipped} of {n:w5.bank_clean.runs_open} run plans would change, and {n:w5.bank_clean.material_flipped} of {n:w5.bank_clean.material} material publishes would flip. | S0.1e (float twin, seen data, descriptive) |
| r5.4 | r5 | | It is calibrated, and it learns online, but that only brings it back to a well-tuned rule's level. | S0.1c |
| r5.5 | r5 | | It does not beat that rule, and we publish that. | S0.1c |
| r6.1 | r6 | | In our simulation, running the team's strategy sooner did not protect depositors. | S0.1c, S0.1e |
| r6.2 | r6 | | Our own strategy contract, in its static mode with no forecast and no AI, had the least stuck time, at about one percentage point of idle, and by our own pre-declared rule that is not a win. | S0.1c; spec v1.2 §8 (the static floor is ForesightStrategy in its static mode) and §11 "What protected" |
| r6.3 | r6 | | Sizing it by our forecast added nothing over current utilization. | S0.1d |
| r7.1 | r7 | | On Reactive mainnet the same contract will keep a forward record nobody can tune on. | docs/video.md fallback line |
| r8.1 | r8 | | Pre-declared in git before evaluation; the forward record is the test. | docs/video.md fallback line |
| r8.2 | r8 | fixture | Run one loop yourself with make demo-loop. | docs/video.md 2:40, until the pre-registration freeze; the Makefile's demo-loop target |
| r8.2 | r8 | real | Run it yourself with make demo. | docs/video.md 2:40, after the pre-registration freeze; the Makefile's demo target |

## Spoken forms

How the draft voice says a written form (the captions keep the written form).

| Written | Spoken |
|---|---|
| react() | react |
| Vault V2 | Vault V two |
| WETH | weth |
| ETH | E T H |
| make demo-loop | make demo loop |

## On screen

Every string the composition shows, by key. A key's row is the part before its first dot.

| Key | Variant | Text | Source |
|---|---|---|---|
| all.title | | Foresight | |
| all.fixture | fixture | FIXTURE DRAFT: replaced by make demo after F1 | shown only while the demo file is the synthetic fixture |
| all.fixtureVenue | fixture | make demo-loop, Foundry: synthetic fixture, relaxed gate; no claims | the venue line under the demo file's data while it is the fixture |
| all.replay | real | REPLAY of Ethereum mainnet, {kelp:isoDate}, no claims; team default configuration | docs/video.md "Rules for the shoot"; the venue line once the demo file is the real one |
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
| r3.beat | | The loop: in Foundry, and an on-chain transport check | docs/video.md beat two, its title while the Mini's fallback is in use |
| r3.boxMarkets | | Morpho + Aave | |
| r3.boxForesight | | Foresight | |
| r3.boxScheduler | | the team's scheduler | |
| r3.boxAllocator | | the team's allocator | |
| r3.unchanged | | 0 lines of team code changed | Foundry (test/integration/TeamBytecode.t.sol) |
| r3.venue | | in Foundry, on the real Reactive system contract | docs/video.md fallback caption |
| r3.harness | fixture | synthetic fixture, relaxed gate: a harness check, no claims | the demo file's own note |
| r3.chainTitle | | One loop, its five events | |
| r3.chainNote | | event hashes: keccak256(emitter, topics, data), printed by {demo:cmd} | the demo file |
| r3.transport | | transport check, no tape | docs/video.md fallback caption, on each transport check |
| r3.s02Label | | On-chain test, S0.2: the nested poke, Base Sepolia and Lasna | S0.2 |
| r3.s02Cols | | loop, outcome, ping (Base Sepolia), poke (Lasna), callback (Base Sepolia), ack (Lasna) | S0.2 |
| r3.s02Tally | | S0.2 verdict: {s02:result}. {s02:passed} of {s02:poked} poked loops passed, through the team's unmodified scheduler and allocator | S0.2 (reports/s02-loops.json: verdict and tally) |
| r3.s02Note | | S0.2 tally: {s02:pings} pings, {s02:skipped} skipped by the test poker's own min gap, {s02:failed} failed; no funds moved. | S0.2 (the allocator answered NoOp or Cooldown, the table's outcome column) |
| r3.o2Label | | On-chain test, O2: the split tick's continuation, Lasna | O2 |
| r3.o2What | | A probe contract, on each cron tick, sends TickContinue with a data word to itself from inside react(); each delivery checks the word. | O2 (script/00_SpikeTickContinue.s.sol) |
| r3.o2Pict | | one column per cron tick, one square per delivery that arrived with the word intact | O2 |
| r3.o2Tally | | O2: {o2:received} of {o2:expected} deliveries over {o2:ticks} cron ticks arrived with the data word intact; {o2:bad} bad | O2 (On-chain test) |
| r3.o2Cols | | probe (Lasna), deploy (Lasna), stop (Lasna) | O2 |
| r3.o2Note | | Neither transport check is a replay, and neither says anything about protection. | docs/video.md fallback line |
| r4.beat | | The loop: in Foundry, and an on-chain transport check | docs/video.md beat two, its title while the Mini's fallback is in use |
| r4.diffTitle | diff | One run of the Foresight vault: two plans from the same state | the demo file (Foundry) |
| r4.diffCols | diff | market, forecast q90, the bot's plan (WETH), Foresight's plan (WETH) | the demo file (Foundry) |
| r4.withdrawable | diff real | withdrawable after the run: the bot's plan {demo:diff.withdrawableBot} WETH, Foresight's {demo:diff.withdrawableForesight} WETH | the demo file (Foundry) |
| r4.withdrawable | diff fixture | withdrawable after the run: {demo:diff.withdrawableCompare} (synthetic fixture; the amounts come with make demo) | the fixture's run, compared by the build |
| r4.honestTitle | honest | In this replay the two vaults came out the same. | the demo file (Foundry) |
| r4.honestRuns | honest | runs of the Foresight vault: {demo:counts.runsB}; runs whose plans differ: {demo:counts.diffs} | the demo file (Foundry) |
| r4.perRun | | Per run: at least as liquid as the team's bot would leave it from the same state | Foundry fuzz, spec v1.2 §11 "Liquidity per run" |
| r4.fuzz | | Foundry fuzz through the team's own code: test/vault/ForesightDominance.t.sol | Foundry |
| r4.gate | | A poke can make it run sooner, only while the gate is open. | spec v1.2 §11 "Worst case" |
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
| r6.sizing | | Sized by our forecast: nothing added over current utilization (S0.1d) | S0.1d |
| r7.beat | | What the AI does and does not do | docs/video.md beat three |
| r7.mainnet | | Reactive mainnet | |
| r7.line | | The same contract will keep a forward record nobody can tune on. | docs/video.md fallback line |
| r7.track | | forward record | |
| r8.predeclared | | Pre-declared in git before evaluation; the forward record is the test. | docs/video.md fallback line |
| r8.bytecode | | team bytecode: identical to the pinned build (Foundry, test/integration/TeamBytecode.t.sol) | Foundry |
| r8.s02 | | On-chain test, S0.2, loop {s02:loop1.n}: transport check, no tape | S0.2 |
| r8.o2 | | On-chain test, O2, the probe with its deploy and stop: transport check, no tape | O2 |
| r8.demo | | {demo:cmd} | the demo file: make demo-loop until F1, make demo after it |
| r8.demoNote | fixture | synthetic fixture, relaxed gate: a harness check | docs/video.md fallback caption, until F1 |
| r8.loop | fixture | Foundry loop, event hash chain ({demo:cmd}), synthetic fixture | the demo file |
| r8.loop | real | Foundry loop, event hash chain ({demo:cmd}) | the demo file |
