// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { stdJson } from "forge-std/StdJson.sol";

import { LabDeploy } from "./lib/LabDeploy.sol";

/// @notice Runbook step 4 (contracts) on Lasna: the PreRegistry, the team's ReallocationReactive x3 (Cron1000, the
/// team defaults converted to Lasna blocks are applied in Wire), FR-LAB (MODEL) and FR-BASE (BASELINE), each funded
/// with lREACT. forge deploys and links the FR libraries (ForesightBrain, Mirror, ForesightTick, ForesightAdmin,
/// ForesightState, ForesightViews) in the same broadcast.
///   PROFILE=lab forge script script/DeployLasna.s.sol --rpc-url https://lasna-rpc.rnk.dev --account <keystore> --broadcast
/// Writes reports/deployments/<profile>-lasna.json.
contract DeployLasna is LabDeploy {
    using stdJson for string;

    function run() external returns (LasnaOut memory o) {
        string memory profile = _profile();
        string memory c = _cfg(profile);
        _requireChain(c, ".lasna.chainId");
        uint256 mask = c.readUint(".arms");
        vm.startBroadcast();
        o = _deployLasna(c, mask);
        vm.stopBroadcast();
        _saveLasna(profile, o);
    }
}
