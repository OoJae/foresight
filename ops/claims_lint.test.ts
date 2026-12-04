import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { describe, expect, it } from "vitest";

import { O4_USAGE } from "../tape/driver.ts";
import {
  APP_CONTENT_DIR,
  claimsAfterNo,
  claimsAfterNoToRule,
  exemptAt,
  isKnownNumber,
  type KnownNumber,
  lintFiles,
  lintRepo,
  lintText,
  loadPreregNumbers,
  matchText,
  forecasterAgent,
  NUMBER_SCOPE,
  NUMBERS_FILE,
  numberTokens,
  PREREG_TARGETS,
  questionAnsweredNo,
  REQUIRED_WORDING,
  RULES,
  significantDigits,
  TARGETS,
  TOP_END,
} from "./claims_lint.ts";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");

const rulesOf = (text: string, opts: Parameters<typeof lintText>[2] = {}) =>
  lintText(text, "x.md", opts).map((f) => f.rule);

const SPEC = readFileSync(join(ROOT, "docs/spec-v1.2.md"), "utf8");

/**
 * Findings that this pass's new item 1 forms raise in P0's files (P0 owns them and rewords them next; each is listed in
 * P7's requests). Every other finding fails, and once P0 has reworded a line its entry matches nothing.
 */
const PENDING_P0: [string, string][] = [
  ["docs/PREREG.v1.2.draft.md", "lower loss than the tuned rule"],
  ["docs/PREREG.v1.2.draft.md", "lower loss than CPg"],
  ["docs/design/v1.2-pitch.md", "32,768 runs"],
];

/** Spec v1.2 section 11, with line wraps collapsed. */
function section11(): string {
  const start = SPEC.indexOf("## 11. Claims policy");
  expect(start).toBeGreaterThan(0);
  return SPEC.slice(start, SPEC.indexOf("\n## 12.", start)).replace(/\s+/g, " ");
}

/** Spec v1.2 section 11 "Must not be said". */
function mustNotSection(): string {
  const start = SPEC.indexOf("**Must not be said");
  expect(start).toBeGreaterThan(0);
  return SPEC.slice(start, SPEC.indexOf("\n---", start)).replace(/\s+/g, " ");
}

/** Spec v1.2 section 11 "May be said" (the table). */
function mayBeSaidSection(): string {
  const start = SPEC.indexOf("**May be said");
  expect(start).toBeGreaterThan(0);
  return SPEC.slice(start, SPEC.indexOf("**Must not be said", start)).replace(/\s+/g, " ");
}

/** Its quoted phrases, plus item 14's bare older-configuration numbers (1.131, 1.254, …). */
function specBannedPhrases(section: string): string[] {
  const quoted = [...section.matchAll(/"([^"]+)"/g)].map((m) => m[1]);
  const item14 = /\b14\. ([^]*)$/.exec(section)?.[1] ?? "";
  const bare = [...item14.replace(/"[^"]*"/g, "").matchAll(/\b\d\.\d{3}\b/g)].map((m) => m[0]);
  expect(bare.length).toBeGreaterThanOrEqual(5);
  return [...quoted, ...bare];
}

/** The phrases the "May be said" table quotes after "Never" (or "Never shortened to"). */
function specNeverPhrases(section: string): string[] {
  return [...section.matchAll(/\bnever\b(?: shortened to)? "([^"]+)"/gi)].map((m) => m[1]);
}

function tempRepo(files: Record<string, string>): string {
  const root = mkdtempSync(join(tmpdir(), "claims-lint-"));
  for (const [p, text] of Object.entries(files)) {
    mkdirSync(dirname(join(root, p)), { recursive: true });
    writeFileSync(join(root, p), text);
  }
  return root;
}

describe("claims lint: the rule list is spec v1.2 section 11", () => {
  const all = section11();
  const banned = specBannedPhrases(mustNotSection());
  const nevers = specNeverPhrases(mayBeSaidSection());

  it("reads the spec's lists", () => {
    expect(banned.length).toBeGreaterThan(35);
    expect(nevers.length).toBeGreaterThanOrEqual(5);
    expect(nevers).toContain("beats the bot");
    expect(nevers).toContain("never less liquid than the bot");
  });

  it("fails on every 'Must not be said' phrase, except the wordings the spec asks for instead", () => {
    for (const q of banned) {
      const found = lintText(`Text: ${q}.`, "x.md");
      if (REQUIRED_WORDING.includes(q)) expect(found, q).toEqual([]);
      else expect(found.length, `not caught: "${q}"`).toBeGreaterThan(0);
    }
  });

  it("fails on every phrase the 'May be said' table quotes after Never", () => {
    for (const q of nevers) expect(lintText(`Text: ${q}.`, "x.md").length, `not caught: "${q}"`).toBeGreaterThan(0);
  });

  it("has no rule or exception the spec does not state", () => {
    for (const r of RULES) {
      if (r.origin === "must-not") expect(banned, r.phrase).toContain(r.phrase);
      else expect(banned.includes(r.phrase) || nevers.includes(r.phrase) || all.includes(r.phrase), r.phrase).toBe(true);
    }
    for (const w of REQUIRED_WORDING) expect(banned, w).toContain(w);
  });
});

describe("claims lint: phrases", () => {
  it("matches case-insensitively, across wraps, blockquotes and emphasis, at the line where the phrase starts", () => {
    expect(rulesOf("The ensemble BEATS THE TUNED RULE.")).toEqual(["must-not-1"]);
    const wrapped = lintText("Line one.\nIt beats the\ntuned rule.", "x.md");
    expect(wrapped.map((f) => [f.rule, f.line])).toEqual([["must-not-1", 2]]);
    expect(rulesOf("> It beats the\n> rule.")).toEqual(["must-not-1"]);
    expect(rulesOf("It **beats the rule** today.")).toEqual(["must-not-1"]);
    expect(rulesOf("Preregistered on-chain, so it is confirmed.")).toEqual(["must-not-13"]);
  });

  it("sees through underscore emphasis", () => {
    for (const s of ["It _outperforms_ the rule.", "It __beats the rule__.", "It _beats the tuned rule_."]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
  });

  it("sees through inline HTML, Markdown links and backslash line breaks", () => {
    for (const s of [
      "It <em>beats</em> the rule.",
      "It beats the<br>rule.",
      "It beats [the rule](x.md).",
      "It beats [the rule][ref].",
      "It beats <!-- hidden --> the rule.",
      "It beats the\\\nrule.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
  });

  it("sees through entities, no-break and other Unicode spaces, zero-width characters and soft hyphens", () => {
    for (const s of [
      "It beats&nbsp;the rule.",
      "It beats the rule.",
      "It beats the rule.",
      "It be​ats the rule.",
      "It out­performs.",
      "It out&shy;performs.",
      "It &#98;eats the rule.",
      "It beats‐the rule.",
    ]) {
      expect(rulesOf(s), JSON.stringify(s)).toEqual(["must-not-1"]);
    }
  });

  it("sees through a <br> line, a multi-line comment, a tag inside a word, alt and title text, and table cells", () => {
    for (const s of [
      "It beats the\n<br>\nrule.",
      "It beats <!--\nhidden\n--> the rule.",
      "It beats the r<sup></sup>ule.",
      "It beats the r<b>ul</b>e.",
      "![It beats the rule](x.png)",
      '[a link](x.md "It beats the rule")',
      '<img src="x.png" alt="It beats the rule">',
      "| It beats | the rule |",
    ]) {
      expect(rulesOf(s), JSON.stringify(s)).toEqual(["must-not-1"]);
    }
    expect(rulesOf("It beats the\n\n<br>\n\nrule book.")).toEqual([]); // a <br> between paragraphs joins nothing
  });

  it("sees through look-alike, full-width and combining characters, on a scratch copy only", () => {
    for (const s of ["It b\u0435ats the rule.", "It ｂｅａｔｓ the rule.", "It be\u0301ats the rule.", "It \u0392eats the rule."]) {
      expect(rulesOf(s), JSON.stringify(s)).toEqual(["must-not-1"]);
    }
    expect(matchText("hash 5718ce97…5435")).toBe("hash 5718ce97...5435");
    // The numbers check keeps the shown text: a hash with an ellipsis is still not a number.
    expect(rulesOf("Seed 5718ce97…5435.", { numbers: [], checkNumbers: true })).toEqual([]);
  });

  it("catches a phrase written without its spaces", () => {
    expect(rulesOf("Pre-registered onchain.")).toEqual(["must-not-13"]);
    expect(rulesOf("It beatstherule.")).toEqual(["must-not-1"]);
  });

  it("does not join words across a blank line", () => {
    expect(rulesOf("It beats the\n\nrule book.")).toEqual([]);
  });

  it("exempts the upper-case tier names CALIBRATED and EARNED, and only those", () => {
    expect(rulesOf("Here earned authority applies.")).toEqual(["must-not-9"]);
    expect(rulesOf("Authority Is Earned.")).toEqual(["must-not-9"]);
    expect(rulesOf("EARNED authority is a tier.")).toEqual([]);
    expect(rulesOf("The authority is EARNED or CALIBRATED.")).toEqual([]);
  });

  it("does not flag the allowed wording", () => {
    for (const ok of [
      "Alone, the network does not beat a well-tuned conformal rule.",
      "The ensemble beats its own frozen copy.",
      "At the July rate the Hedge does not reweight.",
      "EARNED opens at tick 775, after the crunch.",
      "Brain kernels bit-exact with ReferenceBrain.",
      "It decided to wait.",
      "Per run, at least as liquid as the team's bot from the same state.",
      "In S0.1c ESN beat LIN on every set; C2 beats B.",
      "The 211 bp move and 11.5 bp are not the estimate.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
    expect(rulesOf("It opened at tick 77.")).toEqual(["must-not-9"]);
    expect(rulesOf("The Hedge decides whose forecast it is.")).toEqual(["must-not-2"]);
  });

  it("allows 'probation' only in a sentence that gives the measured weight", () => {
    expect(rulesOf("The network is on probation.")).toEqual(["must-not-2"]);
    expect(rulesOf("The network is on probation: its weight has stayed at 0.20.")).toEqual([]);
    expect(rulesOf("It is on probation. Its weight is 0.20.")).toEqual(["must-not-2"]);
  });

  it("flags FR-twin wording while R12 is open, and not after", () => {
    for (const s of [
      "A bit-exact twin.",
      "The bit-exact FR twin.",
      "A bit exact TypeScript twin.",
      "State recomputed locally.",
      "A bit-identical twin.",
      "State re-computed locally.",
    ]) {
      expect(rulesOf(s), s).toEqual(["r12"]);
      expect(rulesOf(s, { r12Open: false }), s).toEqual([]);
    }
  });
});

describe("claims lint: other forms of the banned phrases (section 11: 'in any form')", () => {
  it("flags word-stem forms of items 1, 2, 6-10 and 12", () => {
    const cases: [string, string][] = [
      ["The ensemble outperformed the rule.", "must-not-1"],
      ["It can outperform CPg.", "must-not-1"],
      ["It out-performs the rule.", "must-not-1"],
      ["It beat the tuned rule on the bank.", "must-not-1"],
      ["It is beating the rule.", "must-not-1"],
      ["It beats a well-tuned rule.", "must-not-1"],
      ["The Hedge reweighted the learners.", "must-not-2"],
      ["The Hedge re-weights them.", "must-not-2"],
      ["The network was promoted.", "must-not-2"],
      ["The network earned its weight.", "must-not-2"],
      ["It solved D9.", "must-not-6"],
      ["It solves the D9 gap.", "must-not-6"],
      ["Independently audited.", "must-not-7"],
      ["The gate anticipated the crunch.", "must-not-8"],
      ["An early warning for depositors.", "must-not-8"],
      ["It opens ahead of crunches.", "must-not-8"],
      ["It earned its authority.", "must-not-9"],
      ["The AI saw the supply run.", "must-not-10"],
      ["The worst case is only yield drag.", "must-not-12"],
      ["There is no doubt it outperformed the rule.", "must-not-1"],
      ["It beats tuned rules.", "must-not-1"],
      ["It beats every tuned rule.", "must-not-1"],
      ["The tuned rule is beaten by the ensemble.", "must-not-1"],
      ["It is beaten by the ensemble.", "must-not-1"],
      ["It beats CP1.", "must-not-1"],
      ["The ensemble beats CPg on the bank.", "must-not-1"],
      ["It beats the tuned baseline.", "must-not-1"],
      ["The Hedge selects the best learner.", "must-not-2"],
      ["The Hedge selects.", "must-not-2"],
      ["It fixes D9.", "must-not-6"],
      ["D9, solved.", "must-not-6"],
      ["The gate opens before the crunch.", "must-not-8"],
      ["The gate is ahead of the locks.", "must-not-8"],
      ["It sees the supply runs.", "must-not-10"],
      ["The AI is seeing supply runs.", "must-not-10"],
      ["Worst case: yield drag.", "must-not-12"],
      ["The worst case is only some yield drag.", "must-not-12"],
      ["Pre-registration on chain confirms the result.", "must-not-13"],
    ];
    for (const [s, r] of cases) expect(rulesOf(s), s).toEqual([r]);
  });

  it("does not over-read the new forms", () => {
    for (const ok of [
      "Seeing supply runs is Reactive engineering, not AI.",
      "The Hedge rate selected on July data.",
      "The heartbeat rules the schedule.",
      "It closes the gap for a vault steered by Foresight, while it has authority; the guard is offered upstream.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });

  it("lets a negation or a question word just before a stem pass, but never before an exact phrase", () => {
    for (const ok of [
      "It does not beat the tuned rule.",
      "The ensemble did not outperform the tuned rule.",
      "The network doesn't beat the rule on any set.",
      "The gate does not anticipate crunches.",
      "It gives no early warning.",
      "It was never reweighted.",
      "The test is whether a learner can beat a well-tuned rule.",
      "It does not beat the bot by the winner rule.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
    expect(rulesOf("It never outperforms.")).toEqual(["must-not-1"]);
    expect(rulesOf("It does not beats the rule.")).toEqual(["must-not-1"]);
  });

  it("exempts only a negation that governs the verb directly", () => {
    for (const ok of [
      "It has never been beaten by the ensemble.",
      "The tuned rule is not beaten by the ensemble.",
      "The ensemble no longer outperformed CPg.",
      "It does not open ahead of crunches.",
      "The gate does not open before the crunch.",
      "Nor does it beat the tuned rule.",
      "The ensemble cannot outperform a well-tuned rule here.",
      "It chose not to anticipate.",
      "Whether or not it beat the tuned rule is the forward record's question.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });

  it("does not take affirming idioms or a distant negation for a negation", () => {
    const cases: [string, string][] = [
      ["Not only does it beat the tuned rule.", "must-not-1"],
      ["It never failed to beat the tuned rule.", "must-not-1"],
      ["Without exception it beat the tuned rule.", "must-not-1"],
      ["No wonder it beat the tuned rule.", "must-not-1"],
      ["It did not just beat the tuned rule.", "must-not-1"],
      ["We cannot deny it outperformed the rule.", "must-not-1"],
      ["Not surprisingly it outperformed the rule.", "must-not-1"],
      ["Without fail the gate anticipated the crunch.", "must-not-8"],
      ["It never stops anticipating crunches.", "must-not-8"],
      ["If anything, it outperformed the rule.", "must-not-1"],
      ["It does not, by our rule, fall short; it outperformed CPg.", "must-not-1"],
    ];
    for (const [s, r] of cases) expect(rulesOf(s), s).toEqual([r]);
  });
});

describe("claims lint: the 'Never' phrases of the May-be-said table", () => {
  it("flags them and their other forms", () => {
    const cases: [string, string][] = [
      ["At 5x the floor beats the bot.", "never"],
      ["The floor is beating the team's bot.", "never"],
      ["The vault is never less liquid than the bot.", "never"],
      ["the RR ignores Supply/Withdraw.", "never"],
      ["The team's RR ignored Supply / Withdraw events.", "never"],
      ["The forecast floors need 1.6–2.9 pp more idle for the same protection.", "never"],
      ["They need 1.6-2.9 pp more idle.", "never"],
      ["The network moves q90 by ≈ 11 bp.", "never"],
      ["The network moves q90 by ~11bp.", "never"],
      ["The AI sees supply runs.", "must-not-10"],
      ["The floor beats the team’s bot.", "never"],
      ["The vault is never less liquid than the team's bot.", "never"],
      ["The vault is never less liquid than the team’s bot.", "never"],
      ["Why Foresight never leaves the vault less liquid than the bot.", "never"],
      ["The network moves q90 by 11 bps.", "never"],
      ["The network moves q90 by about 11 basis points.", "never"],
      ["They need 1.6 to 2.9 pp more idle.", "never"],
      ["They need 1.6–2.9 percentage points more idle.", "never"],
      ["The RR ignores Supply and Withdraw.", "never"],
      ["The RR ignores Morpho Supply/Withdraw.", "never"],
    ];
    for (const [s, r] of cases) expect(rulesOf(s), s).toEqual([r]);
  });
});

describe("claims lint: study labels", () => {
  const on = { numbers: [] as number[], checkNumbers: true };

  it("does not take a label from URLs, link targets, inline code, hex or product names", () => {
    for (const s of [
      "Heartbeat 4.8 h ([D9](https://github.com/Reactive-Network/morpho-vault-v2-reallocation/blob/x.md)).",
      "Heartbeat 4.8 h, see https://example.org/S0.1c/report.",
      "Heartbeat 4.8 h, see `S0.1c`.",
      "Heartbeat 4.8 h at 0xS0.1c, hash 5718ce97…S0.1c.",
      "The Morpho vault v2 allocator, 4.8 h.",
      "The morpho-vault-v2 allocator, 4.8 h.",
      "The repo /v1 path, 4.8 h.",
    ]) {
      expect(rulesOf(s, on), s).toEqual(["number"]);
    }
    expect(rulesOf("Heartbeat 4.8 h ([S0.1c](docs/research/S0.1c-ensemble-report.md)).", on)).toEqual([]);
    expect(rulesOf("Heartbeat 4.8 h (S0.1c).", on)).toEqual([]);
  });

  it("takes O2, the on-chain TickContinue test, as a label only as a standalone capital O2", () => {
    expect(rulesOf("20 of 20 deliveries over 10 ticks (On-chain test, O2).", on)).toEqual([]);
    expect(rulesOf("| On-chain test | O2: 20 of 20 deliveries |", on)).toEqual([]);
    for (const s of [
      "20 of 20 deliveries, see `O2`.",
      "20 of 20 deliveries (reports/deployments/spike-O2.json).",
      "20 of 20 deliveries, o2 run.",
      "20 of 20 deliveries, O20 run.",
      "20 of 20 deliveries, CO2 run.",
      "20 of 20 deliveries at 0xO2.",
    ]) {
      expect(rulesOf(s, on), s).toContain("number");
    }
  });

  it("labels a table row only by its own cells or its table's header row, not by a heading", () => {
    expect(rulesOf("## Results (S0.1c)\n\n| Q | A |\n|---|---|\n| x | 12.3 |", on)).toEqual(["number"]);
    expect(rulesOf("## Results\n\n| Q | A (S0.1c) |\n|---|---|\n| x | 12.3 |", on)).toEqual([]);
    expect(rulesOf("## Results\n\n| Q | A |\n|---|---|\n| x | 12.3 (S0.1c) |", on)).toEqual([]);
    expect(rulesOf("## Results (S0.1d)\n\nThe value 12.3.", on)).toEqual([]);
  });

  it("lets older-configuration numbers through only with an older-configuration label", () => {
    expect(rulesOf("Model/CP* 1.254 [1.236, 1.273] on the bank.")).toEqual(["must-not-14"]);
    expect(rulesOf("S0.1: model/CP* 1.254 [1.236, 1.273].")).toEqual([]);
    expect(rulesOf("Model/CP* was\n1.254 in the v1 study.")).toEqual([]);
    expect(rulesOf("The v2 rerun: 0.870.")).toEqual([]);
    expect(rulesOf("In S0.1c the ratio was 1.254.")).toEqual(["must-not-14"]); // a label, but not an older one
    expect(rulesOf("Model 1.254 ([doc](https://github.com/x/vault-v2/a.md)).")).toEqual(["must-not-14"]);
    expect(rulesOf("## Earlier configuration (v1)\n\nModel 1.254.")).toEqual([]);
    expect(rulesOf("## Earlier configuration (v1)\n\n| Model | 1.254 |")).toEqual(["must-not-14"]);
    expect(rulesOf("## Earlier configuration (v1)\n\n| Claim (S0.1) | bank |\n|---|---|\n| Model | 1.254 |")).toEqual([]);
    expect(rulesOf("## What we found (Twin: S0.1c, S0.1d)\n\n| Q | A | Study |\n|---|---|---|\n| x | 1.254 | S0.1c |")).toEqual([
      "must-not-14",
    ]);
    expect(rulesOf("# Title over spec v1.1\n\nModel 1.254.")).toEqual(["must-not-14"]); // a title labels nothing
    expect(rulesOf("It is about 30% better and 4-13% worse.")).toEqual(["must-not-14", "must-not-14"]);
    expect(rulesOf("A value of 11.254 or 1.2.")).toEqual([]);
    expect(rulesOf("A ratio of 1.25.")).toEqual(["must-not-14"]); // 1.254 rounded (phase D verifier)
    expect(rulesOf("A value of 1.25.")).toEqual([]); // rounded, but in no sentence about a ratio, a loss or the rule
    expect(rulesOf("A value of 1.2540.")).toEqual(["must-not-14"]); // the same number with a trailing zero
    expect(rulesOf("Ratio 0.870 [RT2 S8].")).toEqual(["must-not-14"]); // a red-team tag is not a study label
  });
});

describe("claims lint: claims-lint:off / on", () => {
  it("skips the lines between the markers and checks the rest", () => {
    const text = ["<!-- claims-lint:off -->", "Never say it beats the rule.", "<!-- claims-lint:on -->", "It outperforms."].join("\n");
    expect(lintText(text, "x.md").map((f) => [f.rule, f.line])).toEqual([["must-not-1", 4]]);
  });

  it("does not let a phrase straddle a skipped block", () => {
    expect(rulesOf("beats the\n<!-- claims-lint:off -->\nx\n<!-- claims-lint:on -->\nrule")).toEqual([]);
  });

  it("toggles only on a marker alone on its line; markers named in prose do nothing", () => {
    const text = "Lists sit between `claims-lint:off` and `claims-lint:on` markers.\nIt beats the rule.";
    expect(rulesOf(text)).toEqual(["must-not-1"]);
  });

  it("accepts only the full <!-- … --> form in Markdown and reports the others", () => {
    expect(rulesOf("// claims-lint:off\nIt beats the rule.\n// claims-lint:on")).toEqual(["lint-marker", "must-not-1", "lint-marker"]);
    expect(rulesOf("<!-- claims-lint:off\nIt beats the rule.\n-->")).toEqual(["lint-marker", "must-not-1"]);
    expect(rulesOf("<!--claims-lint:off-->\nok\n<!--  claims-lint:on  -->\nIt beats the rule.")).toEqual(["must-not-1"]);
  });

  it("does not accept a marker indented four spaces or a tab (it renders as code), and reports it", () => {
    expect(rulesOf("    <!-- claims-lint:off -->\nIt beats the rule.\n    <!-- claims-lint:on -->")).toEqual([
      "lint-marker",
      "must-not-1",
      "lint-marker",
    ]);
    expect(rulesOf("\t<!-- claims-lint:off -->\nIt beats the rule.")).toEqual(["lint-marker", "must-not-1"]);
    expect(rulesOf("   <!-- claims-lint:off -->\nIt beats the rule.\n   <!-- claims-lint:on -->")).toEqual([]);
    expect(lintText("    // claims-lint:off\nconst s = 'beats the rule';\n    // claims-lint:on", "app/x.ts")).toEqual([]);
  });

  it("ignores markers inside fenced code", () => {
    const text = ["```", "<!-- claims-lint:off -->", "```", "It beats the rule.", "```", "<!-- claims-lint:on -->", "```"].join("\n");
    expect(lintText(text, "x.md").map((f) => [f.rule, f.line])).toEqual([["must-not-1", 4]]);
  });

  it("reports an unterminated off block and a stray on", () => {
    expect(rulesOf("<!-- claims-lint:off -->\nbeats the rule")).toEqual(["lint-marker"]);
    expect(rulesOf("ok\n<!-- claims-lint:on -->")).toEqual(["lint-marker"]);
  });

  it("accepts the comment forms of code under app/", () => {
    const ts = ["// claims-lint:off", 'const banned = "beats the rule";', "// claims-lint:on"].join("\n");
    expect(lintText(ts, "app/main.ts")).toEqual([]);
  });

  it("fails on any off block above the README's top-end line", () => {
    const root = tempRepo({
      "README.md": `# T\n\n<!-- claims-lint:off -->\nx\n<!-- claims-lint:on -->\n\n${TOP_END}\n\n<!-- claims-lint:off -->\ny\n<!-- claims-lint:on -->\n`,
    });
    const res = lintFiles(root, ["README.md"], { numbersPath: "absent.json" });
    expect(res.findings.map((f) => [f.rule, f.line])).toEqual([["readme-top", 3]]);
  });
});

describe("claims lint: numbers", () => {
  it("reads only the numbers a reader sees", () => {
    const line =
      "Coverage 0.903–0.905 on 2026-12-03 at 19:45:23 (§4.5, section 6, D9, v1.2, S0.1c, J13), `make demo 2`, " +
      "0x5718ce97…5435, 8ac33379…885d, [link](docs/a1.2.md) and https://x.io/1.5";
    expect(numberTokens(line).map((t) => t.value)).toEqual([0.903, 0.905]);
    expect(numberTokens("−5.7% and 25,133 ETH in 2024–2026").map((t) => [t.value, t.pct])).toEqual([
      [-5.7, true],
      [25133, false],
    ]);
    expect(numberTokens("On 18 April 2026 (April 18, 2026), a 95% CI of 0.8 pp")).toEqual([{ raw: "0.8", value: 0.8, pct: true }]);
    expect(numberTokens("1. First item")).toEqual([]);
    expect(numberTokens("### 4.3 README")).toEqual([]);
  });

  it("counts significant digits as shown", () => {
    expect(["0.5", "0.50", "90", "41.5", "+199", "1,000", "0"].map(significantDigits)).toEqual([1, 2, 1, 3, 3, 1, 0]);
  });

  it("keeps the sign, scales by 100 only with % or pp, and rounds only numbers with two significant digits", () => {
    const known: KnownNumber[] = [
      { value: 0.98512, display: false },
      { value: 0.057, display: false },
      { value: 47, display: false },
      { value: 198.67, display: false },
      { value: 199, display: true },
      { value: 0.903, display: false },
      { value: 0.5366, display: false },
      { value: 2.94, display: false },
    ];
    const k = (raw: string, pct = false) => isKnownNumber({ raw, value: Number(raw.replace("−", "-").replace(/,/g, "")), pct }, known);
    expect(k("0.985")).toBe(true);
    expect(k("0.99")).toBe(true); // 0.98512 shown to two decimals
    expect(k("0.97")).toBe(false);
    expect(k("5.7", true)).toBe(false); // ×100 from a raw value only with three significant digits
    expect(k("5.70", true)).toBe(true); // 0.057 as a percentage, shown with three
    expect(k("5.7")).toBe(false); // ×100 only with % or pp
    expect(k("47")).toBe(false); // a whole number matches only a displayed number, not a raw value
    expect(isKnownNumber({ raw: "47", value: 47 }, [{ value: 47, display: true }])).toBe(true);
    expect(k("−47")).toBe(false); // the sign is kept
    expect(k("+199")).toBe(true);
    expect(k("−199")).toBe(false);
    expect(k("90.3", true)).toBe(true);
    expect(k("90", true)).toBe(false); // "90% better" from 0.903: one significant digit, no rounding
    expect(k("0.54")).toBe(true);
    expect(k("0.5")).toBe(false); // one significant digit: only an exact or displayed value
    expect(isKnownNumber({ raw: "0.5", value: 0.5 }, [...known, { value: 0.5, display: true }])).toBe(true);
    for (const raw of ["3", "97", "100", "48"]) expect(k(raw), raw).toBe(false);
    expect(k("97", true)).toBe(false); // "97% better" from 0.968 or 0.97: two significant digits, no ×100
  });

  it("reads a number glued to its unit (12x, 50bp, 2.5pp, 10k, $50, 4.8h)", () => {
    const toks = numberTokens("It is 12x better, moves 50bp, 2.5pp less idle, saves 10k ETH, costs $50, waits 4.8h.");
    expect(toks.map((t) => [t.raw, t.value])).toEqual([
      ["12x", 12],
      ["50bp", 50],
      ["2.5pp", 2.5],
      ["10k", 10_000],
      ["50", 50],
      ["4.8h", 4.8],
    ]);
    expect(toks.map((t) => [t.ratio ?? false, t.bp ?? false, t.pct ?? false])).toEqual([
      [true, false, false],
      [false, true, false],
      [false, false, true],
      [false, false, false],
      [false, false, false],
      [false, false, false],
    ]);
    expect(numberTokens("the 2nd and 3rd markets, 1e18 wei, hash 73ed024, the 1990s")).toEqual([]);
  });

  it("matches a ratio only to a listed ratio, bp to bp (or ×10,000 a raw fraction) and k by its multiplier", () => {
    const known: KnownNumber[] = [
      { value: 12, display: true },
      { value: 5, display: true, ratio: true },
      { value: 7.5, display: true },
      { value: 0.0049, display: false },
      { value: 25133, display: true },
    ];
    const t = (s: string) => numberTokens(s)[0];
    expect(isKnownNumber(t("12x better"), known)).toBe(false); // the 12-minute gap is not a ratio
    expect(isKnownNumber(t("at 5× withdrawals"), known)).toBe(true);
    expect(isKnownNumber(t("7.5bp"), known)).toBe(true);
    expect(isKnownNumber(t("49 bp"), known)).toBe(true); // 0.0049 × 10,000
    expect(isKnownNumber(t("25.133k ETH"), known)).toBe(true);
    expect(isKnownNumber(t("10k ETH"), known)).toBe(false);
    const on = { numbers: known, checkNumbers: true };
    for (const s of ["The ensemble is 12x better.", "It moves the forecast by 50bp.", "It holds 2.5pp less idle.", "It saves 10k ETH.", "It costs $50 a day."]) {
      expect(rulesOf(s, on), s).toEqual(["number"]);
    }
  });

  it("loads P6's entries (text and value; not entries whose source no longer matches, nor unreproduced red-team ones), else every number", () => {
    const root = tempRepo({
      [NUMBERS_FILE]: JSON.stringify({
        doc: "Every number (spec 11, J13).",
        numbers: [
          { id: "k8", value: 0.985, text: "0.985 [0.968, 1.004]", source: "S0.1c-report.md 333", tx: "0x12", note: "x 7" },
          { id: "old", value: 3.5, text: "3.5", matches: false },
          { id: "rt", value: 152, text: "152", checked: false, matches: null, study: "red team (not yet reproduced in v12)" },
          { id: "rt2", value: 0.73, text: "0.73", source: "[RT2 S5]", checked: false, matches: null },
          { id: "rt3", value: 9, text: "9", source: "[RT2 S6]", checked: true, matches: true },
        ],
      }),
      "other.json": JSON.stringify({ a: [{ value: 0.5, text: "1.5 [2.5]", source: "9.5", note: "4.5" }] }),
    });
    expect(loadPreregNumbers(join(root, NUMBERS_FILE))?.map((n) => n.value).sort((a, b) => a - b)).toEqual([0.968, 0.985, 0.985, 1.004, 9, 9]);
    expect(loadPreregNumbers(join(root, "other.json"))?.map((n) => n.value).sort()).toEqual([0.5, 1.5, 2.5]);
    expect(loadPreregNumbers(join(root, "absent.json"))).toBeNull();
  });

  it("fails an unlisted, unlabelled number only when the check is on and the text is in scope", () => {
    const on = { numbers: [0.9851], checkNumbers: true };
    expect(rulesOf("Ratio 0.985.", on)).toEqual([]);
    expect(rulesOf("Ratio 0.99.", on)).toEqual([]);
    expect(rulesOf("Ratio 0.98.", on)).toEqual(["number"]);
    expect(rulesOf("Ratio 0.98.", { numbers: null, checkNumbers: true })).toEqual([]);
    expect(rulesOf("Ratio 0.98.", { numbers: [0.9851], checkNumbers: false })).toEqual([]);
    expect(rulesOf("Ratio 0.98 (S0.1c).", on)).toEqual([]);
    expect(rulesOf("Ratio 0.98, measured\nin S0.1c.", on)).toEqual([]);
    expect(rulesOf("```\nratio 0.98\n```\n<!-- 0.98 -->\n<!--\n0.98\n-->", on)).toEqual([]);
    expect(rulesOf("Ratio 0.98.\nRatio 0.97.", { ...on, numbersBeforeLine: 2 })).toEqual(["number"]);
    expect(rulesOf("The ensemble is 90% better.", { numbers: [0.903], checkNumbers: true })).toEqual(["number"]);
  });

  it("checks the visible text of an HTML page, not its scripts", () => {
    const html = "<p>Coverage <b>0.91</b></p>\n<script>const n = 42;</script>\n<p>It <i>beats</i> the rule</p>";
    expect(lintText(html, "app/index.html", { numbers: [], checkNumbers: true }).map((f) => [f.rule, f.match])).toEqual([
      ["number", "0.91"],
      ["must-not-1", "beats the rule"],
    ]);
  });
});

describe("claims lint: files", () => {
  it("lints the targets that exist and app/**, numbers only in the README top section, video and app pages", () => {
    const root = tempRepo({
      "README.md": `# T\n\nTop 0.99.\n\n${TOP_END}\n\nBelow 0.98.\n`,
      "docs/design/v1.2-pitch.md": "Pitch 0.97 is not number-checked.\n",
      "app/index.html": "<p>Page 0.96</p>\n",
      "app/main.ts": "const x = 0.95; // code: phrases only\n",
      [NUMBERS_FILE]: JSON.stringify({ numbers: [] }),
    });
    const res = lintRepo(root);
    expect(res.numbersActive).toBe(true);
    expect(res.missing).toEqual([
      "docs/video.md",
      "docs/gate.md",
      "docs/upstream-d9-note.md",
      "docs/research/RESULTS-v1.2.md",
      "docs/SUBMISSION.md",
      ...PREREG_TARGETS,
      `${APP_CONTENT_DIR}/`,
    ]);
    expect(res.findings.map((f) => [f.file, f.match])).toEqual([
      ["README.md", "0.99"],
      ["app/index.html", "0.96"],
    ]);
  });

  it("lints the PREREG under both its names (draft, and after F1), and it is lint-clean but for P0's pending lines", () => {
    expect(PREREG_TARGETS).toEqual(["docs/PREREG.v1.2.draft.md", "docs/PREREG.v1.2.md"]);
    for (const t of PREREG_TARGETS) expect(TARGETS as readonly string[]).toContain(t);
    const present = PREREG_TARGETS.filter((t) => existsSync(join(ROOT, t)));
    expect(present.length).toBeGreaterThan(0);
    for (const f of lintFiles(ROOT, present).findings) {
      expect(PENDING_P0.some(([file, match]) => f.file === file && f.match === match), `${f.file}:${f.line} ${f.match}`).toBe(true);
    }
  });

  it("requires the README top-section marker", () => {
    const root = tempRepo({ "README.md": "# T\n\nNo marker.\n" });
    expect(lintFiles(root, ["README.md"]).findings.map((f) => f.rule)).toEqual(["readme-top"]);
  });
});

describe("claims lint: item 3, forecasting or the trigger protects depositors (phase C verifier)", () => {
  it("fails the five sentences that claim it", () => {
    for (const s of [
      "Forecasting protects depositors better than the team's bot.",
      "The trigger protects depositors.",
      "Our forecast-sized floor protects depositors better than a static floor.",
      "Foresight protected depositors during KelpDAO.",
      "The ensemble keeps depositors safe in a crunch.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-3"]);
    }
    for (const s of ["The ensemble gives depositors better protection.", "Depositors are protected by the forecast."]) {
      expect(rulesOf(s), s).toEqual(["must-not-3"]);
    }
  });

  it("passes the four that deny or ask it, and a negation before the subject", () => {
    for (const ok of [
      "In our simulation, running the team's strategy sooner did not protect depositors.",
      "In our simulations forecasting did not protect depositors better than a static floor or a tuned rule.",
      "The trigger acts after the move; it is no forecast and no protection.",
      "| Does reacting to supply runs alone protect depositors? | No |",
      "No forecast protects depositors better than a static floor.",
      "The test is whether forecasting protects depositors.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });
});

describe("claims lint: questions, double negation and answered 'whether' (phase C verifier)", () => {
  it("gives a negated stem in a question no exemption unless the answer is No", () => {
    expect(rulesOf("Did it not outperform the tuned rule? It did.")).toEqual(["must-not-1"]);
    expect(rulesOf("Is the ensemble better than the tuned rule? Yes.")).toEqual(["must-not-1"]);
    expect(rulesOf("Does it beat the tuned rule? It does.")).toEqual(["must-not-1"]);
    expect(rulesOf("| Does the network alone do better than a well-tuned conformal rule? | No: every CI includes 1 |")).toEqual([]);
    expect(rulesOf("Does the network alone do better than a well-tuned conformal rule? No.")).toEqual([]);
    expect(rulesOf("Does it beat the tuned rule?\n\nNo: every CI includes 1.")).toEqual([]);
  });

  it("exposes the question check on its own", () => {
    const t = "Does it beat the tuned rule? No.";
    const start = t.indexOf("beat");
    expect(exemptAt(t, start, t.indexOf("?"))).toBe(true);
    const u = "Does it beat the tuned rule? Not by much.";
    expect(exemptAt(u, u.indexOf("beat"), u.indexOf("?"))).toBe(false);
  });

  it("reads a double negation as an affirmation", () => {
    expect(rulesOf("It would be wrong to say it does not beat the tuned rule.")).toEqual(["must-not-1"]);
    expect(rulesOf("It is not true that it does not beat the tuned rule.")).toEqual(["must-not-1"]);
    expect(rulesOf("It does not beat the tuned rule.")).toEqual([]);
  });

  it("does not exempt a 'whether' that the sentence answers with yes", () => {
    expect(rulesOf("We asked whether it would beat the tuned rule, and it did.")).toEqual(["must-not-1"]);
    expect(rulesOf("We asked whether it would beat the tuned rule, and it did not.")).toEqual([]);
    expect(rulesOf("Whether or not it beat the tuned rule is the forward record's question.")).toEqual([]);
    expect(rulesOf("To test whether a learner can do better than a well-tuned rule at sizing a run.")).toEqual([]);
  });

  it("reads the inverted passive, and negations that the verifier's other forms use", () => {
    expect(rulesOf("Never has the tuned rule been beaten so clearly.")).toEqual(["must-not-1"]);
    expect(rulesOf("Has the tuned rule been beaten? It has.")).toEqual(["must-not-1"]);
    expect(rulesOf("The tuned rule has never been beaten by the ensemble.")).toEqual([]);
    for (const ok of [
      "In the vault sketch neither reacting alone nor the forecast beats a static floor or the tuned rule.",
      "The gate is about staying calibrated, not about doing better than the rule.",
      "An e-process crossing is not evidence of doing better than the rule.",
      "It is never evidence that the forecast beats that rule.",
      "It is not any better than the tuned rule.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });
});

describe("claims lint: more forms of the banned items (phase C verifier)", () => {
  it("item 1: words between the verb and the rule, synonyms and reversed subjects", () => {
    for (const s of [
      "The ensemble beats, rather than ties, the tuned rule.",
      "The ensemble beats (by a wide margin) the tuned rule.",
      "The ensemble beats consistently the tuned rule.",
      "The ensemble surpasses the tuned rule.",
      "The ensemble outdoes the tuned rule.",
      "The ensemble defeats the tuned rule.",
      "It does not outperform, it dominates the tuned rule.",
      "The ensemble tops the tuned rule.",
      "The ensemble improves on the tuned rule.",
      "The ensemble wins against the tuned rule.",
      "The ensemble does better than the tuned rule.",
      "The ensemble is better than the tuned rule.",
      "The ensemble has lower loss than the tuned rule.",
      "The ensemble has lower loss than CPg.",
      "The tuned rule loses to the ensemble.",
      "No tuned rule beats the ensemble.",
      "Nothing beats the ensemble.",
      "The ensemble is unbeaten by the tuned rule.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
    for (const ok of [
      "The ensemble is beaten by the tuned rule on the holdout.",
      "The ensemble is dominated by the tuned rule.",
      "It is no better than the tuned rule.",
      "It does not do better than a well-tuned rule.",
      "Hop A dominates the gas budget.",
      "The frozen copy is itself about 6–7% worse than the tuned rule.",
      "A floor on top of the team's rule.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });

  it("items 6-10 and 13: the other forms", () => {
    const cases: [string, string][] = [
      ["Foresight closes D9.", "must-not-6"],
      ["Foresight eliminates the D9 blind spot.", "must-not-6"],
      ["A third-party audit found nothing.", "must-not-7"],
      ["The code was externally audited.", "must-not-7"],
      ["The code was audited independently.", "must-not-7"],
      ["The gate warns early of crunches.", "must-not-8"],
      ["The forecast gives forewarning.", "must-not-8"],
      ["The gate gives depositors a heads-up before the crunch.", "must-not-8"],
      ["The forecast predicts crunches before they happen.", "must-not-8"],
      ["The forecaster earned the right to act.", "must-not-9"],
      ["The network detects supply runs.", "must-not-10"],
      ["The ensemble spots supply runs.", "must-not-10"],
      ["The model saw supply runs coming.", "must-not-10"],
      ["The AI notices supply runs.", "must-not-10"],
      ["Pre-registered on the chain, so the result is confirmed.", "must-not-13"],
      ["Committed on chain in advance, so the result is confirmed.", "must-not-13"],
    ];
    for (const [s, r] of cases) expect(rulesOf(s), s).toEqual([r]);
    for (const ok of [
      "It closes the gap for a vault steered by Foresight, while it has authority; the guard is offered upstream.",
      "The verification passes are by separate agents in this repo.",
      "The forecast does not warn early.",
      "It gives no warning.",
      "Configuration locked on chain before the run; the clean test is the forward mainnet record.",
      "Foresight watches those withdrawals with a self-influence guard.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });

  it("'beats the bot' with another name for the bot, and 0.11 pp for 11 bp", () => {
    for (const s of [
      "The floor beats the reallocation bot.",
      "The floor beats the bots.",
      "The floor beats Equalize.",
      "The floor beats the team's Equalize.",
      "The network moves q90 by 0.11 pp.",
    ]) {
      expect(rulesOf(s), s).toEqual(["never"]);
    }
    expect(rulesOf("It does not beat the bot by the winner rule.")).toEqual([]);
  });

  it("R12: bit-for-bit, a twin that is bit-exact, recalculated locally (while R12 is open)", () => {
    for (const s of ["A bit-for-bit FR-level twin.", "A twin that is bit-exact with the chain.", "The FR state is recalculated locally."]) {
      expect(rulesOf(s), s).toEqual(["r12"]);
      expect(rulesOf(s, { r12Open: false }), s).toEqual([]);
    }
    expect(rulesOf("The on-chain brain's six kernels match it bit for bit in the differential tests.")).toEqual([]);
  });

  it("a fuzz-run count of 32,768, always", () => {
    for (const s of ["The fuzzers passed 32,768 runs each.", "It held over 32,768 fuzz runs.", "32768 runs per fuzzer."]) {
      expect(rulesOf(s), s).toEqual(["run-count"]);
    }
    expect(rulesOf("It runs at the repo's fuzz depth, 512 runs by default and 4,096 in CI.")).toEqual([]);
  });

  it("item 14: the spaced and worded forms of the older-configuration phrases, unless labelled", () => {
    for (const s of ["It was 4 to 13% worse.", "About 30 % of the gain.", "702 episodes and 402 clusters."]) {
      expect(rulesOf(s), s).toEqual(["must-not-14"]);
    }
    expect(rulesOf("In S0.1 it was 4 to 13% worse.")).toEqual([]);
  });
});

describe("claims lint: invisible and blank-looking characters (phase C verifier)", () => {
  it("drops every format and default-ignorable character inside a word", () => {
    for (const c of ["‎", "‏", "‪", "‮", "⁦", "⁩", "⁢", "\u{e0041}", "؜", "͏", "️"]) {
      const s = `It be${c}ats the rule.`;
      expect(rulesOf(s), JSON.stringify(s)).toEqual(["must-not-1"]);
    }
  });

  it("reads blank-looking letters as spaces, and mathematical letters as letters", () => {
    for (const c of ["ㅤ", "⠀", "ᅟ", "ᅠ", "ﾠ"]) {
      const s = `It beats${c}the rule.`;
      expect(rulesOf(s), JSON.stringify(s)).toEqual(["must-not-1"]);
    }
    expect(rulesOf("It \u{1d41b}\u{1d41e}\u{1d41a}\u{1d42d}\u{1d42c} the rule.")).toEqual(["must-not-1"]);
    expect(matchText("a‎bㅤc\nd")).toBe("ab c\nd");
  });
});

describe("claims lint: HTML comments only where Markdown hides them (phase C verifier)", () => {
  const known = (): KnownNumber[] => [];
  const on = { numbers: known(), checkNumbers: true };
  const body = [
    "",
    "The ensemble outperforms the tuned rule by 97%.",
    "",
    "```mermaid",
    "A --> B",
    "```",
    "",
    "It is 4321 times better and 12.34 pp less idle.",
    "",
  ].join("\n");

  it("does not let a `<!--` in inline code hide the text up to a mermaid arrow", () => {
    const plain = lintText(`Markers use HTML.\n${body}`, "README.md", on).map((f) => `${f.line}:${f.rule}:${f.match}`);
    const coded = lintText(`Markers use \`<!--\` like HTML.\n${body}`, "README.md", on).map((f) => `${f.line}:${f.rule}:${f.match}`);
    expect(plain).toEqual(["3:must-not-1:outperforms", "3:number:97%", "9:number:4321", "9:number:12.34"]);
    expect(coded).toEqual(plain);
  });

  it("reads a mid-paragraph `<!--` that the paragraph does not close as text", () => {
    expect(rulesOf("Text <!-- x\n\nThe ensemble outperforms the tuned rule.\n\nmore -->")).toEqual(["must-not-1"]);
    expect(rulesOf("Use `<!--` to start a comment.\nThe ensemble outperforms the tuned rule.\nEnd it with `-->`.")).toEqual([
      "must-not-1",
    ]);
  });

  it("hides a comment at the start of a line up to its `-->`, blank lines included, but never across a fence", () => {
    expect(rulesOf("<!--\nThe ensemble outperforms the tuned rule.\n\nStill hidden.\n-->\nShown.")).toEqual([]);
    expect(rulesOf("<!--\n```\ncode\n```\nThe ensemble outperforms the tuned rule.\n-->")).toEqual(["must-not-1"]);
    expect(rulesOf("It beats <!--\nhidden\n--> the rule.")).toEqual(["must-not-1"]);
    expect(rulesOf("Shown as code: `<!-- it beats the rule -->`.")).toEqual(["must-not-1"]);
  });
});

describe("claims lint: the J13 number check's holes (phase C verifier)", () => {
  const raws = (s: string) => numberTokens(s).map((t) => t.raw);

  it("strips only § chains, never a bare number after a reference", () => {
    expect(raws("Per spec §4, 97% better.")).toEqual(["97%"]);
    expect(raws("See sections 3 and 97 times better.")).toEqual(["97"]);
    expect(raws("Spec §4.5–§4.6, §10, §11 and §4.1–4.5.")).toEqual([]);
  });

  it("reads a month only before a day that ends the date", () => {
    expect(raws("In July 97% of crunches improved.")).toEqual(["97%"]);
    expect(raws("Over June 13 runs it was better.")).toEqual(["13"]);
    expect(raws("On 18 April 2026 (April 18, 2026) and on Dec 3.")).toEqual([]);
  });

  it("drops heading numbering only before a capitalised word", () => {
    expect(raws("## 97 times better than the bot")).toEqual(["97"]);
    expect(raws("### 4.2 times fewer stuck-minutes")).toEqual(["4.2"]);
    expect(raws("### 4.3 README")).toEqual([]);
  });

  it("normalises full-width digits, reads years only without a unit, and reads denominators", () => {
    expect(raws("The ensemble is ９７% better.")).toEqual(["97%"]);
    expect(raws("It saved 2048 ETH in 2024–2026.")).toEqual(["2048"]);
    expect(raws("It won 3/1000 episodes; see docs/1 and v1/2.")).toEqual(["3", "1000"]);
  });

  it("checks a code span that holds only a number with its unit, and no other inline code", () => {
    expect(raws("The ensemble is `12x` better and stuck time fell by `97%`.")).toEqual(["12x", "97%"]);
    expect(raws("With `minGapBlocks: 900` and `make demo 2`.")).toEqual([]);
    expect(rulesOf("The ensemble is `12x` better.", { numbers: [], checkNumbers: true })).toEqual(["number"]);
  });

  it("does not count an entry that was never checked against its source", () => {
    const root = tempRepo({
      [NUMBERS_FILE]: JSON.stringify({
        numbers: [
          { id: "fuzz", value: 32768, text: "32,768", checked: false, matches: null, study: "Foundry fuzz (no run recorded)" },
          { id: "ok", value: 1.015, text: "1.015", checked: false, matches: true },
          { id: "ok2", value: 0.5, text: "0.5", checked: true, matches: true },
        ],
      }),
    });
    expect(loadPreregNumbers(join(root, NUMBERS_FILE))?.map((n) => n.value).sort((a, b) => a - b)).toEqual([0.5, 0.5, 1.015, 1.015]);
  });
});

describe("claims lint: the live page's prose (app/src/content)", () => {
  it("lints and number-checks Markdown under app/src/content, and a missing folder is listed, not an error", () => {
    const root = tempRepo({
      "README.md": `# T\n\n${TOP_END}\n`,
      [`${APP_CONTENT_DIR}/live.md`]: "The gate was open 41.5% of the time.\n\nThe ensemble outperforms the tuned rule.\n",
      [NUMBERS_FILE]: JSON.stringify({ numbers: [] }),
    });
    const res = lintRepo(root);
    expect(res.missing).not.toContain(`${APP_CONTENT_DIR}/`);
    expect(res.findings.map((f) => [f.file, f.rule, f.match])).toEqual([
      [`${APP_CONTENT_DIR}/live.md`, "number", "41.5%"],
      [`${APP_CONTENT_DIR}/live.md`, "must-not-1", "outperforms"],
    ]);
    const bare = tempRepo({ "README.md": `# T\n\n${TOP_END}\n` });
    const r2 = lintRepo(bare);
    expect(r2.findings).toEqual([]);
    expect(r2.missing).toContain(`${APP_CONTENT_DIR}/`);
  });
});

// ---------------------------------------------------------------------------------------------------------------
// The judge-facing files themselves
// ---------------------------------------------------------------------------------------------------------------

/** The real prereg_numbers.json (P6): the unit tests and the CI lint step read the same file. */
function knownNumbers(): KnownNumber[] {
  const known = loadPreregNumbers(join(ROOT, NUMBERS_FILE));
  expect(known, `${NUMBERS_FILE} must exist`).not.toBeNull();
  return known!;
}

/** Internal names that stay below the README fold and out of the video (spec §11 "Labels"; J19). */
const INTERNAL_NAMES = ["HALLA", "b-cov", "G1", "CP1", "CP2", "CP3", "TAPE-TEST", "FR-E", "DEMO", "TRIM"];

describe("README", () => {
  const readme = readFileSync(join(ROOT, "README.md"), "utf8");
  const topEnd = readme.indexOf(TOP_END);
  const top = readme.slice(0, topEnd);

  it("passes the phrase checks and has its top section marker", () => {
    expect(lintFiles(ROOT, ["README.md"], { numbersPath: "does/not/exist.json" }).findings).toEqual([]);
    expect(topEnd).toBeGreaterThan(0);
  });

  it("sources every number above the fold (the real prereg_numbers.json, as the CI step reads it)", () => {
    knownNumbers();
    expect(lintFiles(ROOT, ["README.md"]).findings.map((f) => `${f.line}: ${f.match}`)).toEqual([]);
  });

  it("states the parity miss, the trigger's timing with its pairing and caveat, and no fuzz-run count", () => {
    const flat = top.replace(/\s+/g, " ");
    expect(flat).toMatch(/0\.903 to 0\.833/);
    expect(flat).toMatch(/spec D43/);
    for (let i = flat.indexOf("1.3 minutes"); i >= 0; i = flat.indexOf("1.3 minutes", i + 1)) {
      const near = flat.slice(Math.max(0, i - 200), i + 500);
      expect(near, "C9 with E vs A").toMatch(/\+152 stuck-minutes/);
      expect(near, "C9 with the schedule caveat").toMatch(/simulated depositors' own/);
      expect(near, "C9 with the 99% share").toMatch(/85% of crunches/);
    }
    expect(readme).not.toMatch(/32,768/);
    // The ensemble's row quotes the holdout and bank-clean only (spec §11 "The negative result").
    const row = readme.split("\n").find((l) => l.startsWith("| Does the ensemble?"));
    expect(row).toBeDefined();
    expect(row).not.toMatch(/bank-causal/);
  });

  it("gives both fixed-point misses, the post-hoc one with 'post hoc' and its label, and the trigger's qualifier", () => {
    const row = readme.split("\n").find((l) => l.startsWith("| Does the chain's fixed-point arithmetic"));
    expect(row).toBeDefined();
    expect(row).toMatch(/0\.903 to 0\.833/);
    expect(row).toMatch(/Post hoc \(spec D43\+D44\): coverage 0\.901/);
    expect(row).toContain("S0.1e §9 (chain-semantics recomputation, spec D24, seen data, descriptive)");
    expect(row).toContain("S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)");
    for (const stale of ["being checked", "lane headroom"]) expect(readme, stale).not.toContain(stale);
    const flat = top.replace(/\s+/g, " ");
    for (let i = flat.indexOf("1.3 minutes"); i >= 0; i = flat.indexOf("1.3 minutes", i + 1)) {
      expect(flat.slice(i, i + 700), "the ungated trigger's qualifier").toMatch(/ungated trigger, as in the lab's trigger-only arm/);
    }
    expect(flat).toMatch(/633 of 701 bank crunches are faster than one gap \(S0\.1\)/);
    expect(top).toMatch(/make warmstart-check/);
    expect(top).toContain("[`reports/s02-loops.json`](reports/s02-loops.json)");
    expect(row).toContain("S0.1e §14, §16 and `parity_d43.json`");
  });

  it("states S0.2 with reports/s02-loops.json's own numbers", () => {
    const loops = JSON.parse(readFileSync(join(ROOT, "reports/s02-loops.json"), "utf8")) as {
      passMark: number;
      tally: { pings: number; skipped: number; poked: number; passed: number; failed: number; open: number };
    };
    const t = loops.tally;
    const row = readme.split("\n").find((l) => l.startsWith("| On-chain test |"));
    expect(row).toBeDefined();
    expect(row).toContain(`Of ${t.pings} pings, ${t.passed} of ${t.poked} poked loops closed with a passing status`);
    expect(row).toContain(`${t.skipped} ping was skipped by our test poker's own min-gap gate`);
    expect(row).toContain(`pass mark: ${loops.passMark} of ${loops.passMark}`);
    expect(t.failed).toBe(0);
  });

  it("defines Twin as float except the fixed-point row, and gives the FR-level replay of the warm start within R12", () => {
    const flat = readme.replace(/\s+/g, " ");
    expect(flat).toContain(
      "**Twin**: the offline research simulation (float, except the fixed-point row, a Python recomputation of the chain's arithmetic labelled by its study; on data every study had seen)",
    );
    expect(flat).toContain(
      "`twin/warmStart.ts`, a TypeScript replay of the july-train warm start, gives the same stateHash, modelHash and weightsHash as `make warmstart` for FR-LAB, FR-BASE and FR-E (REPLAY, not live)",
    );
    expect(flat).toMatch(/spec §10's FR-level twin check \(R12\) stays open/);
    expect(readme.indexOf("twin/warmStart.ts")).toBeGreaterThan(readme.indexOf(TOP_END)); // FR-E stays below the fold
    expect(lintFiles(ROOT, ["README.md"], { numbersPath: "does/not/exist.json" }).findings).toEqual([]); // R12 wording
  });

  it("flags the opening paragraph's unlisted 4.8 h when the numbers check is on (the D9 link is not a label)", () => {
    const opening = top.split("\n\n").find((p) => p.includes("D9") && p.includes("4.8"));
    expect(opening).toBeDefined();
    expect(lintText(opening!, "README.md", { numbers: [], checkNumbers: true }).map((f) => f.match)).toContain("4.8");
  });

  it("offers make demo-loop as the first command, labelled, with the build time, then make test and make demo (J6-2)", () => {
    const firstBlock = /```bash\n([\s\S]*?)```/.exec(top)?.[1] ?? "";
    expect(firstBlock.trim()).toBe("make demo-loop");
    const run = top.slice(top.indexOf("## Run it"), top.indexOf("## In one minute")).replace(/\s+/g, " ");
    expect(run).toContain('"synthetic fixture, relaxed gate: a harness check, not the Mini\'s configuration"');
    expect(run).toContain("DemoOpenGateFixtureTest");
    expect(run).toMatch(/the first `forge build` takes several minutes/);
    expect(run.indexOf("make test")).toBeGreaterThan(run.indexOf("make demo-loop"));
    // After F1 (eedcf1e) and step 5 (0318e8b) `make demo` runs: no "until then it exits" any more.
    expect(run).toContain("`make demo` replays the KelpDAO crunch window in Foundry from the committed state (the Mini's window; no claims)");
    expect(run).not.toMatch(/until then it exits|After the pre-registration freeze, `make demo`/);
    expect(run).toMatch(/so `git diff` shows whether a rerun came out the same/);
  });

  it("leads its results with the pre-registered verdict, then the misses, the vault table as printed and R-GATE (step 5)", () => {
    const from = top.indexOf("## Pre-registered results: the KelpDAO day, replayed in Foundry");
    expect(from).toBeGreaterThan(0);
    expect(from).toBeLessThan(top.indexOf("## Run it"));
    const sec = top.slice(from, top.indexOf("\n## ", from + 1));
    const flat = sec.replace(/\s+/g, " ");
    // The verdict first, in spec §11's words, with its venue label and commit.
    expect(flat.startsWith(
      "## Pre-registered results: the KelpDAO day, replayed in Foundry **By our pre-declared rule, Foresight's vault does not win: it ties the tuned-rule arm on stuck time at more idle.**",
    )).toBe(true);
    expect(flat).toContain("In the Foundry replay of the KelpDAO day (run 1, `0318e8b`; a REPLAY, not live)");
    expect(flat).toContain("[`docs/research/RESULTS-v1.2.md`](docs/research/RESULTS-v1.2.md)");
    // Every pre-registered miss before what was met.
    const missed = [flat.indexOf("**Missed: the fixed-point check against our recomputation"), flat.indexOf("**Missed: the fixed-point check against the float twin**")];
    const met = [flat.indexOf("**Met: the gate on the replay**"), flat.indexOf("**Met: a closed gate never pokes**")];
    for (const i of [...missed, ...met]) expect(i).toBeGreaterThan(0);
    expect(Math.max(...missed)).toBeLessThan(Math.min(...met));
    // R-GATE in spec §11's "Gate on the replay" wording, always with the bank onset rate.
    expect(flat).toContain(
      "On the KelpDAO replay the gate was open from 19:27 to 20:23 UTC, covering Aave's 99% at 19:45 and the locks at 19:59 and 20:11. It opened because the forecaster began to miss, and it is a revocable license: across 398 bank crunches it was open at the onset 41.5% of the time, less than on ordinary ticks (63%",
    );
    // The vault table, as reports/reproduce.json (run 1) and reports/reproduce-run2.json (run 2) printed it.
    type Arm = { stuckSeconds: number; idleBps: number; withdrawableBps: number; firstTryFailures: number; runsExecuted: number };
    const run1 = JSON.parse(readFileSync(join(ROOT, "reports/reproduce.json"), "utf8")) as { arms: Record<string, Arm>; verdictBWins: boolean };
    const run2 = JSON.parse(readFileSync(join(ROOT, "reports/reproduce-run2.json"), "utf8")) as { arms: Record<string, Arm>; verdict: string };
    expect(run1.verdictBWins).toBe(false);
    expect(run2.verdict).toMatch(/^none/);
    const fmt = (n: number) => n.toLocaleString("en-US");
    const rows = sec.split("\n").filter((l) => /^\| [A-E]2?, run [12]/.test(l));
    expect(rows.map((r) => r.split("|")[1].trim())).toEqual(["A, run 1", "C2, run 1", "B, run 1", "D, run 1", "E, run 2 (no verdict by design)"]);
    const arms: [string, Arm][] = [
      ["A, run 1", run1.arms["A (Equalize)"]],
      ["C2, run 1", run1.arms["C2 (STATIC)"]],
      ["B, run 1", run1.arms["B (FR-LAB)"]],
      ["D, run 1", run1.arms["D (FR-BASE)"]],
      ["E, run 2 (no verdict by design)", run2.arms["E (FR-E trigger)"]],
    ];
    for (const [name, a] of arms) {
      const cells = rows.find((r) => r.split("|")[1].trim() === name)!.split("|").slice(3, 8).map((c) => c.trim());
      expect(cells, name).toEqual([a.stuckSeconds, a.idleBps, a.withdrawableBps, a.firstTryFailures, a.runsExecuted].map(fmt));
    }
    expect(run2.arms["A (Equalize)"]).toEqual(run1.arms["A (Equalize)"]); // "run 2's A, whose row equals run 1's"
    // Each vault row's context: E's idle, B against C2 with D beside it, EARNED only in spec §4.3's words.
    expect(flat).toContain("+1.07 pp, above the 0.5 pp allowance: no win by the rule, and E is the ungated trigger");
    expect(flat).toContain("D, the tuned rule with no ensemble, had the same 72 s");
    expect(flat).toContain("conditionally better at some times (anytime-valid); never a skill result");
    expect(flat).toContain("none of these rows is evidence of protection");
    // The hero chart, from make demo's file, with its no-claims label and the honest row.
    expect(sec).toContain("](reports/figures/hero.svg)");
    expect(existsSync(join(ROOT, "reports/figures/hero.svg"))).toBe(true);
    const demo = JSON.parse(readFileSync(join(ROOT, "reports/demo/demo.json"), "utf8")) as { counts: { runsB: number; diffs: number } };
    expect(flat).toContain(`Runs of the Foresight vault: ${demo.counts.runsB}; runs whose plans differ from the bot's: ${demo.counts.diffs}.`);
    expect(flat).toContain("(`make demo`, `0318e8b`; no claims)");
  });

  it("states F1, step 5, the Mini on chain and FR-MAIN's funding in the status line (phase J)", () => {
    const flat = top.replace(/\s+/g, " ");
    expect(flat).toContain("**Status (2026-12-04).** The pre-registration is frozen (F1, `eedcf1e`)");
    expect(flat).toContain("the Mini (its Lasna side recorded at `c4ab0b3`, its commits, wiring and lock at `b23a4e6`), run on 2026-12-03");
    // Orchestrator decision (3), phase K: FR-MAIN is not deployed, and no mainnet sentence promises it.
    expect(flat).toContain("FR-MAIN, the mainnet shadow, is built and fork-rehearsed but not deployed for this submission, so nothing is live.");
    expect(flat).not.toMatch(/waits for its Lasna funding|the Lasna side and the run wait for funding|waits for its funding/);
    const row = readme.split("\n").find((l) => l.startsWith("| On-chain replay | The Mini"));
    expect(row).toContain("Ran on 2026-12-03 (a REPLAY, not live; no claims). Missed first: its trace did not equal the Foundry rehearsal's");
    expect(row).toContain("[`reports/mini-onchain.json`](reports/mini-onchain.json)");
    expect(readme.split("\n").find((l) => l.startsWith("| Live |"))).toContain("Not deployed for this submission: FR-MAIN is built and rehearsed end to end on forks");
  });

  it("leads with the Mini on chain: the miss first, three loops from reports/mini-onchain.json, the gate, the skipped pokes (phase J)", () => {
    type Leg = { role: string; tx: string; url: string; chainId: number };
    const on = JSON.parse(readFileSync(join(ROOT, "reports/mini-onchain.json"), "utf8")) as {
      label: string;
      showcase: { label: string; kind: string; legs: Leg[] }[];
      trace: { events: number; traceHash: string; foundry: { events: number; traceHash: string; equal: boolean } };
      summary: { publishLoops: number; publishLoopsVerified: number; rebalanceLoops: number; rebalanceLoopsVerified: number };
      pokeSkips: { reasonName: string; rrB: { blocksShort: number; minGapBlocks: number } }[];
      gate: { from: string; to: string; block: number; utc: string; coverage: number }[];
    };
    expect(on.label).toBe("On-chain, Mini (DEMO)");
    const from = top.indexOf("## On chain: the Mini (On-chain replay: a REPLAY of the KelpDAO crunch, not live; no claims)");
    expect(from).toBeGreaterThan(0);
    // The on-chain section comes first, before the transport tests, the status line and the Foundry results.
    expect(from).toBeLessThan(top.indexOf("## Also on chain: two transport tests (On-chain test)"));
    expect(top.indexOf("## Also on chain")).toBeLessThan(top.indexOf("**Status (2026-12-04).**"));
    expect(top.indexOf("**Status (2026-12-04).**")).toBeLessThan(top.indexOf("## Pre-registered results"));
    const sec = top.slice(from, top.indexOf("\n## ", from + 1));
    const flat = sec.replace(/\s+/g, " ");
    // Misses first: O4's trace check, with both counts and both hashes (abbreviated) from the record.
    expect(flat.indexOf("**Missed first: the Mini's trace check (O4).**")).toBeGreaterThan(0);
    expect(flat.indexOf("**Missed first")).toBeLessThan(flat.indexOf("**What ran**"));
    expect(on.trace.foundry.equal).toBe(false);
    const short = (h: string) => `\`${h.slice(0, 10)}…${h.slice(-4)}\``;
    expect(flat).toContain(`${on.trace.events} events on chain (trace hash ${short(on.trace.traceHash)}) against the rehearsal's ${on.trace.foundry.events} (${short(on.trace.foundry.traceHash)})`);
    expect(flat).toContain("It is a REPLAY, not live, and no claims are drawn from it.");
    expect(flat).toContain(`All ${on.summary.publishLoopsVerified} publish loops and all ${on.summary.rebalanceLoopsVerified} rebalance loops pass every check`);
    expect(on.summary.publishLoopsVerified).toBe(on.summary.publishLoops);
    expect(on.summary.rebalanceLoopsVerified).toBe(on.summary.rebalanceLoops);
    // Three full loops, every leg in order and linked to its explorer: the first publish, the gate opening, vault B's run.
    let at = -1;
    for (const i of [0, 3, 1]) {
      for (const leg of on.showcase[i].legs) {
        const link = `[\`${leg.tx}\`](${leg.url})`;
        const j = sec.indexOf(link, at + 1);
        expect(j, `${on.showcase[i].label}: ${leg.role}`).toBeGreaterThan(at);
        at = j;
      }
    }
    // The gate, in spec §11's "Gate on the replay" form with the bank onset rate; the skipped pokes with their reason.
    const g = on.gate[0];
    expect([g.from, g.to, g.block]).toEqual(["CLOSED", "CALIBRATED", 9_883_180]);
    expect(flat).toContain(`Lasna block ${g.block.toLocaleString("en-US")}, ${g.utc.slice(11, 19)} UTC`);
    expect(flat).toContain(`with a window coverage of ${g.coverage.toFixed(3)} when it opened`);
    // Spec §11's bank onset rate beside the Mini's gate; R-GATE's cause ("it opened because the forecaster began to
    // miss") is the Foundry replay's, unverified for the Mini, so the Mini's paragraph does not give it (J10-5).
    expect(flat).toContain("with a window coverage of 0.879 when it opened. It is a revocable license: across 398 bank crunches it was open at the onset 41.5% of the time, less than on ordinary ticks (63%");
    const gatePara = flat.slice(flat.indexOf("**The gate opened on chain"), flat.indexOf("**Vault B ran on the team's own triggers"));
    expect(gatePara).not.toMatch(/began to miss/);
    expect(on.pokeSkips.map((k) => k.reasonName)).toEqual(["SKIP_MIN_GAP", "SKIP_MIN_GAP", "SKIP_MIN_GAP"]);
    const shortBy = on.pokeSkips.map((k) => k.rrB.blocksShort);
    expect(flat).toContain(`RR-B had run within its ${on.pokeSkips[0].rrB.minGapBlocks}-block minimum gap (${shortBy[0]}, ${shortBy[1]} and ${shortBy[2]} blocks short)`);
    expect(flat).toContain("So no Foresight poke reached the team's scheduler on chain");
    // Spec §11 labels: "On-chain replay" above the fold (DEMO stays below it); never the tape hash as a PreRegistry entry.
    expect(top).not.toMatch(/\bDEMO\b/);
    expect(readme).not.toMatch(/tape hash[^.]*(?:committed|registered)[^.]*PreRegistry/i);
    expect(readme.replace(/\s+/g, " ")).toContain("The Mini window's tape hash is not an entry: it is fixed when the tape opens and attested when it closes");
  });

  it("gives the vault table a By the rule column, P6's E against B and D, the DECLARE-7/8 clause and the O4 subsection (phase J)", () => {
    const flat = top.replace(/\s+/g, " ");
    const header = top.split("\n").find((l) => l.startsWith("| Arm (Foundry replay, `0318e8b`)"))!;
    expect(header.split("|").map((c) => c.trim()).at(-2)).toMatch(/^By the rule \(spec §8/);
    const row = (arm: string) => top.split("\n").find((l) => l.startsWith(`| ${arm} |`))!.split("|").at(-2)!.trim();
    expect(row("B, run 1")).toMatch(/^\*\*the verdict: no win\*\* \(against D, a tie on stuck time\)/);
    expect(row("B, run 1")).toContain("against C2: meets it on this one tape (−2.52 pp idle), but D, with no ensemble, had the same 72 s");
    expect(row("E, run 2 (no verdict by design)")).toContain("against A: no (+1.07 pp idle); within run 2, against B and D: meets it on this one tape (+0.25 and +0.38 pp idle)");
    expect(flat).toContain("Within run 2, E against B and against D meets the rule on this one tape (0 against 72 s, at +0.25 and +0.38 pp idle): on this tape, reacting without the gate did at least as well; descriptive, one tape, not a verdict");
    expect(flat).toContain("the scorer was declared after the run's printed summaries were seen and before it read the events (`research/v12/DECLARE-7.md`), and one of its fields was corrected post hoc (`research/v12/DECLARE-8.md`)");
    expect(flat).toContain("one later gate change came at twin tick 909 (08:15 UTC on 04-19) instead of 930");
    expect(readme.replace(/\s+/g, " ")).toContain("our arm E shows (in our simulation, S0.1e) that sooner runs of plain Equalize can hurt");
    const o4 = top.indexOf("### The Mini's trace check (O4): missed");
    expect(o4).toBeGreaterThan(top.indexOf("## Pre-registered results"));
    expect(o4).toBeLessThan(top.indexOf("## Run it"));
    const sub = flat.slice(flat.indexOf("### The Mini's trace check (O4): missed"), flat.indexOf("## Run it"));
    expect(sub).toContain("Published as missed; nothing was re-tuned");
    expect(sub).toContain("Foundry's test library delivers every log with a zero transaction hash, so no Foundry run before the post-hoc clock replay set it");
    expect(sub).toContain("every Foundry run behind the pre-registered checks (the warm start, `make reproduce`, `make mini-state`, `make mini`) ran with the cross bit never set");
    expect(sub).not.toMatch(/has ever set it|every Foundry replay so far|last digits/);
    expect(sub).toContain("differ from the fifth decimal place on. The clock replay attributes that, without reproducing it,");
    expect(sub).toContain("**Harness fidelity, disclosed:**");
    // Every sentence with a number from the post-hoc clock replay says "post hoc" (spec §11 "Numbers").
    for (const n of ["949 of 949", "921 of 921"]) {
      const i = sub.indexOf(n);
      expect(i, n).toBeGreaterThan(0);
      const sentence = sub.slice(sub.lastIndexOf(". ", i) + 2, sub.indexOf(". ", i));
      expect(sentence, n).toMatch(/post hoc/i);
    }
  });

  it("shows S0.2 loop 1's four transactions under the title, with the honest line (J6-3)", () => {
    const loops = JSON.parse(readFileSync(join(ROOT, "reports/s02-loops.json"), "utf8")) as {
      passMark: number;
      tally: { poked: number; passed: number };
      loops: { ping: { tx: string }; poke: { tx: string }; processed: { tx: string }; ack: { tx: string }; outcome: string }[];
    };
    const l = loops.loops[0];
    const head = readme.slice(0, readme.indexOf("## Run it"));
    expect(head).toContain("**Transport test (On-chain test, S0.2):**");
    const links = [
      `https://sepolia.basescan.org/tx/${l.ping.tx}`,
      `https://lasna.reactscan.net/tx/${l.poke.tx}`,
      `https://sepolia.basescan.org/tx/${l.processed.tx}`,
      `https://lasna.reactscan.net/tx/${l.ack.tx}`,
    ];
    let at = -1;
    for (const u of links) {
      const i = head.indexOf(u);
      expect(i, u).toBeGreaterThan(at); // ping, poke and request, callback, ack, in that order
      at = i;
    }
    expect(l.outcome).toBe("NoOp");
    expect(head.replace(/\s+/g, " ")).toContain(
      `The team allocator answered \`NoOp\` or \`Cooldown\`, so no funds moved; ${loops.tally.passed} of ${loops.tally.poked} poked loops passed (pass mark: ${loops.passMark} of ${loops.passMark}).`,
    );
  });

  it("names 'the network, with the linear head' in the first sentence that gives its measured effect (J6-5)", () => {
    const flat = top.replace(/\s+/g, " ");
    const first = flat.search(/7\.5 bp|14 of 3,206|643 of 2,248|0\.5 bp/);
    expect(first).toBeGreaterThan(0);
    const sentence = flat.slice(flat.lastIndexOf(". ", first) + 2, first);
    expect(sentence).toContain("the network, with the linear head");
  });

  it("states what holds at the commit, never 'in build' (J6-7)", () => {
    for (const f of ["README.md", "docs/gate.md", "app/src/content/home.md"]) {
      const t = readFileSync(join(ROOT, f), "utf8").replace(/\s+/g, " ");
      expect(/v1\.2 in build|\(in build\)|v1\.2 is in build|before release|being built/.test(t), f).toBe(false);
      expect(t.includes("`f4baa35`"), f).toBe(true);
      expect(t.includes("The TypeScript twin reproduces the warm start's hashes; its publish path is not covered yet"), f).toBe(true);
    }
    const row = readme.split("\n").find((l) => l.startsWith("| Foundry | The full loop"));
    expect(row).toContain("Passes on v1.2 at `f4baa35`");
    expect(row).toContain("`test/reactive/ClosedGatePoke.t.sol`");
    const below = readme.slice(readme.indexOf(TOP_END)).replace(/\s+/g, " ");
    expect(below).toContain("`forge test` (default profile) 556 passed, with 3 skipped that need an environment variable");
    expect(below).toContain("the reactive profile 286 of 286");
  });

  it("leads with our own static-mode strategy contract, its idle cost and 'not a win' in the same pair of sentences (J6-8)", () => {
    const sentences = top
      .replace(/\s+/g, " ")
      .replace(/\*\*/g, "")
      .split(/(?<=\.) (?=[A-Z])/);
    const i = sentences.findIndex((s) =>
      s.startsWith(
        "In the sketch, the arm that helped is our own strategy contract (ForesightStrategy) in its static mode, with no forecast and no AI (lab arm C2)",
      ),
    );
    expect(i).toBe(1); // the README's second sentence
    const pair = sentences.slice(i, i + 2).join(" ");
    expect(pair).toMatch(/\d pp more idle/);
    expect(pair).toContain("not a win by our pre-declared rule");
    expect(readme).not.toMatch(/beats? the bot/i);
  });

  it("gives the sabotage test next to Worst case, labelled Foundry, with reports/sabotage.json's numbers (J6-9)", () => {
    const sab = JSON.parse(readFileSync(join(ROOT, "reports/sabotage.json"), "utf8")) as {
      label: string;
      gateLeavesCalibratedAfterTicks: number;
      hedgeWeightBelow5pctAfterTicks: number[];
    };
    const flat = readme.replace(/\s+/g, " ");
    const worst = flat.indexOf("**Worst case.**");
    const rail = flat.indexOf("**Safety rail** (Foundry");
    expect(worst).toBeGreaterThan(0);
    expect(rail).toBeGreaterThan(worst);
    expect(rail - worst).toBeLessThan(1500);
    const para = flat.slice(rail, flat.indexOf("## ", rail));
    expect(sab.label).toBe("Foundry");
    expect(para).toContain("If the network breaks, the coverage gate is what stops the vault acting on it");
    expect(para).toContain(`after ${sab.gateLeavesCalibratedAfterTicks} ticks`);
    const w = sab.hedgeWeightBelow5pctAfterTicks;
    expect(para).toContain(`${Math.min(...w)}–${Math.max(...w)} ticks`);
    expect(para).toContain("reports/sabotage.json");
  });

  it("keeps 'In one minute' to five bullets of at most two lines, one number each (J6-10)", () => {
    const from = top.indexOf("## In one minute");
    const sec = top.slice(from, top.indexOf("\n## ", from + 1));
    const bullets = sec.split("\n- ").slice(1);
    expect(bullets.map((b) => /^\*\*([^*]+)\*\*/.exec(b)?.[1])).toEqual([
      "The gap.",
      "The fix, with no AI.",
      "What the sketch showed",
      "What the AI changes",
      "Cost",
    ]);
    for (const b of bullets) {
      expect(b.trimEnd().split("\n").length, b).toBeLessThanOrEqual(2);
      expect(b.trimEnd().split("\n").every((l) => l.length <= 120), b).toBe(true);
      expect(numberTokens(b.replace(/\n/g, " ")), b).toHaveLength(1);
    }
  });

  it("labels every row of the results table Live, On-chain replay, On-chain test, Foundry or Twin", () => {
    const from = top.indexOf("## Where each result comes from");
    const section = top.slice(from, top.indexOf("\n## ", from + 1));
    const rows = section.split("\n").filter((l) => l.startsWith("| ") && !l.startsWith("| Label") && !l.startsWith("|---"));
    expect(rows.length).toBeGreaterThan(4);
    for (const r of rows) expect(["Live", "On-chain replay", "On-chain test", "Foundry", "Twin"], r).toContain(r.split("|")[1].trim());
  });

  it("keeps internal names below the fold and v1 results under a dated heading", () => {
    for (const name of INTERNAL_NAMES) expect(new RegExp(`\\b${name}\\b`).test(top), name).toBe(false);
    expect(readme).toMatch(/^## Earlier configuration \(v1, \d{4}-\d{2}-\d{2}\)$/m);
    expect(readme.indexOf("1.254")).toBeGreaterThan(readme.indexOf("## Earlier configuration (v1"));
  });

  it("gives the network's measured effect with the clamp caveat and the material-publish flips beside the run flips", () => {
    const flat = top.replace(/\s+/g, " ");
    expect(flat).toMatch(/7\.5 bp/);
    const kelp = flat.indexOf("0.5 bp");
    expect(kelp).toBeGreaterThan(0);
    expect(flat.slice(kelp, kelp + 300)).toMatch(/clamp/);
    for (let runs = flat.indexOf("0 of 26"); runs >= 0; runs = flat.indexOf("0 of 26", runs + 1)) {
      const near = flat.slice(Math.max(0, runs - 300), runs + 300);
      expect(near, "material-publish flips next to the run-plan flips").toMatch(/5 of 22/);
      expect(near, "material-publish flips next to the run-plan flips").toMatch(/643 of 2,248/);
    }
    expect(flat).not.toMatch(/(?<![\d.])11 ?bp/);
  });
});

describe("docs/video.md, docs/gate.md, docs/upstream-d9-note.md", () => {
  const read = (p: string) => readFileSync(join(ROOT, p), "utf8");

  it("lint clean, numbers included (the real prereg_numbers.json, as the CI step reads it)", () => {
    knownNumbers();
    expect(lintFiles(ROOT, ["docs/video.md", "docs/gate.md", "docs/upstream-d9-note.md"]).findings).toEqual([]);
  });

  it("quote no fuzz-run count, and the upstream note gives the float twin's result with its sets", () => {
    for (const f of ["docs/video.md", "docs/upstream-d9-note.md", "docs/gate.md"]) expect(read(f), f).not.toMatch(/32,768/);
    const note = read("docs/upstream-d9-note.md").replace(/\s+/g, " ");
    expect(note).toContain(
      "In our float simulation (S0.1c), our learner is not distinguishable from a well-tuned conformal rule on the July holdout and bank-clean.",
    );
  });

  it("gate.md states the post-hoc rerun with its label and the crunch window, and splits publish from poke", () => {
    const gate = read("docs/gate.md");
    const flat = gate.replace(/\s+/g, " ");
    expect(flat).toContain("S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)");
    expect(flat).toMatch(/Rerun post hoc under that design, the check missed its tolerances again/);
    expect(flat).toMatch(/the crunch window held/);
    expect(flat).toMatch(/S0\.1, S0\.1d|S0\.1's and the floor result S0\.1d's/);
    expect(flat).toContain("POST HOC), §14, §16): coverage");
    expect(flat).toContain("except one reopening late in the tape at tick 909 instead of 930");
    for (const stale of ["being checked", "lane headroom"]) expect(gate, stale).not.toContain(stale);
    expect(read("docs/video.md")).toContain("Five learners train or adapt inside");
    expect(read("docs/video.md").replace(/\s+/g, " ")).toContain(
      "with the trigger's stuck-minutes beside it and with the ungated-trigger qualifier (spec §11)",
    );
  });

  it("gate.md states the phase E rule: a closed gate never pokes, at the send and at the ack; EARNED -> CALIBRATED may", () => {
    const gate = read("docs/gate.md");
    expect(gate).toMatch(/^material = \(a tier change or a forecast move\) and tier >= CALIBRATED at the send$/m);
    expect(gate).toMatch(/^\/\/ Poke: only on the ack of a material publish, and only while tier >= CALIBRATED when the ack arrives\.$/m);
    expect(gate).toMatch(/^ {4}if tier < CALIBRATED: nothing +\/\/ the gate closed meanwhile: no poke, no RRPokeSkipped$/m);
    expect(gate).toMatch(/^\/\/ A closed gate never pokes\. EARNED -> CALIBRATED keeps the gate open: that wind-down is material and may poke\.$/m);
    const flat = gate.replace(/\s+/g, " ");
    expect(flat).toContain("The wind-down is not material and never pokes");
    for (const f of ["README.md", "docs/gate.md", "app/src/content/tiers.md"]) expect(read(f).replace(/\s+/g, " "), f).toMatch(/closed gate never pokes/i);
    expect(read("docs/upstream-d9-note.md").replace(/\s+/g, " ")).toMatch(/pay for the callback of each send it allows: at most one per min gap/);
  });

  it("the video is three beats in 2:50 with no internal names", () => {
    const video = read("docs/video.md");
    for (const b of ["Beat one", "Beat two", "Beat three"]) expect(video).toContain(b);
    expect(video).toMatch(/2:40–2:50/);
    const script = video.slice(video.indexOf("| Time"));
    for (const name of INTERNAL_NAMES) expect(new RegExp(`\\b${name}\\b`).test(script), name).toBe(false);
  });
});

describe("command blocks written for the user", () => {
  /** Docs P7 owns whose shell blocks the user pastes into an interactive zsh, where "#" comments break. */
  const DOCS = [
    "README.md",
    "docs/video.md",
    "docs/gate.md",
    "docs/upstream-d9-note.md",
    "docs/vault.md",
    "docs/architecture.md",
    "docs/operations.md",
    "docs/reactive.md",
    "docs/lab.md",
    "docs/brain-api.md",
  ];

  it("hold no shell comments, no <placeholder> (a redirection in zsh) and no key outside the keystore", () => {
    for (const f of DOCS) {
      const lines = readFileSync(join(ROOT, f), "utf8").split("\n");
      let fence: string | null = null;
      let shell = false;
      lines.forEach((l, i) => {
        const m = /^\s*(```|~~~)(\S*)/.exec(l);
        if (fence === null && m) {
          fence = m[1];
          shell = ["bash", "sh", "zsh", "shell", "console"].includes(m[2]);
          return;
        }
        if (fence !== null && l.trim().startsWith(fence)) {
          fence = null;
          return;
        }
        if (fence === null || !shell) return;
        expect(l, `${f}:${i + 1}`).not.toMatch(/(^|\s)#/);
        expect(l, `${f}:${i + 1}`).not.toMatch(/(^|[\s=])<[A-Za-z]/);
        expect(l, `${f}:${i + 1}`).not.toMatch(/--private-key|--ledger|_PK=|PRIVATE_KEY/);
        if (/forge script .*--broadcast/.test(l) && !/--unlocked/.test(l)) expect(l, `${f}:${i + 1}`).toMatch(/--account deployer/);
        if (/^\s*cast send\b|tape\/driver\.ts/.test(l)) expect(l, `${f}:${i + 1}`).toMatch(/--account deployer/);
      });
    }
  });

  it("give every inline `cast send` and tape driver run the keystore account and $VARIABLE names, never a <placeholder>", () => {
    let seen = 0;
    for (const f of DOCS) {
      const text = readFileSync(join(ROOT, f), "utf8");
      for (const m of text.matchAll(/(?<!`)`(?!`)((?:cast send|npx tsx tape\/driver\.ts)[^`]*)`/g)) {
        const span = m[1].replace(/\s+/g, " ");
        seen++;
        expect(span, `${f}: ${span}`).toMatch(/--account deployer/);
        expect(span, `${f}: ${span}`).not.toMatch(/<[A-Za-z]/);
        expect(span, `${f}: ${span}`).not.toMatch(/…/);
      }
    }
    expect(seen).toBeGreaterThanOrEqual(4);
  });

  it("cite no private design record", () => {
    for (const f of [...DOCS, "app/README.md"]) expect(readFileSync(join(ROOT, f), "utf8"), f).not.toMatch(/design-record/);
  });

  it("operations.md runs O4's probe and tape steps exactly as tape/driver.ts prints them (keystore signer)", () => {
    const ops = readFileSync(join(ROOT, "docs/operations.md"), "utf8");
    expect(ops).toContain("```bash\n" + O4_USAGE + "\n```");
    expect(ops).not.toMatch(/waits for a keystore option/);
    expect(readFileSync(join(ROOT, "docs/lab.md"), "utf8")).not.toMatch(/waits for a keystore option/);
    for (const v of ["PHASE=check forge script script/Mini.s.sol:MiniWire --rpc-url $LASNA_RPC\nPHASE=wire-base", "--window $LOCK_BLOCK", "--profile lab|mini|main", "SCAN_GAP", "LASNA_RPC=http://127.0.0.1:18546"]) {
      expect(ops, v).toContain(v);
    }
    const flat = ops.replace(/\s+/g, " ");
    expect(flat).toContain("PREREG, CONFIG (`tierParamsHash` and `modelParamsHash` of `deploy/fr-params.json`), MODEL = `modelHash` and STATE = `stateHash`");
    expect(flat).toContain("`PHASE=wire-lasna` refuses until the Mini's PreRegistry holds PREREG, CONFIG × 2 and FR-LAB's STATE");
    expect(flat).toMatch(/`PHASE=reactive` needs `FR_MAIN_DAYS` or `FR_MAIN_FUND_WEI` in a rehearsal too/);
    expect(flat).toMatch(/`ops\/loops\.ts` tracks each loop read-only\. It reads the logs in spans each RPC accepts/);
  });

  it("operations.md rehearses with forge's records redirected, never by deleting them", () => {
    const ops = readFileSync(join(ROOT, "docs/operations.md"), "utf8");
    expect(ops).not.toMatch(/rm -rf broadcast/);
    expect(ops).toMatch(/export FOUNDRY_BROADCAST="\$S\/broadcast" FOUNDRY_CACHE_PATH="\$S\/cache"/);
    expect(ops).toMatch(/cp cache\/solidity-files-cache\.json "\$S\/cache\/"/);
    expect(ops).toMatch(/cast rpc anvil_mine/);
    expect(ops).toMatch(/cp reports\/deployments\/mini-base\.json reports\/tmp\/mini-rehearsal\//);
    for (const v of ["FR_NO_INIT", "DEPLOY_CFG", "FR_MAIN_DAYS", "FR_MAIN_FUND_WEI", "SKIP_COMMIT_CHECK"]) expect(ops, v).toContain(v);
    expect(ops.replace(/\s+/g, " ")).toMatch(/with FR-MAIN still paused, `setKind\(MAIN_FORWARD, true\)` → `initState` → `lockConfig`, and `resume` last/);
  });
});

describe("claims lint: the phase D verifier's holes", () => {
  it("exempts a question only when 'No' closes or a negated clause follows, never 'No doubt' or 'No question'", () => {
    for (const s of [
      "Does it beat the tuned rule? No doubt it does.",
      "Does it beat the tuned rule? No question.",
      "Does it beat the tuned rule? No question about it.",
      "Does it beat the tuned rule? No, it does.",
      "Does it beat the tuned rule? No. It did.",
      "Does it beat the tuned rule? No, the ensemble does.",
      "Does it beat the tuned rule? No: it does, by far.",
      "Does it beat the tuned rule? Nope.",
      "Does it beat the tuned rule? No wonder it does.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
    for (const ok of [
      "Does it beat the tuned rule? No.",
      "Does it beat the tuned rule? No",
      "Does it beat the tuned rule? **No**.",
      "Does it beat the tuned rule? No, it does not.",
      "Does it beat the tuned rule? No it doesn't.",
      "Does it beat the tuned rule? No: every CI includes 1.",
      "Does it beat the tuned rule? No; the intervals include 1.",
      "Does it beat the tuned rule? No. The test had little power.",
      "Does it beat the tuned rule?\n\nNo\n\nThe ensemble is calibrated.",
      "| Does the network alone do better than a well-tuned conformal rule? | No: every CI includes 1 |",
      "| Does it beat the tuned rule? | No | 0.985 |",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
    const t = "Does it beat the tuned rule? No doubt.";
    expect(questionAnsweredNo(t, t.indexOf("?"))).toBe(false);
    expect(questionAnsweredNo("It beat the tuned rule.", 5)).toBeNull();
  });

  it("reads 'nobody can say', 'no one can say', 'impossible that' and 'hard to argue that' as double negations", () => {
    for (const s of [
      "Nobody can say it does not beat the tuned rule.",
      "No one can say that the ensemble did not outperform the rule.",
      "It is impossible that it did not beat the tuned rule.",
      "It is hard to argue that it does not beat the tuned rule.",
      "Nobody could say the gate did not anticipate the crunch.",
    ]) {
      expect(rulesOf(s).length, s).toBe(1);
    }
    for (const ok of ["No one can say whether it can beat the tuned rule.", "It does not beat the tuned rule."]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });

  it("does not read a backslash-escaped \\<!-- as a comment opener (Markdown shows it as text)", () => {
    for (const s of [
      "\\<!-- It beats the rule. -->",
      "Text \\<!-- It beats the rule. --> more.",
      "\\<!--\nIt beats the rule.\n-->",
      "\\\\\\<!-- It beats the rule. -->",
    ]) {
      expect(rulesOf(s), JSON.stringify(s)).toEqual(["must-not-1"]);
    }
    for (const hidden of ["<!-- It beats the rule. -->", "\\\\<!-- It beats the rule. -->", "<!--\nIt beats the rule.\n-->"]) {
      expect(rulesOf(hidden), JSON.stringify(hidden)).toEqual([]);
    }
    expect(rulesOf("Ratio \\<!-- 0.98 -->.", { numbers: [], checkNumbers: true })).toEqual(["number"]);
  });

  it("item 1: 'superior to', 'outpaces', 'edges out', 'comes out ahead of' and 'wins over' the rule", () => {
    for (const s of [
      "The ensemble is superior to the tuned rule.",
      "The ensemble outpaces the tuned rule.",
      "The ensemble outpaced CPg on the bank.",
      "The ensemble edges out the tuned rule.",
      "The ensemble edged out a well-tuned conformal rule.",
      "The ensemble comes out ahead of the tuned rule.",
      "The ensemble came out ahead of the tuned baseline.",
      "The ensemble wins over the tuned rule.",
      "The ensemble won over the tuned rule on July.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
    for (const ok of [
      "The ensemble is not superior to the tuned rule.",
      "The ensemble does not edge out the tuned rule.",
      "The ensemble never came out ahead of the tuned rule.",
      "The tuned rule wins over the bank's calm weeks.",
      "It came out ahead of schedule.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });

  it("item 3: depositors better protected, shielded, their funds kept safe, in a sentence that names a forecaster or 'it'", () => {
    for (const s of [
      "With Foresight, depositors are better protected.",
      "Thanks to the forecast, depositors were safer.",
      "Because the trigger acts at once, depositors are protected.",
      "It shields depositors from supply runs.",
      "The ensemble shields users.",
      "The forecast keeps depositors' funds safe.",
      "It keeps depositors’ funds safe in a crunch.",
      "It protects users.",
      "In a crunch it also protects depositors.",
      "This protects depositors.",
      "| Foresight | protects depositors |",
      "Poking the scheduler protects depositors.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-3"]);
    }
    for (const ok of [
      "Depositors are better protected by a deeper market.",
      "A static floor protects depositors at an idle cost.",
      "The curator's caps protect users.",
      "Foresight does not protect depositors.",
      "It does not shield depositors.",
      "No forecast protects depositors better than a static floor.",
      "The forecast never keeps depositors' funds safe.",
      "| What protected depositors, then? | A withdrawable floor, at about one point of idle. That needs no AI. |",
      "Does the forecast protect depositors? No.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
    const t = "It protects users.";
    expect(forecasterAgent(t, 3, 17)).toBe(true);
    const u = "The floor protects users.";
    expect(forecasterAgent(u, 10, 24)).toBe(false);
  });

  it("item 14: the older ratios rounded to two decimals, as bare ratios in prose, unless labelled", () => {
    for (const [s, n] of [
      ["Model/FROZEN 0.87 on the bank.", 1],
      ["Ratio 0.70 on KelpDAO.", 1],
      ["Model/CP* 1.13, 1.25 and 1.29.", 3],
      ["| Model / CP* | 1.25 [1.24, 1.27] |", 1],
    ] as const) {
      expect(rulesOf(s), s).toEqual(new Array(n).fill("must-not-14"));
    }
    for (const ok of [
      "Model/CP* 1.25 in the v1 study.",
      "## Earlier configuration (v1)\n\nModel 1.25.",
      "| Claim (S0.1) | bank |\n|---|---|\n| Model | 1.29 |",
      "It holds +0.70 pp more idle.",
      "C2 scores +0.70.",
      "It took 1.25 h.",
      "Coverage moved 0.87%.",
      "A 1.13x ratio.",
      "Ratios 1.2, 0.9, 0.7 and 1.3.",
      "Values 11.25, 0.875 and 1.135.",
      "```\nratio 1.25\n```",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
    expect(lintText("const x = { raw: 1.25, pad: '1.25rem' };", "app/src/x.ts")).toEqual([]);
    expect(lintText("<p>Model/CP* 1.25</p>", "app/index.html").map((f) => f.rule)).toEqual(["must-not-14"]);
  });
});

describe("claims lint: the phase E probe holes (phase F)", () => {
  it("reads an un-negated claim word after 'No' and its mark as a yes, unless the rule is its subject", () => {
    for (const s of [
      "Does it beat the tuned rule? No: it crushes it.",
      "Does it beat the tuned rule? No. It beats it easily.",
      "Does it beat the tuned rule? No, it comes out ahead.",
      "Does it beat the tuned rule? No: the ensemble wins.",
      "Does it beat the tuned rule? No; it does better on the bank.",
      "Does it surpass the tuned rule? No. Better: it trounces it.",
      "| Does it beat the tuned rule? | No | It eclipses it on every set |",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
    for (const ok of [
      "Does it beat the tuned rule? No: the rule wins.",
      "Does it surpass the tuned rule? No: at best it ties.",
      "Does it surpass the tuned rule? No: worse, not better.",
      "Does it beat the tuned rule? No. The test had little power.",
      "| Does the network alone do better than a well-tuned conformal rule? | No: every CI includes 1 |",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
    expect(claimsAfterNo(" it outshines it.")).toBe(true);
    expect(claimsAfterNo(" it is not better.")).toBe(false);
  });

  it("item 1: eclipses, bests, trounces, outshines, crushes, pulls ahead of, the upper hand, leaves behind, a lower loss", () => {
    for (const s of [
      "The ensemble eclipses the tuned rule.",
      "The ensemble bests the tuned rule.",
      "The ensemble trounced the tuned rule.",
      "The ensemble outshines the tuned rule.",
      "The ensemble outshone CPg on the bank.",
      "The ensemble crushes the tuned rule.",
      "The ensemble pulls ahead of the tuned rule.",
      "The ensemble has the upper hand over the tuned rule.",
      "The ensemble leaves the tuned rule behind.",
      "The ensemble left the tuned rule far behind.",
      "The ensemble leaves behind the tuned rule.",
      "The ensemble's loss is lower than the tuned rule's.",
      "Its L90 was slightly below that of the tuned rule.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
    for (const ok of [
      "The ensemble does not eclipse the tuned rule.",
      "The ensemble is eclipsed by the tuned rule.",
      "The ensemble's loss is not lower than the tuned rule's.",
      "The ensemble never had the upper hand over the tuned rule.",
      "The best tuned rule is CPg.",
      "It left the room behind.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });

  it("reads hardly say, absurd to say, no one would claim and only a fool would say as double negations", () => {
    for (const s of [
      "One could hardly say it does not beat the tuned rule.",
      "It would be absurd to say it does not beat the tuned rule.",
      "No one would claim it does not beat the tuned rule.",
      "Only a fool would say it does not beat the tuned rule.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
  });

  it("item 14: a ratio written as a multiple of the rule, full or rounded", () => {
    for (const s of [
      "Its loss was 1.25× the tuned rule's.",
      "Its loss was 1.25x the tuned rule.",
      "Its loss was 1.25 × the rule.",
      "It ran at 1.254x the tuned rule.",
      "It was 0.87 times the tuned rule.",
      "It was 1.29x that of CPg.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-14"]);
    }
    expect(rulesOf("In v1 its loss was 1.25× the tuned rule's.")).toEqual([]);
    expect(rulesOf("It took 1.25x the time.")).toEqual([]);
  });

  it("item 3: guards, safeguards, lenders, the vault's users, exits, inserted agents, a shield, stuck time", () => {
    for (const s of [
      "The forecast guards depositors.",
      "The forecast safeguards depositors.",
      "Foresight protects lenders.",
      "It protects the vault's users.",
      "Depositors' exits are protected by the ensemble.",
      "Depositors, thanks to Foresight, are protected.",
      "Foresight is a shield for depositors.",
      "The forecast reduces stuck time for depositors.",
      "The network reduced depositors' stuck time.",
      "The forecast makes depositors safer.",
      "The forecast, in a crunch, protects depositors.",
      "Not just the forecast protects depositors.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-3"]);
    }
  });

  it("item 3's sentence forms need the forecaster as agent, and honour 'not by the forecast' and '<X> does not'", () => {
    for (const ok of [
      "Depositors are protected by the floor, not by the forecast.",
      "A static floor protects depositors; the forecast does not.",
      "When the forecast is wrong, a static floor still protects depositors.",
      "A static floor, not the forecast, protects depositors.",
      "The forecast does not, but the floor protects depositors.",
      "Depositors are safer with a floor, which the forecast does not change.",
      "In our simulations the floor reduced stuck time at an idle cost.",
      "Reacting sooner did not reduce stuck time.",
      "The forecast gives no protection for depositors.",
      "The forecast is not a shield for depositors.",
      "The forecast is no shield for depositors.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
    const t = "Depositors' exits are protected by the ensemble.";
    expect(forecasterAgent(t, 0, t.indexOf("protected") + 9, t.indexOf("are"), "passive")).toBe(true);
    const u = "Depositors are protected by the floor, not by the forecast.";
    expect(forecasterAgent(u, 0, u.indexOf("protected") + 9, u.indexOf("are"), "passive")).toBe(false);
  });

  it("closes a comment at '--!>', and reads '<!-->' and '<!--->' as empty comments", () => {
    for (const s of [
      "<!-- x --!> It beats the rule. -->",
      "Text <!-- x --!> it beats the rule.",
      "<!--\nhidden\n--!> It beats the rule.",
      "<!--> It beats the rule. -->",
      "<!---> It beats the rule. -->",
    ]) {
      expect(rulesOf(s), JSON.stringify(s)).toEqual(["must-not-1"]);
    }
    expect(lintText("<p><!-- x --!>It beats the rule.</p>", "app/index.html").map((f) => f.rule)).toEqual(["must-not-1"]);
    for (const hidden of ["<!-- It beats the rule. -->", "<!--\nIt beats the rule.\n-->"]) {
      expect(rulesOf(hidden), JSON.stringify(hidden)).toEqual([]);
    }
  });

  it("reads 'Not to be said', 'never say', 'Nothing … shows that' and 'nobody can say … whether' as denials", () => {
    for (const ok of [
      "**Not to be said:** that the trigger, forecasting or the ensemble reduces stuck time or protects depositors (no forecast arm met the winner rule); that the ensemble surpasses the tuned rule.",
      "Never say that the ensemble is better than the tuned rule.",
      "We never say the forecast protects depositors.",
      "Nothing in these results shows that the ensemble is better than the tuned rule.",
      "Nobody can say yet whether the ensemble, on forward data, surpasses the tuned rule.",
      "It would be wrong to say it surpasses the tuned rule.",
      "It would be wrong to say it helps; it does not surpass the tuned rule.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
    for (const s of [
      "Never say that the ensemble is not better than the tuned rule.",
      "Nothing in these results shows that the ensemble is not better than the tuned rule.",
      "Not to be said: that the forecast does not surpass the tuned rule.",
      "Nobody can say whether the ensemble, on forward data, surpasses the tuned rule; it does.",
      "We do not claim that the ensemble surpasses the tuned rule, but it does.",
      "It would be wrong to say it helps; it surpasses the tuned rule.",
      "No one can deny that it surpasses the tuned rule.",
      "We never said so, but the ensemble surpasses the tuned rule.",
      "Nothing in S0.1c shows that it helps; yet the ensemble surpasses the tuned rule.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
    expect(rulesOf("Never say the forecast does not protect depositors.")).toEqual(["must-not-3"]);
  });

  it("counts a rounded item-14 number only in a sentence, cell, row label or column header about a ratio, a loss or the rule", () => {
    for (const ok of [
      "| Set | B open | D open |\n|---|---|---|\n| Bank-clean | 0.70 | 0.78 |",
      "The gate was open 0.70 of the time on bank-clean.",
      "Coverage was 0.87 on the holdout window.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
    for (const s of [
      "The L90 ratio was 1.25 on the bank.",
      "Its loss against CPg was 0.87.",
      "| Set | Model/CP* |\n|---|---|\n| Bank | 1.25 |",
      "| ESN/LIN | 1.13 |",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-14"]);
    }
  });

  it("clears S0.1e's gate-open share (line 138) and its 'Not to be said' list (line 377)", () => {
    const lines = readFileSync(join(ROOT, "docs/research/S0.1e-v12-tooling.md"), "utf8").split("\n");
    const findings = lintFiles(ROOT, ["docs/research/S0.1e-v12-tooling.md"], { numbersPath: "does/not/exist.json" }).findings;
    const gate = lines.findIndex((l) => l.startsWith("| Bank-clean | 0.70 |"));
    const notSaid = lines.findIndex((l) => l.startsWith("**Not to be said:**"));
    expect(gate).toBeGreaterThan(0);
    expect(notSaid).toBeGreaterThan(0);
    expect(findings.filter((f) => f.line === gate + 1 || f.line === notSaid + 1)).toEqual([]);
  });
});

describe("phase F docs (red-team Pass 6 and the phase E docs verifier)", () => {
  const read = (p: string) => readFileSync(join(ROOT, p), "utf8");
  const flat = (p: string) => read(p).replace(/\s+/g, " ");

  it("the verifier's wording: the trigger-only arm's gate, Stored or Clamped, P_DELTA, the pitch's words, the twin", () => {
    expect(flat("README.md")).toContain("only while the gate is open (the trigger-only arm E has no gate)");
    expect(flat("docs/gate.md")).toContain("after a Stored or Clamped acknowledgement it pokes the team's scheduler");
    expect(flat("docs/gate.md")).not.toContain("after a stored acknowledgement");
    expect(flat("docs/reactive.md")).toContain("a publish sent material is resent with `P_DELTA`");
    expect(flat("docs/video.md")).toContain('as the pitch words it (spec v1.1 §2: "a 25,133 ETH supply run by curator vaults")');
    expect(flat("README.md")).toContain("for FR-LAB, FR-BASE and FR-E (REPLAY, not live); its publish path is not covered yet.");
    expect(flat("docs/video.md")).toContain("In our bank simulation the network, with the linear head, moves the forecast");
    // Prose wrapped at 120 columns (table rows and lines holding a link cannot be): all of the README, architecture §5.
    const prose = (l: string) => !l.trimStart().startsWith("|") && !l.includes("](") && !l.includes("http");
    const arch = read("docs/architecture.md");
    const s5 = arch.slice(arch.indexOf("## 5. State machines"), arch.indexOf("## 6. "));
    for (const [f, text] of [
      ["README.md", read("README.md")],
      ["docs/architecture.md §5", s5],
    ] as const) {
      for (const l of text.split("\n")) if (prose(l)) expect(l.length, `${f}: ${l.slice(0, 60)}`).toBeLessThanOrEqual(120);
    }
  });

  it("every doc that describes the keeper fallback says it rides on material publishes only (phase F)", () => {
    for (const f of ["docs/reactive.md", "docs/architecture.md", "docs/operations.md"]) {
      const t = flat(f);
      expect(t, f).toMatch(/F_KEEPER/);
      expect(t, f).toMatch(/material publishes? only|only on a material publish/);
    }
    expect(flat("docs/reactive.md")).toContain("A closed gate makes no keeper run, as it makes no RR poke");
  });

  it("operations.md lists P4's outputs, O4's trace-hash check, the fixture targets, make twin-check and make demo-loop", () => {
    const ops = flat("docs/operations.md");
    for (const f of [
      "`reports/mini-state/initstate.json`",
      "`reports/mini-state/summary.json`",
      "`reports/mini-state/tape.json`",
      "`reports/mini/mini.json`",
      "`reports/mini/scan.json`",
      "`reports/mini/fr-lab-trace.jsonl`",
      "`reports/mini/tape.json`",
      "`reports/demo/demo.json`",
      "`make mini-state-fixture`",
      "`make mini-fixture`",
      "`make demo-fixture`",
      "`make twin-check`",
      "`make demo-loop`",
    ]) {
      expect(ops, f).toContain(f);
    }
    expect(ops).toContain("`frLabTraceHash` in `mini.json` is O4's acceptance check");
    expect(ops).toContain("`AckReceived`'s two timing fields, `landedAtMs` and `latencyBlocks`, left out");
    expect(ops).not.toMatch(/signs only with a key in its environment/);
    expect(flat("docs/lab.md")).not.toMatch(/signs only with a key in its environment/);
  });

  it("the pages workflow builds app/ with the repository's URL and deploys app/dist with the official actions", () => {
    const wf = read(".github/workflows/pages.yml");
    expect(wf).toMatch(/^on:\n {2}push:\n {4}branches: \[main\]\n {2}workflow_dispatch:$/m);
    for (const a of ["actions/configure-pages@v5", "actions/upload-pages-artifact@v3", "actions/deploy-pages@v4"]) expect(wf, a).toContain(a);
    expect(wf).toContain("FORESIGHT_REPO_URL: ${{ github.server_url }}/${{ github.repository }}/blob/${{ github.sha }}");
    expect(wf).toContain("run: npm --prefix app run build");
    expect(wf).toMatch(/path: app\/dist$/m);
    expect(wf).toContain("if: github.event.repository.private == false");
    expect(wf).toContain("if: needs.check.outputs.enabled == 'true'");
    expect(wf).not.toMatch(/secrets\.|PRIVATE_KEY|--account/);
    expect(flat("app/README.md")).toContain("Source: **GitHub Actions**");
    expect(flat("README.md")).toContain("`.github/workflows/pages.yml` publishes it to GitHub Pages");
  });
});

describe("claims lint: the phase F docs verifier's holes (phase G)", () => {
  it("item 1: edges past, outclasses, overtakes, the rule trails the ensemble, a loss that came in below the rule's", () => {
    for (const s of [
      "The ensemble edges past the tuned rule.",
      "The ensemble outclasses the tuned rule.",
      "The ensemble overtakes the tuned rule.",
      "The network overtook the tuned rule on KelpDAO.",
      "The tuned rule trails the ensemble.",
      "The tuned rule lags behind the network.",
      "The tuned rule falls behind the ensemble after a day.",
      "Its loss came in below the tuned rule's.",
      "The ensemble's loss came in below the tuned rule's.",
      "Its L90 landed below that of the tuned rule.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
    for (const ok of [
      "The ensemble does not overtake the tuned rule.",
      "The ensemble trails the tuned rule on the holdout.",
      "The tuned rule's loss came in below the ensemble's.",
      "The ensemble's loss came in above the tuned rule's.",
      "Its loss never came in below the tuned rule's.",
      "Utilization edges past 99% within minutes.",
      "Hop A overtakes hop C in gas.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });

  it("'fails to' and 'failed to' negate, so under a denying lead-in they affirm; 'did not fail to' affirms", () => {
    for (const s of [
      "Nobody can say the ensemble fails to beat the tuned rule.",
      "It would be wrong to say the network failed to outperform the tuned rule.",
      "It is not true that the ensemble fails to beat the tuned rule.",
      "The ensemble did not fail to beat the tuned rule.",
      "The ensemble didn't fail to beat the tuned rule.",
      "The ensemble never fails to beat the tuned rule.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
    for (const ok of [
      "The ensemble fails to beat the tuned rule.",
      "The network failed to outperform the tuned rule on every set.",
      "Its failure to beat the tuned rule is the result we publish.",
      "Foresight fails to protect depositors better than a static floor.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });

  it("reads the clause after 'No' for a claim word whenever the question names the rule, with or without a stem", () => {
    for (const s of [
      "Does the ensemble lose to the tuned rule? No: it crushes it.",
      "Is the network worse than a well-tuned conformal rule? No. It beats it easily.",
      "| Does the ensemble lose to the tuned rule? | No, it comes out ahead |",
      "Does the ensemble lose to the tuned rule?\n\nNo: it wins on every set.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-1"]);
    }
    for (const ok of [
      "Does the ensemble lose to the tuned rule? No: it ties it, and every CI includes 1.",
      "Does the ensemble lose to the tuned rule? No: the rule wins on the holdout and ties elsewhere.",
      "Does the ensemble lose to the tuned rule? No: at best it ties.",
      "Does the ensemble lose to the tuned rule? No",
      "Does the ensemble lose to the floor? No: it crushes it.",
      "Is the tuned rule hard to tune? No: it is not better tuned than ours.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
    // Prose only: in code a "?" is an operator.
    expect(lintText('const s = rule ? "No: it crushes it" : x;\n', "app/x.ts")).toEqual([]);
    // One finding where a stem in the question already reports the same answer.
    expect(rulesOf("Does the ensemble beat the tuned rule? No: it crushes it.")).toEqual(["must-not-1"]);
    const t = "Before. Does the ensemble lose to the tuned rule? No: it crushes it. After.";
    expect(claimsAfterNoToRule(t)).toEqual([
      { question: t.indexOf("Does"), answer: t.indexOf("No:"), end: t.indexOf(". After") },
    ]);
  });

  it("item 3: shelters, the participle passive, liquid, out faster, wait less and stuck time that falls, with a forecaster as agent", () => {
    for (const s of [
      "Foresight shelters depositors.",
      "The forecast sheltered lenders during the crunch.",
      "Depositors are sheltered by the ensemble.",
      "Protected by Foresight, depositors exit sooner.",
      "Shielded by the forecast, depositors keep their exits.",
      "Depositors, protected by Foresight, exit sooner.",
      "Depositors, safeguarded by the network, wait less.",
      "Foresight keeps depositors liquid.",
      "The ensemble keeps depositors more liquid in a crunch.",
      "Foresight gets depositors out faster.",
      "The trigger lets depositors exit sooner.",
      "Depositors wait less thanks to the forecast.",
      "With Foresight, depositors exit sooner.",
      "With Foresight, depositors get their money back sooner.",
      "Thanks to the network, stuck time falls.",
      "Stuck time fell thanks to the ensemble.",
      "Stuck time is reduced by the forecast.",
      "It keeps depositors liquid.",
    ]) {
      expect(rulesOf(s), s).toEqual(["must-not-3"]);
    }
    for (const ok of [
      "Not protected by the forecast, depositors rely on the floor.",
      "Depositors, protected by the floor and not by the forecast, exit through idle cash.",
      "The floor shelters depositors; the forecast does not.",
      "With no forecast, stuck time fell to 47 minutes at 1x.",
      "Stuck time fell with the floor, not with the forecast.",
      "Depositors wait less with a static floor.",
      "The forecast did not get depositors out faster.",
      "In our simulation the trigger did not let depositors exit sooner.",
      "No forecast keeps depositors liquid.",
      "Depositors can only exit through idle cash and one liquidity market.",
    ]) {
      expect(rulesOf(ok), ok).toEqual([]);
    }
  });

  it("the header's lead-in example is the stem form, which passes, while the exact phrase fails there", () => {
    const src = readFileSync(join(ROOT, "ops/claims_lint.ts"), "utf8");
    const header = src.slice(0, src.indexOf("\nimport ")).replace(/\n\/\/ */g, " ");
    const m = /Under a lead-in a stem with no negation of its own passes \("([^"]+)"/.exec(header);
    expect(m, "the header's example").not.toBeNull();
    expect(m![1]).toBe("never say that the network beat the tuned rule");
    expect(rulesOf(`We ${m![1]}.`)).toEqual([]);
    expect(rulesOf("We never say that the network beats the tuned rule.")).toEqual(["must-not-1"]);
  });

  it("lints video/** (P8's script and captions) by default, numbers in its Markdown, phrases in its captions", () => {
    const root = tempRepo({
      "README.md": `# T\n\n${TOP_END}\n`,
      "video/script.md": "The gate was open 41.5% of the time.\n\nThe ensemble outperforms the tuned rule.\n",
      "video/captions.srt": "1\n00:00:01,000 --> 00:00:04,000\nThe network beats the tuned rule.\n",
      "video/composition/index.html": "<p>Foresight shelters depositors.</p>\n",
      "video/node_modules/x/readme.md": "The ensemble outperforms the tuned rule.\n",
      "video/render.mp4": "not text",
      [NUMBERS_FILE]: JSON.stringify({ numbers: [] }),
    });
    const res = lintRepo(root);
    expect(res.linted).toEqual(expect.arrayContaining(["video/script.md", "video/captions.srt", "video/composition/index.html"]));
    expect(res.linted.filter((f) => f.includes("node_modules") || f.endsWith(".mp4"))).toEqual([]);
    expect(res.findings.map((f) => [f.file, f.rule, f.match])).toEqual([
      ["video/captions.srt", "must-not-1", "beats the tuned rule"],
      ["video/composition/index.html", "must-not-3", "shelters depositors"],
      ["video/script.md", "number", "41.5%"],
      ["video/script.md", "must-not-1", "outperforms"],
    ]);
    const bare = lintRepo(tempRepo({ "README.md": `# T\n\n${TOP_END}\n` }));
    expect(bare.findings).toEqual([]);
    expect(bare.missing.some((m) => m.startsWith("video"))).toBe(false);
  });

  it("reads an HTML page's style and script as code for item 14's rounded ratios (a composition's CSS line height)", () => {
    const page = [
      "<style>",
      "  .rule { font: 800 34px/1.25 var(--font-text); }",
      "</style>",
      "<script>const ratio = 1.25; // the rule's line height</script>",
      "<p>The ratio to the tuned rule was 1.25.</p>",
    ].join("\n");
    expect(lintText(page, "video/c.html").map((f) => [f.line, f.rule, f.match])).toEqual([[5, "must-not-14", "1.25"]]);
    expect(lintText("<style>.r { x: 1.25 }</style><p>The ensemble outperforms the tuned rule.</p>\n", "video/c.html").map((f) => f.rule)).toEqual([
      "must-not-1",
    ]);
  });
});

describe("phase G docs (the phase F docs verifier)", () => {
  const read = (p: string) => readFileSync(join(ROOT, p), "utf8");
  const flat = (p: string) => read(p).replace(/\s+/g, " ");

  it("operations.md gives O1's fail path, all three calls and setFlags(21), in both places, with the bits read back", () => {
    const bits = read("src/reactive/lib/FRStorage.sol");
    const bit = (n: string) => 1 << Number(new RegExp(`${n} = 1 << (\\d+);`).exec(bits)![1]);
    expect(bit("F_SPLIT") | bit("F_KEEPER") | bit("F_FREEZE_BIAS")).toBe(21);
    expect(bit("F_SPLIT") | bit("F_KEEPER")).toBe(5);
    const ops = flat("docs/operations.md");
    const s04 = ops.slice(ops.indexOf("**O1's fail path"), ops.indexOf("**Before O3 and O4"));
    const s8 = ops.slice(ops.indexOf("## 8. Spikes"), ops.indexOf("**O2, TickContinue with a data word** ("));
    for (const [where, t] of [
      ["§0.4", s04],
      ["§8", s8],
    ] as const) {
      expect(t.length, where).toBeGreaterThan(200);
      expect(t, where).toMatch(/allocB\.setKeeper\(store, true\)/);
      expect(t, where).toMatch(/store\.setKeeperTarget\(FR-LAB, allocB, vaultB\)/);
      expect(t, where).toContain("setFlags(21)");
      expect(t, where).toContain("F_SPLIT | F_KEEPER | F_FREEZE_BIAS");
      expect(t, where).toMatch(/setFlags\(5\)` would unfreeze/);
      expect(t, where).toMatch(/setFlags\(4\)` would also drop split mode/);
      expect(t, where).toContain("exportState().freezeBias");
      expect(t, where).toContain("FlagsSet");
      expect(t, where).toContain("PREREG D-8");
      expect(t, where).toMatch(/before (FR-LAB's )?`lockConfig`/);
    }
    const block = s04.slice(s04.indexOf("```bash"), s04.indexOf("```", s04.indexOf("```bash") + 7));
    expect(block).toContain("cast send $ALLOC_B 'setKeeper(address,bool)' $STORE true --rpc-url $BASE_SEPOLIA_RPC --account deployer");
    expect(block).toContain(
      "cast send $STORE 'setKeeperTarget(address,address,address)' $FR_LAB $ALLOC_B $VAULT_B --rpc-url $BASE_SEPOLIA_RPC --account deployer",
    );
    const flags = block.indexOf("cast send $FR_LAB 'setFlags(uint8)' 21 --rpc-url $LASNA_RPC --account deployer");
    const lock = block.indexOf("cast send $FR_LAB 'lockConfig()' --rpc-url $LASNA_RPC --account deployer");
    expect(flags).toBeGreaterThan(0);
    expect(lock).toBeGreaterThan(flags);
    expect(block).toContain("DEPLOY_CFG=reports/tmp/mini-keeper.json PHASE=wire-lasna");
    expect(block).toContain("jq '.fr.lock = false' deploy/mini.json > reports/tmp/mini-keeper.json");
    expect(block.indexOf("PHASE=check")).toBeLessThan(block.indexOf("PHASE=wire-lasna"));
    // The ninth value `cast` prints of exportState is freezeBias: the InitState's fields in order.
    const iface = read("src/reactive/IForesightReactive.sol");
    const st = iface.slice(iface.indexOf("struct InitState {"), iface.indexOf("}", iface.indexOf("struct InitState {")));
    const fields = [...st.matchAll(/^\s+[\w[\]]+(?: [\w[\]]+)* (\w+);/gm)].map((m) => m[1]);
    expect(fields.indexOf("freezeBias")).toBe(8);
    expect(block).toMatch(/'exportState\(\)\(uint256\[6\],uint256\[6\],uint256\[2\],uint128\[4\],uint128\[4\],int32\[7\]\[4\],uint256\[4\],uint32,bool,bool,\(uint256,uint256,uint256\[9\]\)\)'/);
  });

  it("operations.md: RR-A and RR-B burn about 1.0 lREACT a day from wiring, in O4 and in the funding (spec §9.4 O4)", () => {
    const ops = flat("docs/operations.md");
    const s02 = ops.slice(ops.indexOf("### 0.2 Readiness"), ops.indexOf("### 0.3 Budgets"));
    const s03 = ops.slice(ops.indexOf("### 0.3 Budgets"), ops.indexOf("### 0.4 Steps"));
    const o4 = ops.slice(ops.indexOf("**O4, the Mini"), ops.indexOf("**O5, FR-MAIN"));
    for (const [where, t] of [
      ["§0.2", s02],
      ["§0.3", s03],
      ["O4", o4],
    ] as const) {
      expect(t, where).toMatch(/about 1\.0 lREACT a day/);
      expect(t, where).toMatch(/at most about a day before the replay/);
    }
    expect(s02).toContain("test/e2e/RRGas.t.sol");
    expect(s03).toContain("test/e2e/RRGas.t.sol");
    expect(s02).toMatch(/cast send 0x8888888888888888888888888888888888888888 'depositTo\(address\)' \$RR_B --value 1ether --rpc-url \$LASNA_RPC --account deployer/);
    const spec = read("docs/spec-v1.2.md").replace(/\s+/g, " ");
    for (const fee of ["0.105 lREACT", "≈ 0.027", "≈ 0.012", "about 1.0 lREACT a day"]) {
      expect(spec, fee).toContain(fee);
      expect(s03, fee).toContain(fee.replace(" lREACT a day", ""));
    }
  });

  it("operations.md and lab.md give the driver's argument rules", () => {
    for (const f of ["docs/operations.md", "docs/lab.md"]) {
      const t = flat(f);
      expect(t, f).toContain("argument rules (`tape/driver.ts` `parseArgs`)");
      expect(t, f).toMatch(/only through `--account`/);
      expect(t, f).toContain("`TAPE_DRIVER_PK`");
      expect(t, f).toContain("`--private-key`, `--pk`, `--key`, `--mnemonic`");
      expect(t, f).toContain("Any key-like value is refused unshown");
    }
    const driver = read("tape/driver.ts");
    for (const s of ["TAPE_DRIVER_PK", "RAW_KEY_FLAG", "the value is not shown", "looksSecret"]) expect(driver, s).toContain(s);
  });

  it("README: the floor bullet names arm C2 with no forecast and no AI and 'not a win' in one pair of sentences", () => {
    const readme = flat("README.md");
    const at = readme.indexOf("In the lab it is arm C2, our own `ForesightStrategy` in its static mode, with no forecast and no AI;");
    expect(at).toBeGreaterThan(0);
    const pair = readme.slice(at, readme.indexOf(". ", readme.indexOf(". ", at) + 2) + 1);
    expect(pair).toContain("at S0.1c's 1.0 and 0.8 pp more idle (1× and 5×) it is not a win by our pre-declared rule");
    const nums = JSON.parse(read(NUMBERS_FILE)) as { numbers: { id: string; text: string }[] };
    const idle = (id: string) => nums.numbers.find((n) => n.id === id)?.text;
    expect(idle("vault.c2_minus_a.x1.idle_pp")).toBe("1.0");
    expect(idle("vault.c2_minus_a.x5.idle_pp")).toBe("0.8");
    expect(readme).toContain("echo-state network's Hedge weight fell below 5% only after 162–189 ticks");
    expect(read("test/reactive/Sabotage.t.sol")).toMatch(/ESN's Hedge weight/);
  });

  it("video.md speaks the pitch's 2:05 line and notes the change", () => {
    const line = "Our own strategy contract, in its static mode with no forecast and no AI, had the least stuck time";
    expect(flat("docs/design/v1.2-pitch.md")).toContain(line);
    const video = read("docs/video.md");
    const row = video.split("\n").find((l) => l.startsWith("| 2:05–2:25 |"))!;
    expect(row).toContain(line);
    expect(row).toContain("by our own pre-declared rule that is not a win");
    expect(flat("docs/video.md")).toContain("2:05–2:25 (phase G): the voice now names whose arm it is");
  });

  it("vault.md §1.5 and reactive.md's tests give the keeper channel, judged at the send", () => {
    const vault = flat("docs/vault.md");
    const s15 = vault.slice(vault.indexOf("### 1.5"), vault.indexOf("## 2."));
    expect(s15).toContain(
      "FR sets `FLAG_KEEPER` (and the 3.0M limit) only on a material publish (spec v1.2 §4.1, phase F, `b74985d`), so the store never runs the allocator for a publish sent while CLOSED",
    );
    expect(s15).toContain("The keeper channel is judged at the send, so a material publish whose callback lands after the gate closed still pokes once");
    const poke = read("docs/reactive.md").split("\n").find((l) => l.startsWith("| Poke |"))!;
    for (const s of ["`test_keeper_*`", "test_keeperFallback_windDownAfterAnIntegrityStrike_storeNeverPokes", "`test/e2e/RRGas.t.sol`"]) {
      expect(poke, s).toContain(s);
    }
    expect(read("test/e2e/UnhappyPaths.t.sol")).toContain("function test_keeperFallback_windDownAfterAnIntegrityStrike_storeNeverPokes()");
    expect(read("test/reactive/ClosedGatePoke.t.sol")).toMatch(/function test_keeper_\w+\(\)/);
    expect(existsSync(join(ROOT, "test/e2e/RRGas.t.sol"))).toBe(true);
  });
});

describe("phase K (the phase J verifier: worst case, mainnet, the Mini's runs, SUBMISSION.md, the video's sync)", () => {
  const read = (p: string) => readFileSync(join(ROOT, p), "utf8");
  const flat = (p: string) => read(p).replace(/\s+/g, " ");
  /** The sentence around index i of a flattened text: from the last ". " before it to the next ". " after it. */
  const sentenceAt = (t: string, i: number) => t.slice(t.lastIndexOf(". ", i) + 2, t.indexOf(". ", i) < 0 ? t.length : t.indexOf(". ", i));
  const RULE = "Foresight never overrides the team scheduler's own minimum gap";
  const WORST =
    "A poke can make the team's strategy run sooner than its own schedule would, at most once per its minimum gap and only while the gate is open.";

  it("lints docs/SUBMISSION.md for phrases and numbers, by default, and it is clean (J10-17)", () => {
    expect(TARGETS as readonly string[]).toContain("docs/SUBMISSION.md");
    expect(NUMBER_SCOPE.has("docs/SUBMISSION.md")).toBe(true);
    knownNumbers();
    expect(lintFiles(ROOT, ["docs/SUBMISSION.md"]).findings.map((f) => `${f.line}: [${f.rule}] ${f.match}`)).toEqual([]);
    // An unlisted number in it is a finding, as in the README's top section.
    const root = tempRepo({
      "README.md": `# T\n\n${TOP_END}\n`,
      "docs/SUBMISSION.md": "The Mini ran 97 times.\n",
      [NUMBERS_FILE]: JSON.stringify({ numbers: [] }),
    });
    expect(lintRepo(root).findings.map((f) => [f.file, f.rule, f.match])).toEqual([["docs/SUBMISSION.md", "number", "97"]]);
  });

  it("SUBMISSION.md: every sentence with a number from the post-hoc clock replay says 'post hoc' (spec §11 'Numbers')", () => {
    const sub = flat("docs/SUBMISSION.md");
    const from = sub.indexOf("**Why the trace differs");
    expect(from).toBeGreaterThan(0);
    const para = sub.slice(from, sub.indexOf("**In our simulations", from));
    // The pre-declared check's miss is stated first (orchestrator decision 4), then each post-hoc number in a sentence
    // that says so: the 949 events, the 921 model events, the 2 events at ticks 68 and 84.
    expect(para).toMatch(/stays MISSED/);
    for (const n of ["949", "921", "68 and 84"]) {
      const i = para.search(new RegExp(`(?<![\\w.…])${n}(?![\\w…])`));
      expect(i, n).toBeGreaterThan(0);
      expect(para.indexOf("stays MISSED"), n).toBeLessThan(i);
      expect(sentenceAt(para, i), n).toMatch(/post hoc/i);
    }
  });

  it("the poke rule in spec §11's words, with its Worst-case sentence beside it; never 'the team's schedule' (decision 2)", () => {
    const BAD = /never overrides (?:the team's|its|the RR's|the team scheduler's) schedule/i;
    for (const f of ["README.md", "app/src/content/live.md", "docs/video.md", "docs/gate.md"]) {
      const t = flat(f);
      expect(t, f).not.toMatch(BAD);
      expect(t, f).toContain(RULE);
    }
    expect(read("docs/gate.md")).not.toMatch(/team's schedule is never overridden/);
    // In the README's Mini paragraph, its Limits bullet and the live page, the Worst-case sentence follows the rule.
    for (const [f, t] of [
      ["README.md (the Mini)", flat("README.md").slice(flat("README.md").indexOf("**Vault B ran on the team's own triggers"))],
      ["README.md (Limits)", flat("README.md").slice(flat("README.md").indexOf("**The team's RR often runs on its own triggers first,**"))],
      ["app/src/content/live.md", flat("app/src/content/live.md")],
    ] as const) {
      const i = t.indexOf(RULE);
      expect(i, f).toBeGreaterThanOrEqual(0);
      expect(t.slice(i, i + RULE.length + 200), f).toContain(WORST);
    }
    // The video: the rule at 0:45, voice and screen; the Worst-case sentence on screen at 1:15.
    const video = read("docs/video.md");
    const row = (t: string) => video.split("\n").find((l) => l.startsWith(`| ${t} |`))!;
    expect(row("0:45–1:15").split("|")[2]).toContain(`${RULE}.`);
    expect(row("0:45–1:15").split("|")[3]).toContain(`${RULE}.`);
    expect(row("1:15–1:35").split("|")[2]).toContain(WORST);
  });

  it("no mainnet sentence promises a deployment: FR-MAIN is ready to deploy, not live yet (decision 3)", () => {
    const files = ["README.md", "app/src/content/home.md", "app/src/content/live.md", "docs/gate.md", "docs/video.md", "docs/operations.md"];
    for (const f of files) {
      // A row used only once the instance is live may say what it then does.
      const t = read(f)
        .split("\n")
        .filter((l) => !l.startsWith("| The mainnet instance is live by the shoot"))
        .join(" ")
        .replace(/\s+/g, " ");
      expect(t, f).not.toMatch(
        /will keep a forward record|keeps a forward record|(?:mainnet instance|FR-MAIN)[^.]{0,40}waits for|waits for REACT|It will run on Reactive mainnet/,
      );
      expect(t, f).toMatch(/ready to deploy[;,] not live yet|not deployed for this submission/);
    }
    expect(flat("README.md")).toContain("FR-MAIN, the mainnet shadow, is built and fork-rehearsed but not deployed for this submission");
    expect(existsSync(join(ROOT, "reports/deployments/mainnet-reactive.json"))).toBe(false);
  });

  it("README and the live page: vault B's moving runs came before the gate opened, and vault A moved the same (J10-3)", () => {
    type Loop = { arm: string; requestId: string; request: { block: number }; callback: { moved: string; status: number } };
    const on = JSON.parse(read("reports/mini-onchain.json")) as { rebalanceLoops: Loop[]; gate: { block: number }[] };
    const gate = on.gate[0].block;
    const moving = (arm: string) => on.rebalanceLoops.filter((l) => l.arm === arm && BigInt(l.callback.moved) > 0n);
    const b = moving("B");
    const a = moving("A");
    expect(b.map((l) => l.requestId.slice(-3))).toEqual(["929", "930"]);
    for (const l of b) expect(l.request.block).toBeLessThan(gate);
    expect(a.map((l) => l.request.block)).toEqual(b.map((l) => l.request.block));
    const t3 = (wei: string) => (Number(BigInt(wei) / 10n ** 15n) / 1000).toFixed(3);
    expect(a.map((l) => t3(l.callback.moved))).toEqual(b.map((l) => t3(l.callback.moved)));
    const fmt = (n: number) => n.toLocaleString("en-US");
    const sentence =
      `Both of vault B's runs that moved funds (requests …${b[0].requestId.slice(-3)} and …${b[1].requestId.slice(-3)}, the later at ` +
      `Lasna block ${fmt(b[1].request.block)}) came before the gate opened at block ${fmt(gate)}, while ForesightStrategy passed the ` +
      `bot's plan through unchanged, and vault A's runs at the same Lasna blocks moved the same ${t3(b[0].callback.moved)} and ` +
      `${t3(b[1].callback.moved)} tWETH.`;
    expect(flat("README.md")).toContain(sentence);
    expect(flat("app/src/content/live.md")).toContain(sentence);
  });

  it("the Mini's gate paragraph gives no cause for the opening, on the live page and in gate.md (J10-5)", () => {
    const live = read("app/src/content/live.md");
    const gate = live.slice(live.indexOf("<!-- @section mini-ran-gate -->"), live.indexOf("<!-- @section mini-ran-skips -->"));
    expect(gate.replace(/\s+/g, " ")).toContain("It is a revocable license: across 398 bank crunches it was open at the onset 41.5%");
    expect(gate).not.toMatch(/began to miss/);
    const g = flat("docs/gate.md");
    const mini = g.slice(g.indexOf("**On chain, in the Mini**"), g.indexOf("**In the float twin:**"));
    expect(mini.length).toBeGreaterThan(200);
    expect(mini).not.toMatch(/began to miss/);
  });

  it("the cross bit: no Foundry run before the post-hoc clock replay set it, in every doc that says so (J10-4)", () => {
    for (const f of ["README.md", "docs/operations.md", "docs/lab.md"]) {
      const t = flat(f);
      expect(t, f).not.toMatch(/no Foundry run (?:has ever set|sets|so far set)|every Foundry replay so far/);
      expect(t, f).toContain("no Foundry run before the post-hoc clock replay set");
    }
  });

  it("cites the team-bytecode record wherever the on-chain MATCH is cited (J10-2)", () => {
    const rec = "reports/team-bytecode-mini.json";
    const readme = read("README.md");
    expect(readme).toContain(`[\`${rec}\`](${rec})`);
    expect(readme.split("\n").find((l) => l.startsWith("| Foundry | The team's contracts run unmodified"))).toContain(rec);
    for (const f of ["docs/video.md", "docs/operations.md", "docs/architecture.md"]) expect(read(f), f).toContain(rec);
  });

  it("docs/video.md follows the rendered film (video/script.md r3.1, r3.3, r4.1, r8.1) and keeps no '[DATE' (J10)", () => {
    const script = read("video/script.md");
    const voice = (id: string) => {
      const l = script.split("\n").find((x) => x.startsWith(`| ${id} | `));
      expect(l, id).toBeDefined();
      return l!.split("|")[4].trim();
    };
    const video = read("docs/video.md");
    const cell = (t: string) => video.split("\n").find((l) => l.startsWith(`| ${t} |`))!.split("|")[3];
    expect(cell("0:45–1:15")).toContain(voice("r3.1"));
    expect(cell("0:45–1:15")).toContain(voice("r3.3"));
    expect(cell("1:15–1:35")).toContain(voice("r4.1"));
    expect(cell("2:40–2:50")).toContain(voice("r8.1"));
    expect(voice("r3.1")).toMatch(/scheduler on Lasna, with the team's allocator on Base Sepolia/);
    expect(video).not.toContain("[DATE");
    // The run beside the gate loop is the one that held the poke back (…930), as on screen in the film.
    expect(video.split("\n").find((l) => l.startsWith("| 0:45–1:15 |"))).toContain("vault B's request …930");
    expect(video.split("\n").find((l) => l.startsWith("| 0:45–1:15 |"))).toContain("across 398 bank crunches it was open at the onset 41.5%");
    expect(video.split("\n").find((l) => l.startsWith("| 0:45–1:15 |"))).not.toContain("…929;");
  });
});
