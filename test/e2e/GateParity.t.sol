// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { FRConfig } from "../../script/lib/FRConfig.sol";
import { LabStack } from "./helpers/LabStack.sol";

/// @notice Gate parity (spec-v1.2 6, D12; build plan P5): FR-LAB (MODEL), FR-BASE (BASELINE) and FR-E (TRIGGER) are
/// deployed as the lab deploys them (build plan P5 L2): parameters from deploy/fr-params.json, `setKind(3, true)`
/// (TAPE_TEST), then `lockConfig`, last. Pinned here:
/// - the three `ConfigLocked` events carry the same `tierParamsHash` (and the same model/ensemble hash), equal to the
///   spec-v1.2 4.4 / 3.2 / 7.5 values;
/// - on the lab's synthetic fixture (90 ticks, from fresh boards, no warm start) the test checks **only the starting
///   state**: no tier can open before the coverage window holds 8 blocks of 64 labels (512 labels; `FR.WINDOW_BLOCKS`)
///   and, under the spec's TierParams, 800 labels (minLabelsPerH 100 x H 8), while the fixture yields at most 3 labels
///   a tick. So B and D start CLOSED and stay CLOSED, and its "no PREPOSITION unless EARNED" and "D never EARNED"
///   checks hold vacuously here. Permissive TierParams cannot change that (the 512-label window is a constant): the
///   moving gate is pinned by FullLoop's tier-change tests (a permissive gate after an 8-block warm-up),
///   test/reactive and `make reproduce`.
contract GateParityTest is LabStack {
    bytes32 internal constant CONFIG_LOCKED = keccak256("ConfigLocked(bytes32,bytes32,bytes32)");

    OpenParams internal open_;
    /// @dev ConfigLocked(tierParamsHash, modelParamsHash, stateHash) per instance: [FR-LAB, FR-BASE, FR-E].
    bytes32[3][3] internal locked;
    uint256[3] internal nLocked;

    /// @dev Fixture tallies, per instance [FR-LAB, FR-BASE, FR-E].
    uint256[3] internal publishes;
    uint256[3] internal prepositions;
    uint256[3] internal gateOpenPublishes;
    uint256[3] internal tierChanges;
    uint256[3] internal earned;
    uint256[3] internal calibrated;
    uint256 internal steps;

    function setUp() public {
        open_ = _loadTape().open;
        StackConfig memory c;
        c.tapeId = open_.tapeId;
        c.marketIds = open_.marketIds;
        c.startTime = open_.fromTime - 10 minutes;
        c.watchClones = true; // as the lab (spec-v1.2 D26)
        c.armE = true;
        c.kind = T.KIND_TAPE_TEST;
        c.lock = true;
        _deployStack(c);

        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (l.topics.length != 1 || l.topics[0] != CONFIG_LOCKED) continue;
            uint256 k = _k(l.emitter);
            if (k == 3) continue;
            (locked[k][0], locked[k][1], locked[k][2]) = abi.decode(l.data, (bytes32, bytes32, bytes32));
            ++nLocked[k];
        }
    }

    /// @dev Opens the fixture's tape and replays it whole, checking every publish and tier change as it happens.
    function _playWholeFixture() internal {
        Tape memory t = _loadTape();
        vm.startPrank(operator);
        probe.schedule(t.probeTimes, t.probeAssets);
        probe.seal();
        vm.stopPrank();
        _now(open_.fromTime);
        OpenParams memory op = open_;
        op.flags = F.FLAGS_DEFAULT;
        vm.prank(operator);
        driver.openTape(op);
        _settle();
        _check();
        assertEq(frLab.tier().tier, FR.TIER_CLOSED, "starting state: B starts CLOSED");
        assertEq(frBase.tier().tier, FR.TIER_CLOSED, "starting state: D starts CLOSED");

        this.playFixture();

        assertGt(steps, 90, "the whole fixture was replayed");
        assertGt(frLab.core().lastTick, 80);
        for (uint256 k; k < 3; ++k) {
            assertGt(publishes[k], 0, "every instance published");
        }
        assertEq(earned[1], 0, "D never EARNED");
        assertEq(tierChanges[2], 0, "FR-E never changes tier");
        assertEq(gateOpenPublishes[2], 0, "FR-E: gateOpen = 0 always");
    }

    function playFixture() external {
        require(msg.sender == address(this));
        Tape memory t = _loadTape();
        Cursor memory c = Cursor(0, 0);
        while (c.i < t.frames.length || c.k < t.ticks.length) {
            uint256 time = _nextTime(t, c);
            (Frame[] memory fs, Tick[] memory ts) = _group(t, c, time);
            this.stepGroup(fs, ts, time);
        }
    }

    function stepGroup(Frame[] calldata fs, Tick[] calldata ts, uint256 time) external {
        require(msg.sender == address(this));
        _step(fs, ts, time);
        _check();
        ++steps;
    }

    /// @dev Checks every publish and tier change of the last step against the instance's tier.
    function _check() internal {
        ForesightReactive[3] memory frs = [frLab, frBase, frE];
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (l.topics.length == 0) continue;
            uint256 k = _k(l.emitter);
            if (k == 3) continue;
            if (l.topics[0] == I.PublishRequested.selector) {
                ++publishes[k];
                (uint8 flags,,) = abi.decode(l.data, (uint8, uint32, uint8));
                assertEq((flags & T.KIND_MASK) >> T.KIND_SHIFT, T.KIND_TAPE_TEST, "kind 3 in every publish");
                if (flags & T.FLAG_PREPOSITION != 0) {
                    ++prepositions[k];
                    assertEq(frs[k].tier().tier, FR.TIER_EARNED, "PREPOSITION only when EARNED");
                }
                if (flags & T.FLAG_GATE_OPEN != 0) ++gateOpenPublishes[k];
                if (k == 2) assertEq(flags & T.FLAG_GATE_OPEN, 0, "FR-E: gateOpen = 0 always");
            } else if (l.topics[0] == I.TierChanged.selector) {
                ++tierChanges[k];
                (, uint8 to,,,,) = abi.decode(l.data, (uint8, uint8, uint8, uint64, uint64, int64));
                if (to == FR.TIER_EARNED) ++earned[k];
                if (to == FR.TIER_CALIBRATED) ++calibrated[k];
            }
        }
        assertTrue(frBase.tier().tier != FR.TIER_EARNED, "D never EARNED");
    }

    function _k(address e) internal view returns (uint256) {
        return e == address(frLab) ? 0 : e == address(frBase) ? 1 : e == address(frE) ? 2 : 3;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                           PARAMETERS AND LOCK                                              */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// deploy/fr-params.json is the spec's configuration: equal to ForesightDefaults (itself pinned to spec-v1.2 3.2,
    /// 4.4 and 7.5 by test/reactive/Admin.t.sol's DefaultsTest).
    function test_frParamsJson_equalsTheSpecDefaults() public view {
        (I.ModelParams memory mp, I.EnsParams memory e, I.TierParams memory tp) = FRConfig.readParams(FRConfig.PARAMS);
        assertEq(abi.encode(mp), abi.encode(ForesightDefaults.model()), "ModelParams");
        assertEq(abi.encode(e), abi.encode(ForesightDefaults.ens()), "EnsParams");
        assertEq(abi.encode(tp), abi.encode(ForesightDefaults.tiers()), "TierParams");
        assertEq(mp.H, 8);
        assertEq(tp.minLabelsPerH, 100);
        assertEq(tp.covOpenLoQ24, 14_428_406);
        assertEq(e.alphaQ24, 0);
    }

    /// FR-LAB, FR-BASE and FR-E are locked with equal tierParamsHash (spec-v1.2 6) and equal model/ensemble hash.
    function test_locked_equalTierParamsHash_frLabFrBaseFrE() public view {
        bytes32 tierHash = keccak256(abi.encode(ForesightDefaults.tiers()));
        bytes32 modelHash = keccak256(abi.encode(ForesightDefaults.model(), ForesightDefaults.ens()));
        ForesightReactive[3] memory frs = [frLab, frBase, frE];
        for (uint256 k; k < 3; ++k) {
            assertEq(nLocked[k], 1, "one ConfigLocked per instance");
            assertEq(locked[k][0], tierHash, "tierParamsHash = spec-v1.2 4.4");
            assertEq(locked[k][1], modelHash, "keccak256(abi.encode(modelParams, ensParams))");
            assertEq(locked[k][2], bytes32(0), "no initState on the fixture (fresh boards)");
            assertTrue(frs[k].configLocked());
            assertEq(frs[k].core().kind, T.KIND_TAPE_TEST, "kind 3 (TAPE_TEST)");
            assertEq(frs[k].tier().tier, FR.TIER_CLOSED);
        }
        assertEq(locked[0][0], locked[1][0]);
        assertEq(locked[1][0], locked[2][0]);
        assertEq(frLab.core().mode, FR.MODE_MODEL);
        assertEq(frBase.core().mode, FR.MODE_BASELINE);
        assertEq(frE.core().mode, FR.MODE_TRIGGER);
    }

    /// lockConfig locks the tier, model and ensemble parameters and initState on every instance (spec-v1.2 7.9).
    function test_locked_settersRevert() public {
        ForesightReactive[3] memory frs = [frLab, frBase, frE];
        I.InitState memory st;
        for (uint256 k; k < 3; ++k) {
            vm.expectRevert(I.ConfigIsLocked.selector);
            frs[k].setTierParams(ForesightDefaults.tiers());
            vm.expectRevert(I.ConfigIsLocked.selector);
            frs[k].setModelParams(ForesightDefaults.model());
            vm.expectRevert(I.ConfigIsLocked.selector);
            frs[k].setEnsParams(ForesightDefaults.ens());
            vm.expectRevert(I.ConfigIsLocked.selector);
            frs[k].initState(keccak256(abi.encode(st)), st);
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                     THE FIXTURE: THE STARTING STATE ONLY                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// The synthetic fixture (90 ticks) from fresh boards checks only the starting state: B and D start CLOSED and,
    /// with 512 labels (the 8-block window) and 800 (minLabelsPerH 100 x H 8) needed before any tier opens, stay CLOSED
    /// for the whole fixture, so no instance publishes PREPOSITION or gateOpen and the "PREPOSITION only when EARNED"
    /// and "D never EARNED" checks pass vacuously here. Every publish carries kind 3; FR-E never changes tier.
    function test_fixtureStartingStateOnly_bAndDStartAndStayClosed_noGateOpenPublish() public {
        _playWholeFixture();
        assertEq(tierChanges[0] + tierChanges[1], 0, "starting state only: no tier change within 90 ticks (800 labels)");
        assertEq(prepositions[0] + prepositions[1] + prepositions[2], 0, "starting state only: no PREPOSITION");
        assertEq(gateOpenPublishes[0] + gateOpenPublishes[1], 0, "starting state only: no gateOpen publish");
        assertEq(frLab.tier().tier, FR.TIER_CLOSED, "starting state only: B still CLOSED (no evidence yet)");
        assertEq(frBase.tier().tier, FR.TIER_CLOSED, "starting state only: D still CLOSED");
        assertEq(frE.tier().tier, FR.TIER_CLOSED);
    }
}
