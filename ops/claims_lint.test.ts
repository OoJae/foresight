import { existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { describe, expect, it } from "vitest";

import {
  isKnownNumber,
  type KnownNumber,
  lintFiles,
  lintRepo,
  lintText,
  loadPreregNumbers,
  matchText,
  NUMBERS_FILE,
  numberTokens,
  PREREG_TARGETS,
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
    expect(rulesOf("A value of 11.254 or 1.25.")).toEqual([]);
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
    expect(res.missing).toEqual(["docs/video.md", "docs/gate.md", "docs/upstream-d9-note.md", ...PREREG_TARGETS]);
    expect(res.findings.map((f) => [f.file, f.match])).toEqual([
      ["README.md", "0.99"],
      ["app/index.html", "0.96"],
    ]);
  });

  it("lints the PREREG under both its names (draft, and after F1), and it is lint-clean", () => {
    expect(PREREG_TARGETS).toEqual(["docs/PREREG.v1.2.draft.md", "docs/PREREG.v1.2.md"]);
    for (const t of PREREG_TARGETS) expect(TARGETS as readonly string[]).toContain(t);
    const present = PREREG_TARGETS.filter((t) => existsSync(join(ROOT, t)));
    expect(present.length).toBeGreaterThan(0);
    expect(lintFiles(ROOT, present).findings).toEqual([]);
  });

  it("requires the README top-section marker", () => {
    const root = tempRepo({ "README.md": "# T\n\nNo marker.\n" });
    expect(lintFiles(root, ["README.md"]).findings.map((f) => f.rule)).toEqual(["readme-top"]);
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

  it("the video is three beats in 2:50 with no internal names", () => {
    const video = read("docs/video.md");
    for (const b of ["Beat one", "Beat two", "Beat three"]) expect(video).toContain(b);
    expect(video).toMatch(/2:40–2:50/);
    const script = video.slice(video.indexOf("| Time"));
    for (const name of INTERNAL_NAMES) expect(new RegExp(`\\b${name}\\b`).test(script), name).toBe(false);
  });
});
