import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { keccak256, toBytes, type Hex } from "viem";
import { describe, expect, it } from "vitest";

import { decodeHex, encodeHex, encodeTape, mergeItems, readEncoded, scheduleHash } from "./encode_frames.ts";
import { makeFixture } from "./make_fixture.ts";
import { TOPIC, ZERO32, chainStep, frameSeed, loadRawTape, tapeIdOf, tripletOrder, truthArray, type RawTape } from "./tapelib.ts";

const FIXTURE = "tape/fixtures/synthetic";

describe("synthetic fixture", () => {
  it("regenerates bit-for-bit from its seed (logs and truth match the manifest hashes)", () => {
    const dir = mkdtempSync(join(tmpdir(), "foresight-fixture-"));
    try {
      const out = makeFixture("synthetic", 7, dir);
      const sha = (p: string) => createHash("sha256").update(readFileSync(p, "utf8")).digest("hex");
      const manifest = JSON.parse(readFileSync(join(FIXTURE, "manifest.json"), "utf8"));
      expect(sha(join(out, "logs.jsonl"))).toBe(manifest.sha256.logs);
      expect(sha(join(out, "truth.jsonl"))).toBe(manifest.sha256.truth);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  it("re-encodes to the committed encoded.hex", () => {
    const { encoded } = encodeTape(loadRawTape(FIXTURE));
    expect(encodeHex(encoded)).toBe(readFileSync(join(FIXTURE, "encoded.hex"), "utf8").trim());
  });
});

describe("encode_frames", () => {
  const raw = loadRawTape(FIXTURE);
  const { encoded, meta } = encodeTape(raw);

  it("makes one frame per mainnet transaction, logs in file order", () => {
    expect(encoded.frames.length).toBe(new Set(raw.logs.map((l) => l.txHash)).size);
    const flat = encoded.frames.flatMap((f) => f.logs.map((l) => `${f.srcTxHash}:${l.logIndex}`));
    expect(flat).toEqual(raw.logs.map((l) => `${l.txHash}:${l.logIndex}`));
    encoded.frames.forEach((f, i) => expect(f.seq).toBe(BigInt(i)));
    expect(Math.max(...encoded.frames.map((f) => f.logs.length))).toBe(50);
  });

  it("hash-chains (chain, txHash, logIndex, topics, data) exactly like TapeFormat.chain", () => {
    let h: Hex = ZERO32;
    for (const l of raw.logs) h = chainStep(h, 1n, l.txHash, l.logIndex, l.topics, l.data);
    expect(meta.tapeHash).toBe(h);
    expect(meta.rawHash).toBe(h);
    expect(encoded.open.tapeHash).toBe(h);
  });

  it("computes the TapeDriver schedule hash (truth0, frame headers, ticks in replay order)", () => {
    // Pinned in test/lab/TapeReplay.t.sol (FIXTURE_SCHEDULE_HASH), which recomputes it in Solidity and checks the
    // driver's on-chain chain after a full replay.
    expect(meta.scheduleHash).toBe("0xc4bd9e0e733bb583a340f6805f336a1e06cf361c436908136880f46c7bedaf9c");
    expect(scheduleHash(encoded)).toBe(meta.scheduleHash);
    const edited = structuredClone(encoded);
    edited.ticks[10].truth[2] += 1n << 128n;
    expect(scheduleHash(edited)).not.toBe(meta.scheduleHash);
  });

  it("replays the mirror rules from truth row 0 to every later row, to the wei", () => {
    expect(meta.mirrorCheck).toEqual({ rows: 90, mismatches: 0 });
  });

  it("lays TapeTick.truth out as [block, id, tsa<<128|tba, ..., aave]", () => {
    const row = raw.truth[5];
    const ids = encoded.open.marketIds;
    const t = truthArray(row, ids);
    expect(t.length).toBe(8);
    expect(t[0]).toBe(BigInt(row.block));
    expect(t[1]).toBe(BigInt(ids[0]));
    expect(t[2] >> 128n).toBe(BigInt(row.markets[ids[0]].tsa));
    expect(t[2] & ((1n << 128n) - 1n)).toBe(BigInt(row.markets[ids[0]].tba));
    expect(t[7] >> 128n).toBe(BigInt(row.aave.liquidityRate));
    expect(encoded.ticks[4].truth).toEqual(t);
    expect(encoded.ticks[4].tickNo).toBe(5n);
  });

  it("merges ticks and frames by the driver's rule: a tick at t after every frame at <= t, before every later one", () => {
    const items = mergeItems(encoded);
    expect(items.length).toBe(encoded.frames.length + encoded.ticks.length);
    let lastTick = encoded.open.fromTime;
    let nextTick = 1n;
    for (const it of items) {
      if (it.kind === "tick") {
        expect(it.tick.tickNo).toBe(nextTick++);
        lastTick = it.tick.tapeTime;
      } else {
        expect(it.frame.tapeTime > lastTick).toBe(true);
        expect(it.frame.tapeTime <= lastTick + 80n).toBe(true);
      }
    }
  });

  it("round-trips through the ABI file format", () => {
    const back = decodeHex(encodeHex(encoded));
    expect(back.frames.length).toBe(encoded.frames.length);
    expect(back.frames[7]).toEqual(encoded.frames[7]);
    expect(back.ticks[3]).toEqual(encoded.ticks[3]);
    expect(back.open.tapeId).toBe(tapeIdOf("fixture-synthetic"));
    expect(back.open.label).toMatch(/SYNTHETIC FIXTURE .* NOT LIVE/);
    expect(readEncoded(join(FIXTURE, "encoded.hex")).frames.length).toBe(921);
  });

  it("scales the depositor schedule (redemptions x probeScaleWad / 1e18)", () => {
    const { encoded: e } = encodeTape(raw, { probeScaleWad: 2n * 10n ** 15n });
    expect(e.probeAssets.length).toBe(encoded.probeAssets.length);
    expect(e.probeAssets[0]).toBe(encoded.probeAssets[0] * 2n);
    expect([...e.probeTimes].sort()).toEqual(e.probeTimes);
  });

  it("drops transactions already inside the snapshot and after the last tick", () => {
    const small: RawTape = {
      ...raw,
      logs: [
        { ...raw.logs[0], blockNumber: raw.truth[0].block, txHash: keccak256(toBytes("old")) },
        ...raw.logs.slice(0, 3),
        { ...raw.logs[3], blockTimestamp: raw.truth[raw.truth.length - 1].t + 81, blockNumber: 99_999_999, txHash: keccak256(toBytes("late")) },
      ],
    };
    const { meta: m, encoded: e } = encodeTape(small);
    expect(m.droppedBeforeSnapshot).toBe(1);
    expect(m.droppedAfterLastTick).toBe(1);
    expect(m.tapeHash).not.toBe(m.rawHash);
    expect(e.frames.every((f) => f.srcBlock > BigInt(raw.truth[0].block))).toBe(true);
  });

  it("orders triplets like TapeFormat.tripletOrder (cross-checked vectors)", () => {
    expect(tripletOrder(keccak256(toBytes("a")))).toEqual([1, 3, 2, 0]);
    expect(tripletOrder(keccak256(toBytes("b")))).toEqual([0, 1, 2, 3]);
    expect(tripletOrder(frameSeed(keccak256(toBytes("hand-tape")), 7n, keccak256(toBytes("x"))))).toEqual([1, 0, 3, 2]);
    const seen = new Set<string>();
    for (let i = 0; i < 24; i++) seen.add(tripletOrder(`0x${i.toString(16).padStart(64, "0")}`).join(""));
    expect(seen.size).toBe(24);
  });

  it("knows every topic0 the driver routes on", () => {
    expect(TOPIC.TAPE_TICK).toBe(keccak256(toBytes("TapeTick(bytes32,uint64,uint64,uint256[])")));
    expect(TOPIC.SUPPLY).toBe(keccak256(toBytes("Supply(bytes32,address,address,uint256,uint256)")));
    expect(TOPIC.WITHDRAW).toBe(keccak256(toBytes("Withdraw(bytes32,address,address,address,uint256,uint256)")));
    expect(TOPIC.AAVE_RDU).toBe(keccak256(toBytes("ReserveDataUpdated(address,uint256,uint256,uint256,uint256,uint256)")));
  });
});
