// The Mini's on-chain clock and delivery record (O4, 2026-12-03; DEMO, no claims), read-only, for the clock-replay
// reproduction (test/integration/MiniOnchainReplay.t.sol, `make mini-replay`).
//
// On Lasna every reaction is a transaction from the network to the system contract 0x8888...8888 calling
// `trigger(reactive, LogRecord)`: its input carries the exact LogRecord the reactive contract saw (origin chain,
// emitter, topics, data, origin block number, opCode, block hash, transaction hash, log index), and its block gives the
// reaction's block.number and block.timestamp. Silent reactions (a Morpho log that only moves FR-LAB's mirror) emit
// nothing, so they are found by scanning every Lasna block after FR-LAB's lockConfig, not from FR-LAB's logs.
//
// Reads (bounded ranges; Lasna <= 30,000 blocks per eth_getLogs, Base Sepolia <= 50,000):
// - Lasna: every block in (lockBlock, head]: each trigger to FR-LAB, RR-A or RR-B, its receipt (status, logs);
//   FR-LAB's own logs in the same range (the trace, recomputed with the rule of MiniRehearsal.t.sol:983-989);
//   FR-LAB's views (weightsHash, core) at the head.
// - Base Sepolia: the logs of the TapeDriver, the store, both allocators, both vaults and the probe over the Base
//   blocks the deliveries name, with each block's timestamp (callback executions, driver calls).
//
// Writes, under --out (default reports/mini-replay/):
//   clock.json   every reaction of FR-LAB, RR-A and RR-B in Lasna order (block, timestamp, tx index, the LogRecord with
//                its data hash, the origin block's timestamp) and the run's summary (counts, trace hash, views)
//   clock.hex    abi.encode of FR-LAB's and the RRs' deliveries for the Foundry replay (see `encodeForFoundry`)
//   onchain-trace.jsonl   FR-LAB's logs after the lock (ConfigLocked excluded), with the Lasna block, tx and timestamp
// Raw RPC answers are cached in --cache (default: none) so a rerun does not refetch.
//
// FR-LAB's dedup cursor and `cross` bit (ForesightReactive._admit) are recomputed over its Base-origin deliveries in
// Lasna order (frLabAdmit in clock.json): records it would drop (none expected), and every Morpho log it saw with
// `cross` set, each checked against the window's tape (--tape, `make mini`'s prepared window) for whether the earlier
// log of another market in the same Base transaction came from the same mainnet transaction.
//
// Usage: npx tsx script/reproduce/mini_onchain_clock.ts [--out reports/mini-replay/] [--cache <dir>] [--to <lasnaBlock>]
//                                                       [--tape reports/tmp/mini-kelpdao]

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import {
  decodeAbiParameters,
  decodeFunctionData,
  encodeAbiParameters,
  keccak256,
  toHex,
  type Hex,
} from "viem";

const LASNA_RPC = "https://lasna-rpc.rnk.dev";
const BASE_RPC = "https://base-sepolia-rpc.publicnode.com";
const SYSTEM = "0x8888888888888888888888888888888888888888";
const LOCK_BLOCK = 9_870_744; // FR-LAB lockConfig (ConfigLocked), reports/deployments/mini-lasna.json

const TRIGGER_ABI = [
  {
    type: "function",
    name: "trigger",
    stateMutability: "nonpayable",
    inputs: [
      { name: "contract_", type: "address" },
      {
        name: "log_",
        type: "tuple",
        components: [
          { name: "chainId", type: "uint256" },
          { name: "contractAddress", type: "address" },
          { name: "topic0", type: "uint256" },
          { name: "topic1", type: "uint256" },
          { name: "topic2", type: "uint256" },
          { name: "topic3", type: "uint256" },
          { name: "data", type: "bytes" },
          { name: "blockNumber", type: "uint256" },
          { name: "opCode", type: "uint256" },
          { name: "blockHash", type: "uint256" },
          { name: "txHash", type: "uint256" },
          { name: "logIndex", type: "uint256" },
        ],
      },
    ],
    outputs: [],
  },
] as const;

const ev = (sig: string) => keccak256(toHex(sig));
export const TOPICS = {
  ackReceived: ev("AckReceived(uint64,uint8,uint64,uint64)"),
  configLocked: ev("ConfigLocked(bytes32,bytes32,bytes32)"),
  committed: ev("Committed(uint64,uint256[])"),
  // FRStorage.sol's constants (FR.TICK_CONTINUE_V12, FR.TAPE_TICK, FR.FORECAST_ACK, FR.REBALANCE_PROCESSED).
  tickContinue: "0x2bdc423aeed6d55a8f12a627db5bfa1137312ef81a22ac54c46e9c421d474f78",
  tapeTick: "0xa0760130e9c4d07d21bd5a4f2ffa502da29354a73755c68d0bfb746d64e59eab",
  forecastAck: "0x851ff6b28768713261ceeaa4ec99abd41eb1988dba525563e7d70d8530011b07",
  rebalanceProcessed: "0xee0cdc0224e2552ddce10a6ae9c2ddaeb2f930a1a53410bcc7592be71bd79396",
};

/* ------------------------------------------------------------------------------------------------ RPC helpers */

async function post(url: string, body: unknown, tries = 6): Promise<any> {
  for (let i = 0; ; ++i) {
    try {
      const r = await fetch(url, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(body),
        signal: AbortSignal.timeout(90_000),
      });
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      return await r.json();
    } catch (e) {
      if (i + 1 >= tries) throw e;
      await new Promise((res) => setTimeout(res, 1500 * (i + 1)));
    }
  }
}

async function rpc(url: string, method: string, params: unknown[]): Promise<any> {
  const j = await post(url, { jsonrpc: "2.0", id: 1, method, params });
  if (j.error) throw new Error(`${method}: ${JSON.stringify(j.error)}`);
  return j.result;
}

/** A batch of calls; each answer in request order. Retries the whole batch if any element failed. */
async function batch(url: string, calls: [string, unknown[]][], tries = 6): Promise<any[]> {
  for (let i = 0; ; ++i) {
    const j = await post(
      url,
      calls.map(([method, params], id) => ({ jsonrpc: "2.0", id, method, params })),
    );
    const arr: any[] = Array.isArray(j) ? j : [j];
    const byId = new Map(arr.map((x) => [x.id, x]));
    const bad = calls.some((_, id) => !byId.has(id) || byId.get(id).error || byId.get(id).result === undefined);
    if (!bad) return calls.map((_, id) => byId.get(id).result);
    if (i + 1 >= tries) throw new Error(`batch failed: ${JSON.stringify(arr.find((x) => x.error)?.error ?? "missing")}`);
    await new Promise((res) => setTimeout(res, 2000 * (i + 1)));
  }
}

async function pool<T, R>(items: T[], n: number, f: (x: T) => Promise<R>): Promise<R[]> {
  const out: R[] = new Array(items.length);
  let k = 0;
  await Promise.all(
    Array.from({ length: n }, async () => {
      while (k < items.length) {
        const i = k++;
        out[i] = await f(items[i]);
      }
    }),
  );
  return out;
}

function cached<T>(cache: string | undefined, name: string, f: () => Promise<T>): Promise<T> {
  if (cache) {
    const p = join(cache, name);
    if (existsSync(p)) return Promise.resolve(JSON.parse(readFileSync(p, "utf8")));
    return f().then((v) => {
      writeFileSync(p, JSON.stringify(v));
      return v;
    });
  }
  return f();
}

const hexN = (x: number | bigint) => "0x" + x.toString(16);
const num = (h: string) => Number(BigInt(h));

/* ------------------------------------------------------------------------------------------------ main */

interface Args {
  out: string;
  cache?: string;
  to?: number;
  repo: string;
  tape: string;
}

function parseArgs(argv: string[]): Args {
  const a: Args = { out: "reports/mini-replay/", repo: ".", tape: "reports/tmp/mini-kelpdao" };
  for (let i = 0; i < argv.length; ++i) {
    const k = argv[i];
    if (k === "--out") a.out = argv[++i];
    else if (k === "--cache") a.cache = argv[++i];
    else if (k === "--to") a.to = Number(argv[++i]);
    else if (k === "--repo") a.repo = argv[++i];
    else if (k === "--tape") a.tape = argv[++i];
    else throw new Error(`unknown argument ${k}`);
  }
  if (!a.out.endsWith("/")) a.out += "/";
  return a;
}

export interface Rec {
  chainId: number;
  contract: string;
  topics: string[]; // topic0..3 as delivered (uint256, hex32)
  data: Hex;
  blockNumber: number;
  opCode: number;
  blockHash: Hex;
  txHash: Hex;
  logIndex: number;
}

export interface Reaction {
  i: number;
  target: "frLab" | "rrA" | "rrB";
  lasnaBlock: number;
  lasnaTs: number;
  txIndex: number;
  tx: Hex;
  status: number;
  gasUsed: number;
  rec: Rec;
  /** What the record is, by origin: driver (TapeTick, Morpho, Aave), store ack, allocator run, FR-LAB hop, cron... */
  kind: string;
  /** FR-LAB's or the RR's own logs in this reaction (topic0 list). */
  emitted: string[];
}

const pad32 = (x: bigint) => ("0x" + x.toString(16).padStart(64, "0")) as Hex;

async function main() {
  const args = parseArgs(process.argv.slice(2));
  if (args.cache) mkdirSync(args.cache, { recursive: true });
  mkdirSync(args.out, { recursive: true });
  const lasnaDep = JSON.parse(readFileSync(join(args.repo, "reports/deployments/mini-lasna.json"), "utf8"));
  const baseDep = JSON.parse(readFileSync(join(args.repo, "reports/deployments/mini-base.json"), "utf8"));
  const frLab = (lasnaDep.frLab as string).toLowerCase();
  const rrA = (lasnaDep.rrAC as string).toLowerCase();
  const rrB = (lasnaDep.rrB as string).toLowerCase();
  const targets: Record<string, Reaction["target"]> = { [frLab]: "frLab", [rrA]: "rrA", [rrB]: "rrB" };
  const base = {
    driver: (baseDep.driver as string).toLowerCase(),
    store: (baseDep.store as string).toLowerCase(),
    allocAC: (baseDep.allocAC as string).toLowerCase(),
    allocB: (baseDep.allocB as string).toLowerCase(),
    vaultA: (baseDep.vaults[0] as string).toLowerCase(),
    vaultB: (baseDep.vaults[2] as string).toLowerCase(),
    probe: (baseDep.probe as string).toLowerCase(),
  };

  const head = args.to ?? num(await rpc(LASNA_RPC, "eth_blockNumber", []));
  const from = LOCK_BLOCK + 1;
  console.error(`lasna: scanning blocks ${from}..${head}`);

  // 1. Every block after the lock, with its transactions; keep the triggers to our three reactive contracts.
  const STEP = 50;
  const ranges: [number, number][] = [];
  for (let a = from; a <= head; a += STEP) ranges.push([a, Math.min(a + STEP - 1, head)]);
  const triggers: any[] = [];
  const otherTxs: any[] = [];
  const blockTs = new Map<number, number>();
  let done = 0;
  await pool(ranges, 6, async ([a, b]) => {
    const blocks = await cached(args.cache, `lasna-${a}-${b}.json`, async () => {
      const res = await batch(
        LASNA_RPC,
        Array.from({ length: b - a + 1 }, (_, k) => ["eth_getBlockByNumber", [hexN(a + k), true]] as [string, unknown[]]),
      );
      // Keep only what we need from each block (the cache stays small).
      return res.map((blk: any) => ({
        number: num(blk.number),
        timestamp: num(blk.timestamp),
        txs: blk.transactions
          .filter(
            (tx: any) =>
              (tx.to ?? "").toLowerCase() === SYSTEM ||
              targets[(tx.to ?? "").toLowerCase()] !== undefined ||
              (tx.to ?? "").toLowerCase() === (lasnaDep.lock as string).toLowerCase(),
          )
          .map((tx: any) => ({ hash: tx.hash, to: tx.to, from: tx.from, input: tx.input, txIndex: num(tx.transactionIndex) })),
      }));
    });
    for (const blk of blocks) {
      blockTs.set(blk.number, blk.timestamp);
      for (const tx of blk.txs) {
        const to = (tx.to ?? "").toLowerCase();
        if (to === SYSTEM && tx.input.startsWith("0xcebbda8d")) {
          const tgt = ("0x" + tx.input.slice(34, 74)).toLowerCase();
          if (targets[tgt]) triggers.push({ ...tx, block: blk.number, ts: blk.timestamp, target: targets[tgt] });
        } else if (to !== SYSTEM) {
          otherTxs.push({ ...tx, block: blk.number, ts: blk.timestamp });
        }
      }
    }
    done += b - a + 1;
    if (done % 2000 < STEP) console.error(`  ${done} blocks`);
  });
  triggers.sort((x, y) => x.block - y.block || x.txIndex - y.txIndex);
  console.error(`lasna: ${triggers.length} triggers to FR-LAB / RR-A / RR-B; ${otherTxs.length} direct txs`);

  // 2. Receipts of the triggers (status, gas, the reactive contract's logs).
  const receipts = await cached(args.cache, `lasna-receipts-${from}-${head}.json`, async () => {
    const chunks: string[][] = [];
    for (let i = 0; i < triggers.length; i += 100) chunks.push(triggers.slice(i, i + 100).map((t) => t.hash));
    const res = await pool(chunks, 4, (hs) => batch(LASNA_RPC, hs.map((h) => ["eth_getTransactionReceipt", [h]])));
    return res.flat().map((r: any) => ({
      hash: r.transactionHash,
      status: num(r.status),
      gasUsed: num(r.gasUsed),
      logs: r.logs.map((l: any) => ({ address: l.address.toLowerCase(), topics: l.topics, data: l.data, logIndex: num(l.logIndex) })),
    }));
  });
  const rcptOf = new Map<string, any>(receipts.map((r: any) => [r.hash, r]));

  // 3. Decode each trigger's LogRecord.
  const reactions: Reaction[] = triggers.map((t, i) => {
    const { args: a } = decodeFunctionData({ abi: TRIGGER_ABI, data: t.input });
    const l = a[1];
    const r = rcptOf.get(t.hash);
    const own = (t.target === "frLab" ? frLab : t.target === "rrA" ? rrA : rrB) as string;
    const rec: Rec = {
      chainId: Number(l.chainId),
      contract: l.contractAddress.toLowerCase(),
      topics: [l.topic0, l.topic1, l.topic2, l.topic3].map(pad32),
      data: l.data,
      blockNumber: Number(l.blockNumber),
      opCode: Number(l.opCode),
      blockHash: pad32(l.blockHash),
      txHash: pad32(l.txHash),
      logIndex: Number(l.logIndex),
    };
    return {
      i,
      target: t.target,
      lasnaBlock: t.block,
      lasnaTs: t.ts,
      txIndex: t.txIndex,
      tx: t.hash,
      status: r.status,
      gasUsed: r.gasUsed,
      rec,
      kind: "",
      emitted: r.logs.filter((x: any) => x.address === own).map((x: any) => x.topics[0]),
    };
  });

  // 4. Base Sepolia: the logs of the lab contracts over the Base blocks the deliveries name.
  const baseBlocks = reactions.filter((r) => r.rec.chainId === 84532).map((r) => r.rec.blockNumber);
  const bFrom = Math.min(...baseBlocks) - 600; // the probe's first moves and the open precede the first delivery
  const bTo = Math.max(...baseBlocks) + 600;
  const baseAddrs = Object.values(base);
  const baseLogs: any[] = await cached(args.cache, `base-logs-${bFrom}-${bTo}.json`, async () => {
    const out: any[] = [];
    for (let a = bFrom; a <= bTo; a += 10_000) {
      const b = Math.min(a + 9_999, bTo);
      const ls = await rpc(BASE_RPC, "eth_getLogs", [{ address: baseAddrs, fromBlock: hexN(a), toBlock: hexN(b) }]);
      out.push(...ls);
    }
    return out.map((l: any) => ({
      address: l.address.toLowerCase(),
      topics: l.topics,
      data: l.data,
      blockNumber: num(l.blockNumber),
      blockHash: l.blockHash,
      tx: l.transactionHash,
      txIndex: num(l.transactionIndex),
      logIndex: num(l.logIndex),
    }));
  });
  const baseBlockSet = [...new Set([...baseLogs.map((l) => l.blockNumber), ...baseBlocks])].sort((a, b) => a - b);
  const baseTsArr: [number, number][] = await cached(args.cache, `base-ts-${bFrom}-${bTo}.json`, async () => {
    const chunks: number[][] = [];
    for (let i = 0; i < baseBlockSet.length; i += 100) chunks.push(baseBlockSet.slice(i, i + 100));
    const res = await pool(chunks, 3, (bs) => batch(BASE_RPC, bs.map((b) => ["eth_getBlockByNumber", [hexN(b), false]])));
    return res.flat().map((b: any) => [num(b.number), num(b.timestamp)] as [number, number]);
  });
  const baseTs = new Map(baseTsArr);

  // 5. Classify each record.
  const name = (a: string) =>
    a === base.driver ? "driver" : a === base.store ? "store" : a === base.allocAC ? "allocAC" : a === base.allocB ? "allocB"
      : a === base.vaultA ? "vaultA" : a === base.vaultB ? "vaultB" : a === base.probe ? "probe" : a === frLab ? "frLab"
      : a === rrA ? "rrA" : a === rrB ? "rrB" : a;
  for (const r of reactions) {
    const t0 = r.rec.topics[0];
    const who = name(r.rec.contract);
    if (who === "driver") r.kind = t0 === TOPICS.tapeTick ? "TapeTick" : `driver:${t0.slice(0, 10)}`;
    else if (who === "frLab" && t0 === TOPICS.tickContinue) r.kind = `TickContinue:${BigInt(r.rec.topics[2])}`;
    else if (who === "store") r.kind = t0 === TOPICS.forecastAck ? "ForecastAck" : `store:${t0.slice(0, 10)}`;
    else if (who === "allocB" || who === "allocAC") r.kind = `${who}:${t0 === TOPICS.rebalanceProcessed ? "RebalanceProcessed" : t0.slice(0, 10)}`;
    else if (r.rec.chainId === 5318007) r.kind = `lasna:${who}:${t0.slice(0, 10)}`;
    else r.kind = `${who}:${t0.slice(0, 10)}`;
  }

  // 6. FR-LAB's trace from its own logs, as reports/tmp/mini-trace/trace.mts and MiniRehearsal.t.sol:983-989 hash it,
  //    and the model path alone (MODEL_PATH topics) with the same rule.
  const frLogs: any[] = [];
  for (let a = from; a <= head; a += 20_000) {
    const b = Math.min(a + 19_999, head);
    const ls = await cached(args.cache, `frlab-logs-${a}-${b}.json`, () =>
      rpc(LASNA_RPC, "eth_getLogs", [{ address: lasnaDep.frLab, fromBlock: hexN(a), toBlock: hexN(b) }]),
    );
    frLogs.push(...ls);
  }
  frLogs.sort((x, y) => num(x.blockNumber) - num(y.blockNumber) || num(x.logIndex) - num(y.logIndex));
  const ZERO = ("0x" + "00".repeat(32)) as Hex;
  let h: Hex = ZERO;
  let hm: Hex = ZERO;
  const lines: string[] = [];
  const leaves: Hex[] = [];
  const model: boolean[] = [];
  const counts: Record<string, number> = {};
  let modelLogs = 0;
  for (const l of frLogs) {
    const t0 = l.topics[0] as Hex;
    if (t0 === TOPICS.configLocked) continue;
    counts[EVENT_NAMES[t0] ?? t0] = (counts[EVENT_NAMES[t0] ?? t0] ?? 0) + 1;
    const data = traceData(t0, l.data);
    h = chain(h, l.topics, data);
    const isModel = MODEL_PATH.has(t0);
    if (isModel) {
      hm = chain(hm, l.topics, data);
      ++modelLogs;
    }
    leaves.push(keccak256(encodeAbiParameters([{ type: "bytes32[]" }, { type: "bytes" }], [l.topics, data])));
    model.push(isModel);
    const bn = num(l.blockNumber);
    lines.push(
      JSON.stringify({ block: bn, ts: blockTs.get(bn) ?? null, tx: l.transactionHash, event: EVENT_NAMES[t0] ?? null, topics: l.topics, data: l.data }),
    );
  }

  // 7. FR-LAB's views at the head and its configuration before the lock (read-only); the RRs' state at the lock.
  const call = (to: string, data: string, at: number) => rpc(LASNA_RPC, "eth_call", [{ to, data }, hexN(at)]);
  const sel = (sig: string) => keccak256(toHex(sig)).slice(0, 10);
  const weightsHash = (await call(lasnaDep.frLab, sel("weightsHash()"), head)) as Hex;
  const cfgLogs: any[] = await cached(args.cache, `frlab-config-${LOCK_BLOCK}.json`, () =>
    rpc(LASNA_RPC, "eth_getLogs", [{ address: lasnaDep.frLab, fromBlock: hexN(LOCK_BLOCK - 29_999), toBlock: hexN(LOCK_BLOCK) }]),
  );
  const cfgOf = (sig: string) => cfgLogs.filter((l) => l.topics[0] === ev(sig)).map((l) => l.data as Hex);
  const [locked] = cfgOf("ConfigLocked(bytes32,bytes32,bytes32)");
  const lockedWords = [0, 1, 2].map((k) => ("0x" + locked.slice(2 + 64 * k, 66 + 64 * k)) as Hex);
  const config = {
    flags: cfgOf("FlagsSet(uint8)").map((d) => Number(BigInt(d))),
    kind: cfgOf("KindSet(uint8)").map((d) => Number(BigInt(d))),
    storeSet: cfgOf("StoreSet(uint256,address,uint32,uint16,uint16)").map((d) =>
      decodeAbiParameters([{ type: "uint256" }, { type: "address" }, { type: "uint32" }, { type: "uint16" }, { type: "uint16" }], d).map(String),
    ),
    aaveSet: cfgOf("AaveSet(uint256,address,address,uint16)").map((d) =>
      decodeAbiParameters([{ type: "uint256" }, { type: "address" }, { type: "address" }, { type: "uint16" }], d).map(String),
    ),
    stateInitialized: cfgOf("StateInitialized(bytes32,bytes32,bytes32)"),
    configLocked: { tierParamsHash: lockedWords[0], modelParamsHash: lockedWords[1], stateHash: lockedWords[2] },
  };
  const VI = "(uint64,uint64,uint64,uint8,uint64,uint256),(bool,uint8,uint8,bool,uint64,uint64,uint64,uint64),bytes32[]";
  const rrState = async (rr: string, vault: string) => {
    const at = LOCK_BLOCK;
    const req = BigInt(await call(rr, sel("lastRequestId()"), at));
    const info = await call(rr, sel(`vaultInfo(uint256,address)`) + encodeAbiParameters([{ type: "uint256" }, { type: "address" }], [84532n, vault as Hex]).slice(2), at);
    const [, st] = decodeAbiParameters(
      [
        { type: "tuple", components: ["uint64", "uint64", "uint64", "uint8", "uint64", "uint256"].map((type) => ({ type })) },
        { type: "tuple", components: ["bool", "uint8", "uint8", "bool", "uint64", "uint64", "uint64", "uint64"].map((type) => ({ type })) },
        { type: "bytes32[]" },
      ] as any,
      info,
    ) as any;
    void VI;
    return { atLasnaBlock: at, lastRequestId: req.toString(), dirty: st[0], attempts: st[1], failures: st[2], ranLate: st[3], inFlight: String(st[4]), sentAt: String(st[5]), lastHeartbeat: String(st[6]), timedOut: String(st[7]) };
  };
  const rrAtLock = { rrA: await rrState(lasnaDep.rrAC, baseDep.vaults[0]), rrB: await rrState(lasnaDep.rrB, baseDep.vaults[2]) };

  const summary = {
    note:
      "The Mini's on-chain run (O4, 2026-12-03; DEMO, no claims; REPLAY of Ethereum mainnet KelpDAO ticks 250-370, not live), " +
      "read-only from Lasna and Base Sepolia by script/reproduce/mini_onchain_clock.ts. Every reaction of FR-LAB, RR-A and RR-B " +
      "after FR-LAB's lockConfig (Lasna block 9,870,744) in Lasna order: the Lasna block and timestamp the reaction ran at (its " +
      "block.number and block.timestamp), the LogRecord it was delivered (from the system contract's trigger input: origin " +
      "chain, emitter, topics, data hash, origin block, block hash, tx hash, log index), and the origin block's timestamp. " +
      "traceHash chains FR-LAB's logs as MiniRehearsal.t.sol:983-989 does (ConfigLocked excluded; AckReceived's landedAtMs " +
      "and latencyBlocks left out); modelTraceHash chains only the model path's events (" +
      [...MODEL_PATH].map((t) => EVENT_NAMES[t]).join(", ") +
      ") with the same rule.",
    lasna: { rpc: LASNA_RPC, lockBlock: LOCK_BLOCK, from, to: head, frLab, rrA, rrB },
    base: { rpc: BASE_RPC, from: bFrom, to: bTo, ...base },
    reactions: { total: reactions.length, frLab: 0, rrA: 0, rrB: 0, failed: reactions.filter((r) => r.status !== 1).length },
    kinds: {} as Record<string, Record<string, number>>,
    frLabTrace: { logs: lines.length, traceHash: h, modelLogs, modelTraceHash: hm, counts },
    frLabViews: { atLasnaBlock: head, weightsHash },
    frLabConfig: config,
    rrAtLock,
    frLabAdmit: admitReplay(reactions, base.driver, join(args.repo, args.tape)),
    baseAtOpen: await baseAtOpen(reactions, baseDep, args.cache),
  };
  for (const r of reactions) {
    summary.reactions[r.target]++;
    (summary.kinds[r.target] ??= {})[r.kind] = (summary.kinds[r.target][r.kind] ?? 0) + 1;
  }

  const clock = {
    ...summary,
    deliveries: reactions.map((r) => ({
      i: r.i,
      target: r.target,
      kind: r.kind,
      lasnaBlock: r.lasnaBlock,
      lasnaTs: r.lasnaTs,
      txIndex: r.txIndex,
      tx: r.tx,
      status: r.status,
      gasUsed: r.gasUsed,
      emitted: r.emitted.length,
      origin: {
        chainId: r.rec.chainId,
        contract: name(r.rec.contract),
        block: r.rec.blockNumber,
        ts: r.rec.chainId === 84532 ? baseTs.get(r.rec.blockNumber) ?? null : blockTs.get(r.rec.blockNumber) ?? null,
        blockHash: r.rec.blockHash,
        txHash: r.rec.txHash,
        logIndex: r.rec.logIndex,
        opCode: r.rec.opCode,
        topics: r.rec.topics,
        dataHash: keccak256(r.rec.data),
        dataLen: (r.rec.data.length - 2) / 2,
      },
    })),
  };
  writeFileSync(join(args.out, "clock.json"), JSON.stringify(clock, null, 1) + "\n");
  writeFileSync(join(args.out, "onchain-trace.jsonl"), lines.join("\n") + "\n");
  writeFileSync(
    join(args.out, "clock.hex"),
    encodeForFoundry(reactions, name, lasnaDep, baseDep, [h, hm, weightsHash, lockedWords[0], lockedWords[1], lockedWords[2]], rrAtLock, leaves, model) + "\n",
  );
  if (args.cache) {
    writeFileSync(join(args.cache, "reactions-full.json"), JSON.stringify(reactions));
    writeFileSync(join(args.cache, "base-logs-named.json"), JSON.stringify(baseLogs.map((l) => ({ ...l, who: name(l.address), ts: baseTs.get(l.blockNumber) }))));
  }
  console.log(JSON.stringify(summary, null, 1));
}

/* ------------------------------------------------------------------------------------------------ Base at the open */

/**
 * Vault B and its three clone markets (mini-base.json cloneIds 6..8, FR-LAB's publish ids) at the Base block of the
 * open (TapeTick 0's): vault B's totalAssets, each clone's supply and borrow assets after the open, and the
 * AdaptiveCurveIrm's rateAtTarget before and after it (eth_call at historical blocks, read-only).
 */
async function baseAtOpen(reactions: Reaction[], baseDep: any, cache?: string) {
  const tick0 = reactions.find((r) => r.kind === "TapeTick" && BigInt(r.rec.topics[2]) === 0n);
  if (!tick0) return null;
  const blk = tick0.rec.blockNumber;
  return cached(cache, `base-at-open-${blk}.json`, async () => {
    const call = (to: string, data: string, at: number) => rpc(BASE_RPC, "eth_call", [{ to, data }, hexN(at)]);
    const enc = (sig: string, types: any[], vals: any[]) =>
      keccak256(toHex(sig)).slice(0, 10) + encodeAbiParameters(types, vals).slice(2);
    const ids: Hex[] = baseDep.cloneIds.slice(6, 9);
    const mp = await call(baseDep.morpho, enc("idToMarketParams(bytes32)", [{ type: "bytes32" }], [ids[0]]), blk);
    const irm = ("0x" + mp.slice(2 + 64 * 3 + 24, 2 + 64 * 4)) as Hex;
    const totalAssets = BigInt(await call(baseDep.vaults[2], keccak256(toHex("totalAssets()")).slice(0, 10), blk)).toString();
    const markets = [];
    for (const [r, id] of ids.entries()) {
      const m = await call(baseDep.morpho, enc("market(bytes32)", [{ type: "bytes32" }], [id]), blk);
      const w = (k: number) => BigInt("0x" + m.slice(2 + 64 * k, 66 + 64 * k));
      const rat = async (at: number) => BigInt.asIntN(256, BigInt(await call(irm, enc("rateAtTarget(bytes32)", [{ type: "bytes32" }], [id]), at))).toString();
      const m0 = await call(baseDep.morpho, enc("market(bytes32)", [{ type: "bytes32" }], [id]), blk - 1);
      markets.push({
        role: ["M1", "M2", "L"][r],
        id,
        totalSupplyAssets: w(0).toString(),
        totalBorrowAssets: w(2).toString(),
        lastUpdateBefore: Number(BigInt("0x" + m0.slice(2 + 64 * 4, 66 + 64 * 4))),
        lastUpdate: Number(w(4)),
        rateAtTargetBefore: await rat(blk - 1),
        rateAtTarget: await rat(blk),
      });
    }
    const ts = Number(BigInt((await rpc(BASE_RPC, "eth_getBlockByNumber", [hexN(blk), false])).timestamp));
    return {
      note:
        "Vault B and its clone markets at the Base block of the open (TapeTick 0), after it; lastUpdateBefore and rateAtTargetBefore " +
        "one block earlier (idle seconds at zero utilization before the open = baseTs - lastUpdateBefore).",
      baseBlock: blk,
      baseTs: ts,
      irm,
      vaultBTotalAssets: totalAssets,
      markets,
    };
  });
}

/* ------------------------------------------------------------------------------------------------ FR-LAB's _admit */

const MORPHO_T0 = new Set([
  "0xedf88704", // Supply
  "0xa56fc0ad", // Withdraw
  "0x57095454", // Borrow
  "0x52acb05c", // Repay
  "0x9d9bd501", // AccrueInterest
  "0xa4946ede", // Liquidate
]);

/**
 * ForesightReactive._admit over FR-LAB's Base-origin deliveries in Lasna order (F_SPLIT only, as on chain): the cursor
 * (block, logIndex, block hash, tx hash, slot mask) drops a record at or below it; a Morpho log sets `cross` when an
 * earlier admitted Morpho log of the same Base transaction touched another slot. Each `cross` is checked against the
 * tape: was that earlier log from the same mainnet transaction (a cross-market mainnet transaction), or another one the
 * driver put in the same Base transaction?
 */
function admitReplay(reactions: Reaction[], driver: string, tapeDir: string) {
  const ids: string[] = existsSync(join(tapeDir, "manifest.json"))
    ? JSON.parse(readFileSync(join(tapeDir, "manifest.json"), "utf8")).markets.map((m: any) => m.id.toLowerCase())
    : [];
  const mainnetTx = new Map<string, string>();
  if (existsSync(join(tapeDir, "logs.jsonl"))) {
    for (const line of readFileSync(join(tapeDir, "logs.jsonl"), "utf8").split("\n")) {
      if (!line.trim()) continue;
      const l = JSON.parse(line);
      mainnetTx.set(l.topics.map((t: string) => t.toLowerCase()).join(",") + "|" + l.data.toLowerCase(), l.txHash);
    }
  }
  let bn = 0;
  let li = -1;
  let tl = "";
  let mask = 0;
  let slots: Record<number, string> = {};
  let dropped = 0;
  const cross: any[] = [];
  for (const r of reactions) {
    if (r.target !== "frLab" || r.rec.chainId !== 84532) continue;
    const rb = r.rec.blockNumber;
    const rl = r.rec.logIndex;
    if (rb < bn || (rb === bn && rl <= li)) {
      ++dropped;
      continue;
    }
    if (r.rec.txHash !== tl) {
      mask = 0;
      slots = {};
    }
    const t0 = r.rec.topics[0].slice(0, 10);
    if (r.rec.contract === driver && MORPHO_T0.has(t0) && ids.length) {
      const slot = ids.indexOf(r.rec.topics[1].toLowerCase());
      const key = r.rec.topics.slice(0, r.rec.opCode).map((t) => t.toLowerCase()).join(",") + "|" + r.rec.data.toLowerCase();
      const mtx = mainnetTx.get(key) ?? "?";
      if ((mask & ~(1 << slot)) !== 0) {
        const others = Object.entries(slots).filter(([s]) => Number(s) !== slot).map(([, m]) => m);
        cross.push({ lasnaBlock: r.lasnaBlock, baseBlock: rb, baseTx: r.rec.txHash, logIndex: rl, slot, mainnetTx: mtx, sameMainnetTx: others.includes(mtx) });
      }
      mask |= 1 << slot;
      slots[slot] = mtx;
    }
    bn = rb;
    li = rl;
    tl = r.rec.txHash;
  }
  return {
    note:
      "ForesightReactive._admit replayed over FR-LAB's Base-origin deliveries in Lasna order (flags F_SPLIT): dropped = records at or below " +
      "the cursor; cross = Morpho logs delivered with the cross bit set (event input lane 3; the Foundry harness never sets it: the test " +
      "library delivers tx hash 0). sameMainnetTx: the earlier log of another market in that Base transaction is from the same mainnet " +
      "transaction (a cross-market mainnet transaction), checked against the window's tape.",
    dropped,
    crossCount: cross.length,
    crossFromOneMainnetTx: cross.filter((c) => c.sameMainnetTx).length,
    cross,
  };
}

/* ------------------------------------------------------------------------------------------------ trace rule */

/** AckReceived keeps its status only (MiniRehearsal.t.sol:988: landedAtMs and latencyBlocks are chain timing). */
export function traceData(t0: string, data: Hex): Hex {
  if (t0 === TOPICS.ackReceived) return encodeAbiParameters([{ type: "uint8" }], [Number(BigInt("0x" + data.slice(2, 66)) & 0xffn)]);
  return data;
}

export function chain(h: Hex, topics: Hex[], data: Hex): Hex {
  return keccak256(encodeAbiParameters([{ type: "bytes32" }, { type: "bytes32[]" }, { type: "bytes" }], [h, topics, data]));
}

const SIGS = [
  "TrainStep(uint64,uint8,bytes32)",
  "Scored(uint64,uint8,uint8,uint64,uint256,bool)",
  "TierChanged(uint8,uint8,uint8,uint64,uint64,int64)",
  "PublishRequested(uint64,uint8,uint32,uint8)",
  "PublishFailed(uint64)",
  "AckReceived(uint64,uint8,uint64,uint64)",
  "LateAck(uint64,uint8)",
  "PublishTimedOut(uint64,uint8)",
  "PublishStalled(uint8,uint32)",
  "RRPoked(uint64)",
  "RRPokeSkipped(uint64,uint8)",
  "MirrorDrift(uint64,bytes32,uint128,uint128,uint128,uint128)",
  "ReorgSuspected(uint256,uint64,uint32,uint64,uint64)",
  "LabelDropped(uint64,bytes32,uint8)",
  "IntegrityStrike(uint64,uint8,uint64)",
  "RebalanceObserved(uint64,uint8,uint256)",
  "ReactFailed(uint8,bytes4)",
  "Committed(uint64,uint256[])",
  "EnsembleStep(uint64,uint256[])",
  "TickContinue(uint64,uint8,uint256)",
  "LearnLost(uint64)",
  "ConfigLocked(bytes32,bytes32,bytes32)",
];
export const EVENT_NAMES: Record<string, string> = Object.fromEntries(SIGS.map((s) => [ev(s), s.slice(0, s.indexOf("("))]));
/** The model path: what FR-LAB learns and commits, apart from the publish, ack, poke and run path. */
export const MODEL_PATH = new Set(
  ["Committed", "EnsembleStep", "Scored", "TierChanged", "TrainStep", "TickContinue", "LabelDropped", "IntegrityStrike", "MirrorDrift", "ReorgSuspected", "LearnLost"].map(
    (n) => ev(SIGS.find((s) => s.startsWith(n + "("))!),
  ),
);

/* ------------------------------------------------------------------------------------------------ Foundry input */

/** Origin roles (MiniOnchainReplay.t.sol maps each to the Foundry stack's address). */
const ROLE = { driver: 0, store: 1, allocAC: 2, allocB: 3, vaultA: 4, vaultB: 5, frLab: 6, other: 7 } as const;
const TARGET = { frLab: 0, rrA: 1, rrB: 2 } as const;

/**
 * abi.encode(address[9] chainAddrs, bytes32[6] hashes, uint64[6] rr, D[] deliveries, bytes32[] leaves, bool[] model):
 * - chainAddrs: driver, store, allocAC, allocB, vault A, vault B, FR-LAB, RR-A, RR-B (on chain);
 * - hashes: traceHash, modelTraceHash, weightsHash (head), ConfigLocked's tierParamsHash, modelParamsHash, stateHash;
 * - rr: RR-A lastRequestId, lastHeartbeat, sentAt; RR-B the same (at the lock block);
 * - D = (uint8 target, uint8 role, uint64 lasnaBlock, uint64 lasnaTs, uint64 txIndex, uint256 chainId,
 *   address contractAddress, uint256[4] topics, bytes data, uint256 blockNumber, uint256 opCode, uint256 blockHash,
 *   uint256 txHash, uint256 logIndex): every reaction in Lasna order, its LogRecord as delivered;
 * - leaves[i] = keccak256(abi.encode(topics, data')) of FR-LAB's i-th traced log (data' = traceData), model[i] its path.
 */
function encodeForFoundry(
  reactions: Reaction[],
  name: (a: string) => string,
  lasnaDep: any,
  baseDep: any,
  hashes: Hex[],
  rr: any,
  leaves: Hex[],
  model: boolean[],
): Hex {
  const D = {
    type: "tuple[]",
    components: [
      { type: "uint8" },
      { type: "uint8" },
      { type: "uint64" },
      { type: "uint64" },
      { type: "uint64" },
      { type: "uint256" },
      { type: "address" },
      { type: "uint256[4]" },
      { type: "bytes" },
      { type: "uint256" },
      { type: "uint256" },
      { type: "uint256" },
      { type: "uint256" },
      { type: "uint256" },
    ],
  };
  const rows = reactions.map((r) => {
    const who = name(r.rec.contract);
    const role = (ROLE as any)[who] ?? ROLE.other;
    return [
      TARGET[r.target],
      role,
      BigInt(r.lasnaBlock),
      BigInt(r.lasnaTs),
      BigInt(r.txIndex),
      BigInt(r.rec.chainId),
      r.rec.contract as Hex,
      r.rec.topics.map((t) => BigInt(t)),
      r.rec.data,
      BigInt(r.rec.blockNumber),
      BigInt(r.rec.opCode),
      BigInt(r.rec.blockHash),
      BigInt(r.rec.txHash),
      BigInt(r.rec.logIndex),
    ];
  });
  const addrs = [baseDep.driver, baseDep.store, baseDep.allocAC, baseDep.allocB, baseDep.vaults[0], baseDep.vaults[2], lasnaDep.frLab, lasnaDep.rrAC, lasnaDep.rrB];
  const rrw = [rr.rrA.lastRequestId, rr.rrA.lastHeartbeat, rr.rrA.sentAt, rr.rrB.lastRequestId, rr.rrB.lastHeartbeat, rr.rrB.sentAt].map(BigInt);
  return encodeAbiParameters(
    [{ type: "address[9]" }, { type: "bytes32[6]" }, { type: "uint64[6]" }, D as any, { type: "bytes32[]" }, { type: "bool[]" }],
    [addrs as any, hashes as any, rrw as any, rows as any, leaves, model],
  );
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((e) => {
    console.error(e);
    process.exit(1);
  });
}
