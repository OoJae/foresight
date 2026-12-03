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

    /// D43 in TRIGGER (FR-E): a market locked at u = 1 with theta_CP1 = +0.05 commits lane 192 = 34,406 (above 1) and
    /// the store receives exactly 1e18; the locked label counts as covered. The 2 pp delta is measured on the value the
    /// store would receive (min(lane, 1)): u falling to 0.97 moves the lane by 3 pp (34,406 -> 33,423) but both are
    /// above 1, so nothing material is published (no poke); u falling to 0.90 moves the store value by 5 pp: material.
    function test_d43_trigger_lockedMarket_deltaIsOnTheStoreValue() public {
        I.InitState memory st;
        (st.w, st.f, st.v) = fr.weights();
        for (uint256 m; m < 3; ++m) {
            tba[m] = tsa[m]; // u = 1
            st.tsa[m] = uint128(tsa[m]);
            st.tba[m] = uint128(tba[m]);
            st.theta[m][FR.TH_CP1] = 838_861; // +0.05
        }
        fr.initState(keccak256(abi.encode(st)), st);
        _tick(); // init
        Vm.Log[] memory logs = _tickLogs(); // T = 1: material (from nothing), one hop
        Req[] memory rs = _requests(logs, address(fr));
        assertEq(rs.length, 1);
        assertTrue(rs[0].trigger & FR.P_DELTA != 0, "material: q90 moved from nothing");
        for (uint256 k; k < 3; ++k) {
            assertEq(rs[0].q90[k], 1e18, "the store receives exactly 1e18");
            assertEq((fr.ring(uint8(k), 1)[2] >> FR.LANE_PUB) & 0xffff, 34_406, "lane 192 above 1");
        }
        _ack(rs[0].epoch, FR.ACK_STORED);

        // u -> 0.97 on every market: lanes 33,423 (> 2^15), a raw move of 3 pp, a store move of 0.
        for (uint256 m; m < 3; ++m) {
            _supply(m, tsa[m] * 309 / 10_000, makeAddr("lender"));
        }
        logs = _tickLogs();
        assertEq(_requests(logs, address(fr)).length, 0, "nothing the store would see moved: no publish");
        assertEq(_pub().pending & FR.P_DELTA, 0, "and no delta pending");
        uint256 lane = (fr.ring(0, 2)[2] >> FR.LANE_PUB) & 0xffff;
        assertGt(lane, 1 << 15);
        assertGe((34_406 - lane) * FR.WAD_PER_Q15, FR.DELTA_Q90_WAD, "the raw lane did move >= 2 pp");

        // Market 1 -> u = 0.90: lane 0.95, a store move of 5 pp: material.
        _supply(1, tsa[1] * 778 / 10_000, makeAddr("lender"));
        logs = _tickLogs();
        rs = _requests(logs, address(fr));
        assertEq(rs.length, 1);
        assertTrue(rs[0].trigger & FR.P_DELTA != 0, "a delta on the store value");
        uint256 l1 = (fr.ring(1, 3)[2] >> FR.LANE_PUB) & 0xffff;
        assertLt(l1, 1 << 15);
        assertEq(rs[0].q90[1], l1 * FR.WAD_PER_Q15, "below 1 the q90 is the lane");
        assertEq(rs[0].q90[0], 1e18, "above 1 it is cut to 1");
        _ack(rs[0].epoch, FR.ACK_STORED);

        // Maturity of T = 1 at T = 1 + H: y <= 1 and lane 192 = 34,406 > 2^15, so the label is covered.
        uint256 seen;
        for (uint256 i; i < H - 3; ++i) {
            _tick();
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
        }
        logs = _tickLogs(); // T = 1 + H
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(fr) || logs[i].topics[0] != SCORED) continue;
            (, uint64 y, uint256 committed, bool covered) = abi.decode(logs[i].data, (uint8, uint64, uint256, bool));
            assertEq((committed >> FR.RING_TICK_SHIFT) & 0xffffff, 1);
            assertEq((committed >> FR.LANE_PUB) & 0xffff, 34_406);
            assertLe(y, 1e18);
            assertTrue(covered, "lane 192 above 1 covers any label");
            ++seen;
        }
        assertEq(seen, 3);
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
