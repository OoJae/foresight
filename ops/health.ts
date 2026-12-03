// Read-only health check of the reactive contracts (docs/operations.md section 5; build plan P5 L4). For every FR and
// team RR named in a deployment file (FR-LAB, FR-BASE, FR-E, FR-MAIN; RR-AC, RR-B, RR-D, RR-E), the balance, the debt
// to the system contract and the burn rate between two runs; and, for every FR, a scan of the transactions sent to it
// for an `rrCall` (or `acceptRrOwnership` / `setRR`) inside a window (red-team J17, PREREG D-8: after `lockConfig`
// nobody can open the gate, but the owner can still call the RR it owns; any such call in a window is reported, and
// zero are expected). Every value is eth_call, eth_getBalance or eth_getBlockByNumber; nothing is signed or sent.
//
// Burn baselines (spec-v1.2 9.3, 100 gwei x (gas + 100k) per reaction; docs/operations.md 0.3):
//   FR-LAB   ≈ 0.099 lREACT per 80-s tick (three hops, no publish)       → ≈ 0.074 a minute
//   FR-BASE  ≈ 0.033 / FR-E ≈ 0.032 per tick (one hop)                     → ≈ 0.025 / 0.024 a minute
//   FR-MAIN  ≈ 119 REACT a day (Cron100 ticks + Morpho and Aave events)    → ≈ 0.083 a minute
// BURN_SPIKE fires above SPIKE_FACTOR x baseline (lab FRs 4x: Morpho events cluster at a crunch on top of the ticks,
// and the Mini's estimate averages ≈ 1.8x the tick-only burn; FR-MAIN 3x: its baseline already counts events, and
// anyone can make dust Morpho events on M1/M2/L, each a paid reaction). LOW_BALANCE fires below RUNWAY_MIN minutes of
// baseline burn (lab FRs 2 h, FR-MAIN one day: time to acquire REACT). RRs keep v1.1's absolute thresholds
// (zero-asset Withdraw spam, docs/reviews/2026-12-review.md).
//
// Usage (every 5 minutes during a window; one RPC per run, so the lab and FR-MAIN run separately):
//   npx tsx ops/health.ts --rpc https://lasna-rpc.rnk.dev --deploy reports/deployments/mini-lasna.json
//   npx tsx ops/health.ts --rpc https://mainnet-rpc.rnk.dev --deploy reports/deployments/mainnet-reactive.json \
//     --state reports/tmp/health-main.json
//   options: [--state reports/tmp/health-state.json] [--window <fromBlock>[:<toBlock>]] [--lookback 100]
//            [--max-blocks 2000] [--no-scan]
// Without --window an FR's calls count from its `ConfigLocked` block (configLocked() = true; a lock older than the scan
// makes every scanned block count; an unlocked FR is still in setup and is not watched). Prints one JSON line
// per contract and one for the scan, and exits 1 if any alert fired.

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { createPublicClient, http, parseAbiItem, toFunctionSelector, type Address, type Hex } from "viem";

import { isMain } from "../tape/tapelib.ts";

/** The Reactive system contract (Lasna and mainnet): `debt(address)`. */
export const SYSTEM: Address = "0x8888888888888888888888888888888888888888";

export interface Sample {
  /** Unix seconds. */
  t: number;
  balance: bigint;
  debt: bigint;
}

export interface Thresholds {
  /** Alert below this balance (wei). */
  minBalanceWei: bigint;
  /** Alert when the burn per minute since the last sample exceeds this (wei per minute). */
  maxBurnWeiPerMin: bigint;
  /** Alert when the balance at the current burn lasts fewer minutes than this. */
  minRunwayMin: number;
}

export type AlertKind = "DEBT" | "LOW_BALANCE" | "BURN_SPIKE" | "LOW_RUNWAY" | "RR_CALL";

export interface Alert {
  kind: AlertKind;
  detail: string;
}

/** 1 lREACT (or REACT). */
const UNIT = 10n ** 18n;

/** The lab's tape tick and FR-MAIN's Cron100 period are both ≈ 80 s (spec-v1.2 5.3; 1,067 Cron100 ticks a day). */
export const TICK_SECONDS = 80n;

/** Spec-v1.2 9.3 per-tick burns (wei). */
export const PER_TICK_WEI = {
  frLab: (99n * UNIT) / 1000n,
  frBase: (33n * UNIT) / 1000n,
  frE: (32n * UNIT) / 1000n,
} as const;

/** FR-MAIN per day, ticks and events (spec-v1.2 9.3, 9.4: ≈ 103 + ≈ 16). */
export const FR_MAIN_PER_DAY_WEI = 119n * UNIT;

/** The normal burn, wei per minute: the BURN_SPIKE and LOW_BALANCE baseline. */
export const BASELINE_WEI_PER_MIN = {
  frLab: (PER_TICK_WEI.frLab * 60n) / TICK_SECONDS,
  frBase: (PER_TICK_WEI.frBase * 60n) / TICK_SECONDS,
  frE: (PER_TICK_WEI.frE * 60n) / TICK_SECONDS,
  frMain: FR_MAIN_PER_DAY_WEI / 1440n,
} as const;

export type FrRole = keyof typeof BASELINE_WEI_PER_MIN;
export type Role = FrRole | "rr";

export const SPIKE_FACTOR: Record<FrRole, bigint> = { frLab: 4n, frBase: 4n, frE: 4n, frMain: 3n };
export const RUNWAY_MIN: Record<FrRole, number> = { frLab: 120, frBase: 120, frE: 120, frMain: 1440 };

/** An FR's thresholds from its baseline: spike at factor x baseline; low balance below runwayMin of baseline burn. */
export function frThresholds(baselineWeiPerMin: bigint, spikeFactor: bigint, runwayMin: number): Thresholds {
  return {
    minBalanceWei: baselineWeiPerMin * BigInt(runwayMin),
    maxBurnWeiPerMin: baselineWeiPerMin * spikeFactor,
    minRunwayMin: runwayMin,
  };
}

/**
 * Thresholds per role. A normal RR spends about 1 lREACT over a Mini window (≈ 0.013 per minute); the review's spam
 * PoC cost RR-B 0.0111 lREACT per zero-asset Withdraw at 100 gwei, so 0.1 per minute is about 9 spam events a minute.
 */
export const ROLES: Record<Role, Thresholds> = {
  frLab: frThresholds(BASELINE_WEI_PER_MIN.frLab, SPIKE_FACTOR.frLab, RUNWAY_MIN.frLab),
  frBase: frThresholds(BASELINE_WEI_PER_MIN.frBase, SPIKE_FACTOR.frBase, RUNWAY_MIN.frBase),
  frE: frThresholds(BASELINE_WEI_PER_MIN.frE, SPIKE_FACTOR.frE, RUNWAY_MIN.frE),
  frMain: frThresholds(BASELINE_WEI_PER_MIN.frMain, SPIKE_FACTOR.frMain, RUNWAY_MIN.frMain),
  rr: { minBalanceWei: 2n * UNIT, maxBurnWeiPerMin: UNIT / 10n, minRunwayMin: 120 },
};

/** v1.1 names, kept for callers: `fr` is FR-LAB's. */
export const DEFAULTS: Record<"fr" | "rr", Thresholds> = { fr: ROLES.frLab, rr: ROLES.rr };

/** The alerts for one contract, from its previous and current samples. Pure: unit-tested in ops/health.test.ts. */
export function evaluate(prev: Sample | undefined, cur: Sample, th: Thresholds): Alert[] {
  const out: Alert[] = [];
  if (cur.debt > 0n) out.push({ kind: "DEBT", detail: `debt ${cur.debt} wei: reactions stopped; depositTo + coverDebt` });
  if (cur.balance < th.minBalanceWei) {
    out.push({ kind: "LOW_BALANCE", detail: `balance ${cur.balance} < ${th.minBalanceWei} wei` });
  }
  if (prev && cur.t > prev.t) {
    // Spent = balance drop + new debt (a contract in debt keeps paying into its debt). A top-up reads as no burn.
    const drop = prev.balance > cur.balance ? prev.balance - cur.balance : 0n;
    const newDebt = cur.debt > prev.debt ? cur.debt - prev.debt : 0n;
    const spent = drop + newDebt;
    const perMin = (spent * 60n) / BigInt(cur.t - prev.t);
    if (perMin > th.maxBurnWeiPerMin) {
      out.push({
        kind: "BURN_SPIKE",
        detail: `${perMin} wei/min > ${th.maxBurnWeiPerMin}: event spam (vault Withdraw for an RR, dust Morpho events for an FR)?`,
      });
    }
    if (perMin > 0n) {
      const runway = Number(cur.balance / perMin);
      if (runway < th.minRunwayMin) out.push({ kind: "LOW_RUNWAY", detail: `${runway} min of balance at this burn` });
    }
  }
  return out;
}

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                                     TARGETS                                                        */
/* ------------------------------------------------------------------------------------------------------------------ */

export interface Target {
  name: string;
  address: Address;
  role: Role;
}

/** Deployment-file keys (reports/deployments/*-lasna.json, mainnet-reactive.json) and their roles. */
export const KEYS: readonly (readonly [key: string, name: string, role: Role])[] = [
  ["frLab", "FR-LAB", "frLab"],
  ["frBase", "FR-BASE", "frBase"],
  ["frE", "FR-E", "frE"],
  ["frMain", "FR-MAIN", "frMain"],
  ["rrAC", "RR-AC", "rr"],
  ["rrB", "RR-B", "rr"],
  ["rrD", "RR-D", "rr"],
  ["rrE", "RR-E", "rr"],
];

/** The contracts a deployment file names (zero addresses and absent keys skipped). */
export function targetsOf(d: Record<string, unknown>): Target[] {
  const out: Target[] = [];
  for (const [key, name, role] of KEYS) {
    const a = d[key];
    if (typeof a !== "string" || !/^0x[0-9a-fA-F]{40}$/.test(a) || /^0x0{40}$/.test(a)) continue;
    out.push({ name, address: a as Address, role });
  }
  return out;
}

export const isFr = (r: Role): r is FrRole => r !== "rr";

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                        J17: CALLS THAT REACH THE OWNED RR                                          */
/* ------------------------------------------------------------------------------------------------------------------ */

/** FR functions through which the owner reaches the team RR it owns (ForesightReactive.sol, OWNER section). */
export const RR_FUNCTIONS: Record<string, string> = {
  [toFunctionSelector("rrCall(bytes,uint256)")]: "rrCall",
  [toFunctionSelector("acceptRrOwnership()")]: "acceptRrOwnership",
  [toFunctionSelector("setRR(address,uint256,address,address)")]: "setRR",
};

/** Inner calls worth naming in the alert (team ReallocationReactive and its Ownable). */
const INNER: Record<string, string> = Object.fromEntries(
  [
    "pause()",
    "resume()",
    "acceptOwnership()",
    "transferOwnership(address)",
    "addVault(uint256,address,(uint64,uint64,uint64,uint8,uint64,uint256))",
    "removeVault(uint256,address)",
    "setAllocator(uint256,address)",
    "watchMarket(uint256,address,address,bytes32)",
    "unwatchMarket(uint256,address,address,bytes32)",
    "coverDebt()",
  ].map((s) => [toFunctionSelector(s), s]),
);

export interface TxLite {
  hash: Hex;
  from: Address;
  to: Address | null;
  input: Hex;
  blockNumber: bigint;
}

export interface FrWatch {
  name: string;
  owner: Address;
  /** The window for this FR: [fromBlock, toBlock]; toBlock undefined = open; fromBlock undefined = not in a window. */
  fromBlock?: bigint;
  toBlock?: bigint;
}

/** The inner selector of rrCall(bytes data, uint256 value): the first 4 bytes of `data`. */
export function innerSelector(input: Hex): Hex | undefined {
  // selector (4) | offset (32) | value (32) | at offset: length (32) | data
  const hex = input.slice(2);
  if (hex.length < 8 + 64 * 3 + 8) return undefined;
  const at = 8 + Number(BigInt("0x" + hex.slice(8, 8 + 64))) * 2;
  if (hex.length < at + 64 + 8) return undefined;
  const len = Number(BigInt("0x" + hex.slice(at, at + 64)));
  if (len < 4) return undefined;
  return ("0x" + hex.slice(at + 64, at + 64 + 8)) as Hex;
}

/** RR_CALL alerts for the transactions sent to a watched FR inside its window. Pure: unit-tested. */
export function rrCallAlerts(txs: readonly TxLite[], watch: ReadonlyMap<string, FrWatch>): Alert[] {
  const out: Alert[] = [];
  for (const tx of txs) {
    if (!tx.to) continue;
    const w = watch.get(tx.to.toLowerCase());
    if (!w || w.fromBlock === undefined) continue;
    if (tx.blockNumber < w.fromBlock || (w.toBlock !== undefined && tx.blockNumber > w.toBlock)) continue;
    const fn = RR_FUNCTIONS[tx.input.slice(0, 10).toLowerCase()];
    if (!fn) continue;
    const byOwner = tx.from.toLowerCase() === w.owner.toLowerCase();
    let what = fn;
    if (fn === "rrCall") {
      const sel = innerSelector(tx.input);
      what = `rrCall(${sel ? (INNER[sel] ?? sel) : "?"})`;
    }
    out.push({
      kind: "RR_CALL",
      detail:
        `${w.name}: ${what} at block ${tx.blockNumber} tx ${tx.hash} from ${tx.from}` +
        (byOwner ? " (the owner: report it, J17 / PREREG D-8)" : " (not the owner: it reverts)"),
    });
  }
  return out;
}

/** `--window a[:b]` → { fromBlock: a, toBlock: b }. */
export function parseWindow(s: string | undefined): { fromBlock?: bigint; toBlock?: bigint } | undefined {
  if (!s) return undefined;
  const m = /^(\d+)(?::(\d+))?$/.exec(s.trim());
  if (!m) throw new Error("--window <fromBlock>[:<toBlock>]");
  return { fromBlock: BigInt(m[1]), toBlock: m[2] !== undefined ? BigInt(m[2]) : undefined };
}

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                                       MAIN                                                         */
/* ------------------------------------------------------------------------------------------------------------------ */

const DEBT_ABI = [
  {
    type: "function",
    name: "debt",
    stateMutability: "view",
    inputs: [{ name: "contract_", type: "address" }],
    outputs: [{ name: "", type: "uint256" }],
  },
] as const;

const CONFIG_LOCKED = parseAbiItem("event ConfigLocked(bytes32 tierParamsHash, bytes32 modelParamsHash, bytes32 stateHash)");

const FR_ABI = [
  { type: "function", name: "owner", stateMutability: "view", inputs: [], outputs: [{ name: "", type: "address" }] },
  { type: "function", name: "configLocked", stateMutability: "view", inputs: [], outputs: [{ name: "", type: "bool" }] },
] as const;

interface Stored {
  samples: Record<string, { t: number; balance: string; debt: string }>;
  /** Last block scanned for J17, per chain id. */
  scanned: Record<string, string>;
}

function arg(name: string, fallback?: string): string | undefined {
  const i = process.argv.indexOf(`--${name}`);
  return i >= 0 ? process.argv[i + 1] : fallback;
}

function loadState(path: string): Stored {
  if (!existsSync(path)) return { samples: {}, scanned: {} };
  const j = JSON.parse(readFileSync(path, "utf8"));
  // v1.1 files hold the samples at the top level.
  return j.samples ? { samples: j.samples, scanned: j.scanned ?? {} } : { samples: j, scanned: {} };
}

async function main(): Promise<void> {
  const rpc = arg("rpc");
  if (!rpc) throw new Error("--rpc <Lasna or Reactive RPC> is required");
  const deployPath = arg("deploy", "reports/deployments/lab-lasna.json")!;
  const statePath = arg("state", "reports/tmp/health-state.json")!;
  const targets = targetsOf(JSON.parse(readFileSync(deployPath, "utf8")) as Record<string, unknown>);
  const prevState = loadState(statePath);
  const next: Stored = { samples: { ...prevState.samples }, scanned: { ...prevState.scanned } };
  const pc = createPublicClient({ transport: http(rpc, { timeout: 30_000, retryCount: 3 }) });
  const t = Math.floor(Date.now() / 1000);
  let alerts = 0;

  for (const { name, address, role } of targets) {
    const [balance, debt] = await Promise.all([
      pc.getBalance({ address }),
      pc.readContract({ address: SYSTEM, abi: DEBT_ABI, functionName: "debt", args: [address] }),
    ]);
    const cur: Sample = { t, balance, debt };
    const p = prevState.samples[name];
    const prev = p ? { t: p.t, balance: BigInt(p.balance), debt: BigInt(p.debt) } : undefined;
    const a = evaluate(prev, cur, ROLES[role]);
    alerts += a.length;
    next.samples[name] = { t, balance: balance.toString(), debt: debt.toString() };
    console.log(JSON.stringify({ name, role, address, balance: balance.toString(), debt: debt.toString(), alerts: a }));
  }

  // J17: calls that reach an owned RR, inside the window.
  const frs = targets.filter((x) => isFr(x.role));
  if (frs.length > 0 && !process.argv.includes("--no-scan")) {
    const chainId = String(await pc.getChainId());
    const latest = await pc.getBlockNumber();
    const lookback = BigInt(arg("lookback", "100")!);
    const maxBlocks = BigInt(arg("max-blocks", "2000")!);
    const last = next.scanned[chainId];
    let from = last !== undefined ? BigInt(last) + 1n : latest > lookback ? latest - lookback : 0n;
    if (latest >= from && latest - from + 1n > maxBlocks) from = latest - maxBlocks + 1n; // the gap is reported below
    const explicit = parseWindow(arg("window"));
    const watch = new Map<string, FrWatch>();
    for (const f of frs) {
      const [owner, locked] = await Promise.all([
        pc.readContract({ address: f.address, abi: FR_ABI, functionName: "owner" }),
        pc.readContract({ address: f.address, abi: FR_ABI, functionName: "configLocked" }),
      ]);
      const w: FrWatch = explicit ? { name: f.name, owner, ...explicit } : { name: f.name, owner };
      if (!explicit && locked) {
        // The window opens at lockConfig: its block if it falls in this scan, else every scanned block counts.
        const logs = await pc.getLogs({ address: f.address, event: CONFIG_LOCKED, fromBlock: from, toBlock: latest });
        w.fromBlock = logs.length > 0 ? logs[0].blockNumber : 0n;
      }
      watch.set(f.address.toLowerCase(), w);
    }
    const txs: TxLite[] = [];
    for (let b = from; b <= latest; b += 8n) {
      const span: bigint[] = [];
      for (let k = b; k < b + 8n && k <= latest; k++) span.push(k);
      const blocks = await Promise.all(span.map((n) => pc.getBlock({ blockNumber: n, includeTransactions: true })));
      for (const blk of blocks) {
        for (const tx of blk.transactions) {
          txs.push({ hash: tx.hash, from: tx.from, to: tx.to ?? null, input: tx.input, blockNumber: blk.number });
        }
      }
    }
    const a = rrCallAlerts(txs, watch);
    alerts += a.length;
    const gap = last !== undefined && from > BigInt(last) + 1n ? from - BigInt(last) - 1n : 0n;
    console.log(
      JSON.stringify({
        name: "J17 scan",
        chainId,
        fromBlock: from.toString(),
        toBlock: latest.toString(),
        unscannedGap: gap.toString(),
        frs: frs.map((f) => f.name),
        alerts: a,
      }),
    );
    if (latest >= from) next.scanned[chainId] = latest.toString();
  }

  mkdirSync(dirname(statePath), { recursive: true });
  writeFileSync(statePath, JSON.stringify(next, null, 2) + "\n");
  process.exitCode = alerts > 0 ? 1 : 0;
}

if (isMain(import.meta.url)) {
  main().catch((e) => {
    console.error(e);
    process.exitCode = 2;
  });
}
