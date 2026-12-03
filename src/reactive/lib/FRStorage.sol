// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { IForesightReactive } from "../IForesightReactive.sol";

/// @title FR
/// @notice Constants shared by ForesightReactive and its DELEGATECALL libraries: topics, flags, limits, codes.
library FR {
    /* ---- topic0s (verified with `cast keccak`, pinned by spec 5.1) ---- */
    uint256 internal constant MORPHO_SUPPLY = 0xedf8870433c83823eb071d3df1caa8d008f12f6440918c20d75a3602cda30fe0;
    uint256 internal constant MORPHO_WITHDRAW = 0xa56fc0ad5702ec05ce63666221f796fb62437c32db1aa1aa075fc6484cf58fbf;
    uint256 internal constant MORPHO_BORROW = 0x570954540bed6b1304a87dfe815a5eda4a648f7097a16240dcd85c9b5fd42a43;
    uint256 internal constant MORPHO_REPAY = 0x52acb05cebbd3cd39715469f22afbf5a17496295ef3bc9bb5944056c63ccaa09;
    uint256 internal constant MORPHO_ACCRUE = 0x9d9bd501d0657d7dfe415f779a620a62b78bc508ddc0891fbbd8b7ac0f8fce87;
    uint256 internal constant MORPHO_LIQUIDATE = 0xa4946ede45d0c6f06a0f5ce92c9ad3b4751452d2fe0e25010783bcab57a67e41;
    /// @dev Aave v3 `ReserveDataUpdated(address indexed reserve, uint256 liquidityRate, uint256 stableBorrowRate,
    /// uint256 variableBorrowRate, uint256 liquidityIndex, uint256 variableBorrowIndex)`.
    uint256 internal constant AAVE_RDU = 0x804c9b842b2748a22bb64b345453a3de7ca54a6ca45ce00d415894979e22897a;
    /// @dev `TapeTick(bytes32 indexed tapeId, uint64 indexed tickNo, uint64 tapeTime, uint256[] truth)`.
    uint256 internal constant TAPE_TICK = 0xa0760130e9c4d07d21bd5a4f2ffa502da29354a73755c68d0bfb746d64e59eab;
    /// @dev `ForecastAck(address indexed rc, uint64 indexed epoch, uint8, uint64, uint8, bytes32, (bytes32,uint128,uint128)[])`.
    uint256 internal constant FORECAST_ACK = 0x851ff6b28768713261ceeaa4ec99abd41eb1988dba525563e7d70d8530011b07;
    /// @dev Team `RebalanceProcessed(address indexed vault, uint64 indexed requestId, uint8, uint256, bytes)`.
    uint256 internal constant REBALANCE_PROCESSED = 0xee0cdc0224e2552ddce10a6ae9c2ddaeb2f930a1a53410bcc7592be71bd79396;
    /// @dev Our own `TickContinue(uint64 indexed tick, uint8 indexed hop)` (v1.1; replaced by TICK_CONTINUE_V12 when
    /// the v1.2 hops land, after which this topic is unsubscribed and ignored).
    uint256 internal constant TICK_CONTINUE = 0x1f3dc3ee190b6dfa98020bc90b5b6606d2e0adbaaf1e803fb2cd79d6a04f7176;
    /// @dev v1.2: our own `TickContinue(uint64 indexed tick, uint8 indexed hop, uint256 arg)` (spec-v1.2 7.1; checked
    /// as keccak256 of the signature in test/reactive/Layout.t.sol). Declared in M0, not yet subscribed or routed.
    uint256 internal constant TICK_CONTINUE_V12 = 0x2bdc423aeed6d55a8f12a627db5bfa1137312ef81a22ac54c46e9c421d474f78;

    /// @dev Cron ticks are emitted on the Reactive chain itself by this address; topic1 is the block number and the data
    /// is empty, so cron data is never decoded.
    address internal constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 internal constant CRON1 = 0xf02d6ea5c22a71cffe930a4523fcb4f129be6c804db50e4202fb4e0b07ccb514;
    uint256 internal constant CRON10 = 0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687;
    uint256 internal constant CRON100 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    uint256 internal constant CRON1000 = 0xe20b31294d84c3661ddc8f423abb9c70310d0cf172aa2714ead78029b325e3f4;
    uint256 internal constant CRON10000 = 0xd214e1d84db704ed42d37f538ea9bf71e44ba28bc1cc088b2f5deca654677a56;

    /// @dev `setForecast(address,uint64,uint32,uint8,bytes32[],uint64[],bytes32)`.
    bytes4 internal constant SET_FORECAST = 0x36a79db6;

    /* ---- modes, clocks ---- */
    uint8 internal constant MODE_MODEL = 0;
    uint8 internal constant MODE_BASELINE = 1;
    /// @dev v1.2 (spec-v1.2 4.1, D14): BASELINE commit (CP1), no gate (the tier stays CLOSED), and a delta >= 2 pp
    /// pokes regardless of the tier. Declared in M0; `initialize` still accepts MODEL and BASELINE only.
    uint8 internal constant MODE_TRIGGER = 2;
    uint8 internal constant CLOCK_NONE = 0;
    uint8 internal constant CLOCK_CRON = 1;
    uint8 internal constant CLOCK_TAPE = 2;
    /// @dev Data kinds, one scoreboard each: 0 MAIN_FORWARD, 1 TAPE, 2 DEMO, 3 TAPE_TEST (spec-v1.2 D28; the values
    /// are ForesightTypes.KIND_* in IForecastStore.sol).
    uint8 internal constant N_KINDS = 4;

    /* ---- Core.flags ---- */
    /// @dev Split tick: hop A (close, step, predict, commit, publish) at the clock; hop B (mature, score, learn, tier)
    /// on our own TickContinue log, about one block later with a fresh budget.
    uint8 internal constant F_SPLIT = 1 << 0;
    /// @dev Test harness only. reactive-test-lib@omni delivers logIndex = blockHash = txHash = 0 for every log; with
    /// this flag such records get a running per-block index instead of being dropped as duplicates.
    uint8 internal constant F_SYNTH_INDEX = 1 << 1;
    /// @dev Keeper fallback (spec 5.4): publish with FLAG_KEEPER at the keeper gas limit.
    uint8 internal constant F_KEEPER = 1 << 2;
    uint8 internal constant F_PAUSED = 1 << 3;
    /// @dev The head and LIN bias lanes are frozen (after warm-up).
    uint8 internal constant F_FREEZE_BIAS = 1 << 4;
    /// @dev Set by every tick (hop A): the forecasts it committed moved >= 2 pp from the last published ones (only
    /// evaluated while the gate is open). Hop B's publish decision reads it from the core word.
    uint8 internal constant F_MATERIAL = 1 << 5;
    /// @dev Split mode: hop A found a publish due (or hop B a tier change); hop B hands it to hop C.
    /// v1.1 only: bit 6 becomes F_LEARN_DUE in v1.2 (spec-v1.2 7.1); deleted when the v1.2 hops land.
    uint8 internal constant F_PUB_DUE = 1 << 6;
    /// @dev Split mode: hop B changed the tier and handed the publish to hop C; cleared by hop C or, if hop C is lost,
    /// by the next hop A, which then publishes with the tier trigger.
    /// v1.1 only: bit 7 is reserved (free) in v1.2 (spec-v1.2 7.1); deleted when the v1.2 hops land.
    uint8 internal constant F_TIER_PENDING = 1 << 7;
    /// @dev v1.2 (spec-v1.2 7.1): hop B handed tick `pendingB` to hop C (learn). Same bit as v1.1's F_PUB_DUE, which it
    /// replaces; declared in M0, set by nothing yet.
    uint8 internal constant F_LEARN_DUE = 1 << 6;
    /// @dev TickContinue hop codes: 1 = hop B; 2 = publish; 3 = publish after a tier change; 4 = after a downgrade.
    /// v1.2 (spec-v1.2 7.1): HOP_B = 1 and HOP_LEARN = 2; the HOP_PUBLISH* codes are deleted when the v1.2 hops land.
    uint8 internal constant HOP_B = 1;
    uint8 internal constant HOP_PUBLISH = 2;
    uint8 internal constant HOP_PUBLISH_TIER = 3;
    uint8 internal constant HOP_PUBLISH_WIND = 4;
    /// @dev v1.2: hop C (learn), delivered as TickContinue(T, HOP_LEARN, yPacked). Declared in M0, emitted by nothing yet.
    uint8 internal constant HOP_LEARN = 2;

    /* ---- limits and layout constants ---- */
    uint256 internal constant MAX_SLOTS = 4;
    uint256 internal constant MIN_H = 4;
    uint256 internal constant MAX_H = 16;
    uint256 internal constant RING = 17; // ring length: H (one hop) or H + 1 (split)
    uint256 internal constant BLOCK_LABELS = 64;
    uint256 internal constant WINDOW_BLOCKS = 8;
    uint256 internal constant BLOCK_RING = 9;
    uint256 internal constant STATUS_EVERY = 30; // status heartbeat while CLOSED, in ticks
    uint256 internal constant MAX_TIMEOUTS_BEFORE_STALL = 3;
    uint256 internal constant DELTA_Q90_WAD = 0.02e18; // material change: 2 pp
    uint32 internal constant PUBLISH_GAS = 600_000;
    uint32 internal constant KEEPER_GAS = 3_000_000;

    /// @dev Ring word 2: f lanes 0..9 (bits 0..159) | tick (160..183) | strata (184..191) | qModel, qCP, qLIN, qFRZ
    /// as uint16 Q15 (192..255). The brain ignores f lanes 10..15, so the word is passed to it as is.
    uint256 internal constant RING_TICK_SHIFT = 160;
    uint256 internal constant RING_EMPTY = 0xFFFFFF;
    uint256 internal constant RING_Q_SHIFT = 192;
    uint256 internal constant STRATUM_HIGH_U = 1 << 184;
    uint256 internal constant STRATUM_BIG_FLOW = 1 << 185;
    uint256 internal constant F_LANES_MASK = (uint256(1) << 160) - 1;
    /// @dev Flow.f8 bit 15: the reservoir state is the one committed in ring[lastTick % ringLen] (the tick step wrote
    /// x_T only there); the first event after the tick reads it from the ring and moves it to Market.x.
    uint16 internal constant X_IN_RING = 0x8000;

    /* ---- v1.2 ring word 2, the commitment (spec-v1.2 7.2). Declared in M0; the v1.1 tick still writes the v1.1
       word above. Lanes are uint16 Q15 forecasts (clamped to [0, 1]) unless stated; tick and strata are unchanged. */
    /// @dev Bits 0..79: f1..f5 (int16 Q12).
    uint256 internal constant LANE_CP2 = 80; // q*_CP2
    uint256 internal constant LANE_CP3 = 96; // q*_CP3
    uint256 internal constant LANE_SPARE = 112; // 0 (was f8)
    uint256 internal constant LANE_F9 = 128; // f9 (int16 Q12)
    uint256 internal constant LANE_ESN = 144; // q*_ESN (theta_ESN applied)
    uint256 internal constant LANE_PUB = 192; // q*_pub: ENS (MODEL); CP1 (BASELINE, TRIGGER)
    uint256 internal constant LANE_CP1 = 208; // q*_CP1
    uint256 internal constant LANE_LIN = 224; // q*_LIN
    uint256 internal constant LANE_FRZ = 240; // theta_FRZ at commit (int16 Q15, as v1.1); q*_FRZ after maturity
    /// @dev The brain's input: every brain call on a ring word uses `w2 & FEAT_MASK` (f1..f5 and f9 only).
    uint256 internal constant FEAT_MASK = ((uint256(1) << 80) - 1) | (uint256(0xffff) << 128);

    /* ---- v1.2 theta word, per market (spec-v1.2 7.3; struct ThetaV12). Seven int24 Q24 offsets, lane k at bits
       24k..24k+23, in this order (also the order of InitStateV12.theta[m] and SlotViewV12.thetaQ24); then the counters
       of the published predictor. */
    uint256 internal constant TH_ESN = 0;
    uint256 internal constant TH_CP1 = 1;
    uint256 internal constant TH_LIN = 2;
    uint256 internal constant TH_FRZ = 3;
    uint256 internal constant TH_CP2 = 4;
    uint256 internal constant TH_CP3 = 5;
    uint256 internal constant TH_ENS = 6;
    uint256 internal constant N_THETA = 7;
    uint256 internal constant TH_N_SHIFT = 168; // n (uint24)
    uint256 internal constant TH_COV_SHIFT = 192; // cov (uint24)
    uint256 internal constant TH_NHI_SHIFT = 216; // nHi (uint16, saturating)
    uint256 internal constant TH_COVHI_SHIFT = 232; // covHi (uint16, saturating); bits 248..255 spare

    /* ---- v1.2 hx word, the per-market Hedge book (spec-v1.2 7.4; Market.hx). Expert i over [CP1, CP2, CP3, ESN, LIN]:
       log-weight v_i (int32 Q24, max_i v_i = 0) at bits 32i; cached mixing weight m_i (uint16 Q15) at HX_M_SHIFT + 16i;
       bits 240..255 spare. */
    uint256 internal constant HX_CP1 = 0;
    uint256 internal constant HX_CP2 = 1;
    uint256 internal constant HX_CP3 = 2;
    uint256 internal constant HX_ESN = 3;
    uint256 internal constant HX_LIN = 4;
    uint256 internal constant N_EXPERTS = 5;
    uint256 internal constant HX_M_SHIFT = 160;

    /* ---- tiers and reasons ---- */
    uint8 internal constant TIER_CLOSED = 0;
    uint8 internal constant TIER_CALIBRATED = 1;
    uint8 internal constant TIER_EARNED = 2;

    uint8 internal constant R_OK = 0;
    uint8 internal constant R_INTEGRITY = 1;
    uint8 internal constant R_NO_EVIDENCE = 2;
    uint8 internal constant R_INFERIOR = 3; // v1.2: retired, never emitted (spec-v1.2 4.2); the code stays reserved
    uint8 internal constant R_MISCALIBRATED = 4;
    uint8 internal constant R_EVIDENCE = 5; // e-process crossed eOpen
    uint8 internal constant R_EVIDENCE_LOST = 6; // e-process fell below eClose

    /* ---- LabelDropped reasons ---- */
    uint8 internal constant DROP_STALE = 1; // the ring slot holds another tick's commitment
    uint8 internal constant DROP_GAP = 2; // the label window spans a missing tick
    uint8 internal constant DROP_RESET = 3; // resetSlots / setSlot / model change (not an integrity drop)
    uint8 internal constant DROP_HOP_LOST = 4; // split mode: hop B never ran

    /* ---- IntegrityStrike causes ---- */
    uint8 internal constant STRIKE_REORG = 1;
    uint8 internal constant STRIKE_DRIFT = 2;
    uint8 internal constant STRIKE_GAP = 3;
    uint8 internal constant STRIKE_CLOCK = 4;

    /* ---- publish triggers (Pub.pending bits) ---- */
    uint8 internal constant P_DELTA = 1 << 0;
    uint8 internal constant P_TIER = 1 << 1;
    uint8 internal constant P_WIND = 1 << 2;
    uint8 internal constant P_HEARTBEAT = 1 << 3;
    uint8 internal constant P_STATUS = 1 << 4;
    uint8 internal constant P_RESEND = 1 << 5;
    /// @dev Set while the publish in flight is material (delta, tier, windDown): its Stored ack pokes RR.
    uint8 internal constant P_MATERIAL = 1 << 6;
    /// @dev Set while the publish in flight carried FLAG_WIND_DOWN. A timeout restores P_TIER | P_WIND from it, so the
    /// resend is a windDown again (spec 4.3, "no snap-back"), with the last q90s for the rest of their TTL.
    uint8 internal constant P_WIND_SENT = 1 << 7;
    /// @dev The bits that describe the publish in flight (cleared by its ack or timeout).
    uint8 internal constant P_INFLIGHT = P_MATERIAL | P_WIND_SENT;
    uint8 internal constant P_TRIGGERS = P_DELTA | P_TIER | P_WIND | P_HEARTBEAT | P_STATUS | P_RESEND;

    /* ---- Board.bits. v1.2 (spec-v1.2 7.6) keeps B_LOSS_OK, B_COV_OPEN and B_COV_STAY; B_SKILL and B_RATIO_* are
       retired with the v1.1 gate (their numbers stay reserved). ---- */
    uint8 internal constant B_SKILL = 1 << 0;
    uint8 internal constant B_LOSS_OK = 1 << 1; // window reference loss >= lossMin
    uint8 internal constant B_RATIO_OPEN = 1 << 2; // window ratio <= ratioOpen
    uint8 internal constant B_RATIO_STAY = 1 << 3; // window ratio <= ratioClose
    uint8 internal constant B_COV_OPEN = 1 << 4; // window coverage in the open band
    uint8 internal constant B_COV_STAY = 1 << 5; // window coverage in the stay band

    /* ---- RRPokeSkipped reasons ---- */
    uint8 internal constant SKIP_NOT_SET = 1;
    uint8 internal constant SKIP_READ_FAILED = 2;
    uint8 internal constant SKIP_RR_PAUSED = 3;
    uint8 internal constant SKIP_IN_FLIGHT = 4;
    uint8 internal constant SKIP_FAILURES = 5;
    uint8 internal constant SKIP_ATTEMPTS = 6;
    uint8 internal constant SKIP_MIN_GAP = 7;
    uint8 internal constant SKIP_POKE_FAILED = 8;

    /* ---- store ack statuses (IForecastStore) ---- */
    uint8 internal constant ACK_STORED = 0;
    uint8 internal constant ACK_CLAMPED = 3;

    /* ---- routes ---- */
    uint8 internal constant ROUTE_NONE = 0;
    uint8 internal constant ROUTE_MORPHO = 1;
    uint8 internal constant ROUTE_AAVE = 2;
    uint8 internal constant ROUTE_TICK = 3;
    uint8 internal constant ROUTE_ACK = 4;
    uint8 internal constant ROUTE_HOP_B = 5;
    uint8 internal constant ROUTE_REBALANCE = 6;

    /* ---- tick outcome bits (ForesightTick -> ForesightReactive) ---- */
    uint256 internal constant OUT_PREDICTED = 1 << 0; // new commitments at this tick (publish triggers apply)
    uint256 internal constant OUT_TIER_CHANGED = 1 << 1;
    uint256 internal constant OUT_DOWNGRADE = 1 << 2;
    uint256 internal constant OUT_SCORED = 1 << 3; // hop B ran
    uint256 internal constant OUT_HOP = 1 << 4; // hop B of a split tick ran
    uint256 internal constant OUT_TIER_SHIFT = 8; // bits 8..15: the tier after a scored tick

    /* ---- fixed point ---- */
    uint256 internal constant Q24 = 1 << 24;
    uint256 internal constant Q15 = 1 << 15;
    /// @dev 1e18 / 2^15, exact: a Q15 value times this is its exact WAD value.
    uint256 internal constant WAD_PER_Q15 = 30_517_578_125_000;
    /// @dev 0.1 = 1 - tau in Q24 (round(0.1 * 2^24)), the ACI target miss rate.
    int256 internal constant TENTH_Q24 = 1_677_722;
    int256 internal constant THETA_LO_Q24 = -3_355_443; // round(-0.2 * 2^24)
    int256 internal constant THETA_HI_Q24 = 5_033_165; // round(0.3 * 2^24)
    /// @dev ONS constant c = 2 / (2 - ln 3) in Q24 (round).
    int256 internal constant ONS_C_Q24 = 37_225_304;
    int256 internal constant LAMBDA_MAX_Q24 = 1 << 23; // 1/2
}

/// @notice Per-slot configuration (1 word).
struct SlotCfg {
    uint64 chainId;
    address emitter;
    bool accrue;
}

/// @notice Per-market flow state (1 word): the EWMAs updated at every tick close, u at the previous close, and the
/// per-tick accumulators filled by exogenous events and reset at the close.
/// @param m3 EWMA 1/4 of du_ex (Q20). @param m4 EWMA 1/32 of du_ex (Q20). @param m5 EWMA 1/4 of net borrow / tsa (Q20).
/// @param m6 EWMA 1/4 of net supply / tsa (Q20). @param m7 EWMA 1/4 of positive jumps (Q20).
/// @param nb Sum over the tick of signed borrow flows / prior tsa: Borrow +, Repay and Liquidate repaid - (Q20).
/// @param ns Sum over the tick of signed supply flows / prior tsa: Supply +, Withdraw - (Q20).
/// @param uPrev u at the previous tick close (Q20).
/// @param pj Sum over the tick of positive per-event utilization jumps (Q16, saturating at 1).
/// @param f8 Largest drain (Withdraw or Borrow) / prior free liquidity in the tick, in [0, 4] (Q12, bits 0..14);
/// bit 15 is FR.X_IN_RING.
/// @param hmax Peak utilization within the tick (Q15): the uHist entry at the close.
/// @param uaLast Aave u at this market's previous reservoir step (Q15), for the Aave event input.
struct Flow {
    int24 m3;
    int24 m4;
    int24 m5;
    int24 m6;
    int24 m7;
    int24 nb;
    int24 ns;
    uint24 uPrev;
    uint16 pj;
    uint16 f8;
    uint16 hmax;
    uint16 uaLast;
}

/// @notice Per-market ACI offsets (Q24) and coverage counters of the model's q90 (1 word). v1.1 layout: `Market.th`
/// keeps it until the v1.2 hops and P2's `_label` land together, when `ThetaV12` replaces it (and takes its name).
struct Theta {
    int32 tM;
    int32 tC;
    int32 tL;
    int32 tF;
    uint32 n;
    uint32 cov;
    uint16 nHi;
    uint16 covHi;
    uint16 nFlow;
    uint16 covFlow;
}

/// @notice v1.2 theta word (spec-v1.2 7.3, D27): seven int24 Q24 ACI offsets, each in [-0.2, 0.3], in the FR.TH_*
/// order, then the coverage counters of the PUBLISHED predictor. The big-flow counters leave storage (P2-S computes
/// them from `Scored`). Bits 248..255 are spare. Declared in M0 (layout pinned by test/reactive/Layout.t.sol); not yet
/// the type of `Market.th`.
struct ThetaV12 {
    int24 tEsn;
    int24 tCp1;
    int24 tLin;
    int24 tFrz;
    int24 tCp2;
    int24 tCp3;
    int24 tEns;
    uint24 n;
    uint24 cov;
    uint16 nHi;
    uint16 covHi;
}

/// @notice One forecast market. `ring[r]` = [x word 0, x word 1, f | tick | strata | q15 x 4].
/// The mirror word holds the totals (uint104 each, saturating), the utilization change our own adapter caused within
/// the tick (Q15), which is removed from du_ex at the close, and a 32-bit tag of the market id.
/// v1.2 (spec-v1.2 7.4): `hx` (the Hedge book, FR.HX_*) follows `th`, so a Market is 62 slots: th at +9, hx at +10, the
/// ring at +11..+61 (pinned by test/reactive/Layout.t.sol). The v1.1 code does not read or write `hx`.
struct Market {
    SlotCfg cfg;
    bytes32 marketId;
    bytes32 publishId;
    address ownAdapter;
    uint104 tsa;
    uint104 tba;
    int16 ownDu;
    uint32 idTag; // low 32 bits of marketId: checks the TapeTick truth's role order without reading the id
    uint256[2] x;
    Flow fl;
    uint256 uHist; // 16 x uint16 Q15: per-tick peak utilization, lane = tick mod 16
    Theta th;
    uint256 hx; // v1.2 Hedge book (FR.HX_*): written by hop B and initState, read by hop A's mix. Unused in v1.1
    uint256[3][17] ring;
}

/// @notice Hot configuration and tick state (1 word), read on every log.
struct Core {
    uint8 mode;
    uint8 kind;
    uint8 clock;
    uint8 flags;
    uint8 activeMask;
    bool inited; // the first tick after a reset initialises the slots and is not scored
    uint8 H;
    uint8 ringLen;
    uint8 leakShift;
    uint8 tier; // the current kind's tier (a copy of its Board.tier, for the publish path)
    uint32 lastTick;
    uint32 pendingB; // split mode: tick whose hop B is due (0 = none)
    uint32 lastTickTs;
    uint32 topicTag; // low 32 bits of the clock topic (cron topic0, or the tapeId in TapeTick's topic1)
    uint16 tickSecs; // measured tick length in seconds (wall clock on the Reactive chain)
    uint16 driftTolQ24; // copy of TierParams.driftTolQ24
    uint16 maxTickGapSecs; // copy of TierParams.maxTickGapSecs
}

/// @notice Model rates (1 word), Q24.
struct Params {
    uint32 eta;
    uint32 linEta;
    uint32 gModel;
    uint32 gLin;
    uint32 gCp;
    uint32 gFrz;
    uint32 handA;
    uint32 handB;
}

struct ClockCfg {
    uint64 chainId;
    address emitter;
}

struct StoreCfg {
    address store;
    uint40 chainId;
    uint24 gasLimit;
    uint16 timeoutBlocks;
    uint16 maxTtl;
}

struct RRCfg {
    address rr;
    uint64 chainId;
}

struct AaveCfg {
    address emitter;
    uint64 chainId;
    uint16 rfBps;
}

/// @notice Aave WETH state (1 word). Q24.
struct AaveState {
    uint32 uaCur;
    uint32 uaPrevTick;
    int32 m9;
    uint8 sentinel;
}

/// @notice Publish state machine (1 word).
struct Pub {
    uint40 epoch; // last epoch used
    uint40 inFlight; // epoch awaiting its ack (0 = none)
    uint40 sentAt; // Reactive block of the in-flight request
    uint8 timeouts; // consecutive timeouts, saturating at 255 (an ack of the epoch in flight resets it)
    uint8 pending; // P_* triggers waiting for a free slot, plus P_MATERIAL for the in-flight publish
    uint32 lastPubTick;
    uint40 lastPubTs;
    uint16 lastTtl;
    uint32 backoffUntil; // tick before which no publish is attempted (2^k backoff)
}

/// @notice Scoreboard header, tier and integrity state (1 word, read and written once per scored tick).
/// @param bits B_* flags: the SKILL badge and the window verdicts computed when a block of 64 labels completes.
/// @param eMinQ10 floor(ln(min_j E_j) * 2^10): the gate's (conservative) view of the e-process.
struct Board {
    uint40 nLabels;
    uint24 nDropped;
    uint24 blocksDone;
    uint24 clampHits;
    uint8 tier;
    uint8 reason;
    uint8 bits;
    uint24 strikes;
    uint40 holdUntil; // integrity holds the gate closed until this tick
    uint40 lastGapTick; // labels committed before this tick span a missing tick
    int16 eMinQ10;
}

/// @notice One scoreboard per data kind (spec 3.1: kinds are never pooled).
/// @dev `blocks[b % 9]` = 4 x uint56 exact loss sums (model, CP*, LIN, FROZEN; units of 2^-15 / 10, i.e. 10 rho in Q15)
/// | uint8 covered | uint8 n | sentinel bit 255. `window` = the same sums over the last 8 completed blocks | uint16
/// covered | uint16 n. `lanes[j / 2]` = two e-process lanes {int48 ln E (Q24), uint24 lambda (Q24), uint56 A (Q24)}.
/// `shadow` = 16 x int16 floor(ln E_j * 2^10), the copy the gate reads.
/// v1.2 (spec-v1.2 4.2, 7.7): the same words; the four block-sum lanes become [pub, CP1, ESN, FRZ], and
/// `InitStateV12.board` (b-cov) carries `b`, `window` and `blocks` only (lanes and shadow are never carried).
struct ScoreBoard {
    Board b;
    uint256 window;
    uint256 shadow;
    uint256[9] blocks;
    uint256[8] lanes;
}

/// @notice The whole state of a ForesightReactive instance, at an ERC-7201 namespaced slot so that the contract and its
/// DELEGATECALL libraries address the same storage.
/// @custom:storage-location erc7201:foresight.reactive.v1
/// @dev v1.2 additions (spec-v1.2 3.5, 7.5, 7.7), declared in M0 and not yet read or written by the v1.1 code: `ens`
/// (EnsParams, packed into bits 0..159 of one word), `wHash` (the cached keccak256(abi.encode(W)), the publish's
/// modelTag) and `stateHash` (the last `initState` hash). Slots relative to FRStorage.SLOT are pinned by
/// test/reactive/Layout.t.sol: ens +8, wHash +32, stateHash +33, mk +34 (62 slots each), boards +282 (20 each).
struct Layout {
    address owner;
    address pendingOwner;
    Core core;
    ClockCfg clock;
    uint256 clockTopic; // cron topic0, or the tapeId (TapeTick topic1)
    Params params;
    IForesightReactive.TierParams tp;
    IForesightReactive.EnsParams ens;
    StoreCfg store;
    RRCfg rr;
    address rrVault;
    address rrAllocator;
    AaveCfg aave;
    uint256 aaveReserve;
    AaveState aaveState;
    Pub pub;
    uint256 lastQ90; // 4 x uint64 WAD: the values of the last publish
    uint256[6] W;
    uint256[6] F;
    uint256[2] V;
    bytes32 wHash;
    bytes32 stateHash;
    Market[4] mk;
    ScoreBoard[4] boards; // one per kind (FR.N_KINDS)
    mapping(uint256 chainId => uint256) cursor;
    mapping(bytes32 routeKey => uint256) route; // slot index + 1
    IForesightReactive.Filter[] filters;
    mapping(bytes32 filterKey => uint256) filterIndex; // index + 1
    /// @dev One-way: once set (`lockConfig`), tier parameters, model parameters and `initState` are frozen.
    bool configLocked;
}

/// @title FRStorage
/// @notice Access to the namespaced layout.
library FRStorage {
    /// @dev keccak256(abi.encode(uint256(keccak256("foresight.reactive.v1")) - 1)) & ~bytes32(uint256(0xff)).
    bytes32 internal constant SLOT = 0x0465ca9763db148a7f418c8ad668c6222739663febeb48ecfe7f04d8500cb000;

    function load() internal pure returns (Layout storage s) {
        bytes32 slot = SLOT;
        assembly ("memory-safe") {
            s.slot := slot
        }
    }

    /// @notice keccak256(abi.encode(chainId, emitter, marketId)): the Morpho route key.
    function routeKey(uint256 chainId, address emitter, bytes32 marketId) internal pure returns (bytes32 k) {
        assembly ("memory-safe") {
            let p := mload(0x40)
            mstore(p, chainId)
            mstore(add(p, 0x20), emitter)
            mstore(add(p, 0x40), marketId)
            k := keccak256(p, 0x60)
        }
    }
}

/// @notice v1.2 `Scored` (spec-v1.2 7.8), emitted per scored label in hop B by ForesightScore: `committed` is the ring
/// word 2 of the matured commitment with q*_FRZ in lane 240 (FR.LANE_*), `y` the label (uint64 WAD as in v1.1; the
/// spec fixes the type only), `covered` = y <= q*_pub. topic0 = keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)").
/// @dev Declared at file level in M0 because v1.1's nine-argument `IForesightReactive.Scored` is still emitted and its
/// `.selector` is read by test/integration/Reproduce.t.sol (an overload in the interface would make that ambiguous).
/// When the v1.2 hops and P2's `score` land, this declaration moves into IForesightReactive and v1.1's is deleted.
event Scored(uint64 indexed tick, uint8 indexed slot, uint8 kind, uint64 y, uint256 committed, bool covered);
