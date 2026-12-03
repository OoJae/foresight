// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { ExperimentMeter } from "../../src/lab/ExperimentMeter.sol";
import { Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { LabStack } from "../e2e/helpers/LabStack.sol";

/// @notice `make reproduce` (spec section 10): the four-arm experiment of spec 7.2 replayed in Foundry, against the
/// real Omni system contract (reactive-test-lib, omni branch), the team's unmodified RR, allocator and Equalize, real
/// Morpho Blue and Vault V2, and Foresight's FR-LAB, FR-BASE, store and strategy, wired by the spec 10 runbook:
///
/// | Arm | Vault strategy | Scheduler |
/// |---|---|---|
/// | A  | team Equalize | RR-AC (team triggers), owned by RevivableLock |
/// | C2 | ForesightStrategy STATIC (withdrawable floor from current state) | RR-AC |
/// | B  | ForesightStrategy FORECAST, source FR-LAB (the network, tiered) | RR-B, owned by FR-LAB |
/// | D  | ForesightStrategy FORECAST, source FR-BASE (CP* + Aave hand rule) | RR-D, owned by FR-BASE |
///
/// Every parameter is the documented default (ForesightDefaults, team example.json converted to Lasna blocks); the
/// tier gate is **not** relaxed. The tape comes from `REPRODUCE_TAPE` (a directory written by
/// script/reproduce/prepare_tape.ts, e.g. the real KelpDAO day) or, without it, the lab's synthetic fixture
/// (tape/fixtures/synthetic, 2 h, with its own redemption schedule). `REPRODUCE_MAX_ITEMS` stops early (0 = all).
/// It prints the results table and FR-LAB's weightsHash (which an on-chain run of the same tape must reproduce) and
/// writes reports/reproduce.json (`REPRODUCE_OUT` overrides; the fixture writes reports/tmp/reproduce-fixture.json).
contract ReproduceTest is LabStack {
    string internal tapeDir; // "" = the synthetic fixture
    /// @dev Where the results go: `REPRODUCE_OUT`, else reports/reproduce.json for a prepared tape and
    /// reports/tmp/reproduce-fixture.json for the fixture (a plain `forge test` never overwrites `make reproduce`).
    string internal out;
    uint256 internal maxItems;
    OpenParams internal open_;
    uint256 internal items;
    uint256 internal steps;

    /* ---- tallies, read from the captured logs of every reactive cycle ---- */
    uint32[6][4] internal runs; // [arm][ReactiveAllocator.Status]
    uint32[2] internal publishes; // [FR-LAB, FR-BASE]
    uint32[2] internal acks;
    uint32[2] internal pokes;
    uint32[2] internal skips;
    /// @dev RRPokeSkipped reasons (FR.SKIP_*: 1 NOT_SET ... 8 POKE_FAILED), per FR.
    uint32[9][2] internal skipWhy;
    uint32[2] internal timeouts;
    uint32[2] internal reactFailed;
    uint32 internal tierChanges;
    uint64 internal firstGateOpenTick;
    /// @dev Scored labels: n, covered by the published q90, and 10 x pinball loss sums (WAD), per FR, over the lanes
    /// of the v1.2 committed word: [0] the published lane 192 (FR-LAB: the ensemble ENS, where v1.1 summed the
    /// network's qModel; FR-BASE: CP1), [1] CP1 = CPg (208), [2] LIN (224), [3] FRZ (240). Lanes are read as committed
    /// (spec-v1.2 D43: up to 65,535 Q15, so a lane above 1 WAD is scored as is, as the chain scores it).
    uint256[2] internal nScored;
    uint256[2] internal nCovered;
    uint256[4][2] internal loss10;

    function setUp() public {
        tapeDir = vm.envOr("REPRODUCE_TAPE", string(""));
        maxItems = vm.envOr("REPRODUCE_MAX_ITEMS", uint256(0));
        out = vm.envOr(
            "REPRODUCE_OUT",
            bytes(tapeDir).length != 0 ? string("reports/reproduce.json") : string("reports/tmp/reproduce-fixture.json")
        );
        if (bytes(tapeDir).length != 0) {
            open_ = abi.decode(vm.parseBytes(vm.trim(vm.readFile(string.concat(tapeDir, "/chunks/open.hex")))), (OpenParams));
        } else {
            open_ = _loadTape().open;
        }
        StackConfig memory c;
        c.tapeId = open_.tapeId;
        c.marketIds = open_.marketIds;
        c.startTime = open_.fromTime - 10 minutes;
        c.watchClones = true; // spec 5.1: the team RRs watch their triplet's Borrow/Repay/Liquidate
        _deployStack(c);
    }

    /// The experiment. Assertions are about the run's integrity, never about who wins.
    function test_reproduce_fourArmExperiment() public {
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
            assertEq(driver.scheduleHash(), expectedSchedule, "every TapeTick truth and frame time of the tape was replayed");
        }
        assertEq(reactFailed[0] + reactFailed[1], 0, "no FR handler failed");
        assertGt(publishes[0], 0, "FR-LAB published");
        assertGt(publishes[1], 0, "FR-BASE published");
        assertEq(rrAC.owner(), address(lock), "control arms' scheduler still locked");

        _report(full);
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
                uint8 arm = _armOf(e, address(uint160(uint256(l.topics[1]))));
                if (arm < 4) ++runs[arm][uint8(uint256(bytes32(l.data)))];
                continue;
            }
            uint256 k = e == address(frLab) ? 0 : e == address(frBase) ? 1 : 2;
            if (k == 2) continue;
            if (t0 == I.PublishRequested.selector) ++publishes[k];
            else if (t0 == I.AckReceived.selector) ++acks[k];
            else if (t0 == I.RRPoked.selector) ++pokes[k];
            else if (t0 == I.RRPokeSkipped.selector) {
                ++skips[k];
                uint256 why = uint256(bytes32(l.data));
                if (why < 9) ++skipWhy[k][why];
            }
            else if (t0 == I.PublishTimedOut.selector) ++timeouts[k];
            else if (t0 == I.ReactFailed.selector) ++reactFailed[k];
            else if (t0 == I.Scored.selector) _scored(k, l.data);
            else if (t0 == I.TierChanged.selector && k == 0) {
                ++tierChanges;
                (, uint8 to,,,,) = abi.decode(l.data, (uint8, uint8, uint8, uint64, uint64, int64));
                if (to != FR.TIER_CLOSED && firstGateOpenTick == 0) firstGateOpenTick = frLab.core().lastTick;
            }
        }
    }

    /// @dev Scored v1.2 (tick, slot | kind, y, committed, covered), spec-v1.2 7.8: the published (192), CP1 (208), LIN
    /// (224) and FRZ (240) lanes of the committed word, Q15 -> WAD; 10 x pinball loss at tau = 0.9. (Mechanical update
    /// at P1's v1.2 flip: the same four sums, read from the committed word instead of v1.1's four WAD fields.)
    function _scored(uint256 k, bytes memory data) internal {
        (, uint64 y, uint256 w2, bool cov) = abi.decode(data, (uint8, uint64, uint256, bool));
        ++nScored[k];
        if (cov) ++nCovered[k];
        loss10[k][0] += _loss10(y, ((w2 >> 192) & 0xffff) * FR.WAD_PER_Q15);
        loss10[k][1] += _loss10(y, ((w2 >> 208) & 0xffff) * FR.WAD_PER_Q15);
        loss10[k][2] += _loss10(y, ((w2 >> 224) & 0xffff) * FR.WAD_PER_Q15);
        loss10[k][3] += _loss10(y, ((w2 >> 240) & 0xffff) * FR.WAD_PER_Q15);
    }

    function _loss10(uint256 y, uint256 q) internal pure returns (uint256) {
        return y >= q ? 9 * (y - q) : q - y;
    }

    function _armOf(address alloc, address vault) internal view returns (uint8) {
        for (uint8 a; a < 4; ++a) {
            if (vault == address(vaults[a])) {
                address want = a < 2 ? address(allocAC) : a == 2 ? address(allocB) : address(allocD);
                return alloc == want ? a : 4;
            }
        }
        return 4;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  REPORT                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _report(bool full) internal {
        string[4] memory names = ["A (Equalize)", "C2 (STATIC)", "B (FR-LAB)", "D (FR-BASE)"];
        ExperimentMeter.Report[4] memory r;
        for (uint8 a; a < 4; ++a) {
            r[a] = meter.report(a);
        }
        (bool bWins, uint8 rival, uint256 stuckB, uint256 stuckRival, uint256 idleB, uint256 idleRival) = meter.verdict();
        bytes32 wh = frLab.weightsHash();

        console2.log("=== make reproduce: four-arm experiment (REPLAY of mainnet, Foundry, not live) ===");
        console2.log(string.concat("tape: ", open_.label));
        console2.log("tape id / hash:");
        console2.logBytes32(open_.tapeId);
        console2.logBytes32(open_.tapeHash);
        console2.log("items played / reactive cycles / full tape:", items, steps, full);
        console2.log("arm | requests | first-try fails | stuck min | exit max s | idle bps | withdrawable bps | drag 1e-6/yr | ext shortfall wei*s | runs exec/noop/cooldown/failed");
        for (uint8 a; a < 4; ++a) {
            _logArm(names[a], r[a], a);
        }
        console2.log("verdict (pre-registered rule): B wins =", bWins);
        console2.log("  rival arm (1 = C2, 3 = D), stuck B s, stuck rival s:", rival, stuckB, stuckRival);
        console2.log("  idle bps B, rival:", idleB, idleRival);
        console2.log("FR-LAB tier / reason at the end, tier changes, first open tick:", frLab.tier().tier, frLab.tier().reason);
        console2.log("  ", tierChanges, firstGateOpenTick);
        console2.log("FR-LAB publishes / acks / pokes / skipped pokes / timeouts:", publishes[0], acks[0], pokes[0]);
        console2.log("  ", skips[0], timeouts[0]);
        console2.log("FR-BASE publishes / acks / pokes / skipped pokes / timeouts:", publishes[1], acks[1], pokes[1]);
        console2.log("  ", skips[1], timeouts[1]);
        for (uint256 k; k < 2; ++k) {
            console2.log(
                string.concat(
                    k == 0 ? "FR-LAB" : "FR-BASE",
                    " skips by reason: in flight ",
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
        }
        console2.log("FR-LAB scored labels, coverage of q90 (bps):", nScored[0], nScored[0] == 0 ? 0 : nCovered[0] * 10_000 / nScored[0]);
        console2.log("  loss ratios x1e4, published (ENS)/CP1, ENS/LIN, ENS/FRZ:", _ratio(0, 1), _ratio(0, 2));
        console2.log("  ", _ratio(0, 3));
        console2.log("FR-LAB weightsHash (an on-chain run of this tape must reproduce it):");
        console2.logBytes32(wh);
        console2.log("FR-LAB reservoir seed (BrainSeed):");
        console2.logBytes32(frLab.seed());

        _writeJson(r, names, bWins, rival, wh, full);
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
                    vm.toString(runs[a][0]), "/", vm.toString(runs[a][1]), "/", vm.toString(runs[a][2]), "/", vm.toString(runs[a][5])
                )
            )
        );
    }

    /// @dev loss10[k][i] / loss10[k][j] x 1e4 (0 if the denominator is 0).
    function _ratio(uint256 i, uint256 j) internal view returns (uint256) {
        return loss10[0][j] == 0 ? 0 : loss10[0][i] * 10_000 / loss10[0][j];
    }

    function _writeJson(
        ExperimentMeter.Report[4] memory r,
        string[4] memory names,
        bool bWins,
        uint8 rival,
        bytes32 wh,
        bool full
    ) internal {
        string memory arms;
        for (uint8 a; a < 4; ++a) {
            string memory k = string.concat("arm", vm.toString(a));
            vm.serializeString(k, "name", names[a]);
            vm.serializeUint(k, "requests", r[a].requests);
            vm.serializeUint(k, "served", r[a].served);
            vm.serializeUint(k, "open", r[a].open);
            vm.serializeUint(k, "firstTryFailures", r[a].firstTryFailures);
            vm.serializeUint(k, "failedAttempts", r[a].failedAttempts);
            vm.serializeUint(k, "requestedValueWei", r[a].requestedValue);
            vm.serializeUint(k, "failedValueWei", r[a].failedValue);
            vm.serializeUint(k, "stuckSeconds", r[a].stuckSeconds);
            vm.serializeUint(k, "stuckMinutes", r[a].stuckSeconds / 60);
            vm.serializeUint(k, "exitTimeMaxSeconds", r[a].exitTimeMax);
            vm.serializeUint(k, "idleBps", r[a].idleBps);
            vm.serializeUint(k, "withdrawableBps", r[a].withdrawableBps);
            vm.serializeUint(k, "yieldWei", r[a].yieldAssets);
            vm.serializeInt(k, "dragWadPerYear", r[a].dragWad);
            vm.serializeUint(k, "externalityShortfallWeiSeconds", r[a].extShortfallSec);
            vm.serializeUint(k, "externalityShortfallPeakWei", r[a].extShortfallPeak);
            vm.serializeUint(k, "externalityShortfallAtRequestWei", r[a].extShortfallAtRequest);
            vm.serializeUint(k, "runsExecuted", runs[a][0]);
            vm.serializeUint(k, "runsNoOp", runs[a][1]);
            vm.serializeUint(k, "runsCooldown", runs[a][2]);
            string memory armJson = vm.serializeUint(k, "runsFailed", runs[a][5]);
            arms = vm.serializeString("arms", names[a], armJson);
        }
        string memory frj;
        vm.serializeBytes32("frLab", "weightsHash", wh);
        vm.serializeBytes32("frLab", "seed", frLab.seed());
        vm.serializeUint("frLab", "tier", frLab.tier().tier);
        vm.serializeUint("frLab", "reason", frLab.tier().reason);
        vm.serializeUint("frLab", "tierChanges", tierChanges);
        vm.serializeUint("frLab", "publishes", publishes[0]);
        vm.serializeUint("frLab", "pokes", pokes[0]);
        vm.serializeUint("frLab", "skippedPokes", skips[0]);
        vm.serializeUint("frLab", "skippedInFlight", skipWhy[0][FR.SKIP_IN_FLIGHT]);
        vm.serializeUint("frLab", "skippedMinGap", skipWhy[0][FR.SKIP_MIN_GAP]);
        vm.serializeUint("frLab", "timeouts", timeouts[0]);
        vm.serializeUint("frLab", "scoredLabels", nScored[0]);
        vm.serializeUint("frLab", "coverageBps", nScored[0] == 0 ? 0 : nCovered[0] * 10_000 / nScored[0]);
        vm.serializeUint("frLab", "lossRatioEnsOverCp1X1e4", _ratio(0, 1));
        vm.serializeUint("frLab", "lossRatioEnsOverLinX1e4", _ratio(0, 2));
        frj = vm.serializeUint("frLab", "lossRatioEnsOverFrzX1e4", _ratio(0, 3));
        string memory fb;
        vm.serializeUint("frBase", "publishes", publishes[1]);
        vm.serializeUint("frBase", "pokes", pokes[1]);
        vm.serializeUint("frBase", "skippedPokes", skips[1]);
        vm.serializeUint("frBase", "skippedInFlight", skipWhy[1][FR.SKIP_IN_FLIGHT]);
        vm.serializeUint("frBase", "skippedMinGap", skipWhy[1][FR.SKIP_MIN_GAP]);
        fb = vm.serializeUint("frBase", "timeouts", timeouts[1]);

        string memory root = "root";
        vm.serializeString(root, "note", "REPLAY in Foundry (reactive-test-lib omni, real system contract). Not live.");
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
        vm.serializeBool(root, "verdictBWins", bWins);
        vm.serializeUint(root, "verdictRivalArm", rival);
        vm.serializeString(root, "frLab", frj);
        vm.serializeString(root, "frBase", fb);
        string memory json = vm.serializeString(root, "arms", arms);
        vm.writeJson(json, out);
        console2.log("wrote", out);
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
