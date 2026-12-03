// Reads one Foresight reactive contract (FR-MAIN on Reactive mainnet, or the Mini's FR-LAB on Lasna) from the browser:
// its views, its debt to the system contract, its last TrainStep and its ConfigLocked. Read-only.

import { toEventSelector, type Address, type Client, type Hex } from "viem";
import { getBalance, getBlock, readContract } from "viem/actions";

import { FR_ABI, SYSTEM_ABI, SYSTEM_CONTRACT } from "./abi.ts";
import { decodeFrLog } from "./decode.ts";
import { laneDisplay, marginalEffect, type LaneDisplay, type MarginalEffect } from "./lanes.ts";
import { clientFor, rpcError, topicLogs } from "./rpc.ts";
import type { ChainInfo } from "./site-data.ts";

export const SLOT_NAMES = ["M1", "M2", "L", "slot 4"] as const;

const TOPIC = {
  trainStep: toEventSelector("TrainStep(uint64,uint8,bytes32)"),
  configLocked: toEventSelector("ConfigLocked(bytes32,bytes32,bytes32)"),
} as const;

export interface MarketRead {
  slot: number;
  name: string;
  marketId: Hex;
  /** predictNow's ENS lane: the published value is min(lane, 1). */
  ens: LaneDisplay;
  /** The tuned rule (CP1). */
  cp1: LaneDisplay;
  effect: MarginalEffect;
  /** The published predictor's own counters (cumulative). */
  n: number;
  covered: number;
}

export interface EventRef {
  block: bigint;
  ts: number;
  tx: Hex;
}

export interface FrRead {
  headBlock: bigint;
  headTs: number;
  mode: number;
  kind: number;
  H: number;
  lastTick: number;
  lastTickTs: number;
  tier: number;
  reason: number;
  strikes: number;
  holdUntil: number;
  eMinQ24: bigint;
  coverageQ24: bigint;
  windowLabels: number;
  windowCovered: number;
  nLabels: number;
  nDropped: number;
  blocksDone: number;
  /** lastQ90: the last published q90 (already min(lane, 1), WAD). */
  lastQ90: bigint;
  lastPubTs: number;
  locked: boolean;
  /** null: not locked; "not-found": locked, but the event was not found in the searched range. */
  lock: EventRef | "not-found" | null;
  trainStep: (EventRef & { tick: bigint; labels: number }) | null;
  /** Blocks searched back from the head for the last TrainStep. */
  trainLookback: number;
  balance: bigint;
  debt: bigint;
  markets: MarketRead[];
  /** Parts that could not be read (the rest is still shown). */
  partial: string[];
}

const LOCK_CACHE = "foresight:lock:";

/** The browser's storage, or undefined (tests, private windows): the lock is then searched again on the next visit. */
function storage(): Storage | undefined {
  try {
    return typeof window === "undefined" ? undefined : window.localStorage;
  } catch {
    return undefined;
  }
}

function cachedLock(chainId: number, address: string): EventRef | null {
  try {
    const raw = storage()?.getItem(`${LOCK_CACHE}${chainId}:${address.toLowerCase()}`);
    if (!raw) return null;
    const o = JSON.parse(raw) as { block: string; ts: number; tx: Hex };
    return { block: BigInt(o.block), ts: o.ts, tx: o.tx };
  } catch {
    return null;
  }
}

function storeLock(chainId: number, address: string, ref: EventRef): void {
  try {
    storage()?.setItem(
      `${LOCK_CACHE}${chainId}:${address.toLowerCase()}`,
      JSON.stringify({ block: ref.block.toString(), ts: ref.ts, tx: ref.tx }),
    );
  } catch {
    /* storage unavailable: the next visit searches again */
  }
}

/**
 * The ConfigLocked event: at `lockBlock` when known, else searched forward from `deployBlock`, else backward from the
 * head in spans of the RPC's range cap (at most `maxSpans`).
 */
export async function findLock(
  client: Client,
  chain: ChainInfo,
  address: Address,
  head: bigint,
  hints: { lockBlock?: number | null; deployBlock?: number | null; maxSpans?: number } = {},
): Promise<EventRef | "not-found"> {
  const cached = cachedLock(chain.id, address);
  if (cached) return cached;
  const range = BigInt(chain.logRange);
  const query = (lo: bigint, hi: bigint) => topicLogs(client, address, TOPIC.configLocked, lo, hi);
  const found = async (logs: Awaited<ReturnType<typeof query>>): Promise<EventRef | null> => {
    const l = logs[logs.length - 1];
    if (!l || l.blockNumber === null || l.transactionHash === null) return null;
    const b = await getBlock(client, { blockNumber: l.blockNumber });
    const ref = { block: l.blockNumber, ts: Number(b.timestamp), tx: l.transactionHash };
    storeLock(chain.id, address, ref);
    return ref;
  };
  if (hints.lockBlock) {
    const r = await found(await query(BigInt(hints.lockBlock), BigInt(hints.lockBlock)));
    if (r) return r;
  }
  const max = hints.maxSpans ?? 40;
  if (hints.deployBlock) {
    for (let i = 0, lo = BigInt(hints.deployBlock); i < max && lo <= head; i++, lo += range) {
      const hi = lo + range - 1n < head ? lo + range - 1n : head;
      const r = await found(await query(lo, hi));
      if (r) return r;
    }
    return "not-found";
  }
  for (let i = 0, hi = head; i < max && hi >= 0n; i++, hi -= range) {
    const r = await found(await query(hi - range + 1n, hi));
    if (r) return r;
    if (hi < range) break;
  }
  return "not-found";
}

/** Everything the FR panel shows, in one pass. Throws only if the contract cannot be read at all. */
export async function readFr(
  chain: ChainInfo,
  address: Address,
  hints: { lockBlock?: number | null; deployBlock?: number | null } = {},
  client: Client = clientFor(chain),
): Promise<FrRead> {
  const call = <T,>(functionName: string, args: unknown[] = []) =>
    readContract(client, { address, abi: FR_ABI, functionName: functionName as never, args: args as never }) as Promise<T>;

  const head = await getBlock(client);
  type Core = { mode: number; kind: number; activeMask: number; H: number; lastTick: number; lastTickTs: number };
  type Tier = { tier: number; reason: number; strikes: number; holdUntil: number; eMinQ24: bigint; coverageQ24: bigint };
  type Scores = { nLabels: bigint; nDropped: number; blocksDone: number; windowLabels: number; windowCovered: number };
  const [core, tier, scores, pubRes, locked] = await Promise.all([
    call<Core>("core"),
    call<Tier>("tier"),
    call<Scores>("scores"),
    call<[{ lastPubTs: number }, bigint]>("pub"),
    call<boolean>("configLocked"),
  ]);
  const partial: string[] = [];
  const [balance, debt] = await Promise.all([
    getBalance(client, { address }).catch((e) => {
      partial.push(`balance: ${rpcError(e)}`);
      return -1n;
    }),
    readContract(client, { address: SYSTEM_CONTRACT, abi: SYSTEM_ABI, functionName: "debt", args: [address] }).catch(
      (e) => {
        partial.push(`debt: ${rpcError(e)}`);
        return -1n;
      },
    ),
  ]);

  const markets: MarketRead[] = [];
  for (let i = 0; i < 4; i++) {
    if (((core.activeMask >> i) & 1) === 0) continue;
    try {
      type Slot = { config: { marketId: Hex }; thetaQ24: readonly number[]; mix: readonly number[]; n: number; covered: number };
      const [slot, p] = await Promise.all([
        call<Slot>("slotState", [i]),
        call<readonly [bigint, bigint, bigint, bigint, bigint, bigint, bigint]>("predictNow", [i]),
      ]);
      const predict = { ens: p[0], cp1: p[1], cp2: p[2], cp3: p[3], esn: p[4], lin: p[5] };
      markets.push({
        slot: i,
        name: SLOT_NAMES[i],
        marketId: slot.config.marketId,
        ens: laneDisplay(predict.ens),
        cp1: laneDisplay(predict.cp1),
        effect: marginalEffect(predict, slot.mix, slot.thetaQ24[6]),
        n: Number(slot.n),
        covered: Number(slot.covered),
      });
    } catch (e) {
      partial.push(`market ${SLOT_NAMES[i]}: ${rpcError(e)}`);
    }
  }

  const range = BigInt(chain.logRange);
  const from = head.number >= range ? head.number - range + 1n : 0n;
  let trainStep: FrRead["trainStep"] = null;
  try {
    const logs = await topicLogs(client, address, TOPIC.trainStep, from, head.number);
    const last = logs[logs.length - 1];
    if (last && last.blockNumber !== null && last.transactionHash !== null) {
      const ev = decodeFrLog(last);
      const b = await getBlock(client, { blockNumber: last.blockNumber });
      if (ev?.kind === "TrainStep") {
        trainStep = { block: last.blockNumber, ts: Number(b.timestamp), tx: last.transactionHash, tick: ev.tick, labels: ev.labels };
      }
    }
  } catch (e) {
    partial.push(`TrainStep: ${rpcError(e)}`);
  }

  let lock: FrRead["lock"] = null;
  if (locked) {
    try {
      lock = await findLock(client, chain, address, head.number, hints);
    } catch (e) {
      partial.push(`ConfigLocked: ${rpcError(e)}`);
      lock = "not-found";
    }
  }

  return {
    headBlock: head.number,
    headTs: Number(head.timestamp),
    mode: Number(core.mode),
    kind: Number(core.kind),
    H: Number(core.H),
    lastTick: Number(core.lastTick),
    lastTickTs: Number(core.lastTickTs),
    tier: Number(tier.tier),
    reason: Number(tier.reason),
    strikes: Number(tier.strikes),
    holdUntil: Number(tier.holdUntil),
    eMinQ24: BigInt(tier.eMinQ24),
    coverageQ24: BigInt(tier.coverageQ24),
    windowLabels: Number(scores.windowLabels),
    windowCovered: Number(scores.windowCovered),
    nLabels: Number(scores.nLabels),
    nDropped: Number(scores.nDropped),
    blocksDone: Number(scores.blocksDone),
    lastQ90: pubRes[1],
    lastPubTs: Number(pubRes[0].lastPubTs),
    locked,
    lock,
    trainStep,
    trainLookback: Number(head.number - from + 1n),
    balance,
    debt,
    markets,
    partial,
  };
}
