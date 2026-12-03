<!-- The home page's prose (spec v1.2 D36, section 11). Sections are picked by name in src/pages/home.tsx; `{{name}}`
placeholders are filled from the committed data, and `site:` links point at the site's other pages. -->

<!-- @section intro -->
Foresight watches the supply runs that the Reactive team's unmodified Morpho Vault V2 allocator never reacts to, and
can poke the team's own scheduler; this part needs no AI. In the v1.2 design, five learners train or adapt inside
`react()` and an on-chain Hedge combines them into one forecast, which will be scored against a tuned rule, in
public, on Reactive mainnet.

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
**Pending: `make demo` after the pre-registration freeze.** This chart replays the KelpDAO crunch window of
2026-04-18 in Foundry, from the committed state, once the pre-registration is frozen. It will show the actual peak
utilization of the market the team's strategy allocates into (dashed) and the published q90 (solid); other lenders'
withdrawals along the time axis; the vault's runs, the team's own and Foresight's pokes; the intervals with the gate
open; and two strips under it: the marginal effect of the network, with the linear head, in basis points against the
threshold for acting, and the ensemble minus the tuned rule.

Nothing is drawn before that run exists: this page shows no simulated or placeholder series for the crunch.

<!-- @section hero-invalid -->
**`reports/demo/demo.json` is present but holds no chart this page can draw.** The reasons are listed below; the
chart stays empty rather than guess.

<!-- @section hero-caption -->
REPLAY of Ethereum mainnet, 2026-04-18, {{venue}}; no claims are drawn from it, and the team's allocator runs its
default configuration. Dashed: the actual peak utilization of {{market}}. Solid: the published q90, as the store
receives it. Shaded: the gate open.

<!-- @section hero-strips -->
Under the chart: the marginal effect of the network, with the linear head (the published forecast minus the same mix
without the network and the linear head, in basis points; the dashed line is the threshold for acting) and the
ensemble minus the tuned rule, in basis points.

<!-- @section labels -->
Every result on this site carries one of five labels. **Live (mainnet shadow)**: the mainnet instance (Reactive
mainnet to Base), a shadow that steers no vault. **On-chain replay**: the KelpDAO crunch window replayed on Lasna and
Base Sepolia through the team's allocator in its shipped config (the Mini, a short testnet replay; no claims are drawn
from it). **On-chain test**: a testnet check of one mechanism with no tape (here S0.2's transport and O2's split
tick); it says nothing about protection. **Foundry**: our bytecode run locally against the real Reactive system contract, Morpho and Vault
V2. **Twin**: the offline research simulation (float, except the fixed-point row, a Python recomputation of the chain's
arithmetic labelled by its study; on data every study had seen).

<!-- @section status-live-pending -->
Not deployed yet. The mainnet instance keeps a forward record nobody can tune on; its first verdict comes seven days
after its configuration is locked. [The live page](site:live/) shows what will appear.

<!-- @section status-live-deployed -->
Deployed. [The live page](site:live/) reads its tier, coverage and debt from Reactive mainnet in your browser.

<!-- @section status-mini-pending -->
Not deployed yet; the run waits for the pre-registration freeze.

<!-- @section status-mini-base -->
The vault side on Base Sepolia is deployed; the reactive side and the run wait for the pre-registration freeze.
Vault A runs the team's bot, vault B runs Foresight.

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
At commit `9246f12` the v1.2 Foundry suites pass, among them the full loop on v1.2 (forecast, store,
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
the chain's arithmetic, which shows its study label instead of the Twin label.

<!-- @section results-missing -->
The README's result table was not found when this site was built. Read it in the repository's `README.md`.

<!-- @section prereg-link -->
Each instance's configuration is locked on chain before its run; the KelpDAO replay checks the implementation; the
clean test is the forward mainnet record. [The pre-registration page](site:prereg/) lists the hashes and what is
frozen so far.
