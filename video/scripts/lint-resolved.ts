// Lints the film's text with every value filled in (reports/video/build/script.resolved.md, written by build.mjs):
// spec v1.2 section 11's phrases and, unlike a plain `claims_lint.ts FILE` run on a file outside video/, the numbers
// check (J13) as well, against research/v12/prereg_numbers.json. Run from the repo root:
//   npx tsx video/scripts/lint-resolved.ts reports/video/build/script.resolved.md
// Exit 0 when clean, 1 on findings, 2 on a usage error.

import { readFileSync } from "node:fs";
import { resolve } from "node:path";

import { formatFinding, lintText, loadPreregNumbers, NUMBERS_FILE } from "../../ops/claims_lint.ts";

const file = process.argv[2];
if (!file) {
  console.error("usage: npx tsx video/scripts/lint-resolved.ts FILE");
  process.exit(2);
}
const numbers = loadPreregNumbers(resolve(NUMBERS_FILE));
const findings = lintText(readFileSync(file, "utf8"), file, { r12Open: true, numbers, checkNumbers: true, kind: "markdown" });
for (const f of findings) console.log(formatFinding(f));
console.log(`lint-resolved: ${file}; numbers ${numbers ? "checked" : "not checked (no prereg_numbers.json)"}; ${findings.length} finding(s)`);
process.exit(findings.length ? 1 : 0);
