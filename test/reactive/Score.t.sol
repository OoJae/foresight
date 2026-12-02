// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR, Board } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { ScoreHarness } from "./helpers/ScoreHarness.sol";

/// @notice Unit tests of the scoring kernels (spec 4.3, 4.4): exact pinball sums, ACI, ln(1 + x), the e-process lanes,
/// and the tier gate with its hysteresis.
contract ScoreTest is Test {
    ScoreHarness internal h;
    uint256 internal constant Q24 = 1 << 24;
    int256 internal constant LN_055_Q24 = -10_030_041; // floor(ln(0.55) * 2^24), the most a lane can lose in a step

    function setUp() public {
        h = new ScoreHarness();
    }

    /* ---------------------------------------------- loss and ACI ---------------------------------------------- */

    function test_loss10_isExactPinball() public view {
        // y >= q: 10 * 0.9 (y - q); y < q: 10 * 0.1 (q - y). Q15 units, no rounding.
        assertEq(h.loss10(30_000, 29_000), 9 * 1000);
        assertEq(h.loss10(29_000, 30_000), 1000);
        assertEq(h.loss10(12_345, 12_345), 0);
    }

    function test_aci_movesTowardTargetMissRate() public view {
        uint32 g = 16_777; // 0.001
        (int256 up,) = h.aci(0, g, true); // a miss raises the offset by gamma * 0.9
        (int256 down,) = h.aci(0, g, false); // a cover lowers it by gamma * 0.1
        assertEq(up, h.rshift(int256(uint256(g)) * (int256(Q24) - FR.TENTH_Q24), 24));
        assertEq(down, h.rshift(int256(uint256(g)) * -FR.TENTH_Q24, 24));
        assertGt(up, 0);
        assertLt(down, 0);
        // Over a long run at a 10% miss rate the offset stays put, up to rounding: each step rounds gamma * err to
        // Q24 (15,099 up, 1,678 down), a bias of 3 ulp per 10 labels, i.e. 1.8e-5 over 1,000 labels.
        int256 t;
        for (uint256 i; i < 1000; ++i) {
            (t,) = h.aci(t, g, i % 10 == 0);
        }
        assertLe(t < 0 ? -t : t, 1000, "drift at the target miss rate (< 6e-5)");
    }

    function test_aci_clampsAndCountsHits() public view {
        (int256 t, uint256 hits) = h.aci(FR.THETA_HI_Q24, uint32(Q24), true);
        assertEq(t, FR.THETA_HI_Q24);
        assertEq(hits, 1);
        (t, hits) = h.aci(FR.THETA_LO_Q24, uint32(Q24), false);
        assertEq(t, FR.THETA_LO_Q24);
        assertEq(hits, 1);
    }

    /* ------------------------------------------------- ln(1+x) ------------------------------------------------- */

    function test_ln1p_matchesHighPrecisionReference() public view {
        // floor(ln(1 + x) * 2^24) from 60-digit decimal arithmetic, x = round(x * 2^48) / 2^48.
        int256[7] memory xs = [
            int256(-126_663_739_519_795),
            -56_294_995_342_131,
            -28_147_497_671,
            28_147_497_671,
            14_073_748_835_533,
            56_294_995_342_131,
            126_663_739_519_795
        ];
        int256[7] memory want = [int256(-10_030_041), -3_743_728, -1678, 1677, 818_563, 3_058_848, 6_233_802];
        for (uint256 i; i < 7; ++i) {
            int256 got = h.ln1p(xs[i]);
            assertLe(got, want[i], "never above the true value (conservative wealth)");
            assertGe(got, want[i] - 1, "within one ulp");
        }
        assertEq(h.ln1p(0), 0);
    }

    /* ------------------------------------------------ e-process ------------------------------------------------ */

    /// e-lanes stay valid wealth processes: E_j = exp(ln E_j) > 0, each factor >= 0.55, lambda in [0, 1/2], A >= 1.
    function testFuzz_eprocess_lanesStayPositiveAndBounded(uint256 seed) public {
        for (uint256 i; i < 120; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            uint256 j = r % 12;
            uint256 n = 1 + (r >> 8) % 3;
            // Delta per label in [-0.9, 0.9]: 10 rho difference in Q15 units is within +-9 * 2^15.
            int256 dSum = int256((r >> 16) % (2 * 9 * 32_768 + 1)) - 9 * 32_768;
            dSum *= int256(n);
            (int256 before,,) = h.lane(j);
            h.eprocess(j, dSum, n);
            (int256 logE, uint256 lam, uint256 A) = h.lane(j);
            assertGe(logE - before, LN_055_Q24 - 1, "a step loses at most ln(0.55)");
            assertLe(lam, uint256(1) << 23, "lambda <= 1/2");
            assertGe(A, Q24, "A >= 1");
        }
    }

    function test_eprocess_growsWhenTheModelIsBetter() public {
        // Every label: the model's loss is lower by 0.05 (rho units) on each of 3 markets.
        int256 dSum = 3 * int256(10 * 32_768 / 20);
        int256 eMin;
        uint256 steps;
        while (eMin < int256(ForesightDefaults.tiers().eOpenQ24 >> 14) && steps < 12 * 400) {
            eMin = h.eprocess(steps % 12, dSum, 3);
            ++steps;
        }
        assertGe(eMin << 14, ForesightDefaults.tiers().eOpenQ24, "all 12 lanes reached E >= 10");
        emit log_named_uint("ticks to E >= 10 on every lane, Delta = 0.05", steps);
    }

    function test_eprocess_minOverLanesIsTheGate() public {
        int256 dSum = 3 * int256(10 * 32_768 / 20); // a clear edge, but only on lane 0
        int256 eMin;
        for (uint256 i; i < 50; ++i) {
            eMin = h.eprocess(0, dSum, 3);
        }
        assertEq(eMin, 0, "the other lanes are still at E = 1");
        (int256 l0,,) = h.lane(0);
        assertGt(l0, 0);
    }

    /* -------------------------------------------------- tiers -------------------------------------------------- */

    function _window(uint256 ratioPermille, uint256 covered) internal pure returns (uint256) {
        uint256 lRef = 1_000_000;
        uint256 lM = lRef * ratioPermille / 1000;
        return lM | (lRef << 56) | (lRef << 112) | (lRef << 168) | (covered << 224) | (uint256(512) << 240);
    }

    function _board(uint8 tier, int16 eMinQ10) internal pure returns (Board memory b) {
        b.nLabels = 3000;
        b.blocksDone = 47;
        b.tier = tier;
        b.eMinQ10 = eMinQ10;
    }

    function test_tier_closedWithoutEvidence() public {
        Board memory b = _board(FR.TIER_CLOSED, 0);
        b.nLabels = 100; // n / H < 100
        (uint256 out, Board memory a) = h.evaluate(b, _window(900, 461), 5000);
        assertEq(out, 0);
        assertEq(a.tier, FR.TIER_CLOSED);
        assertEq(a.reason, FR.R_NO_EVIDENCE);
    }

    function test_tier_opensCalibrated() public {
        vm.expectEmit(false, false, false, false);
        emit I.TierChanged(0, 0, 0, 0, 0, 0);
        (uint256 out, Board memory a) = h.evaluate(_board(FR.TIER_CLOSED, 0), _window(1040, 461), 5000); // cov 0.90
        assertEq(out & FR.OUT_TIER_CHANGED, FR.OUT_TIER_CHANGED);
        assertEq(out & FR.OUT_DOWNGRADE, 0);
        assertEq(a.tier, FR.TIER_CALIBRATED);
        assertEq(a.reason, FR.R_OK);
    }

    function test_tier_ratioHysteresis() public {
        // Between 1.05 and 1.10: a closed gate stays closed, an open one stays open.
        (, Board memory a) = h.evaluate(_board(FR.TIER_CLOSED, 0), _window(1080, 461), 5000);
        assertEq(a.tier, FR.TIER_CLOSED);
        assertEq(a.reason, FR.R_INFERIOR);
        (, a) = h.evaluate(_board(FR.TIER_CALIBRATED, 0), _window(1080, 461), 5000);
        assertEq(a.tier, FR.TIER_CALIBRATED);
        (uint256 out, Board memory c) = h.evaluate(_board(FR.TIER_CALIBRATED, 0), _window(1120, 461), 5000);
        assertEq(c.tier, FR.TIER_CLOSED);
        assertEq(c.reason, FR.R_INFERIOR);
        assertEq(out & FR.OUT_DOWNGRADE, FR.OUT_DOWNGRADE);
    }

    function test_tier_coverageHysteresis() public {
        // Coverage 0.95: outside the open band [0.86, 0.94], inside the stay band [0.83, 0.97].
        (, Board memory a) = h.evaluate(_board(FR.TIER_CLOSED, 0), _window(1000, 487), 5000);
        assertEq(a.tier, FR.TIER_CLOSED);
        assertEq(a.reason, FR.R_MISCALIBRATED);
        (, a) = h.evaluate(_board(FR.TIER_CALIBRATED, 0), _window(1000, 487), 5000);
        assertEq(a.tier, FR.TIER_CALIBRATED);
        (, a) = h.evaluate(_board(FR.TIER_CALIBRATED, 0), _window(1000, 502), 5000); // 0.98
        assertEq(a.tier, FR.TIER_CLOSED);
        assertEq(a.reason, FR.R_MISCALIBRATED);
        (, a) = h.evaluate(_board(FR.TIER_CALIBRATED, 0), _window(1000, 420), 5000); // 0.82
        assertEq(a.tier, FR.TIER_CLOSED);
    }

    function test_tier_integrityClosesTheGate() public {
        Board memory b = _board(FR.TIER_EARNED, 3000);
        b.holdUntil = 6000;
        (uint256 out, Board memory a) = h.evaluate(b, _window(900, 461), 5000);
        assertEq(a.tier, FR.TIER_CLOSED);
        assertEq(a.reason, FR.R_INTEGRITY);
        assertEq(out & FR.OUT_DOWNGRADE, FR.OUT_DOWNGRADE);
        // Dropped labels above 10%.
        b = _board(FR.TIER_CALIBRATED, 0);
        b.nDropped = 400;
        (, a) = h.evaluate(b, _window(900, 461), 5000);
        assertEq(a.reason, FR.R_INTEGRITY);
    }

    function test_tier_earnedNeedsTheEProcessAndHasHysteresis() public {
        int16 ln10 = int16(ForesightDefaults.tiers().eOpenQ24 >> 14) + 1;
        int16 ln7 = int16(int256(32_646_000 >> 14)); // ln 7 ~ 1.9459
        int16 ln4 = int16(int256(23_258_000 >> 14)); // ln 4 ~ 1.3863
        (, Board memory a) = h.evaluate(_board(FR.TIER_CALIBRATED, ln7), _window(900, 461), 5000);
        assertEq(a.tier, FR.TIER_CALIBRATED, "E = 7 < 10");
        (uint256 out, Board memory b) = h.evaluate(_board(FR.TIER_CALIBRATED, ln10), _window(900, 461), 5000);
        assertEq(b.tier, FR.TIER_EARNED);
        assertEq(b.reason, FR.R_EVIDENCE);
        assertEq(out & FR.OUT_TIER_CHANGED, FR.OUT_TIER_CHANGED);
        (, a) = h.evaluate(_board(FR.TIER_EARNED, ln7), _window(900, 461), 5000);
        assertEq(a.tier, FR.TIER_EARNED, "stays until E < 5");
        (out, a) = h.evaluate(_board(FR.TIER_EARNED, ln4), _window(900, 461), 5000);
        assertEq(a.tier, FR.TIER_CALIBRATED);
        assertEq(a.reason, FR.R_EVIDENCE_LOST);
        assertEq(out & FR.OUT_DOWNGRADE, FR.OUT_DOWNGRADE);
    }

    function test_tier_skillBadgeAtTwenty() public {
        int16 ln20 = int16(ForesightDefaults.tiers().eSkillQ24 >> 14) + 1;
        (, Board memory a) = h.evaluate(_board(FR.TIER_EARNED, ln20), _window(900, 461), 5000);
        assertEq(a.bits & FR.B_SKILL, FR.B_SKILL);
        (, a) = h.evaluate(_board(FR.TIER_EARNED, ln20 - 200), _window(900, 461), 5000);
        assertEq(a.bits & FR.B_SKILL, 0);
    }

    function test_tier_referenceLossFloor() public {
        // A window whose reference loss is below lossMin is "no evidence", whatever the ratio.
        uint256 tiny = 100 | (uint256(100) << 56) | (uint256(100) << 112) | (uint256(461) << 224) | (uint256(512) << 240);
        (, Board memory a) = h.evaluate(_board(FR.TIER_CLOSED, 0), tiny, 5000);
        assertEq(a.reason, FR.R_NO_EVIDENCE);
    }
}
