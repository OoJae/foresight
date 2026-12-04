# The submission video (draft)

A data-driven draft of the 2:50 video that [`docs/video.md`](../docs/video.md) scripts, built with
[HyperFrames](https://hyperframes.heygen.com) (HTML compositions rendered to video). Every word comes from
[`script.md`](script.md); every value comes from the repo's own files at build time; the voice is a draft from macOS
`say`, meant to be re-recorded.

## Build it

```bash
npm --prefix video ci
npm --prefix video run render -- --demo reports/demo/demo.json
```

The film wears the site's brand (`brand/BRAND.md`): its faces come from the site's font packages, so run `npm --prefix
app ci` once first, and its mark from `brand/` (`node brand/build.ts`). The first line installs the pinned HyperFrames CLI into `video/node_modules` (no global install; it needs Node and
FFmpeg, and `render` uses its own headless Chrome; the build reads files only, with no RPC). The second builds and
renders. Relative paths in its arguments are read from the repo root.

`reports/demo/demo.json` is `make demo`'s own output (the Mini's window of the KelpDAO day, replayed in Foundry; no
claims); it draws both charts and gives the Foundry count at 1:15. Beat two is on chain: since the Mini ran on Lasna and
Base Sepolia on 2026-12-03, its loops come from `reports/mini-onchain.json` (`npx tsx ops/mini_loops.ts`, P5), labelled
"On-chain replay" (a REPLAY of Ethereum mainnet, not live; no claims). Without `--demo` the build takes
`reports/demo/demo.json`. The synthetic fixture (`reports/tmp/fixture/demo-open-gate/demo.json`, written by `make
demo-loop`) can still be passed as `--demo` for a harness check of the charts; the film then says so wherever its data
shows (the banner "FIXTURE DRAFT: a harness check, not the film", "synthetic …" in the hero market's title, `make
demo-loop` captioned "synthetic fixture, relaxed gate: a harness check" on the proof wall) and is never shown.

Outputs, all under `reports/video/` (git-ignored):

| Path | What |
|---|---|
| `foresight-draft.mp4` | the film |
| `stills/` | frames at the beat boundaries (each beat just after it opens and just before it closes), plus beat two's on-chain shots (the miss with the diagram, the gate's loop, both loops with the rule, the runs at 1:15), the strip at 1:35, the vault table with the replay's verdict at 2:05 and the mainnet line at 2:25 |
| `report.json` | duration, resolution, size, render time, the demo file and the on-chain record used, the voice and its rates |
| `voice-script.txt` | every voice line with its id and its slot in the film, for whoever re-records it |
| `build/project/` | the staged HyperFrames project (preview it with `video/node_modules/.bin/hyperframes preview reports/video/build/project`) |
| `build/script.resolved.md` | the film's text with every value filled in (linted, see below) |
| `build/values.json` | every value the film shows or says, with its file, its place in that file and its label |
| `build/checks.json` | every sentence the film says in words about the data, with its source and what the build checked before saying it |
| `build/check.json` | `hyperframes check` on the staged project (with `--check`) |

Other options: `npm --prefix video run data` stages and lints without rendering; `--check` runs `hyperframes check`;
`--quality draft` renders faster; `--out FILE`; `--numbers FILE`; `--voice NAME` (any `say -v '?'` voice; the default
is Daniel, English (UK)).

## Re-recording the voice

Record one file per line of `script.md`'s Voice table, named by its line id (`r1.1.wav`, `r1.2.m4a`, ...; WAV, AIFF,
M4A, MP3 or FLAC), put them in one folder and pass it: `npm --prefix video run render -- --voice-dir path/to/takes`. The
build trims each take's silence, measures it, and retimes the scenes and the captions to it. A line with no take falls
back to `say`. Takes that overrun a beat stop the build with the beat and the overrun; trim or re-read them.

## How the film is built

| File | Role |
|---|---|
| `script.md` | the rows (one per shot of `docs/video.md`, with its target time), the voice lines, the spoken forms and every on-screen string, with placeholders for values; a Variant cell says when an entry is used (`fixture`/`real`: the synthetic fixture or `make demo`'s file) |
| `scripts/build.mjs` | the one command: reads the sources, fills the placeholders, checks each sentence it says about the data, makes the voice, times the film, stages, lints, checks, renders, takes the stills |
| `scripts/lib/sources.mjs` | reads each source; a value that is missing or disagrees with its cross-check stops the build (every on-chain fact the film states against `reports/mini-onchain.json`, and every on-chain number against its `prereg_numbers.json` entry; the PreRegistry commit and the lock before the run; the replay's verdict, part by part; the freeze's sha256 and its place in git) |
| `scripts/lib/schedule.mjs` | the clock: each row starts at its target or just after the row before it, a beat's voice never runs into the next beat, the captions are cut at clauses and timed to the voice; a caption bridges only the pause to the next line of its own row, so a row's last caption clears when its voice ends, before the scene fades out (the build stops if a caption runs past its row's voice) |
| `scripts/lib/charts.mjs` | the two charts, drawn as static SVG from the demo file's `hero` series |
| `scripts/lib/stage.mjs` | fills the scene files' tokens and writes `index.html` and the captions scene |
| `project/compositions/r1.html` ... `r8.html` | one scene per row: layout and motion only; their words arrive as tokens from `script.md` |
| `scripts/lint-resolved.ts` | the claims lint over the filled-in text, numbers check included |

The voice is the clock. Each beat starts on time (beat one at 0:00, beat two at 0:45, beat three at 1:35; the film
ends at 2:50); within a beat a row starts at its `docs/video.md` time unless the row before it is still speaking.
`say` reads each beat at the slowest rate at which it still fits, fitted in order (a beat that overruns pushes the
next one's rows, so a later beat is fitted only once the earlier ones fit). Beats two and three are the dense ones and
run faster: 1:15–1:35 holds the on-chain runs, the Foundry count and the two lines after them, so beat two reads near
the fastest rate `say` gives (`report.json` has the rates). Rows r1 and r5 run longer than their slots in
`docs/video.md` because their lines are long; the beats hold.

## What follows docs/video.md, and the fallbacks in use

The script table is followed row by row, as P7 updated it after the Mini ran on chain (2026-12-03, phase J) and synced
it with this film (phase K). The Mini's fallback rows are not used, and neither is the row for a live mainnet instance:
the mainnet instance is not deployed, so 2:25 says its shadow is ready to deploy and not live yet. Every sentence below
that states a fact about the data is checked by the build before it is said (`build/checks.json`); a part that does
not hold stops it. Where this film's words differ from `docs/video.md`'s, the change is listed under "Departures from
docs/video.md" below.

- **0:00, the title.** For its first five seconds the film shows the one-line title as a lower third, in spec v1.2
  §11's "What Foresight adds mechanically" words: "Foresight: watches other lenders' withdrawals and pokes the Reactive
  team's own scheduler, unmodified". The KelpDAO chart comes in as it leaves.
- **0:45, the loop, on chain.** Misses first: as the row opens, before any loop, a caption marked "Missed" says the
  trace check against our Foundry rehearsal missed (949 events on chain against 951) and names its first difference
  (tick 1's publish, whose lifetime the chain's own clock sets: 648 s against 640 s); it stays on screen for the whole
  row, and the voice reaches it second ("Its trace differs from our Foundry rehearsal's, so that check missed."). The
  three-box diagram names each contract's chain and says "0 lines of team code changed; on chain, its bytecode matches
  the team's pinned commit". Then the gate's opening as one publish loop, five short hashes in order (the tape's tick on
  Base Sepolia, Foresight's tick on Lasna, `TierChanged` and the publish on Lasna, `setForecast` and `ForecastAck` on
  Base Sepolia, the acknowledgement that holds the poke back on Lasna), with the bank onset rate beside it (spec v1.2
  §11 "Gate on the replay": a revocable license, open at the onset of 41.5% of 398 bank crunches against 63% on
  ordinary ticks, S0.1e); under it, why the poke was held back: the run of the team's scheduler that had just happened
  (vault B's request …930 on a depositor's withdrawal, Executed, 9.234 tWETH, five short hashes ending with Foresight
  observing the run), with 41 blocks of its 665-block minimum gap still to go, and "Foresight never overrides the team
  scheduler's own minimum gap". Latency is given per chain (9–15 Base Sepolia blocks, 2–3 s, from the tape's tick to the
  callback; 2 Lasna blocks, 2–3 s, from Foresight's first reaction to its acknowledgement), never as a subtraction
  across the two chains. Every on-chain shot carries "On-chain replay: REPLAY of Ethereum mainnet, 2026-04-18, not live;
  no claims; team default configuration". No `RRPoked` appears anywhere: none exists on chain. The build checks, on
  `reports/mini-onchain.json`: the trace hashes differ and the counts and the two time-to-live values (decoded from each
  PublishRequested's data) are P6's; the run had one tier change, CLOSED to CALIBRATED, at the rehearsal's source tick
  (the tape's first source tick plus Foresight's tick, against `make demo`'s tier change and P6's
  `mini.tier_change_tick`); the gate-open publish loop is verified and its showcase legs are in that order on each
  chain; its acknowledgement is a SKIP_MIN_GAP skip with Foresight's condition holding on the scheduler's state; the
  scheduler's last run before it is vault B's request …930, a verified, Executed loop whose showcase legs the film
  shows; and the latency ranges are P6's. The on-chain bytecode match is not re-run by the build (it reads files only,
  with no RPC): it checks that `docs/research/RESULTS-v1.2.md` §10.2 states it and, when its record
  `reports/team-bytecode-mini.json` exists, that the record's pin is the superproject's (clean) and that every team
  contract the Mini deployed is a MATCH by forge and by `eth_getCode`, immutables masked, at its address in the Mini's
  deployment file; a record that says otherwise stops the build.
- **1:15, the honest row, on chain.** "On chain, the team's scheduler ran Foresight's vault on its own triggers":
  "runs of the Foresight vault: 3, each on the team's own trigger", one line per run (…929 and …930 on a depositor's
  withdrawal, Executed, 9.673 and 9.234 tWETH moved; …931 on the team's cron, NoOp), and "Foresight's pokes that reached
  the team's scheduler: 0 of 3, all held back by its minimum gap (41, 459 and 237 blocks to go)", labelled with the
  on-chain caption; under it, as `make demo` counts it, "runs whose plans differ from the bot's: 0", labelled "Foundry
  replay of the Mini's window, no claims". The build checks vault B's three verified loops (each started by a vault
  flow or the scheduler's cron, each observed by Foresight, with P6's ids, statuses and amounts, and each line's words
  against its run's trigger and status), the three skips (all SKIP_MIN_GAP, the gap arithmetic holding) and no
  `RRPoked`; and that `make demo` lists no differing run and `make mini`'s scan (`reports/mini/scan.json`) counts the
  same runs. Then "Per run: at least as liquid as the team's bot would leave it from the same state", with the fuzz
  test's file, and beside it the rule in the same words as at 0:45, "Foresight never overrides the team scheduler's own
  minimum gap.", with spec v1.2 §11's Worst-case sentence under it: "A poke can make the team's strategy run sooner
  than its own schedule would, at most once per its minimum gap and only while the gate is open." Both land with the
  per-run line, so the sentence is on screen about 7 s; the voice says it short ("A poke can make it run sooner, only
  while the gate is open.").
- **1:35, the strip.** The chart and its two strips are `make demo`'s own measurement, labelled "Foundry replay of the
  Mini's window, no claims"; the voice and the big number keep the bank twin's figures ("in our bank simulation", S0.1e).
- **2:05, the vault table.** The voice names whose arm had the least stuck time, as `docs/video.md` words it: "Our own
  strategy contract, in its static mode with no forecast and no AI, had the least stuck time, at about one percentage
  point more idle than the team's bot, …" (the table's "+1.0 pp more idle than the bot"); the table labels that
  arm "a static floor: our own strategy contract in its static mode". Under the caption "no forecast arm wins by our
  rule", labelled "Foundry replay of the KelpDAO day, no claims", the replay's pre-registered verdict in spec v1.2
  §11's words: "By our pre-declared rule, Foresight's vault does not win: it ties the tuned-rule arm on stuck time at
  more idle". The build checks each part on `reports/reproduce.json` (run 1: `verdictBWins` false; the rival arm is D,
  the tuned rule under the same gate; B's stuck seconds equal D's; B's idle is above D's). It has no voice line and no
  number, and no other check of that run is mentioned (if one were, the two fixed-point misses would come first).
- **2:25, mainnet.** No `/live` page: the mainnet instance is not deployed. On screen, "Reactive mainnet", "The mainnet
  shadow is ready to deploy; not live yet." and "Its deployment script: script/DeployMainnet.s.sol. No deployment record
  yet."; the voice, as `docs/video.md` words it: "On Reactive mainnet, a shadow of the same contract is ready to deploy;
  it is not live yet." Nothing promises a deployment or a record. The build checks that `script/DeployMainnet.s.sol`
  exists and that neither `reports/deployments/mainnet-reactive.json` nor `mainnet-base.json` does; once one exists, it
  stops, since the row for a live instance then applies (with its deployment record and its lock on chain).
- **2:40, proof wall.** On screen, "Configuration locked on chain before the run; the replay checks the
  implementation; the forward record is the test" (spec v1.2 §11 "Pre-registration", without its date: the mainnet
  instance is not locked yet); the voice says its first and last clauses. The wall shows, in full: the pre-registration frozen in git at `eedcf1e` (the commit and the frozen file's
  sha256); that sha256's commit to the PreRegistry on Lasna, before the lock; the Mini's `ConfigLocked` transaction
  (Lasna block 9,870,744); "team bytecode: matches the team's pinned commit (immutables masked), on chain and in
  Foundry" (both comparisons mask the immutables); and the
  gate-open loop's five transactions (the short hashes of 0:45 are the same ones). The command is `make demo`, and the
  voice "Run it yourself with make demo." The build checks the freeze (the sha256 in `reports/prereg/v1.2.sha256`
  against the file now and at the commit that added it, which comes before the ones that last wrote
  `reports/reproduce.json` and the demo file), the PreRegistry commit (a `commit` to the registry with that sha256 and
  receipt status 1 in `broadcast/Commit.s.sol/5318007/`, read only, before the lock's block), and that the lock comes
  before Foresight's first event of the run and before the tape opened.

"Rules for the shoot" are kept: no heatmap, frozen-copy or linear-head column, four-arm table or three forecaster
instances; the 1:35 numbers are the bank twin's and say "in our bank simulation", and the strip is labelled with its
venue; the replay's verdict is said in spec v1.2 §11's words, labelled "Foundry replay of the KelpDAO day", and no
other check of that run is mentioned; the run-plan count is only spoken next to the material-publish count, and only
the material-publish count is shown; no fuzz-run count; the vault table shows no forecast arm; the trigger's timing is
not mentioned; no poke is described with the gate closed; the Mini's trace miss comes before its loops and no shot
shows `RRPoked`; latency is quoted per chain; the tape hash is not shown, so it is never called a pre-registration
entry. The build also stops if any voice line or on-screen string holds an internal name (spec v1.2 §11 "Labels":
HALLA, b-cov, G1, CP1–CP3, TAPE-TEST, FR-E, DEMO, TRIM, and the contracts' own names FR-LAB and FR-MAIN).

### Departures from docs/video.md

Phase K synced `docs/video.md` with this film (the 0:45 voice with the scheduler on Lasna and the rule's wording, vault
B's request …930 beside the gate's loop, the 1:15 voice with Foresight holding its pokes back, the 2:40 voice with no
date, the bytecode's "matches", and the 2:25 mainnet line), so the earlier departures are gone. What still differs:

- **The label** is spec v1.2 §11's canonical "On-chain replay" (the orchestrator's decision, phase K): the film says
  "On-chain replay: REPLAY of Ethereum mainnet, 2026-04-18, not live; no claims". `reports/mini-onchain.json` keeps its
  internal label "On-chain, Mini (DEMO)"; the film never shows it.
- **2:05, voice:** "at about one percentage point more idle than the team's bot" in place of "at about one percentage
  point of idle": the idle figure is the static floor's extra idle over the bot's (the table's "+1.0 pp more idle than
  the bot"), and "of idle" read as its total idle.
- **1:15, on screen:** the rule "Foresight never overrides the team scheduler's own minimum gap." stands above spec
  §11's Worst-case sentence, so the two are always seen together; `docs/video.md` shows the rule at 0:45 and the
  sentence at 1:15.
- **2:25, on screen:** under "The mainnet shadow is ready to deploy; not live yet.", the line "Its deployment script:
  script/DeployMainnet.s.sol. No deployment record yet." (both checked by the build).
- **Captions** end with their row's voice: none is held over a scene's fade-out or the next scene's fade-in (the
  phase J verifier's frames showed a row's last words over the blank transition as beat three opened, and again as
  its 2:05 and 2:25 rows opened).

## Where every value comes from

Every placeholder of `script.md` is filled by the build from one of these; `reports/video/build/values.json` lists each
one with its value and the lines and keys that use it.

| Placeholder | Source | Label |
|---|---|---|
| `{n:ID}` | the entry's `text` in `research/v12/prereg_numbers.json` (only entries marked checked and matching) | the entry's own study label (S0.1c, S0.1e, the D37 or team-code labels) |
| `{kelp:date}`, `{kelp:isoDate}`, `{kelp:threshold}`, `{kelp:firstMarket}`, `{kelp:firstTime}`, `{kelp:lastTime}`, `{kelp:span}`, `{kelp:morphoCountWord}`, `{kelp:marketCountWord}` | `docs/spec.md` §2: the KelpDAO day's heading, its "Reached ≥99%" table (first and last row; the span is their difference) and its count of markets | spec v1.1, archive reads |
| `{spec:materialPp}` | `docs/spec-v1.2.md` §11, "against a ... pp threshold for acting" | spec v1.2 §11, S0.1e |
| `{team:commit}`, the quoted D9 text | the superproject's pinned commit of `lib/morpho-vault-v2-reallocation`, and design decision D9 in its `docs/architecture.md` | team code (pinned submodule) |
| `{mini:runsB}`; with no placeholder, every transaction hash of beat two and the proof wall, and every on-chain fact said in words | `reports/mini-onchain.json` (P5, `npx tsx ops/mini_loops.ts`): `showcase` (the gate-open publish loop and the loop of the run that held its poke back), `trace`, `gate`, `publishLoops`, `pokeSkips`, `rebalanceLoops`, `lock`, `tape`; the PreRegistry commit from `broadcast/Commit.s.sol/5318007/` (read only, receipt checked). The record's numbers are shown through their `{n:onchain.*}` and `{n:mini.*}` entries, which the build checks against it | On-chain replay (the Mini, 2026-12-03), no claims |
| `{demo:hero.market}`, `{demo:counts.runsB}`, `{demo:counts.diffs}`, `{demo:cmd}`, both charts | the demo file given to the build: its `hero` series and `counts` (a file that lists a differing run stops the build: the 1:15 row is the honest row); its `openingSourceTick` and `tierChanges` for the gate's moment; `{demo:cmd}` is `make demo` for `make demo`'s file and `make demo-loop` for the fixture | Foundry: `make demo` (the Mini's window replayed, no claims); the synthetic fixture (`make demo-loop`) only when passed, watermarked |
| `{prereg:commit}`, the commit and the sha256 in full | `reports/prereg/v1.2.sha256` (the sha256 and the file it names), checked against that file now and at the commit that added the sha256 file (`git log --diff-filter=A`), which must come before the commits that last wrote `reports/reproduce.json` and the demo file | the pre-registration freeze (F1), git |
| (no placeholder) the verdict at 2:05 | `reports/reproduce.json`, run 1: `verdictBWins`, `verdictRivalArm` (named by `test/e2e/helpers/LabStack.sol`'s arm constants), arms B and D's `stuckSeconds` and `idleBps`; said only in spec v1.2 §11's words, with no number | Foundry replay of the KelpDAO day, no claims |

The numbers the film shows or says, by id:

| On screen or spoken | Placeholder | Label |
|---|---|---|
| the ETH the curator vaults pulled | `{n:kelpdao.supply_run_eth}`, cross-checked against `docs/spec.md` §2 | spec v1.1 |
| the minutes from the first market at 99% to the fourth Morpho market | `{n:kelpdao.minutes_aave99_to_fourth_morpho}` | spec v1.1 |
| the two clock times and the span between them | `{kelp:firstTime}`, `{kelp:lastTime}`, `{kelp:span}` | spec v1.1 |
| the next heartbeat | `{n:rr.heartbeat_h}` | team code (pinned submodule) |
| the trace check's events, on chain and in the rehearsal, and the first difference's time to live | `{n:onchain.trace.events}`, `{n:mini.trace.events}`, `{n:onchain.trace.first_difference.ttl}`, `{n:mini.trace.first_difference.ttl}` | On-chain, Mini (P6's label; "On-chain replay" on screen) and Foundry replay of the Mini |
| the blocks left in the scheduler's minimum gap at each skip, and the gap | `{n:onchain.skip.0.blocks_short}`, `.1.`, `.2.`, `{n:onchain.skip.min_gap_blocks}` | On-chain, Mini |
| vault B's runs: request ids, amounts moved | `{n:onchain.run.B.929.request_short}`, `.930.`, `.931.`, `{n:onchain.run.B.929.moved_3dp}`, `{n:onchain.run.B.930.moved_3dp}`; `{mini:runsB}` | On-chain, Mini |
| Foresight's pokes that reached the scheduler, of pokes held back | `{n:onchain.trace.count.RRPoked}`, `{n:onchain.trace.count.RRPokeSkipped}` | On-chain, Mini |
| latency per chain (blocks and seconds) | `{n:onchain.latency.publish.base.originToCallbackBlocks.min}` and `.max`, `...Sec.min` and `.max`; `{n:onchain.latency.publish.lasna.reactionToAckBlocks.min}`, `...reactionToAckSec.min` and `.max` | On-chain, Mini |
| the bank onset rate beside the gate's opening | `{n:d3.onsets}`, `{n:d3.b_at_onset}`, `{n:d3.b_overall}` | S0.1e (on screen too) |
| the lock's block | `{n:onchain.lock.block}` | On-chain, Mini |
| the network's effect on the forecast, median, bank twin | `{n:d2.bank_clean.abs.median}` | S0.1e |
| the threshold for acting | `{spec:materialPp}` | S0.1e |
| run plans changed, of runs | `{n:w5.bank_clean.runs_flipped}`, `{n:w5.bank_clean.runs_open}` | S0.1e |
| material publishes flipped, of publishes | `{n:w5.bank_clean.material_flipped}`, `{n:w5.bank_clean.material}` | S0.1e |
| the team's bot's stuck-minutes | `{n:vault.a.x1.stuck}` | S0.1c |
| the poked bot against the bot, and its interval | `{n:vault.e_minus_a.x1}`, `{n:vault.e_minus_a.x1.lo}`, `{n:vault.e_minus_a.x1.hi}` | S0.1c |
| the static floor's stuck-minutes and its extra idle | `{n:vault.c2.x1.stuck}`, `{n:vault.c2_minus_a.x1.idle_pp}` | S0.1c |
| the honest row's Foundry count | `{demo:counts.diffs}` (listed as `demo.counts.diffs` in `prereg_numbers.json`) | Foundry replay of the Mini's window, no claims |

The bars of the vault table are drawn from the same three entries (the poked bar is the bot's plus the difference); no
other number is drawn. The charts carry no numbers but the clock on their time axis and the threshold line of `docs/spec.md` §2 (spec v1.1). Nothing counts up:
every figure lands whole, so no frame shows a number the sources do not hold.

## Checks

- `npx tsx ops/claims_lint.ts video/script.md` (the gate; the build runs it and stops on a finding). The repo-wide lint
  also reads everything under `video/`.
- `npx tsx video/scripts/lint-resolved.ts reports/video/build/script.resolved.md` lints the filled-in text, numbers
  included. With the real demo file a finding stops the build: every number the film shows needs an entry in
  `prereg_numbers.json` or its study label, as spec v1.2 §11 rule (iii) says; the on-chain numbers are P6's
  `onchain.*` entries, the Foundry count `demo.counts.diffs`, and the bank onset rate carries "S0.1e" in its own line.
  With the synthetic fixture a finding only warns, since that draft is not shown.
- `hyperframes check` (with `--check`): lint, runtime, layout, motion, contrast and craft on the staged project.

## Look

A light ground with the live page's chart roles (`app/src/styles.css`): blue for the forecast, for Foresight and for
on-chain transaction hashes, orange for utilization and other lenders' withdrawals, grey for the team's code, teal for
the static floor, red only for the miss, the fixture banner and the threshold for acting. Inter for text, IBM Plex Mono for hashes (both bundled with
HyperFrames). One chart per beat, large type, short hashes in the scenes and full ones on the proof wall. No music: the
draft voice is the only sound; add a bed in the HyperFrames project if wanted.
