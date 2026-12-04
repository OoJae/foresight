// The shape of src/generated/site-data.json, written by scripts/build-data.ts from the repo's committed files at build
// time. Everything the pages show that does not come from a live RPC read comes from here.

export type ChainKey = "reactive" | "lasna" | "base" | "baseSepolia";

export interface ChainInfo {
  key: ChainKey;
  id: number;
  name: string;
  /** Public JSON-RPC endpoint read from the browser (null: no reads on this chain). */
  rpc: string | null;
  /** Block explorer base URL, no trailing slash. */
  explorer: string;
  /** eth_getLogs block-range cap of `rpc` (inclusive span). */
  logRange: number;
  /** Native token symbol. */
  token: string;
}

/** FR-MAIN (Reactive mainnet) once reports/deployments/mainnet-reactive.json exists. */
export interface FrMainDeployment {
  address: `0x${string}`;
  /** Optional blocks recorded by the deploy script (saves the page a search). */
  deployBlock: number | null;
  lockBlock: number | null;
  /** ForecastStore on Base (reports/deployments/mainnet-base.json), if deployed. */
  store: `0x${string}` | null;
  file: string;
}

export interface MiniBase {
  file: string;
  vaultA: `0x${string}`;
  vaultB: `0x${string}`;
  allocA: `0x${string}`;
  allocB: `0x${string}`;
  store: `0x${string}`;
  strategy: `0x${string}`;
  equalize: `0x${string}`;
  driver: `0x${string}`;
}

export interface MiniLasna {
  file: string;
  frLab: `0x${string}`;
  rrA: `0x${string}` | null;
  rrB: `0x${string}` | null;
  registry: `0x${string}` | null;
}

/** One transaction of a loop of the Mini's run, as ops/mini_loops.ts recorded it (reports/mini-onchain.json). */
export interface MiniRunLeg {
  /** "origin", "reaction (hop A)", "publish (hop B)", "callback", "ack", "observed by FR-LAB", ... */
  role: string;
  /** 5318007 (Lasna) or 84532 (Base Sepolia). */
  chainId: number;
  tx: `0x${string}`;
  block: number;
  utc: string;
  /** The events the recorder decoded in it, e.g. "TierChanged" or "ForecastAck(5, Stored)". */
  events: string[];
}

export interface MiniRunLoop {
  label: string;
  kind: "publish" | "rebalance";
  legs: MiniRunLeg[];
}

/** One of FR-LAB's skipped pokes (`RRPokeSkipped`), with RR-B's state the block before. */
export interface MiniRunSkip {
  epoch: number;
  reason: string;
  block: number;
  tx: `0x${string}`;
  minGapBlocks: number;
  blocksShort: number;
  lastRunRequest: string;
  lastRunTrigger: string;
  lastRunStatus: string;
}

/** One run of vault B by RR-B (the team's scheduler), as the allocator reported it. */
export interface MiniRunVaultRun {
  requestId: string;
  trigger: string;
  status: string;
  movedTokens: string;
  requestTx: `0x${string}`;
  requestBlock: number;
  callbackTx: `0x${string}`;
  observed: boolean;
}

/**
 * reports/mini-onchain.json (`npx tsx ops/mini_loops.ts`): the Mini's run on Lasna and Base Sepolia, read back without
 * a key. A REPLAY of Ethereum mainnet, not live; no claims. Only the fields the live page shows.
 */
export interface MiniRun {
  file: string;
  /** The record's own label ("On-chain, Mini (DEMO)"); the site shows its spec §11 label, On-chain replay. */
  recordLabel: string;
  lock: { block: number; utc: string; tx: `0x${string}` };
  trace: { events: number; hash: string; foundryEvents: number; foundryHash: string; equal: boolean; firstDifference: number | null };
  summary: { publishLoops: number; publishVerified: number; rebalanceLoops: number; rebalanceVerified: number; reactions: number };
  tape: {
    opened: string;
    closed: string;
    openTx: `0x${string}`;
    closeTx: `0x${string}`;
    ticks: number;
    frames: number;
    hashMatches: boolean;
    scheduleMatches: boolean;
  };
  gate: { from: string; to: string; block: number; utc: string; tx: `0x${string}`; coverage: number } | null;
  pokeSkips: MiniRunSkip[];
  runsB: MiniRunVaultRun[];
  showcase: MiniRunLoop[];
}

/** deploy/mini.json `.tape.window`: the KelpDAO ticks the Mini replays, from the state at the end of fromTick - 1. */
export interface MiniWindow {
  fromTick: number;
  toTick: number;
}

export interface SpikeS02 {
  file: string;
  ping: `0x${string}`;
  poker: `0x${string}`;
  rr: `0x${string}`;
  /** The team allocator the spike RR targets (mini-base.json allocB). */
  allocator: `0x${string}`;
}

/** One leg of an S0.2 loop, as ops/loops.ts writes it (numbers as decimal strings). */
export interface SnapLeg {
  tx: `0x${string}`;
  block: string;
}

export interface SnapLoop {
  n: string;
  ping?: SnapLeg;
  poke?: SnapLeg;
  skip?: SnapLeg & { reason: number };
  requestId?: string;
  processed?: SnapLeg & { status: number; moved: string };
  ack?: SnapLeg & { status: number };
  baseBlocks?: string;
  baseSeconds?: number;
  outcome: string;
  pass: boolean;
}

/** reports/s02-loops.json (`npx tsx ops/loops.ts --json reports/s02-loops.json`). */
export interface S02Snapshot {
  file: string;
  allocator: string;
  rrDeployBlock: string;
  baseHead: string;
  lasnaHead: string;
  /** ops/loops.ts PASS_MARK as written into the file (null in an older snapshot without it). */
  passMark: number | null;
  /** ops/loops.ts `s02Verdict` as written into the file, e.g. "S0.2: pass (10 passing, 10 needed)." (null if absent). */
  verdict: string | null;
  loops: SnapLoop[];
}

/** reports/deployments/spike-o2.json: O2's TickContinue probe on Lasna (run and stopped; a static record). */
export interface SpikeO2 {
  file: string;
  probe: `0x${string}`;
}

export interface DeclareEntry {
  file: string;
  sha256: string;
  createdUtc: string;
  note: string;
  postHoc: boolean;
}

export interface PreregStatus {
  /** docs/PREREG.v1.2.draft.md while it exists. */
  draftFile: string | null;
  draftSha256: string | null;
  /** reports/prereg/v1.2.sha256 after F1. */
  frozenFile: string | null;
  frozenSha256: string | null;
}

export interface WarmstartInstance {
  name: string;
  stateHash: string;
  modelHash: string;
  weightsHash: string;
  hasBoard: boolean;
  freezeBias: boolean;
}

export interface Warmstart {
  file: string;
  instances: WarmstartInstance[];
  modelParamsHash: string;
  tierParamsHash: string;
  seed: string;
  tapeHash: string;
  tapeId: string;
  ticks: number;
  tape: string;
}

/** The hero chart's series in reports/demo/demo.json (key `hero`), written by `make demo` after the PREREG freeze. */
export interface HeroSeries {
  /** Caption label, e.g. the REPLAY sentence of pitch section 4.1. */
  label: string;
  /** "Foundry" (make demo) or "On-chain replay" (the Mini). */
  venue: "Foundry" | "On-chain replay";
  /** The market Equalize allocates into, by its short name. */
  market: string;
  /** Unix seconds of each tick. */
  t: number[];
  /** Actual peak utilization of that market, fraction of 1. */
  uPeak: number[];
  /** The published q90 as the store receives it (min(lane, 1)), fraction of 1. */
  q90: number[];
  /** The network's marginal effect, signed bp (null where undefined). */
  netBp: (number | null)[];
  /** q ensemble minus q tuned rule, signed bp. */
  ensMinusRuleBp: (number | null)[];
  /** Intervals [start, end] (unix seconds) with the gate open. */
  gate: [number, number][];
  /** Vault runs: the team's own trigger or a Foresight poke. */
  runs: { t: number; by: "team" | "foresight"; tx?: string }[];
  /** Other lenders' withdrawals (ETH), the rug along the axis. */
  withdrawals: { t: number; eth: number }[];
  /** Named moments ("Aave at 99%"). */
  markers: { t: number; label: string }[];
}

export interface DemoState {
  file: string;
  present: boolean;
  hero: HeroSeries | null;
  /** Why the file did not yield a chart (empty when it did). */
  problems: string[];
}

export interface ReadmeResults {
  /** The README heading the table sits under. */
  heading: string;
  /** The result label for every row (from the heading's parentheses, e.g. "Twin"). */
  label: string;
  /** HTML of the text before and after the table. */
  before: string;
  after: string;
  /** Header cells (inline HTML), "Label" first. */
  header: string[];
  /** Each body row: its cells' inline HTML joined by " | ", the README's own separator, label first. */
  rows: string[];
}

export interface SiteData {
  schema: 1;
  builtAt: string;
  repoUrl: string | null;
  /** page -> section -> rendered HTML (src/content/*.md). */
  content: Record<string, Record<string, string>>;
  readmeResults: ReadmeResults | null;
  chains: Record<ChainKey, ChainInfo>;
  frMain: FrMainDeployment | null;
  /**
   * The Mini: its deployments, its window, FR-LAB's longest forecast validity (deploy/mini.json `.fr.maxTtl`, s) and
   * its recorded run (reports/mini-onchain.json; null before it ran).
   */
  mini: { base: MiniBase | null; lasna: MiniLasna | null; window: MiniWindow | null; maxTtl: number | null; run: MiniRun | null };
  spike: SpikeS02 | null;
  s02Snapshot: S02Snapshot | null;
  /** O2's probe, from reports/deployments/spike-o2.json (null without the file). */
  o2: SpikeO2 | null;
  declare: DeclareEntry[];
  prereg: PreregStatus;
  warmstart: Warmstart | null;
  demo: DemoState;
}
