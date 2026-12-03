// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { FR, Core } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { FRConfig } from "../../script/lib/FRConfig.sol";
import { LabStack } from "../e2e/helpers/LabStack.sol";

/// @notice `make warmstart` (spec-v1.2 5.2, D10; build plan P4): july-train replayed through the identical bytecode in
/// Foundry, on the reactive-test-lib engine (the real Omni system contract), by the lab stack `make reproduce` uses
/// (`LabStack`, slot 1 = arm E). Three instances train on it, each from the persistence init of its constructor with the
/// spec-v1.2 3.2 configuration (`deploy/fr-params.json`, the same TierParams for all), under kind 1 (TAPE), in split
/// mode (three hops per tick):
///
/// | Instance | Mode | Writes | Carries (spec-v1.2 5.2) |
/// |---|---|---|---|
/// | FR-LAB | MODEL | `fr-lab.initstate.json` | W, F (= W at the end, `freezeTwin`), V, 7 theta per market, Hedge, freezeBias, coverage board |
/// | FR-BASE | BASELINE | `fr-base.initstate.json` | theta_CP1 per market and its own (CPg's) coverage board |
/// | FR-E | TRIGGER | `fr-e.initstate.json` | theta_CP1 per market; no board |
///
/// After the last tick FR-LAB calls `freezeTwin`; each instance's `exportState()` is written as an InitState file
/// (`FRConfig.writeInit`: `stateHash` = keccak256 of the encoded state, the hash `initState` checks on chain;
/// `modelHash` = keccak256(abi.encode(w, f, v, theta, hedge, freezeBias)), D30). Two normalisations, both from the spec:
/// - the mirrors `tsa`/`tba` and the Aave u are 0 (spec-v1.2 7.7 "lab: 0, the init tick reads the truth": the first tick
///   after `initState` re-reads all three from the TapeTick truth, ForesightTick._init);
/// - FR-E carries no board (`hasBoard` = false, board zero; TRIGGER has no gate).
/// Nothing else is changed: in particular FR-BASE's and FR-E's unused lanes (theta other than CP1, W, F, V) are written
/// as exported, so `initState(file)` then `exportState()` is a fixed point for FR-LAB and FR-BASE.
///
/// Outputs (`WARMSTART_OUT`, default `reports/warmstart/`): the three InitState files; `hashes.json` (the tape's ids and
/// hashes, the parameter hashes `ConfigLocked` will carry, the seed, and per instance `stateHash`, `modelHash`,
/// `weightsHash`; the PREREG section 2 "Warm start" row); `summary.json` (what the warm start ended with: tier, reason
/// and gate evidence per instance, the coverage of the published predictor, every tier change, the 7 theta, the Hedge
/// log-weights and cached weights per market). These numbers inform PREREG F1 and are reported, never tuned on.
/// Everything written is a function of the tape and the bytecode (no time, no path), so two runs give identical files.
///
/// The tape comes from `WARMSTART_TAPE`, a directory written by `script/reproduce/prepare_tape.ts` (`make warmstart`:
/// tape/raw/july-train, `--no-schedule`). Without it the test is skipped: a plain `forge test` never replays july-train.
/// One run, no chunks of state: `initState` is not a continuation (spec-v1.2 7.7), so `make warmstart` replays the whole
/// tape in one test with a raised gas limit, as `make reproduce` does.
contract WarmStartJulyTrain is LabStack {
    /* ---- topics (spec-v1.2 7.8: match by topic0, never by name) ---- */
    bytes32 internal constant TOPIC_SCORED = keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)");
    bytes32 internal constant TOPIC_TIER_CHANGED = keccak256("TierChanged(uint8,uint8,uint8,uint64,uint64,int64)");
    bytes32 internal constant TOPIC_TRAIN_STEP = keccak256("TrainStep(uint64,uint8,bytes32)");
    bytes32 internal constant TOPIC_LABEL_DROPPED = keccak256("LabelDropped(uint64,bytes32,uint8)");
    bytes32 internal constant TOPIC_STRIKE = keccak256("IntegrityStrike(uint64,uint8,uint64)");
    bytes32 internal constant TOPIC_LEARN_LOST = keccak256("LearnLost(uint64)");
    bytes32 internal constant TOPIC_REACT_FAILED = keccak256("ReactFailed(uint8,bytes4)");
    bytes32 internal constant TOPIC_PUBLISH = keccak256("PublishRequested(uint64,uint8,uint32,uint8)");
    bytes32 internal constant TOPIC_POKED = keccak256("RRPoked(uint64)");
    bytes32 internal constant TOPIC_STATE_INITIALIZED = keccak256("StateInitialized(bytes32,bytes32,bytes32)");

    uint256 internal constant N_FR = 3; // 0 FR-LAB, 1 FR-BASE, 2 FR-E

    string internal tapeDir;
    string internal outDir;
    OpenParams internal open_;
    uint256 internal items;
    uint256 internal steps;
    uint256 internal ticksPlayed;

    /* ---- tallies per instance, from the captured logs of every reactive cycle ---- */
    uint256[N_FR] internal nScored;
    uint256[N_FR] internal nCovered;
    uint256[N_FR] internal nOtherKind; // Scored with a kind other than TAPE (must stay 0)
    uint256[N_FR] internal nDropped;
    uint256[N_FR] internal nStrikes;
    uint256[N_FR] internal nLearnLost;
    uint256[N_FR] internal nReactFailed;
    uint256[N_FR] internal nTrainSteps;
    uint256[N_FR] internal nPublishes;
    uint256[N_FR] internal nPokes;
    /// @dev Ticks after whose hop B the instance's tier was CALIBRATED or above.
    uint256[N_FR] internal openTicks;
    /// @dev Every TierChanged, with the tick whose hop B emitted it.
    uint256[][N_FR] internal tcTick;
    uint256[][N_FR] internal tcFrom;
    uint256[][N_FR] internal tcTo;
    uint256[][N_FR] internal tcReason;

    function setUp() public {
        tapeDir = vm.envOr("WARMSTART_TAPE", string(""));
        outDir = vm.envOr("WARMSTART_OUT", string("reports/warmstart/"));
        if (bytes(tapeDir).length == 0) return;
        open_ = abi.decode(vm.parseBytes(vm.trim(vm.readFile(string.concat(tapeDir, "/chunks/open.hex")))), (OpenParams));
        StackConfig memory c;
        c.tapeId = open_.tapeId;
        c.marketIds = open_.marketIds;
        c.startTime = open_.fromTime - 10 minutes;
        c.armE = true; // slot 1 = arm E: FR-E (TRIGGER) is deployed and wired like the lab's
        // kind 0: the deployment's kind (TAPE, 1) and a fresh board; no initState (the persistence init); no lock.
        _deployStack(c);
    }

    /// The warm start. Its assertions are about the run's integrity, never about what the instances learned.
    function test_warmStart_julyTrain() public {
        vm.skip(bytes(tapeDir).length == 0, "WARMSTART_TAPE unset: `make warmstart` prepares july-train and runs this");
        assertEq(_core(frLab).kind, T.KIND_TAPE);

        _now(open_.fromTime);
        OpenParams memory op = open_;
        op.flags = F.FLAGS_DEFAULT;
        vm.prank(operator);
        driver.openTape(op);
        _settle();
        _tally();

        uint256 n = vm.parseJsonUint(vm.readFile(string.concat(tapeDir, "/chunks/index.json")), ".chunks");
        for (uint256 i; i < n; ++i) {
            this.playChunk(i);
        }
        vm.prank(operator);
        driver.closeTape();
        _settle();
        _tally();

        // Integrity of the replay.
        uint256 nTicks = vm.parseJsonUint(vm.readFile(string.concat(tapeDir, "/chunks/index.json")), ".ticks");
        assertEq(driver.runningHash(), open_.tapeHash, "every log of the tape was replayed");
        assertEq(driver.scheduleHash(), _expectedSchedule(), "every TapeTick truth and frame time of the tape was replayed");
        assertEq(ticksPlayed, nTicks, "every tick was played");
        ForesightReactive[N_FR] memory frs = _frs();
        for (uint256 k; k < N_FR; ++k) {
            assertEq(_core(frs[k]).lastTick, nTicks, "every instance reached the last tick");
            assertEq(_core(frs[k]).pendingB, 0, "no hop pending at the end");
            assertEq(nReactFailed[k], 0, "no FR handler failed");
            assertEq(nLearnLost[k], 0, "no hop C lost");
            assertEq(nOtherKind[k], 0, "every label scored under kind 1 (TAPE)");
            assertGt(nScored[k], 0, "labels were scored");
        }
        assertGt(nTrainSteps[0], 0, "FR-LAB trained");
        assertEq(tcTick[2].length, 0, "FR-E (TRIGGER) never changes tier");

        // End of the warm-up: FROZEN := the end-of-warm-up model (spec-v1.2 3.6, 5.2).
        frLab.freezeTwin();

        _writeOutputs(nTicks);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 PLAYBACK                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev One chunk of the tape, in its own call frame (memory is released on return).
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

    /// @dev Every group of items with the same tape time is one TapeDriver call (one Base block), followed by every
    /// reaction and callback it causes (the same playback as `make reproduce`).
    function stepGroup(Frame[] calldata fs, Tick[] calldata ts, uint256 time) external {
        require(msg.sender == address(this));
        _step(fs, ts, time);
        _tally();
        items += fs.length + ts.length;
        ++steps;
        if (ts.length != 0) {
            ticksPlayed += ts.length;
            ForesightReactive[N_FR] memory frs = _frs();
            for (uint256 k; k < N_FR; ++k) {
                if (_core(frs[k]).tier >= FR.TIER_CALIBRATED) ++openTicks[k];
            }
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 TALLIES                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _frs() internal view returns (ForesightReactive[N_FR] memory) {
        return [frLab, frBase, frE];
    }

    function _tally() internal {
        uint256 n = _env.capturedLogs.length;
        for (uint256 i; i < n; ++i) {
            Vm.Log storage l = _env.capturedLogs[i];
            if (l.topics.length == 0) continue;
            address e = l.emitter;
            uint256 k = e == address(frLab) ? 0 : e == address(frBase) ? 1 : e == address(frE) ? 2 : N_FR;
            if (k == N_FR) continue;
            bytes32 t0 = l.topics[0];
            if (t0 == TOPIC_SCORED) {
                (uint8 kind,,, bool cov) = abi.decode(l.data, (uint8, uint64, uint256, bool));
                ++nScored[k];
                if (cov) ++nCovered[k];
                if (kind != T.KIND_TAPE) ++nOtherKind[k];
            } else if (t0 == TOPIC_TIER_CHANGED) {
                (uint8 from, uint8 to, uint8 reason,,,) = abi.decode(l.data, (uint8, uint8, uint8, uint64, uint64, int64));
                // Hop B of tick T emits it inside the step that played tick T: the instance's lastTick is T.
                tcTick[k].push(_core(_frs()[k]).lastTick);
                tcFrom[k].push(from);
                tcTo[k].push(to);
                tcReason[k].push(reason);
            } else if (t0 == TOPIC_TRAIN_STEP) {
                ++nTrainSteps[k];
            } else if (t0 == TOPIC_LABEL_DROPPED) {
                ++nDropped[k];
            } else if (t0 == TOPIC_STRIKE) {
                ++nStrikes[k];
            } else if (t0 == TOPIC_LEARN_LOST) {
                ++nLearnLost[k];
            } else if (t0 == TOPIC_REACT_FAILED) {
                ++nReactFailed[k];
            } else if (t0 == TOPIC_PUBLISH) {
                ++nPublishes[k];
            } else if (t0 == TOPIC_POKED) {
                ++nPokes[k];
            }
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 OUTPUTS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _names() internal pure returns (string[N_FR] memory) {
        return ["fr-lab", "fr-base", "fr-e"];
    }

    function _keys() internal pure returns (string[N_FR] memory) {
        return ["frLab", "frBase", "frE"];
    }

    function _writeOutputs(uint256 nTicks) internal {
        vm.createDir(outDir, true);
        ForesightReactive[N_FR] memory frs = _frs();
        uint8[N_FR] memory modes = [FR.MODE_MODEL, FR.MODE_BASELINE, FR.MODE_TRIGGER];
        bytes32[N_FR] memory sh;
        bytes32[N_FR] memory mh;
        I.InitState[N_FR] memory sts;

        // The summary first, from the live state after the freeze (the installs below change it).
        _writeSummary(nTicks);

        for (uint256 k; k < N_FR; ++k) {
            I.InitState memory st = frs[k].exportState();
            assertEq(keccak256(abi.encode(st.w)), frs[k].weightsHash(), "exported W is the instance's");
            st.tsa = [uint128(0), 0, 0, 0];
            st.tba = [uint128(0), 0, 0, 0];
            st.aaveUQ24 = 0;
            if (modes[k] == FR.MODE_TRIGGER) {
                st.hasBoard = false;
                delete st.board;
            }
            string memory path = string.concat(outDir, _names()[k], ".initstate.json");
            sh[k] = FRConfig.writeInit(path, _names()[k], modes[k], st);
            (bytes32 h, bytes32 m, I.InitState memory back) = FRConfig.loadInit(path);
            assertEq(h, sh[k], "the file reads back with its stateHash");
            assertEq(h, keccak256(abi.encode(st)));
            // modelHash = keccak256 of InitState's model fields (D30), computed here independently of FRConfig.
            assertEq(m, keccak256(abi.encode(st.w, st.f, st.v, st.theta, st.hedge, st.freezeBias)), "modelHash");
            assertEq(keccak256(abi.encode(back)), h);
            mh[k] = m;
            sts[k] = st;
        }
        assertTrue(sts[0].freezeBias, "FR-LAB: head bias frozen at the end of the warm-up");
        assertEq(keccak256(abi.encode(sts[0].f)), keccak256(abi.encode(sts[0].w)), "FR-LAB: F = W after freezeTwin");
        assertTrue(sts[0].hasBoard && sts[1].hasBoard && !sts[2].hasBoard);

        _writeHashes(nTicks, sh, mh, sts);

        // The files install: the lab order setKind(3, true) -> initState (spec-v1.2 5.2), StateInitialized carries the
        // files' hashes, and (with a board) exportState right after is the file again.
        for (uint256 k; k < N_FR; ++k) {
            frs[k].setKind(T.KIND_TAPE_TEST, true);
            vm.recordLogs();
            frs[k].initState(sh[k], sts[k]);
            Vm.Log[] memory logs = vm.getRecordedLogs();
            bool seen;
            for (uint256 i; i < logs.length; ++i) {
                if (logs[i].emitter == address(frs[k]) && logs[i].topics[0] == TOPIC_STATE_INITIALIZED) {
                    (bytes32 s1, bytes32 m1, bytes32 w1) = abi.decode(logs[i].data, (bytes32, bytes32, bytes32));
                    assertEq(s1, sh[k], "StateInitialized.stateHash = the file's");
                    assertEq(m1, mh[k], "StateInitialized.modelHash = the file's");
                    assertEq(w1, keccak256(abi.encode(sts[k].w)), "StateInitialized.weightsHash");
                    seen = true;
                }
            }
            assertTrue(seen, "StateInitialized");
            if (sts[k].hasBoard) assertEq(keccak256(abi.encode(frs[k].exportState())), sh[k], "install is a fixed point");
        }
        console2.log("wrote", string.concat(outDir, "{fr-lab,fr-base,fr-e}.initstate.json, hashes.json, summary.json"));
    }

    function _writeHashes(uint256 nTicks, bytes32[N_FR] memory sh, bytes32[N_FR] memory mh, I.InitState[N_FR] memory sts)
        internal
    {
        string memory root = "warmstart-hashes";
        vm.serializeString(
            root,
            "note",
            "make warmstart (spec-v1.2 5.2, D10): july-train replayed in Foundry (reactive-test-lib, identical bytecode), "
            "kind 1, from the persistence init with deploy/fr-params.json; FR-LAB froze its twin at the end. "
            "stateHash = keccak256(abi.encode(InitState)) = initState's expectedHash; modelHash = "
            "keccak256(abi.encode(w, f, v, theta, hedge, freezeBias)) (D30); weightsHash = keccak256(abi.encode(w)). "
            "REPLAY in Foundry, not live."
        );
        vm.serializeString(root, "tape", open_.label);
        vm.serializeBytes32(root, "tapeId", open_.tapeId);
        vm.serializeBytes32(root, "tapeHash", open_.tapeHash);
        vm.serializeBytes32(root, "tapeScheduleHash", driver.scheduleHash());
        vm.serializeUint(root, "ticks", nTicks);
        vm.serializeString(root, "params", FRConfig.PARAMS);
        vm.serializeBytes32(root, "tierParamsHash", FRConfig.tierParamsHash(FRConfig.PARAMS));
        vm.serializeBytes32(root, "modelParamsHash", FRConfig.modelParamsHash(FRConfig.PARAMS));
        vm.serializeBytes32(root, "seed", frLab.seed());
        string memory json;
        for (uint256 k; k < N_FR; ++k) {
            string memory o = string.concat("warmstart-hashes-", _keys()[k]);
            vm.serializeString(o, "file", string.concat(_names()[k], ".initstate.json"));
            vm.serializeBytes32(o, "stateHash", sh[k]);
            vm.serializeBytes32(o, "modelHash", mh[k]);
            vm.serializeBool(o, "hasBoard", sts[k].hasBoard);
            vm.serializeBool(o, "freezeBias", sts[k].freezeBias);
            string memory obj = vm.serializeBytes32(o, "weightsHash", keccak256(abi.encode(sts[k].w)));
            json = vm.serializeString(root, _keys()[k], obj);
        }
        vm.writeJson(json, string.concat(outDir, "hashes.json"));

        console2.log("=== make warmstart: july-train (REPLAY in Foundry, not live) ===");
        console2.log(string.concat("tape: ", open_.label));
        console2.log("ticks / items / reactive cycles:", nTicks, items, steps);
        for (uint256 k; k < N_FR; ++k) {
            console2.log(string.concat(_keys()[k], " stateHash / modelHash / weightsHash:"));
            console2.logBytes32(sh[k]);
            console2.logBytes32(mh[k]);
            console2.logBytes32(keccak256(abi.encode(sts[k].w)));
        }
    }

    function _writeSummary(uint256 nTicks) internal {
        string memory root = "warmstart-summary";
        vm.serializeString(
            root,
            "note",
            "What the warm start ended with (REPLAY of july-train in Foundry, not live). Reported for PREREG F1, never "
            "tuned on. Q24 values are x * 2^24; Q15 weights are x * 2^15. Tiers: 0 CLOSED, 1 CALIBRATED, 2 EARNED. "
            "Reasons: 0 OK, 1 INTEGRITY, 2 NO_EVIDENCE, 4 MISCALIBRATED, 5 EVIDENCE, 6 EVIDENCE_LOST. Theta order "
            "[ESN, CP1, LIN, FRZ, CP2, CP3, ENS]; Hedge order [CP1, CP2, CP3, ESN, LIN]. A tier change is listed at the "
            "tick whose hop B made it; the tier holds from that tick on."
        );
        vm.serializeString(root, "tape", open_.label);
        vm.serializeUint(root, "ticks", nTicks);
        string memory json;
        ForesightReactive[N_FR] memory frs = _frs();
        for (uint256 k; k < N_FR; ++k) {
            json = vm.serializeString(root, _keys()[k], _instanceJson(k, frs[k]));
        }
        vm.writeJson(json, string.concat(outDir, "summary.json"));
    }

    function _instanceJson(uint256 k, ForesightReactive fr) internal returns (string memory) {
        string memory o = string.concat("warmstart-summary-", _keys()[k]);
        I.TierView memory tv = fr.tier();
        I.ScoreView memory sv = fr.scores();
        Core memory c = _core(fr);
        vm.serializeUint(o, "mode", c.mode);
        vm.serializeUint(o, "kind", c.kind);
        vm.serializeUint(o, "tier", tv.tier);
        vm.serializeUint(o, "reason", tv.reason);
        vm.serializeUint(o, "holdUntil", tv.holdUntil);
        vm.serializeUint(o, "strikes", tv.strikes);
        vm.serializeUint(o, "windowCoverageQ24", tv.coverageQ24);
        vm.serializeUint(o, "windowRatioPubOverCp1Q24", tv.ratioQ24);
        vm.serializeInt(o, "eMinQ24", tv.eMinQ24);
        vm.serializeUint(o, "windowLabels", sv.windowLabels);
        vm.serializeUint(o, "windowCovered", sv.windowCovered);
        vm.serializeUint(o, "boardLabels", sv.nLabels);
        vm.serializeUint(o, "boardDropped", sv.nDropped);
        vm.serializeUint(o, "blocksDone", sv.blocksDone);
        vm.serializeUint(o, "clampHits", sv.clampHits);
        vm.serializeUint(o, "scoredLabels", nScored[k]);
        vm.serializeUint(o, "coveredLabels", nCovered[k]);
        vm.serializeUint(o, "coverageBps", nScored[k] == 0 ? 0 : nCovered[k] * 10_000 / nScored[k]);
        vm.serializeUint(o, "labelsDropped", nDropped[k]);
        vm.serializeUint(o, "integrityStrikes", nStrikes[k]);
        vm.serializeUint(o, "trainSteps", nTrainSteps[k]);
        vm.serializeUint(o, "publishes", nPublishes[k]);
        vm.serializeUint(o, "pokes", nPokes[k]);
        vm.serializeUint(o, "ticksCalibratedOrAbove", openTicks[k]);
        (bool reached, uint256 first, bool earned) = _firstOpen(k);
        vm.serializeBool(o, "reachedCalibrated", reached);
        vm.serializeUint(o, "firstCalibratedTick", first);
        vm.serializeBool(o, "reachedEarned", earned);
        vm.serializeUint(o, "tierChangeTick", tcTick[k]);
        vm.serializeUint(o, "tierChangeFrom", tcFrom[k]);
        vm.serializeUint(o, "tierChangeTo", tcTo[k]);
        vm.serializeUint(o, "tierChangeReason", tcReason[k]);
        vm.serializeBytes32(o, "weightsHash", fr.weightsHash());
        string memory markets;
        string[3] memory roles = ["M1", "M2", "L"];
        for (uint8 m; m < 3; ++m) {
            markets = vm.serializeString(string.concat(o, "-markets"), roles[m], _marketJson(k, m, fr));
        }
        string memory out = vm.serializeString(o, "markets", markets);

        console2.log(
            string.concat(
                _keys()[k],
                ": tier ",
                vm.toString(tv.tier),
                " reason ",
                vm.toString(tv.reason),
                ", window coverage x1e4 ",
                vm.toString(uint256(tv.coverageQ24) * 10_000 >> 24),
                " (",
                vm.toString(sv.windowCovered),
                "/",
                vm.toString(sv.windowLabels),
                "), all scored labels covered x1e4 ",
                vm.toString(nScored[k] == 0 ? 0 : nCovered[k] * 10_000 / nScored[k]),
                " of ",
                vm.toString(nScored[k]),
                ", tier changes ",
                vm.toString(tcTick[k].length),
                ", ticks CALIBRATED+ ",
                vm.toString(openTicks[k]),
                reached ? string.concat(", first CALIBRATED at tick ", vm.toString(first)) : ", never CALIBRATED"
            )
        );
        return out;
    }

    function _marketJson(uint256 k, uint8 m, ForesightReactive fr) internal returns (string memory) {
        string memory o = string.concat("warmstart-summary-", _keys()[k], "-m", vm.toString(m));
        I.SlotView memory s = fr.slotState(m);
        int256[] memory th = new int256[](7);
        for (uint256 i; i < 7; ++i) {
            th[i] = s.thetaQ24[i];
        }
        int256[] memory hv = new int256[](5);
        uint256[] memory mix = new uint256[](5);
        for (uint256 i; i < 5; ++i) {
            hv[i] = s.hedge[i];
            mix[i] = s.mix[i];
        }
        vm.serializeBytes32(o, "marketId", s.config.marketId);
        vm.serializeInt(o, "thetaQ24", th);
        vm.serializeInt(o, "hedgeLogWeightsQ24", hv);
        vm.serializeUint(o, "hedgeMixQ15", mix);
        vm.serializeUint(o, "n", s.n);
        return vm.serializeUint(o, "covered", s.covered);
    }

    /// @dev The first tick at which instance k's tier became CALIBRATED or above, and whether it ever reached EARNED.
    function _firstOpen(uint256 k) internal view returns (bool reached, uint256 first, bool earned) {
        for (uint256 i; i < tcTo[k].length; ++i) {
            if (tcTo[k][i] >= FR.TIER_CALIBRATED && !reached) (reached, first) = (true, tcTick[k][i]);
            if (tcTo[k][i] == FR.TIER_EARNED) earned = true;
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 HELPERS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _pad4(uint256 i) internal pure returns (string memory) {
        bytes memory b = bytes(vm.toString(i));
        while (b.length < 4) {
            b = bytes.concat("0", b);
        }
        return string(b);
    }

    /// @dev The encoder's schedule hash of the replayed tape (encoded.meta.json).
    function _expectedSchedule() internal view returns (bytes32) {
        return vm.parseJsonBytes32(vm.readFile(string.concat(tapeDir, "/encoded.meta.json")), ".scheduleHash");
    }
}
