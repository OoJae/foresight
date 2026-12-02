// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice Called by the TapeDriver after every frame: retries and fires the depositor schedule.
interface IProbeHook {
    function onFrame(uint64 tapeTime) external;
}

/// @notice Called by the TapeDriver after every frame and tick: integrates the experiment's time-weighted metrics.
interface IMeterHook {
    function checkpoint(uint64 tapeTime) external;
}

/// @notice What the ExperimentMeter reads from the TapeDriver at each checkpoint.
interface ITapeDriverView {
    /// @return supplyIndex Mainnet supply index per role (RAY, 1e27 at open): realized supply return of the tape.
    /// @return shortfall Per triplet, exogenous withdrawals that mainnet served and the clone has not yet served.
    function meterInputs() external view returns (uint256[3] memory supplyIndex, uint256[4] memory shortfall);

    /// @return Total of (mainnet withdrawal - clone amount served at once) per triplet since the open.
    function shortfallAtRequest(uint256 triplet) external view returns (uint256);
}
