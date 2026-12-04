// Writes the renderable HyperFrames project into the build folder: the scene files of video/project with their
// {{...}} tokens filled, a generated index.html (scene hosts, voice clips, palette) and a generated captions scene.
//
// Tokens in a scene file:  {{t:KEY}} an on-screen string of script.md (HTML-escaped)
//                          {{html:NAME}} a fragment built here from the data, {{json:NAME}} a JSON value

import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";

import { chartForecast, chartUtilization } from "./charts.mjs";
import { FILM_SECONDS, round } from "./schedule.mjs";

export const esc = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const short = (h) => (h ? `${h.slice(0, 6)}…${h.slice(-4)}` : "—");

// The brand's palette (brand/BRAND.md): night, bone, ash, one sodium accent for the forecast. Utilization is bone, as on
// the site; red stays for misses and limits only.
const PALETTE = {
  ground: "#0A0C10",
  panel: "#12151B",
  ink: "#EDE8DE",
  "ink-2": "#9A9FA8",
  rule: "#1E2229",
  "rule-strong": "#3A414B",
  q: "#F2A93B",
  "q-text": "#F2A93B",
  u: "#EDE8DE",
  "u-text": "#EDE8DE",
  "u-wash": "rgba(237,232,222,0.10)",
  team: "#5C636D",
  "team-text": "#9A9FA8",
  "team-wash": "#161A21",
  floor: "#4E8F89",
  flag: "#E5534B",
};

// The brand's faces and mark, from the site's font packages (npm --prefix app ci) and brand/ (node brand/build.ts).
const REPO = join(import.meta.dirname, "..", "..", "..");
const FONT_FILES = {
  "geist.woff2": "geist/files/geist-latin-wght-normal.woff2",
  "geist-mono.woff2": "geist-mono/files/geist-mono-latin-wght-normal.woff2",
  "bodoni.woff2": "bodoni-moda/files/bodoni-moda-latin-opsz-normal.woff2",
  "bodoni-italic.woff2": "bodoni-moda/files/bodoni-moda-latin-opsz-italic.woff2",
};
function brandMark(state) {
  const file = join(REPO, "brand", `foresight-mark-${state}.svg`);
  return readFileSync(file, "utf8").replace(' width="512" height="512"', "").replace(/<title>[^<]*<\/title>/, "");
}

/** Fragments and JSON values the scenes ask for. Every key a fragment reads is recorded in usedKeys. */
function fragments(film, usedKeys) {
  const { screen, demo, mini, team, bars, kelp } = film;
  const S = (k) => {
    const v = screen[k];
    if (v === undefined) throw new Error(`on-screen key ${k} missing from script.md`);
    usedKeys.add(k);
    return v;
  };
  const opt = (k) => (screen[k] === undefined ? "" : S(k));
  const cols = (k) => S(k).split(", ");
  const tag = demo.fixture ? `<div class="fixture-tag">${esc(S("all.fixture"))}</div>` : "";
  // the opening title, a lower third: its words before the first colon in bold
  const title = S("r1.title");
  const colon = title.indexOf(": ");
  const lowerThird =
    `<span class="lt-mark">${brandMark("calibrated")}</span>` +
    (colon > 0 ? `<b>${esc(title.slice(0, colon + 1))}</b> ${esc(title.slice(colon + 2))}` : esc(title));
  const mark = demo.fixture ? `<div class="fixture-mark" data-layout-ignore>${esc(S("all.fixture"))}</div>` : "";
  const venue = esc(demo.fixture ? S("all.fixtureVenue") : S("all.replay"));
  // make demo's count at 1:15 and the 1:35 strip: make demo's own measurement, labelled with its window (docs/video.md)
  const windowVenue = esc(demo.fixture ? S("all.fixtureVenue") : S("all.window"));
  const r1 = chartUtilization(demo.hero, {
    width: 1020,
    height: 580,
    threshold: Number(kelp.values.threshold.replace("%", "")) / 100,
    labels: { u: S("r1.chartU"), rug: S("r1.chartRug"), ref: S("r1.chartRef") },
  });
  const r5 = chartForecast(demo.hero, {
    width: 1160,
    height: 520,
    thresholdBp: Number(film.spec.values.materialPp) * 100,
    labels: { net: S("r5.stripNet"), threshold: S("r5.stripThreshold"), ens: S("r5.stripEns"), u: S("r1.chartU") },
  });
  // a leg's chain, as the record names it, shown with the script's own word for it
  const chainName = (c) => {
    const k = { "Base Sepolia": "all.base", Lasna: "all.lasna" }[c];
    if (!k) throw new Error(`reports/mini-onchain.json: unknown chain "${c}"`);
    const v = S(k);
    if (v !== c) throw new Error(`script.md ${k} ("${v}") is not the record's chain name "${c}"`);
    return v;
  };
  // one on-chain loop as boxes in order: each with its chain, its role (script.md) and its transaction's short hash
  const loopBoxes = (id, legs, keys) => {
    if (legs.length !== keys.length) throw new Error(`${id}: ${legs.length} legs, ${keys.length} labels in script.md`);
    return legs
      .map(
        (l, i) =>
          (i ? `<div class="r3-ev-arrow">→</div>` : "") +
          `<div class="r3-ev ${l.chain === "Lasna" ? "lasna" : "base"}" id="${id}-${i}"><div class="r3-ev-chain">${esc(chainName(l.chain))}</div>` +
          `<div class="r3-ev-name">${esc(S(keys[i]))}</div><div class="r3-ev-hash">${esc(short(l.tx))}</div></div>`,
      )
      .join("");
  };
  const gateKeys = ["r3.g1", "r3.g2", "r3.g3", "r3.g4", "r3.g5"];
  const gateBoxes = loopBoxes("r3-g", mini.gateLoop, gateKeys);
  const runBoxes = loopBoxes("r3-v", mini.heldRun, ["r3.v1", "r3.v2", "r3.v3", "r3.v4", "r3.v5"]);
  const full = (label, h) => `<div class="r8-hash"><span>${esc(label)}</span>${esc(h)}</div>`;
  const pCols = cols("r8.frozenCols");
  const preregFull = full(pCols[0], film.prereg.values.commitFull) + full(pCols[1], film.prereg.values.sha256);
  const registryFull = full(S("r8.registryCol"), mini.registry.tx);
  const lockFull = full(S("r8.lockCol"), mini.lock.tx);
  const gateFull = mini.gateLoop.map((l, i) => full(`${S(gateKeys[i]).replace(/:.*$/, "")} (${chainName(l.chain)})`, l.tx)).join("");
  const demoNote = opt("r8.demoNote") ? `<div id="r8-demo-note">${esc(S("r8.demoNote"))}</div>` : "";
  // vault B's runs on chain, one line each, in the record's order (the keys name each run by its request id)
  const runLines = mini.runsB
    .map((r, i) => `<div class="r4-run-line" id="r4-run-${i}">${esc(S(`r4.run${r.requestId.slice(-3)}`))}</div>`)
    .join("");
  const d9 = esc(team.values.d9);
  return {
    html: {
      "fixtureTag.r1": tag,
      "fixtureTag.r4": tag,
      "fixtureTag.r5": tag,
      lowerThird,
      markClosed: brandMark("closed"),
      markCalibrated: brandMark("calibrated"),
      demoNote,
      "fixtureMark.r1": mark,
      "fixtureMark.r5": mark,
      "venue.hero": venue,
      "venue.window": windowVenue,
      "venue.strip": windowVenue,
      "chart.r1": r1.svg,
      "chart.r5": r5.svg,
      gateBoxes,
      runBoxes,
      runLines,
      preregFull,
      registryFull,
      lockFull,
      gateFull,
      d9,
    },
    json: {
      "chartWidth.r1": r1.width,
      "chartWidth.r5": r5.width,
      "bars.bot": bars.bot,
      "bars.poked": bars.poked,
      "bars.floor": bars.floor,
      ...Object.fromEntries(film.rows.map((r) => [`time.${r.id}`, film.time[r.id]])),
    },
  };
}

function fillTokens(src, file, film, fr, usedKeys) {
  let out = src;
  out = out.replace(/\{\{(t|html|json):([^}]+)\}\}/g, (_, kind, key) => {
    if (kind === "t") {
      const v = film.screen[key];
      if (v === undefined) throw new Error(`${file}: {{t:${key}}} is not an on-screen key of script.md`);
      usedKeys.add(key);
      return esc(v);
    }
    if (kind === "html") {
      if (!(key in fr.html)) throw new Error(`${file}: unknown fragment {{html:${key}}}`);
      return fr.html[key];
    }
    if (!(key in fr.json)) throw new Error(`${file}: unknown value {{json:${key}}}`);
    return JSON.stringify(fr.json[key]);
  });
  const left = /\{\{[^}]*\}\}/.exec(out);
  if (left) throw new Error(`${file}: token ${left[0]} was left unfilled`);
  return out;
}

function indexHtml(film) {
  const vars = Object.entries(PALETTE)
    .map(([k, v]) => `        --${k}: ${v};`)
    .join("\n");
  const hosts = film.rows
    .map(
      (r) =>
        `      <div id="${r.id}" data-composition-id="${r.id}" data-composition-src="compositions/${r.id}.html" data-start="${round(r.start)}" data-duration="${round(r.end - r.start)}" data-track-index="1" data-track-kind="graphics" data-width="1920" data-height="1080"></div>`,
    )
    .join("\n");
  const audio = film.lines
    .map(
      (l) =>
        `      <audio id="vo-${l.id.replace(".", "-")}" class="clip" src="assets/voice/${l.id}.wav" data-start="${round(l.start)}" data-duration="${round(l.end - l.start)}" data-track-index="3" data-volume="1"></audio>`,
    )
    .join("\n");
  return `<!doctype html>
<html lang="en">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=1920, height=1080" />
    <title>Foresight, submission video (draft)</title>
    <!-- Generated by video/scripts/build.mjs from video/project and video/script.md; edit those, not this file. -->
    <script src="https://cdn.jsdelivr.net/npm/gsap@3.15.0/dist/gsap.min.js"></script>
    <script>
      // A scene's cue: when the voice reaches a phrase of a line, estimated by spoken weight (the captions use the same).
      window.__fv = {
        weight(s) {
          let w = 0;
          for (const ch of s) w += /[0-9]/.test(ch) ? 3.2 : /[A-Za-z]/.test(ch) ? 1 : /[,;:.]/.test(ch) ? 2.5 : ch === " " ? 0.6 : 0;
          return w;
        },
        cue(T, id, phrase) {
          const [start, end, text] = T.lines[id];
          const i = text.indexOf(phrase);
          if (i < 0) return start;
          return start + ((end - start) * this.weight(text.slice(0, i))) / Math.max(1, this.weight(text));
        },
      };
    </script>
    <style>
      :root {
${vars}
        --font-text: "Geist", sans-serif;
        --font-mono: "Geist Mono", monospace;
        --font-display: "Bodoni Moda", serif;
      }
      @font-face { font-family: "Geist"; font-weight: 100 900; src: url("assets/fonts/geist.woff2") format("woff2"); }
      @font-face { font-family: "Geist Mono"; font-weight: 100 900; src: url("assets/fonts/geist-mono.woff2") format("woff2"); }
      @font-face { font-family: "Bodoni Moda"; font-style: normal; font-weight: 400 900; src: url("assets/fonts/bodoni.woff2") format("woff2"); }
      @font-face { font-family: "Bodoni Moda"; font-style: italic; font-weight: 400 900; src: url("assets/fonts/bodoni-italic.woff2") format("woff2"); }
      * { margin: 0; padding: 0; box-sizing: border-box; }
      html, body { margin: 0; width: 1920px; height: 1080px; overflow: hidden; background: var(--ground); }
      #ground { position: absolute; inset: 0; background-color: var(--ground); background-image: radial-gradient(1100px 760px at 86% 18%, rgba(242, 169, 59, 0.05), transparent 70%), radial-gradient(rgba(237, 232, 222, 0.05) 1.4px, transparent 1.6px); background-size: auto, 48px 48px; }
      .stage { position: absolute; inset: 0; font-family: var(--font-text); color: var(--ink); }
      .beat { position: absolute; left: 120px; top: 80px; margin: 0; font: 500 28px/1.2 var(--font-mono); letter-spacing: 0.12em; text-transform: uppercase; color: var(--q); }
      .lt-mark { display: inline-block; width: 40px; height: 40px; margin-right: 14px; vertical-align: -10px; }
      .lt-mark svg { display: block; width: 100%; height: 100%; }
      .fixture-tag { display: inline-block; padding: 6px 14px; border-radius: 6px; background: var(--flag); color: #EDE8DE; font: 700 28px/1.25 var(--font-text); }
      #r1-panel .fixture-tag { position: absolute; right: 0; top: -56px; white-space: nowrap; }
      .fixture-mark { position: absolute; left: 90px; right: 90px; top: 150px; text-align: center; transform: rotate(-8deg); font: 900 50px/1.15 var(--font-text); color: rgba(229, 83, 75, 0.15); pointer-events: none; }
      svg text { font-family: var(--font-text); }
      .u-line { fill: none; stroke: var(--u); stroke-width: 5; stroke-dasharray: 14 10; stroke-linecap: round; stroke-linejoin: round; }
      .u-line.faint { stroke-width: 3; opacity: 0.55; }
      .q-line { fill: none; stroke: var(--q); stroke-width: 5; stroke-linejoin: round; }
      .ref { stroke: var(--ink-2); stroke-width: 2; stroke-dasharray: 6 6; }
      .ref-label { font-weight: 700; font-size: 28px; fill: var(--ink-2); }
      .axis { stroke: var(--rule-strong); stroke-width: 2; }
      .clock { font-weight: 500; font-size: 28px; fill: var(--ink-2); }
      .series-label { font-weight: 700; font-size: 28px; }
      .series-label.u, .series-label.rug-l { fill: var(--u-text); }
      .series-label.net { fill: var(--q-text); }
      .series-label.ens { fill: var(--ink-2); }
      .series-label.limit-l { fill: var(--flag); }
      .rug { fill: var(--u); opacity: 0.8; }
      .bar.net { fill: var(--q); }
      .bar.ens { fill: var(--team); }
      .limit { stroke: var(--flag); stroke-width: 2.5; stroke-dasharray: 8 6; }
    </style>
  </head>
  <body>
    <div id="root" data-composition-id="main" data-start="0" data-duration="${FILM_SECONDS}" data-width="1920" data-height="1080">
      <div id="ground"></div>
${hosts}
      <div id="captions" data-composition-id="captions" data-composition-src="compositions/captions.html" data-start="0" data-duration="${FILM_SECONDS}" data-track-index="2" data-track-kind="captions" data-width="1920" data-height="1080"></div>
${audio}
    </div>
    <script>
      window.__timelines["main"] = gsap.timeline({ paused: true });
    </script>
  </body>
</html>
`;
}

function captionsHtml(caps) {
  const groups = caps.map((c) => `        <div class="cap" id="${c.id}"><span>${esc(c.text)}</span></div>`).join("\n");
  const times = JSON.stringify(caps.map((c) => [c.id, c.start, c.end]));
  return `<!doctype html>
<html>
  <head>
    <meta charset="UTF-8" />
    <!-- Generated by video/scripts/build.mjs: every voice line of video/script.md, cut at its clauses and timed to the voice. -->
  </head>
  <body>
    <template>
      <style>
        #root { position: absolute; inset: 0; }
        .cap { position: absolute; left: 0; right: 0; bottom: 114px; display: flex; justify-content: center; opacity: 0; visibility: hidden; }
        .cap span { max-width: 1520px; text-align: center; padding: 10px 24px; border-radius: 8px; background: rgba(10, 12, 16, 0.88); box-shadow: 0 0 0 1px rgba(237, 232, 222, 0.16); font: 500 40px/1.3 "Geist", sans-serif; color: #EDE8DE; box-decoration-break: clone; -webkit-box-decoration-break: clone; }
      </style>
      <div id="root" data-composition-id="captions" data-width="1920" data-height="1080">
${groups}
      </div>
      <script>
        (() => {
          const tl = gsap.timeline({ paused: true });
          for (const [id, start, end] of ${times}) {
            const g = "#" + id;
            tl.set(g, { visibility: "visible" }, start);
            tl.fromTo(g, { opacity: 0 }, { opacity: 1, duration: 0.12, ease: "power2.out" }, start);
            tl.to(g, { opacity: 0, duration: 0.1, ease: "power2.in" }, Math.max(start + 0.12, end - 0.1));
            tl.set(g, { opacity: 0, visibility: "hidden" }, end);
          }
          window.__timelines["captions"] = tl;
        })();
      </script>
    </template>
  </body>
</html>
`;
}

/** Writes the project into dir (emptied first, except HyperFrames' own .hyperframes folder). */
export function stageProject({ srcDir, dir, film, voiceFiles }) {
  mkdirSync(dir, { recursive: true });
  for (const name of readdirSync(dir)) if (name !== ".hyperframes") rmSync(join(dir, name), { recursive: true, force: true });
  mkdirSync(join(dir, "compositions"), { recursive: true });
  mkdirSync(join(dir, "assets/voice"), { recursive: true });
  copyFileSync(join(srcDir, "hyperframes.json"), join(dir, "hyperframes.json"));
  const usedKeys = new Set();
  const fr = fragments(film, usedKeys);
  for (const r of film.rows) {
    const file = join(srcDir, "compositions", `${r.id}.html`);
    writeFileSync(join(dir, "compositions", `${r.id}.html`), fillTokens(readFileSync(file, "utf8"), `compositions/${r.id}.html`, film, fr, usedKeys));
  }
  writeFileSync(join(dir, "compositions/captions.html"), captionsHtml(film.captions));
  writeFileSync(join(dir, "index.html"), indexHtml(film));
  for (const v of voiceFiles) copyFileSync(v.file, join(dir, "assets/voice", `${v.id}.wav`));
  mkdirSync(join(dir, "assets/fonts"), { recursive: true });
  for (const [name, rel] of Object.entries(FONT_FILES)) {
    const from = join(REPO, "app", "node_modules", "@fontsource-variable", rel);
    if (!existsSync(from)) throw new Error(`font ${rel} missing: run npm --prefix app ci first`);
    copyFileSync(from, join(dir, "assets/fonts", name));
  }
  return { usedKeys };
}
