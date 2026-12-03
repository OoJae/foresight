// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

/// @title Q
/// @notice Fixed-point helpers for ForesightReactive, in the brain's conventions (docs/brain-api.md): two's-complement
/// lanes, sign-extended on read and saturated on write; every right shift and every division rounds half to even.
/// @dev All internal and pure; inlined into each caller. Nothing here can revert except on a zero divisor, which every
/// caller excludes.
library Q {
    uint256 internal constant Q24 = 1 << 24;

    /// @notice v / 2^s rounded half to even (arithmetic shift).
    function rshift(int256 v, uint256 s) internal pure returns (int256 q) {
        if (s == 0) return v;
        unchecked {
            q = v >> s; // floor
            int256 rem = v - (q << s); // in [0, 2^s)
            int256 half = int256(1) << (s - 1);
            if (rem > half || (rem == half && q & 1 == 1)) ++q;
        }
    }

    /// @notice n / d rounded half to even, d > 0.
    function div(int256 n, int256 d) internal pure returns (int256 q) {
        unchecked {
            q = n / d;
            int256 r = n % d;
            if (r < 0) {
                --q;
                r += d;
            }
            int256 twice = 2 * r;
            if (twice > d || (twice == d && q & 1 == 1)) ++q;
        }
    }

    /// @notice Floor division n / d, d > 0 (toward minus infinity).
    function floorDiv(int256 n, int256 d) internal pure returns (int256 q) {
        unchecked {
            q = n / d;
            if (n % d < 0) --q;
        }
    }

    function clamp(int256 v, int256 lo, int256 hi) internal pure returns (int256) {
        return v < lo ? lo : v > hi ? hi : v;
    }

    function sat16(int256 v) internal pure returns (int256) {
        return v < -32_768 ? int256(-32_768) : v > 32_767 ? int256(32_767) : v;
    }

    function sat32(int256 v) internal pure returns (int32) {
        return int32(v < type(int32).min ? type(int32).min : v > type(int32).max ? type(int32).max : v);
    }

    function sat24(int256 v) internal pure returns (int24) {
        return int24(v < type(int24).min ? type(int24).min : v > type(int24).max ? type(int24).max : v);
    }

    function satU32(int256 v) internal pure returns (uint32) {
        return uint32(uint256(v < 0 ? int256(0) : v > int256(uint256(type(uint32).max)) ? int256(uint256(type(uint32).max)) : v));
    }

    function max(int256 a, int256 b) internal pure returns (int256) {
        return a > b ? a : b;
    }

    function min(int256 a, int256 b) internal pure returns (int256) {
        return a < b ? a : b;
    }

    /// @notice Signed 16-bit lane i of a word.
    function lane16(uint256 w, uint256 i) internal pure returns (int256 v) {
        assembly ("memory-safe") {
            v := signextend(1, shr(mul(16, i), w))
        }
    }

    /// @notice Unsigned 16-bit lane i of a word.
    function ulane16(uint256 w, uint256 i) internal pure returns (uint256 v) {
        assembly ("memory-safe") {
            v := and(shr(mul(16, i), w), 0xffff)
        }
    }

    /// @notice Signed 32-bit lane i of a word.
    function lane32(uint256 w, uint256 i) internal pure returns (int256 v) {
        assembly ("memory-safe") {
            v := signextend(3, shr(mul(32, i), w))
        }
    }

    /// @notice Writes the low 16 bits of v into lane i (callers saturate first).
    function put16(uint256 w, uint256 i, int256 v) internal pure returns (uint256 out) {
        assembly ("memory-safe") {
            let sh := mul(16, i)
            out := or(and(w, not(shl(sh, 0xffff))), shl(sh, and(v, 0xffff)))
        }
    }

    /// @notice Utilization tba / tsa in Q24, rounded half to even; 0 when tsa = 0; saturates at 2^32 - 1.
    function uQ24(uint256 tsa, uint256 tba) internal pure returns (uint256) {
        if (tsa == 0) return 0;
        int256 u = div(int256(tba << 24), int256(tsa));
        return u > int256(uint256(type(uint32).max)) ? type(uint32).max : uint256(u);
    }

    /// @notice Q24 utilization to the uint16 Q15 of uHist and ring forecasts (half to even, saturating).
    function toQ15(uint256 uQ24_) internal pure returns (uint256 v) {
        v = uint256(rshift(int256(uQ24_), 9));
        if (v > 0xffff) v = 0xffff;
    }

    /// @notice Q24 utilization to the uint24 Q20 of the flow word (half to even, saturating at 16).
    function toQ20(uint256 uQ24_) internal pure returns (uint24) {
        uint256 v = uint256(rshift(int256(uQ24_), 4));
        return uint24(v > type(uint24).max ? type(uint24).max : v);
    }

    /// @notice A Q24 forecast clamped to [0, 1] and stored as Q15 (half to even): spec D24's lane rule as first
    /// written. No lane uses it since D43, D44 (every forecast lane, q*_FRZ at maturity included, is `q15Wide`; the
    /// chain cuts to 1 only the value it publishes and scores, `storeWad` and min(lane, 2^15)). It stays as the
    /// reference of the superseded clamp that the tests use as a witness.
    function q15Clamped(int256 qQ24) internal pure returns (uint256) {
        if (qQ24 <= 0) return 0;
        if (qQ24 >= int256(Q24)) return 1 << 15;
        return uint256(rshift(qQ24, 9));
    }

    /// @notice D43, D44 (spec-v1.2 2): a Q24 forecast on the lane grid, uint16 Q15 clamped to [0, 65,535], i.e.
    /// [0, 65,535 / 32,768] ~ [0, 2), rounded half to even before the upper clamp. Every committed forecast lane (CP1,
    /// CP2, CP3, ESN, LIN; CP1 and the published lane in BASELINE and TRIGGER), the mixed ENS lane 192 and q*_FRZ at
    /// maturity (D44) use it, so an expert above 1 is not capped at 1 before the mix (the float design's semantics).
    /// Labels stay in [0, 2^15]. Only the value that leaves the chain is cut to 1 (`storeWad`), and hop B scores that
    /// same value, min(lane, 2^15) (D44, `ForesightScore.labelV12`).
    function q15Wide(int256 qQ24) internal pure returns (uint256 v) {
        if (qQ24 <= 0) return 0;
        v = uint256(rshift(qQ24, 9));
        if (v > 0xffff) v = 0xffff;
    }

    /// @notice D43: the WAD a committed Q15 lane leaves the chain as (the q90 sent to ForecastStore, and the value the
    /// 2 pp materiality test compares): min(q15, 2^15) * 1e18 / 2^15, exact, in [0, 1e18]. Hop B scores the same
    /// min(q15, 2^15) (D44).
    function storeWad(uint256 q15) internal pure returns (uint256) {
        return (q15 > 32_768 ? 32_768 : q15) * 30_517_578_125_000;
    }

    /// @notice Low 64 bits of a word.
    function low64(uint256 v) internal pure returns (uint64) {
        return uint64(v);
    }

    /// @notice Calldata word i of `data`, or 0 past its end (never reverts).
    function word(bytes calldata data, uint256 i) internal pure returns (uint256 w) {
        if (data.length < (i + 1) * 32) return 0;
        assembly ("memory-safe") {
            w := calldataload(add(data.offset, mul(i, 32)))
        }
    }

    /// @notice ln(1 + x) for |x| <= 1/2, with x in Q48, returned in Q24 rounded down.
    /// @dev ln(1 + x) = 2 atanh(t), t = x / (2 + x), |t| <= 1/3; the odd series is summed in Q64 to t^23 (truncation
    /// below 2^-36 for |x| <= 1/2, the v1.2 e-process range: lambda <= 1/2, |d| <= 1), then floored to Q24. Deterministic integer arithmetic, checked
    /// against a high-precision reference in test/reactive/EProcess.t.sol. No off-chain twin reproduces it yet: the
    /// TypeScript twin covers the brain kernels only (docs/reviews/2026-12-review.md).
    function ln1pQ24(int256 xQ48) internal pure returns (int256 r) {
        assembly ("memory-safe") {
            let x := shl(16, xQ48) // Q64
            let t := sdiv(shl(64, x), add(shl(65, 1), x)) // Q64, truncated toward zero
            let t2 := sar(64, mul(t, t))
            let term := t
            let sum := t
            for { let k := 3 } lt(k, 24) { k := add(k, 2) } {
                term := sar(64, mul(term, t2))
                sum := add(sum, sdiv(term, k))
            }
            r := sar(40, shl(1, sum)) // floor
        }
    }

    /// @notice min over lanes 0..n-1 of a word of int16 lanes.
    function minLane16(uint256 w, uint256 n) internal pure returns (int256 mn) {
        assembly ("memory-safe") {
            mn := signextend(1, w)
            for { let k := 1 } lt(k, n) { k := add(k, 1) } {
                let v := signextend(1, shr(mul(16, k), w))
                if slt(v, mn) { mn := v }
            }
        }
    }

    /// @notice min over lanes 0..n-1 (n >= 1) of a word of uint16 lanes.
    function minLaneU16(uint256 w, uint256 n) internal pure returns (int256 mn) {
        assembly ("memory-safe") {
            mn := and(w, 0xffff)
            for { let k := 1 } lt(k, n) { k := add(k, 1) } {
                let v := and(shr(mul(16, k), w), 0xffff)
                if lt(v, mn) { mn := v }
            }
        }
    }

    /// @notice max over lanes 0..n-1 (n >= 1) of a word of uint16 lanes.
    function maxLaneU16(uint256 w, uint256 n) internal pure returns (uint256 mx) {
        assembly ("memory-safe") {
            mx := and(w, 0xffff)
            for { let k := 1 } lt(k, n) { k := add(k, 1) } {
                let v := and(shr(mul(16, k), w), 0xffff)
                if gt(v, mx) { mx := v }
            }
        }
    }

    /// @notice The word rotated right by k 16-bit lanes (lane k becomes lane 0), k < 16.
    function rotr16(uint256 w, uint256 k) internal pure returns (uint256 r) {
        assembly ("memory-safe") {
            let sh := mul(16, k)
            r := or(shr(sh, w), shl(sub(256, sh), w))
        }
    }

    /// @notice Signed 24-bit lane at bit offset o.
    function lane24(uint256 w, uint256 o) internal pure returns (int256 v) {
        assembly ("memory-safe") {
            v := signextend(2, shr(o, w))
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                      v1.2 library boundary (spec-v1.2 3.4, 7.10): the Hedge kernels                         */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev round(ln 2 * 2^24). It is 0.32 Q24 ulp above ln 2 * 2^24, which moves e^{-x} by at most 0.16 Q24 ulp.
    uint256 internal constant LN2_Q24 = 11_629_080;
    /// @dev 17 * 2^24: from here on expNegQ24 returns 0 (the true value is below 0.7 Q24 ulp).
    uint256 internal constant EXP_CUTOFF_Q24 = 285_212_672;

    /// @notice e^{-x} in Q24 for x >= 0 in Q24 (spec-v1.2 3.4), within 1 Q24 ulp of the true value. Pinned by
    /// test/reactive/Q.t.sol on test/vectors/q/expneg.json: 10,000 points, bit-exact against this integer algorithm
    /// and within 1 ulp of a 50-digit reference.
    /// - x >= 17 * 2^24 returns 0;
    /// - otherwise k = floor(x / LN2) with LN2 = 11,629,080, and r = (x - k LN2) << 24 (Q48, r < ln 2);
    /// - Horner from n = 10 down to 1: t <- 2^48 - floor(floor(r t / 2^48) / n), starting from t = 2^48;
    /// - returns rshift_halfEven(t, 24 + k).
    /// e(0) = 2^24 exactly, and the result is non-increasing in x. The Taylor truncation is below 2^-31.
    function expNegQ24(uint256 xQ24) internal pure returns (uint256 r) {
        assembly ("memory-safe") {
            if lt(xQ24, 285212672) {
                let k := div(xQ24, 11629080)
                let x := shl(24, sub(xQ24, mul(k, 11629080))) // r in Q48, below 0.6932 * 2^48
                let one := shl(48, 1)
                let t := sub(one, div(x, 10)) // n = 10 from t = 2^48: floor(r * 2^48 / 2^48) = r
                t := sub(one, div(shr(48, mul(x, t)), 9))
                t := sub(one, div(shr(48, mul(x, t)), 8))
                t := sub(one, div(shr(48, mul(x, t)), 7))
                t := sub(one, div(shr(48, mul(x, t)), 6))
                t := sub(one, div(shr(48, mul(x, t)), 5))
                t := sub(one, div(shr(48, mul(x, t)), 4))
                t := sub(one, div(shr(48, mul(x, t)), 3))
                t := sub(one, div(shr(48, mul(x, t)), 2))
                t := sub(one, shr(48, mul(x, t)))
                // rshift_halfEven(t, s) with s = 24 + k in [24, 48]
                let s := add(24, k)
                r := shr(s, t)
                let rem := sub(t, shl(s, r))
                let half := shl(sub(s, 1), 1)
                if or(gt(rem, half), and(eq(rem, half), and(r, 1))) { r := add(r, 1) }
            }
        }
    }

    /// @notice n / d, unsigned, rounded half to even (spec-v1.2 3.4). Reverts (Panic 0x12) when d = 0; every caller
    /// passes d > 0 (the mix's denominator is >= 32,768, the Hedge's is 327,680).
    function udivHE(uint256 n, uint256 d) internal pure returns (uint256 q) {
        q = n / d;
        unchecked {
            uint256 r = n - q * d;
            uint256 rest = d - r;
            if (r > rest || (r == rest && q & 1 == 1)) ++q;
        }
    }
}
