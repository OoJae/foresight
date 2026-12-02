// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { console2 } from "forge-std/console2.sol";

import { SrcLog, Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { LabFixture } from "./helpers/LabFixture.sol";

/// @notice Gas of the lab's transactions on the real lab (4 vaults, probe and meter hooked), with ceilings. A frame
/// costs about 4 triplets x one Morpho call per action, plus the meter's checkpoint (12 position reads).
contract LabGasTest is LabFixture {
    uint256[3] internal TSA = [uint256(1000e18), 500e18, 100e18];
    uint256[3] internal TBA = [uint256(900e18), 450e18, 90e18];

    function setUp() public {
        _deployLab(true, HAND_T0 - 1 hours);
    }

    function _open() internal returns (uint256 gasUsed) {
        vm.warp(HAND_T0);
        OpenParams memory p = _handOpen(TSA, TBA, F.FLAGS_DEFAULT);
        vm.prank(operator);
        driver.openTape(p);
        gasUsed = vm.lastCallGas().gasTotalUsed;
    }

    function _measure(Frame[] memory fs, Tick[] memory ts) internal returns (uint256) {
        vm.prank(operator);
        driver.advance(fs, ts);
        return vm.lastCallGas().gasTotalUsed;
    }

    function test_gas_openTape_seeds12Markets() public {
        uint256 g = _open();
        console2.log("openTape (seed 12 clone markets)", g);
        assertLt(g, 6_000_000);
    }

    function test_gas_frame_accruePlusWithdraw() public {
        _open();
        SrcLog[] memory l = new SrcLog[](2);
        l[0] = _accrueLog(0, ID_M1, 1e9, 0.001e18);
        l[1] = _withdrawLog(1, ID_M1, 5e18);
        vm.warp(HAND_T0 + 12);
        uint256 g = _measure(_frames(_frame(0, HAND_T0 + 12, l)), _noTicks());
        console2.log("frame: AccrueInterest + Withdraw (4 triplets, hooks)", g);
        assertLt(g, 1_300_000);
    }

    function test_gas_frame_aaveOnly() public {
        _open();
        vm.warp(HAND_T0 + 12);
        uint256 kept = _measure(_frames(_frame(0, HAND_T0 + 12, _one(_rduLog(0, 0.85e27 * 9 / 10, 1e27)))), _noTicks());
        vm.warp(HAND_T0 + 24);
        uint256 dropped = _measure(_frames(_frame(1, HAND_T0 + 24, _one(_rduLog(0, 0.85e27 * 9 / 10, 1e27)))), _noTicks());
        console2.log("frame: one Aave update, re-emitted / filtered", kept, dropped);
        assertLt(kept, 850_000);
        assertLt(dropped, 650_000);
    }

    function test_gas_tick_trueUpChecksAndTracking() public {
        _open();
        vm.warp(HAND_T0 + 80);
        uint256 g = _measure(_noFrames(), _ticks(_tickNow(1)));
        console2.log("tick: TapeTick + 12 true-up checks + tracking + meter", g);
        assertLt(g, 1_500_000);
    }

    function test_gas_probeRequest_hitsFourVaults() public {
        uint64[] memory t = new uint64[](1);
        uint128[] memory a = new uint128[](1);
        (t[0], a[0]) = (HAND_T0 + 12, 1e18);
        vm.startPrank(operator);
        probe.schedule(t, a);
        probe.seal();
        vm.stopPrank();
        _open();
        vm.warp(HAND_T0 + 12);
        uint256 g = _measure(_frames(_frame(0, HAND_T0 + 12, _one(_supplyLog(0, ID_M1, 1e9)))), _noTicks());
        console2.log("frame with a probe request (4 vault withdrawals)", g);
        assertLt(g, 2_500_000);
        assertEq(meter.report(0).served, 1);
    }
}
