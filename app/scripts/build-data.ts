// Builds src/generated/site-data.json from the repository's committed files (read-only), before `vite build`.
//
// Reads, relative to the repo root (one folder above app/):
//   reports/deployments/{mainnet-reactive,mainnet-base,mini-base,mini-lasna,spike-s02,spike-o2}.json   addresses (each
//                                     optional)
//   reports/s02-loops.json            the committed S0.2 loop snapshot (ops/loops.ts --json), optional
//   reports/mini-onchain.json         the Mini's run on chain (ops/mini_loops.ts), optional
//   research/v12/declare_record.json  the DECLARE hashes
//   docs/PREREG.v1.2.draft.md / reports/prereg/v1.2.sha256   the PREREG status (draft hash; frozen hash after F1)
//   reports/warmstart/hashes.json     the warm-start hashes (an in-sample Foundry replay of the tuning set)
//   reports/demo/demo.json            the hero chart's series (written by `make demo` after the PREREG freeze), optional
//   README.md                         the "What we found" section (the result table), rendered as is
//   deploy/mainnet.json, deploy/mini.json   the public RPC endpoints
//   app/src/content/*.md              the site's prose, split into sections by `<!-- @section name -->` lines
//
// Nothing is fetched from the network and nothing outside app/src/generated/ is written.
//
// Usage: node scripts/build-data.ts [--repo DIR] [--out FILE]
// Environment: FORESIGHT_REPO_URL (e.g. https://github.com/<owner>/<repo>/blob/dev): repo paths in the prose become
// links to it; without it they render as plain paths. SOURCE_DATE_EPOCH fixes builtAt.

import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

import { Marked, type Tokens } from "marked";

import type {
  ChainInfo,
  ChainKey,
  DeclareEntry,
  DemoState,
  FrMainDeployment,
  HeroSeries,
  MiniBase,
  MiniLasna,
  MiniRun,
  MiniRunLeg,
  MiniWindow,
  PreregStatus,
  ReadmeResults,
  S02Snapshot,
  SiteData,
  SnapLoop,
  SpikeO2,
  SpikeS02,
  Warmstart,
} from "../src/lib/site-data.ts";

export const APP_DIR = resolve(dirname(fileURLToPath(import.meta.url)), "..");
export const REPO_DIR = resolve(APP_DIR, "..");
export const OUT_FILE = join(APP_DIR, "src/generated/site-data.json");

export const FILES = {
  mainReactive: "reports/deployments/mainnet-reactive.json",
  mainBase: "reports/deployments/mainnet-base.json",
  miniBase: "reports/deployments/mini-base.json",
  miniLasna: "reports/deployments/mini-lasna.json",
  spike: "reports/deployments/spike-s02.json",
  o2: "reports/deployments/spike-o2.json",
  s02: "reports/s02-loops.json",
  miniOnchain: "reports/mini-onchain.json",
  declare: "research/v12/declare_record.json",
  preregDraft: "docs/PREREG.v1.2.draft.md",
  preregFrozen: "reports/prereg/v1.2.sha256",
  warmstart: "reports/warmstart/hashes.json",
  demo: "reports/demo/demo.json",
  readme: "README.md",
  deployMainnet: "deploy/mainnet.json",
  deployMini: "deploy/mini.json",
} as const;

const ZERO = "0x0000000000000000000000000000000000000000";
const ADDR = /^0x[0-9a-fA-F]{40}$/;

type Hex20 = `0x${string}`;

/** Reads a repo-relative file as text, or null when it does not exist. Tests pass an in-memory one. */
export type Reader = (rel: string) => string | null;

export function fsReader(repo: string): Reader {
  return (rel) => {
    const p = join(repo, rel);
    return existsSync(p) ? readFileSync(p, "utf8") : null;
  };
}

function readText(read: Reader, rel: string): string | null {
  return read(rel);
}

function readJson(read: Reader, rel: string): unknown {
  const t = readText(read, rel);
  if (t === null) return null;
  try {
    return JSON.parse(t);
  } catch (e) {
    throw new Error(`${rel}: not valid JSON (${(e as Error).message})`);
  }
}

function obj(v: unknown): Record<string, unknown> | null {
  return v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;
}

/** A non-zero address, or null. */
export function addr(v: unknown): Hex20 | null {
  return typeof v === "string" && ADDR.test(v) && v.toLowerCase() !== ZERO ? (v as Hex20) : null;
}

function num(v: unknown): number | null {
  if (typeof v === "number" && Number.isFinite(v)) return v;
  if (typeof v === "string" && /^\d+$/.test(v)) return Number(v);
  return null;
}

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                                     Markdown                                                       */
/* ------------------------------------------------------------------------------------------------------------------ */

/** Placeholder the pages replace with their relative path to the site root ("./" or "../"). */
export const BASE_TOKEN = "@@BASE@@";

/**
 * Markdown to HTML. Links: `site:live/` points at another page of this site; http(s) and `#` links stay; any other
 * relative link is a repo path, linked under `repoUrl` when given and otherwise shown as the path in code. Tables are
 * wrapped in a focusable horizontal scroller so a wide table never widens the page.
 */
function markedFor(repoUrl: string | null): Marked {
  return new Marked({
    gfm: true,
    walkTokens(token) {
      if (token.type !== "link") return;
      const link = token as Tokens.Link;
      const href = link.href;
      if (href.startsWith("site:")) link.href = BASE_TOKEN + href.slice("site:".length);
      else if (/^(?:https?:|mailto:|#)/.test(href)) return;
      else link.href = `repo:${href.replace(/^\.\//, "")}`;
    },
    renderer: {
      link(token) {
        if (!token.href.startsWith("repo:")) return false;
        const path = token.href.slice("repo:".length);
        const inner = this.parser.parseInline(token.tokens);
        if (repoUrl) return `<a href="${escapeAttr(`${repoUrl.replace(/\/$/, "")}/${path}`)}">${inner}</a>`;
        return `<span class="repo-ref" title="${escapeAttr(`in the repository: ${path}`)}">${inner}</span>`;
      },
    },
    hooks: {
      postprocess(html) {
        return html
          .replace(/<table>/g, '<div class="table-scroll" tabindex="0"><table>')
          .replace(/<\/table>/g, "</table></div>");
      },
    },
  });
}

export function renderMarkdown(md: string, repoUrl: string | null): string {
  return markedFor(repoUrl).parse(md, { async: false });
}

/** One line of inline Markdown (a table cell) to HTML. */
export function renderInline(md: string, repoUrl: string | null): string {
  return markedFor(repoUrl).parseInline(md, { async: false });
}

function escapeAttr(s: string): string {
  return s.replace(/&/g, "&amp;").replace(/"/g, "&quot;").replace(/</g, "&lt;");
}

const SECTION = /^<!--\s*@section\s+([\w-]+)\s*-->\s*$/;

/** Splits a content file into named sections at `<!-- @section name -->` lines (text before the first is dropped). */
export function splitSections(md: string): Record<string, string> {
  const out: Record<string, string> = {};
  let name: string | null = null;
  let buf: string[] = [];
  const flush = () => {
    if (name !== null) {
      if (name in out) throw new Error(`section "${name}" appears twice`);
      out[name] = buf.join("\n").trim();
    }
  };
  for (const line of md.split(/\r?\n/)) {
    const m = SECTION.exec(line.trim());
    if (m) {
      flush();
      name = m[1];
      buf = [];
    } else buf.push(line);
  }
  flush();
  return out;
}

/** Every src/content/*.md file, split and rendered: page name (file stem) -> section -> HTML. */
export function loadContent(contentDir: string, repoUrl: string | null): Record<string, Record<string, string>> {
  const out: Record<string, Record<string, string>> = {};
  for (const f of readdirSync(contentDir).filter((n) => n.endsWith(".md")).sort()) {
    const sections = splitSections(readFileSync(join(contentDir, f), "utf8"));
    const page: Record<string, string> = {};
    for (const [k, md] of Object.entries(sections)) page[k] = renderMarkdown(md, repoUrl);
    out[f.replace(/\.md$/, "")] = page;
  }
  return out;
}

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                                 README result table                                                */
/* ------------------------------------------------------------------------------------------------------------------ */

const RESULTS_HEADING = /^##\s+(What we found\b.*)$/;

/**
 * The label of a result row that is not float twin: the fixed-point row, whose study cell carries spec §11's canonical
 * "chain-semantics recomputation" labels (a Python recomputation of the chain's arithmetic). It shows this study label
 * instead of the heading's Twin.
 */
export const RECOMPUTATION_LABEL = "S0.1e, chain-semantics recomputation";

/** A row's label: RECOMPUTATION_LABEL for a row that names the chain-semantics recomputation, else the heading's. */
export function rowLabel(cells: string[], label: string): string {
  return cells.some((c) => /chain-semantics recomputation/i.test(c)) ? RECOMPUTATION_LABEL : label;
}

/** Splits one Markdown table row into its cells (`\|` is a literal pipe inside a cell). */
export function tableCells(row: string): string[] {
  const t = row.trim().replace(/^\|/, "").replace(/\|$/, "");
  const cells: string[] = [];
  let cur = "";
  for (let i = 0; i < t.length; i++) {
    if (t[i] === "\\" && t[i + 1] === "|") {
      cur += "|";
      i++;
    } else if (t[i] === "|") {
      cells.push(cur.trim());
      cur = "";
    } else cur += t[i];
  }
  cells.push(cur.trim());
  return cells;
}

export interface ReadmeResultsParts {
  heading: string;
  label: string;
  /** Markdown before and after the table. */
  before: string;
  after: string;
  header: string[];
  /** Body rows, cells as Markdown, the label cell first. */
  rows: string[][];
}

/**
 * The README's "What we found (…)" section, from its heading to the next heading (or the top-section end): the
 * paragraph just before its first table, the text after it and the table's cells, with a Label column in front (every row carries the label named in the
 * heading's parentheses, except the fixed-point row, which carries its study label: `rowLabel`).
 */
export function extractReadmeResults(readme: string): ReadmeResultsParts | null {
  const lines = readme.split(/\r?\n/);
  const start = lines.findIndex((l) => RESULTS_HEADING.test(l));
  if (start < 0) return null;
  const heading = RESULTS_HEADING.exec(lines[start])![1].trim();
  const label = /\(([^)]+)\)\s*$/.exec(heading)?.[1]?.trim();
  if (!label) return null;
  let end = lines.length;
  for (let i = start + 1; i < lines.length; i++) {
    if (/^##?\s/.test(lines[i]) || lines[i].trim() === "<!-- claims-lint:top-end -->") {
      end = i;
      break;
    }
  }
  const body = lines.slice(start + 1, end);
  const tStart = body.findIndex((l) => /^\s*\|/.test(l));
  if (tStart < 0) return null;
  let tEnd = tStart;
  while (tEnd < body.length && /^\s*\|/.test(body[tEnd])) tEnd++;
  if (tEnd - tStart < 3) return null;
  const header = ["Label", ...tableCells(body[tStart])];
  const rows = body.slice(tStart + 2, tEnd).map((r) => {
    const cells = tableCells(r);
    return [rowLabel(cells, label), ...cells];
  });
  // Only the paragraph that introduces the table: the README's detail bullets above it stay in the README.
  const intro = body.slice(0, tStart).join("\n").trim().split(/\n\s*\n/);
  return {
    heading,
    label,
    before: (intro[intro.length - 1] ?? "").trim(),
    after: body.slice(tEnd).join("\n").trim(),
    header,
    rows,
  };
}

/** The cell separator of ReadmeResults.rows: the README's own " | ", so a row reads as it does in the README. */
export const CELL_SEP = " | ";

/** Renders the parts: text as HTML, each row as its cells' inline HTML joined by CELL_SEP. */
export function renderReadmeResults(parts: ReadmeResultsParts, repoUrl: string | null): ReadmeResults {
  const rows = parts.rows.map((cells, i) => {
    const html = cells.map((c) => renderInline(c, repoUrl));
    if (html.some((c) => c.includes(CELL_SEP))) throw new Error(`README result row ${i + 1}: a cell holds "${CELL_SEP}"`);
    return html.join(CELL_SEP);
  });
  return {
    heading: parts.heading,
    label: parts.label,
    before: parts.before ? renderMarkdown(parts.before, repoUrl) : "",
    header: parts.header.map((c) => renderInline(c, repoUrl)),
    rows,
    after: parts.after ? renderMarkdown(parts.after, repoUrl) : "",
  };
}

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                                    Deployments                                                     */
/* ------------------------------------------------------------------------------------------------------------------ */

export function loadChains(read: Reader): Record<ChainKey, ChainInfo> {
  const main = obj(readJson(read, FILES.deployMainnet));
  const mini = obj(readJson(read, FILES.deployMini));
  const reactiveRpc = (obj(main?.reactive)?.rpc as string | undefined) ?? "https://mainnet-rpc.rnk.dev";
  const lasnaRpc = (obj(mini?.lasna)?.rpc as string | undefined) ?? "https://lasna-rpc.rnk.dev";
  return {
    // Range caps measured on 2026-12-03 (the RPC's own error names them): rnk.dev 30,000 blocks, publicnode 50,000.
    reactive: { key: "reactive", id: 1597, name: "Reactive mainnet", rpc: reactiveRpc, explorer: "https://reactscan.net", logRange: 30_000, token: "REACT" },
    lasna: { key: "lasna", id: 5318007, name: "Lasna (Reactive testnet)", rpc: lasnaRpc, explorer: "https://lasna.reactscan.net", logRange: 30_000, token: "lREACT" },
    base: { key: "base", id: 8453, name: "Base", rpc: null, explorer: "https://basescan.org", logRange: 0, token: "ETH" },
    baseSepolia: {
      key: "baseSepolia",
      id: 84532,
      name: "Base Sepolia",
      rpc: "https://base-sepolia-rpc.publicnode.com",
      explorer: "https://sepolia.basescan.org",
      logRange: 50_000,
      token: "ETH",
    },
  };
}

export function loadFrMain(read: Reader): FrMainDeployment | null {
  const r = obj(readJson(read, FILES.mainReactive));
  const address = addr(r?.frMain);
  if (!address) return null;
  const b = obj(readJson(read, FILES.mainBase));
  return {
    address,
    deployBlock: num(r?.deployBlock),
    lockBlock: num(r?.lockBlock),
    store: addr(b?.store),
    file: FILES.mainReactive,
  };
}

export function loadMiniWindow(read: Reader): MiniWindow | null {
  const w = obj(obj(obj(readJson(read, FILES.deployMini))?.tape)?.window);
  const fromTick = num(w?.fromTick);
  const toTick = num(w?.toTick);
  return fromTick !== null && toTick !== null && toTick >= fromTick ? { fromTick, toTick } : null;
}

/** FR-LAB's longest forecast validity in the Mini, in seconds (deploy/mini.json `.fr.maxTtl`). */
export function loadMiniMaxTtl(read: Reader): number | null {
  const t = num(obj(obj(readJson(read, FILES.deployMini))?.fr)?.maxTtl);
  return t !== null && t > 0 ? t : null;
}

export function loadMini(read: Reader): SiteData["mini"] {
  const b = obj(readJson(read, FILES.miniBase));
  let base: MiniBase | null = null;
  if (b) {
    const vaults = Array.isArray(b.vaults) ? b.vaults : [];
    const vaultA = addr(vaults[0]);
    const vaultB = addr(vaults[2]);
    const allocA = addr(b.allocAC);
    const allocB = addr(b.allocB);
    if (vaultA && vaultB && allocA && allocB) {
      base = {
        file: FILES.miniBase,
        vaultA,
        vaultB,
        allocA,
        allocB,
        store: addr(b.store) ?? (ZERO as Hex20),
        strategy: addr(b.strategy) ?? (ZERO as Hex20),
        equalize: addr(b.equalize) ?? (ZERO as Hex20),
        driver: addr(b.driver) ?? (ZERO as Hex20),
      };
    }
  }
  const l = obj(readJson(read, FILES.miniLasna));
  const frLab = addr(l?.frLab);
  const lasna: MiniLasna | null = frLab
    ? { file: FILES.miniLasna, frLab, rrA: addr(l?.rrAC), rrB: addr(l?.rrB), registry: addr(l?.registry) }
    : null;
  const runRaw = readJson(read, FILES.miniOnchain);
  return { base, lasna, window: loadMiniWindow(read), maxTtl: loadMiniMaxTtl(read), run: runRaw === null ? null : parseMiniRun(runRaw) };
}

const CHAIN_IDS = new Set([5318007, 84532]);

/**
 * reports/mini-onchain.json (ops/mini_loops.ts), checked field by field: a malformed record is an error, not a silent
 * gap, and nothing is filled in. Only the fields the live page shows are kept.
 */
export function parseMiniRun(json: unknown, file: string = FILES.miniOnchain): MiniRun {
  const j = obj(json);
  const bad = (what: string): never => {
    throw new Error(`${file}: bad or missing ${what}`);
  };
  if (!j) return bad("record");
  const tx = (v: unknown, what: string): Hex20 => (typeof v === "string" && TX.test(v) ? (v as Hex20) : bad(what));
  const n = (v: unknown, what: string): number => num(v) ?? bad(what);
  const str = (v: unknown, what: string): string => (typeof v === "string" && v.length > 0 ? v : bad(what));
  const bool = (v: unknown, what: string): boolean => (typeof v === "boolean" ? v : bad(what));
  const leg = (v: unknown, what: string): MiniRunLeg => {
    const o = obj(v) ?? bad(what);
    const chainId = n(o.chainId, `${what} chainId`);
    if (!CHAIN_IDS.has(chainId)) bad(`${what} chainId`);
    return {
      role: str(o.role, `${what} role`),
      chainId,
      tx: tx(o.tx, `${what} tx`),
      block: n(o.block, `${what} block`),
      utc: str(o.utc, `${what} utc`),
      events: Array.isArray(o.events) ? o.events.map(String) : [],
    };
  };
  const lock = obj(j.lock) ?? bad("lock");
  const trace = obj(j.trace) ?? bad("trace");
  const foundry = obj(trace.foundry) ?? bad("trace.foundry");
  const first = obj(foundry.firstDifference);
  const summary = obj(j.summary) ?? bad("summary");
  const tape = obj(j.tape) ?? bad("tape");
  const opened = obj(tape.opened) ?? bad("tape.opened");
  const closed = obj(tape.closed) ?? bad("tape.closed");
  const attested = obj(tape.attested) ?? bad("tape.attested");
  const gates = Array.isArray(j.gate) ? j.gate : bad("gate");
  const g = gates.length ? (obj(gates[0]) ?? bad("gate[0]")) : null;
  const skips = Array.isArray(j.pokeSkips) ? j.pokeSkips : bad("pokeSkips");
  const loops = Array.isArray(j.rebalanceLoops) ? j.rebalanceLoops : bad("rebalanceLoops");
  const showcase = Array.isArray(j.showcase) ? j.showcase : bad("showcase");
  return {
    file,
    recordLabel: str(j.label, "label"),
    lock: { block: n(lock.block, "lock.block"), utc: str(lock.utc, "lock.utc"), tx: tx(lock.tx, "lock.tx") },
    trace: {
      events: n(trace.events, "trace.events"),
      hash: str(trace.traceHash, "trace.traceHash"),
      foundryEvents: n(foundry.events, "trace.foundry.events"),
      foundryHash: str(foundry.traceHash, "trace.foundry.traceHash"),
      equal: bool(foundry.equal, "trace.foundry.equal"),
      firstDifference: first ? num(first.index) : null,
    },
    summary: {
      publishLoops: n(summary.publishLoops, "summary.publishLoops"),
      publishVerified: n(summary.publishLoopsVerified, "summary.publishLoopsVerified"),
      rebalanceLoops: n(summary.rebalanceLoops, "summary.rebalanceLoops"),
      rebalanceVerified: n(summary.rebalanceLoopsVerified, "summary.rebalanceLoopsVerified"),
      reactions: n(summary.lasnaReactionTxs, "summary.lasnaReactionTxs"),
    },
    tape: {
      opened: str(opened.utc, "tape.opened.utc"),
      closed: str(closed.utc, "tape.closed.utc"),
      openTx: tx(opened.tx, "tape.opened.tx"),
      closeTx: tx(closed.tx, "tape.closed.tx"),
      ticks: n(closed.ticks, "tape.closed.ticks"),
      frames: n(closed.frames, "tape.closed.frames"),
      hashMatches: bool(closed.hashMatches, "tape.closed.hashMatches"),
      scheduleMatches: bool(attested.scheduleMatches, "tape.attested.scheduleMatches"),
    },
    gate: g
      ? {
          from: str(g.from, "gate.from"),
          to: str(g.to, "gate.to"),
          block: n(g.block, "gate.block"),
          utc: str(g.utc, "gate.utc"),
          tx: tx(g.tx, "gate.tx"),
          coverage: typeof g.coverage === "number" ? g.coverage : bad("gate.coverage"),
        }
      : null,
    pokeSkips: skips.map((raw, i) => {
      const k = obj(raw) ?? bad(`pokeSkips[${i}]`);
      const rr = obj(k.rrB) ?? bad(`pokeSkips[${i}].rrB`);
      const last = obj(k.lastRun) ?? bad(`pokeSkips[${i}].lastRun`);
      return {
        epoch: n(k.epoch, `pokeSkips[${i}].epoch`),
        reason: str(k.reasonName, `pokeSkips[${i}].reasonName`),
        block: n(k.block, `pokeSkips[${i}].block`),
        tx: tx(k.tx, `pokeSkips[${i}].tx`),
        minGapBlocks: n(rr.minGapBlocks, `pokeSkips[${i}].rrB.minGapBlocks`),
        blocksShort: n(rr.blocksShort, `pokeSkips[${i}].rrB.blocksShort`),
        lastRunRequest: str(last.requestId, `pokeSkips[${i}].lastRun.requestId`),
        lastRunTrigger: str(last.trigger, `pokeSkips[${i}].lastRun.trigger`),
        lastRunStatus: str(last.status, `pokeSkips[${i}].lastRun.status`),
      };
    }),
    runsB: loops
      .map((raw, i) => obj(raw) ?? bad(`rebalanceLoops[${i}]`))
      .filter((r) => r.arm === "B")
      .map((r, i) => {
        const req = obj(r.request) ?? bad(`vault B run ${i} request`);
        const cb = obj(r.callback) ?? bad(`vault B run ${i} callback`);
        return {
          requestId: str(r.requestId, `vault B run ${i} requestId`),
          trigger: str(r.trigger, `vault B run ${i} trigger`),
          status: str(cb.statusName, `vault B run ${i} status`),
          movedTokens: str(cb.movedTokens, `vault B run ${i} movedTokens`),
          requestTx: tx(req.tx, `vault B run ${i} request tx`),
          requestBlock: n(req.block, `vault B run ${i} request block`),
          callbackTx: tx(cb.tx, `vault B run ${i} callback tx`),
          observed: obj(r.observed) !== null,
        };
      }),
    showcase: showcase.map((raw, i) => {
      const l = obj(raw) ?? bad(`showcase[${i}]`);
      const kind = l.kind === "publish" || l.kind === "rebalance" ? l.kind : bad(`showcase[${i}].kind`);
      const legs = Array.isArray(l.legs) && l.legs.length >= 4 ? l.legs : bad(`showcase[${i}].legs`);
      return { label: str(l.label, `showcase[${i}].label`), kind, legs: legs.map((x, k) => leg(x, `showcase[${i}].legs[${k}]`)) };
    }),
  };
}

export function loadSpike(read: Reader, miniBase: MiniBase | null): SpikeS02 | null {
  const s = obj(readJson(read, FILES.spike));
  const ping = addr(s?.ping);
  const poker = addr(s?.poker);
  const rr = addr(s?.rr);
  if (!ping || !poker || !rr || !miniBase) return null;
  return { file: FILES.spike, ping, poker, rr, allocator: miniBase.allocB };
}

/** O2's probe (reports/deployments/spike-o2.json): run on Lasna and stopped, shown as a static on-chain check. */
export function loadO2(read: Reader): SpikeO2 | null {
  const probe = addr(obj(readJson(read, FILES.o2))?.probe);
  return probe ? { file: FILES.o2, probe } : null;
}

const TX = /^0x[0-9a-fA-F]{64}$/;
const DEC = /^\d+$/;

/** reports/s02-loops.json, checked field by field (a malformed snapshot is an error, not a silent gap). */
export function parseSnapshot(json: unknown, file: string = FILES.s02): S02Snapshot {
  const j = obj(json);
  if (!j || !Array.isArray(j.loops)) throw new Error(`${file}: no loops array`);
  const leg = (v: unknown, what: string): { tx: Hex20; block: string } | undefined => {
    if (v === undefined) return undefined;
    const o = obj(v);
    if (!o || typeof o.tx !== "string" || !TX.test(o.tx) || typeof o.block !== "string" || !DEC.test(o.block)) {
      throw new Error(`${file}: bad ${what} leg`);
    }
    return { tx: o.tx as Hex20, block: o.block };
  };
  const loops: SnapLoop[] = j.loops.map((raw, i) => {
    const l = obj(raw);
    if (!l || typeof l.n !== "string" || typeof l.outcome !== "string" || typeof l.pass !== "boolean") {
      throw new Error(`${file}: loop ${i} lacks n, outcome or pass`);
    }
    const out: SnapLoop = { n: l.n, outcome: l.outcome, pass: l.pass };
    out.ping = leg(l.ping, "ping");
    out.poke = leg(l.poke, "poke");
    const skip = leg(l.skip, "skip");
    if (skip) out.skip = { ...skip, reason: Number(obj(l.skip)!.reason) };
    if (typeof l.requestId === "string") out.requestId = l.requestId;
    const processed = leg(l.processed, "processed");
    if (processed) {
      const p = obj(l.processed)!;
      out.processed = { ...processed, status: Number(p.status), moved: String(p.moved ?? "0") };
    }
    const ack = leg(l.ack, "ack");
    if (ack) out.ack = { ...ack, status: Number(obj(l.ack)!.status) };
    if (typeof l.baseBlocks === "string") out.baseBlocks = l.baseBlocks;
    if (typeof l.baseSeconds === "number") out.baseSeconds = l.baseSeconds;
    return out;
  });
  return {
    file,
    allocator: String(j.allocator ?? ""),
    rrDeployBlock: String(j.rrDeployBlock ?? ""),
    baseHead: String(j.baseHead ?? ""),
    lasnaHead: String(j.lasnaHead ?? ""),
    passMark: typeof j.passMark === "number" && Number.isInteger(j.passMark) && j.passMark > 0 ? j.passMark : null,
    verdict: typeof j.verdict === "string" ? j.verdict : null,
    loops,
  };
}

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                               DECLARE, PREREG, warm start                                          */
/* ------------------------------------------------------------------------------------------------------------------ */

export function loadDeclare(read: Reader): DeclareEntry[] {
  const j = obj(readJson(read, FILES.declare));
  const list = Array.isArray(j?.declarations) ? j!.declarations : [];
  return list.map((raw, i) => {
    const d = obj(raw);
    if (!d || typeof d.file !== "string" || typeof d.sha256 !== "string" || !/^[0-9a-f]{64}$/.test(d.sha256)) {
      throw new Error(`${FILES.declare}: declaration ${i} lacks file or sha256`);
    }
    const note = String(d.note ?? "");
    return { file: d.file, sha256: d.sha256, createdUtc: String(d.created_utc ?? ""), note, postHoc: /POST HOC/i.test(note) };
  });
}

export function sha256Text(read: Reader, rel: string): string | null {
  const t = read(rel);
  return t === null ? null : createHash("sha256").update(Buffer.from(t, "utf8")).digest("hex");
}

export function loadPrereg(read: Reader): PreregStatus {
  const draftSha256 = sha256Text(read, FILES.preregDraft);
  const frozen = readText(read, FILES.preregFrozen);
  const frozenSha256 = frozen ? (/\b([0-9a-f]{64})\b/.exec(frozen)?.[1] ?? null) : null;
  return {
    draftFile: draftSha256 ? FILES.preregDraft : null,
    draftSha256,
    frozenFile: frozenSha256 ? FILES.preregFrozen : null,
    frozenSha256,
  };
}

export function loadWarmstart(read: Reader): Warmstart | null {
  const j = obj(readJson(read, FILES.warmstart));
  if (!j) return null;
  const names: [string, string][] = [
    ["frLab", "FR-LAB"],
    ["frBase", "FR-BASE"],
    ["frE", "FR-E"],
  ];
  const instances = names.flatMap(([k, name]) => {
    const o = obj(j[k]);
    if (!o) return [];
    return [
      {
        name,
        stateHash: String(o.stateHash),
        modelHash: String(o.modelHash),
        weightsHash: String(o.weightsHash),
        hasBoard: o.hasBoard === true,
        freezeBias: o.freezeBias === true,
      },
    ];
  });
  return {
    file: FILES.warmstart,
    instances,
    modelParamsHash: String(j.modelParamsHash ?? ""),
    tierParamsHash: String(j.tierParamsHash ?? ""),
    seed: String(j.seed ?? ""),
    tapeHash: String(j.tapeHash ?? ""),
    tapeId: String(j.tapeId ?? ""),
    ticks: num(j.ticks) ?? 0,
    tape: String(j.tape ?? ""),
  };
}

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                                   The hero series                                                  */
/* ------------------------------------------------------------------------------------------------------------------ */

const finite = (v: unknown): v is number => typeof v === "number" && Number.isFinite(v);

/**
 * reports/demo/demo.json's `hero` object, validated. Returns the series, or null with the reasons. Nothing is filled
 * in or interpolated: a series that does not match the schema is not drawn.
 */
export function parseHero(json: unknown): { hero: HeroSeries | null; problems: string[] } {
  const problems: string[] = [];
  const h = obj(obj(json)?.hero);
  if (!h) return { hero: null, problems: ["no `hero` object in demo.json"] };
  const t = Array.isArray(h.t) ? h.t : null;
  if (!t || t.length < 2 || !t.every(finite)) problems.push("`hero.t` must be at least two unix times");
  else if (t.some((x, i) => i > 0 && x <= t[i - 1])) problems.push("`hero.t` must increase");
  const n = t?.length ?? 0;
  const fractions = (k: string): number[] => {
    const a = h[k];
    if (!Array.isArray(a) || a.length !== n || !a.every((x) => finite(x) && x >= 0 && x <= 1.0000001)) {
      problems.push(`\`hero.${k}\` must hold ${n} fractions in [0, 1]`);
      return [];
    }
    return a as number[];
  };
  const bps = (k: string): (number | null)[] => {
    const a = h[k];
    if (!Array.isArray(a) || a.length !== n || !a.every((x) => x === null || finite(x))) {
      problems.push(`\`hero.${k}\` must hold ${n} numbers (bp) or nulls`);
      return [];
    }
    return a as (number | null)[];
  };
  const uPeak = fractions("uPeak");
  const q90 = fractions("q90");
  const netBp = bps("netBp");
  const ensMinusRuleBp = bps("ensMinusRuleBp");
  const venue = h.venue === "Foundry" || h.venue === "On-chain replay" ? h.venue : null;
  if (!venue) problems.push('`hero.venue` must be "Foundry" or "On-chain replay"');
  if (typeof h.label !== "string" || !h.label.trim()) problems.push("`hero.label` must name the replay");
  if (typeof h.market !== "string" || !h.market.trim()) problems.push("`hero.market` must name the market");
  const gate: [number, number][] = [];
  for (const g of Array.isArray(h.gate) ? h.gate : []) {
    if (Array.isArray(g) && g.length === 2 && finite(g[0]) && finite(g[1]) && g[1] >= g[0]) gate.push([g[0], g[1]]);
    else problems.push("every `hero.gate` entry must be [start, end] in unix seconds");
  }
  const runs: HeroSeries["runs"] = [];
  for (const r of Array.isArray(h.runs) ? h.runs : []) {
    const o = obj(r);
    if (o && finite(o.t) && (o.by === "team" || o.by === "foresight")) {
      runs.push({ t: o.t, by: o.by, ...(typeof o.tx === "string" && TX.test(o.tx) ? { tx: o.tx } : {}) });
    } else problems.push('every `hero.runs` entry needs t and by ("team" or "foresight")');
  }
  const withdrawals: HeroSeries["withdrawals"] = [];
  for (const w of Array.isArray(h.withdrawals) ? h.withdrawals : []) {
    const o = obj(w);
    if (o && finite(o.t) && finite(o.eth) && o.eth >= 0) withdrawals.push({ t: o.t, eth: o.eth });
    else problems.push("every `hero.withdrawals` entry needs t and eth");
  }
  const markers: HeroSeries["markers"] = [];
  for (const m of Array.isArray(h.markers) ? h.markers : []) {
    const o = obj(m);
    if (o && finite(o.t) && typeof o.label === "string") markers.push({ t: o.t, label: o.label });
    else problems.push("every `hero.markers` entry needs t and label");
  }
  if (problems.length) return { hero: null, problems: [...new Set(problems)] };
  return {
    hero: {
      label: h.label as string,
      venue: venue!,
      market: h.market as string,
      t: t as number[],
      uPeak,
      q90,
      netBp,
      ensMinusRuleBp,
      gate,
      runs,
      withdrawals,
      markers,
    },
    problems: [],
  };
}

export function loadDemo(read: Reader): DemoState {
  const text = readText(read, FILES.demo);
  if (text === null) return { file: FILES.demo, present: false, hero: null, problems: [] };
  let json: unknown;
  try {
    json = JSON.parse(text);
  } catch (e) {
    return { file: FILES.demo, present: true, hero: null, problems: [`not valid JSON: ${(e as Error).message}`] };
  }
  return { file: FILES.demo, present: true, ...parseHero(json) };
}

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                                        Build                                                       */
/* ------------------------------------------------------------------------------------------------------------------ */

export interface BuildOptions {
  repo?: string;
  /** Reads repo files (default: from `repo` on disk). */
  read?: Reader;
  contentDir?: string;
  repoUrl?: string | null;
  builtAt?: string;
}

export function buildSiteData(opts: BuildOptions = {}): SiteData {
  const read = opts.read ?? fsReader(opts.repo ?? REPO_DIR);
  const repoUrl = opts.repoUrl ?? null;
  const readme = readText(read, FILES.readme);
  const results = readme ? extractReadmeResults(readme) : null;
  const readmeResults: ReadmeResults | null = results ? renderReadmeResults(results, repoUrl) : null;
  const mini = loadMini(read);
  const snapRaw = readJson(read, FILES.s02);
  return {
    schema: 1,
    builtAt: opts.builtAt ?? new Date().toISOString(),
    repoUrl,
    content: loadContent(opts.contentDir ?? join(APP_DIR, "src/content"), repoUrl),
    readmeResults,
    chains: loadChains(read),
    frMain: loadFrMain(read),
    mini,
    spike: loadSpike(read, mini.base),
    s02Snapshot: snapRaw === null ? null : parseSnapshot(snapRaw),
    o2: loadO2(read),
    declare: loadDeclare(read),
    prereg: loadPrereg(read),
    warmstart: loadWarmstart(read),
    demo: loadDemo(read),
  };
}

function main(argv: string[]): void {
  const arg = (name: string) => {
    const i = argv.indexOf(`--${name}`);
    return i >= 0 ? argv[i + 1] : undefined;
  };
  const epoch = process.env.SOURCE_DATE_EPOCH;
  const data = buildSiteData({
    repo: arg("repo") ? resolve(arg("repo")!) : REPO_DIR,
    repoUrl: process.env.FORESIGHT_REPO_URL?.trim() || null,
    builtAt: epoch && /^\d+$/.test(epoch) ? new Date(Number(epoch) * 1000).toISOString() : undefined,
  });
  const out = arg("out") ? resolve(arg("out")!) : OUT_FILE;
  mkdirSync(dirname(out), { recursive: true });
  writeFileSync(out, `${JSON.stringify(data, null, 1)}\n`);
  const say = (k: string, v: unknown) => console.log(`  ${k.padEnd(14)} ${v}`);
  console.log(`build-data: wrote ${out}`);
  say("FR-MAIN", data.frMain ? data.frMain.address : "not deployed (no reports/deployments/mainnet-reactive.json)");
  say("Mini Base", data.mini.base ? "deployed" : "not deployed");
  say("Mini Lasna", data.mini.lasna ? data.mini.lasna.frLab : "not deployed (no reports/deployments/mini-lasna.json)");
  say(
    "Mini run",
    data.mini.run
      ? `${data.mini.run.tape.opened} to ${data.mini.run.tape.closed}; ${data.mini.run.summary.publishVerified} of ${data.mini.run.summary.publishLoops} publish loops verified`
      : `none recorded (${FILES.miniOnchain})`,
  );
  say("S0.2", data.spike ? `spike ${data.spike.rr}` : "no spike file");
  say("S0.2 snapshot", data.s02Snapshot ? `${data.s02Snapshot.loops.length} loops; ${data.s02Snapshot.verdict ?? "no verdict line"}` : `none (${FILES.s02})`);
  say("O2", data.o2 ? `probe ${data.o2.probe} (stopped)` : `no probe file (${FILES.o2})`);
  say("DECLARE", `${data.declare.length} hashes`);
  say("PREREG", data.prereg.frozenSha256 ? `frozen ${data.prereg.frozenSha256}` : "draft (frozen hash pending F1)");
  say("demo.json", data.demo.present ? (data.demo.hero ? "hero series found" : data.demo.problems.join("; ")) : "absent (pending make demo)");
  say("README table", data.readmeResults ? data.readmeResults.heading : "NOT FOUND");
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) main(process.argv.slice(2));
