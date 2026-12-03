// Writes the renderable HyperFrames project into the build folder: the scene files of video/project with their
// {{...}} tokens filled, a generated index.html (scene hosts, voice clips, palette) and a generated captions scene.
//
// Tokens in a scene file:  {{t:KEY}} an on-screen string of script.md (HTML-escaped)
//                          {{html:NAME}} a fragment built here from the data, {{json:NAME}} a JSON value
//                          <!--{{if:V}}--> ... <!--{{end:V}}--> kept only for r4's variant V (diff or honest)

import { copyFileSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";

import { chartForecast, chartUtilization } from "./charts.mjs";
import { FILM_SECONDS, round } from "./schedule.mjs";

export const esc = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const short = (h) => (h ? `${h.slice(0, 6)}…${h.slice(-4)}` : "—");

const PALETTE = {
  ground: "#f3f5f7",
  panel: "#ffffff",
  ink: "#15202b",
  "ink-2": "#4b5967",
  rule: "#d5dbe1",
  "rule-strong": "#9aa6b2",
  q: "#257de0",
  "q-text": "#1d63b3",
  u: "#f47230",
  "u-text": "#a8481a",
  "u-wash": "rgba(244,114,48,0.16)",
  team: "#6b7885",
  "team-text": "#4b5967",
  "team-wash": "#e9edf1",
  floor: "#0f766e",
  flag: "#b42318",
};

/** Fragments and JSON values the scenes ask for. Every key a fragment reads is recorded in usedKeys. */
function fragments(film, usedKeys) {
  const { screen, demo, s02, o2, team, bars, kelp } = film;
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
  const lowerThird = colon > 0 ? `<b>${esc(title.slice(0, colon + 1))}</b> ${esc(title.slice(colon + 2))}` : esc(title);
  const mark = demo.fixture ? `<div class="fixture-mark" data-layout-ignore>${esc(S("all.fixture"))}</div>` : "";
  const venue = esc(demo.fixture ? S("all.fixtureVenue") : S("all.replay"));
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
  const chain = demo.chain
    .map(
      (e, i) =>
        (i ? `<div class="r3-ev-arrow">→</div>` : "") +
        `<div class="r3-ev" id="r3-ev-${i}"><div class="r3-ev-name">${esc(e.event)}</div><div class="r3-ev-hash">${esc(short(e.hash))}</div></div>`,
    )
    .join("");
  const s02Head = cols("r3.s02Cols");
  const s02table =
    `<thead><tr>${s02Head.map((h) => `<th>${esc(h)}</th>`).join("")}</tr></thead><tbody>` +
    s02.loops
      .map((l) =>
        l.skip
          ? `<tr class="skip" id="r3-s02-${l.n}"><td>${esc(l.n)}</td><td class="outcome">${esc(l.outcome)}</td><td>${esc(short(l.ping))}</td><td>${esc(short(l.skip))}</td><td>—</td><td>—</td></tr>`
          : `<tr id="r3-s02-${l.n}"><td>${esc(l.n)}</td><td class="outcome">${esc(l.outcome)}</td><td>${esc(short(l.ping))}</td><td>${esc(short(l.poke))}</td><td>${esc(short(l.processed))}</td><td>${esc(short(l.ack))}</td></tr>`,
      )
      .join("") +
    `</tbody>`;
  const f = s02.first;
  const s02full = [
    [s02Head[2], f.ping],
    [s02Head[3], f.poke],
    [s02Head[4], f.processed],
    [s02Head[5], f.ack],
  ]
    .map(([label, h]) => `<div class="r8-hash"><span>${esc(label)}</span>${esc(h)}</div>`)
    .join("");
  const chainFull = demo.chainHash ? `<div class="r8-hash">${esc(demo.chainHash)}</div>` : "";
  // O2: one column per cron tick, one square per delivery (filled: arrived with the data word intact)
  const ticks = Number(o2.values.ticks);
  const intact = Number(o2.values.received) - Number(o2.values.bad);
  const perTick = Number(o2.values.expected) / ticks;
  let k = 0;
  const o2dots = Array.from({ length: ticks }, (_, t) => {
    const sq = Array.from({ length: perTick }, () => `<div class="r3-o2-d${k++ < intact ? "" : " hollow"}" id="r3-o2-d-${k}"></div>`).join("");
    return `<div class="r3-o2-tick" id="r3-o2-tick-${t}">${sq}</div>`;
  }).join("");
  const o2Head = cols("r3.o2Cols");
  const o2rows = [
    [o2Head[0], o2.probe],
    [o2Head[1], o2.deploy.tx],
    [o2Head[2], o2.stop.tx],
  ];
  const o2table = o2rows.map(([label, h], i) => `<div class="r3-o2-row" id="r3-o2-row-${i}"><span>${esc(label)}</span>${esc(short(h))}</div>`).join("");
  const o2full = o2rows.map(([label, h]) => `<div class="r8-hash"><span>${esc(label)}</span>${esc(h)}</div>`).join("");
  const demoNote = opt("r8.demoNote") ? `<div id="r8-demo-note">${esc(S("r8.demoNote"))}</div>` : "";
  let diffTable = "";
  if (demo.diff) {
    diffTable =
      `<thead><tr>${cols("r4.diffCols").map((h) => `<th>${esc(h)}</th>`).join("")}</tr></thead><tbody>` +
      demo.diff.markets
        .map(
          (m) =>
            `<tr class="${m.highlight ? "hl" : ""}" id="r4-m-${esc(m.market)}"><td>${esc(m.market)}</td><td>${esc(m.q90)}</td><td>${esc(m.bot)}</td><td class="fs">${esc(m.foresight)}</td></tr>`,
        )
        .join("") +
      `</tbody>`;
  }
  const d9 = esc(team.values.d9);
  return {
    html: {
      "fixtureTag.r1": tag,
      "fixtureTag.r3": tag,
      lowerThird,
      o2dots,
      o2table,
      o2full,
      demoNote,
      "fixtureTag.r4": tag,
      "fixtureTag.r5": tag,
      "fixtureMark.r1": mark,
      "fixtureMark.r5": mark,
      "venue.hero": venue,
      "venue.diff": venue,
      "venue.loop": esc(demo.fixture ? S("r3.harness") : S("all.replay")),
      "chart.r1": r1.svg,
      "chart.r5": r5.svg,
      chain,
      s02table,
      s02full,
      chainFull,
      diffTable,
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
  let out = src.replace(/<!--\{\{if:(\w+)\}\}-->([\s\S]*?)<!--\{\{end:\1\}\}-->/g, (_, v, body) => (v === film.variant ? body : ""));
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
        --font-text: "Inter", sans-serif;
        --font-mono: "IBM Plex Mono", monospace;
      }
      * { margin: 0; padding: 0; box-sizing: border-box; }
      html, body { margin: 0; width: 1920px; height: 1080px; overflow: hidden; background: var(--ground); }
      #ground { position: absolute; inset: 0; background-color: var(--ground); background-image: radial-gradient(rgba(21, 32, 43, 0.08) 1.6px, transparent 1.8px); background-size: 48px 48px; }
      .stage { position: absolute; inset: 0; font-family: var(--font-text); color: var(--ink); }
      .beat { position: absolute; left: 120px; top: 76px; margin: 0; font: 700 30px/1.2 var(--font-text); color: var(--ink-2); }
      .fixture-tag { display: inline-block; padding: 6px 14px; border-radius: 6px; background: var(--flag); color: #ffffff; font: 700 28px/1.25 var(--font-text); }
      #r1-panel .fixture-tag { position: absolute; right: 0; top: -56px; white-space: nowrap; }
      .fixture-mark { position: absolute; left: 90px; right: 90px; top: 150px; text-align: center; transform: rotate(-8deg); font: 900 50px/1.15 var(--font-text); color: rgba(180, 35, 24, 0.15); pointer-events: none; }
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
        .cap span { max-width: 1520px; text-align: center; padding: 10px 24px; border-radius: 8px; background: rgba(255, 255, 255, 0.94); box-shadow: 0 0 0 2px rgba(21, 32, 43, 0.12); font: 600 40px/1.3 "Inter", sans-serif; color: #15202b; box-decoration-break: clone; -webkit-box-decoration-break: clone; }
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
  return { usedKeys };
}
