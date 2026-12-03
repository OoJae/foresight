// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title IForesightReactive
/// @notice Types, events and errors of the Foresight reactive contract (spec section 3.1). ForesightReactive inherits
/// this interface and its libraries emit these events through it, so they all appear in one ABI and are emitted by the
/// contract's own address (the libraries run by DELEGATECALL).
/// @dev Number formats used in events: probabilities, utilizations and forecasts are WAD (1e18 = 100%) unless stated.
/// See docs/reactive.md for every field. v1.2 (docs/spec-v1.2.md section 7): the v1.1 declarations are gone and the
/// M0 transition suffixes (`V12`) dropped, a rename with no layout or ABI change (spec-v1.2 7.11).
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
    /// @param gammaModelQ24 ACI step of ESN; FRZ, LIN and CP1 have their own (CP2, CP3 and ENS are in EnsParams).
    /// @param handAQ24 Hand rule (BASELINE, TRIGGER; disabled in v1.2 by handA = 2.0, D12): max(CP1, u + handB) when
    /// Aave u >= `handA`.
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

    /// @notice Constructor arguments.
    /// @param mode 0 = MODEL (the ensemble, the gate), 1 = BASELINE (CP1, the same gate), 2 = TRIGGER (CP1, no gate;
    /// spec-v1.2 4.1, 6).
    /// @param kind Data kind of the scoreboard in use (0 MAIN_FORWARD, 1 TAPE, 2 DEMO, 3 TAPE_TEST); published in the
    /// flags.
    /// @param model Hyperparameters.
    /// @param tiers Tier gate parameters.
    /// @param ens Ensemble parameters (validated as by `setEnsParams`).
    /// @param centreQ24 Feature centring f1..f10 (Q24), frozen in the config hash.
    /// @param invScaleQ24 Feature inverse scales f1..f10 (Q24), frozen in the config hash.
    /// @param w0 Initial q90 head (persistence init), also the initial FROZEN copy.
    /// @param v0 Initial LIN head.
    struct Deployment {
        uint8 mode;
        uint8 kind;
        ModelParams model;
        TierParams tiers;
        EnsParams ens;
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

    /// @notice Tier gate parameters (spec-v1.2 4.2-4.4, 7.6), identical for FR-LAB, FR-BASE, FR-E and FR-MAIN. Coverage
    /// is Q24; log-wealth thresholds are ln(E) in Q24. v1.1's eSkillQ24, ratioOpenQ24 and ratioCloseQ24 are removed.
    /// Validation: covCloseLo <= covOpenLo <= covOpenHi <= covCloseHi and eClose <= eOpen.
    /// @param eOpenQ24 EARNED opens at ln(min_j E_j) >= eOpen (ln 10). @param eCloseQ24 ... closes below eClose (ln 5).
    /// @param dropMaxBps Integrity: dropped labels must stay below this share (1000 = 10%).
    /// @param holdTicks Integrity: a strike keeps the gate closed for this many ticks.
    /// @param minLabelsPerH Evidence floor: accepted labels / H >= this (100).
    /// @param lossMinQ24 Evidence floor: CP1's mean pinball loss per label over the window must reach this (Q24).
    /// @param covOpenLoQ24 Coverage must enter [covOpenLo, covOpenHi] to open (0.86, 0.94) ...
    /// @param covCloseLoQ24 ... and closes outside [covCloseLo, covCloseHi] (0.83, 0.97).
    /// @param driftTolQ24 Integrity: |u_mirror - u_truth| above this at a tick is a strike.
    /// @param maxTickGapSecs Integrity: a clock tick later than this after the previous one is a strike (0 = off).
    struct TierParams {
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

    /// @notice State installed by `initState(bytes32 expectedHash, InitState st)` and returned by
    /// `exportState()` (spec-v1.2 7.7, D30, D31). `expectedHash` = keccak256(abi.encode(st)); the event's modelHash =
    /// keccak256(abi.encode(st.w, st.f, st.v, st.theta, st.hedge, st.freezeBias)).
    /// @param w The ESN head (brain-api packing), f FROZEN (= W at the end of the warm-up), v LIN.
    /// @param tsa Mirror totals per slot (lab: 0, the init tick reads the truth; FR-MAIN: an archive read at b0).
    /// @param theta Per market, the seven ACI offsets in FR.TH_* order [ESN, CP1, LIN, FRZ, CP2, CP3, ENS], Q24, each
    /// in [-0.2, 0.3].
    /// @param hedge Per market, bits 0..159 of the hx word (log-weights, max v = 0); the m cache is rebuilt on chain.
    /// @param aaveUQ24 Aave WETH utilization (Q24).
    /// @param freezeBias Sets F_FREEZE_BIAS. @param hasBoard Install `board` into the current kind's scoreboard (b-cov).
    struct InitState {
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

    /// @notice Read model of one slot (spec-v1.2 7.8, 7.11): seven offsets in FR.TH_* order, the Hedge log-weights
    /// (Q24) and cached mixing weights (Q15) over [CP1, CP2, CP3, ESN, LIN]. `n`, `covered`, `nHighU` and
    /// `coveredHighU` count the published predictor.
    struct SlotView {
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

    /// @notice Read model of the tier gate. The ratio L_pub / L_CP1 is report-only (spec-v1.2 4.2).
    struct TierView {
        uint8 tier;
        uint8 reason;
        uint24 strikes;
        uint40 holdUntil;
        int64 eMinQ24;
        uint64 ratioQ24;
        uint64 coverageQ24;
    }

    /// @notice Read model of the active scoreboard: the window loss lanes are [pub, CP1 (the reference), ESN, FRZ]
    /// (spec-v1.2 7.8).
    struct ScoreView {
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
    /// @notice Hop B: a matured commitment was scored (spec-v1.2 7.8). `committed` is its ring word 2 (FR.LANE_*) with
    /// q*_FRZ in lane 240, `y` the label (WAD, <= 1e18), `covered` = y <= q*_pub. The forecast lanes, q*_FRZ included,
    /// are uint16 Q15 in [0, 65,535] as committed (D43, D44: they may exceed 2^15 = 1); the published q90 was
    /// min(q*_pub, 1), and every lane was scored as min(lane, 2^15), the store value (D44). topic0 =
    /// keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)").
    /// @dev `slot` identifies the market: SlotSet / slotState(slot) give its market and publish ids.
    event Scored(uint64 indexed tick, uint8 indexed slot, uint8 kind, uint64 y, uint256 committed, bool covered);
    /// @notice Tier transition with the evidence behind it: ratio (report only) and coverage are WAD, `eMin` is
    /// ln(min_j E_j) in WAD.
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
    event TwinFrozen(bytes32 weightsHash);
    /// @notice `lockConfig`: the tier, model and ensemble parameters and `initState` are frozen from now on.
    /// @dev v1.2 keeps v1.1's topic and changes the fields (spec-v1.2 7.8): keccak256(abi.encode(tierParams)),
    /// keccak256(abi.encode(modelParams, ensParams)) with the ModelParams struct as deployed or last set, and the
    /// stateHash of the last `initState` (0 if none).
    event ConfigLocked(bytes32 tierParamsHash, bytes32 modelParamsHash, bytes32 stateHash);
    /// @notice `resetPublish`: the publish in flight `epoch` (0 = none) was given up; timeouts and backoff cleared.
    event PublishReset(uint64 epoch);
    event PausedSet(bool paused);
    event OwnershipTransferStarted(address indexed newOwner);
    event OwnershipTransferred(address indexed newOwner);

    /// @notice Hop A: the commitment of tick `tick`, ring word 2 (FR.LANE_*) of each active slot, in slot order.
    /// Replaces v1.1's `Forecast`. Forecast lanes are uint16 Q15 in [0, 65,535] (D43, D44: a lane may exceed 2^15 = 1;
    /// only the q90 sent to the store is cut to 1, and hop B scores that same min(lane, 1)); lane 240 is theta_FRZ
    /// (int16 Q15) here.
    event Committed(uint64 indexed tick, uint256[] committed);
    /// @notice Hop B (MODEL): each active slot's hx word (FR.HX_*) after the Hedge update, in slot order.
    event EnsembleStep(uint64 indexed tick, uint256[] hx);
    /// @notice Split tick: our own continuation, topic0 0x2bdc423a...4f78 (FR.TICK_CONTINUE_V12). hop 1 = hop B
    /// (score, Hedge, tier, publish; arg = 0); hop 2 = hop C (learn; arg = yPacked: y_m as uint16 Q15 at bits 16m, valid
    /// bit at 240 + m).
    event TickContinue(uint64 indexed tick, uint8 indexed hop, uint256 arg);
    /// @notice Hop A: hop C of `tick` never ran; W and V keep their values.
    event LearnLost(uint64 indexed tick);
    /// @notice `initState`: `modelHash` = keccak256(abi.encode(w, f, v, theta, hedge, freezeBias)) of the installed
    /// InitState, `weightsHash` = keccak256(abi.encode(W)).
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
