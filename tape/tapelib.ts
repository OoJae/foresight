// Shared tape types and helpers for the replay lab: raw-tape loading (tape/SCHEMA.md), the on-chain hash chain,
// the truth layout of TapeTick, the triplet permutation and the ABI of TapeDriver's calldata structs.
// Everything here must stay bit-identical with src/lab/TapeTypes.sol.

import { readFileSync } from "node:fs";
import { join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { encodeAbiParameters, keccak256, toBytes, type Hex } from "viem";

/* ---------------------------------------------------------------- raw tape (tape/SCHEMA.md) */

export type Role = "M1" | "M2" | "L";
export const ROLES: Role[] = ["M1", "M2", "L"];

export interface Manifest {
  tape: string;
  chainId: number;
  fromBlock: number;
  toBlock: number;
  fromTime: number;
  toTime: number;
  morpho: Hex;
  markets: { role: Role; id: Hex; lltv: string; loanToken: Hex; collateralToken: Hex }[];
  aave: { pool: Hex; asset: string; reserve: Hex; reserveFactorBps?: number };
  tickSeconds: number;
  sha256: { logs: string; truth: string };
}

export interface RawLog {
  blockNumber: number;
  blockTimestamp: number;
  txHash: Hex;
  txIndex: number;
  logIndex: number;
  address: Hex;
  topics: Hex[];
  data: Hex;
}

export interface TruthMarket {
  tsa: string;
  tss: string;
  tba: string;
  tbs: string;
  lastUpdate: number;
  fee: string;
}

export interface TruthRow {
  t: number;
  block: number;
  markets: Record<string, TruthMarket>;
  aave: { liquidityRate: string; variableBorrowRate: string; u: number };
}

export interface RawTape {
  dir: string;
  manifest: Manifest;
  logs: RawLog[];
  truth: TruthRow[];
}

export function readJsonl<T>(path: string): T[] {
  return readFileSync(path, "utf8")
    .split("\n")
    .filter((l) => l.trim().length > 0)
    .map((l) => JSON.parse(l) as T);
}

export function loadRawTape(dir: string): RawTape {
  const manifest = JSON.parse(readFileSync(join(dir, "manifest.json"), "utf8")) as Manifest;
  const logs = readJsonl<RawLog>(join(dir, "logs.jsonl"));
  const truth = readJsonl<TruthRow>(join(dir, "truth.jsonl"));
  return { dir, manifest, logs, truth };
}

/* ---------------------------------------------------------------- calldata structs (TapeTypes.sol) */

export interface SrcLog {
  logIndex: number;
  topics: Hex[];
  data: Hex;
}

export interface Frame {
  seq: bigint;
  srcBlock: bigint;
  tapeTime: bigint;
  srcTxHash: Hex;
  logs: SrcLog[];
}

export interface Tick {
  tickNo: bigint;
  tapeTime: bigint;
  truth: bigint[];
}

export interface OpenParams {
  tapeId: Hex;
  tapeHash: Hex;
  srcChainId: bigint;
  srcMorpho: Hex;
  fromBlock: bigint;
  toBlock: bigint;
  fromTime: bigint;
  tickSeconds: number;
  marketIds: readonly [Hex, Hex, Hex];
  feeWad: readonly [bigint, bigint, bigint];
  aaveReserve: Hex;
  aaveReserveFactorBps: number;
  flags: number;
  trueUpWad: bigint;
  trackingTolWad: bigint;
  paceSpeed: number;
  label: string;
  truth0: Tick;
}

const SRC_LOG = {
  type: "tuple",
  components: [
    { name: "logIndex", type: "uint32" },
    { name: "topics", type: "bytes32[]" },
    { name: "data", type: "bytes" },
  ],
} as const;

export const FRAME_ABI = {
  type: "tuple",
  components: [
    { name: "seq", type: "uint64" },
    { name: "srcBlock", type: "uint64" },
    { name: "tapeTime", type: "uint64" },
    { name: "srcTxHash", type: "bytes32" },
    { name: "logs", type: "tuple[]", components: SRC_LOG.components },
  ],
} as const;

export const TICK_ABI = {
  type: "tuple",
  components: [
    { name: "tickNo", type: "uint64" },
    { name: "tapeTime", type: "uint64" },
    { name: "truth", type: "uint256[]" },
  ],
} as const;

export const OPEN_ABI = {
  type: "tuple",
  components: [
    { name: "tapeId", type: "bytes32" },
    { name: "tapeHash", type: "bytes32" },
    { name: "srcChainId", type: "uint256" },
    { name: "srcMorpho", type: "address" },
    { name: "fromBlock", type: "uint64" },
    { name: "toBlock", type: "uint64" },
    { name: "fromTime", type: "uint64" },
    { name: "tickSeconds", type: "uint32" },
    { name: "marketIds", type: "bytes32[3]" },
    { name: "feeWad", type: "uint64[3]" },
    { name: "aaveReserve", type: "address" },
    { name: "aaveReserveFactorBps", type: "uint16" },
    { name: "flags", type: "uint8" },
    { name: "trueUpWad", type: "uint64" },
    { name: "trackingTolWad", type: "uint64" },
    { name: "paceSpeed", type: "uint32" },
    { name: "label", type: "string" },
    { name: "truth0", type: "tuple", components: TICK_ABI.components },
  ],
} as const;

/** The whole encoded tape: abi.encode(OpenParams, Frame[], Tick[], uint64[] probeTimes, uint128[] probeAssets). */
export const TAPE_FILE_ABI = [
  OPEN_ABI,
  { type: "tuple[]", components: FRAME_ABI.components },
  { type: "tuple[]", components: TICK_ABI.components },
  { type: "uint64[]" },
  { type: "uint128[]" },
] as const;

/* ---------------------------------------------------------------- constants (TapeFormat) */

export const TOPIC = {
  SUPPLY: "0xedf8870433c83823eb071d3df1caa8d008f12f6440918c20d75a3602cda30fe0",
  WITHDRAW: "0xa56fc0ad5702ec05ce63666221f796fb62437c32db1aa1aa075fc6484cf58fbf",
  BORROW: "0x570954540bed6b1304a87dfe815a5eda4a648f7097a16240dcd85c9b5fd42a43",
  REPAY: "0x52acb05cebbd3cd39715469f22afbf5a17496295ef3bc9bb5944056c63ccaa09",
  ACCRUE: "0x9d9bd501d0657d7dfe415f779a620a62b78bc508ddc0891fbbd8b7ac0f8fce87",
  LIQUIDATE: "0xa4946ede45d0c6f06a0f5ce92c9ad3b4751452d2fe0e25010783bcab57a67e41",
  AAVE_RDU: "0x804c9b842b2748a22bb64b345453a3de7ca54a6ca45ce00d415894979e22897a",
  TAPE_TICK: "0xa0760130e9c4d07d21bd5a4f2ffa502da29354a73755c68d0bfb746d64e59eab",
} as const satisfies Record<string, Hex>;

export const FLAG = { RUN_DEMAND: 1, TRUE_UP: 2, NULL_VAULT: 4, AAVE_FILTER: 8 } as const;
export const FLAGS_DEFAULT = FLAG.RUN_DEMAND | FLAG.TRUE_UP | FLAG.AAVE_FILTER;
export const MASK_128 = (1n << 128n) - 1n;

/* ---------------------------------------------------------------- hash chain, truth, permutation */

/** keccak256(abi.encode(prev, chainId, txHash, logIndex, topics, data)): TapeFormat.chain. */
export function chainStep(prev: Hex, chainId: bigint, txHash: Hex, logIndex: number, topics: Hex[], data: Hex): Hex {
  return keccak256(
    encodeAbiParameters(
      [{ type: "bytes32" }, { type: "uint256" }, { type: "bytes32" }, { type: "uint256" }, { type: "bytes32[]" }, { type: "bytes" }],
      [prev, chainId, txHash, BigInt(logIndex), topics, data],
    ),
  );
}

export const ZERO32: Hex = `0x${"0".repeat(64)}`;

/** keccak256(abi.encode(prev, uint8(1), tickNo, tapeTime, truth)): TapeFormat.chainTick. */
export function chainTick(prev: Hex, tickNo: bigint, tapeTime: bigint, truth: readonly bigint[]): Hex {
  return keccak256(
    encodeAbiParameters(
      [{ type: "bytes32" }, { type: "uint8" }, { type: "uint64" }, { type: "uint64" }, { type: "uint256[]" }],
      [prev, 1, tickNo, tapeTime, truth],
    ),
  );
}

/** keccak256(abi.encode(prev, uint8(2), seq, srcBlock, tapeTime, srcTxHash)): TapeFormat.chainFrame. */
export function chainFrame(prev: Hex, seq: bigint, srcBlock: bigint, tapeTime: bigint, srcTxHash: Hex): Hex {
  return keccak256(
    encodeAbiParameters(
      [{ type: "bytes32" }, { type: "uint8" }, { type: "uint64" }, { type: "uint64" }, { type: "uint64" }, { type: "bytes32" }],
      [prev, 2, seq, srcBlock, tapeTime, srcTxHash],
    ),
  );
}

/** TapeTick.truth: [srcBlock, id0, tsa0<<128|tba0, id1, ..., id2, ..., liquidityRate<<128|variableBorrowRate]. */
export function truthArray(row: TruthRow, marketIds: readonly Hex[]): bigint[] {
  const out: bigint[] = [BigInt(row.block)];
  for (const id of marketIds) {
    const m = row.markets[id] ?? row.markets[id.toLowerCase()];
    if (!m) throw new Error(`truth row t=${row.t} lacks market ${id}`);
    const tsa = BigInt(m.tsa);
    const tba = BigInt(m.tba);
    if (tsa > MASK_128 || tba > MASK_128) throw new Error("totals exceed uint128");
    out.push(BigInt(id), (tsa << 128n) | tba);
  }
  const lr = BigInt(row.aave?.liquidityRate ?? "0");
  const vbr = BigInt(row.aave?.variableBorrowRate ?? "0");
  out.push(((lr & MASK_128) << 128n) | (vbr & MASK_128));
  return out;
}

/** TapeFormat.tripletOrder: permutation of (0,1,2,3) from uint256(seed) % 24 via the Lehmer code. */
export function tripletOrder(seed: Hex): number[] {
  let idx = BigInt(seed) % 24n;
  const pool = [0, 1, 2, 3];
  const out: number[] = [];
  let fact = 6n;
  for (let n = 4; n > 0; n--) {
    const d = Number(idx / fact);
    idx %= fact;
    out.push(pool.splice(d, 1)[0]);
    if (n - 1 > 0) fact /= BigInt(n - 1);
  }
  return out;
}

export function frameSeed(tapeId: Hex, seq: bigint, txHash: Hex): Hex {
  return keccak256(encodeAbiParameters([{ type: "bytes32" }, { type: "uint64" }, { type: "bytes32" }], [tapeId, seq, txHash]));
}

export function tapeIdOf(name: string): Hex {
  return keccak256(toBytes(name));
}

/* ---------------------------------------------------------------- deterministic PRNG for fixtures */

export function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

/** True when the module at `metaUrl` is the script node was started with (paths may contain spaces). */
export function isMain(metaUrl: string): boolean {
  return process.argv[1] !== undefined && metaUrl === pathToFileURL(resolve(process.argv[1])).href;
}
