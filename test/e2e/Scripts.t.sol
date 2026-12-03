// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { ReactiveTest } from "reactive-test-lib/ReactiveTest.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { Mirror } from "../../src/reactive/lib/Mirror.sol";
import { PreRegistry } from "../../src/lab/PreRegistry.sol";

import { FRConfig } from "../../script/lib/FRConfig.sol";
import { Commit } from "../../script/Commit.s.sol";
import { MiniBase } from "../../script/Mini.s.sol";

/// @dev Exposes the Mini's preflight (script/Mini.s.sol) for a given profile string.
contract MiniPreflightHarness is MiniBase {
    using stdJson for string;

    function preflight(string memory c) external view {
        _preflight(c, c.readUint(".arms"));
    }

    function tapeId(string memory c) external view returns (bytes32) {
        return _tapeId(c);
    }
}

/// @notice The v1.2 scripts' logic in process (build plan P5 L3); the scripts themselves are rehearsed on anvil forks.
/// Pinned:
/// - Commit.s.sol's CONFIG hashes, computed from deploy/fr-params.json, equal a real `lockConfig`'s `ConfigLocked`;
/// - Commit.s.sol reads every kind and hash from its source files, reverts listing every missing file before sending
///   anything, commits through a PreRegistry, and a re-run commits nothing;
/// - FR-MAIN's InitState (`FRConfig.mainInit`, DeployMainnet PHASE=mirrors) keeps FR-LAB's modelHash with no board,
///   and DeployMainnet's order (paused while configured, then resume → setKind(MAIN_FORWARD, true) → initState →
///   lockConfig) installs the b0 mirrors;
/// - the Mini profile is v1.2's (arms A and B, kind DEMO, watchMarkets: [], FR-LAB 30 and RRs 2 lREACT), and its
///   preflight fails with a clear message when FR-LAB's InitState file is absent.
contract ScriptsTest is ReactiveTest {
    using stdJson for string;

    uint256 internal constant LASNA = 5_318_007;
    bytes32 internal constant STATE_INITIALIZED = keccak256("StateInitialized(bytes32,bytes32,bytes32)");
    bytes32 internal constant CONFIG_LOCKED = keccak256("ConfigLocked(bytes32,bytes32,bytes32)");
    string internal constant DIR = "reports/tmp/e2e-scripts/";

    function setUp() public {
        _reactiveSetUp(LASNA);
        vm.createDir(DIR, true);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                               COMMIT.S.SOL                                                 */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// CONFIG as Commit.s.sol computes it from deploy/fr-params.json = what `lockConfig` emits (spec-v1.2 7.7: the
    /// model hash encodes ModelParams rebuilt from storage, with EnsParams).
    function test_configHashes_equalConfigLocked() public {
        ForesightReactive fr = new ForesightReactive(FRConfig.deployment(FRConfig.PARAMS, FR.MODE_MODEL, T.KIND_TAPE));
        vm.recordLogs();
        fr.lockConfig();
        (bytes32 th, bytes32 mh,) = _configLocked(vm.getRecordedLogs(), address(fr));
        assertEq(th, FRConfig.tierParamsHash(FRConfig.PARAMS), "tierParamsHash");
        assertEq(mh, FRConfig.modelParamsHash(FRConfig.PARAMS), "modelParamsHash");
    }

    /// Every source kind, then a broadcast through a PreRegistry and an idempotent re-run.
    function test_commit_readsEverySource_commits_andSkipsOnRerun() public {
        (string memory planPath, bytes32 prereg, bytes32 lab, bytes32 labModel, bytes32 tape, bytes32 fileHash) =
            _writePlan(false);
        Commit commit = new Commit();
        Commit.Item[] memory it = commit.plan(vm.readFile(planPath), "t");
        assertEq(it.length, 7);
        bytes32[7] memory kinds = [bytes32("PREREG"), "CONFIG", "CONFIG", "MODEL", "STATE", "TAPE", "ADDRESSES"];
        bytes32[7] memory hashes = [
            prereg,
            FRConfig.tierParamsHash(FRConfig.PARAMS),
            FRConfig.modelParamsHash(FRConfig.PARAMS),
            labModel,
            lab,
            tape,
            fileHash
        ];
        for (uint256 i; i < 7; ++i) {
            assertEq(it[i].kind, kinds[i], "kind");
            assertEq(it[i].hash, hashes[i], "hash");
        }
        assertEq(commit.kindString(it[0].kind), "PREREG");

        vm.chainId(LASNA);
        PreRegistry reg = new PreRegistry(DEFAULT_SENDER); // the broadcaster of vm.startBroadcast() in a test
        vm.setEnv("COMMITS_CFG", planPath);
        vm.setEnv("GROUP", "t");
        vm.setEnv("REGISTRY", vm.toString(address(reg)));
        commit.run();
        assertEq(reg.count(), 7, "seven commitments");
        for (uint256 i; i < 7; ++i) {
            PreRegistry.Entry memory e = reg.entry(i);
            assertEq(e.kind, kinds[i]);
            assertEq(e.hash, hashes[i]);
        }
        commit.run();
        assertEq(reg.count(), 7, "a re-run commits nothing");
    }

    /// A missing source reverts with the list of every missing file, before anything is sent.
    function test_commit_missingSourcesRevertWithTheList() public {
        (string memory planPath,,,,,) = _writePlan(true);
        Commit commit = new Commit();
        string memory p = vm.readFile(planPath);
        vm.expectRevert(
            bytes(string.concat("missing sources (nothing sent): ", DIR, "missing-1.json ", DIR, "missing-2.json"))
        );
        commit.plan(p, "t");
    }

    function test_parseHex32_sha256sumLine_bareAnd0x() public {
        Commit commit = new Commit();
        bytes32 h = sha256("foresight");
        string memory hex64 = _hex64(h);
        assertEq(commit.parseHex32(string.concat(hex64, "  docs/PREREG.v1.2.md\n")), h);
        assertEq(commit.parseHex32(string.concat("0x", hex64)), h);
        assertEq(commit.parseHex32(string.concat("\n", hex64, "\n")), h);
        vm.expectRevert(bytes("not a 32-byte hex digest"));
        commit.parseHex32("abc");
        vm.expectRevert(bytes("digest longer than 32 bytes"));
        commit.parseHex32(string.concat(hex64, "ab"));
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                       DEPLOYMAINNET: FR-MAIN'S INIT                                         */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// FR-MAIN = FR-LAB's committed model + the mirrors at b0, no board, installed in DeployMainnet's order.
    function test_mainInit_keepsTheModel_installsTheB0Mirrors_freshBoard() public {
        (, bytes32 labModel, I.InitState memory lab) = FRConfig.loadInit(_labInit("main"));
        uint128[3] memory tsa = [uint128(36_572e18), 4_649e18, 7_786e18];
        uint128[3] memory tba = [uint128(30_442e18), 3_833e18, 6_472e18];
        uint32 ua = uint32(Mirror.aaveU(12_960_769e19, 18_881_113e19, 1500));
        I.InitState memory st = FRConfig.mainInit(lab, tsa, tba, ua);
        assertEq(FRConfig.modelHash(st), labModel, "the committed model (D30)");
        assertFalse(st.hasBoard, "a fresh MAIN_FORWARD board");
        assertEq(st.tsa[3], 0);
        assertEq(st.tba[3], 0);
        assertEq(st.aaveUQ24, ua);

        // DeployMainnet PHASE=reactive: paused at once, then configured (each subscription recorded, none sent).
        ForesightReactive fr =
            new ForesightReactive(FRConfig.deployment(FRConfig.PARAMS, FR.MODE_MODEL, T.KIND_MAIN_FORWARD));
        fr.pause();
        bytes32[3] memory ids = [keccak256("M1"), keccak256("M2"), keccak256("L")];
        for (uint8 i; i < 3; ++i) {
            fr.setSlot(i, I.SlotConfig(1, address(0xB0B0), ids[i], ids[i], address(0), true));
        }
        fr.setClock(FR.CLOCK_CRON, 0, address(0), FR.CRON100);
        fr.setStore(8453, address(0x5707E), 600_000, 40, 900);
        fr.setAave(1, address(0xAA), address(0xEE), 1500);
        fr.setFlags(FR.F_SPLIT);
        assertTrue(fr.core().flags & FR.F_PAUSED != 0, "paused until init");

        // PHASE=init: resume → setKind(MAIN_FORWARD, true) → initState → lockConfig.
        bytes32 h = keccak256(abi.encode(st));
        vm.recordLogs();
        fr.resume();
        fr.setKind(T.KIND_MAIN_FORWARD, true);
        fr.initState(h, st);
        fr.lockConfig();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        (bytes32 sh, bytes32 smh) = _stateInitialized(logs, address(fr));
        (,, bytes32 lh) = _configLocked(logs, address(fr));
        assertEq(sh, h);
        assertEq(smh, labModel, "StateInitialized.modelHash = FR-LAB's");
        assertEq(lh, h, "ConfigLocked.stateHash");
        assertEq(fr.core().kind, T.KIND_MAIN_FORWARD);
        assertTrue(fr.core().flags & FR.F_PAUSED == 0, "resumed");
        for (uint8 i; i < 3; ++i) {
            I.SlotView memory v = fr.slotState(i);
            assertEq(v.tsa, tsa[i], "tsa at b0");
            assertEq(v.tba, tba[i], "tba at b0");
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  MINI                                                      */
    /* ---------------------------------------------------------------------------------------------------------- */

    function test_miniProfile_isV12() public view {
        string memory c = vm.readFile("deploy/mini.json");
        assertEq(c.readUint(".arms"), 5, "arms A and B");
        assertEq(c.readUint(".fr.kind"), T.KIND_DEMO, "kind DEMO");
        assertFalse(c.readBool(".reactive.watchClones"), "watchMarkets: [] (D34)");
        assertEq(c.readUint(".funding.frWei"), 30 ether, "FR-LAB 30 lREACT");
        assertEq(c.readUint(".funding.rrWei"), 2 ether, "RRs 2 lREACT each");
        assertEq(c.readString(".fr.initState.frLab"), "reports/mini-state/initstate.json");
        assertEq(c.readUint(".tape.window.fromTick"), 250);
        assertEq(c.readUint(".tape.window.toTick"), 370);
        assertTrue(c.readBool(".fr.lock"));
    }

    /// The preflight every Mini phase runs before its broadcast: a clear revert when FR-LAB's InitState file or the
    /// window's tape summary (FR-LAB's clock id) is absent; a pass, with the window's tape id, when both exist.
    function test_miniPreflight_missingFilesAreClearReverts_presentPasses() public {
        MiniPreflightHarness h = new MiniPreflightHarness();
        string memory cfg = string.concat(DIR, "mini.json");
        vm.copyFile("deploy/mini.json", cfg);
        assertEq(vm.readFile(cfg).readString(".tape.tapeIdFrom"), "reports/mini/tape.json");
        string memory missing = string.concat(DIR, "absent.initstate.json");
        vm.writeJson(string.concat('"', missing, '"'), cfg, ".fr.initState.frLab");
        vm.expectRevert(
            bytes(
                string.concat(
                    "InitState file not found: ",
                    missing,
                    " (make mini-state writes it; or set FR_INIT_LAB, or FR_NO_INIT=true for a rehearsal)"
                )
            )
        );
        h.preflight(vm.readFile(cfg));

        vm.writeJson(string.concat('"', _labInit("mini"), '"'), cfg, ".fr.initState.frLab");
        string memory tape = string.concat(DIR, "mini-tape.json");
        vm.writeJson(string.concat('"', tape, '"'), cfg, ".tape.tapeIdFrom");
        if (vm.exists(tape)) vm.removeFile(tape);
        vm.expectRevert(
            bytes(string.concat("tape summary not found: ", tape, " (make mini writes it; or set FR_TAPE_ID)"))
        );
        h.preflight(vm.readFile(cfg));

        bytes32 windowId = keccak256("kelpdao-mini");
        vm.writeFile(tape, string.concat('{"tapeId":"', vm.toString(windowId), '"}'));
        h.preflight(vm.readFile(cfg));
        assertEq(h.tapeId(vm.readFile(cfg)), windowId, "FR-LAB's clock = the window's tape");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 HELPERS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev An FR-LAB-like InitState file (`tag` keeps each test's own): exported from a throwaway MODEL instance with three slots (the Hedge books of
    /// active slots must be initialised), freezeBias set.
    function _labInit(string memory tag) internal returns (string memory path) {
        ForesightReactive fr = new ForesightReactive(FRConfig.deployment(FRConfig.PARAMS, FR.MODE_MODEL, T.KIND_TAPE));
        for (uint8 i; i < 3; ++i) {
            fr.setSlot(
                i,
                I.SlotConfig(84_532, address(0xD1), bytes32(uint256(i + 1)), bytes32(uint256(i + 1)), address(0), false)
            );
        }
        I.InitState memory st = fr.exportState();
        st.freezeBias = true;
        path = string.concat(DIR, tag, ".fr-lab.initstate.json"); // one file per test: tests run in parallel
        FRConfig.writeInit(path, "fr-lab", FR.MODE_MODEL, st);
    }

    /// @dev A plan with one entry per source kind (group "t"), its source files under DIR; with `missing`, two entries
    /// name absent files.
    function _writePlan(bool missing)
        internal
        returns (string memory planPath, bytes32 prereg, bytes32 lab, bytes32 labModel, bytes32 tape, bytes32 fileHash)
    {
        prereg = sha256("PREREG.v1.2.md");
        string memory sha = string.concat(DIR, "prereg.sha256");
        vm.writeFile(sha, string.concat(_hex64(prereg), "  docs/PREREG.v1.2.md\n"));
        string memory labPath = _labInit(missing ? "plan-missing" : "plan");
        (lab, labModel,) = FRConfig.loadInit(labPath);
        tape = keccak256("kelpdao tape");
        string memory tapeJson = string.concat(DIR, "tape.json");
        vm.writeFile(tapeJson, string.concat('{"tapeHash":"', vm.toString(tape), '"}'));
        string memory addr = string.concat(DIR, "addresses.json");
        vm.writeFile(addr, '{"frLab":"0x00000000000000000000000000000000000000a1"}');
        fileHash = keccak256(bytes(vm.readFile(addr)));

        string memory e = string.concat(
            '{"kind":"PREREG","source":"sha256File","path":"',
            sha,
            '","uri":"p"},',
            '{"kind":"CONFIG","source":"tierParams","path":"deploy/fr-params.json","uri":"t"},',
            '{"kind":"CONFIG","source":"modelParams","path":"deploy/fr-params.json","uri":"m"},',
            '{"kind":"MODEL","source":"initState","path":"',
            labPath,
            '","field":"modelHash","uri":"mh"},',
            '{"kind":"STATE","source":"initState","path":"',
            labPath,
            '","field":"stateHash","uri":"sh"},'
        );
        e = string.concat(
            e,
            '{"kind":"TAPE","source":"json","path":"',
            tapeJson,
            '","field":".tapeHash","uri":"tape"},',
            '{"kind":"ADDRESSES","source":"keccakFile","path":"',
            addr,
            '","uri":"a"}'
        );
        if (missing) {
            e = string.concat(
                e,
                ',{"kind":"STATE","source":"initState","path":"',
                DIR,
                'missing-1.json","field":"stateHash","uri":"x"}',
                ',{"kind":"TAPE","source":"json","path":"',
                DIR,
                'missing-2.json","field":".h","uri":"y"}'
            );
        }
        planPath = string.concat(DIR, missing ? "plan-missing.json" : "plan.json");
        vm.writeFile(planPath, string.concat('{"lasnaChainId":5318007,"registryFrom":"none","groups":{"t":[', e, "]}}"));
    }

    function _hex64(bytes32 h) internal pure returns (string memory) {
        bytes memory s = bytes(vm.toString(h)); // "0x" + 64 lowercase hex digits
        bytes memory out = new bytes(64);
        for (uint256 i; i < 64; ++i) {
            out[i] = s[i + 2];
        }
        return string(out);
    }

    function _stateInitialized(Vm.Log[] memory logs, address fr) internal pure returns (bytes32 h, bytes32 mh) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == fr && logs[i].topics.length == 1 && logs[i].topics[0] == STATE_INITIALIZED) {
                (h, mh,) = abi.decode(logs[i].data, (bytes32, bytes32, bytes32));
            }
        }
    }

    function _configLocked(Vm.Log[] memory logs, address fr)
        internal
        pure
        returns (bytes32 th, bytes32 mh, bytes32 sh)
    {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == fr && logs[i].topics.length == 1 && logs[i].topics[0] == CONFIG_LOCKED) {
                (th, mh, sh) = abi.decode(logs[i].data, (bytes32, bytes32, bytes32));
            }
        }
    }
}
