import { describe, expect, it } from "vitest";

import { joinLoops, tally, toMarkdown } from "./loops.ts";

const RR_BLOCK = 9_808_828n; // 0x95abbc
const id = (k: bigint) => (RR_BLOCK << 24n) + k;
const tx = (s: string) => `0x${s.padEnd(64, "0")}` as `0x${string}`;

function legs() {
  return {
    pings: [
      { n: 1n, tx: tx("a1"), block: 100n },
      { n: 2n, tx: tx("a2"), block: 200n },
      { n: 3n, tx: tx("a3"), block: 300n },
    ],
    pokes: [
      { n: 1n, tx: tx("b1"), block: 10n },
      { n: 2n, tx: tx("b2"), block: 20n },
    ],
    skips: [{ n: 3n, tx: tx("b3"), block: 30n, reason: 7 }],
    requests: [
      { requestId: id(1n), tx: tx("b1"), block: 10n },
      { requestId: id(2n), tx: tx("b2"), block: 20n },
    ],
    processed: [
      { requestId: id(1n), tx: tx("c1"), block: 105n, status: 1, moved: 0n },
      { requestId: id(2n), tx: tx("c2"), block: 207n, status: 2, moved: 0n },
    ],
    acks: [
      { requestId: id(1n), tx: tx("d1"), block: 11n, status: 1 },
      { requestId: id(2n), tx: tx("d2"), block: 21n, status: 2 },
    ],
  };
}

describe("ops/loops joinLoops", () => {
  it("follows each ping through poke, request, callback and ack, matching the poke and request by Lasna tx", () => {
    const loops = joinLoops(legs(), RR_BLOCK);
    expect(loops.map((l) => [l.n, l.outcome, l.pass, l.baseBlocks])).toEqual([
      [1n, "NoOp", true, 5n],
      [2n, "Cooldown", true, 7n],
      [3n, "skipped: min gap not passed", false, undefined],
    ]);
    expect(tally(loops)).toEqual({ pings: 3, skipped: 1, poked: 2, passed: 2, failed: 0, open: 0 });
  });

  it("ignores request ids of another RR (a different deployment block)", () => {
    const l = legs();
    const other = ((RR_BLOCK + 1n) << 24n) + 1n;
    l.requests = [{ requestId: other, tx: tx("b1"), block: 10n }];
    const loops = joinLoops(l, RR_BLOCK);
    expect(loops[0].outcome).toBe("poked, no RR request in the same tx");
    expect(loops[0].pass).toBe(false);
  });

  it("does not pass a loop whose ack has not reached Lasna, and counts it as open, not failed", () => {
    const l = legs();
    l.acks = l.acks.slice(0, 1);
    const loops = joinLoops(l, RR_BLOCK);
    expect(loops[1].outcome).toBe("Cooldown (ack not seen on Lasna yet)");
    expect(loops[1].pass).toBe(false);
    expect(tally(loops)).toMatchObject({ passed: 1, open: 1, failed: 0 });
  });

  it("fails a loop the allocator answered Failed or UnknownVault", () => {
    const l = legs();
    l.processed[0].status = 5;
    l.acks[0].status = 5;
    const loops = joinLoops(l, RR_BLOCK);
    expect(loops[0].outcome).toBe("Failed");
    expect(tally(loops)).toMatchObject({ passed: 1, failed: 1 });
  });

  it("renders a markdown table with one row per ping and the tally", () => {
    const md = toMarkdown(joinLoops(legs(), RR_BLOCK));
    expect(md.split("\n").filter((r) => r.startsWith("| 1 ") || r.startsWith("| 2 ") || r.startsWith("| 3 "))).toHaveLength(3);
    expect(md).toContain("2 of 2 poked loops closed with a passing status");
    expect(md).toContain("1 ping skipped");
    expect(md).toContain("S0.2: not yet (2 passing, 10 needed).");
  });
});

describe("ops/loops S0.2 verdict", () => {
  it("passes at 10 passing loops with none failed or open, and never with a failure", async () => {
    const { s02Verdict, PASS_MARK } = await import("./loops.ts");
    expect(PASS_MARK).toBe(10);
    expect(s02Verdict({ pings: 8, skipped: 1, poked: 7, passed: 7, failed: 0, open: 0 })).toBe(
      "S0.2: not yet (7 passing, 10 needed).",
    );
    expect(s02Verdict({ pings: 11, skipped: 1, poked: 10, passed: 10, failed: 0, open: 0 })).toBe(
      "S0.2: pass (10 passing, 10 needed).",
    );
    expect(s02Verdict({ pings: 11, skipped: 0, poked: 11, passed: 10, failed: 1, open: 0 })).toBe(
      "S0.2: 1 loop(s) failed.",
    );
    expect(s02Verdict({ pings: 11, skipped: 0, poked: 11, passed: 10, failed: 0, open: 1 })).toBe(
      "S0.2: not yet (10 passing, 10 needed; 1 still open).",
    );
  });
});
