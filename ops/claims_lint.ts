// Claims lint: spec v1.2 section 11 ("Claims policy") applied to the judge-facing text (build plan section 2, P7).
//
// Checks, over README.md, docs/video.md, docs/gate.md, docs/upstream-d9-note.md, docs/design/v1.2-pitch.md,
// docs/PREREG.v1.2.draft.md (docs/PREREG.v1.2.md after F1; spec section 11 binds PREREG prose) and app/**:
//
//   1. Phrases. Every quoted phrase of spec section 11 "Must not be said" fails, and so does every phrase the "May be
//      said" table quotes after "Never" ("beats the bot", "never less liquid than the bot", ...). Matching is
//      case-insensitive and survives line wraps, blockquotes, emphasis (`*`, `_`), inline code, inline HTML (`<em>`,
//      `<br>`, a tag inside a word, a line holding only `<br>`), HTML comments (one line or several), Markdown links
//      and their titles, image alt text, table cell borders, HTML entities (`&nbsp;`, `&#98;`), no-break and other
//      Unicode spaces, zero-width characters, soft hyphens, dashes, full-width and combining characters (NFKD) and
//      Cyrillic or Greek look-alike letters; a banned phrase written without spaces also fails.
//      Section 11 bans each item "in any form", so the word-stem forms of items 1, 2, 5-10, 12 and 13 fail too
//      ("outperformed", "beat the tuned rule", "is beaten by the ensemble", "reweighted", "anticipated", "fixed D9",
//      "independently audited", "sees the supply runs"), unless a negation governs the verb directly: "not", "never",
//      "n't", "cannot", "no", "no longer", "neither", "nor" or "without" just before it, with at most one auxiliary or
//      "to" between ("does not beat the tuned rule", "has never been beaten", "gives no early warning" pass), or the
//      sentence asks "whether" within three words before it. "Not only", "not just", "no wonder", "without
//      exception/fail/doubt", "never fails/stops to" and "cannot deny" are not negations. The exact quoted phrases
//      never get that exemption. Spec-given exceptions:
//        - a match whose text holds the upper-case tier name CALIBRATED or EARNED is exempt;
//        - "probation" passes only in a sentence that gives the measured weight (item 2);
//        - the older-configuration numbers of item 14 pass only with an older-configuration label (S0.1, S0.1b, v1,
//          v1.1, v2 or [S01]) in their block, their table's header row or (outside tables) a heading above them.
//   2. R12. "bit-exact twin" (also "bit-identical FR twin" and the like) and "recomputed locally" fail while R12, the
//      FR-level twin of spec section 10, is open. Pass --r12-closed once P3's traces pass.
//   3. Numbers (J13). Once research/v12/prereg_numbers.json exists, every number in the README top section (up to the
//      line `<!-- claims-lint:top-end -->`), docs/video.md and the text of app/** pages must be listed in that file or
//      carry a study label (S0.1, S0.1b-e, S0.2, S0.3, v1, v1.1, v2, or a [C …], [FL], [S01] source tag). A table row
//      is labelled by its own cells or its table's header row, never by a heading; other blocks by themselves or a
//      heading above them. A label must be visible text: URLs, link targets, inline code, hex strings and product
//      names such as "morpho-vault-v2" or "Vault V2" are not labels. A number glued to its unit is still a number
//      ("12x", "50bp", "2.5pp", "10k", "4.8h", "$50"; k, M, bn and B multiply). A shown number matches a listed one
//      when it is equal (sign kept), or equal to it rounded to the shown decimals if the shown number has at least two
//      significant digits. A whole number or a percentage matches only a number written in an entry's `text` (as
//      quoted), not a raw `value`, except that ×100 is tried for a percentage or pp with three or more significant
//      digits and ×10,000 for bp; a ratio ("12x", "5×") matches only a number listed as a ratio. Dates, clock times,
//      hashes, addresses, inline code, code blocks and the "95% CI" convention are not numbers. Red-team numbers
//      ([RT2 …]) are not a label: they count only once P6 has reproduced them into the file (entries marked "not yet
//      reproduced", or sourced to an [RT2 …] tag, count only with `matches: true`). Limit: matching is by value, not
//      by unit or meaning, so "12 wei" passes because the 12-minute gap is listed, and "3 times better" passes because
//      some listed number is 3; the unit and the meaning are the writer's and the reviewer's job.
//
// Skipping: lines between `<!-- claims-lint:off -->` and `<!-- claims-lint:on -->` are skipped. In Markdown and HTML
// only that exact form counts, alone on its line, indented by at most three spaces and outside fenced code; in code
// under app/ `// claims-lint:off` and `/* claims-lint:off */` work too. A malformed marker (`<!-- claims-lint:off` with
// no `-->`, `// claims-lint:off` in Markdown, a marker indented four spaces, which renders as code), an unterminated or
// stray marker, and any off block above the README's top-end line are findings.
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
  // Spec section 11 binds PREREG prose (build plan Pass 3). After F1 the draft is renamed docs/PREREG.v1.2.md; a
  // missing target is listed and skipped, so both names are here.
  "docs/PREREG.v1.2.draft.md",
  "docs/PREREG.v1.2.md",
] as const;
/** The PREREG's two names (draft, and after F1). */
export const PREREG_TARGETS = ["docs/PREREG.v1.2.draft.md", "docs/PREREG.v1.2.md"] as const;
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

/** A number from prereg_numbers.json: as displayed there (a quoted text) or as a raw value. */
export interface KnownNumber {
  value: number;
  display: boolean;
  /** Quoted as a ratio ("5×"). */
  ratio?: boolean;
}

export interface LintOptions {
  /** R12 (spec section 10) still open: "bit-exact twin" and "recomputed locally" fail. Default true. */
  r12Open?: boolean;
  /** Known numbers from prereg_numbers.json; null or undefined leaves the numbers check off. */
  numbers?: readonly (KnownNumber | number)[] | null;
  /** Whether this text is in the numbers scope. */
  checkNumbers?: boolean;
  /** Check numbers only on lines before this 1-based line (the README top section). */
  numbersBeforeLine?: number;
  /** A claims-lint:off marker before this 1-based line is a finding (the README top section is always linted). */
  noOffBeforeLine?: number;
  kind?: Kind;
}

// ---------------------------------------------------------------------------------------------------------------
// Rules (spec v1.2 section 11; the test checks this list against the spec's quoted phrases)
// ---------------------------------------------------------------------------------------------------------------

type When = "always" | "r12-open" | "unlabelled" | "no-measured-weight";
/**
 * must-not: a quoted phrase of "Must not be said"; never: a phrase the "May be said" table quotes after "Never";
 * stem: another form of one of those (phrase = the spec phrase it extends).
 */
export type Origin = "must-not" | "never" | "stem";

export interface PhraseRule {
  /** Spec section 11 item number ("Must not be said"); 0 for the "May be said" table's Never phrases. */
  item: number;
  /** The phrase exactly as quoted in spec section 11 (for a stem: the quoted phrase it extends). */
  phrase: string;
  re: RegExp;
  when: When;
  origin: Origin;
  /** A negation or "whether"/"if" just before the match lets it pass (stems only). */
  negatable: boolean;
}

/**
 * Between two words: spaces and tabs, a line wrap (not a blank line, so no match spans paragraphs or a skipped block),
 * blockquote markers, emphasis, code ticks, a backslash line break, table cell borders, dashes and hyphens, no-break
 * and other Unicode spaces, zero-width characters and soft hyphens.
 */
const SEP_CHAR = String.raw`[ \t>*_\x60~\\|\u00a0\u00ad\u1680\u2000-\u2015\u2028\u2029\u202f\u205f\u2060\u2212\u3000\ufeff-]`;
const SEP = String.raw`(?:${SEP_CHAR}|\r?\n(?![ \t>]*\r?\n))`;
const S = `${SEP}+`; // at least one separator
const Z = `${SEP}*`; // any, including none
const L0 = String.raw`(?<![\p{L}\p{N}])`;
const L1 = String.raw`(?![\p{L}\p{N}])`;

function escapeRe(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

/** A phrase as a global, case-insensitive pattern that survives wraps, emphasis, hyphenation and missing spaces. */
export function phraseRe(phrase: string): RegExp {
  const words = phrase
    .trim()
    .split(/[\s\-–—]+/)
    .filter((w) => w.length > 0);
  let body = "";
  words.forEach((w, i) => {
    const part = escapeRe(w).replace(/\//g, String.raw`\s*/\s*`);
    if (i > 0) body += /\d$/.test(words[i - 1]) && /^\d/.test(w) ? S : Z;
    body += part;
  });
  const first = phrase.trim()[0] ?? "";
  const last = phrase.trim().slice(-1);
  if (/\.\d+$/.test(words[words.length - 1] ?? "")) body += "0*"; // 1.254 also as 1.2540
  if (/[\p{L}\p{N}]/u.test(first)) body = (/\d/.test(first) ? String.raw`(?<![\p{L}\p{N}.])` : L0) + body;
  if (/[\p{L}\p{N}]/u.test(last)) body += /\d/.test(last) ? String.raw`(?![\p{L}\p{N}]|[.,]\d)` : L1;
  return new RegExp(body, "giu");
}

/** A hand-written pattern: `~` stands for "one or more separators", `~?` for "any". */
function stemRe(src: string): RegExp {
  return new RegExp(L0 + src.replace(/~\??/g, (m) => (m === "~?" ? Z : S)) + L1, "giu");
}

function rule(item: number, phrase: string, when: When = "always"): PhraseRule {
  return { item, phrase, re: phraseRe(phrase), when, origin: "must-not", negatable: false };
}

function never(phrase: string): PhraseRule {
  return { item: 0, phrase, re: phraseRe(phrase), when: "always", origin: "never", negatable: false };
}

function stem(item: number, phrase: string, src: string, when: When = "always", negatable = true): PhraseRule {
  return { item, phrase, re: stemRe(src), when, origin: "stem", negatable };
}

export const RULES: PhraseRule[] = [
  // 1. The network or the ensemble beats a tuned rule.
  rule(1, "beats the tuned rule"),
  rule(1, "beats the rule"),
  rule(1, "outperforms"),
  stem(
    1,
    "beats the rule",
    String.raw`beat(?:s|ing|en)?~(?:(?:the|a|any|our|their|every|each|both|all)~)?(?:(?:well~?tuned|tuned|conformal|simple|best|single)~){0,3}(?:rules?|baselines?|benchmarks?)`,
  ),
  stem(1, "beats the rule", String.raw`beat(?:s|ing|en)?~(?:(?:the|a|any|our|their)~)?(?:(?:well~?tuned|tuned)~)?CP(?:[1-3g]|\*)?`),
  stem(
    1,
    "beats the rule",
    String.raw`beaten~by~(?:(?:the|our|a|an|its)~)?(?:ensemble|network|learners?|models?|AI|Foresight|forecasts?|forecasters?)`,
  ),
  stem(
    1,
    "beats the rule",
    String.raw`(?:rules?|baselines?|CP(?:[1-3g]|\*)?)~(?:is|was|are|were|gets?|got|has~been|have~been|can~be|could~be)~beaten`,
  ),
  stem(1, "outperforms", String.raw`out~?perform\w*`),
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
  stem(2, "reweights", String.raw`re~?weight(?:s|ed|ing)?`),
  stem(2, "promotes", String.raw`promot(?:e|ed|ing|ion|ions)`),
  stem(2, "selects", String.raw`(?:Hedge|ensemble)~(?:(?:then|now|always|simply|just|thus)~)?select(?:s|ed|ing)?`),
  stem(
    2,
    "selects",
    String.raw`select(?:s|ed|ing)?~(?:(?:the|a|one|which)~)?(?:(?:best|winning|right)~)?(?:learners?|experts?|forecasters?|predictors?|models?)`,
  ),
  stem(2, "decides who", String.raw`decid(?:e|es|ed|ing)~who(?:se)?`),
  stem(2, "earns weight", String.raw`earn(?:s|ed|ing|t)?~(?:(?:its|their|the|a|more|some|back)~)?(?:weights?|votes?)`),
  stem(2, "earn it back", String.raw`earn(?:s|ed|ing|t)?~(?:it|them|weight)~back`),
  // 5. FR-level twin wording before spec section 10 passes (R12).
  stem(5, "Bit-exact twin", String.raw`bit~?(?:exact|identical)~(?:[\w.]+~){0,2}twins?`, "r12-open", false),
  stem(5, "recomputed locally", String.raw`re~?comput\w*~locally`, "r12-open", false),
  // 6-7.
  rule(6, "Solves D9"),
  stem(6, "Solves D9", String.raw`(?:solv(?:e|es|ed|ing)|resolv(?:e|es|ed|ing)|fix(?:es|ed|ing)?)~(?:(?:the|a)~)?D9`),
  stem(
    6,
    "Solves D9",
    String.raw`D9(?:~(?:gap|problem|blind~spot))?(?:~?[,:])?~(?:(?:is|was|gets|got|has~been|is~now|now)~)?(?:solved|fixed|resolved)`,
  ),
  rule(7, "Independent audit"),
  stem(7, "Independent audit", String.raw`independent(?:ly)?~audit\w*`),
  // 8. Earlier warning; anticipation.
  rule(8, "Earlier warning"),
  rule(8, "anticipates"),
  rule(8, "ahead of the crunch"),
  stem(8, "Earlier warning", String.raw`earl(?:y|ier)~warnings?`),
  stem(8, "anticipates", String.raw`anticipat(?:e|ed|es|ing|ion|ory)`),
  // The verb before "ahead of" is part of the match, so "does not open ahead of crunches" reads as negated.
  stem(
    8,
    "ahead of the crunch",
    String.raw`(?:(?:open(?:s|ed|ing)?|act(?:s|ed|ing)?|fires?|fired|pokes?|poked|warns?|warned|triggers?|triggered|is|was|are|were|be|been|gets?|got|comes?|came|moves?|moved)~)?ahead~of~(?:(?:the|a|each|every)~)?(?:crunch(?:es)?|locks?|runs?|onsets?)`,
  ),
  stem(
    8,
    "ahead of the crunch",
    String.raw`(?:open(?:s|ed|ing)?|act(?:s|ed|ing)?|fires?|fired|pokes?|poked|warns?|warned|triggers?|triggered)~(?:(?:well|just|minutes|ticks|hours?|long)~)?before~(?:(?:the|a|each|every|any)~)?(?:crunch(?:es)?|locks?|onsets?)`,
  ),
  // 9. Authority as earned; a first-open tick on its own.
  rule(9, "authority is earned"),
  rule(9, "earned authority"),
  rule(9, "earns authority"),
  rule(9, "opened at 13:45"),
  rule(9, "tick 77"),
  stem(9, "earns authority", String.raw`earn(?:s|ed|ing|t)?~(?:(?:its|the|their)~)?authority`),
  stem(9, "authority is earned", String.raw`authority~(?:is|was|gets|got|has~been|must~be|can~be)~earned`),
  // 10. The AI sees supply runs.
  rule(10, "learns to see"),
  rule(10, "sees supply runs"),
  rule(10, "AI sees"),
  stem(10, "learns to see", String.raw`learn(?:s|ed|ing|t)?~to~see`),
  stem(10, "AI sees", String.raw`AI~(?:(?:is|was|can|could|will|does|did)~)?(?:see|sees|saw|seeing|seen|spots?|spotting|detects?|detecting)`),
  // A subject that sees ("it sees the supply runs"); the gerund "seeing supply runs is engineering" is not a claim.
  stem(10, "sees supply runs", String.raw`(?:sees|saw|spots|spotted|detects|detected)~(?:the|a|those|these|other~lenders['’]?)~supply~runs?`),
  // 12-13.
  rule(12, "Worst case is yield drag"),
  stem(
    12,
    "Worst case is yield drag",
    String.raw`worst~case(?:~?[:=]~?|~(?:is|was|would~be|will~be)~|~)(?:(?:only|just|merely|some|a|little|mostly)~){0,2}yield~drag`,
    "always",
    false,
  ),
  rule(13, "Pre-registered on chain"),
  stem(13, "Pre-registered on chain", String.raw`pre~?regist(?:ered|ration|ering)~on~?chain`),
  // 14. Older-configuration numbers without their study label.
  rule(14, "1.131", "unlabelled"),
  rule(14, "1.254", "unlabelled"),
  rule(14, "1.286", "unlabelled"),
  rule(14, "4–13% worse", "unlabelled"),
  rule(14, "0.704", "unlabelled"),
  rule(14, "0.870", "unlabelled"),
  rule(14, "about 30%", "unlabelled"),
  rule(14, "702 episodes, 402 clusters", "unlabelled"),
  // "May be said": the phrases quoted after "Never".
  never("the RR ignores Supply/Withdraw"),
  never("the AI sees supply runs"),
  never("beats the bot"),
  never("the forecast floors need 1.6–2.9 pp more idle for the same protection"),
  never("never less liquid than the bot"),
  never("≈ 11 bp"),
  stem(
    0,
    "the RR ignores Supply/Withdraw",
    String.raw`ignor(?:e|es|ed|ing)~(?:(?:other~lenders['’]?|the|their|its|all|Morpho)~){0,2}Supply(?:~?[/&,]~?|~(?:and|or)~)Withdraws?`,
    "always",
    false,
  ),
  stem(0, "beats the bot", String.raw`beat(?:s|ing|en)?~(?:the|a)~(?:team['’]?s~)?bot`),
  stem(
    0,
    "never less liquid than the bot",
    String.raw`never~(?:[\p{L}'’]+~){0,3}less~liquid~than~(?:(?:the|a)~)?(?:team['’]?s~)?bot`,
    "always",
    false,
  ),
  stem(
    0,
    "the forecast floors need 1.6–2.9 pp more idle for the same protection",
    String.raw`1\.6~(?:(?:to|and)~)?2\.9~?(?:pp|percentage~points?)`,
    "always",
    false,
  ),
  stem(0, "≈ 11 bp", String.raw`(?<![\d.,])11~?(?:bps?|basis~points?)`, "always", false),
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
 * A negation that governs the stem's verb directly ("does not beat", "has never been beaten", "doesn't beat", "cannot
 * beat", "no longer beats", "chose not to anticipate", "gives no early warning"): the negation word, then at most one
 * auxiliary or "to", then the stem. Matched against the text just before the stem, with emphasis and wraps as spaces.
 */
const DIRECT_NEGATION =
  /(?:\b(?:not|never|cannot|neither|nor|without|no(?:\s+longer)?)|n['’]t)\s+(?:(?:does|do|did|can|could|will|would|shall|should|may|might|must|is|was|are|were|be|been|being|has|have|had|to)\s+)?$/iu;
/** "Nor does it beat", "neither did the ensemble beat": an inverted negation with its subject. */
const INVERTED_NEGATION =
  /\b(?:nor|neither)\s+(?:does|do|did|can|could|will|would|is|was|are|were|has|have|had)\s+(?:it|they|this|that|the\s+[\p{L}-]+)\s+$/iu;
/** A question: "whether" within three words before the stem ("the test is whether a learner can beat …"). */
const QUESTION = /\bwhether(?:\s+[\p{L}'’-]+){0,3}\s+$/iu;
/** Idioms that look like negations and affirm ("not only does it beat", "never fails to beat", "cannot deny"). */
const AFFIRMING =
  /\b(?:not\s+(?:only|just|merely|simply|surprisingly)|no\s+(?:wonder|doubt|question)|without\s+(?:exception|fail|doubt|question)|never\s+(?:fail|stop|ceas)\w*|(?:cannot|can['’]?t|can\s+not)\s+deny)\b/iu;

/**
 * A study label: the study or configuration a number comes from. Red-team tags ([RT2 …]) are deliberately absent:
 * their numbers count only once P6 has reproduced them into prereg_numbers.json (spec v1.2, source tags). A "v1"/"v2"
 * inside a name ("morpho-vault-v2", "vault v2") is not a label.
 */
export const STUDY_LABEL =
  /(?<![\w/.…-])S0\.(?:1[a-e]?|2|3)(?![\w-]|\.\d)|(?<![\w/.…-]|[Vv]ault[\s-])v(?:1(?:\.1)?|2)(?![\w-]|\.\d)|\[(?:C|FL|S01)\b[^\]]*\]/;
/** An older-configuration label (spec section 11 item 14): S0.1, S0.1b, v1, v1.1, v2 or the [S01] tag. */
export const OLD_LABEL =
  /(?<![\w/.…-])S0\.1b?(?![\w-]|\.\d)|(?<![\w/.…-]|[Vv]ault[\s-])v(?:1(?:\.1)?|2)(?![\w-]|\.\d)|\[S01\b[^\]]*\]/;

// ---------------------------------------------------------------------------------------------------------------
// Text structure: visible text, skipped blocks, blocks, tables, headings
// ---------------------------------------------------------------------------------------------------------------

const MARKUP_MARKER = /^<!--\s*claims-lint:(off|on)\s*-->$/;
const CODE_MARKER = /^(?:\/\/\s*claims-lint:(off|on)|\/\*\s*claims-lint:(off|on)\s*\*\/|\{\/\*\s*claims-lint:(off|on)\s*\*\/\})$/;
const MARKER_LIKE = /^(?:<!--|\/\/|\/\*|\{\/\*|#)\s*claims-lint:(?:off|on)\b/;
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

/** Blank every character but newlines, so offsets and line numbers survive. */
function blank(s: string): string {
  return s.replace(/[^\n]/g, " ");
}

/** Inline HTML elements: they render inside a word or a line, so their tags take no space. */
const INLINE_TAG =
  /^(?:a|abbr|b|bdi|bdo|cite|code|data|del|dfn|em|font|i|ins|kbd|mark|q|s|samp|small|span|strong|sub|sup|time|tt|u|var)$/i;
/** Text a tag shows or announces: alt, title and aria-label attributes. */
function tagText(tag: string): string {
  const out: string[] = [];
  for (const m of tag.matchAll(/\b(?:alt|title|aria-label)\s*=\s*(?:"([^"]*)"|'([^']*)')/gi)) out.push(m[1] ?? m[2] ?? "");
  return out.join(" ; ");
}

/** One tag as text: its alt/title text if any; else nothing for an inline tag and a space for any other. */
function tagReplacement(tag: string): string {
  const name = /^<\/?\s*([A-Za-z][\w-]*)/.exec(tag)?.[1] ?? "";
  const shown = tagText(tag);
  if (shown) return ` ; ${shown} ; `;
  return INLINE_TAG.test(name) ? "" : " ";
}

/** Tags out (alt and title text kept); script and style kept for the phrase check, dropped for the numbers check. */
function htmlText(text: string, dropCode: boolean): string {
  let t = text.replace(/<!--[\s\S]*?-->/g, (m) => (MARKUP_MARKER.test(m.trim()) ? m : blank(m)));
  if (dropCode) t = t.replace(/<(script|style)\b[\s\S]*?<\/\1\s*>/gi, blank);
  return t.replace(/<[^>\n]*>/g, (m) => tagReplacement(m));
}

/**
 * Multi-line HTML comments in Markdown (outside fenced code), which render as nothing: their lines become a single
 * separator character, so a phrase written around the comment still matches and no line moves. A comment that holds a
 * claims-lint marker is left alone, so a malformed marker is still reported.
 */
function blankMultilineComments(text: string): string {
  const lines = text.split("\n");
  let fence: string | null = null;
  let inComment = false;
  for (let i = 0; i < lines.length; i++) {
    const raw = lines[i];
    const f = FENCE.exec(raw);
    if (!inComment && fence !== null) {
      if (f && f[1] === fence) fence = null;
      continue;
    }
    if (!inComment && f) {
      fence = f[1];
      continue;
    }
    if (inComment) {
      const end = raw.indexOf("-->");
      if (end < 0) {
        lines[i] = "~";
        continue;
      }
      lines[i] = "~" + " ".repeat(end + 2) + raw.slice(end + 3);
      inComment = false;
    }
    // Single-line comments are handled per line (visibleLine); here only one left open at the end of the line.
    const stripped = lines[i].replace(/<!--.*?-->/g, (m) => " ".repeat(m.length));
    const open = stripped.indexOf("<!--");
    if (open >= 0 && !/claims-lint/.test(lines[i].slice(open))) {
      const rest = lines.slice(i + 1).join("\n");
      if (rest.includes("-->")) {
        lines[i] = lines[i].slice(0, open);
        inComment = true;
      }
    }
  }
  return lines.join("\n");
}

/** A line holding only inline tags (`<br>`, `<span></span>`): inside a paragraph it is a line break, not a blank line. */
const TAG_ONLY_LINE = /^\s*(?:<\/?(?:br|wbr|a|abbr|b|cite|code|em|font|i|kbd|mark|q|s|small|span|strong|sub|sup|u)\b[^<>\n]*>\s*)+$/i;

/** Cyrillic and Greek letters that look like Latin ones (matching only). */
const HOMOGLYPHS: Record<string, string> = {
  а: "a", в: "b", е: "e", ё: "e", к: "k", м: "m", н: "h", о: "o", р: "p", с: "c", т: "t", у: "y", х: "x", ѕ: "s",
  і: "i", ї: "i", ј: "j", ԁ: "d", ӏ: "l", ԛ: "q", ԝ: "w", ү: "y", һ: "h",
  А: "A", В: "B", Е: "E", К: "K", М: "M", Н: "H", О: "O", Р: "P", С: "C", Т: "T", Х: "X", У: "Y", Ѕ: "S", І: "I",
  Ј: "J", Ԁ: "D", Ӏ: "I",
  Α: "A", Β: "B", Ε: "E", Ζ: "Z", Η: "H", Ι: "I", Κ: "K", Μ: "M", Ν: "N", Ο: "O", Ρ: "P", Τ: "T", Υ: "Y", Χ: "X",
  ο: "o", ν: "v", ι: "i", κ: "k", τ: "t", υ: "u", ρ: "p",
};
const HOMOGLYPH_RE = new RegExp(`[${Object.keys(HOMOGLYPHS).join("")}]`, "gu");

/**
 * The text phrases are matched against: NFKD (full-width letters, ligatures, compatibility forms), combining marks
 * dropped (so "béats" reads "beats"), look-alike letters mapped to Latin. A scratch copy: numbers, labels and hashes keep the shown text.
 */
export function matchText(line: string): string {
  return line
    .normalize("NFKD")
    .replace(/\p{M}+/gu, "")
    .normalize("NFC")
    .replace(HOMOGLYPH_RE, (c) => HOMOGLYPHS[c] ?? c)
    .replace(/[­᠎​-‍⁠﻿]/g, "");
}

const ZERO_WIDTH = /[\u00ad\u180e\u200b-\u200d\u2060\ufeff]/g;
const UNICODE_SPACE = /[\u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]/g;

function charRef(code: number, orig: string): string {
  return Number.isInteger(code) && code > 0 && code <= 0x10ffff && !(code >= 0xd800 && code <= 0xdfff)
    ? String.fromCodePoint(code)
    : orig;
}

/** What a reader sees of one line: entities decoded, invisible characters dropped, Unicode spaces as spaces. */
export function visibleLine(line: string, kind: Kind): string {
  let t = line;
  if (kind === "markdown") {
    if (TAG_ONLY_LINE.test(t)) return "~"; // a line break inside the paragraph, not a blank line
    t = t
      // [text](target "title") -> text ; title   (image alt text is the text)
      .replace(/!?\[([^\]\n]*)\]\(((?:[^()\n]|\([^()\n]*\))*)\)/g, (_m, text: string, inner: string) => {
        const title = /\s(?:"([^"\n]*)"|'([^'\n]*)')\s*$/.exec(inner);
        return title ? `${text} ; ${title[1] ?? title[2]}` : text;
      })
      .replace(/!?\[([^\]\n]*)\]\[[^\]\n]*\]/g, "$1") // [text][ref] -> text
      .replace(/<!--.*?-->/g, " ") // a comment inside a line of prose renders as nothing
      .replace(/<https?:[^<>\n]*>/g, " ") // autolinks
      .replace(/<\/?[A-Za-z][^<>\n]*>/g, (m) => tagReplacement(m)) // inline tags take no space; alt/title text kept
      .replace(/\\([!-/:-@[-`{-~])/g, "$1"); // backslash escapes
  }
  t = t
    .replace(/&#x([0-9a-f]+);?/gi, (m, h: string) => charRef(parseInt(h, 16), m))
    .replace(/&#(\d+);?/g, (m, d: string) => charRef(parseInt(d, 10), m))
    .replace(/&(?:nbsp|ensp|emsp|emsp13|emsp14|thinsp|hairsp|numsp|puncsp|MediumSpace|NonBreakingSpace);/gi, " ")
    .replace(/&(?:shy|ZeroWidthSpace|zwsp|zwj|zwnj|NoBreak|InvisibleTimes|InvisibleComma|af|ic|it);/gi, "")
    .replace(/&(?:ndash|mdash|hyphen|dash|minus);/gi, "-")
    .replace(/&quot;/gi, '"')
    .replace(/&(?:apos|lsquo|rsquo);/gi, "'")
    .replace(/&lt;/gi, "<")
    .replace(/&gt;/gi, ">")
    .replace(/&amp;/gi, "&");
  return t.replace(ZERO_WIDTH, "").replace(UNICODE_SPACE, " ");
}

/** Text a study label may come from: no inline code, URLs, link targets or hex strings. */
function labelText(s: string): string {
  return s
    .replace(/`[^`\n]*`/g, " ")
    .replace(/\]\([^)\n]*\)/g, "]")
    .replace(/<https?:[^>\n]*>/g, " ")
    .replace(/\b(?:https?:\/\/|www\.)\S+/g, " ")
    .replace(/\b0x[0-9a-fA-F]+(?:…[0-9a-fA-F]*)?/g, " ")
    .replace(/\b[0-9a-fA-F]{4,}…[0-9a-fA-F]{2,}\b/g, " ");
}

interface Structure {
  lines: string[];
  shown: string[];
  skipped: boolean[];
  inCode: boolean[];
  isTable: boolean[];
  tableHead: number[];
  blockOf: number[];
  blocks: string[];
  headings: string[][];
  lineStart: number[];
  visible: string;
  offMarkers: number[];
}

function structure(text: string, kind: Kind, file: string, findings: Finding[]): Structure {
  const lines = (kind === "markdown" ? blankMultilineComments(text.replace(/\r\n/g, "\n")) : text).split(/\r?\n/);
  const n = lines.length;
  const skipped = new Array<boolean>(n).fill(false);
  const inCode = new Array<boolean>(n).fill(false);
  const offMarkers: number[] = [];
  const markerOf = (t: string): string | null => {
    const m = MARKUP_MARKER.exec(t) ?? (kind === "code" ? CODE_MARKER.exec(t) : null);
    return m ? (m[1] ?? m[2] ?? m[3]) : null;
  };

  // Pass 1: fences (Markdown) and claims-lint markers, in one sweep, so a marker inside a fence toggles nothing.
  let fence: string | null = null;
  let offAt = -1;
  for (let i = 0; i < n; i++) {
    const raw = lines[i];
    const t = raw.trim();
    const f = kind === "markdown" ? FENCE.exec(raw) : null;
    if (fence !== null) {
      inCode[i] = true;
      if (f && f[1] === fence) fence = null;
      if (offAt >= 0) skipped[i] = true;
      continue;
    }
    let mk = markerOf(t);
    const indent = /^[ \t]*/.exec(raw)?.[0] ?? "";
    if (mk && kind !== "code" && (indent.includes("\t") || indent.length > 3)) {
      findings.push(
        finding(file, i, "lint-marker", t, "marker indented four spaces or a tab renders as code: indent it by at most three spaces"),
      );
      mk = null;
    }
    if (mk) {
      skipped[i] = true;
      if (mk === "off") {
        if (offAt >= 0) findings.push(finding(file, i, "lint-marker", t, "claims-lint:off inside an off block"));
        else {
          offAt = i;
          offMarkers.push(i);
        }
      } else {
        if (offAt < 0) findings.push(finding(file, i, "lint-marker", t, "claims-lint:on without a claims-lint:off"));
        offAt = -1;
      }
      continue;
    }
    if (MARKER_LIKE.test(t) && !(MARKUP_MARKER.test(t) || (kind === "code" && CODE_MARKER.test(t)))) {
      findings.push(
        finding(file, i, "lint-marker", t, "malformed marker: only `<!-- claims-lint:off -->` / `<!-- claims-lint:on -->` alone on a line toggles the lint"),
      );
    }
    if (f) {
      inCode[i] = true;
      fence = f[1];
    }
    if (offAt >= 0) skipped[i] = true;
  }
  if (offAt >= 0) {
    findings.push(finding(file, offAt, "lint-marker", lines[offAt].trim(), "claims-lint:off is never closed by claims-lint:on"));
  }

  // Pass 2: visible text, blocks, tables and headings.
  const shown = lines.map((l, i) => (skipped[i] ? "" : visibleLine(l, inCode[i] ? "code" : kind)));
  const blockOf = new Array<number>(n).fill(-1);
  const blocks: string[] = [];
  const isTable = new Array<boolean>(n).fill(false);
  const tableHead = new Array<number>(n).fill(-1);
  const headings: string[][] = new Array(n);
  const stack: { level: number; text: string }[] = [];
  let current = -1;
  for (let i = 0; i < n; i++) {
    const raw = skipped[i] ? "" : lines[i];
    const h = kind === "markdown" && !inCode[i] ? HEADING.exec(raw) : null;
    if (h) {
      const level = h[1].length;
      while (stack.length && stack[stack.length - 1].level >= level) stack.pop();
      stack.push({ level, text: shown[i] });
    }
    // A document title (level 1) labels nothing.
    headings[i] = stack.filter((x) => x.level >= 2).map((x) => x.text);

    if (raw.trim() === "") {
      current = -1;
      continue;
    }
    isTable[i] = !inCode[i] && TABLE_ROW.test(raw);
    if (isTable[i]) tableHead[i] = i > 0 && isTable[i - 1] ? tableHead[i - 1] : i;
    const alone = h !== null || inCode[i] || isTable[i];
    if (current < 0 || alone || LIST_ITEM.test(raw)) {
      blocks.push(shown[i]);
      current = blocks.length - 1;
    } else {
      blocks[current] += "\n" + shown[i];
    }
    blockOf[i] = current;
    if (alone) current = -1;
  }

  // Phrases are matched on a normalised copy (matchText); offsets and line numbers refer to it.
  const matched = shown.map(matchText);
  const lineStart: number[] = [];
  let off = 0;
  for (const l of matched) {
    lineStart.push(off);
    off += l.length + 1;
  }
  return { lines, shown, skipped, inCode, isTable, tableHead, blockOf, blocks, headings, lineStart, visible: matched.join("\n"), offMarkers };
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

/**
 * Whether a line carries a label (STUDY_LABEL or OLD_LABEL): a table row by its own cells or its table's header row;
 * any other line by its block or a level-2+ heading above it.
 */
function labelledAt(s: Structure, line: number, label: RegExp): boolean {
  const test = (t: string): boolean => label.test(labelText(t));
  if (s.isTable[line]) return test(s.shown[line]) || (s.tableHead[line] >= 0 && test(s.shown[s.tableHead[line]]));
  if (s.headings[line].some(test)) return true;
  const b = s.blockOf[line];
  return test(b >= 0 ? s.blocks[b] : s.shown[line]);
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

/**
 * Whether the stem at `start` is negated (DIRECT_NEGATION, INVERTED_NEGATION) or asked (QUESTION), in the same
 * paragraph and the same sentence, with no affirming idiom (AFFIRMING) in the words just before it.
 */
export function negatedAt(text: string, start: number): boolean {
  const para = text.lastIndexOf("\n\n", start);
  let before = text.slice(Math.max(para < 0 ? 0 : para, start - 80), start);
  before = before.replace(/[*_>\x60~|\\\s]+/g, " ");
  const sentence = before.split(/[.!?;:,()]\s/).pop() ?? before;
  if (AFFIRMING.test(sentence.split(/\s+/).slice(-6).join(" "))) return false;
  const tail = sentence.endsWith(" ") ? sentence : `${sentence} `;
  return DIRECT_NEGATION.test(tail) || INVERTED_NEGATION.test(tail) || QUESTION.test(tail);
}

function finding(file: string, line0: number, rule: string, match: string, message: string): Finding {
  return { file, line: line0 + 1, rule, match: match.replace(/\s+/g, " ").trim(), message };
}

// ---------------------------------------------------------------------------------------------------------------
// Numbers
// ---------------------------------------------------------------------------------------------------------------

/**
 * A number, optionally glued to a unit ("12x", "50bp", "2.5pp", "10k", "4.8h"). A currency sign before it is fine
 * ("$50" is 50). Ordinals ("2nd") and hex fragments are not numbers.
 */
const UNIT = String.raw`(?:%|pp|bps?|x|×|k|K|M|bn|B|wei|gwei|ETH|eth|REACT|lREACT|gas|h|hrs?|mins?|ms|s|secs?|d|days?|wk|yrs?|y)`;
const NUM = new RegExp(String.raw`(?<![\w.§#@/\\])[−+-]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?(?:${UNIT}(?!\w|\.\d))?(?!\w|\.\d)`, "g");
const MULTIPLIER: Record<string, number> = { k: 1e3, K: 1e3, M: 1e6, bn: 1e9, B: 1e9 };
const MONTH = String.raw`(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)`;

export interface NumberToken {
  /** As shown, with a glued unit ("12x", "10k"). */
  raw: string;
  /** Its value, a glued multiplier applied ("10k" is 10,000). */
  value: number;
  /** Followed by % or pp (glued or not). */
  pct?: boolean;
  /** Followed by bp or bps (glued or not). */
  bp?: boolean;
  /** A glued multiplier (k 1e3, M 1e6, bn and B 1e9). */
  mult?: number;
  /** A ratio ("12x", "5×"): it matches only a listed number quoted as a ratio. */
  ratio?: boolean;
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
    .replace(new RegExp(String.raw`\b\d{1,2}(?:st|nd|rd|th)?\s+${MONTH}\b(?:,?\s+\d{4})?`, "g"), " ")
    .replace(new RegExp(String.raw`\b${MONTH}\s+\d{1,2}(?:st|nd|rd|th)?\b(?:,?\s+\d{4})?`, "g"), " ")
    .replace(/\b\d{1,2}:\d{2}(?::\d{2})?\b/g, " ")
    .replace(/\b95\s?%\s?(?=CI\b|confidence\b)/g, " ")
    .replace(/(?:\bsections?|§)\s*\d+(?:\.\d+)*(?:\s*(?:,|and|–|-)\s*§?\d+(?:\.\d+)*)*/gi, " ")
    .replace(/^\s*(?:>\s*)*#{1,6}\s+(?:\d+(?:\.\d+)*\.?\s+)?/, " ")
    .replace(/^\s*(?:>\s*)*\d+[.)]\s+/, " ");
  const out: NumberToken[] = [];
  for (const m of t.matchAll(NUM)) {
    const raw = m[0];
    const num = numericPart(raw);
    const unit = raw.slice(num.length);
    const base = Number(num.replace(/,/g, "").replace("−", "-"));
    if (!Number.isFinite(base)) continue;
    if (!unit && /^\d{4}$/.test(raw) && base >= 1990 && base <= 2099) continue; // a year
    if (/^(?:s|d)$/.test(unit) && /^\d{4}$/.test(num) && base >= 1990 && base <= 2099) continue; // "1990s"
    const after = unit ? unit : t.slice((m.index ?? 0) + raw.length);
    const tok: NumberToken = { raw, value: base };
    const mult = MULTIPLIER[unit];
    if (mult) {
      tok.value = base * mult;
      tok.mult = mult;
    }
    tok.pct = /^\s?(?:%|pp\b|percentage\s+points?\b)/.test(after);
    if (/^\s?(?:bps?\b|basis\s+points?\b)/.test(after)) tok.bp = true;
    if (unit === "x" || unit === "×") tok.ratio = true;
    out.push(tok);
  }
  return out;
}

/** The numeric part of a shown number ("12x" -> "12", "−5.7%" -> "−5.7"). */
function numericPart(raw: string): string {
  return /^[−+-]?[\d,]*(?:\.\d+)?/.exec(raw)?.[0] ?? raw;
}

/** Significant digits of a shown number: "0.5" 1, "0.50" 2, "90" 1, "41.5" 3. */
export function significantDigits(raw: string): number {
  const s = numericPart(raw).replace(/^[−+-]/, "").replace(/,/g, "");
  if (s.includes(".")) return s.replace(".", "").replace(/^0+/, "").length;
  return s.replace(/^0+/, "").replace(/0+$/, "").length;
}

function asKnown(k: KnownNumber | number): KnownNumber {
  return typeof k === "number" ? { value: k, display: false } : k;
}

/**
 * A shown number matches a known one if it is equal (sign kept), or equal to it rounded to the shown decimals when the
 * shown number has at least two significant digits. A whole number or a percentage matches only a displayed number
 * (an entry's quoted `text`); a raw value counts for it only through ×100 (a % or pp with three or more significant
 * digits: "90.3%" from 0.903, never "90%" or "97%") or ×10,000 (bp). Other decimals match raw values too.
 */
export function isKnownNumber(tok: NumberToken, known: readonly (KnownNumber | number)[]): boolean {
  const num = numericPart(tok.raw);
  const decimals = (num.split(".")[1] ?? "").length;
  const sig = significantDigits(num);
  const mayRound = sig >= 2;
  const mult = tok.mult ?? 1;
  const shown = tok.value / mult;
  const strict = !num.includes(".") || tok.pct === true; // whole numbers and percentages: displayed numbers only
  for (const k0 of known) {
    const k = asKnown(k0);
    if (tok.ratio && !k.ratio) continue; // "12x better" needs a listed ratio, not the 12-minute gap
    const scales: number[] = [];
    if (k.display || !strict) scales.push(1);
    if (!k.display && tok.pct && sig >= 3) scales.push(100);
    if (!k.display && tok.bp) scales.push(10_000);
    for (const sc of scales) {
      const v = (k.value * sc) / mult;
      if (Math.abs(v - shown) <= 1e-9 * Math.max(1, Math.abs(shown))) return true;
      if (mayRound && Number(v.toFixed(decimals)) === shown) return true;
    }
  }
  return false;
}

/** A number quoted in the file's text, as displayed. */
function listed(t: NumberToken): KnownNumber {
  return t.ratio ? { value: t.value, display: true, ratio: true } : { value: t.value, display: true };
}

const SOURCE_KEYS =
  /^(?:source|sources|sources_sha256|path|paths|file|files|tx|txs|hash|hashes|sha256|uri|url|commit|block|id|study|note|notes|doc|comment|created_utc|mismatches)$/i;

/**
 * Every number in prereg_numbers.json. With P6's layout (`numbers: [{text, value, matches, …}]`) that is each entry's
 * quoted text (as displayed) and value, except entries whose `matches` is false, and red-team entries (study or note
 * "not yet reproduced", or an [RT2 …] source) unless `matches` is true. Otherwise every numeric leaf and every
 * number written in a string leaf, except under source, path, hash, note or transaction keys. Null when the file does
 * not exist yet.
 */
export function loadPreregNumbers(path: string): KnownNumber[] | null {
  if (!existsSync(path)) return null;
  const json: unknown = JSON.parse(readFileSync(path, "utf8"));
  const out: KnownNumber[] = [];
  const entries = (json as { numbers?: unknown }).numbers;
  if (Array.isArray(entries) && entries.length > 0 && entries.every((e) => e && typeof e === "object" && !Array.isArray(e))) {
    for (const e of entries as Record<string, unknown>[]) {
      if (e.matches === false) continue;
      // Red-team numbers count only once reproduced (spec section 11 source tags; this file's own header).
      const said = `${String(e.study ?? "")} ${String(e.note ?? "")}`;
      const unreproduced = /not\s+(?:yet\s+)?reproduced/i.test(said) || /\[RT2\b/.test(String(e.source ?? ""));
      if (unreproduced && e.matches !== true) continue;
      for (const key of ["text", "formatted"]) {
        const v = e[key];
        if (typeof v === "string") for (const t of numberTokens(v)) out.push(listed(t));
        else if (typeof v === "number") out.push({ value: v, display: true });
      }
      if (typeof e.value === "number") out.push({ value: e.value, display: false });
    }
    return out;
  }
  const walk = (v: unknown, key: string): void => {
    if (SOURCE_KEYS.test(key)) return;
    if (typeof v === "number") out.push({ value: v, display: false });
    else if (typeof v === "string") for (const t of numberTokens(v)) out.push(listed(t));
    else if (Array.isArray(v)) for (const x of v) walk(x, key);
    else if (v && typeof v === "object") for (const [k, x] of Object.entries(v)) walk(x, k);
  };
  walk(json, "");
  return out;
}

// ---------------------------------------------------------------------------------------------------------------
// Lint
// ---------------------------------------------------------------------------------------------------------------

function ruleName(r: PhraseRule): string {
  if (r.when === "r12-open") return "r12";
  return r.item === 0 ? "never" : `must-not-${r.item}`;
}

function why(r: PhraseRule): string {
  switch (r.when) {
    case "r12-open":
      return "FR-level twin wording while R12 is open (spec §10); say: state computed by the identical bytecode in Foundry; brain kernels bit-exact with ReferenceBrain";
    case "unlabelled":
      return "older-configuration number without its study label (S0.1, S0.1b, v1, v2) in its block, its table's header row or a heading";
    case "no-measured-weight":
      return "'probation' without the measured weight in the same sentence";
    default:
      if (r.item === 0) return `spec §11 "May be said" quotes this after "Never" ("${r.phrase}")`;
      return r.origin === "stem"
        ? `spec §11 "Must not be said", item ${r.item}, in another form ("${r.phrase}")`
        : `spec §11 "Must not be said", item ${r.item}`;
  }
}

export function lintText(text: string, file: string, opts: LintOptions = {}): Finding[] {
  const kind = opts.kind ?? kindOf(file);
  const r12Open = opts.r12Open ?? true;
  const findings: Finding[] = [];
  const s = structure(kind === "html" ? htmlText(text, false) : text, kind, file, findings);

  if (opts.noOffBeforeLine !== undefined) {
    for (const i of s.offMarkers) {
      if (i < opts.noOffBeforeLine - 1) {
        findings.push(finding(file, i, "readme-top", s.lines[i].trim(), "claims-lint:off above the top-end line: the README top section is always linted"));
      }
    }
  }

  // Exact phrases first; a later match that overlaps a reported one is the same finding.
  const taken: [number, number][] = [];
  const ordered = [...RULES.filter((r) => r.origin !== "stem"), ...RULES.filter((r) => r.origin === "stem")];
  for (const r of ordered) {
    if (r.when === "r12-open" && !r12Open) continue;
    r.re.lastIndex = 0;
    for (const m of s.visible.matchAll(r.re)) {
      const start = m.index ?? 0;
      const end = start + m[0].length;
      const line = lineAt(s, start);
      if (TIER_EXEMPT.test(m[0])) continue;
      if (taken.some(([a, b]) => start < b && a < end)) continue;
      if (r.negatable && negatedAt(s.visible, start)) continue;
      if (r.when === "unlabelled" && labelledAt(s, line, OLD_LABEL)) continue;
      if (r.when === "no-measured-weight" && givesMeasuredWeight(sentenceAt(s.visible, start, end))) continue;
      taken.push([start, end]);
      findings.push(finding(file, line, ruleName(r), m[0], why(r)));
    }
  }

  if (opts.numbers && opts.checkNumbers) {
    const known = opts.numbers.map(asKnown);
    const ns = kind === "html" ? structure(htmlText(text, true), kind, file, []) : s;
    const until = Math.min(opts.numbersBeforeLine ?? Infinity, ns.lines.length + 1) - 1;
    let inComment = false;
    for (let i = 0; i < until; i++) {
      if (ns.skipped[i] || ns.inCode[i]) continue;
      let line = ns.shown[i];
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
      const unknown = numberTokens(line).filter((t) => !isKnownNumber(t, known));
      if (unknown.length && !labelledAt(ns, i, STUDY_LABEL)) {
        for (const t of unknown) {
          findings.push(
            finding(file, i, "number", t.raw, `not in ${NUMBERS_FILE} and no study label in its block, table header or heading (J13)`),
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
    findings.push(
      ...lintText(text, norm, { r12Open: opts.r12Open, numbers, checkNumbers, numbersBeforeLine, noOffBeforeLine: numbersBeforeLine, kind }),
    );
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
