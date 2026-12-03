// Event decoders for raw eth_getLogs results. S0.2's legs and the joined loop table follow ops/loops.ts exactly
// (src/test/s02.test.ts checks the join against ops/loops.ts on the same legs); the FR decoders read Foresight's own
// events (spec v1.2 section 7.8).

import { decodeEventLog, toEventSelector, type Hex } from "viem";

import { FR_ABI, S02_ABI } from "./abi.ts";
import { committedLanes } from "./lanes.ts";

export interface RawLog {
  address: string;
  topics: readonly Hex[] | Hex[];
  data: Hex;
  blockNumber: bigint | null;
  transactionHash: Hex | null;
}

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                                        S0.2                                                        */
/* ------------------------------------------------------------------------------------------------------------------ */

/** RebalanceProcessed / AckReceived status codes (the team allocator's enum, as ops/loops.ts names them). */
export const STATUS = ["Executed", "NoOp", "Cooldown", "Paused", "UnknownVault", "Failed"] as const;
export const PASSING = new Set<string>(["Executed", "NoOp", "Cooldown"]);
/** SpikePoker's own gate (spec 5.4): it pokes only when the RR is idle. A skip is not a delivery failure. */
export const SKIP_REASON: Record<number, string> = {
  2: "RR read failed",
  3: "RR paused",
  4: "request in flight",
  5: "RR has failures",
  6: "RR has attempts",
  7: "min gap not passed",
  8: "poke reverted",
};

export interface Leg {
  tx: Hex;
  block: bigint;
}
export type S02Event =
  | { kind: "ping"; leg: Leg & { n: bigint } }
  | { kind: "poke"; leg: Leg & { n: bigint } }
  | { kind: "skip"; leg: Leg & { n: bigint; reason: number } }
  | { kind: "request"; leg: Leg & { requestId: bigint } }
  | { kind: "ack"; leg: Leg & { requestId: bigint; status: number } }
  | { kind: "processed"; leg: Leg & { requestId: bigint; status: number; moved: bigint } };

export const S02_TOPICS = {
  ping: toEventSelector("Ping(uint256)"),
  poked: toEventSelector("Poked(uint256)"),
  skipped: toEventSelector("Skipped(uint256,uint8)"),
  requested: toEventSelector("RebalanceRequested(uint256,address,uint64)"),
  ack: toEventSelector("AckReceived(uint256,address,uint64,uint8)"),
  processed: toEventSelector("RebalanceProcessed(address,uint64,uint8,uint256,bytes)"),
} as const;

/** The S0.2 contracts whose logs count; a log from any other address is ignored. */
export interface S02Roles {
  ping: string;
  poker: string;
  rr: string;
  allocator: string;
}

/**
 * One raw log to an S0.2 leg, or null when it is not one of the six events from its expected contract (Ping from
 * SpikePing; Poked and Skipped from SpikePoker; RebalanceRequested and AckReceived from the spike RR;
 * RebalanceProcessed from the team allocator).
 */
export function decodeS02Log(log: RawLog, roles: S02Roles): S02Event | null {
  if (log.blockNumber === null || log.transactionHash === null || log.topics.length === 0) return null;
  const from = log.address.toLowerCase();
  const t0 = log.topics[0];
  const expect: Record<string, string> = {
    [S02_TOPICS.ping]: roles.ping,
    [S02_TOPICS.poked]: roles.poker,
    [S02_TOPICS.skipped]: roles.poker,
    [S02_TOPICS.requested]: roles.rr,
    [S02_TOPICS.ack]: roles.rr,
    [S02_TOPICS.processed]: roles.allocator,
  };
  const want = expect[t0];
  if (!want || want.toLowerCase() !== from) return null;
  let ev: { eventName: string; args: Record<string, unknown> };
  try {
    ev = decodeEventLog({ abi: S02_ABI, topics: log.topics as [Hex, ...Hex[]], data: log.data }) as typeof ev;
  } catch {
    return null;
  }
  const base = { tx: log.transactionHash, block: log.blockNumber };
  const a = ev.args;
  switch (ev.eventName) {
    case "Ping":
      return { kind: "ping", leg: { ...base, n: a.n as bigint } };
    case "Poked":
      return { kind: "poke", leg: { ...base, n: a.n as bigint } };
    case "Skipped":
      return { kind: "skip", leg: { ...base, n: a.n as bigint, reason: Number(a.reason) } };
    case "RebalanceRequested":
      return { kind: "request", leg: { ...base, requestId: a.requestId as bigint } };
    case "AckReceived":
      return { kind: "ack", leg: { ...base, requestId: a.requestId as bigint, status: Number(a.status) } };
    case "RebalanceProcessed":
      return {
        kind: "processed",
        leg: { ...base, requestId: a.requestId as bigint, status: Number(a.status), moved: a.moved as bigint },
      };
    default:
      return null;
  }
}

export interface Legs {
  pings: (Leg & { n: bigint })[];
  pokes: (Leg & { n: bigint })[];
  skips: (Leg & { n: bigint; reason: number })[];
  requests: (Leg & { requestId: bigint })[];
  processed: (Leg & { requestId: bigint; status: number; moved: bigint })[];
  acks: (Leg & { requestId: bigint; status: number })[];
}

export function emptyLegs(): Legs {
  return { pings: [], pokes: [], skips: [], requests: [], processed: [], acks: [] };
}

/** Sorts decoded events into legs (duplicates from overlapping reads are dropped by tx and kind). */
export function collectLegs(events: (S02Event | null)[]): Legs {
  const legs = emptyLegs();
  const seen = new Set<string>();
  for (const e of events) {
    if (!e) continue;
    const key = `${e.kind}:${e.leg.tx}:${"n" in e.leg ? e.leg.n : ""}:${"requestId" in e.leg ? e.leg.requestId : ""}`;
    if (seen.has(key)) continue;
    seen.add(key);
    if (e.kind === "ping") legs.pings.push(e.leg);
    else if (e.kind === "poke") legs.pokes.push(e.leg);
    else if (e.kind === "skip") legs.skips.push(e.leg);
    else if (e.kind === "request") legs.requests.push(e.leg);
    else if (e.kind === "ack") legs.acks.push(e.leg);
    else legs.processed.push(e.leg);
  }
  return legs;
}

export interface Loop {
  n: bigint;
  ping?: Leg & { n: bigint };
  poke?: Leg & { n: bigint };
  skip?: Leg & { n: bigint; reason: number };
  requestId?: bigint;
  processed?: Leg & { requestId: bigint; status: number; moved: bigint };
  ack?: Leg & { requestId: bigint; status: number };
  baseBlocks?: bigint;
  baseSeconds?: number;
  outcome: string;
  pass: boolean;
}

/**
 * ops/loops.ts `joinLoops`, unchanged: one loop per ping. The poke and the RR's request are matched by Lasna
 * transaction hash; the Base callback and the Lasna ack by request id. Request ids whose high bits are not the spike
 * RR's deployment block are another RR's and are ignored.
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

export { tally } from "./tally.ts";

/* ------------------------------------------------------------------------------------------------------------------ */
/*                                                   FR (Foresight)                                                   */
/* ------------------------------------------------------------------------------------------------------------------ */

export type FrEvent =
  | { kind: "TrainStep"; tick: bigint; labels: number; weightsHash: Hex }
  | { kind: "TierChanged"; from: number; to: number; reason: number; ratio: bigint; coverage: bigint; eMin: bigint }
  | { kind: "ConfigLocked"; tierParamsHash: Hex; modelParamsHash: Hex; stateHash: Hex }
  | { kind: "StateInitialized"; stateHash: Hex; modelHash: Hex; weightsHash: Hex }
  | {
      kind: "Committed";
      tick: bigint;
      /** Per active slot: the ensemble's lane (may exceed 2^15) and the published min(lane, 2^15), Q15. */
      slots: { word: bigint; ensQ15: bigint; publishedQ15: bigint }[];
    }
  | { kind: "EnsembleStep"; tick: bigint; hx: bigint[] }
  | { kind: "Scored"; tick: bigint; slot: number; scoreKind: number; y: bigint; committed: bigint; covered: boolean };

/** One raw log of an FR to its event, or null if it is none of the events the page reads. */
export function decodeFrLog(log: Pick<RawLog, "topics" | "data">): FrEvent | null {
  let ev: { eventName: string; args: Record<string, unknown> };
  try {
    ev = decodeEventLog({ abi: FR_ABI, topics: log.topics as [Hex, ...Hex[]], data: log.data }) as typeof ev;
  } catch {
    return null;
  }
  const a = ev.args;
  switch (ev.eventName) {
    case "TrainStep":
      return { kind: "TrainStep", tick: a.tick as bigint, labels: Number(a.labels), weightsHash: a.weightsHash as Hex };
    case "TierChanged":
      return {
        kind: "TierChanged",
        from: Number(a.from),
        to: Number(a.to),
        reason: Number(a.reason),
        ratio: a.ratio as bigint,
        coverage: a.coverage as bigint,
        eMin: a.eMin as bigint,
      };
    case "ConfigLocked":
      return {
        kind: "ConfigLocked",
        tierParamsHash: a.tierParamsHash as Hex,
        modelParamsHash: a.modelParamsHash as Hex,
        stateHash: a.stateHash as Hex,
      };
    case "StateInitialized":
      return {
        kind: "StateInitialized",
        stateHash: a.stateHash as Hex,
        modelHash: a.modelHash as Hex,
        weightsHash: a.weightsHash as Hex,
      };
    case "Committed":
      return {
        kind: "Committed",
        tick: a.tick as bigint,
        slots: (a.committed as bigint[]).map((word) => {
          const l = committedLanes(word);
          return { word, ensQ15: l.pub, publishedQ15: l.published };
        }),
      };
    case "EnsembleStep":
      return { kind: "EnsembleStep", tick: a.tick as bigint, hx: [...(a.hx as bigint[])] };
    case "Scored":
      return {
        kind: "Scored",
        tick: a.tick as bigint,
        slot: Number(a.slot),
        scoreKind: Number(a.kind),
        y: a.y as bigint,
        committed: a.committed as bigint,
        covered: a.covered as boolean,
      };
    default:
      return null;
  }
}
