import {
  createPublicClient,
  custom,
  encodeAbiParameters,
  encodeEventTopics,
  numberToHex,
  parseAbiParameters,
  type Address,
  type Hex,
  type PublicClient,
} from "viem";
import { describe, expect, it } from "vitest";

import { EV, LOG_RANGE, fetchLegs, joinLoops, logsChunked, spans, tally, toMarkdown, type Spike } from "./loops.ts";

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

/* ------------------------------------------------------------------------------------ chunked logs (scripted node) */

/**
 * A scripted JSON-RPC node that answers eth_getLogs (address and topic0 filters) and eth_blockNumber, refuses a range of
 * more than `maxRange` blocks as Lasna does (-32012, requestRange = toBlock - fromBlock + 1), and records every range.
 */
function scriptedNode(maxRange: bigint, logs: { address: Address; topics: Hex[]; data: Hex; block: bigint; tx: Hex }[]) {
  const ranges: [bigint, bigint][] = [];
  const client = createPublicClient({
    transport: custom({
      async request({ method, params }) {
        if (method === "eth_blockNumber") return "0x0";
        if (method !== "eth_getLogs") throw new Error(`scripted node: ${method} not scripted`);
        const [f] = params as [{ address?: string; topics?: (Hex | null)[]; fromBlock: Hex; toBlock: Hex }];
        const lo = BigInt(f.fromBlock);
        const hi = BigInt(f.toBlock);
        ranges.push([lo, hi]);
        if (hi - lo + 1n > maxRange) {
          throw Object.assign(new Error("getLogs request exceeded max allowed range"), {
            code: -32012,
            data: { details: { requestRange: Number(hi - lo + 1n), maxAllowedRange: Number(maxRange) } },
          });
        }
        return logs
          .filter(
            (l) =>
              l.block >= lo &&
              l.block <= hi &&
              (!f.address || l.address.toLowerCase() === f.address.toLowerCase()) &&
              (!f.topics?.[0] || l.topics[0] === f.topics[0]),
          )
          .map((l, i) => ({
            address: l.address,
            topics: l.topics,
            data: l.data,
            blockNumber: numberToHex(l.block),
            transactionHash: l.tx,
            transactionIndex: "0x0",
            blockHash: `0x${"ab".repeat(32)}`,
            logIndex: numberToHex(i),
            removed: false,
          }));
      },
    }, { retryCount: 0 }),
  }) as PublicClient;
  return { client, ranges };
}

const SPIKE = {
  ping: "0x52397CAf51910F18e7D5F2502c6B758961b039e5",
  poker: "0x4E50d2A1a5EB127033d2dd69dDA8B91ed0354678",
  rr: "0xD99A08E72be2437d73f11AAcc8965Da2c78064e0",
} as const satisfies Spike;
const ALLOC: Address = "0x6b350aDc35A094cACA440E7a6165df43ee5680C6";

const topics = (event: (typeof EV)[keyof typeof EV], args: Record<string, bigint | Address>) =>
  encodeEventTopics({ abi: [event], eventName: event.name, args } as never) as Hex[];
const VAULT: Address = "0xd3c461F4fe3584DEA1172794F1450E07D25656eb";

/** The fixture's legs as logs: pings and callbacks on Base, pokes, skips, requests and acks on Lasna. */
function chainLogs(base0: bigint, lasna0: bigint) {
  const base = [
    ...[1n, 2n, 3n].map((n) => ({ address: SPIKE.ping as Address, topics: topics(EV.ping, { n }), data: "0x" as Hex, block: base0 + n * 49_999n, tx: tx(`a${n}`) })),
    ...[1n, 2n].map((k) => ({
      address: ALLOC,
      topics: topics(EV.processed, { vault: VAULT, requestId: id(k) }),
      data: encodeAbiParameters(parseAbiParameters("uint8, uint256, bytes"), [Number(k), 0n, "0x"]),
      block: base0 + k * 49_999n + 3n,
      tx: tx(`c${k}`),
    })),
  ];
  // Lasna legs straddle the 30,000-block span edges: lasna0 + 29,999 is the last block of the first span.
  const lasna = [
    { address: SPIKE.poker as Address, topics: topics(EV.poked, { n: 1n }), data: "0x" as Hex, block: lasna0 + 29_999n, tx: tx("b1") },
    { address: SPIKE.rr as Address, topics: topics(EV.requested, { chainId: 84532n, vault: VAULT, requestId: id(1n) }), data: "0x" as Hex, block: lasna0 + 29_999n, tx: tx("b1") },
    { address: SPIKE.rr as Address, topics: topics(EV.ack, { chainId: 84532n, vault: VAULT, requestId: id(1n) }), data: encodeAbiParameters(parseAbiParameters("uint8"), [1]), block: lasna0 + 30_000n, tx: tx("d1") },
    { address: SPIKE.poker as Address, topics: topics(EV.poked, { n: 2n }), data: "0x" as Hex, block: lasna0 + 61_000n, tx: tx("b2") },
    { address: SPIKE.rr as Address, topics: topics(EV.requested, { chainId: 84532n, vault: VAULT, requestId: id(2n) }), data: "0x" as Hex, block: lasna0 + 61_000n, tx: tx("b2") },
    { address: SPIKE.rr as Address, topics: topics(EV.ack, { chainId: 84532n, vault: VAULT, requestId: id(2n) }), data: encodeAbiParameters(parseAbiParameters("uint8"), [2]), block: lasna0 + 75_000n, tx: tx("d2") },
    { address: SPIKE.poker as Address, topics: topics(EV.skipped, { n: 3n }), data: encodeAbiParameters(parseAbiParameters("uint8"), [7]), block: lasna0 + 89_999n, tx: tx("b3") },
  ];
  return { base, lasna };
}

/** The distinct spans, oldest first. */
const distinct = (r: [bigint, bigint][]): [bigint, bigint][] =>
  [...new Map(r.map((x) => [`${x[0]}-${x[1]}`, x])).values()].sort((a, b) => (a[0] < b[0] ? -1 : 1));

/** The span list covers [from, to] exactly once, in order. */
function covers(r: [bigint, bigint][], from: bigint, to: bigint): boolean {
  let next = from;
  for (const [lo, hi] of r) {
    if (lo !== next || hi < lo) return false;
    next = hi + 1n;
  }
  return next === to + 1n;
}

describe("ops/loops chunked logs (Lasna refuses more than 30,000 blocks, Base Sepolia's publicnode 50,000)", () => {
  it("splits a range into inclusive spans of at most the cap", () => {
    expect(spans(9_808_828n, 9_838_827n, 30_000n)).toEqual([[9_808_828n, 9_838_827n]]);
    expect(spans(9_808_828n, 9_838_828n, 30_000n)).toEqual([
      [9_808_828n, 9_838_827n],
      [9_838_828n, 9_838_828n],
    ]);
    expect(spans(10n, 9n, 30_000n)).toEqual([]);
    expect(() => spans(0n, 1n, 0n)).toThrow();
    expect(LOG_RANGE).toEqual({ lasna: 30_000n, base: 50_000n });
  });

  it("reads every leg across span edges without one oversized eth_getLogs, where a single range is refused", async () => {
    const lasnaFrom = RR_BLOCK;
    const lasnaTo = RR_BLOCK + 90_000n; // three spans and one block
    const baseFrom = 66_652_000n;
    const baseTo = baseFrom + 200_000n;
    const logs = chainLogs(baseFrom, lasnaFrom);
    const lasna = scriptedNode(30_000n, logs.lasna);
    const base = scriptedNode(50_000n, logs.base);

    // The pre-fix call: one eth_getLogs from the RR's deployment block to the head.
    await expect(
      lasna.client.getLogs({ address: SPIKE.rr, event: EV.ack, fromBlock: lasnaFrom, toBlock: lasnaTo }),
    ).rejects.toThrow(/max allowed range/);
    lasna.ranges.length = 0;

    const legs = await fetchLegs({
      base: base.client,
      lasna: lasna.client,
      spike: SPIKE,
      allocator: ALLOC,
      baseFrom,
      baseTo,
      lasnaFrom,
      lasnaTo,
    });
    // Four Lasna events and two Base events, each in its own spans; none refused, none over the cap.
    expect(lasna.ranges).toHaveLength(4 * 4);
    expect(base.ranges).toHaveLength(2 * 5);
    expect(lasna.ranges.every(([lo, hi]) => hi - lo + 1n <= 30_000n)).toBe(true);
    expect(base.ranges.every(([lo, hi]) => hi - lo + 1n <= 50_000n)).toBe(true);
    // The events are read concurrently: each reads the same spans, which cover the range once.
    expect(covers(distinct(lasna.ranges), lasnaFrom, lasnaTo)).toBe(true);
    expect(covers(distinct(base.ranges), baseFrom, baseTo)).toBe(true);

    expect(legs.pings.map((p) => p.n)).toEqual([1n, 2n, 3n]);
    expect(legs.pokes.map((p) => [p.n, p.block])).toEqual([
      [1n, lasnaFrom + 29_999n],
      [2n, lasnaFrom + 61_000n],
    ]);
    expect(legs.skips).toEqual([{ tx: tx("b3"), block: lasnaFrom + 89_999n, n: 3n, reason: 7 }]);
    const loops = joinLoops(legs, RR_BLOCK);
    expect(loops.map((l) => [l.n, l.outcome, l.pass])).toEqual([
      [1n, "NoOp", true],
      [2n, "Cooldown", true],
      [3n, "skipped: min gap not passed", false],
    ]);
    expect(tally(loops)).toEqual({ pings: 3, skipped: 1, poked: 2, passed: 2, failed: 0, open: 0 });
  });

  it("halves a span a stricter node refuses and still reads every block once", async () => {
    const lasnaFrom = RR_BLOCK;
    const lasnaTo = RR_BLOCK + 90_000n;
    const logs = chainLogs(0n, lasnaFrom);
    const strict = scriptedNode(10_000n, logs.lasna); // stricter than the default 30,000
    const got = await logsChunked(
      (f, t) => strict.client.getLogs({ address: SPIKE.poker, event: EV.poked, fromBlock: f, toBlock: t }),
      lasnaFrom,
      lasnaTo,
      LOG_RANGE.lasna,
    );
    expect(got.map((l) => l.args.n)).toEqual([1n, 2n]);
    const accepted = strict.ranges.filter(([lo, hi]) => hi - lo + 1n <= 10_000n);
    expect(covers(accepted, lasnaFrom, lasnaTo)).toBe(true); // sequential within one event: in order, no overlap
  });

  it("gives up below the minimum span and throws the node's error", async () => {
    const tiny = scriptedNode(10n, []);
    await expect(
      logsChunked((f, t) => tiny.client.getLogs({ address: SPIKE.rr, fromBlock: f, toBlock: t }), 0n, 1_000n, 30_000n, 50n),
    ).rejects.toThrow(/max allowed range/);
  });
});
