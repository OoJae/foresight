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

    /// @notice A Q24 forecast clamped to [0, 1] and stored as Q15 (half to even).
    function q15Clamped(int256 qQ24) internal pure returns (uint256) {
        if (qQ24 <= 0) return 0;
        if (qQ24 >= int256(Q24)) return 1 << 15;
        return uint256(rshift(qQ24, 9));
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
    /// below 2^-36 for |x| <= 0.45, the e-process range), then floored to Q24. Deterministic integer arithmetic, checked
    /// against a high-precision reference in test/reactive/Score.t.sol. No off-chain twin reproduces it yet: the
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
    /*         v1.2 library boundary (spec-v1.2 7.10): signatures frozen in M0; P2 owns the bodies                */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice A v1.2 stub was called before its body landed.
    error NotImplemented();

    /// @notice e^{-x} in Q24 for x >= 0 in Q24 (spec-v1.2 3.4): 0 from x >= 17 * 2^24; otherwise k = floor(x / LN2),
    /// r = (x - k LN2) << 24, Horner n = 10..1 in Q48, then rshift_halfEven(t, 24 + k).
    /// @dev M0 stub: reverts. Nothing in v1.1 calls it.
    function expNegQ24(uint256 xQ24) internal pure returns (uint256) {
        xQ24;
        revert NotImplemented();
    }

    /// @notice n / d, unsigned, rounded half to even (spec-v1.2 3.4), d > 0.
    /// @dev M0 stub: reverts. Nothing in v1.1 calls it.
    function udivHE(uint256 n, uint256 d) internal pure returns (uint256) {
        n;
        d;
        revert NotImplemented();
    }
}
