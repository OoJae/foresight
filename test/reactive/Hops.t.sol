// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR, Core } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice The three hops of a split tick and their sequencing (spec-v1.2 3.7, 7.1): hop A commits and hands tick T to
/// hop B (`pendingB = T`); hop B runs only for the pending tick, scores and, in MODEL with a valid label, hands the
/// labels to hop C (F_LEARN_DUE, TickContinue(T, HOP_LEARN, yPacked)); hop C runs only after hop B and clears both.
/// A hop A that finds `pendingB != 0` reports the lost hop (LearnLost, or LabelDropped HOP_LOST). Duplicate and late
/// deliveries are no-ops.
contract HopsTest is FRTestBase {
    uint8 internal constant H = 8;
    bytes32 internal constant SCORED = keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)");
    bytes32 internal constant TRAIN_STEP = keccak256("TrainStep(uint64,uint8,bytes32)");
    bytes32 internal constant LEARN_LOST = keccak256("LearnLost(uint64)");
    bytes32 internal constant DROPPED = keccak256("LabelDropped(uint64,bytes32,uint8)");

    function setUp() public {
        _deploy(FR.MODE_MODEL, H, true);
        _tick(); // init
    }

    function _count(Vm.Log[] memory logs, bytes32 t0) internal view returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(fr) && logs[i].topics[0] == t0) ++n;
        }
    }

    function _ownLogs(Vm.Log[] memory logs) internal view returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(fr)) ++n;
        }
    }

    /// Full split ticks (A, B, C) until labels mature at every hop B.
    function _warm() internal {
        for (uint256 i; i < H + 2; ++i) {
            _randomFlows(i, 3);
            _tickSplit();
        }
    }

    /// Delivers one hop record and returns the logs the instance emitted.
    function _deliverLogs(uint64 t, uint256 hop, uint256 arg) internal returns (Vm.Log[] memory) {
        vm.recordLogs();
        _deliver(_hopRec(fr, t, hop, arg));
        return vm.getRecordedLogs();
    }

    /* ------------------------------------------------------------------------------------------------------------ */

    /// Hop B runs only for `pendingB`: a TickContinue(HOP_B) of another tick, or a hop C, is a no-op; the pending one
    /// scores and either hands over to hop C or ends the tick.
    function test_hopB_onlyForPendingTick() public {
        _warm();
        _tick();
        uint64 t = nextTick - 1;
        Core memory c = _core();
        assertEq(c.pendingB, t, "hop A hands tick T to hop B");
        assertEq(c.flags & FR.F_LEARN_DUE, 0);
        assertEq(_ownLogs(_deliverLogs(t - 1, FR.HOP_B, 0)), 0, "the previous tick: no-op");
        assertEq(_ownLogs(_deliverLogs(t + 1, FR.HOP_B, 0)), 0, "a future tick: no-op");
        assertEq(_ownLogs(_deliverLogs(t, 3, 0)), 0, "an unknown hop code: no-op");
        assertEq(_core().pendingB, t, "still pending");
        (, Vm.Log[] memory logs) = _hopBLogs(t);
        assertEq(_count(logs, SCORED), 3, "the pending tick is scored");
        c = _core();
        assertEq(c.pendingB, t, "MODEL with valid labels: hop C is due for T");
        assertTrue(c.flags & FR.F_LEARN_DUE != 0);
        assertTrue(_learnDue(t), "TickContinue(T, HOP_LEARN, yPacked) emitted");
    }

    /// Hop C runs only after hop B (F_LEARN_DUE): delivered first, it is a no-op; after hop B it learns on the labels,
    /// emits TrainStep and clears `pendingB` and F_LEARN_DUE.
    function test_learn_onlyAfterHopB() public {
        _warm();
        _tick();
        uint64 t = nextTick - 1;
        bytes32 w0 = fr.weightsHash();
        Vm.Log[] memory early = _deliverLogs(t, FR.HOP_LEARN, uint256(1) << 240 | 30_000);
        assertEq(_ownLogs(early), 0, "hop C before hop B: no-op");
        assertEq(fr.weightsHash(), w0, "W untouched");
        _hopB(t);
        assertEq(fr.weightsHash(), w0, "hop B never learns");
        vm.recordLogs();
        _hopC(t);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_count(logs, TRAIN_STEP), 1, "hop C trains");
        assertTrue(fr.weightsHash() != w0, "W moved");
        Core memory c = _core();
        assertEq(c.pendingB, 0, "the tick is done");
        assertEq(c.flags & FR.F_LEARN_DUE, 0);
    }

    /// The network delivers at least once: a repeated hop B or hop C is a no-op (our own logs skip the dedup cursor).
    function test_duplicateTickContinue_noop() public {
        _warm();
        _tick();
        uint64 t = nextTick - 1;
        _hopB(t);
        uint256 arg = learnArg;
        assertEq(_ownLogs(_deliverLogs(t, FR.HOP_B, 0)), 0, "a repeated hop B (hop C due): no-op");
        _hopC(t);
        bytes32 w1 = fr.weightsHash();
        uint256 labels = fr.scores().nLabels;
        assertEq(_ownLogs(_deliverLogs(t, FR.HOP_LEARN, arg)), 0, "a repeated hop C: no-op");
        assertEq(_ownLogs(_deliverLogs(t, FR.HOP_B, 0)), 0, "a hop B after the tick is done: no-op");
        assertEq(fr.weightsHash(), w1, "W learned once");
        assertEq(fr.scores().nLabels, labels, "labels scored once");
    }

    /// spec-v1.2 7.1: hop A with `pendingB != 0` and F_LEARN_DUE: LearnLost(pendingB); W and V keep their values; the
    /// labels stay scored (no HOP_LOST drop); the next tick runs normally.
    function test_lostHopC_emitsLearnLost_keepsW() public {
        _warm();
        _tick();
        uint64 t = nextTick - 1;
        _hopB(t);
        assertTrue(_learnDue(t));
        (uint256[6] memory w0,, uint256[2] memory v0) = fr.weights();
        uint256 dropped = fr.scores().nDropped;
        // Hop C(t) is lost; hop A(t + 1) arrives.
        vm.recordLogs();
        vm.expectEmit(true, false, false, false, address(fr));
        emit I.LearnLost(t);
        _tick();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_count(logs, LEARN_LOST), 1);
        assertEq(_count(logs, DROPPED), 0, "hop B already scored them: nothing is dropped");
        assertEq(fr.scores().nDropped, dropped);
        (uint256[6] memory w1,, uint256[2] memory v1) = fr.weights();
        assertEq(keccak256(abi.encode(w1)), keccak256(abi.encode(w0)), "W keeps its value");
        assertEq(keccak256(abi.encode(v1)), keccak256(abi.encode(v0)), "V keeps its value");
        Core memory c = _core();
        assertEq(c.pendingB, t + 1, "the new tick is pending");
        assertEq(c.flags & FR.F_LEARN_DUE, 0);
        // The next tick is fine.
        uint64 t1 = nextTick - 1;
        _hopB(t1);
        vm.recordLogs();
        _hopC(t1);
        assertEq(_count(vm.getRecordedLogs(), TRAIN_STEP), 1, "the next tick learns");
    }

    /// v1.1's rule, kept: hop A with `pendingB != 0` and no F_LEARN_DUE means hop B never ran: its maturing labels are
    /// dropped (LabelDropped HOP_LOST, integrity drops); no LearnLost.
    function test_lostHopB_dropsHopLost() public {
        _warm();
        _tick(); // hop B of this tick is lost
        uint256 dropped = fr.scores().nDropped;
        vm.recordLogs();
        _tick();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 lost;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(fr) && logs[i].topics[0] == DROPPED) {
                if (abi.decode(logs[i].data, (uint8)) == FR.DROP_HOP_LOST) ++lost;
            }
        }
        assertEq(lost, 3);
        assertEq(_count(logs, LEARN_LOST), 0);
        assertEq(fr.scores().nDropped, dropped + 3, "integrity drops");
    }

    /// A hop C delivered after the next hop A (which reported LearnLost) is a no-op: the ring slot of T - H is hop A's
    /// to overwrite, and `pendingB` is the new tick.
    function test_hopC_lateAfterNextHopA_noop() public {
        _warm();
        _tick();
        uint64 t = nextTick - 1;
        _hopB(t);
        uint256 arg = learnArg;
        _tick(); // hop A(t + 1): LearnLost(t)
        bytes32 w0 = fr.weightsHash();
        assertEq(_ownLogs(_deliverLogs(t, FR.HOP_LEARN, arg)), 0, "late hop C: no-op");
        assertEq(fr.weightsHash(), w0);
        assertEq(_core().pendingB, t + 1);
        assertEq(_core().flags & FR.F_LEARN_DUE, 0);
    }

    /// Hop B without a valid label (before the first labels mature) ends the tick: no hop C.
    function test_hopB_withoutValidLabel_endsTheTick() public {
        _tick();
        uint64 t = nextTick - 1;
        _hopB(t);
        assertFalse(_learnDue(t), "no TickContinue(T, HOP_LEARN)");
        assertEq(_core().pendingB, 0);
    }

    /// BASELINE never learns: its hop B ends the tick (no hop C).
    function test_baselineSplit_hopBEndsTheTick() public {
        _deploy(FR.MODE_BASELINE, H, true);
        _tick();
        _warm();
        _tick();
        uint64 t = nextTick - 1;
        (, Vm.Log[] memory logs) = _hopBLogs(t);
        assertEq(_count(logs, SCORED), 3);
        assertFalse(_learnDue(t));
        assertEq(_core().pendingB, 0);
    }

    /// yPacked (spec-v1.2 7.1): y_m (uint16 Q15) at bits 16m with a valid bit at 240 + m, for the valid labels only; it
    /// equals Scored's y.
    function test_learnWord_yPackedLayout() public {
        _warm();
        _tick();
        uint64 t = nextTick - 1;
        (, Vm.Log[] memory logs) = _hopBLogs(t);
        uint256 arg = learnArg;
        uint256 seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != SCORED) continue;
            uint256 m = uint256(logs[i].topics[2]);
            (, uint64 y,,) = abi.decode(logs[i].data, (uint8, uint64, uint256, bool));
            assertEq(((arg >> (16 * m)) & 0xffff) * FR.WAD_PER_Q15, y, "y_m at bits 16m");
            assertEq((arg >> (240 + m)) & 1, 1, "valid bit at 240 + m");
            ++seen;
        }
        assertEq(seen, 3);
        assertEq((arg >> 243) & 1, 0, "slot 3 inactive");
        assertEq(arg & (((uint256(1) << 192) - 1) << 48), 0, "nothing else");
    }

    /// A gap tick drops the labels spanning it (GAP) in hop B; with no valid label left, no hop C is due.
    function test_gapTick_dropsInHopB_noHopC() public {
        _warm();
        ++nextTick; // a missing TapeTick
        _tick();
        uint64 t = nextTick - 1;
        (, Vm.Log[] memory logs) = _hopBLogs(t);
        assertEq(_count(logs, DROPPED), 3, "GAP");
        assertEq(_count(logs, SCORED), 0);
        assertFalse(_learnDue(t));
        assertEq(_core().pendingB, 0);
    }
}
