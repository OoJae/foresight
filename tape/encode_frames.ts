// Encodes a raw tape (tape/raw/<tape>/{manifest.json, logs.jsonl, truth.jsonl}, format in tape/SCHEMA.md) into
// TapeDriver calldata: one Frame per mainnet transaction, one Tick per truth row after the first, the OpenParams
// (with truth row 0 as the snapshot the clones are seeded from), and the WithdrawProbe schedule.
//
// Output (`--out <dir>`, default: the input dir for fixtures under tape/fixtures):
//   encoded.hex        abi.encode(OpenParams, Frame[], Tick[], uint64[] probeTimes, uint128[] probeAssets)
//   encoded.meta.json  counts, the tape hash, mirror check, dropped items (human-readable)
//
// Rules (docs/lab.md, "Encoding"):
//   - frames are the tape's transactions in chain order; their logs keep file order;
//   - transactions in blocks <= truth[0].block are already inside the snapshot and are dropped;
//   - transactions after the last tick + tickSeconds cannot be ticked and are dropped;
//   - tapeHash = TapeFormat.chain over every framed log, in order (equal to the hash over logs.jsonl when nothing
//     is dropped; both are in the meta);
//   - Aave logs are all sent: the driver filters re-emission on-chain, so the on-chain hash covers them.
//
// Usage: npx tsx tape/encode_frames.ts <rawDir> [--out dir] [--flags n] [--null-vault] [--pace speed]
//                                       [--probe-scale-wad x] [--true-up-wad x] [--tracking-tol-wad x]
//                                       [--chunks n]   (also write Foundry-sized chunks of n items, see writeChunks)

import { mkdirSync, readFileSync, writeFileSync, existsSync } from "node:fs";
import { join } from "node:path";
import { decodeAbiParameters, encodeAbiParameters, type Hex } from "viem";

import {
  FLAG,
  FLAGS_DEFAULT,
  FRAME_ABI,
  MASK_128,
  OPEN_ABI,
  ROLES,
  TAPE_FILE_ABI,
  TICK_ABI,
  TOPIC,
  ZERO32,
  chainFrame,
  chainStep,
  chainTick,
  isMain,
  loadRawTape,
  readJsonl,
  tapeIdOf,
  truthArray,
  type Frame,
  type OpenParams,
  type RawLog,
  type RawTape,
  type SrcLog,
  type Tick,
  type TruthRow,
} from "./tapelib.ts";

export interface EncodeOptions {
  flags?: number;
  /** Interest true-up threshold as a fraction of clone supply (WAD). Default 0.5 bp. */
  trueUpWad?: bigint;
  /** Null-vault tracking tolerance (WAD). Default 1 bp. */
  trackingTolWad?: bigint;
  /** On-chain pacing speed (0 = off). */
  paceSpeed?: number;
  /** Probe amounts = mainnet redemption * probeScaleWad / 1e18. Default 1e15 (1/1000). */
  probeScaleWad?: bigint;
  label?: string;
}

export interface EncodedTape {
  open: OpenParams;
  frames: Frame[];
  ticks: Tick[];
  probeTimes: bigint[];
  probeAssets: bigint[];
}

export interface EncodeMeta {
  tape: string;
  tapeId: Hex;
  tapeHash: Hex;
  /** TapeFormat schedule chain over truth0, every frame header and every tick (see `scheduleHash`). */
  scheduleHash: Hex;
  rawHash: Hex;
  frames: number;
  logs: number;
  ticks: number;
  maxLogsPerFrame: number;
  morphoLogs: Record<string, number>;
  aaveLogs: number;
  droppedBeforeSnapshot: number;
  droppedAfterLastTick: number;
  probeRequests: number;
  probeTotal: string;
  mirrorCheck: { rows: number; mismatches: number; first?: string };
  firstTapeTime: number;
  lastTapeTime: number;
}

const NAMES: Record<string, string> = {
  [TOPIC.SUPPLY]: "Supply",
  [TOPIC.WITHDRAW]: "Withdraw",
  [TOPIC.BORROW]: "Borrow",
  [TOPIC.REPAY]: "Repay",
  [TOPIC.ACCRUE]: "AccrueInterest",
  [TOPIC.LIQUIDATE]: "Liquidate",
};

const word = (data: Hex, i: number): bigint => BigInt(`0x${data.slice(2 + 64 * i, 2 + 64 * (i + 1)) || "0"}`);

/** Replays the mirror rules (spec 5.2) over the logs from truth row 0 and compares with every later row. */
export function mirrorCheck(raw: RawTape, marketIds: Hex[]): EncodeMeta["mirrorCheck"] {
  const state = new Map<string, { tsa: bigint; tba: bigint }>();
  const t0 = raw.truth[0];
  for (const id of marketIds) {
    const m = t0.markets[id] ?? t0.markets[id.toLowerCase()];
    state.set(id.toLowerCase(), { tsa: BigInt(m.tsa), tba: BigInt(m.tba) });
  }
  const sub = (a: bigint, b: bigint) => (b >= a ? 0n : a - b);
  let li = 0;
  let mismatches = 0;
  let first: string | undefined;
  const logs = raw.logs.filter((l) => l.blockNumber > t0.block);
  for (const row of raw.truth.slice(1)) {
    while (li < logs.length && logs[li].blockNumber <= row.block) {
      const l = logs[li++];
      const s = l.topics.length > 1 ? state.get(l.topics[1].toLowerCase()) : undefined;
      if (!s) continue;
      switch (l.topics[0].toLowerCase()) {
        case TOPIC.SUPPLY: s.tsa += word(l.data, 0); break;
        case TOPIC.WITHDRAW: s.tsa = sub(s.tsa, word(l.data, 1)); break;
        case TOPIC.BORROW: s.tba += word(l.data, 1); break;
        case TOPIC.REPAY: s.tba = sub(s.tba, word(l.data, 0)); break;
        case TOPIC.ACCRUE: s.tsa += word(l.data, 1); s.tba += word(l.data, 1); break;
        case TOPIC.LIQUIDATE: {
          const bad = word(l.data, 3);
          s.tba = sub(sub(s.tba, word(l.data, 0)), bad);
          s.tsa = sub(s.tsa, bad);
          break;
        }
      }
    }
    for (const id of marketIds) {
      const want = row.markets[id] ?? row.markets[id.toLowerCase()];
      const have = state.get(id.toLowerCase())!;
      if (BigInt(want.tsa) !== have.tsa || BigInt(want.tba) !== have.tba) {
        mismatches++;
        first ??= `t=${row.t} ${id}: mirror ${have.tsa}/${have.tba} truth ${want.tsa}/${want.tba}`;
        have.tsa = BigInt(want.tsa);
        have.tba = BigInt(want.tba);
      }
    }
  }
  return { rows: raw.truth.length - 1, mismatches, first };
}

export function encodeTape(raw: RawTape, opts: EncodeOptions = {}): { encoded: EncodedTape; meta: EncodeMeta } {
  const { manifest, truth } = raw;
  if (truth.length === 0) throw new Error("empty truth.jsonl");
  const tick = manifest.tickSeconds;
  truth.forEach((r, k) => {
    if (r.t !== manifest.fromTime + k * tick) throw new Error(`truth row ${k} has t=${r.t}, expected ${manifest.fromTime + k * tick}`);
  });
  const byRole = new Map(manifest.markets.map((m) => [m.role, m.id]));
  const marketIds = ROLES.map((r) => {
    const id = byRole.get(r);
    if (!id) throw new Error(`manifest lacks role ${r}`);
    return id;
  }) as [Hex, Hex, Hex];
  const chainId = BigInt(manifest.chainId);
  const tapeId = tapeIdOf(manifest.tape);
  const t0 = truth[0];
  const lastTick = truth[truth.length - 1].t;

  // Logs in chain order, grouped by transaction.
  const sorted = [...raw.logs].sort((a, b) => a.blockNumber - b.blockNumber || a.logIndex - b.logIndex);
  let rawHash: Hex = ZERO32;
  for (const l of sorted) rawHash = chainStep(rawHash, chainId, l.txHash, l.logIndex, l.topics, l.data);

  const groups: RawLog[][] = [];
  for (const l of sorted) {
    const g = groups[groups.length - 1];
    if (g && g[0].txHash === l.txHash && g[0].blockNumber === l.blockNumber) g.push(l);
    else groups.push([l]);
  }

  let droppedBeforeSnapshot = 0;
  let droppedAfterLastTick = 0;
  const frames: Frame[] = [];
  let tapeHash: Hex = ZERO32;
  let logCount = 0;
  let maxLogsPerFrame = 0;
  let aaveLogs = 0;
  const morphoLogs: Record<string, number> = {};
  for (const g of groups) {
    const head = g[0];
    if (head.blockNumber <= t0.block) {
      droppedBeforeSnapshot++;
      continue;
    }
    if (head.blockTimestamp > lastTick + tick) {
      droppedAfterLastTick++;
      continue;
    }
    const logs: SrcLog[] = g.map((l) => ({ logIndex: l.logIndex, topics: l.topics, data: l.data }));
    for (const l of g) {
      tapeHash = chainStep(tapeHash, chainId, l.txHash, l.logIndex, l.topics, l.data);
      const name = NAMES[l.topics[0]?.toLowerCase() ?? ""];
      if (name) morphoLogs[name] = (morphoLogs[name] ?? 0) + 1;
      else if (l.topics[0]?.toLowerCase() === TOPIC.AAVE_RDU) aaveLogs++;
    }
    logCount += g.length;
    maxLogsPerFrame = Math.max(maxLogsPerFrame, g.length);
    frames.push({
      seq: BigInt(frames.length),
      srcBlock: BigInt(head.blockNumber),
      tapeTime: BigInt(head.blockTimestamp),
      srcTxHash: head.txHash,
      logs,
    });
  }

  const ticks: Tick[] = truth.slice(1).map((row, k) => ({
    tickNo: BigInt(k + 1),
    tapeTime: BigInt(row.t),
    truth: truthArray(row, marketIds),
  }));

  // Probe schedule from the depositor tape, if present.
  const probeTimes: bigint[] = [];
  const probeAssets: bigint[] = [];
  const redemptionsPath = join(raw.dir, "redemptions.jsonl");
  const scale = opts.probeScaleWad ?? 10n ** 15n;
  if (existsSync(redemptionsPath)) {
    const rows = readJsonl<{ t: number; assets: string }>(redemptionsPath).sort((a, b) => a.t - b.t);
    for (const r of rows) {
      if (r.t <= manifest.fromTime || r.t > lastTick + tick) continue;
      const a = (BigInt(r.assets) * scale) / 10n ** 18n;
      if (a === 0n || a > MASK_128) continue;
      probeTimes.push(BigInt(r.t));
      probeAssets.push(a);
    }
  }

  const fees = marketIds.map((id) => BigInt((t0.markets[id] ?? t0.markets[id.toLowerCase()]).fee ?? "0")) as [bigint, bigint, bigint];
  const synthetic = manifest.tape.startsWith("fixture-");
  const label =
    opts.label ??
    (synthetic
      ? `SYNTHETIC FIXTURE ${manifest.tape} (not mainnet data). REPLAY format. NOT LIVE.`
      : `REPLAY of Ethereum mainnet ${manifest.tape}, blocks ${manifest.fromBlock}-${manifest.toBlock}. NOT LIVE.`);

  const open: OpenParams = {
    tapeId,
    tapeHash,
    srcChainId: chainId,
    srcMorpho: manifest.morpho,
    fromBlock: BigInt(manifest.fromBlock),
    toBlock: BigInt(manifest.toBlock),
    fromTime: BigInt(manifest.fromTime),
    tickSeconds: tick,
    marketIds,
    feeWad: fees,
    aaveReserve: manifest.aave.reserve,
    aaveReserveFactorBps: manifest.aave.reserveFactorBps ?? 1500,
    flags: opts.flags ?? FLAGS_DEFAULT,
    trueUpWad: opts.trueUpWad ?? 5n * 10n ** 13n,
    trackingTolWad: opts.trackingTolWad ?? 10n ** 14n,
    paceSpeed: opts.paceSpeed ?? 0,
    label,
    truth0: { tickNo: 0n, tapeTime: BigInt(t0.t), truth: truthArray(t0, marketIds) },
  };

  const meta: EncodeMeta = {
    tape: manifest.tape,
    tapeId,
    tapeHash,
    scheduleHash: scheduleHash({ open, frames, ticks, probeTimes, probeAssets }),
    rawHash,
    frames: frames.length,
    logs: logCount,
    ticks: ticks.length,
    maxLogsPerFrame,
    morphoLogs,
    aaveLogs,
    droppedBeforeSnapshot,
    droppedAfterLastTick,
    probeRequests: probeTimes.length,
    probeTotal: probeAssets.reduce((a, b) => a + b, 0n).toString(),
    mirrorCheck: mirrorCheck(raw, marketIds),
    firstTapeTime: frames.length ? Number(frames[0].tapeTime) : 0,
    lastTapeTime: frames.length ? Number(frames[frames.length - 1].tapeTime) : 0,
  };
  return { encoded: { open, frames, ticks, probeTimes, probeAssets }, meta };
}

export function encodeHex(e: EncodedTape): Hex {
  return encodeAbiParameters(TAPE_FILE_ABI, [e.open, e.frames, e.ticks, e.probeTimes, e.probeAssets] as never);
}

export function decodeHex(hex: Hex): EncodedTape {
  const [open, frames, ticks, probeTimes, probeAssets] = decodeAbiParameters(TAPE_FILE_ABI, hex) as unknown as [
    OpenParams,
    Frame[],
    Tick[],
    bigint[],
    bigint[],
  ];
  return { open, frames: [...frames], ticks: [...ticks], probeTimes: [...probeTimes], probeAssets: [...probeAssets] };
}

export function readEncoded(path: string): EncodedTape {
  return decodeHex(readFileSync(path, "utf8").trim() as Hex);
}

export type Item = { kind: "frame"; frame: Frame } | { kind: "tick"; tick: Tick };

/** Frames and ticks in the order TapeDriver.advance applies them: a tick at t before every frame after t. */
/**
 * The TapeDriver's schedule hash (TapeFormat.chainTick / chainFrame) over the encoded tape, in replay order: TapeTick 0
 * (truth0) at the open, then every frame header and every tick as `advance` merges them. `TapeDriver.tapeHash` binds
 * the logs only; this binds the TapeTick truth FR adopts as u_T and each frame's tick window. Commit it in PreRegistry
 * next to the tape hash and pass it to `TapeDriver.setExpectedSchedule` before the open.
 */
export function scheduleHash(e: EncodedTape): Hex {
  const t0 = e.open.truth0;
  let h = chainTick(ZERO32, 0n, t0.tapeTime, t0.truth);
  for (const it of mergeItems(e)) {
    if (it.kind === "tick") h = chainTick(h, it.tick.tickNo, it.tick.tapeTime, it.tick.truth);
    else h = chainFrame(h, it.frame.seq, it.frame.srcBlock, it.frame.tapeTime, it.frame.srcTxHash);
  }
  return h;
}

export function mergeItems(e: EncodedTape): Item[] {
  const out: Item[] = [];
  let i = 0;
  let k = 0;
  while (i < e.frames.length || k < e.ticks.length) {
    if (k < e.ticks.length && (i === e.frames.length || e.ticks[k].tapeTime < e.frames[i].tapeTime)) {
      out.push({ kind: "tick", tick: e.ticks[k++] });
    } else {
      out.push({ kind: "frame", frame: e.frames[i++] });
    }
  }
  return out;
}

const jsonBig = (_k: string, v: unknown) => (typeof v === "bigint" ? v.toString() : v);

export function writeEncoded(e: EncodedTape, meta: EncodeMeta, outDir: string): void {
  mkdirSync(outDir, { recursive: true });
  writeFileSync(join(outDir, "encoded.hex"), encodeHex(e) + "\n");
  writeFileSync(join(outDir, "encoded.meta.json"), JSON.stringify(meta, jsonBig, 2) + "\n");
}

/**
 * Foundry-sized pieces of a long tape (a whole day does not fit in one EVM call frame's memory):
 *   chunks/open.hex      abi.encode(OpenParams)
 *   chunks/NNNN.hex      abi.encode(Frame[], Tick[]) for `perChunk` consecutive merged items
 *   chunks/index.json    { chunks, perChunk, frames, ticks }
 */
export function writeChunks(e: EncodedTape, outDir: string, perChunk: number): number {
  const dir = join(outDir, "chunks");
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, "open.hex"), encodeAbiParameters([OPEN_ABI], [e.open] as never) + "\n");
  const items = mergeItems(e);
  let n = 0;
  for (let i = 0; i < items.length; i += perChunk, n++) {
    const part = items.slice(i, i + perChunk);
    const frames = part.filter((x) => x.kind === "frame").map((x) => (x as { frame: Frame }).frame);
    const ticks = part.filter((x) => x.kind === "tick").map((x) => (x as { tick: Tick }).tick);
    const hex = encodeAbiParameters(
      [
        { type: "tuple[]", components: FRAME_ABI.components },
        { type: "tuple[]", components: TICK_ABI.components },
      ],
      [frames, ticks] as never,
    );
    writeFileSync(join(dir, `${String(n).padStart(4, "0")}.hex`), hex + "\n");
  }
  writeFileSync(
    join(dir, "index.json"),
    JSON.stringify({ chunks: n, perChunk, frames: e.frames.length, ticks: e.ticks.length }, null, 2) + "\n",
  );
  return n;
}

function parseArgs(argv: string[]): { dir: string; out?: string; chunks?: number; opts: EncodeOptions } {
  const opts: EncodeOptions = {};
  let dir = "";
  let out: string | undefined;
  let chunks: number | undefined;
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => argv[++i];
    if (a === "--out") out = next();
    else if (a === "--flags") opts.flags = Number(next());
    else if (a === "--null-vault") opts.flags = (opts.flags ?? FLAGS_DEFAULT) | FLAG.NULL_VAULT;
    else if (a === "--pace") opts.paceSpeed = Number(next());
    else if (a === "--probe-scale-wad") opts.probeScaleWad = BigInt(next());
    else if (a === "--true-up-wad") opts.trueUpWad = BigInt(next());
    else if (a === "--tracking-tol-wad") opts.trackingTolWad = BigInt(next());
    else if (a === "--label") opts.label = next();
    else if (a === "--chunks") chunks = Number(next());
    else dir = a;
  }
  if (!dir) throw new Error("usage: encode_frames.ts <rawDir> [--out dir] [options]");
  return { dir, out, chunks, opts };
}

if (isMain(import.meta.url)) {
  const { dir, out, chunks, opts } = parseArgs(process.argv.slice(2));
  if (!out && dir.replace(/\\/g, "/").includes("tape/raw/")) {
    throw new Error("--out is required for tapes under tape/raw/ (that directory belongs to the research package)");
  }
  const raw = loadRawTape(dir);
  const { encoded, meta } = encodeTape(raw, opts);
  writeEncoded(encoded, meta, out ?? dir);
  if (chunks) writeChunks(encoded, out ?? dir, chunks);
  console.log(JSON.stringify(meta, jsonBig, 2));
}

export type { TruthRow };
