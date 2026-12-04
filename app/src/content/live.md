<!-- The live page's prose (spec v1.2 D36). Sections are picked by name in src/pages/live.tsx; `{{name}}` placeholders
are filled by the page from on-chain reads or the committed data. -->

<!-- @section intro -->
Everything on this page is read in your browser from public RPC endpoints with `eth_call` and `eth_getLogs`; nothing
is signed or sent. The addresses come from the repository's deployment records, copied in when this site was built
({{builtAt}}).

<!-- @section frmain-title -->
## Live (mainnet shadow): FR-MAIN

<!-- @section frmain-pending -->
**Not live yet.** FR-MAIN, the mainnet shadow, is built and fork-rehearsed but not deployed for this submission: the repository has no
`reports/deployments/mainnet-reactive.json`. It is built to run on Reactive mainnet, read Ethereum's Morpho and Aave
events, publish to a store on Base and steer no vault. If it is deployed, this panel reads it from Reactive mainnet and
shows:

- the gate's tier with its reason and one plain sentence (NO_EVIDENCE is the expected state on calm markets);
- the window coverage of the published forecast, with the number of scored outcomes behind it;
- how long ago the network last trained (its last `TrainStep`);
- its debt to the Reactive system contract, which should stay zero;
- the marginal effect of the network, with the linear head, in basis points, computed here from the contract's views;
- MAIN-FORWARD's first verdict date: seven days after `lockConfig`;
- explorer links, and three `cast call` commands to check the tier, the coverage and the forecast yourself.

<!-- @section frmain-intro -->
FR-MAIN runs on Reactive mainnet and reads Ethereum's Morpho and Aave events. It publishes to a store on Base and
steers no vault. Its record is the forward test nobody can tune on.

<!-- @section verdict-not-locked -->
**MAIN-FORWARD verdict date: not set yet.** The configuration is not locked; the first verdict comes seven days after
`lockConfig`.

<!-- @section verdict-pending -->
**MAIN-FORWARD's first verdict: {{verdictDate}}**, seven days after `lockConfig` ({{lockDate}}). {{runway}}

<!-- @section verdict-reached -->
**MAIN-FORWARD's first verdict date has passed ({{verdictDate}}).** The verdict follows the pre-registration's rules
(PREREG C1); it is published whatever it says.

<!-- @section verdict-lock-missing -->
**MAIN-FORWARD verdict date: lock found on chain, event not located.** The contract reports a locked configuration,
but this page did not find its `ConfigLocked` event in the blocks it searched; the explorer link below lists it.

<!-- @section runway-short -->
At the current balance and the spec's estimate of about 119 REACT a day, the instance runs until about {{runwayEnd}},
before the verdict date: unless it is topped up, MAIN-FORWARD is not reached and the forward test rests on
BANK-FORWARD.

<!-- @section runway-ok -->
At the current balance and the spec's estimate of about 119 REACT a day, the instance runs until about {{runwayEnd}}.

<!-- @section lanes-note -->
A learner's committed forecast (its lane) may be above one (spec D43). The page shows the published value,
`min(lane, 1)`: what the store receives and what the chain scores (spec D44). Where a lane is above one, its raw
value is shown beside it.

<!-- @section marginal-note -->
**The network's marginal effect** is the published forecast minus the same mix without the network and the linear
head, both cut at 1, in basis points. Your browser computes it from `predictNow` and `slotState` with the chain's own
rounding (spec section 7.8). The threshold for acting is two percentage points. For scale: in our bank simulation the
network, with the linear head, moves the forecast by a median 7.5 bp (S0.1e, float twin).

<!-- @section casts -->
Check it yourself with Foundry's `cast` (no key needed). The first returns the tier, its reason, the strikes, the
hold, `eMinQ24` and the report-only ratio and coverage; the second the scoreboard, whose tenth and eleventh fields
are the window's scored outcomes and how many the forecast covered; the third the forecasts a tick would commit now
for the first market, in WAD (ensemble, the three conformal rules, the network, the linear head, the frozen copy;
the published q90 is `min(ensemble, 1e18)`).

<!-- @section mini-title -->
## On-chain replay: the Mini

<!-- @section mini-pending -->
**Not live yet.** The Mini replays the KelpDAO crunch window on Lasna and Base Sepolia, KelpDAO ticks {{window}},
through the team's unmodified allocator in its shipped config: vault A runs the team's bot, vault B runs Foresight.
Its forecaster (FR-LAB, on Lasna) is not deployed yet: the repository has no
`reports/deployments/mini-lasna.json`, and the run waits for its funding. It is a short testnet
replay of a day every study had seen, and no claims are drawn from it. Once it is deployed, this panel shows the
forecaster's tier, coverage, last training step, debt and the marginal effect of the network, with the linear head,
read from Lasna.

<!-- @section mini-intro -->
The Mini replays the KelpDAO crunch window on Lasna and Base Sepolia, KelpDAO ticks {{window}}, through the team's
unmodified allocator in its shipped config. It is a short testnet replay of a day every study had seen; no claims are
drawn from it.

<!-- @section mini-ran-miss -->
**Missed first: the trace check (O4).** Foresight's event trace on chain was to equal its Foundry rehearsal's. It
does not: {{events}} events on chain (trace hash `{{hash}}`) against the rehearsal's {{foundryEvents}}
(`{{foundryHash}}`). The first difference is tick 1's publish, whose time-to-live comes from the Reactive chain's own
clock. Post hoc, Foundry, fed the chain's own delivered records at the chain's clock, reproduces FR-LAB's {{events}}
on-chain events byte for byte (trace hash `{{hash}}`); that does not turn the miss into a pass.
[The results](docs/research/RESULTS-v1.2.md) (§10) give every difference.

<!-- @section mini-ran-what -->
The Mini replayed the KelpDAO crunch window (Ethereum mainnet, 17:35–20:16 UTC on 2026-04-18) in real time on Lasna
and Base Sepolia, on 2026-12-03 from {{opened}} to {{closed}} UTC: {{ticks}} ticks and {{frames}} frames, and at the
close the tape's hash and schedule {{hashMatches}} the ones it opened with. Foresight's reactive contract (FR-LAB, on
Lasna) ran against the team's own schedulers and allocators, unmodified: vault A on the team's bot, vault B on
Foresight's strategy. It is a REPLAY of a day every study had seen, not live, and no claims are drawn from it.

<!-- @section mini-ran-loops -->
Each loop runs from its origin to the acknowledgement, as `npx tsx ops/mini_loops.ts` recorded it ({{file}}),
joining each step to its cause by the Reactive receipt and the callback's payload, never by time:
{{publishVerified}} of {{publishLoops}} publish loops and {{rebalanceVerified}} of {{rebalanceLoops}} rebalance loops
pass every check. Your browser looks up each transaction below on its own chain (`eth_getTransactionReceipt`,
read-only) and compares it with the record: mined, successful and in the recorded block.

<!-- @section mini-ran-checked -->
Read now: {{ok}} of {{total}} transactions are on chain as recorded.

<!-- @section mini-ran-gate -->
**The gate opened on chain** (CLOSED → CALIBRATED, Lasna block {{block}}, {{utc}} UTC; a window coverage of
{{coverage}}) at the same tape tick as in the Foundry rehearsal, 19:38 UTC in tape time, and stayed open to the
window's end at 20:16, covering Aave's 99% at 19:45 and the locks at 19:59 and 20:11. It is a revocable license:
across 398 bank crunches it was open at the onset 41.5% of the time, less than on ordinary ticks (63%; the bank rate
is the twin's, S0.1e).

<!-- @section mini-ran-skips -->
**Foresight's pokes were held back.** With its gate open, {{n}} of Foresight's publishes were material, and after
each acknowledgement it held its poke back because the team's scheduler for vault B had run within its minimum gap
(`SKIP_MIN_GAP`): Foresight never overrides the team scheduler's own minimum gap. A poke can make the team's strategy
run sooner than its own schedule would, at most once per its minimum gap and only while the gate is open. No Foresight
poke reached the team's scheduler on chain; in the Foundry rehearsal one did, and the run it caused had nothing to
move.

<!-- @section mini-ran-runs -->
**Vault B's runs**, each started by the team's scheduler on its own trigger (a depositor's withdrawal or its cron);
vault A, on the team's bot, ran on the same triggers. Foresight observed every one of vault B's runs. Both of vault
B's runs that moved funds (requests …929 and …930, the later at Lasna block 9,882,557) came before the gate opened at
block 9,883,180, while ForesightStrategy passed the bot's plan through unchanged, and vault A's runs at the same Lasna
blocks moved the same 9.673 and 9.234 tWETH.

<!-- @section mini-ran-intro -->
**Foresight's contract as the run left it.** The run is over (the tape closed at 21:54 UTC on 2026-12-03), so this
panel is not live: it reads FR-LAB on Lasna now, and what it shows is the state its last tick left, with nothing new
arriving.

<!-- @section mini-base -->
The vault side on Base Sepolia is deployed ({{file}}):

<!-- @section s02-title -->
## On-chain test: S0.2, the nested poke

<!-- @section s02-intro -->
A reactive contract (SpikePoker, on Lasna), inside its own `react()`, pokes the team's unmodified scheduler (the
team's ReallocationReactive, deployed for this test). The scheduler's callback reaches the team's allocator on Base
Sepolia, and its acknowledgement comes back to Lasna. Each row is one loop: a ping on Base Sepolia, the poke and the
scheduler's request in one Lasna transaction, the allocator's answer on Base Sepolia, and the scheduler's
acknowledgement on Lasna. A loop passes when the allocator answers Executed, NoOp or Cooldown and the acknowledgement
matches. This is a check of transport only; it says nothing about protection. The test ran on 2026-12-03 and is over:
the spike's scheduler is paused and owned by our deployer key again, so no new loops appear.

<!-- @section s02-live -->
Read now from Lasna and Base Sepolia, the same events `npx tsx ops/loops.ts` reads.

<!-- @section s02-tally -->
{{passed}} of {{poked}} poked loops closed with a passing status (Executed, NoOp or Cooldown, with the
acknowledgement seen); {{skipped}} skipped by SpikePoker's own gate; {{open}} still open; {{failed}} failed. The pass
mark is {{mark}} of {{mark}} poked loops (S0.2).

<!-- @section s02-verdict-pass -->
**Pass** (S0.2): {{passed}} poked loops closed with a passing status, {{mark}} were needed, and none failed or is
still open. It checks transport only.

<!-- @section s02-verdict-not-yet -->
**Not yet** (S0.2): {{passed}} poked loops passing, {{mark}} needed; {{open}} still open.

<!-- @section s02-verdict-failed -->
**Failed** (S0.2): {{failed}} poked loops closed with a failing status.

<!-- @section s02-snapshot -->
The committed snapshot ({{file}}), written by `npx tsx ops/loops.ts --json` and read at Base Sepolia block
{{baseHead}} and Lasna block {{lasnaHead}}. Its verdict line: “{{verdictLine}}”

<!-- @section s02-snapshot-missing -->
**No committed snapshot yet.** The repository has no `reports/s02-loops.json`; it is written by
`npx tsx ops/loops.ts --json reports/s02-loops.json`. The live table above does not depend on it.

<!-- @section s02-none -->
No S0.2 deployment record was found when this site was built (`reports/deployments/spike-s02.json`).

<!-- @section rpc-error -->
**The read failed:** {{error}}. Public endpoints rate-limit and sometimes time out; try again in a minute.

<!-- @section o2-title -->
## On-chain test: O2, the split tick's continuation

<!-- @section o2-body -->
In v1.2 each tick runs in hops that the forecaster chains through its own `TickContinue` event, which carries a data
word. O2 checked this on Lasna with a probe contract (On-chain test, O2): from a cron-triggered `react()` it emitted
`TickContinue` to itself with a data word, and on each delivery it checked the word and burned about the gas of a hop
C or a hop A reaction. Over 10 cron ticks, 20 of 20 deliveries arrived with the word intact and none bad, both of a
tick's deliveries in one Lasna block, two blocks after the tick's Cron100 log, and every reaction burned at least its hop's gas (the least:
183,113 against hop C's 180,000 and 293,357 against hop A's 290,000). This is a check of transport only; it says
nothing about protection.

<!-- @section o2-record -->
The probe ran on 2026-12-03 and is stopped, its cron off: its
[deployment](https://lasna.reactscan.net/tx/0xd939def5145f37124d76132a384405cdd76246018ca3c7f13ae5417768d312cf) and
its [stop](https://lasna.reactscan.net/tx/0xd7c7f78511d1f34a9b3ee8ab265d9b28459a5f0fcbb91be4687960cab1a96ba0) on
Lasna. Its address comes from {{file}}.

<!-- @section o2-none -->
No O2 probe record was found when this site was built (`reports/deployments/spike-o2.json`).
