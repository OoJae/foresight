// The hand-written ABI against the compiled one (out/, when a forge build is present), and the content plumbing.

import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { toEventSelector, toFunctionSelector, type AbiEvent, type AbiFunction, type AbiParameter } from "viem";
import { describe, expect, it } from "vitest";

import { REPO_DIR } from "../../scripts/build-data.ts";
import { FR_ABI } from "../lib/abi.ts";
import { escapeHtml, fill } from "../lib/content.ts";
import { pct, bp, tokens, shortHex } from "../lib/format.ts";

const compiledPath = ["out/ForesightReactive.sol/ForesightReactive.json", "out/reactive/ForesightReactive.sol/ForesightReactive.json"]
  .map((p) => join(REPO_DIR, p))
  .find(existsSync);

function shape(p: readonly AbiParameter[]): string {
  return p
    .map((x) => ("components" in x && x.components ? `(${shape(x.components)})${x.type.slice(5)}` : x.type))
    .join(",");
}

describe.skipIf(!compiledPath)("hand-written ABI matches the compiled ForesightReactive", () => {
  // describe.skipIf still runs this body while collecting (CI has no forge out/), so read only when the file exists.
  const compiled = (compiledPath ? JSON.parse(readFileSync(compiledPath, "utf8")).abi : []) as (AbiFunction | AbiEvent)[];
  for (const item of FR_ABI) {
    it(`${item.type} ${item.name}`, () => {
      const c = compiled.find((x) => x.type === item.type && x.name === item.name);
      expect(c, `${item.name} in ${compiledPath}`).toBeDefined();
      if (item.type === "function") {
        expect(toFunctionSelector(item)).toBe(toFunctionSelector(c as AbiFunction));
        expect(shape(item.outputs)).toBe(shape((c as AbiFunction).outputs));
      } else {
        expect(toEventSelector(item)).toBe(toEventSelector(c as AbiEvent));
        expect(item.inputs.map((i) => (i as { indexed?: boolean }).indexed ?? false)).toEqual((c as AbiEvent).inputs.map((i) => i.indexed ?? false));
      }
    });
  }
});

describe("content and formatting", () => {
  it("fills placeholders with escaped text and resolves the site root", () => {
    expect(fill('<a href="@@BASE@@live/">{{x}}</a>', { x: "<b>&" }, "../")).toBe('<a href="../live/">&lt;b&gt;&amp;</a>');
    expect(fill("{{missing}}")).toBe("{{missing}}");
    expect(escapeHtml('"')).toBe("&quot;");
  });

  it("formats with units", () => {
    expect(pct(0.9)).toBe("90.0%");
    expect(pct(null)).toBe("n/a");
    expect(bp(12.34)).toBe("+12.3 bp");
    expect(bp(-0.04)).toBe("0.0 bp");
    expect(bp(-5)).toBe("−5.0 bp");
    expect(tokens(1_500_000_000_000_000_000n, "REACT")).toBe("1.5 REACT");
    expect(tokens(0n, "REACT")).toBe("0 REACT");
    expect(tokens(-1n, "REACT")).toBe("unknown");
    expect(shortHex(`0x${"ab".repeat(32)}`)).toBe("0xabababab…abab");
  });
});
