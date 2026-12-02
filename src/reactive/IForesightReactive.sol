// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title IForesightReactive
/// @notice Types, events and errors of the Foresight reactive contract (spec section 3.1). ForesightReactive inherits
/// this interface and its libraries emit these events through it, so they all appear in one ABI and are emitted by the
/// contract's own address (the libraries run by DELEGATECALL).
/// @dev Number formats used in events: probabilities, utilizations and forecasts are WAD (1e18 = 100%) unless stated;
/// `contrib` is Q24 (1.0 = 2^24). See docs/reactive.md for every field.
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
    event ConfigLocked(bytes32 tierParamsHash, bytes32 modelParamsHash, bytes32 weightsHash);
    /// @notice `resetPublish`: the publish in flight `epoch` (0 = none) was given up; timeouts and backoff cleared.
    event PublishReset(uint64 epoch);
    event PausedSet(bool paused);
    event OwnershipTransferStarted(address indexed newOwner);
    event OwnershipTransferred(address indexed newOwner);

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
