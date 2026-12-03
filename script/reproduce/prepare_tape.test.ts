// prepare_tape.ts (build plan P4): the tick window (`--ticks A-B`, spec-v1.2 5.5), the adjacency check (`--continues`,
// the Mini windows 0-249 and 249-370), `--no-schedule` (the july-train warm start, spec-v1.2 5.2) and the raw tape's
// sha256 check, on the synthetic fixture (never the KelpDAO tape).
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterAll, describe, expect, it } from "vitest";

import { readJsonl, tapeIdOf, type RawLog, type TruthRow } from "../../tape/tapelib.ts";
import { checkAdjacent, parseArgs, prepareTape, rowRef } from "./prepare_tape.ts";

const FIXTURE = "tape/fixtures/synthetic";
const tmp = mkdtempSync(join(tmpdir(), "prepare-tape-"));
afterAll(() => rmSync(tmp, { recursive: true, force: true }));

const prep = (name: string, ...opts: string[]) => {
  const out = join(tmp, name);
  return { out, s: prepareTape([FIXTURE, "--out", out, ...opts]) as Record<string, unknown> };
};
const key = (l: RawLog) => `${l.blockNumber}:${l.logIndex}`;

describe("prepare_tape --ticks A-B", () => {
  const truth = readJsonl<TruthRow>(join(FIXTURE, "truth.jsonl"));
  const logs = readJsonl<RawLog>(join(FIXTURE, "logs.jsonl"));
  const last = truth.length - 1;
  const a = prep("a", "--ticks", "0-40");
  const b = prep("b", `--ticks`, `40-${last}`);

  it("is a tape of its own: name, tape id, tick count, snapshot row", () => {
    expect(a.s.tape).toBe("fixture-synthetic-t0-40");
    expect(a.s.tapeId).toBe(tapeIdOf("fixture-synthetic-t0-40"));
    expect(b.s.tape).toBe(`fixture-synthetic-t40-${last}`);
    expect(a.s.tapeId).not.toBe(b.s.tapeId);
    expect(a.s.ticks).toBe(40);
    expect(b.s.ticks).toBe(last - 40);
    expect(b.s.fromTime).toBe(truth[40].t);
    expect(b.s.toTime).toBe(truth[last].t);
    const index = JSON.parse(readFileSync(join(b.out, "chunks", "index.json"), "utf8"));
    expect(index.ticks).toBe(last - 40);
  });

  it("adjacent windows partition the tape's logs by source block", () => {
    const got = [...readJsonl<RawLog>(join(a.out, "logs.jsonl")), ...readJsonl<RawLog>(join(b.out, "logs.jsonl"))];
    const want = logs.filter((l) => l.blockNumber > truth[0].block && l.blockNumber <= truth[last].block);
    expect(got.map(key).sort()).toEqual(want.map(key).sort());
    expect(new Set(got.map(key)).size).toBe(got.length);
    const meta = JSON.parse(readFileSync(join(a.out, "encoded.meta.json"), "utf8"));
    expect(meta.droppedAfterLastTick).toBe(0);
  });

  it("rejects malformed or out-of-range windows", () => {
    expect(() => parseArgs([FIXTURE, "--out", "x", "--ticks", "40"])).toThrow();
    expect(() => parseArgs([FIXTURE, "--out", "x", "--ticks", "40-40"])).toThrow();
    expect(() => prepareTape([FIXTURE, "--out", join(tmp, "c"), "--ticks", `0-${last + 1}`])).toThrow(/has ticks/);
  });
});

describe("prepare_tape --no-schedule and the sha256 check", () => {
  it("--no-schedule writes no depositor schedule and leaves the tape and schedule hashes unchanged", () => {
    const withS = prep("s");
    const noS = prep("n", "--no-schedule");
    expect(withS.s.probeRequests).toBeGreaterThan(0);
    expect(noS.s.probeRequests).toBe(0);
    expect(noS.s.mainnetWithdrawals).toBe(0);
    expect(readJsonl(join(noS.out, "redemptions.jsonl"))).toEqual([]);
    expect(noS.s.tapeHash).toBe(withS.s.tapeHash);
    expect(noS.s.scheduleHash).toBe(withS.s.scheduleHash);
    expect(noS.s.sourceSha256Verified).toBe(true);
  });

  it("refuses a raw tape whose bytes differ from its manifest's sha256", () => {
    const raw = join(tmp, "raw");
    mkdirSync(raw, { recursive: true });
    for (const f of ["manifest.json", "logs.jsonl", "truth.jsonl"]) copyFileSync(join(FIXTURE, f), join(raw, f));
    const t = readFileSync(join(raw, "truth.jsonl"), "utf8");
    writeFileSync(join(raw, "truth.jsonl"), t.replace(/"tsa":"(\d)/, (_m, d) => `"tsa":"${(Number(d) + 1) % 10}`));
    expect(() => prepareTape([raw, "--out", join(tmp, "bad")])).toThrow(/sha256/);
  });
});

describe("prepare_tape --continues (the adjacency check of the Mini windows)", () => {
  // The fixture's analogue of mini-state (KelpDAO ticks 0-249) and the Mini window (249-370): 0-40, then 40-last.
  const truth = readJsonl<TruthRow>(join(FIXTURE, "truth.jsonl"));
  const last = truth.length - 1;
  const stateSummary = join(tmp, "state-tape.json");
  const state = prep("state", "--ticks", "0-40", "--summary", stateSummary);

  it("records the opening and last rows of every window", () => {
    expect(state.s.openingRow).toEqual(rowRef(truth[0], 0));
    expect(state.s.lastRow).toEqual(rowRef(truth[40], 40));
    expect(state.s.continues).toBeNull();
    expect(JSON.parse(readFileSync(stateSummary, "utf8"))).toEqual(state.s);
  });

  it("passes when the window opens on the previous window's last row, and records it", () => {
    const mini = prep("mini", "--ticks", `40-${last}`, "--continues", stateSummary);
    const c = mini.s.continues as Record<string, unknown>;
    expect(c.tape).toBe("fixture-synthetic-t0-40");
    expect(c.tapeId).toBe(state.s.tapeId);
    expect(c.ticksTo).toBe(40);
    expect(c.lastRow).toEqual(state.s.lastRow);
    expect(mini.s.openingRow).toEqual(state.s.lastRow);
    // The opening row of the window is, byte for byte, the last row the previous window wrote.
    const prevRows = readJsonl<TruthRow>(join(state.out, "truth.jsonl"));
    const rows = readJsonl<TruthRow>(join(mini.out, "truth.jsonl"));
    expect(rows[0]).toEqual(prevRows[prevRows.length - 1]);
  });

  it("refuses a window that does not open on the previous window's last row", () => {
    expect(() => prep("gap", "--ticks", `41-${last}`, "--continues", stateSummary)).toThrow(/source tick 41.*ends at 40/);
    expect(() => prep("overlap", "--ticks", `39-${last}`, "--continues", stateSummary)).toThrow(/source tick 39/);
  });

  it("refuses a previous window whose last row differs, comes from another tape, or predates the check", () => {
    const prev = JSON.parse(readFileSync(stateSummary, "utf8"));
    const open = rowRef(truth[40], 40);
    const src = { tape: prev.sourceTape, sha256: prev.sourceSha256 };
    expect(checkAdjacent(prev, src, open).ticksTo).toBe(40);
    const tampered = { ...prev, lastRow: { ...prev.lastRow, sha256: "00".repeat(32) } };
    expect(() => checkAdjacent(tampered, src, open)).toThrow(/differs from the previous window's last row/);
    expect(() => checkAdjacent(prev, { ...src, tape: "kelpdao" }, open)).toThrow(/source tape/);
    expect(() => checkAdjacent(prev, { ...src, sha256: { logs: "x", truth: "y" } }, open)).toThrow(/source tape/);
    const { lastRow: _drop, ...old } = prev;
    expect(() => checkAdjacent(old, src, open)).toThrow(/no lastRow/);
    // Nothing is written for a refused window.
    expect(() => readFileSync(join(tmp, "gap", "manifest.json"))).toThrow();
  });

  it("--continues needs a path", () => {
    expect(() => parseArgs([FIXTURE, "--out", "x", "--continues"])).toThrow(/--continues/);
  });
});
