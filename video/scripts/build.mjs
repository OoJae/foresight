#!/usr/bin/env node
// Builds the submission video draft from the repo's own files (video/README.md says how and why):
//   script  video/script.md                       the words, spoken and shown
//   data    research/v12/prereg_numbers.json      every study number, by id
//           docs/spec.md section 2                the KelpDAO day's archive reads (spec v1.1)
//           docs/spec-v1.2.md section 11          the threshold for acting
//           reports/mini-onchain.json             the Mini on chain (P5, ops/mini_loops.ts): beat two's loops, the
//                                                 trace check's miss, vault B's runs, the lock; its numbers checked
//                                                 against their prereg_numbers.json entries; the PreRegistry commit
//                                                 from broadcast/Commit.s.sol/5318007/ (read only)
//           --demo FILE                           make demo's output (default reports/demo/demo.json, else the
//                                                 synthetic fixture's, reports/tmp/fixture/demo-open-gate/demo.json)
//           reports/reproduce.json                make reproduce's run-1 verdict (checked, then said in words at 2:05)
//           reports/prereg/v1.2.sha256 and git    the pre-registration freeze (F1) on the proof wall
// and writes reports/video/ (git-ignored): build/ (the HyperFrames project, film data, voice, checks.json: what the
// build checked before each sentence it says about the data), the MP4, stills/ and report.json. Relative paths in arguments are read from the repo root. The claims lint runs on video/script.md and
// on the filled-in text; a finding in either stops the build, except that a finding in the filled-in text only warns
// while the demo file is the synthetic fixture (a draft that is not shown).
//
// Usage: node video/scripts/build.mjs [--demo FILE] [--numbers FILE] [--voice NAME] [--voice-dir DIR]
//                                     [--out FILE] [--quality draft|looks|delivery]
//                                     [--stage-only] [--check] [--no-stills] [--no-lint]

import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, isAbsolute, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { makeResolver, spokenForm } from "./lib/resolve.mjs";
import { BEATS, captions, FILM_SECONDS, place, round } from "./lib/schedule.mjs";
import { readScript, variantOn } from "./lib/script-md.mjs";
import { readDemo, readKelp, readMini, readNumbers, readPrereg, readReproduce, readSpec, readTeam } from "./lib/sources.mjs";
import { stageProject } from "./lib/stage.mjs";
import { DEFAULT_VOICE, makeVoice, probeDuration } from "./lib/voice.mjs";

const VIDEO = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const REPO = resolve(VIDEO, "..");
const OUT_DIR = join(REPO, "reports/video");
const BUILD = join(OUT_DIR, "build");
const HF = join(VIDEO, "node_modules/.bin/hyperframes");
// say's words a minute: each beat takes the slowest rate at which its voice still fits (a calm read fills a beat
// that has room; a dense one speeds up)
const MIN_RATE = 170;
const MAX_RATE = 226;

function args(argv) {
  const a = { flags: new Set() };
  const valued = new Set(["demo", "numbers", "voice", "voice-dir", "out", "quality"]);
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i];
    if (!k.startsWith("--")) throw new Error(`unexpected argument ${k}`);
    const name = k.slice(2);
    if (valued.has(name)) a[name] = argv[++i];
    else if (["stage-only", "check", "no-stills", "no-lint"].includes(name)) a.flags.add(name);
    else throw new Error(`unknown option ${k}`);
  }
  return a;
}

const fromRepo = (p) => (isAbsolute(p) ? p : join(REPO, p));
const rel = (p) => relative(REPO, p) || ".";
const log = (s) => console.log(`video: ${s}`);

function hfEnv() {
  return { ...process.env, HYPERFRAMES_NO_UPDATE_CHECK: "1", HYPERFRAMES_SKIP_SKILLS: "1" };
}

function main() {
  const t0 = Date.now();
  const a = args(process.argv.slice(2));
  const demoPath = fromRepo(a.demo ?? (existsSync(join(REPO, "reports/demo/demo.json")) ? "reports/demo/demo.json" : "reports/tmp/fixture/demo-open-gate/demo.json"));
  if (!existsSync(demoPath)) throw new Error(`${rel(demoPath)} does not exist: run make demo (after F1) or make demo-loop (the fixture)`);
  const script = readScript(join(VIDEO, "script.md"));
  const kelp = readKelp(REPO);
  const spec = readSpec(REPO);
  const team = readTeam(REPO);
  const numbers = readNumbers(fromRepo(a.numbers ?? "research/v12/prereg_numbers.json"));
  const demo = readDemo(demoPath);
  numbers.path = rel(numbers.path);
  demo.path = rel(demo.path);
  const reproduce = readReproduce(REPO);
  // the freeze must come before the runs the film shows: make reproduce's, and make demo's when it is the real file
  const prereg = readPrereg(REPO, demo.fixture ? "reports/reproduce.json" : demo.path);
  // the Mini on chain: every fact beat two and the proof wall state about it, checked against its record and P6's numbers
  const mini = readMini(REPO, { numbers, demo, prereg });
  // cross-checks between sources that state the same fact
  const eth = numbers.byId.get("kelpdao.supply_run_eth")?.text;
  if (eth !== kelp.values.supplyRunEth) throw new Error(`prereg kelpdao.supply_run_eth (${eth}) differs from docs/spec.md section 2 (${kelp.values.supplyRunEth})`);
  // the honest row in Foundry (voice r4.2, real): "its plan equalled the bot's on every run": runs, and none differs
  // (readDemo stops on a differing run); make mini's scan must count the same runs and the same differing runs
  let scan = null;
  if (!demo.fixture) {
    if (!(demo.counts.runsB > 0 && demo.counts.diffs === 0)) throw new Error(`${demo.path}: the honest row needs runs of vault B and none differing (${JSON.stringify(demo.counts)})`);
    const scanPath = join(REPO, "reports/mini/scan.json");
    if (!existsSync(scanPath)) throw new Error("reports/mini/scan.json missing: run make mini (docs/video.md ties the 1:15 row to its scan)");
    const sc = JSON.parse(readFileSync(scanPath, "utf8"));
    scan = { runsB: sc.runsB, count: sc.count };
    if (sc.runsB !== demo.counts.runsB || sc.count !== demo.counts.diffs) {
      throw new Error(`reports/mini/scan.json (${sc.count} differing of ${sc.runsB} runs) disagrees with ${demo.path} (${demo.counts.diffs} of ${demo.counts.runsB})`);
    }
  }
  // r3.unchanged and r8.bytecode say the team's bytecode matches its pinned commit on chain (immutables masked): the
  // build reads files only (no RPC), so it checks that the results it cites state it and, when the record
  // reports/team-bytecode-mini.json exists, that the record says so for every team contract the Mini deployed
  const results = readFileSync(join(REPO, "docs/research/RESULTS-v1.2.md"), "utf8").replace(/\s+/g, " ");
  if (!/match the pin `bf6f162` on chain/.test(results)) throw new Error("docs/research/RESULTS-v1.2.md section 10.2 no longer states that the team's bytecode matches the pin on chain");
  const bytecodeRecord = existsSync(join(REPO, "reports/team-bytecode-mini.json")) ? "reports/team-bytecode-mini.json" : null;
  const bytecode = bytecodeRecord ? checkBytecodeRecord(bytecodeRecord, team) : null;
  // r7 (2:25) says the mainnet shadow is ready to deploy and not live yet, and promises nothing: its deployment script
  // must exist and no mainnet deployment record may (once one exists, the film needs docs/video.md's live row instead)
  const mainnetScript = "script/DeployMainnet.s.sol";
  const mainnetRecords = ["reports/deployments/mainnet-reactive.json", "reports/deployments/mainnet-base.json"];
  if (!existsSync(join(REPO, mainnetScript))) throw new Error(`${mainnetScript} is missing: r7 says the mainnet shadow is ready to deploy`);
  const deployed = mainnetRecords.filter((f) => existsSync(join(REPO, f)));
  if (deployed.length) throw new Error(`${deployed.join(", ")} exists: r7 says the mainnet shadow is not live yet; use docs/video.md's row for a live instance`);
  log(`demo file ${demo.path} (${demo.fixture ? "synthetic fixture: watermarked" : "real"}); on chain ${mini.path}`);

  // the variant in force: whether the demo file is the synthetic fixture or make demo's own output
  const active = new Set([demo.fixture ? "fixture" : "real"]);
  const R = makeResolver({ numbers, kelp, spec, team, mini, demo, prereg });
  const lines = script.lines
    .filter((l) => variantOn(l.variants, active))
    .map((l) => {
      const text = R.fill(l.text, `voice ${l.id}`);
      return { ...l, text, spoken: spokenForm(text, script.spoken) };
    });
  const lineIds = lines.map((l) => l.id);
  const twice = lineIds.find((id, i) => lineIds.indexOf(id) !== i);
  if (twice) throw new Error(`script.md: voice line ${twice} is used twice for variants ${[...active].join(", ")}`);
  const screen = {};
  const screenSource = {};
  for (const [k, entries] of Object.entries(script.screen)) {
    const live = entries.filter((e) => variantOn(e.variants, active));
    if (live.length > 1) throw new Error(`script.md: on-screen key ${k} has ${live.length} entries for variants ${[...active].join(", ")}`);
    if (!live.length) continue;
    screen[k] = R.fill(live[0].text, `screen ${k}`);
    screenSource[k] = live[0].source;
  }
  // spec v1.2 section 11 "Labels": internal names stay out of the video (the record's own label among them)
  const INTERNAL = /(?<![\w-])(?:HALLA|b-cov|G1|CP[123]|TAPE-TEST|FR-E|FR-LAB|FR-MAIN|DEMO|TRIM)(?![\w-])/;
  for (const [where, text] of [...lines.map((l) => [`voice ${l.id}`, l.text]), ...Object.entries(screen).map(([k, v]) => [`screen ${k}`, v])]) {
    const m = INTERNAL.exec(text);
    if (m) throw new Error(`${where}: the internal name "${m[0]}" (spec v1.2 section 11 "Labels" keeps it out of the video)`);
  }
  // r4's run lines name each run of vault B by its request id and its trigger, as the record has them
  for (const r of mini.runsB) {
    const k = `r4.run${r.requestId.slice(-3)}`;
    const v = screen[k];
    if (v === undefined) throw new Error(`script.md has no ${k} for vault B's run ${r.requestId}`);
    const flow = /^vault Withdraw/.test(r.trigger);
    const cron = /^Cron/.test(r.trigger);
    if (flow !== /withdrawal/.test(v) || cron !== /cron/.test(v) || !v.includes(r.status)) {
      throw new Error(`script.md ${k} ("${v}") does not match the record: ${r.trigger}, ${r.status}`);
    }
  }

  // voice, fitted beat by beat (a generated voice speeds up a beat that runs into the next; a recorded take cannot)
  const voiceDir = a["voice-dir"] ? fromRepo(a["voice-dir"]) : null;
  const voiceName = a.voice ?? DEFAULT_VOICE;
  const rates = Object.fromEntries(Object.keys(BEATS).map((b) => [b, MIN_RATE]));
  const rowBeat = Object.fromEntries(script.rows.map((r) => [r.id, r.beat]));
  const cacheDir = join(BUILD, "voice-cache");
  rmSync(cacheDir, { recursive: true, force: true });
  let voice;
  let placed;
  for (;;) {
    voice = lines.map((l) => {
      const rate = rates[rowBeat[l.row]];
      const dir = join(cacheDir, voiceDir ? "takes" : String(rate));
      const wav = join(dir, `${l.id}.wav`);
      if (existsSync(wav)) return { id: l.id, file: wav, duration: probeDuration(wav), origin: "cached" };
      return makeVoice([l], { outDir: dir, voice: voiceName, voiceDir, rateFor: () => rate })[0];
    });
    const dur = Object.fromEntries(voice.map((v) => [v.id, v.duration]));
    placed = place(script.rows, lines, dur);
    const over = Object.entries(placed.overflowByBeat).filter(([, o]) => o > 0);
    if (!over.length) break;
    if (voiceDir) throw new Error(`the recorded takes overrun beat(s) ${over.map(([b, o]) => `${b} by ${o.toFixed(2)} s`).join(", ")}; trim them or re-record faster`);
    // only the earliest beat that overruns speeds up: its overrun pushes the later beats' rows, so they are fitted once
    // it fits (raising them together would leave a later beat faster than it needs)
    const [first] = over.sort(([a], [b]) => Object.keys(BEATS).indexOf(a) - Object.keys(BEATS).indexOf(b))[0];
    if (rates[first] + 4 > MAX_RATE) throw new Error(`beat ${first} does not fit even at ${MAX_RATE} words a minute`);
    rates[first] += 4;
  }
  log(`voice ${voiceDir ? `takes from ${rel(voiceDir)}` : `say "${voiceName}"`}, rates by beat ${JSON.stringify(rates)}`);

  const caps = captions(placed.lines);
  // no caption outlives its row's voice: the scene fades out after it, and the next scene fades in
  for (const c of caps) {
    const row = placed.rows.find((r) => r.id === placed.lines.find((l) => l.id === c.line).row);
    if (c.end > round(row.voiceEnd) + 1e-6) throw new Error(`caption ${c.id} ("${c.text}") runs past row ${row.id}'s voice (${c.end} > ${round(row.voiceEnd)})`);
  }
  const time = {};
  for (const r of placed.rows) {
    time[r.id] = {
      dur: round(r.end - r.start),
      lines: Object.fromEntries(placed.lines.filter((l) => l.row === r.id).map((l) => [l.id, [round(l.start - r.start), round(l.end - r.start), l.text]])),
    };
  }
  const n = (id) => Number(numbers.byId.get(id).text.replace(/[+,]/g, "").replace("−", "-"));
  const bot = n("vault.a.x1.stuck");
  const poked = bot + n("vault.e_minus_a.x1");
  const floor = n("vault.c2.x1.stuck");
  const scale = 1000 / Math.max(bot, poked, floor);
  const film = {
    rows: placed.rows,
    lines: placed.lines,
    captions: caps,
    time,
    screen,
    demo,
    mini,
    team,
    kelp,
    spec,
    prereg,
    bars: { bot: Math.round(bot * scale), poked: Math.round(poked * scale), floor: Math.max(6, Math.round(floor * scale)) },
  };
  const staged = stageProject({ srcDir: join(VIDEO, "project"), dir: join(BUILD, "project"), film, voiceFiles: voice });
  const unused = Object.keys(screen).filter((k) => !staged.usedKeys.has(k) && !k.startsWith("all."));
  if (unused.length) log(`note: on-screen keys not placed by any scene: ${unused.join(", ")}`);

  // the film's text with every value filled in, for the lint and for whoever re-records the voice
  const resolved = resolvedScript({ lines, screen, screenSource, demo, mini, team, active });
  mkdirSync(BUILD, { recursive: true });
  writeFileSync(join(BUILD, "script.resolved.md"), resolved);
  writeFileSync(join(BUILD, "values.json"), `${JSON.stringify(R.manifest(), null, 2)}\n`);
  // the sentences the film says in words about the data, each with what the build checked before saying it
  const mc = mini.checks;
  const checks = [
    {
      says: "r3.miss, r3.missWhy and r3.2: the trace check against the Foundry rehearsal missed; its first difference is tick 1's publish, whose lifetime the chain's clock sets",
      source: `${mini.path} trace, trace.foundry; research/v12/prereg_numbers.json onchain.trace.*, mini.trace.*`,
      checked: `not equal; events ${mc.trace.events.join(" against ")}; the first difference is tick 1's PublishRequested, ttl ${mc.trace.firstDifferenceTtl.join(" against ")} (its second data word)`,
    },
    {
      says: "r3.3 and r3.gateTitle: the gate opened on chain at the same moment of the crunch as in the rehearsal",
      source: `${mini.path} gate, publishLoops, showcase; ${demo.path} openingSourceTick and tierChanges; prereg_numbers.json mini.tier_change_tick`,
      checked: `the run's only tier change, CLOSED to CALIBRATED, at FR tick ${mc.gate.tick} = source tick ${mc.gate.sourceTick}; the rehearsal opened at source tick ${mc.gate.rehearsalSourceTick}; its publish (epoch ${mc.gate.epoch}) loop verified, five legs in order`,
    },
    {
      says: "r3.3, r3.held, r3.runTitle: its poke was held back because the team's scheduler had just run; Foresight never overrides the team scheduler's own minimum gap",
      source: `${mini.path} pokeSkips, rebalanceLoops, showcase; src/reactive/ForesightReactive.sol _poke`,
      checked: `skips ${JSON.stringify(mc.skips)}; RR-B's last run before the first skip: request ${mc.heldRun.requestId} (${mc.heldRun.status}, ${mc.heldRun.moved} tWETH) at Lasna block ${mc.heldRun.block}, the skip at ${mc.heldRun.skipBlock}`,
    },
    {
      says: "r4.1, r4.runs, r4.pokes: the team's scheduler ran Foresight's vault three times on its own triggers, and Foresight held back all three of its pokes",
      source: `${mini.path} rebalanceLoops (arm B), pokeSkips, trace.counts`,
      checked: `${JSON.stringify(mc.runsB)}; RRPoked ${mc.rrPoked}; every skip SKIP_MIN_GAP with the condition holding`,
    },
    ...(scan
      ? [{ says: "r4.2 and r4.foundry: in the Foundry replay, its plan equalled the bot's on every run", source: `${demo.path} counts; reports/mini/scan.json`, checked: `make demo: ${demo.counts.diffs} differing of ${demo.counts.runsB} runs; make mini's scan counts the same: ${scan.count} of ${scan.runsB}` }]
      : []),
    { says: "r8.latency: latency per chain", source: `${mini.path} publishLoops[].latency`, checked: JSON.stringify(mc.latency) },
    {
      says: "r3.unchanged and r8.bytecode: on chain, the team's bytecode matches its pinned commit (immutables masked)",
      source: `docs/research/RESULTS-v1.2.md section 10.2${bytecodeRecord ? `; ${bytecodeRecord}` : ""}`,
      checked: bytecode
        ? `not re-run by the build (no RPC): RESULTS states it; ${bytecodeRecord}: pin ${bytecode.pin} (the superproject's, clean), ${bytecode.contracts.length} of ${bytecode.contracts.length} contracts MATCH by forge and by eth_getCode, immutables masked (${bytecode.contracts.join(", ")}), each at its address in the Mini's deployment file`
        : "not re-run by the build (no RPC): the run of script/verify_team_bytecode.sh against the Mini's deployments left no record file under reports/; the build checks that RESULTS states it",
    },
    {
      says: "r7.1, r7.line, r7.source: on Reactive mainnet, a shadow of the same contract is ready to deploy; it is not live yet",
      source: `${mainnetScript}; ${mainnetRecords.join(", ")}`,
      checked: `${mainnetScript} exists; no mainnet deployment record (${mainnetRecords.join(" and ")} absent); no line promises a record`,
    },
    { says: "r6.verdict: Foresight's vault does not win: it ties the tuned-rule arm on stuck time at more idle", source: reproduce.path, checked: JSON.stringify(reproduce.checks) },
    {
      says: "r8.1, r8.locked, r8.lock, r8.registry: configuration locked on chain before the run; the frozen file's sha256 committed to the PreRegistry before the lock",
      source: `${mini.path} lock, events, tape.opened; ${mc.registry.file}`,
      checked: `lock at Lasna block ${mc.lock.block} (${mc.lock.lockUtc}), Foresight's first event of the run at ${mc.lock.firstEventBlock}, the tape opened at ${mc.lock.tapeOpenedUtc}; the PreRegistry commit ${mc.registry.tx} (receipt status 1) at block ${mc.registry.block}`,
    },
    {
      says: "r8.frozen: pre-registration frozen in git before the first run scored against it",
      source: `${prereg.path}, ${prereg.file}, git`,
      checked: `sha256 of ${prereg.file} now and at ${prereg.values.commit} = ${prereg.values.sha256}; ${prereg.values.commit} comes before ${prereg.after.map((x) => `${x.commit} (${x.file})`).join(", ")}`,
    },
  ];
  writeFileSync(join(BUILD, "checks.json"), `${JSON.stringify(checks, null, 2)}\n`);
  writeFileSync(
    join(OUT_DIR, "voice-script.txt"),
    placed.lines.map((l) => `${l.id}\t${l.start.toFixed(2)}-${l.end.toFixed(2)} s\t${l.text}`).join("\n") + "\n",
  );
  writeFileSync(join(BUILD, "film.json"), `${JSON.stringify({ rows: placed.rows, lines: placed.lines, captions: caps, rates, demo: demo.path, fixture: demo.fixture, onchain: mini.path }, null, 2)}\n`);
  log(`staged ${rel(join(BUILD, "project"))}; rows ${placed.rows.map((r) => `${r.id}@${r.start.toFixed(1)}`).join(" ")}`);

  if (!a.flags.has("no-lint")) {
    const lintA = spawnSync("npx", ["tsx", "ops/claims_lint.ts", "video/script.md"], { cwd: REPO, encoding: "utf8" });
    process.stdout.write(lintA.stdout);
    const lintB = spawnSync("npx", ["tsx", "video/scripts/lint-resolved.ts", rel(join(BUILD, "script.resolved.md"))], { cwd: REPO, encoding: "utf8" });
    process.stdout.write(lintB.stdout);
    if (lintA.status !== 0) throw new Error("claims lint failed on video/script.md");
    if (lintB.status !== 0) {
      if (!demo.fixture) {
        throw new Error(
          `the filled-in text has lint findings (listed above) and the demo file is the real one (${demo.path}): every number it shows ` +
            "needs an entry in research/v12/prereg_numbers.json or its study label (spec v1.2 section 11 rule (iii)); see video/README.md",
        );
      }
      log("warning: the filled-in text has lint findings (listed above); the demo file is the synthetic fixture, so the draft renders; see video/README.md");
    }
  }

  if (a.flags.has("check")) {
    const c = spawnSync(HF, ["check", "--json"], { cwd: join(BUILD, "project"), encoding: "utf8", env: hfEnv(), maxBuffer: 64 << 20 });
    writeFileSync(join(BUILD, "check.json"), c.stdout);
    log(`hyperframes check exit ${c.status}; ${rel(join(BUILD, "check.json"))}`);
  }
  if (a.flags.has("stage-only")) return;

  const out = fromRepo(a.out ?? "reports/video/foresight-draft.mp4");
  mkdirSync(dirname(out), { recursive: true });
  const r0 = Date.now();
  execFileSync(HF, ["render", join(BUILD, "project"), "--output", out, "--quality", a.quality ?? "looks", "--quiet"], { stdio: "inherit", env: hfEnv() });
  const renderSeconds = (Date.now() - r0) / 1000;
  const probe = JSON.parse(
    execFileSync("ffprobe", ["-v", "error", "-show_entries", "format=duration,size:stream=codec_type,width,height,r_frame_rate", "-of", "json", out], { encoding: "utf8" }),
  );
  const video = probe.streams.find((s) => s.codec_type === "video");
  const duration = probeDuration(out);
  if (duration > 175) throw new Error(`the film runs ${duration.toFixed(2)} s, over 2:55`);
  const stills = [];
  if (!a.flags.has("no-stills")) {
    const sd = join(OUT_DIR, "stills");
    rmSync(sd, { recursive: true, force: true });
    mkdirSync(sd, { recursive: true });
    // beat two: the miss with the diagram, then the gate's loop, then both loops with the rule; the on-chain runs at 1:15
    const r3 = placed.rows.find((r) => r.id === "r3");
    const r6 = placed.rows.find((r) => r.id === "r6");
    const r7 = placed.rows.find((r) => r.id === "r7");
    const line = (id) => placed.lines.find((l) => l.id === id);
    const at = [
      ["00-beat1-open", BEATS.one + 2.5],
      ["01-beat1-close", BEATS.two - 0.8],
      ["02-beat2-open", BEATS.two + 2.5],
      ["02a-beat2-miss", round(line("r3.2").end)],
      ["02b-beat2-gate", round(line("r3.3").start + 4.0)],
      ["02c-beat2-run", round(r3.end - 0.8)],
      ["03a-beat2-onchain-runs", round(line("r4.2").start + 1.0)],
      ["03-beat2-close", BEATS.three - 0.8],
      ["04-beat3-open", BEATS.three + 2.5],
      ["04a-beat3-strip", round(line("r5.4").start + 1.5)],
      ["04b-beat3-vault", round(r6.end - 0.8)],
      ["04c-beat3-mainnet", round(r7.end - 0.8)],
      ["05-close", FILM_SECONDS - 0.5],
    ];
    for (const [name, t] of at) {
      const f = join(sd, `${name}.png`);
      execFileSync("ffmpeg", ["-y", "-v", "error", "-ss", String(t), "-i", out, "-frames:v", "1", f]);
      stills.push({ file: rel(f), t });
    }
  }
  const report = {
    file: rel(out),
    duration_s: round(duration),
    resolution: `${video.width}x${video.height}`,
    fps: video.r_frame_rate,
    size_bytes: Number(probe.format.size),
    render_s: round(renderSeconds),
    build_s: round((Date.now() - t0) / 1000),
    quality: a.quality ?? "looks",
    demo: demo.path,
    fixture: demo.fixture,
    onchain: mini.path,
    checks: rel(join(BUILD, "checks.json")),
    voice: voiceDir ? `takes from ${rel(voiceDir)}` : `say "${voiceName}"`,
    rates,
    rows: placed.rows.map((r) => ({ id: r.id, target: r.target, start: round(r.start), voiceEnd: round(r.voiceEnd) })),
    stills,
  };
  writeFileSync(join(OUT_DIR, "report.json"), `${JSON.stringify(report, null, 2)}\n`);
  log(`wrote ${report.file}: ${report.duration_s} s, ${report.resolution}, ${(report.size_bytes / 1e6).toFixed(1)} MB, render ${report.render_s} s`);
}

/** reports/team-bytecode-mini.json: the pin is the superproject's, and every team contract the Mini deployed matches it. */
function checkBytecodeRecord(file, team) {
  const r = JSON.parse(readFileSync(join(REPO, file), "utf8"));
  const fail = (why) => {
    throw new Error(`${file}: ${why} (r3.unchanged and r8.bytecode say the team's bytecode matches its pinned commit)`);
  };
  if (r.pin?.commit !== team.values.commitFull || r.pin?.clean !== true || r.pin?.matchesPin !== true) fail(`pin ${r.pin?.commit} is not the superproject's clean ${team.values.commitFull}`);
  const contracts = [];
  for (const c of r.chains ?? []) {
    if (c.exitStatus !== 0 || c.forgeAllMatch !== true) fail(`${c.chain}: the forge check did not pass`);
    const dep = JSON.parse(readFileSync(join(REPO, c.deployment), "utf8"));
    for (const x of c.contracts ?? []) {
      const g = x.getCode ?? {};
      if (x.forge?.result !== "MATCH" || g.match !== true || x.match !== true || !g.maskedKeccak256 || g.maskedKeccak256 !== g.standaloneMaskedKeccak256) fail(`${c.chain} ${x.key}: not a match`);
      if (String(dep[x.key] ?? "").toLowerCase() !== String(x.address).toLowerCase()) fail(`${c.chain} ${x.key}: ${x.address} is not ${c.deployment}'s ${x.key}`);
      contracts.push(`${x.key} (${c.chain})`);
    }
  }
  if (!contracts.length || r.summary?.allMatch !== true || r.summary?.contracts !== contracts.length || r.summary?.match !== contracts.length) fail("its summary does not count every contract as a match");
  return { pin: r.pin.short, contracts };
}

function resolvedScript({ lines, screen, screenSource, demo, mini, team, active }) {
  const cell = (s) => String(s).replace(/\|/g, "/");
  const out = [
    "# Video script, resolved (generated by video/scripts/build.mjs; do not edit)",
    "",
    `Demo file: ${demo.path}${demo.fixture ? " (the synthetic fixture: a harness check, no claims)" : ""}. On-chain record: ${mini.path}. Variants in force: ${[...active].join(", ")}.`,
    "",
    "## Voice",
    "",
    "| Line | Row | Voice | Source |",
    "|---|---|---|---|",
    ...lines.map((l) => `| ${l.id} | ${l.row} | ${cell(l.text)} | ${cell(l.source ?? "")} |`),
    "",
    "## On screen",
    "",
    "| Key | Text | Source |",
    "|---|---|---|",
    ...Object.entries(screen).map(([k, v]) => `| ${k} | ${cell(v)} | ${cell(screenSource[k] ?? "")} |`),
    "",
    "## Quoted on screen (the team's text)",
    "",
    `> ${team.values.d9}`,
    "",
  ];
  return out.join("\n");
}

try {
  main();
} catch (e) {
  console.error(`video: ${e.message}`);
  process.exit(1);
}
