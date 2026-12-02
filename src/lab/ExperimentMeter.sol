// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IMorpho, Id, MarketParams, Market } from "@morpho-blue/interfaces/IMorpho.sol";
import { SharesMathLib } from "@morpho-blue/libraries/SharesMathLib.sol";

import { LabToken } from "./mocks/LabToken.sol";
import { IMeterHook, ITapeDriverView } from "./interfaces/ILabHooks.sol";
import { IWithdrawRecorder } from "./WithdrawProbe.sol";

/// @notice The parts of the TapeDriver the meter needs besides `ITapeDriverView`.
interface ITapeDriverClones {
    function cloneId(uint256 m) external view returns (bytes32);
    function morpho() external view returns (IMorpho);
    function loanToken() external view returns (LabToken);
}

/// @title ExperimentMeter
/// @notice On-chain scoreboard of the four-arm lab experiment (REPLAY). Per arm (0 = A, 1 = C2, 2 = B, 3 = D):
/// - depositor outcomes from the WithdrawProbe: requests, first-try failures (count and value), failed attempts,
///   exit times (sum and max) and stuck time (from a vault's first refusal until it pays);
/// - time-weighted idle% and withdrawable% of the vault's assets;
/// - yield at the tape's mainnet supply returns, and the yield drag against A;
/// - externality: the shortfall of the arm triplet's exogenous withdrawers against mainnet, outstanding over time.
/// Everything is an exact integral over tape time between checkpoints (left Riemann: the state read at a
/// checkpoint holds until the next one), readable with `eth_call` and recomputable from logs.
/// @dev Checkpoints come only from the TapeDriver (after every frame and tick) and outcomes only from the probe.
/// Vault assets are measured as real assets: idle tWETH plus the adapter's supply in the triplet's three markets,
/// valued at Morpho's stored totals.
contract ExperimentMeter is IMeterHook, IWithdrawRecorder {
    using SharesMathLib for uint256;

    uint256 public constant N_ARMS = 4;
    uint256 internal constant N_ROLES = 3;
    uint256 internal constant WAD = 1e18;
    uint256 internal constant YEAR = 365 days;
    /// @dev The pre-registered verdict margin: B may hold at most 0.5 pp more idle than the arm it beats.
    uint256 public constant IDLE_MARGIN_BPS = 50;

    struct Sample {
        uint256 assets;
        uint256 idle;
        uint256 withdrawable;
        uint256 shortfall;
        uint256[3] alloc;
    }

    struct Acc {
        // time integrals (wei * seconds)
        uint256 assetsSec;
        uint256 idleSec;
        uint256 withdrawableSec;
        uint256 shortfallSec;
        uint256 shortfallPeak;
        // yield at tape supply returns (wei)
        uint256 yield;
        // depositor outcomes
        uint32 requests;
        uint32 served;
        uint32 firstTryFailures;
        uint32 failedAttempts;
        uint32 openFailed;
        uint64 exitTimeSum;
        uint64 exitTimeMax;
        uint256 requestedValue;
        uint256 failedValue;
        uint256 stuckClosedSec;
        uint256 openFailedSince;
    }

    /// @notice Everything about one arm, as of the last checkpoint.
    struct Report {
        uint32 requests;
        uint32 served;
        uint32 open;
        uint32 firstTryFailures;
        uint32 failedAttempts;
        uint256 requestedValue;
        uint256 failedValue;
        uint64 exitTimeSum;
        uint64 exitTimeMax;
        uint256 stuckSeconds;
        uint256 idleBps;
        uint256 withdrawableBps;
        uint256 yieldAssets;
        /// @dev Annualized yield on the arm's average assets, WAD (1e18 = 100% per year).
        uint256 yieldRateWad;
        /// @dev A's annualized yield rate minus this arm's, WAD per year (positive = this arm earns less than A).
        int256 dragWad;
        uint256 extShortfallSec;
        uint256 extShortfallPeak;
        uint256 extShortfallAtRequest;
        uint64 observedSeconds;
    }

    ITapeDriverView public immutable driver;
    address public immutable probe;
    IMorpho public immutable morpho;
    LabToken public immutable asset;
    address[4] public vaults;
    address[4] public adapters;
    bytes32[12] public cloneIds;

    bool public started;
    uint64 public startTime;
    uint64 public lastTime;
    uint256[3] public lastIndex;
    Sample[4] internal _last;
    Acc[4] internal _acc;

    event Checkpoint(uint64 indexed tapeTime, uint256[4] assets, uint256[4] idle, uint256[4] withdrawable);

    error Unauthorized();

    /// @param driver_ The TapeDriver (clone ids are read from it, so set its triplets first).
    /// @param probe_ The WithdrawProbe allowed to record outcomes.
    /// @param vaults_ Arm vaults (A, C2, B, D); zero for an absent arm.
    /// @param adapters_ Their Morpho Market V1 adapters.
    constructor(ITapeDriverView driver_, address probe_, address[4] memory vaults_, address[4] memory adapters_) {
        driver = driver_;
        probe = probe_;
        ITapeDriverClones d = ITapeDriverClones(address(driver_));
        morpho = d.morpho();
        asset = d.loanToken();
        vaults = vaults_;
        adapters = adapters_;
        for (uint256 m; m < 12; ++m) {
            cloneIds[m] = d.cloneId(m);
        }
    }

    /* HOOKS */

    /// @inheritdoc IMeterHook
    function checkpoint(uint64 tapeTime) external {
        if (msg.sender != address(driver)) revert Unauthorized();
        (uint256[3] memory index, uint256[4] memory shortfall) = driver.meterInputs();
        if (!started) {
            started = true;
            startTime = tapeTime;
        } else {
            uint256 dt = tapeTime > lastTime ? tapeTime - lastTime : 0;
            for (uint256 a; a < N_ARMS; ++a) {
                Sample storage s = _last[a];
                Acc storage c = _acc[a];
                if (dt > 0) {
                    c.assetsSec += s.assets * dt;
                    c.idleSec += s.idle * dt;
                    c.withdrawableSec += s.withdrawable * dt;
                    c.shortfallSec += s.shortfall * dt;
                }
                for (uint256 r; r < N_ROLES; ++r) {
                    uint256 prev = lastIndex[r];
                    if (index[r] > prev && prev > 0) c.yield += s.alloc[r] * (index[r] - prev) / prev;
                }
            }
        }
        lastIndex = index;
        lastTime = tapeTime > lastTime ? tapeTime : lastTime;

        uint256[4] memory assets_;
        uint256[4] memory idle_;
        uint256[4] memory withdrawable_;
        for (uint256 a; a < N_ARMS; ++a) {
            Sample memory s = _sample(a);
            s.shortfall = shortfall[a];
            if (s.shortfall > _acc[a].shortfallPeak) _acc[a].shortfallPeak = s.shortfall;
            _last[a] = s;
            assets_[a] = s.assets;
            idle_[a] = s.idle;
            withdrawable_[a] = s.withdrawable;
        }
        emit Checkpoint(tapeTime, assets_, idle_, withdrawable_);
    }

    /// @inheritdoc IWithdrawRecorder
    function record(uint8 arm, uint256 assets, uint64 scheduledAt, uint64 firstFailAt, uint64 attemptAt, bool ok)
        external
    {
        if (msg.sender != probe) revert Unauthorized();
        Acc storage c = _acc[arm];
        if (firstFailAt == 0) {
            ++c.requests;
            c.requestedValue += assets;
            if (!ok) {
                ++c.firstTryFailures;
                ++c.failedAttempts;
                c.failedValue += assets;
                ++c.openFailed;
                c.openFailedSince += attemptAt;
                return;
            }
        } else if (!ok) {
            ++c.failedAttempts;
            return;
        } else {
            c.stuckClosedSec += attemptAt - firstFailAt;
            --c.openFailed;
            c.openFailedSince -= firstFailAt;
        }
        ++c.served;
        uint64 exit = attemptAt > scheduledAt ? attemptAt - scheduledAt : 0;
        c.exitTimeSum += exit;
        if (exit > c.exitTimeMax) c.exitTimeMax = exit;
    }

    /* VIEWS */

    function report(uint8 arm) public view returns (Report memory r) {
        Acc memory c = _acc[arm];
        r.requests = c.requests;
        r.served = c.served;
        r.open = c.requests - c.served;
        r.firstTryFailures = c.firstTryFailures;
        r.failedAttempts = c.failedAttempts;
        r.requestedValue = c.requestedValue;
        r.failedValue = c.failedValue;
        r.exitTimeSum = c.exitTimeSum;
        r.exitTimeMax = c.exitTimeMax;
        r.stuckSeconds = c.stuckClosedSec + uint256(c.openFailed) * lastTime - c.openFailedSince;
        if (c.assetsSec > 0) {
            r.idleBps = c.idleSec * 10_000 / c.assetsSec;
            r.withdrawableBps = c.withdrawableSec * 10_000 / c.assetsSec;
            r.yieldRateWad = c.yield * WAD * YEAR / c.assetsSec;
        }
        r.yieldAssets = c.yield;
        Acc memory base = _acc[0];
        uint256 baseRate = base.assetsSec > 0 ? base.yield * WAD * YEAR / base.assetsSec : 0;
        r.dragWad = int256(baseRate) - int256(r.yieldRateWad);
        r.extShortfallSec = c.shortfallSec;
        r.extShortfallPeak = c.shortfallPeak;
        r.extShortfallAtRequest = driver.shortfallAtRequest(arm);
        r.observedSeconds = lastTime - startTime;
    }

    /// @notice Stuck time of an arm in minutes (rounded down).
    function stuckMinutes(uint8 arm) external view returns (uint256) {
        return report(arm).stuckSeconds / 60;
    }

    /// @notice The pre-registered verdict (PREREG): B wins only if stuck(B) < min(stuck(C2), stuck(D)) and B's idle%
    /// is at most that arm's idle% + 0.5 pp. Ties for the minimum go to the arm with less idle (the stricter test).
    /// @return bWins The verdict.
    /// @return rival The arm B is judged against (1 = C2, 3 = D).
    function verdict()
        external
        view
        returns (bool bWins, uint8 rival, uint256 stuckB, uint256 stuckRival, uint256 idleB, uint256 idleRival)
    {
        Report memory b = report(2);
        Report memory c2 = report(1);
        Report memory d = report(3);
        bool pickC2 = c2.stuckSeconds < d.stuckSeconds || (c2.stuckSeconds == d.stuckSeconds && c2.idleBps <= d.idleBps);
        Report memory x = pickC2 ? c2 : d;
        rival = pickC2 ? 1 : 3;
        stuckB = b.stuckSeconds;
        stuckRival = x.stuckSeconds;
        idleB = b.idleBps;
        idleRival = x.idleBps;
        bWins = stuckB < stuckRival && idleB <= idleRival + IDLE_MARGIN_BPS;
    }

    function lastSample(uint8 arm) external view returns (Sample memory) {
        return _last[arm];
    }

    /* INTERNAL */

    function _sample(uint256 a) internal view returns (Sample memory s) {
        address vault = vaults[a];
        if (vault == address(0)) return s;
        s.idle = asset.balanceOf(vault);
        s.assets = s.idle;
        address adapter = adapters[a];
        for (uint256 r; r < N_ROLES; ++r) {
            Id id = Id.wrap(cloneIds[a * 3 + r]);
            uint256 shares = morpho.position(id, adapter).supplyShares;
            if (shares == 0) continue;
            Market memory mk = morpho.market(id);
            uint256 alloc = shares.toAssetsDown(mk.totalSupplyAssets, mk.totalSupplyShares);
            s.alloc[r] = alloc;
            s.assets += alloc;
            if (r == 2) {
                uint256 free =
                    mk.totalSupplyAssets > mk.totalBorrowAssets ? mk.totalSupplyAssets - mk.totalBorrowAssets : 0;
                s.withdrawable = alloc < free ? alloc : free;
            }
        }
        s.withdrawable += s.idle;
    }
}
