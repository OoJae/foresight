// The few views and events the page reads, hand-written from src/reactive/IForesightReactive.sol and
// src/reactive/ForesightReactive.sol (spec v1.2 section 7.8). src/test/abi.test.ts checks every item against the
// compiled ABI in out/ when a forge build is present.

import { parseAbi } from "viem";

export const FR_ABI = parseAbi([
  "struct SlotConfig { uint64 chainId; address emitter; bytes32 marketId; bytes32 publishId; address ownAdapter; bool accrue; }",
  "struct SlotView { SlotConfig config; bool active; uint128 tsa; uint128 tba; uint256 uQ24; uint256[2] x; uint256 flow; int16 ownDu; uint256 uHist; int32[7] thetaQ24; int32[5] hedge; uint16[5] mix; uint32 n; uint32 covered; uint16 nHighU; uint16 coveredHighU; }",
  "struct TierView { uint8 tier; uint8 reason; uint24 strikes; uint40 holdUntil; int64 eMinQ24; uint64 ratioQ24; uint64 coverageQ24; }",
  "struct ScoreView { uint8 kind; uint48 nLabels; uint32 nDropped; uint32 blocksDone; uint32 clampHits; uint256 lossPubWad; uint256 lossRefWad; uint256 lossEsnWad; uint256 lossFrzWad; uint16 windowLabels; uint16 windowCovered; int64[16] logEQ24; int64 minLogEQ24; }",
  "struct Core { uint8 mode; uint8 kind; uint8 clock; uint8 flags; uint8 activeMask; bool inited; uint8 H; uint8 ringLen; uint8 leakShift; uint8 tier; uint32 lastTick; uint32 pendingB; uint32 lastTickTs; uint32 topicTag; uint16 tickSecs; uint16 driftTolQ24; uint16 maxTickGapSecs; }",
  "struct Pub { uint40 epoch; uint40 inFlight; uint40 sentAt; uint8 timeouts; uint8 pending; uint32 lastPubTick; uint40 lastPubTs; uint16 lastTtl; uint32 backoffUntil; }",
  "function tier() view returns (TierView)",
  "function scores() view returns (ScoreView)",
  "function slotState(uint8 i) view returns (SlotView)",
  "function predictNow(uint8 i) view returns (uint64 qEns, uint64 qCp1, uint64 qCp2, uint64 qCp3, uint64 qEsn, uint64 qLin, uint64 qFrz)",
  "function core() view returns (Core)",
  "function pub() view returns (Pub, uint256 lastQ90)",
  "function configLocked() view returns (bool)",
  "function weightsHash() view returns (bytes32)",
  "event TrainStep(uint64 indexed tick, uint8 labels, bytes32 weightsHash)",
  "event TierChanged(uint8 from, uint8 to, uint8 reason, uint64 ratio, uint64 coverage, int64 eMin)",
  "event ConfigLocked(bytes32 tierParamsHash, bytes32 modelParamsHash, bytes32 stateHash)",
  "event StateInitialized(bytes32 stateHash, bytes32 modelHash, bytes32 weightsHash)",
  "event Committed(uint64 indexed tick, uint256[] committed)",
  "event EnsembleStep(uint64 indexed tick, uint256[] hx)",
  "event Scored(uint64 indexed tick, uint8 indexed slot, uint8 kind, uint64 y, uint256 committed, bool covered)",
]);

/** The Reactive system contract (Lasna and mainnet): `debt(address)`, as ops/health.ts reads it. */
export const SYSTEM_CONTRACT = "0x8888888888888888888888888888888888888888" as const;
export const SYSTEM_ABI = parseAbi(["function debt(address contract_) view returns (uint256)"]);

/** S0.2's events, as ops/loops.ts reads them. */
export const S02_ABI = parseAbi([
  "event Ping(uint256 indexed n)",
  "event Poked(uint256 indexed n)",
  "event Skipped(uint256 indexed n, uint8 reason)",
  "event RebalanceRequested(uint256 indexed chainId, address indexed vault, uint64 indexed requestId)",
  "event AckReceived(uint256 indexed chainId, address indexed vault, uint64 indexed requestId, uint8 status)",
  "event RebalanceProcessed(address indexed vault, uint64 indexed requestId, uint8 status, uint256 moved, bytes reason)",
]);

/** Function signatures for the `cast call` commands shown on the page (the tuple shapes of the ABI above). */
export const CAST_SIGS = {
  tier: "tier()((uint8,uint8,uint24,uint40,int64,uint64,uint64))",
  scores: "scores()((uint8,uint48,uint32,uint32,uint32,uint256,uint256,uint256,uint256,uint16,uint16,int64[16],int64))",
  predictNow: "predictNow(uint8)(uint64,uint64,uint64,uint64,uint64,uint64,uint64)",
} as const;
