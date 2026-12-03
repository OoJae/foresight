// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR, Board } from "../../src/reactive/lib/FRStorage.sol";
import { ScoreHarness } from "./helpers/ScoreHarness.sol";

/// @notice The v1.2 tier rule (spec-v1.2 4.2, 4.3; build plan P2 `TierRule.t.sol`): the full transition table over
/// (from, integrity, evidence including the loss floor, coverage band, e-process), against a transcription of the spec,
/// with the out bits and the TierChanged event; then the named cases and the boundaries. H = 8, the spec 4.4 values.
contract TierRuleTest is Test {
    ScoreHarness internal h;
    uint256 internal constant T = 5000;
    int256 internal constant E_OPEN = 38_630_968; // ln 10
    int256 internal constant E_CLOSE = 27_001_888; // ln 5

    enum Integrity {
        OK,
        DROPS_AT_TEN_PCT, // exactly dropMaxBps: still fine
        HOLD, // T < holdUntil
        DROPS // just over 10%
    }

    enum Evidence {
        OK,
        AT_FLOORS, // blocksDone = 8, nLabels = 100 * H: still fine
        FEW_BLOCKS,
        FEW_LABELS,
        LOSS_FLOOR
    }

    function setUp() public {
        h = new ScoreHarness();
        // A window for TierChanged's report fields: L_pub 3,000, L_CP1 2,000, 461 of 512 covered.
        h.setWindow(
            0, 3000 | (uint256(2000) << 56) | (uint256(461) << 224) | (uint256(512) << 240) | (uint256(1) << 255)
        );
    }

    function _board(uint8 from, Integrity it, Evidence ev, uint8 covBits, int16 eMinQ10)
        internal
        pure
        returns (Board memory b)
    {
        b.tier = from;
        b.nLabels = 5000;
        b.blocksDone = 47;
        b.bits = FR.B_LOSS_OK | covBits;
        b.eMinQ10 = eMinQ10;
        if (ev == Evidence.AT_FLOORS) {
            b.blocksDone = 8;
            b.nLabels = 800;
        } else if (ev == Evidence.FEW_BLOCKS) {
            b.blocksDone = 7;
        } else if (ev == Evidence.FEW_LABELS) {
            b.nLabels = 799;
        } else if (ev == Evidence.LOSS_FLOOR) {
            b.bits = covBits;
        }
        if (it == Integrity.HOLD) {
            b.holdUntil = uint40(T + 1);
        } else if (it == Integrity.DROPS) {
            b.nDropped = uint24(b.nLabels / 9 + 1); // 9 nDropped > nLabels: over 10%
        } else if (it == Integrity.DROPS_AT_TEN_PCT) {
            b.nDropped = uint24(b.nLabels / 9); // 9 nDropped <= nLabels: at most 10%
            b.holdUntil = uint40(T); // T >= holdUntil holds with equality
        }
    }

    /// spec 4.2 / 4.3, transcribed.
    function _spec(uint8 from, Integrity it, Evidence ev, uint8 covBits, int256 eMin)
        internal
        pure
        returns (uint8 to, uint8 reason)
    {
        bool integrity = it == Integrity.OK || it == Integrity.DROPS_AT_TEN_PCT;
        bool evidence = ev == Evidence.OK || ev == Evidence.AT_FLOORS;
        bool band = from == FR.TIER_CLOSED ? covBits & FR.B_COV_OPEN != 0 : covBits & FR.B_COV_STAY != 0;
        if (!integrity) return (FR.TIER_CLOSED, FR.R_INTEGRITY);
        if (!evidence) return (FR.TIER_CLOSED, FR.R_NO_EVIDENCE);
        if (!band) return (FR.TIER_CLOSED, FR.R_MISCALIBRATED);
        if (from == FR.TIER_EARNED) {
            return eMin < E_CLOSE ? (FR.TIER_CALIBRATED, FR.R_EVIDENCE_LOST) : (FR.TIER_EARNED, FR.R_OK);
        }
        return eMin >= E_OPEN ? (FR.TIER_EARNED, FR.R_EVIDENCE) : (FR.TIER_CALIBRATED, FR.R_OK);
    }

    /// 3 tiers x 4 integrity x 5 evidence x 4 coverage-bit sets x 6 e-process levels = 1,440 transitions.
    function test_fullTransitionTable() public {
        uint8[4] memory cov = [FR.B_COV_OPEN | FR.B_COV_STAY, FR.B_COV_STAY, 0, FR.B_COV_OPEN];
        // floor(ln E * 2^10): ln 10 needs 2,358 (2,357 << 14 is just under eOpen); ln 5 needs 1,649 (1,648 is under).
        int16[6] memory es = [int16(2358), 2357, 2000, 1649, 1648, -500];
        uint256 n;
        uint256 changes;
        for (uint8 from; from < 3; ++from) {
            for (uint256 i; i < 4; ++i) {
                for (uint256 v; v < 5; ++v) {
                    for (uint256 c; c < 4; ++c) {
                        for (uint256 k; k < 6; ++k) {
                            Board memory b = _board(from, Integrity(i), Evidence(v), cov[c], es[k]);
                            (uint8 to, uint8 reason) =
                                _spec(from, Integrity(i), Evidence(v), cov[c], int256(es[k]) << 14);
                            vm.recordLogs();
                            (uint256 out, Board memory a) = h.evaluate(b, T);
                            Vm.Log[] memory logs = vm.getRecordedLogs();
                            assertEq(a.tier, to, "tier");
                            assertEq(a.reason, reason, "reason");
                            assertTrue(a.reason != FR.R_INFERIOR, "INFERIOR is never set");
                            assertEq(a.bits, b.bits, "evaluate leaves the bits alone (no SKILL badge)");
                            assertEq(out & FR.OUT_TIER_CHANGED != 0, to != from, "OUT_TIER_CHANGED");
                            assertEq(out & FR.OUT_DOWNGRADE != 0, to < from, "OUT_DOWNGRADE");
                            assertEq(logs.length, to != from ? 1 : 0, "TierChanged on a change only");
                            if (to != from) {
                                assertEq(logs[0].topics[0], I.TierChanged.selector);
                                ++changes;
                            }
                            ++n;
                        }
                    }
                }
            }
        }
        assertEq(n, 1440);
        emit log_named_uint("transitions checked", n);
        emit log_named_uint("of which tier changes", changes);
    }

    /* --------------------------------------------------- named cases --------------------------------------------------- */

    function _ready(uint8 from, uint8 covBits, int16 e) internal pure returns (Board memory) {
        return _board(from, Integrity.OK, Evidence.OK, covBits, e);
    }

    function test_opensCalibrated_onTheOpenBand_withTheEvent() public {
        vm.expectEmit(false, false, false, true);
        // ratio 3,000 / 2,000 (report only), coverage 461 / 512, eMin 0
        emit I.TierChanged(
            FR.TIER_CLOSED,
            FR.TIER_CALIBRATED,
            FR.R_OK,
            uint64(((uint256(3000) << 24) / 2000) * 1e18 >> 24),
            uint64(((uint256(461) << 24) / 512) * 1e18 >> 24),
            0
        );
        (uint256 out, Board memory a) = h.evaluate(_ready(FR.TIER_CLOSED, FR.B_COV_OPEN | FR.B_COV_STAY, 0), T);
        assertEq(a.tier, FR.TIER_CALIBRATED);
        assertEq(out, FR.OUT_TIER_CHANGED);
    }

    function test_coverageHysteresis_stayBandKeepsButDoesNotOpen() public {
        (, Board memory a) = h.evaluate(_ready(FR.TIER_CLOSED, FR.B_COV_STAY, 0), T);
        assertEq(a.tier, FR.TIER_CLOSED, "in the stay band only: a closed gate stays closed");
        assertEq(a.reason, FR.R_MISCALIBRATED);
        (, a) = h.evaluate(_ready(FR.TIER_CALIBRATED, FR.B_COV_STAY, 0), T);
        assertEq(a.tier, FR.TIER_CALIBRATED, "an open one stays open");
        (uint256 out, Board memory c) = h.evaluate(_ready(FR.TIER_CALIBRATED, 0, 0), T);
        assertEq(c.tier, FR.TIER_CLOSED, "outside the stay band it closes");
        assertEq(out, FR.OUT_TIER_CHANGED | FR.OUT_DOWNGRADE);
    }

    function test_earned_opensAtLn10_closesBelowLn5() public {
        uint8 both = FR.B_COV_OPEN | FR.B_COV_STAY;
        (, Board memory a) = h.evaluate(_ready(FR.TIER_CALIBRATED, both, 2357), T);
        assertEq(a.tier, FR.TIER_CALIBRATED, "just under ln 10");
        (uint256 out, Board memory b) = h.evaluate(_ready(FR.TIER_CALIBRATED, both, 2358), T);
        assertEq(b.tier, FR.TIER_EARNED);
        assertEq(b.reason, FR.R_EVIDENCE);
        assertEq(out, FR.OUT_TIER_CHANGED);
        (, a) = h.evaluate(_ready(FR.TIER_EARNED, FR.B_COV_STAY, 1649), T);
        assertEq(a.tier, FR.TIER_EARNED, "stays at ln E >= ln 5");
        (out, a) = h.evaluate(_ready(FR.TIER_EARNED, FR.B_COV_STAY, 1648), T);
        assertEq(a.tier, FR.TIER_CALIBRATED);
        assertEq(a.reason, FR.R_EVIDENCE_LOST);
        assertEq(out, FR.OUT_TIER_CHANGED | FR.OUT_DOWNGRADE);
    }

    function test_closedToEarned_inOneStep_whenTheEvidenceIsThere() public {
        (, Board memory a) = h.evaluate(_ready(FR.TIER_CLOSED, FR.B_COV_OPEN | FR.B_COV_STAY, 2358), T);
        assertEq(a.tier, FR.TIER_EARNED, "EARNED = CALIBRATED && e >= eOpen, from any tier");
    }

    function test_integrity_closesFromEarned() public {
        Board memory b = _board(FR.TIER_EARNED, Integrity.HOLD, Evidence.OK, FR.B_COV_OPEN | FR.B_COV_STAY, 3000);
        (uint256 out, Board memory a) = h.evaluate(b, T);
        assertEq(a.tier, FR.TIER_CLOSED);
        assertEq(a.reason, FR.R_INTEGRITY);
        assertEq(out, FR.OUT_TIER_CHANGED | FR.OUT_DOWNGRADE);
    }

    function test_lossFloor_isEvidence_D6() public {
        Board memory b = _board(FR.TIER_CALIBRATED, Integrity.OK, Evidence.LOSS_FLOOR, FR.B_COV_STAY, 0);
        (, Board memory a) = h.evaluate(b, T);
        assertEq(a.tier, FR.TIER_CLOSED);
        assertEq(a.reason, FR.R_NO_EVIDENCE, "the loss floor is kept (spec D6)");
    }

    /// The ratio plays no part: a window where the published loss is 10x CP1's still opens.
    function test_noRatioTest_INFERIORNeverSet() public {
        Board memory b;
        b.nLabels = 5000;
        b.blocksDone = 7;
        // close the eighth block through closeBlockV12 with L_pub = 10 x L_CP1 and coverage 0.90
        uint256 blk =
            10_000_000 | (uint256(1_000_000) << 56) | (uint256(58) << 224) | (uint256(64) << 232) | (uint256(1) << 255);
        b = h.closeBlock(b, blk);
        assertEq(b.bits, FR.B_LOSS_OK | FR.B_COV_OPEN | FR.B_COV_STAY);
        (uint256 out, Board memory a) = h.evaluate(b, T);
        assertEq(a.tier, FR.TIER_CALIBRATED);
        assertEq(out & FR.OUT_TIER_CHANGED, FR.OUT_TIER_CHANGED);
    }

    /// TierChanged's WAD report fields saturate instead of wrapping (phase B verifier): ln E above ~9.22 nats (E > 1e4)
    /// no longer fits int64 in WAD, nor does a ratio L_pub / L_CP1 above ~18.4 fit uint64. At eMinQ10 = 32,767 (ln E
    /// = 32 nats, the shadow's ceiling) the event carries type(int64).max; with L_CP1 = 0 and L_pub > 0 (ratio = 2^32 -
    /// 1 in Q24) it carries type(uint64).max; at eMinQ10 = -32,768 type(int64).min. Values in range are unchanged.
    function test_tierChanged_reportFieldsSaturate() public {
        uint8 both = FR.B_COV_OPEN | FR.B_COV_STAY;
        h.setWindow(0, 3000 | (uint256(461) << 224) | (uint256(512) << 240) | (uint256(1) << 255)); // L_CP1 = 0
        uint64 cov = uint64(((uint256(461) << 24) / 512) * 1e18 >> 24);
        vm.expectEmit(false, false, false, true);
        emit I.TierChanged(FR.TIER_CALIBRATED, FR.TIER_EARNED, FR.R_EVIDENCE, type(uint64).max, cov, type(int64).max);
        (, Board memory a) = h.evaluate(_ready(FR.TIER_CALIBRATED, both, type(int16).max), T);
        assertEq(a.tier, FR.TIER_EARNED);
        // From EARNED with a hold: closes, and ln E far below zero saturates at int64's minimum.
        Board memory b = _board(FR.TIER_EARNED, Integrity.HOLD, Evidence.OK, both, type(int16).min);
        vm.expectEmit(false, false, false, true);
        emit I.TierChanged(FR.TIER_EARNED, FR.TIER_CLOSED, FR.R_INTEGRITY, type(uint64).max, cov, type(int64).min);
        h.evaluate(b, T);
        // In range: 9 nats (eMinQ10 = 9,216) is exact, 9 * 1e18.
        h.setWindow(0, 3000 | (uint256(2000) << 56) | (uint256(461) << 224) | (uint256(512) << 240) | (uint256(1) << 255));
        vm.expectEmit(false, false, false, true);
        emit I.TierChanged(
            FR.TIER_CALIBRATED,
            FR.TIER_EARNED,
            FR.R_EVIDENCE,
            uint64(((uint256(3000) << 24) / 2000) * 1e18 >> 24),
            cov,
            9e18
        );
        h.evaluate(_ready(FR.TIER_CALIBRATED, both, 9216), T);
    }

    function test_evidenceFloors_atH8() public {
        // 8 blocks and 100 H = 800 labels are enough; 7 blocks or 799 labels are not.
        uint8 both = FR.B_COV_OPEN | FR.B_COV_STAY;
        (, Board memory a) = h.evaluate(_board(FR.TIER_CLOSED, Integrity.OK, Evidence.AT_FLOORS, both, 0), T);
        assertEq(a.tier, FR.TIER_CALIBRATED);
        (, a) = h.evaluate(_board(FR.TIER_CLOSED, Integrity.OK, Evidence.FEW_BLOCKS, both, 0), T);
        assertEq(a.reason, FR.R_NO_EVIDENCE);
        (, a) = h.evaluate(_board(FR.TIER_CLOSED, Integrity.OK, Evidence.FEW_LABELS, both, 0), T);
        assertEq(a.reason, FR.R_NO_EVIDENCE);
    }
}
