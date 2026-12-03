// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { ForesightScore } from "../../src/reactive/lib/ForesightScore.sol";
import { FR, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice TRIGGER mode, arm E (spec-v1.2 4.1, 6, D14): BASELINE's commit (CP1), scored with its ACI, but no gate (no
/// e-process, no `evaluate`): the tier stays CLOSED and no TierChanged is ever emitted. A >= 2 pp delta against the last
/// publish is published as material regardless of the tier (gateOpen = 0) and its Stored ack runs the v1.1 poke check;
/// the 30-tick statuses stay non-material and never poke.
contract TriggerTest is FRTestBase {
    uint8 internal constant H = 8;
    bytes32 internal constant TIER_CHANGED = keccak256("TierChanged(uint8,uint8,uint8,uint64,uint64,int64)");
    bytes32 internal constant SCORED = keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)");

    address internal allocatorE = makeAddr("allocator-E");
    address internal vaultE = makeAddr("vault-E");

    function setUp() public {
        _deploy(FR.MODE_TRIGGER, H, false);
    }

    function _wireRR() internal returns (ReallocationReactive rr) {
        rr = new ReallocationReactive(FR.CRON1000, 1);
        rr.setAllocator(BASE_SEPOLIA, allocatorE);
        rr.addVault(
            BASE_SEPOLIA,
            vaultE,
            ReallocationReactive.VaultParams({
                minGapBlocks: 665,
                ackTimeoutBlocks: 1847,
                heartbeatBlocks: 15_956,
                maxAttempts: 3,
                callbackGasLimit: 3_000_000,
                minFlowAssets: 0.5e18
            })
        );
        rr.transferOwnership(address(fr));
        fr.setRR(address(rr), BASE_SEPOLIA, vaultE, allocatorE);
        fr.acceptRrOwnership();
    }

    function _tickLogs() internal returns (Vm.Log[] memory) {
        vm.recordLogs();
        _tick();
        return vm.getRecordedLogs();
    }

    /// A >= 2 pp move publishes as material while CLOSED (P_DELTA, gateOpen = 0); its Stored ack pokes RR-E.
    function test_trigger_pokesOnDeltaWhileClosed() public {
        ReallocationReactive rr = _wireRR();
        _tick();
        _tick(); // the first publish: q90 moved from nothing
        _ack(uint64(_pub().inFlight), FR.ACK_STORED);
        _rrAck(rr);
        for (uint256 i; i < 3; ++i) {
            _tick(); // quiet ticks, no move
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
        }
        vm.roll(vm.getBlockNumber() + 700); // past RR's min gap
        _borrow(1, (tsa[1] - tba[1]) * 6 / 10); // u up by several pp
        Vm.Log[] memory logs = _tickLogs();
        assertEq(fr.tier().tier, FR.TIER_CLOSED, "CLOSED");
        Req[] memory rs = _requests(logs, address(fr));
        assertEq(rs.length, 1);
        assertTrue(rs[0].trigger & FR.P_DELTA != 0, "a delta publish");
        assertEq(rs[0].flags & T.FLAG_GATE_OPEN, 0, "gateOpen = 0");
        assertEq(_pub().pending & FR.P_MATERIAL, FR.P_MATERIAL, "material");
        vm.expectEmit(true, false, false, false, address(fr));
        emit I.RRPoked(rs[0].epoch);
        _ack(rs[0].epoch, FR.ACK_STORED);
        (, ReallocationReactive.VaultState memory st,) = rr.vaultInfo(BASE_SEPOLIA, vaultE);
        assertGt(st.inFlight, 0, "RR-E runs its own request");
    }

    /// No gate: even with tier parameters that would open at once (8 blocks, any coverage), a TRIGGER instance scores
    /// every label (CP1's ACI moves, blocks complete) but never runs the e-process or `evaluate`: no TierChanged, the
    /// tier stays CLOSED with its initial reason, E = 1 on every lane.
    function test_trigger_noTierChanged() public {
        I.TierParams memory tp = ForesightDefaults.tiers();
        tp.minLabelsPerH = 0;
        tp.lossMinQ24 = 0;
        tp.covOpenLoQ24 = 0;
        tp.covCloseLoQ24 = 0;
        tp.covOpenHiQ24 = uint32(1 << 24);
        tp.covCloseHiQ24 = uint32(1 << 24);
        tp.eOpenQ24 = 1;
        tp.eCloseQ24 = 0;
        fr.setTierParams(tp);
        _tick();
        int32 tCp1 = fr.slotState(0).thetaQ24[FR.TH_CP1];
        uint256 changes;
        uint256 scored;
        for (uint256 i; i < 200; ++i) {
            _randomFlows(i, 3);
            Vm.Log[] memory logs = _tickLogs();
            changes += _countOf(logs, address(fr), TIER_CHANGED);
            scored += _countOf(logs, address(fr), SCORED);
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
        }
        assertEq(changes, 0, "no TierChanged, ever");
        I.TierView memory tv = fr.tier();
        assertEq(tv.tier, FR.TIER_CLOSED);
        assertEq(tv.reason, FR.R_NO_EVIDENCE, "evaluate never ran");
        I.ScoreView memory sv = fr.scores();
        assertGe(sv.blocksDone, 8, "the board counted (MODEL or BASELINE would have opened)");
        assertEq(sv.nLabels, scored);
        assertGt(scored, 500);
        for (uint256 j; j < 16; ++j) {
            assertEq(sv.logEQ24[j], 0, "no e-process");
        }
        assertTrue(fr.slotState(0).thetaQ24[FR.TH_CP1] != tCp1, "CP1's ACI runs");
        assertEq(_core().tier, FR.TIER_CLOSED);
        assertEq(ForesightScore.SHADOW_INIT & 0xffff, 0x8000);
    }

    /// Every TRIGGER publish carries gateOpen = 0, never PREPOSITION or WIND_DOWN: the deltas (material) and the
    /// 30-tick statuses (not material).
    function test_trigger_gateOpenFlagZero() public {
        _tick();
        uint256 deltas;
        uint256 statuses;
        for (uint256 i; i < 90; ++i) {
            // Two large moves 45 ticks apart, so that a 30-tick status falls between them.
            if (i == 5) _borrow(0, (tsa[0] - tba[0]) / 3);
            if (i == 50) _repay(2, tba[2] / 10);
            Vm.Log[] memory logs = _tickLogs();
            Req[] memory rs = _requests(logs, address(fr));
            for (uint256 k; k < rs.length; ++k) {
                assertEq(rs[k].flags & T.FLAG_GATE_OPEN, 0, "gateOpen = 0");
                assertEq(rs[k].flags & T.FLAG_PREPOSITION, 0, "no PREPOSITION");
                assertEq(rs[k].flags & T.FLAG_WIND_DOWN, 0, "no windDown (no tier change)");
                assertEq(rs[k].flags & T.KIND_MASK, uint8(1 << T.KIND_SHIFT));
                bool material = _pub().pending & FR.P_MATERIAL != 0;
                if (rs[k].trigger & FR.P_DELTA != 0) {
                    assertTrue(material, "a delta is material");
                    ++deltas;
                } else {
                    assertTrue(rs[k].trigger & FR.P_STATUS != 0, "otherwise the 30-tick status");
                    assertFalse(material, "a status is not material");
                    ++statuses;
                }
            }
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
        }
        assertGt(deltas, 1, "deltas published");
        assertGt(statuses, 0, "statuses published");
    }

    /// The allocator's RebalanceProcessed for RR's request in flight (Executed), as the network would deliver it.
    function _rrAck(ReallocationReactive rr) internal {
        (, ReallocationReactive.VaultState memory st,) = rr.vaultInfo(BASE_SEPOLIA, vaultE);
        if (st.inFlight == 0) return;
        bytes memory data = abi.encode(uint8(0), uint256(0), bytes(""));
        vm.prank(SYS);
        rr.react(_rec(BASE_SEPOLIA, allocatorE, FR.REBALANCE_PROCESSED, uint160(vaultE), st.inFlight, 0, data));
    }
}
