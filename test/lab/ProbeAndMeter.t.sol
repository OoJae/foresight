// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Test.sol";

import { TapeDriver } from "../../src/lab/TapeDriver.sol";
import { WithdrawProbe } from "../../src/lab/WithdrawProbe.sol";
import { ExperimentMeter } from "../../src/lab/ExperimentMeter.sol";
import { SrcLog, Frame, Tick, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { LabFixture } from "./helpers/LabFixture.sol";

/// @notice WithdrawProbe and ExperimentMeter accounting on the real lab, with exact expected values.
/// Hand tape at t0: M1 1000/900, M2 500/450, L 100/98.5; each vault holds M1 20, M2 10, L 20 (arms A, C2, B, D).
contract ProbeAndMeterTest is LabFixture {
    uint256[3] internal TSA = [uint256(1000e18), 500e18, 100e18];
    uint256[3] internal TBA = [uint256(900e18), 450e18, 98.5e18];
    uint8 internal constant A = 0;
    uint8 internal constant C2 = 1;
    uint8 internal constant B = 2;
    uint8 internal constant D = 3;

    function setUp() public {
        _deployLab(true, HAND_T0 - 1 hours);
    }

    /// @dev L at 90% for the depositor scenarios (10 tWETH of spare liquidity per triplet).
    uint256[3] internal TBA_LIQUID = [uint256(900e18), 450e18, 90e18];

    function _scheduleAndOpen(uint64[] memory times, uint128[] memory assets) internal {
        _scheduleAndOpen(times, assets, TBA);
    }

    function _scheduleAndOpen(uint64[] memory times, uint128[] memory assets, uint256[3] memory tba) internal {
        vm.startPrank(operator);
        probe.schedule(times, assets);
        probe.seal();
        vm.stopPrank();
        vm.warp(HAND_T0);
        vm.prank(operator);
        driver.openTape(_handOpen(TSA, tba, F.FLAGS_DEFAULT));
    }

    /// @dev A frame with one tiny mainnet supply on M1 (it only gives the probe and the meter a beat).
    function _beat(uint64 seq, uint64 dt) internal {
        vm.warp(HAND_T0 + dt);
        _advance(_frames(_frame(seq, HAND_T0 + dt, _one(_supplyLog(0, ID_M1, 1e9)))), _noTicks());
    }

    function _twoRequests() internal pure returns (uint64[] memory t, uint128[] memory a) {
        t = new uint64[](2);
        a = new uint128[](2);
        (t[0], a[0]) = (HAND_T0 + 30, 1e18);
        (t[1], a[1]) = (HAND_T0 + 50, 2e18);
    }

    /* ------------------------------------------------------------------------------------------ probe */

    function test_probe_holdsEveryShareOfTheFourVaults() public view {
        for (uint256 j; j < 4; ++j) {
            assertEq(vaults[j].balanceOf(address(probe)), vaults[j].totalSupply(), "the probe is the only depositor");
            assertGt(vaults[j].totalSupply(), 0);
        }
    }

    function test_probe_eachRequestHitsAllFourVaultsInOneTransaction() public {
        (uint64[] memory t, uint128[] memory a) = _twoRequests();
        _scheduleAndOpen(t, a, TBA_LIQUID);
        vm.recordLogs();
        _beat(0, 30);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 attempts;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(probe) && logs[i].topics[0] == WithdrawProbe.WithdrawAttempt.selector) {
                assertEq(uint256(logs[i].topics[1]), 0, "request 0");
                assertEq(uint256(logs[i].topics[2]), attempts, "arms in order A, C2, B, D");
                (uint64 tapeTime, uint256 assets, bool ok,) = abi.decode(logs[i].data, (uint64, uint256, bool, bytes4));
                assertEq(tapeTime, HAND_T0 + 30);
                assertEq(assets, 1e18, "exact amount");
                assertTrue(ok);
                ++attempts;
            }
        }
        assertEq(attempts, 4);
        assertEq(tWETH.balanceOf(address(probe)), 4e18, "paid by every vault");
        assertEq(probe.nextRequest(), 1);
        assertEq(probe.openRequests().length, 0);
    }

    function test_probe_retriesEveryFrameUntilServed_andMeterCountsExactly() public {
        (uint64[] memory t, uint128[] memory a) = _twoRequests();
        _drainL(C2); // before the open (L has no spare liquidity after it): C2 has nothing withdrawable
        _scheduleAndOpen(t, a, TBA_LIQUID);

        _beat(0, 30); // request 0 (1 tWETH): C2 refuses
        assertEq(probe.outcome(0, C2).firstFailAt, HAND_T0 + 30);
        assertEq(probe.outcome(0, C2).servedAt, 0);
        assertEq(probe.outcome(0, A).servedAt, HAND_T0 + 30);

        _beat(1, 50); // request 0 retried and refused; request 1 (2 tWETH): C2 refuses
        assertEq(probe.outcome(0, C2).attempts, 2);
        assertEq(meter.report(C2).stuckSeconds, 20, "(50 - 30) + (50 - 50)");
        assertEq(probe.openRequests().length, 2);

        _move(C2, 0, 2, 10e18); // liquidity comes back to C2

        vm.recordLogs();
        _beat(2, 70);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 served;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(probe) && logs[i].topics[0] == WithdrawProbe.WithdrawServed.selector) {
                _checkServed(logs[i], t, a);
                ++served;
            }
        }
        assertEq(served, 2);
        assertEq(probe.openRequests().length, 0);

        ExperimentMeter.Report memory c2 = meter.report(C2);
        assertEq(c2.requests, 2);
        assertEq(c2.served, 2);
        assertEq(c2.open, 0);
        assertEq(c2.firstTryFailures, 2);
        assertEq(c2.failedAttempts, 3);
        assertEq(c2.requestedValue, 3e18);
        assertEq(c2.failedValue, 3e18);
        assertEq(c2.stuckSeconds, 60, "(70 - 30) + (70 - 50)");
        assertEq(c2.exitTimeSum, 60);
        assertEq(c2.exitTimeMax, 40);
        assertEq(meter.stuckMinutes(C2), 1);

        ExperimentMeter.Report memory ra = meter.report(A);
        assertEq(ra.requests, 2);
        assertEq(ra.served, 2);
        assertEq(ra.firstTryFailures, 0);
        assertEq(ra.failedAttempts, 0);
        assertEq(ra.stuckSeconds, 0);
        assertEq(ra.exitTimeSum, 0, "served at the scheduled frame");
    }

    function test_probe_scheduleIsAppendOnlySortedAndSealed() public {
        uint64[] memory t = new uint64[](2);
        uint128[] memory a = new uint128[](2);
        (t[0], t[1], a[0], a[1]) = (100, 50, 1, 1);
        vm.startPrank(operator);
        vm.expectRevert(WithdrawProbe.Unsorted.selector);
        probe.schedule(t, a);
        t[1] = 150;
        probe.schedule(t, a);
        t[0] = 120; // below the last appended time
        vm.expectRevert(WithdrawProbe.Unsorted.selector);
        probe.schedule(t, a);
        probe.seal();
        assertEq(probe.scheduleHash(), keccak256(abi.encode(_u64(100, 150), _u128(1, 1))));
        vm.expectRevert(WithdrawProbe.Sealed.selector);
        probe.schedule(t, a);
        vm.expectRevert(WithdrawProbe.Sealed.selector);
        probe.setVaults(vaults);
        vm.stopPrank();
        vm.prank(stranger);
        vm.expectRevert(WithdrawProbe.Unauthorized.selector);
        probe.onFrame(1);
    }

    /* ------------------------------------------------------------------------------------------ meter */

    /// @dev Idle% and withdrawable% are exact left-Riemann integrals over tape time.
    function test_meter_timeWeightedIdleAndWithdrawable() public {
        vm.startPrank(allocator);
        vaults[D].deallocate(address(adapters[D]), abi.encode(clones[9]), 5e18); // D keeps 5 tWETH idle
        vm.stopPrank();
        _scheduleAndOpen(new uint64[](0), new uint128[](0));
        // [t0, t0+40): L free 1.5 everywhere. At t0+40 mainnet supplies 10 to L: free 11.5.
        vm.warp(HAND_T0 + 40);
        _advance(_frames(_frame(0, HAND_T0 + 40, _one(_supplyLog(0, ID_L, 10e18)))), _noTicks());
        vm.warp(HAND_T0 + 80);
        _advance(_noFrames(), _ticks(_tickNow(1)));

        ExperimentMeter.Report memory ra = meter.report(A);
        ExperimentMeter.Report memory rd = meter.report(D);
        assertEq(ra.observedSeconds, 80);
        assertEq(ra.idleBps, 0);
        assertApproxEqAbs(ra.withdrawableBps, 1300, 1, "(1.5 * 40 + 11.5 * 40) / (50 * 80)");
        assertApproxEqAbs(rd.idleBps, 1000, 1, "5 / 50");
        assertApproxEqAbs(rd.withdrawableBps, 2300, 1, "(6.5 * 40 + 16.5 * 40) / (50 * 80)");
    }

    /// @dev Yield accrues at the tape's mainnet supply return: allocation x (index growth), never at clone rates.
    function test_meter_yieldAtTapeSupplyReturn_andDragVersusA() public {
        _move(D, 0, 2, 5e18); // D: M1 15 (instead of 20), L 25
        _scheduleAndOpen(new uint64[](0), new uint128[](0));
        // Mainnet M1 accrues 1 tWETH on 1000: +0.1% for its suppliers. M2 and L accrue nothing.
        vm.warp(HAND_T0 + 40);
        _advance(_frames(_frame(0, HAND_T0 + 40, _one(_accrueLog(0, ID_M1, 1e9, 1e18)))), _noTicks());
        vm.warp(HAND_T0 + 60);
        _advance(_frames(_frame(1, HAND_T0 + 60, _one(_supplyLog(0, ID_M2, 1e9)))), _noTicks());
        assertEq(driver.supplyIndex(0), 1e27 + 1e24);

        ExperimentMeter.Report memory ra = meter.report(A);
        ExperimentMeter.Report memory rd = meter.report(D);
        assertApproxEqRel(ra.yieldAssets, 0.02e18, 1e12, "20 in M1 x 0.1%");
        assertApproxEqRel(rd.yieldAssets, 0.015e18, 1e12, "15 in M1 x 0.1%");
        assertGt(rd.dragWad, 0, "D earns less than A");
        assertEq(ra.dragWad, 0);
        // drag = (0.02 - 0.015) / (50 * 60 s) per second, annualized.
        uint256 expected = uint256(0.005e18) * 1e18 / 50e18 * 365 days / 60;
        assertApproxEqRel(uint256(rd.dragWad), expected, 1e15);
    }

    /// @dev Externality: the triplet's exogenous withdrawers' unserved amount, outstanding over time.
    function test_meter_externalityIntegratesExogenousShortfall() public {
        _scheduleAndOpen(new uint64[](0), new uint128[](0));
        _move(C2, 2, 0, 1e18); // C2 takes 1 out of L: L1 free 0.5
        vm.warp(HAND_T0 + 12);
        _advance(_frames(_frame(0, HAND_T0 + 12, _one(_withdrawLog(0, ID_L, 1.2e18)))), _noTicks()); // 0.7 unserved
        vm.warp(HAND_T0 + 42);
        _advance(_frames(_frame(1, HAND_T0 + 42, _one(_repayLog(0, ID_L, 2e18)))), _noTicks()); // served
        ExperimentMeter.Report memory c2 = meter.report(C2);
        assertEq(c2.extShortfallSec, 0.7e18 * 30, "0.7 tWETH outstanding for 30 s");
        assertEq(c2.extShortfallPeak, 0.7e18);
        assertEq(c2.extShortfallAtRequest, 0.7e18);
        ExperimentMeter.Report memory ra = meter.report(A);
        assertEq(ra.extShortfallSec, 0);
        assertEq(ra.extShortfallAtRequest, 0);
    }

    function test_meter_verdict_preRegisteredRule() public {
        (uint64[] memory t, uint128[] memory a) = _twoRequests();
        _drainL(C2);
        _drainL(D);
        _scheduleAndOpen(t, a, TBA_LIQUID);
        _beat(0, 30);
        _beat(1, 50);
        (bool bWins, uint8 rival, uint256 stuckB, uint256 stuckRival, uint256 idleB, uint256 idleRival) = meter.verdict();
        assertEq(stuckB, 0);
        assertEq(stuckRival, 20);
        assertEq(rival, C2, "tie on stuck: the arm with less idle");
        assertEq(idleB, 0);
        assertEq(idleRival, 0);
        assertTrue(bWins);

        // B now holds 2 of its 47 tWETH idle (> 0.5 pp over C2's 0%) from t0+50 to t0+130.
        vm.prank(allocator);
        vaults[B].deallocate(address(adapters[B]), abi.encode(clones[6]), 2e18);
        _beat(2, 70);
        vm.warp(HAND_T0 + 80);
        _advance(_noFrames(), _ticks(_tickNow(1)));
        _beat(3, 130);
        (bWins,,,, idleB, idleRival) = meter.verdict();
        assertGt(idleB, idleRival + 50);
        assertFalse(bWins, "more stuck-free only by holding more idle: not a win");
    }

    function test_meter_onlyDriverAndProbe() public {
        vm.startPrank(stranger);
        vm.expectRevert(ExperimentMeter.Unauthorized.selector);
        meter.checkpoint(1);
        vm.expectRevert(ExperimentMeter.Unauthorized.selector);
        meter.record(0, 1, 1, 0, 1, true);
        vm.stopPrank();
    }

    /// @dev A hook that reverts never stops the replay: the driver logs HookFailed and carries on.
    function test_driver_survivesARevertingHook() public {
        Reverter r = new Reverter();
        vm.prank(operator);
        driver.setHooks(WithdrawProbeLike(address(r)), MeterLike(address(r)));
        _scheduleAndOpen(new uint64[](0), new uint128[](0));
        vm.recordLogs();
        _beat(0, 30);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 failed;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(driver) && logs[i].topics[0] == TapeDriver.HookFailed.selector) ++failed;
        }
        assertEq(failed, 2);
        assertEq(driver.nextSeq(), 1);
    }

    function _checkServed(Vm.Log memory lg, uint64[] memory t, uint128[] memory a) internal pure {
        uint256 id = uint256(lg.topics[1]);
        (uint64 scheduledAt, uint64 servedAt, uint256 assets, uint32 n) =
            abi.decode(lg.data, (uint64, uint64, uint256, uint32));
        assertEq(uint256(lg.topics[2]), C2);
        assertEq(servedAt, HAND_T0 + 70);
        assertEq(assets, uint256(a[id]), "exact amount");
        assertEq(scheduledAt, t[id]);
        assertEq(n, id == 0 ? 3 : 2, "attempts");
    }

    /// @dev Moves vault j's whole L position to M1.
    function _drainL(uint256 j) internal {
        _move(j, 2, 0, _vaultSupply(j, 2));
    }

    function _u64(uint64 x, uint64 y) internal pure returns (uint64[] memory r) {
        r = new uint64[](2);
        (r[0], r[1]) = (x, y);
    }

    function _u128(uint128 x, uint128 y) internal pure returns (uint128[] memory r) {
        r = new uint128[](2);
        (r[0], r[1]) = (x, y);
    }
}

import { IProbeHook as WithdrawProbeLike, IMeterHook as MeterLike } from "../../src/lab/interfaces/ILabHooks.sol";

contract Reverter {
    function onFrame(uint64) external pure {
        revert("probe down");
    }

    function checkpoint(uint64) external pure {
        revert("meter down");
    }
}
