// S0.2 live: the nested-poke loop table, read from the browser exactly as `npx tsx ops/loops.ts` reads it (the same
// six events, the same join), over Base Sepolia and Lasna. Read-only.

import type { Address } from "viem";
import { getBlockNumber } from "viem/actions";

import { collectLegs, decodeS02Log, joinLoops, type Loop } from "./decode.ts";
import { blockTimes, clientFor, firstBlockWithCode, getLogsChunked } from "./rpc.ts";
import type { ChainInfo, S02Snapshot, SpikeS02 } from "./site-data.ts";

export interface S02Read {
  loops: Loop[];
  rrDeployBlock: bigint;
  baseFrom: bigint;
  baseHead: bigint;
  lasnaHead: bigint;
}

export type Progress = (stage: string, done: number, total: number) => void;

/**
 * Where the search starts: the spike RR's deployment block on Lasna (its request ids carry it) and the first ping's
 * Base block. Both come from the committed snapshot when there is one; otherwise they are found by bisection over
 * eth_getCode, as ops/loops.ts does.
 */
export async function startBlocks(
  spike: SpikeS02,
  snapshot: S02Snapshot | null,
  chains: { base: ChainInfo; lasna: ChainInfo },
): Promise<{ rrDeployBlock: bigint; baseFrom: bigint }> {
  const fromSnap = snapshot && /^\d+$/.test(snapshot.rrDeployBlock) ? BigInt(snapshot.rrDeployBlock) : null;
  const pingBlocks = (snapshot?.loops ?? []).map((l) => l.ping?.block).filter((b): b is string => !!b && /^\d+$/.test(b));
  const firstPing = pingBlocks.length ? pingBlocks.map(BigInt).reduce((a, b) => (a < b ? a : b)) : null;
  const [rrDeployBlock, baseFrom] = await Promise.all([
    fromSnap ?? firstBlockWithCode(clientFor(chains.lasna), spike.rr as Address),
    firstPing ?? firstBlockWithCode(clientFor(chains.base), spike.ping as Address),
  ]);
  return { rrDeployBlock, baseFrom };
}

export async function readS02(
  spike: SpikeS02,
  snapshot: S02Snapshot | null,
  chains: { base: ChainInfo; lasna: ChainInfo },
  onProgress?: Progress,
): Promise<S02Read> {
  const base = clientFor(chains.base);
  const lasna = clientFor(chains.lasna);
  onProgress?.("finding the start blocks", 0, 1);
  const { rrDeployBlock, baseFrom } = await startBlocks(spike, snapshot, chains);
  const [baseHead, lasnaHead] = await Promise.all([getBlockNumber(base), getBlockNumber(lasna)]);
  const roles = { ping: spike.ping, poker: spike.poker, rr: spike.rr, allocator: spike.allocator };

  const lasnaLogs = await getLogsChunked(
    lasna,
    [spike.poker as Address, spike.rr as Address],
    rrDeployBlock,
    lasnaHead,
    chains.lasna.logRange,
    (d, t) => onProgress?.("reading Lasna", d, t),
  );
  const baseLogs = await getLogsChunked(
    base,
    [spike.ping as Address, spike.allocator as Address],
    baseFrom,
    baseHead,
    chains.base.logRange,
    (d, t) => onProgress?.("reading Base Sepolia", d, t),
  );
  const legs = collectLegs([...lasnaLogs, ...baseLogs].map((l) => decodeS02Log(l, roles)));
  const loops = joinLoops(legs, rrDeployBlock);

  // Ping -> callback time from Base block timestamps (both legs on Base, so one clock), as ops/loops.ts measures it.
  const need: bigint[] = [];
  for (const l of loops) if (l.ping && l.processed) need.push(l.ping.block, l.processed.block);
  onProgress?.("reading block times", 0, 1);
  const ts = await blockTimes(base, need);
  for (const l of loops) {
    if (l.ping && l.processed) l.baseSeconds = ts.get(l.processed.block)! - ts.get(l.ping.block)!;
  }
  return { loops, rrDeployBlock, baseFrom, baseHead, lasnaHead };
}
