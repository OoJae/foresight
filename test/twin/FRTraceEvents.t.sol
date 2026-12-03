// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { LabStack } from "../e2e/helpers/LabStack.sol";

/// @notice Event-hash reference for the FR-level twin (spec-v1.2 10, build plan P3): july-train replayed exactly as
/// `make warmstart` replays it (test/integration/WarmStart.t.sol: the same `LabStack`, slot 1 = arm E, kind 1, the
/// persistence init, split ticks), and for each of FR-LAB, FR-BASE and FR-E the logs of the model path folded as
/// h <- keccak256(h || topic0..topicN || data), from h = 0. `twin/warmStart.ts` folds its own logs the same way.
///
/// The model path is the eleven events the twin emits from the tick pipeline: Committed, EnsembleStep, Scored,
/// TierChanged, TrainStep, TickContinue, LabelDropped, IntegrityStrike, MirrorDrift, ReorgSuspected, LearnLost. The
/// window is openTape (TapeTick 0 and its reactions) to the last `advance` call of the tape and its reactions; the
/// wiring before it and `closeTape` after it are outside. Every other FR log in the window is counted, not folded: the
/// publish path (PublishRequested, AckReceived, RRPoked, RRPokeSkipped, PublishTimedOut, ..., the Callback requests)
/// and RebalanceObserved, which the twin does not cover, and ReactFailed, which must stay 0 (the twin does not model
/// the revert reason). After the window: FR-LAB.freezeTwin(), then WarmStart.t.sol's normalised exportState()
/// installed on each instance (setKind(3, true) -> initState -> lockConfig); every FR log of those calls is folded into
/// a second, `install` hash per instance: freezeTwin's LabelDropped(RESET) for each unmatured commitment and
/// TwinFrozen, KindSet, initState's LabelDropped(RESET) (none left on FR-LAB) and SlotsReset and StateInitialized,
/// ConfigLocked.
///
/// Runs only with TWIN_EVENTS=1 (a plain `forge test` / `make test` skips it). Environment:
///   TWIN_EVENTS_TAPE    prepared tape directory (script/reproduce/prepare_tape.ts --no-schedule), default
///                       reports/tmp/p3-july-train
///   TWIN_EVENTS_OUT     the result (JSON), default reports/tmp/p3-events/foundry-events.json; the running hash
///                       after every step that played a tick goes to the same path with .checkpoints.jsonl appended
///   TWIN_EVENTS_DETAIL  optional: every folded log, one JSON line each, while the last tick played is in
///                       [TWIN_EVENTS_FROM, TWIN_EVENTS_TO] (`twin/warmStart.ts --events-detail` writes the same lines)
contract FRTraceEvents is LabStack {
    uint256 internal constant N_FR = 3;
    uint256 internal constant N_EV = 11;

    /// @dev Every event is matched by topic0, the keccak256 of its full signature (spec-v1.2 7.8: never by name or
    /// `.selector`), the same signatures as MODEL_EVENTS in twin/warmStart.ts.
    bytes32 internal constant T_COMMITTED = keccak256("Committed(uint64,uint256[])");
    bytes32 internal constant T_ENSEMBLE_STEP = keccak256("EnsembleStep(uint64,uint256[])");
    bytes32 internal constant T_SCORED = keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)");
    bytes32 internal constant T_TIER_CHANGED = keccak256("TierChanged(uint8,uint8,uint8,uint64,uint64,int64)");
    bytes32 internal constant T_TRAIN_STEP = keccak256("TrainStep(uint64,uint8,bytes32)");
    bytes32 internal constant T_TICK_CONTINUE = keccak256("TickContinue(uint64,uint8,uint256)");
    bytes32 internal constant T_LABEL_DROPPED = keccak256("LabelDropped(uint64,bytes32,uint8)");
    bytes32 internal constant T_STRIKE = keccak256("IntegrityStrike(uint64,uint8,uint64)");
    bytes32 internal constant T_MIRROR_DRIFT = keccak256("MirrorDrift(uint64,bytes32,uint128,uint128,uint128,uint128)");
    bytes32 internal constant T_REORG = keccak256("ReorgSuspected(uint256,uint64,uint32,uint64,uint64)");
    bytes32 internal constant T_LEARN_LOST = keccak256("LearnLost(uint64)");
    bytes32 internal constant T_REACT_FAILED = keccak256("ReactFailed(uint8,bytes4)");
    bytes32 internal constant T_TWIN_FROZEN = keccak256("TwinFrozen(bytes32)");
    bytes32 internal constant T_KIND_SET = keccak256("KindSet(uint8)");
    bytes32 internal constant T_SLOTS_RESET = keccak256("SlotsReset(uint64)");
    bytes32 internal constant T_STATE_INITIALIZED = keccak256("StateInitialized(bytes32,bytes32,bytes32)");
    bytes32 internal constant T_CONFIG_LOCKED = keccak256("ConfigLocked(bytes32,bytes32,bytes32)");

    bool internal on;
    string internal tapeDir;
    string internal outFile;
    string internal cpFile;
    string internal detailFile;
    uint256 internal detailFrom;
    uint256 internal detailTo;
    OpenParams internal open_;

    bool internal inWindow;
    uint256 internal steps;
    uint256 internal ticksPlayed;
    uint256 internal lastTick;

    bytes32[N_FR] internal h;
    uint256[N_FR] internal n;
    uint256[N_EV][N_FR] internal counts;
    uint256[N_FR] internal reactFailed;
    uint256[N_FR] internal notFolded;
    uint256[N_FR] internal afterWindow;
    bytes32[N_FR] internal hInstall;
    uint256[N_FR] internal nInstall;
    string[N_FR] internal installNames;

    function setUp() public {
        on = vm.envOr("TWIN_EVENTS", uint256(0)) == 1;
        if (!on) return;
        tapeDir = vm.envOr("TWIN_EVENTS_TAPE", string("reports/tmp/p3-july-train"));
        outFile = vm.envOr("TWIN_EVENTS_OUT", string("reports/tmp/p3-events/foundry-events.json"));
        cpFile = string.concat(outFile, ".checkpoints.jsonl");
        detailFile = vm.envOr("TWIN_EVENTS_DETAIL", string(""));
        detailFrom = vm.envOr("TWIN_EVENTS_FROM", uint256(0));
        detailTo = vm.envOr("TWIN_EVENTS_TO", uint256(0));
        open_ =
            abi.decode(vm.parseBytes(vm.trim(vm.readFile(string.concat(tapeDir, "/chunks/open.hex")))), (OpenParams));
        StackConfig memory c;
        c.tapeId = open_.tapeId;
        c.marketIds = open_.marketIds;
        c.startTime = open_.fromTime - 10 minutes;
        c.armE = true;
        _deployStack(c);
    }

    function test_twinEvents_julyTrain() public {
        vm.skip(!on, "TWIN_EVENTS unset: the twin's event-hash reference runs only with TWIN_EVENTS=1");
        vm.createDir(_dir(outFile), true);
        vm.writeFile(cpFile, "");
        if (bytes(detailFile).length != 0) {
            vm.createDir(_dir(detailFile), true);
            vm.writeFile(detailFile, "");
        }

        // The window opens with openTape: TapeTick 0 and every reaction it causes (step 0, tick 0).
        _now(open_.fromTime);
        OpenParams memory op = open_;
        op.flags = F.FLAGS_DEFAULT; // as WarmStart.t.sol
        inWindow = true;
        vm.prank(operator);
        driver.openTape(op);
        _settle();
        _fold();
        _checkpoint();

        uint256 nChunks = vm.parseJsonUint(vm.readFile(string.concat(tapeDir, "/chunks/index.json")), ".chunks");
        for (uint256 i; i < nChunks; ++i) {
            this.playChunk(i);
        }
        inWindow = false;

        // As WarmStart.t.sol: closeTape and its reactions (outside the window: no model-path log may come from them).
        vm.prank(operator);
        driver.closeTape();
        _settle();
        _fold();

        uint256 nTicks = vm.parseJsonUint(vm.readFile(string.concat(tapeDir, "/chunks/index.json")), ".ticks");
        assertEq(driver.runningHash(), open_.tapeHash, "every log of the tape was replayed");
        assertEq(ticksPlayed, nTicks, "every tick was played");
        ForesightReactive[N_FR] memory frs = _frs();
        for (uint256 k; k < N_FR; ++k) {
            assertEq(_core(frs[k]).lastTick, nTicks, "every instance reached the last tick");
            assertEq(reactFailed[k], 0, "no FR handler failed");
            assertEq(afterWindow[k], 0, "no model-path log after the window");
        }

        _install(frs);
        _writeResult(nTicks);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 PLAYBACK                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    function playChunk(uint256 i) external {
        require(msg.sender == address(this));
        Tape memory t;
        string memory path = string.concat(tapeDir, "/chunks/", _pad4(i), ".hex");
        (t.frames, t.ticks) = abi.decode(vm.parseBytes(vm.trim(vm.readFile(path))), (Frame[], Tick[]));
        Cursor memory c = Cursor(0, 0);
        while (c.i < t.frames.length || c.k < t.ticks.length) {
            uint256 time = _nextTime(t, c);
            (Frame[] memory fs, Tick[] memory ts) = _group(t, c, time);
            this.stepGroup(fs, ts, time);
        }
    }

    function stepGroup(Frame[] calldata fs, Tick[] calldata ts, uint256 time) external {
        require(msg.sender == address(this));
        ++steps;
        for (uint256 j; j < ts.length; ++j) {
            if (ts[j].tickNo > lastTick) lastTick = ts[j].tickNo;
        }
        _step(fs, ts, time);
        _fold();
        if (ts.length != 0) {
            ticksPlayed += ts.length;
            _checkpoint();
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                   FOLD                                                     */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev Folds the FR logs the last pipeline run captured (each log is captured once, in emission order).
    function _fold() internal {
        uint256 len = _env.capturedLogs.length;
        bool detail = bytes(detailFile).length != 0 && lastTick >= detailFrom && lastTick <= detailTo;
        for (uint256 i; i < len; ++i) {
            Vm.Log storage l = _env.capturedLogs[i];
            uint256 k = _which(l.emitter);
            if (k == N_FR || l.topics.length == 0) continue;
            bytes32 t0 = l.topics[0];
            if (t0 == T_REACT_FAILED) ++reactFailed[k];
            uint256 e = _ev(t0);
            if (e == N_EV) {
                if (inWindow) ++notFolded[k];
                continue;
            }
            if (!inWindow) {
                ++afterWindow[k];
                continue;
            }
            bytes32[] memory tp = l.topics;
            bytes memory d = l.data;
            h[k] = keccak256(abi.encodePacked(h[k], tp, d));
            ++n[k];
            ++counts[k][e];
            if (detail) vm.writeLine(detailFile, _detailLine(k, tp, d));
        }
    }

    function _checkpoint() internal {
        for (uint256 k; k < N_FR; ++k) {
            string memory s = string.concat('{"step":', vm.toString(steps), ',"tick":', vm.toString(lastTick));
            s = string.concat(s, ',"fr":', vm.toString(k), ',"n":', vm.toString(n[k]), ',"h":"');
            vm.writeLine(cpFile, string.concat(s, vm.toString(h[k]), '"}'));
        }
    }

    function _detailLine(uint256 k, bytes32[] memory tp, bytes memory d) internal view returns (string memory s) {
        s = string.concat('{"step":', vm.toString(steps), ',"tick":', vm.toString(lastTick), ',"fr":');
        s = string.concat(s, vm.toString(k), ',"i":', vm.toString(n[k] - 1), ',"topics":[');
        for (uint256 j; j < tp.length; ++j) {
            s = string.concat(s, j == 0 ? '"' : ',"', vm.toString(tp[j]), '"');
        }
        s = string.concat(s, '],"data":"', vm.toString(d), '","h":"', vm.toString(h[k]), '"}');
    }

    /// @dev FR-LAB.freezeTwin(), then WarmStart.t.sol's install of each normalised export on its own instance; every
    /// FR log of those calls goes into the instance's install hash.
    function _install(ForesightReactive[N_FR] memory frs) internal {
        vm.getRecordedLogs(); // drop whatever is left (nothing of FR: the pipeline drained it)
        frLab.freezeTwin();
        _foldInstall(vm.getRecordedLogs());
        uint8[N_FR] memory modes = [FR.MODE_MODEL, FR.MODE_BASELINE, FR.MODE_TRIGGER];
        for (uint256 k; k < N_FR; ++k) {
            I.InitState memory st = frs[k].exportState();
            st.tsa = [uint128(0), 0, 0, 0];
            st.tba = [uint128(0), 0, 0, 0];
            st.aaveUQ24 = 0;
            if (modes[k] == FR.MODE_TRIGGER) {
                st.hasBoard = false;
                delete st.board;
            }
            bytes32 sh = keccak256(abi.encode(st));
            frs[k].setKind(T.KIND_TAPE_TEST, true);
            frs[k].initState(sh, st);
            frs[k].lockConfig();
            _foldInstall(vm.getRecordedLogs());
        }
    }

    function _foldInstall(Vm.Log[] memory logs) internal {
        for (uint256 i; i < logs.length; ++i) {
            uint256 k = _which(logs[i].emitter);
            if (k == N_FR || logs[i].topics.length == 0) continue;
            hInstall[k] = keccak256(abi.encodePacked(hInstall[k], logs[i].topics, logs[i].data));
            ++nInstall[k];
            string memory nm = _installName(logs[i].topics[0]);
            installNames[k] = string.concat(installNames[k], nInstall[k] == 1 ? '"' : ',"', nm, '"');
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  OUTPUT                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _writeResult(uint256 nTicks) internal {
        string memory s = string.concat('{\n  "tapeId": "', vm.toString(open_.tapeId), '",\n  "tapeHash": "');
        s = string.concat(s, vm.toString(open_.tapeHash), '",\n  "ticks": ', vm.toString(nTicks), ",\n  \"steps\": ");
        s = string.concat(s, vm.toString(steps), ',\n  "lastTick": ', vm.toString(lastTick), ',\n  "events": [');
        for (uint256 e; e < N_EV; ++e) {
            s = string.concat(s, e == 0 ? '"' : ', "', _evName(e), '"');
        }
        s = string.concat(s, '],\n  "instances": {');
        string[N_FR] memory keys = ["frLab", "frBase", "frE"];
        for (uint256 k; k < N_FR; ++k) {
            s = string.concat(s, k == 0 ? "\n" : ",\n", '    "', keys[k], '": {"events": ', vm.toString(n[k]));
            s = string.concat(s, ', "hash": "', vm.toString(h[k]), '", "counts": {');
            for (uint256 e; e < N_EV; ++e) {
                s = string.concat(s, e == 0 ? '"' : ', "', _evName(e), '": ', vm.toString(counts[k][e]));
            }
            s = string.concat(s, '}, "reactFailed": ', vm.toString(reactFailed[k]), ', "notFolded": ');
            s = string.concat(s, vm.toString(notFolded[k]), ', "afterWindow": ', vm.toString(afterWindow[k]));
            s = string.concat(s, ', "install": {"events": ', vm.toString(nInstall[k]), ', "hash": "');
            s = string.concat(s, vm.toString(hInstall[k]), '", "names": [', installNames[k], "]}}");
        }
        vm.writeFile(outFile, string.concat(s, "\n  }\n}\n"));
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  HELPERS                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _frs() internal view returns (ForesightReactive[N_FR] memory) {
        return [frLab, frBase, frE];
    }

    function _which(address e) internal view returns (uint256) {
        return e == address(frLab) ? 0 : e == address(frBase) ? 1 : e == address(frE) ? 2 : N_FR;
    }

    /// @dev The model-path events, in the order of the result's `events` and `counts` (N_EV if not one of them).
    function _ev(bytes32 t0) internal pure returns (uint256) {
        if (t0 == T_COMMITTED) return 0;
        if (t0 == T_ENSEMBLE_STEP) return 1;
        if (t0 == T_SCORED) return 2;
        if (t0 == T_TIER_CHANGED) return 3;
        if (t0 == T_TRAIN_STEP) return 4;
        if (t0 == T_TICK_CONTINUE) return 5;
        if (t0 == T_LABEL_DROPPED) return 6;
        if (t0 == T_STRIKE) return 7;
        if (t0 == T_MIRROR_DRIFT) return 8;
        if (t0 == T_REORG) return 9;
        if (t0 == T_LEARN_LOST) return 10;
        return N_EV;
    }

    function _evName(uint256 e) internal pure returns (string memory) {
        string[N_EV] memory names = [
            "Committed",
            "EnsembleStep",
            "Scored",
            "TierChanged",
            "TrainStep",
            "TickContinue",
            "LabelDropped",
            "IntegrityStrike",
            "MirrorDrift",
            "ReorgSuspected",
            "LearnLost"
        ];
        return names[e];
    }

    function _installName(bytes32 t0) internal pure returns (string memory) {
        if (t0 == T_LABEL_DROPPED) return "LabelDropped";
        if (t0 == T_TWIN_FROZEN) return "TwinFrozen";
        if (t0 == T_KIND_SET) return "KindSet";
        if (t0 == T_SLOTS_RESET) return "SlotsReset";
        if (t0 == T_LEARN_LOST) return "LearnLost";
        if (t0 == T_STATE_INITIALIZED) return "StateInitialized";
        if (t0 == T_CONFIG_LOCKED) return "ConfigLocked";
        return vm.toString(t0);
    }

    function _pad4(uint256 i) internal pure returns (string memory) {
        bytes memory b = bytes(vm.toString(i));
        while (b.length < 4) {
            b = bytes.concat("0", b);
        }
        return string(b);
    }

    /// @dev The directory part of a path ("" if none).
    function _dir(string memory p) internal pure returns (string memory) {
        bytes memory b = bytes(p);
        uint256 cut;
        for (uint256 i; i < b.length; ++i) {
            if (b[i] == "/") cut = i;
        }
        bytes memory d = new bytes(cut);
        for (uint256 i; i < cut; ++i) {
            d[i] = b[i];
        }
        return string(d);
    }
}
