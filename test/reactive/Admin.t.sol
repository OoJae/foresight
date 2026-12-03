// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { ForesightBrain } from "../../src/brain/ForesightBrain.sol";
import { FR, Core } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightScore } from "../../src/reactive/lib/ForesightScore.sol";
import { Q } from "../../src/reactive/lib/Q.sol";
import { Test } from "forge-std/Test.sol";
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
        bytes[] memory calls = new bytes[](22);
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
        calls[21] = abi.encodeCall(fr.setEnsParams, (ForesightDefaults.ens()));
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
            st.theta[m] = [int32(1000), 2000, 3000, 4000, -5000, 6000, -7000];
        }
        st.aaveUQ24 = 12_345_678;
        bytes32 h = keccak256(abi.encode(st));
        vm.expectRevert(abi.encodeWithSelector(I.HashMismatch.selector, bytes32(uint256(1)), h));
        fr.initState(bytes32(uint256(1)), st);
        bytes32 modelHash = keccak256(abi.encode(st.w, st.f, st.v, st.theta, st.hedge, st.freezeBias));
        vm.expectEmit(true, true, true, true, address(fr));
        emit I.StateInitialized(h, modelHash, keccak256(abi.encode(st.w)));
        fr.initState(h, st);
        assertEq(fr.weightsHash(), keccak256(abi.encode(st.w)));
        I.SlotView memory v = fr.slotState(1);
        assertEq(v.tsa, 200e18);
        assertEq(v.thetaQ24[FR.TH_FRZ], 4000);
        assertEq(v.thetaQ24[FR.TH_ENS], -7000);
        for (uint256 k; k < 5; ++k) {
            assertEq(v.hedge[k], 0);
            assertEq(v.mix[k], 32_768, "the m cache rebuilt on chain: uniform");
        }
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
        mp.leakShift = _core().leakShift;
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
        assertEq(c.ringLen, 9, "H + 1 in both tick modes");
    }

    function test_setTierParams_validatesAndCopiesTheTickTolerances() public {
        I.TierParams memory tp = ForesightDefaults.tiers();
        tp.eCloseQ24 = tp.eOpenQ24 + 1;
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
            int32[7] memory th = fr.slotState(m).thetaQ24;
            assertEq(th[FR.TH_FRZ], th[FR.TH_ESN], "FROZEN keeps ESN's end-of-warm-up theta");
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
        (uint64 qE, uint64 qC1, uint64 qC2, uint64 qC3, uint64 qN, uint64 qL, uint64 qF) = fr.predictNow(0);
        uint64[7] memory q = [qE, qC1, qC2, qC3, qN, qL, qF];
        for (uint256 k; k < 7; ++k) {
            assertGt(q[k], 0.5e18);
            assertLe(q[k], 1e18);
        }
        (uint64 z,,,,,,) = fr.predictNow(3);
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

    /// setFlags never clears pause or the transient tick bits (a due hop C survives a flag change without a split
    /// change).
    function test_setFlags_keepsPauseAndTransientBits() public {
        _deploy(FR.MODE_MODEL, 8, true);
        _tick();
        for (uint256 i; i < 9; ++i) {
            _tickSplit();
        }
        _tick();
        _hopB(nextTick - 1); // labels matured: hop C due
        assertTrue(_core().flags & FR.F_LEARN_DUE != 0);
        fr.setFlags(FR.F_SPLIT | FR.F_KEEPER);
        assertTrue(_core().flags & FR.F_LEARN_DUE != 0, "still due");
        assertTrue(_core().flags & FR.F_KEEPER != 0);
        fr.pause();
        fr.setFlags(FR.F_SPLIT);
        assertTrue(_core().flags & FR.F_PAUSED != 0, "still paused");
        vm.expectRevert(I.InvalidParams.selector);
        fr.setFlags(FR.F_PAUSED);
    }

    // Each expectRevert + `new` is the last call of its test: a reverting constructor ends the test body otherwise.
    function test_constructor_rejectsBadMode() public {
        I.Deployment memory d = ForesightDefaults.deployment(3, 1);
        vm.expectRevert(I.InvalidParams.selector);
        new ForesightReactive(d);
    }

    function test_constructor_acceptsTrigger() public {
        ForesightReactive f = new ForesightReactive(ForesightDefaults.deployment(FR.MODE_TRIGGER, 3)); // D14: FR-E
        assertEq(f.core().mode, FR.MODE_TRIGGER);
    }

    /// The constructor sets EnsParams with setEnsParams' validation (spec-v1.2 7.5): alpha must be 0 (D3).
    function test_constructor_rejectsNonZeroAlpha() public {
        I.Deployment memory d = ForesightDefaults.deployment(0, 1);
        d.ens.alphaQ24 = 1;
        vm.expectRevert(I.InvalidParams.selector);
        new ForesightReactive(d);
    }

    function test_constructor_rejectsGammaAboveOne() public {
        I.Deployment memory d = ForesightDefaults.deployment(0, 1);
        d.ens.gammaEnsQ24 = uint32((1 << 24) + 1);
        vm.expectRevert(I.InvalidParams.selector);
        new ForesightReactive(d);
    }

    function test_constructor_setsEnsAndWHash() public {
        vm.recordLogs();
        ForesightReactive f = new ForesightReactive(ForesightDefaults.deployment(0, 1));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == I.EnsParamsSet.selector) {
                assertEq(logs[i].data, abi.encode(ForesightDefaults.ens()));
                seen = true;
            }
        }
        assertTrue(seen, "EnsParamsSet");
        assertEq(
            vm.load(
                address(f), bytes32(uint256(0x0465ca9763db148a7f418c8ad668c6222739663febeb48ecfe7f04d8500cb000) + 32)
            ),
            f.weightsHash(),
            "wHash"
        );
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

/// @notice The v1.2 owner functions (spec-v1.2 5.2, 7.5-7.9; build plan P1 `Admin.t.sol` extended): `initState` v1.2
/// (hash, theta range, max v = 0, the m cache rebuilt; the b-cov board installed with the e-process lanes, the shadow
/// word and eMinQ10 at their initial values; the tier capped at CALIBRATED; modelHash and StateInitialized),
/// `setKind` after `initState` erasing the board, `setEnsParams` (alpha != 0 reverts; locked by `lockConfig`), and the
/// ConfigLocked v1.2 hashes.
contract AdminV12Test is FRTestBase {
    uint8 internal constant H = 8;
    uint256 internal constant LAYOUT = 0x0465ca9763db148a7f418c8ad668c6222739663febeb48ecfe7f04d8500cb000;

    function setUp() public {
        _deploy(FR.MODE_MODEL, H, true);
        fr.setKind(3, true); // TAPE_TEST
        _tick();
    }

    /* ------------------------------------------------------ helpers ------------------------------------------------ */

    function _boardSlot(uint256 kind) internal pure returns (uint256) {
        return LAYOUT + 282 + 20 * kind; // b, window, shadow, blocks[9], lanes[8]
    }

    function _word(uint256 slot) internal view returns (uint256) {
        return uint256(vm.load(address(fr), bytes32(slot)));
    }

    function _header(
        uint256 nLabels,
        uint256 blocksDone,
        uint256 tier,
        uint256 reason,
        uint256 bits,
        uint256 holdUntil,
        uint256 lastGapTick,
        int16 eMinQ10
    ) internal pure returns (uint256 w) {
        w = nLabels | (uint256(7) << 40) | (blocksDone << 64) | (uint256(3) << 88) | (tier << 112) | (reason << 120)
            | (bits << 128) | (uint256(2) << 136) | (holdUntil << 160) | (lastGapTick << 200)
            | (uint256(uint16(eMinQ10)) << 240);
    }

    /// A state with the current weights, three markets' mirrors, in-range offsets and a uniform Hedge book.
    function _state() internal view returns (I.InitState memory st) {
        (st.w, st.f, st.v) = fr.weights();
        for (uint256 m; m < 3; ++m) {
            st.tsa[m] = uint128(tsa[m]);
            st.tba[m] = uint128(tba[m]);
            st.theta[m] = [int32(1000), 2000, 3000, 4000, -5000, 6000, -7000];
        }
    }

    function _board(I.InitState memory st, uint256 header) internal pure {
        st.hasBoard = true;
        st.board.header = header;
        st.board.window = (uint256(1) << 255) | (uint256(512) << 240) | (uint256(470) << 224) | 123_456;
        for (uint256 i; i < 9; ++i) {
            st.board.blocks[i] = (uint256(1) << 255) | (uint256(64) << 232) | (uint256(58 + i % 3) << 224) | (i + 1);
        }
        st.board.blocks[4] = uint256(1) << 255; // the open block (blocksDone % 9 = 4 below), empty
    }

    function _install(I.InitState memory st) internal returns (bytes32 h) {
        h = keccak256(abi.encode(st));
        fr.initState(h, st);
    }

    /* ------------------------------------------------- initState v1.2 ---------------------------------------------- */

    /// b-cov (spec-v1.2 5.2): header, window and blocks land in the current kind's board; the header is normalised (the
    /// remaining hold capped at holdTicks, no gap marker, EARNED -> CALIBRATED with reason OK, eMinQ10 = 0); every
    /// e-process lane and the shadow word are at E = 1; the core's tier copy follows; the init tick re-anchors the hold.
    function test_initState_installsTheBoard_lanesReset_tierCapped() public {
        // Move the e-process lanes first, so that the reset is visible.
        uint256 lanesSlot = _boardSlot(3) + 12;
        vm.store(address(fr), bytes32(lanesSlot), bytes32(uint256(0xdead)));
        vm.store(address(fr), bytes32(_boardSlot(3) + 2), bytes32(uint256(0xbeef)));
        I.InitState memory st = _state();
        uint256 bits = FR.B_LOSS_OK | FR.B_COV_OPEN | FR.B_COV_STAY;
        _board(st, _header(9000, 13, FR.TIER_EARNED, FR.R_EVIDENCE, bits, 40, 777, 2500));
        _install(st);

        uint256 hw = _word(_boardSlot(3));
        assertEq(hw, _header(9000, 13, FR.TIER_CALIBRATED, FR.R_OK, bits, 32, 0, 0), "normalised header");
        assertEq(_word(_boardSlot(3) + 1), st.board.window, "window");
        for (uint256 i; i < 9; ++i) {
            assertEq(_word(_boardSlot(3) + 3 + i), st.board.blocks[i], "blocks");
        }
        assertEq(_word(_boardSlot(3) + 2), ForesightScore.SHADOW_INIT, "shadow at E = 1");
        for (uint256 j; j < 8; ++j) {
            assertEq(
                _word(lanesSlot + j),
                ForesightScore.LANE_INIT | (ForesightScore.LANE_INIT << 128),
                "every e-process lane at E = 1"
            );
        }
        assertEq(_core().tier, FR.TIER_CALIBRATED, "the core's tier copy follows the board");
        I.TierView memory t = fr.tier();
        assertEq(t.tier, FR.TIER_CALIBRATED);
        assertEq(t.reason, FR.R_OK);
        assertEq(t.eMinQ24, 0);
        // The init tick re-anchors the remaining hold on its own tick number (R9).
        nextTick = 50;
        _tick();
        assertEq(fr.tier().holdUntil, 50 + 32, "hold re-anchored at the init tick");
    }

    /// A board below EARNED keeps its tier and reason; the remainder of a hold shorter than holdTicks is kept.
    function test_initState_boardBelowEarned_keepsTierAndHold() public {
        I.InitState memory st = _state();
        _board(st, _header(900, 9, FR.TIER_CLOSED, FR.R_MISCALIBRATED, FR.B_LOSS_OK, 5, 0, 0));
        _install(st);
        assertEq(_word(_boardSlot(3)), _header(900, 9, FR.TIER_CLOSED, FR.R_MISCALIBRATED, FR.B_LOSS_OK, 5, 0, 0));
        assertEq(_core().tier, FR.TIER_CLOSED);
    }

    /// Without a board the coverage board stays as it is, and the e-process restarts at E = 1 all the same (spec-v1.2
    /// D9: "reset by initState, always").
    function test_initState_noBoard_keepsCoverage_resetsTheEProcess() public {
        for (uint256 i; i < 40; ++i) {
            _randomFlows(i, 3);
            _tickSplit();
        }
        uint256 hw0 = _word(_boardSlot(3));
        uint256 win0 = _word(_boardSlot(3) + 1);
        assertGt(uint40(hw0), 0, "labels scored");
        vm.store(address(fr), bytes32(_boardSlot(3) + 12), bytes32(uint256(0xdead)));
        _install(_state());
        assertEq(uint40(_word(_boardSlot(3))), uint40(hw0), "labels kept");
        assertEq(_word(_boardSlot(3) + 1), win0, "window kept");
        assertEq(_word(_boardSlot(3) + 12), ForesightScore.LANE_INIT | (ForesightScore.LANE_INIT << 128), "E = 1");
        assertEq(_word(_boardSlot(3) + 2), ForesightScore.SHADOW_INIT);
        assertEq(int16(uint16(_word(_boardSlot(3)) >> 240)), 0, "eMinQ10 = 0");
    }

    function test_initState_rejectsThetaOutOfRange() public {
        I.InitState memory st = _state();
        st.theta[1][FR.TH_CP2] = int32(FR.THETA_HI_Q24) + 1;
        bytes32 h = keccak256(abi.encode(st));
        vm.expectRevert(I.InvalidParams.selector);
        fr.initState(h, st);
        st = _state();
        st.theta[0][FR.TH_ENS] = int32(FR.THETA_LO_Q24) - 1;
        h = keccak256(abi.encode(st));
        vm.expectRevert(I.InvalidParams.selector);
        fr.initState(h, st);
        st = _state();
        st.theta[3][FR.TH_ESN] = int32(FR.THETA_HI_Q24) + 1; // an inactive market is checked too
        h = keccak256(abi.encode(st));
        vm.expectRevert(I.InvalidParams.selector);
        fr.initState(h, st);
        // Both bounds are inclusive.
        st = _state();
        st.theta[2] = [int32(FR.THETA_LO_Q24), int32(FR.THETA_HI_Q24), 0, 0, 0, 0, int32(FR.THETA_LO_Q24)];
        _install(st);
        assertEq(fr.slotState(2).thetaQ24[FR.TH_CP1], int32(FR.THETA_HI_Q24));
    }

    function _hedge(int32[5] memory v) internal pure returns (uint256 hv) {
        for (uint256 i; i < 5; ++i) {
            hv |= uint256(uint32(v[i])) << (32 * i);
        }
    }

    /// max v = 0 per active market (spec-v1.2 7.7); bits above 159 must be 0 (the m cache is rebuilt on chain).
    function test_initState_rejectsMaxVNotZero_rebuildsTheCache() public {
        I.InitState memory st = _state();
        st.hedge[0] = _hedge([int32(-1), -2, -3, -4, -5]);
        bytes32 h = keccak256(abi.encode(st));
        vm.expectRevert(I.InvalidParams.selector);
        fr.initState(h, st);
        st.hedge[0] = _hedge([int32(1), 0, -3, -4, -5]);
        h = keccak256(abi.encode(st));
        vm.expectRevert(I.InvalidParams.selector);
        fr.initState(h, st);
        st.hedge[0] = ForesightScore.hedgeInit(); // a cached word, not bits 0..159
        h = keccak256(abi.encode(st));
        vm.expectRevert(I.InvalidParams.selector);
        fr.initState(h, st);

        int32[5] memory v = [int32(-40_000_000), 0, -1_000_000, -16_777_216, -300_000_000];
        st.hedge[0] = _hedge(v);
        st.hedge[3] = _hedge([int32(-1), -1, -1, -1, -1]); // inactive market: not checked, not installed
        _install(st);
        I.SlotView memory sv = fr.slotState(0);
        uint256 want = ForesightScore.hedgeRebuildCache(_hedge(v));
        for (uint256 k; k < 5; ++k) {
            assertEq(sv.hedge[k], v[k], "log-weights");
            assertEq(sv.mix[k], uint16(want >> (160 + 16 * k)), "the m cache rebuilt on chain");
        }
        assertEq(sv.mix[1], 32_768, "the max lane weighs 32,768");
        assertEq(sv.mix[4], 0, "v below -17 nats weighs 0");
        assertEq(uint256(vm.load(address(fr), bytes32(LAYOUT + 34 + 3 * 62 + 10))), 0, "inactive hx untouched");
    }

    /// stateHash, modelHash and weightsHash (spec-v1.2 7.7, D30): the event, the stored stateHash (Layout +33) and the
    /// cached wHash (+32); F_FREEZE_BIAS when asked.
    function test_initState_hashes_andFreezeBias() public {
        I.InitState memory st = _state();
        st.w[0] = 0x0100_0000;
        st.freezeBias = true;
        st.hedge[1] = _hedge([int32(0), -5, -6, -7, -8]);
        bytes32 h = keccak256(abi.encode(st));
        bytes32 modelHash = keccak256(abi.encode(st.w, st.f, st.v, st.theta, st.hedge, st.freezeBias));
        vm.expectEmit(true, true, true, true, address(fr));
        emit I.StateInitialized(h, modelHash, keccak256(abi.encode(st.w)));
        fr.initState(h, st);
        assertEq(vm.load(address(fr), bytes32(LAYOUT + 33)), h, "stateHash");
        assertEq(vm.load(address(fr), bytes32(LAYOUT + 32)), keccak256(abi.encode(st.w)), "wHash");
        assertEq(fr.weightsHash(), keccak256(abi.encode(st.w)));
        assertTrue(_core().flags & FR.F_FREEZE_BIAS != 0);
    }

    /// spec-v1.2 5.2: setKind(3, true) -> initState -> lockConfig; a setKind after initState erases the snapshot.
    function test_setKind_afterInitState_erasesTheBoard() public {
        I.InitState memory st = _state();
        _board(st, _header(9000, 13, FR.TIER_CALIBRATED, FR.R_OK, FR.B_LOSS_OK | FR.B_COV_STAY, 0, 0, 0));
        _install(st);
        assertEq(fr.scores().nLabels, 9000);
        assertEq(_core().tier, FR.TIER_CALIBRATED);
        fr.setKind(3, true);
        assertEq(fr.scores().nLabels, 0, "the snapshot is gone");
        assertEq(fr.scores().blocksDone, 0);
        assertEq(_word(_boardSlot(3) + 1), ForesightScore.WINDOW_SENTINEL, "window reset");
        assertEq(_core().tier, FR.TIER_CLOSED);
        assertEq(fr.tier().reason, FR.R_NO_EVIDENCE);
    }

    /// TRIGGER has no gate (spec-v1.2 4.1, D14): a board installed into FR-E never opens its core tier, here or after
    /// a setKind, so its publishes keep gateOpen = 0.
    function test_initState_trigger_tierStaysClosed() public {
        _deploy(FR.MODE_TRIGGER, H, false);
        fr.setKind(3, true);
        _tick();
        I.InitState memory st = _state();
        _board(st, _header(9000, 13, FR.TIER_CALIBRATED, FR.R_OK, FR.B_LOSS_OK | FR.B_COV_STAY, 0, 0, 0));
        _install(st);
        assertEq(_core().tier, FR.TIER_CLOSED, "initState");
        fr.setKind(3, false);
        assertEq(_core().tier, FR.TIER_CLOSED, "setKind");
        assertEq(fr.scores().nLabels, 9000, "the board itself is installed");
    }

    /* ---------------------------------------------- setEnsParams, lockConfig -------------------------------------- */

    function test_setEnsParams_validates_emits_andIsLockedByLockConfig() public {
        I.EnsParams memory e = ForesightDefaults.ens();
        e.alphaQ24 = 1;
        vm.expectRevert(I.InvalidParams.selector);
        fr.setEnsParams(e); // D3: no fixed share
        e = ForesightDefaults.ens();
        e.gammaCp2Q24 = uint32((1 << 24) + 1);
        vm.expectRevert(I.InvalidParams.selector);
        fr.setEnsParams(e);
        e = ForesightDefaults.ens();
        e.gammaCp3Q24 = uint32((1 << 24) + 1);
        vm.expectRevert(I.InvalidParams.selector);
        fr.setEnsParams(e);
        e = ForesightDefaults.ens();
        e.gammaEnsQ24 = uint32((1 << 24) + 1);
        vm.expectRevert(I.InvalidParams.selector);
        fr.setEnsParams(e);
        // beta < 256 * 2^24 holds for every uint32. Edges accepted: gamma = 2^24, beta = 2^32 - 1 (just below 256).
        e = I.EnsParams(uint32(1 << 24), 0, uint32(1 << 24), uint32((256 << 24) - 1), 0);
        vm.expectEmit(true, true, true, true, address(fr));
        emit I.EnsParamsSet(e);
        fr.setEnsParams(e);
        uint256 w = uint256(1 << 24) | (uint256(1 << 24) << 64) | (uint256((256 << 24) - 1) << 96);
        assertEq(uint256(vm.load(address(fr), bytes32(LAYOUT + 8))), w, "Layout.ens");
        fr.setEnsParams(ForesightDefaults.ens());
        fr.lockConfig();
        vm.expectRevert(I.ConfigIsLocked.selector);
        fr.setEnsParams(ForesightDefaults.ens());
    }

    /// ConfigLocked v1.2 (spec-v1.2 7.8): keccak256(abi.encode(tierParams)), keccak256(abi.encode(modelParams,
    /// ensParams)), stateHash.
    function test_lockConfig_v12Hashes_beforeAndAfterInitState() public {
        I.ModelParams memory mp = ForesightDefaults.model();
        I.TierParams memory tp = ForesightDefaults.tiers();
        I.EnsParams memory e = ForesightDefaults.ens();
        I.InitState memory st = _state();
        bytes32 h = _install(st);
        vm.expectEmit(true, true, true, true, address(fr));
        emit I.ConfigLocked(keccak256(abi.encode(tp)), keccak256(abi.encode(mp, e)), h);
        fr.lockConfig();
        vm.expectRevert(I.ConfigIsLocked.selector);
        fr.initState(h, st);

        // A fresh instance with no initState locks with stateHash 0; setters change the hashes.
        _deploy(FR.MODE_BASELINE, H, false);
        mp.H = H;
        mp.etaQ24 = 1;
        fr.setModelParams(mp);
        e.betaQ24 = 7;
        fr.setEnsParams(e);
        tp.holdTicks = 9;
        fr.setTierParams(tp);
        vm.expectEmit(true, true, true, true, address(fr));
        emit I.ConfigLocked(keccak256(abi.encode(tp)), keccak256(abi.encode(mp, e)), bytes32(0));
        fr.lockConfig();
    }
}

/// @notice ForesightDefaults = spec-v1.2 3.1, 3.2, 4.4 and 7.5, value by value; the feature constants are parsed from
/// research/results/v2/config.json and from the `scaler` block of research/ensemble/train_choice.json (the decimal
/// strings, converted exactly: round(c * 2^24) and round(2^24 / s), half to even).
contract DefaultsTest is Test {
    function test_defaults_model_spec32() public pure {
        I.ModelParams memory m = ForesightDefaults.model();
        assertEq(m.H, 8, "H = 8 ticks");
        assertEq(m.leakShift, 1, "leak shift 1");
        assertEq(m.etaQ24, 10_486, "head eta 0.000625");
        assertEq(m.linEtaQ24, 10_486, "LIN eta 0.000625");
        assertEq(m.gammaModelQ24, 1049, "ESN gamma 6.25e-5");
        assertEq(m.gammaLinQ24, 1049, "LIN gamma 6.25e-5");
        assertEq(m.gammaFrzQ24, 1049, "FRZ gamma 6.25e-5");
        assertEq(m.gammaCpQ24, 4194, "CP1 = CPg gamma 2.5e-4");
        assertEq(m.handAQ24, 33_554_432, "hand rule a = 2.0 (never reached, D12)");
        assertEq(m.handBQ24, 0, "hand rule b = 0");
        // Each Q24 value is round(x * 2^24), half to even.
        assertEq(m.etaQ24, _q24(625, 1e6));
        assertEq(m.gammaModelQ24, _q24(625, 1e7));
        assertEq(m.gammaCpQ24, _q24(25, 1e5));
    }

    function test_defaults_ens_spec32_75() public pure {
        I.EnsParams memory e = ForesightDefaults.ens();
        assertEq(e.gammaCp2Q24, 8389, "CP2 gamma 5e-4");
        assertEq(e.gammaCp3Q24, 16_777, "CP3 gamma 1e-3");
        assertEq(e.gammaEnsQ24, 131, "ENS gamma 7.8125e-6");
        assertEq(e.betaQ24, 207_126, "beta 1/81");
        assertEq(e.alphaQ24, 0, "alpha 0 (D3)");
        assertEq(e.gammaCp2Q24, _q24(5, 1e4));
        assertEq(e.gammaCp3Q24, _q24(1, 1e3));
        assertEq(e.gammaEnsQ24, _q24(78_125, 1e10));
        assertEq(e.betaQ24, _q24(1, 81));
    }

    function test_defaults_tiers_spec44() public pure {
        I.TierParams memory t = ForesightDefaults.tiers();
        assertEq(t.eOpenQ24, 38_630_968, "ln 10");
        assertEq(t.eCloseQ24, 27_001_888, "ln 5");
        assertEq(t.dropMaxBps, 1000);
        assertEq(t.holdTicks, 32);
        assertEq(t.minLabelsPerH, 100, "800 labels at H = 8");
        assertEq(t.lossMinQ24, 8389, "0.0005");
        assertEq(t.covOpenLoQ24, 14_428_406, "0.86");
        assertEq(t.covOpenHiQ24, 15_770_583, "0.94");
        assertEq(t.covCloseLoQ24, 13_925_089, "0.83");
        assertEq(t.covCloseHiQ24, 16_273_900, "0.97");
        assertEq(t.driftTolQ24, 168, "1e-5");
        assertEq(t.maxTickGapSecs, 0, "off");
        assertEq(t.lossMinQ24, _q24(5, 1e4));
        assertEq(t.covOpenLoQ24, _q24(86, 100));
        assertEq(t.covOpenHiQ24, _q24(94, 100));
        assertEq(t.covCloseLoQ24, _q24(83, 100));
        assertEq(t.covCloseHiQ24, _q24(97, 100));
        // ln 10 and ln 5 in Q24 (to 1 ulp: the values are the spec's, 38,630,967.3 and 27,001,887.6 exactly).
        assertApproxEqAbs(uint256(int256(t.eOpenQ24)), 38_630_967, 1);
        assertApproxEqAbs(uint256(int256(t.eCloseQ24)), 27_001_888, 1);
    }

    function test_defaults_deployment_weightsHashAndKinds() public pure {
        I.Deployment memory d = ForesightDefaults.deployment(FR.MODE_TRIGGER, 3);
        assertEq(d.mode, FR.MODE_TRIGGER);
        assertEq(d.kind, 3);
        assertEq(keccak256(abi.encode(d.model)), keccak256(abi.encode(ForesightDefaults.model())));
        assertEq(keccak256(abi.encode(d.tiers)), keccak256(abi.encode(ForesightDefaults.tiers())));
        assertEq(keccak256(abi.encode(d.ens)), keccak256(abi.encode(ForesightDefaults.ens())));
        // Persistence + 0.02, unchanged (spec-v1.2 3.1, [PR 2]).
        assertEq(
            keccak256(abi.encode(d.w0)),
            0x1e42f5da3061331c258b84be84b0a911017ffaa16336f8f9df850b3045d92007,
            "the research init weights hash"
        );
        assertEq(keccak256(abi.encode(d.v0)), keccak256(abi.encode([d.w0[4], d.w0[5]])), "LIN = the head's init");
    }

    /// spec-v1.2 3.1: centre and inverse scale = config.json's centreQ24 / invScaleQ24 = round(c 2^24) and
    /// round(2^24 / s) of train_choice.json's scaler; lanes 5, 6, 7 and 9 are 0.
    function test_defaults_featureScaler_equalsV2ConfigAndTrainChoice() public view {
        int32[10] memory c = ForesightDefaults.centreQ24();
        uint32[10] memory sInv = ForesightDefaults.invScaleQ24();
        I.Deployment memory d = ForesightDefaults.deployment(0, 1);
        assertEq(keccak256(abi.encode(d.centreQ24)), keccak256(abi.encode(c)));
        assertEq(keccak256(abi.encode(d.invScaleQ24)), keccak256(abi.encode(sInv)));

        string memory cfg = vm.readFile("research/results/v2/config.json");
        int256[] memory cfgC = vm.parseJsonIntArray(cfg, ".features.centreQ24");
        uint256[] memory cfgS = vm.parseJsonUintArray(cfg, ".features.invScaleQ24");
        string memory tc = vm.readFile("research/ensemble/train_choice.json");
        (int256[10] memory tcC, uint256[10] memory tcS) = _scaler(bytes(tc));
        assertEq(cfgC.length, 10);
        assertEq(cfgS.length, 10);
        for (uint256 i; i < 10; ++i) {
            bool off = i == 5 || i == 6 || i == 7 || i == 9;
            assertEq(cfgC[i], tcC[i], "config.json centreQ24 = round(c * 2^24) of train_choice.json");
            assertEq(cfgS[i], tcS[i], "config.json invScaleQ24 = round(2^24 / s) of train_choice.json");
            assertEq(int256(c[i]), off ? int256(0) : cfgC[i], "centre");
            assertEq(uint256(sInv[i]), off ? 0 : cfgS[i], "inverse scale");
        }
        // Against v1.1's defaults only f5 and f6 changed; f1's constants are identical (w0 unchanged).
        assertEq(c[0], 28_416_960);
        assertEq(sInv[0], 36_336_118);
    }

    /* ----------------------------------------------- exact conversions ----------------------------------------------- */

    function _q24(uint256 num, uint256 den) internal pure returns (uint256) {
        return Q.udivHE(num << 24, den);
    }

    /// The `scaler` block of train_choice.json: the 10 decimal strings of "c" and of "s", converted exactly.
    function _scaler(bytes memory j) internal pure returns (int256[10] memory cQ, uint256[10] memory sQ) {
        uint256 i = _find(j, '"scaler"', 0);
        i = _find(j, '"c"', i);
        i = _find(j, "[", i) + 1;
        for (uint256 k; k < 10; ++k) {
            (bool neg, uint256 mant, uint256 dec, uint256 next) = _number(j, i);
            uint256 v = Q.udivHE(mant << 24, 10 ** dec);
            cQ[k] = neg ? -int256(v) : int256(v);
            i = next;
        }
        i = _find(j, '"s"', i);
        i = _find(j, "[", i) + 1;
        for (uint256 k; k < 10; ++k) {
            (bool neg, uint256 mant, uint256 dec, uint256 next) = _number(j, i);
            assertFalse(neg, "scale > 0");
            sQ[k] = Q.udivHE((uint256(1) << 24) * 10 ** dec, mant);
            i = next;
        }
    }

    function _find(bytes memory j, bytes memory pat, uint256 from) internal pure returns (uint256) {
        for (uint256 i = from; i + pat.length <= j.length; ++i) {
            bool ok = true;
            for (uint256 k; k < pat.length && ok; ++k) {
                ok = j[i + k] == pat[k];
            }
            if (ok) return i;
        }
        revert("pattern not found");
    }

    /// One JSON number from `i` (skipping blanks and commas) as mant * 10^-dec: digits, an optional fraction and an
    /// optional exponent (Python's repr, e.g. 6.508701730133703e-05).
    function _number(bytes memory j, uint256 i)
        internal
        pure
        returns (bool neg, uint256 mant, uint256 dec, uint256 next)
    {
        while (j[i] == " " || j[i] == "\n" || j[i] == "," || j[i] == "\r" || j[i] == "\t") {
            ++i;
        }
        if (j[i] == "-") {
            neg = true;
            ++i;
        }
        bool frac;
        for (; i < j.length; ++i) {
            bytes1 ch = j[i];
            if (ch >= "0" && ch <= "9") {
                mant = mant * 10 + uint8(ch) - 48;
                if (frac) ++dec;
            } else if (ch == ".") {
                frac = true;
            } else {
                break;
            }
        }
        if (j[i] == "e" || j[i] == "E") {
            ++i;
            bool eneg = j[i] == "-";
            if (j[i] == "-" || j[i] == "+") ++i;
            uint256 e;
            for (; j[i] >= "0" && j[i] <= "9"; ++i) {
                e = e * 10 + uint8(j[i]) - 48;
            }
            if (eneg) {
                dec += e;
            } else {
                // A positive exponent moves digits back from the fraction (or appends zeros).
                if (e >= dec) {
                    mant *= 10 ** (e - dec);
                    dec = 0;
                } else {
                    dec -= e;
                }
            }
        }
        next = i;
    }
}
