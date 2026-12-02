// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IVaultV2 } from "@vault-v2/interfaces/IVaultV2.sol";

import { LabToken } from "./mocks/LabToken.sol";
import { IProbeHook } from "./interfaces/ILabHooks.sol";

/// @notice What the probe reports to the ExperimentMeter.
interface IWithdrawRecorder {
    /// @param arm 0 = A, 1 = C2, 2 = B, 3 = D.
    /// @param assets The request's amount (all-or-nothing).
    /// @param scheduledAt The request's tape time.
    /// @param firstFailAt 0 on a first attempt; otherwise the tape time of the first, failed, attempt.
    /// @param attemptAt Tape time of this attempt.
    /// @param ok Whether the vault paid `assets`.
    function record(uint8 arm, uint256 assets, uint64 scheduledAt, uint64 firstFailAt, uint64 attemptAt, bool ok)
        external;
}

/// @title WithdrawProbe
/// @notice The lab's depositor (REPLAY experiment). It holds the shares of the four arm vaults (A, C2, B, D) and
/// replays a pre-registered schedule of withdrawal requests, scaled from the real redemptions of a mainnet vault.
/// Each request hits all four vaults in the same transaction, in a fixed order; a vault that cannot pay is retried at
/// every following frame until it pays. Every first attempt and every success is logged with its exact amount.
/// @dev Driven only by the TapeDriver (`onFrame`), so the time of each attempt is the tape's, not a caller's choice.
/// The schedule is append-only and sealed before the run; its hash can be committed in the PreRegistry.
contract WithdrawProbe is IProbeHook {
    uint256 public constant N_ARMS = 4;

    struct Request {
        uint64 time;
        uint128 assets;
    }

    /// @notice Per request and arm. `servedAt == 0` means still owed.
    struct Outcome {
        uint64 firstFailAt;
        uint64 servedAt;
        uint32 attempts;
    }

    address public owner;
    address public immutable driver;
    LabToken public immutable asset;
    IWithdrawRecorder public recorder;
    IVaultV2[4] public vaults;
    /// @notice Gas forwarded to each withdrawal attempt (bounds a misbehaving vault).
    uint256 public gasPerAttempt = 3_000_000;

    Request[] internal _requests;
    bool public isSealed;
    bytes32 public scheduleHash;
    /// @notice Next request not yet due.
    uint256 public nextRequest;
    /// @dev Requests some arm still owes, in activation order (swap-and-pop on completion).
    uint256[] internal _open;
    mapping(uint256 requestId => Outcome[4]) internal _outcomes;

    event VaultsSet(address a, address c2, address b, address d);
    event RecorderSet(address recorder);
    event Funded(uint8 indexed arm, address indexed vault, uint256 assets, uint256 shares);
    event ScheduleAppended(uint256 from, uint256 count);
    event ScheduleSealed(bytes32 hash, uint256 count, uint256 totalAssets);
    /// @notice A request's first attempt at a vault, with its outcome.
    event WithdrawAttempt(
        uint256 indexed requestId, uint8 indexed arm, uint64 tapeTime, uint256 assets, bool ok, bytes4 err
    );
    /// @notice A request a vault first refused has now been paid.
    event WithdrawServed(
        uint256 indexed requestId, uint8 indexed arm, uint64 scheduledAt, uint64 servedAt, uint256 assets, uint32 attempts
    );

    event RecorderFailed(bytes reason);

    error Unauthorized();
    error Sealed();
    error NotSealed();
    error Unsorted();
    error LengthMismatch();

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    constructor(address driver_, LabToken asset_, address owner_) {
        driver = driver_;
        asset = asset_;
        owner = owner_;
    }

    /* SETUP (owner, before the seal) */

    function setVaults(IVaultV2[4] calldata vaults_) external onlyOwner {
        if (isSealed) revert Sealed();
        vaults = vaults_;
        emit VaultsSet(address(vaults_[0]), address(vaults_[1]), address(vaults_[2]), address(vaults_[3]));
    }

    function setRecorder(IWithdrawRecorder recorder_) external onlyOwner {
        if (isSealed) revert Sealed();
        recorder = recorder_;
        emit RecorderSet(address(recorder_));
    }

    function setGasPerAttempt(uint256 gas_) external onlyOwner {
        if (isSealed) revert Sealed();
        gasPerAttempt = gas_;
    }

    /// @notice Deposits `assets` from this contract's tWETH balance into each vault, for itself. The probe holds
    /// every share of the lab vaults.
    function fund(uint256 assets) external onlyOwner {
        for (uint256 a; a < N_ARMS; ++a) {
            IVaultV2 v = vaults[a];
            if (address(v) == address(0)) continue;
            asset.approve(address(v), assets);
            uint256 shares = v.deposit(assets, address(this));
            emit Funded(uint8(a), address(v), assets, shares);
        }
    }

    /// @notice Appends requests (tape times non-decreasing, also across calls).
    function schedule(uint64[] calldata times, uint128[] calldata assets) external onlyOwner {
        if (isSealed) revert Sealed();
        if (times.length != assets.length) revert LengthMismatch();
        uint256 from = _requests.length;
        uint64 last = from == 0 ? 0 : _requests[from - 1].time;
        for (uint256 i; i < times.length; ++i) {
            if (times[i] < last) revert Unsorted();
            last = times[i];
            _requests.push(Request(times[i], assets[i]));
        }
        emit ScheduleAppended(from, times.length);
    }

    /// @notice Freezes the schedule and the vaults. `scheduleHash = keccak256(abi.encode(times[], assets[]))`.
    function seal() external onlyOwner {
        if (isSealed) revert Sealed();
        isSealed = true;
        uint256 n = _requests.length;
        uint64[] memory times = new uint64[](n);
        uint128[] memory amounts = new uint128[](n);
        uint256 total;
        for (uint256 i; i < n; ++i) {
            times[i] = _requests[i].time;
            amounts[i] = _requests[i].assets;
            total += amounts[i];
        }
        scheduleHash = keccak256(abi.encode(times, amounts));
        emit ScheduleSealed(scheduleHash, n, total);
    }

    /* DRIVER */

    /// @inheritdoc IProbeHook
    function onFrame(uint64 tapeTime) external {
        if (msg.sender != driver) revert Unauthorized();
        if (!isSealed) return;
        uint256 n = _requests.length;
        uint256 next = nextRequest;
        while (next < n && _requests[next].time <= tapeTime) {
            _open.push(next++);
        }
        nextRequest = next;

        uint256 i;
        while (i < _open.length) {
            uint256 id = _open[i];
            if (_attemptAll(id, tapeTime)) {
                _open[i] = _open[_open.length - 1];
                _open.pop();
            } else {
                ++i;
            }
        }
    }

    /* VIEWS */

    function requestCount() external view returns (uint256) {
        return _requests.length;
    }

    function request(uint256 id) external view returns (Request memory) {
        return _requests[id];
    }

    function outcome(uint256 id, uint8 arm) external view returns (Outcome memory) {
        return _outcomes[id][arm];
    }

    function openRequests() external view returns (uint256[] memory) {
        return _open;
    }

    /* INTERNAL */

    /// @return done Every arm has paid this request (or is absent).
    function _attemptAll(uint256 id, uint64 tapeTime) internal returns (bool done) {
        Request memory rq = _requests[id];
        Outcome[4] storage outs = _outcomes[id];
        done = true;
        for (uint256 a; a < N_ARMS; ++a) {
            IVaultV2 v = vaults[a];
            if (address(v) == address(0)) continue;
            Outcome storage o = outs[a];
            if (o.servedAt != 0) continue;
            bool first = o.attempts == 0;
            ++o.attempts;
            (bool ok, bytes4 err) = _withdraw(v, rq.assets);
            if (first) emit WithdrawAttempt(id, uint8(a), tapeTime, rq.assets, ok, err);
            if (ok) {
                o.servedAt = tapeTime;
                if (!first) emit WithdrawServed(id, uint8(a), rq.time, tapeTime, rq.assets, o.attempts);
            } else {
                if (first) o.firstFailAt = tapeTime;
                done = false;
            }
            if (address(recorder) != address(0)) {
                try recorder.record(uint8(a), rq.assets, rq.time, first ? 0 : o.firstFailAt, tapeTime, ok) { }
                catch (bytes memory reason) {
                    emit RecorderFailed(reason);
                }
            }
        }
    }

    function _withdraw(IVaultV2 v, uint256 assets) internal returns (bool ok, bytes4 err) {
        try v.withdraw{ gas: gasPerAttempt }(assets, address(this), address(this)) returns (uint256) {
            ok = true;
        } catch (bytes memory reason) {
            if (reason.length >= 4) err = bytes4(reason);
        }
    }
}
