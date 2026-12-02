// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Test.sol";
import { console2 } from "forge-std/console2.sol";
import { Market } from "@morpho-blue/interfaces/IMorpho.sol";

import { TapeDriver } from "../../src/lab/TapeDriver.sol";
import { Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { LabFixture } from "./helpers/LabFixture.sol";

/// @notice The real KelpDAO tape (Ethereum blocks 24,906,625-24,913,825, 2026-04-18/19, 24 h; research/build_tapes.py)
/// replayed through the TapeDriver at "1x" on real Morpho and Vault V2, in null-vault mode. Skipped when the chunks
/// are absent (regenerate: npx tsx tape/encode_frames.ts tape/raw/kelpdao --out tape/fixtures/kelpdao --chunks 250).
contract KelpdaoReplayTest is LabFixture {
    string internal constant DIR = "tape/fixtures/kelpdao/chunks/";
    uint256 internal constant FROM_TIME = 1_776_513_742;
    /// @dev First block at u >= 99% on mainnet (spec section 2, measured from RPC).
    uint256 internal constant L_LOCK = 1_776_542_387; // 19:59:47 UTC
    uint256 internal constant M1_LOCK = 1_776_542_555; // 20:02:35 UTC
    uint256 internal constant M2_LOCK = 1_776_543_119; // 20:11:59 UTC

    uint256[3] internal mainLock;
    uint256[12] internal cloneLock;
    uint256 internal drifts;
    uint256 internal breaches;
    uint256 internal trueUps;
    uint256 internal sweeps;

    function setUp() public {
        if (!vm.exists(string.concat(DIR, "index.json"))) {
            vm.skip(true);
            return;
        }
        _deployLab(true, FROM_TIME - 1 hours);
    }

    /// @dev The whole day with rebalancing off: every clone market stays within 1 bp of mainnet utilization at every
    /// tick, the mirror equals archive truth at all 1,083 ticks, the driver sees every log of the tape, and the
    /// clones lock (u >= 99%) at the same frame as mainnet: L 19:59:47, M1 20:02:35, M2 20:11:59.
    function test_kelpdao_nullVault_tracksMainnetAndLocksOnTime() public {
        OpenParams memory op = abi.decode(vm.parseBytes(vm.trim(vm.readFile(string.concat(DIR, "open.hex")))), (OpenParams));
        op.flags = F.FLAGS_DEFAULT | F.FLAG_NULL_VAULT;
        vm.warp(op.fromTime);
        vm.prank(operator);
        driver.openTape(op);
        uint256 n = vm.parseJsonUint(vm.readFile(string.concat(DIR, "index.json")), ".chunks");
        vm.recordLogs();
        for (uint256 i; i < n; ++i) {
            this.playChunk(i); // an external call per chunk: its memory is released on return
        }

        assertEq(mainLock[2], L_LOCK, "L locks at 19:59:47");
        assertEq(mainLock[0], M1_LOCK, "M1 locks at 20:02:35");
        assertEq(mainLock[1], M2_LOCK, "M2 locks at 20:11:59");
        for (uint256 m; m < 12; ++m) {
            assertEq(cloneLock[m], mainLock[m % 3], "each clone locks with mainnet");
        }
        uint256 worst;
        for (uint256 j; j < 4; ++j) {
            uint256 e = driver.maxTrackingErrWad(j);
            assertLe(e, 1e14, "within 1 bp at every tick");
            if (e > worst) worst = e;
        }
        assertEq(driver.nextSeq(), 3813);
        assertEq(driver.nextTickNo(), 1084);
        assertEq(driver.logCount(), 5153);
        assertEq(driver.runningHash(), op.tapeHash, "every log of the tape");
        assertEq(drifts, 0, "mirror = archive truth at 1,083 ticks");
        assertEq(breaches, 0);
        console2.log("KelpDAO null-vault: worst |u_clone - u_mainnet| (1e-18)", worst);
        console2.log("  true-ups", trueUps);
        console2.log("  Aave updates re-emitted / seen", driver.aaveReemitted(), driver.aaveSeen());
        console2.log("  run-demand sweeps", sweeps);
    }

    function playChunk(uint256 i) external {
        string memory path = string.concat(DIR, _pad4(i), ".hex");
        Tape memory t;
        (t.frames, t.ticks) = abi.decode(vm.parseBytes(vm.trim(vm.readFile(path))), (Frame[], Tick[]));
        Cursor memory c = Cursor(0, 0);
        while (c.i < t.frames.length || c.k < t.ticks.length) {
            uint256 time = _nextTime(t, c);
            (Frame[] memory fs, Tick[] memory ts) = _group(t, c, time);
            if (block.timestamp < time) vm.warp(time);
            vm.prank(operator);
            driver.advance(fs, ts);
            _locks(time);
        }
        Vm.Log[] memory logs = vm.getRecordedLogs();
        drifts += _count(logs, TapeDriver.MirrorDrift.selector);
        breaches += _count(logs, TapeDriver.TrackingBreach.selector);
        trueUps += _countActions(logs, F.ACT_TRUEUP_SUPPLY) + _countActions(logs, F.ACT_TRUEUP_REPAY);
        sweeps += _countActions(logs, F.ACT_RUN_DEMAND);
    }

    function _locks(uint256 time) internal {
        for (uint256 r; r < 3; ++r) {
            if (mainLock[r] != 0) continue;
            (uint256 tsa, uint256 tba) = driver.mirror(r);
            if (tba * 100 >= tsa * 99) mainLock[r] = time;
        }
        for (uint256 m; m < 12; ++m) {
            if (cloneLock[m] != 0) continue;
            Market memory mk = _cloneMarket(m);
            if (uint256(mk.totalBorrowAssets) * 100 >= uint256(mk.totalSupplyAssets) * 99) cloneLock[m] = time;
        }
    }

    function _pad4(uint256 i) internal pure returns (string memory) {
        bytes memory b = bytes(vm.toString(i));
        while (b.length < 4) {
            b = bytes.concat("0", b);
        }
        return string(b);
    }

    function _count(Vm.Log[] memory logs, bytes32 sig) internal view returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(driver) && logs[i].topics.length > 0 && logs[i].topics[0] == sig) ++n;
        }
    }
}
