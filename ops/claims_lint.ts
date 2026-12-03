// Claims lint: spec v1.2 section 11 ("Claims policy") applied to the judge-facing text (build plan section 2, P7·R1).
//
// Checks, over README.md, docs/video.md, docs/gate.md, docs/upstream-d9-note.md, docs/design/v1.2-pitch.md and app/**:
//
//   1. Phrases. Every quoted phrase of spec section 11 "Must not be said" fails, matched case-insensitively and across
//      line wraps, emphasis and blockquote markers. Two exceptions come from the spec itself:
//        - a match whose text holds the upper-case tier name CALIBRATED or EARNED is exempt;
//        - "probation" passes only in a sentence that gives the measured weight (item 2), and the older-configuration
//          numbers of item 14 pass only with their study label in the same block or in a heading above it.
//   2. R12. "bit-exact twin" (also "bit-exact FR twin" and the like) and "recomputed locally" fail while R12, the
//      FR-level twin of spec section 10, is open. Pass --r12-closed once P3's traces pass.
//   3. Numbers (J13). Once research/v12/prereg_numbers.json exists, every number in the README top section (up to the
//      line `<!-- claims-lint:top-end -->`), docs/video.md and the text of app/** pages must be listed in that file or
//      carry a study label (S0.1, S0.1b, S0.1c, S0.1d, S0.2, S0.3, v1, v1.1, v2, or a [C …], [FL], [S01] source tag)
//      in its block or a heading above it. Dates, clock times, hashes, addresses, inline code and code blocks are not
//      numbers. Red-team numbers ([RT2 …]) are not a label: they count only once P6 has reproduced them into the file.
//
// Lines between `<!-- claims-lint:off -->` and `<!-- claims-lint:on -->` are skipped. Each marker must stand alone on
// its line (`// claims-lint:off` and `/* claims-lint:off */` work in code under app/). A marker named in prose does
// not toggle anything; an unterminated or stray marker is itself a finding.
//
// Usage:
//   npx tsx ops/claims_lint.ts [--root DIR] [--r12-closed] [--numbers FILE] [FILE ...]
// With no FILE it lints the default targets above (missing ones are listed and skipped). Exit 0 when clean, 1 on
// findings, 2 on a usage or input error.

import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { extname, join, relative, resolve } from "node:path";

import { isMain } from "../tape/tapelib.ts";

export const TARGETS = [
  "README.md",
  "docs/video.md",
  "docs/gate.md",
  "docs/upstream-d9-note.md",
  "docs/design/v1.2-pitch.md",
] as const;
export const APP_DIR = "app";
/** Files whose numbers are checked against prereg_numbers.json (README only up to TOP_END). */
export const NUMBER_SCOPE = new Set(["README.md", "docs/video.md"]);
export const NUMBERS_FILE = "research/v12/prereg_numbers.json";
export const TOP_END = "<!-- claims-lint:top-end -->";

export interface Finding {
  file: string;
  /** 1-based. */
  line: number;
  rule: string;
  match: string;
  message: string;
}

export type Kind = "markdown" | "html" | "code";

export interface LintOptions {
  /** R12 (spec section 10) still open: "bit-exact twin" and "recomputed locally" fail. Default true. */
  r12Open?: boolean;
  /** Known numbers from prereg_numbers.json; null or undefined leaves the numbers check off. */
  numbers?: number[] | null;
  /** Whether this text is in the numbers scope. */
  checkNumbers?: boolean;
  /** Check numbers only on lines before this 1-based line (the README top section). */
  numbersBeforeLine?: number;
  kind?: Kind;
}

// ---------------------------------------------------------------------------------------------------------------
// Rules (spec v1.2 section 11, "Must not be said"; the test checks this list against the spec's quoted phrases)
// ---------------------------------------------------------------------------------------------------------------

type When = "always" | "r12-open" | "unlabelled" | "no-measured-weight";

export interface PhraseRule {
  /** Spec section 11 item number. */
  item: number;
  /** The phrase exactly as quoted in spec section 11. */
  phrase: string;
  re: RegExp;
  when: When;
}

/**
 * Between the words of a phrase: spaces, a line wrap (not a blank line, so no match spans paragraphs or a skipped
 * block), blockquote markers, emphasis and code ticks, hyphens.
 */
const SEP = String.raw`(?:[ \t>*_\x60~-]|\n(?![ \t>]*\n))+`;

function escapeRe(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/** A phrase as a global, case-insensitive pattern that survives wraps, emphasis and hyphenation ("pre-registered"). */
export function phraseRe(phrase: string): RegExp {
  const words = phrase
    .trim()
    .split(/\s+/)
    .map((w) =>
      w
        .split("-")
        .map((part) => escapeRe(part).replace(/–/g, String.raw`\s*[–-]\s*`))
        .join(String.raw`[-\s]?`),
    );
  let body = words.join(SEP);
  if (/^\w/.test(phrase)) body = String.raw`\b` + body;
  if (/\w$/.test(phrase)) body += String.raw`\b`;
  return new RegExp(body, "gi");
}

function rule(item: number, phrase: string, when: When = "always", re?: RegExp): PhraseRule {
  return { item, phrase, re: re ?? phraseRe(phrase), when };
}

export const RULES: PhraseRule[] = [
  // 1. The network or the ensemble beats a tuned rule.
  rule(1, "beats the tuned rule"),
  rule(1, "beats the rule"),
  rule(1, "outperforms"),
  // 2. The Hedge reweights, promotes or decides; the network earns weight; a fixed share; probation; a regret bound.
  rule(2, "reweights"),
  rule(2, "promotes"),
  rule(2, "decides whose forecast it is"),
  rule(2, "decides who"),
  rule(2, "earns its vote"),
  rule(2, "earns weight"),
  rule(2, "earn it back"),
  rule(2, "keeps only the weight"),
  rule(2, "fixed share"),
  rule(2, "probation", "no-measured-weight"),
  rule(2, "O(√"),
  rule(2, "Hedge regret"),
  // 5. FR-level twin wording before spec section 10 passes (R12).
  rule(5, "Bit-exact twin", "r12-open", new RegExp(String.raw`\bbit[-\s]?exact${SEP}(?:[\w.-]+${SEP}){0,2}twins?\b`, "gi")),
  rule(5, "recomputed locally", "r12-open"),
  // 6-7.
  rule(6, "Solves D9"),
  rule(7, "Independent audit"),
  // 8. Earlier warning; anticipation.
  rule(8, "Earlier warning"),
  rule(8, "anticipates"),
  rule(8, "ahead of the crunch"),
  // 9. Authority as earned; a first-open tick on its own.
  rule(9, "authority is earned"),
  rule(9, "earned authority"),
  rule(9, "earns authority"),
  rule(9, "opened at 13:45"),
  rule(9, "tick 77"),
  // 10. The AI sees supply runs.
  rule(10, "learns to see"),
  rule(10, "sees supply runs"),
  rule(10, "AI sees"),
  // 12-13.
  rule(12, "Worst case is yield drag"),
  rule(13, "Pre-registered on chain"),
  // 14. Older-configuration numbers without their study label.
  rule(14, "1.131", "unlabelled"),
  rule(14, "1.254", "unlabelled"),
  rule(14, "1.286", "unlabelled"),
  rule(14, "4–13% worse", "unlabelled"),
  rule(14, "0.704", "unlabelled"),
  rule(14, "0.870", "unlabelled"),
  rule(14, "about 30%", "unlabelled"),
  rule(14, "702 episodes, 402 clusters", "unlabelled"),
];

/**
 * Phrases spec section 11 quotes inside "Must not be said" that are wording to use, not wording to avoid: item 1's
 * label for KelpDAO-only ratios, item 4's only description of EARNED and item 6's replacement for "Solves D9".
 */
export const REQUIRED_WORDING = [
  "one day, a shock where the fast rule CP3 also wins",
  "conditionally better at some times",
  "closes the gap for a vault steered by Foresight, while it has authority; the guard is offered upstream",
];

const TIER_EXEMPT = /\b(?:CALIBRATED|EARNED)\b/; // case-sensitive on purpose

/**
 * A study label: the study or configuration a number comes from. Red-team tags ([RT2 …]) are deliberately absent:
 * their numbers count only once P6 has reproduced them into prereg_numbers.json (spec v1.2, source tags).
 */
export const STUDY_LABEL = /\bS0\.(?:1[a-e]?|2|3)(?!\w|\.\d)|\bv1(?:\.1)?(?!\w|\.\d)|\bv2(?!\w|\.\d)|\[(?:C|FL|S01)\b[^\]]*\]/;

// ---------------------------------------------------------------------------------------------------------------
// Text structure: skipped blocks, blocks, headings
// ---------------------------------------------------------------------------------------------------------------

const MARKER = /^(?:<!--|\/\/|\/\*|\{\/\*)\s*claims-lint:(off|on)\s*(?:-->|\*\/\}?)?$/;
const FENCE = /^\s*(?:>\s*)*(```|~~~)/;
const HEADING = /^\s{0,3}(#{1,6})\s+(.*)$/;
const LIST_ITEM = /^\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s/;
const TABLE_ROW = /^\s*(?:>\s*)*\|/;

export function kindOf(file: string): Kind {
  const ext = extname(file).toLowerCase();
  if (ext === ".md" || ext === ".markdown") return "markdown";
  if (ext === ".html" || ext === ".htm" || ext === ".svg") return "html";
  return "code";
}

interface Structure {
  lines: string[];
  skipped: boolean[];
  inCode: boolean[];
  blockOf: number[];
  blocks: string[];
  headingLabelled: boolean[];
  lineStart: number[];
  visible: string;
}

/** Blank every character but newlines, so offsets and line numbers survive. */
function blank(s: string): string {
  return s.replace(/[^\n]/g, " ");
}

/** Tags out (as spaces); script and style kept for the phrase check, dropped for the numbers check. */
function htmlText(text: string, dropCode: boolean): string {
  let t = text.replace(/<!--[\s\S]*?-->/g, (m) => (MARKER.test(m.trim()) ? m : blank(m)));
  if (dropCode) t = t.replace(/<(script|style)\b[\s\S]*?<\/\1\s*>/gi, blank);
  return t.replace(/<[^>\n]*>/g, blank);
}

function structure(text: string, kind: Kind, file: string, findings: Finding[]): Structure {
  const lines = text.split(/\r?\n/);
  const n = lines.length;
  const skipped = new Array<boolean>(n).fill(false);
  let offAt = -1;
  for (let i = 0; i < n; i++) {
    const m = MARKER.exec(lines[i].trim());
    if (m) {
      skipped[i] = true;
      if (m[1] === "off") {
        if (offAt >= 0) findings.push(finding(file, i, "lint-marker", lines[i].trim(), "claims-lint:off inside an off block"));
        else offAt = i;
      } else {
        if (offAt < 0) findings.push(finding(file, i, "lint-marker", lines[i].trim(), "claims-lint:on without a claims-lint:off"));
        offAt = -1;
      }
      continue;
    }
    if (offAt >= 0) skipped[i] = true;
  }
  if (offAt >= 0) {
    findings.push(finding(file, offAt, "lint-marker", lines[offAt].trim(), "claims-lint:off is never closed by claims-lint:on"));
  }

  const inCode = new Array<boolean>(n).fill(false);
  const blockOf = new Array<number>(n).fill(-1);
  const blocks: string[] = [];
  const headingLabelled = new Array<boolean>(n).fill(false);
  const headingStack: { level: number; labelled: boolean }[] = [];
  let fence: string | null = null;
  let current = -1;
  for (let i = 0; i < n; i++) {
    const line = skipped[i] ? "" : lines[i];
    const f = kind === "markdown" ? FENCE.exec(line) : null;
    if (fence !== null) {
      inCode[i] = true;
      if (f && f[1] === fence) fence = null;
    } else if (f) {
      inCode[i] = true;
      fence = f[1];
    }
    const h = kind === "markdown" && !inCode[i] ? HEADING.exec(line) : null;
    if (h) {
      const level = h[1].length;
      while (headingStack.length && headingStack[headingStack.length - 1].level >= level) headingStack.pop();
      // A document title (level 1) does not label the whole file.
      headingStack.push({ level, labelled: level >= 2 && STUDY_LABEL.test(h[2]) });
    }
    headingLabelled[i] = headingStack.some((x) => x.labelled);

    // Blocks: a paragraph, a list item (with its wrapped lines), a table row, a heading or a code line.
    if (line.trim() === "") {
      current = -1;
      continue;
    }
    const alone = h !== null || inCode[i] || TABLE_ROW.test(line);
    if (current < 0 || alone || LIST_ITEM.test(line)) {
      blocks.push(line);
      current = blocks.length - 1;
    } else {
      blocks[current] += "\n" + line;
    }
    blockOf[i] = current;
    if (alone) current = -1;
  }

  const shown = lines.map((l, i) => (skipped[i] ? "" : l));
  const visible = shown.join("\n");
  const lineStart: number[] = [];
  let off = 0;
  for (const l of shown) {
    lineStart.push(off);
    off += l.length + 1;
  }
  return { lines, skipped, inCode, blockOf, blocks, headingLabelled, lineStart, visible };
}

function lineAt(s: Structure, offset: number): number {
  let lo = 0;
  let hi = s.lineStart.length - 1;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    if (s.lineStart[mid] <= offset) lo = mid;
    else hi = mid - 1;
  }
  return lo;
}

function labelledAt(s: Structure, line: number): boolean {
  if (s.headingLabelled[line]) return true;
  const b = s.blockOf[line];
  return STUDY_LABEL.test(b >= 0 ? s.blocks[b] : s.lines[line]);
}

/** The sentence around a match: back to the previous ". ", "! ", "? " or blank line, forward to the next. */
function sentenceAt(text: string, start: number, end: number): string {
  let b = 0;
  for (const m of text.slice(0, start).matchAll(/[.!?]\s|\n\s*\n/g)) b = (m.index ?? 0) + m[0].length;
  const e = text.slice(end).search(/[.!?](?:\s|$)|\n\s*\n/);
  return text.slice(b, e < 0 ? text.length : end + e + 1);
}

/** "probation" is allowed only next to the measured weight (spec section 11 item 2). */
function givesMeasuredWeight(sentence: string): boolean {
  return /weight/i.test(sentence) && /(?<![\w.])0\.\d+/.test(sentence);
}

function finding(file: string, line0: number, rule: string, match: string, message: string): Finding {
  return { file, line: line0 + 1, rule, match: match.replace(/\s+/g, " ").trim(), message };
}

// ---------------------------------------------------------------------------------------------------------------
// Numbers
// ---------------------------------------------------------------------------------------------------------------

const NUM = /(?<![\w.§#@/\\$])[−+-]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?(?!\w|\.\d)/g;

export interface NumberToken {
  raw: string;
  value: number;
}

/** The numbers a reader sees in one line of prose: no dates, times, hashes, URLs, inline code or list markers. */
export function numberTokens(line: string): NumberToken[] {
  const t = line
    .replace(/`[^`]*`/g, " ")
    .replace(/\]\([^)]*\)/g, "]")
    .replace(/<https?:[^>]*>/g, " ")
    .replace(/https?:\/\/\S+/g, " ")
    .replace(/0x[0-9a-fA-F]+(?:…[0-9a-fA-F]*)?/g, " ")
    .replace(/\b[0-9a-fA-F]{4,}…[0-9a-fA-F]{2,}\b/g, " ")
    .replace(/\b\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2})?Z?)?/g, " ")
    .replace(/\b\d{1,2}:\d{2}(?::\d{2})?\b/g, " ")
    .replace(/(?:\bsections?|§)\s*\d+(?:\.\d+)*(?:\s*(?:,|and|–|-)\s*§?\d+(?:\.\d+)*)*/gi, " ")
    .replace(/^\s*(?:>\s*)*#{1,6}\s+(?:\d+(?:\.\d+)*\.?\s+)?/, " ")
    .replace(/^\s*(?:>\s*)*\d+[.)]\s+/, " ");
  const out: NumberToken[] = [];
  for (const m of t.matchAll(NUM)) {
    const raw = m[0];
    const value = Number(raw.replace(/,/g, "").replace("−", "-"));
    if (!Number.isFinite(value)) continue;
    if (/^\d{4}$/.test(raw) && value >= 1990 && value <= 2099) continue; // a year
    out.push({ raw, value });
  }
  return out;
}

/** A displayed number matches a known one if equal, or equal after rounding the known one to the shown decimals. */
export function isKnownNumber(tok: NumberToken, known: number[]): boolean {
  const a = Math.abs(tok.value);
  const decimals = (tok.raw.split(".")[1] ?? "").length;
  for (const k of known) {
    for (const v of [Math.abs(k), Math.abs(k) * 100, Math.abs(k) / 100]) {
      if (Math.abs(v - a) <= 1e-9 * Math.max(1, a)) return true;
      if (Number(v.toFixed(decimals)) === a) return true;
    }
  }
  return false;
}

const SOURCE_KEYS = /^(?:source|sources|path|paths|file|files|tx|txs|hash|hashes|sha256|uri|url|commit|block)$/i;

/**
 * Every number in prereg_numbers.json: numeric leaves, and numbers written in string leaves (for example "0.985
 * [0.968, 1.004]"), except under source, path, hash or transaction keys. Null when the file does not exist yet.
 */
export function loadPreregNumbers(path: string): number[] | null {
  if (!existsSync(path)) return null;
  const json: unknown = JSON.parse(readFileSync(path, "utf8"));
  const out: number[] = [];
  const walk = (v: unknown, key: string): void => {
    if (SOURCE_KEYS.test(key)) return;
    if (typeof v === "number") out.push(v);
    else if (typeof v === "string") for (const t of numberTokens(v)) out.push(t.value);
    else if (Array.isArray(v)) for (const x of v) walk(x, key);
    else if (v && typeof v === "object") for (const [k, x] of Object.entries(v)) walk(x, k);
  };
  walk(json, "");
  return out;
}

// ---------------------------------------------------------------------------------------------------------------
// Lint
// ---------------------------------------------------------------------------------------------------------------

export function lintText(text: string, file: string, opts: LintOptions = {}): Finding[] {
  const kind = opts.kind ?? kindOf(file);
  const r12Open = opts.r12Open ?? true;
  const findings: Finding[] = [];
  const s = structure(kind === "html" ? htmlText(text, false) : text, kind, file, findings);

  for (const r of RULES) {
    if (r.when === "r12-open" && !r12Open) continue;
    r.re.lastIndex = 0;
    for (const m of s.visible.matchAll(r.re)) {
      const start = m.index ?? 0;
      const line = lineAt(s, start);
      if (TIER_EXEMPT.test(m[0])) continue;
      if (r.when === "unlabelled" && labelledAt(s, line)) continue;
      if (r.when === "no-measured-weight" && givesMeasuredWeight(sentenceAt(s.visible, start, start + m[0].length))) {
        continue;
      }
      const why =
        r.when === "r12-open"
          ? "FR-level twin wording while R12 is open (spec §10); say: state computed by the identical bytecode in Foundry; brain kernels bit-exact with ReferenceBrain"
          : r.when === "unlabelled"
            ? "older-configuration number without its study label (S0.1, S0.1b, v1, v2) in its block or heading"
            : r.when === "no-measured-weight"
              ? "'probation' without the measured weight in the same sentence"
              : `spec §11 "Must not be said", item ${r.item}`;
      findings.push(finding(file, line, r.item === 5 ? "r12" : `must-not-${r.item}`, m[0], why));
    }
  }

  if (opts.numbers && opts.checkNumbers) {
    const ns = kind === "html" ? structure(htmlText(text, true), kind, file, []) : s;
    const until = Math.min(opts.numbersBeforeLine ?? Infinity, ns.lines.length + 1) - 1;
    let inComment = false;
    for (let i = 0; i < until; i++) {
      if (ns.skipped[i] || ns.inCode[i]) continue;
      let line = ns.lines[i];
      // HTML comments in Markdown, including multi-line ones.
      if (inComment) {
        const end = line.indexOf("-->");
        if (end < 0) continue;
        line = line.slice(end + 3);
        inComment = false;
      }
      line = line.replace(/<!--[\s\S]*?-->/g, " ");
      const open = line.indexOf("<!--");
      if (open >= 0) {
        line = line.slice(0, open);
        inComment = true;
      }
      const unknown = numberTokens(line).filter((t) => !isKnownNumber(t, opts.numbers!));
      if (unknown.length && !labelledAt(ns, i)) {
        for (const t of unknown) {
          findings.push(
            finding(file, i, "number", t.raw, `not in ${NUMBERS_FILE} and no study label in its block or heading (J13)`),
          );
        }
      }
    }
  }

  return findings.sort((a, b) => a.line - b.line || a.rule.localeCompare(b.rule));
}

export interface RepoResult {
  findings: Finding[];
  linted: string[];
  missing: string[];
  numbersActive: boolean;
}

function walkFiles(dir: string): string[] {
  const out: string[] = [];
  for (const name of readdirSync(dir).sort()) {
    if (name === "node_modules" || name.startsWith(".")) continue;
    const p = join(dir, name);
    if (statSync(p).isDirectory()) out.push(...walkFiles(p));
    else out.push(p);
  }
  return out;
}

const TEXT_EXT = new Set([".md", ".markdown", ".html", ".htm", ".svg", ".ts", ".tsx", ".js", ".jsx", ".mjs", ".css", ".json", ".txt"]);

/** The default targets that exist under root, plus every text file under app/. */
export function targetFiles(root: string): { files: string[]; missing: string[] } {
  const files: string[] = [];
  const missing: string[] = [];
  for (const t of TARGETS) (existsSync(join(root, t)) ? files : missing).push(t);
  const app = join(root, APP_DIR);
  if (existsSync(app) && statSync(app).isDirectory()) {
    for (const p of walkFiles(app)) if (TEXT_EXT.has(extname(p).toLowerCase())) files.push(relative(root, p));
  }
  return { files, missing };
}

export function lintFiles(root: string, files: string[], opts: { r12Open?: boolean; numbersPath?: string } = {}): RepoResult {
  const numbers = loadPreregNumbers(resolve(root, opts.numbersPath ?? NUMBERS_FILE));
  const findings: Finding[] = [];
  for (const rel of files) {
    const text = readFileSync(resolve(root, rel), "utf8");
    const norm = rel.split("\\").join("/");
    const kind = kindOf(norm);
    const inApp = norm.startsWith(`${APP_DIR}/`);
    const checkNumbers = NUMBER_SCOPE.has(norm) || (inApp && kind !== "code");
    let numbersBeforeLine: number | undefined;
    if (norm === "README.md") {
      const idx = text.split(/\r?\n/).findIndex((l) => l.trim() === TOP_END);
      if (idx < 0) {
        findings.push(finding(norm, 0, "readme-top", "", `README.md has no ${TOP_END} line closing the top section`));
      } else {
        numbersBeforeLine = idx + 1;
      }
    }
    findings.push(...lintText(text, norm, { r12Open: opts.r12Open, numbers, checkNumbers, numbersBeforeLine, kind }));
  }
  return { findings, linted: files, missing: [], numbersActive: numbers !== null };
}

export function lintRepo(root: string, opts: { r12Open?: boolean; numbersPath?: string } = {}): RepoResult {
  const { files, missing } = targetFiles(root);
  return { ...lintFiles(root, files, opts), missing };
}

export function formatFinding(f: Finding): string {
  return `${f.file}:${f.line}: [${f.rule}] "${f.match}": ${f.message}`;
}

function main(argv: string[]): number {
  let root = process.cwd();
  let r12Open = true;
  let numbersPath: string | undefined;
  const files: string[] = [];
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === "--root") root = resolve(argv[++i] ?? "");
    else if (a === "--r12-closed") r12Open = false;
    else if (a === "--numbers") numbersPath = argv[++i];
    else if (a === "-h" || a === "--help") {
      console.log("usage: npx tsx ops/claims_lint.ts [--root DIR] [--r12-closed] [--numbers FILE] [FILE ...]");
      return 0;
    } else if (a.startsWith("-")) {
      console.error(`claims-lint: unknown option ${a}`);
      return 2;
    } else files.push(a);
  }
  let res: RepoResult;
  try {
    res = files.length ? lintFiles(root, files, { r12Open, numbersPath }) : lintRepo(root, { r12Open, numbersPath });
  } catch (e) {
    console.error(`claims-lint: ${(e as Error).message}`);
    return 2;
  }
  for (const f of res.findings) console.log(formatFinding(f));
  const numbersNote = res.numbersActive
    ? `numbers checked against ${numbersPath ?? NUMBERS_FILE}`
    : `numbers check off (${numbersPath ?? NUMBERS_FILE} not written yet)`;
  console.log(
    `claims-lint: ${res.linted.length} file(s) [${res.linted.join(", ")}]` +
      (res.missing.length ? `; not present yet: ${res.missing.join(", ")}` : "") +
      `; ${numbersNote}; R12 ${r12Open ? "open" : "closed"}; ${res.findings.length} finding(s)`,
  );
  return res.findings.length ? 1 : 0;
}

if (isMain(import.meta.url)) process.exit(main(process.argv.slice(2)));
