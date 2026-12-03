// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";

import { Q } from "../../src/reactive/lib/Q.sol";
import { ScoreHarness } from "./helpers/ScoreHarness.sol";

/// @notice Q's v1.2 Hedge kernels (spec-v1.2 3.4; build plan P2): expNegQ24 against test/vectors/q/expneg.json (10,000
/// points from test/vectors/q/gen_reference.py: bit-exact against the spec's integer algorithm and within 1 Q24 ulp of
/// a 50-digit reference), its fixed points and monotonicity; udivHE's half-to-even rounding; the D43 lane grid
/// (`q15Wide`) and the store value (`storeWad`).
contract QTest is Test {
    ScoreHarness internal h;
    uint256 internal constant Q24 = 1 << 24;
    uint256 internal constant LN2 = 11_629_080;
    uint256 internal constant CUTOFF = 17 << 24;

    function setUp() public {
        h = new ScoreHarness();
    }

    /* ------------------------------------------------- expNegQ24 ------------------------------------------------- */

    function test_expNeg_vectors_bitExactAndWithinOneUlp() public {
        string memory json = vm.readFile("test/vectors/q/expneg.json");
        uint256[] memory xs = vm.parseJsonUintArray(json, ".x");
        uint256[] memory want = vm.parseJsonUintArray(json, ".want");
        uint256[] memory refE18 = vm.parseJsonUintArray(json, ".refE18");
        assertEq(xs.length, 10_000, "10,000 points");
        assertEq(want.length, xs.length);
        assertEq(refE18.length, xs.length);
        assertEq(vm.parseJsonUint(json, ".ln2Q24"), LN2);
        assertEq(vm.parseJsonUint(json, ".cutoffQ24"), CUTOFF);
        uint256 worst;
        uint256 boundaries;
        for (uint256 i; i < xs.length; ++i) {
            uint256 got = Q.expNegQ24(xs[i]);
            assertEq(got, want[i], string.concat("bit-exact at x = ", vm.toString(xs[i])));
            uint256 g18 = got * 1e18;
            uint256 err = g18 > refE18[i] ? g18 - refE18[i] : refE18[i] - g18;
            assertLe(err, 1e18, string.concat("within 1 ulp at x = ", vm.toString(xs[i])));
            if (err > worst) worst = err;
            if (xs[i] % LN2 <= 2 || LN2 - xs[i] % LN2 <= 2) ++boundaries;
        }
        assertGe(boundaries, 25 * 5 - 2, "every k boundary +-2 is in the file");
        emit log_named_decimal_uint("worst |e - ref| (ulp)", worst, 18);
    }

    function test_expNeg_fixedPoints() public pure {
        assertEq(Q.expNegQ24(0), Q24, "e(0) = 2^24");
        assertEq(Q.expNegQ24(CUTOFF), 0, "0 from 17 * 2^24");
        assertEq(Q.expNegQ24(CUTOFF + 1), 0);
        assertEq(Q.expNegQ24(type(uint256).max), 0);
        assertEq(Q.expNegQ24(uint256(1) << 31), 0, "INT32_MIN log-weights give weight 0");
        assertEq(Q.expNegQ24(CUTOFF - 1), 1, "e^-17 * 2^24 = 0.69 rounds to 1 just below the cutoff");
        // e^{-k LN2} = 2^-k exactly at each boundary (r = 0, t = 2^48).
        for (uint256 k; k <= 24; ++k) {
            assertEq(Q.expNegQ24(k * LN2), Q24 >> k, "e(k LN2) = 2^(24 - k)");
        }
    }

    /// Non-increasing in x, across every k boundary and the cutoff.
    function test_expNeg_monotone_atBoundaries() public pure {
        uint256 prev = Q.expNegQ24(0);
        for (uint256 k; k <= 25; ++k) {
            uint256 b = k * LN2;
            for (uint256 x = b > 3 ? b - 3 : 0; x <= b + 3; ++x) {
                uint256 e = Q.expNegQ24(x);
                assertLe(e, prev, "monotone");
                prev = e;
            }
        }
        assertLe(Q.expNegQ24(CUTOFF - 1), Q.expNegQ24(CUTOFF - 2));
        assertLe(Q.expNegQ24(CUTOFF), Q.expNegQ24(CUTOFF - 1));
    }

    function testFuzz_expNeg_monotone(uint256 x, uint256 d) public pure {
        x = bound(x, 0, CUTOFF + 10);
        d = bound(d, 1, 1 << 26);
        assertLe(Q.expNegQ24(x + d), Q.expNegQ24(x), "e(x + d) <= e(x)");
        assertLe(Q.expNegQ24(x + 1), Q.expNegQ24(x), "e(x + 1) <= e(x)");
        assertLe(Q.expNegQ24(x), Q24);
    }

    /// e^{-(a + b)} = e^{-a} e^{-b} to within a few ulps (a sanity check of the scale, not of the vectors).
    function testFuzz_expNeg_productRule(uint256 a, uint256 b) public pure {
        a = bound(a, 0, 4 << 24);
        b = bound(b, 0, 4 << 24);
        uint256 lhs = Q.expNegQ24(a + b);
        uint256 rhs = (Q.expNegQ24(a) * Q.expNegQ24(b)) >> 24;
        uint256 diff = lhs > rhs ? lhs - rhs : rhs - lhs;
        assertLe(diff, 3, "e(a + b) = e(a) e(b) within 3 ulps");
    }

    function test_expNeg_gas_report() public {
        (uint256 g, uint256 e) = h.expNegGas(3 * LN2 + 12_345);
        assertGt(e, 0);
        emit log_named_uint("gas of expNegQ24", g);
        assertLt(g, 1000);
    }

    /* --------------------------------------------------- udivHE --------------------------------------------------- */

    function test_udivHE_tiesToEven() public pure {
        assertEq(Q.udivHE(5, 2), 2, "2.5 -> 2");
        assertEq(Q.udivHE(7, 2), 4, "3.5 -> 4");
        assertEq(Q.udivHE(1, 2), 0, "0.5 -> 0");
        assertEq(Q.udivHE(3, 2), 2, "1.5 -> 2");
        assertEq(Q.udivHE(15, 10), 2, "1.5 -> 2");
        assertEq(Q.udivHE(25, 10), 2, "2.5 -> 2");
        assertEq(Q.udivHE(26, 10), 3, "2.6 -> 3");
        assertEq(Q.udivHE(24, 10), 2, "2.4 -> 2");
        assertEq(Q.udivHE(163_840, 327_680), 0, "the Hedge divisor: 0.5 -> 0");
        assertEq(Q.udivHE(491_520, 327_680), 2, "1.5 -> 2");
        assertEq(Q.udivHE(0, 7), 0);
        assertEq(Q.udivHE(type(uint256).max, 1), type(uint256).max);
        assertEq(Q.udivHE(type(uint256).max, type(uint256).max), 1);
        // d > 2^255: the remainder test must not overflow 2r.
        uint256 d = (uint256(1) << 255) + 3;
        assertEq(Q.udivHE(d + (d >> 1) + 1, d), 2, "above half rounds up without overflow");
        assertEq(Q.udivHE(d - 1, d), 1);
    }

    function testFuzz_udivHE_matchesReference(uint256 n, uint256 d) public pure {
        d = bound(d, 1, type(uint128).max);
        n = bound(n, 0, type(uint128).max);
        uint256 q = n / d;
        uint256 r = n % d;
        uint256 want = 2 * r > d || (2 * r == d && q % 2 == 1) ? q + 1 : q;
        assertEq(Q.udivHE(n, d), want);
        // |n - q d| <= d / 2
        uint256 got = Q.udivHE(n, d);
        uint256 back = got * d;
        assertLe(back > n ? back - n : n - back, d / 2 + (d % 2));
    }

    function test_udivHE_zeroDivisorReverts() public {
        vm.expectRevert(); // Panic 0x12
        h.udivHE(1, 0);
    }

    /* ------------------------------------------- D43: the lane grid ------------------------------------------- */

    /// q15Wide: Q24 -> Q15 half to even, then clamped to [0, 65,535] (a committed lane may exceed 2^15 = 1).
    function test_q15Wide_gridAndRounding() public pure {
        assertEq(Q.q15Wide(type(int256).min), 0);
        assertEq(Q.q15Wide(-1), 0);
        assertEq(Q.q15Wide(0), 0);
        assertEq(Q.q15Wide(255), 0, "0.498 ulp -> 0");
        assertEq(Q.q15Wide(256), 0, "0.5 ulp ties to even (0)");
        assertEq(Q.q15Wide(257), 1);
        assertEq(Q.q15Wide(768), 2, "1.5 ulps ties to even (2)");
        assertEq(Q.q15Wide(int256(Q24)), 32_768, "1 exactly");
        assertEq(Q.q15Wide(int256(Q24) + 512), 32_769, "above 1: not cut (D43)");
        assertEq(Q.q15Wide(int256(Q24) + 5_033_165), 42_598, "u = 1 plus theta 0.3");
        assertEq(Q.q15Wide(65_535 * 512), 65_535, "the top of the grid");
        assertEq(Q.q15Wide(65_535 * 512 + 256), 65_535, "65,535.5 ties to 65,536, then clamped");
        assertEq(Q.q15Wide(65_536 * 512), 65_535, "2 -> 65,535");
        assertEq(Q.q15Wide(type(int256).max >> 1), 65_535);
    }

    /// Below 1 the wide grid equals the v1.2 clamp; at and above 1 it never cuts below the clamp; it is
    /// non-decreasing; and the store value of a lane is min(lane, 2^15) in WAD, never above 1e18.
    function testFuzz_q15Wide_vsClamped_andStoreWad(int256 a, int256 b) public pure {
        a = bound(a, -int256(1 << 30), int256(1 << 30));
        b = bound(b, a, int256(1 << 30));
        uint256 wa = Q.q15Wide(a);
        assertLe(wa, 0xffff);
        assertLe(wa, Q.q15Wide(b), "non-decreasing");
        if (a < int256(Q24)) assertEq(wa, Q.q15Clamped(a), "equal below 1");
        else assertGe(wa, Q.q15Clamped(a), "never below the clamp at or above 1");
        uint256 sw = Q.storeWad(wa);
        assertLe(sw, 1e18, "the store never sees more than 1");
        assertEq(sw, Q.q15Clamped(a) * 30_517_578_125_000, "the store value is the v1.2 clamp's, exactly");
    }

    function test_storeWad_exact() public pure {
        assertEq(Q.storeWad(0), 0);
        assertEq(Q.storeWad(1), 30_517_578_125_000);
        assertEq(Q.storeWad(16_384), 0.5e18);
        assertEq(Q.storeWad(32_767), 1e18 - 30_517_578_125_000);
        assertEq(Q.storeWad(32_768), 1e18);
        assertEq(Q.storeWad(32_769), 1e18, "cut to 1");
        assertEq(Q.storeWad(65_535), 1e18);
    }
}
