// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";

import { ReferenceBrain as R } from "../../src/brain/ReferenceBrain.sol";
import { ForesightBrain } from "../../src/brain/ForesightBrain.sol";
import { BRAIN_SEED } from "../../src/brain/BrainSeed.sol";

/// @notice The brain's rules, stated as tests against ReferenceBrain (the readable specification). Every revert and
/// every special case is also checked on ForesightBrain, so the two cannot disagree on them either.
contract ReferenceBrainTest is Test {
    int256 internal constant Q24 = 1 << 24;
    uint256 internal constant WAD = 1e18;

    // ---- seed and reservoir -----------------------------------------------------------------------------------------

    function test_seed_isSharedByBothLibraries() public pure {
        assertEq(R.seed(), BRAIN_SEED);
        assertEq(ForesightBrain.seed(), BRAIN_SEED);
    }

    function test_reservoir_matchesTwin() public view {
        string memory json = vm.readFile("test/vectors/brain/reservoir.json");
        assertEq(vm.parseJsonBytes32(json, ".seed"), BRAIN_SEED, "reservoir.json is for another seed");
        uint256[] memory cols = vm.parseJsonUintArray(json, ".cols");
        bool[] memory negative = vm.parseJsonBoolArray(json, ".negative");
        uint256[] memory inputs = vm.parseJsonUintArray(json, ".inputs");
        bool[] memory inputNegative = vm.parseJsonBoolArray(json, ".inputNegative");
        int256[] memory bias = vm.parseJsonIntArray(json, ".bias");
        for (uint256 r; r < R.N; ++r) {
            R.Row memory row = R.reservoirRow(BRAIN_SEED, r);
            for (uint256 k; k < R.K; ++k) {
                assertEq(row.cols[k], cols[r * R.K + k], "column");
                assertEq(row.negative[k], negative[r * R.K + k], "sign");
            }
            for (uint256 j; j < R.K_IN; ++j) {
                assertEq(row.inputs[j], inputs[r * R.K_IN + j], "input lane");
                assertEq(row.inputNegative[j], inputNegative[r * R.K_IN + j], "input sign");
            }
            assertEq(row.bias, bias[r], "bias");
        }
    }

    /// @dev Distinct columns and inputs, bias in {-1, 0, 1}, and ||W||_inf <= 0.9, for several seeds.
    function test_reservoir_rowsAreWellFormedForAnySeed() public pure {
        bytes32[4] memory seeds = [BRAIN_SEED, bytes32(0), keccak256("another seed"), bytes32(type(uint256).max)];
        for (uint256 s; s < seeds.length; ++s) {
            for (uint256 r; r < R.N; ++r) {
                R.Row memory row = R.reservoirRow(seeds[s], r);
                for (uint256 a; a < R.K; ++a) {
                    assertLt(row.cols[a], R.N);
                    for (uint256 b = a + 1; b < R.K; ++b) {
                        assertTrue(row.cols[a] != row.cols[b], "repeated column");
                    }
                }
                assertLt(row.inputs[0], R.E_LANES);
                assertLt(row.inputs[1], R.E_LANES);
                assertTrue(row.inputs[0] != row.inputs[1], "repeated input");
                assertTrue(row.bias >= -1 && row.bias <= 1);
            }
        }
        // every row has exactly K weights of magnitude 3686 / 2^14
        assertLe(int256(R.K) * R.W_REC_Q14 * 10, 9 * R.ONE_Q14, "||W||_inf > 0.9");
    }

    /// @dev The preimage is abi.encode(seed, string tag, r, k): 192 bytes, the tag as a dynamic string.
    function test_reservoir_slotHashPreimageLayout() public pure {
        bytes memory expected = bytes.concat(
            BRAIN_SEED, bytes32(uint256(0x80)), bytes32(uint256(7)), bytes32(uint256(3)), bytes32(uint256(1)), bytes32("W")
        );
        assertEq(abi.encode(BRAIN_SEED, "W", uint256(7), uint256(3)), expected);
        uint256 h = uint256(keccak256(expected));
        R.Row memory row = R.reservoirRow(BRAIN_SEED, 7);
        // slot 3 may have been probed past earlier slots; when it was not, the column is the low 5 bits
        bool probed = false;
        for (uint256 k; k < 3; ++k) {
            if (row.cols[k] == h % 32) probed = true;
        }
        if (!probed) assertEq(row.cols[3], h % 32);
        assertEq(row.negative[3], h >> 255 == 1);
    }

    // ---- rounding ---------------------------------------------------------------------------------------------------

    function test_rshiftHalfEven_tiesGoToEven() public pure {
        assertEq(R.rshiftHalfEven(1, 1), 0); //  0.5 ->  0
        assertEq(R.rshiftHalfEven(3, 1), 2); //  1.5 ->  2
        assertEq(R.rshiftHalfEven(5, 1), 2); //  2.5 ->  2
        assertEq(R.rshiftHalfEven(-1, 1), 0); // -0.5 ->  0
        assertEq(R.rshiftHalfEven(-3, 1), -2); // -1.5 -> -2
        assertEq(R.rshiftHalfEven(-5, 1), -2); // -2.5 -> -2
        assertEq(R.rshiftHalfEven(6, 2), 2); //  1.5 ->  2
        assertEq(R.rshiftHalfEven(-6, 2), -2); // -1.5 -> -2
        assertEq(R.rshiftHalfEven(7, 2), 2); //  1.75 -> 2
        assertEq(R.rshiftHalfEven(-7, 2), -2); // -1.75 -> -2
        assertEq(R.rshiftHalfEven(5, 2), 1); //  1.25 -> 1
    }

    function test_divHalfEven_tiesGoToEven() public pure {
        assertEq(R.divHalfEven(1, 2), 0);
        assertEq(R.divHalfEven(3, 2), 2);
        assertEq(R.divHalfEven(-3, 2), -2);
        assertEq(R.divHalfEven(-5, 2), -2);
        assertEq(R.divHalfEven(7, 3), 2); // 2.33
        assertEq(R.divHalfEven(-8, 3), -3); // -2.67
        assertEq(R.divHalfEven(25, 10), 2);
        assertEq(R.divHalfEven(35, 10), 4);
        assertEq(R.divHalfEven(0, 7), 0);
    }

    // ---- activation -------------------------------------------------------------------------------------------------

    function test_rtanh_matchesTheRationalFormula() public pure {
        assertEq(R.rtanhQ14(0), 0);
        assertEq(R.rtanhQ14(1 << 27), 7632); // p = 0.5: 0.5 * 27.25 / 29.25 = 0.465812 -> 7631.86
        assertEq(R.rtanhQ14(1 << 28), 12_743); // p = 1: 28 / 36 -> 12743.11
        assertEq(R.rtanhQ14(-(1 << 28)), -12_743);
    }

    function test_rtanh_isExactlyOneFromThreeOn() public pure {
        assertEq(R.rtanhQ14(3 << 28), 1 << 14);
        assertEq(R.rtanhQ14((3 << 28) - 1), 1 << 14);
        assertEq(R.rtanhQ14(5 << 28), 1 << 14);
        assertEq(R.rtanhQ14(-(3 << 28)), -(1 << 14));
        assertEq(R.rtanhQ14(type(int128).min), -(1 << 14));
    }

    function testFuzz_rtanh_isOddMonotoneAndBounded(int256 p, int256 q) public pure {
        p = bound(p, -(10 << 28), 10 << 28);
        q = bound(q, -(10 << 28), 10 << 28);
        int256 ap = R.rtanhQ14(p);
        assertEq(R.rtanhQ14(-p), -ap, "odd");
        assertLe(ap < 0 ? -ap : ap, 1 << 14, "bounded");
        if (p <= q) assertLe(ap, R.rtanhQ14(q), "monotone");
        // slope <= 1: |rtanh(p) - rtanh(q)| <= |p - q| (in Q14 units, plus one rounding ulp)
        int256 dp = (p > q ? p - q : q - p) >> 14;
        int256 da = ap - R.rtanhQ14(q);
        assertLe(da < 0 ? -da : da, dp + 1, "slope");
    }

    // ---- step -------------------------------------------------------------------------------------------------------

    function test_step_revertsOnInvalidLeakShift() public {
        uint256[2] memory x;
        uint256[3] memory bad = [uint256(0), 3, type(uint256).max];
        for (uint256 i; i < bad.length; ++i) {
            vm.expectRevert(abi.encodeWithSelector(R.InvalidLeakShift.selector, bad[i]));
            R.step(x, 0, bad[i]);
            vm.expectRevert(abi.encodeWithSelector(ForesightBrain.InvalidLeakShift.selector, bad[i]));
            ForesightBrain.step(x, 0, bad[i]);
        }
    }

    function test_step_fromRestWithNoInputMovesTowardBias() public pure {
        uint256[2] memory x = R.step([uint256(0), uint256(0)], 0, 1);
        for (uint256 r; r < R.N; ++r) {
            // p = b = +-1638 / 2^14; rtanh(p) = +-0.099682 = +-1633.16 / 2^14; leak 1/2: +-816.58, rounded once: +-817.
            // (Rounding rtanh first would give 1633, then a tie at 816.5: the single rounding avoids that bias.)
            assertEq(R.xLane(x, r), R.reservoirRow(BRAIN_SEED, r).bias * 817);
        }
    }

    function test_step_ignoresEventBitsAboveLane7() public pure {
        uint256[2] memory x = [uint256(0x1234_5678_9abc), uint256(0xfedc_ba98)];
        uint256 e = 0x0400_0800_f000_0100;
        uint256[2] memory a = R.step(x, e, 2);
        uint256[2] memory b = R.step(x, e | (type(uint256).max << 128), 2);
        assertEq(a[0], b[0]);
        assertEq(a[1], b[1]);
    }

    /// @dev The echo-state property in fixed point: ||step(a) - step(b)||_inf <= 0.975 ||a - b||_inf + 1.5 ulp.
    function testFuzz_step_isContraction(uint256 a0, uint256 a1, uint256 b0, uint256 b1, uint256 e, bool slow)
        public
        pure
    {
        uint256 s = slow ? 2 : 1;
        uint256[2] memory a = [a0, a1];
        uint256[2] memory b = [b0, b1];
        uint256 before = _distance(a, b);
        uint256 afterStep = _distance(R.step(a, e, s), R.step(b, e, s));
        assertLe(afterStep * 1000, before * 975 + 1500);
    }

    // ---- readout ----------------------------------------------------------------------------------------------------

    function test_predict_handExample() public pure {
        uint256[6] memory w;
        w[0] = R.putLane32(0, 0, 1 << 23); // 0.5 on x0
        w[4] = R.putLane32(0, 0, 1_677_722); // 0.1 on f0
        w[5] = R.putLane32(0, 2, 1 << 22); // bias 0.25
        // x0 = 1.0, f0 = 2.0: q = 0.5 + 0.2 + 0.25 = 0.95 (0.1 is 1677722 / 2^24)
        assertEq(R.predict(w, [uint256(16_384), 0], 8192), 15_938_356);
    }

    function test_predict_roundsHalfToEven() public pure {
        uint256[6] memory w;
        w[0] = 1; // one ulp on x0
        assertEq(R.predict(w, [uint256(8192), 0], 0), 0); // 0.5 ulp -> 0
        assertEq(R.predict(w, [uint256(3 * 8192), 0], 0), 2); // 1.5 ulp -> 2
        assertEq(R.predict(w, [uint256(uint16(int16(-8192))), 0], 0), 0); // -0.5 -> 0
        assertEq(R.predict(w, [uint256(uint16(int16(-3 * 8192))), 0], 0), -2); // -1.5 -> -2
    }

    // ---- NLMS -------------------------------------------------------------------------------------------------------

    /// @dev z = [x0 = 1, 0..., 1]: |z|^2 + eps = 2.0625; eta = 0.04 (671089 in Q24).
    /// y >= q: dw = 0.04 * 0.9 / 2.0625 = 292838.84 ulp -> 292839. y < q: -0.04 * 0.1 / 2.0625 -> -32537.65 -> -32538.
    function test_update_handExample() public pure {
        uint256[6] memory w;
        uint256[6] memory up = R.update(w, [uint256(16_384), 0], 0, Q24, 0, 671_089);
        assertEq(R.lane32(up[0], 0), 292_839);
        assertEq(R.lane32(up[5], 2), 292_839, "bias lane (z = 1) moves the same way");
        uint256[6] memory down = R.update(w, [uint256(16_384), 0], 0, 0, Q24, 671_089);
        assertEq(R.lane32(down[0], 0), -32_538);
    }

    function test_update_revertsWhenEtaAboveOne() public {
        uint256[6] memory w;
        uint256[2] memory x;
        uint256 eta = (1 << 24) + 1;
        vm.expectRevert(abi.encodeWithSelector(R.EtaTooLarge.selector, eta));
        R.update(w, x, 0, 0, 0, eta);
        vm.expectRevert(abi.encodeWithSelector(ForesightBrain.EtaTooLarge.selector, eta | R.FREEZE_BIAS));
        ForesightBrain.update(w, x, 0, 0, 0, eta | R.FREEZE_BIAS);
        uint256[2] memory v;
        vm.expectRevert(abi.encodeWithSelector(ForesightBrain.EtaTooLarge.selector, eta));
        ForesightBrain.updateLin(v, 0, 0, 0, eta);
        vm.expectRevert(abi.encodeWithSelector(R.EtaTooLarge.selector, uint256(1 << 254)));
        R.updateLin(v, 0, 0, 0, 1 << 254);
    }

    function test_update_acceptsEtaOfExactlyOne() public pure {
        uint256[6] memory w;
        R.update(w, [uint256(1), 0], 0, Q24, 0, (1 << 24) | R.FREEZE_BIAS);
        ForesightBrain.update(w, [uint256(1), 0], 0, Q24, 0, 1 << 24);
    }

    function test_update_frozenBiasKeepsItsBits() public pure {
        uint256[6] memory w;
        w[5] = R.putLane32(0xabcd << 100, 2, 99 << 24); // bias 99.0 (outside +-8) and a sentinel in lanes 43..47
        uint256[6] memory frozen = R.update(w, [uint256(16_384), 0], 0, Q24, 0, (1 << 24) | R.FREEZE_BIAS);
        assertEq(R.lane32(frozen[5], 2), 99 << 24, "frozen bias untouched, not even clipped");
        assertEq(frozen[5] >> 96, w[5] >> 96, "unused lanes kept");
        uint256[6] memory live = R.update(w, [uint256(16_384), 0], 0, Q24, 0, 1 << 24);
        assertEq(R.lane32(live[5], 2), R.WEIGHT_CLIP, "live bias is updated and clipped");
        assertEq(live[5] >> 96, w[5] >> 96, "unused lanes kept");
        assertEq(keccak256(abi.encode(ForesightBrain.update(w, [uint256(16_384), 0], 0, Q24, 0, (1 << 24) | R.FREEZE_BIAS))), keccak256(abi.encode(frozen)));
    }

    function test_updateLin_frozenBiasKeepsItsBits() public pure {
        uint256[2] memory v = [uint256(0), R.putLane32(0xbeef << 96, 2, -(42 << 24))];
        uint256[2] memory frozen = R.updateLin(v, 0, 0, Q24, (1 << 24) | R.FREEZE_BIAS);
        assertEq(frozen[1], v[1], "bias and unused lanes untouched");
        uint256[2] memory live = R.updateLin(v, 0, 0, Q24, 1 << 24);
        assertEq(R.lane32(live[1], 2), -R.WEIGHT_CLIP);
        assertEq(live[1] >> 96, v[1] >> 96);
    }

    function testFuzz_update_keepsWeightsWithinEight(uint256[6] memory w, uint256 x0, uint256 x1, uint256 f, int256 y, int256 q, uint256 eta)
        public
        pure
    {
        eta = bound(eta, 0, 1 << 24);
        uint256[6] memory next = R.update(w, [x0, x1], f, y, q, eta);
        for (uint256 i; i < R.D; ++i) {
            int256 wi = R.lane32(next[i / 8], i % 8);
            assertLe(wi, R.WEIGHT_CLIP);
            assertGe(wi, -R.WEIGHT_CLIP);
        }
        assertEq(next[5] >> 96, w[5] >> 96, "unused lanes kept");
    }

    /// @dev Starting inside +-8, every lane moves in the direction of g z_i, so the forecast for the same z moves toward
    /// the label's side: up when y >= q, down when y < q.
    function testFuzz_update_movesForecastTowardTheLabel(uint256 seedW, uint256 x0, uint256 x1, uint256 f, bool above, uint256 eta, bool freeze)
        public
        pure
    {
        uint256[6] memory w;
        for (uint256 i; i < R.D; ++i) {
            int256 wi = int256(uint256(keccak256(abi.encode(seedW, i))) % uint256(2 * R.WEIGHT_CLIP + 1)) - R.WEIGHT_CLIP;
            w[i / 8] = R.putLane32(w[i / 8], i % 8, wi);
        }
        eta = bound(eta, 0, 1 << 24) | (freeze ? R.FREEZE_BIAS : 0);
        int256 before = R.predict(w, [x0, x1], f);
        int256 afterUpdate = R.predict(R.update(w, [x0, x1], f, above ? Q24 : int256(0), above ? int256(0) : Q24, eta), [x0, x1], f);
        if (above) assertGe(afterUpdate, before);
        else assertLe(afterUpdate, before);
    }

    // ---- features ---------------------------------------------------------------------------------------------------

    function test_levelFeatures_edgeCases() public pure {
        _assertFeatures(0, -8192, 0);
        _assertFeatures(WAD / 2, 0, 2048); // f2 = 0.5
        _assertFeatures(0.996e18, 8126, 16_314); // -0.5 log2(0.004) = 3.98289
        _assertFeatures(0.999e18, 8176, 20_410); // -0.5 log2(0.001) = 4.98289
        _assertFeatures(WAD - (WAD >> 8), 8128, 16_384); // 1 - u = 2^-8: exactly 4.0
        _assertFeatures(WAD - (WAD >> 16), 8192, 32_767); // 1 - u = 2^-16: 8.0 saturates
        _assertFeatures(WAD - 1, 8192, 32_767);
        _assertFeatures(WAD, 8192, 32_767); // u = 1: f1 = 2.0 fits Q12
        _assertFeatures(type(uint256).max, 8192, 32_767); // clamped to u = 1
    }

    function testFuzz_levelFeatures_areMonotone(uint256 a, uint256 b) public pure {
        a = bound(a, 0, 1.1e18);
        b = bound(b, a, 1.1e18);
        (int256 f1a, int256 f2a) = R.levelFeatures(a);
        (int256 f1b, int256 f2b) = R.levelFeatures(b);
        assertLe(f1a, f1b);
        assertLe(f2a, f2b);
        assertGe(f2a, 0);
        assertLe(f2b, type(int16).max);
    }

    function test_log2_isExactOnPowersOfTwo() public pure {
        for (uint256 n; n < 256; n += 17) {
            assertEq(R.log2Q24(uint256(1) << n), int256(n << 24));
        }
        assertEq(R.log2Q24(3), 26_591_258); // log2(3) = 1.5849625 -> 26591258.23
        assertEq(R.msb(1), 0);
        assertEq(R.msb(type(uint256).max), 255);
    }

    // ---- helpers ----------------------------------------------------------------------------------------------------

    function _assertFeatures(uint256 u, int256 f1, int256 f2) internal pure {
        (int256 a, int256 b) = R.levelFeatures(u);
        assertEq(a, f1, "f1");
        assertEq(b, f2, "f2");
        (a, b) = ForesightBrain.levelFeatures(u);
        assertEq(a, f1, "brain f1");
        assertEq(b, f2, "brain f2");
    }

    function _distance(uint256[2] memory a, uint256[2] memory b) internal pure returns (uint256 d) {
        for (uint256 i; i < R.N; ++i) {
            int256 diff = R.xLane(a, i) - R.xLane(b, i);
            uint256 ad = uint256(diff < 0 ? -diff : diff);
            if (ad > d) d = ad;
        }
    }
}
