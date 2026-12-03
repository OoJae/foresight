// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";
import { OmniConstants } from "reactive-test-lib/OmniConstants.sol";
import { SubscriptionIndex } from "reactive-test-lib/SubscriptionIndex.sol";
import { SubscriptionStore } from "reactive-test-lib/ReactiveTypes.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";
import { VaultSnapshot } from "@team/interfaces/IReallocationStrategy.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightScore } from "../../src/reactive/lib/ForesightScore.sol";
import { IForecastStore, ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";
import { ExperimentMeter } from "../../src/lab/ExperimentMeter.sol";
import { Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { FRConfig } from "../../script/lib/FRConfig.sol";
import { LabStack } from "../e2e/helpers/LabStack.sol";

/// @notice The tape side shared by `make mini-state`, `make mini` and `make demo` (spec-v1.2 5.5, D21, D34, D35; build
/// plan P4): `LabStack` (real Omni system contract, the team's unmodified RRs, allocators and Equalize, real Morpho Blue
/// and Vault V2; the lab's four arms for mini-state, as `make reproduce` run 1; the Mini's two, `StackConfig.miniArms`,
/// for the window), a tape, and its playback in Foundry.
///
/// The tape is `MINI_TAPE`, a directory written by script/reproduce/prepare_tape.ts with `--ticks A-B` (its
/// reproduce.json names the source tape and the opening row), or, without it, the whole synthetic lab fixture
/// (tape/fixtures/synthetic, 90 ticks; the fixture `make reproduce` replays). The KelpDAO tape (source `kelpdao`) runs
/// only after F1: without reports/prereg/v1.2.sha256 the test refuses it, as the Makefile does. Outputs of any other
/// tape (the fixture, a fixture window) go under reports/tmp/ only, so a fixture run never writes reports/mini-state/,
/// reports/mini/ or reports/demo/.
abstract contract MiniTape is LabStack {
    /* ---- topics (spec-v1.2 7.8: match v1.2 events by topic0) ---- */
    bytes32 internal constant TOPIC_TIER_CHANGED = keccak256("TierChanged(uint8,uint8,uint8,uint64,uint64,int64)");
    bytes32 internal constant TOPIC_STATE_INITIALIZED = keccak256("StateInitialized(bytes32,bytes32,bytes32)");
    bytes32 internal constant TOPIC_CONFIG_LOCKED = keccak256("ConfigLocked(bytes32,bytes32,bytes32)");
    bytes32 internal constant TOPIC_REACT_FAILED = keccak256("ReactFailed(uint8,bytes4)");

    string internal constant FIXTURE_DIR = "tape/fixtures/synthetic";
    string internal constant PREREG_SHA = "reports/prereg/v1.2.sha256";

    /// @dev "" = the whole synthetic fixture.
    string internal tapeDir;
    /// @dev The source tape's name (`kelpdao`, `fixture-synthetic`, ...); `real` = the KelpDAO tape.
    string internal sourceTape;
    bool internal real;
    /// @dev The source tick of the tape's opening row: window tick k is source tick `offset + k`.
    uint256 internal offset;
    /// @dev Ticks after the opening row (the window's last tick, as FR-LAB counts it).
    uint256 internal nTicks;
    OpenParams internal open_;
    uint256 internal items;
    uint256 internal steps;
    uint256 internal ticksPlayed;

    /* ---- FR-LAB, from the captured logs of every reactive cycle ---- */
    uint256 internal labReactFailed;
    /// @dev Every TierChanged of FR-LAB, with the window tick whose hop B emitted it.
    uint256[] internal tcTick;
    uint256[] internal tcFrom;
    uint256[] internal tcTo;
    uint256[] internal tcReason;
    /// @dev StateInitialized and ConfigLocked of FR-LAB at the install (the deployment's logs).
    bytes32[3] internal labInit;
    bytes32[3] internal labLock;
    bool internal seenInit;
    bool internal seenLock;

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 SOURCE                                                     */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _loadSource() internal {
        tapeDir = vm.envOr("MINI_TAPE", string(""));
        if (bytes(tapeDir).length != 0) {
            string memory s = vm.readFile(string.concat(tapeDir, "/reproduce.json"));
            sourceTape = vm.parseJsonString(s, ".sourceTape");
            offset = vm.parseJsonUint(s, ".openingRow.sourceTick");
            open_ = abi.decode(
                vm.parseBytes(vm.trim(vm.readFile(string.concat(tapeDir, "/chunks/open.hex")))), (OpenParams)
            );
            nTicks = vm.parseJsonUint(vm.readFile(string.concat(tapeDir, "/chunks/index.json")), ".ticks");
        } else {
            sourceTape = vm.parseJsonString(vm.readFile(string.concat(FIXTURE_DIR, "/manifest.json")), ".tape");
            Tape memory t = _loadTape();
            open_ = t.open;
            nTicks = t.ticks.length;
        }
        real = keccak256(bytes(sourceTape)) == keccak256("kelpdao");
        // F1 (build plan P4, section 0): no v1.2 run touches the KelpDAO tape before the PREREG is frozen.
        require(
            !real || vm.exists(PREREG_SHA),
            "the KelpDAO windows run only after F1 (reports/prereg/v1.2.sha256 absent; build plan P4)"
        );
    }

    /// @dev Fixture outputs stay under reports/tmp/ (reports/mini-state/, reports/mini/ and reports/demo/ hold the KelpDAO
    /// windows' results only).
    function _guardOut(string memory path) internal view {
        require(real || _startsWith(path, "reports/tmp/"), "a fixture run writes under reports/tmp/ only");
    }

    /// @dev Default output: the KelpDAO path, else reports/tmp/fixture-window/<leaf> (a prepared fixture window) or
    /// reports/tmp/fixture/<leaf> (the whole fixture).
    function _defaultOut(string memory realPath, string memory leaf) internal view returns (string memory) {
        if (real) return realPath;
        return string.concat(bytes(tapeDir).length != 0 ? "reports/tmp/fixture-window/" : "reports/tmp/fixture/", leaf);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 PLAYBACK                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev The depositor schedule sealed before the open (its hash is what PREREG commits), the open, every item of
    /// the tape, and the close; each followed by every reaction and callback it causes.
    function _play() internal {
        (uint64[] memory times, uint128[] memory assets) = _schedule();
        vm.startPrank(operator);
        probe.schedule(times, assets);
        probe.seal();
        vm.stopPrank();

        uint256 bn0 = vm.getBlockNumber();
        _now(open_.fromTime);
        uint256 bn1 = vm.getBlockNumber();
        if (bn1 / 1000 > bn0 / 1000) _onCron(bn1 - bn1 % 1000);
        OpenParams memory op = open_;
        op.flags = F.FLAGS_DEFAULT;
        vm.prank(operator);
        driver.openTape(op);
        _settle();
        _tally("");

        if (bytes(tapeDir).length != 0) {
            uint256 n = vm.parseJsonUint(vm.readFile(string.concat(tapeDir, "/chunks/index.json")), ".chunks");
            for (uint256 i; i < n; ++i) {
                this.playChunk(i);
            }
        } else {
            this.playFixture();
        }
        vm.prank(operator);
        driver.closeTape();
        _settle();
        _tally("");
    }

    function _schedule() internal view returns (uint64[] memory times, uint128[] memory assets) {
        if (bytes(tapeDir).length != 0) {
            (times, assets) = abi.decode(
                vm.parseBytes(vm.trim(vm.readFile(string.concat(tapeDir, "/chunks/probe.hex")))), (uint64[], uint128[])
            );
        } else {
            Tape memory t = _loadTape();
            (times, assets) = (t.probeTimes, t.probeAssets);
        }
    }

    /// @dev One chunk of the tape, in its own call frame (memory is released on return).
    function playChunk(uint256 i) external {
        require(msg.sender == address(this));
        Tape memory t;
        string memory path = string.concat(tapeDir, "/chunks/", _pad4(i), ".hex");
        (t.frames, t.ticks) = abi.decode(vm.parseBytes(vm.trim(vm.readFile(path))), (Frame[], Tick[]));
        _playAll(t);
    }

    function playFixture() external {
        require(msg.sender == address(this));
        _playAll(_loadTape());
    }

    function _playAll(Tape memory t) internal {
        Cursor memory c = Cursor(0, 0);
        while (c.i < t.frames.length || c.k < t.ticks.length) {
            uint256 time = _nextTime(t, c);
            (Frame[] memory fs, Tick[] memory ts) = _group(t, c, time);
            this.stepGroup(fs, ts, time);
        }
    }

    /// @dev One group of items with the same tape time: one TapeDriver call (one Base block), then every reaction and
    /// callback it causes (`LabStack._step`, with hooks around the driver call).
    function stepGroup(Frame[] calldata fs, Tick[] calldata ts, uint256 time) external {
        require(msg.sender == address(this));
        _beforeStep(ts.length != 0);
        uint256 bn0 = vm.getBlockNumber();
        _now(time);
        uint256 bn1 = vm.getBlockNumber();
        if (bn1 / 1000 > bn0 / 1000) _onCron(bn1 - bn1 % 1000);
        vm.prank(operator);
        driver.advance(fs, ts);
        bytes memory ctx = _afterAdvance(fs);
        _reactUntilQuiescent(fees, 16);
        _tally(ctx);
        items += fs.length + ts.length;
        ++steps;
        if (ts.length != 0) {
            ticksPlayed += ts.length;
            _afterTicks(ts);
        }
    }

    /* ---- hooks (the window harness fills them) ---- */

    function _beforeStep(bool hasTick) internal virtual { }

    function _onCron(uint256 blockNumber) internal virtual { }

    function _afterAdvance(Frame[] calldata fs) internal virtual returns (bytes memory) { }

    function _afterTicks(Tick[] calldata ts) internal virtual { }

    function _cycleStart() internal virtual { }

    function _cycleEnd(bytes memory ctx) internal virtual { }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 TALLIES                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev Every captured log of the last reactive cycle, in stream order.
    function _tally(bytes memory ctx) internal {
        _cycleStart();
        uint256 n = _env.capturedLogs.length;
        for (uint256 i; i < n; ++i) {
            Vm.Log storage l = _env.capturedLogs[i];
            if (l.topics.length == 0) continue;
            _onLog(l);
        }
        _cycleEnd(ctx);
    }

    function _onLog(Vm.Log storage l) internal virtual {
        if (l.emitter != address(frLab)) return;
        bytes32 t0 = l.topics[0];
        if (t0 == TOPIC_TIER_CHANGED) {
            (uint8 from, uint8 to, uint8 reason,,,) = abi.decode(l.data, (uint8, uint8, uint8, uint64, uint64, int64));
            // Hop B of tick T emits it inside the step that played tick T: the instance's lastTick is T.
            tcTick.push(frLab.core().lastTick);
            tcFrom.push(from);
            tcTo.push(to);
            tcReason.push(reason);
        } else if (t0 == TOPIC_REACT_FAILED) {
            ++labReactFailed;
        }
    }

    /// @dev FR-LAB's StateInitialized and ConfigLocked from the deployment's captured logs.
    function _readInstall() internal {
        uint256 n = _env.capturedLogs.length;
        for (uint256 i; i < n; ++i) {
            Vm.Log storage l = _env.capturedLogs[i];
            if (l.emitter != address(frLab) || l.topics.length != 1) continue;
            if (l.topics[0] == TOPIC_STATE_INITIALIZED) {
                (labInit[0], labInit[1], labInit[2]) = abi.decode(l.data, (bytes32, bytes32, bytes32));
                seenInit = true;
            } else if (l.topics[0] == TOPIC_CONFIG_LOCKED) {
                (labLock[0], labLock[1], labLock[2]) = abi.decode(l.data, (bytes32, bytes32, bytes32));
                seenLock = true;
            }
        }
    }

    /// @dev The run's integrity: every log, truth and frame time of the tape was replayed; FR-LAB reached the last
    /// tick with no hop pending and no handler failure.
    function _assertReplayed() internal view {
        assertEq(driver.runningHash(), open_.tapeHash, "every log of the tape was replayed");
        bytes32 expected = _expectedSchedule();
        if (expected != bytes32(0)) {
            assertEq(driver.scheduleHash(), expected, "every TapeTick truth and frame time of the tape was replayed");
        }
        assertEq(ticksPlayed, nTicks, "every tick was played");
        assertEq(frLab.core().lastTick, nTicks, "FR-LAB reached the last tick");
        assertEq(frLab.core().pendingB, 0, "no hop pending at the end");
        assertEq(labReactFailed, 0, "no FR-LAB handler failed");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 HELPERS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _tapeDirOrFixture() internal view returns (string memory) {
        return bytes(tapeDir).length == 0 ? FIXTURE_DIR : tapeDir;
    }

    /// @dev The encoder's schedule hash of the replayed tape (encoded.meta.json), or 0 if the meta predates it.
    function _expectedSchedule() internal view returns (bytes32) {
        string memory meta = vm.readFile(string.concat(_tapeDirOrFixture(), "/encoded.meta.json"));
        return vm.keyExistsJson(meta, ".scheduleHash") ? vm.parseJsonBytes32(meta, ".scheduleHash") : bytes32(0);
    }

    function _pad4(uint256 i) internal pure returns (string memory) {
        bytes memory b = bytes(vm.toString(i));
        while (b.length < 4) {
            b = bytes.concat("0", b);
        }
        return string(b);
    }

    function _startsWith(string memory s, string memory p) internal pure returns (bool) {
        bytes memory a = bytes(s);
        bytes memory b = bytes(p);
        if (a.length < b.length) return false;
        for (uint256 i; i < b.length; ++i) {
            if (a[i] != b[i]) return false;
        }
        return true;
    }

    function _dirOf(string memory path) internal pure returns (string memory) {
        bytes memory a = bytes(path);
        uint256 cut;
        for (uint256 i; i < a.length; ++i) {
            if (a[i] == "/") cut = i + 1;
        }
        bytes memory d = new bytes(cut);
        for (uint256 i; i < cut; ++i) {
            d[i] = a[i];
        }
        return string(d);
    }

    function _tierName(uint256 t) internal pure returns (string memory) {
        return t == 0 ? "CLOSED" : t == 1 ? "CALIBRATED" : t == 2 ? "EARNED" : vm.toString(t);
    }
}

/// @notice `make mini-state` (spec-v1.2 5.5; build plan P4): the warm start (reports/warmstart/, `make warmstart`)
/// installed in the lab order setKind(3, true) -> initState -> lockConfig, as `make reproduce` run 1 installs it, then
/// KelpDAO ticks 0-249 (`prepare_tape --ticks 0-249`) under kind 3, and FR-LAB's `exportState()` at the end of tick 249,
/// written as an InitState file (`FRConfig.writeInit`) with the warm start's two normalisations for the mirrors (`tsa`,
/// `tba` and the Aave u are 0: the first tick after `initState` re-reads them from the TapeTick truth, spec-v1.2 7.7).
/// The Mini (O4) and `make mini`/`make demo` install it under kind DEMO. The stack here is the lab's (four arms, the RRs
/// watch their clones), as `make reproduce` run 1: only FR-LAB's exported state carries into the window, which `MiniWindow`
/// replays on the Mini's topology (deploy/mini.json).
///
/// Writes `MINI_OUT` (default reports/mini-state/): initstate.json (with its stateHash and modelHash) and summary.json
/// (the window, the hashes, FR-LAB's tier and tier changes); the Makefile writes the window's tape summary beside them
/// (tape.json, the `--continues` input of the Mini window). On the synthetic fixture (no `MINI_TAPE`, or a fixture
/// window) the files go under reports/tmp/. Assertions are about the run's integrity, never about what FR-LAB learned.
contract MiniStateTest is MiniTape {
    string internal warm;
    string internal outDir;
    bytes32 internal warmState;

    function setUp() public {
        _loadSource();
        warm = vm.envOr("MINI_WARMSTART", string("reports/warmstart/"));
        outDir = vm.envOr("MINI_OUT", _defaultOut("reports/mini-state/", "mini-state/"));
        _guardOut(outDir);
        FRConfig.requireInit(string.concat(warm, "fr-lab.initstate.json"), "make warmstart writes it (build plan P4)");
        FRConfig.requireInit(string.concat(warm, "fr-base.initstate.json"), "make warmstart writes it (build plan P4)");
        (warmState,,) = FRConfig.loadInit(string.concat(warm, "fr-lab.initstate.json"));

        StackConfig memory c;
        c.tapeId = open_.tapeId;
        c.marketIds = open_.marketIds;
        c.startTime = open_.fromTime - 10 minutes;
        c.watchClones = true; // the lab's comparator (spec D26), as make reproduce
        c.kind = T.KIND_TAPE_TEST;
        c.initLab = string.concat(warm, "fr-lab.initstate.json");
        c.initBase = string.concat(warm, "fr-base.initstate.json");
        c.lock = true;
        _deployStack(c);
        _readInstall();
    }

    function test_miniState_exportsFrLabAtTheEndOfTheWindow() public {
        assertTrue(seenInit && seenLock, "FR-LAB installed and locked");
        assertEq(labInit[0], warmState, "StateInitialized.stateHash = the warm start's");
        assertEq(labLock[2], warmState, "ConfigLocked.stateHash = the warm start's");
        assertEq(frLab.core().kind, T.KIND_TAPE_TEST, "kind 3 (TAPE_TEST)");

        _play();
        _assertReplayed();

        I.InitState memory st = frLab.exportState();
        assertEq(keccak256(abi.encode(st.w)), frLab.weightsHash(), "exported W is the instance's");
        st.tsa = [uint128(0), 0, 0, 0];
        st.tba = [uint128(0), 0, 0, 0];
        st.aaveUQ24 = 0;
        vm.createDir(outDir, true);
        string memory path = string.concat(outDir, "initstate.json");
        bytes32 sh = FRConfig.writeInit(path, "fr-lab", FR.MODE_MODEL, st);
        (bytes32 h, bytes32 mh, I.InitState memory back) = FRConfig.loadInit(path);
        assertEq(h, sh, "the file reads back with its stateHash");
        assertEq(h, keccak256(abi.encode(st)));
        assertEq(mh, keccak256(abi.encode(st.w, st.f, st.v, st.theta, st.hedge, st.freezeBias)), "modelHash (D30)");
        assertEq(keccak256(abi.encode(back)), h);
        assertTrue(st.hasBoard, "FR-LAB carries its coverage board");
        _writeSummary(sh, mh);
    }

    function _writeSummary(bytes32 sh, bytes32 mh) internal {
        string memory k = "mini-state";
        vm.serializeString(
            k,
            "note",
            string.concat(
                "make mini-state (spec-v1.2 5.5): the warm start installed under kind 3 (setKind(3, true) -> initState ",
                "-> lockConfig), then ticks ",
                vm.toString(offset),
                "-",
                vm.toString(offset + nTicks),
                " of the source tape replayed in Foundry (REPLAY, not live), then FR-LAB's exportState() at the end of ",
                "the last tick, with tsa, tba and the Aave u set to 0 (spec-v1.2 7.7). stateHash = keccak256(abi.encode",
                "(InitState)); modelHash = keccak256(abi.encode(w, f, v, theta, hedge, freezeBias)). Tiers: 0 CLOSED, ",
                "1 CALIBRATED, 2 EARNED; tier changes are listed at the source tick whose hop B made them."
            )
        );
        vm.serializeString(k, "sourceTape", sourceTape);
        vm.serializeString(k, "tape", open_.label);
        vm.serializeBytes32(k, "tapeId", open_.tapeId);
        vm.serializeBytes32(k, "tapeHash", open_.tapeHash);
        vm.serializeBytes32(k, "tapeScheduleHash", driver.scheduleHash());
        vm.serializeUint(k, "firstSourceTick", offset);
        vm.serializeUint(k, "lastSourceTick", offset + nTicks);
        vm.serializeUint(k, "ticks", nTicks);
        vm.serializeString(k, "warmStart", warm);
        vm.serializeBytes32(k, "warmStartStateHash", warmState);
        vm.serializeBytes32(k, "stateHash", sh);
        vm.serializeBytes32(k, "modelHash", mh);
        vm.serializeBytes32(k, "weightsHash", frLab.weightsHash());
        I.TierView memory tv = frLab.tier();
        vm.serializeUint(k, "tier", tv.tier);
        vm.serializeUint(k, "reason", tv.reason);
        uint256[] memory src = new uint256[](tcTick.length);
        for (uint256 i; i < src.length; ++i) {
            src[i] = offset + tcTick[i];
        }
        vm.serializeUint(k, "tierChangeSourceTick", src);
        vm.serializeUint(k, "tierChangeFrom", tcFrom);
        vm.serializeUint(k, "tierChangeTo", tcTo);
        string memory json = vm.serializeUint(k, "tierChangeReason", tcReason);
        vm.writeJson(json, string.concat(outDir, "summary.json"));

        console2.log("=== make mini-state (REPLAY in Foundry, not live) ===");
        console2.log(string.concat("tape: ", open_.label));
        console2.log("source ticks / items / reactive cycles:", offset + nTicks, items, steps);
        console2.log(
            string.concat(
                "FR-LAB at the end of source tick ",
                vm.toString(offset + nTicks),
                ": tier ",
                _tierName(tv.tier),
                " reason ",
                vm.toString(tv.reason),
                ", tier changes ",
                vm.toString(tcTick.length)
            )
        );
        console2.log("stateHash / modelHash:");
        console2.logBytes32(sh);
        console2.logBytes32(mh);
        console2.log("wrote", string.concat(outDir, "initstate.json, summary.json"));
    }
}

/// @notice The Mini's window replayed in Foundry: `make mini` (`MiniRehearsalTest`, the rehearsal of O4) and `make demo`
/// (`DemoTest`, test/integration/Demo.t.sol) share it (spec-v1.2 5.5, D34, D35; build plan P4).
///
/// FR-LAB's state at the end of the previous window (`MINI_STATE`, default reports/mini-state/initstate.json; the
/// whole fixture defaults to the warm start's FR-LAB file) is installed under kind DEMO in the Mini's order
/// setKind(2, true) -> initState (hash-checked) -> lockConfig, and the window is replayed. The RRs run the team's
/// shipped `watchMarkets: []` (spec D34: DEMO only; every claim venue keeps D26's watch-on comparator). The stack is the
/// Mini's topology (`LabStack`'s `StackConfig.miniArms`; deploy/mini.json `arms` = 5): arms A (the team's Equalize under
/// RR-A, which is RR-AC on vault A alone, handed to the RevivableLock) and B (ForesightStrategy under RR-B, owned by
/// FR-LAB), the store with FR-LAB as its only source, deploy/mini.json's funding; no C2, no D, no RR-D, no FR-BASE. One
/// difference from the Mini stays: FR-LAB runs `F_SPLIT | F_SYNTH_INDEX` (the test library delivers log index 0), the
/// Mini `F_SPLIT` only.
///
/// What it records, from the captured logs of every reactive cycle:
/// - the loops (`TierChanged` -> `setForecast` -> `ForecastAck` -> `RRPoked` -> `RebalanceProcessed`), each event by
///   its log hash keccak256(abi.encode(emitter, topics, data)) and the chain keccak256 of the five (0 where a link is
///   absent: a publish that was not a tier change);
/// - every run of vault B with `ForesightStrategy.explain` on that run's snapshot (the allocator's `takeSnapshot`
///   right after the tape moved, before any reaction of the cycle; the store as the run read it: after the cycle if
///   FR-LAB's store write came before the run, as on the poke path, else the store before the cycle, mocked);
/// - per tick, the hero-chart inputs (spec-v1.2 7.8): the peak utilization of each market over the tick (the driver's
///   mirror after every item), FR-LAB's committed lanes (`Committed`), the network's marginal effect (the mix over
///   CP1..CP3 only, renormalised, with the same theta_ENS, both as the store would receive them, from the cached weights
///   and theta_ENS of hop B(T - 1); recomputed only where the full mix reproduces the committed lane 192 exactly), and
///   the tier after the tick;
/// - reactions per reactive contract (the subscription index applied to each log, and the cron firings), priced at
///   spec-v1.2 9.3's fee, 100 gwei x (gas + 100k) per reaction: FR-LAB's at spec-v1.2 9.1's gas (its phase F column),
///   a publish priced by its FLAG_GATE_OPEN; each team RR reaction classed by what it did and priced at
///   test/e2e/RRGas.t.sol's measured gas for that class (`_rrGas`).
abstract contract MiniWindow is MiniTape {
    using SubscriptionIndex for SubscriptionStore;

    /* ---- topics ---- */
    bytes32 internal constant TOPIC_COMMITTED = keccak256("Committed(uint64,uint256[])");
    bytes32 internal constant TOPIC_RR_REQUESTED = keccak256("RebalanceRequested(uint256,address,uint64)");
    bytes32 internal constant TOPIC_ACK_RECEIVED = keccak256("AckReceived(uint64,uint8,uint64,uint64)");
    /// @dev The team RR's own events and the vault flows it reacts to (ReallocationReactive's constants).
    bytes32 internal constant TOPIC_RR_ACK_RECEIVED = keccak256("AckReceived(uint256,address,uint64,uint8)");
    bytes32 internal constant TOPIC_RR_TIMED_OUT = keccak256("RequestTimedOut(uint256,address,uint64)");
    bytes32 internal constant TOPIC_RR_EXHAUSTED = keccak256("RetriesExhausted(uint256,address,uint8)");
    bytes32 internal constant TOPIC_VAULT_DEPOSIT = keccak256("Deposit(address,address,uint256,uint256)");
    bytes32 internal constant TOPIC_VAULT_WITHDRAW = keccak256("Withdraw(address,address,address,uint256,uint256)");

    /* ---- spec-v1.2 9.3 fees: 100 gwei x (gas + 100k) per reaction; FR-LAB's gas from 9.1's phase F column
       (P1's keeper-flag fix, b74985d; the current values) ---- */
    uint256 internal constant FEE_WEI_PER_GAS = 100 gwei;
    uint256 internal constant FEE_BASE_GAS = 100_000;
    uint256 internal constant GAS_HOP_A = 277_357;
    uint256 internal constant GAS_HOP_B = 207_411;
    /// @dev A publishing hop B over a plain one: hop B with a publish (236,560), for a publish without FLAG_GATE_OPEN
    /// (a CLOSED status or a windDown) ...
    uint256 internal constant GAS_PUBLISH_EXTRA = 29_149;
    /// @dev ... and the gate-open publish (241,758) for one carrying FLAG_GATE_OPEN.
    uint256 internal constant GAS_PUBLISH_OPEN_EXTRA = 34_347;
    uint256 internal constant GAS_HOP_C = 175_765;
    /// @dev Morpho Supply/Withdraw/Borrow/Repay/Liquidate: the largest measured (Supply, 71,491); AccrueInterest.
    uint256 internal constant GAS_MORPHO = 71_491;
    uint256 internal constant GAS_ACCRUE = 42_822;
    uint256 internal constant GAS_AAVE = 27_882;
    uint256 internal constant GAS_ACK = 27_367;
    /// @dev ForecastAck + RR poke (92,746) over a plain ack. FR-LAB's poke of RR-B runs inside this reaction (RR-B's
    /// part, 47,917 when it sends, is in the figure): it is no RR reaction.
    uint256 internal constant GAS_POKE_EXTRA = 65_379;
    /// @dev Not measured: an assumed figure for any other FR-LAB reaction, and for an RR reaction of a class the Mini
    /// never causes (`RR_OTHER`, e.g. a watched Morpho event; the Mini watches none).
    uint256 internal constant GAS_OTHER = 50_000;

    /* ---- team RR reactions, classed by what each did (test/e2e/RRGas.t.sol, phase F: the method of spec-v1.2 9.1;
       RR-A and RR-B measure the same) ---- */
    /// @dev A vault Deposit/Withdraw >= minFlowAssets that sends (46,048: a vault's first send; later ones 43,778).
    uint8 internal constant RR_FLOW_SEND = 0;
    /// @dev ... that only marks the vault dirty (a request in flight, or within minGapBlocks): 13,288.
    uint8 internal constant RR_FLOW_MARK = 1;
    /// @dev ... below minFlowAssets: 5,522.
    uint8 internal constant RR_FLOW_DUST = 2;
    /// @dev RebalanceProcessed for the request in flight: 20,928.
    uint8 internal constant RR_ACK = 3;
    /// @dev ... for a request resent after a timeout: 26,228.
    uint8 internal constant RR_ACK_AFTER_TIMEOUT = 4;
    /// @dev ... a late ack for the request that timed out (AckReceived for a request no longer in flight): not
    /// measured, priced as the ack after a timeout (26,228).
    uint8 internal constant RR_ACK_LATE = 5;
    /// @dev ... an ack that resends: not measured, priced at the largest measured RR reaction (78,901).
    uint8 internal constant RR_ACK_SEND = 6;
    /// @dev ... a repeated ack, ignored: 10,002.
    uint8 internal constant RR_ACK_IGNORED = 7;
    /// @dev Cron1000, nothing sent: idle 17,268; dirty within minGapBlocks 17,769; a request in flight 19,996.
    uint8 internal constant RR_CRON_IDLE = 8;
    uint8 internal constant RR_CRON_DIRTY = 9;
    uint8 internal constant RR_CRON_IN_FLIGHT = 10;
    /// @dev Cron1000 that sends (a dirty vault, or the heartbeat): 51,334 (51,062 for a dirty vault).
    uint8 internal constant RR_CRON_SEND = 11;
    /// @dev Cron1000 on which the request in flight timed out (RequestTimedOut), then the resend: 78,901.
    uint8 internal constant RR_CRON_TIMEOUT = 12;
    /// @dev Anything else reaching an RR: GAS_OTHER (assumed; the Mini causes none).
    uint8 internal constant RR_OTHER = 13;
    uint8 internal constant RR_N = 14;

    /* ---- reaction classes ---- */
    uint8 internal constant RX_HOP_A = 0;
    uint8 internal constant RX_HOP_B = 1;
    uint8 internal constant RX_HOP_C = 2;
    uint8 internal constant RX_MORPHO = 3;
    uint8 internal constant RX_ACCRUE = 4;
    uint8 internal constant RX_AAVE = 5;
    uint8 internal constant RX_ACK = 6;
    uint8 internal constant RX_CRON = 7;
    uint8 internal constant RX_OTHER = 8;
    uint8 internal constant RX_N = 9;

    uint256 internal constant NONE = type(uint256).max;
    uint256 internal constant Q15_ONE = 1 << 15;

    string internal stateFile;
    bytes32 internal fileState;
    bytes32 internal fileModel;
    bytes internal paramsB;

    /* ---- reactions: FR-LAB by class (RX_*); [0] RR-A (RR-AC, vault A alone), [1] RR-B by class (RR_*) ---- */
    uint256[RX_N] internal rx;
    uint256[RR_N][2] internal rrx;
    mapping(bytes32 => bool) internal subsKnown;
    mapping(bytes32 => address[]) internal subsOf;

    /* ---- RR classing (`_rrStream`, `_rrCloseCycle`): what each RR reaction did, from the RR's own logs ---- */
    uint8 internal constant PEND_NONE = 0;
    /// @dev The RR's AckReceived: the ack's class, unless the RR's next log is the resend (RR_ACK_SEND).
    uint8 internal constant PEND_ACK = 1;
    /// @dev RequestTimedOut or RetriesExhausted: the RR's next RebalanceRequested is that cron's resend.
    uint8 internal constant PEND_TIMEOUT = 2;
    /// @dev RR-B's RebalanceRequested with no ack or timeout before it: FR-LAB's poke if RRPoked follows, else a flow's
    /// or the cron's send.
    uint8 internal constant PEND_BARE = 3;
    uint8[2] internal rrPend;
    uint8[2] internal rrAckClass;
    uint64[2] internal rrLastSent;
    bool[2] internal rrSentByTimeout;
    /// @dev Per reactive cycle: the cron's predicted send (`_rrCronClass`), sends no ack, timeout or poke explains, flows
    /// >= minFlowAssets, RebalanceProcessed logs reaching the RR, and the RR's AckReceived.
    bool[2] internal cyCronSend;
    uint256[2] internal cyBare;
    uint256[2] internal cyFlows;
    uint256[2] internal cyAcksIn;
    uint256[2] internal cyAckRecv;
    /// @dev Cycles where the logs contradict the classing (a predicted cron send not seen, more sends than flows, more
    /// AckReceived than acks): 0 on every fixture run (asserted there); written to mini.json.
    uint256 internal rrMismatch;

    /* ---- demo-loop (`keepPreimages`): each hashed log's preimage abi.encode(emitter, topics, data), by its hash ---- */
    bool internal keepPreimages;
    mapping(bytes32 => bytes) internal preimageOf;

    /* ---- FR-LAB events ---- */
    mapping(bytes32 => uint256) internal labEvents;
    uint256 internal labPublishes;
    /// @dev The PublishRequested among labPublishes whose flags carry FLAG_GATE_OPEN (priced as the gate-open publish).
    uint256 internal labGateOpenPublishes;
    uint256 internal labPokes;
    uint256 internal labSkips;
    bytes32 internal traceHash;
    bool internal writeTrace;
    string internal tracePath;

    /* ---- runs ---- */
    uint256[6] internal runsA;
    uint256[6] internal runsB;

    struct Run {
        uint64 t;
        uint64 tick;
        uint64 requestId;
        uint8 status;
        bool byForesight;
        uint256 moved;
        uint8 storeRead; // 0 after the cycle (FR-LAB's store write came first), 1 before it (mocked), 2 ambiguous
        bytes explained; // abi.encode(ForesightStrategy.Trace, ForesightStrategy.MarketDiff[])
    }
    Run[] internal runs;
    mapping(uint64 => bool) internal pokedRequest;

    /* ---- loops ---- */
    struct Loop {
        uint64 epoch;
        uint64 tick;
        uint8 trigger;
        bytes32 hTier;
        bytes32 hSet;
        bytes32 hAck;
        uint8 ackStatus;
        bytes32 hPoke;
        uint64 requestId;
        bytes32 hRun;
        uint8 runStatus;
        uint256 moved;
    }
    Loop[] internal loops;
    mapping(uint64 => uint256) internal loopOfEpoch; // index + 1
    mapping(uint64 => uint256) internal loopOfRequest; // index + 1
    /// @dev The setForecast callback request's log hash by epoch (FR emits PublishRequested after the request).
    mapping(uint64 => bytes32) internal setOfEpoch;

    /* ---- cycle-local ---- */
    bytes32 internal cyTierHash;
    uint64 internal cyReqB;
    bool internal cyHasReqB;
    uint256 internal cyStoreWrites;
    uint256 internal cyStoreWritesAtRun;
    uint256 internal cyRun; // index + 1 of the vault-B run recorded in this cycle
    uint256 internal cyRuns;
    uint256[3] internal cyW2;
    uint64 internal cyCommitTick;

    /* ---- per tick (hero inputs) ---- */
    uint256[3] internal preHx;
    int256[3] internal preTheta;
    uint256[3] internal peak; // WAD
    uint64[] internal hT;
    uint64[] internal hTick;
    uint256[3][] internal hPeak;
    uint256[3][] internal hEns; // lane 192 (wide)
    uint256[3][] internal hCp1; // lane 208 (wide)
    uint256[3][] internal hNoNet; // mix over CP1..CP3 (wide), NONE where it is not recomputed
    uint8[] internal hTier;
    uint256[] internal hAaveU; // WAD, NONE without Aave data
    uint256 internal ticksNoCommit;
    uint256 internal mixChecked;
    uint256 internal mixMismatch;
    uint256[3] internal tierAt; // tier after source ticks 347, 358, 367 (255 = not in the window)

    /* ---- other lenders' withdrawals (mainnet Morpho Withdraw logs on the tape markets) ---- */
    uint64[] internal wT;
    uint8[] internal wRole;
    uint256[] internal wAssets;

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 SET UP                                                     */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @param permissive Relax the tier gate (LabStack's test-only `permissiveLabTiers`): the fixture check of the loop
    /// bookkeeping only, never the Mini's configuration.
    function _setUpWindow(bool permissive) internal {
        _loadSource();
        stateFile = vm.envOr(
            "MINI_STATE",
            bytes(tapeDir).length != 0
                ? string("reports/mini-state/initstate.json")
                : string("reports/warmstart/fr-lab.initstate.json")
        );
        FRConfig.requireInit(stateFile, "make mini-state writes it (build plan P4)");
        (fileState, fileModel,) = FRConfig.loadInit(stateFile);
        if (bytes(tapeDir).length != 0) _checkContinues();

        StackConfig memory c;
        c.tapeId = open_.tapeId;
        c.marketIds = open_.marketIds;
        c.startTime = open_.fromTime - 10 minutes;
        c.watchClones = false; // spec-v1.2 D34: the Mini's RRs run the team's shipped watchMarkets: []
        c.miniArms = true; // deploy/mini.json's topology: arms A and B only (no C2, no D, no RR-D, no FR-BASE)
        c.kind = T.KIND_DEMO;
        c.initLab = stateFile;
        c.lock = true;
        c.permissiveLabTiers = permissive;
        _deployStack(c);
        _readInstall();
        paramsB = allocB.vaultConfig(address(vaults[ARM_B])).settings.params;
        tierAt = [uint256(255), 255, 255];
        for (uint256 r; r < 3; ++r) {
            peak[r] = _u(r);
        }
    }

    /// @dev The adjacency (spec-v1.2 5.5): the window opens on the last row of the tape the state was exported from.
    /// prepare_tape's --continues checks the rows; here the state's own summary (beside it) must name that tape.
    function _checkContinues() internal view {
        string memory s = vm.readFile(string.concat(tapeDir, "/reproduce.json"));
        require(vm.keyExistsJson(s, ".continues.tapeId"), "the window must continue mini-state's tape (--continues)");
        assertEq(
            vm.parseJsonUint(s, ".continues.lastRow.sourceTick"), offset, "the window opens on that tape's last row"
        );
        string memory sum = string.concat(_dirOf(stateFile), "summary.json");
        if (vm.exists(sum)) {
            string memory j = vm.readFile(sum);
            assertEq(
                vm.parseJsonBytes32(s, ".continues.tapeId"),
                vm.parseJsonBytes32(j, ".tapeId"),
                "the window continues the tape the state was exported from"
            );
            assertEq(vm.parseJsonBytes32(j, ".stateHash"), fileState, "the state is the one mini-state exported");
            assertEq(vm.parseJsonUint(j, ".lastSourceTick"), offset, "the state ends on the window's opening row");
        }
    }

    function _assertInstall() internal view {
        assertTrue(seenInit && seenLock, "FR-LAB installed and locked");
        assertEq(labInit[0], fileState, "StateInitialized.stateHash = the state file's");
        assertEq(labInit[1], fileModel, "StateInitialized.modelHash = the state file's");
        assertEq(labLock[2], fileState, "ConfigLocked.stateHash = the state file's");
        assertEq(frLab.core().kind, T.KIND_DEMO, "kind DEMO (2)");
        assertTrue(frLab.configLocked());
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 STEP HOOKS                                                 */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev Before a tick: the cached weights and theta_ENS hop A of that tick mixes with (written by hop B(T - 1)).
    function _beforeStep(bool hasTick) internal override {
        if (!hasTick) return;
        for (uint256 r; r < 3; ++r) {
            I.SlotView memory sv = frLab.slotState(uint8(r));
            uint256 hx;
            for (uint256 i; i < 5; ++i) {
                hx |= uint256(sv.mix[i]) << (FR.HX_M_SHIFT + 16 * i);
            }
            preHx[r] = hx;
            preTheta[r] = sv.thetaQ24[FR.TH_ENS];
        }
    }

    function _onCron(uint256 bn) internal override {
        bytes32[5] memory topics = [
            OmniConstants.CRON_TOPIC_1,
            OmniConstants.CRON_TOPIC_10,
            OmniConstants.CRON_TOPIC_100,
            OmniConstants.CRON_TOPIC_1000,
            OmniConstants.CRON_TOPIC_10000
        ];
        uint256[5] memory every = [uint256(1), 10, 100, 1000, 10_000];
        for (uint256 i; i < 5; ++i) {
            if (bn % every[i] != 0) continue;
            uint256[4] memory t = [uint256(topics[i]), bn, 0, 0];
            address[] memory subs =
                _env.subscriptions.findSubscribers(_env.reactiveChainId, OmniConstants.LEGACY_PROXY_ADDR, t, 2);
            for (uint256 j; j < subs.length; ++j) {
                if (subs[j] == address(frLab)) ++rx[RX_CRON];
                else if (subs[j] == address(rrAC)) _rrCron(0);
                else if (subs[j] == address(rrB)) _rrCron(1);
            }
        }
    }

    /// @dev An RR's Cron1000, classed before the engine runs it. It is the first log of the cycle that reaches the RR
    /// (`_now` emits the cron marker before the driver call), so its outcome is a function of the RR's state now: the
    /// team's `_visit` applied to it (each Mini RR has one vault, visited on every cron).
    function _rrCron(uint8 x) internal {
        uint8 c = _rrCronClass(_rrOf(x), x == 0 ? ARM_A : ARM_B);
        ++rrx[x][c];
        if (c == RR_CRON_SEND) cyCronSend[x] = true;
    }

    /// @dev ReallocationReactive._visit then _maybeSend, without writing: timeout, heartbeat, attempts cap, then the send
    /// rule (dirty, nothing in flight, attempts below the cap, the gap passed, an allocator set).
    function _rrCronClass(ReallocationReactive rr, uint8 arm) internal view returns (uint8) {
        (ReallocationReactive.VaultParams memory p, ReallocationReactive.VaultState memory s,) =
            rr.vaultInfo(BASE_SEPOLIA, address(vaults[arm]));
        uint256 now_ = vm.getBlockNumber();
        if (s.inFlight != 0 && now_ >= uint256(s.sentAt) + p.ackTimeoutBlocks) return RR_CRON_TIMEOUT;
        bool dirty = s.dirty;
        uint256 attempts = s.attempts;
        if (p.heartbeatBlocks != 0 && now_ >= uint256(s.lastHeartbeat) + (uint256(p.heartbeatBlocks) << s.failures)) {
            attempts = 0;
            dirty = true;
        }
        if (attempts >= p.maxAttempts) dirty = false;
        bool gap = s.sentAt == 0 || now_ >= uint256(s.sentAt) + (uint256(p.minGapBlocks) << s.failures);
        if (dirty && s.inFlight == 0 && gap && rr.allocatorOf(BASE_SEPOLIA) != address(0)) return RR_CRON_SEND;
        if (s.inFlight != 0) return RR_CRON_IN_FLIGHT;
        return dirty ? RR_CRON_DIRTY : RR_CRON_IDLE;
    }

    function _rrOf(uint8 x) internal view returns (ReallocationReactive) {
        return x == 0 ? rrAC : rrB;
    }

    /// @dev After the tape moved, before any reaction: each market's utilization (the tick's running peak), other
    /// lenders' withdrawals, and vault B's snapshot with FR-LAB's store values (the run's inputs, `_cycleEnd`).
    function _afterAdvance(Frame[] calldata fs) internal override returns (bytes memory) {
        for (uint256 r; r < 3; ++r) {
            uint256 u = _u(r);
            if (u > peak[r]) peak[r] = u;
        }
        for (uint256 i; i < fs.length; ++i) {
            uint256[3] memory sum;
            for (uint256 j; j < fs[i].logs.length; ++j) {
                bytes32[] calldata tp = fs[i].logs[j].topics;
                if (tp.length < 2 || tp[0] != F.MORPHO_WITHDRAW) continue;
                for (uint256 r; r < 3; ++r) {
                    if (tp[1] == open_.marketIds[r]) sum[r] += uint256(bytes32(fs[i].logs[j].data[32:64]));
                }
            }
            for (uint256 r; r < 3; ++r) {
                if (sum[r] == 0) continue;
                wT.push(fs[i].tapeTime);
                wRole.push(uint8(r));
                wAssets.push(sum[r]);
            }
        }
        VaultSnapshot memory s = allocB.takeSnapshot(address(vaults[ARM_B]));
        bytes32[] memory ids = new bytes32[](s.markets.length);
        for (uint256 i; i < ids.length; ++i) {
            ids[i] = s.markets[i].id;
        }
        (IForecastStore.SourceState memory h, uint64[] memory q) = store.getMany(address(frLab), ids);
        return abi.encode(s, ids, h, q);
    }

    function _afterTicks(Tick[] calldata ts) internal override {
        for (uint256 i; i < ts.length; ++i) {
            _onTick(ts[i]);
        }
    }

    function _onTick(Tick calldata k) internal {
        uint8 tier = frLab.tier().tier;
        uint256[3] memory pk;
        for (uint256 r; r < 3; ++r) {
            pk[r] = peak[r];
            peak[r] = _u(r);
        }
        uint256 src = offset + k.tickNo;
        uint64[3] memory g = [uint64(347), 358, 367];
        for (uint256 i; i < 3; ++i) {
            if (src == g[i]) tierAt[i] = tier;
        }
        if (cyCommitTick != k.tickNo) {
            ++ticksNoCommit;
            return;
        }
        uint256[3] memory ens;
        uint256[3] memory cp1;
        uint256[3] memory noNet;
        for (uint256 r; r < 3; ++r) {
            uint256 w2 = cyW2[r];
            ens[r] = (w2 >> FR.LANE_PUB) & 0xffff;
            cp1[r] = (w2 >> FR.LANE_CP1) & 0xffff;
            noNet[r] = _noNet(r, w2, ens[r]);
        }
        hT.push(k.tapeTime);
        hTick.push(k.tickNo);
        hPeak.push(pk);
        hEns.push(ens);
        hCp1.push(cp1);
        hNoNet.push(noNet);
        hTier.push(tier);
        hAaveU.push(_aaveU(k));
    }

    /// @dev The mix over CP1..CP3 only, renormalised, with the same theta_ENS (spec-v1.2 7.8), on the lane grid; NONE
    /// unless the full mix of the same inputs reproduces the committed lane 192 exactly.
    function _noNet(uint256 r, uint256 w2, uint256 ens) internal returns (uint256) {
        ++mixChecked;
        if (ForesightScore.mixQ15(preHx[r], w2, preTheta[r]) != ens) {
            ++mixMismatch;
            return NONE;
        }
        uint256 m = uint256(0xffff) << FR.HX_M_SHIFT | uint256(0xffff) << (FR.HX_M_SHIFT + 16) | uint256(0xffff)
            << (FR.HX_M_SHIFT + 32);
        uint256 hx3 = preHx[r] & m;
        if (hx3 == 0) return NONE; // no weight on CP1..CP3: undefined (mixQ15 would read it as uniform)
        return ForesightScore.mixQ15(hx3, w2, preTheta[r]);
    }

    /// @dev Aave u = liquidityRate / (variableBorrowRate x (1 - RF)) from the tick's truth word (TapeFormat), WAD.
    function _aaveU(Tick calldata k) internal view returns (uint256) {
        if (k.truth.length < 8) return NONE;
        uint256 w = k.truth[7];
        uint256 lr = w >> 128;
        uint256 vbr = w & type(uint128).max;
        if (vbr == 0) return NONE;
        return lr * 1e18 * 10_000 / (vbr * (10_000 - uint256(open_.aaveReserveFactorBps)));
    }

    /// @dev Utilization of market role `r` on the driver's mainnet mirror, WAD.
    function _u(uint256 r) internal view returns (uint256) {
        (uint256 tsa, uint256 tba) = driver.mirror(r);
        return tsa == 0 ? 0 : tba * 1e18 / tsa;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 TALLIES                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _cycleStart() internal override {
        cyTierHash = bytes32(0);
        cyHasReqB = false;
        cyStoreWrites = 0;
        cyStoreWritesAtRun = 0;
        cyRun = 0;
        cyRuns = 0;
    }

    function _onLog(Vm.Log storage l) internal override {
        super._onLog(l);
        _countReactions(l);
        _rrStream(l);
        address e = l.emitter;
        bytes32 t0 = l.topics[0];
        if (e == address(frLab)) {
            _onLabLog(l, t0);
        } else if (e == OmniConstants.SYSTEM_ADDR) {
            if (t0 == TOPIC_CALLBACK_REQUEST && l.topics.length >= 3) _onCallback(l);
        } else if (e == address(store)) {
            if (
                t0 == TOPIC_FORECAST_ACK && l.topics.length >= 3
                    && address(uint160(uint256(l.topics[1]))) == address(frLab)
            ) {
                _onForecastAck(l);
            }
        } else if (e == address(rrB)) {
            if (t0 == TOPIC_RR_REQUESTED && l.topics.length == 4) {
                cyReqB = uint64(uint256(l.topics[3]));
                cyHasReqB = true;
            }
        } else if (t0 == TOPIC_REBALANCE_PROCESSED && l.topics.length == 3) {
            address v = address(uint160(uint256(l.topics[1])));
            if (e == address(allocB) && v == address(vaults[ARM_B])) _onRunB(l);
            else if (e == address(allocAC) && v == address(vaults[ARM_A])) ++runsA[_status(l)];
        }
    }

    function _onLabLog(Vm.Log storage l, bytes32 t0) internal {
        ++labEvents[t0];
        // FR-LAB's decoded-event trace (chain metadata excluded): every log's topics and data, in order, except the
        // two chain-timing fields of AckReceived (landedAtMs, latencyBlocks), which an on-chain run cannot reproduce.
        bytes memory data = l.data;
        if (t0 == TOPIC_ACK_RECEIVED) data = abi.encode(uint8(uint256(bytes32(l.data))));
        traceHash = keccak256(abi.encode(traceHash, l.topics, data));
        if (writeTrace) {
            vm.writeLine(
                tracePath,
                string.concat(
                    '{"tick":',
                    vm.toString(frLab.core().lastTick),
                    ',"topics":',
                    _bytes32Array(l.topics),
                    ',"data":"',
                    vm.toString(l.data),
                    '"}'
                )
            );
        }
        if (t0 == TOPIC_TIER_CHANGED) {
            cyTierHash = _logHash(l);
        } else if (t0 == I.PublishRequested.selector) {
            ++labPublishes;
            (uint8 flags,, uint8 trigger) = abi.decode(l.data, (uint8, uint32, uint8));
            if (flags & T.FLAG_GATE_OPEN != 0) ++labGateOpenPublishes;
            uint64 epoch = uint64(uint256(l.topics[1]));
            Loop storage p = loops.push();
            p.epoch = epoch;
            p.tick = frLab.core().lastTick;
            p.trigger = trigger;
            if (trigger & FR.P_TIER != 0) p.hTier = cyTierHash;
            p.hSet = setOfEpoch[epoch];
            loopOfEpoch[epoch] = loops.length;
        } else if (t0 == I.RRPoked.selector) {
            ++labPokes;
            uint256 i = loopOfEpoch[uint64(uint256(l.topics[1]))];
            if (i != 0) loops[i - 1].hPoke = _logHash(l);
            // The poke's request is RR-B's RebalanceRequested just before it, in the same reactive transaction.
            if (cyHasReqB) {
                pokedRequest[cyReqB] = true;
                if (i != 0) {
                    loops[i - 1].requestId = cyReqB;
                    loopOfRequest[cyReqB] = i;
                }
                cyHasReqB = false;
            }
        } else if (t0 == I.RRPokeSkipped.selector) {
            ++labSkips;
        } else if (t0 == TOPIC_COMMITTED) {
            uint256[] memory w = abi.decode(l.data, (uint256[]));
            cyCommitTick = uint64(uint256(l.topics[1]));
            for (uint256 r; r < 3 && r < w.length; ++r) {
                cyW2[r] = w[r];
            }
        }
    }

    /// @dev The system contract's callback request carrying FR-LAB's setForecast to the store: topic 2 is the
    /// requesting contract, the configuration names the recipient, and the payload's second word is the epoch.
    function _onCallback(Vm.Log storage l) internal {
        if (address(uint160(uint256(l.topics[2]))) != address(frLab)) return;
        (, bytes memory config) = abi.decode(l.data, (uint8, bytes));
        ISystemContract.CallbackConfiguration_V_1_0 memory c =
            abi.decode(config, (ISystemContract.CallbackConfiguration_V_1_0));
        if (c.recipient != address(store)) return;
        bytes memory payload = c.payload;
        uint64 epoch;
        assembly {
            epoch := mload(add(payload, 68))
        }
        setOfEpoch[epoch] = _logHash(l);
        uint256 i = loopOfEpoch[epoch];
        if (i != 0) loops[i - 1].hSet = setOfEpoch[epoch];
    }

    function _onForecastAck(Vm.Log storage l) internal {
        uint64 epoch = uint64(uint256(l.topics[2]));
        uint8 st = uint8(uint256(bytes32(l.data)));
        if (st == FR.ACK_STORED || st == FR.ACK_CLAMPED) ++cyStoreWrites;
        uint256 i = loopOfEpoch[epoch];
        if (i != 0) {
            loops[i - 1].hAck = _logHash(l);
            loops[i - 1].ackStatus = st;
        }
    }

    function _onRunB(Vm.Log storage l) internal {
        uint8 st = _status(l);
        ++runsB[st];
        uint64 req = uint64(uint256(l.topics[2]));
        (, uint256 moved,) = abi.decode(l.data, (uint8, uint256, bytes));
        uint256 li = loopOfRequest[req];
        if (li != 0) {
            loops[li - 1].hRun = _logHash(l);
            loops[li - 1].runStatus = st;
            loops[li - 1].moved = moved;
        }
        // Cooldown, Paused and UnknownVault acks run no strategy.
        if (st == 2 || st == 3 || st == 4) return;
        Run storage r = runs.push();
        r.t = uint64(block.timestamp);
        r.tick = frLab.core().lastTick;
        r.requestId = req;
        r.status = st;
        r.byForesight = pokedRequest[req];
        r.moved = moved;
        ++cyRuns;
        cyRun = runs.length;
        cyStoreWritesAtRun = cyStoreWrites;
    }

    /// @dev `explain` for the cycle's vault-B run, on the snapshot taken after the tape moved and the store as that run
    /// read it.
    function _cycleEnd(bytes memory ctx) internal override {
        _rrCloseCycle();
        if (cyRun == 0 || ctx.length == 0) return;
        (VaultSnapshot memory s, bytes32[] memory ids, IForecastStore.SourceState memory h, uint64[] memory q) =
            abi.decode(ctx, (VaultSnapshot, bytes32[], IForecastStore.SourceState, uint64[]));
        Run storage r = runs[cyRun - 1];
        bool after_ = cyStoreWrites == cyStoreWritesAtRun; // no FR-LAB store write after the run
        bool before_ = cyStoreWritesAtRun == 0; // none before it
        r.storeRead = cyRuns > 1 ? 2 : after_ ? 0 : before_ ? 1 : 2;
        if (r.storeRead == 1) {
            vm.mockCall(address(store), abi.encodeCall(IForecastStore.getMany, (address(frLab), ids)), abi.encode(h, q));
        }
        (,, ForesightStrategy.Trace memory tr, ForesightStrategy.MarketDiff[] memory d) = strategy.explain(s, paramsB);
        if (r.storeRead == 1) vm.clearMockedCalls();
        r.explained = abi.encode(tr, d);
    }

    /// @dev Reactions per reactive contract: the subscription index applied to the log (every subscription in the
    /// stack ignores topics 2 and 3, so the set is cached by chain, emitter, topic0, topic1 and topic count).
    function _countReactions(Vm.Log storage l) internal {
        address e = l.emitter;
        if (e == OmniConstants.SYSTEM_ADDR || !_env.contractRegistered[e]) return;
        uint256 n = l.topics.length;
        uint256 chain = _env.chainOfContract[e];
        bytes32 t1 = n > 1 ? l.topics[1] : bytes32(0);
        bytes32 key = keccak256(abi.encode(chain, e, l.topics[0], t1, n > 2 ? 2 : n));
        if (!subsKnown[key]) {
            uint256[4] memory t;
            for (uint256 i; i < n && i < 4; ++i) {
                t[i] = uint256(l.topics[i]);
            }
            subsOf[key] = _env.subscriptions.findSubscribers(chain, e, t, n);
            subsKnown[key] = true;
        }
        address[] storage subs = subsOf[key];
        for (uint256 j; j < subs.length; ++j) {
            address s = subs[j];
            if (s == address(frLab)) ++rx[_labClass(l)];
            else if (s == address(rrAC)) _rrInput(0, l);
            else if (s == address(rrB)) _rrInput(1, l);
        }
    }

    /// @dev A log reaching RR `x` (RR-AC runs vault A alone in the Mini's topology, so all of its reactions are RR-A's):
    /// a dust flow is classed here; a flow >= minFlowAssets and an ack are classed at the cycle's end (`_rrCloseCycle`),
    /// from what the RR emitted.
    function _rrInput(uint8 x, Vm.Log storage l) internal {
        bytes32 t0 = l.topics[0];
        if (t0 == TOPIC_VAULT_DEPOSIT || t0 == TOPIC_VAULT_WITHDRAW) {
            if (uint256(bytes32(l.data)) < MIN_FLOW) ++rrx[x][RR_FLOW_DUST];
            else ++cyFlows[x];
        } else if (t0 == TOPIC_REBALANCE_PROCESSED) {
            ++cyAcksIn[x];
        } else {
            ++rrx[x][RR_OTHER];
        }
    }

    /// @dev The RRs' own logs, in stream order (each reaction's logs are contiguous in the captured stream; the system
    /// contract's are skipped). An AckReceived followed by the RR's RebalanceRequested is an ack that resends; a
    /// RequestTimedOut (or RetriesExhausted) followed by it is the cron's resend; RR-B's RebalanceRequested followed by
    /// FR-LAB's RRPoked is FR-LAB's poke (inside FR-LAB's ack reaction, no RR reaction); any other RebalanceRequested is
    /// a flow's or the cron's send (`_rrCloseCycle` splits them with the cron's prediction).
    function _rrStream(Vm.Log storage l) internal {
        address e = l.emitter;
        if (e == OmniConstants.SYSTEM_ADDR) return;
        bytes32 t0 = l.topics[0];
        for (uint8 x; x < 2; ++x) {
            uint8 p = rrPend[x];
            if (p == PEND_NONE) continue;
            bool consumed = p == PEND_BARE
                ? e == address(frLab) && t0 == I.RRPoked.selector
                : e == address(_rrOf(x)) && t0 == TOPIC_RR_REQUESTED;
            if (!consumed) _rrFinalize(x);
        }
        if (e == address(rrAC)) {
            _onRRLog(0, l, t0);
        } else if (e == address(rrB)) {
            _onRRLog(1, l, t0);
        } else if (e == address(frLab) && t0 == I.RRPoked.selector && rrPend[1] == PEND_BARE) {
            rrPend[1] = PEND_NONE;
        }
    }

    function _onRRLog(uint8 x, Vm.Log storage l, bytes32 t0) internal {
        if (t0 == TOPIC_RR_ACK_RECEIVED) {
            ++cyAckRecv[x];
            uint64 req = uint64(uint256(l.topics[3]));
            rrAckClass[x] = req != rrLastSent[x] ? RR_ACK_LATE : rrSentByTimeout[x] ? RR_ACK_AFTER_TIMEOUT : RR_ACK;
            rrPend[x] = PEND_ACK;
        } else if (t0 == TOPIC_RR_TIMED_OUT || t0 == TOPIC_RR_EXHAUSTED) {
            rrPend[x] = PEND_TIMEOUT;
        } else if (t0 == TOPIC_RR_REQUESTED) {
            uint8 p = rrPend[x];
            rrPend[x] = PEND_NONE;
            rrLastSent[x] = uint64(uint256(l.topics[3]));
            rrSentByTimeout[x] = p == PEND_TIMEOUT;
            if (p == PEND_ACK) ++rrx[x][RR_ACK_SEND];
            else if (p != PEND_TIMEOUT && x == 1) rrPend[x] = PEND_BARE;
            else if (p != PEND_TIMEOUT) ++cyBare[x];
        }
    }

    function _rrFinalize(uint8 x) internal {
        uint8 p = rrPend[x];
        rrPend[x] = PEND_NONE;
        if (p == PEND_ACK) ++rrx[x][rrAckClass[x]];
        else if (p == PEND_BARE) ++cyBare[x];
    }

    /// @dev End of a reactive cycle: each RR's sends that no ack, timeout or poke explains are the cron's (predicted)
    /// and at most one flow's; the other flows >= minFlowAssets only marked the vault dirty; acks without an
    /// AckReceived were ignored.
    function _rrCloseCycle() internal {
        for (uint8 x; x < 2; ++x) {
            _rrFinalize(x);
            uint256 cron = cyCronSend[x] ? 1 : 0;
            uint256 bare = cyBare[x];
            if (bare < cron) {
                ++rrMismatch;
                cron = bare;
            }
            uint256 sent = bare - cron;
            if (sent > cyFlows[x]) {
                ++rrMismatch;
                sent = cyFlows[x];
            }
            rrx[x][RR_FLOW_SEND] += sent;
            rrx[x][RR_FLOW_MARK] += cyFlows[x] - sent;
            if (cyAckRecv[x] > cyAcksIn[x]) ++rrMismatch;
            else rrx[x][RR_ACK_IGNORED] += cyAcksIn[x] - cyAckRecv[x];
            cyCronSend[x] = false;
            cyBare[x] = 0;
            cyFlows[x] = 0;
            cyAcksIn[x] = 0;
            cyAckRecv[x] = 0;
        }
    }

    function _labClass(Vm.Log storage l) internal view returns (uint8) {
        bytes32 t0 = l.topics[0];
        address e = l.emitter;
        if (e == address(driver)) {
            if (t0 == F.TAPE_TICK_TOPIC) return RX_HOP_A;
            if (t0 == F.AAVE_RESERVE_DATA_UPDATED) return RX_AAVE;
            if (t0 == F.MORPHO_ACCRUE) return RX_ACCRUE;
            if (
                t0 == F.MORPHO_SUPPLY || t0 == F.MORPHO_WITHDRAW || t0 == F.MORPHO_BORROW || t0 == F.MORPHO_REPAY
                    || t0 == F.MORPHO_LIQUIDATE
            ) return RX_MORPHO;
            return RX_OTHER;
        }
        if (e == address(frLab) && t0 == bytes32(FR.TICK_CONTINUE_V12) && l.topics.length > 2) {
            return uint256(l.topics[2]) == FR.HOP_B ? RX_HOP_B : RX_HOP_C;
        }
        if (e == address(store) && t0 == TOPIC_FORECAST_ACK) return RX_ACK;
        return RX_OTHER;
    }

    function _status(Vm.Log storage l) internal view returns (uint8) {
        return uint8(uint256(bytes32(l.data)));
    }

    /// @dev keccak256(abi.encode(emitter, topics, data)); with `keepPreimages` the preimage is kept by its hash.
    function _logHash(Vm.Log storage l) internal returns (bytes32 h) {
        bytes memory pre = abi.encode(l.emitter, l.topics, l.data);
        h = keccak256(pre);
        if (keepPreimages) preimageOf[h] = pre;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 RESULTS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev Spec-v1.2 9.3 fee of one reaction of `gas`, in wei of lREACT.
    function _fee(uint256 gas) internal pure returns (uint256) {
        return (gas + FEE_BASE_GAS) * FEE_WEI_PER_GAS;
    }

    /// @dev The measured gas of an RR reaction class (test/e2e/RRGas.t.sol; the larger figure where it gives two).
    function _rrGas(uint8 c) internal pure returns (uint256) {
        if (c == RR_FLOW_SEND) return 46_048;
        if (c == RR_FLOW_MARK) return 13_288;
        if (c == RR_FLOW_DUST) return 5522;
        if (c == RR_ACK) return 20_928;
        if (c == RR_ACK_AFTER_TIMEOUT || c == RR_ACK_LATE) return 26_228;
        if (c == RR_ACK_SEND || c == RR_CRON_TIMEOUT) return 78_901;
        if (c == RR_ACK_IGNORED) return 10_002;
        if (c == RR_CRON_IDLE) return 17_268;
        if (c == RR_CRON_DIRTY) return 17_769;
        if (c == RR_CRON_IN_FLIGHT) return 19_996;
        if (c == RR_CRON_SEND) return 51_334;
        return GAS_OTHER;
    }

    /// @dev k: 0 FR-LAB, 1 RR-A, 2 RR-B.
    function _feeOf(uint256 k) internal view returns (uint256 f) {
        if (k == 0) {
            uint256[RX_N] memory c = rx;
            f = c[RX_HOP_A] * _fee(GAS_HOP_A) + c[RX_HOP_B] * _fee(GAS_HOP_B) + c[RX_HOP_C] * _fee(GAS_HOP_C)
                + c[RX_MORPHO] * _fee(GAS_MORPHO) + c[RX_ACCRUE] * _fee(GAS_ACCRUE) + c[RX_AAVE] * _fee(GAS_AAVE)
                + c[RX_ACK] * _fee(GAS_ACK) + (c[RX_CRON] + c[RX_OTHER]) * _fee(GAS_OTHER);
            f += (labPublishes - labGateOpenPublishes) * GAS_PUBLISH_EXTRA * FEE_WEI_PER_GAS;
            f += labGateOpenPublishes * GAS_PUBLISH_OPEN_EXTRA * FEE_WEI_PER_GAS;
            f += labPokes * GAS_POKE_EXTRA * FEE_WEI_PER_GAS;
        } else {
            for (uint8 i; i < RR_N; ++i) {
                f += rrx[k - 1][i] * _fee(_rrGas(i));
            }
        }
    }

    function _reactions(uint256 k) internal view returns (uint256 n) {
        if (k == 0) {
            for (uint256 i; i < RX_N; ++i) {
                n += rx[i];
            }
        } else {
            for (uint256 i; i < RR_N; ++i) {
                n += rrx[k - 1][i];
            }
        }
    }

    function _scanCount() internal view returns (uint256 n) {
        for (uint256 i; i < runs.length; ++i) {
            if (_inScan(i)) ++n;
        }
    }

    /// @dev J6: a run where TRIM need > 0 and Foresight's plan differs from the bot's.
    function _inScan(uint256 i) internal view returns (bool) {
        if (runs[i].explained.length == 0) return false;
        (ForesightStrategy.Trace memory tr,) =
            abi.decode(runs[i].explained, (ForesightStrategy.Trace, ForesightStrategy.MarketDiff[]));
        return tr.need > 0 && tr.outcome == ForesightStrategy.Outcome.Adjusted;
    }

    function _differs(uint256 i) internal view returns (bool) {
        if (runs[i].explained.length == 0) return false;
        (ForesightStrategy.Trace memory tr,) =
            abi.decode(runs[i].explained, (ForesightStrategy.Trace, ForesightStrategy.MarketDiff[]));
        return tr.outcome == ForesightStrategy.Outcome.Adjusted;
    }

    function _pokedLoops() internal view returns (uint256 n) {
        for (uint256 i; i < loops.length; ++i) {
            if (loops[i].hPoke != bytes32(0)) ++n;
        }
    }

    /// @dev The chain hash of a loop: keccak256 of its five log hashes, in order (0 for an absent link).
    function _chainHash(Loop storage p) internal view returns (bytes32) {
        return keccak256(abi.encodePacked(p.hTier, p.hSet, p.hAck, p.hPoke, p.hRun));
    }

    function _roleName(uint256 r) internal pure returns (string memory) {
        return r == 0 ? "M1" : r == 1 ? "M2" : "L";
    }

    function _statusName(uint256 s) internal pure returns (string memory) {
        return s == 0
            ? "Executed"
            : s == 1 ? "NoOp" : s == 2 ? "Cooldown" : s == 3 ? "Paused" : s == 4 ? "UnknownVault" : "Failed";
    }

    function _outcomeName(ForesightStrategy.Outcome o) internal pure returns (string memory) {
        uint256 i = uint256(o);
        return i == 0
            ? "StoreUnavailable"
            : i == 1
                ? "Expired"
                : i == 2
                    ? "GateClosed"
                    : i == 3 ? "ContextUnavailable" : i == 4 ? "NoNeed" : i == 5 ? "Unchanged" : "Adjusted";
    }

    function _storeReadName(uint8 s) internal pure returns (string memory) {
        return s == 0
            ? "after the cycle (FR-LAB's store write came before the run)"
            : s == 1 ? "before the cycle (mocked: FR-LAB's store write came after the run)" : "ambiguous";
    }

    /// @dev The role of clone id `id` in vault B's triplet.
    function _roleOfClone(bytes32 id) internal view returns (string memory) {
        bytes32[] memory ids = _cloneIds(ARM_B);
        for (uint256 r; r < 3; ++r) {
            if (ids[r] == id) return _roleName(r);
        }
        return vm.toString(id);
    }

    /* ---- JSON (built by hand: numbers with decimals, arrays of objects) ---- */

    function _jStr(string memory s) internal pure returns (string memory) {
        bytes memory a = bytes(s);
        bytes memory o;
        for (uint256 i; i < a.length; ++i) {
            if (a[i] == '"' || a[i] == "\\") o = bytes.concat(o, "\\");
            o = bytes.concat(o, a[i]);
        }
        return string.concat('"', string(o), '"');
    }

    /// @dev num / den with `places` decimals, rounded half up.
    function _dec(uint256 num, uint256 den, uint256 places) internal pure returns (string memory) {
        uint256 scale = 10 ** places;
        uint256 v = (num * scale * 2 + den) / (2 * den);
        string memory frac = vm.toString(v % scale);
        while (bytes(frac).length < places) {
            frac = string.concat("0", frac);
        }
        return places == 0 ? vm.toString(v / scale) : string.concat(vm.toString(v / scale), ".", frac);
    }

    function _sdec(int256 num, uint256 den, uint256 places) internal pure returns (string memory) {
        if (num < 0) {
            string memory s = _dec(uint256(-num), den, places);
            return keccak256(bytes(s)) == keccak256(bytes(_dec(0, 1, places))) ? s : string.concat("-", s);
        }
        return _dec(uint256(num), den, places);
    }

    function _bytes32Array(bytes32[] storage a) internal view returns (string memory s) {
        s = "[";
        for (uint256 i; i < a.length; ++i) {
            s = string.concat(s, i == 0 ? "" : ",", '"', vm.toString(a[i]), '"');
        }
        s = string.concat(s, "]");
    }

    /// @dev Every loop that reached RRPoked, with its five log hashes and chain hash.
    function _loopsJson() internal view returns (string memory s) {
        s = "[";
        bool first = true;
        for (uint256 i; i < loops.length; ++i) {
            Loop storage p = loops[i];
            if (p.hPoke == bytes32(0)) continue;
            s = string.concat(s, first ? "" : ",", _loopJson(p));
            first = false;
        }
        s = string.concat(s, "]");
    }

    function _loopJson(Loop storage p) internal view returns (string memory) {
        string memory a = string.concat(
            '{"tick":',
            vm.toString(p.tick),
            ',"sourceTick":',
            vm.toString(offset + p.tick),
            ',"epoch":',
            vm.toString(p.epoch),
            ',"trigger":',
            vm.toString(p.trigger),
            ',"tierChanged":"',
            vm.toString(p.hTier),
            '","setForecast":"',
            vm.toString(p.hSet)
        );
        string memory b = string.concat(
            '","forecastAck":"',
            vm.toString(p.hAck),
            '","ackStatus":',
            vm.toString(p.ackStatus),
            ',"rrPoked":"',
            vm.toString(p.hPoke),
            '","requestId":',
            vm.toString(p.requestId),
            ',"rebalanceProcessed":"',
            vm.toString(p.hRun),
            '","runStatus":',
            p.hRun == bytes32(0) ? "null" : _jStr(_statusName(p.runStatus))
        );
        return
            string.concat(a, b, ',"movedWei":"', vm.toString(p.moved), '","chain":"', vm.toString(_chainHash(p)), '"}');
    }

    /// @dev Runs of vault B as JSON: every run (`all`), or only the J6 scan's (TRIM need > 0 and the plans differ), or
    /// only those whose plans differ (`diffsOnly`).
    function _runsJson(bool scanOnly, bool diffsOnly) internal view returns (string memory s) {
        s = "[";
        bool first = true;
        for (uint256 i; i < runs.length; ++i) {
            if (scanOnly && !_inScan(i)) continue;
            if (diffsOnly && !_differs(i)) continue;
            s = string.concat(s, first ? "" : ",", _runJson(i));
            first = false;
        }
        s = string.concat(s, "]");
    }

    function _runJson(uint256 i) internal view returns (string memory) {
        Run storage r = runs[i];
        string memory head = string.concat(
            '{"t":',
            vm.toString(r.t),
            ',"tick":',
            vm.toString(r.tick),
            ',"sourceTick":',
            vm.toString(offset + r.tick),
            ',"requestId":',
            vm.toString(r.requestId),
            ',"status":',
            _jStr(_statusName(r.status)),
            ',"by":',
            r.byForesight ? '"foresight"' : '"team"',
            ',"movedWei":"',
            vm.toString(r.moved),
            '","storeRead":',
            _jStr(_storeReadName(r.storeRead))
        );
        if (r.explained.length == 0) return string.concat(head, "}");
        (ForesightStrategy.Trace memory tr, ForesightStrategy.MarketDiff[] memory d) =
            abi.decode(r.explained, (ForesightStrategy.Trace, ForesightStrategy.MarketDiff[]));
        return string.concat(head, _traceJson(tr), ',"markets":', _diffsJson(d), "}");
    }

    function _traceJson(ForesightStrategy.Trace memory tr) internal pure returns (string memory) {
        string memory a = string.concat(
            ',"outcome":',
            _jStr(_outcomeName(tr.outcome)),
            ',"preposition":',
            tr.preposition ? "true" : "false",
            ',"repaired":',
            tr.repaired ? "true" : "false",
            ',"forecastEpoch":',
            vm.toString(tr.header.epoch),
            ',"forecastFlags":',
            vm.toString(tr.header.flags)
        );
        return string.concat(
            a,
            ',"floorWei":"',
            vm.toString(tr.floor),
            '","withdrawableBotWei":"',
            vm.toString(tr.withdrawableBot),
            '","withdrawableForesightWei":"',
            vm.toString(tr.withdrawableForesight),
            '","needWei":"',
            vm.toString(tr.need),
            '","trimmedWei":"',
            vm.toString(tr.trimmed),
            '","addedWei":"',
            vm.toString(tr.added),
            '"'
        );
    }

    function _diffsJson(ForesightStrategy.MarketDiff[] memory d) internal view returns (string memory s) {
        s = "[";
        for (uint256 i; i < d.length; ++i) {
            s = string.concat(
                s,
                i == 0 ? "" : ",",
                string.concat(
                    '{"market":',
                    _jStr(_roleOfClone(d[i].id)),
                    ',"q90":',
                    _dec(d[i].q90, 1e18, 6),
                    ',"botAllocatedWei":"',
                    vm.toString(d[i].botAllocated),
                    '","foresightAllocatedWei":"',
                    vm.toString(d[i].foresightAllocated)
                ),
                string.concat(
                    '","botDeallocatedWei":"',
                    vm.toString(d[i].botDeallocated),
                    '","foresightDeallocatedWei":"',
                    vm.toString(d[i].foresightDeallocated),
                    '"}'
                )
            );
        }
        s = string.concat(s, "]");
    }

    /// @dev The hero market (the series' market): the one whose utilization peaked highest over the window (L on ties).
    function _heroRole() internal view returns (uint256 best) {
        best = 2;
        uint256 top;
        for (uint256 i; i < hPeak.length; ++i) {
            if (hPeak[i][2] > top) top = hPeak[i][2];
        }
        for (uint256 r; r < 2; ++r) {
            for (uint256 i; i < hPeak.length; ++i) {
                if (hPeak[i][r] > top) (top, best) = (hPeak[i][r], r);
            }
        }
    }

    /// @dev "L (wstETH/WETH 94.5)" from the tape's manifest.
    function _marketName(uint256 r) internal view returns (string memory) {
        string memory j = vm.readFile(string.concat(_tapeDirOrFixture(), "/manifest.json"));
        string memory p = string.concat(".markets[", vm.toString(r), "]");
        address coll = vm.parseJsonAddress(j, string.concat(p, ".collateralToken"));
        address loan = vm.parseJsonAddress(j, string.concat(p, ".loanToken"));
        uint256 lltv = vm.parseJsonUint(j, string.concat(p, ".lltv"));
        return string.concat(_roleName(r), " (", _symbol(coll), "/", _symbol(loan), " ", _dec(lltv, 1e16, 1), ")");
    }

    function _symbol(address a) internal pure returns (string memory) {
        if (a == 0x7f39C581F595B53c5cb19bD0b3f8dA6c935E2Ca0) return "wstETH";
        if (a == 0xCd5fE23C85820F7B72D0926FC9b05b43E359b7ee) return "weETH";
        if (a == 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2) return "WETH";
        return vm.toString(a);
    }

    /// @dev Q15 lane values as the store would receive them, min(lane, 1), in signed bp: (a - b) x 1e4 / 2^15.
    function _bp(uint256 a, uint256 b) internal pure returns (string memory) {
        int256 d = int256(a > Q15_ONE ? Q15_ONE : a) - int256(b > Q15_ONE ? Q15_ONE : b);
        return _sdec(d * 10_000, Q15_ONE, 2);
    }

    /// @dev The hero series (app/src/lib/site-data.ts HeroSeries; app/README.md "The hero chart's input").
    function _heroJson(string memory label) internal view returns (string memory) {
        uint256 r = _heroRole();
        string memory head =
            string.concat('{"label":', _jStr(label), ',"venue":"Foundry","market":', _jStr(_marketName(r)));
        return string.concat(
            head,
            _heroSeries(r),
            ',"gate":',
            _gateJson(),
            ',"runs":',
            _heroRunsJson(),
            ',"withdrawals":',
            _withdrawalsJson(r),
            ',"markers":',
            _markersJson(r),
            "}"
        );
    }

    function _heroSeries(uint256 r) internal view returns (string memory) {
        string memory t = "[";
        string memory u = "[";
        string memory q = "[";
        string memory net = "[";
        string memory em = "[";
        for (uint256 i; i < hT.length; ++i) {
            string memory c = i == 0 ? "" : ",";
            t = string.concat(t, c, vm.toString(hT[i]));
            u = string.concat(u, c, _dec(hPeak[i][r] > 1e18 ? 1e18 : hPeak[i][r], 1e18, 6));
            uint256 e = hEns[i][r];
            q = string.concat(q, c, _dec(e > Q15_ONE ? Q15_ONE : e, Q15_ONE, 6));
            net = string.concat(net, c, hNoNet[i][r] == NONE ? "null" : _bp(e, hNoNet[i][r]));
            em = string.concat(em, c, _bp(e, hCp1[i][r]));
        }
        return
            string.concat(',"t":', t, '],"uPeak":', u, '],"q90":', q, '],"netBp":', net, '],"ensMinusRuleBp":', em, "]");
    }

    /// @dev Intervals of ticks after whose hop B FR-LAB's tier was CALIBRATED or above, [first, last] tick times.
    function _gateJson() internal view returns (string memory s) {
        s = "[";
        bool first = true;
        uint256 i;
        while (i < hT.length) {
            if (hTier[i] < FR.TIER_CALIBRATED) {
                ++i;
                continue;
            }
            uint256 j = i;
            while (j + 1 < hT.length && hTier[j + 1] >= FR.TIER_CALIBRATED) {
                ++j;
            }
            uint256 end = j + 1 < hT.length ? hT[j + 1] : hT[j];
            s = string.concat(s, first ? "" : ",", "[", vm.toString(hT[i]), ",", vm.toString(end), "]");
            first = false;
            i = j + 1;
        }
        s = string.concat(s, "]");
    }

    function _heroRunsJson() internal view returns (string memory s) {
        s = "[";
        for (uint256 i; i < runs.length; ++i) {
            s = string.concat(
                s,
                i == 0 ? "" : ",",
                '{"t":',
                vm.toString(runs[i].t),
                ',"by":',
                runs[i].byForesight ? '"foresight"}' : '"team"}'
            );
        }
        s = string.concat(s, "]");
    }

    function _withdrawalsJson(uint256 r) internal view returns (string memory s) {
        s = "[";
        bool first = true;
        for (uint256 i; i < wT.length; ++i) {
            if (wRole[i] != r) continue;
            s = string.concat(
                s, first ? "" : ",", '{"t":', vm.toString(wT[i]), ',"eth":', _dec(wAssets[i], 1e18, 4), "}"
            );
            first = false;
        }
        s = string.concat(s, "]");
    }

    /// @dev Named moments, in time order: every tier change of FR-LAB, the first tick the hero market's peak reached
    /// 99%, and the first tick Aave WETH's u reached 99%.
    function _markersJson(uint256 r) internal view returns (string memory s) {
        uint256[] memory ts = new uint256[](tcTick.length + 2);
        string[] memory ls = new string[](tcTick.length + 2);
        uint256 n;
        for (uint256 i; i < tcTick.length; ++i) {
            uint256 t = _timeOfTick(tcTick[i]);
            if (t == 0) continue;
            (ts[n], ls[n]) = (t, string.concat("gate ", _tierName(tcFrom[i]), " -> ", _tierName(tcTo[i])));
            ++n;
        }
        for (uint256 i; i < hT.length; ++i) {
            if (hPeak[i][r] < 0.99e18) continue;
            (ts[n], ls[n]) = (hT[i], string.concat(_roleName(r), " at 99%"));
            ++n;
            break;
        }
        for (uint256 i; i < hT.length; ++i) {
            if (hAaveU[i] == NONE || hAaveU[i] < 0.99e18) continue;
            (ts[n], ls[n]) = (hT[i], "Aave WETH at 99%");
            ++n;
            break;
        }
        for (uint256 i = 1; i < n; ++i) {
            for (uint256 j = i; j > 0 && ts[j - 1] > ts[j]; --j) {
                (ts[j - 1], ts[j]) = (ts[j], ts[j - 1]);
                (ls[j - 1], ls[j]) = (ls[j], ls[j - 1]);
            }
        }
        s = "[";
        for (uint256 i; i < n; ++i) {
            s = string.concat(s, i == 0 ? "" : ",", '{"t":', vm.toString(ts[i]), ',"label":', _jStr(ls[i]), "}");
        }
        s = string.concat(s, "]");
    }

    function _timeOfTick(uint256 k) internal view returns (uint256) {
        for (uint256 i; i < hTick.length; ++i) {
            if (hTick[i] == k) return hT[i];
        }
        return 0;
    }

    function _lreactJson() internal view returns (string memory) {
        string[3] memory names = ["frLab", "rrA", "rrB"];
        string memory s = "{";
        uint256 total;
        for (uint256 k; k < 3; ++k) {
            uint256 f = _feeOf(k);
            total += f;
            s = string.concat(
                s,
                k == 0 ? "" : ",",
                '"',
                names[k],
                '":{"reactions":',
                vm.toString(_reactions(k)),
                ',"lREACT":',
                _dec(f, 1e18, 4),
                ',"byClass":',
                _classesJson(k),
                k == 0 ? _labSurchargesJson() : "",
                "}"
            );
        }
        return string.concat(
            s,
            ',"totalLREACT":',
            _dec(total, 1e18, 4),
            ',"rrClassMismatch":',
            vm.toString(rrMismatch),
            ',"feeRule":"spec-v1.2 9.3: 100 gwei x (gas + 100k) per reaction; FR gas from spec-v1.2 9.1, phase F column ',
            "(b74985d): hop A 277,357, hop B 207,411 (with a publish 236,560, +29,149; with a gate-open publish 241,758, ",
            "+34,347), hop C 175,765, Morpho event 71,491 (AccrueInterest 42,822), Aave 27,882, ack 27,367 (with a poke ",
            "92,746, +65,379, RR-B's part of the poke included); the surcharges once per PublishRequested (by its ",
            "FLAG_GATE_OPEN) and per RRPoked; any other FR reaction at an ",
            "assumed 50,000 (not measured). Each team RR reaction classed by what it did, at test/e2e/RRGas.t.sol's ",
            "measured gas (phase F): flow that sends 46,048, marks dirty 13,288, dust 5,522; ack 20,928, after a timeout ",
            "26,228 (a late ack, not measured, as 26,228), repeated 10,002, an ack that resends (not measured) 78,901; ",
            "Cron1000 idle 17,268, dirty within the gap 17,769, request in flight 19,996, sends 51,334, timeout and resend ",
            '78,901. An estimate, not a measurement of this window."}'
        );
    }

    /// @dev FR-LAB's surcharges over its reaction classes: the publishes (those with FLAG_GATE_OPEN apart) and pokes.
    function _labSurchargesJson() internal view returns (string memory) {
        return string.concat(
            ',"surcharges":{"publishes":',
            vm.toString(labPublishes),
            ',"gateOpenPublishes":',
            vm.toString(labGateOpenPublishes),
            ',"pokes":',
            vm.toString(labPokes),
            "}"
        );
    }

    function _classesJson(uint256 k) internal view returns (string memory) {
        if (k != 0) return _rrClassesJson(k - 1);
        uint256[RX_N] memory c = rx;
        string memory a = string.concat(
            '{"hopA":',
            vm.toString(c[RX_HOP_A]),
            ',"hopB":',
            vm.toString(c[RX_HOP_B]),
            ',"hopC":',
            vm.toString(c[RX_HOP_C]),
            ',"morpho":',
            vm.toString(c[RX_MORPHO]),
            ',"accrueInterest":',
            vm.toString(c[RX_ACCRUE])
        );
        return string.concat(
            a,
            ',"aave":',
            vm.toString(c[RX_AAVE]),
            ',"acks":',
            vm.toString(c[RX_ACK]),
            ',"cron":',
            vm.toString(c[RX_CRON]),
            ',"other":',
            vm.toString(c[RX_OTHER]),
            "}"
        );
    }

    function _rrClassesJson(uint256 x) internal view returns (string memory) {
        uint256[RR_N] memory c = rrx[x];
        string memory a = string.concat(
            '{"flowSend":',
            vm.toString(c[RR_FLOW_SEND]),
            ',"flowMark":',
            vm.toString(c[RR_FLOW_MARK]),
            ',"flowDust":',
            vm.toString(c[RR_FLOW_DUST]),
            ',"ack":',
            vm.toString(c[RR_ACK]),
            ',"ackAfterTimeout":',
            vm.toString(c[RR_ACK_AFTER_TIMEOUT]),
            ',"ackLate":',
            vm.toString(c[RR_ACK_LATE]),
            ',"ackSend":',
            vm.toString(c[RR_ACK_SEND])
        );
        string memory b = string.concat(
            ',"ackIgnored":',
            vm.toString(c[RR_ACK_IGNORED]),
            ',"cronIdle":',
            vm.toString(c[RR_CRON_IDLE]),
            ',"cronDirty":',
            vm.toString(c[RR_CRON_DIRTY]),
            ',"cronInFlight":',
            vm.toString(c[RR_CRON_IN_FLIGHT]),
            ',"cronSend":',
            vm.toString(c[RR_CRON_SEND]),
            ',"cronTimeout":',
            vm.toString(c[RR_CRON_TIMEOUT]),
            ',"other":',
            vm.toString(c[RR_OTHER]),
            "}"
        );
        return string.concat(a, b);
    }

    function _gateJsonTicks() internal view returns (string memory) {
        return string.concat(
            '{"sourceTicks":[347,358,367],"tierAfter":[',
            vm.toString(tierAt[0]),
            ",",
            vm.toString(tierAt[1]),
            ",",
            vm.toString(tierAt[2]),
            '],"note":"FR-LAB tier after each source tick (0 CLOSED, 1 CALIBRATED, 2 EARNED; 255 = not in the window)"}'
        );
    }

    function _tierChangesJson() internal view returns (string memory s) {
        s = "[";
        for (uint256 i; i < tcTick.length; ++i) {
            s = string.concat(
                s,
                i == 0 ? "" : ",",
                '{"sourceTick":',
                vm.toString(offset + tcTick[i]),
                ',"from":',
                vm.toString(tcFrom[i]),
                ',"to":',
                vm.toString(tcTo[i]),
                ',"reason":',
                vm.toString(tcReason[i]),
                "}"
            );
        }
        s = string.concat(s, "]");
    }

    function _armJson(uint8 arm, uint256[6] storage st) internal view returns (string memory) {
        ExperimentMeter.Report memory x = meter.report(arm);
        string memory a = string.concat(
            '{"requests":',
            vm.toString(x.requests),
            ',"served":',
            vm.toString(x.served),
            ',"firstTryFailures":',
            vm.toString(x.firstTryFailures),
            ',"stuckSeconds":',
            vm.toString(x.stuckSeconds),
            ',"exitTimeMaxSeconds":',
            vm.toString(x.exitTimeMax),
            ',"idleBps":',
            vm.toString(x.idleBps),
            ',"withdrawableBps":',
            vm.toString(x.withdrawableBps)
        );
        return string.concat(
            a,
            ',"runsExecuted":',
            vm.toString(st[0]),
            ',"runsNoOp":',
            vm.toString(st[1]),
            ',"runsCooldown":',
            vm.toString(st[2]),
            ',"runsFailed":',
            vm.toString(st[5]),
            "}"
        );
    }

    /// @dev The window, in words, for notes and labels.
    function _windowWords() internal view returns (string memory) {
        if (bytes(tapeDir).length == 0) {
            return string.concat(
                "the whole synthetic fixture (",
                sourceTape,
                "; not KelpDAO), ticks 1-",
                vm.toString(nTicks),
                ", from ",
                stateFile,
                " (a harness check, not the Mini's window)"
            );
        }
        return string.concat(
            real ? "KelpDAO" : string.concat("the synthetic fixture (", sourceTape, "; not KelpDAO)"),
            " ticks ",
            vm.toString(offset + 1),
            "-",
            vm.toString(offset + nTicks),
            " (",
            _hhmm(open_.fromTime),
            " to ",
            _hhmm(open_.fromTime + nTicks * open_.tickSeconds),
            ") from FR-LAB's state at the end of tick ",
            vm.toString(offset),
            " (",
            stateFile,
            ")"
        );
    }

    /// @dev The fields mini.json and demo.json share: the tape, the window, the installed state, the run's integrity.
    function _headJson(string memory note) internal view returns (string memory) {
        string memory a = string.concat(
            '{"note":',
            _jStr(note),
            ',"sourceTape":',
            _jStr(sourceTape),
            ',"tape":',
            _jStr(open_.label),
            ',"tapeId":"',
            vm.toString(open_.tapeId),
            '","tapeHash":"',
            vm.toString(open_.tapeHash),
            '","hashMatches":',
            driver.runningHash() == open_.tapeHash ? "true" : "false",
            ',"tapeScheduleHash":"',
            vm.toString(driver.scheduleHash())
        );
        string memory b = string.concat(
            '","probeScheduleHash":"',
            vm.toString(probe.scheduleHash()),
            '","openingSourceTick":',
            vm.toString(offset),
            ',"lastSourceTick":',
            vm.toString(offset + nTicks),
            ',"ticks":',
            vm.toString(nTicks),
            ',"itemsPlayed":',
            vm.toString(items),
            ',"reactiveCycles":',
            vm.toString(steps)
        );
        string memory c = string.concat(
            ',"stateFile":',
            _jStr(stateFile),
            ',"stateHash":"',
            vm.toString(fileState),
            '","modelHash":"',
            vm.toString(fileModel),
            '","kind":',
            vm.toString(frLab.core().kind),
            ',"watchClones":false,"topology":"deploy/mini.json (arms = 5): vaults A and B, RR-A (RR-AC on vault A alone) ',
            'and RR-B; no C2, no D, no RR-D, no FR-BASE","frLabTraceHash":"',
            vm.toString(traceHash),
            '","frLabWeightsHash":"',
            vm.toString(frLab.weightsHash()),
            '","frLabTier":',
            vm.toString(frLab.tier().tier),
            ',"frLabReason":',
            vm.toString(frLab.tier().reason)
        );
        return string.concat(a, b, c, ',"gate":', _gateJsonTicks(), ',"tierChanges":', _tierChangesJson());
    }

    function _hhmm(uint256 t) internal pure returns (string memory) {
        uint256 m = (t % 86_400) / 60;
        string memory hh = vm.toString(m / 60);
        string memory mm = vm.toString(m % 60);
        if (bytes(hh).length < 2) hh = string.concat("0", hh);
        if (bytes(mm).length < 2) mm = string.concat("0", mm);
        return string.concat(hh, ":", mm, " UTC");
    }
}

/// @notice `make mini` (build plan P4: the Foundry rehearsal of O4, spec-v1.2 5.5): the Mini's window from mini-state's
/// FR-LAB state under kind DEMO, arms A and B, RRs on `watchMarkets: []` (D34). It writes `MINI_OUT` (default
/// reports/mini/; reports/tmp/ on the fixture):
/// - mini.json: event and reaction counts, FR-LAB's tier at source ticks 347, 358 and 367, an lREACT estimate at
///   spec-v1.2 9.3's fees, the loops, arms A and B (meter and runs), FR-LAB's decoded-event trace hash;
/// - scan.json (J6): every run of vault B where TRIM need > 0 and Foresight's plan differs from the bot's, with the
///   `explain` diff (an empty list is the honest "no difference" row);
/// - fr-lab-trace.jsonl: FR-LAB's decoded events in order (what O4's on-chain trace is compared with).
/// DEMO makes no claims (spec-v1.2 5.5, 11): assertions are about the run's integrity only.
contract MiniRehearsalTest is MiniWindow {
    string internal outDir;

    function setUp() public {
        _setUpWindow(false);
        outDir = vm.envOr("MINI_OUT", _defaultOut("reports/mini/", "mini/"));
        _guardOut(outDir);
        vm.createDir(outDir, true);
        tracePath = string.concat(outDir, "fr-lab-trace.jsonl");
        if (vm.exists(tracePath)) vm.removeFile(tracePath);
        writeTrace = true;
    }

    function test_mini_rehearsal() public {
        _assertInstall();
        _play();
        _assertReplayed();
        assertEq(mixMismatch, 0, "the recomputed mix equals every committed lane 192");
        if (!real) assertEq(rrMismatch, 0, "every RR reaction classed consistently with the RRs' own logs");
        _writeMini();
        _writeScan();
    }

    function _writeMini() internal {
        string memory note = string.concat(
            "make mini: the Foundry rehearsal of the Mini (O4), REPLAY in Foundry, not live; DEMO (kind 2), no claims ",
            "(spec-v1.2 5.5, 11). ",
            _windowWords(),
            ", installed setKind(2, true) -> initState -> lockConfig. Arms A (team Equalize, RR-A) and B ",
            "(ForesightStrategy, RR-B owned by FR-LAB); the RRs run the team's shipped watchMarkets: [] (spec D34). ",
            "lREACT is an estimate at spec-v1.2 9.3's fees, not a measurement. frLabTraceHash chains FR-LAB's decoded ",
            "events (topics and data; AckReceived's landedAtMs and latencyBlocks left out): fr-lab-trace.jsonl lists them."
        );
        string memory json = string.concat(
            _headJson(note),
            ',"events":',
            _eventsJson(),
            ',"lREACT":',
            _lreactJson(),
            ',"armA":',
            _armJson(ARM_A, runsA),
            ',"armB":',
            _armJson(ARM_B, runsB),
            ',"runsB":',
            vm.toString(runs.length),
            ',"scanRuns":',
            vm.toString(_scanCount()),
            ',"loops":',
            _loopsJson(),
            "}"
        );
        vm.writeJson(json, string.concat(outDir, "mini.json"));

        console2.log("=== make mini: Foundry rehearsal of the Mini (REPLAY in Foundry, not live; DEMO, no claims) ===");
        console2.log(string.concat("tape: ", open_.label));
        console2.log(_windowWords());
        console2.log("items / reactive cycles:", items, steps);
        console2.log(
            string.concat(
                "FR-LAB tier after source ticks 347 / 358 / 367 (255 = not in the window): ",
                vm.toString(tierAt[0]),
                " / ",
                vm.toString(tierAt[1]),
                " / ",
                vm.toString(tierAt[2])
            )
        );
        console2.log(
            string.concat(
                "FR-LAB: publishes ",
                vm.toString(labPublishes),
                ", pokes ",
                vm.toString(labPokes),
                ", skipped pokes ",
                vm.toString(labSkips),
                ", tier changes ",
                vm.toString(tcTick.length),
                "; loops with a poke ",
                vm.toString(_pokedLoops())
            )
        );
        console2.log("reactions FR-LAB / RR-A / RR-B:", _reactions(0), _reactions(1), _reactions(2));
        console2.log(
            string.concat(
                "lREACT estimate (spec-v1.2 9.3 fees): FR-LAB ",
                _dec(_feeOf(0), 1e18, 3),
                ", RR-A ",
                _dec(_feeOf(1), 1e18, 3),
                ", RR-B ",
                _dec(_feeOf(2), 1e18, 3)
            )
        );
        console2.log("vault B runs / in the J6 scan:", runs.length, _scanCount());
        console2.log("FR-LAB decoded-event trace hash:");
        console2.logBytes32(traceHash);
        console2.log("wrote", string.concat(outDir, "mini.json, scan.json, fr-lab-trace.jsonl"));
    }

    function _eventsJson() internal view returns (string memory) {
        string memory a = string.concat(
            '{"Committed":',
            vm.toString(labEvents[TOPIC_COMMITTED]),
            ',"Scored":',
            vm.toString(labEvents[keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)")]),
            ',"EnsembleStep":',
            vm.toString(labEvents[keccak256("EnsembleStep(uint64,uint256[])")]),
            ',"TrainStep":',
            vm.toString(labEvents[keccak256("TrainStep(uint64,uint8,bytes32)")]),
            ',"TierChanged":',
            vm.toString(labEvents[TOPIC_TIER_CHANGED])
        );
        string memory b = string.concat(
            ',"PublishRequested":',
            vm.toString(labPublishes),
            ',"AckReceived":',
            vm.toString(labEvents[TOPIC_ACK_RECEIVED]),
            ',"RRPoked":',
            vm.toString(labPokes),
            ',"RRPokeSkipped":',
            vm.toString(labSkips),
            ',"PublishTimedOut":',
            vm.toString(labEvents[I.PublishTimedOut.selector]),
            ',"LearnLost":',
            vm.toString(labEvents[keccak256("LearnLost(uint64)")]),
            ',"ReactFailed":',
            vm.toString(labReactFailed),
            "}"
        );
        return string.concat(a, b);
    }

    function _writeScan() internal {
        uint256 n = _scanCount();
        string memory json = string.concat(
            '{"note":',
            _jStr(
                string.concat(
                    "J6 scan (build plan P4, make mini): every run of vault B where TRIM need > 0 and Foresight's plan ",
                    "differs from the bot's, with explain on that run's snapshot. REPLAY in Foundry, not live; DEMO, no ",
                    "claims. ",
                    _windowWords(),
                    n == 0 ? ". No such run in this window: the honest no-difference row." : "."
                )
            ),
            ',"sourceTape":',
            _jStr(sourceTape),
            ',"runsB":',
            vm.toString(runs.length),
            ',"count":',
            vm.toString(n),
            ',"runs":',
            _runsJson(true, false),
            "}"
        );
        vm.writeJson(json, string.concat(outDir, "scan.json"));
        for (uint256 i; i < runs.length; ++i) {
            if (!_inScan(i)) continue;
            console2.log(string.concat("scan: ", _runJson(i)));
        }
    }
}
