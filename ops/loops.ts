// Read-only loop table for spike S0.2 (the nested poke; docs/operations.md section 8). For every ping it follows one
// loop across both chains and prints a row with the transaction hash of each leg:
//
//   Base Sepolia  SpikePing.ping()             Ping(n)
//   Lasna         SpikePoker.react()           Poked(n)  +  the team RR's RebalanceRequested(requestId), same tx
//   Base Sepolia  ReactiveAllocator callback   RebalanceProcessed(vault, requestId, status, moved, reason)
//   Lasna         team RR react()              AckReceived(chainId, vault, requestId, status)
//
// Pass (S0.2): every ping's loop closes with an allocator status Executed, NoOp or Cooldown for a request id of the
// spike RR (base = its deployment block << 24). The allocator only accepts callbacks whose rvmId is its reactive
// sender, so an accepted request proves rvmId = RR, not SpikePoker. Latency is measured on Base alone (ping block to
// RebalanceProcessed block), because block timestamps of two chains are not comparable at second resolution.
//
// Every value is eth_getLogs, eth_getBlockByNumber or eth_call; nothing is signed or sent. Logs are read in spans the
// endpoints accept (LOG_RANGE: Lasna refuses more than 30,000 blocks per eth_getLogs, Base Sepolia's publicnode more
// than 50,000); a span refused anyway is halved and retried.
//
// Usage:
//   npx tsx ops/loops.ts [--base https://base-sepolia-rpc.publicnode.com] [--lasna https://lasna-rpc.rnk.dev]
//                        [--spike reports/deployments/spike-s02.json] [--mini reports/deployments/mini-base.json]
//                        [--json reports/s02-loops.json] [--lasna-range 30000] [--base-range 50000]

import { readFileSync, writeFileSync } from "node:fs";
import { createPublicClient, http, parseAbiItem, type Address, type Hex, type PublicClient } from "viem";

import { isMain } from "../tape/tapelib.ts";

export const STATUS = ["Executed", "NoOp", "Cooldown", "Paused", "UnknownVault", "Failed"] as const;
export const PASSING = new Set<string>(["Executed", "NoOp", "Cooldown"]);
/** SpikePoker's own gate (spec 5.4): it pokes only when RR's state machine is idle. A skip is not a delivery failure. */
export const SKIP_REASON: Record<number, string> = {
  2: "RR read failed",
  3: "RR paused",
  4: "request in flight",
  5: "RR has failures",
  6: "RR has attempts",
  7: "min gap not passed",
  8: "poke reverted",
};

export const EV = {
  ping: parseAbiItem("event Ping(uint256 indexed n)"),
  poked: parseAbiItem("event Poked(uint256 indexed n)"),
  skipped: parseAbiItem("event Skipped(uint256 indexed n, uint8 reason)"),
  requested: parseAbiItem("event RebalanceRequested(uint256 indexed chainId, address indexed vault, uint64 indexed requestId)"),
  ack: parseAbiItem("event AckReceived(uint256 indexed chainId, address indexed vault, uint64 indexed requestId, uint8 status)"),
  processed: parseAbiItem(
    "event RebalanceProcessed(address indexed vault, uint64 indexed requestId, uint8 status, uint256 moved, bytes reason)",
  ),
};

export interface Leg {
  tx: Hex;
  block: bigint;
}
export interface PingLeg extends Leg {
  n: bigint;
}
export interface PokeLeg extends Leg {
  n: bigint;
}
export interface SkipLeg extends Leg {
  n: bigint;
  reason: number;
}
export interface RequestLeg extends Leg {
  requestId: bigint;
}
export interface ProcessedLeg extends Leg {
  requestId: bigint;
  status: number;
  moved: bigint;
}
export interface AckLeg extends Leg {
  requestId: bigint;
  status: number;
}

export interface Loop {
  n: bigint;
  ping?: PingLeg;
  poke?: PokeLeg;
  skip?: SkipLeg;
  requestId?: bigint;
  processed?: ProcessedLeg;
  ack?: AckLeg;
  /** Base blocks from the ping to RebalanceProcessed. */
  baseBlocks?: bigint;
  /** Seconds from the ping's Base block to RebalanceProcessed's, from block timestamps (Base Sepolia blocks are
   * 200 ms, so never infer time from block counts). Filled by `main` once timestamps are fetched. */
  baseSeconds?: number;
  /** The allocator's status name, or why the loop did not close. */
  outcome: string;
  pass: boolean;
}

/**
 * Joins the legs into one loop per ping. The poke and the RR's request are matched by Lasna transaction hash (the RR
 * sends inside SpikePoker's `react()`); the Base callback and the Lasna ack by request id. Request ids whose high bits
 * are not `rrBase` (another RR's) are ignored.
 */
export function joinLoops(legs: Legs, rrDeployBlock: bigint): Loop[] {
  const rrBase = rrDeployBlock << 24n;
  const ours = (id: bigint) => id >> 24n === rrDeployBlock && id > rrBase;
  const requestByTx = new Map(legs.requests.filter((r) => ours(r.requestId)).map((r) => [r.tx.toLowerCase(), r]));
  const processedById = new Map(legs.processed.filter((p) => ours(p.requestId)).map((p) => [p.requestId, p]));
  const ackById = new Map(legs.acks.filter((a) => ours(a.requestId)).map((a) => [a.requestId, a]));
  const pokeByN = new Map(legs.pokes.map((p) => [p.n, p]));
  const skipByN = new Map(legs.skips.map((s) => [s.n, s]));

  return [...legs.pings]
    .sort((a, b) => (a.n < b.n ? -1 : a.n > b.n ? 1 : 0))
    .map((ping): Loop => {
      const loop: Loop = { n: ping.n, ping, outcome: "no reaction yet", pass: false };
      const skip = skipByN.get(ping.n);
      if (skip) {
        loop.skip = skip;
        loop.outcome = `skipped: ${SKIP_REASON[skip.reason] ?? `reason ${skip.reason}`}`;
        return loop;
      }
      const poke = pokeByN.get(ping.n);
      if (!poke) return loop;
      loop.poke = poke;
      const req = requestByTx.get(poke.tx.toLowerCase());
      if (!req) {
        loop.outcome = "poked, no RR request in the same tx";
        return loop;
      }
      loop.requestId = req.requestId;
      const done = processedById.get(req.requestId);
      if (!done) {
        loop.outcome = "requested, callback not seen on Base yet";
        return loop;
      }
      loop.processed = done;
      loop.baseBlocks = done.block - ping.block;
      const name = STATUS[done.status] ?? `status ${done.status}`;
      loop.ack = ackById.get(req.requestId);
      loop.outcome = loop.ack ? name : `${name} (ack not seen on Lasna yet)`;
      loop.pass = PASSING.has(name) && loop.ack !== undefined && loop.ack.status === done.status;
      return loop;
    });
}

const short = (h?: string) => (h ? `${h.slice(0, 10)}…` : "—");

export function toMarkdown(loops: Loop[]): string {
  const head =
    "| n | Ping (Base) | Poke + request (Lasna) | Request id | Allocator (Base) | Status | Ack (Lasna) | Ping → callback |\n" +
    "|---|---|---|---|---|---|---|---|\n";
  const rows = loops.map((l) =>
    [
      l.n.toString(),
      short(l.ping?.tx),
      short(l.poke?.tx ?? l.skip?.tx),
      l.requestId !== undefined ? `0x${l.requestId.toString(16)}` : "—",
      short(l.processed?.tx),
      l.outcome,
      short(l.ack?.tx),
      l.baseBlocks !== undefined
        ? `${l.baseBlocks} blocks` + (l.baseSeconds !== undefined ? `, ${l.baseSeconds} s` : "")
        : "—",
    ].join(" | "),
  );
  const t = tally(loops);
  return (
    `${head}${rows.map((r) => `| ${r} |`).join("\n")}\n\n` +
    `${t.passed} of ${t.poked} poked loops closed with a passing status (Executed, NoOp or Cooldown, ack seen); ` +
    `${t.skipped} ping${t.skipped === 1 ? "" : "s"} skipped by SpikePoker's own gate; ${t.open} still open; ` +
    `${t.failed} failed. ${s02Verdict(t)}\n`
  );
}

/** S0.2's pass mark (build plan section 4 O1): 10 poked loops closed with a passing status, none failed. */
export const PASS_MARK = 10;

/** The S0.2 verdict line: passed once PASS_MARK poked loops passed with none failed or open. */
export function s02Verdict(t: ReturnType<typeof tally>): string {
  if (t.failed > 0) return `S0.2: ${t.failed} loop(s) failed.`;
  if (t.passed >= PASS_MARK && t.open === 0) return `S0.2: pass (${t.passed} passing, ${PASS_MARK} needed).`;
  return `S0.2: not yet (${t.passed} passing, ${PASS_MARK} needed${t.open > 0 ? `; ${t.open} still open` : ""}).`;
}

export function tally(loops: Loop[]) {
  const skipped = loops.filter((l) => l.skip).length;
  const poked = loops.filter((l) => l.poke).length;
  const passed = loops.filter((l) => l.pass).length;
  const failed = loops.filter((l) => l.processed && l.ack && !l.pass).length;
  return { pings: loops.length, skipped, poked, passed, failed, open: poked - passed - failed };
}

/**
 * The most blocks one eth_getLogs may span (inclusive) on the default endpoints. Lasna refuses a larger range with
 * -32012 "getLogs request exceeded max allowed range" (`requestRange` = toBlock - fromBlock + 1, `maxAllowedRange`
 * 30000); Base Sepolia's publicnode with -32701 "exceed maximum block range: 50000". `--lasna-range` and
 * `--base-range` override them for other endpoints.
 */
export const LOG_RANGE = { lasna: 30_000n, base: 50_000n } as const;

/** Inclusive block spans of at most `size` blocks covering [from, to], oldest first (none when to < from). */
export function spans(from: bigint, to: bigint, size: bigint): [bigint, bigint][] {
  if (size < 1n) throw new Error(`a log span must be at least one block (got ${size})`);
  const out: [bigint, bigint][] = [];
  for (let lo = from; lo <= to; lo += size) out.push([lo, lo + size - 1n < to ? lo + size - 1n : to]);
  return out;
}

/**
 * eth_getLogs over [from, to] in spans of at most `size` blocks, oldest first, results in block order. A span the RPC
 * refuses anyway (a stricter endpoint, a response too large) is halved and retried, down to `minSpan` blocks; below
 * that the error is thrown. ops/health.ts uses it too.
 */
export async function logsChunked<T>(
  fetch: (from: bigint, to: bigint) => Promise<T[]>,
  from: bigint,
  to: bigint,
  size: bigint,
  minSpan = 50n,
): Promise<T[]> {
  const one = async (lo: bigint, hi: bigint): Promise<T[]> => {
    try {
      return await fetch(lo, hi);
    } catch (e) {
      if (hi - lo + 1n <= minSpan) throw e;
      const mid = lo + (hi - lo) / 2n;
      return [...(await one(lo, mid)), ...(await one(mid + 1n, hi))];
    }
  };
  const out: T[] = [];
  for (const [lo, hi] of spans(from, to, size)) out.push(...(await one(lo, hi)));
  return out;
}

export interface Spike {
  ping: Address;
  poker: Address;
  rr: Address;
}

/** The legs `joinLoops` takes. */
export interface Legs {
  pings: PingLeg[];
  pokes: PokeLeg[];
  skips: SkipLeg[];
  requests: RequestLeg[];
  processed: ProcessedLeg[];
  acks: AckLeg[];
}

/**
 * Every leg's logs: on Base the pings and the allocator's callbacks over [baseFrom, baseTo], on Lasna the pokes, skips,
 * the RR's requests and acks over [lasnaFrom, lasnaTo], each in spans of at most `range` blocks per chain.
 */
export async function fetchLegs(q: {
  base: PublicClient;
  lasna: PublicClient;
  spike: Spike;
  allocator: Address;
  baseFrom: bigint;
  baseTo: bigint;
  lasnaFrom: bigint;
  lasnaTo: bigint;
  range?: { base: bigint; lasna: bigint };
}): Promise<Legs> {
  const { base, lasna, spike, allocator } = q;
  const range = q.range ?? LOG_RANGE;
  const onBase = <T>(fetch: (f: bigint, t: bigint) => Promise<T[]>) => logsChunked(fetch, q.baseFrom, q.baseTo, range.base);
  const onLasna = <T>(fetch: (f: bigint, t: bigint) => Promise<T[]>) =>
    logsChunked(fetch, q.lasnaFrom, q.lasnaTo, range.lasna);
  const [pings, processed, pokes, skips, requests, acks] = await Promise.all([
    onBase((f, t) => base.getLogs({ address: spike.ping, event: EV.ping, fromBlock: f, toBlock: t })),
    onBase((f, t) => base.getLogs({ address: allocator, event: EV.processed, fromBlock: f, toBlock: t })),
    onLasna((f, t) => lasna.getLogs({ address: spike.poker, event: EV.poked, fromBlock: f, toBlock: t })),
    onLasna((f, t) => lasna.getLogs({ address: spike.poker, event: EV.skipped, fromBlock: f, toBlock: t })),
    onLasna((f, t) => lasna.getLogs({ address: spike.rr, event: EV.requested, fromBlock: f, toBlock: t })),
    onLasna((f, t) => lasna.getLogs({ address: spike.rr, event: EV.ack, fromBlock: f, toBlock: t })),
  ]);
  return {
    pings: pings.map((l) => ({ tx: l.transactionHash!, block: l.blockNumber!, n: l.args.n! })),
    pokes: pokes.map((l) => ({ tx: l.transactionHash!, block: l.blockNumber!, n: l.args.n! })),
    skips: skips.map((l) => ({ tx: l.transactionHash!, block: l.blockNumber!, n: l.args.n!, reason: Number(l.args.reason) })),
    requests: requests.map((l) => ({ tx: l.transactionHash!, block: l.blockNumber!, requestId: l.args.requestId! })),
    processed: processed.map((l) => ({
      tx: l.transactionHash!,
      block: l.blockNumber!,
      requestId: l.args.requestId!,
      status: Number(l.args.status),
      moved: l.args.moved!,
    })),
    acks: acks.map((l) => ({ tx: l.transactionHash!, block: l.blockNumber!, requestId: l.args.requestId!, status: Number(l.args.status) })),
  };
}

async function main() {
  const arg = (name: string, fallback?: string) => {
    const i = process.argv.indexOf(`--${name}`);
    return i >= 0 ? process.argv[i + 1] : fallback;
  };
  const base = createPublicClient({ transport: http(arg("base", "https://base-sepolia-rpc.publicnode.com")) });
  const lasna = createPublicClient({ transport: http(arg("lasna", "https://lasna-rpc.rnk.dev")) });
  const spike = JSON.parse(readFileSync(arg("spike", "reports/deployments/spike-s02.json")!, "utf8")) as Record<
    string,
    Address
  >;
  const mini = JSON.parse(readFileSync(arg("mini", "reports/deployments/mini-base.json")!, "utf8")) as {
    allocB: Address;
    vaults: Address[];
  };
  const allocator = (arg("allocator") as Address | undefined) ?? mini.allocB;

  // The spike's RR request ids carry its deployment block; the ping's deployment block bounds the Base search.
  const rrCreate = await lasna.getTransactionReceipt({
    hash: (await findCreationTx(lasna, spike.rr)) as Hex,
  });
  const rrDeployBlock = rrCreate.blockNumber;
  const pingFrom = BigInt(arg("base-from") ?? "0") || (await firstBlockWithCode(base, spike.ping));
  const baseHead = await base.getBlockNumber();
  const lasnaHead = await lasna.getBlockNumber();

  const range = {
    lasna: BigInt(arg("lasna-range") ?? LOG_RANGE.lasna.toString()),
    base: BigInt(arg("base-range") ?? LOG_RANGE.base.toString()),
  };
  const legs = await fetchLegs({
    base: base as PublicClient,
    lasna: lasna as PublicClient,
    spike: { ping: spike.ping, poker: spike.poker, rr: spike.rr },
    allocator,
    baseFrom: pingFrom,
    baseTo: baseHead,
    lasnaFrom: rrDeployBlock,
    lasnaTo: lasnaHead,
    range,
  });
  const loops = joinLoops(legs, rrDeployBlock);

  // Ping -> callback time from Base block timestamps (both legs on Base, so one clock).
  const ts = new Map<bigint, bigint>();
  const need = new Set<bigint>();
  for (const l of loops) if (l.ping && l.processed) need.add(l.ping.block).add(l.processed.block);
  await Promise.all(
    [...need].map(async (b) => ts.set(b, (await base.getBlock({ blockNumber: b })).timestamp)),
  );
  for (const l of loops) {
    if (l.ping && l.processed) l.baseSeconds = Number(ts.get(l.processed.block)! - ts.get(l.ping.block)!);
  }

  process.stdout.write(
    `S0.2 loops: allocator ${allocator}, spike RR ${spike.rr} (deployed in Lasna block ${rrDeployBlock}), ` +
      `SpikePoker ${spike.poker}, SpikePing ${spike.ping}\n\n${toMarkdown(loops)}`,
  );
  const jsonPath = arg("json");
  if (jsonPath) {
    writeFileSync(
      jsonPath,
      JSON.stringify(
        {
          allocator,
          spike,
          rrDeployBlock,
          baseHead,
          lasnaHead,
          tally: tally(loops),
          passMark: PASS_MARK,
          verdict: s02Verdict(tally(loops)),
          loops,
        },
        (_k, v) => (typeof v === "bigint" ? v.toString() : v),
        2,
      ),
    );
  }
  // Exit 1 if any loop closed with a non-passing status, or if nothing was poked.
  const t = tally(loops);
  if (t.poked === 0 || t.failed > 0) process.exitCode = 1;
}

/** The contract's creation transaction, found by bisecting `eth_getCode` over blocks and scanning that block. */
async function findCreationTx(client: PublicClient, address: Address): Promise<Hex> {
  const block = await firstBlockWithCode(client, address);
  const b = await client.getBlock({ blockNumber: block, includeTransactions: true });
  for (const tx of b.transactions) {
    if (typeof tx === "string") continue;
    const r = await client.getTransactionReceipt({ hash: tx.hash });
    if (r.contractAddress?.toLowerCase() === address.toLowerCase()) return tx.hash;
  }
  throw new Error(`creation tx of ${address} not found in block ${block}`);
}

async function firstBlockWithCode(client: PublicClient, address: Address): Promise<bigint> {
  let lo = 0n;
  let hi = await client.getBlockNumber();
  while (lo < hi) {
    const mid = (lo + hi) / 2n;
    const code = await client.getCode({ address, blockNumber: mid }).catch(() => undefined);
    if (code && code !== "0x") hi = mid;
    else lo = mid + 1n;
  }
  return lo;
}

if (isMain(import.meta.url)) {
  main().catch((e) => {
    console.error(e);
    process.exit(2);
  });
}
