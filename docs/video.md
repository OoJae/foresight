# Video script (2:50, three beats)

**Source:** [`docs/design/v1.2-pitch.md`](design/v1.2-pitch.md) §4.2 as of 2026-12-03, copied, then brought in line with
spec v1.2 §11 (the changes are listed at the end). The claims lint (`ops/claims_lint.ts`) checks this file, numbers
included: every number spoken or shown is in `research/v12/prereg_numbers.json` or carries its study label in its row.
Internal names (spec §11 "Labels") stay out of the video.

**Before the shoot:** `make mini`'s scan (build plan P4) lists every run where Foresight's plan differs from the bot's.
If it lists none, the "honest row" below is the script from the start, not a fallback. Every on-chain shot uses real
hashes picked from logs after the run; a shot whose evidence is missing uses its fallback line and is never staged.

## Script

| Time | On screen | Voice (short) | Source |
|---|---|---|---|
| **Beat one: the gap** | | | |
| 0:00–0:15 | Chart: dashed utilization and the rug of other lenders' withdrawals only | "18 April 2026: curator vaults pull 25,133 ETH out of Morpho WETH markets. In 27 minutes, five markets pass 99%. A Vault V2 depositor can only exit through idle cash and one liquidity market." | the KelpDAO tape |
| 0:15–0:45 | The D9 sentence quoted on screen (team repo, `bf6f162`); a grey "next heartbeat: up to 4.8 h" arrow | "The Reactive team's allocator rebalances on the vault's own flows. By design it never reacts to other lenders leaving, because its own runs emit the same events. Foresight watches those withdrawals with a guard that filters out the vault's own adapter, and pokes the team's own scheduler. That part needs no AI." | team `deploy/example.json` |
| **Beat two: the loop, on chain** | | | |
| 0:45–1:15 | Three-box diagram: Morpho + Aave → Foresight → the team's scheduler → the team's allocator, "0 lines of team code changed". Lower third: `TierChanged` → `setForecast` → `ForecastAck` → `RRPoked` → `RebalanceProcessed`, five short hashes | "This is the team's unmodified allocator on Lasna and Base Sepolia, in its shipped configuration. One loop, end to end, every hash real." | the Mini's transactions |
| 1:15–1:35 | The `explainVault` diff of a run (if the scan found one) or the honest row | Either "Equalize planned X into a market that locked; Foresight held it back." or "In this replay the two vaults came out the same. Here is why." Then: "Per run, the vault is at least as liquid as the team's bot would leave it from the same state, fuzzed 32,768 times; a poke can make it run sooner, only while the gate is open." | Foundry fuzz; the Mini |
| **Beat three: what the AI does and does not do** | | | |
| 1:35–2:05 | Chart with the forecast line and the two strips (the network's effect in basis points against the threshold for acting; the ensemble minus the tuned rule). Beside the strip: "material publishes flipped: 643 of 2,248 (against the last published value); float twin, S0.1e" | "Five learners train inside `react()`: three conformal rules, an echo-state network and a linear head. An on-chain Hedge combines them and publishes its weights; at the rate July data chose, it is an equal average. In our bank simulation the network moves the forecast by a median 7.5 basis points, against 2 points for acting; without it, 14 of 3,206 run plans would change. It is calibrated, and it learns online, but that only brings it back to a well-tuned rule's level. It does not beat that rule, and we publish that." | S0.1c, S0.1e |
| 2:05–2:25 | The vault table (the team's bot, the bot poked on supply runs, a static floor, the ensemble) as one line each, with each arm's idle | "In our simulation, running the team's strategy sooner did not protect depositors. A withdrawable floor had the least stuck time, at about one point of idle, and by our own pre-declared rule that is not a win. Sizing it by our forecast added nothing over current utilization." | S0.1c, S0.1d |
| 2:25–2:40 | The `/live` page: the mainnet instance's gate state with its reason, coverage with its label count, debt 0, the age of its last training step | "On Reactive mainnet the same contract keeps a forward record nobody can tune on." | Live |
| 2:40–2:50 | Proof wall: the `PreRegistry` commit transaction, the `ConfigLocked` transaction, "team bytecode: identical", `make demo`; the title line | "Configuration locked on chain before the run. The replay checks the implementation; the forward record is the test, first verdict on [DATE: the mainnet lock plus seven days]. Run it yourself with `make demo`." | the transactions |

## Fallback lines (pitch Appendix C)

| If this has not happened by the shoot | Shot | Use instead |
|---|---|---|
| The Mini ran on chain | 0:45–1:15 | `make demo` footage, captioned "in Foundry, on the real Reactive system contract"; voice: "This is the team's unmodified allocator in Foundry, in its shipped configuration. One loop, end to end." Our testnet transport check may be shown with its own hashes, captioned "transport check, no tape" |
| `make mini`'s scan found a differing run | 1:15–1:35 | The honest row: "In this replay the two vaults came out the same. Here is why." |
| The mainnet instance is live | 2:25–2:40 | "On Reactive mainnet the same contract will keep a forward record nobody can tune on." No `/live` page on screen |
| The configuration was locked on chain | 2:40–2:50 | "Pre-declared in git before evaluation; the forward record is the test." |
| `make demo` exists | 2:40–2:50 | Drop "Run it yourself with `make demo`"; show `make reproduce` |

## Rules for the shoot

- Never show a heatmap, the frozen-copy or linear-head columns, the four-arm Foundry table or three forecaster
  instances. Those go to the README.
- Every hash on screen is a real one, picked from logs after the run.
- The 1:35 numbers are the twin's (S0.1e) and say "in our bank simulation". If the Mini's or `make reproduce`'s events
  give their own measurement before the shoot, the strip shows those, labelled with their venue; the voice keeps the
  twin's bank numbers. The KelpDAO 0.5 bp is never spoken without its clamp caveat, so the voice uses the bank's 7.5 bp.
- The run-plan count (14 of 3,206) is never shown without the material-publish count (643 of 2,248) beside it.
- The REPLAY caption reads "REPLAY of Ethereum mainnet, 2026-04-18, no claims; team default configuration".

## Changes from the pitch's §4.2 (spec §11)

- 2:05–2:25: "A withdrawable floor did, at about one point of idle" became "had the least stuck time, at about one
  point of idle, and by our own pre-declared rule that is not a win" (§11 "What protected": never without the idle
  cost, and the floor is not a win by the winner rule). The table lists the arms in plain words, not by letter.
- 0:45–1:15 and 2:25–2:40: internal names ("Foresight RC", "team RR", "FR-MAIN", `TrainStep`) replaced by plain words.
- 2:40–2:50: the date placeholder is written so that it renders in Markdown.
- The beats are spelled out in words, the fallback lines of pitch Appendix C are added, and each row carries its
  source.
