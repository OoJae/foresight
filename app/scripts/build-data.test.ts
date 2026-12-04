// The data builder: on the real repository (what is and is not deployed today) and on an in-memory repository where
// everything is deployed, plus its Markdown, README and demo.json handling. It must never invent data.

import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";

import { describe, expect, it } from "vitest";

import { lintText } from "../../ops/claims_lint.ts";
import {
  buildSiteData,
  CELL_SEP,
  extractReadmeResults,
  FILES,
  fsReader,
  parseHero,
  parseSnapshot,
  RECOMPUTATION_LABEL,
  REPO_DIR,
  renderMarkdown,
  splitSections,
  tableCells,
  type Reader,
} from "./build-data.ts";
import snapshotFixture from "../src/test/fixtures/s02-loops.sample.json";
import { syntheticHero } from "../src/test/synthetic.ts";

const real = buildSiteData({ builtAt: "2026-12-03T00:00:00.000Z" });

/** The real repository, with some files replaced or added. */
function overlay(files: Record<string, string | null>): Reader {
  const disk = fsReader(REPO_DIR);
  return (rel) => (rel in files ? files[rel] : disk(rel));
}

const A = (n: number) => `0x${n.toString(16).padStart(40, "0")}`;

describe("on the repository as committed", () => {
  it("reports FR-MAIN as not deployed, and the Mini as deployed on both sides, locked and run (phase J)", () => {
    expect(real.frMain).toBeNull();
    expect(real.mini.base?.vaultA).toBe("0xd3c461F4fe3584DEA1172794F1450E07D25656eb");
    expect(real.mini.base?.vaultB).toBe("0x6e35DB90d9B28381511Cd3FdcDCaF03b4A67bE03");
    expect(real.mini.window).toEqual({ fromTick: 250, toTick: 370 });
    // reports/deployments/mini-lasna.json (c4ab0b3): FR-LAB, RR-A (rrAC, owned by RevivableLock), RR-B, the PreRegistry.
    const lasna = JSON.parse(readFileSync(join(REPO_DIR, FILES.miniLasna), "utf8")) as Record<string, string>;
    expect(real.mini.lasna).toEqual({ file: FILES.miniLasna, frLab: lasna.frLab, rrA: lasna.rrAC, rrB: lasna.rrB, registry: lasna.registry });
    expect(real.mini.lasna?.frLab).toBe("0x968D886fB53D0c145C3e6512e793b0a4bb6B3471");
    // reports/mini-onchain.json (ops/mini_loops.ts): the lock, the run and its miss.
    const run = real.mini.run!;
    expect(run).not.toBeNull();
    expect(run.recordLabel).toBe("On-chain, Mini (DEMO)");
    expect(run.lock).toEqual({
      block: 9_870_744,
      utc: "2026-12-03T17:31:59Z",
      tx: "0xd2e8e35bdd82044ae9563b70942188d998dd0f1d8642653920902000b85a242c",
    });
    expect(run.trace).toMatchObject({ events: 949, foundryEvents: 951, equal: false, firstDifference: 2 });
    expect(run.tape).toMatchObject({ ticks: 122, frames: 679, hashMatches: true, scheduleMatches: true });
    expect(run.summary).toMatchObject({ publishLoops: 11, publishVerified: 11, rebalanceLoops: 6, rebalanceVerified: 6 });
    expect(run.gate).toMatchObject({ from: "CLOSED", to: "CALIBRATED", block: 9_883_180 });
    expect(run.pokeSkips.map((k) => [k.reason, k.blocksShort])).toEqual([
      ["SKIP_MIN_GAP", 41],
      ["SKIP_MIN_GAP", 459],
      ["SKIP_MIN_GAP", 237],
    ]);
    expect(run.runsB.map((r) => [r.requestId.slice(-3), r.status, r.observed])).toEqual([
      ["929", "Executed", true],
      ["930", "Executed", true],
      ["931", "NoOp", true],
    ]);
    // Every showcase leg as the file has it: the page links exactly the recorded transactions.
    const file = JSON.parse(readFileSync(join(REPO_DIR, FILES.miniOnchain), "utf8")) as { showcase: { legs: { tx: string; block: number }[] }[] };
    expect(run.showcase.map((l) => l.legs.map((g) => [g.tx, g.block]))).toEqual(file.showcase.map((l) => l.legs.map((g) => [g.tx, g.block])));
  });

  it("refuses a malformed run record instead of showing a gap, and shows no run without the file", () => {
    expect(() => buildSiteData({ builtAt: "2026-12-03T00:00:00.000Z", read: overlay({ [FILES.miniOnchain]: JSON.stringify({ label: "x" }) }) })).toThrow(
      /mini-onchain\.json: bad or missing lock/,
    );
    const none = buildSiteData({ builtAt: "2026-12-03T00:00:00.000Z", read: overlay({ [FILES.miniOnchain]: null }) });
    expect(none.mini.run).toBeNull();
    expect(none.mini.lasna).not.toBeNull();
  });

  it("finds S0.2's three contracts and the allocator they target", () => {
    expect(real.spike).toMatchObject({
      ping: "0x52397CAf51910F18e7D5F2502c6B758961b039e5",
      poker: "0x4E50d2A1a5EB127033d2dd69dDA8B91ed0354678",
      rr: "0xD99A08E72be2437d73f11AAcc8965Da2c78064e0",
      allocator: "0x6b350aDc35A094cACA440E7a6165df43ee5680C6",
    });
  });

  it("reads S0.2's committed verdict and pass mark, and O2's stopped probe", () => {
    const file = JSON.parse(readFileSync(join(REPO_DIR, FILES.s02), "utf8")) as { passMark: number; verdict: string };
    expect(real.s02Snapshot?.passMark).toBe(file.passMark);
    expect(real.s02Snapshot?.verdict).toBe(file.verdict);
    expect(real.s02Snapshot?.verdict).toMatch(/^S0\.2: pass \(/);
    expect(real.s02Snapshot?.loops).toHaveLength(11);
    const o2 = JSON.parse(readFileSync(join(REPO_DIR, FILES.o2), "utf8")) as { probe: string };
    expect(real.o2).toEqual({ file: FILES.o2, probe: o2.probe });
    expect(real.o2?.probe).toBe("0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3");
  });

  it("draws the hero from reports/demo/demo.json, which make demo committed at step 5 (0318e8b)", () => {
    const file = JSON.parse(readFileSync(join(REPO_DIR, FILES.demo), "utf8")) as { hero: unknown; kind: number };
    expect(real.demo.present).toBe(true);
    expect(real.demo.problems).toEqual([]);
    expect(real.demo.hero).toEqual(parseHero(file).hero);
    expect(real.demo.hero?.venue).toBe("Foundry");
    expect(real.demo.hero?.label).toMatch(/^REPLAY, no claims:/);
    expect(file.kind).toBe(2); // DEMO: no claims (spec v1.2 5.5)
  });

  it("shows no hero series when reports/demo/demo.json is absent", () => {
    const none = buildSiteData({ builtAt: "2026-12-03T00:00:00.000Z", read: overlay({ [FILES.demo]: null }) });
    expect(none.demo).toEqual({ file: FILES.demo, present: false, hero: null, problems: [] });
  });

  it("copies the DECLARE hashes and marks the post-hoc ones", () => {
    const record = JSON.parse(readFileSync(join(REPO_DIR, FILES.declare), "utf8")) as { declarations: { file: string; sha256: string }[] };
    expect(real.declare.map((d) => [d.file, d.sha256])).toEqual(record.declarations.map((d) => [d.file, d.sha256]));
    expect(real.declare.find((d) => d.file.endsWith("DECLARE.md"))?.postHoc).toBe(false);
    expect(real.declare.find((d) => d.file.endsWith("DECLARE-2.md"))?.postHoc).toBe(true);
  });

  it("after F1 reads the frozen PREREG's sha256 from reports/prereg/v1.2.sha256, and it matches the frozen file", () => {
    const sha = createHash("sha256").update(readFileSync(join(REPO_DIR, "docs/PREREG.v1.2.md"))).digest("hex");
    expect(real.prereg).toEqual({ draftFile: null, draftSha256: null, frozenFile: FILES.preregFrozen, frozenSha256: sha });
  });

  it("copies the warm-start hashes", () => {
    const w = JSON.parse(readFileSync(join(REPO_DIR, FILES.warmstart), "utf8"));
    expect(real.warmstart?.instances.map((i) => i.name)).toEqual(["FR-LAB", "FR-BASE", "FR-E"]);
    expect(real.warmstart?.instances[0].modelHash).toBe(w.frLab.modelHash);
    expect(real.warmstart?.tierParamsHash).toBe(w.tierParamsHash);
  });

  it("takes the README's result table, every row labelled Twin but the fixed-point row, rows kept in the README's own form", () => {
    const r = real.readmeResults!;
    expect(r.label).toBe("Twin");
    expect(r.header[0]).toBe("Label");
    expect(r.rows.length).toBeGreaterThanOrEqual(8);
    // The fixed-point row is a Python recomputation of the chain's arithmetic, not float twin: it carries its study label.
    const fixed = r.rows.filter((row) => row.includes("fixed-point arithmetic reproduce"));
    expect(fixed).toHaveLength(1);
    expect(fixed[0].split(CELL_SEP)[0]).toBe(RECOMPUTATION_LABEL);
    for (const row of r.rows) if (row !== fixed[0]) expect(row.split(CELL_SEP)[0]).toBe("Twin");
    expect(r.rows.every((row) => row.split(CELL_SEP).length === r.header.length)).toBe(true);
    // A question row reads "...? | No" as in the README, which is what the claims lint's question rule reads.
    expect(r.rows.some((row) => /\? \| No\b/.test(row))).toBe(true);
  });

  it("renders every content section and passes the claims lint as built", () => {
    for (const page of ["home", "live", "prereg", "tiers"]) expect(Object.keys(real.content[page] ?? {})).not.toHaveLength(0);
    const findings = lintText(JSON.stringify(real, null, 1), "app/src/generated/site-data.json", { kind: "code" });
    expect(findings).toEqual([]);
  });

  it("points the reads at public endpoints with their measured range caps", () => {
    expect(real.chains.reactive).toMatchObject({ id: 1597, rpc: "https://mainnet-rpc.rnk.dev", logRange: 30_000 });
    expect(real.chains.lasna).toMatchObject({ id: 5318007, rpc: "https://lasna-rpc.rnk.dev", logRange: 30_000 });
    expect(real.chains.baseSepolia).toMatchObject({ id: 84532, logRange: 50_000 });
  });
});

describe("once everything is deployed", () => {
  const data = buildSiteData({
    builtAt: "2026-12-03T00:00:00.000Z",
    read: overlay({
      [FILES.mainReactive]: JSON.stringify({ frMain: A(0xf1), deployBlock: 11_000_000 }),
      [FILES.mainBase]: JSON.stringify({ store: A(0x5e) }),
      [FILES.miniLasna]: JSON.stringify({ frLab: A(0xab), rrAC: A(0xac), rrB: A(0xbb), registry: A(0x99), frBase: A(0) }),
      [FILES.s02]: JSON.stringify(snapshotFixture),
      [FILES.preregFrozen]: `${"ab".repeat(32)}  docs/PREREG.v1.2.md\n`,
      [FILES.demo]: JSON.stringify({ hero: syntheticHero() }),
    }),
  });

  it("reads FR-MAIN with its store and recorded deploy block", () => {
    expect(data.frMain).toEqual({ address: A(0xf1), deployBlock: 11_000_000, lockBlock: null, store: A(0x5e), file: FILES.mainReactive });
  });

  it("reads the Mini's forecaster on Lasna", () => {
    expect(data.mini.lasna).toEqual({ file: FILES.miniLasna, frLab: A(0xab), rrA: A(0xac), rrB: A(0xbb), registry: A(0x99) });
  });

  it("reads the committed S0.2 snapshot", () => {
    expect(data.s02Snapshot?.loops).toHaveLength(8);
    expect(data.s02Snapshot?.rrDeployBlock).toBe("9808828");
    // An older snapshot without the verdict line and pass mark: both null, never invented.
    expect(data.s02Snapshot?.passMark).toBeNull();
    expect(data.s02Snapshot?.verdict).toBeNull();
  });

  it("has no O2 record without its file, and none from a zero address", () => {
    const none = buildSiteData({ builtAt: "2026-12-03T00:00:00.000Z", read: overlay({ [FILES.o2]: null }) });
    expect(none.o2).toBeNull();
    const zero = buildSiteData({ builtAt: "2026-12-03T00:00:00.000Z", read: overlay({ [FILES.o2]: JSON.stringify({ probe: A(0) }) }) });
    expect(zero.o2).toBeNull();
  });

  it("reads the frozen PREREG hash", () => {
    expect(data.prereg.frozenSha256).toBe("ab".repeat(32));
  });

  it("passes a valid hero series through unchanged", () => {
    expect(data.demo.present).toBe(true);
    expect(data.demo.problems).toEqual([]);
    expect(data.demo.hero).toEqual(syntheticHero());
  });

  it("treats a zero address as not deployed", () => {
    const d = buildSiteData({ builtAt: "x", read: overlay({ [FILES.mainReactive]: JSON.stringify({ frMain: A(0) }) }) });
    expect(d.frMain).toBeNull();
  });
});

describe("demo.json validation", () => {
  it("reports what is missing instead of drawing", () => {
    expect(parseHero({})).toEqual({ hero: null, problems: ["no `hero` object in demo.json"] });
    const bad = { ...syntheticHero(), q90: [1.5, 0.2], venue: "Twin" };
    const r = parseHero({ hero: bad });
    expect(r.hero).toBeNull();
    expect(r.problems.join("; ")).toMatch(/hero\.q90/);
    expect(r.problems.join("; ")).toMatch(/hero\.venue/);
  });

  it("rejects times that do not increase", () => {
    const h = syntheticHero();
    h.t[1] = h.t[0];
    expect(parseHero({ hero: h }).problems.join("; ")).toMatch(/increase/);
  });

  it("reports a file that is not JSON", () => {
    const d = buildSiteData({ builtAt: "x", read: overlay({ [FILES.demo]: "{ not json" }) });
    expect(d.demo.present).toBe(true);
    expect(d.demo.hero).toBeNull();
    expect(d.demo.problems[0]).toMatch(/not valid JSON/);
  });
});

describe("the S0.2 snapshot parser", () => {
  it("accepts ops/loops.ts's output", () => {
    const s = parseSnapshot(snapshotFixture);
    expect(s.loops[0]).toMatchObject({ n: "1", outcome: "NoOp", pass: true });
    expect(s.loops[4].skip?.reason).toBe(7);
  });

  it("refuses a malformed leg", () => {
    const broken = structuredClone(snapshotFixture) as { loops: { ping: { tx: string } }[] };
    broken.loops[0].ping.tx = "0x12";
    expect(() => parseSnapshot(broken)).toThrow(/bad ping leg/);
    expect(() => parseSnapshot({})).toThrow(/no loops/);
  });
});

describe("Markdown", () => {
  it("splits sections and refuses a duplicate name", () => {
    expect(splitSections("intro\n<!-- @section a -->\nA\n<!-- @section b -->\nB\n")).toEqual({ a: "A", b: "B" });
    expect(() => splitSections("<!-- @section a -->\n<!-- @section a -->")).toThrow(/twice/);
  });

  it("links site pages relatively, repo paths to the repo URL or as plain paths, and keeps web links", () => {
    expect(renderMarkdown("[live](site:live/)", null)).toContain('href="@@BASE@@live/"');
    expect(renderMarkdown("[gate](docs/gate.md)", null)).toContain('<span class="repo-ref" title="in the repository: docs/gate.md">gate</span>');
    expect(renderMarkdown("[gate](docs/gate.md)", "https://example.org/r/blob/dev/")).toContain('href="https://example.org/r/blob/dev/docs/gate.md"');
    expect(renderMarkdown("[x](https://reactscan.net)", null)).toContain('href="https://reactscan.net"');
  });

  it("wraps tables in a horizontal scroller", () => {
    expect(renderMarkdown("| a | b |\n|---|---|\n| 1 | 2 |", null)).toContain('<div class="table-scroll" tabindex="0"><table>');
  });

  it("splits table cells, keeping escaped pipes", () => {
    expect(tableCells("| a | b \\| c | d |")).toEqual(["a", "b | c", "d"]);
  });

  it("finds no result table in a README without the heading", () => {
    expect(extractReadmeResults("# x\n\n## Other\n\n| a |\n|---|\n| 1 |\n")).toBeNull();
    const r = extractReadmeResults("## What we found (Twin)\n\nIntro.\n\n| Q | A |\n|---|---|\n| q? | No |\n\nAfter.\n## Next\n");
    expect(r).toEqual({ heading: "What we found (Twin)", label: "Twin", before: "Intro.", after: "After.", header: ["Label", "Q", "A"], rows: [["Twin", "q?", "No"]] });
    // Only the paragraph that introduces the table: the README's detail bullets above it stay in the README.
    const d = extractReadmeResults("## What we found (Twin)\n\n- **Detail.** More.\n\nIntro.\n\n| Q | A |\n|---|---|\n| q? | No |\n");
    expect(d?.before).toBe("Intro.");
    expect(extractReadmeResults(readFileSync(join(REPO_DIR, "README.md"), "utf8"))?.before).toMatch(/^Loss ratios compare quantile losses/);
    const fp = extractReadmeResults("## What we found (Twin)\n\n| Q | Study |\n|---|---|\n| q? | S0.1c |\n| fixed? | S0.1e (chain-semantics recomputation, spec D24, seen data, descriptive) |\n");
    expect(fp?.rows.map((row) => row[0])).toEqual(["Twin", RECOMPUTATION_LABEL]);
  });
});
