// What each panel of the live page shows before any RPC read: deployed or not, and on which chain. A panel whose
// contract is not deployed says so and lists what will appear; it never shows placeholder numbers.

import type { ChainInfo, SiteData, SpikeS02 } from "./site-data.ts";

/** Which Foresight instance a panel shows: FR-MAIN (steers no vault, pokes nothing) or the Mini's FR-LAB. */
export type FrInstance = "main" | "mini";

export type FrPanel =
  | { state: "not-deployed"; instance: FrInstance; label: string; file: string }
  | {
      state: "deployed";
      instance: FrInstance;
      label: string;
      chain: ChainInfo;
      address: `0x${string}`;
      hints: { deployBlock: number | null; lockBlock: number | null };
      /** MAIN-FORWARD's verdict date applies (FR-MAIN only). */
      verdict: boolean;
    };

export function frMainPanel(data: SiteData): FrPanel {
  const label = "Live (mainnet shadow)";
  if (!data.frMain) return { state: "not-deployed", instance: "main", label, file: "reports/deployments/mainnet-reactive.json" };
  return {
    state: "deployed",
    instance: "main",
    label,
    chain: data.chains.reactive,
    address: data.frMain.address,
    hints: { deployBlock: data.frMain.deployBlock, lockBlock: data.frMain.lockBlock },
    verdict: true,
  };
}

export function miniFrPanel(data: SiteData): FrPanel {
  const label = "On-chain replay";
  if (!data.mini.lasna) return { state: "not-deployed", instance: "mini", label, file: "reports/deployments/mini-lasna.json" };
  return {
    state: "deployed",
    instance: "mini",
    label,
    chain: data.chains.lasna,
    address: data.mini.lasna.frLab,
    // The recorded run names the lock's block, so the page reads ConfigLocked there instead of searching for it.
    hints: { deployBlock: null, lockBlock: data.mini.run?.lock.block ?? null },
    verdict: false,
  };
}

export type S02Panel =
  | { state: "no-spike" }
  | { state: "live"; spike: SpikeS02; hasSnapshot: boolean };

export function s02Panel(data: SiteData): S02Panel {
  if (!data.spike) return { state: "no-spike" };
  return { state: "live", spike: data.spike, hasSnapshot: data.s02Snapshot !== null };
}

/** The status rows of the home page, one per label (spec section 11 "Labels"), from what is deployed. */
export interface StatusRow {
  label: "Live (mainnet shadow)" | "On-chain replay" | "On-chain test" | "Foundry" | "Twin";
  key: string;
  /** live: on chain now; ran: ran on chain and is over (the Mini, once reports/mini-onchain.json records its run). */
  state: "live" | "ran" | "partial" | "pending" | "done";
}

/** The Mini's state: ran (its run is recorded), deployed (Lasna side, no run recorded), partial (Base side) or pending. */
function miniStatus(data: SiteData): Pick<StatusRow, "key" | "state"> {
  if (data.mini.lasna && data.mini.run) return { key: "status-mini-ran", state: "ran" };
  if (data.mini.lasna) return { key: "status-mini-deployed", state: "live" };
  if (data.mini.base) return { key: "status-mini-base", state: "partial" };
  return { key: "status-mini-pending", state: "pending" };
}

export function statusRows(data: SiteData): StatusRow[] {
  return [
    { label: "Live (mainnet shadow)", key: data.frMain ? "status-live-deployed" : "status-live-pending", state: data.frMain ? "live" : "pending" },
    { label: "On-chain replay", ...miniStatus(data) },
    { label: "On-chain test", key: data.spike ? "status-s02" : "status-s02-pending", state: data.spike ? "live" : "pending" },
    { label: "Foundry", key: "status-foundry", state: "done" },
    { label: "Twin", key: "status-twin", state: "done" },
  ];
}
