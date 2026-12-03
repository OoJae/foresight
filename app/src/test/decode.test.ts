// Event decoders: S0.2's six events on real logs (fixtures read from Lasna and Base Sepolia), the loop join against
// ops/loops.ts itself, and Foresight's own events round-tripped through their ABI.

import { encodeAbiParameters, encodeEventTopics, keccak256, toHex, type Hex } from "viem";
import { describe, expect, it } from "vitest";

import * as opsLoops from "../../../ops/loops.ts";
import { FR_ABI } from "../lib/abi.ts";
import { collectLegs, decodeFrLog, decodeS02Log, joinLoops, S02_TOPICS, tally, type RawLog } from "../lib/decode.ts";
import { LANE, Q15_ONE } from "../lib/lanes.ts";
import raw from "./fixtures/s02-raw-logs.json";
import snapshot from "./fixtures/s02-loops.sample.json";

const roles = {
  ping: "0x52397CAf51910F18e7D5F2502c6B758961b039e5",
  poker: "0x4E50d2A1a5EB127033d2dd69dDA8B91ed0354678",
  rr: "0xD99A08E72be2437d73f11AAcc8965Da2c78064e0",
  allocator: "0x6b350aDc35A094cACA440E7a6165df43ee5680C6",
};
const RR_DEPLOY_BLOCK = 9_808_828n;

function asRaw(l: { address: string; topics: string[]; data: string; blockNumber: string; transactionHash: string }): RawLog {
  return { address: l.address, topics: l.topics as Hex[], data: l.data as Hex, blockNumber: BigInt(l.blockNumber), transactionHash: l.transactionHash as Hex };
}
const logs = [...raw.lasna, ...raw.base].map(asRaw);

describe("S0.2 decoders on real logs", () => {
  const events = logs.map((l) => decodeS02Log(l, roles));
  const legs = collectLegs(events);

  it("finds every leg of the eight pings", () => {
    expect(legs.pings.map((p) => p.n)).toEqual([1n, 2n, 3n, 4n, 5n, 6n, 7n, 8n]);
    expect(legs.pokes).toHaveLength(7);
    expect(legs.skips).toHaveLength(1);
    expect(legs.skips[0]).toMatchObject({ n: 5n, reason: 7 });
    expect(legs.processed).toHaveLength(8);
    expect(legs.acks.length).toBeGreaterThanOrEqual(7);
  });

  it("ignores the scheduler's other events and logs from unexpected contracts", () => {
    const decoded = events.filter(Boolean).length;
    expect(decoded).toBeLessThan(logs.length); // the RR emits more than the two events S0.2 reads
    const ping = logs.find((l) => l.topics[0] === S02_TOPICS.ping)!;
    expect(decodeS02Log({ ...ping, address: roles.allocator }, roles)).toBeNull();
    expect(decodeS02Log({ ...ping, blockNumber: null }, roles)).toBeNull();
  });

  it("decodes RebalanceProcessed's status and amount moved", () => {
    const p = legs.processed.find((x) => x.requestId === 0x95abbc000001n)!;
    expect(p.status).toBe(1); // NoOp
    expect(p.moved).toBe(0n);
    expect(p.tx).toBe("0xd6a1f9a6c2555097779a87b05c4848e166f8fb02b7b5bcb045de3e8d20443d7c");
  });

  it("joins the loops exactly as the committed ops/loops.ts snapshot reports them", () => {
    const loops = joinLoops(legs, RR_DEPLOY_BLOCK);
    expect(loops.map((l) => [l.n.toString(), l.outcome, l.pass])).toEqual(snapshot.loops.map((l) => [l.n, l.outcome, l.pass]));
    for (const [i, l] of loops.entries()) {
      const s = snapshot.loops[i] as { ping?: { tx: string }; processed?: { tx: string }; ack?: { tx: string }; baseBlocks?: string };
      expect(l.ping?.tx).toBe(s.ping?.tx);
      expect(l.processed?.tx).toBe(s.processed?.tx);
      expect(l.ack?.tx).toBe(s.ack?.tx);
      expect(l.baseBlocks?.toString()).toBe(s.baseBlocks);
    }
    expect(tally(loops)).toEqual({ pings: 8, skipped: 1, poked: 7, passed: 7, failed: 0, open: 0 });
  });

  it("matches ops/loops.ts's own join and tally on the same legs", () => {
    const ours = joinLoops(legs, RR_DEPLOY_BLOCK);
    const theirs = opsLoops.joinLoops(legs, RR_DEPLOY_BLOCK);
    expect(JSON.stringify(ours, (_k, v) => (typeof v === "bigint" ? v.toString() : v))).toBe(
      JSON.stringify(theirs, (_k, v) => (typeof v === "bigint" ? v.toString() : v)),
    );
    expect(tally(ours)).toEqual(opsLoops.tally(theirs));
  });

  it("drops another scheduler's request ids", () => {
    const foreign = { ...legs, processed: legs.processed.map((p) => ({ ...p, requestId: p.requestId + (1n << 24n) })) };
    const loops = joinLoops(foreign, RR_DEPLOY_BLOCK);
    expect(loops.every((l) => !l.pass)).toBe(true);
  });

  it("keeps duplicate logs from overlapping reads once", () => {
    const twice = collectLegs([...events, ...events]);
    expect(twice.pings).toHaveLength(8);
  });
});

describe("Foresight's events", () => {
  const log = (eventName: string, args: Record<string, unknown>, dataTypes: { type: string }[], data: unknown[]) => ({
    topics: encodeEventTopics({ abi: FR_ABI, eventName: eventName as never, args: args as never }) as Hex[],
    data: encodeAbiParameters(dataTypes, data),
  });

  it("decodes TrainStep", () => {
    const h = keccak256(toHex("w"));
    const ev = decodeFrLog(log("TrainStep", { tick: 77n }, [{ type: "uint8" }, { type: "bytes32" }], [3, h]));
    expect(ev).toEqual({ kind: "TrainStep", tick: 77n, labels: 3, weightsHash: h });
  });

  it("decodes TierChanged (eMin may be negative)", () => {
    const ev = decodeFrLog(
      log("TierChanged", {}, [{ type: "uint8" }, { type: "uint8" }, { type: "uint8" }, { type: "uint64" }, { type: "uint64" }, { type: "int64" }], [0, 1, 0, 10n ** 18n, 9n * 10n ** 17n, -5n]),
    );
    expect(ev).toEqual({ kind: "TierChanged", from: 0, to: 1, reason: 0, ratio: 10n ** 18n, coverage: 9n * 10n ** 17n, eMin: -5n });
  });

  it("decodes ConfigLocked", () => {
    const [a, b, c] = ["a", "b", "c"].map((s) => keccak256(toHex(s)));
    const ev = decodeFrLog(log("ConfigLocked", {}, [{ type: "bytes32" }, { type: "bytes32" }, { type: "bytes32" }], [a, b, c]));
    expect(ev).toEqual({ kind: "ConfigLocked", tierParamsHash: a, modelParamsHash: b, stateHash: c });
  });

  it("decodes Committed with each slot's ensemble lane and published min(lane, 1)", () => {
    const above = (40_000n << LANE.PUB) | (30_000n << LANE.CP1);
    const below = (20_000n << LANE.PUB) | (21_000n << LANE.CP1);
    const ev = decodeFrLog(log("Committed", { tick: 5n }, [{ type: "uint256[]" }], [[above, below]]));
    expect(ev?.kind).toBe("Committed");
    if (ev?.kind === "Committed") {
      expect(ev.slots.map((s) => [s.ensQ15, s.publishedQ15])).toEqual([
        [40_000n, Q15_ONE],
        [20_000n, 20_000n],
      ]);
    }
  });

  it("decodes Scored and EnsembleStep, and rejects a foreign event", () => {
    const sc = decodeFrLog(log("Scored", { tick: 9n, slot: 2 }, [{ type: "uint8" }, { type: "uint64" }, { type: "uint256" }, { type: "bool" }], [0, 10n ** 18n, 123n, true]));
    expect(sc).toEqual({ kind: "Scored", tick: 9n, slot: 2, scoreKind: 0, y: 10n ** 18n, committed: 123n, covered: true });
    const es = decodeFrLog(log("EnsembleStep", { tick: 9n }, [{ type: "uint256[]" }], [[1n, 2n]]));
    expect(es).toEqual({ kind: "EnsembleStep", tick: 9n, hx: [1n, 2n] });
    const ping = logs.find((l) => l.topics[0] === S02_TOPICS.ping)!;
    expect(decodeFrLog(ping)).toBeNull();
  });

  it("matches the v1.2 Scored topic0 by its full signature (spec 7.8)", () => {
    const t = encodeEventTopics({ abi: FR_ABI, eventName: "Scored", args: {} as never })[0];
    expect(t).toBe(keccak256(toHex("Scored(uint64,uint8,uint8,uint64,uint256,bool)")));
  });
});
