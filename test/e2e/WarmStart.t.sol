// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";

import { FRConfig } from "../../script/lib/FRConfig.sol";
import { LabStack } from "./helpers/LabStack.sol";

/// @notice The warm start installed as the lab installs it (spec-v1.2 5.2, 7.7, 7.9; build plan P5 L2):
/// `setKind(3, true)` → `initState(stateHash, st)` from the hash-checked InitState file (`FRConfig.loadInit`) →
/// `lockConfig`, on FR-LAB, FR-BASE and FR-E.
/// - `test_warmStart_*` read P4's `reports/warmstart/{fr-lab,fr-base,fr-e}.initstate.json` (`make warmstart`). Until
///   those files exist they **skip** (they do not pass vacuously).
/// - `test_initStateFile_*` run now: they write an InitState file from a live instance's `exportState()` with
///   `FRConfig.writeInit` (the format P4 writes) and install it the same way, so the load, hash, kind, init and lock
///   path is tested before P4's files land.
contract WarmStartTest is LabStack {
    bytes32 internal constant STATE_INITIALIZED = keccak256("StateInitialized(bytes32,bytes32,bytes32)");
    bytes32 internal constant CONFIG_LOCKED = keccak256("ConfigLocked(bytes32,bytes32,bytes32)");
    string internal constant TMP = "reports/tmp/e2e-initstate/";

    /// @dev `make warmstart`'s output directory; `WARMSTART_DIR` overrides it (e.g. to rehearse on other files).
    string internal ws;
    bool internal haveFiles;

    function setUp() public {
        ws = vm.envOr("WARMSTART_DIR", string("reports/warmstart/"));
        haveFiles = vm.isFile(string.concat(ws, "fr-lab.initstate.json"))
            && vm.isFile(string.concat(ws, "fr-base.initstate.json"))
            && vm.isFile(string.concat(ws, "fr-e.initstate.json"));
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                      P4's WARM START (skips until present)                                 */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _deployWarm() internal {
        StackConfig memory c = _handConfig(false, 0, false);
        c.armE = true;
        c.kind = T.KIND_TAPE_TEST;
        c.initLab = string.concat(ws, "fr-lab.initstate.json");
        c.initBase = string.concat(ws, "fr-base.initstate.json");
        c.initE = string.concat(ws, "fr-e.initstate.json");
        c.lock = true;
        _deployStack(c);
    }

    /// initState from reports/warmstart/*.json succeeds on all three; StateInitialized and ConfigLocked carry the
    /// files' hashes; the export right after the install equals the file.
    function test_warmStart_installs_hashesEqualTheFiles() public {
        vm.skip(!haveFiles, "reports/warmstart/*.initstate.json absent: run make warmstart (build plan P4)");
        _deployWarm();
        Vm.Log[] memory logs = _recordedLogs();
        _assertInstalled(logs, frLab, string.concat(ws, "fr-lab.initstate.json"));
        _assertInstalled(logs, frBase, string.concat(ws, "fr-base.initstate.json"));
        _assertInstalled(logs, frE, string.concat(ws, "fr-e.initstate.json"));
        (,, I.InitState memory lab) = FRConfig.loadInit(string.concat(ws, "fr-lab.initstate.json"));
        assertTrue(lab.freezeBias, "FR-LAB: head bias frozen after the warm-up");
        assertTrue(lab.hasBoard, "FR-LAB: the july-train coverage board (b-cov)");
        assertEq(frE.tier().tier, FR.TIER_CLOSED, "TRIGGER stays CLOSED whatever the board says");
        assertTrue(frLab.tier().tier <= FR.TIER_CALIBRATED, "an installed tier is at most CALIBRATED");
    }

    /// After the lock, initState reverts (spec-v1.2 7.9).
    function test_warmStart_initStateRevertsAfterTheLock() public {
        vm.skip(!haveFiles, "reports/warmstart/*.initstate.json absent: run make warmstart (build plan P4)");
        _deployWarm();
        (bytes32 h,, I.InitState memory st) = FRConfig.loadInit(string.concat(ws, "fr-lab.initstate.json"));
        vm.expectRevert(I.ConfigIsLocked.selector);
        frLab.initState(h, st);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                 THE INSTALL PATH, FROM A FILE WRITTEN HERE                                 */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// A state exported from a live FR-LAB after 12 ticks, written as an InitState file, installs into a fresh
    /// instance by setKind(3, true) → initState → lockConfig; the events carry the file's hashes; the install is a
    /// fixed point of exportState; initState then reverts.
    function test_initStateFile_roundTrip_kindInitLock() public {
        StackConfig memory c = _handConfig(false, 0, false);
        c.armE = true;
        _deployStack(c);
        _openHand();
        _handTicks(12);

        vm.createDir(TMP, true);
        ForesightReactive[3] memory src = [frLab, frBase, frE];
        uint8[3] memory modes = [FR.MODE_MODEL, FR.MODE_BASELINE, FR.MODE_TRIGGER];
        string[3] memory names = ["fr-lab", "fr-base", "fr-e"];
        for (uint256 k; k < 3; ++k) {
            string memory path = string.concat(TMP, names[k], ".initstate.json");
            bytes32 written = FRConfig.writeInit(path, names[k], modes[k], src[k].exportState());
            (bytes32 h, bytes32 mh, I.InitState memory st) = FRConfig.loadInit(path);
            assertEq(h, written, "the file's stateHash");
            assertEq(h, keccak256(abi.encode(st)));
            assertEq(mh, FRConfig.modelHash(st));

            ForesightReactive fr = _freshInstance(modes[k]);
            vm.recordLogs();
            fr.setKind(T.KIND_TAPE_TEST, true);
            fr.initState(h, st);
            fr.lockConfig();
            Vm.Log[] memory logs = vm.getRecordedLogs();
            (bool si, bytes32 sh, bytes32 smh, bytes32 swh) = _stateInitialized(logs, address(fr));
            assertTrue(si, "StateInitialized");
            assertEq(sh, h, "StateInitialized.stateHash = the file's");
            assertEq(smh, mh, "StateInitialized.modelHash = the file's");
            assertEq(swh, keccak256(abi.encode(st.w)), "weightsHash of the installed W");
            (bool cl, bytes32 tierHash,, bytes32 lockedState) = _configLocked(logs, address(fr));
            assertTrue(cl, "ConfigLocked");
            assertEq(lockedState, h, "ConfigLocked.stateHash = the file's");
            assertEq(tierHash, keccak256(abi.encode(ForesightDefaults.tiers())));
            assertEq(fr.core().kind, T.KIND_TAPE_TEST);
            assertEq(keccak256(abi.encode(fr.exportState())), h, "exportState after the install = the file");
            vm.expectRevert(I.ConfigIsLocked.selector);
            fr.initState(h, st);
        }
    }

    /// A file whose bytes do not match its stateHash is refused before anything is sent.
    function test_initStateFile_tamperedFile_isRefused() public {
        I.InitState memory st;
        st.freezeBias = true;
        vm.createDir(TMP, true);
        string memory path = string.concat(TMP, "tampered.initstate.json");
        FRConfig.writeInit(path, "tampered", FR.MODE_MODEL, st);
        string memory j = vm.readFile(path);
        // Same file with another stateHash.
        vm.writeJson(string.concat('"', vm.toString(bytes32(uint256(1))), '"'), path, ".stateHash");
        assertTrue(keccak256(bytes(vm.readFile(path))) != keccak256(bytes(j)));
        vm.expectRevert(bytes(string.concat("InitState hash mismatch: ", path)));
        this.load(path);
    }

    function load(string memory path) external view returns (bytes32 h) {
        (h,,) = FRConfig.loadInit(path);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 HELPERS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev A new FR with the lab's parameters and the hand tape's three slots (initState checks the Hedge book of
    /// every active slot).
    function _freshInstance(uint8 mode) internal returns (ForesightReactive fr) {
        fr = new ForesightReactive(FRConfig.deployment(FRConfig.PARAMS, mode, T.KIND_TAPE));
        bytes32[3] memory ids = _handIds();
        for (uint8 i; i < 3; ++i) {
            fr.setSlot(
                i,
                I.SlotConfig(
                    uint64(BASE_SEPOLIA), address(driver), ids[i], keccak256(abi.encode("fresh", i)), address(0), false
                )
            );
        }
        fr.setFlags(FR.F_SPLIT | FR.F_SYNTH_INDEX);
    }

    function _assertInstalled(Vm.Log[] memory logs, ForesightReactive fr, string memory path) internal view {
        (bytes32 h, bytes32 mh,) = FRConfig.loadInit(path);
        (bool si, bytes32 sh, bytes32 smh,) = _stateInitialized(logs, address(fr));
        assertTrue(si, string.concat("StateInitialized: ", path));
        assertEq(sh, h, "StateInitialized.stateHash = the file's");
        assertEq(smh, mh, "StateInitialized.modelHash = the file's");
        (bool cl, bytes32 tierHash,, bytes32 lockedState) = _configLocked(logs, address(fr));
        assertTrue(cl, "ConfigLocked");
        assertEq(lockedState, h, "ConfigLocked.stateHash = the file's");
        assertEq(tierHash, keccak256(abi.encode(ForesightDefaults.tiers())), "the same TierParams everywhere");
        assertTrue(fr.configLocked());
        assertEq(fr.core().kind, T.KIND_TAPE_TEST);
        (,, I.InitState memory st) = FRConfig.loadInit(path);
        // exportState always carries the board, so the fixed point holds for a file that carries one.
        if (st.hasBoard) {
            assertEq(keccak256(abi.encode(fr.exportState())), h, "exportState right after the install = the file");
        }
    }

    function _stateInitialized(Vm.Log[] memory logs, address fr)
        internal
        pure
        returns (bool found, bytes32 h, bytes32 mh, bytes32 wh)
    {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == fr && logs[i].topics.length == 1 && logs[i].topics[0] == STATE_INITIALIZED) {
                (h, mh, wh) = abi.decode(logs[i].data, (bytes32, bytes32, bytes32));
                found = true;
            }
        }
    }

    function _configLocked(Vm.Log[] memory logs, address fr)
        internal
        pure
        returns (bool found, bytes32 tierHash, bytes32 modelHash, bytes32 stateHash)
    {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == fr && logs[i].topics.length == 1 && logs[i].topics[0] == CONFIG_LOCKED) {
                (tierHash, modelHash, stateHash) = abi.decode(logs[i].data, (bytes32, bytes32, bytes32));
                found = true;
            }
        }
    }
}
