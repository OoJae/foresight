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
    hints: { deployBlock: null, lockBlock: null },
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
  state: "live" | "partial" | "pending" | "done";
}

export function statusRows(data: SiteData): StatusRow[] {
  return [
    { label: "Live (mainnet shadow)", key: data.frMain ? "status-live-deployed" : "status-live-pending", state: data.frMain ? "live" : "pending" },
    {
      label: "On-chain replay",
      key: data.mini.lasna ? "status-mini-deployed" : data.mini.base ? "status-mini-base" : "status-mini-pending",
      state: data.mini.lasna ? "live" : data.mini.base ? "partial" : "pending",
    },
    { label: "On-chain test", key: data.spike ? "status-s02" : "status-s02-pending", state: data.spike ? "live" : "pending" },
    { label: "Foundry", key: "status-foundry", state: "done" },
    { label: "Twin", key: "status-twin", state: "done" },
  ];
}
