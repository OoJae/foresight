// FR-level twin (spec-v1.2 10, R12): one ForesightReactive instance as a TypeScript state machine, mirroring the
// Solidity of src/reactive (612bb0c plus the D44 core) function by function (ForesightReactive.react/_classify/
// _admit/dispatch, Mirror, ForesightTick, ForesightScore, ForesightAdmin, ForesightState, ForesightViews.exportState).
// Storage is kept as the same uint256 words (core, flow, theta, hx, ring, board, window, shadow, blocks, lanes), so a
// state can be compared word for word with the contract's storage (test/twin/FRTraceWarmStart.t.sol dumps the same
// words).
//
// Covered: the event path (Morpho, Aave), the clock (TapeTick truth or cron), the three hops (A: close, step,
// predict, commit, ring; B: mature, FROZEN, the seven losses and ACI, coverage counters, Hedge, blocks, e-process,
// tiers, F_MATERIAL; C: NLMS and wHash), the dedup cursor, the rollback of a failed handler, and the state-changing
// owner functions (setSlot, resetSlots, setClock, setAave, setStore, setFlags, setKind, setTierParams,
// setModelParams, setEnsParams, initState, freezeTwin, exportState, lockConfig with its ConfigLocked hashes). Not
// covered yet (no exported state depends on them): the publish state machine after hop B (_afterTick/_publish/
// _onAck/_poke), so `lastQ90` stays 0 and the F_MATERIAL bit of the core word is computed against it; the views
// (predictNow and the others).
//
// D44 (`opts.d44`) is on by default, as the Solidity since D44; `{ d44: Q.D43 }` runs the code as committed at 612bb0c.
// See twin/frq.ts.
import { keccak256, toBytes, type Hex } from "viem";

import * as B from "./brain.ts";
import * as Q from "./frq.ts";

/* ================================================================================================ constants (FR) */

const t0 = (sig: string): bigint => BigInt(keccak256(toBytes(sig)));

export const FR = {
  MORPHO_SUPPLY: 0xedf8870433c83823eb071d3df1caa8d008f12f6440918c20d75a3602cda30fe0n,
  MORPHO_WITHDRAW: 0xa56fc0ad5702ec05ce63666221f796fb62437c32db1aa1aa075fc6484cf58fbfn,
  MORPHO_BORROW: 0x570954540bed6b1304a87dfe815a5eda4a648f7097a16240dcd85c9b5fd42a43n,
  MORPHO_REPAY: 0x52acb05cebbd3cd39715469f22afbf5a17496295ef3bc9bb5944056c63ccaa09n,
  MORPHO_ACCRUE: 0x9d9bd501d0657d7dfe415f779a620a62b78bc508ddc0891fbbd8b7ac0f8fce87n,
  MORPHO_LIQUIDATE: 0xa4946ede45d0c6f06a0f5ce92c9ad3b4751452d2fe0e25010783bcab57a67e41n,
  AAVE_RDU: 0x804c9b842b2748a22bb64b345453a3de7ca54a6ca45ce00d415894979e22897an,
  TAPE_TICK: 0xa0760130e9c4d07d21bd5a4f2ffa502da29354a73755c68d0bfb746d64e59eabn,
  FORECAST_ACK: 0x851ff6b28768713261ceeaa4ec99abd41eb1988dba525563e7d70d8530011b07n,
  REBALANCE_PROCESSED: 0xee0cdc0224e2552ddce10a6ae9c2ddaeb2f930a1a53410bcc7592be71bd79396n,
  TICK_CONTINUE_V12: 0x2bdc423aeed6d55a8f12a627db5bfa1137312ef81a22ac54c46e9c421d474f78n,
  CRON_EMITTER: 0xfffffffn,
  CRON: [
    0xf02d6ea5c22a71cffe930a4523fcb4f129be6c804db50e4202fb4e0b07ccb514n,
    0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687n,
    0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70n,
    0xe20b31294d84c3661ddc8f423abb9c70310d0cf172aa2714ead78029b325e3f4n,
    0xd214e1d84db704ed42d37f538ea9bf71e44ba28bc1cc088b2f5deca654677a56n,
  ],
  IGNORE: 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313adn,
  MODE_MODEL: 0,
  MODE_BASELINE: 1,
  MODE_TRIGGER: 2,
  CLOCK_NONE: 0,
  CLOCK_CRON: 1,
  CLOCK_TAPE: 2,
  N_KINDS: 4,
  F_SPLIT: 1,
  F_SYNTH_INDEX: 2,
  F_KEEPER: 4,
  F_PAUSED: 8,
  F_FREEZE_BIAS: 16,
  F_MATERIAL: 32,
  F_LEARN_DUE: 64,
  HOP_B: 1n,
  HOP_LEARN: 2n,
  MAX_SLOTS: 4,
  MIN_H: 4,
  MAX_H: 16,
  RING: 17,
  BLOCK_LABELS: 64n,
  WINDOW_BLOCKS: 8,
  BLOCK_RING: 9,
  DELTA_Q90_WAD: 2n * 10n ** 16n,
  PUBLISH_GAS: 600_000n,
  RING_TICK_SHIFT: 160n,
  RING_EMPTY: 0xffffffn,
  STRATUM_HIGH_U: 1n << 184n,
  STRATUM_BIG_FLOW: 1n << 185n,
  X_IN_RING: 0x8000n,
  FEAT_MASK: ((1n << 80n) - 1n) | (0xffffn << 128n),
  TH_ESN: 0,
  TH_CP1: 1,
  TH_LIN: 2,
  TH_FRZ: 3,
  TH_CP2: 4,
  TH_CP3: 5,
  TH_ENS: 6,
  N_THETA: 7,
  TIER_CLOSED: 0,
  TIER_CALIBRATED: 1,
  TIER_EARNED: 2,
  R_OK: 0,
  R_INTEGRITY: 1,
  R_NO_EVIDENCE: 2,
  R_MISCALIBRATED: 4,
  R_EVIDENCE: 5,
  R_EVIDENCE_LOST: 6,
  DROP_STALE: 1n,
  DROP_GAP: 2n,
  DROP_RESET: 3n,
  DROP_HOP_LOST: 4n,
  STRIKE_REORG: 1,
  STRIKE_DRIFT: 2,
  STRIKE_GAP: 3,
  STRIKE_CLOCK: 4,
  B_LOSS_OK: 2,
  B_COV_OPEN: 16,
  B_COV_STAY: 32,
  ROUTE_NONE: 0,
  ROUTE_MORPHO: 1,
  ROUTE_AAVE: 2,
  ROUTE_TICK: 3,
  ROUTE_ACK: 4,
  ROUTE_HOP: 5,
  ROUTE_REBALANCE: 6,
  OUT_PREDICTED: 1n,
  OUT_TIER_CHANGED: 2n,
  OUT_DOWNGRADE: 4n,
  OUT_SCORED: 8n,
  OUT_HOP: 16n,
  FREEZE_BIAS: 1n << 255n,
} as const;

const RING_EMPTY_W2 = FR.RING_EMPTY << FR.RING_TICK_SHIFT;
const FLOW_EWMA_MASK = (1n << 120n) - 1n;
const DRIFT_REPORT_Q24 = 17n;
const M56 = (1n << 56n) - 1n;
const M128 = (1n << 128n) - 1n;
const SUMS = (1n << 224n) - 1n;
const BLOCK_SENTINEL = 1n << 255n;
const WINDOW_SENTINEL = 1n << 255n;
const ADDR = (1n << 160n) - 1n;

/** Event topic0s (IForesightReactive), keccak256 of the signatures. */
export const EV = {
  Committed: t0("Committed(uint64,uint256[])"),
  EnsembleStep: t0("EnsembleStep(uint64,uint256[])"),
  Scored: t0("Scored(uint64,uint8,uint8,uint64,uint256,bool)"),
  TierChanged: t0("TierChanged(uint8,uint8,uint8,uint64,uint64,int64)"),
  TrainStep: t0("TrainStep(uint64,uint8,bytes32)"),
  TickContinue: t0("TickContinue(uint64,uint8,uint256)"),
  LabelDropped: t0("LabelDropped(uint64,bytes32,uint8)"),
  IntegrityStrike: t0("IntegrityStrike(uint64,uint8,uint64)"),
  MirrorDrift: t0("MirrorDrift(uint64,bytes32,uint128,uint128,uint128,uint128)"),
  ReorgSuspected: t0("ReorgSuspected(uint256,uint64,uint32,uint64,uint64)"),
  LearnLost: t0("LearnLost(uint64)"),
  ReactFailed: t0("ReactFailed(uint8,bytes4)"),
  RebalanceObserved: t0("RebalanceObserved(uint64,uint8,uint256)"),
  TwinFrozen: t0("TwinFrozen(bytes32)"),
  KindSet: t0("KindSet(uint8)"),
  SlotsReset: t0("SlotsReset(uint64)"),
  StateInitialized: t0("StateInitialized(bytes32,bytes32,bytes32)"),
  ConfigLocked: t0("ConfigLocked(bytes32,bytes32,bytes32)"),
} as const;

/* ================================================================================================ types */

export interface ModelParams {
  H: number;
  leakShift: number;
  etaQ24: bigint;
  linEtaQ24: bigint;
  gammaModelQ24: bigint;
  gammaLinQ24: bigint;
  gammaCpQ24: bigint;
  gammaFrzQ24: bigint;
  handAQ24: bigint;
  handBQ24: bigint;
}

export interface TierParams {
  eOpenQ24: bigint;
  eCloseQ24: bigint;
  dropMaxBps: bigint;
  holdTicks: bigint;
  minLabelsPerH: bigint;
  lossMinQ24: bigint;
  covOpenLoQ24: bigint;
  covOpenHiQ24: bigint;
  covCloseLoQ24: bigint;
  covCloseHiQ24: bigint;
  driftTolQ24: bigint;
  maxTickGapSecs: bigint;
}

export interface EnsParams {
  gammaCp2Q24: bigint;
  gammaCp3Q24: bigint;
  gammaEnsQ24: bigint;
  betaQ24: bigint;
  alphaQ24: bigint;
}

export interface Deployment {
  mode: number;
  kind: number;
  model: ModelParams;
  tiers: TierParams;
  ens: EnsParams;
  centreQ24: bigint[]; // 10 x int32
  invScaleQ24: bigint[]; // 10 x uint32
  w0: bigint[]; // 6 words
  v0: bigint[]; // 2 words
}

export interface SlotConfig {
  chainId: bigint;
  emitter: bigint;
  marketId: bigint;
  publishId: bigint;
  ownAdapter: bigint;
  accrue: boolean;
}

/** IReactive.LogRecord, with `data` as 32-byte words plus its byte length. */
export interface LogRecord {
  chainId: bigint;
  contract: bigint;
  topic0: bigint;
  topic1: bigint;
  topic2: bigint;
  topic3: bigint;
  data: bigint[];
  dataLen: number;
  blockNumber: bigint;
  blockHash: bigint;
  txHash: bigint;
  logIndex: bigint;
}

/** The block context of a reaction (block.timestamp, block.number, block.chainid). */
export interface Env {
  timestamp: bigint;
  number: bigint;
  chainId: bigint;
}

/** A log this instance emitted: topics and data words (ABI encoding of the non-indexed fields). */
export interface Emitted {
  topics: bigint[];
  data: bigint[];
}

export interface Filter {
  chainId: bigint;
  contract: bigint;
  topic0: bigint;
  topic1: bigint;
}

export interface Core {
  mode: number;
  kind: number;
  clock: number;
  flags: number;
  activeMask: number;
  inited: boolean;
  H: number;
  ringLen: number;
  leakShift: number;
  tier: number;
  lastTick: bigint;
  pendingB: bigint;
  lastTickTs: bigint;
  topicTag: bigint;
  tickSecs: bigint;
  driftTolQ24: bigint;
  maxTickGapSecs: bigint;
}

export interface Board {
  nLabels: bigint;
  nDropped: bigint;
  blocksDone: bigint;
  clampHits: bigint;
  tier: number;
  reason: number;
  bits: number;
  strikes: bigint;
  holdUntil: bigint;
  lastGapTick: bigint;
  eMinQ10: bigint;
}

export interface ScoreBoard {
  b: bigint; // the Board word
  window: bigint;
  shadow: bigint;
  blocks: bigint[]; // 9
  lanes: bigint[]; // 8
}

export interface Market {
  chainId: bigint;
  emitter: bigint;
  accrue: boolean;
  marketId: bigint;
  publishId: bigint;
  ownAdapter: bigint;
  tsa: bigint;
  tba: bigint;
  ownDu: bigint;
  idTag: bigint;
  x: [bigint, bigint];
  fl: bigint;
  uHist: bigint;
  th: bigint;
  hx: bigint;
  ring: bigint[][]; // 17 x 3
}

export interface Params {
  eta: bigint;
  linEta: bigint;
  gModel: bigint;
  gLin: bigint;
  gCp: bigint;
  gFrz: bigint;
  handA: bigint;
  handB: bigint;
}

/** The whole mutable state (the contract's Layout), structured-cloned for a handler's rollback. */
export interface State {
  core: Core;
  clock: { chainId: bigint; emitter: bigint };
  clockTopic: bigint;
  params: Params;
  tp: TierParams;
  ens: bigint; // the raw EnsParams word
  store: { store: bigint; chainId: bigint; gasLimit: bigint; timeoutBlocks: bigint; maxTtl: bigint };
  rr: { rr: bigint; chainId: bigint; vault: bigint; allocator: bigint };
  aave: { emitter: bigint; chainId: bigint; rfBps: bigint };
  aaveReserve: bigint;
  aaveState: { uaCur: bigint; uaPrevTick: bigint; m9: bigint; sentinel: bigint };
  lastQ90: bigint;
  W: bigint[];
  F: bigint[];
  V: bigint[];
  wHash: bigint;
  stateHash: bigint;
  mk: Market[];
  boards: ScoreBoard[];
  cursor: Map<bigint, bigint>;
  route: Map<bigint, number>; // routeKey -> slot + 1
  filters: Filter[];
  configLocked: boolean;
}

/** IForesightReactive.InitState. */
export interface InitState {
  w: bigint[];
  f: bigint[];
  v: bigint[];
  tsa: bigint[];
  tba: bigint[];
  theta: bigint[][]; // [4][7] int32
  hedge: bigint[];
  aaveUQ24: bigint;
  freezeBias: boolean;
  hasBoard: boolean;
  board: { header: bigint; window: bigint; blocks: bigint[] };
}

export interface FrOptions {
  d44?: Q.D44;
  /** Roll back a handler that throws, as the EVM does (default true). */
  rollback?: boolean;
}

export class Revert extends Error {
  constructor(readonly reason: string) {
    super(reason);
    this.name = "Revert";
  }
}

/* =============================================================================================== packing (Pack.sol) */

export function packCore(c: Core): bigint {
  return (
    BigInt(c.mode) |
    (BigInt(c.kind) << 8n) |
    (BigInt(c.clock) << 16n) |
    (BigInt(c.flags) << 24n) |
    (BigInt(c.activeMask) << 32n) |
    (c.inited ? 1n << 40n : 0n) |
    (BigInt(c.H) << 48n) |
    (BigInt(c.ringLen) << 56n) |
    (BigInt(c.leakShift) << 64n) |
    (BigInt(c.tier) << 72n) |
    (c.lastTick << 80n) |
    (c.pendingB << 112n) |
    (c.lastTickTs << 144n) |
    (c.topicTag << 176n) |
    (c.tickSecs << 208n) |
    (c.driftTolQ24 << 224n) |
    (c.maxTickGapSecs << 240n)
  );
}

export function loadBoard(w: bigint): Board {
  return {
    nLabels: Q.ux(w, 0, 40),
    nDropped: Q.ux(w, 40, 24),
    blocksDone: Q.ux(w, 64, 24),
    clampHits: Q.ux(w, 88, 24),
    tier: Number(Q.ux(w, 112, 8)),
    reason: Number(Q.ux(w, 120, 8)),
    bits: Number(Q.ux(w, 128, 8)),
    strikes: Q.ux(w, 136, 24),
    holdUntil: Q.ux(w, 160, 40),
    lastGapTick: Q.ux(w, 200, 40),
    eMinQ10: Q.sx(w, 240, 16),
  };
}

export function packBoard(b: Board): bigint {
  return (
    BigInt.asUintN(40, b.nLabels) |
    (BigInt.asUintN(24, b.nDropped) << 40n) |
    (BigInt.asUintN(24, b.blocksDone) << 64n) |
    (BigInt.asUintN(24, b.clampHits) << 88n) |
    (BigInt(b.tier & 0xff) << 112n) |
    (BigInt(b.reason & 0xff) << 120n) |
    (BigInt(b.bits & 0xff) << 128n) |
    (BigInt.asUintN(24, b.strikes) << 136n) |
    (BigInt.asUintN(40, b.holdUntil) << 160n) |
    (BigInt.asUintN(40, b.lastGapTick) << 200n) |
    (BigInt.asUintN(16, b.eMinQ10) << 240n)
  );
}

/** Pack.normaliseBoardWord (b-cov): keep bits 0..159, holdUntil := min(rest, holdTicks), tier at most CALIBRATED. */
export function normaliseBoardWord(w: bigint, rest: bigint, holdTicks: bigint): bigint {
  if (rest > holdTicks) rest = holdTicks;
  w = (w & ((1n << 160n) - 1n)) | (rest << 160n);
  if (((w >> 112n) & 0xffn) > BigInt(FR.TIER_CALIBRATED)) {
    w = (w & ~(0xffffn << 112n)) | (BigInt(FR.TIER_CALIBRATED) << 112n) | (BigInt(FR.R_OK) << 120n);
  }
  return w;
}

/** The market word holding tsa (uint104), tba (uint104), ownDu (int16) and idTag (uint32). */
export const mirrorWord = (mk: Market): bigint =>
  mk.tsa | (mk.tba << 104n) | (BigInt.asUintN(16, mk.ownDu) << 208n) | (mk.idTag << 224n);

export const aaveWord = (a: State["aaveState"]): bigint =>
  a.uaCur | (a.uaPrevTick << 32n) | (BigInt.asUintN(32, a.m9) << 64n) | (a.sentinel << 96n);

export const ensWordOf = (e: EnsParams): bigint =>
  e.gammaCp2Q24 | (e.gammaCp3Q24 << 32n) | (e.gammaEnsQ24 << 64n) | (e.betaQ24 << 96n) | (e.alphaQ24 << 128n);

/** The EnsParams struct of a stored ens word (five uint32 lanes). */
export const ensOfWord = (w: bigint): EnsParams => ({
  gammaCp2Q24: Q.ux(w, 0, 32),
  gammaCp3Q24: Q.ux(w, 32, 32),
  gammaEnsQ24: Q.ux(w, 64, 32),
  betaQ24: Q.ux(w, 96, 32),
  alphaQ24: Q.ux(w, 128, 32),
});

/* ================================================================================================ ABI helpers */

const hex32 = (v: bigint): string => Q.u256(v).toString(16).padStart(64, "0");
export const wordsHex = (ws: readonly bigint[]): Hex => `0x${ws.map(hex32).join("")}`;
export const keccakWords = (ws: readonly bigint[]): bigint => BigInt(keccak256(wordsHex(ws)));
/** keccak256(abi.encode(uint256[6] W)). */
export const weightsHash = (W: readonly bigint[]): bigint => keccakWords(W);

/** ConfigLocked.tierParamsHash = keccak256(abi.encode(TierParams)): 12 static fields, int64 sign-extended. */
export const tierParamsHash = (tp: TierParams): bigint =>
  keccakWords([
    tp.eOpenQ24,
    tp.eCloseQ24,
    tp.dropMaxBps,
    tp.holdTicks,
    tp.minLabelsPerH,
    tp.lossMinQ24,
    tp.covOpenLoQ24,
    tp.covOpenHiQ24,
    tp.covCloseLoQ24,
    tp.covCloseHiQ24,
    tp.driftTolQ24,
    tp.maxTickGapSecs,
  ]);

/** ConfigLocked.modelParamsHash = keccak256(abi.encode(ModelParams, EnsParams)): 10 + 5 static words. */
export const modelParamsHash = (mp: ModelParams, e: EnsParams): bigint =>
  keccakWords([
    BigInt(mp.H),
    BigInt(mp.leakShift),
    mp.etaQ24,
    mp.linEtaQ24,
    mp.gammaModelQ24,
    mp.gammaLinQ24,
    mp.gammaCpQ24,
    mp.gammaFrzQ24,
    mp.handAQ24,
    mp.handBQ24,
    e.gammaCp2Q24,
    e.gammaCp3Q24,
    e.gammaEnsQ24,
    e.betaQ24,
    e.alphaQ24,
  ]);

/** routeKey = keccak256(abi.encode(chainId, emitter, marketId)). */
export const routeKey = (chainId: bigint, emitter: bigint, marketId: bigint): bigint =>
  keccakWords([chainId, emitter, marketId]);

/** abi.encode(InitState): a static tuple of 68 words. */
export function encodeInitState(st: InitState): bigint[] {
  const out: bigint[] = [...st.w, ...st.f, ...st.v, ...st.tsa, ...st.tba];
  for (const row of st.theta) for (const t of row) out.push(Q.u256(t));
  out.push(...st.hedge, st.aaveUQ24, st.freezeBias ? 1n : 0n, st.hasBoard ? 1n : 0n);
  out.push(st.board.header, st.board.window, ...st.board.blocks);
  return out;
}

/** keccak256(abi.encode(st)): `initState`'s expectedHash. */
export const stateHashOf = (st: InitState): bigint => keccakWords(encodeInitState(st));

/** modelHash (D30) = keccak256(abi.encode(w, f, v, theta, hedge, freezeBias)). */
export function modelHashOf(st: InitState): bigint {
  const ws: bigint[] = [...st.w, ...st.f, ...st.v];
  for (const row of st.theta) for (const t of row) ws.push(Q.u256(t));
  ws.push(...st.hedge, st.freezeBias ? 1n : 0n);
  return keccakWords(ws);
}

export function decodeInitState(ws: readonly bigint[]): InitState {
  let i = 0;
  const take = (n: number) => ws.slice(i, (i += n));
  const w = take(6);
  const f = take(6);
  const v = take(2);
  const tsa = take(4);
  const tba = take(4);
  const theta = Array.from({ length: 4 }, () => take(7).map((t) => BigInt.asIntN(256, t)));
  const hedge = take(4);
  const [aaveUQ24, fb, hb] = take(3);
  const [header, window] = take(2);
  const blocks = take(9);
  return {
    w,
    f,
    v,
    tsa,
    tba,
    theta,
    hedge,
    aaveUQ24: aaveUQ24!,
    freezeBias: fb === 1n,
    hasBoard: hb === 1n,
    board: { header: header!, window: window!, blocks },
  };
}

/** Q.word(data, i): calldata word i, 0 past the end (data given as words + byte length). */
const word = (log: LogRecord, i: number): bigint => (log.dataLen < (i + 1) * 32 ? 0n : (log.data[i] ?? 0n));

/* ================================================================================================ the instance */

export class ForesightReactiveTwin {
  readonly brain: B.Brain;
  readonly d44: Q.D44;
  readonly rollback: boolean;
  readonly self: bigint; // address(this)
  /** Feature constants (immutables): centre lanes 0..7 / 8..9 (int32), inverse scale lanes 0..7 / 8..9. */
  readonly SC: [bigint, bigint, bigint, bigint];
  readonly SC_LEVEL: bigint;
  s: State;
  /** Every log emitted, in order (rolled back with a failed handler). */
  events: Emitted[] = [];
  /** Block context of the current call. */
  env: Env = { timestamp: 0n, number: 0n, chainId: 0n };
  owner: bigint;

  constructor(d: Deployment, self: bigint, brain: B.Brain, opts: FrOptions = {}, owner = 1n) {
    this.brain = brain;
    this.d44 = opts.d44 ?? Q.D44_DEFAULT;
    this.rollback = opts.rollback ?? true;
    this.self = self;
    this.owner = owner;
    let c0 = 0n,
      c1 = 0n,
      s0 = 0n,
      s1 = 0n;
    for (let i = 0; i < 10; i++) {
      const sh = BigInt(32 * (i & 7));
      const cv = BigInt.asUintN(32, d.centreQ24[i]!) << sh;
      const sv = d.invScaleQ24[i]! << sh;
      if (i < 8) {
        c0 |= cv;
        s0 |= sv;
      } else {
        c1 |= cv;
        s1 |= sv;
      }
    }
    this.SC = [c0, c1, s0, s1];
    this.SC_LEVEL = (c0 & ((1n << 64n) - 1n)) | ((s0 & ((1n << 64n) - 1n)) << 64n);
    this.s = ForesightReactiveTwin.blankState();
    this.initialize(d);
  }

  static blankState(): State {
    const market = (): Market => ({
      chainId: 0n,
      emitter: 0n,
      accrue: false,
      marketId: 0n,
      publishId: 0n,
      ownAdapter: 0n,
      tsa: 0n,
      tba: 0n,
      ownDu: 0n,
      idTag: 0n,
      x: [0n, 0n],
      fl: 0n,
      uHist: 0n,
      th: 0n,
      hx: 0n,
      ring: Array.from({ length: FR.RING }, () => [0n, 0n, 0n]),
    });
    const board = (): ScoreBoard => ({
      b: 0n,
      window: 0n,
      shadow: 0n,
      blocks: new Array<bigint>(9).fill(0n),
      lanes: new Array<bigint>(8).fill(0n),
    });
    return {
      core: {
        mode: 0,
        kind: 0,
        clock: 0,
        flags: 0,
        activeMask: 0,
        inited: false,
        H: 0,
        ringLen: 0,
        leakShift: 0,
        tier: 0,
        lastTick: 0n,
        pendingB: 0n,
        lastTickTs: 0n,
        topicTag: 0n,
        tickSecs: 0n,
        driftTolQ24: 0n,
        maxTickGapSecs: 0n,
      },
      clock: { chainId: 0n, emitter: 0n },
      clockTopic: 0n,
      params: { eta: 0n, linEta: 0n, gModel: 0n, gLin: 0n, gCp: 0n, gFrz: 0n, handA: 0n, handB: 0n },
      tp: {
        eOpenQ24: 0n,
        eCloseQ24: 0n,
        dropMaxBps: 0n,
        holdTicks: 0n,
        minLabelsPerH: 0n,
        lossMinQ24: 0n,
        covOpenLoQ24: 0n,
        covOpenHiQ24: 0n,
        covCloseLoQ24: 0n,
        covCloseHiQ24: 0n,
        driftTolQ24: 0n,
        maxTickGapSecs: 0n,
      },
      ens: 0n,
      store: { store: 0n, chainId: 0n, gasLimit: 0n, timeoutBlocks: 0n, maxTtl: 0n },
      rr: { rr: 0n, chainId: 0n, vault: 0n, allocator: 0n },
      aave: { emitter: 0n, chainId: 0n, rfBps: 0n },
      aaveReserve: 0n,
      aaveState: { uaCur: 0n, uaPrevTick: 0n, m9: 0n, sentinel: 0n },
      lastQ90: 0n,
      W: new Array<bigint>(6).fill(0n),
      F: new Array<bigint>(6).fill(0n),
      V: new Array<bigint>(2).fill(0n),
      wHash: 0n,
      stateHash: 0n,
      mk: Array.from({ length: FR.MAX_SLOTS }, market),
      boards: Array.from({ length: FR.N_KINDS }, board),
      cursor: new Map(),
      route: new Map(),
      filters: [],
      configLocked: false,
    };
  }

  private emit(topics: bigint[], data: bigint[]): void {
    this.events.push({ topics, data });
  }

  /* ============================================================================================ REACT */

  /** ForesightReactive.react: route, dedup, then the handler with rollback (ReactFailed on a revert). */
  react(log: LogRecord, env: Env): void {
    this.env = env;
    const c = { ...this.s.core };
    if (c.flags & FR.F_PAUSED) return;
    const [route, slot] = this.classify(c, log);
    if (route === FR.ROUTE_NONE) return;
    let cross = false;
    if (route !== FR.ROUTE_HOP) {
      let fresh: boolean;
      [fresh, cross] = this.admit(c, log, route, slot);
      if (!fresh) return;
    }
    if (!this.rollback) {
      this.dispatch(route, slot, cross, log);
      return;
    }
    const snap = structuredClone(this.s);
    const nEv = this.events.length;
    try {
      this.dispatch(route, slot, cross, log);
    } catch (e) {
      this.s = snap;
      this.events.length = nEv;
      this.emit([EV.ReactFailed, BigInt(route)], [0n]);
      if (!(e instanceof Revert || e instanceof B.BrainError)) throw e;
    }
  }

  /** Whether a subscription of this instance matches the log (the system contract's filter). */
  subscribed(log: LogRecord): boolean {
    for (const f of this.s.filters) {
      if (f.chainId !== log.chainId || f.contract !== log.contract || f.topic0 !== log.topic0) continue;
      if (f.topic1 === FR.IGNORE || f.topic1 === log.topic1) return true;
    }
    return false;
  }

  private dispatch(route: number, slot: number, cross: boolean, log: LogRecord): void {
    if (route === FR.ROUTE_MORPHO) {
      this.onMorpho(slot, log.topic0, log.topic2, log.topic3, log, cross);
    } else if (route === FR.ROUTE_TICK) {
      const c = this.s.core;
      const tape = c.clock === FR.CLOCK_TAPE;
      const t = tape ? log.topic2 : c.lastTick + 1n;
      const [out, yPacked] = this.tick(t, log, tape);
      if (out !== 0n) this.afterTick(t, out);
      if (yPacked !== 0n) this.hopC(t, yPacked);
    } else if (route === FR.ROUTE_AAVE) {
      this.onAave(log);
    } else if (route === FR.ROUTE_ACK) {
      // The publish state machine is not twinned yet (see the file header).
    } else if (route === FR.ROUTE_HOP) {
      if (log.topic2 === FR.HOP_B) {
        const out = this.hopB(log.topic1);
        if (out !== 0n) this.afterTick(log.topic1, out);
      } else if (log.topic2 === FR.HOP_LEARN) {
        this.hopC(log.topic1, word(log, 0));
      }
    } else if (route === FR.ROUTE_REBALANCE) {
      this.emit([EV.RebalanceObserved, BigInt.asUintN(64, log.topic2)], [word(log, 0) & 0xffn, word(log, 1)]);
    }
  }

  private classify(c: Core, log: LogRecord): [number, number] {
    const s = this.s;
    const t0_ = log.topic0;
    if (
      t0_ === FR.MORPHO_SUPPLY ||
      t0_ === FR.MORPHO_WITHDRAW ||
      t0_ === FR.MORPHO_BORROW ||
      t0_ === FR.MORPHO_REPAY ||
      t0_ === FR.MORPHO_ACCRUE ||
      t0_ === FR.MORPHO_LIQUIDATE
    ) {
      const r = s.route.get(routeKey(log.chainId, log.contract, log.topic1)) ?? 0;
      return r === 0 ? [FR.ROUTE_NONE, 0] : [FR.ROUTE_MORPHO, r - 1];
    }
    if (t0_ === FR.AAVE_RDU) {
      if (log.chainId === s.aave.chainId && log.contract === s.aave.emitter && log.topic1 === s.aaveReserve) {
        return [FR.ROUTE_AAVE, 0];
      }
    } else if (t0_ === FR.FORECAST_ACK) {
      if (log.chainId === s.store.chainId && log.contract === s.store.store && log.topic1 === this.self) {
        return [FR.ROUTE_ACK, 0];
      }
    } else if (t0_ === FR.TICK_CONTINUE_V12) {
      if (log.contract === this.self && c.flags & FR.F_SPLIT) return [FR.ROUTE_HOP, 0];
    } else if (t0_ === FR.REBALANCE_PROCESSED) {
      if (log.contract === s.rr.allocator && log.chainId === s.rr.chainId && log.topic1 === s.rr.vault) {
        return [FR.ROUTE_REBALANCE, 0];
      }
    } else if (c.clock === FR.CLOCK_TAPE ? t0_ === FR.TAPE_TICK : log.contract === FR.CRON_EMITTER) {
      const tag = BigInt.asUintN(32, c.clock === FR.CLOCK_TAPE ? log.topic1 : t0_);
      if (c.clock !== FR.CLOCK_NONE && tag === c.topicTag) {
        return [FR.ROUTE_TICK, 0];
      }
    }
    return [FR.ROUTE_NONE, 0];
  }

  /** ForesightReactive._admit: the dedup cursor per origin chain (with F_SYNTH_INDEX's running index). */
  private admit(c: Core, log: LogRecord, route: number, slot: number): [boolean, boolean] {
    const s = this.s;
    const key = log.chainId;
    const cur = s.cursor.get(key) ?? 0n;
    const bn = log.blockNumber;
    let li = log.logIndex;
    const hl = BigInt.asUintN(64, log.blockHash);
    const tl = BigInt.asUintN(64, log.txHash);
    const cb = BigInt.asUintN(64, cur);
    const ci = BigInt.asUintN(32, cur >> 64n);
    const ch = BigInt.asUintN(64, cur >> 96n);
    const ct = BigInt.asUintN(64, cur >> 160n);
    let mask = (cur >> 224n) & 0xffn;
    if (cur !== 0n) {
      if (c.flags & FR.F_SYNTH_INDEX && log.blockHash === 0n && log.txHash === 0n) {
        li = bn === cb ? ci + 1n : 0n;
      } else {
        if (bn < cb) return [false, false];
        if (bn === cb) {
          if (hl !== ch) {
            this.emit([EV.ReorgSuspected, key], [BigInt.asUintN(64, bn), BigInt.asUintN(32, li), ch, hl]);
            this.strike(c.lastTick, FR.STRIKE_REORG);
            if (li <= ci) {
              s.cursor.set(key, (cur & ~(((1n << 64n) - 1n) << 96n)) | (hl << 96n));
              return [false, false];
            }
          } else if (li <= ci) {
            return [false, false];
          }
        }
      }
    }
    if (tl === 0n || tl !== ct) mask = 0n;
    let cross = false;
    if (route === FR.ROUTE_MORPHO && tl !== 0n) {
      cross = (mask & ~(1n << BigInt(slot))) !== 0n;
      mask |= 1n << BigInt(slot);
    }
    s.cursor.set(
      key,
      BigInt.asUintN(64, bn) |
        (BigInt.asUintN(32, li) << 64n) |
        (hl << 96n) |
        (tl << 160n) |
        (BigInt.asUintN(8, mask) << 224n) |
        (1n << 255n),
    );
    return [true, cross];
  }

  /** ForesightReactive._afterTick. The publish state machine is not twinned (file header): nothing to do here. */
  private afterTick(_t: bigint, _out: bigint): void {}

  /* ============================================================================================ MIRROR */

  private onMorpho(m: number, topic0: bigint, topic2: bigint, topic3: bigint, log: LogRecord, cross: boolean): void {
    const s = this.s;
    const mk = s.mk[m]!;
    const tsa0 = mk.tsa;
    const tba0 = mk.tba;
    let tsa = tsa0;
    let tba = tba0;
    let a = 0n;
    let kind: number;
    let own = false;
    const add = (x: bigint, y: bigint): bigint => {
      const z = Q.u256(x + y);
      return z > Q.MAX104 || z < x ? Q.MAX104 : z;
    };
    const sub = (x: bigint, y: bigint): bigint => (x > y ? x - y : 0n);
    if (topic0 === FR.MORPHO_ACCRUE) {
      if (log.dataLen < 64) return;
      const interest = word(log, 1);
      mk.tsa = add(tsa, interest);
      mk.tba = add(tba, interest);
      return;
    } else if (topic0 === FR.MORPHO_SUPPLY) {
      if (log.dataLen < 32) return;
      a = word(log, 0);
      kind = 0;
      own = (topic3 & ADDR) === mk.ownAdapter;
      tsa = add(tsa, a);
    } else if (topic0 === FR.MORPHO_WITHDRAW) {
      if (log.dataLen < 64) return;
      a = word(log, 1);
      kind = 1;
      own = (topic2 & ADDR) === mk.ownAdapter;
      tsa = sub(tsa, a);
    } else if (topic0 === FR.MORPHO_BORROW) {
      if (log.dataLen < 64) return;
      a = word(log, 1);
      kind = 2;
      tba = add(tba, a);
    } else if (topic0 === FR.MORPHO_REPAY) {
      if (log.dataLen < 32) return;
      a = word(log, 0);
      kind = 3;
      tba = sub(tba, a);
    } else if (topic0 === FR.MORPHO_LIQUIDATE) {
      if (log.dataLen < 128) return;
      a = word(log, 0);
      const bad = word(log, 3);
      kind = 4;
      tba = sub(sub(tba, a), bad);
      tsa = sub(tsa, bad);
    } else {
      return;
    }
    if (a > Q.MAX104) a = Q.MAX104;
    mk.tsa = BigInt.asUintN(104, tsa);
    mk.tba = BigInt.asUintN(104, tba);

    const c = s.core;
    if (!c.inited) return;
    const u0 = Q.uQ24(tsa0, tba0);
    const u1 = Q.uQ24(tsa, tba);
    if (own) {
      mk.ownDu = Q.sat16(mk.ownDu + Q.rshift(u1 - u0, 9));
      return;
    }
    let fl = mk.fl;
    const hm = Q.toQ15(u1);
    if (hm > Q.ux(fl, 224, 16)) fl = Q.put(fl, 224, 16, hm);
    const drain = kind === 1 || kind === 2;
    let free0 = tsa0 > tba0 ? tsa0 - tba0 : 0n;
    if (free0 === 0n) free0 = 1n;
    if (tsa0 > 0n) {
      const frac = Q.div(a << 20n, tsa0);
      if (kind === 0) fl = Q.put(fl, 144, 24, Q.sat24(Q.sx(fl, 144, 24) + frac));
      else if (kind === 1) fl = Q.put(fl, 144, 24, Q.sat24(Q.sx(fl, 144, 24) - frac));
      else if (kind === 2) fl = Q.put(fl, 120, 24, Q.sat24(Q.sx(fl, 120, 24) + frac));
      else fl = Q.put(fl, 120, 24, Q.sat24(Q.sx(fl, 120, 24) - frac));
    }
    if (u1 > u0) {
      let pj = Q.ux(fl, 192, 16) + Q.rshift(u1 - u0, 8);
      if (pj > 0xffffn) pj = 0xffffn;
      fl = Q.put(fl, 192, 16, pj);
    }
    const r12 = Q.bmin(Q.div(a << 12n, free0), 4n << 12n);
    const f8w = Q.ux(fl, 208, 16);
    const inRing = (f8w & FR.X_IN_RING) !== 0n;
    let f8 = f8w & ~FR.X_IN_RING & 0xffffn;
    if (drain && r12 > f8) f8 = r12;
    fl = Q.put(fl, 208, 16, f8 | (inRing ? FR.X_IN_RING : 0n));

    if (c.mode === FR.MODE_MODEL) {
      const ua15 = Q.toQ15(s.aaveState.uaCur);
      let e = BigInt.asUintN(16, drain ? r12 : -r12);
      if (kind <= 1) e |= 4096n << 16n;
      else e |= 4096n << 32n;
      if (cross) e |= 4096n << 48n;
      const [f1s, f2s] = this.levelScaled(u1);
      e |= BigInt.asUintN(16, f1s) << 64n;
      e |= BigInt.asUintN(16, f2s) << 80n;
      e |= BigInt.asUintN(16, aaveDuQ12(ua15, Q.ux(fl, 240, 16))) << 96n;
      fl = Q.put(fl, 240, 16, ua15);
      let x: [bigint, bigint];
      if (inRing) {
        const slot = mk.ring[Number(c.lastTick % BigInt(c.ringLen))]!;
        x = [slot[0]!, slot[1]!];
        fl = Q.put(fl, 208, 16, f8);
      } else {
        x = [mk.x[0], mk.x[1]];
      }
      mk.x = this.brain.step(x, e, BigInt(c.leakShift));
    }
    mk.fl = fl;
  }

  private onAave(log: LogRecord): void {
    if (log.dataLen < 96) return;
    const s = this.s;
    s.aaveState.uaCur = aaveU(word(log, 0), word(log, 2), s.aave.rfBps);
    s.aaveState.sentinel = 1n;
  }

  /** f2 lane of ForesightBrain.levelFeatures(uWad), as BrainCall.f2. */
  private f2(uWad: bigint): bigint {
    return this.brain.levelFeatures(uWad)[1];
  }

  /** Mirror.levelScaled. */
  private levelScaled(uQ24_: bigint): [bigint, bigint] {
    const f2Q12 = this.f2((uQ24_ * Q.WAD) >> 24n);
    return [scaleLevel(4n * uQ24_ - (1n << 25n), this.SC_LEVEL, 0), scaleLevel(f2Q12 << 12n, this.SC_LEVEL, 1)];
  }

  /* ============================================================================================ TICK (hop A) */

  /** ForesightTick.tick: hop A of a split tick, or hop A and hop B's scoring (one hop). Returns [out, yPacked]. */
  tick(T: bigint, log: LogRecord | null, hasTruth: boolean): [bigint, bigint] {
    const s = this.s;
    const c = { ...s.core };
    if ((c.inited && T <= c.lastTick) || T >= FR.RING_EMPTY) return [0n, 0n];
    if (c.pendingB !== 0n) {
      this.lostHop(c);
      c.pendingB = 0n;
      c.flags &= ~FR.F_LEARN_DUE;
    }
    if (!c.inited) {
      this.init(c, T, log, hasTruth);
      return [0n, 0n];
    }
    if (T !== c.lastTick + 1n) {
      this.strike(T, FR.STRIKE_GAP);
      const sb = s.boards[c.kind]!;
      const b = loadBoard(sb.b);
      b.lastGapTick = BigInt.asUintN(40, T - 1n);
      sb.b = packBoard(b);
    }
    const gap = this.env.timestamp - c.lastTickTs;
    if (c.maxTickGapSecs !== 0n && gap > c.maxTickGapSecs) this.strike(T, FR.STRIKE_CLOCK);
    c.tickSecs = gap === 0n ? 1n : gap > 3600n ? 3600n : BigInt.asUintN(16, gap);

    const w = newWork();
    this.close(c, w, T, log, hasTruth);
    if (c.mode === FR.MODE_MODEL) this.predict(c, w, T);
    else this.predictBaseline(c, w, T);
    this.emitWords(EV.Committed, T, c.activeMask, w.w2);

    const split = (c.flags & FR.F_SPLIT) !== 0;
    let out = 0n;
    let yPacked = 0n;
    if (!split) [out, yPacked] = this.mature(c, T);
    const r = Number(T % BigInt(c.ringLen));
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const slot = s.mk[m]!.ring[r]!;
      if (c.mode === FR.MODE_MODEL) {
        slot[0] = w.x0[m]!;
        slot[1] = w.x1[m]!;
      }
      slot[2] = w.w2[m]!;
    }
    if (split) {
      c.pendingB = BigInt.asUintN(32, T);
      this.emit([EV.TickContinue, BigInt.asUintN(64, T), FR.HOP_B], [0n]);
    } else {
      c.flags = (c.flags & ~FR.F_MATERIAL) | (this.material(c, w.w2) ? FR.F_MATERIAL : 0);
      out |= FR.OUT_PREDICTED;
    }
    c.lastTick = BigInt.asUintN(32, T);
    c.lastTickTs = BigInt.asUintN(32, this.env.timestamp);
    s.core = c;
    return [out, yPacked];
  }

  /** ForesightTick.hopB: runs iff pendingB == T and hop C is not due. */
  hopB(T: bigint): bigint {
    const s = this.s;
    const c = { ...s.core };
    if (T === 0n || c.pendingB !== T || c.flags & FR.F_LEARN_DUE) return 0n;
    const [out, yPacked] = this.mature(c, T);
    const r = Number(T % BigInt(c.ringLen));
    const w2s = [0n, 0n, 0n, 0n];
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if ((c.activeMask >> m) & 1) w2s[m] = s.mk[m]!.ring[r]![2]!;
    }
    c.flags = (c.flags & ~FR.F_MATERIAL) | (this.material(c, w2s) ? FR.F_MATERIAL : 0);
    if (yPacked !== 0n) {
      c.flags |= FR.F_LEARN_DUE;
      this.emit([EV.TickContinue, BigInt.asUintN(64, T), FR.HOP_LEARN], [yPacked]);
    } else {
      c.pendingB = 0n;
    }
    s.core = c;
    return out | FR.OUT_PREDICTED | FR.OUT_HOP;
  }

  /** ForesightTick.hopC: hop C of split tick T (or a one-hop tick's learning step). */
  hopC(T: bigint, arg: bigint): void {
    const s = this.s;
    const c = { ...s.core };
    let yPacked = arg;
    if (c.flags & FR.F_SPLIT) {
      if (T === 0n || c.pendingB !== T || (c.flags & FR.F_LEARN_DUE) === 0) return;
      c.pendingB = 0n;
      c.flags &= ~FR.F_LEARN_DUE;
      s.core = { ...c };
      yPacked = arg;
    }
    this.learn(c, T, yPacked);
  }

  private material(c: Core, w2s: readonly bigint[]): boolean {
    if (c.mode !== FR.MODE_TRIGGER && c.tier === FR.TIER_CLOSED) return false;
    const last = this.s.lastQ90;
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const q = Q.storeWad((w2s[m]! >> 192n) & 0xffffn);
      const l = BigInt.asUintN(64, last >> BigInt(64 * m));
      if ((q > l ? q - l : l - q) >= FR.DELTA_Q90_WAD) return true;
    }
    return false;
  }

  /** Committed / EnsembleStep: (tick indexed, uint256[] of the active slots in slot order). */
  private emitWords(topic: bigint, T: bigint, mask: number, ws: readonly bigint[]): void {
    const out: bigint[] = [];
    for (let m = 0; m < FR.MAX_SLOTS; m++) if ((mask >> m) & 1) out.push(ws[m]!);
    this.emit([topic, BigInt.asUintN(64, T)], [32n, BigInt(out.length), ...out]);
  }

  private close(c: Core, w: Work, T: bigint, log: LogRecord | null, hasTruth: boolean): void {
    const s = this.s;
    const model = c.mode === FR.MODE_MODEL;
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const mk = s.mk[m]!;
      let tsa = mk.tsa;
      let tba = mk.tba;
      const ownDu = mk.ownDu;
      if (hasTruth) [tsa, tba] = this.resync(mk, m, T, log!, tsa, tba, c.driftTolQ24);
      if (ownDu !== 0n) mk.ownDu = 0n;
      const uT = Q.uQ24(tsa, tba);
      w.uT[m] = uT;
      let fw = mk.fl;
      let peak = Q.toQ15(uT);
      const hmax = (fw >> 224n) & 0xffffn;
      if (hmax > peak) peak = hmax;
      mk.uHist = Q.put16(mk.uHist, Number(T & 15n), peak);
      if (model) {
        const du = Q.rshift(uT, 4) - ((fw >> 168n) & 0xffffffn) - (ownDu << 5n);
        let lanes = BigInt.asUintN(24, ewma(fw, 0, du, 2));
        lanes |= BigInt.asUintN(24, ewma(fw, 24, du, 5)) << 24n;
        lanes |= BigInt.asUintN(24, ewma(fw, 48, Q.lane24(fw, 120), 2)) << 48n;
        fw = (fw & ~FLOW_EWMA_MASK) | lanes;
      }
      w.fw[m] = fw;
    }
    const a = s.aaveState;
    w.ua = a.uaCur;
    if (model) {
      a.m9 = Q.sat32(a.m9 + Q.rshift(a.uaCur - a.uaPrevTick - a.m9, 2));
      a.uaPrevTick = a.uaCur;
      a.sentinel = 1n;
      w.m9 = a.m9;
    }
  }

  private resync(
    mk: Market,
    m: number,
    T: bigint,
    log: LogRecord,
    tsa: bigint,
    tba: bigint,
    tol: bigint,
  ): [bigint, bigint] {
    let [ok, tTsa, tTba] = truthOf(log, m, mk.idTag);
    if (!ok) return [tsa, tba];
    if (tTsa > Q.MAX104) tTsa = Q.MAX104;
    if (tTba > Q.MAX104) tTba = Q.MAX104;
    const uM = Q.uQ24(tsa, tba);
    const uTr = Q.uQ24(tTsa, tTba);
    if (uM === uTr) return [tsa, tba];
    const d = uM > uTr ? uM - uTr : uTr - uM;
    if (d >= DRIFT_REPORT_Q24) {
      this.emit([EV.MirrorDrift, BigInt.asUintN(64, T), mk.marketId], [tsa, tba, tTsa, tTba]);
      if (d > tol) this.strike(T, FR.STRIKE_DRIFT);
    }
    mk.tsa = tTsa;
    mk.tba = tTba;
    return [tTsa, tTba];
  }

  private predict(c: Core, w: Work, T: bigint): void {
    const s = this.s;
    const W = s.W as unknown as B.Word6;
    const V = s.V as unknown as B.Word2;
    const ua15 = Q.toQ15(w.ua);
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const mk = s.mk[m]!;
      const fw = w.fw[m]!;
      const uT = w.uT[m]!;
      const fWord = this.features(w, m);
      let e = (fWord & 0xffffffffn) << 64n;
      e |= BigInt.asUintN(16, aaveDuQ12(ua15, fw >> 240n)) << 96n;
      e |= 4096n << 112n;
      let x: [bigint, bigint];
      if (fw & (FR.X_IN_RING << 208n)) {
        const prev = mk.ring[Number(c.lastTick % BigInt(c.ringLen))]!;
        x = [prev[0]!, prev[1]!];
      } else {
        x = [mk.x[0], mk.x[1]];
      }
      x = this.brain.step(x, e, BigInt(c.leakShift));
      w.x0[m] = x[0];
      w.x1[m] = x[1];
      const qE = this.brain.predict(W, x, fWord);
      const qL = this.brain.predictLin(V, fWord);
      w.w2[m] =
        commitWord(fWord, uT, qE, qL, mk.th, mk.hx) | (T << FR.RING_TICK_SHIFT) | strata(uT, (fw >> 208n) & 0x7fffn);
      mk.fl = nextFlow(fw, uT, ua15, true);
    }
  }

  private predictBaseline(c: Core, w: Work, T: bigint): void {
    const s = this.s;
    const ua15 = Q.toQ15(w.ua);
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const mk = s.mk[m]!;
      const uT = w.uT[m]!;
      w.w2[m] =
        commitBaseline(uT, mk.th, w.ua, s.params) |
        (T << FR.RING_TICK_SHIFT) |
        strata(uT, (w.fw[m]! >> 208n) & 0x7fffn);
      mk.fl = nextFlow(0n, uT, ua15, false);
    }
  }

  /** ForesightTick._features: f1..f5 (lanes 0..4) and f9 (lane 8), centred, scaled, int16 Q12. */
  private features(w: Work, m: number): bigint {
    const uT = w.uT[m]!;
    const fw = w.fw[m]!;
    const f2 = this.f2((uT * Q.WAD) >> 24n);
    const [c0, c1, s0, s1] = this.SC;
    let f = scaled(4n * uT - (1n << 25n), c0, s0, 0);
    f |= scaled(f2 << 12n, c0, s0, 1) << 16n;
    f |= scaled(Q.lane24(fw, 0) << 9n, c0, s0, 2) << 32n;
    f |= scaled(Q.lane24(fw, 24) << 9n, c0, s0, 3) << 48n;
    f |= scaled(Q.lane24(fw, 48) << 8n, c0, s0, 4) << 64n;
    f |= scaled(32n * w.m9, c1, s1, 0) << 128n;
    return f;
  }

  /* ============================================================================================ hop B */

  private mature(c: Core, T: bigint): [bigint, bigint] {
    const s = this.s;
    const H = BigInt(c.H);
    if (T < H) return [0n, 0n];
    const idx = Number((T - H) % BigInt(c.ringLen));
    const w2s = [0n, 0n, 0n, 0n];
    const info = [0n, 0n, 0n, 0n];
    const lastGap = loadBoard(s.boards[c.kind]!.b).lastGapTick;
    const model = c.mode === FR.MODE_MODEL;
    let any = false;
    let yPacked = 0n;
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const mk = s.mk[m]!;
      const slot = mk.ring[idx]!;
      let w2 = slot[2]!;
      const tc = (w2 >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY;
      if (tc === FR.RING_EMPTY) continue;
      const reason = tc !== T - H ? FR.DROP_STALE : tc < lastGap ? FR.DROP_GAP : 0n;
      let y = 0n;
      if (reason === 0n) {
        y = Q.maxLaneU16(Q.rotr16(mk.uHist, Number((tc + 1n) & 15n)), c.H);
        if (y > Q.Q15) y = Q.Q15;
        if (model) {
          const x: B.Word2 = [slot[0]!, slot[1]!];
          const qF = this.brain.predict(s.F as unknown as B.Word6, x, w2 & FR.FEAT_MASK) + (Q.lane16(w2, 15) << 9n);
          const qFrz = this.d44.frzWide ? Q.q15Wide(qF) : Q.q15Clamped(qF);
          w2 = (w2 & ~(0xffffn << 240n)) | (qFrz << 240n);
          yPacked |= (y << BigInt(16 * m)) | (1n << BigInt(240 + m));
        }
      }
      w2s[m] = w2;
      info[m] = 1n | (reason << 8n) | (y << 16n);
      any = true;
    }
    if (!any) return [0n, 0n];
    const out = this.score(T, w2s, info) | FR.OUT_SCORED;
    if (c.mode !== FR.MODE_TRIGGER) c.tier = Number((out >> 8n) & 0xffn);
    return [out, yPacked];
  }

  /** ForesightScore.scoreV12. */
  private score(T: bigint, w2s: bigint[], info: bigint[]): bigint {
    const s = this.s;
    const c = s.core;
    const sb = s.boards[c.kind]!;
    const b = loadBoard(sb.b);
    const x: TickCtx = {
      T,
      kind: c.kind,
      model: c.mode === FR.MODE_MODEL,
      bi: Number(b.blocksDone % 9n),
      blk: 0n,
      num: 0n,
      den: 0n,
    };
    x.blk = sb.blocks[x.bi]!;
    const hxs = [0n, 0n, 0n, 0n];
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (info[m]! & 1n) hxs[m] = this.scoreOne(sb, b, x, m, w2s[m]!, info[m]!);
    }
    sb.blocks[x.bi] = x.blk;
    let out = 0n;
    if (c.mode !== FR.MODE_TRIGGER) {
      if (x.den !== 0n) b.eMinQ10 = this.eprocess(sb, Number(T % BigInt(c.H)), x.num, x.den, c.H);
      out = this.evaluate(sb, b, BigInt(c.H), T) | (BigInt(b.tier) << 8n);
    }
    sb.b = packBoard(b);
    if (x.model) {
      const ws = hxs.map((h, m) => (h !== 0n ? h : s.mk[m]!.hx));
      this.emitWords(EV.EnsembleStep, T, c.activeMask, ws);
    }
    return out;
  }

  private scoreOne(sb: ScoreBoard, b: Board, x: TickCtx, m: number, w2: bigint, inf: bigint): bigint {
    const mk = this.s.mk[m]!;
    const reason = (inf >> 8n) & 0xffn;
    if (reason !== 0n) {
      this.emit([EV.LabelDropped, (w2 >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY, mk.marketId], [reason]);
      if (reason !== FR.DROP_RESET && b.nDropped < 0xffffffn) b.nDropped += 1n;
      return 0n;
    }
    let y = (inf >> 16n) & 0xffffn;
    if (y > Q.Q15) y = Q.Q15;
    const [add, covered, hx] = this.label(mk, b, w2, y, x.model);
    this.addToBlock(sb, b, x, add);
    x.num += ((add >> 56n) & M56) - (add & M56);
    const cap = this.d44.scoreCap;
    const qP = Q.scored((w2 >> 192n) & 0xffffn, cap);
    const qC = Q.scored((w2 >> 208n) & 0xffffn, cap);
    x.den += 9n * (qP > qC ? qP - qC : qC - qP);
    b.nLabels = BigInt.asUintN(40, b.nLabels + 1n);
    const data = [BigInt(x.kind), y * Q.WAD_PER_Q15, w2, covered ? 1n : 0n];
    this.emit([EV.Scored, BigInt.asUintN(64, x.T), BigInt(m)], data);
    return hx;
  }

  /** ForesightScore.labelV12: [block increment, covered, hx written (0 outside MODEL)]. */
  private label(mk: Market, b: Board, w2: bigint, y: bigint, model: boolean): [bigint, boolean, bigint] {
    const p = this.s.params;
    const ens = this.s.ens;
    const cap = this.d44.scoreCap;
    let hits = 0;
    let tw = mk.th;
    const qPub = (w2 >> 192n) & 0xffffn;
    const covered = !(y > qPub);
    let inc = Q.loss10(y, Q.scored(qPub, cap)) | (1n << 232n) | ((covered ? 1n : 0n) << 224n);
    const lw = [0n, 0n, 0n, 0n, 0n]; // [CP1, CP2, CP3, ESN, LIN]
    // One ACI lane: the loss on the (scored) lane, then theta on the miss of the committed lane.
    const lane = (laneBit: bigint, off: number, gamma: bigint): bigint => {
      const q = (w2 >> laneBit) & 0xffffn;
      const l = Q.loss10(y, Q.scored(q, cap));
      const [t, hit] = Q.aci(Q.lane24(tw, off), gamma, y > q);
      hits += hit;
      tw = Q.put(tw, off, 24, t);
      return l;
    };
    const lCp1 = lane(208n, 24, p.gCp);
    inc |= lCp1 << 56n;
    lw[0] = lCp1;
    if (model) {
      const lEsn = lane(144n, 0, p.gModel);
      inc |= lEsn << 112n;
      lw[3] = lEsn;
      const lFrz = lane(240n, 72, p.gFrz);
      inc |= lFrz << 168n;
      lw[4] = lane(224n, 48, p.gLin);
      lw[1] = lane(80n, 96, ens & 0xffffffffn);
      lw[2] = lane(96n, 120, (ens >> 32n) & 0xffffffffn);
      const [t, hit] = Q.aci(Q.lane24(tw, 144), (ens >> 64n) & 0xffffffffn, !covered);
      hits += hit;
      tw = Q.put(tw, 144, 24, t);
    }
    if (Q.ux(tw, 168, 24) !== 0xffffffn) tw = Q.u256(tw + ((1n << 168n) | ((covered ? 1n : 0n) << 192n)));
    if ((w2 & (1n << 184n)) !== 0n && Q.ux(tw, 216, 16) !== 0xffffn) {
      tw = Q.u256(tw + ((1n << 216n) | ((covered ? 1n : 0n) << 232n)));
    }
    mk.th = tw;
    let hx = 0n;
    if (model) {
      hx = Q.hedgeStep(mk.hx, lw, BigInt.asUintN(32, ens >> 96n));
      mk.hx = hx;
    }
    if (hits !== 0) {
      const ch = b.clampHits + BigInt(hits);
      b.clampHits = ch > 0xffffffn ? 0xffffffn : ch;
    }
    return [inc, covered, hx];
  }

  private addToBlock(sb: ScoreBoard, b: Board, x: TickCtx, add: bigint): void {
    let blk = Q.u256(x.blk + add);
    blk |= BLOCK_SENTINEL;
    if (((blk >> 232n) & 0xffn) === FR.BLOCK_LABELS) {
      sb.blocks[x.bi] = blk;
      this.closeBlock(sb, b, blk);
      x.bi = Number(b.blocksDone % 9n);
      blk = BLOCK_SENTINEL;
    }
    x.blk = blk;
  }

  private closeBlock(sb: ScoreBoard, b: Board, blk: bigint): void {
    let win = sb.window + (blk & SUMS) + (((blk >> 224n) & 0xffn) << 224n) + (FR.BLOCK_LABELS << 240n);
    if (b.blocksDone >= BigInt(FR.WINDOW_BLOCKS)) {
      const old = sb.blocks[Number((b.blocksDone + 1n) % 9n)]!;
      win -= (old & SUMS) + (((old >> 224n) & 0xffn) << 224n) + (FR.BLOCK_LABELS << 240n);
    }
    if (win < 0n || win > Q.M256) throw new Revert("Panic(0x11)");
    sb.window = win;
    b.blocksDone = BigInt.asUintN(24, b.blocksDone + 1n);
    const tp = this.s.tp;
    const [, cov, n, lRef] = Q.windowStats(win);
    let bits = 0;
    if (lRef * 512n >= tp.lossMinQ24 * 10n * n) bits |= FR.B_LOSS_OK;
    if (cov >= tp.covOpenLoQ24 && cov <= tp.covOpenHiQ24) bits |= FR.B_COV_OPEN;
    if (cov >= tp.covCloseLoQ24 && cov <= tp.covCloseHiQ24) bits |= FR.B_COV_STAY;
    b.bits = bits;
  }

  /** ForesightScore.eprocessV12 on lane j; returns floor(ln(min_{j<H} E_j) * 2^10). */
  private eprocess(sb: ScoreBoard, j: number, num: bigint, den: bigint, H: number): bigint {
    if (den === 0n) return Q.minLaneU16(sb.shadow, H) - 32768n;
    const wi = j >> 1;
    const sh = BigInt((j & 1) * 128);
    const lw = sb.lanes[wi]!;
    const [lane, logE] = Q.eprocessLane((lw >> sh) & M128, num, den);
    sb.lanes[wi] = (lw & ~(M128 << sh)) | (lane << sh);
    sb.shadow = Q.put16(sb.shadow, j, Q.sat16(logE >> 14n) + 32768n);
    return Q.minLaneU16(sb.shadow, H) - 32768n;
  }

  /** ForesightScore.evaluateV12. */
  private evaluate(sb: ScoreBoard, b: Board, H: bigint, T: bigint): bigint {
    const tp = this.s.tp;
    const eMin = b.eMinQ10 << 14n;
    const from = b.tier;
    let to = 0;
    let reason: number;
    if (T < b.holdUntil || b.nDropped * 10_000n > tp.dropMaxBps * (b.nLabels + b.nDropped)) {
      reason = FR.R_INTEGRITY;
    } else if (
      b.blocksDone < BigInt(FR.WINDOW_BLOCKS) ||
      b.nLabels < tp.minLabelsPerH * H ||
      (b.bits & FR.B_LOSS_OK) === 0
    ) {
      reason = FR.R_NO_EVIDENCE;
    } else if ((b.bits & (from === FR.TIER_CLOSED ? FR.B_COV_OPEN : FR.B_COV_STAY)) === 0) {
      reason = FR.R_MISCALIBRATED;
    } else if (from === FR.TIER_EARNED) {
      to = eMin < tp.eCloseQ24 ? FR.TIER_CALIBRATED : FR.TIER_EARNED;
      reason = to === FR.TIER_EARNED ? FR.R_OK : FR.R_EVIDENCE_LOST;
    } else {
      to = eMin >= tp.eOpenQ24 ? FR.TIER_EARNED : FR.TIER_CALIBRATED;
      reason = to === FR.TIER_EARNED ? FR.R_EVIDENCE : FR.R_OK;
    }
    let out = 0n;
    if (to !== from) {
      const [ratio, cov] = Q.windowStats(sb.window);
      const rW = (ratio * Q.WAD) >> 24n;
      const eW = (eMin * Q.WAD) >> 24n;
      const U64 = (1n << 64n) - 1n;
      const I64 = (1n << 63n) - 1n;
      this.emit(
        [EV.TierChanged],
        [
          BigInt(from),
          BigInt(to),
          BigInt(reason),
          rW > U64 ? U64 : rW,
          (cov * Q.WAD) >> 24n,
          Q.u256(Q.clamp(eW, -I64 - 1n, I64)),
        ],
      );
      out = FR.OUT_TIER_CHANGED | (to < from ? FR.OUT_DOWNGRADE : 0n);
    }
    b.tier = to;
    b.reason = reason;
    return out;
  }

  /* ============================================================================================ hop C */

  private learn(c: Core, T: bigint, yPacked: bigint): void {
    const s = this.s;
    const idx = Number((T - BigInt(c.H)) % BigInt(c.ringLen));
    let W = s.W as unknown as B.Word6;
    let V = s.V as unknown as B.Word2;
    const p = s.params;
    const freeze = c.flags & FR.F_FREEZE_BIAS ? FR.FREEZE_BIAS : 0n;
    let n = 0n;
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((yPacked >> BigInt(240 + m)) & 1n) === 0n) continue;
      const slot = s.mk[m]!.ring[idx]!;
      const x: B.Word2 = [slot[0]!, slot[1]!];
      const f = slot[2]! & FR.FEAT_MASK;
      const y = ((yPacked >> BigInt(16 * m)) & 0xffffn) << 9n;
      const q = this.brain.predict(W, x, f);
      W = this.brain.update(W, x, f, y, q, p.eta | freeze) as unknown as B.Word6;
      const ql = this.brain.predictLin(V, f);
      V = this.brain.updateLin(V, f, y, ql, p.linEta | freeze) as unknown as B.Word2;
      n += 1n;
    }
    if (n === 0n) return;
    s.W = [...W];
    s.V = [...V];
    const h = weightsHash(s.W);
    s.wHash = h;
    this.emit([EV.TrainStep, BigInt.asUintN(64, T)], [n, h]);
  }

  /* ============================================================================================ helpers */

  private init(c: Core, T: bigint, log: LogRecord | null, hasTruth: boolean): void {
    const s = this.s;
    const a = s.aaveState;
    if (hasTruth) {
      const aw = truthAave(log!);
      if (aw !== 0n) a.uaCur = BigInt.asUintN(32, aaveU(aw >> 128n, aw & M128, s.aave.rfBps));
    }
    a.uaPrevTick = a.uaCur;
    a.m9 = 0n;
    a.sentinel = 1n;
    const ua15 = Q.toQ15(a.uaCur);
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const mk = s.mk[m]!;
      if (hasTruth) {
        const [ok, tTsa, tTba] = truthOf(log!, m, mk.idTag);
        if (ok) {
          mk.tsa = tTsa > Q.MAX104 ? Q.MAX104 : tTsa;
          mk.tba = tTba > Q.MAX104 ? Q.MAX104 : tTba;
        }
      }
      mk.ownDu = 0n;
      const uT = Q.uQ24(mk.tsa, mk.tba);
      const u15 = Q.toQ15(uT);
      mk.fl = (Q.toQ20(uT) << 168n) | (BigInt.asUintN(16, u15) << 224n) | (BigInt.asUintN(16, ua15) << 240n);
      mk.uHist = Q.put16(0n, Number(T & 15n), u15);
    }
    c.inited = true;
    c.lastTick = BigInt.asUintN(32, T);
    c.lastTickTs = BigInt.asUintN(32, this.env.timestamp);
    s.core = c;
    if (T !== 0n) {
      for (const sb of s.boards) {
        const b = loadBoard(sb.b);
        if (b.holdUntil !== 0n) {
          b.holdUntil = BigInt.asUintN(40, T + b.holdUntil);
          sb.b = packBoard(b);
        }
      }
    }
  }

  private lostHop(c: Core): void {
    const s = this.s;
    const T = c.pendingB;
    if (c.flags & FR.F_LEARN_DUE) {
      this.emit([EV.LearnLost, BigInt.asUintN(64, T)], []);
      return;
    }
    if (T < BigInt(c.H)) return;
    const idx = Number((T - BigInt(c.H)) % BigInt(c.ringLen));
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const mk = s.mk[m]!;
      const tc = (mk.ring[idx]![2]! >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY;
      if (tc === FR.RING_EMPTY) continue;
      this.emit([EV.LabelDropped, tc, mk.marketId], [FR.DROP_HOP_LOST]);
      const sb = s.boards[c.kind]!;
      const b = loadBoard(sb.b);
      if (b.nDropped < 0xffffffn) {
        b.nDropped += 1n;
        sb.b = packBoard(b);
      }
    }
  }

  /** ForesightScore.strike: on the current kind's board in storage. */
  private strike(T: bigint, cause: number): void {
    const s = this.s;
    const sb = s.boards[s.core.kind]!;
    const b = loadBoard(sb.b);
    const until = T + s.tp.holdTicks;
    if (until > b.holdUntil) b.holdUntil = BigInt.asUintN(40, until);
    if (b.strikes < 0xffffffn) b.strikes += 1n;
    sb.b = packBoard(b);
    this.emit([EV.IntegrityStrike, BigInt.asUintN(64, T)], [BigInt(cause), b.holdUntil]);
  }

  /* ============================================================================================ OWNER */

  /** ForesightAdmin.initialize (the constructor). */
  private initialize(d: Deployment): void {
    const s = this.s;
    if (d.mode > FR.MODE_TRIGGER || d.kind >= FR.N_KINDS) throw new Revert("InvalidParams");
    s.core.mode = d.mode;
    s.core.kind = d.kind;
    this.setModel(d.model);
    this.setTiers(d.tiers);
    this.applyEns(d.ens);
    s.W = [...d.w0];
    s.F = [...d.w0];
    s.V = [...d.v0];
    s.wHash = weightsHash(d.w0);
    for (const sb of s.boards) resetBoard(sb);
    s.store = { store: 0n, chainId: 0n, gasLimit: FR.PUBLISH_GAS, timeoutBlocks: 20n, maxTtl: 900n };
    s.aave.rfBps = 1500n;
    s.aaveState.sentinel = 1n;
  }

  private setModel(mp: ModelParams): void {
    if (
      mp.H < FR.MIN_H ||
      mp.H > FR.MAX_H ||
      (mp.leakShift !== 1 && mp.leakShift !== 2) ||
      mp.etaQ24 > Q.Q24 ||
      mp.linEtaQ24 > Q.Q24 ||
      mp.gammaModelQ24 > Q.Q24 ||
      mp.gammaLinQ24 > Q.Q24 ||
      mp.gammaCpQ24 > Q.Q24 ||
      mp.gammaFrzQ24 > Q.Q24
    ) {
      throw new Revert("InvalidParams");
    }
    const c = this.s.core;
    c.H = mp.H;
    c.leakShift = mp.leakShift;
    c.ringLen = mp.H + 1;
    this.s.params = {
      eta: mp.etaQ24,
      linEta: mp.linEtaQ24,
      gModel: mp.gammaModelQ24,
      gLin: mp.gammaLinQ24,
      gCp: mp.gammaCpQ24,
      gFrz: mp.gammaFrzQ24,
      handA: mp.handAQ24,
      handB: mp.handBQ24,
    };
  }

  private setTiers(tp: TierParams): void {
    if (
      tp.covCloseLoQ24 > tp.covOpenLoQ24 ||
      tp.covOpenLoQ24 > tp.covOpenHiQ24 ||
      tp.covOpenHiQ24 > tp.covCloseHiQ24 ||
      tp.eCloseQ24 > tp.eOpenQ24 ||
      tp.dropMaxBps > 10_000n ||
      tp.holdTicks === 0n
    ) {
      throw new Revert("InvalidParams");
    }
    this.s.tp = { ...tp };
    this.s.core.driftTolQ24 = tp.driftTolQ24;
    this.s.core.maxTickGapSecs = tp.maxTickGapSecs;
  }

  private applyEns(e: EnsParams): void {
    if (
      e.gammaCp2Q24 > Q.Q24 ||
      e.gammaCp3Q24 > Q.Q24 ||
      e.gammaEnsQ24 > Q.Q24 ||
      e.alphaQ24 !== 0n ||
      e.betaQ24 >= 256n * Q.Q24
    ) {
      throw new Revert("InvalidParams");
    }
    this.s.ens = ensWordOf(e);
  }

  setTierParams(tp: TierParams): void {
    if (this.s.configLocked) throw new Revert("ConfigIsLocked");
    this.setTiers(tp);
  }

  setEnsParams(e: EnsParams): void {
    if (this.s.configLocked) throw new Revert("ConfigIsLocked");
    this.applyEns(e);
  }

  setModelParams(mp: ModelParams): void {
    if (this.s.configLocked) throw new Revert("ConfigIsLocked");
    const c = this.s.core;
    const reset = mp.H !== c.H || mp.leakShift !== c.leakShift;
    this.setModel(mp);
    if (reset) this.resetSlotsInternal();
  }

  private sub(chainId: bigint, contract: bigint, topic0: bigint, topic1: bigint): void {
    const f = this.s.filters;
    const same = (x: Filter) =>
      x.chainId === chainId && x.contract === contract && x.topic0 === topic0 && x.topic1 === topic1;
    if (f.some(same)) return;
    f.push({ chainId, contract, topic0, topic1 });
  }

  private unsub(chainId: bigint, contract: bigint, topic0: bigint, topic1: bigint): void {
    const f = this.s.filters;
    const same = (x: Filter) =>
      x.chainId === chainId && x.contract === contract && x.topic0 === topic0 && x.topic1 === topic1;
    const i = f.findIndex(same);
    if (i < 0) return;
    f[i] = f[f.length - 1]!;
    f.pop();
  }

  private subSlot(mk: Market, on: boolean): void {
    const topics = [
      FR.MORPHO_SUPPLY,
      FR.MORPHO_WITHDRAW,
      FR.MORPHO_BORROW,
      FR.MORPHO_REPAY,
      FR.MORPHO_LIQUIDATE,
      FR.MORPHO_ACCRUE,
    ];
    const n = mk.accrue ? 6 : 5;
    for (let k = 0; k < n; k++) {
      if (on) this.sub(mk.chainId, mk.emitter, topics[k]!, mk.marketId);
      else this.unsub(mk.chainId, mk.emitter, topics[k]!, mk.marketId);
    }
  }

  setSlot(i: number, cfg: SlotConfig): void {
    if (i >= FR.MAX_SLOTS || cfg.chainId === 0n || cfg.emitter === 0n || cfg.marketId === 0n || cfg.publishId === 0n) {
      throw new Revert("InvalidParams");
    }
    const s = this.s;
    const mk = s.mk[i]!;
    const c = s.core;
    if ((c.activeMask >> i) & 1) {
      this.subSlot(mk, false);
      s.route.delete(routeKey(mk.chainId, mk.emitter, mk.marketId));
      this.dropPendingOf(mk, c);
    }
    const key = routeKey(cfg.chainId, cfg.emitter, cfg.marketId);
    if ((s.route.get(key) ?? 0) !== 0) throw new Revert("InvalidParams");
    s.route.set(key, i + 1);
    mk.chainId = cfg.chainId;
    mk.emitter = cfg.emitter;
    mk.accrue = cfg.accrue;
    mk.marketId = cfg.marketId;
    mk.publishId = cfg.publishId;
    mk.ownAdapter = cfg.ownAdapter;
    mk.tsa = 0n;
    mk.tba = 0n;
    mk.ownDu = 0n;
    mk.idTag = BigInt.asUintN(32, cfg.marketId);
    mk.th = 0n;
    mk.hx = Q.HEDGE_INIT;
    for (let r = 0; r < FR.RING; r++) mk.ring[r] = [1n, 1n, RING_EMPTY_W2];
    this.subSlot(mk, true);
    c.activeMask |= 1 << i;
    this.resetSlotsInternal();
  }

  resetSlots(): void {
    this.resetSlotsInternal();
  }

  private resetSlotsInternal(): void {
    const s = this.s;
    const c = { ...s.core };
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const mk = s.mk[m]!;
      this.dropPendingOf(mk, c);
      mk.x = [0n, 0n];
      mk.fl = 0n;
      mk.ownDu = 0n;
      mk.uHist = 0n;
      s.cursor.delete(mk.chainId);
    }
    s.cursor.delete(s.clock.chainId);
    this.rebaseBoards(c.lastTick);
    this.emit([EV.SlotsReset], [c.lastTick]);
    if (c.flags & FR.F_LEARN_DUE) this.emit([EV.LearnLost, c.pendingB], []);
    c.inited = false;
    c.lastTick = 0n;
    c.pendingB = 0n;
    c.flags &= ~FR.F_LEARN_DUE;
    s.core = c;
  }

  private rebaseBoards(lastTick: bigint): void {
    for (const sb of this.s.boards) {
      const b = loadBoard(sb.b);
      const hold = b.holdUntil;
      const rest = hold > lastTick ? hold - lastTick : 0n;
      if (rest !== hold || b.lastGapTick !== 0n) {
        b.holdUntil = rest;
        b.lastGapTick = 0n;
        sb.b = packBoard(b);
      }
    }
  }

  /** ForesightAdmin._dropPending: LabelDropped(RESET) for every unmatured commitment, then the ring is marked empty. */
  private dropPendingOf(mk: Market, c: Core): void {
    for (let r = 0; r < FR.RING; r++) {
      const w2 = mk.ring[r]![2]!;
      const tc = (w2 >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY;
      if (tc === FR.RING_EMPTY) continue;
      const H = BigInt(c.H);
      const unscored = c.pendingB !== 0n && (c.flags & FR.F_LEARN_DUE) === 0 && tc + H === c.pendingB;
      if (c.inited && (tc + H > c.lastTick || unscored)) {
        this.emit([EV.LabelDropped, tc, mk.marketId], [FR.DROP_RESET]);
      }
      mk.ring[r]![2] = w2 | RING_EMPTY_W2;
    }
  }

  dropPending(): void {
    const c = this.s.core;
    for (let m = 0; m < FR.MAX_SLOTS; m++) if ((c.activeMask >> m) & 1) this.dropPendingOf(this.s.mk[m]!, c);
  }

  setClock(clock: number, chainId: bigint, emitter: bigint, topic: bigint): void {
    const s = this.s;
    if (clock === FR.CLOCK_CRON) {
      if (!(FR.CRON as readonly bigint[]).includes(topic)) throw new Revert("InvalidParams");
      chainId = this.env.chainId;
      emitter = FR.CRON_EMITTER;
    } else if (clock !== FR.CLOCK_TAPE || chainId === 0n || emitter === 0n || topic === 0n) {
      throw new Revert("InvalidParams");
    }
    const c = s.core;
    if (c.clock !== FR.CLOCK_NONE) this.clockFilter(c.clock, false);
    s.clock = { chainId: BigInt.asUintN(64, chainId), emitter };
    s.clockTopic = topic;
    c.clock = clock;
    c.topicTag = BigInt.asUintN(32, topic);
    this.clockFilter(clock, true);
  }

  private clockFilter(clock: number, on: boolean): void {
    const s = this.s;
    const [a, b] = clock === FR.CLOCK_CRON ? [s.clockTopic, FR.IGNORE] : [FR.TAPE_TICK, s.clockTopic];
    if (on) this.sub(s.clock.chainId, s.clock.emitter, a, b);
    else this.unsub(s.clock.chainId, s.clock.emitter, a, b);
  }

  setStore(chainId: bigint, store: bigint, gasLimit: bigint, timeoutBlocks: bigint, maxTtl: bigint): void {
    if (
      store === 0n ||
      chainId === 0n ||
      chainId > (1n << 40n) - 1n ||
      gasLimit < 100_000n ||
      gasLimit > 0xffffffn ||
      timeoutBlocks === 0n ||
      maxTtl === 0n
    ) {
      throw new Revert("InvalidParams");
    }
    const s = this.s;
    const old = s.store;
    if (old.store !== 0n) this.unsub(old.chainId, old.store, FR.FORECAST_ACK, this.self);
    s.store = { store, chainId, gasLimit, timeoutBlocks, maxTtl };
    this.sub(chainId, store, FR.FORECAST_ACK, this.self);
  }

  setAave(chainId: bigint, emitter: bigint, reserve: bigint, rfBps: bigint): void {
    if (chainId === 0n || emitter === 0n || reserve === 0n || rfBps >= 10_000n) throw new Revert("InvalidParams");
    const s = this.s;
    if (s.aave.emitter !== 0n) this.unsub(s.aave.chainId, s.aave.emitter, FR.AAVE_RDU, s.aaveReserve);
    s.aave = { emitter, chainId: BigInt.asUintN(64, chainId), rfBps };
    s.aaveReserve = reserve;
    this.sub(chainId, emitter, FR.AAVE_RDU, reserve);
  }

  setRR(rr: bigint, chainId: bigint, vault: bigint, allocator: bigint): void {
    const s = this.s;
    if (s.rr.allocator !== 0n) this.unsub(s.rr.chainId, s.rr.allocator, FR.REBALANCE_PROCESSED, s.rr.vault);
    s.rr = { rr, chainId: BigInt.asUintN(64, chainId), vault, allocator };
    if (allocator !== 0n) this.sub(chainId, allocator, FR.REBALANCE_PROCESSED, vault);
  }

  setFlags(flags: number): void {
    const settable = FR.F_SPLIT | FR.F_SYNTH_INDEX | FR.F_KEEPER | FR.F_FREEZE_BIAS;
    if (flags & ~settable) throw new Revert("InvalidParams");
    const c = this.s.core;
    const splitChange = ((c.flags ^ flags) & FR.F_SPLIT) !== 0;
    c.flags = (c.flags & ~settable) | flags;
    if (splitChange) {
      if (flags & FR.F_SPLIT) this.sub(this.env.chainId, this.self, FR.TICK_CONTINUE_V12, FR.IGNORE);
      else this.unsub(this.env.chainId, this.self, FR.TICK_CONTINUE_V12, FR.IGNORE);
      this.resetSlotsInternal();
    }
  }

  /** ForesightAdmin.lockConfig: ConfigLocked(tierParamsHash, modelParamsHash, stateHash) (spec-v1.2 7.8). */
  lockConfig(): void {
    const s = this.s;
    s.configLocked = true;
    const c = s.core;
    const p = s.params;
    const mp: ModelParams = {
      H: c.H,
      leakShift: c.leakShift,
      etaQ24: p.eta,
      linEtaQ24: p.linEta,
      gammaModelQ24: p.gModel,
      gammaLinQ24: p.gLin,
      gammaCpQ24: p.gCp,
      gammaFrzQ24: p.gFrz,
      handAQ24: p.handA,
      handBQ24: p.handB,
    };
    this.emit([EV.ConfigLocked], [tierParamsHash(s.tp), modelParamsHash(mp, ensOfWord(s.ens)), s.stateHash]);
  }

  /** ForesightState.setKind. */
  setKind(kind: number, reset: boolean): void {
    if (kind >= FR.N_KINDS) throw new Revert("InvalidParams");
    const s = this.s;
    if (reset) resetBoard(s.boards[kind]!);
    const c = s.core;
    c.kind = kind;
    c.tier = c.mode === FR.MODE_TRIGGER ? FR.TIER_CLOSED : loadBoard(s.boards[kind]!.b).tier;
    this.emit([EV.KindSet], [BigInt(kind)]);
  }

  /** ForesightState.freezeTwin: FROZEN := W, theta_FRZ := theta_ESN, unmatured commitments dropped, biases frozen. */
  freezeTwin(): void {
    const s = this.s;
    this.dropPending();
    s.F = [...s.W];
    const frz = 0xffffffn << BigInt(24 * FR.TH_FRZ);
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((s.core.activeMask >> m) & 1) === 0) continue;
      const mk = s.mk[m]!;
      const esn = (mk.th >> BigInt(24 * FR.TH_ESN)) & 0xffffffn;
      mk.th = (mk.th & ~frz) | (esn << BigInt(24 * FR.TH_FRZ));
    }
    s.core.flags |= FR.F_FREEZE_BIAS;
    const h = weightsHash(s.W);
    s.wHash = h;
    this.emit([EV.TwinFrozen], [h]);
  }

  /** ForesightViews.exportState. */
  exportState(): InitState {
    const s = this.s;
    const c = s.core;
    const st: InitState = {
      w: [...s.W],
      f: [...s.F],
      v: [...s.V],
      tsa: [0n, 0n, 0n, 0n],
      tba: [0n, 0n, 0n, 0n],
      theta: Array.from({ length: 4 }, () => new Array<bigint>(7).fill(0n)),
      hedge: [0n, 0n, 0n, 0n],
      aaveUQ24: s.aaveState.uaCur,
      freezeBias: (c.flags & FR.F_FREEZE_BIAS) !== 0,
      hasBoard: true,
      board: { header: 0n, window: 0n, blocks: [] },
    };
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const mk = s.mk[m]!;
      st.tsa[m] = mk.tsa;
      st.tba[m] = mk.tba;
      for (let k = 0; k < FR.N_THETA; k++) st.theta[m]![k] = Q.lane24(mk.th, 24 * k);
      st.hedge[m] = mk.hx & Q.HX_V_MASK;
    }
    const sb = s.boards[c.kind]!;
    const hw = sb.b;
    const hold = (hw >> 160n) & ((1n << 40n) - 1n);
    const rest = !c.inited ? hold : hold > c.lastTick ? hold - c.lastTick : 0n;
    st.board = { header: normaliseBoardWord(hw, rest, s.tp.holdTicks), window: sb.window, blocks: [...sb.blocks] };
    return st;
  }

  /** ForesightState.initState. */
  initState(expectedHash: bigint, st: InitState): void {
    const s = this.s;
    if (s.configLocked) throw new Revert("ConfigIsLocked");
    const h = stateHashOf(st);
    if (h !== expectedHash) throw new Revert("HashMismatch");
    for (const row of st.theta) {
      for (const t of row) if (t < Q.THETA_LO_Q24 || t > Q.THETA_HI_Q24) throw new Revert("InvalidParams");
    }
    this.resetSlotsInternal();
    s.W = [...st.w];
    s.F = [...st.f];
    s.V = [...st.v];
    const c = s.core;
    for (let m = 0; m < FR.MAX_SLOTS; m++) {
      if (((c.activeMask >> m) & 1) === 0) continue;
      const hv = st.hedge[m]!;
      let mx = -(1n << 255n);
      for (let i = 0; i < 5; i++) mx = Q.bmax(mx, Q.lane32(hv, i));
      if (hv > Q.HX_V_MASK || mx !== 0n) throw new Revert("InvalidParams");
      const mk = s.mk[m]!;
      mk.tsa = st.tsa[m]! > Q.MAX104 ? Q.MAX104 : st.tsa[m]!;
      mk.tba = st.tba[m]! > Q.MAX104 ? Q.MAX104 : st.tba[m]!;
      let tw = (mk.th >> BigInt(24 * FR.N_THETA)) << BigInt(24 * FR.N_THETA);
      for (let k = 0; k < FR.N_THETA; k++) tw |= BigInt.asUintN(24, st.theta[m]![k]!) << BigInt(24 * k);
      mk.th = tw;
      mk.hx = Q.hedgeRebuildCache(hv);
    }
    s.aaveState.uaCur = st.aaveUQ24;
    const sb = s.boards[c.kind]!;
    let hw = sb.b;
    if (st.hasBoard) {
      hw = st.board.header;
      sb.window = st.board.window;
      sb.blocks = [...st.board.blocks];
    }
    hw = normaliseBoardWord(hw, (hw >> 160n) & ((1n << 40n) - 1n), s.tp.holdTicks);
    sb.b = hw;
    resetLanes(sb);
    c.tier = c.mode === FR.MODE_TRIGGER ? FR.TIER_CLOSED : Number((hw >> 112n) & 0xffn);
    if (st.freezeBias) c.flags |= FR.F_FREEZE_BIAS;
    const wh = weightsHash(st.w);
    s.wHash = wh;
    s.stateHash = h;
    this.emit([EV.StateInitialized], [h, modelHashOf(st), wh]);
  }

  /* ============================================================================================ views */

  /** The raw storage words test/twin/FRTraceWarmStart.t.sol dumps, as one JSON line (same field order). */
  dumpLine(tick: bigint, k: number, kind = 1): string {
    const s = this.s;
    const h = (v: bigint) => `"0x${hex32(v)}"`;
    const arr = (ws: readonly bigint[]) => `[${ws.map(h).join(",")}]`;
    const r = Number(tick % 9n);
    const ms = [0, 1, 2].map((m) => {
      const mk = s.mk[m]!;
      return (
        `{"mirror":${h(mirrorWord(mk))},"x":${arr(mk.x)},"flow":${h(mk.fl)},"uHist":${h(mk.uHist)},` +
        `"th":${h(mk.th)},"hx":${h(mk.hx)},"ring":${arr(mk.ring[r]!)}}`
      );
    });
    const sb = s.boards[kind]!;
    return (
      `{"tick":${tick},"fr":${k},"core":${h(packCore(s.core))},"aave":${h(aaveWord(s.aaveState))},` +
      `"wHash":${h(s.wHash)}` +
      `,"W":${arr(s.W)},"F":${arr(s.F)},"V":${arr(s.V)},"m":[${ms.join(",")}]` +
      `,"board":${arr([sb.b, sb.window, sb.shadow, ...sb.blocks])},"lanes":${arr(sb.lanes)}}`
    );
  }
}

/* ================================================================================================ free functions */

interface Work {
  uT: bigint[];
  w2: bigint[];
  x0: bigint[];
  x1: bigint[];
  fw: bigint[];
  m9: bigint;
  ua: bigint;
}

const newWork = (): Work => ({
  uT: [0n, 0n, 0n, 0n],
  w2: [0n, 0n, 0n, 0n],
  x0: [0n, 0n, 0n, 0n],
  x1: [0n, 0n, 0n, 0n],
  fw: [0n, 0n, 0n, 0n],
  m9: 0n,
  ua: 0n,
});

interface TickCtx {
  T: bigint;
  kind: number;
  model: boolean;
  bi: number;
  blk: bigint;
  num: bigint;
  den: bigint;
}

export function resetBoard(sb: ScoreBoard): void {
  sb.b = packBoard({
    nLabels: 0n,
    nDropped: 0n,
    blocksDone: 0n,
    clampHits: 0n,
    tier: FR.TIER_CLOSED,
    reason: FR.R_NO_EVIDENCE,
    bits: 0,
    strikes: 0n,
    holdUntil: 0n,
    lastGapTick: 0n,
    eMinQ10: 0n,
  });
  sb.window = WINDOW_SENTINEL;
  sb.shadow = Q.SHADOW_INIT;
  sb.blocks = new Array<bigint>(9).fill(BLOCK_SENTINEL);
  resetLanes(sb, false);
}

/** ForesightScore.resetLanes (E = 1 on every lane, shadow at 0, eMinQ10 = 0). */
export function resetLanes(sb: ScoreBoard, clearEMin = true): void {
  const init = Q.LANE_INIT | (Q.LANE_INIT << 128n);
  sb.lanes = new Array<bigint>(8).fill(init);
  sb.shadow = Q.SHADOW_INIT;
  if (clearEMin) sb.b = Q.put(sb.b, 240, 16, 0n);
}

/** ForesightTick.commitWord (spec-v1.2 3.3, 3.5, 7.2; D43 lanes). */
export function commitWord(fWord: bigint, uT: bigint, qE: bigint, qL: bigint, tw: bigint, hx: bigint): bigint {
  const th = (k: number) => Q.lane24(tw, 24 * k);
  let w2 = fWord;
  w2 |= Q.q15Wide(uT + th(FR.TH_CP2)) << 80n;
  w2 |= Q.q15Wide(uT + th(FR.TH_CP3)) << 96n;
  w2 |= Q.q15Wide(qE + th(FR.TH_ESN)) << 144n;
  w2 |= Q.q15Wide(uT + th(FR.TH_CP1)) << 208n;
  w2 |= Q.q15Wide(qL + th(FR.TH_LIN)) << 224n;
  w2 |= BigInt.asUintN(16, Q.rshift(th(FR.TH_FRZ), 9)) << 240n;
  w2 |= Q.mixQ15(hx, w2, th(FR.TH_ENS)) << 192n;
  return w2;
}

/** ForesightTick.commitBaseline (BASELINE, TRIGGER). */
export function commitBaseline(uT: bigint, tw: bigint, ua: bigint, p: Params): bigint {
  const qC = uT + Q.lane24(tw, 24 * FR.TH_CP1);
  let qH = qC;
  if (ua >= p.handA) qH = Q.bmax(qC, uT + p.handB);
  return (Q.q15Wide(qH) << 192n) | (Q.q15Wide(qC) << 208n);
}

const nextFlow = (fw: bigint, uT: bigint, ua15: bigint, xInRing: boolean): bigint =>
  (fw & FLOW_EWMA_MASK) |
  (Q.toQ20(uT) << 168n) |
  (xInRing ? FR.X_IN_RING << 208n : 0n) |
  (Q.toQ15(uT) << 224n) |
  (ua15 << 240n);

const strata = (uT: bigint, f8: bigint): bigint =>
  (uT * 20n >= 19n * Q.Q24 ? FR.STRATUM_HIGH_U : 0n) | (f8 * 10n >= 4096n ? FR.STRATUM_BIG_FLOW : 0n);

const ewma = (fw: bigint, o: number, x: bigint, k: number): bigint => {
  const m = Q.lane24(fw, o);
  return Q.sat24(m + Q.rshift(x - m, k));
};

/** ForesightTick._scaled: clip(rshift((f - c_k) * invS_k, 36), int16) as a uint16 lane. */
function scaled(f: bigint, cw: bigint, sw: bigint, k: number): bigint {
  const p = (f - Q.sx(cw, 32 * k, 32)) * Q.ux(sw, 32 * k, 32);
  return BigInt.asUintN(16, Q.sat16(Q.rshift(p, 36)));
}

/** Mirror.scale (event path): centre lane i (int32), inverse scale lane i + 2 (uint32) of the packed word. */
function scaleLevel(fQ24: bigint, packed: bigint, i: number): bigint {
  const c = Q.lane32(packed, i);
  const inv = Q.ux(packed, 32 * (i + 2), 32);
  return Q.sat16(Q.rshift((fQ24 - c) * inv, 36));
}

/** Mirror.aaveDuQ12: 32 (ua - uaLast) clipped to +-4 (Q15 in, Q12 out). */
export const aaveDuQ12 = (ua15: bigint, uaLast15: bigint): bigint =>
  Q.clamp(Q.rshift((ua15 - uaLast15) * 32n, 3), -16_384n, 16_384n);

/** Mirror.aaveU: liquidityRate / (variableBorrowRate (1 - RF)) in Q24 (half to even, saturating). */
export function aaveU(lr: bigint, vbr: bigint, rfBps: bigint): bigint {
  if (vbr === 0n || lr >= 1n << 160n || vbr >= 1n << 160n) return 0n;
  const u = Q.div((lr << 24n) * 10_000n, vbr * (10_000n - rfBps));
  return u > Q.U32_MAX ? Q.U32_MAX : u;
}

/** ForesightTick.truthOf: role r of a TapeTick truth (data = abi.encode(uint64 tapeTime, uint256[] truth)). */
export function truthOf(log: LogRecord, r: number, tag: bigint): [boolean, bigint, bigint] {
  const off = word(log, 1);
  if (off % 32n !== 0n || off > BigInt(log.dataLen)) return [false, 0n, 0n];
  const base = Number(off / 32n);
  const len = word(log, base);
  if (len < BigInt(2 * r + 3)) return [false, 0n, 0n];
  if (BigInt.asUintN(32, word(log, base + 2 + 2 * r)) !== tag) return [false, 0n, 0n];
  const t = word(log, base + 3 + 2 * r);
  return [true, t >> 128n, t & M128];
}

/** ForesightTick.truthAave: the truth's last word (liquidityRate << 128 | variableBorrowRate), or 0. */
export function truthAave(log: LogRecord): bigint {
  const off = word(log, 1);
  if (off % 32n !== 0n || off > BigInt(log.dataLen)) return 0n;
  const base = Number(off / 32n);
  const len = word(log, base);
  if (len < 3n || len % 2n !== 0n) return 0n;
  return word(log, base + Number(len));
}
