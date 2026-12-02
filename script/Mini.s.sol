// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { stdJson } from "forge-std/StdJson.sol";

import { LabDeploy } from "./lib/LabDeploy.sol";

/// @notice The Mini profile (spec section 10): one FR (FR-LAB, the network), two vaults (A with the team's Equalize
/// through RR-A, B with ForesightStrategy through RR-B owned by FR-LAB), the KelpDAO onset slice, under 30 lREACT.
/// The same code path as the full lab, restricted to arms A and B (deploy/mini.json `arms` = 5). An outsider runs:
///   PHASE=base       forge script script/Mini.s.sol --rpc-url $BASE_SEPOLIA_RPC --account <keystore> --broadcast
///   PHASE=lasna      forge script script/Mini.s.sol --rpc-url https://lasna-rpc.rnk.dev --account <keystore> --broadcast
///   PHASE=wire-base  forge script script/Mini.s.sol --rpc-url $BASE_SEPOLIA_RPC --account <keystore> --broadcast
///   PHASE=wire-lasna forge script script/Mini.s.sol --rpc-url https://lasna-rpc.rnk.dev --account <keystore> --broadcast
/// then replays the onset slice with tape/driver.ts (docs/operations.md, "Mini profile").
contract Mini is LabDeploy {
    using stdJson for string;

    string internal constant PROFILE = "mini";

    function run() external {
        string memory c = _cfg(PROFILE);
        uint256 mask = c.readUint(".arms");
        bytes32 phase = keccak256(bytes(vm.envString("PHASE")));
        if (phase == keccak256("base")) {
            _requireChain(c, ".baseSepolia.chainId");
            vm.startBroadcast();
            BaseOut memory b = _deployBase(c, mask);
            vm.stopBroadcast();
            _saveBase(PROFILE, b);
        } else if (phase == keccak256("lasna")) {
            _requireChain(c, ".lasna.chainId");
            vm.startBroadcast();
            LasnaOut memory l = _deployLasna(c, mask);
            vm.stopBroadcast();
            _saveLasna(PROFILE, l);
        } else if (phase == keccak256("wire-base")) {
            _requireChain(c, ".baseSepolia.chainId");
            BaseOut memory b = _loadBase(PROFILE);
            LasnaOut memory l = _loadLasna(PROFILE);
            vm.startBroadcast();
            _wireBase(c, b, l, mask);
            vm.stopBroadcast();
        } else if (phase == keccak256("wire-lasna")) {
            _requireChain(c, ".lasna.chainId");
            BaseOut memory b = _loadBase(PROFILE);
            LasnaOut memory l = _loadLasna(PROFILE);
            vm.startBroadcast();
            l.lock = _wireLasna(c, b, l, mask);
            vm.stopBroadcast();
            _saveLasna(PROFILE, l);
        } else {
            revert("PHASE=base | lasna | wire-base | wire-lasna");
        }
    }
}
