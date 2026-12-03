// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Data kinds (spec-v1.2 D28, 5.2): kind 3 (TAPE_TEST) is a kind of its own, published in the flags; every kind
/// has its own scoreboard and they are never pooled.
contract KindsTest is FRTestBase {
    uint8 internal constant H = 8;
    bytes32 internal constant SCORED = keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)");

    function _permissive() internal pure returns (I.TierParams memory tp) {
        tp = ForesightDefaults.tiers();
        tp.minLabelsPerH = 0;
        tp.lossMinQ24 = 0;
        tp.covOpenLoQ24 = 0;
        tp.covCloseLoQ24 = 0;
        tp.covOpenHiQ24 = uint32(1 << 24);
        tp.covCloseHiQ24 = uint32(1 << 24);
    }

    /// Under kind 3 every publish carries kind 3 in flags bits 3..4: the CLOSED status, the opening tier change (gate
    /// open) and the heartbeats after it. T.KIND_TAPE_TEST = 3 fits KIND_MASK.
    function test_kindTapeTest_publishFlags() public {
        _deploy(FR.MODE_MODEL, H, true);
        fr.setKind(T.KIND_TAPE_TEST, true);
        assertEq(fr.scores().kind, 3);
        fr.setTierParams(_permissive());
        _tick();
        uint256 closed;
        uint256 open;
        for (uint256 i; i < 240 && open < 3; ++i) {
            _randomFlows(i, 2);
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
            _tick();
            uint64 t = nextTick - 1;
            (, Vm.Log[] memory logs) = _hopBLogs(t);
            if (_learnDue(t)) _hopC(t);
            Req[] memory rs = _requests(logs, address(fr));
            for (uint256 k; k < rs.length; ++k) {
                assertEq(rs[k].flags & T.KIND_MASK, uint8(T.KIND_TAPE_TEST << T.KIND_SHIFT), "kind 3 in every publish");
                if (rs[k].flags & T.FLAG_GATE_OPEN != 0) ++open;
                else ++closed;
            }
            for (uint256 k; k < logs.length; ++k) {
                if (logs[k].emitter == address(fr) && logs[k].topics[0] == SCORED) {
                    (uint8 kind,,,) = abi.decode(logs[k].data, (uint8, uint64, uint256, bool));
                    assertEq(kind, 3, "Scored carries kind 3");
                }
            }
        }
        assertGt(closed, 0, "a CLOSED status went out under kind 3");
        assertGt(open, 0, "gate-open publishes went out under kind 3");
        assertEq(uint256(T.KIND_TAPE_TEST), 3);
        assertEq((uint256(T.KIND_TAPE_TEST) << T.KIND_SHIFT) & ~uint256(T.KIND_MASK), 0);
    }

    /// Kinds are never pooled: each has its own board (labels, blocks, e-process, tier). Labels scored under kind 3 never
    /// reach kind 1's board and back; kinds 0 and 2 stay empty; the core's tier is the current kind's.
    function test_boardsAreSeparatePerKind() public {
        _deploy(FR.MODE_MODEL, H, true);
        _tick();
        for (uint256 i; i < 20; ++i) {
            _randomFlows(i, 3);
            _tickSplit();
        }
        I.ScoreView memory k1 = fr.scores();
        assertEq(k1.kind, 1);
        assertGt(k1.nLabels, 0);

        fr.setKind(T.KIND_TAPE_TEST, true);
        I.ScoreView memory k3 = fr.scores();
        assertEq(k3.kind, 3);
        assertEq(k3.nLabels, 0, "a new board");
        assertEq(k3.minLogEQ24, 0, "E = 1");
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        for (uint256 i; i < 12; ++i) {
            _randomFlows(100 + i, 3);
            _tickSplit();
        }
        k3 = fr.scores();
        assertEq(k3.nLabels, 3 * 12, "kind 3 counts its own labels");

        fr.setKind(1, false);
        I.ScoreView memory back = fr.scores();
        assertEq(back.nLabels, k1.nLabels, "kind 1 untouched by kind 3's labels");
        assertEq(back.blocksDone, k1.blocksDone);
        assertEq(keccak256(abi.encode(back.logEQ24)), keccak256(abi.encode(k1.logEQ24)), "kind 1's e-process kept");
        fr.setKind(0, false);
        assertEq(fr.scores().nLabels, 0, "MAIN_FORWARD empty");
        fr.setKind(2, false);
        assertEq(fr.scores().nLabels, 0, "DEMO empty");
        fr.setKind(3, false);
        assertEq(fr.scores().nLabels, k3.nLabels, "kind 3 kept");
        assertEq(_core().tier, fr.tier().tier, "the core's tier is the current kind's");
    }
}
