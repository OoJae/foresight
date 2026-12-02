// Read-only health check of the lab's reactive contracts (docs/operations.md section 5): for FR-LAB, FR-BASE, RR-AC,
// RR-B and RR-D, the lREACT balance, the debt to the system contract, and the burn rate between two runs. Every value
// is an eth_call or eth_getBalance; nothing is signed or sent.
//
// Why the burn rate matters (docs/reviews/2026-12-review.md): anyone can emit a lab vault's `Withdraw` event with a
// zero-asset withdraw (no token, no share needed), and every such event is a paid reaction of the team RR that
// schedules that vault. A drained RR goes into debt and stops its acks and cron. The alerts below catch it early;
// the runbooks are `RevivableLock.revive{value}` (RR-AC), `depositTo` + `coverDebt()` (RR-B, RR-D, FRs) and
// `fr.rrCall(resume)`.
//
// Usage (every 5 minutes during the official window):
//   npx tsx ops/health.ts --rpc https://lasna-rpc.rnk.dev [--deploy reports/deployments/lab-lasna.json]
//                         [--state reports/tmp/health-state.json]
// Prints one JSON line per contract and exits 1 if any alert fired.

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { createPublicClient, http, type Address } from "viem";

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

export type AlertKind = "DEBT" | "LOW_BALANCE" | "BURN_SPIKE" | "LOW_RUNWAY";

export interface Alert {
  kind: AlertKind;
  detail: string;
}

/** 1 lREACT. */
const UNIT = 10n ** 18n;

/**
 * Defaults per role. A normal RR spends about 1 lREACT over the 75-minute Mini slice (≈ 0.013 per minute); the review's
 * spam PoC cost RR-B 0.0111 lREACT per zero-asset Withdraw at 100 gwei, so 0.1 per minute is about 9 spam events a
 * minute. FRs spend ≈ 0.078 per tick (80 s) plus events.
 */
export const DEFAULTS: Record<"fr" | "rr", Thresholds> = {
  rr: { minBalanceWei: 2n * UNIT, maxBurnWeiPerMin: UNIT / 10n, minRunwayMin: 120 },
  fr: { minBalanceWei: 10n * UNIT, maxBurnWeiPerMin: UNIT / 2n, minRunwayMin: 240 },
};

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
      out.push({ kind: "BURN_SPIKE", detail: `${perMin} wei/min > ${th.maxBurnWeiPerMin}: check vault Withdraw spam` });
    }
    if (perMin > 0n) {
      const runway = Number(cur.balance / perMin);
      if (runway < th.minRunwayMin) out.push({ kind: "LOW_RUNWAY", detail: `${runway} min of balance at this burn` });
    }
  }
  return out;
}

const DEBT_ABI = [
  {
    type: "function",
    name: "debt",
    stateMutability: "view",
    inputs: [{ name: "contract_", type: "address" }],
    outputs: [{ name: "", type: "uint256" }],
  },
] as const;

type Stored = Record<string, { t: number; balance: string; debt: string }>;

function arg(name: string, fallback?: string): string | undefined {
  const i = process.argv.indexOf(`--${name}`);
  return i >= 0 ? process.argv[i + 1] : fallback;
}

async function main(): Promise<void> {
  const rpc = arg("rpc");
  if (!rpc) throw new Error("--rpc <Lasna or Reactive RPC> is required");
  const deployPath = arg("deploy", "reports/deployments/lab-lasna.json")!;
  const statePath = arg("state", "reports/tmp/health-state.json")!;
  const d = JSON.parse(readFileSync(deployPath, "utf8")) as Record<string, Address>;
  const targets: [string, Address | undefined, Thresholds][] = [
    ["FR-LAB", d.frLab, DEFAULTS.fr],
    ["FR-BASE", d.frBase, DEFAULTS.fr],
    ["RR-AC", d.rrAC, DEFAULTS.rr],
    ["RR-B", d.rrB, DEFAULTS.rr],
    ["RR-D", d.rrD, DEFAULTS.rr],
  ];
  const prevState: Stored = existsSync(statePath) ? JSON.parse(readFileSync(statePath, "utf8")) : {};
  const next: Stored = {};
  const pc = createPublicClient({ transport: http(rpc, { timeout: 30_000 }) });
  const t = Math.floor(Date.now() / 1000);
  let alerts = 0;
  for (const [name, addr, th] of targets) {
    if (!addr || /^0x0+$/.test(addr)) continue;
    const [balance, debt] = await Promise.all([
      pc.getBalance({ address: addr }),
      pc.readContract({ address: SYSTEM, abi: DEBT_ABI, functionName: "debt", args: [addr] }),
    ]);
    const cur: Sample = { t, balance, debt };
    const p = prevState[name];
    const prev = p ? { t: p.t, balance: BigInt(p.balance), debt: BigInt(p.debt) } : undefined;
    const a = evaluate(prev, cur, th);
    alerts += a.length;
    next[name] = { t, balance: balance.toString(), debt: debt.toString() };
    console.log(JSON.stringify({ name, address: addr, balance: balance.toString(), debt: debt.toString(), alerts: a }));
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
