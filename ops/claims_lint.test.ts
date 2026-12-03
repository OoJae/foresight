import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { describe, expect, it } from "vitest";

import { O4_USAGE } from "../tape/driver.ts";
import {
  APP_CONTENT_DIR,
  exemptAt,
  isKnownNumber,
  type KnownNumber,
  lintFiles,
  lintRepo,
  lintText,
  loadPreregNumbers,
  matchText,
  namesForecaster,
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
    expect(rulesOf("A value of 1.25.")).toEqual(["must-not-14"]); // 1.254 rounded (phase D verifier)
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
    expect(res.missing).toEqual(["docs/video.md", "docs/gate.md", "docs/upstream-d9-note.md", ...PREREG_TARGETS, `${APP_CONTENT_DIR}/`]);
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

  it("offers make demo as the first command", () => {
    const firstBlock = /```bash\n([\s\S]*?)```/.exec(top)?.[1] ?? "";
    expect(firstBlock.trimStart().startsWith("make demo")).toBe(true);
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
    expect(namesForecaster(t, 3, 17)).toBe(true);
    const u = "The floor protects users.";
    expect(namesForecaster(u, 10, 24)).toBe(false);
  });

  it("item 14: the older ratios rounded to two decimals, as bare ratios in prose, unless labelled", () => {
    for (const [s, n] of [
      ["Model/FROZEN 0.87 on the bank.", 1],
      ["Ratio 0.70 on KelpDAO.", 1],
      ["Model/CP* 1.13, 1.25 and 1.29.", 3],
      ["| Model | 1.25 [1.24, 1.27] |", 1],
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
    expect(lintText("<p>Model 1.25</p>", "app/index.html").map((f) => f.rule)).toEqual(["must-not-14"]);
  });
});
