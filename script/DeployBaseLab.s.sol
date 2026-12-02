// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { stdJson } from "forge-std/StdJson.sol";

import { LabDeploy } from "./lib/LabDeploy.sol";

/// @notice Runbook steps 1-3 on Base Sepolia (spec section 10): the lab's mocks, oracles and 12 clone markets on the
/// canonical Morpho with the ACI IRM, the TapeDriver, WithdrawProbe and ExperimentMeter, the four arm vaults and
/// adapters from the canonical factories, the team's Equalize and ReactiveAllocator x3, ForesightStrategy and the
/// ForecastStore, with the vault wiring in the runbook's order and the funding of spec 5.6.
///   PROFILE=lab forge script script/DeployBaseLab.s.sol --rpc-url $BASE_SEPOLIA_RPC --account <keystore> --broadcast
/// Writes reports/deployments/<profile>-base.json. Parameters: deploy/<profile>.json. Keys: never in files.
contract DeployBaseLab is LabDeploy {
    using stdJson for string;

    function run() external returns (BaseOut memory o) {
        string memory profile = _profile();
        string memory c = _cfg(profile);
        _requireChain(c, ".baseSepolia.chainId");
        uint256 mask = c.readUint(".arms");
        vm.startBroadcast();
        o = _deployBase(c, mask);
        vm.stopBroadcast();
        _saveBase(profile, o);
    }
}
