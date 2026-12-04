<!-- The home page's prose (spec v1.2 D36, section 11). Sections are picked by name in src/pages/home.tsx; `{{name}}`
placeholders are filled from the committed data, and `site:` links point at the site's other pages. -->

<!-- @section intro -->
Foresight watches the supply runs that the Reactive team's unmodified Morpho Vault V2 allocator never reacts to, and
can poke the team's own scheduler; this part needs no AI.

<!-- @section intro-more -->
In the v1.2 design, five learners train or adapt inside
`react()` and an on-chain Hedge combines them into one forecast, which is scored against a tuned rule in public
events, in a Foundry replay of the KelpDAO day and on Lasna. FR-MAIN, the mainnet shadow, is built and
fork-rehearsed but not deployed for this submission.

<!-- @section replay -->
**By our pre-declared rule, Foresight's vault does not win: it ties the tuned-rule arm on stuck time at more idle.**
On the KelpDAO day replayed in Foundry with every arm (commit `0318e8b`, run 1; a replay, not live), vault B
(Foresight) and vault D (the tuned rule under the same gate) each had 72 s of stuck exits, B at 685 and D at 672 bps
idle. Both fixed-point checks of the chain's arithmetic missed their tolerances. The gate check was met: on the
KelpDAO replay the gate was open from 19:27 to 20:23 UTC, covering Aave's 99% at 19:45 and the locks at 19:59 and
20:11. It opened because the forecaster began to miss, and it is a revocable license: across 398 bank crunches it was
open at the onset 41.5% of the time, less than on ordinary ticks (63%; the bank rate is the twin's, S0.1e). KelpDAO is
a day every study had seen: the replay checks the implementation and is never evidence for a claim. Every
pre-registered row, misses first: [the results](docs/research/RESULTS-v1.2.md).

<!-- @section found -->
What we found, in our simulations (Twin: S0.1c, S0.1d): reacting alone did not reduce depositors' stuck time; a
withdrawable floor had less of it, at a cost in idle cash that by our pre-declared rule makes it not a win; and our
learner is not distinguishable from a well-tuned rule on the July holdout and bank-clean. That floor is our own
strategy contract (ForesightStrategy) in its static mode, with no forecast and no AI (lab arm C2).

<!-- @section gap -->
The team's allocator never reacts to other lenders leaving its markets (the team's design decision D9); with its
shipped config it reacts to the vault's own flows and a 4.8 h heartbeat. Foresight watches those withdrawals with a
self-influence guard and pokes the team's own scheduler, unmodified.

<!-- @section hero-title -->
## The KelpDAO crunch, replayed

<!-- @section hero-pending -->
**Pending: `reports/demo/demo.json` was not found when this site was built; `make demo` writes it.** This chart
replays the KelpDAO crunch window of 2026-04-18 in Foundry, from the committed state. It shows the actual peak
utilization of the market the team's strategy allocates into (dashed) and the published q90 (solid); other lenders'
withdrawals along the time axis; the vault's runs, the team's own and Foresight's pokes; the intervals with the gate
open; and two strips under it: the marginal effect of the network, with the linear head, in basis points against the
threshold for acting, and the ensemble minus the tuned rule.

Nothing is drawn without that file: this page shows no simulated or placeholder series for the crunch.

<!-- @section hero-invalid -->
**`reports/demo/demo.json` is present but holds no chart this page can draw.** The reasons are listed below; the
chart stays empty rather than guess.

<!-- @section hero-caption -->
REPLAY of Ethereum mainnet, 2026-04-18, {{venue}}; no claims are drawn from it, and the team's allocator runs its
default configuration. Dashed: the actual peak utilization of {{market}}. Solid: the published q90, as the store
receives it. Shaded: the gate open. Marks above the plot: the vault's runs; bars on the time axis: other lenders'
withdrawals.

<!-- @section hero-strips -->
Under the chart: the marginal effect of the network, with the linear head (the published forecast minus the same mix
without the network and the linear head, in basis points; the dashed line is the threshold for acting) and the
ensemble minus the tuned rule, in basis points.

<!-- @section labels -->
Every result on this site carries one of five labels. **Live (mainnet shadow)**: the mainnet instance (Reactive
mainnet to Base), a shadow that steers no vault; built and fork-rehearsed but not deployed for this submission. **On-chain replay**: the KelpDAO crunch
window replayed on Lasna and Base Sepolia through the team's allocator in its shipped config (the Mini, a short testnet
replay; no claims are drawn from it). **On-chain test**: a testnet check of one mechanism with no tape (here S0.2's
transport and O2's split tick); it says nothing about protection. **Foundry**: our bytecode run locally against the
real Reactive system contract, Morpho and Vault V2. **Twin**: the offline research simulation (float, except the
fixed-point row, a Python recomputation of the chain's arithmetic labelled by its study; on data every study had
seen).

<!-- @section status-live-pending -->
Not deployed yet: FR-MAIN, the mainnet shadow, is built and fork-rehearsed. If it is deployed, its first verdict
comes seven days after its configuration is locked. [The live page](site:live/) shows what it would show.

<!-- @section status-live-deployed -->
Deployed. [The live page](site:live/) reads its tier, coverage and debt from Reactive mainnet in your browser.

<!-- @section status-mini-pending -->
Not deployed yet; the run waits for its funding.

<!-- @section status-mini-base -->
The vault side on Base Sepolia is deployed; the reactive side on Lasna and the run wait for their funding. Vault A
runs the team's bot, vault B runs Foresight. Its window was rehearsed in Foundry (the Foundry row).

<!-- @section status-mini-ran -->
Ran on Lasna and Base Sepolia on 2026-12-03: a REPLAY of the KelpDAO crunch window, not live; no claims are drawn from
it. Missed first: its trace did not equal the Foundry rehearsal's (949 against 951 events). Every publish loop (11 of
11) and every rebalance loop (6 of 6) passes every check; the gate opened at the rehearsal's tape tick; vault B ran 3
times on the team's own triggers, and Foresight's 3 pokes were held back by the team scheduler's minimum gap.
[The live page](site:live/) links every transaction of three loops and looks each one up on chain in your browser.

<!-- @section status-mini-deployed -->
Deployed. [The live page](site:live/) reads the forecaster from Lasna in your browser.

<!-- @section status-s02 -->
S0.2: a reactive contract, inside its own `react()`, pokes the team's unmodified scheduler, and the scheduler's
callback reaches the team's allocator on Base Sepolia. {{s02Tally}} {{s02Verdict}} [The live page](site:live/) reads
every loop from both chains.

O2: v1.2's split tick on Lasna, where the forecaster chains a tick's hops through its own `TickContinue` event with a
data word. A probe contract received 20 of 20 such deliveries over 10 cron ticks with the word intact, each reaction
burning at least its hop's gas (On-chain test, O2). Both tests are over: S0.2's scheduler is paused, O2's probe is
stopped.

<!-- @section status-s02-pending -->
S0.2: no deployment record found.

<!-- @section status-foundry -->
At commit `0318e8b`, after the pre-registration was frozen (`eedcf1e`), the KelpDAO day was replayed with every arm
and scored against it (the verdict at the top of this page), and the Mini's window was rehearsed: runs of the
Foresight vault 4, runs whose plans differ from the bot's 0 (the chart above). No claims are drawn from either.

At commit `f4baa35` the v1.2 Foundry suites pass, among them the full loop on v1.2 (forecast, store,
acknowledgement, poke of the team's scheduler, the team's allocator; `test/e2e/FullLoop.t.sol`) and the closed-gate
tests (a closed gate never pokes; `test/reactive/ClosedGatePoke.t.sol`). Per run, the vault is at least as liquid as
the team's bot would have left it from the same state: a fuzz property through the team's real code. The TypeScript
twin reproduces the warm start's hashes; its publish path is not covered yet. `make demo-loop` runs one loop on a
synthetic fixture with a relaxed gate (a harness check, not the Mini's configuration).

<!-- @section status-twin -->
Done. Every number carries its study (S0.1c, S0.1d, S0.1e); the table below.

<!-- @section results-intro -->
The table below is the result table of the repository's README, copied in when this site was built. Every row names
its study. Every row is from the offline research twin (float) except the fixed-point row, a Python recomputation of
the chain's arithmetic, which shows its study label instead of the Twin label; that row also gives the Foundry
replay's own fixed-point check, with its Foundry label in the row.

<!-- @section results-missing -->
The README's result table was not found when this site was built. Read it in the repository's `README.md`.

<!-- @section prereg-link -->
Each instance's configuration is locked on chain before its run; the KelpDAO replay checks the implementation; the
clean test is a forward record on data no study has seen (new bank episodes, or a Reactive mainnet record if FR-MAIN is
deployed later), which has no result yet. [The pre-registration page](site:prereg/) lists the hashes and what is
frozen so far.
