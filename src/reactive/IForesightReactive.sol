// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title IForesightReactive
/// @notice Types, events and errors of the Foresight reactive contract (spec section 3.1). ForesightReactive inherits
/// this interface and its libraries emit these events through it, so they all appear in one ABI and are emitted by the
/// contract's own address (the libraries run by DELEGATECALL).
/// @dev Number formats used in events: probabilities, utilizations and forecasts are WAD (1e18 = 100%) unless stated;
/// `contrib` is Q24 (1.0 = 2^24). See docs/reactive.md for every field.
///
/// v1.2 (docs/spec-v1.2.md section 7), milestone M0: the v1.2 types and events are declared here next to v1.1's, which
/// the deployed code still uses. A v1.2 type whose name v1.1 still holds carries the suffix `V12` (TierParamsV12,
/// InitStateV12, SlotViewV12, TierViewV12, ScoreViewV12); a v1.2 event whose name v1.1 still emits is an overload
/// (TickContinue, StateInitialized), except `Scored`, which is declared at file level in lib/FRStorage.sol. When the
/// v1.2 hops land, the v1.1 declarations are deleted and the suffixes dropped (a rename, no layout or ABI change).
interface IForesightReactive {
    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  TYPES                                                     */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice One forecast market (a "slot").
    /// @param chainId Origin chain of the market's Morpho logs (1 for Ethereum, 84532 for the lab's TapeDriver).
    /// @param emitter Address that emits the logs: Morpho on mainnet, the TapeDriver in the lab (byte-identical re-emits).
    /// @param marketId Morpho market id: topic1 of every Morpho log of this market.
    /// @param publishId The id published to the ForecastStore for this market (the clone market id in the lab).
    /// @param ownAdapter The vault adapter whose own Supply/Withdraw must not feed the model (self-influence guard).
    /// @param accrue Also subscribe to AccrueInterest (mainnet); the lab replaces it with the TapeTick truth.
    struct SlotConfig {
        uint64 chainId;
        address emitter;
        bytes32 marketId;
        bytes32 publishId;
        address ownAdapter;
        bool accrue;
    }

    /// @notice Model hyperparameters (spec 4.1, 4.2). Q24 fixed point: 1.0 = 2^24.
    /// @param H Label horizon in ticks (8..16).
    /// @param leakShift Reservoir leak 2^-s, s in {1, 2}.
    /// @param etaQ24 NLMS learning rate of the q90 head.
    /// @param linEtaQ24 NLMS learning rate of LIN.
    /// @param gammaModelQ24 ACI step of the model; FROZEN, LIN and CP* have their own.
    /// @param handAQ24 Hand rule (BASELINE): add `handB` to u when Aave u >= `handA`.
    struct ModelParams {
        uint8 H;
        uint8 leakShift;
        uint32 etaQ24;
        uint32 linEtaQ24;
        uint32 gammaModelQ24;
        uint32 gammaLinQ24;
        uint32 gammaCpQ24;
        uint32 gammaFrzQ24;
        uint32 handAQ24;
        uint32 handBQ24;
    }

    /// @notice Tier gate parameters (spec 4.3). Ratios and coverage are Q24; log-wealth thresholds are ln(E) in Q24.
    /// The first storage word holds what every scored tick reads; the second what is read when a block completes.
    /// @param eOpenQ24 EARNED opens at ln(min_j E_j) >= eOpen (ln 10).
    /// @param eCloseQ24 EARNED closes below eClose (ln 5).
    /// @param eSkillQ24 SKILL badge at ln(min_j E_j) >= eSkill (ln 20). A claim, not authority.
    /// @param dropMaxBps Integrity: dropped labels must stay below this share (1000 = 10%).
    /// @param holdTicks Integrity: a strike keeps the gate closed for this many ticks.
    /// @param minLabelsPerH Evidence floor: accepted labels / H >= this (100).
    /// @param lossMinQ24 Evidence floor: the reference's mean pinball loss per label must reach this (Q24).
    /// @param ratioOpenQ24 CALIBRATED opens at L_model <= ratioOpen * min(L_CP*, L_LIN) over the window (1.05).
    /// @param ratioCloseQ24 ... and closes above ratioClose (1.10: hysteresis).
    /// @param covOpenLoQ24 Coverage must enter [covOpenLo, covOpenHi] to open (0.86, 0.94) ...
    /// @param covCloseLoQ24 ... and closes outside [covCloseLo, covCloseHi] (0.83, 0.97).
    /// @param driftTolQ24 Integrity: |u_mirror - u_truth| above this at a tick is a strike.
    /// @param maxTickGapSecs Integrity: a clock tick later than this after the previous one is a strike (0 = off).
    struct TierParams {
        int64 eOpenQ24;
        int64 eCloseQ24;
        int64 eSkillQ24;
        uint16 dropMaxBps;
        uint16 holdTicks;
        uint16 minLabelsPerH;
        uint16 lossMinQ24;
        uint32 ratioOpenQ24;
        uint32 ratioCloseQ24;
        uint32 covOpenLoQ24;
        uint32 covOpenHiQ24;
        uint32 covCloseLoQ24;
        uint32 covCloseHiQ24;
        uint16 driftTolQ24;
        uint16 maxTickGapSecs;
    }

    /// @notice State installed by `initState` (FR-MAIN at block b0; FR-DEMO from FR-LAB's weights).
    /// @param w The q90 head (brain-api packing), f FROZEN, v LIN.
    /// @param tsa Mirror totals per slot (WAD-free wei), applied to every active slot.
    /// @param theta ACI offsets per slot: [model, CP*, LIN, FROZEN] in Q24.
    /// @param aaveUQ24 Aave WETH utilization at b0 (Q24).
    struct InitState {
        uint256[6] w;
        uint256[6] f;
        uint256[2] v;
        uint128[4] tsa;
        uint128[4] tba;
        int32[4][4] theta;
        uint32 aaveUQ24;
    }

    /// @notice Constructor arguments.
    /// @param mode 0 = MODEL (the brain, tiers), 1 = BASELINE (CP* + Aave hand rule, no brain, no tiers).
    /// @param kind Data kind of the scoreboard in use (0 MAIN_FORWARD, 1 TAPE, 2 DEMO); published in flags bits 3-4.
    /// @param model Hyperparameters.
    /// @param tiers Tier gate parameters.
    /// @param centreQ24 Feature centring f1..f10 (Q24), frozen in the config hash.
    /// @param invScaleQ24 Feature inverse scales f1..f10 (Q24), frozen in the config hash.
    /// @param w0 Initial q90 head (persistence init), also the initial FROZEN copy.
    /// @param v0 Initial LIN head.
    struct Deployment {
        uint8 mode;
        uint8 kind;
        ModelParams model;
        TierParams tiers;
        int32[10] centreQ24;
        uint32[10] invScaleQ24;
        uint256[6] w0;
        uint256[2] v0;
    }

    /// @notice One subscription of this contract (the system contract keeps one entry per filter).
    struct Filter {
        uint256 chainId;
        address contract_;
        uint256 topic0;
        uint256 topic1;
    }

    /// @notice Read model of one slot, for dashboards and tests.
    struct SlotView {
        SlotConfig config;
        bool active;
        uint128 tsa;
        uint128 tba;
        uint256 uQ24;
        uint256[2] x;
        uint256 flow; // the raw flow word (FRStorage.Flow)
        int16 ownDu; // our own adapter's utilization change within the tick (Q15)
        uint256 uHist;
        int32[4] thetaQ24;
        uint32 n;
        uint32 covered;
        uint16 nHighU;
        uint16 coveredHighU;
        uint16 nBigFlow;
        uint16 coveredBigFlow;
    }

    /// @notice Read model of the tier gate.
    struct TierView {
        uint8 tier;
        uint8 reason;
        bool skill;
        uint24 strikes;
        uint40 holdUntil;
        int64 eMinQ24;
        uint64 ratioQ24;
        uint64 coverageQ24;
    }

    /// @notice Read model of the active scoreboard.
    struct ScoreView {
        uint8 kind;
        uint48 nLabels;
        uint32 nDropped;
        uint32 blocksDone;
        uint32 clampHits;
        uint256 lossModelWad;
        uint256 lossCpWad;
        uint256 lossLinWad;
        uint256 lossFrzWad;
        uint16 windowLabels;
        uint16 windowCovered;
        int64[16] logEQ24;
        int64 minLogEQ24;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                     v1.2 TYPES (spec-v1.2 7; M0, not yet wired)                             */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice Ensemble parameters (spec-v1.2 3.2, 7.5), Q24, stored in `Layout.ens` (bits 0..159, Solidity's packing).
    /// `setEnsParams` validates every gamma <= 2^24, alphaQ24 == 0 (D3) and betaQ24 < 256 * 2^24, and is locked by
    /// `lockConfig`.
    /// @param gammaCp2Q24 ACI step of CP2 (8,389). @param gammaCp3Q24 ACI step of CP3 = CP* (16,777).
    /// @param gammaEnsQ24 ACI step of the ensemble mix (131). @param betaQ24 Hedge learning rate (207,126 = 1/81).
    /// @param alphaQ24 Fixed share: must be 0 in v1.2.
    struct EnsParams {
        uint32 gammaCp2Q24;
        uint32 gammaCp3Q24;
        uint32 gammaEnsQ24;
        uint32 betaQ24;
        uint32 alphaQ24;
    }

    /// @notice Tier gate parameters v1.2 (spec-v1.2 4.4, 7.6): v1.1's without eSkillQ24, ratioOpenQ24 and
    /// ratioCloseQ24 (the ratio test and the SKILL badge are removed). Identical for FR-LAB, FR-BASE, FR-E and FR-MAIN.
    /// Validation: covCloseLo <= covOpenLo <= covOpenHi <= covCloseHi and eClose <= eOpen.
    struct TierParamsV12 {
        int64 eOpenQ24;
        int64 eCloseQ24;
        uint16 dropMaxBps;
        uint16 holdTicks;
        uint16 minLabelsPerH;
        uint16 lossMinQ24;
        uint32 covOpenLoQ24;
        uint32 covOpenHiQ24;
        uint32 covCloseLoQ24;
        uint32 covCloseHiQ24;
        uint16 driftTolQ24;
        uint16 maxTickGapSecs;
    }

    /// @notice A coverage board carried by `initState` (spec-v1.2 5.2 "b-cov", 7.7): the raw `Board` word (`header`),
    /// the window word and the nine block words of one ScoreBoard. The e-process lanes and the shadow word are never
    /// carried: `initState` resets them to E = 1.
    struct BoardSnapshot {
        uint256 header;
        uint256 window;
        uint256[9] blocks;
    }

    /// @notice State installed by the v1.2 `initState(bytes32 expectedHash, InitStateV12 st)` and returned by
    /// `exportState()` (spec-v1.2 7.7, D30, D31). `expectedHash` = keccak256(abi.encode(st)); the event's modelHash =
    /// keccak256(abi.encode(st.w, st.f, st.v, st.theta, st.hedge, st.freezeBias)).
    /// @param w The ESN head (brain-api packing), f FROZEN (= W at the end of the warm-up), v LIN.
    /// @param tsa Mirror totals per slot (lab: 0, the init tick reads the truth; FR-MAIN: an archive read at b0).
    /// @param theta Per market, the seven ACI offsets in FR.TH_* order [ESN, CP1, LIN, FRZ, CP2, CP3, ENS], Q24, each
    /// in [-0.2, 0.3].
    /// @param hedge Per market, bits 0..159 of the hx word (log-weights, max v = 0); the m cache is rebuilt on chain.
    /// @param aaveUQ24 Aave WETH utilization (Q24).
    /// @param freezeBias Sets F_FREEZE_BIAS. @param hasBoard Install `board` into the current kind's scoreboard (b-cov).
    struct InitStateV12 {
        uint256[6] w;
        uint256[6] f;
        uint256[2] v;
        uint128[4] tsa;
        uint128[4] tba;
        int32[7][4] theta;
        uint256[4] hedge;
        uint32 aaveUQ24;
        bool freezeBias;
        bool hasBoard;
        BoardSnapshot board;
    }

    /// @notice Read model of one slot, v1.2 (spec-v1.2 7.8): seven offsets in FR.TH_* order, the Hedge log-weights
    /// (Q24) and cached mixing weights (Q15) over [CP1, CP2, CP3, ESN, LIN]; the big-flow counters are removed. `n`,
    /// `covered`, `nHighU` and `coveredHighU` count the published predictor.
    struct SlotViewV12 {
        SlotConfig config;
        bool active;
        uint128 tsa;
        uint128 tba;
        uint256 uQ24;
        uint256[2] x;
        uint256 flow;
        int16 ownDu;
        uint256 uHist;
        int32[7] thetaQ24;
        int32[5] hedge;
        uint16[5] mix;
        uint32 n;
        uint32 covered;
        uint16 nHighU;
        uint16 coveredHighU;
    }

    /// @notice Read model of the tier gate, v1.2: v1.1's without `skill`. The ratio is report-only (spec-v1.2 4.2).
    struct TierViewV12 {
        uint8 tier;
        uint8 reason;
        uint24 strikes;
        uint40 holdUntil;
        int64 eMinQ24;
        uint64 ratioQ24;
        uint64 coverageQ24;
    }

    /// @notice Read model of the active scoreboard, v1.2: the window loss lanes are [pub, CP1 (the reference), ESN,
    /// FRZ] (spec-v1.2 7.8).
    struct ScoreViewV12 {
        uint8 kind;
        uint48 nLabels;
        uint32 nDropped;
        uint32 blocksDone;
        uint32 clampHits;
        uint256 lossPubWad;
        uint256 lossRefWad;
        uint256 lossEsnWad;
        uint256 lossFrzWad;
        uint16 windowLabels;
        uint16 windowCovered;
        int64[16] logEQ24;
        int64 minLogEQ24;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  EVENTS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice A tick trained the heads on `labels` matured labels; `weightsHash` = keccak256(abi.encode(W)) after it.
    event TrainStep(uint64 indexed tick, uint8 labels, bytes32 weightsHash);
    /// @notice A matured commitment was scored. Forecasts and the label are WAD; `covered` = y <= qModel.
    /// @dev `slot` identifies the market: SlotSet / slotState(slot) give its market and publish ids (an index instead of
    /// the 32-byte id keeps a storage read per market out of every tick).
    event Scored(
        uint64 indexed tick,
        uint8 indexed slot,
        uint8 kind,
        uint64 y,
        uint64 qModel,
        uint64 qCP,
        uint64 qLIN,
        uint64 qFRZ,
        bool covered
    );
    /// @notice The committed forecast of a market (WAD) and the linear readout split (Q24) into reservoir (+ bias),
    /// level (f1, f2), flows (f3..f8), Aave (f9) and peers (f10). The parts sum to the raw head output exactly.
    event Forecast(uint64 indexed tick, uint8 indexed slot, uint64 q90, int64[5] contrib);
    /// @notice Tier transition with the evidence behind it: ratio and coverage are WAD, `eMin` is ln(min_j E_j) in WAD.
    event TierChanged(uint8 from, uint8 to, uint8 reason, uint64 ratio, uint64 coverage, int64 eMin);
    event PublishRequested(uint64 indexed epoch, uint8 flags, uint32 ttl, uint8 trigger);
    event PublishFailed(uint64 indexed epoch);
    event AckReceived(uint64 indexed epoch, uint8 status, uint64 landedAtMs, uint64 latencyBlocks);
    event LateAck(uint64 indexed epoch, uint8 status);
    event PublishTimedOut(uint64 indexed epoch, uint8 timeouts);
    event PublishStalled(uint8 timeouts, uint32 backoffTicks);
    event RRPoked(uint64 indexed epoch);
    event RRPokeSkipped(uint64 indexed epoch, uint8 reason);
    event MirrorDrift(
        uint64 indexed tick, bytes32 indexed id, uint128 mirrorTsa, uint128 mirrorTba, uint128 truthTsa, uint128 truthTba
    );
    event ReorgSuspected(uint256 indexed chainId, uint64 blockNumber, uint32 logIndex, uint64 oldHashLow, uint64 newHashLow);
    event LabelDropped(uint64 indexed tick, bytes32 indexed id, uint8 reason);
    event IntegrityStrike(uint64 indexed tick, uint8 cause, uint64 holdUntil);
    /// @notice Split tick: the self-subscribed continuation (topic0 0x1f3dc3ee...7176). hop 1 = mature, score, learn,
    /// tier; hop 2 = publish (only when a publish is due).
    event TickContinue(uint64 indexed tick, uint8 indexed hop);
    event RebalanceObserved(uint64 indexed requestId, uint8 status, uint256 moved);
    /// @notice A routed handler reverted (or ran out of gas); its effects were rolled back, the log was consumed.
    event ReactFailed(uint8 indexed route, bytes4 reason);

    event SlotSet(uint8 indexed slot, uint64 chainId, address emitter, bytes32 marketId, bytes32 publishId);
    event SlotsReset(uint64 lastTick);
    event ClockSet(uint8 clock, uint256 chainId, address emitter, uint256 topic);
    event StoreSet(uint256 chainId, address store, uint32 gasLimit, uint16 timeoutBlocks, uint16 maxTtl);
    event RRSet(address rr, uint256 chainId, address vault, address allocator);
    event AaveSet(uint256 chainId, address emitter, address reserve, uint16 reserveFactorBps);
    event ModelParamsSet(ModelParams params);
    event TierParamsSet(TierParams params);
    event FlagsSet(uint8 flags);
    event KindSet(uint8 kind);
    event StateInitialized(bytes32 stateHash, bytes32 weightsHash);
    event TwinFrozen(bytes32 weightsHash);
    /// @notice `lockConfig`: the tier parameters, model parameters and head weights are frozen from now on.
    /// @dev v1.2 keeps this ABI and changes the fields (spec-v1.2 7.8): (keccak256(abi.encode(tierParams)),
    /// keccak256(abi.encode(modelParams, ensParams)), stateHash). The v1.1 code still emits the v1.1 fields.
    event ConfigLocked(bytes32 tierParamsHash, bytes32 modelParamsHash, bytes32 weightsHash);
    /// @notice `resetPublish`: the publish in flight `epoch` (0 = none) was given up; timeouts and backoff cleared.
    event PublishReset(uint64 epoch);
    event PausedSet(bool paused);
    event OwnershipTransferStarted(address indexed newOwner);
    event OwnershipTransferred(address indexed newOwner);

    /* ---- v1.2 events (spec-v1.2 7.8; M0, emitted by nothing yet). v1.2 `Scored` is in lib/FRStorage.sol. ---- */

    /// @notice Hop A: the commitment of tick `tick`, ring word 2 (FR.LANE_*) of each active slot, in slot order.
    /// Replaces `Forecast`.
    event Committed(uint64 indexed tick, uint256[] committed);
    /// @notice Hop B (MODEL): each active slot's hx word (FR.HX_*) after the Hedge update, in slot order.
    event EnsembleStep(uint64 indexed tick, uint256[] hx);
    /// @notice v1.2 split tick: our own continuation, topic0 0x2bdc423a...4f78 (FR.TICK_CONTINUE_V12). hop 1 = hop B
    /// (score, Hedge, tier, publish; arg = 0); hop 2 = hop C (learn; arg = yPacked: y_m as uint16 Q15 at bits 16m, valid
    /// bit at 240 + m). Overloads v1.1's two-argument TickContinue until the v1.2 hops delete it.
    event TickContinue(uint64 indexed tick, uint8 indexed hop, uint256 arg);
    /// @notice Hop A: hop C of `tick` never ran; W and V keep their values.
    event LearnLost(uint64 indexed tick);
    /// @notice v1.2 `initState`: `modelHash` = keccak256(abi.encode(w, f, v, theta, hedge, freezeBias)) of the installed
    /// InitStateV12, `weightsHash` = keccak256(abi.encode(W)). Overloads v1.1's two-hash event until the v1.2 hops
    /// delete it.
    event StateInitialized(bytes32 stateHash, bytes32 modelHash, bytes32 weightsHash);
    event EnsParamsSet(EnsParams params);

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  ERRORS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    error Unauthorized();
    error InvalidParams();
    error HashMismatch(bytes32 expected, bytes32 actual);
    /// @notice `lockConfig` ran: tier parameters, model parameters and `initState` can no longer change.
    error ConfigIsLocked();
    error CallFailed(bytes reason);
}
