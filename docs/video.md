# Video script (2:50, three beats)

**Source:** [`docs/design/v1.2-pitch.md`](design/v1.2-pitch.md) §4.2 as of 2026-12-03, copied, then brought in line with
spec v1.2 §11 (the changes are listed at the end). The claims lint (`ops/claims_lint.ts`) checks this file, numbers
included: every number spoken or shown is in `research/v12/prereg_numbers.json` or carries its study label in its row.
Internal names (spec §11 "Labels") stay out of the video.

**Before the shoot:** `make mini`'s scan (build plan P4) lists every run where Foresight's plan differs from the bot's.
It ran at `0318e8b` (Foundry, the Mini's window, no claims) and listed none: 0 of 4 runs of the Foresight vault
(`reports/mini/scan.json`; `make demo` counts the same, `reports/demo/demo.json`). So the "honest row" below is the
script, not a fallback. **The Mini ran on chain on 2026-12-03** (On-chain replay; a REPLAY, not live; no claims):
beat two shows its loops, with the hashes `npx tsx ops/mini_loops.ts` recorded (`reports/mini-onchain.json`
`showcase`), and its own counts beside `make demo`'s. Every on-chain shot uses real hashes picked from logs after the
run; a shot whose evidence is missing uses its fallback line and is never staged.

## Script

| Time | On screen | Voice (short) | Source |
|---|---|---|---|
| **Beat one: the gap** | | | |
| 0:00–0:15 | 0:00–0:05, a one-line title as a lower third, in spec §11's "What Foresight adds mechanically" words: "Foresight: watches other lenders' withdrawals and pokes the Reactive team's own scheduler, unmodified". Then the chart: dashed utilization and the rug of other lenders' withdrawals only | "18 April 2026: curator vaults pull 25,133 ETH out of Morpho WETH markets. Within 27 minutes, Aave's WETH market and four Morpho WETH markets pass 99%. A Vault V2 depositor can only exit through idle cash and one liquidity market." | the KelpDAO day, from archive reads ([`docs/spec.md`](spec.md) §2, spec v1.1): "a 25,133 ETH supply run by curator vaults, with 0 liquidations"; its table: 99% reached from 19:45:23 (Aave) to 20:11:59 UTC (the fourth Morpho market), 26 min 36 s |
| 0:15–0:45 | The D9 sentence quoted on screen (team repo, `bf6f162`); a grey "next heartbeat: up to 4.8 h" arrow | "The Reactive team's allocator rebalances on the vault's own flows. By design it never reacts to other lenders leaving, because its own runs emit the same events. Foresight watches those withdrawals with a guard that filters out the vault's own adapter, and pokes the team's own scheduler. That part needs no AI." | team `deploy/example.json` |
| **Beat two: the loop, on chain** (the Mini ran on 2026-12-03, so its fallback title "The loop: in Foundry, and an on-chain transport check" is not used) | | | |
| 0:45–1:15 | Three-box diagram: Morpho + Aave → Foresight → the team's scheduler → the team's allocator, "0 lines of team code changed; on chain, its bytecode matches the team's pinned commit". First, the miss, as a caption kept on screen: "Missed: the trace check against our Foundry rehearsal: 949 events on chain against 951", and "first difference: tick 1's publish, whose lifetime the chain's own clock sets: 648 s on chain against 640 s in Foundry". Then the gate's opening on chain, captioned "On-chain replay: REPLAY of Ethereum mainnet, 2026-04-18, not live; no claims; team default configuration", as one publish loop, five short hashes in order: the tape's tick (Base Sepolia) → Foresight's tick (Lasna) → `TierChanged` and the publish (Lasna) → `setForecast` and `ForecastAck` (Base Sepolia) → the acknowledgement, which holds the poke back (Lasna): "Poke held back: the team's scheduler had just run, with 41 blocks of its 665-block minimum gap to go". Beside it, the bank onset rate: "The gate is a revocable license: across 398 bank crunches it was open at the onset 41.5% of the time, less than on ordinary ticks (63%); in our bank simulation, S0.1e". Below it, the run of the team's scheduler that held the poke back (vault B's request …930), five short hashes: a withdrawal from vault B → the scheduler's request → `RebalanceProcessed`, "Executed: 9.234 tWETH moved" → its acknowledgement → Foresight observes the run. Last: "Foresight never overrides the team scheduler's own minimum gap." | "This is Foresight and the team's unmodified scheduler on Lasna, with the team's allocator on Base Sepolia, in their shipped configuration, replaying the KelpDAO crunch: not live, every hash real. Its trace differs from our Foundry rehearsal's, so that check missed. The gate opened on chain at the same moment of the crunch as in the rehearsal, and its poke was held back, because the team's scheduler had just run: Foresight never overrides the team scheduler's own minimum gap." | `reports/mini-onchain.json` (`showcase`: the gate-open publish at tick 93 and vault B's request …930, the run that held the poke back; `trace`, `gate`, `pokeSkips`); `npx tsx ops/mini_loops.ts`; [`docs/research/RESULTS-v1.2.md`](research/RESULTS-v1.2.md) §10; the bank onset rate, S0.1e §5; the bytecode on chain: `script/verify_team_bytecode.sh`, its record [`reports/team-bytecode-mini.json`](../reports/team-bytecode-mini.json); the rule: `src/reactive/ForesightReactive.sol` `_poke` (it reads the scheduler's state and skips inside its minimum gap) |
| 1:15–1:35 | The honest row, on chain: "runs of the Foresight vault: 3, each on the team's own trigger" (…929 and …930, a depositor's withdrawal: Executed, 9.673 and 9.234 tWETH moved; …931, the team's cron: NoOp, nothing to move) and "Foresight's pokes that reached the team's scheduler: 0 of 3, all held back by its minimum gap (41, 459 and 237 blocks to go)" (On-chain replay, no claims); under it, as `make demo` counts it: "runs whose plans differ from the bot's: 0" (Foundry replay of the Mini's window, no claims). Then "Per run: at least as liquid as the team's bot would leave it from the same state", with "Foundry fuzz through the team's own code: test/vault/ForesightDominance.t.sol", and spec §11's Worst-case sentence: "A poke can make the team's strategy run sooner than its own schedule would, at most once per its minimum gap and only while the gate is open." | "On chain, the team's scheduler ran Foresight's vault three times on its own triggers, and Foresight held back all three of its pokes. In our Foundry replay of the same window, its plan equalled the bot's on every run." Then: "Per run, the vault is at least as liquid as the team's bot would leave it from the same state. A poke can make it run sooner, only while the gate is open." | `reports/mini-onchain.json` (`rebalanceLoops`, `pokeSkips`, `trace.counts`); `reports/demo/demo.json` (`counts`), `reports/mini/scan.json` (the scan: none listed); Foundry fuzz (`test/vault/ForesightDominance.t.sol`; no run count is quoted, spec §11); spec §11 "Worst case" |
| **Beat three: what the AI does and does not do** | | | |
| 1:35–2:05 | Chart with the forecast line and the two strips (the effect of the network, with the linear head, in basis points against the threshold for acting; the ensemble minus the tuned rule). Beside the strip: "without the network and the linear head, material publishes flipped: 643 of 2,248 (against the last published value); float twin, S0.1e" | "Five learners train or adapt inside `react()`: three conformal rules, an echo-state network and a linear head. An on-chain Hedge combines them and publishes its weights; at the rate July data chose, it is an equal average. In our bank simulation the network, with the linear head, moves the forecast by a median 7.5 basis points, against 2 percentage points for acting; without them, 14 of 3,206 run plans would change, and 643 of 2,248 material publishes would flip. It is calibrated, and it learns online, but that only brings it back to a well-tuned rule's level. It does not beat that rule, and we publish that." | S0.1c, S0.1e |
| 2:05–2:25 | The vault table (the team's bot, the bot poked on supply runs, a static floor: our own strategy contract in its static mode) as one line each, with each arm's stuck-minutes and idle; caption: "no forecast arm wins by our rule", and under it, labelled "Foundry replay of the KelpDAO day": "By our pre-declared rule, Foresight's vault does not win: it ties the tuned-rule arm on stuck time at more idle" | "In our simulation, running the team's strategy sooner did not protect depositors. Our own strategy contract, in its static mode with no forecast and no AI, had the least stuck time, at about one percentage point more idle than the team's bot, and by our own pre-declared rule that is not a win. Sizing it by our forecast added nothing over current utilization." | S0.1c, S0.1d, S0.1e; spec §8 (the static floor is `ForesightStrategy` in its static mode); the second caption: `reports/reproduce.json` (`verdictBWins` false; [`docs/research/RESULTS-v1.2.md`](research/RESULTS-v1.2.md) §1) |
| 2:25–2:40 | No `/live` page (the mainnet instance is not live): "Reactive mainnet: the mainnet shadow is ready to deploy; not live yet" | "On Reactive mainnet, a shadow of the same contract is ready to deploy; it is not live yet." | `docs/operations.md` O5 (`script/DeployMainnet.s.sol`, run end to end on anvil forks at `b23a4e6`); no deployment record (`reports/deployments/mainnet-reactive.json` does not exist) |
| 2:40–2:50 | Proof wall: "Configuration locked on chain before the run; the replay checks the implementation; the forward record is the test." (the Mini's lock); the pre-registration frozen in git (commit and sha256 in full), the `PreRegistry` commit of that sha256 and the `ConfigLocked` transaction (Lasna block 9,870,744), in full; "team bytecode: matches the team's pinned commit (immutables masked), on chain and in Foundry"; the gate-open loop's five transactions in full, with latency per chain; the command `make demo`; the title line | "Configuration locked on chain before the run; the forward record is the test." Then: "Run it yourself with `make demo`." | the freeze (`reports/prereg/v1.2.sha256` and git); the Mini's commits and lock (`broadcast/Commit.s.sol/5318007/`, `reports/mini-onchain.json` `lock`); the bytecode: `script/verify_team_bytecode.sh`, its record [`reports/team-bytecode-mini.json`](../reports/team-bytecode-mini.json), and `test/integration/TeamBytecode.t.sol`; `reports/mini-onchain.json` `showcase`; `make demo` (it runs since the pre-registration freeze, F1 at `eedcf1e`; its output is `reports/demo/demo.json`). No date is spoken: the mainnet instance is not locked |

## Fallback lines (pitch Appendix C)

| If this has not happened by the shoot | Shot | Use instead |
|---|---|---|
| The Mini ran on chain (it did, on 2026-12-03: not used) | Beat two's title | "The loop: in Foundry, and an on-chain transport check" |
| The Mini ran on chain (it did, on 2026-12-03: not used) | 0:45–1:15 | `make demo` footage (the Mini's window replayed in Foundry; `reports/demo/demo.json` holds its loop's event hash chain), captioned "in Foundry, on the real Reactive system contract"; voice: "This is the team's unmodified allocator in Foundry, in its shipped configuration. One loop, end to end." Beside it, the two on-chain transport checks, each with its own hashes and captioned "transport check, no tape": the nested poke, 10 of 10 poked loops through the team's unmodified scheduler and allocator (On-chain test, S0.2, with loop 1's four transactions), and the split tick's continuation, 20 of 20 deliveries over 10 ticks with the data word intact (On-chain test, O2, with the probe's deploy and stop transactions). Neither is a replay, and neither says anything about protection |
| The mainnet instance is live by the shoot (it is not: the 2:25 row above is in use) | 2:25–2:40 | The `/live` page: the mainnet instance's gate state with its reason, coverage with its label count, debt 0, the age of its last training step; voice: "On Reactive mainnet the same contract keeps a forward record nobody can tune on." Only from its deployment record and its lock on chain |
| The configuration was locked on chain (the Mini's was, on 2026-12-03: not used) | 2:40–2:50 | "Pre-declared in git before evaluation; the forward record is the test." This line is true now: the pre-registration was frozen in git at `eedcf1e` (sha256 in `reports/prereg/v1.2.sha256`) before the first run scored against it (`0318e8b`) |

## Rules for the shoot

- Never show a heatmap, the frozen-copy or linear-head columns, the four-arm Foundry table or three forecaster
  instances. Those go to the README.
- Every hash on screen is a real one, picked from logs after the run.
- The two on-chain transport checks (the nested poke, S0.2; the split tick's continuation, O2) are captioned
  "transport check, no tape" whenever they are on screen, with their own hashes, and are never shown as the replay or
  as protection.
- The 1:35 numbers are the twin's (S0.1e) and say "in our bank simulation". The strip on screen is `make demo`'s
  measurement (`reports/demo/demo.json`), labelled "Foundry replay of the Mini's window, no claims"; the Mini's
  on-chain counterpart is not computed (`docs/research/RESULTS-v1.2.md` §11), so the strip stays `make demo`'s. The
  voice keeps the twin's bank numbers. The KelpDAO 0.5 bp is never
  spoken without its clamp caveat, so the voice uses the bank's 7.5 bp.
- The replay's pre-registered verdict is said in spec §11's words or not at all: "By our pre-declared rule,
  Foresight's vault does not win: it ties the tuned-rule arm on stuck time at more idle", labelled "Foundry replay of
  the KelpDAO day". If its other checks are mentioned, the two fixed-point misses come before the gate check that was
  met.
- The run-plan count (14 of 3,206) is never shown or spoken without the material-publish count (643 of 2,248) beside
  it.
- No fuzz-run count is spoken or shown: none is recorded (spec §11 "Liquidity per run").
- The vault table never shows a forecast arm without the tuned rule's arm at the same floor; the cut at 2:05 shows
  none. If the trigger's timing is mentioned, it is spec §11's "How soon the vault runs" sentence in full, with the
  trigger's stuck-minutes beside it and with the ungated-trigger qualifier (spec §11), and never as a warning.
- A poke is never described as possible with the gate closed: a closed gate never pokes, including the wind-down it
  publishes as it closes and an acknowledgement that arrives after it closed.
- The REPLAY caption reads "REPLAY of Ethereum mainnet, 2026-04-18, no claims; team default configuration"; on the
  Mini's on-chain shots it adds "not live" and the label "On-chain replay".
- The Mini's trace miss is shown before its loops (misses first), and no on-chain shot shows `RRPoked`: none exists on
  chain (all three pokes were held back by the team's minimum gap).
- The poke rule is said in one wording only, "Foresight never overrides the team scheduler's own minimum gap" (never a
  wording that leaves out the minimum gap: a poke does move the team's schedule), and spec §11's Worst-case sentence
  is on screen in the same beat (1:15): "A poke can make the team's strategy run sooner than its own schedule would,
  at most once per its minimum gap and only while the gate is open."
- Vault B's runs are never shown as shaped by a forecast: both of its runs that moved funds (requests …929 and …930,
  the later at Lasna block 9,882,557) came before the gate opened at block 9,883,180, with our strategy passing the
  bot's plan through, and vault A's runs at the same Lasna blocks moved the same 9.673 and 9.234 tWETH.
- No mainnet line promises a deployment: until a deployment record exists, the mainnet shadow is "ready to deploy; not
  live yet", and no line says it will keep a record.
- Latency is quoted per chain: a publish loop took 9–15 Base Sepolia blocks (2–3 s) from the tape's tick to the
  callback, and 2 Lasna blocks (2–3 s) from Foresight's first reaction to its acknowledgement. Lasna's block
  timestamps run about 1 s behind Base's, so a subtraction across the two chains (ping to acknowledgement, 1–2 s)
  reads low and is never shown alone.
- The Mini's tape hash is never called a pre-registration entry: the PreRegistry holds the window's schedule hash; the
  tape hash is fixed when the tape opens and attested when it closes.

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
- After step 5 (`0318e8b`, phase I): the freeze happened (F1, `eedcf1e`), so the proof wall shows `make demo` and its
  fallback row is gone; the scan found no differing run, so 1:15–1:35 is the honest row with `make demo`'s counts and
  a short "why", and its fallback row is gone; the fallback "Pre-declared in git before evaluation" is now true and
  says so; the strip at 1:35 shows `make demo`'s own measurement with its venue; 2:05–2:25 adds the replay's
  pre-registered verdict under the caption, in spec §11's words. The Mini and mainnet fallbacks stay.
- After the Mini ran on chain (2026-12-03, phase J): beat two shows its loops (the gate's opening, its poke held back,
  and vault B's run by the team's scheduler) with the trace miss first; the lower third no longer lists `RRPoked`,
  which never happened on chain; 1:15–1:35 adds the on-chain counts beside `make demo`'s; the proof wall names the
  Mini's commit and lock transactions; the rules add the latency per chain and the tape hash's status. The Mini's
  fallback rows are kept, marked not used; the mainnet fallback stays.
- Phase K, synced with the rendered film (`video/script.md` rows r3.1, r3.3, r4.1 and r8.1): at 0:45 the team's
  scheduler is on Lasna and only its allocator on Base Sepolia; the run shown beside the gate loop is vault B's
  request …930 (the run that held the poke back), with the bank onset rate on screen; the rule reads "Foresight never
  overrides the team scheduler's own minimum gap", and spec §11's Worst-case sentence is on screen at 1:15; at 1:15
  Foresight, not the scheduler, holds its pokes back; the 2:40 voice speaks no date; the proof wall says the team's
  bytecode "matches" (immutables masked) and cites `reports/team-bytecode-mini.json`. The mainnet instance is not live,
  so 2:25 says the mainnet shadow is ready to deploy and not live yet, and the row for a live instance became the
  fallback.
