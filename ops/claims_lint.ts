// Claims lint: spec v1.2 section 11 ("Claims policy") applied to the judge-facing text (build plan section 2, P7).
//
// Checks, over README.md, docs/video.md, docs/gate.md, docs/upstream-d9-note.md, docs/design/v1.2-pitch.md,
// docs/research/RESULTS-v1.2.md (the pre-registered results the README links; phrases only, its numbers are P6's
// registry's own), docs/SUBMISSION.md (the submission text judges read: phrases and numbers),
// docs/PREREG.v1.2.draft.md (docs/PREREG.v1.2.md after F1; spec section 11 binds PREREG prose), app/** (the live
// page, including its prose under app/src/content/**/*.md) and video/** (the video's own script and captions, such as
// video/script.md, which P8 writes: the words spoken and shown to judges; .srt and .vtt captions are read too, for
// phrases only). A missing app/, content folder or video/ is not an error; build output
// and dependencies, i.e. dist/, build/, generated/, node_modules/ and lockfiles, are skipped, since the lint reads the
// sources they are built from:
//
//   1. Phrases. Every quoted phrase of spec section 11 "Must not be said" fails, and so does every phrase the "May be
//      said" table quotes after "Never" ("beats the bot", "never less liquid than the bot", ...). Matching is
//      case-insensitive and survives line wraps, blockquotes, emphasis (`*`, `_`), inline code, inline HTML (`<em>`,
//      `<br>`, a tag inside a word, a line holding only `<br>`), HTML comments (one line or several, where Markdown
//      hides them), Markdown links and their titles, image alt text, table cell borders, HTML entities (`&nbsp;`,
//      `&#98;`), no-break and other Unicode spaces, every format and default-ignorable character (zero-width
//      characters, soft hyphens, direction marks and isolates, tag characters), blank-looking letters used as spaces
//      (U+3164, U+2800, U+115F, U+1160, U+FFA0), dashes, full-width, mathematical and combining characters (NFKD) and
//      Cyrillic or Greek look-alike letters; a banned phrase written without spaces also fails.
//      Section 11 bans each item "in any form", so the word-stem forms of items 1-3, 5-10, 12 and 13 fail too
//      ("outperformed", "beat the tuned rule", "beats, rather than ties, the tuned rule", "surpasses the tuned rule",
//      "has lower loss than the tuned rule", "the tuned rule loses to the ensemble", "nothing beats the ensemble",
//      "the trigger protects depositors", "the ensemble keeps depositors safe", "reweighted", "anticipated", "warns
//      early", "fixed D9", "closes D9", "independently audited", "a third-party audit", "the network detects supply
//      runs", "pre-registered on the chain"), unless a negation governs the verb directly: "not", "never", "n't",
//      "cannot", "no", "no longer", "neither", "nor", "without" or "fails / failed / failing / failure to" just before
//      it, with at most one auxiliary or "to" between ("does not beat the tuned rule", "has never been beaten", "gives
//      no early warning", "forecasting did not protect depositors", "the ensemble fails to beat the tuned rule" pass),
//      or the sentence asks "whether" within three words before it and does not answer it ("whether it would beat the
//      tuned rule, and it did" fails). "Not only", "not just", "no wonder", "without exception/fail/doubt", "never
//      fails/stops to", "did not fail to" and "cannot deny" are not negations.
//      A denying lead-in governs the rest of its clause (up to ";"): "it would be wrong / absurd to say", "it is false
//      / not true that", "nobody can say (whether)", "no one would claim", "one could hardly say", "only a fool would
//      say", "impossible that", "hard to argue that", "never say", "do not claim", "not to be said", "nothing in
//      these results shows that"; a lead-in that ends in ":" ("Not to be said:", "Never say:") governs the whole
//      sentence, across ";", as a list does. Under a lead-in a stem with no negation of its own passes ("never say
//      that the network beat the tuned rule"; an exact quoted phrase such as "beats the tuned rule" still fails there),
//      and a negated one fails: the double negation affirms ("it would be wrong to say it does not beat the tuned
//      rule", "nobody can say the ensemble fails to beat the tuned rule"). A stem in a sentence that ends in "?"
//      passes only when the answer that follows is "No" closed by the end of the text or paragraph, a table border or
//      ",", ".", ":", ";", "!", and the clause after that mark neither answers yes ("No, it does." fails) nor holds an
//      un-negated claim word ("beat", "win", "outperform", "ahead", "better", "crush", "surpass", "eclipse", "best",
//      "trounce", "outshine", unless the rule is its subject: "No: it crushes it." fails, "No: the rule wins."
//      passes); or "No" followed by a negated clause ("No it does not"): "Does the network alone do better than a
//      well-tuned conformal rule? No" passes; "Did it not outperform the tuned rule? It did.", "... ? No doubt it
//      does." and "... ? No question." fail. The clause after "No" is read the same way after any question that
//      names the rule, with or without a stem in it ("Does the ensemble lose to the tuned rule? No: it crushes it."
//      fails), in prose only. The exact quoted phrases never get these exemptions. Item 1 also counts
//      "superior to", "outpaces", "edges out / past", "outclasses", "overtakes", "comes out ahead of", "wins over",
//      "eclipses", "bests", "trounces", "outshines", "crushes", "pulls ahead of", "has the upper hand over" and
//      "leaves … behind" the rule, "the tuned rule trails / lags behind / falls behind the ensemble", and "its loss is
//      lower than / came in below / landed below the tuned rule's". Item 3 also counts "depositors are (better)
//      protected / safer", "depositors' exits are protected", "Depositors, thanks to Foresight, are protected",
//      "Protected by Foresight, depositors …" and "Depositors, protected by the forecast, …" (the participle with what
//      forecasts as its agent), "shields", "shelters", "guards", "safeguards", "protects" or "makes safer" depositors,
//      users or lenders ("the vault's users" too), "keeps depositors' funds safe", "keeps depositors liquid", "gets
//      depositors out faster", "depositors wait less / exit sooner", "a shield for depositors", "reduces stuck time
//      (for depositors)" and "stuck time falls / drops / shrinks", but only with what forecasts as the agent:
//      Foresight, a forecast, a prediction, the trigger, a poke, the network, the ensemble, a learner or model, the
//      Hedge, the ESN or the AI as the subject of the active verb (the words before it in its clause, or before an
//      inserted ", ... ," phrase), "it" as that subject (the clause's first word, or within three words before the
//      verb) or "this"/"that" just before the verb (in this repo's docs "it" is Foresight), or for any form a phrase
//      such as "with / thanks to / because (of) / through / by / under / in" the forecaster before the verb, or "by /
//      with / thanks to" it after (a passive's agent, and the agent of "depositors wait less" and "stuck time falls").
//      A denied forecaster is no agent: "not by the forecast", "no forecast", "with no forecast", "not the forecast"
//      and "the forecast does not" pass ("Depositors are protected by the floor, not by the forecast."; "A static floor
//      protects depositors; the forecast does not."). Spec-given exceptions:
//        - a match whose text holds the upper-case tier name CALIBRATED or EARNED is exempt;
//        - "probation" passes only in a sentence that gives the measured weight (item 2);
//        - the older-configuration numbers of item 14 pass only with an older-configuration label (S0.1, S0.1b, v1,
//          v1.1, v2 or [S01]) in their block, their table's header row or (outside tables) a heading above them. Their
//          forms rounded to two decimals (0.87, 0.70, 1.13, 1.25, 1.29) count too, in prose only (not in code files
//          or fenced code, where 1.25 is a CSS size or a fixture), only as bare ratios, which is what item 14's
//          numbers are (a sign before it, "+0.70 pp", or a unit after it, "1.25 h", "0.87%", "1.13x", is another
//          quantity), and only in a sentence about a ratio, a loss or the rule: one that says "ratio", "loss", "L90",
//          "pinball", "rule", "baseline", "CP1-3", "CPg", "CP*" or "FROZEN", or writes a ratio of two predictors
//          ("Model/CP*", "ESN/LIN"); in a table row, the number's own cell, the row's first cell or its column's
//          header ("| Bank-clean | 0.70 |" under "B open" is a gate-open share, not a ratio). Every item-14 number,
//          full or rounded, written as a multiple of the rule ("1.25× the tuned rule", "1.254x the rule") counts too.
//      Always on as well: a fuzz-run count of 32,768 ("32,768 runs", "32,768 fuzz runs"), which spec section 11
//      "Liquidity per run" says to quote nowhere until its run is recorded.
//   2. R12. "bit-exact twin" (also "bit-identical FR twin", "bit-for-bit twin", "a twin that is bit-exact" and the
//      like), "recomputed locally" and "recalculated locally" fail while R12, the FR-level twin of spec section 10, is
//      open. Pass --r12-closed once P3's traces pass.
//   3. Numbers (J13). Once research/v12/prereg_numbers.json exists, every number in the README top section (up to the
//      line `<!-- claims-lint:top-end -->`), docs/video.md, docs/SUBMISSION.md, the text of app/** pages (HTML, SVG
//      and the Markdown under app/src/content/) and the Markdown, HTML and SVG under video/ must be listed in that file or carry a
//      study label (S0.1, S0.1b-e, S0.2, S0.3, O2, v1,
//      v1.1, v2, or a [C …], [FL], [S01] source tag). O2 is the on-chain TickContinue test on Lasna (shown as
//      "On-chain test, O2"; its record is reports/deployments/spike-o2.json and its broadcast). A table row is labelled by its own cells or its table's header
//      row, never by a heading; other blocks by themselves or a heading above them. A label must be visible text: URLs,
//      link targets, inline code, hex strings and product names such as "morpho-vault-v2" or "Vault V2" are not
//      labels. The line is NFKC-normalised first (full-width digits are digits). A number glued to its unit is still
//      a number ("12x", "50bp", "2.5pp", "10k", "4.8h", "$50"; k, M, bn and B multiply), and so is a denominator
//      ("3/1000"). A shown number matches a listed one when it is equal (sign kept), or equal to it rounded to the
//      shown decimals if the shown number has at least two significant digits. A whole number or a percentage matches
//      only a number written in an entry's `text` (as quoted), not a raw `value`, except that ×100 is tried for a
//      percentage or pp with three or more significant digits and ×10,000 for bp; a ratio ("12x", "5×") matches only
//      a number listed as a ratio. Not numbers: dates (a month name counts only before a day of 1-31 that ends the
//      date: "July 97%" and "June 13 runs" are numbers), clock times, hashes, addresses, a 4-digit year 1990-2099
//      with no unit after it ("2048 ETH" is a number), the numbering of a heading only before a capitalised word
//      ("## 97 times better" is a number), section references only as a § chain ("§4, §5", "§4.5–§4.6"; "§4, 97%"
//      keeps 97% and "sections 3 and 97" keeps 97), code blocks, the "95% CI" convention, and inline code, except a
//      code span that holds only a number with its unit ("`12x`", "`97%`"), which is checked like prose (config
//      literals such as `minGapBlocks: 900` stay exempt). Red-team numbers ([RT2 …]) are not a label: they count only
//      once P6 has reproduced them into the file (entries marked "not yet reproduced", or sourced to an [RT2 …] tag,
//      count only with `matches: true`), and an entry with `checked: false` counts only with `matches: true`. Limit:
//      matching is by value, not by unit or meaning, so "12 wei" passes because the 12-minute gap is listed, and "3
//      times better" passes because some listed number is 3; the unit and the meaning are the writer's and the
//      reviewer's job.
//
// Skipping: lines between `<!-- claims-lint:off -->` and `<!-- claims-lint:on -->` are skipped. In Markdown and HTML
// only that exact form counts, alone on its line, indented by at most three spaces and outside fenced code; in code
// under app/ `// claims-lint:off` and `/* claims-lint:off */` work too. A malformed marker (`<!-- claims-lint:off` with
// no `-->`, `// claims-lint:off` in Markdown, a marker indented four spaces, which renders as code), an unterminated or
// stray marker, and any off block above the README's top-end line are findings. In Markdown, `<!--` hides text only
// where Markdown hides it: at the start of a line up to the first line holding `-->`, or mid-line when `-->` closes it
// in the same paragraph; never inside inline code or a fenced block, never across a fence line, and never when the
// `<` is backslash-escaped (`\<!--` renders as the text "<!--"). A browser ends a comment at `--!>` as well as at
// `-->`, and `<!-->` and `<!--->` are empty comments, so the text after them is read in Markdown and HTML alike.
//
// Known limits: a stem with a comma or a parenthesis between its subject and its verb (except item 3's ", ... ,"
// insertion before "are protected"), a synonym not listed below, and a claim spread over two sentences are not caught;
// item 3's sentence-scoped forms read "it" as Foresight only as a subject (a pronoun elsewhere in the sentence, or
// "they", is not read); a denying lead-in further back than ";" (or than the sentence, for a list after ":"), or before
// a contrast ("…, but …"), is not read; an item-14 number rounded to one decimal (1.3, 0.9) or written with a unit, and
// a rounded one in a sentence that names no ratio, loss or rule ("Model 1.25"), are not caught; the reviewer reads for
// those.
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
  // The scored results (P6) that the README, the site and the video link for every pre-registered row (phase J).
  "docs/research/RESULTS-v1.2.md",
  // The DoraHacks submission text (P0), pasted for judges as it stands (phase K): phrases and numbers.
  "docs/SUBMISSION.md",
  // Spec section 11 binds PREREG prose (build plan Pass 3). After F1 the draft is renamed docs/PREREG.v1.2.md; a
  // missing target is listed and skipped, so both names are here.
  "docs/PREREG.v1.2.draft.md",
  "docs/PREREG.v1.2.md",
] as const;
/** The PREREG's two names (draft, and after F1). */
export const PREREG_TARGETS = ["docs/PREREG.v1.2.draft.md", "docs/PREREG.v1.2.md"] as const;
export const APP_DIR = "app";
/**
 * The live page's prose (P7-app writes it): every Markdown file under it is linted and number-checked, like the rest of
 * app/. A missing folder is not an error.
 */
export const APP_CONTENT_DIR = "app/src/content";
/**
 * The video's own text (P8: its script, such as video/script.md, and captions): every text file under it is linted,
 * and its Markdown, HTML and SVG are number-checked as docs/video.md is. A missing folder is not an error.
 */
export const VIDEO_DIR = "video";
/** Files whose numbers are checked against prereg_numbers.json (README only up to TOP_END). */
export const NUMBER_SCOPE = new Set(["README.md", "docs/video.md", "docs/SUBMISSION.md"]);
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

/**
 * When a match counts: always; while R12 is open; without an older-configuration label; without the measured weight
 * in its sentence; or only with what forecasts (or "it") as its agent (item 3's sentence-scoped forms; `agent` says
 * whether the verb is active or passive).
 */
type When = "always" | "r12-open" | "unlabelled" | "no-measured-weight" | "forecaster-agent";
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
  /**
   * A negation or "whether" just before the match, or a "No" answering its question, lets it pass (stems only). A stem
   * whose subject comes first marks its verb with the named group `v`: the negation is looked for just before the verb
   * ("forecasting did not protect depositors"), or just before the subject ("no forecast protects depositors").
   */
  negatable: boolean;
  /** A rule name other than the item's (`must-not-<item>` or `never`). */
  name?: string;
  /** A message other than the item's. */
  note?: string;
  /** Prose only: not in code files or fenced code (item 14's rounded numbers, which code uses for other things). */
  prose?: boolean;
  /** Only in a sentence (or table cell, row label or column header) about a ratio, a loss or the rule (item 14). */
  ratio?: boolean;
  /** With when "forecaster-agent": the voice of the matched verb, which decides where its agent is read. */
  agent?: "active" | "passive";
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

/**
 * A hand-written pattern: `~` stands for "one or more separators", `~?` for "any". Compiled with indices (`d`), so a
 * named group `v` (the verb) can be located.
 */
function stemRe(src: string): RegExp {
  return new RegExp(L0 + src.replace(/~\??/g, (m) => (m === "~?" ? Z : S)) + L1, "gidu");
}

function rule(item: number, phrase: string, when: When = "always"): PhraseRule {
  return { item, phrase, re: phraseRe(phrase), when, origin: "must-not", negatable: false };
}

function never(phrase: string): PhraseRule {
  return { item: 0, phrase, re: phraseRe(phrase), when: "always", origin: "never", negatable: false };
}

function stem(
  item: number,
  phrase: string,
  src: string,
  when: When = "always",
  negatable = true,
  extra: Pick<PhraseRule, "name" | "note" | "prose" | "ratio" | "agent"> = {},
): PhraseRule {
  return { item, phrase, re: stemRe(src), when, origin: "stem", negatable, ...extra };
}

/** Building blocks of the stems below. */
/**
 * One word between a verb and its object, possibly opening or closing a parenthesis or ending in a comma; never "by",
 * so the reversed passive ("beaten by the tuned rule", "outdone by the rule") is not read as the claim.
 */
const GAP_WORD = String.raw`(?!by(?![\p{L}\p{N}]))\(?[\p{L}\p{N}'’]+[),]?`;
/** The qualifiers of "the (well-)tuned rule". */
const RULE_QUAL = String.raw`(?:(?:well~?tuned|tuned|conformal|simple|best|single|static)~){0,3}`;
/** The rule as an object: "the tuned rule", "a well-tuned conformal rule", "CPg", "the tuned baseline". */
const RULE_NOUN = String.raw`(?:(?:the|a|an|any|our|their|every|each|both|all)~)?${RULE_QUAL}(?:rules?|baselines?|benchmarks?|CP(?:[1-3g]|\*)?)`;
/** What forecasts: the subjects of items 1, 3 and 10. */
const FORECASTER = String.raw`(?:forecast\w*|predict(?:ion|ions|or|ors)|trigger\w*|pok(?:e|es|ed|ing)|ensemble|network|AI|Foresight|learners?|models?|Hedge|ESN)`;
/** Whom item 3 is about: depositors, and the same people as users, lenders or savers. */
const DEPOSITORS = String.raw`(?:depositors?|users?|lenders?|savers?)`;
/** What may stand before them: "the", "our", "the vault's", "all", ... */
const DEP_DET = String.raw`(?:(?:the|our|its|their|all|vault|vault['’]s|lab|every|each|other)~){0,3}`;
/** Item 3's protecting verbs, active. */
const PROTECT_VERB = String.raw`(?:shield(?:s|ed|ing)?|shelter(?:s|ed|ing)?|protect(?:s|ed|ing)?|guard(?:s|ed|ing)?|safeguard(?:s|ed|ing)?)`;
/** Item 3's protecting verbs as a participle ("Protected by Foresight, depositors …"). */
const PROTECT_PARTICIPLE = String.raw`(?:protected|shielded|sheltered|safeguarded|guarded)`;
/**
 * An item-14 ratio rounded to two decimals (`shown` is its regex source, such as 0\.87), as a bare ratio: no digit, sign
 * or decimal point before it, no further digit after it, and no unit after it ("+0.70 pp", "1.25 h", "0.87%" and
 * "1.13x" are other quantities).
 */
function rounded14(shown: string): string {
  const unit = String.raw`[%‰×]|(?:pp|bps?|percent|per\s?cent|percentage|x|ETH|eth|REACT|lREACT|wei|gwei|gas|h|hrs?|hours?|mins?|minutes?|s|secs?|seconds?|ms|days?|ticks?|blocks?|rem|em|px)(?![\p{L}])`;
  return String.raw`(?<![\d.,])(?<![+−±-]\s?)${shown}(?![\d]|[.,]\d)(?!\s?(?:${unit}))`;
}

export const RULES: PhraseRule[] = [
  // 1. The network or the ensemble beats a tuned rule.
  rule(1, "beats the tuned rule"),
  rule(1, "beats the rule"),
  rule(1, "outperforms"),
  // "beats the tuned rule", also with up to four words between ("beats, rather than ties, the tuned rule").
  stem(1, "beats the rule", String.raw`beat(?:s|ing|en)?,?~(?:${GAP_WORD}~){0,4}?${RULE_NOUN}`),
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
  // The inverted passive ("Never has the tuned rule been beaten so clearly"): the negation is checked before the verb.
  stem(
    1,
    "beats the rule",
    String.raw`(?:has|have|had|is|was|were)~(?:(?:the|a|any)~)?${RULE_QUAL}(?:rules?|baselines?|CP(?:[1-3g]|\*)?)~(?:been~)?(?<v>beaten)`,
  ),
  // Synonyms (section 11 item 1, "in any form").
  stem(
    1,
    "beats the rule",
    String.raw`(?:surpass(?:es|ed|ing)?|outd(?:o|oes|id|one|oing)|outpac\w*|defeat(?:s|ed|ing)?|dominat(?:e|es|ed|ing)|tops|topped|improv(?:e|es|ed|ing)~(?:up)?on|superior~to|edg(?:e|es|ed|ing)~(?:out|past)|outclass(?:es|ed|ing)?|overt(?:ake|akes|aken|aking|ook)|(?:comes?|came|coming)~out~ahead~of|(?:wins?|won|winning)~(?:against|over)|eclips(?:e|es|ed|ing)|bests|bested|besting|trounc(?:e|es|ed|ing)|outshin(?:e|es|ing)|outshone|crush(?:es|ed|ing)|(?:pulls?|pulled|pulling)~ahead~of|(?:has|have|had|having|holds?|held|holding|gets?|got|gains?|gained)~the~upper~hand~(?:over|on|against)),?~(?:${GAP_WORD}~){0,4}?${RULE_NOUN}`,
  ),
  // "Leaves the tuned rule (far) behind", "left behind the rule".
  stem(
    1,
    "beats the rule",
    String.raw`(?:leav(?:e|es|ing)|left)~${RULE_NOUN}~(?:(?:far|well|way|clearly|firmly|comfortably)~)?(?:behind|in~the~dust)`,
  ),
  stem(1, "beats the rule", String.raw`(?:leav(?:e|es|ing)|left)~(?:(?:far|well|way)~)?behind~${RULE_NOUN}`),
  // "Its loss is lower than the tuned rule's", "the L90 was below that of the rule": the negation is checked before
  // the comparative ("its loss is not lower than the tuned rule's").
  stem(
    1,
    "beats the rule",
    String.raw`(?:loss(?:es)?|L90|errors?|misses)~(?:is|was|are|were|stays?|stayed|remains?|remained|(?:comes?|came|coming)~(?:out|in)|ends?~up|ended~up|lands?|landed|landing|sits?|sat|finish(?:es|ed)?|runs?|ran)~(?:(?:much|far|slightly|clearly|consistently|significantly|somewhat|still|even|a~bit)~)?(?<v>lower|smaller|less|below)~(?:than~)?(?:(?:that|those)~of~)?${RULE_NOUN}`,
  ),
  stem(
    1,
    "beats the rule",
    String.raw`(?:better|lower~loss(?:es)?|less~loss|smaller~loss(?:es)?|fewer~misses)~than~${RULE_NOUN}`,
  ),
  stem(
    1,
    "beats the rule",
    String.raw`(?:rules?|baselines?|CP(?:[1-3g]|\*)?)~(?:(?:always|often|usually|consistently|clearly)~)?(?<v>los(?:e|es|t|ing)~to|trail(?:s|ed|ing)?(?:~behind)?|(?:lag(?:s|ged|ging)?|falls?|fell|falling)~behind)~(?:(?:the|our|a|an)~)?(?:ensemble|network|learners?|models?|AI|Foresight|forecasts?|forecasters?)`,
  ),
  stem(
    1,
    "beats the rule",
    String.raw`(?:no|nothing)~(?:[\p{L}-]+~){0,2}(?:beats?|outperforms?|surpass(?:es)?)~(?:(?:the|our)~)?(?:ensemble|network)`,
    "always",
    false,
  ),
  stem(1, "beats the rule", String.raw`unbeaten~(?:by~)?${RULE_NOUN}`, "always", false),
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
  // 3. Forecasting, the trigger or a forecast-sized floor protects depositors (no phrase is quoted; "in any form").
  // The subject comes first, so the negation is looked for before the verb (`v`) or before the subject.
  stem(
    3,
    "protects depositors",
    String.raw`(?<s>${FORECASTER})~(?:[\p{L}'’-]+~){0,3}?(?<v>protect(?:s|ed|ing)?)~(?:(?:the|our|its|their|all|vault|lab|every)~){0,2}depositors?`,
  ),
  stem(
    3,
    "protects depositors",
    String.raw`(?<s>${FORECASTER})~(?:[\p{L}'’-]+~){0,3}?(?<v>keep(?:s|ing)?|kept)~(?:(?:the|our|its|their|all|vault|lab|every)~){0,2}depositors?~(?:safe|safer|whole|protected)`,
  ),
  stem(
    3,
    "protects depositors",
    String.raw`(?<s>${FORECASTER})~(?:[\p{L}'’-]+~){0,3}?(?<v>gives?|gave|giving|offers?|offered|provides?|provided|adds?|added|buys?|bought)~(?:(?:depositors|the|our|its|their|vault|more|better|extra|real|some)~){0,3}protection`,
  ),
  stem(
    3,
    "protects depositors",
    String.raw`depositors?~(?:(?:are|were|is|was|get|gets|got|stay|stays|stayed|remain|remains|remained|have~been|has~been|will~be|would~be)~)?(?:(?:better|more|well|fully)~)?(?<v>protected|safer?)~by~(?:(?:the|our|a|an|its)~)?(?:[\p{L}-]+~){0,2}?${FORECASTER}`,
  ),
  // The participle with what forecasts as its agent, before or after the depositors ("Protected by Foresight,
  // depositors exit sooner", "Depositors, shielded by the forecast, …"); "Not protected by the forecast, …" passes.
  stem(
    3,
    "protects depositors",
    String.raw`(?<v>${PROTECT_PARTICIPLE})~(?:(?:better|well|fully|thus)~)?by~(?:(?:the|our|a|an|its)~)?(?:[\p{L}-]+~){0,2}?${FORECASTER}~?,?~${DEP_DET}${DEPOSITORS}`,
  ),
  stem(
    3,
    "protects depositors",
    String.raw`depositors?~?,~(?:(?:all|now|thus|then)~)?(?<v>${PROTECT_PARTICIPLE})~(?:(?:better|well|fully)~)?by~(?:(?:the|our|a|an|its)~)?(?:[\p{L}-]+~){0,2}?${FORECASTER}`,
  ),
  // Item 3 in other words, counted only with what forecasts (or "it") as the agent ("With Foresight, depositors are
  // better protected", "Depositors, thanks to Foresight, are protected", "Depositors' exits are protected by the
  // ensemble", "It shields depositors", "the forecast guards lenders", "Foresight is a shield for depositors", "the
  // forecast reduces stuck time"). After the stems above, so an exempt match of theirs ("No forecast protects
  // depositors …") covers these.
  stem(
    3,
    "protects depositors",
    String.raw`depositors?['’]?(?:~(?:exits?|funds?|money|assets|deposits|withdrawals?|liquidity))?(?:~?,[^,.;:!?\n]{1,80},)?~(?<v>are|were|is|was|gets?|got|stays?|stayed|remains?|remained|will~be|would~be|have~been|has~been)~(?:(?:better|more|well|fully|much)~)?(?:protected|safer|safe|safeguarded|shielded|sheltered|guarded)`,
    "forecaster-agent",
    true,
    { agent: "passive" },
  ),
  stem(3, "protects depositors", String.raw`(?<v>${PROTECT_VERB})~${DEP_DET}${DEPOSITORS}`, "forecaster-agent", true, { agent: "active" }),
  stem(
    3,
    "protects depositors",
    String.raw`(?<v>keep(?:s|ing)?|kept)~${DEP_DET}${DEPOSITORS}['’]?~(?:funds?|money|assets|deposits|exits?|withdrawals?)~(?:safe|safer|whole|protected)`,
    "forecaster-agent",
    true,
    { agent: "active" },
  ),
  stem(
    3,
    "protects depositors",
    String.raw`(?<v>mak(?:e|es|ing)|made|keep(?:s|ing)?|kept)~${DEP_DET}${DEPOSITORS}~(?:(?:much|far|a~lot|more|better)~)?(?:safer|safe|protected|whole|liquid|solvent|afloat)`,
    "forecaster-agent",
    true,
    { agent: "active" },
  ),
  // "A shield for depositors": the article starts the match, so "is not a shield" reads as negated and "no shield"
  // leaves "no" just before the match.
  stem(
    3,
    "protects depositors",
    String.raw`(?:(?:an?|the|our|any|some)~)?(?:(?:real|true|reliable|strong|kind~of)~)?(?:shield|safeguard|safety~net|guard|protection)~for~${DEP_DET}${DEPOSITORS}`,
    "forecaster-agent",
    true,
    { agent: "active" },
  ),
  // "Reduces (depositors') stuck time (for depositors)": stuck time is what protection is measured in.
  stem(
    3,
    "protects depositors",
    String.raw`(?<v>reduc(?:e|es|ed|ing)|cut(?:s|ting)?|lower(?:s|ed|ing)?|shorten(?:s|ed|ing)?)~(?:(?:the|their|depositors['’]?|users['’]?)~){0,2}stuck~?(?:time|minutes?)(?:~for~${DEP_DET}${DEPOSITORS})?`,
    "forecaster-agent",
    true,
    { agent: "active" },
  ),
  // "Gets depositors out faster", "lets depositors exit sooner": a quicker exit is protection in other words.
  stem(
    3,
    "protects depositors",
    String.raw`(?<v>gets?|got|getting|lets?|letting|helps?|helped|helping)~${DEP_DET}${DEPOSITORS}~(?:to~)?(?:out|exit|leave|withdraw|get~out)~(?:(?:much|far|a~lot|a~bit)~)?(?:faster|sooner|earlier|quicker|more~quickly)`,
    "forecaster-agent",
    true,
    { agent: "active" },
  ),
  // "Depositors wait less (thanks to the forecast)", "depositors exit sooner with Foresight", "With Foresight,
  // depositors get their money back sooner", and stuck time that falls ("Thanks to the network, stuck time falls"):
  // intransitive, so the agent is an instrumental phrase before or after the verb, read as a passive's.
  stem(
    3,
    "protects depositors",
    String.raw`depositors?~(?:(?:can|could|now|then|all)~)?(?<v>wait(?:s|ed|ing)?|exit(?:s|ed|ing)?|leave|left|leaves|withdraw(?:s|n)?|withdrew|get~out|got~out|(?:are|were|get|got|stay|stayed)~stuck|(?:gets?|got)~(?:their~)?(?:money|funds?|assets|deposits|cash)~(?:back|out))~(?:(?:much|far|a~lot|a~bit|slightly)~)?(?:less|shorter|faster|sooner|earlier|quicker|more~quickly)`,
    "forecaster-agent",
    true,
    { agent: "passive" },
  ),
  stem(
    3,
    "protects depositors",
    String.raw`stuck~?(?:time|minutes?)~(?:(?:is|was|are|were|gets?|got|has~been|have~been)~)?(?:(?:much|far|sharply|clearly|steadily)~)?(?<v>falls?|fell|fallen|falling|drops?|dropped|dropping|shrinks?|shrank|shrunk|declines?|declined|decreases?|decreased|goes~down|went~down|gone~down|reduced|lowered|shortened)`,
    "forecaster-agent",
    true,
    { agent: "passive" },
  ),
  // 5. FR-level twin wording before spec section 10 passes (R12).
  stem(5, "Bit-exact twin", String.raw`bit~?(?:exact|identical|for~?bit)~(?:[\w.]+~){0,2}twins?`, "r12-open", false),
  stem(
    5,
    "Bit-exact twin",
    String.raw`twins?~(?:(?:that|which)~)?(?:is|are|was|were|being|stays?)~bit~?(?:exact|identical|for~?bit)`,
    "r12-open",
    false,
  ),
  stem(5, "recomputed locally", String.raw`re~?(?:comput|calculat)\w*~locally`, "r12-open", false),
  // 6-7.
  rule(6, "Solves D9"),
  stem(6, "Solves D9", String.raw`(?:solv(?:e|es|ed|ing)|resolv(?:e|es|ed|ing)|fix(?:es|ed|ing)?)~(?:(?:the|a)~)?D9`),
  stem(6, "Solves D9", String.raw`(?:clos(?:e|es|ed|ing)|eliminat(?:e|es|ed|ing)|remov(?:e|es|ed|ing))~(?:(?:the|a)~)?D9`),
  stem(
    6,
    "Solves D9",
    String.raw`D9(?:~(?:gap|problem|blind~spot))?(?:~?[,:])?~(?:(?:is|was|gets|got|has~been|is~now|now)~)?(?:solved|fixed|resolved|closed|eliminated|removed)`,
  ),
  rule(7, "Independent audit"),
  stem(7, "Independent audit", String.raw`independent(?:ly)?~audit\w*`),
  stem(7, "Independent audit", String.raw`(?:third~party|external(?:ly)?)~audit\w*`),
  stem(7, "Independent audit", String.raw`audit(?:ed|s)?~(?:independently|externally)`),
  stem(7, "Independent audit", String.raw`audit\w*~by~(?:(?:an?|the)~)?(?:third~party|external|independent)`),
  // 8. Earlier warning; anticipation.
  rule(8, "Earlier warning"),
  rule(8, "anticipates"),
  rule(8, "ahead of the crunch"),
  stem(8, "Earlier warning", String.raw`earl(?:y|ier)~warnings?`),
  stem(8, "Earlier warning", String.raw`warn(?:s|ed|ing)?~(?:(?:depositors|users|curators|us|the~vault)~)?early`),
  stem(8, "Earlier warning", String.raw`fore~?warn\w*`),
  stem(8, "Earlier warning", String.raw`(?:an?|early|any|some|the)~heads?~ups?`),
  stem(8, "Earlier warning", String.raw`heads?~ups?~(?:(?:well|just|minutes|hours?|long)~)?(?:before|ahead)`),
  stem(
    8,
    "Earlier warning",
    String.raw`predict(?:s|ed|ing)?~(?:(?:the|a|each|every|any|most)~)?(?:crunch(?:es)?|locks?|supply~runs?|runs?|onsets?)~(?:(?:well|just|minutes|hours?|long)~)?(?:before|ahead)`,
  ),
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
  stem(9, "earns authority", String.raw`earn(?:s|ed|ing|t)?~(?:(?:its|the|their|a)~)?(?:right|license|licence|mandate)~to`),
  stem(9, "authority is earned", String.raw`authority~(?:is|was|gets|got|has~been|must~be|can~be)~earned`),
  // 10. The AI sees supply runs.
  rule(10, "learns to see"),
  rule(10, "sees supply runs"),
  rule(10, "AI sees"),
  stem(10, "learns to see", String.raw`learn(?:s|ed|ing|t)?~to~see`),
  stem(
    10,
    "AI sees",
    String.raw`AI~(?:(?:is|was|can|could|will|does|did)~)?(?:see|sees|saw|seeing|seen|spots?|spotting|detects?|detecting|notic(?:e|es|ed|ing))`,
  ),
  // A subject that sees ("it sees the supply runs", "the network detects supply runs"); the gerund "seeing supply runs
  // is engineering" is not a claim.
  stem(
    10,
    "sees supply runs",
    String.raw`(?:sees|saw|spots|spotted|detects|detected|notices|noticed)~(?:(?:the|a|those|these|other~lenders['’]?)~)?supply~runs?`,
  ),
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
  stem(13, "Pre-registered on chain", String.raw`pre~?regist(?:ered|ration|ering)~on~?(?:the~)?chain`),
  stem(
    13,
    "Pre-registered on chain",
    String.raw`(?:pre~?regist\w*|committed|locked|recorded|published)~on~?(?:the~)?chain(?:~[\p{L}-]+){0,4}[,;]?~(?:so|thus|therefore|hence|which~(?:proves|confirms|shows))~(?:that~)?(?:(?:the|our|its|this)~)?(?:results?|claims?|findings?|skill|edge|verdict)~(?:is|are|was|were|has~been|have~been)~(?:confirmed|proven|proved|verified|established)`,
    "always",
    false,
  ),
  // 14. Older-configuration numbers without their study label.
  rule(14, "1.131", "unlabelled"),
  rule(14, "1.254", "unlabelled"),
  rule(14, "1.286", "unlabelled"),
  rule(14, "4–13% worse", "unlabelled"),
  rule(14, "0.704", "unlabelled"),
  rule(14, "0.870", "unlabelled"),
  rule(14, "about 30%", "unlabelled"),
  rule(14, "702 episodes, 402 clusters", "unlabelled"),
  stem(14, "4–13% worse", String.raw`4~(?:to|and)~13~?(?:%|percent|per~cent)~worse`, "unlabelled", false),
  stem(14, "about 30%", String.raw`about~30~?(?:%|percent|per~cent)`, "unlabelled", false),
  stem(14, "702 episodes, 402 clusters", String.raw`702~episodes~?[,;]?~(?:and~)?402~clusters`, "unlabelled", false),
  // The same ratios rounded to two decimals, as bare ratios in prose (ROUNDED_14).
  ...(
    [
      ["0.870", "0\\.87"],
      ["0.704", "0\\.70"],
      ["1.131", "1\\.13"],
      ["1.254", "1\\.25"],
      ["1.286", "1\\.29"],
    ] as const
  ).map(([phrase, shown]) => stem(14, phrase, rounded14(shown), "unlabelled", false, { prose: true, ratio: true })),
  // Every item-14 ratio, full or rounded, written as a multiple of the rule ("1.25× the tuned rule", "1.254x the
  // rule"): the unit that makes a bare rounded number another quantity is here the ratio itself.
  ...(
    [
      ["0.870", "0\\.870?"],
      ["0.704", "0\\.70(?:4)?"],
      ["1.131", "1\\.13(?:1)?"],
      ["1.254", "1\\.25(?:4)?"],
      ["1.286", "1\\.(?:29|286)"],
    ] as const
  ).map(([phrase, shown]) =>
    stem(
      14,
      phrase,
      String.raw`(?<![\d.,])(?<![+−±-]\s?)${shown}0*~?(?:[x×]|times)~(?:(?:that|those)~of~)?${RULE_NOUN}`,
      "unlabelled",
      false,
    ),
  ),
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
  stem(
    0,
    "beats the bot",
    String.raw`beat(?:s|ing|en)?~(?:(?:the|a)~)?(?:(?:team['’]?s|reallocation|Morpho['’]?s|allocator['’]?s)~)?(?:bots?|Equalize)`,
  ),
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
  stem(0, "≈ 11 bp", String.raw`(?<![\d.,])0?\.11~?(?:pp|percentage~points?)`, "always", false),
  // "Liquidity per run": "Quote no run count: the 32,768 runs per fuzzer ... have no recorded command or log".
  stem(
    0,
    "32,768 runs",
    String.raw`32[,.   ]?768~(?:(?:fuzz(?:ing|er)?|deterministic|property|random)~){0,2}(?:runs?|cases?|iterations?|seeds?)`,
    "always",
    false,
    {
      name: "run-count",
      note: 'spec §11 "Liquidity per run": quote no fuzz-run count until its run is recorded under reports/ with the command (32,768 has none)',
    },
  ),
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
 * beat", "no longer beats", "chose not to anticipate", "gives no early warning", "fails to beat", "its failure to
 * beat"): the negation word, then at most one auxiliary or "to", then the stem; or "fail(s/ed/ing) to" / "failure to"
 * (so that under a denying lead-in, "nobody can say it fails to beat …", the double negation affirms). Matched against
 * the text just before the stem, with emphasis and wraps as spaces.
 */
const DIRECT_NEGATION =
  /(?:(?:\b(?:not|never|cannot|neither|nor|without|no(?:\s+longer)?)|n['’]t)\s+(?:(?:does|do|did|can|could|will|would|shall|should|may|might|must|is|was|are|were|be|been|being|has|have|had|to)\s+)?|\b(?:fail(?:s|ed|ing)?|failure)\s+to\s+)(?:(?:as|about|doing|done|any|even|ever|yet|quite|much)\s+){0,2}$/iu;
/** "Nor does it beat", "neither did the ensemble beat": an inverted negation with its subject. */
const INVERTED_NEGATION =
  /\b(?:nor|neither)\s+(?:does|do|did|can|could|will|would|is|was|are|were|has|have|had)\s+(?:it|they|this|that|the\s+[\p{L}-]+)\s+$/iu;
/** "Neither reacting alone nor the forecast beats …": "nor" and a subject of at most three words, after "neither". */
const NEITHER_NOR = /\bneither\b.*\bnor\s+(?:[\p{L}'’-]+\s+){1,3}$/iu;
/** A question: "whether" within four words before the stem ("the test is whether a learner can do better …"). */
const QUESTION = /\bwhether(?:\s+[\p{L}'’-]+){0,4}\s+$/iu;
/** "Not evidence of", "no evidence that the forecast …": the claim is denied, within three words before the stem. */
const NOT_EVIDENCE =
  /\b(?:not|no|never)\s+(?:(?:any|an?|the|enough|real|clear)\s+)?(?:evidence|proof|sign|indication)\s+(?:of|that)\s+(?:[\p{L}'’-]+\s+){0,3}$/iu;
/**
 * Idioms that look like negations and affirm ("not only does it beat", "never fails to beat", "did not fail to beat",
 * "didn't fail to beat", "cannot deny").
 */
const AFFIRMING =
  /\b(?:not\s+(?:only|just|merely|simply|surprisingly)|no\s+(?:wonder|doubt|question)|without\s+(?:exception|fail|doubt|question)|never\s+(?:fail|stop|ceas)\w*|not\s+(?:(?:ever|once)\s+)?fail\w*|(?:cannot|can['’]?t|can\s+not)\s+deny)\b|n['’]t\s+(?:(?:ever|once)\s+)?fail\w*/iu;
/** Saying verbs, for the denying lead-ins below. */
const SAY = String.raw`(?:say|says|said|saying|claim|claims|claimed|claiming|suggest|suggests|suggested|think|argue|argues|argued|state|states|stated|write|writes|wrote|written|conclude|concluded|believe|assert|asserted|pretend|maintain|tell|know)`;
/**
 * A lead-in that denies what follows it in its clause ("it would be wrong to say …", "it is false that …", "nobody
 * can say whether …", "no one would claim …", "one could hardly say …", "only a fool would say …", "never say …",
 * "we do not claim …", "not to be said …", "nothing in these results shows that …"). A stem under it passes unless it
 * is negated itself: then the two negations affirm ("it would be wrong to say it does not beat …").
 */
const DENIAL_SRC = [
  String.raw`(?:wrong|false|untrue|incorrect|mistaken|misleading|unfair|absurd|silly|ridiculous|foolish|naive|nonsense|unfounded|unwarranted|a\s+mistake|an\s+error|a\s+myth|not\s+(?:true|right|correct|accurate|fair|the\s+case|so))\s+(?:to\s+${SAY}|that)`,
  String.raw`(?:nobody|no\s+one|no-one|none\s+of\s+us)\s+(?:(?:can|could|would|will|should|may|might|shall)\s+)?(?:(?:yet|really|honestly|seriously|fairly|reasonably|ever)\s+)?${SAY}`,
  String.raw`impossible\s+(?:that|to\s+${SAY})`,
  String.raw`hard\s+to\s+(?:argue|claim|maintain)\s+that`,
  String.raw`hardly\s+(?:be\s+)?${SAY}`,
  String.raw`only\s+an?\s+(?:fool|cynic|zealot|optimist|salesman)\s+(?:would|could|will|might)\s+${SAY}`,
  String.raw`not\s+to\s+be\s+(?:said|claimed|written|stated)`,
  String.raw`(?:must|should|may|can|shall)\s+not\s+be\s+(?:said|claimed|written|stated)`,
  String.raw`never\s+(?:to\s+be\s+)?${SAY}`,
  String.raw`(?:do|does|did|must|should|will|would|can|may|shall)\s+not\s+${SAY}`,
  String.raw`(?:don['’]t|doesn['’]t|didn['’]t|won['’]t|can['’]t|cannot|mustn['’]t|shouldn['’]t|wouldn['’]t)\s+${SAY}`,
  String.raw`nothing\b(?:\s+[^\s;:]+){0,8}?\s+(?:shows?|showed|shown|proves?|proved|proven|suggests?|indicates?|establish(?:es|ed)?|supports?|means?|implies)\s+that`,
].join("|");
const DENIAL = new RegExp(String.raw`\b(?:${DENIAL_SRC})\b`, "iu");
/** The same lead-in ending in ":" ("Not to be said:", "Never say:"): it heads a list and governs the whole sentence. */
const DENIAL_LIST = new RegExp(String.raw`\b(?:${DENIAL_SRC})[\s*_]*:`, "iu");
/**
 * An answer "No" that closes: the end of the text or of the paragraph (group 1), or a mark (group 2): ",", ".", ":",
 * ";", "!", a table border or a closing bracket. "No doubt", "No question" and "Nope" are not answers.
 */
const ANSWER_NO = /^no[*_]*[ \t]*(?:(\r?\n[ \t>]*\r?\n|\s*$)|([,.:;!|)\]]))/iu;
/** "No it does not", "No, it doesn't": "No" and a negated clause about the subject. */
const ANSWER_NO_NEGATED =
  /^no[*_]*,?[ \t]+(?:it|they|this|that|the\s+[\p{L}-]+)\s+(?:does|do|did|is|are|was|were|has|have|had|can|could|would|will)(?:\s+not\b|n['’]t\b|\s+never\b)/iu;
/**
 * The clause after "No," / "No." that answers yes after all ("No, it does.", "No. It did, by far.", "No, the ensemble
 * does."): a subject and an auxiliary, not negated, closing the clause or followed by a claim word.
 */
const ANSWER_YES_AFTER =
  /^[\s*_]*(?:it|they|this|that|we|the\s+[\p{L}-]+)\s+(?:did|does|do|has|have|had|was|were|is|are|can|could|would|will)(?!\s*(?:not\b|n['’]t|never\b))(?:\s*(?:[.,;:!|)]|$)|\s+(?:so|indeed|too|beat\w*|outperform\w*|surpass\w*|better|protect\w*|anticipat\w*)\b)/iu;
/**
 * A claim word in the clause after "No" and its mark ("No: it crushes it.", "No. It beats it easily."): it answers
 * yes unless the clause negates it first or the rule is its subject ("No: the rule wins.").
 */
const CLAIM_WORD =
  /(?<![\p{L}\p{N}])(?:beat\w*|win|wins|winning|won|outperform\w*|ahead|better|crush\w*|surpass\w*|eclips\w*|best|bests|bested|besting|trounc\w*|outshin\w*|outshone)(?![\p{L}\p{N}])/giu;
/** A later clause that answers a "whether" with yes ("whether it would beat the tuned rule, and it did"). */
const AFFIRMED_AFTER =
  /(?:,|;|\band\b|\bbut\b|\bwhich\b)\s*(?:it|they|this|that|the\s+[\p{L}-]+|we\s+(?:found|saw|showed)\s+(?:that\s+)?it)\s+(?:did|does|do|has|have|had|was|were|is|are|can|could|would|will)\b(?!\s*(?:not\b|n['’]t|never\b))/iu;

/**
 * A study label: the study or configuration a number comes from. Red-team tags ([RT2 …]) are deliberately absent:
 * their numbers count only once P6 has reproduced them into prereg_numbers.json (spec v1.2, source tags). A "v1"/"v2"
 * inside a name ("morpho-vault-v2", "vault v2") is not a label. "O2" is the on-chain TickContinue test (build plan O2,
 * shown as "On-chain test, O2"); only a capital O and 2 standing alone count, never "o2", "O20", "CO2" or "spike-O2".
 */
export const STUDY_LABEL =
  /(?<![\w/.…-])S0\.(?:1[a-e]?|2|3)(?![\w-]|\.\d)|(?<![\w/.…-])O2(?![\w-]|\.\d)|(?<![\w/.…-]|[Vv]ault[\s-])v(?:1(?:\.1)?|2)(?![\w-]|\.\d)|\[(?:C|FL|S01)\b[^\]]*\]/;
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

/**
 * An HTML comment as a browser ends it: `<!-->` and `<!--->` are empty comments, and `--!>` closes one as `-->` does
 * (the text after either is shown).
 */
const COMMENT_BODY = String.raw`(?:-?>|[\s\S]*?--!?>)`;
/** Where a comment opened on an earlier line closes: its first `-->` or `--!>`. */
const COMMENT_CLOSE = /--!?>/;

/**
 * The lines of an HTML page that hold its script and style (code: 1.25 there is a CSS size, not item 14's ratio). Tags,
 * comments and blanked blocks keep their newlines, so these line numbers hold in `htmlText`'s output too.
 */
function htmlCodeLines(text: string): Set<number> {
  const lines = new Set<number>();
  for (const m of text.matchAll(/<(script|style)\b[\s\S]*?<\/\1\s*>/gi)) {
    const first = (text.slice(0, m.index ?? 0).match(/\n/g) ?? []).length;
    const last = first + (m[0].match(/\n/g) ?? []).length;
    for (let i = first; i <= last; i++) lines.add(i);
  }
  return lines;
}

/** Tags out (alt and title text kept); script and style kept for the phrase check, dropped for the numbers check. */
function htmlText(text: string, dropCode: boolean): string {
  let t = text.replace(new RegExp(`<!--${COMMENT_BODY}`, "g"), (m) => (MARKUP_MARKER.test(m.trim()) ? m : blank(m)));
  if (dropCode) t = t.replace(/<(script|style)\b[\s\S]*?<\/\1\s*>/gi, blank);
  return t.replace(/<[^>\n]*>/g, (m) => tagReplacement(m));
}

/** Inline code spans of one line (a run of backticks up to the same run), each character replaced by U+0001. */
export function maskInlineCode(line: string): string {
  return line.replace(/(?<!`)(`+)(?!`)(.*?[^`])\1(?!`)/g, (m) => "\u0001".repeat(m.length));
}

/**
 * A `<!--` that opens a Markdown comment: not backslash-escaped (an odd run of backslashes before it, as in `\<!--`,
 * makes it the text "<!--").
 */
const COMMENT_OPEN = String.raw`(?<=(?:^|[^\\])(?:\\\\)*)<!--`;

/** The index of the first unescaped `<!--` in `s` at or after `from`, or -1. */
function commentOpenAt(s: string, from = 0): number {
  const re = new RegExp(COMMENT_OPEN, "g");
  re.lastIndex = from;
  return re.exec(s)?.index ?? -1;
}

/** One line with its closed `<!-- … -->` comments blanked, except inside inline code (which shows them as text). */
function stripInlineComments(line: string, by: string): string {
  const masked = maskInlineCode(line);
  let out = "";
  let last = 0;
  for (const m of masked.matchAll(new RegExp(`${COMMENT_OPEN}(?:-?>|.*?--!?>)`, "g"))) {
    out += line.slice(last, m.index) + by;
    last = (m.index ?? 0) + m[0].length;
  }
  return out + line.slice(last);
}

/**
 * Multi-line HTML comments in Markdown, which render as nothing, where Markdown hides them: a `<!--` at the start of
 * a line (indented at most three spaces) up to the first line holding `-->` (an HTML block), or a `<!--` mid-line that
 * a `-->` closes before the paragraph ends (inline HTML). A `<!--` inside inline code or a fenced block is text, and no
 * comment may reach a fence line: if one would, the `<!--` is read as text and everything stays linted. The hidden
 * lines become a single separator character, so a phrase written around the comment still matches and no line moves.
 * A comment that holds a claims-lint marker is left alone, so a malformed marker is still reported.
 */
function blankMultilineComments(text: string): string {
  const lines = text.split("\n");
  const n = lines.length;
  // Fences on the original lines (a fence line and every line inside a fenced block).
  const fenced = new Array<boolean>(n).fill(false);
  let fence: string | null = null;
  for (let i = 0; i < n; i++) {
    const f = FENCE.exec(lines[i]);
    if (fence !== null) {
      fenced[i] = true;
      if (f && f[1] === fence) fence = null;
    } else if (f) {
      fenced[i] = true;
      fence = f[1];
    }
  }
  for (let i = 0; i < n; i++) {
    if (fenced[i]) continue;
    const vis = stripInlineComments(maskInlineCode(lines[i]), "");
    const openVis = commentOpenAt(vis);
    if (openVis < 0) continue;
    // The same `<!--` in the line as written (closed comments before it were removed from `vis`).
    const before = vis.slice(0, openVis);
    let open = -1;
    for (let k = commentOpenAt(lines[i]); k >= 0; k = commentOpenAt(lines[i], k + 1)) {
      if (stripInlineComments(maskInlineCode(lines[i].slice(0, k)), "") === before) {
        open = k;
        break;
      }
    }
    if (open < 0 || /claims-lint/.test(lines[i].slice(open))) continue;
    const block = /^ {0,3}$/.test(lines[i].slice(0, open)); // an HTML block: blank lines do not end it
    let close = -1;
    let closeLen = 0;
    let j = i + 1;
    for (; j < n; j++) {
      if (fenced[j]) break;
      if (!block && lines[j].trim() === "") break;
      const c = COMMENT_CLOSE.exec(lines[j]);
      if (c) {
        close = c.index;
        closeLen = c[0].length;
        break;
      }
    }
    if (close < 0) continue; // not a comment in Markdown: the `<!--` shows as text
    lines[i] = lines[i].slice(0, open);
    for (let k = i + 1; k < j; k++) lines[k] = "~";
    lines[j] = "~" + " ".repeat(close + closeLen - 1) + lines[j].slice(close + closeLen);
    i = j - 1; // the closing line may open another comment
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

/** Letters that render blank and can stand in for a space (Hangul fillers, the Braille blank). */
const BLANK_LETTERS = /[ᅟᅠ⠀ㅤﾠ]/gu;
/** Characters that render as nothing: every format character and every default-ignorable code point. */
const INVISIBLE = /[\p{Cf}\p{Default_Ignorable_Code_Point}]/gu;

/**
 * The text phrases are matched against: blank-looking letters as spaces, invisible characters (format and
 * default-ignorable: zero-width characters, soft hyphens, direction marks and isolates, invisible operators, tag
 * characters) dropped, NFKD (full-width and mathematical letters, ligatures, compatibility forms), combining marks
 * dropped (so "béats" reads "beats"), look-alike letters mapped to Latin. A scratch copy: numbers, labels and hashes
 * keep the shown text.
 */
export function matchText(line: string): string {
  return line
    .replace(BLANK_LETTERS, " ")
    .replace(INVISIBLE, "")
    .normalize("NFKD")
    .replace(/\p{M}+/gu, "")
    .normalize("NFC")
    .replace(HOMOGLYPH_RE, (c) => HOMOGLYPHS[c] ?? c)
    .replace(INVISIBLE, "");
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
      .replace(/!?\[([^\]\n]*)\]\[[^\]\n]*\]/g, "$1"); // [text][ref] -> text
    t = stripInlineComments(t, " ") // a comment inside a line of prose renders as nothing (in inline code it shows)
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

/**
 * The sentence around a match inside one table cell: back to the previous sentence end (".", "!" or "?", closing
 * quotes, brackets or emphasis allowed before the space), table cell border or blank line, forward to the next.
 */
function cellSentenceAt(text: string, start: number, end: number): [number, number] {
  const stop = /[.!?]["'”’)\]*_]*(?:\s|$)|\||\n[ \t>]*\n/g;
  let b = 0;
  for (const m of text.slice(0, start).matchAll(stop)) b = (m.index ?? 0) + m[0].length;
  const e = text.slice(end).search(stop);
  return [b, e < 0 ? text.length : end + e + 1];
}

/** "probation" is allowed only next to the measured weight (spec section 11 item 2). */
function givesMeasuredWeight(sentence: string): boolean {
  return /weight/i.test(sentence) && /(?<![\w.])0\.\d+/.test(sentence);
}

/** What forecasts, as a word (item 3's agents). */
const FORECASTER_WORD = String.raw`(?:Foresight|forecast\w*|predict\w*|trigger\w*|pok(?:e|es|ed|ing)|network|ensemble|learners?|models?|Hedge|ESN|AI)`;
const FORECASTER_G = new RegExp(String.raw`(?<![\p{L}\p{N}])${FORECASTER_WORD}(?![\p{L}\p{N}])`, "giu");
/** "With / thanks to / because (of) / through / via / by / under / in" and what forecasts (or "it") within three words. */
const INSTRUMENT_G = new RegExp(
  String.raw`(?<![\p{L}\p{N}])(?:with|thanks\s+to|because(?:\s+of)?|through|via|owing\s+to|due\s+to|using|under|by|in)\s+(?:(?:[\p{L}\p{N}'’-]+\s+){0,3}?${FORECASTER_WORD}|it)(?![\p{L}\p{N}])`,
  "giu",
);
/** A negation just before a forecaster or its phrase: "not by the forecast", "no forecast", "not the forecast". */
const DENIED_BEFORE =
  /(?:\b(?:not|never|no|nor|neither|without)|n['’]t)\s+(?:(?:even|by|with|from|through|via|thanks\s+to|because\s+of|the|a|an|our|its|their|any|this|that)\s+){0,3}$/iu;
/** "<forecaster> does not": a negated verb right after it. */
const DENIED_AFTER =
  /^\s+(?:[\p{L}'’-]+\s+){0,2}?(?:does|do|did|can|could|will|would|is|was|are|were|has|have|had)(?:\s+not\b|n['’]t\b|\s+never\b)/iu;

/** Emphasis, code ticks, quotes and wraps as single spaces. */
function flat(s: string): string {
  return s.replace(/[*_>\x60~\\\s"“”‘’]+/g, " ");
}

/** A forecaster named in `seg` that no negation denies ("no forecast", "not the forecast", "the forecast does not"). */
function undeniedForecaster(seg: string): boolean {
  for (const m of seg.matchAll(FORECASTER_G)) {
    const at = m.index ?? 0;
    const before = seg.slice(0, at);
    if (DENIED_BEFORE.test(before) && !AFFIRMING.test(before.split(/\s+/).slice(-4).join(" "))) continue;
    if (DENIED_AFTER.test(seg.slice(at + m[0].length))) continue;
    return true;
  }
  return false;
}

/**
 * An instrumental phrase in `seg` that names what forecasts (or "it") and is not denied ("not by the forecast", "with
 * no forecast").
 */
function instrumentIn(seg: string): boolean {
  for (const m of seg.matchAll(INSTRUMENT_G)) {
    const at = m.index ?? 0;
    if (DENIED_BEFORE.test(seg.slice(0, at))) continue;
    // "With no forecast", "under no forecast": the phrase itself denies the forecaster.
    if (/(?<![\p{L}\p{N}])(?:no|not|never|without)(?![\p{L}\p{N}])/iu.test(m[0])) continue;
    if (DENIED_AFTER.test(seg.slice(at + m[0].length))) continue;
    return true;
  }
  return false;
}

/**
 * Whether what forecasts is the agent of item 3's sentence-scoped form at [start, end) whose verb starts at `verb`
 * (in this repo's judge-facing docs "it" is Foresight):
 * - for either voice, an instrumental phrase before the verb in its sentence ("With Foresight, …", "Depositors, thanks
 *   to Foresight, are …", "Because the trigger acts …");
 * - active: the subject, i.e. the words of the verb's clause before it (back to ";", ":", "(" or the sentence start),
 *   after its last comma, or before its first comma when an inserted ", … ," phrase ends just before the verb; "it"
 *   as that subject's first word or within three words before the verb, or "this" / "that" just before the verb;
 * - passive: "by / with / thanks to …" the forecaster after the verb, in its clause.
 * A denied forecaster is no agent ("not by the forecast", "no forecast", "the forecast does not").
 */
export function forecasterAgent(
  text: string,
  start: number,
  end: number,
  verb = start,
  voice: "active" | "passive" = "active",
): boolean {
  const [b, e] = cellSentenceAt(text, start, end);
  const before = flat(text.slice(b, Math.max(b, verb)));
  if (instrumentIn(before)) return true;
  if (voice === "passive") return instrumentIn(flat(text.slice(end, e)).split(/[;:]/)[0] ?? "");
  const clause = (before.split(/[;:()]\s*/).pop() ?? before).replace(/^[\s\-+#\d.)]+/, "");
  const parts = clause.split(",");
  const last = parts[parts.length - 1] ?? "";
  const subject = /\p{L}/u.test(last) ? last : (parts[0] ?? "");
  if (undeniedForecaster(subject)) return true;
  return (
    /^\s*it\b/i.test(subject) || /\bit\s+(?:[\p{L}'’-]+\s+){0,2}$/iu.test(subject) || /\b(?:this|that)\s+$/i.test(subject)
  );
}

/** A number's context for item 14's rounded ratios: a ratio, a loss or the rule, or a ratio of two predictors. */
const RATIO_CONTEXT =
  /(?<![\p{L}\p{N}])(?:ratios?|loss(?:es)?|L90|pinball|rules?|baselines?|benchmarks?|CP(?:[1-3g]|\*)?|FROZEN)(?![\p{L}\p{N}])|(?<![\p{L}\p{N}])(?:model|network|ensemble|ESN|LIN|HALLA|CP\w*\*?)\s*\/\s*\p{L}/iu;

/** One line of the matched text. */
function matchedLine(s: Structure, line: number): string {
  const from = s.lineStart[line];
  const to = line + 1 < s.lineStart.length ? s.lineStart[line + 1] - 1 : s.visible.length;
  return s.visible.slice(from, to);
}

/**
 * Whether a match is about a ratio, a loss or the rule: in prose, its sentence; in a table row, its own cell, the
 * row's first cell or its column's header cell.
 */
function aboutRatio(s: Structure, start: number, end: number, line: number): boolean {
  if (!s.isTable[line]) return RATIO_CONTEXT.test(sentenceAt(s.visible, start, end));
  const row = matchedLine(s, line);
  const col = (row.slice(0, start - s.lineStart[line]).match(/\|/g) ?? []).length;
  const cells = row.split("|");
  const parts = [cells[col] ?? "", cells[1] ?? ""];
  const head = s.tableHead[line];
  if (head >= 0 && head !== line) parts.push(matchedLine(s, head).split("|")[col] ?? "");
  return parts.some((p) => RATIO_CONTEXT.test(p));
}

/** The sentence up to `start`: back to the previous ". ", "! ", "? " or blank line, emphasis and wraps as spaces. */
function sentenceBefore(text: string, start: number): string {
  const para = text.lastIndexOf("\n\n", start);
  const before = text.slice(Math.max(para < 0 ? 0 : para, start - 240), start).replace(/[*_>\x60~|\\\s]+/g, " ");
  return before.split(/[.!?]\s/).pop() ?? before;
}

/** The sentence from `end` on: up to the next ". ", "! ", "? ", table cell border or blank line, and its last mark. */
function sentenceAfter(text: string, end: number): { rest: string; mark: string; next: number } {
  const tail = text.slice(end);
  const m = /[.!?](?=[\s*_)\]"'”’]|$)|\n[ \t>]*\n|\|/.exec(tail);
  if (!m) return { rest: tail, mark: "", next: text.length };
  return { rest: tail.slice(0, m.index), mark: m[0].trim(), next: end + m.index + m[0].length };
}

/**
 * A stem inside a sentence that ends in "?": true if the answer that follows is "No" closed by the end of the text or
 * paragraph or by a mark (ANSWER_NO), unless the clause after the mark answers yes (ANSWER_YES_AFTER), or "No" and a
 * negated clause (ANSWER_NO_NEGATED): the README's "Does the network alone do better than a well-tuned conformal
 * rule? No". False otherwise ("Did it not outperform the tuned rule? It did.", "… ? No doubt it does.", "… ? No
 * question.", "… ? No, it does."); null if the sentence is not a question.
 */
export function questionAnsweredNo(text: string, end: number): boolean | null {
  const after = sentenceAfter(text, end);
  if (after.mark !== "?") return null;
  const answer = text.slice(after.next).replace(/^[\s|*_>#:"'“”‘’()\[\]–—-]+/u, "");
  if (ANSWER_NO_NEGATED.test(answer)) return true;
  const no = ANSWER_NO.exec(answer);
  if (!no) return false;
  if (no[1] !== undefined) return true; // "No" ends the text or the paragraph
  const rest = answer.slice(no[0].length);
  return !ANSWER_YES_AFTER.test(rest) && !claimsAfterNo(rest);
}

/**
 * Whether the clause after "No" and its mark (up to the end of its sentence, its table cell or its paragraph) holds a
 * claim word (CLAIM_WORD) that the clause does not negate first and whose subject is not the rule: "No: it crushes
 * it." and "No. It beats it easily." answer yes; "No: worse, not better." and "No: the rule wins." do not.
 */
export function claimsAfterNo(rest: string): boolean {
  const clause = flat(rest.split(/[.!?](?=[\s*_)\]"'”’]|$)|\n[ \t>]*\n|\|/)[0] ?? "");
  for (const m of clause.matchAll(CLAIM_WORD)) {
    const before = clause.slice(0, m.index ?? 0);
    if (/^best$/i.test(m[0]) && /\bat\s+$/i.test(before)) continue; // "at best"
    if (/(?:\b(?:not|never|no|nor|neither|without|cannot|hardly)\b|n['’]t\b)/iu.test(before)) continue;
    if (/(?<![\p{L}\p{N}])(?:rules?|baselines?|CP(?:[1-3g]|\*)?)\s+(?:[\p{L}'’-]+\s+){0,2}$/iu.test(before)) continue;
    return true;
  }
  return false;
}

/** The rule as a question names it ("the tuned rule", "a well-tuned conformal rule", "CPg"), as plain text. */
const RULE_NAMED = new RegExp(L0 + RULE_NOUN.replace(/~\??/g, (m) => (m === "~?" ? Z : S)) + L1, "iu");
/** Where a question's sentence starts: after the previous ". ", "! ", "? ", table cell border or blank line. */
const QUESTION_START = /[.!?]["'”’)\]*_]*\s+|\|\s*|\n[ \t>]*\n\s*/g;
/** What may stand between a "?" and its answer: spaces, a table border, emphasis, quotes, brackets and dashes. */
const ANSWER_LEAD = /^[\s|*_>#:"'“”‘’()\[\]–—-]*/u;

/** One question that names the rule and whose "No" is followed by a claim word ([question, end) spans both). */
export interface ClaimAfterNo {
  /** Start of the question's sentence. */
  question: number;
  /** Start of the answer's "No". */
  answer: number;
  /** End of the clause after "No" and its mark. */
  end: number;
}

/**
 * Every question in `text` that names the rule (RULE_NAMED), with or without a stem in it, answered "No" closed by a
 * mark (ANSWER_NO's group 2), whose next clause holds an un-negated claim word (claimsAfterNo): "Does the ensemble
 * lose to the tuned rule? No: it crushes it." answers yes. "No" that ends its paragraph, "No: every CI includes 1."
 * and "No: the rule wins." are not listed.
 */
export function claimsAfterNoToRule(text: string): ClaimAfterNo[] {
  const out: ClaimAfterNo[] = [];
  for (const q of text.matchAll(/\?/g)) {
    const at = q.index ?? 0;
    const base = Math.max(0, at - 600);
    let from = base;
    for (const m of text.slice(base, at).matchAll(QUESTION_START)) from = base + (m.index ?? 0) + m[0].length;
    if (!RULE_NAMED.test(text.slice(from, at))) continue;
    const tail = text.slice(at + 1);
    const lead = ANSWER_LEAD.exec(tail)?.[0] ?? "";
    const answer = tail.slice(lead.length);
    const no = ANSWER_NO.exec(answer);
    if (!no || no[1] !== undefined) continue;
    const rest = answer.slice(no[0].length);
    if (!claimsAfterNo(rest)) continue;
    const clause = rest.split(/[.!?](?=[\s*_)\]"'”’]|$)|\n[ \t>]*\n|\|/)[0] ?? "";
    const start = at + 1 + lead.length;
    out.push({ question: from, answer: start, end: start + no[0].length + clause.length });
  }
  return out;
}

/**
 * Whether a denying lead-in (DENIAL) governs the text just before a stem: in its clause, or a list's whole sentence.
 * An aside still open there ("… (it does not act before a crunch") is its own scope: a lead-in outside it does not
 * reach in, and neither does one before a contrast ("we never said so, but …").
 */
function deniedIn(whole: string): boolean {
  let depth = 0;
  let open = -1;
  for (let i = whole.length - 1; i >= 0; i--) {
    if (whole[i] === ")") depth++;
    else if (whole[i] === "(") {
      if (depth === 0) {
        open = i;
        break;
      }
      depth--;
    }
  }
  // A contrast ("…, but …", "…; yet …") starts a clause the lead-in does not govern.
  const scope = whole.slice(open + 1).split(/[,;:]\s*(?:but|yet|though|although|however|whereas|while)\b/i).pop() ?? "";
  if (DENIAL_LIST.test(scope)) return true;
  return DENIAL.test(scope.split(/;\s/).pop() ?? scope);
}

interface Negation {
  /** An affirming idiom just before ("not only", "never fails to"). */
  affirming: boolean;
  /** A denying lead-in governs it (DENIAL). */
  denied: boolean;
  /** A negation governs it directly (DIRECT_NEGATION, INVERTED_NEGATION, NEITHER_NOR, NOT_EVIDENCE). */
  negated: boolean;
  /** "whether" within four words before it (QUESTION). */
  asked: boolean;
}

/** What governs the position `start`, in the same paragraph and the same sentence. */
function negationAt(text: string, start: number): Negation {
  const whole = sentenceBefore(text, start);
  const sentence = whole.split(/[;:,()]\s/).pop() ?? whole;
  const tail = sentence.endsWith(" ") ? sentence : `${sentence} `;
  return {
    affirming: AFFIRMING.test(sentence.split(/\s+/).slice(-6).join(" ")),
    denied: deniedIn(whole),
    negated: DIRECT_NEGATION.test(tail) || INVERTED_NEGATION.test(tail) || NEITHER_NOR.test(tail) || NOT_EVIDENCE.test(tail),
    asked: QUESTION.test(tail),
  };
}

/**
 * Whether the stem at `start` is negated (DIRECT_NEGATION, INVERTED_NEGATION, NEITHER_NOR, NOT_EVIDENCE) or asked
 * (QUESTION), in the same paragraph and the same sentence, with no affirming idiom (AFFIRMING) in the words just before
 * it. Under a denying lead-in (DENIAL) the reading flips: an un-negated stem is denied, and a negated one is a double
 * negation, which affirms.
 */
export function negatedAt(text: string, start: number): boolean {
  const n = negationAt(text, start);
  if (n.affirming) return false;
  return n.denied ? !n.negated : n.negated || n.asked;
}

/**
 * Whether a negatable stem matched at [start, end) passes: a question answered "No" passes and any other question
 * fails (a negation inside a rhetorical question does not exempt it); otherwise a negation that governs the verb
 * (`verb`, the start of the named group `v`, else the match start) or, for a stem whose subject comes first, the
 * subject passes, and so do a "whether" and a denying lead-in that the rest of the sentence does not answer with yes.
 * Under a denying lead-in a negation at the verb or the subject is a double negation and fails.
 */
export function exemptAt(text: string, start: number, end: number, verb = start, subject?: number): boolean {
  const q = questionAnsweredNo(text, end);
  if (q !== null) return q;
  const v = negationAt(text, verb);
  if (v.affirming) return false;
  const s = subject !== undefined ? negationAt(text, subject) : null;
  const negated = v.negated || (s !== null && s.negated && !s.affirming);
  const asked = v.asked || (s?.asked ?? false);
  const ok = v.denied ? !negated : negated || asked;
  if (!ok) return false;
  if ((asked || v.denied) && AFFIRMED_AFTER.test(sentenceAfter(text, end).rest)) return false;
  return true;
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
// A "/" before a number hides it only when it is not a denominator ("docs/1" and "v1/2" are paths or names; "3/1000"
// is a number).
const NUM = new RegExp(
  String.raw`(?<![\w.§#@\\])(?<![^\d]\/)(?<![A-Za-z_][\d.]*\d\/)[−+-]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?(?:${UNIT}(?!\w|\.\d))?(?!\w|\.\d)`,
  "g",
);
const MULTIPLIER: Record<string, number> = { k: 1e3, K: 1e3, M: 1e6, bn: 1e9, B: 1e9 };
const MONTH = String.raw`(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)`;
const DAY = String.raw`(?:[12]\d|3[01]|0?[1-9])(?!\d)(?:st|nd|rd|th)?`;
/** "18 April 2026": a day before a month name is always a date. */
const DAY_MONTH = new RegExp(String.raw`\b${DAY}\s+${MONTH}\b(?:,?\s+\d{4})?`, "g");
/**
 * "April 18, 2026", "April 18." : a month name and a day that ends the date (punctuation, the end, a year, a time,
 * "at", "UTC" or a range). "July 97%" and "June 13 runs" are not dates.
 */
const MONTH_DAY = new RegExp(
  String.raw`\b${MONTH}\s+${DAY}(?:,?\s+\d{4})?(?=\s*(?:[,.;:)\]|]|$|\d{4}\b|\d{1,2}:\d{2}|at\b|UTC\b|[–-]\s*\d|to\b|and\b))`,
  "g",
);
/** A section reference: § and a number, chained only by further § numbers ("§4, §5", "§4.5–§4.6", "§4.1–4.5"). */
const SECTION_CHAIN =
  /§\s*\d+(?:\.\d+)*[a-z]?(?:\s*(?:,|and|&|–|-|to)\s*§\s*\d+(?:\.\d+)*[a-z]?)*(?:[–-]\d+(?:\.\d+)+)?/g;
/** "section 6", "sections 3": only the first number after the word. */
const SECTION_WORD = /\bsections?\s+\d+(?:\.\d+)*(?![\d.]*\s*(?:%|pp\b|bps?\b|times\b|x\b|×))/gi;
/** An inline code span that holds only a number with its unit ("`12x`", "`97%`"): checked like prose. */
const CODE_NUMBER = new RegExp(String.raw`^\s*[−+-]?\$?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?\s*(?:${UNIT}|times)?\s*$`);
/** A unit after a 4-digit number makes it a quantity, not a year ("2048 ETH"). */
const UNIT_AFTER =
  /^\s*(?:%|pp\b|bps?\b|x\b|×|times\b|wei\b|gwei\b|ETH\b|eth\b|t?WETH\b|l?REACT\b|USDC?\b|gas\b|ticks?\b|blocks?\b|labels?\b|episodes?\b|markets?\b|stuck\b|minutes?\b|mins?\b|hours?\b|h\b|s\b|seconds?\b|days?\b|runs?\b|lenders?\b|depositors?\b|requests?\b|tapes?\b|crunch(?:es)?\b|onsets?\b|clusters?\b|events?\b|pokes?\b|publishes\b)/;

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

/**
 * The numbers a reader sees in one line of prose (NFKC first): no dates, times, hashes, URLs, list markers, heading
 * numbering, § references, years, or inline code other than a bare number with its unit.
 */
export function numberTokens(line: string): NumberToken[] {
  const t = line
    .normalize("NFKC")
    .replace(/(?<!`)(`+)(?!`)(.*?[^`])\1(?!`)/g, (_m, _ticks: string, inner: string) =>
      CODE_NUMBER.test(inner) ? ` ${inner.trim()} ` : " ",
    )
    .replace(/\]\([^)]*\)/g, "]")
    .replace(/<https?:[^>]*>/g, " ")
    .replace(/https?:\/\/\S+/g, " ")
    .replace(/0x[0-9a-fA-F]+(?:(?:…|\.\.\.)[0-9a-fA-F]*)?/g, " ")
    .replace(/\b[0-9a-fA-F]{4,}(?:…|\.\.\.)[0-9a-fA-F]{2,}\b/g, " ")
    .replace(/\b\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2})?Z?)?/g, " ")
    .replace(DAY_MONTH, " ")
    .replace(MONTH_DAY, " ")
    .replace(/\b\d{1,2}:\d{2}(?::\d{2})?\b/g, " ")
    .replace(/\b95\s?%\s?(?=CI\b|confidence\b)/g, " ")
    .replace(SECTION_CHAIN, " ")
    .replace(SECTION_WORD, " ")
    .replace(/^\s*(?:>\s*)*#{1,6}\s+(?:\d+(?:\.\d+)*\.?\s+(?=[\p{Lu}\x60*_[(]))?/u, " ")
    .replace(/^\s*(?:>\s*)*\d+[.)]\s+/, " ");
  const out: NumberToken[] = [];
  for (const m of t.matchAll(NUM)) {
    const raw = m[0];
    const num = numericPart(raw);
    const unit = raw.slice(num.length);
    const base = Number(num.replace(/,/g, "").replace("−", "-"));
    if (!Number.isFinite(base)) continue;
    const yearLike = /^\d{4}$/.test(raw) && base >= 1990 && base <= 2099;
    if (!unit && yearLike && !UNIT_AFTER.test(t.slice((m.index ?? 0) + raw.length))) continue; // a year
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
      // Never checked against its source (e.g. 32,768 fuzz runs: no recorded run): not a source for any number.
      if (e.checked === false && e.matches !== true) continue;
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
  if (r.name) return r.name;
  if (r.when === "r12-open") return "r12";
  return r.item === 0 ? "never" : `must-not-${r.item}`;
}

function why(r: PhraseRule): string {
  if (r.note) return r.note;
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
  // Prose-only rules (item 14's rounded ratios) skip an HTML page's script and style, as they skip code.
  const htmlCode = kind === "html" ? htmlCodeLines(text) : new Set<number>();

  if (opts.noOffBeforeLine !== undefined) {
    for (const i of s.offMarkers) {
      if (i < opts.noOffBeforeLine - 1) {
        findings.push(finding(file, i, "readme-top", s.lines[i].trim(), "claims-lint:off above the top-end line: the README top section is always linted"));
      }
    }
  }

  // Exact phrases first; a later match that overlaps a reported one is the same finding. A sentence-scoped match that
  // overlaps an exempt match of the same item is that exempt claim ("No forecast protects depositors").
  const taken: [number, number][] = [];
  const exempt: [number, number, number][] = [];
  const ordered = [...RULES.filter((r) => r.origin !== "stem"), ...RULES.filter((r) => r.origin === "stem")];
  for (const r of ordered) {
    if (r.when === "r12-open" && !r12Open) continue;
    if (r.prose && kind === "code") continue;
    r.re.lastIndex = 0;
    for (const m of s.visible.matchAll(r.re)) {
      const start = m.index ?? 0;
      const end = start + m[0].length;
      const line = lineAt(s, start);
      if (TIER_EXEMPT.test(m[0])) continue;
      if (r.prose && (s.inCode[line] || htmlCode.has(line))) continue;
      if (taken.some(([a, b]) => start < b && a < end)) continue;
      if (r.when === "forecaster-agent" && exempt.some(([a, b, item]) => item === r.item && start < b && a < end)) continue;
      const groups = (m as RegExpMatchArray & { indices?: { groups?: Record<string, [number, number] | undefined> } })
        .indices?.groups;
      const verb = groups?.v?.[0] ?? start;
      if (r.negatable && exemptAt(s.visible, start, end, verb, groups?.s?.[0])) {
        exempt.push([start, end, r.item]);
        continue;
      }
      if (r.when === "forecaster-agent" && !forecasterAgent(s.visible, start, end, verb, r.agent)) continue;
      if (r.ratio && !aboutRatio(s, start, end, line)) continue;
      if (r.when === "unlabelled" && labelledAt(s, line, OLD_LABEL)) continue;
      if (r.when === "no-measured-weight" && givesMeasuredWeight(sentenceAt(s.visible, start, end))) continue;
      taken.push([start, end]);
      findings.push(finding(file, line, ruleName(r), m[0], why(r)));
    }
  }

  // A question that names the rule, answered "No" and then a claim word, with no stem of its own ("Does the ensemble
  // lose to the tuned rule? No: it crushes it."). Prose only: in code a "?" is mostly an operator.
  if (kind !== "code") {
    for (const c of claimsAfterNoToRule(s.visible)) {
      const line = lineAt(s, c.answer);
      if (s.inCode[line] || s.skipped[line]) continue;
      if (taken.some(([a, b]) => c.question < b && a < c.end)) continue;
      taken.push([c.question, c.end]);
      findings.push(
        finding(
          file,
          line,
          "must-not-1",
          s.visible.slice(c.answer, c.end),
          `spec §11 "Must not be said", item 1, in another form: a question that names the rule, answered "No" and then a claim word ("No: it crushes it.")`,
        ),
      );
    }
  }

  if (opts.numbers && opts.checkNumbers) {
    const known = opts.numbers.map(asKnown);
    const ns = kind === "html" ? structure(htmlText(text, true), kind, file, []) : s;
    const until = Math.min(opts.numbersBeforeLine ?? Infinity, ns.lines.length + 1) - 1;
    for (let i = 0; i < until; i++) {
      if (ns.skipped[i] || ns.inCode[i]) continue;
      // HTML comments are already out of the shown text, where Markdown hides them (blankMultilineComments,
      // visibleLine) and in HTML pages (htmlText); a `<!--` left in it shows as text.
      const unknown = numberTokens(ns.shown[i]).filter((t) => !isKnownNumber(t, known));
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

/**
 * Build output and dependencies under app/ (git-ignored there, so CI never sees them) and lockfiles: the lint reads the
 * sources the page is built from, the same locally as in CI.
 */
const SKIP_DIRS = new Set(["node_modules", "dist", "build", "generated", "coverage"]);
const SKIP_FILES = new Set(["package-lock.json", "pnpm-lock.yaml", "yarn.lock"]);

function walkFiles(dir: string): string[] {
  const out: string[] = [];
  for (const name of readdirSync(dir).sort()) {
    if (name.startsWith(".") || SKIP_FILES.has(name)) continue;
    if (SKIP_DIRS.has(name) && statSync(join(dir, name)).isDirectory()) continue;
    const p = join(dir, name);
    if (statSync(p).isDirectory()) out.push(...walkFiles(p));
    else out.push(p);
  }
  return out;
}

const TEXT_EXT = new Set([".md", ".markdown", ".html", ".htm", ".svg", ".ts", ".tsx", ".js", ".jsx", ".mjs", ".css", ".json", ".txt"]);
/** Under video/ also the captions (the spoken words): SubRip and WebVTT, read for phrases only. */
const VIDEO_EXT = new Set([...TEXT_EXT, ".srt", ".vtt"]);

/**
 * The default targets that exist under root, plus every text file under app/ (the live page's prose under
 * app/src/content/ included) and under video/ (P8's script and captions). A missing target and a missing
 * app/src/content/ are listed, not errors; a missing app/ or video/ is skipped.
 */
export function targetFiles(root: string): { files: string[]; missing: string[] } {
  const files: string[] = [];
  const missing: string[] = [];
  for (const t of TARGETS) (existsSync(join(root, t)) ? files : missing).push(t);
  const app = join(root, APP_DIR);
  if (existsSync(app) && statSync(app).isDirectory()) {
    for (const p of walkFiles(app)) if (TEXT_EXT.has(extname(p).toLowerCase())) files.push(relative(root, p).split("\\").join("/"));
  }
  const content = join(root, APP_CONTENT_DIR);
  if (!(existsSync(content) && statSync(content).isDirectory())) missing.push(`${APP_CONTENT_DIR}/`);
  const video = join(root, VIDEO_DIR);
  if (existsSync(video) && statSync(video).isDirectory()) {
    for (const p of walkFiles(video)) if (VIDEO_EXT.has(extname(p).toLowerCase())) files.push(relative(root, p).split("\\").join("/"));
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
    const shown = norm.startsWith(`${APP_DIR}/`) || norm.startsWith(`${VIDEO_DIR}/`);
    // J13 also covers the text of app/ pages (HTML, SVG and the Markdown prose under app/src/content/) and of the
    // video's own files (its script and any HTML or SVG it shows), not code.
    const checkNumbers = NUMBER_SCOPE.has(norm) || (shown && kind !== "code");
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
