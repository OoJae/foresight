// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { console2 } from "forge-std/console2.sol";

import { ExperimentMeter } from "../../src/lab/ExperimentMeter.sol";
import { TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { LabFixture } from "./helpers/LabFixture.sol";

/// @notice The synthetic fixture tape with the depositor replaying its redemption schedule into four vaults that hold
/// fixed, different allocations (no reallocation runs: this exercises the lab, not the strategies):
///   arm 0 "A":  M1 20, M2 10, L 20 (the default split)
///   arm 1 "C2": M1  5, M2  5, L 40 (most of it in the liquidity market)
///   arm 2 "B":  M1 15, M2  5, L 20, idle 10
///   arm 3 "D":  M1 40, M2 10, L  0 (nothing withdrawable)
/// It checks the probe and the meter against each other over a full run, through the L and M1 locks.
contract FixtureExperimentTest is LabFixture {
    uint256 internal constant FIXTURE_T0 = 1_776_538_800;

    function setUp() public {
        _deployLab(true, FIXTURE_T0 - 1 hours);
        // Static allocations, set before the open (the carve-out keeps clone totals = mainnet).
        _move(1, 0, 2, 15e18);
        _move(1, 1, 2, 5e18);
        vm.startPrank(allocator);
        vaults[2].deallocate(address(adapters[2]), abi.encode(clones[6]), 5e18);
        vaults[2].deallocate(address(adapters[2]), abi.encode(clones[7]), 5e18);
        vm.stopPrank();
        _move(3, 2, 0, _vaultSupply(3, 2));
    }

    function test_fullTape_probeAndMeterAgree() public {
        Tape memory t = _loadTape();
        _schedule(t);
        _open(t, F.FLAGS_DEFAULT);
        _play(t, Cursor(0, 0), type(uint256).max);

        uint256 n = t.probeTimes.length;
        uint256 total;
        for (uint256 i; i < n; ++i) {
            total += t.probeAssets[i];
        }
        assertEq(probe.nextRequest(), n, "every request came due");
        assertEq(driver.runningHash(), t.open.tapeHash);

        ExperimentMeter.Report[4] memory r;
        for (uint8 a; a < 4; ++a) {
            r[a] = meter.report(a);
            assertEq(r[a].requests, n, "each request hit every vault");
            assertEq(r[a].requestedValue, total, "exact amounts");
            assertEq(r[a].served + r[a].open, n);
            assertLe(r[a].firstTryFailures, r[a].failedAttempts);
            assertEq(r[a].observedSeconds, t.ticks[t.ticks.length - 1].tapeTime - t.open.fromTime);
            _log(a, r[a]);
        }
        // B keeps 10 idle: more than the whole schedule, so it never fails.
        assertEq(r[2].firstTryFailures, 0);
        assertEq(r[2].stuckSeconds, 0);
        assertGt(r[2].idleBps, 0);
        // D has nothing withdrawable: every request fails and stays stuck.
        assertEq(r[3].firstTryFailures, n);
        assertEq(r[3].served, 0);
        assertGt(r[3].stuckSeconds, r[0].stuckSeconds);
        assertEq(r[3].withdrawableBps, 0);
        // Withdrawable: C2 (40 in L) >= A (20 in L) >= D (none). Yet A and C2 are stuck alike: while L is locked,
        // its free liquidity, not the vault's position in it, bounds every exit.
        assertGe(r[1].withdrawableBps, r[0].withdrawableBps);
        assertEq(r[1].stuckSeconds, r[0].stuckSeconds);
        // Yield is credited at the tape's mainnet supply returns; B's idle earns nothing, so B trails A.
        assertGt(r[0].yieldAssets, 0);
        assertGt(r[2].dragWad, 0, "idle costs yield");

        (bool bWins, uint8 rival, uint256 stuckB, uint256 stuckRival, uint256 idleB, uint256 idleRival) = meter.verdict();
        console2.log("verdict: B wins", bWins);
        console2.log("  rival arm, stuck B, stuck rival:", rival, stuckB, stuckRival);
        console2.log("  idle bps B, rival:", idleB, idleRival);
    }

    function _log(uint8 a, ExperimentMeter.Report memory r) internal pure {
        console2.log("arm", a);
        console2.log("  requests / served / first-try failures", r.requests, r.served, r.firstTryFailures);
        console2.log("  stuck minutes / exit-time max (s)", r.stuckSeconds / 60, r.exitTimeMax);
        console2.log("  idle bps / withdrawable bps", r.idleBps, r.withdrawableBps);
        console2.log("  yield (wei) / drag vs A (1e-18 per yr)", r.yieldAssets, uint256(r.dragWad > 0 ? r.dragWad : int256(0)));
        console2.log("  externality: shortfall wei*s / peak", r.extShortfallSec, r.extShortfallPeak);
    }
}
