// FR-level twin: `make warmstart` replayed in TypeScript (spec-v1.2 10; build plan P3), a cross-check of the Foundry
// warm start (test/integration/WarmStart.t.sol), not the source of its hashes.
//
// The replay is the warm start's, step by step: the lab stack's wiring of FR-LAB (MODEL), FR-BASE (BASELINE) and FR-E
// (TRIGGER) (test/e2e/helpers/LabStack.sol: three slots on the TapeDriver's mainnet-id logs, the TapeTick clock, Aave
// WETH at RF 15%, F_SPLIT | F_SYNTH_INDEX; kind 1 = TAPE; the persistence init with deploy/fr-params.json), then
// TapeDriver.openTape (TapeTick 0), every frame and tick of the prepared july-train tape in `advance` order (a frame's
// logs re-emitted byte-identical, Aave ReserveDataUpdated through the driver's 0.25 pp / 5 min filter), each driver
// step followed by the reactive rounds it causes (hop B, then hop C, on the instance's own TickContinue), then
// FR-LAB.freezeTwin() and exportState() with WarmStart.t.sol's two normalisations (mirrors and Aave u at 0; FR-E
// without a board), then WarmStart.t.sol's install of each file on its own instance: setKind(3, true) -> initState ->
// lockConfig. The result is each instance's stateHash = keccak256(abi.encode(InitState)), modelHash (D30),
// weightsHash, the StateInitialized and ConfigLocked hashes, and the summary.json fields the twin computes, compared
// with reports/warmstart/hashes.json and summary.json; and two event chains per instance, compared with
// test/twin/FRTraceEvents.t.sol's (reports/twin/foundry-events-julytrain-d44.json): the model-path logs (MODEL_EVENTS)
// from openTape to the tape's last advance, and every log of freezeTwin and the install.
//
// Semantics: D44 by default (the chain since D44: scores on min(lane, 2^15), q*_FRZ on the wide grid), compared with
// reports/warmstart (make warmstart rerun on the D44 core). --d43 runs the code as committed at 612bb0c and compares
// with reports/twin/d43-612bb0c (that commit's reports/warmstart files, byte for byte).
//
// Only the routed logs matter to an instance's state: everything else in the lab stack (vaults, allocators, RRs, the
// store and its acks) never writes FR storage that `exportState` reads, and the replay asserts what makes that true in
// Foundry (no handler failed, no hop lost).
//
// Usage: npx tsx twin/warmStart.ts [--tape reports/tmp/p3-july-train] [--expect <dir>]
//          [--d43 | --d44 | --only-score-cap | --only-frz-wide] [--dump <file> --from A --to B] [--write <json>]
//          [--quiet]
//        npx tsx twin/warmStart.ts --check [--write reports/twin/warmstart-check.json]   both modes: every hash,
//          summary.json field, Foundry storage-fixture chain and (d44) Foundry event chain against that mode's
//          reference
//        npx tsx twin/warmStart.ts [--d43] --diff <foundry dump>   first diverging tick, instance and storage word
//        npx tsx twin/warmStart.ts --fixture <foundry dump> --window-to 200 --checkpoints 1280
//          --out reports/twin/foundry-trace-julytrain-d44.json --sources <text>
//        npx tsx twin/warmStart.ts --events-diff <TWIN_EVENTS_OUT>.checkpoints.jsonl   the first driver step whose
//          event chain differs from FRTraceEvents.t.sol's; [--events-dump <file>] writes the twin's checkpoint lines,
//          [--events-detail <file> --from A --to B] every folded log while the last tick played is in [A, B]
//        npx tsx twin/warmStart.ts --events-fixture <TWIN_EVENTS_OUT>
//          --out reports/twin/foundry-events-julytrain-d44.json --sources <text>
// The tape directory is prepare_tape.ts's output, as `make warmstart` makes it:
//   npx tsx script/reproduce/prepare_tape.ts tape/raw/july-train --out reports/tmp/p3-july-train --no-schedule
// A Foundry dump is test/twin/FRTraceWarmStart.t.sol's (TWIN_TRACE=1): the same storage words, one JSON line per tick
// and instance. Foundry's event chains are test/twin/FRTraceEvents.t.sol's (TWIN_EVENTS=1). Exit code 1 when a hash
// or summary field differs from the mode's reference (none for the one-switch diagnostics --only-score-cap and
// --only-frz-wide) or when --diff or --events-diff finds a divergence. --check exits 2, before any replay, when a
// fixture a mode declares (MODES: the storage-dump fixture; d44 also the event fixture) is missing: a check that cannot
// compare a declared chain does not pass.
import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { concat, keccak256, type Hex } from "viem";

import { makeBrain, type Brain } from "./brain.ts";
import {
  EV as EVT,
  FR,
  ForesightReactiveTwin,
  decodeInitState,
  encodeInitState,
  loadBoard,
  modelHashOf,
  modelParamsHash,
  stateHashOf,
  tierParamsHash,
  weightsHash,
  wordsHex,
  type Deployment,
  type Emitted,
  type EnsParams,
  type Env,
  type InitState,
  type LogRecord,
  type ModelParams,
  type TierParams,
} from "./fr.ts";
import * as Q from "./frq.ts";
import { encodeTape, mergeItems, readEncoded, scheduleHash, type EncodedTape } from "../tape/encode_frames.ts";
import { loadRawTape, type Frame, type Tick } from "../tape/tapelib.ts";

export const REPO_ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");

/* ============================================================================================== the lab's constants */

export const LASNA = 5_318_007n;
export const BASE_SEPOLIA = 84_532n;
const LASNA_B0 = 30_000_000n;
const LASNA_BLOCK_MS = 1_083n;
/** LabFixture.AAVE_WETH: the reserve FR-* subscribe to (mainnet WETH, as the tape's `aaveReserve`). */
export const AAVE_WETH = 0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2n;
/** Stand-ins for the Foundry addresses: they only route (emitter of the driver's logs, the store, each instance). */
export const DRIVER = 0xd7e1d7e1d7e1d7e1d7e1d7e1d7e1d7e1d7e1d7e1n;
export const STORE = 0x5707e5707e5707e5707e5707e5707e5707e5707en;
const FR_ADDR = [
  0xf0000000000000000000000000000000000000a1n,
  0xf0000000000000000000000000000000000000a2n,
  0xf0000000000000000000000000000000000000a3n,
];
/** Own adapters (arms B, D, E): lab contract addresses that no mainnet log names as onBehalf. */
const ADAPTER = [
  0xada0000000000000000000000000000000000002n,
  0xada0000000000000000000000000000000000003n,
  0xada0000000000000000000000000000000000001n,
];
const TAPE_FLAG_AAVE_FILTER = 8;
/** script/reproduce/prepare_tape.ts's default --chunks, which make warmstart uses: merged items per Foundry chunk. */
export const PREPARE_TAPE_CHUNK = 250;
/** Data kind 3 (TAPE_TEST): the board the warm-start files are installed under (WarmStart.t.sol, make reproduce). */
const KIND_TAPE_TEST = 3;
const FLAGS_DEFAULT = 1 | 2 | 8;

export const INSTANCES = [
  { key: "frLab", name: "fr-lab", mode: FR.MODE_MODEL },
  { key: "frBase", name: "fr-base", mode: FR.MODE_BASELINE },
  { key: "frE", name: "fr-e", mode: FR.MODE_TRIGGER },
] as const;

/* ================================================================================================ deployment */

/** ForesightDefaults (feature constants, w0, v0) for `mode` and `kind`, with the parameter blocks of `paramsPath`. */
export function deployment(
  mode: number,
  kind: number,
  paramsPath = join(REPO_ROOT, "deploy/fr-params.json"),
): Deployment {
  const j = JSON.parse(readFileSync(paramsPath, "utf8"));
  const b = (v: number | string) => BigInt(v);
  const model: ModelParams = {
    H: Number(j.model.H),
    leakShift: Number(j.model.leakShift),
    etaQ24: b(j.model.etaQ24),
    linEtaQ24: b(j.model.linEtaQ24),
    gammaModelQ24: b(j.model.gammaModelQ24),
    gammaLinQ24: b(j.model.gammaLinQ24),
    gammaCpQ24: b(j.model.gammaCpQ24),
    gammaFrzQ24: b(j.model.gammaFrzQ24),
    handAQ24: b(j.model.handAQ24),
    handBQ24: b(j.model.handBQ24),
  };
  const ens: EnsParams = {
    gammaCp2Q24: b(j.ens.gammaCp2Q24),
    gammaCp3Q24: b(j.ens.gammaCp3Q24),
    gammaEnsQ24: b(j.ens.gammaEnsQ24),
    betaQ24: b(j.ens.betaQ24),
    alphaQ24: b(j.ens.alphaQ24),
  };
  const t = j.tiers;
  const tiers: TierParams = {
    eOpenQ24: b(t.eOpenQ24),
    eCloseQ24: b(t.eCloseQ24),
    dropMaxBps: b(t.dropMaxBps),
    holdTicks: b(t.holdTicks),
    minLabelsPerH: b(t.minLabelsPerH),
    lossMinQ24: b(t.lossMinQ24),
    covOpenLoQ24: b(t.covOpenLoQ24),
    covOpenHiQ24: b(t.covOpenHiQ24),
    covCloseLoQ24: b(t.covCloseLoQ24),
    covCloseHiQ24: b(t.covCloseHiQ24),
    driftTolQ24: b(t.driftTolQ24),
    maxTickGapSecs: b(t.maxTickGapSecs),
  };
  // ForesightDefaults.centreQ24 / invScaleQ24 / w0 / v0 (spec-v1.2 3.1).
  const centreQ24 = [28_416_960n, 33_436_368n, 2822n, 2100n, 1092n, 0n, 0n, 0n, 4008n, 0n];
  const invScaleQ24 = [36_336_118n, 11_171_708n, 87_483_301n, 702_959_546n, 243_004_579n, 0n, 0n, 0n, 337_484_424n, 0n];
  const w0 = [0n, 0n, 0n, 0n, 0x1d8cden, 0xf185a80000000000000000n];
  const v0 = [0x1d8cden, 0xf185a80000000000000000n];
  return { mode, kind, model, tiers, ens, centreQ24, invScaleQ24, w0, v0 };
}

/** The committed brain seed (src/brain/BrainSeed.sol). */
export function brainSeed(): Hex {
  const src = readFileSync(join(REPO_ROOT, "src/brain/BrainSeed.sol"), "utf8");
  return src.match(/BRAIN_SEED = (0x[0-9a-fA-F]{64})/)![1] as Hex;
}

/** One lab instance wired as LabStack._wireFR does (slots, clock, store, Aave, split + synthetic index, RR). */
export function labInstance(
  i: number,
  tapeId: bigint,
  marketIds: readonly bigint[],
  brain: Brain,
  d44: Q.D44 = Q.D44_DEFAULT,
): ForesightReactiveTwin {
  const inst = INSTANCES[i]!;
  const fr = new ForesightReactiveTwin(deployment(inst.mode, 1), FR_ADDR[i]!, brain, { d44 });
  fr.env = { timestamp: 0n, number: LASNA_B0, chainId: LASNA };
  for (let m = 0; m < 3; m++) {
    fr.setSlot(m, {
      chainId: BASE_SEPOLIA,
      emitter: DRIVER,
      marketId: marketIds[m]!,
      publishId: BigInt(0x100 * (i + 1) + m + 1),
      ownAdapter: ADAPTER[i]!,
      accrue: false,
    });
  }
  fr.setClock(FR.CLOCK_TAPE, BASE_SEPOLIA, DRIVER, tapeId);
  fr.setStore(BASE_SEPOLIA, STORE, 600_000n, 20n, 900n);
  fr.setAave(BASE_SEPOLIA, DRIVER, AAVE_WETH, 1500n);
  fr.setFlags(FR.F_SPLIT | FR.F_SYNTH_INDEX);
  fr.setRR(0x77n + BigInt(i), BASE_SEPOLIA, 0x7a0n + BigInt(i), 0xa110n + BigInt(i));
  return fr;
}

/* ================================================================================================ the TapeDriver */

const hexWords = (data: Hex): { data: bigint[]; dataLen: number } => {
  const h = data.slice(2);
  const dataLen = h.length / 2;
  const n = Math.ceil(dataLen / 32);
  const out: bigint[] = [];
  for (let i = 0; i < n; i++) out.push(BigInt("0x" + (h.slice(64 * i, 64 * i + 64).padEnd(64, "0") || "0")));
  return { data: out, dataLen };
};

/** The re-emits of the TapeDriver (its own Aave filter state), as Base Sepolia log records. */
export class DriverTwin {
  private aaveReemitted = 0n;
  private lastAaveEmit = 0n;
  private lastAaveU = 0n;
  constructor(
    readonly tapeId: bigint,
    readonly aaveReserve: bigint,
    readonly rfBps: bigint,
    readonly flags: number,
  ) {}

  private record(topics: bigint[], data: bigint[], dataLen: number): LogRecord {
    return {
      chainId: BASE_SEPOLIA,
      contract: DRIVER,
      topic0: topics[0] ?? 0n,
      topic1: topics[1] ?? 0n,
      topic2: topics[2] ?? 0n,
      topic3: topics[3] ?? 0n,
      data,
      dataLen,
      blockNumber: 0n,
      blockHash: 0n,
      txHash: 0n,
      logIndex: 0n,
    };
  }

  /** TapeTick(tapeId, tickNo, tapeTime, truth): data = abi.encode(uint64, uint256[]). */
  tapeTick(tickNo: bigint, tapeTime: bigint, truth: readonly bigint[]): LogRecord {
    const data = [tapeTime, 64n, BigInt(truth.length), ...truth];
    return this.record([FR.TAPE_TICK, this.tapeId, tickNo], data, 32 * data.length);
  }

  /** TapeDriver._frame: every log with >= 2 topics is re-emitted, Aave updates of the tape's reserve if kept. */
  frame(f: Frame): LogRecord[] {
    const out: LogRecord[] = [];
    for (const lg of f.logs) {
      const topics = lg.topics.map((t) => BigInt(t));
      const { data, dataLen } = hexWords(lg.data);
      if (topics.length >= 2 && topics[0] === FR.AAVE_RDU && (topics[1]! & ((1n << 160n) - 1n)) === this.aaveReserve) {
        if (this.aaveKeep(data, dataLen, f.tapeTime)) out.push(this.record(topics, data, dataLen));
      } else {
        out.push(this.record(topics, data, dataLen));
      }
    }
    return out;
  }

  /** TapeDriver._aaveKeep: re-emit on a >= 0.25 pp move of u or 5 minutes of tape time since the last re-emit. */
  private aaveKeep(data: bigint[], dataLen: number, tapeTime: bigint): boolean {
    if (this.flags & TAPE_FLAG_AAVE_FILTER && dataLen >= 96) {
      const vbr = data[2]!;
      let u = vbr === 0n ? 0n : (data[0]! * Q.WAD * 10_000n) / (vbr * (10_000n - this.rfBps));
      if (u > (1n << 64n) - 1n) u = (1n << 64n) - 1n;
      const last = this.lastAaveU;
      const delta = u > last ? u - last : last - u;
      if (this.aaveReemitted !== 0n && delta < 25n * 10n ** 14n && tapeTime < this.lastAaveEmit + 300n) return false;
      this.lastAaveU = u;
    }
    this.lastAaveEmit = tapeTime;
    this.aaveReemitted += 1n;
    return true;
  }
}

/* ================================================================================================ the replay */

export interface ReplayOptions {
  /** Semantics (default Q.D44_DEFAULT, the chain's since D44; Q.D43 is 612bb0c's). */
  d44?: Q.D44;
  /** Called after every driver step with each instance's new events (before they are folded and dropped). */
  onEvents?: (k: number, events: readonly Emitted[], fr: ForesightReactiveTwin, tick: number) => void;
  /** Per-tick dump (twin/fr.ts dumpLine, the format of test/twin/FRTraceWarmStart.t.sol) for ticks in [from, to]. */
  dump?: (line: string) => void;
  dumpFrom?: bigint;
  dumpTo?: bigint;
  /** Stop after this tick (no freeze, no export). */
  stopAfterTick?: bigint;
  /**
   * Merged items per chunk (prepare_tape.ts --chunks; make warmstart uses the default, 250). Foundry plays the tape
   * chunk by chunk, so a group of one tape time that straddles two chunks is two `advance` calls: the replay does the
   * same. It changes the driver step count only, never what an instance computes (FRTraceEvents.t.sol's checkpoints).
   */
  perChunk?: number;
  /** Called after every step that played a tick, with the instances. */
  onTick?: (tick: bigint, frs: ForesightReactiveTwin[]) => void;
  /**
   * Called after openTape (step 0, tick 0) and after every later driver step that played a tick, with each instance's
   * model-path event chain (FRTraceEvents.t.sol's checkpoints). `tick` is the last tick played so far.
   */
  onEventStep?: (step: number, tick: number, chains: readonly ModelEventChain[]) => void;
  /** Called for every log folded into an instance's model-path event chain (FRTraceEvents.t.sol's detail lines). */
  onModelEvent?: (k: number, step: number, tick: number, e: Emitted, chain: ModelEventChain) => void;
}

export interface InstanceResult {
  key: string;
  name: string;
  mode: number;
  stateHash: Hex;
  modelHash: Hex;
  weightsHash: Hex;
  initState: Hex;
  st: InitState;
  /** keccak chain over every log the instance emitted: h <- keccak256(h || topics || data), from h = 0. */
  traceHash: Hex;
  events: number;
  reactFailed: number;
  learnLost: number;
  scored: number;
  trainSteps: number;
  tierChanges: number;
  /** The tick whose hop B emitted each TierChanged, in order. */
  tierChangeTicks: number[];
  /** WarmStart.t.sol's summary.json fields that the twin computes (see `twinSummary`); null if the run stopped early. */
  summary: Record<string, unknown> | null;
  /** WarmStart.t.sol's install: setKind(3, true) -> initState(file) -> lockConfig; null if the run stopped early. */
  install: InstallResult | null;
  /** The model-path event chain over the window (see MODEL_EVENTS), as test/twin/FRTraceEvents.t.sol folds it. */
  modelEvents: { events: number; hash: Hex; counts: Record<string, number>; notFolded: number };
  /** The chain over every log of FR-LAB's freezeTwin and of the install; null if the run stopped early. */
  installEvents: InstallEvents | null;
}

/** The hashes of StateInitialized and ConfigLocked when the exported file is installed (WarmStart.t.sol). */
export interface InstallResult {
  stateInitialized: { stateHash: Hex; modelHash: Hex; weightsHash: Hex };
  configLocked: { tierParamsHash: Hex; modelParamsHash: Hex; stateHash: Hex };
  /** With a board: exportState right after initState is the file again. */
  fixedPoint: boolean | null;
  /** Every log of the install (setKind, initState, lockConfig), in order. */
  events: Emitted[];
}

export interface ReplayResult {
  tape: string;
  tapeId: Hex;
  ticks: number;
  steps: number;
  instances: InstanceResult[];
  d44: Q.D44;
  ms: number;
}

const hex = (v: bigint): Hex => `0x${Q.u256(v).toString(16).padStart(64, "0")}`;

/* ================================================================================================ the event chains */

/**
 * The model path's events (spec-v1.2 10): every log the twin emits from the tick pipeline, whatever the publish state
 * machine does. The order is that of the counts in an event chain and in test/twin/FRTraceEvents.t.sol. Not on the
 * list: the publish path (PublishRequested, PublishFailed, AckReceived, LateAck, PublishTimedOut, PublishStalled,
 * RRPoked, RRPokeSkipped, PublishReset, the Callback requests) and RebalanceObserved, which the twin does not cover;
 * ReactFailed, which must not occur (the twin does not model the revert reason); the wiring and owner events, which
 * are outside the window.
 */
export const MODEL_EVENTS = [
  { name: "Committed", signature: "Committed(uint64,uint256[])" },
  { name: "EnsembleStep", signature: "EnsembleStep(uint64,uint256[])" },
  { name: "Scored", signature: "Scored(uint64,uint8,uint8,uint64,uint256,bool)" },
  { name: "TierChanged", signature: "TierChanged(uint8,uint8,uint8,uint64,uint64,int64)" },
  { name: "TrainStep", signature: "TrainStep(uint64,uint8,bytes32)" },
  { name: "TickContinue", signature: "TickContinue(uint64,uint8,uint256)" },
  { name: "LabelDropped", signature: "LabelDropped(uint64,bytes32,uint8)" },
  { name: "IntegrityStrike", signature: "IntegrityStrike(uint64,uint8,uint64)" },
  { name: "MirrorDrift", signature: "MirrorDrift(uint64,bytes32,uint128,uint128,uint128,uint128)" },
  { name: "ReorgSuspected", signature: "ReorgSuspected(uint256,uint64,uint32,uint64,uint64)" },
  { name: "LearnLost", signature: "LearnLost(uint64)" },
] as const satisfies readonly { name: keyof typeof EVT; signature: string }[];

const MODEL_INDEX = new Map<bigint, number>(MODEL_EVENTS.map((x, i) => [EVT[x.name], i]));
const EVENT_NAME = new Map<bigint, string>(Object.entries(EVT).map(([k, v]) => [v, k]));

/** One log's step in an event chain: h <- keccak256(h || topic0..topicN || data). */
export const foldLog = (h: Hex, e: Emitted): Hex => keccak256(concat([h, wordsHex(e.topics), wordsHex(e.data)]));

/** The fold of an instance's model-path logs over the window (openTape to the last advance of the tape). */
export class ModelEventChain {
  hash: Hex = hex(0n);
  n = 0;
  readonly counts: number[] = MODEL_EVENTS.map(() => 0);
  /** Folds `e` if it is a model-path event; returns whether it did. */
  add(e: Emitted): boolean {
    const i = MODEL_INDEX.get(e.topics[0]!);
    if (i === undefined) return false;
    this.hash = foldLog(this.hash, e);
    this.n++;
    this.counts[i]!++;
    return true;
  }
  countsByName(): Record<string, number> {
    return Object.fromEntries(MODEL_EVENTS.map((x, i) => [x.name, this.counts[i]!]));
  }
}

/** The fold of every log of freezeTwin and the install (setKind(3, true) -> initState -> lockConfig). */
export interface InstallEvents {
  events: number;
  hash: Hex;
  names: string[];
}

function foldInstall(evs: readonly Emitted[]): InstallEvents {
  let hash = hex(0n);
  for (const e of evs) hash = foldLog(hash, e);
  return { events: evs.length, hash, names: evs.map((e) => EVENT_NAME.get(e.topics[0]!) ?? hex(e.topics[0]!)) };
}

/** A running event chain after a driver step, in test/twin/FRTraceEvents.t.sol's checkpoint line format. */
export const eventCheckpointLine = (step: number, tick: number, k: number, c: ModelEventChain): string =>
  `{"step":${step},"tick":${tick},"fr":${k},"n":${c.n},"h":"${c.hash}"}`;

/** One folded log, in test/twin/FRTraceEvents.t.sol's detail line format. */
export const eventDetailLine = (step: number, tick: number, k: number, e: Emitted, c: ModelEventChain): string =>
  `{"step":${step},"tick":${tick},"fr":${k},"i":${c.n - 1},` +
  `"topics":[${e.topics.map((t) => `"${hex(t)}"`).join(",")}],"data":"${wordsHex(e.data)}","h":"${c.hash}"}`;

/**
 * Folds the instance's new events into its trace hash and counters, then drops them (memory stays flat). The counters
 * are WarmStart.t.sol's `_tally` (which counts the driver steps' events only: `frozen` stops them before freezeTwin).
 * While `windowOn`, the model-path events also go into `modelEvents` (the chain compared with FRTraceEvents.t.sol).
 */
class TraceFold {
  hash: Hex = hex(0n);
  n = 0;
  windowOn = false;
  modelEvents = new ModelEventChain();
  /** In the window, the logs that are not model-path events (the twin emits none: no publish path, no rebalance). */
  notFolded = 0;
  onModelEvent?: (e: Emitted, c: ModelEventChain) => void;
  reactFailed = 0;
  learnLost = 0;
  scored = 0;
  covered = 0;
  dropped = 0;
  strikes = 0;
  trainSteps = 0;
  tierChanges = 0;
  tierChangeTicks: number[] = [];
  tierChangeFrom: number[] = [];
  tierChangeTo: number[] = [];
  tierChangeReason: number[] = [];
  frozen = false;
  fold(fr: ForesightReactiveTwin, tick = -1): void {
    for (const e of fr.events) {
      this.hash = foldLog(this.hash, e);
      this.n++;
      if (this.windowOn) {
        if (this.modelEvents.add(e)) this.onModelEvent?.(e, this.modelEvents);
        else this.notFolded++;
      }
      if (this.frozen) continue;
      const t = e.topics[0];
      if (t === EVT.ReactFailed) this.reactFailed++;
      else if (t === EVT.LearnLost) this.learnLost++;
      else if (t === EVT.Scored) {
        this.scored++;
        if (e.data[3] === 1n) this.covered++;
      } else if (t === EVT.TrainStep) this.trainSteps++;
      else if (t === EVT.LabelDropped) this.dropped++;
      else if (t === EVT.IntegrityStrike) this.strikes++;
      else if (t === EVT.TierChanged) {
        this.tierChanges++;
        this.tierChangeTicks.push(tick);
        this.tierChangeFrom.push(Number(e.data[0]));
        this.tierChangeTo.push(Number(e.data[1]));
        this.tierChangeReason.push(Number(e.data[2]));
      }
    }
    fr.events.length = 0;
  }
}

/**
 * The fields of WarmStart.t.sol's summary.json for one instance that the twin computes, by the same reads: the event
 * tallies of the driver steps, the views tier() / scores() / slotState(m) on the live state after FR-LAB's freezeTwin.
 * `publishes` and `pokes` are left out: they count the publish state machine's events, which the twin does not cover.
 */
function twinSummary(fr: ForesightReactiveTwin, f: TraceFold, openTicks: number): Record<string, unknown> {
  const s = fr.s;
  const c = s.core;
  const sb = s.boards[c.kind]!;
  const b = loadBoard(sb.b);
  const [ratio, cov] = Q.windowStats(sb.window);
  let first = 0;
  let reached = false;
  let earned = false;
  f.tierChangeTo.forEach((to, i) => {
    if (to >= FR.TIER_CALIBRATED && !reached) {
      reached = true;
      first = f.tierChangeTicks[i]!;
    }
    if (to === FR.TIER_EARNED) earned = true;
  });
  const markets: Record<string, unknown> = {};
  (["M1", "M2", "L"] as const).forEach((role, m) => {
    const mk = s.mk[m]!;
    const tw = mk.th;
    markets[role] = {
      marketId: hex(mk.marketId),
      thetaQ24: Array.from({ length: FR.N_THETA }, (_, k) => Number(Q.lane24(tw, 24 * k))),
      hedgeLogWeightsQ24: [0, 1, 2, 3, 4].map((k) => Number(Q.lane32(mk.hx, k))),
      hedgeMixQ15: [0, 1, 2, 3, 4].map((k) => Number(Q.ux(mk.hx, 160 + 16 * k, 16))),
      n: Number(Q.ux(tw, 168, 24)),
      covered: Number(Q.ux(tw, 192, 24)),
    };
  });
  return {
    mode: c.mode,
    kind: c.kind,
    tier: b.tier,
    reason: b.reason,
    holdUntil: Number(b.holdUntil),
    strikes: Number(b.strikes),
    windowCoverageQ24: Number(cov),
    windowRatioPubOverCp1Q24: Number(ratio),
    eMinQ24: Number(b.eMinQ10 << 14n),
    windowLabels: Number((sb.window >> 240n) & 0x7fffn),
    windowCovered: Number((sb.window >> 224n) & 0xffffn),
    boardLabels: Number(b.nLabels),
    boardDropped: Number(b.nDropped),
    blocksDone: Number(b.blocksDone),
    clampHits: Number(b.clampHits),
    scoredLabels: f.scored,
    coveredLabels: f.covered,
    coverageBps: f.scored === 0 ? 0 : Math.floor((f.covered * 10_000) / f.scored),
    labelsDropped: f.dropped,
    integrityStrikes: f.strikes,
    trainSteps: f.trainSteps,
    ticksCalibratedOrAbove: openTicks,
    reachedCalibrated: reached,
    firstCalibratedTick: first,
    reachedEarned: earned,
    tierChangeTick: f.tierChangeTicks,
    tierChangeFrom: f.tierChangeFrom,
    tierChangeTo: f.tierChangeTo,
    tierChangeReason: f.tierChangeReason,
    weightsHash: hex(s.wHash),
    markets,
  };
}

/** summary.json fields WarmStart.t.sol writes that the twin does not compute (the publish state machine's counts). */
export const SUMMARY_NOT_TWINNED = ["publishes", "pokes"] as const;

/**
 * prepare_tape.ts's full-window path without writing files (no depositor schedule): the raw tape's truth rows, the
 * logs after the snapshot block up to the last tick's window, the manifest's block range, then the unchanged encoder.
 * Its tapeHash and scheduleHash equal the prepared directory's (the tests check them against hashes.json).
 */
export function prepareInMemory(rawDir = join(REPO_ROOT, "tape/raw/july-train")): EncodedTape {
  const raw = loadRawTape(rawDir);
  const rows = raw.truth;
  const t0 = rows[0]!;
  const tLast = rows[rows.length - 1]!;
  const tick = raw.manifest.tickSeconds;
  const logs = raw.logs.filter((l) => l.blockNumber > t0.block && l.blockTimestamp <= tLast.t + tick);
  const manifest = { ...raw.manifest, fromBlock: t0.block + 1, toBlock: tLast.block, fromTime: t0.t, toTime: tLast.t };
  // `dir` names no redemptions.jsonl: the encoder then writes an empty probe schedule, as --no-schedule does.
  return encodeTape({ dir: join(rawDir, "__no_schedule__"), manifest, logs, truth: rows }).encoded;
}

/* ================================================================================================ dump lines */

/** F_MATERIAL is bit 5 of the core flags (bits 24..31): bit 29 of the core word. */
const CORE_MATERIAL_BIT = 1n << 29n;

/**
 * A dump line with the core word's F_MATERIAL bit cleared: it depends on `lastQ90`, i.e. on the publish state machine,
 * which the twin does not cover yet. Every other word of the line is compared as is.
 */
export function maskLine(line: string): string {
  const masked = (_m: string, h: string) => `"core":"${hex(BigInt("0x" + h) & ~CORE_MATERIAL_BIT)}"`;
  return line.replace(/"core":"0x([0-9a-f]{64})"/, masked);
}

/** keccak256 of a masked dump line (UTF-8). */
export const lineHash = (line: string): Hex => keccak256(new TextEncoder().encode(maskLine(line)));

/** Running hash over masked dump lines: h <- keccak256(h || lineHash), from h = 0. */
export class LineChain {
  hash: Hex = hex(0n);
  n = 0;
  add(line: string): void {
    this.hash = keccak256(concat([this.hash, lineHash(line)]));
    this.n++;
  }
}

/** Loads a prepared tape directory (prepare_tape.ts output) and checks its schedule hash against its meta file. */
export function loadPreparedTape(dir: string): EncodedTape {
  const path = join(dir, "encoded.hex");
  if (!existsSync(path)) {
    throw new Error(
      `${path} not found: prepare it as make warmstart does, ` +
        `npx tsx script/reproduce/prepare_tape.ts tape/raw/july-train --out ${dir} --no-schedule`,
    );
  }
  const e = readEncoded(path);
  const meta = JSON.parse(readFileSync(join(dir, "encoded.meta.json"), "utf8"));
  if (scheduleHash(e) !== meta.scheduleHash) throw new Error(`${dir}: schedule hash differs from encoded.meta.json`);
  return e;
}

/** The warm start, replayed (see the file header). */
export function replayWarmStart(e: EncodedTape, opts: ReplayOptions = {}): ReplayResult {
  const t0ms = Date.now();
  const d44 = opts.d44 ?? Q.D44_DEFAULT;
  const brain = makeBrain(brainSeed());
  const tapeId = BigInt(e.open.tapeId);
  const marketIds = e.open.marketIds.map((x) => BigInt(x));
  const frs = INSTANCES.map((_, i) => labInstance(i, tapeId, marketIds, brain, d44));
  const folds = frs.map(() => new TraceFold());
  for (let i = 0; i < 3; i++) folds[i]!.fold(frs[i]!); // wiring events (SlotsReset...)
  // WarmStart.t.sol: op.flags = FLAGS_DEFAULT; the driver filters Aave on the open's reserve and reserve factor.
  const driver = new DriverTwin(tapeId, BigInt(e.open.aaveReserve), BigInt(e.open.aaveReserveFactorBps), FLAGS_DEFAULT);
  const startTime = e.open.fromTime - 600n; // LabStack: StackConfig.startTime = fromTime - 10 minutes
  const env = (time: bigint): Env => ({
    timestamp: time,
    number: LASNA_B0 + (time > startTime ? ((time - startTime) * 1000n) / LASNA_BLOCK_MS : 0n),
    chainId: LASNA,
  });

  /** One driver call and the reactive rounds it causes (each instance only ever routes its own TickContinue). */
  const step = (logs: LogRecord[], time: bigint, tick = -1): void => {
    const ev = env(time);
    for (let i = 0; i < 3; i++) {
      const fr = frs[i]!;
      let round = logs;
      for (let r = 0; round.length !== 0 && r < 16; r++) {
        const start = fr.events.length;
        for (const lg of round) {
          if (!fr.subscribed(lg)) continue;
          fr.react({ ...lg, blockNumber: ev.number }, ev);
        }
        const next: LogRecord[] = [];
        for (let k = start; k < fr.events.length; k++) {
          const x = fr.events[k]!;
          if (x.topics[0] !== EVT.TickContinue) continue;
          next.push({
            chainId: LASNA,
            contract: fr.self,
            topic0: x.topics[0]!,
            topic1: x.topics[1]!,
            topic2: x.topics[2]!,
            topic3: 0n,
            data: x.data,
            dataLen: 32 * x.data.length,
            blockNumber: ev.number,
            blockHash: 0n,
            txHash: 0n,
            logIndex: 0n,
          });
        }
        round = next;
      }
      opts.onEvents?.(i, fr.events, fr, tick);
      folds[i]!.fold(fr, tick);
    }
  };

  // The event window opens with openTape (step 0, tick 0) and closes after the tape's last advance (as in
  // FRTraceEvents.t.sol).
  let curStep = 0;
  let curTick = 0;
  const chains = folds.map((f) => f.modelEvents);
  folds.forEach((f, k) => {
    f.windowOn = true;
    if (opts.onModelEvent) f.onModelEvent = (ev, c) => opts.onModelEvent!(k, curStep, curTick, ev, c);
  });

  // openTape: TapeTick 0 with truth0 (the open's other events are not routed to FR).
  const tt0 = e.open.truth0;
  step([driver.tapeTick(0n, tt0.tapeTime, tt0.truth)], e.open.fromTime);
  opts.onEventStep?.(0, 0, chains);
  const dumpTick = (tk: bigint) => {
    if (!opts.dump) return;
    const from = opts.dumpFrom ?? 0n;
    const to = opts.dumpTo ?? (1n << 64n);
    if (tk < from || tk > to) return;
    frs.forEach((fr, k) => opts.dump!(fr.dumpLine(tk, k)));
  };
  dumpTick(0n);

  // advance(): frames and ticks in merge order; every group of items with one tape time within one chunk is one driver
  // call (LabFixture._group over WarmStart.t.sol's playChunk).
  const items = mergeItems(e);
  const perChunk = opts.perChunk ?? PREPARE_TAPE_CHUNK;
  let ticks = 0;
  let steps = 0;
  let stopped = false;
  // WarmStart.t.sol's ticksCalibratedOrAbove: once per driver step that played a tick, if the tier is >= CALIBRATED.
  const openTicks = [0, 0, 0];
  for (let i = 0; i < items.length && !stopped; ) {
    const head = items[i]!;
    const time = head.kind === "frame" ? head.frame.tapeTime : head.tick.tapeTime;
    const logs: LogRecord[] = [];
    const played: bigint[] = [];
    const chunkEnd = Math.min(items.length, (Math.floor(i / perChunk) + 1) * perChunk);
    for (; i < chunkEnd; i++) {
      const it = items[i]!;
      const t = it.kind === "frame" ? it.frame.tapeTime : it.tick.tapeTime;
      if (t !== time) break;
      if (it.kind === "frame") logs.push(...driver.frame(it.frame));
      else {
        logs.push(driver.tapeTick(it.tick.tickNo, it.tick.tapeTime, it.tick.truth));
        played.push(it.tick.tickNo);
      }
    }
    curStep = steps + 1;
    for (const tk of played) if (Number(tk) > curTick) curTick = Number(tk);
    step(logs, time, played.length ? Number(played[played.length - 1]) : -1);
    steps++;
    if (played.length) frs.forEach((fr, k) => fr.s.core.tier >= FR.TIER_CALIBRATED && openTicks[k]!++);
    if (played.length) opts.onEventStep?.(steps, curTick, chains);
    for (const tk of played) {
      ticks++;
      dumpTick(tk);
      opts.onTick?.(tk, frs);
      if (opts.stopAfterTick !== undefined && tk >= opts.stopAfterTick) stopped = true;
    }
  }

  // End of the warm-up (FR-LAB only), then the summary (WarmStart.t.sol: from the live state after the freeze, whose
  // events it does not tally), then exportState with WarmStart.t.sol's normalisations.
  folds.forEach((f) => (f.windowOn = false));
  let summaries: (Record<string, unknown> | null)[] = [null, null, null];
  let frozen: Emitted[] = [];
  if (!stopped) {
    frs[0]!.env = env(e.ticks[e.ticks.length - 1]!.tapeTime);
    folds.forEach((f) => (f.frozen = true));
    frs[0]!.freezeTwin();
    frozen = [...frs[0]!.events];
    folds[0]!.fold(frs[0]!);
    summaries = frs.map((fr, k) => twinSummary(fr, folds[k]!, openTicks[k]!));
  }
  const instances = frs.map((fr, k): InstanceResult => {
    const st = fr.exportState();
    st.tsa = [0n, 0n, 0n, 0n];
    st.tba = [0n, 0n, 0n, 0n];
    st.aaveUQ24 = 0n;
    if (INSTANCES[k]!.mode === FR.MODE_TRIGGER) {
      st.hasBoard = false;
      st.board = { header: 0n, window: 0n, blocks: new Array<bigint>(9).fill(0n) };
    }
    const f = folds[k]!;
    const install = stopped ? null : installAndLock(fr, st);
    return {
      key: INSTANCES[k]!.key,
      name: INSTANCES[k]!.name,
      mode: INSTANCES[k]!.mode,
      stateHash: hex(stateHashOf(st)),
      modelHash: hex(modelHashOf(st)),
      weightsHash: hex(weightsHash(st.w)),
      initState: wordsHex(encodeInitState(st)),
      st,
      traceHash: f.hash,
      events: f.n,
      reactFailed: f.reactFailed,
      learnLost: f.learnLost,
      scored: f.scored,
      trainSteps: f.trainSteps,
      tierChanges: f.tierChanges,
      tierChangeTicks: f.tierChangeTicks,
      summary: summaries[k]!,
      install,
      modelEvents: {
        events: f.modelEvents.n,
        hash: f.modelEvents.hash,
        counts: f.modelEvents.countsByName(),
        notFolded: f.notFolded,
      },
      installEvents: install ? foldInstall([...(k === 0 ? frozen : []), ...install.events]) : null,
    };
  });
  return { tape: e.open.label, tapeId: e.open.tapeId, ticks, steps, instances, d44, ms: Date.now() - t0ms };
}

/**
 * WarmStart.t.sol's install of an exported file on the instance that made it: setKind(3, true) -> initState(file) ->
 * (with a board, exportState is the file again) -> lockConfig; returns the StateInitialized and ConfigLocked hashes.
 */
export function installAndLock(fr: ForesightReactiveTwin, st: InitState): InstallResult {
  const sh = stateHashOf(st);
  const from = fr.events.length;
  fr.setKind(KIND_TAPE_TEST, true);
  fr.initState(sh, st);
  const fixedPoint = st.hasBoard ? stateHashOf(fr.exportState()) === sh : null;
  fr.lockConfig();
  const evs = fr.events.slice(from);
  fr.events.length = 0;
  const si = evs.find((x) => x.topics[0] === EVT.StateInitialized);
  const cl = evs.find((x) => x.topics[0] === EVT.ConfigLocked);
  if (!si || !cl) throw new Error("install: StateInitialized or ConfigLocked missing");
  return {
    stateInitialized: { stateHash: hex(si.data[0]!), modelHash: hex(si.data[1]!), weightsHash: hex(si.data[2]!) },
    configLocked: { tierParamsHash: hex(cl.data[0]!), modelParamsHash: hex(cl.data[1]!), stateHash: hex(cl.data[2]!) },
    fixedPoint,
    events: evs,
  };
}

/** The ConfigLocked hashes of the deployment's parameter blocks (deploy/fr-params.json), as FRConfig computes them. */
export function paramsHashes(paramsPath?: string): { tierParamsHash: Hex; modelParamsHash: Hex } {
  const d = deployment(FR.MODE_MODEL, 1, paramsPath);
  return { tierParamsHash: hex(tierParamsHash(d.tiers)), modelParamsHash: hex(modelParamsHash(d.model, d.ens)) };
}

/* ================================================================================================ comparison */

export interface Expected {
  stateHash: Hex;
  modelHash: Hex;
  weightsHash: Hex;
  initState?: Hex;
}

/** reports/warmstart/hashes.json (and the InitState files beside it) for each instance. */
export function readExpected(dir: string): Record<string, Expected> {
  const h = JSON.parse(readFileSync(join(dir, "hashes.json"), "utf8"));
  const out: Record<string, Expected> = {};
  for (const inst of INSTANCES) {
    const x = h[inst.key];
    const file = join(dir, `${inst.name}.initstate.json`);
    const initState = existsSync(file) ? (JSON.parse(readFileSync(file, "utf8")).initState as Hex) : undefined;
    out[inst.key] = { stateHash: x.stateHash, modelHash: x.modelHash, weightsHash: x.weightsHash, initState };
  }
  return out;
}

/** The first differing InitState fields (by name), for a report when a hash differs. */
export function diffInitState(got: InitState, wantHex: Hex): string[] {
  const words: bigint[] = [];
  const h = wantHex.slice(2);
  for (let i = 0; i < h.length; i += 64) words.push(BigInt("0x" + h.slice(i, i + 64)));
  const want = decodeInitState(words);
  const out: string[] = [];
  const cmp = (name: string, a: readonly bigint[], b: readonly bigint[]) =>
    a.forEach((v, i) => {
      if (v !== b[i]) out.push(`${name}[${i}]: twin ${v} vs foundry ${b[i]}`);
    });
  cmp("w", got.w, want.w);
  cmp("f", got.f, want.f);
  cmp("v", got.v, want.v);
  got.theta.forEach((row, m) => cmp(`theta[${m}]`, row, want.theta[m]!));
  cmp("hedge", got.hedge, want.hedge);
  if (got.freezeBias !== want.freezeBias) out.push(`freezeBias: ${got.freezeBias} vs ${want.freezeBias}`);
  if (got.hasBoard !== want.hasBoard) out.push(`hasBoard: ${got.hasBoard} vs ${want.hasBoard}`);
  cmp("board.header", [got.board.header], [want.board.header]);
  cmp("board.window", [got.board.window], [want.board.window]);
  cmp("board.blocks", got.board.blocks, want.board.blocks);
  return out;
}

/* ================================================================================================ the check */

/** The twin's semantics modes and the reference each is compared with. */
export const MODES = {
  d44: {
    d44: Q.D44_ON,
    expect: "reports/warmstart",
    fixture: "reports/twin/foundry-trace-julytrain-d44.json",
    events: "reports/twin/foundry-events-julytrain-d44.json" as string | null,
    reference:
      "reports/warmstart/{hashes,summary}.json and the three initstate files: make warmstart rerun on the D44 core " +
      "(P4, REPLAY in Foundry)",
  },
  d43: {
    d44: Q.D43,
    expect: "reports/twin/d43-612bb0c",
    fixture: "reports/twin/foundry-trace-julytrain.json",
    events: null as string | null,
    reference:
      "reports/twin/d43-612bb0c: reports/warmstart/{hashes,summary}.json and the three initstate files as committed " +
      "at 612bb0c (D43), byte for byte (git show 612bb0c:reports/warmstart/<file>)",
  },
} as const;
export type ModeName = keyof typeof MODES;

export interface HashCheck {
  twin: string;
  reference: string | null;
  equal: boolean | null;
}

const hc = (twin: string, reference: string | null | undefined): HashCheck => ({
  twin,
  reference: reference ?? null,
  equal: reference == null ? null : twin.toLowerCase() === reference.toLowerCase(),
});

export interface InstanceCheck {
  stateHash: HashCheck;
  modelHash: HashCheck;
  weightsHash: HashCheck;
  initStateBytes: { words: number; equal: boolean | null };
  stateInitialized: { stateHash: HashCheck; modelHash: HashCheck; weightsHash: HashCheck };
  configLocked: { reference: string; tierParamsHash: HashCheck; modelParamsHash: HashCheck; stateHash: HashCheck };
  installFixedPoint: boolean | null;
  /** The twin's own keccak chain over every log the instance emitted, wiring and freeze included (no reference). */
  twinTrace: { traceHash: Hex; events: number };
  /** The model-path event chain and the install chain against FRTraceEvents.t.sol's (null: no events fixture). */
  foundryEvents: EventsCheck | null;
  summary: {
    compared: number;
    equal: number;
    differing: { field: string; twin: unknown; reference: unknown }[];
    notTwinned: string[];
  };
}

export interface EventsCheck {
  window: { events: HashCheck; hash: HashCheck; counts: { equal: boolean; twin: Record<string, number> } };
  install: { events: HashCheck; hash: HashCheck; names: string[] };
  /** Foundry's own integrity: no FR handler failed, no model-path log after the window. */
  foundryReactFailed: number;
  foundryAfterWindow: number;
  /** FR logs in the window that neither side folds: Foundry's publish path; the twin's must be 0. */
  notFolded: { foundry: number; twin: number };
}

export interface ModeCheck {
  mode: ModeName;
  d44: Q.D44;
  reference: string;
  ticks: number;
  ms: number;
  top: Record<string, HashCheck>;
  instances: Record<string, InstanceCheck>;
  foundryTrace: { fixture: string; sources: string; lines: HashCheck; chainHash: HashCheck } | null;
  foundryEvents: { fixture: string; sources: string; window: string; events: string[] } | null;
  allEqual: boolean;
}

/** Leaves of a JSON value by path (arrays are one leaf, compared as JSON). */
function leaves(v: unknown, p = "", out: Record<string, unknown> = {}): Record<string, unknown> {
  if (v && typeof v === "object" && !Array.isArray(v)) {
    for (const [k, x] of Object.entries(v)) leaves(x, p ? `${p}.${k}` : k, out);
  } else out[p] = v;
  return out;
}

/** The twin's summary fields against the reference summary.json's (every field the twin computes). */
export function compareSummary(twin: Record<string, unknown>, ref: Record<string, unknown>): InstanceCheck["summary"] {
  const a = leaves(twin);
  const b = leaves(ref);
  const differing: InstanceCheck["summary"]["differing"] = [];
  let equal = 0;
  for (const k of Object.keys(a)) {
    if (JSON.stringify(a[k]) === JSON.stringify(b[k])) equal++;
    else differing.push({ field: k, twin: a[k], reference: b[k] ?? null });
  }
  const notTwinned = Object.keys(b).filter((k) => !(k in a));
  return { compared: Object.keys(a).length, equal, differing, notTwinned };
}

/**
 * One mode's replay against its reference directory (hashes.json, summary.json, the initstate files) and, when given,
 * the twin's dump chain against a Foundry trace fixture. Every hash the reference holds is compared.
 */
export function checkRun(
  r: ReplayResult,
  e: EncodedTape,
  mode: ModeName,
  expectDir: string,
  dump?: { chain: LineChain; fixture: DumpFixture; path: string },
  events?: { fixture: EventFixture; path: string },
): ModeCheck {
  const h = JSON.parse(readFileSync(join(expectDir, "hashes.json"), "utf8"));
  const sum = JSON.parse(readFileSync(join(expectDir, "summary.json"), "utf8"));
  const want = readExpected(expectDir);
  const ph = paramsHashes();
  const top: Record<string, HashCheck> = {
    tierParamsHash: hc(ph.tierParamsHash, h.tierParamsHash),
    modelParamsHash: hc(ph.modelParamsHash, h.modelParamsHash),
    seed: hc(brainSeed().toLowerCase(), h.seed),
    tapeId: hc(e.open.tapeId, h.tapeId),
    tapeHash: hc(e.open.tapeHash, h.tapeHash),
    tapeScheduleHash: hc(scheduleHash(e), h.tapeScheduleHash),
  };
  const instances: Record<string, InstanceCheck> = {};
  for (const x of r.instances) {
    const w = want[x.key]!;
    const hk = h[x.key];
    const ins = x.install!;
    const cl = hk.configLocked as { tierParamsHash: Hex; modelParamsHash: Hex; stateHash: Hex } | undefined;
    instances[x.key] = {
      stateHash: hc(x.stateHash, w.stateHash),
      modelHash: hc(x.modelHash, w.modelHash),
      weightsHash: hc(x.weightsHash, w.weightsHash),
      initStateBytes: {
        words: (x.initState.length - 2) / 64,
        equal: w.initState === undefined ? null : w.initState.toLowerCase() === x.initState.toLowerCase(),
      },
      stateInitialized: {
        stateHash: hc(ins.stateInitialized.stateHash, w.stateHash),
        modelHash: hc(ins.stateInitialized.modelHash, w.modelHash),
        weightsHash: hc(ins.stateInitialized.weightsHash, w.weightsHash),
      },
      configLocked: {
        reference: cl
          ? "hashes.json <instance>.configLocked (the ConfigLocked event in Foundry)"
          : "no configLocked in this hashes.json: compared with its tierParamsHash, modelParamsHash and the " +
            "instance's stateHash",
        tierParamsHash: hc(ins.configLocked.tierParamsHash, cl ? cl.tierParamsHash : h.tierParamsHash),
        modelParamsHash: hc(ins.configLocked.modelParamsHash, cl ? cl.modelParamsHash : h.modelParamsHash),
        stateHash: hc(ins.configLocked.stateHash, cl ? cl.stateHash : w.stateHash),
      },
      installFixedPoint: ins.fixedPoint,
      twinTrace: { traceHash: x.traceHash, events: x.events },
      foundryEvents: events ? compareEvents(x, events.fixture) : null,
      summary: compareSummary(x.summary!, sum[x.key]),
    };
  }
  const foundryTrace = dump
    ? {
        fixture: dump.path,
        sources: dump.fixture.sources,
        lines: hc(String(dump.chain.n), String(dump.fixture.full.lines)),
        chainHash: hc(dump.chain.hash, dump.fixture.full.chainHash),
      }
    : null;
  const checks: (HashCheck | boolean | null)[] = [...Object.values(top)];
  for (const c of Object.values(instances)) {
    checks.push(c.stateHash, c.modelHash, c.weightsHash, c.initStateBytes.equal, c.installFixedPoint);
    checks.push(...Object.values(c.stateInitialized), c.configLocked.tierParamsHash, c.configLocked.modelParamsHash);
    checks.push(c.configLocked.stateHash, c.summary.differing.length === 0);
    const extra = c.summary.notTwinned.filter((k) => !(SUMMARY_NOT_TWINNED as readonly string[]).includes(k));
    checks.push(extra.length === 0);
  }
  if (foundryTrace) checks.push(foundryTrace.lines, foundryTrace.chainHash);
  for (const c of Object.values(instances)) {
    const v = c.foundryEvents;
    if (!v) continue;
    checks.push(v.window.events, v.window.hash, v.window.counts.equal, v.install.events, v.install.hash);
    checks.push(v.foundryReactFailed === 0, v.foundryAfterWindow === 0, v.notFolded.twin === 0);
  }
  const allEqual = checks.every((c) => c === null || c === true || (typeof c === "object" && c.equal !== false));
  return {
    mode,
    d44: r.d44,
    reference: MODES[mode].reference,
    ticks: r.ticks,
    ms: r.ms,
    top,
    instances,
    foundryTrace,
    foundryEvents: events
      ? {
          fixture: events.path,
          sources: events.fixture.sources,
          window: events.fixture.window,
          events: events.fixture.events.map((x) => x.name),
        }
      : null,
    allEqual,
  };
}

/** One instance's event chains against the Foundry events fixture. */
function compareEvents(x: InstanceResult, fx: EventFixture): EventsCheck {
  const f = fx.instances[x.key]!;
  const ie = x.installEvents!;
  return {
    window: {
      events: hc(String(x.modelEvents.events), String(f.events)),
      hash: hc(x.modelEvents.hash, f.hash),
      counts: { equal: JSON.stringify(x.modelEvents.counts) === JSON.stringify(f.counts), twin: x.modelEvents.counts },
    },
    install: {
      events: hc(String(ie.events), String(f.install.events)),
      hash: hc(ie.hash, f.install.hash),
      names: ie.names,
    },
    foundryReactFailed: f.reactFailed,
    foundryAfterWindow: f.afterWindow,
    notFolded: { foundry: f.notFolded, twin: x.modelEvents.notFolded },
  };
}

/** The fixtures `mode` declares (MODES: its Foundry storage-dump fixture and, d44, its event fixture) that are absent. */
export function missingFixtures(mode: ModeName): string[] {
  const m = MODES[mode];
  return [m.fixture, m.events].filter((p): p is string => p != null && !existsSync(join(REPO_ROOT, p)));
}

/** Why --check refuses a mode whose declared fixtures are absent, and how to get them back. */
export function missingFixturesMessage(mode: ModeName, missing: string[]): string {
  return (
    `twin/warmStart.ts --check (${mode}): the declared Foundry fixture${missing.length > 1 ? "s" : ""} ` +
    `${missing.join(", ")} ${missing.length > 1 ? "are" : "is"} missing, so the chain${missing.length > 1 ? "s" : ""} ` +
    "the mode declares cannot be compared and the check fails. The fixtures are committed in reports/twin/; " +
    "restore them, or regenerate them as the usage at the top of twin/warmStart.ts says (--fixture from " +
    "test/twin/FRTraceWarmStart.t.sol's dump, --events-fixture from test/twin/FRTraceEvents.t.sol's)."
  );
}

/**
 * Replays one mode with the dump chain on and checks it against the mode's reference and Foundry fixture. Throws when
 * a fixture the mode declares is absent (`missingFixtures`): the check never passes without a declared chain.
 */
export function checkMode(e: EncodedTape, mode: ModeName, opts: Pick<ReplayOptions, "onEvents"> = {}): ModeCheck {
  const m = MODES[mode];
  const missing = missingFixtures(mode);
  if (missing.length > 0) throw new Error(missingFixturesMessage(mode, missing));
  const fixturePath = join(REPO_ROOT, m.fixture);
  const fixture = JSON.parse(readFileSync(fixturePath, "utf8")) as DumpFixture;
  const evPath = m.events ? join(REPO_ROOT, m.events) : "";
  const evFixture = evPath ? (JSON.parse(readFileSync(evPath, "utf8")) as EventFixture) : null;
  const chain = new LineChain();
  const r = replayWarmStart(e, { d44: m.d44, dump: (l) => chain.add(l), ...opts });
  return checkRun(
    r,
    e,
    mode,
    join(REPO_ROOT, m.expect),
    { chain, fixture, path: m.fixture },
    evFixture ? { fixture: evFixture, path: m.events! } : undefined,
  );
}

/* ================================================================================================ Foundry dumps */

/** Field-level differences between two dump lines (masked), for the first divergence report. */
export function diffLines(twin: string, foundry: string, max = 12): string[] {
  const flat = (v: unknown, p = "", out: Record<string, string> = {}): Record<string, string> => {
    if (Array.isArray(v)) v.forEach((x, i) => flat(x, `${p}[${i}]`, out));
    else if (v && typeof v === "object") for (const [k, x] of Object.entries(v)) flat(x, p ? `${p}.${k}` : k, out);
    else out[p] = String(v);
    return out;
  };
  const a = flat(JSON.parse(maskLine(twin)));
  const b = flat(JSON.parse(maskLine(foundry)));
  const out: string[] = [];
  for (const k of Object.keys(a)) if (a[k] !== b[k]) out.push(`${k}: twin ${a[k]} vs foundry ${b[k]}`);
  return out.slice(0, max);
}

export interface DumpFixture {
  note: string;
  generator: string;
  sources: string;
  mask: string;
  lineHash: string;
  window: { fromTick: number; toTick: number; lines: number; lineHashes: Hex[] };
  /** The chain hash over every line up to and including tick `toTick` (a cheap prefix check). */
  checkpoints?: { toTick: number; lines: number; chainHash: Hex }[];
  full: { fromTick: number; toTick: number; lines: number; chainHash: Hex };
}

/**
 * The committed fixture from a Foundry dump (test/twin/FRTraceWarmStart.t.sol): line hashes up to `windowTo`, the
 * chain hash at each checkpoint tick, and the chain hash over the whole dump.
 */
export function fixtureFromDump(
  lines: string[],
  windowTo: number,
  sources: string,
  checkpointTicks: number[] = [],
): DumpFixture {
  const chain = new LineChain();
  const hashes: Hex[] = [];
  const checkpoints: { toTick: number; lines: number; chainHash: Hex }[] = [];
  let first = -1;
  let last = -1;
  for (const l of lines) {
    const tk = Number(JSON.parse(l).tick);
    for (const c of checkpointTicks) {
      if (last === c && tk > c) checkpoints.push({ toTick: c, lines: chain.n, chainHash: chain.hash });
    }
    if (first < 0) first = tk;
    last = tk;
    chain.add(l);
    if (tk <= windowTo) hashes.push(lineHash(l));
  }
  for (const c of checkpointTicks) {
    if (last === c) checkpoints.push({ toTick: c, lines: chain.n, chainHash: chain.hash });
  }
  return {
    note:
      "Foundry dump of FR-LAB, FR-BASE and FR-E storage after every july-train tick, replayed exactly as " +
      "make warmstart " +
      "(REPLAY in Foundry, not live). The FR-level twin (twin/warmStart.ts) must produce the same lines.",
    generator:
      "TWIN_TRACE=1 TWIN_TRACE_TO=<last tick> forge test --match-path test/twin/FRTraceWarmStart.t.sol, then " +
      "npx tsx twin/warmStart.ts --fixture <dump> --window-to <tick> --out <this file>",
    sources,
    mask:
      "core word bit 29 (F_MATERIAL) cleared on both sides: it depends on lastQ90, i.e. the publish state machine, " +
      "not twinned yet",
    lineHash:
      "keccak256 of the masked line (UTF-8); chainHash: h <- keccak256(h || lineHash), from h = 0, over every line",
    window: { fromTick: first, toTick: windowTo, lines: hashes.length, lineHashes: hashes },
    ...(checkpoints.length ? { checkpoints } : {}),
    full: { fromTick: first, toTick: last, lines: chain.n, chainHash: chain.hash },
  };
}

/** test/twin/FRTraceEvents.t.sol's result (TWIN_EVENTS_OUT), per instance. */
interface FoundryEventsInstance {
  events: number;
  hash: Hex;
  counts: Record<string, number>;
  reactFailed: number;
  notFolded: number;
  afterWindow: number;
  install: InstallEvents;
}

/** The committed events fixture: FRTraceEvents.t.sol's result, its checkpoints at a few ticks, and how it was made. */
export interface EventFixture {
  note: string;
  generator: string;
  sources: string;
  fold: string;
  window: string;
  notFolded: string;
  install: string;
  events: { name: string; signature: string; topic0: Hex }[];
  tape: { tapeId: Hex; tapeHash: Hex; ticks: number; steps: number; lastTick: number };
  instances: Record<string, FoundryEventsInstance>;
  /** The chains after the step that played `tick`: `steps` driver steps, `events` logs folded so far. */
  checkpoints: { tick: number; step: number; instances: Record<string, { events: number; hash: Hex }> }[];
}

export const EVENT_FIXTURE_TEXT = {
  fold:
    "per instance, from h = 0: h <- keccak256(h || topic0 || ... || topicN || data) over the instance's logs of the " +
    "listed events, in emission order (the emitter is not hashed: the per-instance fold separates the instances)",
  window:
    "openTape (TapeTick 0 and every reaction it causes) through the tape's last advance() call and its reactions; " +
    "the wiring before it and closeTape after it are outside",
  notFolded:
    "FR logs in the window that are not on the list: the publish path (PublishRequested, AckReceived, RRPoked, " +
    "RRPokeSkipped, PublishTimedOut, LateAck, PublishStalled, PublishFailed, the Callback requests) and " +
    "RebalanceObserved, which the twin does not cover; counted on the Foundry side, never folded. ReactFailed must " +
    "be 0.",
  install:
    "after the window: FR-LAB.freezeTwin(), then each instance's normalised exportState() installed on itself " +
    "(setKind(3, true) -> initState -> lockConfig, WarmStart.t.sol's order); every FR log of those calls, folded the " +
    "same way into a second chain per instance",
};

/** The ticks whose event-chain checkpoints go into the committed fixture (200 and 1280: the default vitest replays). */
export const EVENT_CHECKPOINT_TICKS = [200, 1000, 1280, 2000, 3000, 4000, 5000];

/** The committed events fixture from FRTraceEvents.t.sol's result and checkpoint lines. */
export function eventFixtureFrom(
  result: {
    tapeId: Hex;
    tapeHash: Hex;
    ticks: number;
    steps: number;
    lastTick: number;
    events: string[];
    instances: Record<string, FoundryEventsInstance>;
  },
  checkpointLines: string[],
  sources: string,
  ticks: number[],
): EventFixture {
  const names = MODEL_EVENTS.map((x) => x.name as string);
  if (JSON.stringify(result.events) !== JSON.stringify(names)) {
    throw new Error(`the Foundry event list ${result.events.join(",")} is not MODEL_EVENTS`);
  }
  const at = new Map<number, EventFixture["checkpoints"][number]>();
  for (const l of checkpointLines) {
    const j = JSON.parse(l) as { step: number; tick: number; fr: number; n: number; h: Hex };
    if (!ticks.includes(j.tick)) continue;
    const c = at.get(j.tick) ?? { tick: j.tick, step: j.step, instances: {} };
    c.instances[INSTANCES[j.fr]!.key] = { events: j.n, hash: j.h };
    at.set(j.tick, c);
  }
  return {
    note:
      "Foundry reference for the FR twin's event chains (spec-v1.2 10): july-train replayed exactly as make " +
      "warmstart replays it (REPLAY in Foundry, not live), the model-path logs of FR-LAB, FR-BASE and FR-E folded " +
      "per instance. twin/warmStart.ts --check must give the same chains.",
    generator:
      "TWIN_EVENTS=1 forge test --match-path test/twin/FRTraceEvents.t.sol --gas-limit 100000000000000, then " +
      "npx tsx twin/warmStart.ts --events-fixture <TWIN_EVENTS_OUT> --out <this file> --sources <text>",
    sources,
    ...EVENT_FIXTURE_TEXT,
    events: MODEL_EVENTS.map((x) => ({ name: x.name, signature: x.signature, topic0: hex(EVT[x.name]) })),
    tape: {
      tapeId: result.tapeId,
      tapeHash: result.tapeHash,
      ticks: result.ticks,
      steps: result.steps,
      lastTick: result.lastTick,
    },
    instances: Object.fromEntries(
      Object.entries(result.instances).map(([k, x]) => [
        k,
        {
          ...x,
          install: {
            ...x.install,
            names: x.install.names.map((nm) => (nm.startsWith("0x") ? (EVENT_NAME.get(BigInt(nm)) ?? nm) : nm)),
          },
        },
      ]),
    ),
    checkpoints: [...at.values()].sort((a, b) => a.tick - b.tick),
  };
}

const readLines = (path: string): string[] => readFileSync(path, "utf8").split("\n").filter((l) => l.length > 0);

/* ================================================================================================ CLI */

/** Prints one mode's check (hashes, install, summary, Foundry chain) and returns whether everything compared is equal. */
function printCheck(c: ModeCheck): boolean {
  const tag = (x: HashCheck) => (x.equal === null ? "" : x.equal ? " (equal)" : ` (DIFFERS: reference ${x.reference})`);
  console.log(`  mode ${c.mode} ${JSON.stringify(c.d44)}: ${c.ticks} ticks, ${c.ms} ms`);
  console.log(`  reference: ${c.reference}`);
  for (const [k, x] of Object.entries(c.top)) console.log(`    ${k} ${x.twin}${tag(x)}`);
  for (const [key, x] of Object.entries(c.instances)) {
    console.log(`    ${key}: stateHash ${x.stateHash.twin}${tag(x.stateHash)}`);
    console.log(`    ${" ".repeat(key.length)}  modelHash ${x.modelHash.twin}${tag(x.modelHash)}`);
    console.log(`    ${" ".repeat(key.length)}  weightsHash ${x.weightsHash.twin}${tag(x.weightsHash)}`);
    const ib = x.initStateBytes.equal === null ? "no file" : x.initStateBytes.equal ? "equal" : "DIFFER";
    const si = Object.values(x.stateInitialized).every((v) => v.equal !== false) ? "equal" : "DIFFER";
    const cl = [x.configLocked.tierParamsHash, x.configLocked.modelParamsHash, x.configLocked.stateHash];
    const cls = cl.every((v) => v.equal !== false) ? "equal" : "DIFFER";
    console.log(
      `    ${" ".repeat(key.length)}  InitState bytes ${ib} (${x.initStateBytes.words} words); StateInitialized ${si}; ` +
        `ConfigLocked ${cls}; install fixed point ${x.installFixedPoint}`,
    );
    const sm = x.summary;
    console.log(
      `    ${" ".repeat(key.length)}  summary.json: ${sm.equal} of ${sm.compared} fields equal; not twinned: ` +
        `${sm.notTwinned.join(", ") || "none"}`,
    );
    for (const d of sm.differing.slice(0, 8)) {
      console.log(`      ${d.field}: twin ${JSON.stringify(d.twin)} vs ${JSON.stringify(d.reference)}`);
    }
    const v = x.foundryEvents;
    if (v) {
      const pad = " ".repeat(key.length);
      const counts = v.window.counts.equal ? "counts equal" : "COUNTS DIFFER";
      const w = v.window;
      const ins = v.install;
      const chain = `chain ${w.hash.twin}${tag(w.hash)}`;
      console.log(`    ${pad}  model-path events: ${w.events.twin} logs (${counts}), ${chain}`);
      console.log(`    ${pad}  install events: ${ins.events.twin} logs, chain ${ins.hash.twin}${tag(ins.hash)}`);
    }
  }
  if (c.foundryTrace) {
    const f = c.foundryTrace;
    const chain = `chain ${f.chainHash.twin}${tag(f.chainHash)}`;
    console.log(`    Foundry trace (${f.fixture}): ${f.lines.twin} lines, ${chain}`);
  }
  if (c.foundryEvents) console.log(`    Foundry event chains: ${c.foundryEvents.fixture}`);
  console.log(c.allEqual ? "  every compared hash and field is equal" : "  MISMATCH");
  return c.allEqual;
}

function main(argv: string[]): number {
  let tapeDir = join(REPO_ROOT, "reports/tmp/p3-july-train");
  let expectDir = "";
  let mode: ModeName | "only-score-cap" | "only-frz-wide" = "d44";
  let check = false;
  let dumpFile = "";
  let diffFile = "";
  let fixtureIn = "";
  let fixtureOut = "";
  let windowTo = 200;
  let checkpoints: number[] = [];
  let sources = "";
  let from = 0n;
  let to = 1n << 64n;
  let write = "";
  let quiet = false;
  let eventsFixtureIn = "";
  let eventsDump = "";
  let eventsDetail = "";
  let eventsDiff = "";
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]!;
    const next = () => argv[++i]!;
    if (a === "--tape") tapeDir = resolve(next());
    else if (a === "--expect") expectDir = resolve(next());
    else if (a === "--d44") mode = "d44";
    else if (a === "--d43") mode = "d43";
    else if (a === "--only-score-cap") mode = "only-score-cap";
    else if (a === "--only-frz-wide") mode = "only-frz-wide";
    else if (a === "--check") check = true;
    else if (a === "--dump") dumpFile = resolve(next());
    else if (a === "--diff") diffFile = resolve(next());
    else if (a === "--fixture") fixtureIn = resolve(next());
    else if (a === "--out") fixtureOut = resolve(next());
    else if (a === "--window-to") windowTo = Number(next());
    else if (a === "--checkpoints") checkpoints = next().split(",").map(Number);
    else if (a === "--sources") sources = next();
    else if (a === "--from") from = BigInt(next());
    else if (a === "--to") to = BigInt(next());
    else if (a === "--write") write = resolve(next());
    else if (a === "--quiet") quiet = true;
    else if (a === "--events-fixture") eventsFixtureIn = resolve(next());
    else if (a === "--events-dump") eventsDump = resolve(next());
    else if (a === "--events-detail") eventsDetail = resolve(next());
    else if (a === "--events-diff") eventsDiff = resolve(next());
    else throw new Error(`unknown argument ${a}`);
  }
  const d44: Q.D44 =
    mode === "only-score-cap"
      ? { scoreCap: true, frzWide: false }
      : mode === "only-frz-wide"
        ? { scoreCap: false, frzWide: true }
        : MODES[mode].d44;

  // A Foundry dump into a committed fixture (no replay).
  if (fixtureIn) {
    if (!fixtureOut || !sources) throw new Error("--fixture needs --out <file> and --sources <text>");
    const fx = fixtureFromDump(readLines(fixtureIn), windowTo, sources, checkpoints);
    mkdirSync(dirname(fixtureOut), { recursive: true });
    writeFileSync(fixtureOut, JSON.stringify(fx, null, 2) + "\n");
    const w = `${fx.window.lines} line hashes (ticks ${fx.window.fromTick}-${windowTo})`;
    const cp = (fx.checkpoints ?? []).map((c) => `tick ${c.toTick}: ${c.lines} lines`).join(", ");
    console.log(`fixture: ${w}, chain over ${fx.full.lines} lines${cp ? `, checkpoints ${cp}` : ""} -> ${fixtureOut}`);
    return 0;
  }

  // FRTraceEvents.t.sol's result into the committed events fixture (no replay).
  if (eventsFixtureIn) {
    if (!fixtureOut || !sources) throw new Error("--events-fixture needs --out <file> and --sources <text>");
    const ticks = checkpoints.length ? checkpoints : EVENT_CHECKPOINT_TICKS;
    const result = JSON.parse(readFileSync(eventsFixtureIn, "utf8"));
    const fx = eventFixtureFrom(result, readLines(`${eventsFixtureIn}.checkpoints.jsonl`), sources, ticks);
    mkdirSync(dirname(fixtureOut), { recursive: true });
    writeFileSync(fixtureOut, JSON.stringify(fx, null, 2) + "\n");
    const per = Object.entries(fx.instances).map(([k, x]) => `${k} ${x.events} logs ${x.hash}`);
    console.log(`events fixture: ${per.join("; ")}; ${fx.checkpoints.length} checkpoints -> ${fixtureOut}`);
    return 0;
  }

  // --check, before the tape is even read: every fixture each mode declares must be there (a missing one fails the
  // check; it is never skipped).
  if (check) {
    let absent = false;
    for (const m of ["d44", "d43"] as const) {
      const missing = missingFixtures(m);
      if (missing.length === 0) continue;
      console.error(missingFixturesMessage(m, missing));
      absent = true;
    }
    if (absent) return 2;
  }

  const e = loadPreparedTape(tapeDir);

  // --events-dump / --events-detail / --events-diff: the model-path event chains, in FRTraceEvents.t.sol's line
  // formats (checkpoints after every step that played a tick; with --events-detail every folded log in [from, to]).
  if (eventsDump || eventsDetail || eventsDiff) {
    for (const f of [eventsDump, eventsDetail]) {
      if (!f) continue;
      mkdirSync(dirname(f), { recursive: true });
      writeFileSync(f, "");
    }
    const ref = eventsDiff ? readLines(eventsDiff) : [];
    let compared = 0;
    let first = "";
    const r = replayWarmStart(e, {
      d44,
      onEventStep: (step, tick, chains) =>
        chains.forEach((c, k) => {
          const l = eventCheckpointLine(step, tick, k, c);
          if (eventsDump) appendFileSync(eventsDump, l + "\n");
          if (!eventsDiff || compared >= ref.length) return;
          const want = ref[compared++]!;
          if (!first && want !== l) first = `twin ${l}\n  foundry ${want}`;
        }),
      onModelEvent: eventsDetail
        ? (k, step, tick, ev, c) => {
            if (BigInt(tick) >= from && BigInt(tick) <= to) {
              appendFileSync(eventsDetail, eventDetailLine(step, tick, k, ev, c) + "\n");
            }
          }
        : undefined,
      stopAfterTick: eventsDetail && !eventsDump && !eventsDiff && to < 1n << 63n ? to : undefined,
    });
    for (const x of r.instances) {
      const m = x.modelEvents;
      console.log(`  ${x.key}: ${m.events} model-path logs, chain ${m.hash}`);
      const ie = x.installEvents;
      if (ie) console.log(`  ${" ".repeat(x.key.length)}  install: ${ie.events} logs, chain ${ie.hash}`);
    }
    if (eventsDiff) {
      if (first) {
        console.log(`twin (${mode}) vs Foundry event checkpoints: first difference (of ${compared}):\n  ${first}`);
        console.log("  then --events-detail <file> --from <tick - 1> --to <tick> on both sides; diff them sorted");
        return 1;
      }
      console.log(`twin (${mode}) vs Foundry event checkpoints: ${compared} of ${ref.length} lines, all equal`);
      return compared === ref.length ? 0 : 1;
    }
    return 0;
  }

  // --check: both modes, every hash, against each mode's reference and Foundry fixture.
  if (check) {
    const out = write || join(REPO_ROOT, "reports/twin/warmstart-check.json");
    const modes = (["d44", "d43"] as const).map((m) => {
      const c = checkMode(e, m);
      if (!quiet) printCheck(c);
      return c;
    });
    const report = {
      note:
        "twin/warmStart.ts --check: make warmstart replayed by the FR-level twin (TypeScript, spec-v1.2 10) in both " +
        "semantics modes, every hash compared with that mode's Foundry reference. REPLAY of july-train, not live. " +
        "d44 (the default; spec D44, POST HOC, disclosed) scores min(lane, 2^15) and puts q*_FRZ on the wide grid; " +
        "d43 is the code as committed at 612bb0c. equal: null means the reference holds no such value. The tape " +
        "hashes come from tape/encode_frames.ts and the seed from src/brain/BrainSeed.sol, not from the FR twin; " +
        "summary.json's publishes and pokes count the publish state machine's events, which the twin does not cover. " +
        "foundryEvents (d44 only): the twin's keccak chain over each instance's model-path logs (MODEL_EVENTS: no " +
        "publish path, no RebalanceObserved) from openTape to the tape's last advance, and over every log of " +
        "freezeTwin and the install, against test/twin/FRTraceEvents.t.sol's on the same replay. The publish path is " +
        "not twinned, so spec 10's R12 stays open.",
      generator: "npx tsx twin/warmStart.ts --check",
      tape: e.open.label,
      allEqual: modes.every((c) => c.allEqual),
      // `ms` is left out so that the file is the same on every run.
      modes: Object.fromEntries(modes.map((c) => [c.mode, { ...c, ms: undefined }])),
    };
    mkdirSync(dirname(out), { recursive: true });
    writeFileSync(out, JSON.stringify(report, null, 2) + "\n");
    if (!quiet) console.log(`wrote ${out}`);
    return report.allEqual ? 0 : 1;
  }

  if (dumpFile) {
    mkdirSync(dirname(dumpFile), { recursive: true });
    writeFileSync(dumpFile, "");
  }
  // --diff: every twin line against the Foundry dump's line at the same position; the first divergence is reported.
  const foundry = diffFile ? readLines(diffFile) : [];
  let compared = 0;
  let firstDiff: string[] | null = null;
  let firstAt = "";
  const onLine = (l: string) => {
    if (dumpFile) appendFileSync(dumpFile, l + "\n");
    if (!diffFile || compared >= foundry.length) return;
    const f = foundry[compared++]!;
    if (!firstDiff && maskLine(l) !== maskLine(f)) {
      const j = JSON.parse(l);
      firstAt = `tick ${j.tick}, instance ${INSTANCES[j.fr]!.key}`;
      firstDiff = diffLines(l, f);
    }
  };
  const lastDiffTick = diffFile && foundry.length ? BigInt(JSON.parse(foundry[foundry.length - 1]!).tick) : undefined;
  const r = replayWarmStart(e, {
    d44,
    dump: dumpFile || diffFile ? onLine : undefined,
    dumpFrom: from,
    dumpTo: to,
    stopAfterTick:
      lastDiffTick !== undefined && lastDiffTick < BigInt(e.ticks.length)
        ? lastDiffTick
        : dumpFile && to < 1n << 63n
          ? to
          : undefined,
  });
  if (diffFile) {
    if (firstDiff) {
      console.log(`twin (${mode}) vs Foundry dump: first divergence at ${firstAt} (of ${compared} lines compared)`);
      for (const d of firstDiff as string[]) console.log(`  ${d}`);
      return 1;
    }
    const n = `${compared} of ${foundry.length} lines compared`;
    console.log(`twin (${mode}) vs Foundry dump: ${n}, every word equal (F_MATERIAL masked)`);
    if (compared !== foundry.length) return 1;
    if (lastDiffTick !== undefined && lastDiffTick < BigInt(e.ticks.length)) return 0;
  }
  if (r.instances[0]!.install === null) return 0; // stopped early: nothing exported
  const refDir = expectDir || (mode === "d44" || mode === "d43" ? join(REPO_ROOT, MODES[mode].expect) : "");
  if (!quiet) console.log(`twin warm start: ${r.tape}, ${r.ticks} ticks, driver steps ${r.steps}, ${r.ms} ms`);
  let ok = true;
  if (refDir && existsSync(join(refDir, "hashes.json"))) {
    const c = checkRun(r, e, mode as ModeName, refDir);
    ok = quiet ? c.allEqual : printCheck(c);
  } else if (!quiet) {
    console.log(`  semantics ${JSON.stringify(d44)} (a one-switch diagnostic: no reference)`);
    for (const x of r.instances) {
      console.log(`  ${x.key}: stateHash ${x.stateHash} modelHash ${x.modelHash} weightsHash ${x.weightsHash}`);
    }
  }
  if (write) {
    const report = {
      note:
        "twin/warmStart.ts: make warmstart replayed by the FR-level twin (TypeScript, spec-v1.2 10). REPLAY, not live.",
      tape: r.tape,
      tapeId: r.tapeId,
      ticks: r.ticks,
      mode,
      d44: r.d44,
      ...Object.fromEntries(
        r.instances.map((x) => [
          x.key,
          {
            stateHash: x.stateHash,
            modelHash: x.modelHash,
            weightsHash: x.weightsHash,
            traceHash: x.traceHash,
            events: x.events,
            install: x.install,
            summary: x.summary,
          },
        ]),
      ),
    };
    mkdirSync(dirname(write), { recursive: true });
    writeFileSync(write, JSON.stringify(report, null, 2) + "\n");
  }
  return ok ? 0 : 1;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  process.exit(main(process.argv.slice(2)));
}
