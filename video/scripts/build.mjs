#!/usr/bin/env node
// Builds the submission video draft from the repo's own files (video/README.md says how and why):
//   script  video/script.md                       the words, spoken and shown
//   data    research/v12/prereg_numbers.json      every study number, by id
//           docs/spec.md section 2                the KelpDAO day's archive reads (spec v1.1)
//           docs/spec-v1.2.md section 11          the threshold for acting
//           reports/s02-loops.json                the S0.2 transport check's transactions
//           reports/deployments/spike-o2.json     the O2 transport check's probe, with its broadcast records
//                                                 (broadcast/00_SpikeTickContinue.s.sol/5318007/) and the probe's
//                                                 counters as docs/operations.md section 0 records them
//           --demo FILE                           make demo's output (default reports/demo/demo.json, else the
//                                                 synthetic fixture's, reports/tmp/fixture/demo-open-gate/demo.json)
// and writes reports/video/ (git-ignored): build/ (the HyperFrames project, film data, voice), the MP4, stills/ and
// report.json. Relative paths in arguments are read from the repo root. The claims lint runs on video/script.md and
// on the filled-in text; a finding in either stops the build, except that a finding in the filled-in text only warns
// while the demo file is the synthetic fixture (a draft that is not shown).
//
// Usage: node video/scripts/build.mjs [--demo FILE] [--s02 FILE] [--numbers FILE] [--voice NAME] [--voice-dir DIR]
//                                     [--row diff|honest] [--out FILE] [--quality draft|looks|delivery]
//                                     [--stage-only] [--check] [--no-stills] [--no-lint]

import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, rmSync, statSync, writeFileSync } from "node:fs";
import { dirname, isAbsolute, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { makeResolver, spokenForm } from "./lib/resolve.mjs";
import { BEATS, captions, FILM_SECONDS, place, round } from "./lib/schedule.mjs";
import { readScript, variantOn } from "./lib/script-md.mjs";
import { readDemo, readKelp, readNumbers, readO2, readS02, readSpec, readTeam } from "./lib/sources.mjs";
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
  const valued = new Set(["demo", "s02", "numbers", "voice", "voice-dir", "row", "out", "quality"]);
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
  const s02 = readS02(fromRepo(a.s02 ?? "reports/s02-loops.json"));
  const o2 = readO2(REPO);
  const demo = readDemo(demoPath, Number(kelp.values.threshold.replace("%", "")) / 100);
  numbers.path = rel(numbers.path);
  s02.path = rel(s02.path);
  demo.path = rel(demo.path);
  const variant = a.row ?? demo.variant;
  if (!["diff", "honest"].includes(variant)) throw new Error(`--row must be diff or honest`);
  if (variant === "diff" && !demo.diff) throw new Error("--row diff: the demo file lists no differing run");
  // cross-checks between sources that state the same fact
  const eth = numbers.byId.get("kelpdao.supply_run_eth")?.text;
  if (eth !== kelp.values.supplyRunEth) throw new Error(`prereg kelpdao.supply_run_eth (${eth}) differs from docs/spec.md section 2 (${kelp.values.supplyRunEth})`);
  log(`demo file ${demo.path} (${demo.fixture ? "synthetic fixture: watermarked" : "real"}), row r4 variant: ${variant}`);

  // the variants in force: r4's row, and whether the demo file is the synthetic fixture (until F1) or the real one
  const active = new Set([variant, demo.fixture ? "fixture" : "real"]);
  const R = makeResolver({ numbers, kelp, spec, team, s02, o2, demo });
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
    let bumped = false;
    for (const [b] of over) {
      if (rates[b] + 4 <= MAX_RATE) {
        rates[b] += 4;
        bumped = true;
      }
    }
    if (!bumped) throw new Error(`beat(s) ${over.map(([b]) => b).join(", ")} do not fit even at ${MAX_RATE} words a minute`);
  }
  log(`voice ${voiceDir ? `takes from ${rel(voiceDir)}` : `say "${voiceName}"`}, rates by beat ${JSON.stringify(rates)}`);

  const caps = captions(placed.lines);
  const time = {};
  for (const r of placed.rows) {
    time[r.id] = {
      dur: round(r.end - r.start),
      variant,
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
    variant,
    demo,
    s02,
    o2,
    team,
    kelp,
    spec,
    bars: { bot: Math.round(bot * scale), poked: Math.round(poked * scale), floor: Math.max(6, Math.round(floor * scale)) },
  };
  const staged = stageProject({ srcDir: join(VIDEO, "project"), dir: join(BUILD, "project"), film, voiceFiles: voice });
  const unused = Object.keys(screen).filter((k) => !staged.usedKeys.has(k) && !k.startsWith("all."));
  if (unused.length) log(`note: on-screen keys not placed by any scene: ${unused.join(", ")}`);

  // the film's text with every value filled in, for the lint and for whoever re-records the voice
  const resolved = resolvedScript({ lines, screen, screenSource, demo, team, variant, active });
  mkdirSync(BUILD, { recursive: true });
  writeFileSync(join(BUILD, "script.resolved.md"), resolved);
  writeFileSync(join(BUILD, "values.json"), `${JSON.stringify(R.manifest(), null, 2)}\n`);
  writeFileSync(
    join(OUT_DIR, "voice-script.txt"),
    placed.lines.map((l) => `${l.id}\t${l.start.toFixed(2)}-${l.end.toFixed(2)} s\t${l.text}`).join("\n") + "\n",
  );
  writeFileSync(join(BUILD, "film.json"), `${JSON.stringify({ rows: placed.rows, lines: placed.lines, captions: caps, rates, variant, demo: demo.path, fixture: demo.fixture }, null, 2)}\n`);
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
    // r3's two transport checks: S0.2 a little past the row's middle, O2 just before the row ends (r3.html's phases)
    const r3 = placed.rows.find((r) => r.id === "r3");
    const at = [
      ["00-beat1-open", BEATS.one + 2.5],
      ["01-beat1-close", BEATS.two - 0.8],
      ["02-beat2-open", BEATS.two + 2.5],
      ["02b-beat2-s02", round(r3.start + 0.6 * (r3.end - r3.start))],
      ["02c-beat2-o2", round(r3.end - 0.8)],
      ["03-beat2-close", BEATS.three - 0.8],
      ["04-beat3-open", BEATS.three + 2.5],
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
    variant,
    voice: voiceDir ? `takes from ${rel(voiceDir)}` : `say "${voiceName}"`,
    rates,
    rows: placed.rows.map((r) => ({ id: r.id, target: r.target, start: round(r.start), voiceEnd: round(r.voiceEnd) })),
    stills,
  };
  writeFileSync(join(OUT_DIR, "report.json"), `${JSON.stringify(report, null, 2)}\n`);
  log(`wrote ${report.file}: ${report.duration_s} s, ${report.resolution}, ${(report.size_bytes / 1e6).toFixed(1)} MB, render ${report.render_s} s`);
}

function resolvedScript({ lines, screen, screenSource, demo, team, variant, active }) {
  const cell = (s) => String(s).replace(/\|/g, "/");
  const out = [
    "# Video script, resolved (generated by video/scripts/build.mjs; do not edit)",
    "",
    `Demo file: ${demo.path}${demo.fixture ? " (the synthetic fixture: a harness check, no claims)" : ""}. Row r4 variant: ${variant}. Variants in force: ${[...active].join(", ")}.`,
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
  ];
  if (demo.diff) {
    // the diff table's cells come from the demo file; with the real file they are linted here like every other number
    out.push("## The diff table (r4), from the demo file", "");
    if (demo.fixture) {
      out.push(
        "The synthetic fixture's values, shown under the FIXTURE DRAFT banner; they are no data and are not listed here.",
        "With the real demo file (make demo, after F1) every cell is listed here and linted, and the build stops on a",
        "finding.",
        "",
      );
    } else {
      out.push(
        "The first differing run of make demo's demo file (Foundry).",
        "",
        `| ${screen["r4.diffCols"].split(", ").map(cell).join(" | ")} |`,
        `|${"---|".repeat(screen["r4.diffCols"].split(", ").length)}`,
        ...demo.diff.markets.map((m) => `| ${cell(m.market)} | ${cell(m.q90)} | ${cell(m.bot)} | ${cell(m.foresight)} |`),
        "",
      );
    }
  }
  out.push("## Quoted on screen (the team's text)", "", `> ${team.values.d9}`, "");
  return out.join("\n");
}

try {
  main();
} catch (e) {
  console.error(`video: ${e.message}`);
  process.exit(1);
}
