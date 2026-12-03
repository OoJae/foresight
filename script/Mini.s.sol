// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { console2 } from "forge-std/Script.sol";
import { stdJson } from "forge-std/StdJson.sol";

import { PreRegistry } from "../src/lab/PreRegistry.sol";

import { LabDeploy } from "./lib/LabDeploy.sol";
import { FRConfig } from "./lib/FRConfig.sol";
import { PreRegCheck } from "./lib/PreRegCheck.sol";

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
///   PHASE=lasna      forge script script/Mini.s.sol:Mini --rpc-url $LASNA_RPC --account deployer --broadcast
///   (O3: script/Commit.s.sol GROUP=o3 on Lasna, before the lock below: wire-lasna checks it)
///   PHASE=wire-base  forge script script/Mini.s.sol:MiniWire --rpc-url $BASE_SEPOLIA_RPC --account deployer --broadcast
///   PHASE=wire-lasna forge script script/Mini.s.sol:MiniWire --rpc-url $LASNA_RPC --account deployer --broadcast
/// then `probe.schedule` + `seal`, and the window's tape with tape/driver.ts --speed 1.
///
/// `lasna` deploys the PreRegistry, RR-A (Cron1000), RR-B and FR-LAB (with its libraries) and writes
/// reports/deployments/mini-lasna.json. `wire-base` sets the allocators' reactive senders, vault B's FORECAST settings
/// (source FR-LAB) and the store source. `wire-lasna` wires the RRs (no clone watches), hands RR-A to the RevivableLock
/// and RR-B to FR-LAB, configures FR-LAB (slots, the tape clock, store, Aave, split) and finishes it (kind, init, lock).
///
/// **The hash check before the lock** (O3 before O4, as DeployMainnet PHASE=init does for FR-MAIN): `wire-lasna`
/// refuses, before its broadcast, unless the Mini's PreRegistry (`REGISTRY`, else mini-lasna.json's) holds PREREG,
/// CONFIG = tierParamsHash and modelParamsHash of `.fr.params`, and STATE = the stateHash of FR-LAB's InitState file
/// (`PreRegCheck`). `check` prints the same list without refusing. No lock (`FR_NO_INIT=true`, or `.fr.lock` false)
/// needs no check; `SKIP_COMMIT_CHECK=true` skips it (rehearsals only).
///
/// **The window** (spec-v1.2 5.5; deploy/mini.json `.tape.window`): ticks 250-370 from the state at the end of tick 249,
/// prepared as `--ticks 249-370` (row 249 opens the tape). Once the window's summary (`.tape.tapeIdFrom`) exists, every
/// phase's preflight checks it: ticksFrom = openingRow (249), ticksTo = toTick (370), its opening row is source tick
/// 249, and its adjacency record ends on row 249 (it continues mini-state's tape).
///
/// Environment (rehearsals only): `FR_INIT_LAB` (another InitState file, under reports/), `FR_NO_INIT=true` (no
/// initState and no lock), `FR_TAPE_ID` (the clock's tape id: the Mini window's tape, once `make mini` names it),
/// `DEPLOY_OUT_DIR` (deployment files elsewhere; copy mini-base.json there first), `DEPLOY_CFG`, `REGISTRY`,
/// `SKIP_COMMIT_CHECK=true`.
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
        _checkWindow(c);
        console2.log(
            "Mini window: KelpDAO ticks", c.readUint(".tape.window.fromTick"), "to", c.readUint(".tape.window.toTick")
        );
        console2.log("  from FR-LAB's state at the end of tick", c.readUint(".tape.window.openingRow"));
        console2.log("FR-LAB clock tape id:");
        console2.logBytes32(_tapeId(c));
        uint256 fr = c.readUint(".funding.frWei");
        uint256 rr = c.readUint(".funding.rrWei");
        console2.log("Lasna funding (wei): FR-LAB", fr, "RRs", 2 * rr);
        console2.log("  total value sent by PHASE=lasna (wei):", fr + 2 * rr);
    }

    /// @dev The window (spec-v1.2 5.5, orchestrator decision of phase D): ticks fromTick..toTick replayed from the
    /// state at the end of tick openingRow = fromTick - 1, prepared as `--ticks openingRow-toTick`. Once the window's
    /// summary (`.tape.tapeIdFrom`, written by prepare_tape) exists it must say the same: ticksFrom = openingRow,
    /// ticksTo = toTick, opening row = source tick openingRow, and an adjacency record (`continues`, from
    /// `--continues` on mini-state's summary) whose last row is source tick openingRow.
    function _checkWindow(string memory c) internal view {
        uint256 open = c.readUint(".tape.window.openingRow");
        uint256 to = c.readUint(".tape.window.toTick");
        require(c.readUint(".tape.window.fromTick") == open + 1, "deploy/mini.json: window fromTick != openingRow + 1");
        if (!c.keyExists(".tape.tapeIdFrom")) return;
        string memory from = c.readString(".tape.tapeIdFrom");
        if (!vm.exists(from)) return; // _tapeId names the missing file (or FR_TAPE_ID stands in for it)
        string memory t = vm.readFile(from);
        string memory why = string.concat(from, " is not the window of deploy/mini.json (prepare_tape --ticks ");
        why = string.concat(why, vm.toString(open), "-", vm.toString(to), " --continues <mini-state's tape.json>): ");
        require(t.keyExists(".ticksFrom") && t.readUint(".ticksFrom") == open, string.concat(why, "ticksFrom"));
        require(t.keyExists(".ticksTo") && t.readUint(".ticksTo") == to, string.concat(why, "ticksTo"));
        require(t.readUint(".openingRow.sourceTick") == open, string.concat(why, "openingRow"));
        require(
            t.keyExists(".continues.lastRow.sourceTick") && t.readUint(".continues.lastRow.sourceTick") == open,
            string.concat(why, "no adjacency record ending on the opening row")
        );
    }

    /// @notice The commitments the Mini's lock refers to: PREREG, CONFIG = tierParamsHash and modelParamsHash of
    /// `.fr.params`, STATE = the stateHash of FR-LAB's InitState file (`FR_INIT_LAB` or `.fr.initState.frLab`).
    function _miniNeeds(string memory c) internal view returns (PreRegCheck.Need[] memory) {
        string memory params = c.readStringOr(".fr.params", FRConfig.PARAMS);
        string memory path = _initPath(c, ".fr.initState.frLab");
        FRConfig.requireInit(path, _initHint(c));
        (bytes32 h,,) = FRConfig.loadInit(path);
        return PreRegCheck.lockNeeds(FRConfig.tierParamsHash(params), FRConfig.modelParamsHash(params), h, bytes32(0));
    }

    /// @dev True when this run sends FR-LAB's `lockConfig` (`.fr.lock`, and not `FR_NO_INIT`).
    function _locks(string memory c) internal view returns (bool) {
        return c.readBoolOr(".fr.lock", false) && !vm.envOr("FR_NO_INIT", false);
    }

    /// @notice wire-lasna's hash check, before its broadcast: `reg` holds every `_miniNeeds` (reverts with the list
    /// of the missing ones). Skipped when this run sends no lock, or with `SKIP_COMMIT_CHECK=true` (rehearsals).
    function _checkMiniCommits(string memory c, address reg) internal view {
        if (!_locks(c)) {
            console2.log("no lockConfig in this run (FR_NO_INIT or .fr.lock false): the PreRegistry is not checked");
            return;
        }
        if (vm.envOr("SKIP_COMMIT_CHECK", false)) {
            console2.log("SKIP_COMMIT_CHECK=true: the PreRegistry is NOT checked (rehearsals only)");
            return;
        }
        PreRegCheck.requireAll(PreRegistry(reg), _miniNeeds(c));
        console2.log("PreRegistry", reg, "holds PREREG, CONFIG x2 and FR-LAB's STATE");
    }

    /// @dev PHASE=check: the same list, reported without refusing (the registry exists only after PHASE=lasna).
    function _reportMiniCommits(string memory c) internal view {
        if (!_locks(c)) return;
        address reg = vm.envOr("REGISTRY", address(0));
        if (reg == address(0) && vm.exists(_outPath(PROFILE, "lasna"))) reg = _loadLasna(PROFILE).registry;
        if (reg == address(0) || reg.code.length == 0) {
            console2.log("PreRegistry: none on this chain yet (PHASE=lasna deploys it; then Commit.s.sol GROUP=o3)");
            return;
        }
        string memory m = PreRegCheck.missing(PreRegistry(reg), _miniNeeds(c));
        if (bytes(m).length == 0) console2.log("PreRegistry", reg, "holds PREREG, CONFIG x2 and FR-LAB's STATE");
        else console2.log(string.concat("PreRegistry lacks (wire-lasna will refuse until committed): ", m));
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
            _reportMiniCommits(c);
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
            _checkMiniCommits(c, vm.envOr("REGISTRY", l.registry));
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
