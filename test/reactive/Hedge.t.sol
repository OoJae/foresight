// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { Q } from "../../src/reactive/lib/Q.sol";
import { ForesightScore } from "../../src/reactive/lib/ForesightScore.sol";
import { ScoreHarness } from "./helpers/ScoreHarness.sol";
import { ScoreFixtures } from "./Score.t.sol";

/// @notice The per-market Hedge (spec-v1.2 3.4, 3.5, 7.4; build plan P2 `Hedge.t.sol`): `hedgeStep`, the cache, the
/// uniform init and `mixQ15`, against a plain-Solidity transcription of the spec's integer formulas below.
contract HedgeTest is ScoreFixtures {
    ScoreHarness internal h;
    int256 internal constant INT32_MIN = type(int32).min;
    uint256 internal constant LN2 = 11_629_080;

    function setUp() public {
        h = new ScoreHarness();
    }

    /* ---------------------------------------------- the reference ---------------------------------------------- */

    function _v(uint256 w, uint256 i) internal pure returns (int256) {
        return int256(int32(uint32(w >> (32 * i))));
    }

    function _m(uint256 w, uint256 i) internal pure returns (uint256) {
        return (w >> (160 + 16 * i)) & 0xffff;
    }

    /// rshift_halfEven(expNegQ24(-v), 9), with v >= 0 read as 0.
    function _refWeight(int256 v) internal pure returns (uint256 m) {
        uint256 e = Q.expNegQ24(v < 0 ? uint256(-v) : 0);
        m = e >> 9;
        uint256 rem = e & 511;
        if (rem > 256 || (rem == 256 && m % 2 == 1)) ++m;
    }

    function _refCache(uint256 w) internal pure returns (uint256 out) {
        out = w & ((uint256(1) << 160) - 1);
        for (uint256 i; i < 5; ++i) {
            out |= _refWeight(_v(w, i)) << (160 + 16 * i);
        }
    }

    /// spec 3.4: x_i = udivHE(beta (L_i - min L), 327,680); a_i = v_i - x_i; v_i' = max(a_i - max a, INT32_MIN).
    function _refStep(uint256 w, uint256[5] memory L, uint256 beta) internal pure returns (uint256 out) {
        uint256 lmin = type(uint256).max;
        for (uint256 i; i < 5; ++i) {
            if (L[i] < lmin) lmin = L[i];
        }
        int256[5] memory a;
        int256 mx = type(int256).min;
        for (uint256 i; i < 5; ++i) {
            a[i] = _v(w, i) - int256(Q.udivHE(beta * (L[i] - lmin), 327_680));
            if (a[i] > mx) mx = a[i];
        }
        for (uint256 i; i < 5; ++i) {
            int256 vi = a[i] - mx;
            if (vi < INT32_MIN) vi = INT32_MIN;
            out |= (uint256(vi) & 0xffffffff) << (32 * i);
        }
        out = _refCache(out);
    }

    function _pack(uint256[5] memory L) internal pure returns (uint256 lw) {
        for (uint256 i; i < 5; ++i) {
            lw |= L[i] << (32 * i);
        }
    }

    /// A normalised book (max v = 0, every v >= INT32_MIN) with a consistent cache, from a seed.
    function _book(uint256 seed) internal pure returns (uint256 w) {
        uint256 lead = seed % 5;
        for (uint256 i; i < 5; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            int256 v;
            if (i != lead) {
                // a mix of tiny (Hedge at beta = 1/81), moderate and saturated log-weights
                uint256 k = r % 4;
                v = k == 0
                    ? -int256(r >> 8) % 4096
                    : k == 1 ? -int256(r >> 8) % (8 << 24) : k == 2 ? -int256((r >> 8) % (uint256(1) << 31)) : INT32_MIN;
            }
            w |= (uint256(v) & 0xffffffff) << (32 * i);
        }
        w = _refCache(w);
    }

    function _losses(uint256 seed) internal pure returns (uint256[5] memory L) {
        for (uint256 i; i < 5; ++i) {
            L[i] = uint256(keccak256(abi.encode(seed, "L", i))) % (9 * 32_768 + 1);
        }
    }

    /* ------------------------------------------------- init and cache ------------------------------------------------ */

    function test_hedgeInit_isUniform() public view {
        uint256 w = h.hedgeInit();
        for (uint256 i; i < 5; ++i) {
            assertEq(_v(w, i), 0, "v_i = 0");
            assertEq(_m(w, i), 32_768, "m_i = 32,768");
        }
        assertEq(w >> 240, 0, "spare bits 0");
        assertEq(w, h.hedgeRebuildCache(0), "the cache of the all-zero book");
        assertEq(w, ForesightScore.HEDGE_INIT);
    }

    function test_cache_knownValues() public view {
        int256[5] memory v = [int256(0), -int256(LN2), -2 * int256(LN2), INT32_MIN, 5];
        uint256 w;
        for (uint256 i; i < 5; ++i) {
            w |= (uint256(v[i]) & 0xffffffff) << (32 * i);
        }
        uint256 c = h.hedgeRebuildCache(w | (uint256(0xbeef) << 240) | (uint256(0x1234) << 160));
        assertEq(_m(c, 0), 32_768, "e^0");
        assertEq(_m(c, 1), 16_384, "e^-ln2 = 1/2 exactly");
        assertEq(_m(c, 2), 8192, "e^-2 ln2 = 1/4 exactly");
        assertEq(_m(c, 3), 0, "the INT32_MIN floor weighs 0");
        assertEq(_m(c, 4), 32_768, "a positive v reads as 0");
        assertEq(c & ((uint256(1) << 160) - 1), w, "log-weights kept");
        assertEq(c >> 240, 0, "spare bits cleared");
    }

    /// cache = rshift_halfEven(expNegQ24(-v), 9) on every lane, including the lanes near ties and the cutoff.
    function testFuzz_cache_isRshiftHalfEvenOfExpNeg(uint256 seed) public view {
        uint256 w;
        for (uint256 i; i < 5; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            int256 v = r % 3 == 0 ? -int256((r >> 8) % (18 << 24)) : -int256((r >> 8) % (uint256(1) << 31));
            if (r % 7 == 0) v = -int256(285_212_672) + int256((r >> 40) % 5) - 2; // the cutoff +- 2
            w |= (uint256(v) & 0xffffffff) << (32 * i);
        }
        assertEq(h.hedgeRebuildCache(w), _refCache(w));
    }

    /// Exhaustive near the boundaries where the two roundings (by 24 + k, then by 9) are most delicate.
    function test_cache_boundariesExhaustive() public view {
        for (uint256 k; k <= 25; ++k) {
            for (uint256 d; d < 5; ++d) {
                uint256 x = k * LN2 + d;
                x = x >= 2 ? x - 2 : x;
                uint256 w = (uint256(-int256(x)) & 0xffffffff);
                assertEq(_m(h.hedgeRebuildCache(w), 0), _refWeight(-int256(x)));
            }
        }
    }

    /* ---------------------------------------------------- update ---------------------------------------------------- */

    /// The assembly equals the spec transcription, and max v = 0 after every update (20 chained updates per run).
    function testFuzz_hedgeStep_matchesSpec_maxVZeroAfterEveryUpdate(uint256 seed, uint256 beta) public view {
        beta = bound(beta, 0, (uint256(256) << 24) - 1);
        uint256 w = _book(seed);
        for (uint256 t; t < 20; ++t) {
            uint256[5] memory L = _losses(uint256(keccak256(abi.encode(seed, t))));
            uint256 got = h.hedgeStep(w, _pack(L), beta);
            assertEq(got, _refStep(w, L, beta), "spec 3.4");
            int256 mx = type(int256).min;
            uint256 top;
            for (uint256 i; i < 5; ++i) {
                int256 vi = _v(got, i);
                assertGe(vi, INT32_MIN);
                assertLe(vi, 0);
                if (vi > mx) {
                    mx = vi;
                    top = i;
                }
            }
            assertEq(mx, 0, "max v = 0");
            assertEq(_m(got, top), 32_768, "the max lane weighs exactly 32,768");
            w = got;
        }
    }

    function testFuzz_equalLosses_leaveTheBookUnchanged(uint256 seed, uint256 loss, uint256 beta) public view {
        loss = bound(loss, 0, 9 * 32_768);
        beta = bound(beta, 0, (uint256(256) << 24) - 1);
        uint256 w = _book(seed);
        uint256[5] memory L = [loss, loss, loss, loss, loss];
        assertEq(h.hedgeStep(w, _pack(L), beta), w);
    }

    function testFuzz_betaZero_isANoOp(uint256 seed) public view {
        uint256 w = _book(seed);
        assertEq(h.hedgeStep(w, _pack(_losses(seed)), 0), w);
    }

    /// The expert with the strictly smallest loss gains against every other (its share of the mix does not fall,
    /// and its log-weight lead grows by x_j > 0 whenever beta (L_j - L_min) rounds to at least one Q24 ulp).
    function testFuzz_bestExpertGains(uint256 seed, uint256 best) public view {
        best = best % 5;
        uint256 w = _book(seed);
        uint256[5] memory L = _losses(seed);
        for (uint256 i; i < 5; ++i) {
            if (i != best && L[i] <= 1000) L[i] = 1001;
        }
        L[best] = 1000;
        uint256 got = h.hedgeStep(w, _pack(L), BETA);
        for (uint256 j; j < 5; ++j) {
            if (j == best) continue;
            int256 leadBefore = _v(w, best) - _v(w, j);
            int256 leadAfter = _v(got, best) - _v(got, j);
            if (_v(got, j) > INT32_MIN) assertGt(leadAfter, leadBefore, "the lead grows");
        }
        uint256 sumBefore;
        uint256 sumAfter;
        for (uint256 i; i < 5; ++i) {
            sumBefore += _m(w, i);
            sumAfter += _m(got, i);
        }
        // share_after >= share_before, up to 2 Q15 ulps of cache rounding
        assertGe((_m(got, best) + 2) * sumBefore, _m(w, best) * sumAfter, "its share does not fall");
    }

    function test_hugeLoss_saturatesAtInt32Min() public view {
        uint256 beta = (uint256(256) << 24) - 1;
        uint256 w = h.hedgeInit();
        uint256[5] memory L = [uint256(0), 0, 9 * 32_768, 0, 0];
        for (uint256 t; t < 3; ++t) {
            w = h.hedgeStep(w, _pack(L), beta);
            assertEq(_v(w, 2), INT32_MIN, "floored at INT32_MIN (e^-128)");
            assertEq(_m(w, 2), 0);
            assertEq(_v(w, 0), 0);
            assertEq(_m(w, 0), 32_768);
        }
        // It can come back: a loss on every other expert lifts it off the floor.
        uint256[5] memory back = [uint256(9 * 32_768), 9 * 32_768, 0, 9 * 32_768, 9 * 32_768];
        w = h.hedgeStep(w, _pack(back), beta);
        assertEq(_v(w, 2), 0, "now the leader");
    }

    /// At the shipped beta = 1/81 a single label moves the book by about 1e-5 nats (spec 3.2, [A 3.2]).
    function test_shippedBeta_movesByUlpsNotNats() public view {
        uint256[5] memory L = [uint256(1000), 2000, 3000, 4000, 5000];
        uint256 w = h.hedgeStep(h.hedgeInit(), _pack(L), BETA);
        assertEq(_v(w, 0), 0);
        assertEq(_v(w, 1), -int256(Q.udivHE(BETA * 1000, 327_680)), "beta * 1000 / 327,680 = 632 Q24 ulps");
        assertEq(_v(w, 1), -632);
        assertEq(_m(w, 1), 32_767, "e^-3.8e-5 * 2^15");
    }

    /* ------------------------------------------------------ mix ----------------------------------------------------- */

    function _refMix(uint256 w, uint256[5] memory q, int256 theta) internal pure returns (uint256) {
        uint256 num;
        uint256 den;
        for (uint256 i; i < 5; ++i) {
            num += _m(w, i) * q[i];
            den += _m(w, i);
        }
        if (den == 0) {
            num = q[0] + q[1] + q[2] + q[3] + q[4];
            den = 5;
        }
        // D43: the committed lane grid, written out (half to even, then [0, 65,535]).
        int256 v = int256(Q.udivHE(num << 9, den)) + theta;
        if (v <= 0) return 0;
        v = Q.rshift(v, 9);
        return v > 0xffff ? 0xffff : uint256(v);
    }

    function _expertWord(uint256[5] memory q) internal pure returns (uint256) {
        // [CP1, CP2, CP3, ESN, LIN] -> lanes 208, 80, 96, 144, 224; the other lanes carry noise the mix must ignore.
        return (q[0] << FR.LANE_CP1) | (q[1] << FR.LANE_CP2) | (q[2] << FR.LANE_CP3) | (q[3] << FR.LANE_ESN)
            | (q[4] << FR.LANE_LIN) | (uint256(0xffff) << FR.LANE_PUB) | (uint256(0xabcd) << FR.LANE_FRZ) | 0x1234;
    }

    /// mixQ15 = q15Wide(udivHE((sum m_i q_i) << 9, sum m_i) + theta_ENS), the rounded dot product on the D43 lane grid
    /// ([0, 65,535] in Q15), for expert lanes anywhere in [0, 65,535] (a committed lane may exceed 1 since D43).
    function testFuzz_mix_isTheRoundedDotProductPlusTheta(uint256 seed, int256 theta) public view {
        theta = bound(theta, FR.THETA_LO_Q24, FR.THETA_HI_Q24);
        uint256 w = _book(seed);
        uint256[5] memory q;
        for (uint256 i; i < 5; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, "q", i)));
            // a third of the lanes near or above 1, the rest anywhere on the grid
            q[i] = r % 3 == 0 ? Q15 - 2048 + (r >> 8) % 4096 : (r >> 8) % 0x10000;
        }
        assertEq(h.mix(w, _expertWord(q), theta), _refMix(w, q, theta));
    }

    /// D43: the mix is clamped to the committed lane grid [0, 65,535], not to [0, 1]: experts at exactly 1 with a
    /// positive theta_ENS give more than 1; experts above 1 with a negative theta_ENS can stay at or above 1 (the locked
    /// market of D-9), which the v1.2 clamp at 1 turned into a miss. The mix reads the raw lanes; only hop B's scoring
    /// reads them as min(lane, 2^15) (D44).
    function test_mix_uniformIsTheAverage_andClamps() public view {
        uint256 u = h.hedgeInit();
        uint256[5] memory q = [uint256(10_000), 20_000, 30_000, 12_000, 14_000];
        // (86,000 / 5) = 17,200 exactly
        assertEq(h.mix(u, _expertWord(q), 0), 17_200);
        assertEq(h.mix(u, _expertWord(q), 512), 17_201, "theta 512 Q24 = one Q15 ulp");
        uint256[5] memory zero;
        assertEq(h.mix(u, _expertWord(zero), FR.THETA_LO_Q24), 0, "clamped at 0");
        uint256[5] memory one = [Q15, Q15, Q15, Q15, Q15];
        // 2^15 + rshift_halfEven(5,033,165, 9) = 32,768 + 9,830 = 42,598: no longer cut to 1
        assertEq(h.mix(u, _expertWord(one), FR.THETA_HI_Q24), 42_598, "not clamped at 1 (D43)");
        uint256[5] memory top = [uint256(0xffff), 0xffff, 0xffff, 0xffff, 0xffff];
        assertEq(h.mix(u, _expertWord(top), FR.THETA_HI_Q24), 0xffff, "clamped at 65,535");
        assertEq(h.mix(u, _expertWord(top), 0), 0xffff, "the top of the grid is exact");
        // The D-9 case: experts committed above 1 (u = 1 plus a positive offset), theta_ENS slightly negative.
        uint256[5] memory locked = [uint256(34_406), 34_406, 34_406, 34_406, 34_406];
        int256 tEns = -167_772; // -0.01
        assertEq(h.mix(u, _expertWord(locked), tEns), 34_078, "stays above 1: the locked label is covered");
        assertLt(Q.q15Clamped(int256(Q15 << 9) + tEns), Q15, "the v1.2 clamp (experts cut to 1 first) missed it");
        assertEq(h.mix(0, _expertWord(q), 0), 17_200, "an all-zero cache reads as the uniform book");
    }

    function test_mix_followsTheWeights() public view {
        // CP1 alone (every other lane at the INT32_MIN floor, weight 0).
        uint256 w;
        for (uint256 i = 1; i < 5; ++i) {
            w |= (uint256(INT32_MIN) & 0xffffffff) << (32 * i);
        }
        w = h.hedgeRebuildCache(w);
        uint256[5] memory q = [uint256(25_000), 1, 2, 3, 4];
        assertEq(h.mix(w, _expertWord(q), 0), 25_000);
        assertEq(h.mix(w, _expertWord(q), -512 * 1000), 24_000);
    }

    /* ------------------------------------------- the label path uses it ------------------------------------------- */

    /// `labelV12` updates hx exactly as `hedgeStep` on the losses of the committed lanes [CP1, CP2, CP3, ESN, LIN],
    /// each scored as min(lane, 2^15) (D44: the store value).
    function testFuzz_labelUpdatesTheBookAsHedgeStep(uint256 seed, uint256 y) public {
        y = bound(y, 0, Q15);
        Lanes memory l;
        uint256 r = uint256(keccak256(abi.encode(seed)));
        // Every lane on the wide grid [0, 65,535] (a third near 1); y <= 2^15.
        l.pub = _wideLane(r);
        l.cp1 = _wideLane(r >> 24);
        l.cp2 = _wideLane(r >> 48);
        l.cp3 = _wideLane(r >> 72);
        l.esn = _wideLane(r >> 96);
        l.lin = _wideLane(r >> 120);
        l.frz = _wideLane(r >> 144);
        uint256 w = _book(seed);
        h.setHx(2, w);
        (,, uint256 got,) = h.label(2, _w2(l, 1, 0), y, true);
        uint256[5] memory L = [
            h.loss10(y, _cap(l.cp1)),
            h.loss10(y, _cap(l.cp2)),
            h.loss10(y, _cap(l.cp3)),
            h.loss10(y, _cap(l.esn)),
            h.loss10(y, _cap(l.lin))
        ];
        assertEq(got, _refStep(w, L, BETA));
        assertEq(h.hx(2), got);
    }
}
