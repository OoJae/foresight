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

The first line installs the pinned HyperFrames CLI into `video/node_modules` (no global install; it needs Node and
FFmpeg, and `render` uses its own headless Chrome). The second builds and renders. Relative paths in its arguments are
read from the repo root. Without `--demo`, the build takes `reports/demo/demo.json` when it exists and otherwise the
synthetic fixture's `reports/tmp/fixture/demo-open-gate/demo.json` (written by `make demo-loop`). While the input is
the fixture, the film says so wherever its data shows: both charts, the diff and the Foundry loop at 0:45 carry the
banner "FIXTURE DRAFT: replaced by make demo after F1", the hero market's title reads "synthetic …", the diff's
withdrawable line gives no amounts, the proof wall's loop line ends "synthetic fixture", and the proof wall shows `make
demo-loop` captioned "synthetic fixture, relaxed gate: a harness check" while the voice says "Run one loop yourself
with make demo-loop." After F1, `make demo` writes the real file and the same command, with no code change, renders the
film from it: the banners and the "synthetic" marks go, the REPLAY caption comes in, and the proof wall and the voice
say `make demo` (script.md's `real` variant).

Outputs, all under `reports/video/` (git-ignored):

| Path | What |
|---|---|
| `foresight-draft.mp4` | the film |
| `stills/` | frames at the beat boundaries (each beat just after it opens and just before it closes), plus the two on-chain transport checks of beat two (S0.2, then O2) |
| `report.json` | duration, resolution, size, render time, the demo file used, the r4 variant, the voice and its rates |
| `voice-script.txt` | every voice line with its id and its slot in the film, for whoever re-records it |
| `build/project/` | the staged HyperFrames project (preview it with `video/node_modules/.bin/hyperframes preview reports/video/build/project`) |
| `build/script.resolved.md` | the film's text with every value filled in (linted, see below) |
| `build/values.json` | every value the film shows or says, with its file, its place in that file and its label |
| `build/check.json` | `hyperframes check` on the staged project (with `--check`) |

Other options: `npm --prefix video run data` stages and lints without rendering; `--check` runs `hyperframes check`;
`--quality draft` renders faster; `--out FILE`; `--s02 FILE`; `--numbers FILE`; `--voice NAME` (any `say -v '?'`
voice; the default is Daniel, English (UK)); `--row diff` or `--row honest` overrides the r4 choice (below).

## Re-recording the voice

Record one file per line of `script.md`'s Voice table, named by its line id (`r1.1.wav`, `r1.2.m4a`, ...; WAV, AIFF,
M4A, MP3 or FLAC), put them in one folder and pass it: `npm --prefix video run render -- --voice-dir path/to/takes`. The
build trims each take's silence, measures it, and retimes the scenes and the captions to it. A line with no take falls
back to `say`. Takes that overrun a beat stop the build with the beat and the overrun; trim or re-read them.

## How the film is built

| File | Role |
|---|---|
| `script.md` | the rows (one per shot of `docs/video.md`, with its target time), the voice lines, the spoken forms and every on-screen string, with placeholders for values; a Variant cell says when an entry is used (`diff`/`honest` for r4's row, `fixture`/`real` for the demo file before and after F1) |
| `scripts/build.mjs` | the one command: reads the sources, fills the placeholders, makes the voice, times the film, stages, lints, checks, renders, takes the stills |
| `scripts/lib/sources.mjs` | reads each source; a value that is missing or disagrees with its cross-check stops the build (S0.2's verdict against its tally and pass mark; O2's counters against the probe's tick count and pass rule) |
| `scripts/lib/schedule.mjs` | the clock: each row starts at its target or just after the row before it, a beat's voice never runs into the next beat, the captions are cut at clauses and timed to the voice |
| `scripts/lib/charts.mjs` | the two charts, drawn as static SVG from the demo file's `hero` series |
| `scripts/lib/stage.mjs` | fills the scene files' tokens and writes `index.html` and the captions scene |
| `project/compositions/r1.html` ... `r8.html` | one scene per row: layout and motion only; their words arrive as tokens from `script.md` |
| `scripts/lint-resolved.ts` | the claims lint over the filled-in text, numbers check included |

The voice is the clock. Each beat starts on time (beat one at 0:00, beat two at 0:45, beat three at 1:35; the film
ends at 2:50); within a beat a row starts at its `docs/video.md` time unless the row before it is still speaking.
`say` reads each beat at the slowest rate at which it still fits; beat three is the dense one and runs faster. Rows
r1 and r5 run longer than their slots in `docs/video.md` because their lines are long; the beats hold.

## What follows docs/video.md, and the fallbacks in use

The script table is followed row by row, with the fallback lines `docs/video.md` lists for evidence that does not exist
yet:

- **0:00, the title.** For its first five seconds the film shows the one-line title as a lower third, in spec v1.2
  §11's "What Foresight adds mechanically" words: "Foresight: watches other lenders' withdrawals and pokes the Reactive
  team's own scheduler, unmodified". The KelpDAO chart comes in as it leaves.
- **0:45, the loop.** The Mini has not run, so beat two carries its fallback title, "The loop: in Foundry, and an
  on-chain transport check", and the shot is `make demo` footage captioned "in Foundry, on the real Reactive system
  contract", with the fallback voice line. Until F1 the footage is the synthetic fixture's loop (`make demo-loop`),
  bannered, and the screen says so ("synthetic fixture, relaxed gate: a harness check, no claims"); with the real demo
  file that line becomes the REPLAY caption of "Rules for the shoot". Then the two on-chain transport checks, each
  captioned "transport check, no tape" and with its own hashes: the nested poke (S0.2: every loop of
  `reports/s02-loops.json` with its four short hashes, its verdict and its tally) and the split tick's continuation
  (O2: one square per delivery, the counts, and the probe, its deploy and its stop as short hashes). Neither is shown as
  the replay or as protection; the screen says so. No voice line is added: `docs/video.md` gives none for them.
- **1:15, one run.** The build picks the row from the demo file: when it lists a run whose two plans differ, the
  `explainVault` diff is shown and the voice says the diff line, with the amount read from that run; when it lists
  none, the honest row is used. The diff line says the market "locked", so the build checks that on the data: the
  market must be the hero market and its utilization must reach the threshold of `docs/spec.md` §2 (spec v1.1) in the series; otherwise
  the build stops rather than say it. `docs/video.md` ties this choice to `make mini`'s scan; until that scan exists the
  demo file's own `diffs` decide, and `--row` overrides them.
- **2:05, the vault table.** The voice names whose arm had the least stuck time, as `docs/video.md` words it: "Our own
  strategy contract, in its static mode with no forecast and no AI, had the least stuck time …"; the table labels that
  arm "a static floor: our own strategy contract in its static mode".
- **2:25, mainnet.** Not live, so the fallback voice line ("will keep a forward record") and no `/live` page.
- **2:40, proof wall.** The configuration is not locked on chain, so the fallback line ("Pre-declared in git before
  evaluation; the forward record is the test"). The command is `make demo-loop` until F1, captioned "synthetic
  fixture, relaxed gate: a harness check", with the voice "Run one loop yourself with make demo-loop."; after F1 it is
  `make demo` and "Run it yourself with make demo." The wall shows the team-bytecode check (Foundry), S0.2 loop 1's
  four transactions in full, O2's probe address and its deploy and stop transactions in full, and the Foundry loop's
  event hash chain in full; the short hashes of 0:45 are the same ones.

"Rules for the shoot" are kept: no heatmap, frozen-copy or linear-head column, four-arm table or three forecaster
instances; the 1:35 numbers are the bank twin's and say "in our bank simulation"; the run-plan count is only spoken
next to the material-publish count, and only the material-publish count is shown; no fuzz-run count; the vault table
shows no forecast arm; the trigger's timing is not mentioned; no poke is described with the gate closed.

## Where every value comes from

Every placeholder of `script.md` is filled by the build from one of these; `reports/video/build/values.json` lists each
one with its value and the lines and keys that use it.

| Placeholder | Source | Label |
|---|---|---|
| `{n:ID}` | the entry's `text` in `research/v12/prereg_numbers.json` (only entries marked checked and matching) | the entry's own study label (S0.1c, S0.1e, the D37 or team-code labels) |
| `{kelp:date}`, `{kelp:isoDate}`, `{kelp:threshold}`, `{kelp:firstMarket}`, `{kelp:firstTime}`, `{kelp:lastTime}`, `{kelp:span}`, `{kelp:morphoCountWord}`, `{kelp:marketCountWord}` | `docs/spec.md` §2: the KelpDAO day's heading, its "Reached ≥99%" table (first and last row; the span is their difference) and its count of markets | spec v1.1, archive reads |
| `{spec:materialPp}` | `docs/spec-v1.2.md` §11, "against a ... pp threshold for acting" | spec v1.2 §11, S0.1e |
| `{team:commit}`, the quoted D9 text | the superproject's pinned commit of `lib/morpho-vault-v2-reallocation`, and design decision D9 in its `docs/architecture.md` | team code (pinned submodule) |
| `{s02:result}`, `{s02:passed}`, `{s02:poked}`, `{s02:pings}`, `{s02:skipped}`, `{s02:failed}`, `{s02:loop1.n}`, the loop table, the full hashes | `reports/s02-loops.json`: the verdict's word (checked against the tally and the pass mark), the tally, the loops | S0.2 (On-chain test) |
| `{o2:received}`, `{o2:expected}`, `{o2:ticks}`, `{o2:bad}`, the squares, the probe and the two hashes | the probe from `reports/deployments/spike-o2.json`; its deploy (the CREATE of `TickContinueProbe` at that address, whose second constructor argument is the tick count) and its stop from the broadcast records in `broadcast/00_SpikeTickContinue.s.sol/5318007/` (read only, receipts checked); the probe's `received` and `bad` counters as `docs/operations.md` §0 records them beside the probe's address. The build checks the probe's pass rule (received is twice the ticks, bad is none) and stops otherwise | O2 (On-chain test) |
| `{demo:hero.market}`, `{demo:counts.runsB}`, `{demo:counts.diffs}`, `{demo:diff.botWeth}`, `{demo:diff.withdrawableBot}`, `{demo:diff.withdrawableForesight}`, `{demo:diff.withdrawableCompare}`, `{demo:cmd}`, the diff table, the five event hashes and the chain hash, both charts | the demo file given to the build (`{demo:cmd}` is `make demo-loop` for the fixture and `make demo` for the real file; `{demo:diff.withdrawableCompare}` compares the run's two withdrawable amounts in words) | Foundry: `make demo` after F1; until then the synthetic fixture (`make demo-loop`), watermarked |

The numbers the film shows or says, by id:

| On screen or spoken | Placeholder | Label |
|---|---|---|
| the ETH the curator vaults pulled | `{n:kelpdao.supply_run_eth}`, cross-checked against `docs/spec.md` §2 | spec v1.1 |
| the minutes from the first market at 99% to the fourth Morpho market | `{n:kelpdao.minutes_aave99_to_fourth_morpho}` | spec v1.1 |
| the two clock times and the span between them | `{kelp:firstTime}`, `{kelp:lastTime}`, `{kelp:span}` | spec v1.1 |
| the next heartbeat | `{n:rr.heartbeat_h}` | team code (pinned submodule) |
| the S0.2 verdict and tally, its loop numbers and outcomes | `{s02:result}`, `{s02:passed}`, `{s02:poked}`, `{s02:pings}`, `{s02:skipped}`, `{s02:failed}`, `{s02:loop1.n}` and the loop table | S0.2 |
| the O2 deliveries, ticks and bad deliveries | `{o2:received}`, `{o2:expected}`, `{o2:ticks}`, `{o2:bad}` | O2 ("On-chain test, O2" on screen) |
| the network's effect on the forecast, median, bank twin | `{n:d2.bank_clean.abs.median}` | S0.1e |
| the threshold for acting | `{spec:materialPp}` | S0.1e |
| run plans changed, of runs | `{n:w5.bank_clean.runs_flipped}`, `{n:w5.bank_clean.runs_open}` | S0.1e |
| material publishes flipped, of publishes | `{n:w5.bank_clean.material_flipped}`, `{n:w5.bank_clean.material}` | S0.1e |
| the team's bot's stuck-minutes | `{n:vault.a.x1.stuck}` | S0.1c |
| the poked bot against the bot, and its interval | `{n:vault.e_minus_a.x1}`, `{n:vault.e_minus_a.x1.lo}`, `{n:vault.e_minus_a.x1.hi}` | S0.1c |
| the static floor's stuck-minutes and its extra idle | `{n:vault.c2.x1.stuck}`, `{n:vault.c2_minus_a.x1.idle_pp}` | S0.1c |
| the diff's amounts, forecasts and withdrawable cash; the vault's run counts | `{demo:...}` | Foundry (the demo file) |

The bars of the vault table are drawn from the same three entries (the poked bar is the bot's plus the difference); no
other number is drawn. The charts carry no numbers but the clock on their time axis and the threshold line of `docs/spec.md` §2 (spec v1.1). Nothing counts up:
every figure lands whole, so no frame shows a number the sources do not hold.

## Checks

- `npx tsx ops/claims_lint.ts video/script.md` (the gate; the build runs it and stops on a finding). The repo-wide lint
  also reads everything under `video/`.
- `npx tsx video/scripts/lint-resolved.ts reports/video/build/script.resolved.md` lints the filled-in text, numbers
  included. With the real demo file a finding stops the build: its diff values (the voice's amount, the withdrawable
  line and the diff table, which the filled-in text then lists cell by cell), or the honest row's counts, need entries
  in `prereg_numbers.json` with their venue label before the film is shown, as spec v1.2 §11 rule (iii) says. With the
  synthetic fixture a finding only warns, since that draft is not shown; the fixture's withdrawable line is written in
  words and its diff table is not listed, so the fixture's filled-in text lints clean as well. The O2 counts pass by
  their study label ("O2", in the same row), not by an entry in `prereg_numbers.json`.
- `hyperframes check` (with `--check`): lint, runtime, layout, motion, contrast and craft on the staged project.

## Look

A light ground with the live page's chart roles (`app/src/styles.css`): blue for the forecast, for Foresight and for the
transport checks' passing marks,
orange for utilization and other lenders' withdrawals, grey for the team's code, teal for the static floor, red only
for the fixture banner and the threshold for acting. Inter for text, IBM Plex Mono for hashes (both bundled with
HyperFrames). One chart per beat, large type, short hashes in the scenes and full ones on the proof wall. No music: the
draft voice is the only sound; add a bed in the HyperFrames project if wanted.
