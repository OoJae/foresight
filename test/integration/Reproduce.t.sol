// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ExperimentMeter } from "../../src/lab/ExperimentMeter.sol";
import { Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { FRConfig } from "../../script/lib/FRConfig.sol";
import { LabStack } from "../e2e/helpers/LabStack.sol";

/// @notice `make reproduce` v1.2 (spec-v1.2 5.2, 5.4; build plan P4): the lab experiment replayed in Foundry, against
/// the real Omni system contract (reactive-test-lib, omni branch), the team's unmodified RR, allocator and Equalize, real
/// Morpho Blue and Vault V2, and Foresight's FR instances, store and strategy, wired by `LabStack` (the spec section 10
/// runbook). Every FR starts from the warm start (`make warmstart`, `reports/warmstart/*.initstate.json`) in the lab
/// order `setKind(3, true)` -> `initState` (hash-checked) -> `lockConfig`, last (spec-v1.2 5.2 step 4, 7.9):
///
/// | Slot | Run 1 (`ReproduceTest`) | Run 2 (`ReproduceRun2Test`) | Scheduler |
/// |---|---|---|---|
/// | 0 | A: team Equalize | A: team Equalize | RR-AC (team triggers), owned by RevivableLock |
/// | 1 | C2: ForesightStrategy STATIC | E: team Equalize, FR-E (TRIGGER) pokes | run 1: RR-AC; run 2: RR-E, owned by FR-E |
/// | 2 | B: ForesightStrategy FORECAST, FR-LAB | B (same) | RR-B, owned by FR-LAB |
/// | 3 | D: ForesightStrategy FORECAST, FR-BASE | D (same) | RR-D, owned by FR-BASE |
///
/// Every parameter is the documented default (deploy/fr-params.json, the team's example.json in Lasna blocks); the tier
/// gate is **not** relaxed, and the RRs watch their triplet's clone Borrow/Repay/Liquidate (spec D26). The tape comes
/// from `REPRODUCE_TAPE` (a directory written by script/reproduce/prepare_tape.ts) or, without it, the lab's synthetic
/// fixture (tape/fixtures/synthetic, 2 h, with its own redemption schedule). The KelpDAO day runs **only after F1**
/// (PREREG freeze; build plan P4); a plain `forge test` replays the fixture. `REPRODUCE_MAX_ITEMS` stops early
/// (0 = all); `REPRODUCE_WARMSTART` names the warm-start directory (default reports/warmstart/).
///
/// Per run it prints and writes the arm table, R-GATE (spec-v1.2 5.4: every tier change of B's FR-LAB and D's FR-BASE
/// with its tick, and their tier at ticks 347, 358 and 367), the published predictor's coverage and loss sums, FR-LAB's
/// weightsHash, and the installed warm start (ConfigLocked's three hashes per FR). Run 1 writes reports/reproduce.json
/// (`REPRODUCE_OUT`), run 2 reports/reproduce-run2.json (`REPRODUCE_OUT_RUN2`); the fixture writes under reports/tmp/.
/// Run 2's A is reported on its own; E is compared only with run 2's A (build plan P4), so run 2 prints no verdict.
///
/// Every run also writes its FR events, one decoded JSON row each, for P6's analyses (build plan P4, D38's venue
/// numbers): reports/reproduce/events.jsonl (run 1) and events-run2.jsonl (run 2) on a tape (`REPRODUCE_EVENTS`,
/// `REPRODUCE_EVENTS_RUN2`), reports/tmp/reproduce-fixture-events{,-run2}.jsonl on the fixture. Rows: `Committed`,
/// `Scored`, `EnsembleStep`, `TierChanged`, `TrainStep`, `PublishRequested`, `AckReceived`, `RRPoked`, `RRPokeSkipped`
/// and `PublishTimedOut` of FR-LAB, FR-BASE and FR-E, in stream order, each with `run`, `fr`, `cycle` (the reactive
/// cycle that emitted it) and `tick` (the event's own tick where it carries one, else the instance's last tick at the end
/// of that cycle); words and hashes as 0x-prefixed hex, lanes raw (wide, spec-v1.2 7.8: a decoder caps them at 2^15).
abstract contract ReproduceBase is LabStack {
    /* ---- topics (spec-v1.2 7.8: match v1.2 events by topic0) ---- */
    bytes32 internal constant TOPIC_SCORED = keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)");
    bytes32 internal constant TOPIC_TIER_CHANGED = keccak256("TierChanged(uint8,uint8,uint8,uint64,uint64,int64)");
    bytes32 internal constant TOPIC_COMMITTED = keccak256("Committed(uint64,uint256[])");
    bytes32 internal constant TOPIC_ENSEMBLE_STEP = keccak256("EnsembleStep(uint64,uint256[])");
    bytes32 internal constant TOPIC_TRAIN_STEP = keccak256("TrainStep(uint64,uint8,bytes32)");
    bytes32 internal constant TOPIC_STATE_INITIALIZED = keccak256("StateInitialized(bytes32,bytes32,bytes32)");
    bytes32 internal constant TOPIC_CONFIG_LOCKED = keccak256("ConfigLocked(bytes32,bytes32,bytes32)");

    uint256 internal constant N_FR = 3; // 0 FR-LAB, 1 FR-BASE, 2 FR-E (run 2 only)
    /// @dev The store value of a lane: the chain scores min(lane, 2^15) (spec-v1.2 D43, D44).
    uint256 internal constant Q15_ONE = 1 << 15;
    /// @dev Tier "not reached" at an R-GATE tick (the tape ended before it, e.g. the 90-tick fixture).
    uint256 internal constant NOT_REACHED = 255;

    string internal tapeDir; // "" = the synthetic fixture
    /// @dev Where the results go (see the contract notes); a plain `forge test` never overwrites `make reproduce`.
    string internal out;
    string internal warm;
    /// @dev The decoded FR events of this run, one JSON row each (see the contract notes).
    string internal eventsPath;
    uint256 internal eventRows;
    uint256 internal maxItems;
    OpenParams internal open_;
    uint256 internal items;
    uint256 internal steps;

    /* ---- the installed warm start (setUp) ---- */
    bytes32[N_FR] internal fileState;
    /// @dev ConfigLocked (tierParamsHash, modelParamsHash, stateHash) per FR, from the deployment's logs.
    bytes32[3][N_FR] internal locked;
    bool[N_FR] internal seenLock;

    /* ---- tallies, read from the captured logs of every reactive cycle ---- */
    uint32[6][4] internal runs; // [slot][ReactiveAllocator.Status]
    uint32[N_FR] internal publishes;
    uint32[N_FR] internal acks;
    uint32[N_FR] internal pokes;
    uint32[N_FR] internal skips;
    /// @dev RRPokeSkipped reasons (FR.SKIP_*: 1 NOT_SET ... 8 POKE_FAILED), per FR.
    uint32[9][N_FR] internal skipWhy;
    uint32[N_FR] internal timeouts;
    uint32[N_FR] internal reactFailed;
    /// @dev Scored labels: n, covered by the published q90, and 10 x pinball loss sums (WAD), per FR, over the lanes
    /// of the v1.2 committed word: [0] the published lane 192 (FR-LAB: the ensemble ENS; FR-BASE and FR-E: CP1), [1]
    /// CP1 = CPg (208), [2] LIN (224), [3] FRZ (240). Each lane is scored as the chain scores it, min(lane, 2^15), the
    /// store value (spec-v1.2 D44; the committed lanes themselves are on the wide grid up to 65,535, D43).
    uint256[N_FR] internal nScored;
    uint256[N_FR] internal nCovered;
    uint256[4][N_FR] internal loss10;
    /// @dev R-GATE: every TierChanged of FR-LAB [0] and FR-BASE [1] (FR-E's count is [2]: TRIGGER never changes
    /// tier), with the tick whose hop B emitted it; the tier after ticks 347, 358 and 367.
    uint256[][N_FR] internal tcTick;
    uint256[][N_FR] internal tcFrom;
    uint256[][N_FR] internal tcTo;
    uint256[][N_FR] internal tcReason;
    uint256[3][2] internal tierAt;

    /// @dev 1: slots {A, C2, B, D}; 2: slot 1 = E (FR-E TRIGGER + RR-E + allocator-E on the team's Equalize).
    function _run() internal pure virtual returns (uint8);

    function _gateTicks() internal pure returns (uint64[3] memory) {
        return [uint64(347), 358, 367];
    }

    function setUp() public {
        tapeDir = vm.envOr("REPRODUCE_TAPE", string(""));
        maxItems = vm.envOr("REPRODUCE_MAX_ITEMS", uint256(0));
        warm = vm.envOr("REPRODUCE_WARMSTART", string("reports/warmstart/"));
        bool tape = bytes(tapeDir).length != 0;
        out = _run() == 1
            ? vm.envOr(
                "REPRODUCE_OUT", tape ? string("reports/reproduce.json") : string("reports/tmp/reproduce-fixture.json")
            )
            : vm.envOr(
                "REPRODUCE_OUT_RUN2",
                tape ? string("reports/reproduce-run2.json") : string("reports/tmp/reproduce-fixture-run2.json")
            );
        eventsPath = _run() == 1
            ? vm.envOr(
                "REPRODUCE_EVENTS",
                tape ? string("reports/reproduce/events.jsonl") : string("reports/tmp/reproduce-fixture-events.jsonl")
            )
            : vm.envOr(
                "REPRODUCE_EVENTS_RUN2",
                tape
                    ? string("reports/reproduce/events-run2.jsonl")
                    : string("reports/tmp/reproduce-fixture-events-run2.jsonl")
            );
        vm.createDir(_dirOf(eventsPath), true);
        if (vm.exists(eventsPath)) vm.removeFile(eventsPath);
        if (tape) {
            open_ = abi.decode(
                vm.parseBytes(vm.trim(vm.readFile(string.concat(tapeDir, "/chunks/open.hex")))), (OpenParams)
            );
        } else {
            open_ = _loadTape().open;
        }
        for (uint256 k; k < N_FR; ++k) {
            FRConfig.requireInit(_initFile(k), "make warmstart writes it (build plan P4)");
        }
        for (uint256 k; k < 2; ++k) {
            for (uint256 g; g < 3; ++g) {
                tierAt[k][g] = NOT_REACHED;
            }
        }

        StackConfig memory c;
        c.tapeId = open_.tapeId;
        c.marketIds = open_.marketIds;
        c.startTime = open_.fromTime - 10 minutes;
        c.watchClones = true; // spec D26: the team RRs watch their triplet's clone Borrow/Repay/Liquidate
        c.armE = _run() == 2;
        // The warm start, in the lab order: setKind(3, true) -> initState(file) -> lockConfig, last (spec-v1.2 5.2).
        c.kind = T.KIND_TAPE_TEST;
        c.initLab = _initFile(0);
        c.initBase = _initFile(1);
        if (c.armE) c.initE = _initFile(2);
        c.lock = true;
        _deployStack(c);
        _readInstall();
    }

    /// The experiment. Assertions are about the run's integrity, never about which arm does better.
    function test_reproduce_labExperiment() public {
        // The install: every FR runs kind 3 from its warm-start file, locked, as ConfigLocked reports.
        ForesightReactive[N_FR] memory frs = _frs();
        for (uint256 k; k < _nFr(); ++k) {
            assertTrue(seenLock[k], "ConfigLocked");
            assertEq(locked[k][2], fileState[k], "ConfigLocked.stateHash = the warm-start file's");
            assertEq(locked[k][0], FRConfig.tierParamsHash(FRConfig.PARAMS), "the same TierParams everywhere");
            assertEq(locked[k][1], FRConfig.modelParamsHash(FRConfig.PARAMS), "ConfigLocked.modelParamsHash");
            assertEq(frs[k].core().kind, T.KIND_TAPE_TEST, "kind 3 (TAPE_TEST)");
            assertTrue(frs[k].configLocked());
        }

        // Depositor schedule, sealed before the open (its hash is what PREREG commits).
        (uint64[] memory times, uint128[] memory assets) = _schedule();
        vm.startPrank(operator);
        probe.schedule(times, assets);
        probe.seal();
        vm.stopPrank();

        // Open: carve-out seeding, TapeTick 0 (the FRs initialise their mirrors from it).
        _now(open_.fromTime);
        OpenParams memory op = open_;
        op.flags = F.FLAGS_DEFAULT;
        vm.prank(operator);
        driver.openTape(op);
        _settle();
        _tally();

        if (bytes(tapeDir).length != 0) {
            uint256 n = vm.parseJsonUint(vm.readFile(string.concat(tapeDir, "/chunks/index.json")), ".chunks");
            for (uint256 i; i < n && !_done(); ++i) {
                this.playChunk(i);
            }
        } else {
            this.playFixture();
        }
        vm.prank(operator);
        driver.closeTape();
        _settle();
        _tally();

        // Integrity of the run itself.
        bool full = maxItems == 0;
        if (full) assertEq(driver.runningHash(), open_.tapeHash, "every log of the committed tape was replayed");
        // The truth and timing too (review 2026-12): the driver's schedule hash equals the encoder's.
        bytes32 expectedSchedule = _expectedSchedule();
        if (full && expectedSchedule != bytes32(0)) {
            assertEq(
                driver.scheduleHash(), expectedSchedule, "every TapeTick truth and frame time of the tape was replayed"
            );
        }
        for (uint256 k; k < _nFr(); ++k) {
            assertEq(reactFailed[k], 0, "no FR handler failed");
        }
        assertGt(publishes[0], 0, "FR-LAB published");
        assertGt(publishes[1], 0, "FR-BASE published");
        assertEq(tcTick[2].length, 0, "FR-E (TRIGGER) never changes tier");
        assertEq(rrAC.owner(), address(lock), "the team scheduler RR-AC is still locked");

        _report(full);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 INSTALL                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _initFile(uint256 k) internal view returns (string memory) {
        string[N_FR] memory names = ["fr-lab", "fr-base", "fr-e"];
        return string.concat(warm, names[k], ".initstate.json");
    }

    function _nFr() internal view returns (uint256) {
        return address(frE) == address(0) ? 2 : 3;
    }

    function _frs() internal view returns (ForesightReactive[N_FR] memory) {
        return [frLab, frBase, frE];
    }

    function _frIndex(address e) internal view returns (uint256) {
        if (e == address(frLab)) return 0;
        if (e == address(frBase)) return 1;
        if (e != address(0) && e == address(frE)) return 2;
        return N_FR;
    }

    /// @dev The warm-start files' stateHash and each FR's ConfigLocked, from the deployment's captured logs.
    function _readInstall() internal {
        for (uint256 k; k < _nFr(); ++k) {
            (fileState[k],,) = FRConfig.loadInit(_initFile(k));
        }
        uint256 n = _env.capturedLogs.length;
        for (uint256 i; i < n; ++i) {
            Vm.Log storage l = _env.capturedLogs[i];
            if (l.topics.length != 1 || l.topics[0] != TOPIC_CONFIG_LOCKED) continue;
            uint256 k = _frIndex(l.emitter);
            if (k == N_FR) continue;
            (locked[k][0], locked[k][1], locked[k][2]) = abi.decode(l.data, (bytes32, bytes32, bytes32));
            seenLock[k] = true;
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 PLAYBACK                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _done() internal view returns (bool) {
        return maxItems != 0 && items >= maxItems;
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

    /// @dev Every group of items with the same tape time is one TapeDriver call (one Base block), followed by every
    /// reaction and callback it causes.
    function _playAll(Tape memory t) internal {
        Cursor memory c = Cursor(0, 0);
        while ((c.i < t.frames.length || c.k < t.ticks.length) && !_done()) {
            uint256 time = _nextTime(t, c);
            (Frame[] memory fs, Tick[] memory ts) = _group(t, c, time);
            this.stepGroup(fs, ts, time);
        }
    }

    function stepGroup(Frame[] calldata fs, Tick[] calldata ts, uint256 time) external {
        require(msg.sender == address(this));
        _step(fs, ts, time);
        _tally();
        items += fs.length + ts.length;
        ++steps;
        if (ts.length != 0) _readGate();
    }

    /// @dev R-GATE (spec-v1.2 5.4): the tier of FR-LAB and FR-BASE once tick 347, 358 or 367 has run all its hops.
    function _readGate() internal {
        ForesightReactive[2] memory frs = [frLab, frBase];
        uint64[3] memory g = _gateTicks();
        for (uint256 k; k < 2; ++k) {
            uint64 last = frs[k].core().lastTick;
            for (uint256 i; i < 3; ++i) {
                if (last == g[i]) tierAt[k][i] = frs[k].tier().tier;
            }
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 TALLIES                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _tally() internal {
        uint256 n = _env.capturedLogs.length;
        for (uint256 i; i < n; ++i) {
            Vm.Log storage l = _env.capturedLogs[i];
            if (l.topics.length == 0) continue;
            bytes32 t0 = l.topics[0];
            address e = l.emitter;
            if (t0 == TOPIC_REBALANCE_PROCESSED) {
                uint8 slot = _armOf(e, address(uint160(uint256(l.topics[1]))));
                if (slot < 4) ++runs[slot][uint8(uint256(bytes32(l.data)))];
                continue;
            }
            uint256 k = _frIndex(e);
            if (k == N_FR) continue;
            _eventRow(k, l);
            if (t0 == I.PublishRequested.selector) {
                ++publishes[k];
            } else if (t0 == I.AckReceived.selector) {
                ++acks[k];
            } else if (t0 == I.RRPoked.selector) {
                ++pokes[k];
            } else if (t0 == I.RRPokeSkipped.selector) {
                ++skips[k];
                uint256 why = uint256(bytes32(l.data));
                if (why < 9) ++skipWhy[k][why];
            } else if (t0 == I.PublishTimedOut.selector) {
                ++timeouts[k];
            } else if (t0 == I.ReactFailed.selector) {
                ++reactFailed[k];
            } else if (t0 == TOPIC_SCORED) {
                _scored(k, l.data);
            } else if (t0 == TOPIC_TIER_CHANGED) {
                (uint8 from, uint8 to, uint8 reason,,,) =
                    abi.decode(l.data, (uint8, uint8, uint8, uint64, uint64, int64));
                // Hop B of tick T emits it inside the step that played tick T: the instance's lastTick is T.
                tcTick[k].push(_frs()[k].core().lastTick);
                tcFrom[k].push(from);
                tcTo[k].push(to);
                tcReason[k].push(reason);
            }
        }
    }

    /// @dev One decoded JSON row of `eventsPath` for FR `k`'s log `l`, if it is one of the rows the contract notes list.
    function _eventRow(uint256 k, Vm.Log storage l) internal {
        bytes32 t0 = l.topics[0];
        string memory body;
        bool own = l.topics.length > 1; // the tick (or epoch) is topic 1
        uint256 tick = own ? uint256(l.topics[1]) : _frs()[k].core().lastTick;
        if (t0 == TOPIC_COMMITTED || t0 == TOPIC_ENSEMBLE_STEP) {
            body = string.concat(
                t0 == TOPIC_COMMITTED ? '"Committed","committed":' : '"EnsembleStep","hx":',
                _words(abi.decode(l.data, (uint256[])))
            );
        } else if (t0 == TOPIC_SCORED) {
            (uint8 kind, uint64 y, uint256 w2, bool cov) = abi.decode(l.data, (uint8, uint64, uint256, bool));
            body = string.concat(
                '"Scored","slot":',
                vm.toString(uint256(l.topics[2])),
                ',"kind":',
                vm.toString(kind),
                ',"y":',
                vm.toString(y),
                ',"committed":"',
                vm.toString(bytes32(w2)),
                '","covered":',
                cov ? "true" : "false"
            );
        } else if (t0 == TOPIC_TIER_CHANGED) {
            (uint8 from, uint8 to, uint8 reason, uint64 ratio, uint64 coverage, int64 eMin) =
                abi.decode(l.data, (uint8, uint8, uint8, uint64, uint64, int64));
            body = string.concat(
                '"TierChanged","from":',
                vm.toString(from),
                ',"to":',
                vm.toString(to),
                ',"reason":',
                vm.toString(reason),
                ',"ratio":"',
                vm.toString(ratio),
                '","coverage":"',
                vm.toString(coverage),
                '","eMin":"',
                vm.toString(eMin),
                '"'
            );
        } else if (t0 == TOPIC_TRAIN_STEP) {
            (uint8 labels, bytes32 wh) = abi.decode(l.data, (uint8, bytes32));
            body = string.concat('"TrainStep","labels":', vm.toString(labels), ',"weightsHash":"', vm.toString(wh), '"');
        } else {
            body = _publishRow(t0, l);
            if (bytes(body).length == 0) return;
            tick = _frs()[k].core().lastTick; // topic 1 of these is the epoch
        }
        vm.writeLine(
            eventsPath,
            string.concat(
                '{"run":',
                vm.toString(_run()),
                ',"fr":"',
                k == 0 ? "frLab" : k == 1 ? "frBase" : "frE",
                '","cycle":',
                vm.toString(steps),
                ',"tick":',
                vm.toString(tick),
                ',"event":',
                body,
                "}"
            )
        );
        ++eventRows;
    }

    /// @dev The publish path's rows (topic 1 = the publish epoch), or "" for any other event.
    function _publishRow(bytes32 t0, Vm.Log storage l) internal view returns (string memory) {
        string memory ep = string.concat(',"epoch":', vm.toString(uint256(l.topics[1])));
        if (t0 == I.PublishRequested.selector) {
            (uint8 flags, uint32 ttl, uint8 trigger) = abi.decode(l.data, (uint8, uint32, uint8));
            return string.concat(
                '"PublishRequested"',
                ep,
                ',"flags":',
                vm.toString(flags),
                ',"ttl":',
                vm.toString(ttl),
                ',"trigger":',
                vm.toString(trigger)
            );
        }
        if (t0 == I.AckReceived.selector) {
            (uint8 st, uint64 landed, uint64 latency) = abi.decode(l.data, (uint8, uint64, uint64));
            return string.concat(
                '"AckReceived"',
                ep,
                ',"status":',
                vm.toString(st),
                ',"landedAtMs":',
                vm.toString(landed),
                ',"latencyBlocks":',
                vm.toString(latency)
            );
        }
        if (t0 == I.RRPoked.selector) return string.concat('"RRPoked"', ep);
        if (t0 == I.RRPokeSkipped.selector) {
            return string.concat('"RRPokeSkipped"', ep, ',"reason":', vm.toString(uint256(bytes32(l.data))));
        }
        if (t0 == I.PublishTimedOut.selector) {
            return string.concat('"PublishTimedOut"', ep, ',"timeouts":', vm.toString(uint256(bytes32(l.data))));
        }
        return "";
    }

    function _words(uint256[] memory w) internal pure returns (string memory s) {
        s = "[";
        for (uint256 i; i < w.length; ++i) {
            s = string.concat(s, i == 0 ? '"' : ',"', vm.toString(bytes32(w[i])), '"');
        }
        s = string.concat(s, "]");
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

    /// @dev Scored v1.2 (tick, slot | kind, y, committed, covered), spec-v1.2 7.8: the published (192), CP1 (208), LIN
    /// (224) and FRZ (240) lanes of the committed word, each scored as the chain scores it (min(lane, 2^15), D44), Q15
    /// -> WAD; 10 x pinball loss at tau = 0.9.
    function _scored(uint256 k, bytes memory data) internal {
        (, uint64 y, uint256 w2, bool cov) = abi.decode(data, (uint8, uint64, uint256, bool));
        ++nScored[k];
        if (cov) ++nCovered[k];
        loss10[k][0] += _loss10(y, _storeLane(w2, 192));
        loss10[k][1] += _loss10(y, _storeLane(w2, 208));
        loss10[k][2] += _loss10(y, _storeLane(w2, 224));
        loss10[k][3] += _loss10(y, _storeLane(w2, 240));
    }

    /// @dev The lane at `shift` of a committed word, capped at 2^15 (the store value the chain scores, D44), in WAD.
    function _storeLane(uint256 w2, uint256 shift) internal pure returns (uint256) {
        uint256 q = (w2 >> shift) & 0xffff;
        return (q > Q15_ONE ? Q15_ONE : q) * FR.WAD_PER_Q15;
    }

    function _loss10(uint256 y, uint256 q) internal pure returns (uint256) {
        return y >= q ? 9 * (y - q) : q - y;
    }

    /// @dev The slot whose vault ran, if its allocator is the slot's: A and C2 share allocator AC; slot 1 is arm E's
    /// allocator-E when the stack has one (run 2).
    function _armOf(address alloc, address vault) internal view returns (uint8) {
        for (uint8 a; a < 4; ++a) {
            if (vault != address(vaults[a])) continue;
            address want;
            if (a == ARM_A) want = address(allocAC);
            else if (a == 1) want = address(allocE) != address(0) ? address(allocE) : address(allocAC);
            else if (a == ARM_B) want = address(allocB);
            else want = address(allocD);
            return alloc == want ? a : 4;
        }
        return 4;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  REPORT                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _names() internal pure returns (string[4] memory) {
        return _run() == 1
            ? ["A (Equalize)", "C2 (STATIC)", "B (FR-LAB)", "D (FR-BASE)"]
            : ["A (Equalize)", "E (FR-E trigger)", "B (FR-LAB)", "D (FR-BASE)"];
    }

    function _frName(uint256 k) internal pure returns (string memory) {
        return k == 0 ? "FR-LAB" : k == 1 ? "FR-BASE" : "FR-E";
    }

    function _report(bool full) internal {
        string[4] memory names = _names();
        ExperimentMeter.Report[4] memory r;
        for (uint8 a; a < 4; ++a) {
            r[a] = meter.report(a);
        }
        bytes32 wh = frLab.weightsHash();

        console2.log(
            string.concat(
                "=== make reproduce v1.2, run ",
                vm.toString(_run()),
                ": lab experiment from the warm start (REPLAY in Foundry, not live; the tape line names the data) ==="
            )
        );
        console2.log(string.concat("tape: ", open_.label));
        console2.log("tape id / hash:");
        console2.logBytes32(open_.tapeId);
        console2.logBytes32(open_.tapeHash);
        console2.log("items played / reactive cycles / full tape:", items, steps, full);
        console2.log(
            "arm | requests | first-try fails | stuck min | exit max s | idle bps | withdrawable bps | drag 1e-6/yr | ext shortfall wei*s | runs exec/noop/cooldown/failed"
        );
        for (uint8 a; a < 4; ++a) {
            _logArm(names[a], r[a], a);
        }
        if (_run() == 1) {
            (bool bWins, uint8 rival, uint256 stuckB, uint256 stuckRival, uint256 idleB, uint256 idleRival) =
                meter.verdict();
            console2.log("verdict (pre-registered rule): B wins =", bWins);
            console2.log("  rival arm (1 = C2, 3 = D), stuck B s, stuck rival s:", rival, stuckB, stuckRival);
            console2.log("  idle bps B, rival:", idleB, idleRival);
        } else {
            console2.log("run 2: no verdict; E is compared only with this run's A (build plan P4)");
        }
        _logGate();
        for (uint256 k; k < _nFr(); ++k) {
            _logFr(k);
        }
        console2.log(
            "FR-LAB loss ratios x1e4 (store values, D44), published (ENS)/CP1, ENS/LIN, ENS/FRZ:",
            _ratio(0, 1),
            _ratio(0, 2)
        );
        console2.log("  ", _ratio(0, 3));
        console2.log("FR-LAB weightsHash (an on-chain run of this tape must reproduce it):");
        console2.logBytes32(wh);
        console2.log("FR-LAB reservoir seed (BrainSeed):");
        console2.logBytes32(frLab.seed());

        _writeJson(r, names, wh, full);
    }

    function _logGate() internal view {
        for (uint256 k; k < 2; ++k) {
            string memory s = string.concat(
                "R-GATE ",
                _frName(k),
                ": tier at ticks 347 / 358 / 367 (255 = not reached): ",
                vm.toString(tierAt[k][0]),
                " / ",
                vm.toString(tierAt[k][1]),
                " / ",
                vm.toString(tierAt[k][2]),
                "; tier changes (tick from>to reason):"
            );
            for (uint256 i; i < tcTick[k].length; ++i) {
                s = string.concat(
                    s,
                    " ",
                    vm.toString(tcTick[k][i]),
                    " ",
                    vm.toString(tcFrom[k][i]),
                    ">",
                    vm.toString(tcTo[k][i]),
                    " r",
                    vm.toString(tcReason[k][i])
                );
            }
            console2.log(s);
        }
    }

    function _logFr(uint256 k) internal view {
        console2.log(
            string.concat(
                _frName(k),
                ": publishes ",
                vm.toString(publishes[k]),
                ", acks ",
                vm.toString(acks[k]),
                ", pokes ",
                vm.toString(pokes[k]),
                ", skipped pokes ",
                vm.toString(skips[k]),
                ", timeouts ",
                vm.toString(timeouts[k]),
                "; tier ",
                vm.toString(_frs()[k].tier().tier),
                " reason ",
                vm.toString(_frs()[k].tier().reason)
            )
        );
        console2.log(
            string.concat(
                "  skips by reason: in flight ",
                vm.toString(skipWhy[k][FR.SKIP_IN_FLIGHT]),
                ", min gap ",
                vm.toString(skipWhy[k][FR.SKIP_MIN_GAP]),
                ", failures ",
                vm.toString(skipWhy[k][FR.SKIP_FAILURES]),
                ", attempts ",
                vm.toString(skipWhy[k][FR.SKIP_ATTEMPTS]),
                ", other ",
                vm.toString(
                    skipWhy[k][FR.SKIP_NOT_SET] + skipWhy[k][FR.SKIP_READ_FAILED] + skipWhy[k][FR.SKIP_RR_PAUSED]
                        + skipWhy[k][FR.SKIP_POKE_FAILED]
                )
            )
        );
        console2.log(
            string.concat(
                "  scored labels ",
                vm.toString(nScored[k]),
                ", coverage of the published q90 x1e4 ",
                vm.toString(_coverageBps(k))
            )
        );
    }

    function _logArm(string memory name, ExperimentMeter.Report memory x, uint8 a) internal view {
        console2.log(
            string.concat(
                name,
                " | ",
                vm.toString(x.requests),
                " | ",
                vm.toString(x.firstTryFailures),
                " | ",
                vm.toString(x.stuckSeconds / 60),
                " | ",
                vm.toString(x.exitTimeMax),
                " | ",
                vm.toString(x.idleBps),
                " | ",
                vm.toString(x.withdrawableBps),
                " | ",
                vm.toString(x.dragWad / 1e12),
                " | ",
                vm.toString(x.extShortfallSec / 1e18),
                "e18 | ",
                string.concat(
                    vm.toString(runs[a][0]),
                    "/",
                    vm.toString(runs[a][1]),
                    "/",
                    vm.toString(runs[a][2]),
                    "/",
                    vm.toString(runs[a][5])
                )
            )
        );
    }

    function _coverageBps(uint256 k) internal view returns (uint256) {
        return nScored[k] == 0 ? 0 : nCovered[k] * 10_000 / nScored[k];
    }

    /// @dev FR-LAB's loss10[i] / loss10[j] x 1e4 (0 if the denominator is 0).
    function _ratio(uint256 i, uint256 j) internal view returns (uint256) {
        return loss10[0][j] == 0 ? 0 : loss10[0][i] * 10_000 / loss10[0][j];
    }

    function _writeJson(ExperimentMeter.Report[4] memory r, string[4] memory names, bytes32 wh, bool full) internal {
        string memory arms;
        for (uint8 a; a < 4; ++a) {
            arms = vm.serializeString("arms", names[a], _armJson(r[a], names[a], a));
        }
        string memory frs;
        for (uint256 k; k < _nFr(); ++k) {
            frs = vm.serializeString("frs", k == 0 ? "frLab" : k == 1 ? "frBase" : "frE", _frJson(k));
        }

        string memory root = "root";
        vm.serializeString(
            root,
            "note",
            "REPLAY in Foundry (reactive-test-lib omni, real system contract). Not live. Every FR starts from the warm "
            "start (reports/warmstart, make warmstart) under kind 3 (TAPE_TEST), locked. Losses score each lane as the "
            "chain does, min(lane, 1) (spec-v1.2 D44). R-GATE (spec-v1.2 5.4) is a replay check, not a claim."
        );
        vm.serializeUint(root, "run", _run());
        vm.serializeString(root, "slot1", _run() == 1 ? "C2" : "E");
        vm.serializeString(root, "tape", open_.label);
        vm.serializeBytes32(root, "tapeId", open_.tapeId);
        vm.serializeBytes32(root, "tapeHash", open_.tapeHash);
        vm.serializeBool(root, "fullTape", full);
        vm.serializeBool(root, "hashMatches", driver.runningHash() == open_.tapeHash);
        vm.serializeBytes32(root, "tapeScheduleHash", driver.scheduleHash());
        vm.serializeBool(root, "scheduleMatches", driver.scheduleHash() == _expectedSchedule());
        vm.serializeUint(root, "itemsPlayed", items);
        vm.serializeUint(root, "reactiveCycles", steps);
        vm.serializeBytes32(root, "probeScheduleHash", probe.scheduleHash());
        vm.serializeString(root, "tapeDir", bytes(tapeDir).length == 0 ? "tape/fixtures/synthetic" : tapeDir);
        vm.serializeString(root, "warmStart", warm);
        vm.serializeString(root, "eventsFile", eventsPath);
        vm.serializeUint(root, "eventRows", eventRows);
        if (_run() == 1) {
            (bool bWins, uint8 rival,,,,) = meter.verdict();
            vm.serializeBool(root, "verdictBWins", bWins);
            vm.serializeUint(root, "verdictRivalArm", rival);
        } else {
            vm.serializeString(root, "verdict", "none: run 2's E is compared only with run 2's A (build plan P4)");
        }
        uint256[] memory g = new uint256[](3);
        for (uint256 i; i < 3; ++i) {
            g[i] = _gateTicks()[i];
        }
        vm.serializeUint(root, "rGateTicks", g);
        vm.serializeString(root, "frs", frs);
        string memory json = vm.serializeString(root, "arms", arms);
        vm.writeJson(json, out);
        console2.log("wrote", out);
        console2.log("wrote", eventsPath, eventRows);
    }

    function _armJson(ExperimentMeter.Report memory x, string memory name, uint8 a) internal returns (string memory) {
        string memory k = string.concat("arm", vm.toString(a));
        vm.serializeString(k, "name", name);
        vm.serializeUint(k, "requests", x.requests);
        vm.serializeUint(k, "served", x.served);
        vm.serializeUint(k, "open", x.open);
        vm.serializeUint(k, "firstTryFailures", x.firstTryFailures);
        vm.serializeUint(k, "failedAttempts", x.failedAttempts);
        vm.serializeUint(k, "requestedValueWei", x.requestedValue);
        vm.serializeUint(k, "failedValueWei", x.failedValue);
        vm.serializeUint(k, "stuckSeconds", x.stuckSeconds);
        vm.serializeUint(k, "stuckMinutes", x.stuckSeconds / 60);
        vm.serializeUint(k, "exitTimeMaxSeconds", x.exitTimeMax);
        vm.serializeUint(k, "idleBps", x.idleBps);
        vm.serializeUint(k, "withdrawableBps", x.withdrawableBps);
        vm.serializeUint(k, "yieldWei", x.yieldAssets);
        vm.serializeInt(k, "dragWadPerYear", x.dragWad);
        vm.serializeUint(k, "externalityShortfallWeiSeconds", x.extShortfallSec);
        vm.serializeUint(k, "externalityShortfallPeakWei", x.extShortfallPeak);
        vm.serializeUint(k, "externalityShortfallAtRequestWei", x.extShortfallAtRequest);
        vm.serializeUint(k, "runsExecuted", runs[a][0]);
        vm.serializeUint(k, "runsNoOp", runs[a][1]);
        vm.serializeUint(k, "runsCooldown", runs[a][2]);
        return vm.serializeUint(k, "runsFailed", runs[a][5]);
    }

    function _frJson(uint256 k) internal returns (string memory) {
        string memory o = string.concat("fr", vm.toString(k));
        ForesightReactive fr = _frs()[k];
        vm.serializeBytes32(o, "weightsHash", fr.weightsHash());
        vm.serializeBytes32(o, "seed", fr.seed());
        vm.serializeBytes32(o, "installedStateHash", fileState[k]);
        vm.serializeBytes32(o, "configLockedTierParamsHash", locked[k][0]);
        vm.serializeBytes32(o, "configLockedModelParamsHash", locked[k][1]);
        vm.serializeBytes32(o, "configLockedStateHash", locked[k][2]);
        vm.serializeUint(o, "kind", fr.core().kind);
        vm.serializeUint(o, "tier", fr.tier().tier);
        vm.serializeUint(o, "reason", fr.tier().reason);
        vm.serializeUint(o, "tierChanges", tcTick[k].length);
        vm.serializeUint(o, "tierChangeTick", tcTick[k]);
        vm.serializeUint(o, "tierChangeFrom", tcFrom[k]);
        vm.serializeUint(o, "tierChangeTo", tcTo[k]);
        vm.serializeUint(o, "tierChangeReason", tcReason[k]);
        if (k < 2) {
            uint256[] memory ta = new uint256[](3);
            for (uint256 i; i < 3; ++i) {
                ta[i] = tierAt[k][i];
            }
            vm.serializeUint(o, "tierAtRGateTicks", ta);
        }
        vm.serializeUint(o, "publishes", publishes[k]);
        vm.serializeUint(o, "acks", acks[k]);
        vm.serializeUint(o, "pokes", pokes[k]);
        vm.serializeUint(o, "skippedPokes", skips[k]);
        vm.serializeUint(o, "skippedInFlight", skipWhy[k][FR.SKIP_IN_FLIGHT]);
        vm.serializeUint(o, "skippedMinGap", skipWhy[k][FR.SKIP_MIN_GAP]);
        vm.serializeUint(o, "timeouts", timeouts[k]);
        vm.serializeUint(o, "scoredLabels", nScored[k]);
        vm.serializeUint(o, "coverageBps", _coverageBps(k));
        if (k == 0) {
            vm.serializeUint(o, "lossRatioEnsOverCp1X1e4", _ratio(0, 1));
            vm.serializeUint(o, "lossRatioEnsOverLinX1e4", _ratio(0, 2));
            vm.serializeUint(o, "lossRatioEnsOverFrzX1e4", _ratio(0, 3));
        }
        return vm.serializeUint(o, "loss10PublishedWad", loss10[k][0]);
    }

    function _pad4(uint256 i) internal pure returns (string memory) {
        bytes memory b = bytes(vm.toString(i));
        while (b.length < 4) {
            b = bytes.concat("0", b);
        }
        return string(b);
    }

    /// @dev The encoder's schedule hash of the replayed tape (encoded.meta.json), or 0 if the meta predates it.
    function _expectedSchedule() internal view returns (bytes32) {
        string memory meta = vm.readFile(
            string.concat(bytes(tapeDir).length == 0 ? "tape/fixtures/synthetic" : tapeDir, "/encoded.meta.json")
        );
        return vm.keyExistsJson(meta, ".scheduleHash") ? vm.parseJsonBytes32(meta, ".scheduleHash") : bytes32(0);
    }
}

/// @notice Run 1: slots {A, C2, B, D} (build plan P4).
contract ReproduceTest is ReproduceBase {
    function _run() internal pure override returns (uint8) {
        return 1;
    }
}

/// @notice Run 2: slot 1 = E, FR-E (TRIGGER) owning RR-E, vault E on the team's Equalize under allocator-E (build plan
/// P4, P5 L1). Its A is reported on its own; E is compared only with this run's A.
contract ReproduceRun2Test is ReproduceBase {
    function _run() internal pure override returns (uint8) {
        return 2;
    }
}
