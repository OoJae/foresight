// prepare_tape.ts (build plan P4): the tick window (`--ticks A-B`, spec-v1.2 5.5), `--no-schedule` (the july-train warm
// start, spec-v1.2 5.2) and the raw tape's sha256 check, on the synthetic fixture (never the KelpDAO tape).
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterAll, describe, expect, it } from "vitest";

import { readJsonl, tapeIdOf, type RawLog, type TruthRow } from "../../tape/tapelib.ts";
import { parseArgs, prepareTape } from "./prepare_tape.ts";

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
