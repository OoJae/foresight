// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Test.sol";
import { console2 } from "forge-std/console2.sol";
import { Market } from "@morpho-blue/interfaces/IMorpho.sol";

import { TapeDriver } from "../../src/lab/TapeDriver.sol";
import { SrcLog, Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { LabFixture } from "./helpers/LabFixture.sol";

/// @notice The whole synthetic fixture tape (tape/fixtures/synthetic, 921 frames, 1,427 logs, 90 ticks, a 50-log
/// burst, a liquidation, L and M1 locked >= 99%) replayed at "1x" through the TapeDriver on real Morpho and Vault V2.
contract TapeReplayTest is LabFixture {
    uint256 internal constant FIXTURE_T0 = 1_776_538_800;
    uint256 internal constant END = type(uint256).max;

    function setUp() public {
        _deployLab(true, FIXTURE_T0 - 1 hours);
    }

    /* ------------------------------------------------------------------------------------------ carve-out */

    function test_carveOut_cloneTotalsEqualMainnetAtT0() public {
        Tape memory t = _loadTape();
        uint256[12] memory vaultBefore;
        for (uint256 m; m < 12; ++m) {
            vaultBefore[m] = _vaultSupply(m / 3, m % 3);
        }
        assertEq(vaultBefore[2], 20e18, "vault holds 20 tWETH in L before the open");

        _open(t, F.FLAGS_DEFAULT);

        for (uint256 m; m < 12; ++m) {
            uint256 packed = t.open.truth0.truth[2 + 2 * (m % 3)];
            Market memory mk = _cloneMarket(m);
            assertEq(mk.totalSupplyAssets, packed >> 128, "clone supply = mainnet supply at t0");
            assertEq(mk.totalBorrowAssets, uint128(packed), "clone borrow = mainnet borrow at t0");
            assertEq(_vaultSupply(m / 3, m % 3), vaultBefore[m], "the vault's allocation is untouched");
            (uint256 tsa, uint256 tba) = driver.mirror(m % 3);
            assertEq(tsa, packed >> 128);
            assertEq(tba, uint128(packed));
        }
        assertEq(driver.nextTickNo(), 1);
        assertEq(driver.nextSeq(), 0);
    }

    /* ------------------------------------------------------------------------------------------ re-emission */

    /// @dev With the Aave filter off every log of every frame is re-emitted, in order, byte-identical.
    function test_reemission_isByteIdentical() public {
        Tape memory t = _loadTape();
        _open(t, F.FLAG_RUN_DEMAND | F.FLAG_TRUE_UP);
        vm.recordLogs();
        _play(t, Cursor(0, 0), END);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        uint256 n;
        uint256 f;
        uint256 l;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(driver) || _isOwnEvent(logs[i])) continue;
            while (l == t.frames[f].logs.length) {
                ++f;
                l = 0;
            }
            SrcLog memory src = t.frames[f].logs[l++];
            assertEq(logs[i].topics.length, src.topics.length, "topic count");
            for (uint256 k; k < src.topics.length; ++k) {
                assertEq(logs[i].topics[k], src.topics[k], "topic");
            }
            assertEq(keccak256(logs[i].data), keccak256(src.data), "data");
            ++n;
        }
        assertEq(n, 1427, "every log of the tape re-emitted");
        assertEq(f, t.frames.length - 1, "through the last frame");
        assertEq(driver.aaveSeen(), 325);
        assertEq(driver.aaveReemitted(), 325);
    }

    /// @dev With the filter on, every Morpho log is still re-emitted and an Aave update only on a >= 0.25 pp move of u
    /// or after 5 minutes; the decisions are recomputed here from the frames.
    function test_aaveFilter_reemitsOnQuarterPointOrFiveMinutes() public {
        Tape memory t = _loadTape();
        _open(t, F.FLAGS_DEFAULT);
        vm.recordLogs();
        _play(t, Cursor(0, 0), END);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        // Expected re-emission sequence.
        uint256 lastU;
        uint256 lastEmit;
        bool any;
        uint256 expected;
        uint256 aaveKept;
        uint256 j; // index into recorded logs
        for (uint256 f; f < t.frames.length; ++f) {
            for (uint256 x; x < t.frames[f].logs.length; ++x) {
                SrcLog memory src = t.frames[f].logs[x];
                bool keep = true;
                if (src.topics[0] == F.AAVE_RESERVE_DATA_UPDATED) {
                    (uint256 lr,, uint256 vbr) = abi.decode(src.data, (uint256, uint256, uint256));
                    uint256 u = vbr == 0 ? 0 : lr * 1e18 * 10_000 / (vbr * 8500);
                    uint256 d = u > lastU ? u - lastU : lastU - u;
                    keep = !any || d >= 0.0025e18 || t.frames[f].tapeTime >= lastEmit + 300;
                    if (keep) {
                        (lastU, lastEmit, any) = (u, t.frames[f].tapeTime, true);
                        ++aaveKept;
                    }
                }
                if (!keep) continue;
                ++expected;
                // next re-emitted log in the recording
                while (logs[j].emitter != address(driver) || _isOwnEvent(logs[j])) {
                    ++j;
                }
                assertEq(logs[j].topics[0], src.topics[0]);
                assertEq(keccak256(logs[j].data), keccak256(src.data));
                ++j;
            }
        }
        assertEq(driver.aaveReemitted(), aaveKept, "on-chain filter = recomputed filter");
        assertLt(aaveKept, 325, "the filter dropped some updates");
        assertGt(aaveKept, 30);
        console2.log("aave updates re-emitted / seen", aaveKept, driver.aaveSeen());
        console2.log("logs re-emitted", expected);
    }

    /* ------------------------------------------------------------------------------------------ hash chain */

    function test_hashChain_matchesCommittedTapeHash() public {
        Tape memory t = _loadTape();
        // The TS encoder's hash equals the Solidity chain over the frames.
        bytes32 h;
        for (uint256 f; f < t.frames.length; ++f) {
            for (uint256 x; x < t.frames[f].logs.length; ++x) {
                SrcLog memory s = t.frames[f].logs[x];
                h = keccak256(abi.encode(h, uint256(1), t.frames[f].srcTxHash, uint256(s.logIndex), s.topics, s.data));
            }
        }
        assertEq(h, t.open.tapeHash, "encoder hash = Solidity hash");

        _open(t, F.FLAGS_DEFAULT);
        _play(t, Cursor(0, 0), END);
        assertEq(driver.runningHash(), t.open.tapeHash, "driver saw every log of the committed tape");
        assertEq(driver.logCount(), 1427);
        assertEq(driver.nextSeq(), t.frames.length);
        assertEq(driver.nextTickNo(), t.ticks.length + 1);

        vm.expectEmit(address(driver));
        emit TapeDriver.TapeClosed(t.open.tapeId, t.open.tapeHash, true, uint64(t.frames.length), 1427, 91);
        vm.prank(operator);
        driver.closeTape();
    }

    /* ------------------------------------------------------------------------------------------ schedule hash */

    /// @dev The schedule hash of the synthetic fixture, as tape/encode_frames.ts `scheduleHash` computes it
    /// (tape/encode_frames.test.ts pins the same value): the TS encoder and the Solidity driver agree.
    bytes32 internal constant FIXTURE_SCHEDULE_HASH = 0xc4bd9e0e733bb583a340f6805f336a1e06cf361c436908136880f46c7bedaf9c;

    /// The schedule chain in Solidity, in the driver's merge order: truth0, then frames and ticks by tape time (a tick
    /// after every frame at or before its time).
    function _scheduleOf(Tape memory t) internal pure returns (bytes32 h) {
        h = keccak256(abi.encode(bytes32(0), uint8(1), uint64(0), t.open.fromTime, t.open.truth0.truth));
        uint256 i;
        uint256 k;
        while (i < t.frames.length || k < t.ticks.length) {
            if (k < t.ticks.length && (i == t.frames.length || t.ticks[k].tapeTime < t.frames[i].tapeTime)) {
                Tick memory tk = t.ticks[k++];
                h = keccak256(abi.encode(h, uint8(1), tk.tickNo, tk.tapeTime, tk.truth));
            } else {
                Frame memory f = t.frames[i++];
                h = keccak256(abi.encode(h, uint8(2), f.seq, f.srcBlock, f.tapeTime, f.srcTxHash));
            }
        }
    }

    /// Review finding: the committed tape hash bound only log content, while the TapeTick truth (adopted by FR-LAB as
    /// u_T: labels, CP*, scores, tier) and the frame timing were owner-supplied and unhashed. The schedule hash binds
    /// both and is attested at close against the value set before the open.
    function test_scheduleHash_bindsTruthAndTiming_andIsAttestedAtClose() public {
        Tape memory t = _loadTape();
        bytes32 expected = _scheduleOf(t);
        assertEq(expected, FIXTURE_SCHEDULE_HASH, "Solidity chain = TS encoder (scheduleHash)");

        vm.prank(stranger);
        vm.expectRevert(TapeDriver.Unauthorized.selector);
        driver.setExpectedSchedule(expected);
        vm.prank(operator);
        driver.setExpectedSchedule(expected);

        _open(t, F.FLAGS_DEFAULT);
        vm.prank(operator);
        vm.expectRevert(TapeDriver.TapeIsOpen.selector);
        driver.setExpectedSchedule(bytes32(0));
        _play(t, Cursor(0, 0), END);
        assertEq(driver.scheduleHash(), expected, "driver chain = committed schedule");

        vm.expectEmit(address(driver));
        emit TapeDriver.TapeAttested(t.open.tapeId, expected, true);
        vm.prank(operator);
        driver.closeTape();
        assertEq(driver.expectedScheduleHash(), bytes32(0), "cleared at close");
    }

    /// One wei of edited truth at one tick still replays every committed log (`hashMatches` stays true: the old check
    /// could not see it), but the schedule hash no longer matches.
    function test_scheduleHash_editedTruth_isCaughtAtClose() public {
        Tape memory t = _loadTape();
        bytes32 expected = _scheduleOf(t);
        vm.prank(operator);
        driver.setExpectedSchedule(expected);
        t.ticks[10].truth[2] += uint256(1) << 128; // M1 supply + 1 wei at tick 11

        _open(t, F.FLAGS_DEFAULT);
        _play(t, Cursor(0, 0), END);
        assertEq(driver.runningHash(), t.open.tapeHash, "the log hash cannot see a truth edit");
        assertTrue(driver.scheduleHash() != expected);

        vm.expectEmit(address(driver));
        emit TapeDriver.TapeAttested(t.open.tapeId, driver.scheduleHash(), false);
        vm.prank(operator);
        driver.closeTape();
    }

    /* ------------------------------------------------------------------------------------------ null vault */

    /// @dev Rebalancing off and no depositor: every clone market tracks mainnet utilization within 1 bp at every
    /// tick, through the run, the burst and the liquidation; the mirror never drifts from truth.
    function test_nullVault_tracksMainnetWithin1bp() public {
        Tape memory t = _loadTape();
        _open(t, F.FLAGS_DEFAULT | F.FLAG_NULL_VAULT);
        vm.recordLogs();
        _play(t, Cursor(0, 0), END);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        uint256 worst;
        for (uint256 j; j < 4; ++j) {
            uint256 e = driver.maxTrackingErrWad(j);
            assertLe(e, 1e14, "within 1 bp");
            if (e > worst) worst = e;
        }
        console2.log("null-vault max |u_clone - u_mainnet| (1e-18)", worst);
        assertEq(_count(logs, TapeDriver.TrackingBreach.selector), 0, "no breach");
        assertEq(_count(logs, TapeDriver.MirrorDrift.selector), 0, "mirror = truth at every tick");
        assertEq(_count(logs, TapeDriver.TapeTick.selector), 90);
        uint256 trueUps = _countActions(logs, F.ACT_TRUEUP_SUPPLY) + _countActions(logs, F.ACT_TRUEUP_REPAY);
        assertGt(trueUps, 0, "the interest true-up fired");
        console2.log("true-ups", trueUps);
        assertEq(_countActions(logs, F.ACT_RUN_DEMAND), 0, "no excess liquidity to sweep");
        assertEq(driver.pendingMask(), 0, "nothing left unserved");
        // The probe was not called in null-vault mode.
        assertEq(probe.nextRequest(), 0);
        // The vaults never moved: their allocations are what they were (plus interest).
        assertGe(_vaultSupply(0, 2), 20e18);
    }

    /// @dev Without the true-up the clone IRM's interest drifts away from mainnet's: the same replay on a fresh lab
    /// with the rule off tracks worse than with it on.
    function test_nullVault_withoutTrueUp_trackingIsWorse() public {
        Tape memory t = _loadTape();
        _open(t, F.FLAGS_DEFAULT | F.FLAG_NULL_VAULT);
        _play(t, Cursor(0, 0), END);
        uint256 withRule = _worstTracking();

        _deployLab(true, FIXTURE_T0 - 1 hours);
        _open(t, F.FLAG_RUN_DEMAND | F.FLAG_AAVE_FILTER | F.FLAG_NULL_VAULT);
        _play(t, Cursor(0, 0), END);
        uint256 withoutRule = _worstTracking();

        console2.log("max |u_clone - u_mainnet| with true-up    (1e-18)", withRule);
        console2.log("max |u_clone - u_mainnet| without true-up (1e-18)", withoutRule);
        assertGt(withoutRule, 2 * withRule, "the true-up at least halves the worst tracking error");
    }

    function _worstTracking() internal view returns (uint256 worst) {
        for (uint256 j; j < 4; ++j) {
            if (driver.maxTrackingErrWad(j) > worst) worst = driver.maxTrackingErrWad(j);
        }
    }

    /* ------------------------------------------------------------------------------------------ permutation */

    /// @dev Every frame's actions reach the triplets in the order `frameOrder(seq, txHash)` says, and that order is a
    /// pure function of (tapeId, seq, txHash): a second lab replaying the same frames sees the same sequence.
    function test_permutation_followsFrameSeedAndIsDeterministic() public {
        Tape memory t = _loadTape();
        _open(t, F.FLAGS_DEFAULT | F.FLAG_NULL_VAULT);
        vm.recordLogs();
        _play(t, Cursor(0, 0), FIXTURE_T0 + 3600);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        // Frame actions only (not retries, rules or tick actions), in emission order.
        Vm.Log[] memory acts = new Vm.Log[](logs.length);
        uint256 na;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(driver) || logs[i].topics[0] != TapeDriver.TapeAction.selector) continue;
            if (uint256(logs[i].topics[3]) > F.ACT_REPAY) continue;
            acts[na++] = logs[i];
        }
        uint256 checked;
        bytes32 orderHash;
        for (uint256 i; i < na; i += 4) {
            uint64 seq = uint64(uint256(acts[i].topics[1]));
            uint8[4] memory order = driver.frameOrder(seq, acts[i].topics[2]);
            // Four consecutive actions of the frame, one per triplet, in order.
            for (uint256 k; k < 4; ++k) {
                assertEq(acts[i + k].topics[1], acts[i].topics[1], "same frame");
                (uint8 market,,) = abi.decode(acts[i + k].data, (uint8, uint256, uint256));
                assertEq(market / 3, order[k], "triplet order");
            }
            orderHash = keccak256(abi.encode(orderHash, order));
            ++checked;
        }
        assertGt(checked, 100);
        // Determinism: recompute from the seed alone.
        bytes32 again;
        for (uint256 f; f < t.frames.length && t.frames[f].tapeTime <= FIXTURE_T0 + 3600; ++f) {
            for (uint256 x; x < t.frames[f].logs.length; ++x) {
                bytes32 t0 = t.frames[f].logs[x].topics[0];
                if (t0 == F.MORPHO_SUPPLY || t0 == F.MORPHO_WITHDRAW || t0 == F.MORPHO_BORROW || t0 == F.MORPHO_REPAY) {
                    uint256 packed = F.tripletOrder(F.frameSeed(t.open.tapeId, t.frames[f].seq, t.frames[f].srcTxHash));
                    uint8[4] memory o;
                    for (uint256 k; k < 4; ++k) {
                        o[k] = uint8(packed >> (8 * k));
                    }
                    again = keccak256(abi.encode(again, o));
                }
            }
        }
        assertEq(again, orderHash, "same orders from the seeds alone");
    }

    /* ------------------------------------------------------------------------------------------ burst */

    /// @dev The fixture's 50-log transaction (23 withdrawals, 23 supplies, 3 accruals, 1 Aave update) in one frame.
    function test_burstFrame_50Logs_fitsOneTransaction() public {
        Tape memory t = _loadTape();
        _open(t, F.FLAGS_DEFAULT);
        uint256 burst;
        for (uint256 f; f < t.frames.length; ++f) {
            if (t.frames[f].logs.length == 50) burst = f;
        }
        assertGt(burst, 0, "the fixture has a 50-log frame");
        Cursor memory c = Cursor(0, 0);
        _play(t, c, t.frames[burst].tapeTime - 1);
        assertEq(c.i, burst);
        (Frame[] memory fs, Tick[] memory ts) = _group(t, c, t.frames[burst].tapeTime);
        assertEq(fs[0].logs.length, 50, "the burst is the block's first transaction");
        vm.warp(t.frames[burst].tapeTime);
        vm.recordLogs();
        vm.prank(operator);
        driver.advance(fs, ts);
        uint256 gasUsed = vm.lastCallGas().gasTotalUsed;
        Vm.Log[] memory logs = vm.getRecordedLogs();
        console2.log("50-log burst frame gas (with probe + meter)", gasUsed);
        assertLt(gasUsed, 16_777_216, "under the EIP-7825 per-transaction cap");
        // 46 Morpho actions x 4 triplets, all in the burst frame.
        uint256 acts;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(driver) || logs[i].topics[0] != TapeDriver.TapeAction.selector) continue;
            if (uint64(uint256(logs[i].topics[1])) == fs[0].seq && uint256(logs[i].topics[3]) <= F.ACT_REPAY) ++acts;
        }
        assertEq(acts, 46 * 4);
    }

    /* ------------------------------------------------------------------------------------------ helpers */

    function _isOwnEvent(Vm.Log memory lg) internal pure returns (bool) {
        bytes32 s = lg.topics.length == 0 ? bytes32(0) : lg.topics[0];
        return s == TapeDriver.TapeAction.selector || s == TapeDriver.TapeFrame.selector
            || s == TapeDriver.TapeTick.selector || s == TapeDriver.TapeTracking.selector
            || s == TapeDriver.TapeOpened.selector || s == TapeDriver.MirrorDrift.selector
            || s == TapeDriver.TrackingBreach.selector || s == TapeDriver.CarveOutShort.selector
            || s == TapeDriver.HookFailed.selector || s == TapeDriver.TapeClosed.selector;
    }

    function _count(Vm.Log[] memory logs, bytes32 sig) internal view returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(driver) && logs[i].topics.length > 0 && logs[i].topics[0] == sig) ++n;
        }
    }
}
