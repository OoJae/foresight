import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

import { describe, expect, it } from "vitest";

import {
  isKnownNumber,
  lintFiles,
  lintRepo,
  lintText,
  loadPreregNumbers,
  NUMBERS_FILE,
  numberTokens,
  REQUIRED_WORDING,
  RULES,
  TOP_END,
} from "./claims_lint.ts";

const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");

const rulesOf = (text: string, opts: Parameters<typeof lintText>[2] = {}) =>
  lintText(text, "x.md", opts).map((f) => f.rule);

/** Spec v1.2 section 11 "Must not be said", read from the spec itself, with line wraps collapsed. */
function mustNotSection(): string {
  const spec = readFileSync(join(ROOT, "docs/spec-v1.2.md"), "utf8");
  const start = spec.indexOf("**Must not be said");
  expect(start).toBeGreaterThan(0);
  return spec.slice(start, spec.indexOf("\n---", start)).replace(/\s+/g, " ");
}

/** Its quoted phrases, plus item 14's bare older-configuration numbers (1.131, 1.254, …). */
function specBannedPhrases(section: string): string[] {
  const quoted = [...section.matchAll(/"([^"]+)"/g)].map((m) => m[1]);
  const item14 = /\b14\. ([^]*)$/.exec(section)?.[1] ?? "";
  const bare = [...item14.replace(/"[^"]*"/g, "").matchAll(/\b\d\.\d{3}\b/g)].map((m) => m[0]);
  expect(bare.length).toBeGreaterThanOrEqual(5);
  return [...quoted, ...bare];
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
  const section = mustNotSection();
  const banned = specBannedPhrases(section);

  it("reads the spec's list", () => {
    expect(banned.length).toBeGreaterThan(35);
  });

  it("fails on every 'Must not be said' phrase, except the wordings the spec asks for instead", () => {
    for (const q of banned) {
      const found = lintText(`Text: ${q}.`, "x.md");
      if (REQUIRED_WORDING.includes(q)) expect(found, q).toEqual([]);
      else expect(found.length, `not caught: "${q}"`).toBeGreaterThan(0);
    }
  });

  it("has no rule or exception the spec does not state", () => {
    for (const r of RULES) expect(banned, r.phrase).toContain(r.phrase);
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

  it("lets older-configuration numbers through only with their study label in the block or a heading", () => {
    expect(rulesOf("Model/CP* 1.254 [1.236, 1.273] on the bank.")).toEqual(["must-not-14"]);
    expect(rulesOf("S0.1: model/CP* 1.254 [1.236, 1.273].")).toEqual([]);
    expect(rulesOf("Model/CP* was\n1.254 in the v1 study.")).toEqual([]);
    expect(rulesOf("## Earlier configuration (v1)\n\n| Model | 1.254 |")).toEqual([]);
    expect(rulesOf("# Title over spec v1.1\n\nModel 1.254.")).toEqual(["must-not-14"]); // a title labels nothing
    expect(rulesOf("It is about 30% better and 4-13% worse.")).toEqual(["must-not-14", "must-not-14"]);
    expect(rulesOf("A value of 1.2540 or 11.254.")).toEqual([]);
    expect(rulesOf("Ratio 0.870 [RT2 S8].")).toEqual(["must-not-14"]); // a red-team tag is not a study label
  });

  it("flags FR-twin wording while R12 is open, and not after", () => {
    for (const s of ["A bit-exact twin.", "The bit-exact FR twin.", "A bit exact TypeScript twin.", "State recomputed locally."]) {
      expect(rulesOf(s), s).toEqual(["r12"]);
      expect(rulesOf(s, { r12Open: false }), s).toEqual([]);
    }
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

  it("reports an unterminated off block and a stray on", () => {
    expect(rulesOf("<!-- claims-lint:off -->\nbeats the rule")).toEqual(["lint-marker"]);
    expect(rulesOf("ok\n<!-- claims-lint:on -->")).toEqual(["lint-marker"]);
  });

  it("accepts the comment forms of code under app/", () => {
    const ts = ["// claims-lint:off", 'const banned = "beats the rule";', "// claims-lint:on"].join("\n");
    expect(lintText(ts, "app/main.ts")).toEqual([]);
  });
});

describe("claims lint: numbers", () => {
  it("reads only the numbers a reader sees", () => {
    const line =
      "Coverage 0.903–0.905 on 2026-12-03 at 19:45:23 (§4.5, section 6, D9, v1.2, S0.1c, J13), `make demo 2`, " +
      "0x5718ce97…5435, 8ac33379…885d, [link](docs/a1.2.md) and https://x.io/1.5";
    expect(numberTokens(line).map((t) => t.value)).toEqual([0.903, 0.905]);
    expect(numberTokens("−5.7% and 25,133 ETH in 2024–2026").map((t) => t.value)).toEqual([-5.7, 25133]);
    expect(numberTokens("1. First item")).toEqual([]);
    expect(numberTokens("### 4.3 README")).toEqual([]);
  });

  it("matches a shown number to a listed one exactly, as a percentage, or rounded to the shown decimals", () => {
    const known = [0.98512, 0.057, 47];
    expect(isKnownNumber({ raw: "0.985", value: 0.985 }, known)).toBe(true);
    expect(isKnownNumber({ raw: "5.7", value: 5.7 }, known)).toBe(true);
    expect(isKnownNumber({ raw: "−47", value: -47 }, known)).toBe(true);
    expect(isKnownNumber({ raw: "0.99", value: 0.99 }, known)).toBe(true); // 0.98512 shown to two decimals
    expect(isKnownNumber({ raw: "0.97", value: 0.97 }, known)).toBe(false);
    expect(isKnownNumber({ raw: "48", value: 48 }, known)).toBe(false);
  });

  it("loads every number in prereg_numbers.json except under source, path, hash and transaction keys", () => {
    const root = tempRepo({
      [NUMBERS_FILE]: JSON.stringify({
        numbers: [{ id: "k8", value: 0.985, text: "0.985 [0.968, 1.004]", source: "S0.1c-report.md 333", tx: "0x12" }],
      }),
    });
    expect(loadPreregNumbers(join(root, NUMBERS_FILE))?.sort()).toEqual([0.968, 0.985, 0.985, 1.004]);
    expect(loadPreregNumbers(join(root, "absent.json"))).toBeNull();
  });

  it("fails an unlisted, unlabelled number only when the check is on and the text is in scope", () => {
    const on = { numbers: [0.985], checkNumbers: true };
    expect(rulesOf("Ratio 0.985.", on)).toEqual([]);
    expect(rulesOf("Ratio 0.99.", on)).toEqual(["number"]);
    expect(rulesOf("Ratio 0.99.", { numbers: null, checkNumbers: true })).toEqual([]);
    expect(rulesOf("Ratio 0.99.", { numbers: [0.985], checkNumbers: false })).toEqual([]);
    expect(rulesOf("Ratio 0.99 (S0.1c).", on)).toEqual([]);
    expect(rulesOf("Ratio 0.99, measured\nin S0.1c.", on)).toEqual([]);
    expect(rulesOf("## Results (S0.1d)\n\n| x | 0.99 |", on)).toEqual([]);
    expect(rulesOf("```\nratio 0.99\n```\n<!-- 0.99 -->\n<!--\n0.99\n-->", on)).toEqual([]);
    expect(rulesOf("Ratio 0.99.\nRatio 0.98.", { ...on, numbersBeforeLine: 2 })).toEqual(["number"]);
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
    expect(res.missing).toEqual(["docs/video.md", "docs/gate.md", "docs/upstream-d9-note.md"]);
    expect(res.findings.map((f) => [f.file, f.match])).toEqual([
      ["README.md", "0.99"],
      ["app/index.html", "0.96"],
    ]);
  });

  it("requires the README top-section marker", () => {
    const root = tempRepo({ "README.md": "# T\n\nNo marker.\n" });
    expect(lintFiles(root, ["README.md"]).findings.map((f) => f.rule)).toEqual(["readme-top"]);
  });
});

describe("README (P7·R1)", () => {
  const readme = readFileSync(join(ROOT, "README.md"), "utf8");
  const top = readme.slice(0, readme.indexOf(TOP_END));

  it("passes the phrase checks and has its top section marker", () => {
    expect(lintFiles(ROOT, ["README.md"], { numbersPath: "does/not/exist.json" }).findings).toEqual([]);
    expect(readme.indexOf(TOP_END)).toBeGreaterThan(0);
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
    for (const name of ["HALLA", "b-cov", "G1", "CP1", "CP2", "CP3", "TAPE-TEST", "FR-E"]) {
      expect(new RegExp(`\\b${name}\\b`).test(top), name).toBe(false);
    }
    expect(readme).toMatch(/^## Earlier configuration \(v1, \d{4}-\d{2}-\d{2}\)$/m);
    expect(readme.indexOf("1.254")).toBeGreaterThan(readme.indexOf("## Earlier configuration (v1"));
  });
});
