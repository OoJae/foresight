// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";

import { ReferenceBrain } from "../../src/brain/ReferenceBrain.sol";
import { ForesightBrain } from "../../src/brain/ForesightBrain.sol";
import { BRAIN_SEED } from "../../src/brain/BrainSeed.sol";

/// @notice twin == ReferenceBrain == ForesightBrain, bit for bit.
/// - The vector tests replay test/vectors/brain/*.json (written by twin/vectors.ts from the TypeScript twin): each
///   vector's calldata goes to both libraries, and both must return exactly the twin's bytes.
/// - The fuzz tests send the same random calldata to both libraries and require the same success flag and the same
///   return (or revert) bytes, including for invalid arguments.
contract DifferentialBrainTest is Test {
    uint256 internal constant FREEZE_BIAS = 1 << 255;
    uint256 internal constant ETA_MAX = 1 << 24;
    int256 internal constant Q24 = 1 << 24;

    // ---- twin vectors -----------------------------------------------------------------------------------------------

    function test_vectors_step_matchTwin() public view {
        assertGe(_replay("step.json", ReferenceBrain.step.selector), 600);
    }

    function test_vectors_predict_matchTwin() public view {
        assertGe(_replay("predict.json", ReferenceBrain.predict.selector), 400);
    }

    function test_vectors_update_matchTwin() public view {
        assertGe(_replay("update.json", ReferenceBrain.update.selector), 600);
    }

    function test_vectors_predictLin_matchTwin() public view {
        assertGe(_replay("predictLin.json", ReferenceBrain.predictLin.selector), 250);
    }

    function test_vectors_updateLin_matchTwin() public view {
        assertGe(_replay("updateLin.json", ReferenceBrain.updateLin.selector), 350);
    }

    function test_vectors_levelFeatures_matchTwin() public view {
        assertGe(_replay("levelFeatures.json", ReferenceBrain.levelFeatures.selector), 350);
    }

    // ---- fuzz: Reference == Brain -----------------------------------------------------------------------------------

    function testFuzz_step_referenceEqualsBrain(uint256 x0, uint256 x1, uint256 e, bool slow) public view {
        _same(abi.encodeWithSelector(ReferenceBrain.step.selector, [x0, x1], e, slow ? 2 : 1), true);
    }

    /// @dev Small states and inputs, where rtanh is not saturated and rounding ties are frequent.
    function testFuzz_step_referenceEqualsBrainNearZero(uint256 seed, bool slow) public view {
        uint256[2] memory x;
        uint256 e;
        for (uint256 i; i < 32; ++i) {
            int256 v = int256(uint256(keccak256(abi.encode(seed, i))) % 4097) - 2048;
            x[i / 16] |= uint256(uint16(int16(v))) << (16 * (i % 16));
        }
        for (uint256 j; j < 8; ++j) {
            int256 v = int256(uint256(keccak256(abi.encode(seed, "e", j))) % 1025) - 512;
            e |= uint256(uint16(int16(v))) << (16 * j);
        }
        _same(abi.encodeWithSelector(ReferenceBrain.step.selector, x, e, slow ? 2 : 1), true);
    }

    function testFuzz_step_anyLeakShiftBehavesTheSame(uint256 x0, uint256 e, uint256 s) public view {
        s = s % 4 == 0 ? s : s % 4; // mostly 1..3, sometimes huge
        _same(abi.encodeWithSelector(ReferenceBrain.step.selector, [x0, x0 >> 7], e, s), s == 1 || s == 2);
    }

    function testFuzz_predict_referenceEqualsBrain(uint256[6] memory w, uint256 x0, uint256 x1, uint256 f) public view {
        _same(abi.encodeWithSelector(ReferenceBrain.predict.selector, w, [x0, x1], f), true);
    }

    function testFuzz_update_referenceEqualsBrain(
        uint256[6] memory w,
        uint256 x0,
        uint256 x1,
        uint256 f,
        int256 y,
        int256 q,
        uint256 eta,
        bool freeze
    ) public view {
        eta = bound(eta, 0, ETA_MAX) | (freeze ? FREEZE_BIAS : 0);
        _same(abi.encodeWithSelector(ReferenceBrain.update.selector, w, [x0, x1], f, y, q, eta), true);
    }

    /// @dev Realistic scales: weights inside +-8, y and q in [0, 1.25], typical learning rates.
    function testFuzz_update_referenceEqualsBrainRealistic(
        uint256 seed,
        uint256 x0,
        uint256 x1,
        uint256 f,
        uint256 y,
        uint256 q,
        uint8 etaPick,
        bool freeze
    ) public view {
        uint256[6] memory w = _weights(seed);
        uint256 eta = [uint256(167_772), 335_544, 671_089, ETA_MAX][etaPick % 4] | (freeze ? FREEZE_BIAS : 0);
        int256 yQ = int256(bound(y, 0, 5 << 22));
        int256 qQ = int256(bound(q, 0, 5 << 22));
        _same(abi.encodeWithSelector(ReferenceBrain.update.selector, w, [x0, x1], f, yQ, qQ, eta), true);
    }

    function testFuzz_update_anyEtaBehavesTheSame(uint256[6] memory w, uint256 x0, uint256 f, uint256 eta) public view {
        bool valid = (eta & (FREEZE_BIAS - 1)) <= ETA_MAX;
        _same(abi.encodeWithSelector(ReferenceBrain.update.selector, w, [x0, ~x0], f, Q24, Q24 / 2, eta), valid);
    }

    function testFuzz_predictLin_referenceEqualsBrain(uint256 v0, uint256 v1, uint256 f) public view {
        _same(abi.encodeWithSelector(ReferenceBrain.predictLin.selector, [v0, v1], f), true);
    }

    function testFuzz_updateLin_referenceEqualsBrain(
        uint256 v0,
        uint256 v1,
        uint256 f,
        int256 y,
        int256 q,
        uint256 eta,
        bool freeze
    ) public view {
        eta = bound(eta, 0, ETA_MAX) | (freeze ? FREEZE_BIAS : 0);
        _same(abi.encodeWithSelector(ReferenceBrain.updateLin.selector, [v0, v1], f, y, q, eta), true);
    }

    function testFuzz_updateLin_anyEtaBehavesTheSame(uint256 v0, uint256 f, uint256 eta) public view {
        bool valid = (eta & (FREEZE_BIAS - 1)) <= ETA_MAX;
        _same(abi.encodeWithSelector(ReferenceBrain.updateLin.selector, [v0, v0 >> 3], f, int256(0), Q24, eta), valid);
    }

    function testFuzz_levelFeatures_referenceEqualsBrain(uint256 u) public view {
        _same(abi.encodeWithSelector(ReferenceBrain.levelFeatures.selector, u), true);
    }

    function testFuzz_levelFeatures_referenceEqualsBrainInRange(uint256 u) public view {
        _same(abi.encodeWithSelector(ReferenceBrain.levelFeatures.selector, bound(u, 0, 1e18 + 1)), true);
    }

    function testFuzz_seed_referenceEqualsBrain() public view {
        bytes memory ret = _same(abi.encodeWithSelector(ReferenceBrain.seed.selector), true);
        assertEq(abi.decode(ret, (bytes32)), BRAIN_SEED);
    }

    // ---- helpers ----------------------------------------------------------------------------------------------------

    /// @dev Replays one vector file against both libraries; returns the number of vectors.
    function _replay(string memory file, bytes4 selector) internal view returns (uint256) {
        string memory json = vm.readFile(string.concat("test/vectors/brain/", file));
        assertEq(
            vm.parseJsonBytes32(json, ".seed"),
            BRAIN_SEED,
            "vectors are for another seed: run npx tsx twin/vectors.ts --seed <BRAIN_SEED>"
        );
        assertEq(bytes4(vm.parseJsonBytes(json, ".selector")), selector, "selector");
        bytes[] memory inputs = vm.parseJsonBytesArray(json, ".inputs");
        bytes[] memory outputs = vm.parseJsonBytesArray(json, ".outputs");
        string[] memory labels = vm.parseJsonStringArray(json, ".labels");
        assertEq(inputs.length, outputs.length);
        assertEq(inputs.length, labels.length);
        for (uint256 i; i < inputs.length; ++i) {
            bytes memory data = bytes.concat(selector, inputs[i]);
            string memory where = string.concat(file, " #", vm.toString(i), " (", labels[i], ")");
            (bool okR, bytes memory retR) = address(ReferenceBrain).staticcall(data);
            (bool okB, bytes memory retB) = address(ForesightBrain).staticcall(data);
            assertTrue(okR, string.concat("ReferenceBrain reverted: ", where));
            assertTrue(okB, string.concat("ForesightBrain reverted: ", where));
            assertEq(retR, outputs[i], string.concat("ReferenceBrain != twin: ", where));
            assertEq(retB, outputs[i], string.concat("ForesightBrain != twin: ", where));
        }
        return inputs.length;
    }

    /// @dev Calls both libraries with `data`; requires identical success and identical return or revert bytes.
    function _same(bytes memory data, bool expectSuccess) internal view returns (bytes memory) {
        (bool okR, bytes memory retR) = address(ReferenceBrain).staticcall(data);
        (bool okB, bytes memory retB) = address(ForesightBrain).staticcall(data);
        assertEq(okR, expectSuccess, "ReferenceBrain success");
        assertEq(okB, okR, "success differs");
        assertEq(retB, retR, "return or revert data differs");
        return retR;
    }

    /// @dev A q90 head with all 43 lanes inside +-8, derived from `seed`.
    function _weights(uint256 seed) internal pure returns (uint256[6] memory w) {
        for (uint256 i; i < ReferenceBrain.D; ++i) {
            uint256 h = uint256(keccak256(abi.encode(seed, i)));
            int256 lane = int256(h % (2 * uint256(ReferenceBrain.WEIGHT_CLIP) + 1)) - ReferenceBrain.WEIGHT_CLIP;
            w[i / 8] = ReferenceBrain.putLane32(w[i / 8], i % 8, lane);
        }
    }
}
