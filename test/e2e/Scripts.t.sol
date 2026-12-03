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
import { PreRegCheck } from "../../script/lib/PreRegCheck.sol";
import { Commit } from "../../script/Commit.s.sol";
import { MiniBase } from "../../script/Mini.s.sol";
import { MainnetBase } from "../../script/DeployMainnet.s.sol";

/// @dev Exposes the Mini's preflight (script/Mini.s.sol) for a given profile string.
contract MiniPreflightHarness is MiniBase {
    using stdJson for string;

    function preflight(string memory c) external view {
        _preflight(c, c.readUint(".arms"));
    }

    function tapeId(string memory c) external view returns (bytes32) {
        return _tapeId(c);
    }

    function checkWindow(string memory c) external view {
        _checkWindow(c);
    }

    function checkCommits(string memory c, address reg) external view {
        _checkMiniCommits(c, reg);
    }

    function needs(string memory c) external view returns (PreRegCheck.Need[] memory) {
        return _miniNeeds(c);
    }
}

/// @notice The v1.2 scripts' logic in process (build plan P5 L3); the scripts themselves are rehearsed on anvil forks.
/// Pinned:
/// - Commit.s.sol's CONFIG hashes, computed from deploy/fr-params.json, equal a real `lockConfig`'s `ConfigLocked`;
/// - Commit.s.sol reads every kind and hash from its source files, reverts listing every missing file before sending
///   anything, commits through a PreRegistry, and a re-run commits nothing;
/// - FR-MAIN's InitState (`FRConfig.mainInit`, DeployMainnet PHASE=mirrors) keeps FR-LAB's modelHash with no board
///   (DeployMainnet's install order, its funding guard and its hash check: `MainnetScriptsTest` below);
/// - the Mini profile is v1.2's (arms A and B, kind DEMO, watchMarkets: [], FR-LAB 30 and RRs 2 lREACT, ticks 250-370
///   from the state at the end of tick 249); its preflight fails with a clear message when FR-LAB's InitState file or
///   the window's summary is absent, and refuses a summary that is not the `--ticks 249-370` window continuing
///   mini-state's; wire-lasna refuses the lock until the PreRegistry holds PREREG, CONFIG x2 and FR-LAB's STATE.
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

    /// FR-MAIN = FR-LAB's committed model + the mirrors at b0, no board (the install itself: MainnetScriptsTest).
    function test_mainInit_keepsTheModel_freshBoard() public {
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
        assertEq(c.readUint(".tape.window.openingRow"), 249, "state at the end of tick 249");
        assertEq(c.readString(".tape.window.prepareTicks"), "249-370", "prepare_tape --ticks 249-370");
        assertEq(c.readString(".tape.window.stateTicks"), "0-249", "make mini-state: --ticks 0-249");
        assertEq(c.readString(".tape.window.continues"), "reports/mini-state/tape.json");
        assertTrue(vm.contains(c.readString("._comment"), "state at the end of tick 249"));
        assertTrue(vm.contains(c.readString(".fr._comment"), "state at the end of tick 249"));
        assertFalse(vm.contains(c, "state at tick 250"));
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
        _writeWindow(tape, windowId, 249, 370, 249, true);
        h.preflight(vm.readFile(cfg));
        assertEq(h.tapeId(vm.readFile(cfg)), windowId, "FR-LAB's clock = the window's tape");
    }

    /// The window's summary must be prepare_tape's `--ticks 249-370 --continues <mini-state's tape.json>`: opening row
    /// 249 (the state at the end of tick 249), last tick 370, and an adjacency record ending on row 249.
    function test_miniWindow_summaryOpensOnRow249_andContinuesMiniState() public {
        MiniPreflightHarness h = new MiniPreflightHarness();
        string memory cfg = string.concat(DIR, "mini-window.json");
        vm.copyFile("deploy/mini.json", cfg);
        string memory tape = string.concat(DIR, "mini-window-tape.json");
        vm.writeJson(string.concat('"', tape, '"'), cfg, ".tape.tapeIdFrom");
        string memory c = vm.readFile(cfg);
        string memory why = string.concat(
            tape,
            " is not the window of deploy/mini.json (prepare_tape --ticks 249-370 --continues <mini-state's tape.json>): "
        );
        if (vm.exists(tape)) vm.removeFile(tape);
        h.checkWindow(c); // no summary yet: _tapeId names the missing file

        _writeWindow(tape, keccak256("w"), 249, 370, 249, true);
        h.checkWindow(c);

        _writeWindow(tape, keccak256("w"), 250, 370, 250, true); // --ticks 250-370 would start from tick 250's state
        vm.expectRevert(bytes(string.concat(why, "ticksFrom")));
        h.checkWindow(c);

        _writeWindow(tape, keccak256("w"), 249, 369, 249, true);
        vm.expectRevert(bytes(string.concat(why, "ticksTo")));
        h.checkWindow(c);

        _writeWindow(tape, keccak256("w"), 249, 370, 249, false); // prepared without --continues
        vm.expectRevert(bytes(string.concat(why, "no adjacency record ending on the opening row")));
        h.checkWindow(c);
    }

    /// wire-lasna's hash check (O3 before O4): the lock is refused until the Mini's PreRegistry holds PREREG, CONFIG =
    /// tierParamsHash and modelParamsHash of deploy/fr-params.json, and STATE = FR-LAB's InitState stateHash; a run
    /// that sends no lock is not checked.
    function test_miniWireLasna_refusesTheLockUntilPreregConfigAndStateAreCommitted() public {
        MiniPreflightHarness h = new MiniPreflightHarness();
        string memory cfg = string.concat(DIR, "mini-commits.json");
        vm.copyFile("deploy/mini.json", cfg);
        string memory init = _labInit("mini-commits");
        vm.writeJson(string.concat('"', init, '"'), cfg, ".fr.initState.frLab");
        string memory c = vm.readFile(cfg);
        (bytes32 sh,,) = FRConfig.loadInit(init);
        PreRegCheck.Need[] memory n = h.needs(c);
        assertEq(n.length, 4);
        assertEq(n[3].hash, sh, "STATE = FR-LAB's InitState");

        PreRegistry r = new PreRegistry(address(this));
        vm.expectRevert(
            bytes(
                string.concat(
                    "PreRegistry lacks (commit them first, Commit.s.sol): PREREG (F2: the frozen PREREG's sha256); ",
                    "CONFIG = tierParamsHash; CONFIG = modelParamsHash; STATE = the InitState's stateHash"
                )
            )
        );
        h.checkCommits(c, address(r));
        r.commit("PREREG", sha256("PREREG.v1.2.md"), "p");
        r.commit("CONFIG", FRConfig.tierParamsHash(FRConfig.PARAMS), "t");
        r.commit("CONFIG", FRConfig.modelParamsHash(FRConfig.PARAMS), "m");
        r.commit("STATE", keccak256("another instance's state"), "x");
        vm.expectRevert(bytes("PreRegistry lacks (commit them first, Commit.s.sol): STATE = the InitState's stateHash"));
        h.checkCommits(c, address(r));
        r.commit("STATE", sh, "mini-state");
        h.checkCommits(c, address(r));

        vm.writeJson("false", cfg, ".fr.lock");
        h.checkCommits(vm.readFile(cfg), address(new PreRegistry(address(this)))); // no lock in this run: no check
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

    /// @dev A prepare_tape summary of a `--ticks from-to` window (the fields the Mini's preflight reads), with or
    /// without the adjacency record that `--continues` adds.
    function _writeWindow(string memory path, bytes32 id, uint256 from, uint256 to, uint256 lastPrev, bool continues)
        internal
    {
        string memory j = string.concat('{"tapeId":"', vm.toString(id), '","ticksFrom":', vm.toString(from));
        j = string.concat(j, ',"ticksTo":', vm.toString(to), ',"openingRow":{"sourceTick":', vm.toString(from), "}");
        j = string.concat(
            j,
            ',"continues":',
            continues ? string.concat('{"lastRow":{"sourceTick":', vm.toString(lastPrev), "}}") : "null",
            "}"
        );
        vm.writeFile(path, j);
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

/// @notice DeployMainnet's own functions, run in process (build plan P5 L3; spec-v1.2 5.6; orchestrator decisions of
/// phase D):
/// - PHASE=init's install (`_installInit`): `setKind(MAIN_FORWARD, true)` → `initState` → `lockConfig` while FR-MAIN is
///   still paused, then `resume` last, so every subscription is sent after the lock and none before;
/// - the funding guard (`_funding`): `FR_MAIN_DAYS` or `FR_MAIN_FUND_WEI`, no default, nothing below
///   (119 x days + 10) REACT, and the runway it buys;
/// - the hash check (`_commitNeeds` + `PreRegCheck`): PREREG, CONFIG x2, MODEL and STATE in the PreRegistry.
/// The script phases themselves are rehearsed on anvil forks (docs/operations.md section 0.6).
contract MainnetScriptsTest is ReactiveTest, MainnetBase {
    using stdJson for string;

    uint256 internal constant LASNA = 5_318_007;
    string internal constant WARM_LAB = "reports/warmstart/fr-lab.initstate.json";
    bytes32 internal constant SUBSCRIBE =
        keccak256("Subscribe(address,uint256,address,uint256,uint256,uint256,uint256)");

    function setUp() public {
        _reactiveSetUp(LASNA);
    }

    /// PHASE=init on FR-MAIN as PHASE=reactive leaves it (paused at once, then configured): with P4's real warm-start
    /// model (reports/warmstart/fr-lab.initstate.json, D44) and b0 mirrors, the kind, the state and the lock land while
    /// it is paused, `resume` comes last, and every subscription is sent after `ConfigLocked`.
    function test_installInit_kindInitLockWhilePaused_resumeLast() public {
        vm.skip(!vm.isFile(WARM_LAB), "reports/warmstart/fr-lab.initstate.json absent: run make warmstart");
        (, bytes32 labModel, I.InitState memory lab) = FRConfig.loadInit(WARM_LAB);
        uint128[3] memory tsa = [uint128(36_572e18), 4_649e18, 7_786e18];
        uint128[3] memory tba = [uint128(30_442e18), 3_833e18, 6_472e18];
        I.InitState memory st =
            FRConfig.mainInit(lab, tsa, tba, uint32(Mirror.aaveU(12_960_769e19, 18_881_113e19, 1500)));
        bytes32 h = keccak256(abi.encode(st));

        // PHASE=reactive: paused at once, then configured (each subscription recorded, none sent).
        vm.recordLogs();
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
        uint256 recorded = fr.filters().length;
        assertGt(recorded, 0, "subscriptions recorded while paused");
        assertEq(_count(vm.getRecordedLogs(), address(fr), SUBSCRIBE), 0, "none sent before PHASE=init");

        // PHASE=init's sends.
        vm.recordLogs();
        _installInit(fr, T.KIND_MAIN_FORWARD, h, st, true, true);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 iKind = _first(logs, address(fr), keccak256("KindSet(uint8)"));
        uint256 iState = _first(logs, address(fr), keccak256("StateInitialized(bytes32,bytes32,bytes32)"));
        uint256 iLock = _first(logs, address(fr), keccak256("ConfigLocked(bytes32,bytes32,bytes32)"));
        uint256 iResume = _first(logs, address(fr), keccak256("PausedSet(bool)"));
        assertLt(iKind, iState, "setKind, then initState");
        assertLt(iState, iLock, "initState, then lockConfig");
        assertLt(iLock, iResume, "lockConfig, then resume, last");
        assertLt(iResume, logs.length);
        assertEq(abi.decode(logs[iResume].data, (bool)), false, "PausedSet(false)");
        uint256 sent;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length < 2 || logs[i].topics[0] != SUBSCRIBE) continue;
            if (address(uint160(uint256(logs[i].topics[1]))) != address(fr)) continue;
            assertGt(i, iLock, "every subscription is sent after the lock");
            ++sent;
        }
        assertEq(sent, recorded, "resume sends every recorded subscription");

        (bytes32 sh, bytes32 smh,) = abi.decode(logs[iState].data, (bytes32, bytes32, bytes32));
        (bytes32 th,, bytes32 lh) = abi.decode(logs[iLock].data, (bytes32, bytes32, bytes32));
        assertEq(sh, h, "StateInitialized.stateHash");
        assertEq(smh, labModel, "StateInitialized.modelHash = FR-LAB's warm start (D30)");
        assertEq(th, FRConfig.tierParamsHash(FRConfig.PARAMS), "ConfigLocked.tierParamsHash");
        assertEq(lh, h, "ConfigLocked.stateHash");
        assertEq(fr.core().kind, T.KIND_MAIN_FORWARD);
        assertTrue(fr.configLocked());
        assertTrue(fr.core().flags & FR.F_PAUSED == 0, "resumed");
        assertEq(fr.tier().tier, FR.TIER_CLOSED, "a fresh MAIN_FORWARD board");
        for (uint8 i; i < 3; ++i) {
            I.SlotView memory v = fr.slotState(i);
            assertEq(v.tsa, tsa[i], "tsa at b0");
            assertEq(v.tba, tba[i], "tba at b0");
        }
    }

    function funding(uint256 fundWei, uint256 days_) external view returns (uint256, uint256, uint256) {
        return _funding(fundWei, days_);
    }

    /// PHASE=reactive's funding: FR_MAIN_DAYS or FR_MAIN_FUND_WEI (no default), never below (119 x days + 10) REACT
    /// (days = 1 with the amount alone), and the runway the amount buys after the 10 REACT reserve.
    function test_funding_daysOrAmount_noDefault_floor119xDaysPlus10() public {
        assertFalse(vm.readFile(CFG).keyExists(".reactive.fundingWei"), "deploy/mainnet.json holds no default amount");
        vm.expectRevert(
            bytes("FR-MAIN funding: set FR_MAIN_DAYS (days of runway) or FR_MAIN_FUND_WEI; there is no default amount")
        );
        this.funding(0, 0);

        (uint256 fund, uint256 floorWei, uint256 hrs) = this.funding(0, 7);
        assertEq(fund, 843 ether, "7 days alone: (119 x 7 + 10) REACT");
        assertEq(floorWei, 843 ether);
        assertEq(hrs, 168, "7 days of runway");

        (fund, floorWei, hrs) = this.funding(1_000 ether, 7);
        assertEq(fund, 1_000 ether);
        assertEq(floorWei, 843 ether);
        assertEq(hrs, 199, "(1000 - 10) / 119 days = 199.7 h");

        (fund, floorWei, hrs) = this.funding(129 ether, 0);
        assertEq(floorWei, 129 ether, "the amount alone: at least one day");
        assertEq(hrs, 24);

        vm.expectRevert(bytes(_below(128 ether, 1, 129 ether)));
        this.funding(128 ether, 0);
        vm.expectRevert(bytes(_below(842 ether, 7, 843 ether)));
        this.funding(842 ether, 7);
    }

    function requireCommits(PreRegistry r, PreRegCheck.Need[] memory needs) external view {
        PreRegCheck.requireAll(r, needs);
    }

    /// PHASE=init's hash check: PREREG (any), CONFIG = tierParamsHash and modelParamsHash of deploy/mainnet.json's
    /// `.fr.params`, MODEL = modelHash and STATE = stateHash; it names whatever is missing.
    function test_commitCheck_preregConfigModelState() public {
        bytes32 h = keccak256("fr-main state");
        bytes32 mh = keccak256("fr-lab model");
        PreRegCheck.Need[] memory needs = _commitNeeds(vm.readFile(CFG), h, mh);
        assertEq(needs.length, 5);
        PreRegistry r = new PreRegistry(address(this));
        vm.expectRevert(
            bytes(
                string.concat(
                    "PreRegistry lacks (commit them first, Commit.s.sol): PREREG (F2: the frozen PREREG's sha256); ",
                    "CONFIG = tierParamsHash; CONFIG = modelParamsHash; STATE = the InitState's stateHash; ",
                    "MODEL = modelHash"
                )
            )
        );
        this.requireCommits(r, needs);
        r.commit("PREREG", sha256("PREREG.v1.2.md"), "p");
        r.commit("CONFIG", FRConfig.tierParamsHash(FRConfig.PARAMS), "t");
        r.commit("CONFIG", FRConfig.modelParamsHash(FRConfig.PARAMS), "m");
        r.commit("MODEL", mh, "mh");
        r.commit("STATE", keccak256("FR-LAB's state"), "another instance");
        vm.expectRevert(bytes("PreRegistry lacks (commit them first, Commit.s.sol): STATE = the InitState's stateHash"));
        this.requireCommits(r, needs);
        r.commit("STATE", h, "fr-main");
        this.requireCommits(r, needs);
    }

    function _below(uint256 fund, uint256 d, uint256 floorWei) internal pure returns (string memory) {
        return string.concat(
            "FR-MAIN funding ",
            vm.toString(fund),
            " wei is below (119 x ",
            vm.toString(d),
            " days + 10) REACT = ",
            vm.toString(floorWei),
            " wei"
        );
    }

    function _first(Vm.Log[] memory logs, address emitter, bytes32 topic0) internal pure returns (uint256) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == emitter && logs[i].topics.length > 0 && logs[i].topics[0] == topic0) return i;
        }
        return type(uint256).max;
    }

    function _count(Vm.Log[] memory logs, address subscriber, bytes32 topic0) internal pure returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length < 2 || logs[i].topics[0] != topic0) continue;
            if (address(uint160(uint256(logs[i].topics[1]))) == subscriber) ++n;
        }
    }
}
