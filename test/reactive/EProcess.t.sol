// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { Q } from "../../src/reactive/lib/Q.sol";
import { ForesightScore } from "../../src/reactive/lib/ForesightScore.sol";
import { ScoreHarness } from "./helpers/ScoreHarness.sol";
import { ScoreFixtures } from "./Score.t.sol";

/// @notice The scaled-Delta e-process of the published predictor against CP1 (spec-v1.2 4.3; build plan P2
/// `EProcess.t.sol`): no bet when den = 0, |d| <= 1 by construction, the lane T mod H, the shadow min, growth when the
/// published predictor is strictly better, step-by-step agreement with v1.1's online Newton step, and an implementation
/// check against Ville's bound.
contract EProcessTest is ScoreFixtures {
    ScoreHarness internal h;
    int256 internal constant E_OPEN = 38_630_968; // ln 10, Q24
    int256 internal constant LN_HALF_Q24 = -11_629_080; // floor(ln(1/2) * 2^24)
    int256 internal constant LN_055_Q24 = -10_030_041; // floor(ln(0.55) * 2^24)

    function setUp() public {
        h = new ScoreHarness(); // H = 8
    }

    function _lanes() internal view returns (uint256[8] memory w) {
        for (uint256 i; i < 8; ++i) {
            w[i] = h.laneWord(0, i);
        }
    }

    /* ------------------------------------------------- the bet ------------------------------------------------- */

    function test_denZero_noBet() public {
        h.eprocess(0, 2, 5000, 20_000); // some history first
        uint256[8] memory before = _lanes();
        uint256 shadow = h.shadow(0);
        int256 e = h.eprocess(0, 2, 12_345, 0);
        int256 e2 = h.eprocess(0, 3, -12_345, 0);
        uint256[8] memory after_ = _lanes();
        for (uint256 i; i < 8; ++i) {
            assertEq(after_[i], before[i], "no lane moves");
        }
        assertEq(h.shadow(0), shadow, "the shadow does not move");
        assertEq(e, Q.minLaneU16(shadow, 8) - 32_768, "the current min is returned");
        assertEq(e2, e);
    }

    /// Pinball loss is 9-Lipschitz in 10-rho-Q15 units, so |L_CP1 - L_pub| <= 9 |q_CP1 - q_pub| label by label, and
    /// |num| <= den for any sum over markets: |d| <= 1 with no clipping. `scoreV12` builds both from the store value
    /// min(lane, 2^15) (D44); the bound holds there, and on the raw lanes too (it does not need q <= 1).
    function testFuzz_absD_atMostOne_byConstruction(uint256 seed) public pure {
        int256 num;
        uint256 den;
        for (uint256 k; k < 4; ++k) {
            uint256 r = uint256(keccak256(abi.encode(seed, k)));
            // y <= 2^15; the lanes anywhere on the wide grid [0, 65,535], a third near 1.
            uint256 y = r % (Q15 + 1);
            uint256 qcRaw = _wideLane(r >> 16);
            uint256 qpRaw = _wideLane(r >> 40);
            int256 nRaw = int256(ForesightScore.loss10(y, qcRaw)) - int256(ForesightScore.loss10(y, qpRaw));
            assertLe(nRaw < 0 ? uint256(-nRaw) : uint256(nRaw), 9 * (qcRaw > qpRaw ? qcRaw - qpRaw : qpRaw - qcRaw));
            uint256 qc = _cap(qcRaw);
            uint256 qp = _cap(qpRaw);
            int256 n = int256(ForesightScore.loss10(y, qc)) - int256(ForesightScore.loss10(y, qp));
            uint256 dk = 9 * (qc > qp ? qc - qp : qp - qc);
            assertLe(n < 0 ? uint256(-n) : uint256(n), dk, "per label");
            num += n;
            den += dk;
        }
        assertLe(num < 0 ? uint256(-num) : uint256(num), den, "per tick");
    }

    /// d = +-1 exactly when y lies beyond both forecasts on the side where the loss slope is 9.
    function test_dIsOne_whenYIsAboveBoth() public {
        // y above both: L = 9 (y - q), so num = 9 (q_pub - q_CP1) = den.
        h.eprocess(0, 0, 9 * 1000, 9 * 1000);
        (int256 logE, uint256 lam, uint256 A) = h.lane(0, 0);
        assertEq(logE, 0, "lambda was 0");
        assertEq(A, Q24 + Q24, "A = 1 + z^2 with z = d = 1");
        assertGt(lam, 0);
    }

    /* --------------------------------------------- lanes and shadow --------------------------------------------- */

    /// scoreV12 bets on lane T mod H, and only there.
    function test_lanesChosenByTmodH() public {
        Lanes memory l = Lanes({ pub: 21_000, cp1: 23_000, cp2: 0, cp3: 0, esn: 0, lin: 0, frz: 0 });
        uint256[4] memory w2s;
        uint256[4] memory info;
        for (uint256 T = 16; T < 32; ++T) {
            uint256[8] memory before = _lanes();
            for (uint256 m; m < 3; ++m) {
                w2s[m] = _w2(l, T - 8, 0);
                info[m] = 1 | (uint256(20_000) << 16);
            }
            h.score(T, w2s, info);
            uint256[8] memory after_ = _lanes();
            uint256 j = T % 8;
            for (uint256 i; i < 8; ++i) {
                uint256 sh = (j & 1) * 128;
                if (i == j >> 1) {
                    assertTrue((after_[i] >> sh) != (before[i] >> sh) || after_[i] != before[i], "lane T mod H moved");
                    assertEq(
                        (after_[i] >> (128 - sh)) & type(uint128).max,
                        (before[i] >> (128 - sh)) & type(uint128).max,
                        "its pair lane did not"
                    );
                } else {
                    assertEq(after_[i], before[i], "other words untouched");
                }
            }
        }
    }

    /// The shadow holds floor(ln E_j * 2^10) per lane (offset binary); the gate reads the min over lanes 0..H-1.
    function testFuzz_shadowIsTheMinOverHLanes(uint256 seed) public {
        int256 e;
        for (uint256 t; t < 40; ++t) {
            uint256 r = uint256(keccak256(abi.encode(seed, t)));
            uint256 den = 1 + r % 90_000;
            int256 num = int256((r >> 32) % (2 * den + 1)) - int256(den);
            e = h.eprocess(0, r % 8, num, den);
        }
        uint256 shadow = h.shadow(0);
        int256 mn = type(int256).max;
        for (uint256 j; j < 8; ++j) {
            (int256 logE,,) = h.lane(0, j);
            int256 s = Q.sat16(logE >> 14);
            assertEq(int256((shadow >> (16 * j)) & 0xffff) - 32_768, s, "shadow lane = floor(ln E * 2^10)");
            if (s < mn) mn = s;
        }
        assertEq(e, mn, "the returned eMin is the min over the H lanes");
        for (uint256 j = 8; j < 16; ++j) {
            assertEq((shadow >> (16 * j)) & 0xffff, 32_768, "lanes >= H are never written");
        }
    }

    /// Restored pin (v1.1's lane-invariant fuzz, on the v1.2 step): every lane stays a valid wealth process under
    /// bets built as `scoreV12` builds them (1 to 4 labels a tick, lanes anywhere on the wide grid, each scored as
    /// min(lane, 2^15), D44): lambda in [0, 1/2], A >= 1, and a step loses at most ln(1/2) (|d| <= 1, lambda <= 1/2), at
    /// most ln(0.55) when |d| <= 0.9.
    function testFuzz_lanesStayValidWealthProcesses(uint256 seed) public {
        for (uint256 t; t < 120; ++t) {
            uint256 r = uint256(keccak256(abi.encode(seed, t)));
            int256 num;
            uint256 den;
            uint256 n = 1 + r % 4;
            for (uint256 k; k < n; ++k) {
                uint256 rk = uint256(keccak256(abi.encode(r, k)));
                uint256 y = rk % (Q15 + 1);
                uint256 qc = _cap(_wideLane(rk >> 16));
                uint256 qp = _cap(_wideLane(rk >> 40));
                if (rk % 5 == 0) qp = _cap(qc + (rk >> 64) % 64); // near-ties
                num += int256(ForesightScore.loss10(y, qc)) - int256(ForesightScore.loss10(y, qp));
                den += 9 * (qc > qp ? qc - qp : qp - qc);
            }
            uint256 j = (r >> 8) % 8;
            (int256 before,,) = h.lane(0, j);
            h.eprocess(0, j, num, den);
            (int256 logE, uint256 lam, uint256 A) = h.lane(0, j);
            if (den == 0) {
                assertEq(logE, before, "no bet");
                continue;
            }
            assertGe(logE - before, LN_HALF_Q24 - 2, "a step loses at most ln(1/2) (floors: 2 ulps)");
            if (10 * (num < 0 ? uint256(-num) : uint256(num)) <= 9 * den) {
                assertGe(logE - before, LN_055_Q24 - 2, "|d| <= 0.9: at most ln(0.55) (floors: 2 ulps)");
            }
            assertLe(lam, uint256(1) << 23, "lambda <= 1/2");
            assertGe(A, Q24, "A >= 1");
        }
    }

    /// Restored pin: Q.ln1pQ24 (which the written-out series of `eprocessV12` equals, testFuzz_ln1pSeries_equalsQ)
    /// against floor(ln(1 + x) * 2^24) from 80-digit decimal arithmetic (Python `decimal`), x = X / 2^48, over the
    /// e-process range |x| <= 1/2. It is floored: never above the true value (conservative wealth).
    function test_ln1p_matchesHighPrecisionReference() public pure {
        int256[15] memory xs = [
            -int256(1 << 47),
            -126_663_739_519_795,
            -70_368_744_177_664,
            -56_294_995_342_131,
            -28_147_497_671_066,
            -28_147_497_671,
            -1,
            1,
            28_147_497_671,
            14_073_748_835_533,
            28_147_497_671_066,
            56_294_995_342_131,
            70_368_744_177_664,
            126_663_739_519_795,
            int256(1 << 47)
        ];
        int256[15] memory want = [
            int256(-11_629_080),
            -10_030_041,
            -4_826_505,
            -3_743_728,
            -1_767_657,
            -1678,
            -1,
            0,
            1677,
            818_563,
            1_599_039,
            3_058_848,
            3_743_727,
            6_233_802,
            6_802_575
        ];
        for (uint256 i; i < 15; ++i) {
            int256 got = Q.ln1pQ24(xs[i]);
            assertLe(got, want[i], "never above the true value");
            assertGe(got, want[i] - 1, "within one ulp");
        }
        assertEq(Q.ln1pQ24(0), 0);
    }

    /* --------------------------------------------------- growth --------------------------------------------------- */

    /// The published predictor strictly better at every tick (d = 1/2): every lane reaches E >= 10.
    function test_growsWhenThePublishedPredictorIsStrictlyBetter() public {
        int256 e;
        uint256 T;
        while (e << 14 < E_OPEN && T < 8 * 200) {
            e = h.eprocess(0, T % 8, 9000, 18_000);
            ++T;
        }
        assertGe(e << 14, E_OPEN, "min_j E_j >= 10");
        emit log_named_uint("ticks to E >= 10 on all 8 lanes at d = 1/2", T);
    }

    /// The published predictor strictly worse (d < 0): lambda stays at 0 and no wealth is made.
    function test_doesNotGrowWhenWorse() public {
        int256 e;
        for (uint256 T; T < 8 * 50; ++T) {
            e = h.eprocess(0, T % 8, -9000, 18_000);
        }
        assertLe(e, 0, "E <= 1");
        (, uint256 lam,) = h.lane(0, 3);
        assertEq(lam, 0);
    }

    /* ------------------------------------------- v1.1's ONS, unchanged ------------------------------------------- */

    struct Lane {
        int256 logE;
        int256 lam;
        int256 A;
    }

    /// v1.1's `eprocess` step (spec v1.1 4.4), transcribed with Q's helpers, on d = floor(2^24 num / den): the factor
    /// 1 + lambda d with ln(1 + x) floored, z = d / (1 + lambda d), A += z^2, lambda <- clip(lambda + c z / A, 0, 1/2).
    function _refStep(Lane memory l, int256 num, uint256 den) internal pure {
        int256 d = Q.floorDiv(num << 24, int256(den));
        if (d > int256(Q24)) d = int256(Q24);
        if (d < -int256(Q24)) d = -int256(Q24);
        int256 x48 = l.lam * d;
        l.logE += Q.ln1pQ24(x48);
        int256 z = Q.floorDiv(d << 24, int256(Q24) + (x48 >> 24));
        l.A += (z * z) >> 24;
        l.lam = Q.clamp(l.lam + Q.floorDiv(FR.ONS_C_Q24 * z, l.A), 0, FR.LAMBDA_MAX_Q24);
        if (l.logE > (int256(1) << 47) - 1) l.logE = (int256(1) << 47) - 1;
        if (l.logE < -(int256(1) << 47)) l.logE = -(int256(1) << 47);
        if (l.A > int256((uint256(1) << 56) - 1)) l.A = int256((uint256(1) << 56) - 1);
    }

    /// The assembly step equals the transcription lane by lane, and the shadow min equals Q.minLaneU16 (this pins the
    /// written-out ln(1 + x) series and shadow min of `eprocessV12`).
    function testFuzz_matchesTheOnsReference(uint256 seed) public {
        Lane[8] memory ref;
        for (uint256 j; j < 8; ++j) {
            ref[j].A = int256(Q24);
        }
        for (uint256 t; t < 60; ++t) {
            uint256 r = uint256(keccak256(abi.encode(seed, t)));
            uint256 j = r % 8;
            uint256 den = 1 + (r >> 8) % (4 * 9 * 32_768);
            int256 num = int256((r >> 40) % (2 * den + 1)) - int256(den);
            int256 e = h.eprocess(0, j, num, den);
            _refStep(ref[j], num, den);
            (int256 logE, uint256 lam, uint256 A) = h.lane(0, j);
            assertEq(logE, ref[j].logE, "ln E");
            assertEq(int256(lam), ref[j].lam, "lambda");
            assertEq(int256(A), ref[j].A, "A");
            assertEq(e, Q.minLaneU16(h.shadow(0), 8) - 32_768, "eMinQ10");
        }
    }

    /// The written-out series equals Q.ln1pQ24 over the e-process range |lambda d| <= 1/2.
    function testFuzz_ln1pSeries_equalsQ(int256 x48) public {
        x48 = bound(x48, -int256(1 << 47), int256(1 << 47));
        // One step from lambda = 1/2 with d = x48 / 2^47 gives ln E = ln1p(x48) exactly.
        uint256 lam = 1 << 23;
        uint256 lane0 = uint256(lam) << 48 | (uint256(Q24) << 72);
        h.setLanes(0, 0, lane0);
        int256 d = x48 >> 23; // lambda * d = x48 (up to the low bits)
        h.eprocess(0, 0, d, Q24);
        (int256 logE,,) = h.lane(0, 0);
        assertEq(logE, Q.ln1pQ24(int256(lam) * d));
    }

    /* ---------------------------------- Ville: an implementation check, not evidence --------------------------------- */

    /// Random-sign bets of synthetic magnitudes (three markets per tick, num and den computed as in `scoreV12`, the
    /// sign of num replaced by a fair coin): under this null each lane is a test martingale, so P(min_j E_j ever >= 10)
    /// <= 0.1 (Ville). 1,000 runs (fixed seeds) of 400 ticks at H = 8 must cross E >= 10 in at most 10% of runs.
    /// This checks the code against the bound. It is not validity evidence and is not cited as such (PREREG 7, RT2 S11).
    function test_ville_randomSignBets_1000runs_implementationCheckOnly() public {
        uint256 crossed;
        int256 best = type(int256).min;
        for (uint256 run; run < 1000; ++run) {
            (bool c, int256 mx) = h.villeRun(uint256(keccak256(abi.encode("ville", run))), 400);
            if (c) ++crossed;
            if (mx > best) best = mx;
        }
        emit log_named_uint("runs crossing E >= 10 (of 1,000)", crossed);
        emit log_named_int("largest min_j ln E_j seen (Q10)", best);
        assertLe(crossed, 100, "at most 10% (Ville)");
    }
}
