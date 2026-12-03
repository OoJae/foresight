// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { console2 } from "forge-std/Script.sol";
import { stdJson } from "forge-std/StdJson.sol";

import { LabDeploy } from "./lib/LabDeploy.sol";

/// @notice The v1.2 Mini (spec-v1.2 5.5, D21, D34; build plan P5 L3, O4): one FR (FR-LAB, the network) and two vaults
/// (A: the team's Equalize through RR-A; B: ForesightStrategy through RR-B, owned by FR-LAB), replaying KelpDAO ticks
/// 250-370 at 1x from FR-LAB's state at the end of tick 249. DEMO: no claims. deploy/mini.json: arms A and B
/// (`arms` = 5), RR-A and RR-B on the team's shipped `watchMarkets: []` (`watchClones: false`, D34), FR-LAB funded with
/// 30 lREACT and each RR with 2, and FR-LAB finished as `setKind(2 = DEMO, true)` → `initState` from
/// `reports/mini-state/initstate.json` (`make mini-state`; read when the script runs, hash-checked, and a clear revert
/// before any broadcast if it is absent) → `lockConfig`, last.
///
/// The Base side is **already deployed** (reports/deployments/mini-base.json, 2026-12-02); PHASE=base refuses to
/// deploy a second one. Two script contracts, so that only the phase that constructs FR-LAB makes forge deploy FR's six
/// linked libraries (≈ 20.7M gas, ≈ 2.1 lREACT at 100 gwei; forge deploys them for every run of a script whose
/// bytecode embeds FR's creation code): `Mini` runs PHASE=lasna, `MiniWire` everything else. The operator runs, in this
/// order (docs/operations.md section 0.4, O3 then O4):
///   PHASE=check      forge script script/Mini.s.sol:MiniWire --rpc-url $LASNA_RPC   (no broadcast: files, hashes, funding)
///   PHASE=lasna      forge script script/Mini.s.sol:Mini --rpc-url $LASNA_RPC --account <keystore> --broadcast
///   (O3: script/Commit.s.sol GROUP=o3 on Lasna, before the lock below)
///   PHASE=wire-base  forge script script/Mini.s.sol:MiniWire --rpc-url $BASE_SEPOLIA_RPC --account <keystore> --broadcast
///   PHASE=wire-lasna forge script script/Mini.s.sol:MiniWire --rpc-url $LASNA_RPC --account <keystore> --broadcast
/// then `probe.schedule` + `seal`, and the window's tape with tape/driver.ts --speed 1.
///
/// `lasna` deploys the PreRegistry, RR-A (Cron1000), RR-B and FR-LAB (with its libraries) and writes
/// reports/deployments/mini-lasna.json. `wire-base` sets the allocators' reactive senders, vault B's FORECAST settings
/// (source FR-LAB) and the store source. `wire-lasna` wires the RRs (no clone watches), hands RR-A to the RevivableLock
/// and RR-B to FR-LAB, configures FR-LAB (slots, the tape clock, store, Aave, split) and finishes it (kind, init, lock).
///
/// Environment (rehearsals only): `FR_INIT_LAB` (another InitState file, under reports/), `FR_NO_INIT=true` (no
/// initState and no lock), `FR_TAPE_ID` (the clock's tape id: the Mini window's tape, once `make mini` names it),
/// `DEPLOY_OUT_DIR` (deployment files elsewhere; copy mini-base.json there first), `DEPLOY_CFG`.
abstract contract MiniBase is LabDeploy {
    using stdJson for string;

    string internal constant PROFILE = "mini";

    /// @dev Before any broadcast: the Base deployment exists and holds arms A and B; FR-LAB's InitState file exists and
    /// passes both hash checks (unless FR_NO_INIT); the profile is the v1.2 Mini (kind DEMO, no clone watches).
    /// Prints the window, the clock's tape id and the funding the Lasna phase sends.
    function _preflight(string memory c, uint256 mask) internal view {
        require(mask == 5, "the Mini runs arms A and B only (deploy/mini.json arms = 5)");
        require(c.readUint(".fr.kind") == 2, "the Mini's FR-LAB runs kind DEMO (2)");
        require(!c.readBool(".reactive.watchClones"), "the Mini's RRs run watchMarkets: [] (spec-v1.2 D34)");
        require(vm.exists(_outPath(PROFILE, "base")), "reports/deployments/mini-base.json is missing");
        BaseOut memory b = _loadBase(PROFILE);
        require(b.vaults[ARM_A] != address(0) && b.vaults[ARM_B] != address(0), "mini-base.json: vaults A and B");
        require(b.allocAC != address(0) && b.allocB != address(0), "mini-base.json: allocators A and B");
        _checkInits(c, mask);
        console2.log(
            "Mini window: KelpDAO ticks", c.readUint(".tape.window.fromTick"), "to", c.readUint(".tape.window.toTick")
        );
        console2.log("FR-LAB clock tape id:");
        console2.logBytes32(_tapeId(c));
        uint256 fr = c.readUint(".funding.frWei");
        uint256 rr = c.readUint(".funding.rrWei");
        console2.log("Lasna funding (wei): FR-LAB", fr, "RRs", 2 * rr);
        console2.log("  total value sent by PHASE=lasna (wei):", fr + 2 * rr);
    }
}

/// @notice PHASE=lasna (and the refused PHASE=base): the only Mini phase that constructs FR-LAB.
contract Mini is MiniBase {
    using stdJson for string;

    function run() external {
        string memory c = _cfg(PROFILE);
        uint256 mask = c.readUint(".arms");
        bytes32 phase = keccak256(bytes(vm.envString("PHASE")));
        if (phase == keccak256("base")) {
            _requireChain(c, ".baseSepolia.chainId");
            require(
                !vm.exists(_outPath(PROFILE, "base")) || vm.envOr("MINI_REDEPLOY_BASE", false),
                "the Mini base is already deployed (reports/deployments/mini-base.json): start at PHASE=lasna"
            );
            vm.startBroadcast();
            BaseOut memory b = _deployBase(c, mask);
            vm.stopBroadcast();
            _saveBase(PROFILE, b);
        } else if (phase == keccak256("lasna")) {
            _requireChain(c, ".lasna.chainId");
            _preflight(c, mask);
            // Funding + gas: forge's own simulation refuses a short balance ("lack of funds ... for max fee") before
            // anything is sent; PHASE=check prints the value this phase sends.
            vm.startBroadcast();
            LasnaOut memory l = _deployLasna(c, mask);
            vm.stopBroadcast();
            _saveLasna(PROFILE, l);
        } else {
            revert(
                "script/Mini.s.sol:Mini runs PHASE=lasna; check, wire-base and wire-lasna run in script/Mini.s.sol:MiniWire"
            );
        }
    }
}

/// @notice PHASE=check | wire-base | wire-lasna: no FR construction, so forge deploys no library.
contract MiniWire is MiniBase {
    using stdJson for string;

    function run() external {
        string memory c = _cfg(PROFILE);
        uint256 mask = c.readUint(".arms");
        bytes32 phase = keccak256(bytes(vm.envString("PHASE")));
        if (phase == keccak256("check")) {
            _preflight(c, mask);
        } else if (phase == keccak256("wire-base")) {
            _requireChain(c, ".baseSepolia.chainId");
            _preflight(c, mask);
            BaseOut memory b = _loadBase(PROFILE);
            LasnaOut memory l = _loadLasna(PROFILE);
            vm.startBroadcast();
            _wireBase(c, b, l, mask);
            vm.stopBroadcast();
        } else if (phase == keccak256("wire-lasna")) {
            _requireChain(c, ".lasna.chainId");
            _preflight(c, mask);
            BaseOut memory b = _loadBase(PROFILE);
            LasnaOut memory l = _loadLasna(PROFILE);
            vm.startBroadcast();
            l.lock = _wireLasna(c, b, l, mask);
            vm.stopBroadcast();
            _saveLasna(PROFILE, l);
        } else {
            revert(
                "script/Mini.s.sol:MiniWire runs PHASE=check | wire-base | wire-lasna (PHASE=lasna: script/Mini.s.sol:Mini)"
            );
        }
    }
}
