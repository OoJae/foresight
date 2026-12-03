// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { stdJson } from "forge-std/StdJson.sol";

import { LabDeploy } from "./lib/LabDeploy.sol";

/// @notice Cross-chain wiring, after DeployBaseLab and DeployLasna (both deployment files must exist):
///   PHASE=base  on Base Sepolia: allocators' reactive senders (RR-AC, RR-B, RR-D), B and D's FORECAST settings
///               (configureVault, sources FR-LAB and FR-BASE), store.setSource with the slots primed.
///   PHASE=lasna on Lasna: RR setAllocator / addVault / watchMarket with the team defaults in Lasna blocks; RR-AC handed
///               to the RevivableLock; RR-B, RR-D (and RR-E) handed to FR-LAB, FR-BASE (and FR-E) (transferOwnership,
///               then acceptRrOwnership); FR slots, TapeTick clock, store, Aave, split tick (the v1.2 TickContinue
///               subscription); then, last, per FR: setKind(.fr.kind, true) -> initState from `.fr.initState`
///               (hash-checked; `make warmstart` writes the lab's files) -> lockConfig (build plan P5 L2).
/// Run PHASE=base first: an RR wired to a vault whose allocator does not accept it yet would see its first run fail
/// and back the vault off (team operations.md, "Deployment order").
///   PHASE=base  forge script script/Wire.s.sol --rpc-url $BASE_SEPOLIA_RPC --account <keystore> --broadcast
///   PHASE=lasna forge script script/Wire.s.sol --rpc-url https://lasna-rpc.rnk.dev --account <keystore> --broadcast
contract Wire is LabDeploy {
    using stdJson for string;

    function run() external {
        string memory profile = _profile();
        string memory c = _cfg(profile);
        uint256 mask = c.readUint(".arms");
        BaseOut memory b = _loadBase(profile);
        LasnaOut memory l = _loadLasna(profile);
        bytes32 phase = keccak256(bytes(vm.envString("PHASE")));
        if (phase == keccak256("base")) {
            _requireChain(c, ".baseSepolia.chainId");
            vm.startBroadcast();
            _wireBase(c, b, l, mask);
            vm.stopBroadcast();
        } else if (phase == keccak256("lasna")) {
            _requireChain(c, ".lasna.chainId");
            _checkInits(c, mask);
            vm.startBroadcast();
            l.lock = _wireLasna(c, b, l, mask);
            vm.stopBroadcast();
            _saveLasna(profile, l);
        } else {
            revert("PHASE=base | lasna");
        }
    }
}
