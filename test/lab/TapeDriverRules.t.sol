// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Test.sol";
import { console2 } from "forge-std/console2.sol";
import { Market, MarketParams } from "@morpho-blue/interfaces/IMorpho.sol";

import { TapeDriver } from "../../src/lab/TapeDriver.sol";
import { LabToken } from "../../src/lab/mocks/LabToken.sol";
import { SrcLog, Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { LabFixture } from "./helpers/LabFixture.sol";

/// @notice The replay physics on hand-built tapes, with exact expectations: run demand, carry-forward, interest
/// true-up, mirror drift, Aave filter, liquidation, ordering and resumability guards, pacing, burst gas, access.
/// Hand tape at t0: M1 1000/900, M2 500/450, L 100/98.5 (supply/borrow, tWETH); each vault holds M1 20, M2 10, L 20.
contract TapeDriverRulesTest is LabFixture {
    uint256[3] internal TSA = [uint256(1000e18), 500e18, 100e18];
    uint256[3] internal TBA = [uint256(900e18), 450e18, 98.5e18];

    function setUp() public {
        _deployLab(true, HAND_T0 - 1 hours);
    }

    function _openHand(uint8 flags) internal {
        vm.warp(HAND_T0);
        vm.prank(operator);
        driver.openTape(_handOpen(TSA, TBA, flags));
    }

    function _play1(uint64 seq, uint64 dt, SrcLog memory lg) internal {
        vm.warp(HAND_T0 + dt);
        _advance(_frames(_frame(seq, HAND_T0 + dt, _one(lg))), _noTicks());
    }

    /* ------------------------------------------------------------------------------------------ run demand */

    function test_runDemand_sweepsCloneExcessWhileMainnetLocked() public {
        _openHand(F.FLAGS_DEFAULT);
        _play1(0, 12, _withdrawLog(0, ID_L, 0.6e18)); // mainnet L: 99.4 / 98.5, u = 99.09%
        for (uint256 j; j < 4; ++j) {
            assertEq(_free(j * 3 + 2), 0.9e18, "every clone L serves the withdrawal: free = mainnet free");
        }
        // Arm A's allocator adds 5 tWETH to L while mainnet L is locked.
        _move(0, 0, 2, 5e18);
        assertEq(_free(2), 5.9e18);

        vm.recordLogs();
        _play1(1, 24, _borrowLog(0, ID_M2, 1e18)); // an unrelated frame
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(_free(2), 0.9e18, "exogenous lenders took the excess: clone free = mainnet free");
        for (uint256 j = 1; j < 4; ++j) {
            assertEq(_free(j * 3 + 2), 0.9e18);
        }
        assertEq(_countActions(logs, F.ACT_RUN_DEMAND), 1);
        (bool found, uint256 requested, uint256 served, uint8 market) = _findAction(logs, F.ACT_RUN_DEMAND);
        assertTrue(found);
        assertEq(market, 2);
        assertEq(requested, 5e18);
        assertEq(served, 5e18);
        assertApproxEqAbs(_vaultSupply(0, 2), 25e18, 1e15, "the vault's position is still there, but not withdrawable");
    }

    function test_runDemand_offWhenFlagCleared() public {
        _openHand(F.FLAG_TRUE_UP | F.FLAG_AAVE_FILTER);
        _play1(0, 12, _withdrawLog(0, ID_L, 0.6e18));
        _move(0, 0, 2, 5e18);
        _play1(1, 24, _borrowLog(0, ID_M2, 1e18));
        assertEq(_free(2), 5.9e18, "rule off: the excess stays");
    }

    function test_runDemand_onlyWhileMainnetAtOrAbove99() public {
        _openHand(F.FLAGS_DEFAULT);
        _play1(0, 12, _withdrawLog(0, ID_L, 0.1e18)); // mainnet L 99.9 / 98.5: u = 98.6%
        _move(0, 0, 2, 5e18);
        _play1(1, 24, _borrowLog(0, ID_M2, 1e18));
        assertEq(_free(2), 6.4e18, "below 99%: no run");
    }

    /* ------------------------------------------------------------------------------------------ carry-forward */

    function test_carryForward_withdrawalServedWhenLiquidityReturns() public {
        _openHand(F.FLAGS_DEFAULT);
        _move(1, 2, 0, 1e18); // arm C2 takes 1 tWETH out of L: L1 free 0.5
        _play1(0, 12, _withdrawLog(0, ID_L, 1.2e18)); // mainnet served 1.2; mainnet free 0.3, u 99.7%

        assertEq(driver.book(5).pendingW, 0.7e18, "triplet 1 served 0.5 and owes 0.7");
        assertEq(driver.shortfallAtRequest(1), 0.7e18);
        assertEq(driver.shortfallAtRequest(0), 0);
        assertEq(driver.pendingMask(), 1 << 5);
        (, uint256[4] memory shortfall) = driver.meterInputs();
        assertEq(shortfall[1], 0.7e18);
        assertEq(_free(5), 0);

        vm.recordLogs();
        _play1(1, 24, _repayLog(0, ID_L, 2e18)); // liquidity returns
        Vm.Log[] memory logs = vm.getRecordedLogs();
        (bool found, uint256 requested, uint256 served, uint8 market) = _findAction(logs, F.ACT_RETRY_WITHDRAW);
        assertTrue(found);
        assertEq(market, 5);
        assertEq(requested, 0.7e18);
        assertEq(served, 0.7e18);
        assertEq(driver.book(5).pendingW, 0);
        assertEq(driver.pendingMask(), 0);
        assertEq(_free(5), 1.3e18, "clone free = mainnet free 2.3 minus the 1 the vault moved out");
    }

    function test_carryForward_unservedBorrowNettedByRepay() public {
        _openHand(F.FLAGS_DEFAULT);
        _move(2, 2, 0, 1.4e18); // arm B: L2 free 0.1
        _play1(0, 12, _borrowLog(0, ID_L, 1e18));
        assertEq(driver.book(8).pendingB, 0.9e18);
        assertEq(driver.pendingMask(), 1 << (16 + 8));

        vm.recordLogs();
        _play1(1, 24, _repayLog(0, ID_L, 0.5e18));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(driver.book(8).pendingB, 0.4e18, "the repay cancels unserved borrowing first");
        // Triplet 2's repay executed nothing on-chain.
        bytes32 sig = TapeDriver.TapeAction.selector;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(driver) || logs[i].topics[0] != sig) continue;
            (uint8 m, uint256 req, uint256 srv) = abi.decode(logs[i].data, (uint8, uint256, uint256));
            if (m == 8) {
                assertEq(req, 0.5e18);
                assertEq(srv, 0);
            } else if (m % 3 == 2) {
                assertEq(srv, 0.5e18);
            }
        }

        _play1(2, 36, _supplyLog(0, ID_L, 3e18));
        assertEq(driver.book(8).pendingB, 0, "served once liquidity came back");
        assertEq(driver.pendingMask(), 0);
        Market memory mk = _cloneMarket(8);
        Market memory ref = _cloneMarket(11);
        // Same borrow total as an untouched triplet (up to the interest each accrued on its own path).
        assertApproxEqAbs(mk.totalBorrowAssets, ref.totalBorrowAssets, 1e15);
    }

    /* ------------------------------------------------------------------------------------------ true-up */

    function test_trueUp_supplyAndBorrowWhenMainnetInterestAhead() public {
        _openHand(F.FLAGS_DEFAULT);
        _play1(0, 40, _accrueLog(0, ID_M1, 1e9, 1e18)); // mainnet M1 accrues 1 tWETH of interest (10 bp)
        (uint256 tsa, uint256 tba) = driver.mirror(0);
        assertEq(tsa, 1001e18);
        assertEq(tba, 901e18);

        vm.warp(HAND_T0 + 80);
        vm.recordLogs();
        _advance(_noFrames(), _ticks(_tickNow(1)));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        for (uint256 j; j < 4; ++j) {
            Market memory mk = _cloneMarket(j * 3);
            assertEq(mk.totalSupplyAssets, 1001e18, "clone supply = mainnet supply");
            assertEq(mk.totalBorrowAssets, 901e18, "clone borrow = mainnet borrow");
        }
        assertEq(_countActions(logs, F.ACT_TRUEUP_SUPPLY), 4);
        assertEq(_countActions(logs, F.ACT_TRUEUP_BORROW), 4);
        // Labelled: seq = tick number, srcTxHash = 0.
        bytes32 sig = TapeDriver.TapeAction.selector;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(driver) && logs[i].topics[0] == sig) {
                assertEq(uint256(logs[i].topics[1]), 1);
                assertEq(logs[i].topics[2], bytes32(0));
            }
        }
    }

    function test_trueUp_repayAndWithdrawWhenCloneInterestAhead() public {
        OpenParams memory p = _handOpen(TSA, TBA, F.FLAGS_DEFAULT);
        p.trueUpWad = 1; // any gap
        vm.warp(HAND_T0);
        vm.prank(operator);
        driver.openTape(p);

        vm.warp(HAND_T0 + 80);
        vm.recordLogs();
        _advance(_noFrames(), _ticks(_tickNow(1))); // mainnet accrued nothing; the clones did
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 m; m < 12; ++m) {
            Market memory mk = _cloneMarket(m);
            assertEq(mk.totalSupplyAssets, TSA[m % 3], "supply restored");
            assertEq(mk.totalBorrowAssets, TBA[m % 3], "borrow restored");
        }
        assertEq(_countActions(logs, F.ACT_TRUEUP_REPAY), 12);
        assertEq(_countActions(logs, F.ACT_TRUEUP_WITHDRAW), 12);
    }

    function test_trueUp_belowThresholdDoesNothing() public {
        _openHand(F.FLAGS_DEFAULT);
        vm.warp(HAND_T0 + 80);
        vm.recordLogs();
        _advance(_noFrames(), _ticks(_tickNow(1)));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_countActions(logs, F.ACT_TRUEUP_REPAY) + _countActions(logs, F.ACT_TRUEUP_SUPPLY), 0);
    }

    /* ------------------------------------------------------------------------------------------ mirror */

    function test_mirror_appliesEveryMorphoRule() public {
        _openHand(F.FLAGS_DEFAULT);
        SrcLog[] memory l = new SrcLog[](6);
        l[0] = _supplyLog(0, ID_M1, 10e18);
        l[1] = _withdrawLog(1, ID_M1, 3e18);
        l[2] = _borrowLog(2, ID_M2, 4e18);
        l[3] = _repayLog(3, ID_M2, 1e18);
        l[4] = _accrueLog(4, ID_L, 1e9, 0.01e18);
        // Liquidate on M2: repaid 2, bad debt 0.3.
        bytes32[] memory tp = _topics(F.MORPHO_LIQUIDATE, ID_M2, bytes32(uint256(9)), bytes32(uint256(10)));
        l[5] = SrcLog(5, tp, abi.encode(uint256(2e18), uint256(2e24), uint256(2.1e18), uint256(0.3e18), uint256(0.3e24)));
        vm.warp(HAND_T0 + 12);
        _advance(_frames(_frame(0, HAND_T0 + 12, l)), _noTicks());

        (uint256 s0, uint256 b0) = driver.mirror(0);
        (uint256 s1, uint256 b1) = driver.mirror(1);
        (uint256 s2, uint256 b2) = driver.mirror(2);
        assertEq(s0, 1007e18);
        assertEq(b0, 900e18);
        assertEq(s1, 499.7e18);
        assertEq(b1, 450.7e18); // 450 + 4 - 1 - 2 - 0.3
        assertEq(s2, 100.01e18);
        assertEq(b2, 98.51e18);
        assertEq(driver.cumInterest(2), 0.01e18);
        // Clones follow (M2: same flows; bad debt leaves supply and borrow).
        for (uint256 j; j < 4; ++j) {
            Market memory m1 = _cloneMarket(j * 3);
            Market memory m2 = _cloneMarket(j * 3 + 1);
            assertApproxEqAbs(m1.totalSupplyAssets, 1007e18, 1e14);
            assertApproxEqAbs(m2.totalSupplyAssets, 499.7e18, 1e14);
            assertApproxEqAbs(m2.totalBorrowAssets, 450.7e18, 1e14);
        }
    }

    function test_mirrorDrift_isLoggedAndResyncedFromTruth() public {
        _openHand(F.FLAGS_DEFAULT);
        Tick memory tk = _tickNow(1);
        tk.truth[4] = (505e18 << 128) | 450e18; // truth says M2 supply is 505
        vm.warp(HAND_T0 + 80);
        vm.expectEmit(address(driver));
        emit TapeDriver.MirrorDrift(keccak256("hand-tape"), 1, 1, 500e18, 450e18, 505e18, 450e18);
        _advance(_noFrames(), _ticks(tk));
        (uint256 tsa,) = driver.mirror(1);
        assertEq(tsa, 505e18);
    }

    /* ------------------------------------------------------------------------------------------ TapeTick */

    function test_tapeTick_pinnedTopic0AndTruthLayout() public {
        assertEq(TapeDriver.TapeTick.selector, F.TAPE_TICK_TOPIC);
        assertEq(F.TAPE_TICK_TOPIC, keccak256("TapeTick(bytes32,uint64,uint64,uint256[])"));
        assertEq(F.TAPE_TICK_TOPIC, 0xa0760130e9c4d07d21bd5a4f2ffa502da29354a73755c68d0bfb746d64e59eab);

        vm.recordLogs();
        _openHand(F.FLAGS_DEFAULT);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(driver) || logs[i].topics[0] != F.TAPE_TICK_TOPIC) continue;
            seen = true;
            assertEq(logs[i].topics[1], keccak256("hand-tape"));
            assertEq(uint256(logs[i].topics[2]), 0, "tick 0 at the open");
            (uint64 tapeTime, uint256[] memory truth) = abi.decode(logs[i].data, (uint64, uint256[]));
            assertEq(tapeTime, HAND_T0);
            assertEq(truth.length, 8);
            assertEq(truth[0], HAND_B0);
            assertEq(bytes32(truth[1]), ID_M1);
            assertEq(truth[2] >> 128, 1000e18);
            assertEq(uint128(truth[2]), 900e18);
            assertEq(bytes32(truth[5]), ID_L);
        }
        assertTrue(seen);
    }

    /* ------------------------------------------------------------------------------------------ Aave filter */

    function test_aaveFilter_quarterPointOrFiveMinutes() public {
        _openHand(F.FLAGS_DEFAULT);
        // u = lr / (vbr * 0.85): with vbr = 1e27, lr = u * 0.85e27.
        uint256[6] memory u = [uint256(0.9e18), 0.901e18, 0.9026e18, 0.9027e18, 0.9028e18, 0.9029e18];
        uint64[6] memory when = [uint64(10), 30, 60, 70, 300, 370];
        bool[6] memory keep = [true, false, true, false, false, true];
        uint64 tick = 1;
        for (uint256 i; i < 6; ++i) {
            while (HAND_T0 + 80 * tick < HAND_T0 + when[i]) {
                vm.warp(HAND_T0 + 80 * tick);
                _advance(_noFrames(), _ticks(_tickNow(tick)));
                ++tick;
            }
            vm.warp(HAND_T0 + when[i]);
            uint256 before = driver.aaveReemitted();
            _advance(_frames(_frame(uint64(i), HAND_T0 + when[i], _one(_rduLog(0, u[i] * 0.85e9, 1e27)))), _noTicks());
            assertEq(driver.aaveReemitted() - before, keep[i] ? 1 : 0, "re-emission decision");
        }
        assertEq(driver.aaveSeen(), 6);
    }

    /* ------------------------------------------------------------------------------------------ burst */

    /// @dev Worst case: 50 Morpho actions (no accruals) in one mainnet transaction, x 4 triplets.
    function test_burstFrame_50MorphoActions_gasUnderTxCap() public {
        _openHand(F.FLAGS_DEFAULT);
        SrcLog[] memory l = new SrcLog[](50);
        bytes32[3] memory ids = _handIds();
        for (uint32 i; i < 50; ++i) {
            bytes32 id = ids[i % 3];
            uint256 k = i % 4;
            l[i] = k == 0
                ? _supplyLog(i, id, 1e18 + i)
                : k == 1 ? _withdrawLog(i, id, 0.1e18 + i) : k == 2 ? _repayLog(i, id, 0.5e18 + i) : _borrowLog(i, id, 0.2e18);
        }
        vm.warp(HAND_T0 + 12);
        vm.recordLogs();
        vm.prank(operator);
        driver.advance(_frames(_frame(0, HAND_T0 + 12, l)), _noTicks());
        uint256 gasUsed = vm.lastCallGas().gasTotalUsed;
        Vm.Log[] memory logs = vm.getRecordedLogs();
        console2.log("50-action burst frame gas", gasUsed);
        assertLt(gasUsed, 16_777_216, "fits the EIP-7825 per-transaction gas cap");
        uint256 acts = _countActions(logs, F.ACT_SUPPLY) + _countActions(logs, F.ACT_WITHDRAW)
            + _countActions(logs, F.ACT_BORROW) + _countActions(logs, F.ACT_REPAY);
        assertEq(acts, 200);
        assertEq(driver.logCount(), 50);
    }

    /* ------------------------------------------------------------------------------------------ order, resume */

    function test_frames_mustArriveInSequence() public {
        _openHand(F.FLAGS_DEFAULT);
        Frame memory f0 = _frame(0, HAND_T0 + 12, _one(_supplyLog(0, ID_M1, 1e18)));
        Frame memory f1 = _frame(1, HAND_T0 + 20, _one(_supplyLog(0, ID_M1, 1e18)));
        vm.warp(HAND_T0 + 20);
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(TapeDriver.BadSeq.selector, 0, 1));
        driver.advance(_frames(f1), _noTicks());

        _advance(_frames(f0), _noTicks());
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(TapeDriver.BadSeq.selector, 1, 0));
        driver.advance(_frames(f0), _noTicks()); // a resend of an applied frame is refused
        _advance(_frames(f1), _noTicks());
        assertEq(driver.nextSeq(), 2);
    }

    function test_frames_cannotSkipATick() public {
        _openHand(F.FLAGS_DEFAULT);
        Frame memory late = _frame(0, HAND_T0 + 81, _one(_supplyLog(0, ID_M1, 1e18)));
        vm.warp(HAND_T0 + 81);
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(TapeDriver.OutOfOrder.selector, HAND_T0 + 81, HAND_B0 + 81));
        driver.advance(_frames(late), _noTicks());
        // With tick 1 in the same call, the merge puts the tick first.
        _advance(_frames(late), _ticks(_tickNow(1)));
        assertEq(driver.nextTickNo(), 2);
        assertEq(driver.nextSeq(), 1);
    }

    function test_ticks_mustArriveInSequence() public {
        _openHand(F.FLAGS_DEFAULT);
        vm.warp(HAND_T0 + 160);
        Tick[] memory two = _ticks(_tickNow(2)); // built before the prank: it reads the driver
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(TapeDriver.BadTick.selector, 1, 2));
        driver.advance(_noFrames(), two);
        Tick memory bad = _tickNow(1);
        bad.tapeTime += 1;
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(TapeDriver.BadTickTime.selector, HAND_T0 + 80, HAND_T0 + 81));
        driver.advance(_noFrames(), _ticks(bad));
        Tick memory wrongIds = _tickNow(1);
        wrongIds.truth[1] = 123;
        vm.prank(operator);
        vm.expectRevert(TapeDriver.BadTruth.selector);
        driver.advance(_noFrames(), _ticks(wrongIds));
    }

    /// @dev A batch that fails anywhere changes nothing; the driver re-reads nextSeq/nextTickNo and continues.
    function test_resume_failedBatchIsAtomic_thenContinues() public {
        _openHand(F.FLAGS_DEFAULT);
        Frame[] memory two = new Frame[](2);
        two[0] = _frame(0, HAND_T0 + 12, _one(_supplyLog(0, ID_M1, 1e18)));
        two[1] = _frame(1, HAND_T0 + 70, _one(_withdrawLog(0, ID_M2, 1e18)));
        Tick memory bad = _tickNow(1);
        bad.truth[1] = 7;
        vm.warp(HAND_T0 + 80);
        vm.prank(operator);
        vm.expectRevert(TapeDriver.BadTruth.selector);
        driver.advance(two, _ticks(bad));
        assertEq(driver.nextSeq(), 0, "nothing applied");
        assertEq(driver.runningHash(), bytes32(0));

        // Resume in two sessions.
        Frame[] memory first = new Frame[](1);
        first[0] = two[0];
        _advance(first, _noTicks());
        assertEq(driver.nextSeq(), 1);
        Frame[] memory rest = new Frame[](1);
        rest[0] = two[1];
        Tick[] memory ts = new Tick[](1);
        _advance(rest, _noTicks());
        ts[0] = _tickNow(1);
        _advance(_noFrames(), ts);
        assertEq(driver.nextSeq(), 2);
        assertEq(driver.nextTickNo(), 2);
        bytes32 h = keccak256(
            abi.encode(bytes32(0), uint256(1), two[0].srcTxHash, uint256(0), two[0].logs[0].topics, two[0].logs[0].data)
        );
        h = keccak256(abi.encode(h, uint256(1), two[1].srcTxHash, uint256(0), two[1].logs[0].topics, two[1].logs[0].data));
        assertEq(driver.runningHash(), h);
    }

    /* ------------------------------------------------------------------------------------------ pacing */

    function test_pacing_rejectsEarlyFrames_shiftClockDelaysTheRest() public {
        OpenParams memory p = _handOpen(TSA, TBA, F.FLAGS_DEFAULT);
        p.paceSpeed = 1;
        uint256 wallOpen = 1_900_000_000;
        vm.warp(wallOpen);
        vm.prank(operator);
        driver.openTape(p);

        Frame memory f0 = _frame(0, HAND_T0 + 24, _one(_supplyLog(0, ID_M1, 1e18)));
        vm.warp(wallOpen + 23);
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(TapeDriver.Early.selector, wallOpen + 24));
        driver.advance(_frames(f0), _noTicks());
        vm.warp(wallOpen + 24);
        _advance(_frames(f0), _noTicks());

        vm.prank(operator);
        driver.shiftClock(100);
        Frame memory f1 = _frame(1, HAND_T0 + 30, _one(_supplyLog(0, ID_M1, 1e18)));
        vm.warp(wallOpen + 31);
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(TapeDriver.Early.selector, wallOpen + 130));
        driver.advance(_frames(f1), _noTicks());
        vm.warp(wallOpen + 130);
        _advance(_frames(f1), _noTicks());
    }

    /* ------------------------------------------------------------------------------------------ access, lifecycle */

    function test_ownerOnly() public {
        OpenParams memory p = _handOpen(TSA, TBA, F.FLAGS_DEFAULT);
        vm.startPrank(stranger);
        vm.expectRevert(TapeDriver.Unauthorized.selector);
        driver.openTape(p);
        vm.expectRevert(TapeDriver.Unauthorized.selector);
        driver.advance(_noFrames(), _noTicks());
        vm.expectRevert(TapeDriver.Unauthorized.selector);
        driver.closeTape();
        vm.expectRevert(TapeDriver.Unauthorized.selector);
        driver.shiftClock(1);
        vm.expectRevert(TapeDriver.Unauthorized.selector);
        driver.setHooks(probe, meter);
        MarketParams[3] memory t0 = [clones[0], clones[1], clones[2]];
        vm.expectRevert(TapeDriver.Unauthorized.selector);
        driver.setTriplet(0, t0);
        vm.stopPrank();
    }

    function test_lifecycle_openOnce_configFrozenWhileOpen() public {
        _openHand(F.FLAGS_DEFAULT);
        OpenParams memory p = _handOpen(TSA, TBA, F.FLAGS_DEFAULT);
        vm.startPrank(operator);
        vm.expectRevert(TapeDriver.TapeIsOpen.selector);
        driver.openTape(p);
        vm.expectRevert(TapeDriver.TapeIsOpen.selector);
        driver.setHooks(probe, meter);
        MarketParams[3] memory t0 = [clones[0], clones[1], clones[2]];
        vm.expectRevert(TapeDriver.TapeIsOpen.selector);
        driver.setTriplet(0, t0);
        driver.closeTape();
        vm.expectRevert(TapeDriver.TapeNotOpen.selector);
        driver.advance(_noFrames(), _noTicks());
        // A second tape re-seeds the clones to its own snapshot (carve-out adjusts what is there).
        uint256[3] memory tsa2 = [uint256(800e18), 400e18, 60e18];
        uint256[3] memory tba2 = [uint256(700e18), 300e18, 50e18];
        OpenParams memory p2 = _handOpen(tsa2, tba2, F.FLAGS_DEFAULT);
        p2.tapeId = keccak256("second");
        driver.openTape(p2);
        vm.stopPrank();
        for (uint256 m; m < 12; ++m) {
            Market memory mk = _cloneMarket(m);
            assertEq(mk.totalSupplyAssets, tsa2[m % 3]);
            assertEq(mk.totalBorrowAssets, tba2[m % 3]);
        }
    }

    function test_openTape_requiresEveryTriplet() public {
        TapeDriver fresh = new TapeDriver(morpho, tWETH, irm, operator);
        OpenParams memory p = _handOpen(TSA, TBA, F.FLAGS_DEFAULT);
        vm.prank(operator);
        vm.expectRevert(TapeDriver.InvalidConfig.selector);
        fresh.openTape(p);
    }

    function test_setTriplet_rejectsForeignMarkets() public {
        MarketParams[3] memory t0 = [clones[0], clones[1], clones[2]];
        t0[1].irm = address(0xdead);
        vm.prank(operator);
        vm.expectRevert(TapeDriver.InvalidMarket.selector);
        driver.setTriplet(0, t0);
    }

    /* ------------------------------------------------------------------------------------------ permutation */

    function test_tripletOrder_matchesTypeScriptVectors() public pure {
        _assertOrder(keccak256("a"), [uint8(1), 3, 2, 0]);
        _assertOrder(keccak256("b"), [uint8(0), 1, 2, 3]);
        _assertOrder(keccak256("c"), [uint8(1), 3, 0, 2]);
        _assertOrder(keccak256("d"), [uint8(0), 2, 3, 1]);
        _assertOrder(keccak256("e"), [uint8(1), 2, 3, 0]);
        _assertOrder(F.frameSeed(keccak256("hand-tape"), 7, keccak256("x")), [uint8(1), 0, 3, 2]);
        _assertOrder(bytes32(uint256(0)), [uint8(0), 1, 2, 3]);
        _assertOrder(bytes32(uint256(23)), [uint8(3), 2, 1, 0]);
    }

    /// @dev Every one of the 24 orders is reachable, and the per-frame seed spreads them evenly (2,400 frames).
    function test_tripletOrder_coversAllPermutationsEvenly() public pure {
        uint256[24] memory hits;
        for (uint256 i; i < 2400; ++i) {
            uint256 packed = F.tripletOrder(F.frameSeed(keccak256("t"), uint64(i), keccak256(abi.encode(i))));
            uint256 seen;
            for (uint256 k; k < 4; ++k) {
                seen |= 1 << ((packed >> (8 * k)) & 0xff);
            }
            assertEq(seen, 0xf, "a permutation");
            hits[_permIndex(packed)]++;
        }
        for (uint256 p; p < 24; ++p) {
            assertGt(hits[p], 60);
            assertLt(hits[p], 140);
        }
    }

    function testFuzz_tripletOrder_isAPermutation(bytes32 seed) public pure {
        uint256 packed = F.tripletOrder(seed);
        uint256 seen;
        for (uint256 k; k < 4; ++k) {
            seen |= 1 << ((packed >> (8 * k)) & 0xff);
        }
        assertEq(seen, 0xf);
        assertEq(packed >> 32, 0);
    }

    /* ------------------------------------------------------------------------------------------ lock-down */

    function test_labTokens_onlyLabAddressesCanHoldThem() public {
        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(LabToken.NotAllowed.selector, stranger));
        tWETH.mint(stranger, 1e18);
        vm.prank(stranger);
        vm.expectRevert(LabToken.Unauthorized.selector);
        tWETH.mint(address(driver), 1e18);
        // A flash loan sends tokens to the caller: a stranger cannot receive them.
        _openHand(F.FLAGS_DEFAULT);
        vm.prank(stranger);
        vm.expectRevert();
        morpho.flashLoan(address(tWETH), 1e18, "");
        // Nobody outside the lab has tokens to supply to a clone market.
        vm.prank(stranger);
        vm.expectRevert();
        morpho.supply(clones[0], 1e18, 0, stranger, "");
    }

    /* ------------------------------------------------------------------------------------------ helpers */

    function _findAction(Vm.Log[] memory logs, uint8 kind)
        internal
        view
        returns (bool found, uint256 requested, uint256 served, uint8 market)
    {
        bytes32 sig = TapeDriver.TapeAction.selector;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(driver) || logs[i].topics[0] != sig) continue;
            if (uint256(logs[i].topics[3]) != kind) continue;
            (market, requested, served) = abi.decode(logs[i].data, (uint8, uint256, uint256));
            return (true, requested, served, market);
        }
    }

    function _assertOrder(bytes32 seed, uint8[4] memory want) internal pure {
        uint256 packed = F.tripletOrder(seed);
        for (uint256 k; k < 4; ++k) {
            assertEq(uint8(packed >> (8 * k)), want[k]);
        }
    }

    function _permIndex(uint256 packed) internal pure returns (uint256 idx) {
        // Lehmer index of the permutation.
        uint256[4] memory p;
        for (uint256 k; k < 4; ++k) {
            p[k] = (packed >> (8 * k)) & 0xff;
        }
        uint256[4] memory fact = [uint256(6), 2, 1, 1];
        for (uint256 k; k < 4; ++k) {
            uint256 smaller;
            for (uint256 x = k + 1; x < 4; ++x) {
                if (p[x] < p[k]) ++smaller;
            }
            idx += smaller * fact[k];
        }
    }
}
