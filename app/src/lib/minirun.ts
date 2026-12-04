// The Mini's recorded loops, checked in the browser: every transaction of the loops the page shows is looked up on its
// own chain (eth_getTransactionReceipt, read-only) and compared with the record: mined, successful, in the recorded
// block. Nothing is signed or sent. The record itself is reports/mini-onchain.json, which `npx tsx ops/mini_loops.ts`
// writes with the full joins (receipt references, payloads); this check only confirms that each transaction is on
// chain as recorded.

import type { Client } from "viem";

import { clientFor, pool } from "./rpc.ts";
import type { ChainInfo, MiniRunLeg } from "./site-data.ts";

/** One raw JSON-RPC call (a viem client's `request`, or a stub in tests). */
export type Rpc = (method: string, params: unknown[]) => Promise<unknown>;

export type LegState = "ok" | "reverted" | "other-block" | "not-found";

export interface LegCheck {
  tx: string;
  chainId: number;
  state: LegState;
  /** The block the chain reports (null when the receipt was not found). */
  block: number | null;
}

/** A raw-request function for a chain's public RPC: the receipt is read as JSON, without viem's formatters. */
export function rpcFor(chain: ChainInfo): Rpc {
  const c: Client = clientFor(chain);
  return (method, params) => c.request({ method, params } as never) as Promise<unknown>;
}

/** Compares one receipt (as the node returns it, or null) with the recorded leg. */
export function judgeReceipt(leg: Pick<MiniRunLeg, "tx" | "chainId" | "block">, receipt: unknown): LegCheck {
  const r = receipt && typeof receipt === "object" ? (receipt as { status?: string; blockNumber?: string }) : null;
  if (!r || typeof r.blockNumber !== "string") return { tx: leg.tx, chainId: leg.chainId, state: "not-found", block: null };
  const block = Number(BigInt(r.blockNumber));
  const state: LegState = r.status !== "0x1" ? "reverted" : block !== leg.block ? "other-block" : "ok";
  return { tx: leg.tx, chainId: leg.chainId, state, block };
}

/**
 * Looks up every distinct transaction of `legs` on its chain (`rpcs` by chain id), at most four at a time, and judges
 * each against the record. A leg whose chain has no RPC is reported not found.
 */
export async function checkLegs(
  legs: Pick<MiniRunLeg, "tx" | "chainId" | "block">[],
  rpcs: Record<number, Rpc | undefined>,
  onProgress?: (done: number, total: number) => void,
): Promise<Map<string, LegCheck>> {
  const seen = new Map<string, Pick<MiniRunLeg, "tx" | "chainId" | "block">>();
  for (const l of legs) if (!seen.has(l.tx.toLowerCase())) seen.set(l.tx.toLowerCase(), l);
  const uniq = [...seen.values()];
  const results = await pool(
    uniq.map((l) => async () => {
      const rpc = rpcs[l.chainId];
      if (!rpc) return judgeReceipt(l, null);
      return judgeReceipt(l, await rpc("eth_getTransactionReceipt", [l.tx]));
    }),
    4,
    (d) => onProgress?.(d, uniq.length),
  );
  return new Map(results.map((c) => [c.tx.toLowerCase(), c]));
}

/** How many of the checked transactions match the record. */
export function tallyChecks(checks: Map<string, LegCheck>): { ok: number; total: number } {
  let ok = 0;
  for (const c of checks.values()) if (c.state === "ok") ok++;
  return { ok, total: checks.size };
}
