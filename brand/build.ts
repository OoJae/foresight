// Builds Foresight's brand kit from the Gate's own geometry (app/src/lib/iris.ts): the mark in its three gate states,
// the favicon, and PNGs (touch icon, social card, lockup) rendered with headless Chrome from small HTML templates.
// Writes brand/ and app/public/brand/. Run from the repo root: node brand/build.ts

import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, readdirSync, writeFileSync } from "node:fs";
import { join, resolve } from "node:path";

import { irisSvg, TIER_OPENNESS } from "../app/src/lib/iris.ts";

const ROOT = resolve(import.meta.dirname, "..");
const OUT = join(ROOT, "brand");
const SRC = join(OUT, "src");
const PUB = join(ROOT, "app", "public", "brand");
const CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const FONTS = join(ROOT, "app", "node_modules", "@fontsource-variable");

const NIGHT = "#0A0C10";
const BONE = "#EDE8DE";
const SODIUM = "#F2A93B";

mkdirSync(SRC, { recursive: true });
mkdirSync(PUB, { recursive: true });

// 1. the mark, three states, plus a one-colour version for print and engraving
for (const [state, o] of Object.entries(TIER_OPENNESS)) {
  writeFileSync(join(OUT, `foresight-mark-${state}.svg`), irisSvg(o, { size: 512, title: `Foresight, the Gate (${state})` }));
}
writeFileSync(join(OUT, "foresight-mark.svg"), irisSvg(TIER_OPENNESS.calibrated, { size: 512, title: "Foresight" }));
writeFileSync(
  join(OUT, "foresight-mark-mono.svg"),
  irisSvg(TIER_OPENNESS.calibrated, { size: 512, blade: BONE, seam: NIGHT, rim: BONE, pupil: NIGHT, title: "Foresight" }),
);
writeFileSync(join(OUT, "favicon.svg"), irisSvg(TIER_OPENNESS.calibrated, { size: 64, title: "Foresight" }));

// 2. PNGs through headless Chrome
const fontFace = `
@font-face { font-family: "Bodoni"; font-style: italic; src: url("file://${FONTS}/bodoni-moda/files/bodoni-moda-latin-opsz-italic.woff2") format("woff2"); }
@font-face { font-family: "Bodoni"; font-style: normal; src: url("file://${FONTS}/bodoni-moda/files/bodoni-moda-latin-opsz-normal.woff2") format("woff2"); }
@font-face { font-family: "GeistMono"; src: url("file://${FONTS}/geist-mono/files/geist-mono-latin-wght-normal.woff2") format("woff2"); }
html, body { margin: 0; background: ${NIGHT}; }`;
const grain = `<svg style="position:absolute;inset:0;width:100%;height:100%;opacity:.05" xmlns="http://www.w3.org/2000/svg"><filter id="n"><feTurbulence type="fractalNoise" baseFrequency=".9" numOctaves="3"/></filter><rect width="100%" height="100%" filter="url(#n)"/></svg>`;

function shoot(name: string, w: number, h: number, body: string) {
  const html = join(SRC, `${name}.html`);
  writeFileSync(html, `<!doctype html><html><head><meta charset="utf-8"><style>${fontFace}</style></head><body>${body}</body></html>`);
  execFileSync(CHROME, [
    "--headless",
    "--disable-gpu",
    "--hide-scrollbars",
    "--force-device-scale-factor=1",
    "--virtual-time-budget=2000",
    `--window-size=${w},${h}`,
    `--screenshot=${join(OUT, `${name}.png`)}`,
    `file://${html}`,
  ]);
}

const mark = (o: number, px: number) => irisSvg(o, { size: px, glow: true });

shoot(
  "og-image",
  1200,
  630,
  `<div style="position:relative;width:1200px;height:630px;overflow:hidden;background:radial-gradient(520px 520px at 900px 300px, rgba(242,169,59,.10), transparent 70%), ${NIGHT}">
     <div style="position:absolute;right:70px;top:65px;width:500px;height:500px">${mark(TIER_OPENNESS.calibrated, 500)}</div>
     <div style="position:absolute;left:80px;top:96px;font:12px/1 GeistMono;letter-spacing:.14em;text-transform:uppercase;color:#8C919A">An on-chain learner on Reactive Network</div>
     <div style="position:absolute;left:76px;top:150px;font:italic 400 132px/0.9 Bodoni;letter-spacing:-.025em;color:${BONE}">Foresight</div>
     <div style="position:absolute;left:80px;top:318px;width:560px;font:400 40px/1.08 Bodoni;color:${BONE}">Watches the run the allocator <i style="color:${SODIUM}">never reacts to.</i></div>
     <div style="position:absolute;left:80px;bottom:72px;font:12px/1.6 GeistMono;letter-spacing:.12em;text-transform:uppercase;color:#8C919A">Scored in public · misses first<br/><span style="color:${SODIUM}">oojae.github.io/foresight</span></div>
     ${grain}
   </div>`,
);
shoot(
  "apple-touch-icon",
  180,
  180,
  `<div style="width:180px;height:180px;display:grid;place-items:center;background:${NIGHT}">${irisSvg(TIER_OPENNESS.calibrated, { size: 150 })}</div>`,
);
shoot(
  "favicon-32",
  32,
  32,
  `<div style="width:32px;height:32px;background:${NIGHT}">${irisSvg(TIER_OPENNESS.calibrated, { size: 32 })}</div>`,
);
shoot(
  "foresight-lockup",
  1600,
  440,
  `<div style="width:1600px;height:440px;display:flex;align-items:center;gap:56px;padding:0 110px;box-sizing:border-box;background:${NIGHT}">
     ${irisSvg(TIER_OPENNESS.calibrated, { size: 260 })}
     <span style="font:italic 400 190px/1 Bodoni;letter-spacing:-.025em;color:${BONE}">Foresight</span>
   </div>`,
);
shoot(
  "foresight-states",
  1500,
  560,
  `<div style="position:relative;width:1500px;height:560px;display:flex;justify-content:space-around;align-items:center;background:${NIGHT}">
     ${(["closed", "calibrated", "earned"] as const)
       .map(
         (k) =>
           `<figure style="margin:0;text-align:center">${irisSvg(TIER_OPENNESS[k], { size: 320 })}<figcaption style="margin-top:28px;font:13px GeistMono;letter-spacing:.14em;text-transform:uppercase;color:${k === "calibrated" ? SODIUM : "#8C919A"}">${k}</figcaption></figure>`,
       )
       .join("")}
     ${grain}
   </div>`,
);

// 3. the site's copy
for (const f of readdirSync(OUT)) {
  if (f.endsWith(".svg") || f.endsWith(".png")) copyFileSync(join(OUT, f), join(PUB, f));
}
console.log(`brand kit: ${readdirSync(OUT).filter((f) => /\.(svg|png)$/.test(f)).join(", ")}`);
