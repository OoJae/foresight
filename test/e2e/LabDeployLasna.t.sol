// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { ReactiveTest } from "reactive-test-lib/ReactiveTest.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";

import { FRConfig } from "../../script/lib/FRConfig.sol";
import { LabDeploy } from "../../script/lib/LabDeploy.sol";

/// @notice The Lasna phases of the lab scripts (DeployLasna, then Wire PHASE=lasna: `LabDeploy._deployLasna` and
/// `_wireLasna`), run in process on reactive-test-lib's Omni system contract, under a broadcast as `forge script`
/// runs them (build plan P5 L1, L2). The Base side is a set of placeholder addresses: the Lasna phases only store them.
/// Pinned:
/// - slot 1 = E deploys FR-E (TRIGGER) owning RR-E; RR-AC runs vault A alone and goes to the RevivableLock;
/// - every FR is constructed with deploy/fr-params.json and ends `setKind(3, true)` → `initState` (from the profile's
///   files, hash-checked) → `lockConfig`, with equal tierParamsHash; split mode subscribes the v1.2 TickContinue;
/// - slot 1 = C2 (deploy/lab.json as committed) wires vault 1 under RR-AC and deploys no FR-E;
/// - the Mini (deploy/mini.json: arms A and B, `watchClones: false`, spec-v1.2 D34): after `_wireLasna`, RR-A and RR-B
///   hold their vault with no watched market and no Morpho subscription on chain (the team's shipped
///   `watchMarkets: []`), while the lab (deploy/lab.json, D26) watches each arm's three clone markets.
contract LabDeployLasnaTest is ReactiveTest, LabDeploy {
    using stdJson for string;

    uint256 internal constant LASNA = 5_318_007;
    bytes32 internal constant STATE_INITIALIZED = keccak256("StateInitialized(bytes32,bytes32,bytes32)");
    bytes32 internal constant CONFIG_LOCKED = keccak256("ConfigLocked(bytes32,bytes32,bytes32)");
    string internal constant DIR = "reports/tmp/e2e-labdeploy/";

    address internal operator = makeAddr("operator");

    function setUp() public {
        _reactiveSetUp(LASNA);
        vm.chainId(LASNA);
        vm.deal(operator, 1_000 ether);
    }

    /// Slot 1 = E, with InitState files: the whole Lasna side as the scripts deploy it.
    function test_lasna_slot1E_kindInitLock() public {
        vm.createDir(DIR, true);
        string memory path = string.concat(DIR, "lab-e.json");
        vm.copyFile("deploy/lab.json", path);
        vm.writeJson('"E"', path, ".slot1");
        _writeInits(path);
        string memory c = vm.readFile(path);
        assertTrue(_slot1E(c));
        BaseOut memory b = _fakeBase(true);

        vm.recordLogs();
        vm.startBroadcast(operator);
        LasnaOut memory l = _deployLasna(c, 15);
        l.lock = _wireLasna(c, b, l, 15);
        vm.stopBroadcast();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertTrue(l.frE != address(0) && l.rrE != address(0), "FR-E and RR-E deployed");
        assertEq(ForesightReactive(payable(l.frE)).core().mode, FR.MODE_TRIGGER);
        assertEq(ReallocationReactive(payable(l.rrE)).owner(), l.frE, "RR-E owned by FR-E");
        assertEq(ReallocationReactive(payable(l.rrE)).allocatorOf(84_532), b.allocE, "RR-E -> allocator E");
        assertEq(ReallocationReactive(payable(l.rrAC)).owner(), l.lock, "RR-AC owned by the RevivableLock");
        (, ReallocationReactive.VaultState memory sv,) =
            ReallocationReactive(payable(l.rrAC)).vaultInfo(84_532, b.vaults[1]);
        assertEq(sv.sentAt, 0);
        assertEq(ReallocationReactive(payable(l.rrB)).owner(), l.frLab);
        assertEq(ReallocationReactive(payable(l.rrD)).owner(), l.frBase);

        address[3] memory frs = [l.frLab, l.frBase, l.frE];
        string[3] memory keys = [".fr.initState.frLab", ".fr.initState.frBase", ".fr.initState.frE"];
        bytes32 tierHash = keccak256(abi.encode(ForesightDefaults.tiers()));
        for (uint256 k; k < 3; ++k) {
            ForesightReactive fr = ForesightReactive(payable(frs[k]));
            (bytes32 h, bytes32 mh,) = FRConfig.loadInit(c.readString(keys[k]));
            (bytes32 sh, bytes32 smh) = _stateInitialized(logs, frs[k]);
            assertEq(sh, h, "StateInitialized.stateHash = the file's");
            assertEq(smh, mh, "StateInitialized.modelHash = the file's");
            (bytes32 th, bytes32 lh) = _configLocked(logs, frs[k]);
            assertEq(th, tierHash, "the same TierParams on every FR");
            assertEq(lh, h, "ConfigLocked.stateHash = the file's");
            assertTrue(fr.configLocked(), "locked");
            assertEq(fr.core().kind, T.KIND_TAPE_TEST, "kind 3");
            assertTrue(fr.core().flags & FR.F_SPLIT != 0, "split");
            assertTrue(_subscribedToTickContinue(fr), "TickContinue v1.2 subscribed");
            assertEq(fr.owner(), operator);
            // lockConfig came last: the kind was set, then the state, then the lock (the order of the logs).
            assertLt(_indexOf(logs, frs[k], keccak256("KindSet(uint8)")), _indexOf(logs, frs[k], STATE_INITIALIZED));
            assertLt(_indexOf(logs, frs[k], STATE_INITIALIZED), _indexOf(logs, frs[k], CONFIG_LOCKED));
        }
    }

    /// deploy/lab.json's slot 1 = C2, with no InitState files named and no lock: no FR-E, RR-AC holds vaults A and
    /// C2, every FR gets kind 3 and is left unlocked.
    function test_lasna_slot1C2_noInit_kindOnly() public {
        vm.createDir(DIR, true);
        string memory path = string.concat(DIR, "lab-c2.json");
        vm.copyFile("deploy/lab.json", path);
        vm.writeJson("{}", path, ".fr.initState");
        vm.writeJson("false", path, ".fr.lock");
        string memory c = vm.readFile(path);
        assertFalse(_slot1E(c));
        BaseOut memory b = _fakeBase(false);
        vm.startBroadcast(operator);
        LasnaOut memory l = _deployLasna(c, 15);
        l.lock = _wireLasna(c, b, l, 15);
        vm.stopBroadcast();

        assertEq(l.frE, address(0), "no FR-E");
        assertEq(l.rrE, address(0));
        (ReallocationReactive.VaultParams memory p,,) =
            ReallocationReactive(payable(l.rrAC)).vaultInfo(84_532, b.vaults[1]);
        assertEq(p.minGapBlocks, 665, "vault C2 under RR-AC");
        address[2] memory frs = [l.frLab, l.frBase];
        for (uint256 k; k < 2; ++k) {
            ForesightReactive fr = ForesightReactive(payable(frs[k]));
            assertEq(fr.core().kind, T.KIND_TAPE_TEST);
            assertFalse(fr.configLocked(), "no lock without the state");
        }
    }

    /// deploy/mini.json (arms A and B, watchClones false): on chain, after `_wireLasna`, RR-A (RR-AC, handed to the
    /// lock) and RR-B (owned by FR-LAB) each run their one vault with no watched market and no subscription to Morpho
    /// (spec-v1.2 D34, the team's shipped `watchMarkets: []`); FR-LAB ends kind DEMO, initialised and locked.
    function test_lasna_mini_rrAandRrBWatchNoMarkets() public {
        vm.createDir(DIR, true);
        string memory path = string.concat(DIR, "mini.json");
        vm.copyFile("deploy/mini.json", path);
        _writeInits(path, "mini-", 1); // FR-LAB's InitState only (a stand-in for make mini-state's file)
        string memory tape = string.concat(DIR, "mini-tape.json");
        vm.writeFile(tape, string.concat('{"tapeId":"', vm.toString(keccak256("kelpdao-mini")), '"}'));
        vm.writeJson(string.concat('"', tape, '"'), path, ".tape.tapeIdFrom");
        string memory c = vm.readFile(path);
        assertFalse(c.readBool(".reactive.watchClones"), "deploy/mini.json: watchMarkets: [] (D34)");
        BaseOut memory b = _fakeBase(false);

        vm.recordLogs();
        vm.startBroadcast(operator);
        LasnaOut memory l = _deployLasna(c, 5);
        l.lock = _wireLasna(c, b, l, 5);
        vm.stopBroadcast();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(l.rrD, address(0), "no arm D in the Mini");
        assertEq(l.frBase, address(0), "no FR-BASE in the Mini");
        assertEq(l.frE, address(0), "no FR-E in the Mini");
        assertEq(ReallocationReactive(payable(l.rrAC)).owner(), l.lock, "RR-A owned by the RevivableLock");
        assertEq(ReallocationReactive(payable(l.rrB)).owner(), l.frLab, "RR-B owned by FR-LAB");
        address[2] memory rrs = [l.rrAC, l.rrB];
        address[2] memory vs = [b.vaults[ARM_A], b.vaults[ARM_B]];
        for (uint256 k; k < 2; ++k) {
            ReallocationReactive rr = ReallocationReactive(payable(rrs[k]));
            assertEq(rr.vaultCount(), 1, "one vault per RR");
            (ReallocationReactive.VaultParams memory p,, bytes32[] memory watches) = rr.vaultInfo(84_532, vs[k]);
            assertEq(p.minGapBlocks, 665, "the vault is registered");
            assertEq(watches.length, 0, "watchMarkets: [] (no watched market)");
            ReallocationReactive.Filter[] memory fs = rr.filters();
            for (uint256 i; i < fs.length; ++i) {
                assertTrue(fs[i].contract_ != b.morpho, "no subscription to Morpho");
            }
            assertEq(_count(logs, rrs[k], keccak256("MarketWatched(uint256,address,address,bytes32)")), 0);
        }
        ForesightReactive fr = ForesightReactive(payable(l.frLab));
        assertEq(fr.core().kind, T.KIND_DEMO, "FR-LAB kind DEMO");
        assertTrue(fr.configLocked(), "FR-LAB locked");
        (bytes32 h,,) = FRConfig.loadInit(c.readString(".fr.initState.frLab"));
        (bytes32 sh,) = _stateInitialized(logs, l.frLab);
        assertEq(sh, h, "FR-LAB installed the profile's InitState");
    }

    /// The same check on deploy/lab.json (D26: every claim venue watches its triplet's clone markets), so the Mini's
    /// zero is the profile's doing: RR-B watches vault B's three clone markets.
    function test_lasna_lab_rrBWatchesItsThreeCloneMarkets() public {
        vm.createDir(DIR, true);
        string memory path = string.concat(DIR, "lab-watch.json");
        vm.copyFile("deploy/lab.json", path);
        vm.writeJson("{}", path, ".fr.initState");
        vm.writeJson("false", path, ".fr.lock");
        string memory c = vm.readFile(path);
        assertTrue(c.readBool(".reactive.watchClones"));
        BaseOut memory b = _fakeBase(false);
        vm.startBroadcast(operator);
        LasnaOut memory l = _deployLasna(c, 15);
        l.lock = _wireLasna(c, b, l, 15);
        vm.stopBroadcast();
        (,, bytes32[] memory watches) = ReallocationReactive(payable(l.rrB)).vaultInfo(84_532, b.vaults[ARM_B]);
        assertEq(watches.length, 3, "RR-B watches vault B's M1, M2 and L clones");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 HELPERS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev InitState files for the three instances, exported from throwaway FRs with the profile's slots (the Hedge
    /// books of active slots must be initialised), and pointed at by the profile's `.fr.initState`.
    function _writeInits(string memory path) internal {
        _writeInits(path, "", 3);
    }

    /// @dev The first `n` of FR-LAB, FR-BASE, FR-E; `tag` keeps each test's files apart (tests run in parallel).
    function _writeInits(string memory path, string memory tag, uint256 n) internal {
        bytes32[] memory ids = vm.readFile(path).readBytes32Array(".tape.marketIds");
        uint8[3] memory modes = [FR.MODE_MODEL, FR.MODE_BASELINE, FR.MODE_TRIGGER];
        string[3] memory names = ["frLab", "frBase", "frE"];
        for (uint256 k; k < n; ++k) {
            _writeInit(path, string.concat(DIR, tag, names[k], ".initstate.json"), names[k], modes[k], ids);
        }
    }

    /// @dev One InitState file `f` for instance `name`, pointed at by the profile's `.fr.initState.<name>`.
    function _writeInit(string memory path, string memory f, string memory name, uint8 mode, bytes32[] memory ids)
        internal
    {
        ForesightReactive fr = new ForesightReactive(FRConfig.deployment(FRConfig.PARAMS, mode, T.KIND_TAPE));
        for (uint8 i; i < 3; ++i) {
            fr.setSlot(i, I.SlotConfig(84_532, address(0xD1), ids[i], bytes32(uint256(i + 1)), address(0), false));
        }
        FRConfig.writeInit(f, name, mode, fr.exportState());
        vm.writeJson(string.concat('"', f, '"'), path, string.concat(".fr.initState.", name));
    }

    function _fakeBase(bool e) internal pure returns (BaseOut memory b) {
        b.driver = address(0xD1);
        b.store = address(0x5707E);
        b.morpho = address(0xB0B0);
        b.allocAC = address(0xAC);
        b.allocB = address(0xB);
        b.allocD = address(0xD);
        if (e) b.allocE = address(0xE);
        for (uint256 a; a < 4; ++a) {
            b.vaults[a] = address(uint160(0x1000 + a));
            b.adapters[a] = address(uint160(0x2000 + a));
        }
        for (uint256 m; m < 12; ++m) {
            b.cloneIds[m] = keccak256(abi.encode("clone", m));
        }
    }

    function _subscribedToTickContinue(ForesightReactive fr) internal view returns (bool) {
        I.Filter[] memory fs = fr.filters();
        for (uint256 i; i < fs.length; ++i) {
            if (fs[i].contract_ == address(fr) && fs[i].topic0 == FR.TICK_CONTINUE_V12) return true;
        }
        return false;
    }

    function _stateInitialized(Vm.Log[] memory logs, address fr) internal pure returns (bytes32 h, bytes32 mh) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == fr && logs[i].topics.length == 1 && logs[i].topics[0] == STATE_INITIALIZED) {
                (h, mh,) = abi.decode(logs[i].data, (bytes32, bytes32, bytes32));
            }
        }
    }

    function _configLocked(Vm.Log[] memory logs, address fr) internal pure returns (bytes32 th, bytes32 sh) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == fr && logs[i].topics.length == 1 && logs[i].topics[0] == CONFIG_LOCKED) {
                (th,, sh) = abi.decode(logs[i].data, (bytes32, bytes32, bytes32));
            }
        }
    }

    function _count(Vm.Log[] memory logs, address emitter, bytes32 topic0) internal pure returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == emitter && logs[i].topics.length > 0 && logs[i].topics[0] == topic0) ++n;
        }
    }

    function _indexOf(Vm.Log[] memory logs, address emitter, bytes32 topic0) internal pure returns (uint256) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == emitter && logs[i].topics.length > 0 && logs[i].topics[0] == topic0) return i;
        }
        return type(uint256).max;
    }
}
