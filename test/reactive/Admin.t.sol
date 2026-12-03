// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { ForesightBrain } from "../../src/brain/ForesightBrain.sol";
import { FR, Core } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Owner functions (spec 3.1), their validation and the read models.
contract AdminTest is FRTestBase {
    bytes32 internal constant UNSUBSCRIBE = 0x15fca4b8348be4e206988055f4ba52d98f0ba260e633cf0968042fcfb004a944;
    bytes32 internal constant SUBSCRIBE = 0xe9b38458922e1af481b2244c7c2bb32e465e90c352946042d2a09472fad6c246;

    function setUp() public {
        _deploy(FR.MODE_MODEL, 12, false);
        _tick();
    }

    function test_owner_everySetterIsOwnerOnly() public {
        bytes[] memory calls = new bytes[](21);
        calls[0] = abi.encodeCall(fr.setSlot, (0, I.SlotConfig(1, driver, ids[0], pubIds[0], address(0), false)));
        calls[1] = abi.encodeCall(fr.resetSlots, ());
        calls[2] = abi.encodeCall(fr.setClock, (FR.CLOCK_CRON, 0, address(0), FR.CRON100));
        calls[3] = abi.encodeCall(fr.setStore, (1, store, 600_000, 20, 900));
        calls[4] = abi.encodeCall(fr.setAave, (1, driver, weth, 1500));
        calls[5] = abi.encodeCall(fr.setTierParams, (ForesightDefaults.tiers()));
        calls[6] = abi.encodeCall(fr.setModelParams, (ForesightDefaults.model()));
        calls[7] = abi.encodeCall(fr.setFlags, (0));
        calls[8] = abi.encodeCall(fr.setKind, (0, false));
        calls[9] = abi.encodeCall(fr.setRR, (address(1), 1, address(2), address(3)));
        calls[10] = abi.encodeCall(fr.acceptRrOwnership, ());
        calls[11] = abi.encodeCall(fr.rrCall, ("", 0));
        I.InitState memory st;
        calls[12] = abi.encodeCall(fr.initState, (keccak256(abi.encode(st)), st));
        calls[13] = abi.encodeCall(fr.resyncMirror, (0, 1, 1));
        calls[14] = abi.encodeCall(fr.freezeTwin, ());
        calls[15] = abi.encodeCall(fr.pause, ());
        calls[16] = abi.encodeCall(fr.resume, ());
        calls[17] = abi.encodeCall(fr.withdrawNative, (payable(address(1)), 1));
        calls[18] = abi.encodeCall(fr.transferOwnership, (address(1)));
        calls[19] = abi.encodeCall(fr.lockConfig, ());
        calls[20] = abi.encodeCall(fr.resetPublish, ());
        vm.startPrank(makeAddr("stranger"));
        for (uint256 i; i < calls.length; ++i) {
            (bool ok, bytes memory ret) = address(fr).call(calls[i]);
            assertFalse(ok);
            assertEq(bytes4(ret), I.Unauthorized.selector);
        }
        vm.stopPrank();
    }

    function test_ownership_isTwoStep() public {
        address next = makeAddr("next");
        fr.transferOwnership(next);
        assertEq(fr.owner(), address(this));
        vm.expectRevert(I.Unauthorized.selector);
        vm.prank(makeAddr("other"));
        fr.acceptOwnership();
        vm.prank(next);
        fr.acceptOwnership();
        assertEq(fr.owner(), next);
        assertEq(fr.pendingOwner(), address(0));
    }

    function test_initState_checksTheHashAndInstalls() public {
        I.InitState memory st;
        (st.w,, st.v) = fr.weights();
        st.f = st.w;
        st.w[0] = 0x0100_0000; // lane 0 = 1/16 (any committed state)
        for (uint256 m; m < 3; ++m) {
            st.tsa[m] = uint128(100e18 * (m + 1));
            st.tba[m] = uint128(80e18 * (m + 1));
            st.theta[m] = [int32(1000), 2000, 3000, 4000];
        }
        st.aaveUQ24 = 12_345_678;
        bytes32 h = keccak256(abi.encode(st));
        vm.expectRevert(abi.encodeWithSelector(I.HashMismatch.selector, bytes32(uint256(1)), h));
        fr.initState(bytes32(uint256(1)), st);
        vm.expectEmit(true, true, true, true, address(fr));
        emit I.StateInitialized(h, keccak256(abi.encode(st.w)));
        fr.initState(h, st);
        assertEq(fr.weightsHash(), keccak256(abi.encode(st.w)));
        I.SlotView memory v = fr.slotState(1);
        assertEq(v.tsa, 200e18);
        assertEq(v.thetaQ24[3], 4000);
        assertEq(fr.aave().uaCur, 12_345_678);
        assertFalse(_core().inited, "the next tick re-initialises");
    }

    function test_setSlot_validation() public {
        vm.expectRevert(I.InvalidParams.selector);
        fr.setSlot(4, I.SlotConfig(1, driver, keccak256("x"), keccak256("y"), address(0), false));
        vm.expectRevert(I.InvalidParams.selector);
        fr.setSlot(3, I.SlotConfig(1, driver, bytes32(0), keccak256("y"), address(0), false));
        vm.expectRevert(I.InvalidParams.selector);
        fr.setSlot(3, I.SlotConfig(0, driver, keccak256("x"), keccak256("y"), address(0), false));
        // One market, one slot.
        vm.expectRevert(I.InvalidParams.selector);
        fr.setSlot(3, I.SlotConfig(uint64(BASE_SEPOLIA), driver, ids[0], keccak256("y"), address(0), false));
        // Replacing a slot moves its subscriptions and its route.
        fr.setSlot(0, I.SlotConfig(uint64(BASE_SEPOLIA), driver, keccak256("new"), keccak256("pub"), address(0), false));
        assertEq(fr.filters().length, 18);
        _tick();
        uint256 tba = fr.slotState(0).tba;
        _borrow(0, 1e18); // the old market id is no longer routed
        assertEq(fr.slotState(0).tba, tba);
    }

    function test_setModelParams_validatesAndResetsOnANewHorizon() public {
        I.ModelParams memory mp = ForesightDefaults.model();
        mp.H = 3;
        vm.expectRevert(I.InvalidParams.selector);
        fr.setModelParams(mp);
        mp.H = 17;
        vm.expectRevert(I.InvalidParams.selector);
        fr.setModelParams(mp);
        mp.H = 12;
        mp.leakShift = 3;
        vm.expectRevert(I.InvalidParams.selector);
        fr.setModelParams(mp);
        mp.leakShift = 2;
        mp.etaQ24 = (1 << 24) + 1;
        vm.expectRevert(I.InvalidParams.selector);
        fr.setModelParams(mp);
        mp.etaQ24 = 1000;
        fr.setModelParams(mp); // same H and leak: no reset
        assertTrue(_core().inited);
        mp.H = 8;
        fr.setModelParams(mp);
        Core memory c = _core();
        assertFalse(c.inited);
        assertEq(c.H, 8);
        assertEq(c.ringLen, 8);
    }

    function test_setTierParams_validatesAndCopiesTheTickTolerances() public {
        I.TierParams memory tp = ForesightDefaults.tiers();
        tp.ratioOpenQ24 = tp.ratioCloseQ24 + 1;
        vm.expectRevert(I.InvalidParams.selector);
        fr.setTierParams(tp);
        tp = ForesightDefaults.tiers();
        tp.covOpenLoQ24 = tp.covCloseLoQ24 - 1;
        vm.expectRevert(I.InvalidParams.selector);
        fr.setTierParams(tp);
        tp = ForesightDefaults.tiers();
        tp.holdTicks = 0;
        vm.expectRevert(I.InvalidParams.selector);
        fr.setTierParams(tp);
        tp = ForesightDefaults.tiers();
        tp.driftTolQ24 = 777;
        tp.maxTickGapSecs = 600;
        fr.setTierParams(tp);
        Core memory c = _core();
        assertEq(c.driftTolQ24, 777);
        assertEq(c.maxTickGapSecs, 600);
    }

    function test_setStore_andSetClock_validation() public {
        vm.expectRevert(I.InvalidParams.selector);
        fr.setStore(BASE_SEPOLIA, address(0), 600_000, 20, 900);
        vm.expectRevert(I.InvalidParams.selector);
        fr.setStore(BASE_SEPOLIA, store, 50_000, 20, 900);
        vm.expectRevert(I.InvalidParams.selector);
        fr.setClock(FR.CLOCK_CRON, 0, address(0), 123);
        vm.expectRevert(I.InvalidParams.selector);
        fr.setClock(FR.CLOCK_TAPE, BASE_SEPOLIA, driver, 0);
        vm.expectRevert(I.InvalidParams.selector);
        fr.setClock(7, BASE_SEPOLIA, driver, 1);
        address store2 = makeAddr("store2");
        fr.setStore(BASE_SEPOLIA, store2, 600_000, 20, 900);
        I.Filter[] memory f = fr.filters();
        bool old;
        bool fresh;
        for (uint256 i; i < f.length; ++i) {
            if (f[i].topic0 == FR.FORECAST_ACK) {
                if (f[i].contract_ == store) old = true;
                if (f[i].contract_ == store2) fresh = true;
            }
        }
        assertFalse(old);
        assertTrue(fresh);
    }

    function test_freezeTwin_copiesTheHeadAndFreezesBothBiases() public {
        _run(30, 2);
        fr.freezeTwin();
        for (uint8 m; m < 3; ++m) {
            int32[4] memory th = fr.slotState(m).thetaQ24;
            assertEq(th[3], th[0], "FROZEN keeps the model's end-of-warm-up theta");
        }
        (uint256[6] memory w0, uint256[6] memory f0, uint256[2] memory v0) = fr.weights();
        assertEq(keccak256(abi.encode(w0)), keccak256(abi.encode(f0)), "FROZEN = the head at freeze");
        assertTrue(_core().flags & FR.F_FREEZE_BIAS != 0);
        _run(12 + 6, 3);
        (uint256[6] memory w1, uint256[6] memory f1, uint256[2] memory v1) = fr.weights();
        assertTrue(keccak256(abi.encode(w1)) != keccak256(abi.encode(w0)), "the head still learns");
        assertEq(keccak256(abi.encode(f1)), keccak256(abi.encode(f0)), "FROZEN never trains");
        assertEq(uint32(w1[5] >> 64), uint32(w0[5] >> 64), "head bias lane 42 frozen");
        assertEq(uint32(v1[1] >> 64), uint32(v0[1] >> 64), "LIN bias lane 10 frozen");
    }

    function test_resyncMirror_isReported() public {
        vm.expectEmit(false, true, false, true, address(fr));
        emit I.MirrorDrift(0, ids[2], uint128(tsa[2]), uint128(tba[2]), 5e18, 4e18);
        fr.resyncMirror(2, 5e18, 4e18);
        assertEq(fr.slotState(2).tsa, 5e18);
        vm.expectRevert(I.InvalidParams.selector);
        fr.resyncMirror(3, 1, 1);
    }

    function test_setKind_keepsSeparateScoreboards() public {
        _run(14, 1);
        uint256 n = fr.scores().nLabels;
        assertGt(n, 0);
        fr.setKind(2, false);
        assertEq(fr.scores().kind, 2);
        assertEq(fr.scores().nLabels, 0, "a new kind starts at E = 1 with no labels");
        fr.setKind(1, false);
        assertEq(fr.scores().nLabels, n, "kinds are never pooled");
        // v1.2 (spec-v1.2 D28): kind 3 (TAPE_TEST) has a scoreboard of its own; 4 is out of range.
        fr.setKind(3, false);
        assertEq(fr.scores().kind, 3);
        assertEq(fr.scores().nLabels, 0, "TAPE_TEST is not pooled with TAPE");
        fr.setKind(1, true);
        assertEq(fr.scores().nLabels, 0);
        vm.expectRevert(I.InvalidParams.selector);
        fr.setKind(4, false);
    }

    function test_pauseAndResume_removeAndRestoreEverySubscription() public {
        uint256 n = fr.filters().length;
        vm.recordLogs();
        fr.pause();
        assertEq(_countSys(vm.getRecordedLogs(), UNSUBSCRIBE), n);
        assertTrue(_core().flags & FR.F_PAUSED != 0);
        fr.pause(); // idempotent
        vm.recordLogs();
        fr.resume();
        assertEq(_countSys(vm.getRecordedLogs(), SUBSCRIBE), n);
        assertEq(fr.filters().length, n);
    }

    function _countSys(Vm.Log[] memory logs, bytes32 t0) internal pure returns (uint256 k) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == SYS && logs[i].topics[0] == t0) ++k;
        }
    }

    function test_views() public {
        assertEq(fr.seed(), ForesightBrain.seed());
        _run(3, 2);
        (uint64 qM, uint64 qC, uint64 qL, uint64 qF) = fr.predictNow(0);
        assertGt(qM, 0.5e18);
        assertGt(qC, 0.5e18);
        assertGt(qL, 0.5e18);
        assertGt(qF, 0.5e18);
        assertLe(qM, 1e18);
        (uint64 z,,,) = fr.predictNow(3);
        assertEq(z, 0, "inactive slot");
        I.SlotView memory v = fr.slotState(0);
        assertTrue(v.active);
        assertEq(v.config.marketId, ids[0]);
        I.TierView memory t = fr.tier();
        assertEq(t.tier, FR.TIER_CLOSED);
        assertEq(t.reason, FR.R_NO_EVIDENCE);
    }

    function test_funds_coverDebtAndWithdraw() public {
        fr.coverDebt(); // no debt: a no-op that never reverts
        uint256 b = address(fr).balance;
        address payable to = payable(makeAddr("treasury"));
        fr.withdrawNative(to, 1 ether);
        assertEq(address(fr).balance, b - 1 ether);
        assertEq(to.balance, 1 ether);
    }

    /// setFlags never clears pause or the transient publish bits (a pending tier publish survives a flag change).
    function test_setFlags_keepsPauseAndTransientBits() public {
        _deploy(FR.MODE_MODEL, 12, true);
        _tick();
        _tick(); // hop A: a status publish is due
        assertTrue(_core().flags & FR.F_PUB_DUE != 0);
        fr.setFlags(FR.F_SPLIT | FR.F_KEEPER);
        assertTrue(_core().flags & FR.F_PUB_DUE != 0, "still due");
        assertTrue(_core().flags & FR.F_KEEPER != 0);
        fr.pause();
        fr.setFlags(FR.F_SPLIT);
        assertTrue(_core().flags & FR.F_PAUSED != 0, "still paused");
        vm.expectRevert(I.InvalidParams.selector);
        fr.setFlags(FR.F_PAUSED);
    }

    // Each expectRevert + `new` is the last call of its test: a reverting constructor ends the test body otherwise.
    function test_constructor_rejectsBadMode() public {
        I.Deployment memory d = ForesightDefaults.deployment(2, 1);
        vm.expectRevert(I.InvalidParams.selector);
        new ForesightReactive(d);
    }

    function test_constructor_rejectsKind4() public {
        I.Deployment memory d = ForesightDefaults.deployment(0, 4);
        vm.expectRevert(I.InvalidParams.selector);
        new ForesightReactive(d);
    }

    function test_constructor_acceptsKind3_TapeTest() public {
        ForesightReactive f = new ForesightReactive(ForesightDefaults.deployment(0, 3)); // D28: TAPE-TEST
        assertEq(f.scores().kind, 3);
    }
}
