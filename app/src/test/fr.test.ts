// readFr end to end against a scripted JSON-RPC node: the views are answered with ABI-encoded values, so the whole read
// (tier, coverage with N, the markets' published values and marginal effect, debt, last TrainStep, the lock) runs as
// it does in the browser, without a network.

import {
  createClient,
  custom,
  decodeFunctionData,
  encodeAbiParameters,
  encodeEventTopics,
  encodeFunctionResult,
  numberToHex,
  type Hex,
} from "viem";
import { describe, expect, it } from "vitest";

import { FR_ABI, SYSTEM_ABI, SYSTEM_CONTRACT } from "../lib/abi.ts";
import { readFr } from "../lib/fr.ts";
import { mixQ15, WAD_PER_Q15 } from "../lib/lanes.ts";
import type { ChainInfo } from "../lib/site-data.ts";

const FR = "0x00000000000000000000000000000000000000f1";
const HEAD = 11_200_000n;
const HEAD_TS = 1_796_400_000;
const LOCK_BLOCK = HEAD - 45_000n; // two range-capped spans back from the head
const LOCK_TS = HEAD_TS - 2 * 86_400;
const TRAIN_BLOCK = HEAD - 12n;
const chain: ChainInfo = { key: "reactive", id: 1597, name: "Reactive mainnet", rpc: "http://scripted", explorer: "https://reactscan.net", logRange: 30_000, token: "REACT" };

const lanes = [
  { cp1: 20_000n, cp2: 21_000n, cp3: 22_000n, esn: 26_000n, lin: 21_000n }, // the network pulls up
  { cp1: 40_000n, cp2: 40_000n, cp3: 40_000n, esn: 50_000n, lin: 40_000n }, // every lane above one
  { cp1: 30_000n, cp2: 30_000n, cp3: 30_000n, esn: 20_000n, lin: 30_000n }, // the network pulls down
];
const uniform = [32_768n, 32_768n, 32_768n, 32_768n, 32_768n];
const ens = lanes.map((q) => mixQ15(uniform, [q.cp1, q.cp2, q.cp3, q.esn, q.lin], 5, 0n)!);
const w = (q15: bigint) => q15 * WAD_PER_Q15;
const ZERO32 = `0x${"0".repeat(64)}` as Hex;

function block(n: bigint) {
  const ts = n === LOCK_BLOCK ? LOCK_TS : n === TRAIN_BLOCK ? HEAD_TS - 30 : HEAD_TS;
  return { number: numberToHex(n), timestamp: numberToHex(ts), hash: `0x${n.toString(16).padStart(64, "0")}`, parentHash: ZERO32, transactions: [], logsBloom: null, nonce: null };
}

function log(eventName: "TrainStep" | "ConfigLocked", at: bigint, data: Hex, args: Record<string, unknown> = {}) {
  return {
    address: FR,
    topics: encodeEventTopics({ abi: FR_ABI, eventName, args: args as never }),
    data,
    blockNumber: numberToHex(at),
    transactionHash: `0x${(at * 7n).toString(16).padStart(64, "0")}`,
    logIndex: "0x0",
    blockHash: ZERO32,
    transactionIndex: "0x0",
    removed: false,
  };
}

const calls: string[] = [];
const spans: bigint[] = [];
const provider = {
  async request({ method, params }: { method: string; params: unknown[] }): Promise<unknown> {
    calls.push(method);
    if (method === "eth_getBlockByNumber") {
      const tag = params[0] as string;
      return block(tag === "latest" ? HEAD : BigInt(tag));
    }
    if (method === "eth_getBalance") return numberToHex(500n * 10n ** 18n);
    if (method === "eth_getLogs") {
      const f = params[0] as { topics: Hex[]; fromBlock: Hex; toBlock: Hex };
      const lo = BigInt(f.fromBlock);
      const hi = BigInt(f.toBlock);
      spans.push(hi - lo + 1n);
      const all = [
        log("TrainStep", TRAIN_BLOCK, encodeAbiParameters([{ type: "uint8" }, { type: "bytes32" }], [3, `0x${"aa".repeat(32)}`]), { tick: 49n }),
        log(
          "ConfigLocked",
          LOCK_BLOCK,
          encodeAbiParameters([{ type: "bytes32" }, { type: "bytes32" }, { type: "bytes32" }], [`0x${"01".repeat(32)}`, `0x${"02".repeat(32)}`, `0x${"03".repeat(32)}`]),
        ),
      ];
      return all.filter((l) => l.topics[0] === f.topics[0] && BigInt(l.blockNumber) >= lo && BigInt(l.blockNumber) <= hi);
    }
    if (method === "eth_call") {
      const { to, data } = params[0] as { to: string; data: Hex };
      if (to.toLowerCase() === SYSTEM_CONTRACT) return encodeFunctionResult({ abi: SYSTEM_ABI, functionName: "debt", result: 0n });
      const { functionName, args } = decodeFunctionData({ abi: FR_ABI, data });
      const i = Number((args as readonly unknown[] | undefined)?.[0] ?? 0);
      const result: Record<string, unknown> = {
        core: { mode: 0, kind: 0, clock: 0, flags: 0, activeMask: 7, inited: true, H: 8, ringLen: 9, leakShift: 1, tier: 1, lastTick: 2_000, pendingB: 0, lastTickTs: HEAD_TS - 60, topicTag: 0, tickSecs: 80, driftTolQ24: 0, maxTickGapSecs: 0 },
        tier: { tier: 1, reason: 0, strikes: 0, holdUntil: 0, eMinQ24: -(1n << 23n), ratioQ24: 1n << 24n, coverageQ24: (461n << 24n) / 512n },
        scores: { kind: 0, nLabels: 5_000n, nDropped: 2, blocksDone: 78, clampHits: 0, lossPubWad: 0n, lossRefWad: 0n, lossEsnWad: 0n, lossFrzWad: 0n, windowLabels: 512, windowCovered: 461, logEQ24: Array(16).fill(0n), minLogEQ24: 0n },
        pub: [{ epoch: 9n, inFlight: 0n, sentAt: 0n, timeouts: 0, pending: 0, lastPubTick: 1_990, lastPubTs: HEAD_TS - 900, lastTtl: 900, backoffUntil: 0 }, 10n ** 18n],
        configLocked: true,
        slotState: {
          config: { chainId: 1n, emitter: FR, marketId: `0x${String(i).repeat(64)}`, publishId: ZERO32, ownAdapter: FR, accrue: true },
          active: true,
          tsa: 0n,
          tba: 0n,
          uQ24: 0n,
          x: [0n, 0n],
          flow: 0n,
          ownDu: 0,
          uHist: 0n,
          thetaQ24: [0, 0, 0, 0, 0, 0, 0],
          hedge: [0, 0, 0, 0, 0],
          mix: [32_768, 32_768, 32_768, 32_768, 32_768],
          n: 100,
          covered: 90,
          nHighU: 0,
          coveredHighU: 0,
        },
        predictNow: [w(ens[i]), w(lanes[i].cp1), w(lanes[i].cp2), w(lanes[i].cp3), w(lanes[i].esn), w(lanes[i].lin), 0n],
      };
      return encodeFunctionResult({ abi: FR_ABI, functionName: functionName as never, result: result[functionName] as never });
    }
    throw new Error(`unscripted ${method}`);
  },
};

describe("readFr against a scripted node", async () => {
  const client = createClient({ transport: custom(provider) });
  const read = await readFr(chain, FR, {}, client);

  it("reads the gate, its coverage with N and the e-process from tierView", () => {
    expect(read).toMatchObject({ tier: 1, reason: 0, windowLabels: 512, windowCovered: 461, locked: true, H: 8, nDropped: 2 });
    expect(read.eMinQ24).toBe(-(1n << 23n));
    expect(read.lastQ90).toBe(10n ** 18n);
    expect(read.partial).toEqual([]);
  });

  it("shows each market's published value min(lane, 1) and the network's signed marginal effect", () => {
    expect(read.markets.map((m) => m.name)).toEqual(["M1", "M2", "L"]);
    const [up, capped, down] = read.markets;
    for (const m of read.markets) expect(m.effect.ensMatches).toBe(true);
    expect(up.effect.bp!).toBeGreaterThan(0);
    expect(down.effect.bp!).toBeLessThan(0);
    expect(capped.ens).toMatchObject({ published: 1, capped: true });
    expect(capped.ens.raw).toBeGreaterThan(1);
    expect(capped.effect.bp).toBe(0); // both sides are cut at one, as the store receives them
  });

  it("finds the last TrainStep and the lock, never asking for a span above the range cap, and sends nothing", () => {
    expect(read.trainStep).toMatchObject({ block: TRAIN_BLOCK, tick: 49n, labels: 3, ts: HEAD_TS - 30 });
    expect(read.lock).toMatchObject({ block: LOCK_BLOCK, ts: LOCK_TS });
    expect(read.debt).toBe(0n);
    expect(read.balance).toBe(500n * 10n ** 18n);
    expect(spans.every((s) => s <= 30_000n)).toBe(true);
    expect(calls.filter((c) => /send|sign/i.test(c))).toEqual([]);
  });
});
