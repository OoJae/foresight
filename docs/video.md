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
| 0:00–0:15 | 0:00–0:05, a one-line title as a lower third, in spec §11's "What Foresight adds mechanically" words: "Foresight: watches other lenders' withdrawals and pokes the Reactive team's own scheduler, unmodified". Then the chart: dashed utilization and the rug of other lenders' withdrawals only | "18 April 2026: curator vaults pull 25,133 ETH out of Morpho WETH markets. Within 27 minutes, Aave's WETH market and four Morpho WETH markets pass 99%. A Vault V2 depositor can only exit through idle cash and one liquidity market." | the KelpDAO day, from archive reads ([`docs/spec.md`](spec.md) §2, spec v1.1): "a 25,133 ETH supply run by curator vaults, with 0 liquidations"; its table: 99% reached from 19:45:23 (Aave) to 20:11:59 UTC (the fourth Morpho market), 26 min 36 s |
| 0:15–0:45 | The D9 sentence quoted on screen (team repo, `bf6f162`); a grey "next heartbeat: up to 4.8 h" arrow | "The Reactive team's allocator rebalances on the vault's own flows. By design it never reacts to other lenders leaving, because its own runs emit the same events. Foresight watches those withdrawals with a guard that filters out the vault's own adapter, and pokes the team's own scheduler. That part needs no AI." | team `deploy/example.json` |
| **Beat two: the loop, on chain** (while the Mini's fallback is in use: "The loop: in Foundry, and an on-chain transport check") | | | |
| 0:45–1:15 | Three-box diagram: Morpho + Aave → Foresight → the team's scheduler → the team's allocator, "0 lines of team code changed". Lower third: `TierChanged` → `setForecast` → `ForecastAck` → `RRPoked` → `RebalanceProcessed`, five short hashes | "This is the team's unmodified allocator on Lasna and Base Sepolia, in its shipped configuration. One loop, end to end, every hash real." | the Mini's transactions |
| 1:15–1:35 | The `explainVault` diff of a run (if the scan found one) or the honest row | Either "Equalize planned X into a market that locked; Foresight held it back." or "In this replay the two vaults came out the same. Here is why." Then: "Per run, the vault is at least as liquid as the team's bot would leave it from the same state; a fuzz test checks that through the team's own code. A poke can make it run sooner, only while the gate is open." | Foundry fuzz (`test/vault/ForesightDominance.t.sol`; no run count is quoted, spec §11); the Mini |
| **Beat three: what the AI does and does not do** | | | |
| 1:35–2:05 | Chart with the forecast line and the two strips (the effect of the network, with the linear head, in basis points against the threshold for acting; the ensemble minus the tuned rule). Beside the strip: "without the network and the linear head, material publishes flipped: 643 of 2,248 (against the last published value); float twin, S0.1e" | "Five learners train or adapt inside `react()`: three conformal rules, an echo-state network and a linear head. An on-chain Hedge combines them and publishes its weights; at the rate July data chose, it is an equal average. In our bank simulation the network, with the linear head, moves the forecast by a median 7.5 basis points, against 2 percentage points for acting; without them, 14 of 3,206 run plans would change, and 643 of 2,248 material publishes would flip. It is calibrated, and it learns online, but that only brings it back to a well-tuned rule's level. It does not beat that rule, and we publish that." | S0.1c, S0.1e |
| 2:05–2:25 | The vault table (the team's bot, the bot poked on supply runs, a static floor: our own strategy contract in its static mode) as one line each, with each arm's stuck-minutes and idle; caption: "no forecast arm wins by our rule" | "In our simulation, running the team's strategy sooner did not protect depositors. Our own strategy contract, in its static mode with no forecast and no AI, had the least stuck time, at about one percentage point of idle, and by our own pre-declared rule that is not a win. Sizing it by our forecast added nothing over current utilization." | S0.1c, S0.1d, S0.1e; spec §8 (the static floor is `ForesightStrategy` in its static mode) |
| 2:25–2:40 | The `/live` page: the mainnet instance's gate state with its reason, coverage with its label count, debt 0, the age of its last training step | "On Reactive mainnet the same contract keeps a forward record nobody can tune on." | Live |
| 2:40–2:50 | Proof wall: the `PreRegistry` commit transaction, the `ConfigLocked` transaction, "team bytecode: identical", the command (`make demo-loop` until the pre-registration freeze, `make demo` after it); the title line | "Configuration locked on chain before the run. The replay checks the implementation; the forward record is the test, first verdict on [DATE: the mainnet lock plus seven days]." Then, until the freeze: "Run one loop yourself with `make demo-loop`." After it: "Run it yourself with `make demo`." | the transactions; `make demo-loop` (`DemoOpenGateFixtureTest`), `make demo` after the freeze |

## Fallback lines (pitch Appendix C)

| If this has not happened by the shoot | Shot | Use instead |
|---|---|---|
| The Mini ran on chain | Beat two's title | "The loop: in Foundry, and an on-chain transport check" |
| The Mini ran on chain | 0:45–1:15 | `make demo` footage (`make demo-loop` until the pre-registration freeze), captioned "in Foundry, on the real Reactive system contract"; voice: "This is the team's unmodified allocator in Foundry, in its shipped configuration. One loop, end to end." Beside it, the two on-chain transport checks, each with its own hashes and captioned "transport check, no tape": the nested poke, 10 of 10 poked loops through the team's unmodified scheduler and allocator (On-chain test, S0.2, with loop 1's four transactions), and the split tick's continuation, 20 of 20 deliveries over 10 ticks with the data word intact (On-chain test, O2, with the probe's deploy and stop transactions). Neither is a replay, and neither says anything about protection |
| `make mini`'s scan found a differing run | 1:15–1:35 | The honest row: "In this replay the two vaults came out the same. Here is why." |
| The mainnet instance is live | 2:25–2:40 | "On Reactive mainnet the same contract will keep a forward record nobody can tune on." No `/live` page on screen |
| The configuration was locked on chain | 2:40–2:50 | "Pre-declared in git before evaluation; the forward record is the test." |
| The pre-registration freeze (F1) has happened, so `make demo` runs | 2:40–2:50 | The proof wall shows `make demo-loop`, captioned "synthetic fixture, relaxed gate: a harness check", and the voice says "Run one loop yourself with `make demo-loop`." (`make reproduce` waits for the freeze too) |

## Rules for the shoot

- Never show a heatmap, the frozen-copy or linear-head columns, the four-arm Foundry table or three forecaster
  instances. Those go to the README.
- Every hash on screen is a real one, picked from logs after the run.
- The two on-chain transport checks (the nested poke, S0.2; the split tick's continuation, O2) are captioned
  "transport check, no tape" whenever they are on screen, with their own hashes, and are never shown as the replay or
  as protection.
- The 1:35 numbers are the twin's (S0.1e) and say "in our bank simulation". If the Mini's or `make reproduce`'s events
  give their own measurement before the shoot, the strip shows those, labelled with their venue; the voice keeps the
  twin's bank numbers. The KelpDAO 0.5 bp is never spoken without its clamp caveat, so the voice uses the bank's 7.5 bp.
- The run-plan count (14 of 3,206) is never shown or spoken without the material-publish count (643 of 2,248) beside
  it.
- No fuzz-run count is spoken or shown: none is recorded (spec §11 "Liquidity per run").
- The vault table never shows a forecast arm without the tuned rule's arm at the same floor; the cut at 2:05 shows
  none. If the trigger's timing is mentioned, it is spec §11's "How soon the vault runs" sentence in full, with the
  trigger's stuck-minutes beside it and with the ungated-trigger qualifier (spec §11), and never as a warning.
- A poke is never described as possible with the gate closed: a closed gate never pokes, including the wind-down it
  publishes as it closes and an acknowledgement that arrives after it closed.
- The REPLAY caption reads "REPLAY of Ethereum mainnet, 2026-04-18, no claims; team default configuration".

## Changes from the pitch's §4.2 (spec §11)

- 0:00–0:15: "five markets pass" became "Aave's WETH market and four Morpho WETH markets pass", which is what the
  source says (spec v1.1 §2's table: the first of the five is Aave's); the withdrawal stays "out of Morpho WETH
  markets", as the pitch words it (spec v1.1 §2: "a 25,133 ETH supply run by curator vaults").
- 1:15–1:35: the fuzz-run count dropped: it has no recorded run (spec §11 "Liquidity per run").
- 1:35–2:05: "points" became "percentage points", "train" became "train or adapt" (spec §11 "On-chain learners"), and
  the voice speaks the material-publish flips next to the run-plan flips. "The network" became "the network, with the
  linear head", on screen and in the voice: the measured effect removes both (spec §11 "What the AI changes", rule
  (iv)).
- 2:05–2:25: "A withdrawable floor did, at about one point of idle" became "had the least stuck time, at about one
  percentage point of idle, and by our own pre-declared rule that is not a win" (§11 "What protected": never without
  the idle cost, and the floor is not a win by the winner rule). The table lists the arms in plain words, not by
  letter, and leaves out the ensemble's arm: shown without the tuned rule's arm at the same floor, it would suggest
  that a forecast helps depositors, which no study showed.
- 2:05–2:25 (phase G): the voice now names whose arm it is, as the pitch's 2:05 line does (J6-8, spec §11 "What
  protected"): "Our own strategy contract, in its static mode with no forecast and no AI, had the least stuck time …",
  in place of "A withdrawable floor had the least stuck time …"; the pitch's "one point" stays "one percentage point",
  and the table's static floor is labelled as our own strategy contract in its static mode.
- 0:45–1:15 and 2:25–2:40: internal names ("Foresight RC", "team RR", "FR-MAIN", `TrainStep`) replaced by plain words.
- 2:40–2:50: the date placeholder is written so that it renders in Markdown.
- The beats are spelled out in words, the fallback lines of pitch Appendix C are added, and each row carries its
  source.
- 0:00–0:05 (phase H): a one-line title opens the video, in spec §11's "What Foresight adds mechanically" words, so
  the viewer knows from the first frame what Foresight does with no AI.
- Beat two (phase H): while the Mini's fallback is in use, the beat is titled "The loop: in Foundry, and an on-chain
  transport check", and it may show the two on-chain transport checks, each captioned "transport check, no tape": the
  nested poke at ten of ten poked loops (S0.2) and the split tick's continuation at twenty of twenty deliveries (O2),
  each with its own transaction hashes.
- 2:40–2:50 (phase H): the proof wall names `make demo-loop` until the pre-registration freeze and `make demo` after it;
  the old fallback to `make reproduce` is gone, since `make reproduce` also waits for the freeze.
