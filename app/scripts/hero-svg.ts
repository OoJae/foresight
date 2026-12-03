// Writes reports/figures/hero.svg, the hero chart as a standalone SVG (for the README), from reports/demo/demo.json's
// `hero` series: the same drawing the home page shows (src/components/HeroChart.tsx HeroSvg), with its colours inlined
// for light and dark. Nothing is drawn without that file: before `make demo` has run (after the pre-registration
// freeze) it writes nothing and says so.
//
// Usage: node scripts/hero-svg.ts [--demo FILE] [--out FILE] [--width PX]
//   (from app/; defaults: ../reports/demo/demo.json, ../reports/figures/hero.svg, 960)

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";

import { APP_DIR, FILES, parseHero, REPO_DIR } from "./build-data.ts";

/** The chart's colour roles (src/styles.css), light then dark. */
const LIGHT =
  "--series-q90:#257de0;--series-u:#f47230;--grid:#e7ebef;--axis:#c2cad2;--gate-wash:rgba(37,125,224,0.1);--ink:#15202b;--ink-2:#4b5967;--ink-3:#6b7885;--rule-strong:#b9c3cc;--surface:#ffffff";
const DARK =
  "--series-q90:#338ced;--series-u:#e76624;--grid:#24303a;--axis:#3f4b56;--gate-wash:rgba(51,140,237,0.16);--ink:#e6ebf0;--ink-2:#a9b5c1;--ink-3:#8794a1;--rule-strong:#3b4752;--surface:#161d24";

export function standalone(svg: string, title: string): string {
  const style =
    `<style>svg{${LIGHT}}@media (prefers-color-scheme: dark){svg{${DARK}}}` +
    'text{fill:var(--ink-2);font:11px system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;font-variant-numeric:tabular-nums}' +
    ".strip-title{fill:var(--ink);font-weight:600}</style>";
  const esc = title.replace(/&/g, "&amp;").replace(/</g, "&lt;");
  return svg
    .replace(" A table of every value follows the chart.", " The series are in reports/demo/demo.json.")
    .replace(/^<svg /, '<svg xmlns="http://www.w3.org/2000/svg" ')
    .replace(/^(<svg[^>]*>)/, `$1<title>${esc}</title>${style}<rect width="100%" height="100%" fill="var(--surface)"/>`);
}

async function main(argv: string[]): Promise<number> {
  const arg = (name: string) => {
    const i = argv.indexOf(`--${name}`);
    return i >= 0 ? argv[i + 1] : undefined;
  };
  const demoPath = resolve(arg("demo") ?? join(REPO_DIR, FILES.demo));
  const outPath = resolve(arg("out") ?? join(REPO_DIR, "reports/figures/hero.svg"));
  const width = Number(arg("width") ?? 960);
  if (!existsSync(demoPath)) {
    console.log(`hero-svg: pending: ${demoPath} does not exist (make demo runs after the pre-registration freeze); nothing written`);
    return 0;
  }
  const { hero, problems } = parseHero(JSON.parse(readFileSync(demoPath, "utf8")));
  if (!hero) {
    console.error(`hero-svg: ${demoPath} holds no chart: ${problems.join("; ")}`);
    return 1;
  }
  // Load the page's own component through Vite (TSX), so the figure and the page are one drawing.
  const { createServer } = await import("vite");
  const server = await createServer({ root: APP_DIR, logLevel: "error", appType: "custom", server: { middlewareMode: true, hmr: false } });
  try {
    const { HeroSvg } = (await server.ssrLoadModule("/src/components/HeroChart.tsx")) as typeof import("../src/components/HeroChart.tsx");
    const { createElement } = await import("react");
    const { renderToStaticMarkup } = await import("react-dom/server");
    const svg = renderToStaticMarkup(createElement(HeroSvg, { hero, width, legend: true }));
    mkdirSync(dirname(outPath), { recursive: true });
    writeFileSync(outPath, `${standalone(svg, hero.label)}\n`);
    console.log(`hero-svg: wrote ${outPath} (${hero.t.length} ticks, ${hero.venue})`);
  } finally {
    await server.close();
  }
  return 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  main(process.argv.slice(2)).then((code) => process.exit(code));
}
