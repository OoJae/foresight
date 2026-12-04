// Read-only JSON-RPC from the browser: eth_call, eth_getLogs, eth_getBlockByNumber, eth_getCode, eth_getBalance and
// eth_getTransactionReceipt (src/lib/minirun.ts). Nothing is signed or sent.

import { createClient, http, numberToHex, type Address, type Client, type Hex } from "viem";
import { getBlock, getBlockNumber, getCode, getLogs } from "viem/actions";

import type { ChainInfo } from "./site-data.ts";
import type { RawLog } from "./decode.ts";

export type RpcClient = Client;

const clients = new Map<string, Client>();

/** A bare client (no bundled action set: the page imports only the actions it uses, which keeps the bundle small). */
export function clientFor(chain: ChainInfo): Client {
  if (!chain.rpc) throw new Error(`${chain.name}: no public RPC configured`);
  let c = clients.get(chain.rpc);
  if (!c) {
    c = createClient({ transport: http(chain.rpc, { retryCount: 2, retryDelay: 400, timeout: 20_000 }) });
    clients.set(chain.rpc, c);
  }
  return c;
}

/** Inclusive block spans of at most `size` blocks covering [from, to]. */
export function spans(from: bigint, to: bigint, size: number): [bigint, bigint][] {
  const out: [bigint, bigint][] = [];
  const s = BigInt(Math.max(1, size));
  for (let lo = from; lo <= to; lo += s) out.push([lo, lo + s - 1n < to ? lo + s - 1n : to]);
  return out;
}

/** Runs `jobs` with at most `limit` in flight; results keep the jobs' order. */
export async function pool<T>(jobs: (() => Promise<T>)[], limit: number, onDone?: (done: number) => void): Promise<T[]> {
  const out = new Array<T>(jobs.length);
  let next = 0;
  let done = 0;
  const worker = async () => {
    while (next < jobs.length) {
      const i = next++;
      out[i] = await jobs[i]();
      onDone?.(++done);
    }
  };
  await Promise.all(Array.from({ length: Math.min(limit, jobs.length) }, worker));
  return out;
}

/**
 * Raw logs of `address` (one or several) over [from, to], in spans the RPC accepts; a span the RPC refuses is halved
 * and retried (as ops/loops.ts does), down to 50 blocks.
 */
export async function getLogsChunked(
  client: Client,
  address: Address | Address[],
  from: bigint,
  to: bigint,
  size: number,
  onProgress?: (done: number, total: number) => void,
): Promise<RawLog[]> {
  const parts = spans(from, to, size);
  const fetchSpan = async (lo: bigint, hi: bigint): Promise<RawLog[]> => {
    try {
      const logs = await getLogs(client, { address, fromBlock: lo, toBlock: hi });
      return logs.map((l) => ({
        address: l.address,
        topics: l.topics,
        data: l.data,
        blockNumber: l.blockNumber,
        transactionHash: l.transactionHash,
      }));
    } catch (e) {
      if (hi - lo < 50n) throw e;
      const mid = lo + (hi - lo) / 2n;
      return [...(await fetchSpan(lo, mid)), ...(await fetchSpan(mid + 1n, hi))];
    }
  };
  const res = await pool(
    parts.map(([lo, hi]) => () => fetchSpan(lo, hi)),
    3,
    (d) => onProgress?.(d, parts.length),
  );
  return res.flat();
}

/** Raw logs of one event (by topic0) of one contract over [lo, hi]: the node filters, so only matching logs travel. */
export async function topicLogs(client: Client, address: Address, topic0: Hex, lo: bigint, hi: bigint): Promise<RawLog[]> {
  type RpcLog = { address: string; topics: Hex[]; data: Hex; blockNumber: Hex | null; transactionHash: Hex | null };
  const logs = (await client.request({
    method: "eth_getLogs",
    params: [{ address, topics: [topic0], fromBlock: numberToHex(lo < 0n ? 0n : lo), toBlock: numberToHex(hi) }],
  } as never)) as RpcLog[];
  return logs.map((l) => ({
    address: l.address,
    topics: l.topics,
    data: l.data,
    blockNumber: l.blockNumber === null ? null : BigInt(l.blockNumber),
    transactionHash: l.transactionHash,
  }));
}

/** The first block at which `address` has code (its creation block), by bisection over eth_getCode. */
export async function firstBlockWithCode(client: Client, address: Address): Promise<bigint> {
  let lo = 0n;
  let hi = await getBlockNumber(client);
  while (lo < hi) {
    const mid = (lo + hi) / 2n;
    const code = await getCode(client, { address, blockNumber: mid }).catch(() => undefined);
    if (code && code !== "0x") hi = mid;
    else lo = mid + 1n;
  }
  return lo;
}

/** Block timestamps (seconds), fetched once each. */
export async function blockTimes(client: Client, blocks: Iterable<bigint>): Promise<Map<bigint, number>> {
  const uniq = [...new Set(blocks)];
  const times = await pool(
    uniq.map((b) => async () => Number((await getBlock(client, { blockNumber: b })).timestamp)),
    4,
  );
  return new Map(uniq.map((b, i) => [b, times[i]]));
}

/** A short, readable reason for an RPC failure. */
export function rpcError(e: unknown): string {
  const msg = e instanceof Error ? (e as Error & { shortMessage?: string }).shortMessage ?? e.message : String(e);
  return msg.split("\n")[0].slice(0, 200);
}
