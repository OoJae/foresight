// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IMorpho, Id, MarketParams, Market, Position } from "@morpho-blue/interfaces/IMorpho.sol";
import { MarketParamsLib } from "@morpho-blue/libraries/MarketParamsLib.sol";
import { SharesMathLib } from "@morpho-blue/libraries/SharesMathLib.sol";

import { LabToken } from "./mocks/LabToken.sol";
import { IProbeHook, IMeterHook, ITapeDriverView } from "./interfaces/ILabHooks.sol";
import { SrcLog, Frame, Tick, OpenParams, TapeFormat as F } from "./TapeTypes.sol";

/// @title TapeDriver (REPLAY)
/// @notice REPLAY of recorded Ethereum mainnet Morpho Blue and Aave v3 logs on Base Sepolia. NOT LIVE.
/// It does two things with each mainnet transaction of a tape (a "frame"):
/// 1. It re-emits the transaction's Morpho and Aave logs byte-identical (same topics, same data; the emitter is this
///    contract), so that reactive contracts subscribed to (84532, this, topic0, mainnet id) see the real mainnet
///    stream. Every log also extends a hash chain that must equal the tape hash committed before the run, and every
///    frame header and TapeTick (truth included) extends a second chain, the schedule hash (see `closeTape`).
/// 2. It applies each Morpho action to four clone triplets {M1 0.965, M2 0.945, L 0.945} (one per experiment arm),
///    in a per-frame keccak-permuted order and inside try/catch, as the "exogenous" lender and borrower, and logs
///    what was requested and what the clone could serve (`TapeAction`).
/// Every 80 s of tape time a `TapeTick` carries the archive truth totals. At the open, the clones are seeded so that
/// their totals equal mainnet (carve-out: the exogenous supply is mainnet supply minus what the vault already holds).
/// The physics rules (run demand, interest true-up, carry-forward, Aave filter) are documented in docs/lab.md and
/// each can be switched off per tape (`OpenParams.flags`).
/// @dev Owner-only. Frames and ticks carry sequence numbers and are applied strictly in order, so an hours-long
/// replay is resumable: a driver reads `nextSeq` and `nextTickNo` and continues. The clone positions belong to this
/// contract; nobody else can hold the lab tokens (LabToken allowlist).
contract TapeDriver is ITapeDriverView {
    using MarketParamsLib for MarketParams;
    using SharesMathLib for uint256;

    /// @notice Printed on every tape: this contract replays history; nothing it emits is live.
    string public constant LABEL = "REPLAY of Ethereum mainnet Morpho Blue and Aave v3 logs. NOT LIVE.";

    /// @dev Collateral the exogenous borrower keeps in each clone market (mock collateral at a fixed 1:1 price):
    /// orders of magnitude above any WETH market, so the clone borrower is never limited by health.
    uint256 public constant COLLATERAL_SEED = 1e27;
    uint256 internal constant MASK_128 = type(uint128).max;

    struct Clone {
        address oracle;
        uint64 lltv;
        address collateral;
    }

    /// @notice Per clone market: how to separate interest from the exogenous borrower's own flows, and what the
    /// exogenous side still wants from the market.
    /// @param tbaRef Clone total borrow minus the clone interest accrued since the last true-up.
    /// @param interestRef Mainnet cumulative interest (role) at the last true-up.
    /// @param pendingW Exogenous withdrawals mainnet served that the clone could not serve yet (carried forward).
    /// @param pendingB Exogenous borrows mainnet served that the clone could not serve yet (carried forward).
    struct Book {
        uint128 tbaRef;
        uint128 interestRef;
        uint128 pendingW;
        uint128 pendingB;
    }

    struct Mirror {
        uint128 tsa;
        uint128 tba;
    }

    /* IMMUTABLES */

    IMorpho public immutable morpho;
    LabToken public immutable loanToken;
    address public immutable irm;

    /* ADMIN */

    address public owner;
    address public pendingOwner;
    IProbeHook public probe;
    IMeterHook public meter;
    /// @dev Clone markets, index = triplet * 3 + role.
    Clone[12] internal _clones;

    /* TAPE CONFIG (set at open) */

    bool public isOpen;
    uint8 public flags;
    uint32 public tickSeconds;
    uint32 public paceSpeed;
    uint16 public aaveReserveFactorBps;
    uint64 public fromTime;
    uint64 public trueUpWad;
    uint64 public trackingTolWad;
    address public aaveReserve;
    bytes32 public tapeId;
    bytes32 public tapeHash;
    uint256 public srcChainId;
    bytes32[3] public marketIds;
    uint64[3] public feeWad;

    /* TAPE PROGRESS */

    uint64 public nextSeq;
    uint64 public nextTickNo;
    uint64 public lastTapeTime;
    uint64 public lastSrcBlock;
    uint64 public lastTickBlock;
    uint64 public logCount;
    uint64 public openedAt;
    uint64 public clockOffset;
    uint64 public aaveSeen;
    uint64 public aaveReemitted;
    uint64 public lastAaveEmit;
    uint64 public lastAaveU;
    bytes32 public runningHash;
    /// @notice Hash chain over the schedule: TapeTick 0 at the open, then, in replay order, every frame header (seq,
    /// srcBlock, tapeTime, srcTxHash) and every TapeTick (tickNo, tapeTime, truth). `runningHash` binds the logs only.
    bytes32 public scheduleHash;
    /// @notice The schedule hash the operator committed (PreRegistry) for the next or current tape, compared at close.
    bytes32 public expectedScheduleHash;

    /* MAINNET MIRROR (from the re-emitted logs; checked against truth at every tick) */

    Mirror[3] internal _mirror;
    /// @notice Sum of AccrueInterest.interest per role since the open.
    uint256[3] public cumInterest;
    /// @notice Mainnet supply index per role (RAY): the tape's realized supply return, net of the market fee.
    uint256[3] public supplyIndex;
    /// @notice Last mainnet `prevBorrowRate` per role (per second, WAD).
    uint256[3] public lastBorrowRate;

    /* CLONE BOOKS */

    Book[12] internal _books;
    /// @dev Bit m: pendingW[m] > 0; bit 16 + m: pendingB[m] > 0.
    uint256 public pendingMask;
    /// @inheritdoc ITapeDriverView
    uint256[4] public shortfallAtRequest;
    /// @notice Largest |u_clone - u_mainnet| seen at a tick, per triplet (WAD).
    uint256[4] public maxTrackingErrWad;

    /* EVENTS */

    event TapeOpened(
        bytes32 indexed tapeId,
        uint256 indexed srcChainId,
        address indexed srcMorpho,
        uint64 fromBlock,
        uint64 toBlock,
        uint64 fromTime,
        uint32 tickSeconds,
        bytes32 tapeHash,
        uint8 flags,
        string label,
        uint256[] snapshot
    );
    /// @notice topic0 = 0xa0760130e9c4d07d21bd5a4f2ffa502da29354a73755c68d0bfb746d64e59eab (pinned, spec 5.1).
    event TapeTick(bytes32 indexed tapeId, uint64 indexed tickNo, uint64 tapeTime, uint256[] truth);
    /// @notice One per frame, after its logs and actions.
    event TapeFrame(
        uint64 indexed seq, uint64 indexed srcBlock, bytes32 indexed srcTxHash, uint64 tapeTime, uint32 nLogs, uint32 nReemitted
    );
    /// @notice One clone action. `seq` is the frame's (the tick number for tick-time actions, whose srcTxHash is 0).
    /// `market` = triplet * 3 + role. `requested` is the mainnet (or rule) amount; `served` what the clone executed.
    event TapeAction(
        uint64 indexed seq, bytes32 indexed srcTxHash, uint8 indexed kind, uint8 market, uint256 requested, uint256 served
    );
    event MirrorDrift(
        bytes32 indexed tapeId,
        uint64 indexed tickNo,
        uint8 role,
        uint256 mirrorTsa,
        uint256 mirrorTba,
        uint256 truthTsa,
        uint256 truthTba
    );
    /// @notice Per tick, per triplet: max over the triplet's markets of |u_clone - u_mainnet| (WAD).
    event TapeTracking(bytes32 indexed tapeId, uint64 indexed tickNo, uint256[4] errWad);
    /// @notice Null-vault mode only: a triplet left the tracking tolerance.
    event TrackingBreach(bytes32 indexed tapeId, uint64 indexed tickNo, uint8 triplet, uint256 errWad);
    /// @notice The carve-out could not reach mainnet totals (e.g. the vault alone holds more than mainnet supply).
    event CarveOutShort(uint8 indexed market, uint256 tsa, uint256 tba, uint256 targetTsa, uint256 targetTba);
    /// @notice `hashMatches` attests the LOGS only: every log of the committed tape (topics, data, txHash, logIndex)
    /// went through the driver, in order. It says nothing about the truth or the timing; `TapeAttested` does.
    event TapeClosed(
        bytes32 indexed tapeId, bytes32 runningHash, bool hashMatches, uint64 frames, uint64 logs, uint64 ticks
    );
    /// @notice At close, next to `TapeClosed`: the schedule hash (every TapeTick truth and time, every frame's tick
    /// window and source block) and whether it equals `expectedScheduleHash`, set before the open. With both flags
    /// true, the logs, the truth FR adopts as u_T, and the frame timing are all the committed ones.
    event TapeAttested(bytes32 indexed tapeId, bytes32 scheduleHash, bool scheduleMatches);
    event ExpectedScheduleSet(bytes32 scheduleHash);
    event ClockShifted(uint64 seconds_, uint64 clockOffset);
    event HookFailed(address indexed hook, bytes reason);
    event TripletSet(uint8 indexed triplet, bytes32 m1, bytes32 m2, bytes32 l);
    event HooksSet(address probe, address meter);
    event OwnershipTransferStarted(address indexed newOwner);
    event OwnershipTransferred(address indexed newOwner);

    /* ERRORS */

    error Unauthorized();
    error TapeIsOpen();
    error TapeNotOpen();
    error InvalidConfig();
    error InvalidMarket();
    /// @notice Frames are applied strictly in order.
    error BadSeq(uint64 expected, uint64 got);
    error BadTick(uint64 expected, uint64 got);
    error BadTickTime(uint64 expected, uint64 got);
    /// @notice A frame's tape time is outside (last tick, next tick], or its block went backwards.
    error OutOfOrder(uint64 tapeTime, uint64 srcBlock);
    error BadTruth();
    error BadLog();
    /// @notice Pacing: the frame or tick is due later on the wall clock.
    error Early(uint64 due);

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @param morpho_ Morpho Blue on this chain.
    /// @param loanToken_ tWETH (the driver must be allowlisted and a minter).
    /// @param irm_ The adaptive curve IRM every clone market uses.
    /// @param owner_ The operator's address.
    constructor(IMorpho morpho_, LabToken loanToken_, address irm_, address owner_) {
        if (address(morpho_) == address(0) || address(loanToken_) == address(0) || owner_ == address(0)) {
            revert InvalidConfig();
        }
        morpho = morpho_;
        loanToken = loanToken_;
        irm = irm_;
        owner = owner_;
        loanToken_.approve(address(morpho_), type(uint256).max);
        emit OwnershipTransferred(owner_);
    }

    /* ============================================================================================================ */
    /*                                              CONFIGURATION                                                   */
    /* ============================================================================================================ */

    /// @notice Sets triplet `j`'s clone markets (M1, M2, L). Each must exist on Morpho, lend tWETH and use the IRM.
    function setTriplet(uint8 j, MarketParams[3] calldata p) external onlyOwner {
        if (isOpen) revert TapeIsOpen();
        if (j >= F.N_TRIPLETS) revert InvalidConfig();
        for (uint256 r; r < F.N_ROLES; ++r) {
            if (
                p[r].loanToken != address(loanToken) || p[r].irm != irm || p[r].lltv > type(uint64).max
                    || morpho.market(p[r].id()).lastUpdate == 0
            ) revert InvalidMarket();
            _clones[j * 3 + r] = Clone(p[r].oracle, uint64(p[r].lltv), p[r].collateralToken);
            LabToken(p[r].collateralToken).approve(address(morpho), type(uint256).max);
        }
        emit TripletSet(j, Id.unwrap(p[0].id()), Id.unwrap(p[1].id()), Id.unwrap(p[2].id()));
    }

    /// @notice Sets the schedule hash the next tape must reproduce (the value committed in PreRegistry next to the
    /// tape hash). Only while no tape is open; cleared at every close.
    function setExpectedSchedule(bytes32 h) external onlyOwner {
        if (isOpen) revert TapeIsOpen();
        expectedScheduleHash = h;
        emit ExpectedScheduleSet(h);
    }

    /// @notice The depositor probe and the meter, called after frames (probe) and after frames and ticks (meter).
    /// Either may be zero.
    function setHooks(IProbeHook probe_, IMeterHook meter_) external onlyOwner {
        if (isOpen) revert TapeIsOpen();
        probe = probe_;
        meter = meter_;
        emit HooksSet(address(probe_), address(meter_));
    }

    function transferOwnership(address newOwner) external onlyOwner {
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(newOwner);
    }

    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert Unauthorized();
        owner = msg.sender;
        pendingOwner = address(0);
        emit OwnershipTransferred(msg.sender);
    }

    /* ============================================================================================================ */
    /*                                              TAPE LIFECYCLE                                                  */
    /* ============================================================================================================ */

    /// @notice Opens a tape: loads tick 0 (`p.truth0`) into the mainnet mirror, seeds every clone market to mainnet
    /// totals (carve-out), emits `TapeOpened` with the snapshot, then `TapeTick` number 0.
    /// @dev Every triplet must be configured. Clone markets keep their state across tapes; seeding adjusts them.
    function openTape(OpenParams calldata p) external onlyOwner {
        if (isOpen) revert TapeIsOpen();
        if (p.tickSeconds == 0 || p.aaveReserveFactorBps >= 10_000 || p.truth0.tickNo != 0 || p.truth0.tapeTime != p.fromTime)
        {
            revert InvalidConfig();
        }
        for (uint256 m; m < F.N_CLONES; ++m) {
            if (_clones[m].oracle == address(0)) revert InvalidConfig();
        }
        isOpen = true;
        tapeId = p.tapeId;
        tapeHash = p.tapeHash;
        srcChainId = p.srcChainId;
        fromTime = p.fromTime;
        tickSeconds = p.tickSeconds;
        flags = p.flags;
        trueUpWad = p.trueUpWad;
        trackingTolWad = p.trackingTolWad;
        paceSpeed = p.paceSpeed;
        aaveReserve = p.aaveReserve;
        aaveReserveFactorBps = p.aaveReserveFactorBps;
        for (uint256 r; r < F.N_ROLES; ++r) {
            marketIds[r] = p.marketIds[r];
            feeWad[r] = p.feeWad[r];
            cumInterest[r] = 0;
            supplyIndex[r] = F.RAY;
            lastBorrowRate[r] = 0;
        }
        nextSeq = 0;
        nextTickNo = 1;
        lastTapeTime = p.fromTime;
        lastSrcBlock = 0;
        logCount = 0;
        aaveSeen = 0;
        aaveReemitted = 0;
        lastAaveEmit = 0;
        lastAaveU = 0;
        runningHash = bytes32(0);
        openedAt = uint64(block.timestamp);
        clockOffset = 0;
        pendingMask = 0;
        delete shortfallAtRequest;
        delete maxTrackingErrWad;

        uint256[] calldata truth = p.truth0.truth;
        _checkTruth(truth);
        scheduleHash = F.chainTick(bytes32(0), 0, p.fromTime, truth);
        lastTickBlock = uint64(truth[0]);
        for (uint256 r; r < F.N_ROLES; ++r) {
            uint256 packed = truth[2 + 2 * r];
            _mirror[r] = Mirror(uint128(packed >> 128), uint128(packed & MASK_128));
        }

        emit TapeOpened(
            p.tapeId,
            p.srcChainId,
            p.srcMorpho,
            p.fromBlock,
            p.toBlock,
            p.fromTime,
            p.tickSeconds,
            p.tapeHash,
            p.flags,
            p.label,
            truth
        );
        _seed();
        emit TapeTick(p.tapeId, 0, p.fromTime, truth);
        _checkpointMeter(p.fromTime);
    }

    /// @notice Applies `frames` and `ticks`, merged by tape time: a tick at time t comes after every frame with
    /// tapeTime <= t and before every frame after t. Both lists must continue exactly where the last call stopped.
    function advance(Frame[] calldata frames, Tick[] calldata ticks) external onlyOwner {
        if (!isOpen) revert TapeNotOpen();
        uint256 i;
        uint256 k;
        while (i < frames.length || k < ticks.length) {
            if (k < ticks.length && (i == frames.length || ticks[k].tapeTime < frames[i].tapeTime)) {
                _tick(ticks[k++]);
            } else {
                _frame(frames[i++]);
            }
        }
    }

    /// @notice Closes the tape. `hashMatches` (TapeClosed) says whether every log of the committed tape went through
    /// the driver; `scheduleMatches` (TapeAttested) whether every TapeTick truth and time and every frame's position
    /// were the committed ones. The tick truth is owner-supplied: only the second flag attests it.
    function closeTape() external onlyOwner {
        if (!isOpen) revert TapeNotOpen();
        isOpen = false;
        bytes32 id_ = tapeId;
        bytes32 sh = scheduleHash;
        bytes32 expected = expectedScheduleHash;
        emit TapeClosed(id_, runningHash, runningHash == tapeHash, nextSeq, logCount, nextTickNo);
        emit TapeAttested(id_, sh, expected != bytes32(0) && sh == expected);
        expectedScheduleHash = bytes32(0);
    }

    /// @notice Moves the pacing clock forward by `seconds_`, so the rest of the tape keeps its speed after an
    /// interruption. Recorded on-chain; never moves backwards.
    function shiftClock(uint64 seconds_) external onlyOwner {
        clockOffset += seconds_;
        emit ClockShifted(seconds_, clockOffset);
    }

    /* ============================================================================================================ */
    /*                                                  VIEWS                                                       */
    /* ============================================================================================================ */

    /// @notice Market params of clone market `m` (= triplet * 3 + role).
    function cloneParams(uint256 m) public view returns (MarketParams memory p) {
        Clone memory c = _clones[m];
        p = MarketParams(address(loanToken), c.collateral, c.oracle, irm, c.lltv);
    }

    function cloneId(uint256 m) external view returns (bytes32) {
        return Id.unwrap(cloneParams(m).id());
    }

    function book(uint256 m) external view returns (Book memory) {
        return _books[m];
    }

    /// @notice Mainnet totals per role, as mirrored from the re-emitted logs.
    function mirror(uint256 role) external view returns (uint256 tsa, uint256 tba) {
        Mirror memory mm = _mirror[role];
        return (mm.tsa, mm.tba);
    }

    /// @notice The order in which triplets receive the actions of frame `seq` of the open tape.
    function frameOrder(uint64 seq, bytes32 srcTxHash) external view returns (uint8[4] memory order) {
        uint256 packed = F.tripletOrder(F.frameSeed(tapeId, seq, srcTxHash));
        for (uint256 k; k < 4; ++k) {
            order[k] = uint8(packed >> (8 * k));
        }
    }

    /// @inheritdoc ITapeDriverView
    function meterInputs() external view returns (uint256[3] memory index, uint256[4] memory shortfall) {
        for (uint256 r; r < F.N_ROLES; ++r) {
            index[r] = supplyIndex[r];
        }
        if (pendingMask & 0xfff == 0) return (index, shortfall);
        for (uint256 m; m < F.N_CLONES; ++m) {
            shortfall[m / 3] += _books[m].pendingW;
        }
    }

    /* ============================================================================================================ */
    /*                                                  FRAMES                                                      */
    /* ============================================================================================================ */

    function _frame(Frame calldata f) internal {
        if (f.seq != nextSeq) revert BadSeq(nextSeq, f.seq);
        uint64 lastTick = fromTime + tickSeconds * (nextTickNo - 1);
        if (
            f.tapeTime <= lastTick || f.tapeTime > lastTick + tickSeconds || f.tapeTime < lastTapeTime
                || f.srcBlock < lastSrcBlock || f.srcBlock <= lastTickBlock
        ) revert OutOfOrder(f.tapeTime, f.srcBlock);
        _pace(f.tapeTime);
        unchecked {
            nextSeq = f.seq + 1;
        }
        lastTapeTime = f.tapeTime;
        lastSrcBlock = f.srcBlock;
        scheduleHash = F.chainFrame(scheduleHash, f.seq, f.srcBlock, f.tapeTime, f.srcTxHash);

        uint256 order = F.tripletOrder(F.frameSeed(tapeId, f.seq, f.srcTxHash));
        bytes32 h = runningHash;
        uint256 chainId = srcChainId;
        uint256 n = f.logs.length;
        uint256 reemitted;
        for (uint256 i; i < n; ++i) {
            SrcLog calldata lg = f.logs[i];
            bytes32[] calldata topics = lg.topics;
            if (topics.length > 4) revert BadLog();
            h = F.chain(h, chainId, f.srcTxHash, lg.logIndex, topics, lg.data);
            bool keep = true;
            if (topics.length >= 2) {
                bytes32 t0 = topics[0];
                if (t0 == F.AAVE_RESERVE_DATA_UPDATED && address(uint160(uint256(topics[1]))) == aaveReserve) {
                    keep = _aaveKeep(lg.data, f.tapeTime);
                    if (keep) _reemit(topics, lg.data);
                } else {
                    _reemit(topics, lg.data);
                    uint256 role = _roleOf(topics[1]);
                    if (role < F.N_ROLES) _onMorpho(f.seq, f.srcTxHash, role, t0, lg.data, order);
                }
            } else {
                _reemit(topics, lg.data);
            }
            if (keep) ++reemitted;
        }
        runningHash = h;
        logCount += uint64(n);

        _settle(order, f.seq, f.srcTxHash);
        emit TapeFrame(f.seq, f.srcBlock, f.srcTxHash, f.tapeTime, uint32(n), uint32(reemitted));

        if (flags & F.FLAG_NULL_VAULT == 0 && address(probe) != address(0)) {
            try probe.onFrame(f.tapeTime) { }
            catch (bytes memory reason) {
                emit HookFailed(address(probe), reason);
            }
        }
        _checkpointMeter(f.tapeTime);
    }

    /// @dev Updates the mainnet mirror and applies the action to the four triplets in `order`.
    function _onMorpho(uint64 seq, bytes32 txh, uint256 role, bytes32 t0, bytes calldata data, uint256 order) internal {
        Mirror memory mm = _mirror[role];
        uint8 kind;
        uint256 assets;
        if (t0 == F.MORPHO_SUPPLY) {
            if (data.length < 64) return;
            assets = _word(data, 0);
            mm.tsa = _add128(mm.tsa, assets);
            kind = F.ACT_SUPPLY;
        } else if (t0 == F.MORPHO_WITHDRAW) {
            if (data.length < 96) return;
            assets = _word(data, 1);
            mm.tsa = _sub128(mm.tsa, assets);
            kind = F.ACT_WITHDRAW;
        } else if (t0 == F.MORPHO_BORROW) {
            if (data.length < 96) return;
            assets = _word(data, 1);
            mm.tba = _add128(mm.tba, assets);
            kind = F.ACT_BORROW;
        } else if (t0 == F.MORPHO_REPAY) {
            if (data.length < 64) return;
            assets = _word(data, 0);
            mm.tba = _sub128(mm.tba, assets);
            kind = F.ACT_REPAY;
        } else if (t0 == F.MORPHO_ACCRUE) {
            if (data.length < 96) return;
            uint256 interest = _word(data, 1);
            lastBorrowRate[role] = _word(data, 0);
            if (mm.tsa > 0 && interest > 0) {
                uint256 idx = supplyIndex[role];
                supplyIndex[role] = idx + idx * interest / mm.tsa * (F.WAD - feeWad[role]) / F.WAD;
            }
            mm.tsa = _add128(mm.tsa, interest);
            mm.tba = _add128(mm.tba, interest);
            cumInterest[role] += interest;
            _mirror[role] = mm;
            return;
        } else if (t0 == F.MORPHO_LIQUIDATE) {
            if (data.length < 160) return;
            uint256 repaid = _word(data, 0);
            uint256 badDebt = _word(data, 3);
            mm.tba = _sub128(_sub128(mm.tba, repaid), badDebt);
            mm.tsa = _sub128(mm.tsa, badDebt);
            _mirror[role] = mm;
            for (uint256 k; k < F.N_TRIPLETS; ++k) {
                uint256 m = ((order >> (8 * k)) & 0xff) * 3 + role;
                _act(F.ACT_LIQ_REPAY, m, repaid + badDebt, seq, txh);
                if (badDebt > 0) _act(F.ACT_LIQ_WITHDRAW, m, badDebt, seq, txh);
            }
            return;
        } else {
            return; // another Morpho event of a tape market (not part of the tape schema): re-emitted only
        }
        _mirror[role] = mm;
        for (uint256 k; k < F.N_TRIPLETS; ++k) {
            _act(kind, ((order >> (8 * k)) & 0xff) * 3 + role, assets, seq, txh);
        }
    }

    /// @dev One exogenous action on clone market m.
    function _act(uint8 kind, uint256 m, uint256 assets, uint64 seq, bytes32 txh) internal {
        if (assets == 0) return;
        uint256 served;
        Book storage b = _books[m];
        if (kind == F.ACT_SUPPLY) {
            served = _supply(m, assets);
        } else if (kind == F.ACT_WITHDRAW || kind == F.ACT_LIQ_WITHDRAW) {
            served = _withdraw(m, assets);
            if (served < assets) {
                uint256 rest = assets - served;
                b.pendingW = uint128(b.pendingW + rest);
                pendingMask |= 1 << m;
                if (kind == F.ACT_WITHDRAW) shortfallAtRequest[m / 3] += rest;
            }
        } else if (kind == F.ACT_BORROW) {
            served = _borrow(m, assets);
            b.tbaRef = uint128(b.tbaRef + served);
            if (served < assets) {
                b.pendingB = uint128(b.pendingB + (assets - served));
                pendingMask |= 1 << (16 + m);
            }
        } else {
            // ACT_REPAY, ACT_LIQ_REPAY: first cancel borrows the clone never served, then repay real debt.
            uint256 rest = assets;
            uint256 pb = b.pendingB;
            if (pb > 0) {
                uint256 net = pb < rest ? pb : rest;
                b.pendingB = uint128(pb - net);
                if (pb == net) pendingMask &= ~(uint256(1) << (16 + m));
                rest -= net;
            }
            if (rest > 0) {
                served = _repay(m, rest);
                b.tbaRef = uint128(_floorSub(b.tbaRef, served));
            }
        }
        emit TapeAction(seq, txh, kind, uint8(m), assets, served);
    }

    /// @dev After a frame: serve carried-forward withdrawals and borrows, then the run-demand rule.
    function _settle(uint256 order, uint64 seq, bytes32 txh) internal {
        uint256 mask = pendingMask;
        if (mask != 0) {
            for (uint256 k; k < F.N_TRIPLETS; ++k) {
                uint256 j = (order >> (8 * k)) & 0xff;
                for (uint256 r; r < F.N_ROLES; ++r) {
                    uint256 m = j * 3 + r;
                    if (mask & (1 << m) != 0) _retryWithdraw(m, seq, txh);
                    if (mask & (1 << (16 + m)) != 0) _retryBorrow(m, seq, txh);
                }
            }
        }
        if (flags & F.FLAG_RUN_DEMAND == 0) return;
        for (uint256 r; r < F.N_ROLES; ++r) {
            Mirror memory mm = _mirror[r];
            if (mm.tsa == 0 || uint256(mm.tba) * F.WAD < F.RUN_U_WAD * mm.tsa) continue;
            uint256 mainFree = mm.tsa > mm.tba ? mm.tsa - mm.tba : 0;
            for (uint256 k; k < F.N_TRIPLETS; ++k) {
                uint256 m = ((order >> (8 * k)) & 0xff) * 3 + r;
                Market memory mk = morpho.market(cloneParams(m).id());
                uint256 free = mk.totalSupplyAssets > mk.totalBorrowAssets ? mk.totalSupplyAssets - mk.totalBorrowAssets : 0;
                if (free <= mainFree) continue;
                uint256 excess = free - mainFree;
                uint256 served = _withdraw(m, excess);
                if (served > 0) emit TapeAction(seq, txh, F.ACT_RUN_DEMAND, uint8(m), excess, served);
            }
        }
    }

    function _retryWithdraw(uint256 m, uint64 seq, bytes32 txh) internal {
        Book storage b = _books[m];
        uint256 want = b.pendingW;
        uint256 served = _withdraw(m, want);
        if (served == 0) return;
        b.pendingW = uint128(want - served);
        if (want == served) pendingMask &= ~(uint256(1) << m);
        emit TapeAction(seq, txh, F.ACT_RETRY_WITHDRAW, uint8(m), want, served);
    }

    function _retryBorrow(uint256 m, uint64 seq, bytes32 txh) internal {
        Book storage b = _books[m];
        uint256 want = b.pendingB;
        uint256 served = _borrow(m, want);
        if (served == 0) return;
        b.pendingB = uint128(want - served);
        b.tbaRef = uint128(b.tbaRef + served);
        if (want == served) pendingMask &= ~(uint256(1) << (16 + m));
        emit TapeAction(seq, txh, F.ACT_RETRY_BORROW, uint8(m), want, served);
    }

    /* ============================================================================================================ */
    /*                                                  TICKS                                                       */
    /* ============================================================================================================ */

    function _tick(Tick calldata t) internal {
        uint64 tickNo = nextTickNo;
        if (t.tickNo != tickNo) revert BadTick(tickNo, t.tickNo);
        uint64 expected = fromTime + tickSeconds * tickNo;
        if (t.tapeTime != expected) revert BadTickTime(expected, t.tapeTime);
        uint256[] calldata truth = t.truth;
        _checkTruth(truth);
        if (truth[0] < lastSrcBlock || truth[0] < lastTickBlock) revert BadTruth();
        _pace(t.tapeTime);
        nextTickNo = tickNo + 1;
        lastTapeTime = t.tapeTime;
        lastTickBlock = uint64(truth[0]);
        scheduleHash = F.chainTick(scheduleHash, tickNo, t.tapeTime, truth);

        bytes32 id_ = tapeId;
        for (uint256 r; r < F.N_ROLES; ++r) {
            uint256 packed = truth[2 + 2 * r];
            Mirror memory want = Mirror(uint128(packed >> 128), uint128(packed & MASK_128));
            Mirror memory have = _mirror[r];
            if (want.tsa != have.tsa || want.tba != have.tba) {
                emit MirrorDrift(id_, tickNo, uint8(r), have.tsa, have.tba, want.tsa, want.tba);
                _mirror[r] = want;
            }
        }
        emit TapeTick(id_, tickNo, t.tapeTime, truth);

        uint256 order = F.tripletOrder(F.tickSeed(id_, tickNo));
        if (flags & F.FLAG_TRUE_UP != 0) {
            for (uint256 k; k < F.N_TRIPLETS; ++k) {
                uint256 j = (order >> (8 * k)) & 0xff;
                for (uint256 r; r < F.N_ROLES; ++r) {
                    _trueUp(j * 3 + r, r, tickNo);
                }
            }
        }
        _track(tickNo);
        _checkpointMeter(t.tapeTime);
    }

    /// @dev Interest true-up of clone market m: if the mainnet interest accrued since the last true-up differs from
    /// the clone's by more than `trueUpWad` of clone supply, a labelled supply+borrow (clone short of interest) or
    /// repay+withdraw (clone ahead) by the exogenous side restores it. Flows of the vault are never undone: only the
    /// interest part of the clone's borrow total is compared.
    function _trueUp(uint256 m, uint256 role, uint64 tickNo) internal {
        MarketParams memory p = cloneParams(m);
        try morpho.accrueInterest(p) { } catch { }
        Market memory mk = morpho.market(p.id());
        if (mk.totalSupplyAssets == 0) return;
        Book storage b = _books[m];
        uint256 cum = cumInterest[role];
        int256 gap = int256(cum - b.interestRef) - (int256(uint256(mk.totalBorrowAssets)) - int256(uint256(b.tbaRef)));
        uint256 absGap = gap >= 0 ? uint256(gap) : uint256(-gap);
        if (absGap * F.WAD <= uint256(mk.totalSupplyAssets) * trueUpWad) return;
        int256 moved;
        if (gap > 0) {
            uint256 s1 = _supply(m, absGap);
            emit TapeAction(tickNo, bytes32(0), F.ACT_TRUEUP_SUPPLY, uint8(m), absGap, s1);
            uint256 s2 = _borrow(m, absGap);
            emit TapeAction(tickNo, bytes32(0), F.ACT_TRUEUP_BORROW, uint8(m), absGap, s2);
            moved = int256(s2);
        } else {
            uint256 s1 = _repay(m, absGap);
            emit TapeAction(tickNo, bytes32(0), F.ACT_TRUEUP_REPAY, uint8(m), absGap, s1);
            uint256 s2 = _withdraw(m, absGap);
            emit TapeAction(tickNo, bytes32(0), F.ACT_TRUEUP_WITHDRAW, uint8(m), absGap, s2);
            moved = -int256(s1);
        }
        // Roll the reference forward, keeping whatever part of the gap could not be closed.
        uint256 tba = morpho.market(p.id()).totalBorrowAssets;
        int256 ref = int256(tba) + gap - moved;
        b.interestRef = uint128(cum);
        b.tbaRef = ref > 0 ? uint128(uint256(ref)) : 0;
    }

    /// @dev Per triplet: max |u_clone - u_mainnet| over its markets.
    function _track(uint64 tickNo) internal {
        uint256[4] memory err;
        uint256[3] memory uMain;
        for (uint256 r; r < F.N_ROLES; ++r) {
            Mirror memory mm = _mirror[r];
            uMain[r] = mm.tsa == 0 ? 0 : uint256(mm.tba) * F.WAD / mm.tsa;
        }
        for (uint256 m; m < F.N_CLONES; ++m) {
            Market memory mk = morpho.market(cloneParams(m).id());
            uint256 u = mk.totalSupplyAssets == 0 ? 0 : uint256(mk.totalBorrowAssets) * F.WAD / mk.totalSupplyAssets;
            uint256 um = uMain[m % 3];
            uint256 e = u > um ? u - um : um - u;
            if (e > err[m / 3]) err[m / 3] = e;
        }
        bytes32 id_ = tapeId;
        bool nullVault = flags & F.FLAG_NULL_VAULT != 0;
        for (uint256 j; j < F.N_TRIPLETS; ++j) {
            if (err[j] > maxTrackingErrWad[j]) maxTrackingErrWad[j] = err[j];
            if (nullVault && err[j] > trackingTolWad) emit TrackingBreach(id_, tickNo, uint8(j), err[j]);
        }
        emit TapeTracking(id_, tickNo, err);
    }

    /* ============================================================================================================ */
    /*                                                 SEEDING                                                      */
    /* ============================================================================================================ */

    /// @dev Carve-out: every clone market is brought to mainnet totals. Whatever is already in the market (the
    /// vault's allocation, or the previous tape's state) stays; the exogenous lender and borrower make up the rest.
    function _seed() internal {
        for (uint256 m; m < F.N_CLONES; ++m) {
            uint256 role = m % 3;
            MarketParams memory p = cloneParams(m);
            Id id = p.id();
            _topUpCollateral(p, id);
            morpho.accrueInterest(p);
            Mirror memory target = _mirror[role];
            Market memory mk = morpho.market(id);
            if (mk.totalSupplyAssets < target.tsa) {
                uint256 a = target.tsa - mk.totalSupplyAssets;
                emit TapeAction(0, bytes32(0), F.ACT_SEED_SUPPLY, uint8(m), a, _supply(m, a));
            }
            if (mk.totalBorrowAssets < target.tba) {
                uint256 a = target.tba - mk.totalBorrowAssets;
                emit TapeAction(0, bytes32(0), F.ACT_SEED_BORROW, uint8(m), a, _borrow(m, a));
            } else if (mk.totalBorrowAssets > target.tba) {
                uint256 a = mk.totalBorrowAssets - target.tba;
                emit TapeAction(0, bytes32(0), F.ACT_SEED_REPAY, uint8(m), a, _repay(m, a));
            }
            mk = morpho.market(id);
            if (mk.totalSupplyAssets > target.tsa) {
                uint256 a = mk.totalSupplyAssets - target.tsa;
                emit TapeAction(0, bytes32(0), F.ACT_SEED_WITHDRAW, uint8(m), a, _withdraw(m, a));
                mk = morpho.market(id);
            }
            if (mk.totalSupplyAssets != target.tsa || mk.totalBorrowAssets != target.tba) {
                emit CarveOutShort(uint8(m), mk.totalSupplyAssets, mk.totalBorrowAssets, target.tsa, target.tba);
            }
            _books[m] = Book({ tbaRef: mk.totalBorrowAssets, interestRef: 0, pendingW: 0, pendingB: 0 });
        }
    }

    function _topUpCollateral(MarketParams memory p, Id id) internal {
        uint256 have = morpho.position(id, address(this)).collateral;
        if (have >= COLLATERAL_SEED / 2) return;
        uint256 add = COLLATERAL_SEED - have;
        LabToken(p.collateralToken).mint(address(this), add);
        morpho.supplyCollateral(p, add, address(this), "");
    }

    /* ============================================================================================================ */
    /*                                             CLONE PRIMITIVES                                                 */
    /* ============================================================================================================ */

    /// @dev Exogenous supply. Mints the shortfall of tWETH first (the driver is the lab's tWETH source).
    function _supply(uint256 m, uint256 assets) internal returns (uint256 served) {
        _ensureCash(assets);
        try morpho.supply(cloneParams(m), assets, 0, address(this), "") returns (uint256 a, uint256) {
            served = a;
        } catch { }
    }

    /// @dev Exogenous withdrawal of at most `want`: bounded by free liquidity and the exogenous position. Interest
    /// accrual moves both totals by the same amount, so free liquidity read from stored totals is exact, and the
    /// position read from them is a lower bound.
    function _withdraw(uint256 m, uint256 want) internal returns (uint256 served) {
        MarketParams memory p = cloneParams(m);
        Id id = p.id();
        Market memory mk = morpho.market(id);
        uint256 free = mk.totalSupplyAssets > mk.totalBorrowAssets ? mk.totalSupplyAssets - mk.totalBorrowAssets : 0;
        uint256 pos = uint256(morpho.position(id, address(this)).supplyShares).toAssetsDown(
            mk.totalSupplyAssets, mk.totalSupplyShares
        );
        uint256 amt = want < free ? want : free;
        if (pos < amt) amt = pos;
        if (amt == 0) return 0;
        try morpho.withdraw(p, amt, 0, address(this), address(this)) returns (uint256 a, uint256) {
            served = a;
        } catch { }
    }

    /// @dev Exogenous borrow of at most `want`, bounded by free liquidity.
    function _borrow(uint256 m, uint256 want) internal returns (uint256 served) {
        MarketParams memory p = cloneParams(m);
        Market memory mk = morpho.market(p.id());
        uint256 free = mk.totalSupplyAssets > mk.totalBorrowAssets ? mk.totalSupplyAssets - mk.totalBorrowAssets : 0;
        uint256 amt = want < free ? want : free;
        if (amt == 0) return 0;
        try morpho.borrow(p, amt, 0, address(this), address(this)) returns (uint256 a, uint256) {
            served = a;
        } catch { }
    }

    /// @dev Exogenous repayment of at most `want`, bounded by the exogenous debt (read from stored totals: a lower
    /// bound of the accrued debt).
    function _repay(uint256 m, uint256 want) internal returns (uint256 served) {
        MarketParams memory p = cloneParams(m);
        Id id = p.id();
        Market memory mk = morpho.market(id);
        uint256 debt = uint256(morpho.position(id, address(this)).borrowShares).toAssetsUp(
            mk.totalBorrowAssets, mk.totalBorrowShares
        );
        uint256 amt = want < debt ? want : debt;
        if (amt == 0) return 0;
        _ensureCash(amt);
        try morpho.repay(p, amt, 0, address(this), "") returns (uint256 a, uint256) {
            served = a;
        } catch { }
    }

    function _ensureCash(uint256 amount) internal {
        uint256 bal = loanToken.balanceOf(address(this));
        if (bal < amount) loanToken.mint(address(this), amount - bal);
    }

    /* ============================================================================================================ */
    /*                                                 HELPERS                                                      */
    /* ============================================================================================================ */

    /// @dev Re-emits a log byte-identical: LOG0..LOG4 with the frame's topics and data.
    function _reemit(bytes32[] calldata topics, bytes calldata data) internal {
        uint256 n = topics.length;
        assembly ("memory-safe") {
            let ptr := mload(0x40)
            let len := data.length
            calldatacopy(ptr, data.offset, len)
            let t := topics.offset
            switch n
            case 0 { log0(ptr, len) }
            case 1 { log1(ptr, len, calldataload(t)) }
            case 2 { log2(ptr, len, calldataload(t), calldataload(add(t, 0x20))) }
            case 3 { log3(ptr, len, calldataload(t), calldataload(add(t, 0x20)), calldataload(add(t, 0x40))) }
            default {
                log4(
                    ptr,
                    len,
                    calldataload(t),
                    calldataload(add(t, 0x20)),
                    calldataload(add(t, 0x40)),
                    calldataload(add(t, 0x60))
                )
            }
        }
    }

    /// @dev Aave filter: re-emit on a >= 0.25 pp move of u = liquidityRate / (variableBorrowRate * (1 - RF)), or
    /// when 5 minutes of tape time have passed since the last re-emitted update, or always if the filter is off.
    function _aaveKeep(bytes calldata data, uint64 tapeTime) internal returns (bool) {
        ++aaveSeen;
        if (flags & F.FLAG_AAVE_FILTER != 0 && data.length >= 96) {
            uint256 vbr = _word(data, 2);
            uint256 u = vbr == 0
                ? 0
                : _word(data, 0) * F.WAD * 10_000 / (vbr * (10_000 - uint256(aaveReserveFactorBps)));
            if (u > type(uint64).max) u = type(uint64).max;
            uint256 last = lastAaveU;
            uint256 delta = u > last ? u - last : last - u;
            if (aaveReemitted != 0 && delta < F.AAVE_DELTA_WAD && tapeTime < lastAaveEmit + F.AAVE_HEARTBEAT) {
                return false;
            }
            lastAaveU = uint64(u);
        }
        lastAaveEmit = tapeTime;
        ++aaveReemitted;
        return true;
    }

    function _roleOf(bytes32 id) internal view returns (uint256) {
        if (id == marketIds[0]) return 0;
        if (id == marketIds[1]) return 1;
        if (id == marketIds[2]) return 2;
        return type(uint256).max;
    }

    function _checkTruth(uint256[] calldata truth) internal view {
        if (truth.length != F.TRUTH_LENGTH) revert BadTruth();
        for (uint256 r; r < F.N_ROLES; ++r) {
            if (bytes32(truth[1 + 2 * r]) != marketIds[r]) revert BadTruth();
        }
    }

    function _pace(uint64 tapeTime) internal view {
        uint256 speed = paceSpeed;
        if (speed == 0) return;
        uint256 due = uint256(openedAt) + clockOffset + (tapeTime - fromTime) / speed;
        if (block.timestamp < due) revert Early(uint64(due));
    }

    function _checkpointMeter(uint64 tapeTime) internal {
        if (address(meter) == address(0)) return;
        try meter.checkpoint(tapeTime) { }
        catch (bytes memory reason) {
            emit HookFailed(address(meter), reason);
        }
    }

    function _word(bytes calldata data, uint256 i) internal pure returns (uint256 v) {
        assembly ("memory-safe") {
            v := calldataload(add(data.offset, mul(i, 0x20)))
        }
    }

    function _add128(uint128 a, uint256 b) internal pure returns (uint128) {
        uint256 s = uint256(a) + b;
        return s > MASK_128 ? type(uint128).max : uint128(s);
    }

    function _sub128(uint128 a, uint256 b) internal pure returns (uint128) {
        return b >= a ? 0 : uint128(a - b);
    }

    function _floorSub(uint256 a, uint256 b) internal pure returns (uint256) {
        return b >= a ? 0 : a - b;
    }
}
