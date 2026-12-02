// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test, Vm } from "forge-std/Test.sol";

import { ForesightBrain } from "../../src/brain/ForesightBrain.sol";
import { ReferenceBrain } from "../../src/brain/ReferenceBrain.sol";

/// @notice Gas of the deployed brain against the S0.4 targets in docs/brain-api.md (step <= 12k, predict <= 8k,
/// update <= 25k; memory only, storage is the caller's). Three numbers per function, on realistic inputs (state and
/// features of order 1, weights inside +-8):
/// - library frame: the gas used inside the library's DELEGATECALL frame (`vm.lastCallGas`), which is what
///   `forge test --gas-report` shows. The targets are asserted on this number.
/// - warm call: what the caller pays end to end once the library address is warm, including its own ABI encoding and
///   decoding (about 1.1k more). Asserted against target + CALLER_OVERHEAD as a regression bound.
/// - cold call: the first call in a transaction (2,500 more for the cold account access).
contract BrainGasTest is Test {
    uint256 internal constant STEP_TARGET = 12_000;
    uint256 internal constant PREDICT_TARGET = 8000;
    uint256 internal constant UPDATE_TARGET = 25_000;
    /// @dev Not in the pinned table: the LIN head is a quarter of the champion's size; f1/f2 is one log2.
    uint256 internal constant PREDICT_LIN_TARGET = 4000;
    uint256 internal constant UPDATE_LIN_TARGET = 8000;
    uint256 internal constant LEVEL_FEATURES_TARGET = 5000;
    /// @dev Caller-side ABI encoding and decoding plus the warm DELEGATECALL, on top of the library frame.
    uint256 internal constant CALLER_OVERHEAD = 1500;

    uint256[2] internal x;
    uint256 internal e;
    uint256 internal f;
    uint256[6] internal w;
    uint256[2] internal v;

    function setUp() public {
        for (uint256 i; i < 32; ++i) {
            int256 lane = int256(uint256(keccak256(abi.encode("x", i))) % 32_769) - 16_384; // [-1, 1]
            x[i / 16] |= uint256(uint16(int16(lane))) << (16 * (i % 16));
        }
        for (uint256 j; j < 8; ++j) {
            int256 lane = int256(uint256(keccak256(abi.encode("e", j))) % 8193) - 4096; // [-1, 1] in Q12
            e |= uint256(uint16(int16(lane))) << (16 * j);
        }
        for (uint256 j; j < 10; ++j) {
            int256 lane = int256(uint256(keccak256(abi.encode("f", j))) % 16_385) - 8192; // [-2, 2] in Q12
            f |= uint256(uint16(int16(lane))) << (16 * j);
        }
        for (uint256 i; i < 43; ++i) {
            int256 lane = int256(uint256(keccak256(abi.encode("w", i))) % (1 << 26)) - (1 << 25); // [-2, 2]
            w[i / 8] = ReferenceBrain.putLane32(w[i / 8], i % 8, lane);
            if (i < 11) v[i / 8] = ReferenceBrain.putLane32(v[i / 8], i % 8, lane);
        }
    }

    function test_gas_step() public {
        uint256[2] memory xs = x;
        uint256 g0 = gasleft();
        ForesightBrain.step(xs, e, 1);
        uint256 cold = g0 - gasleft();
        g0 = gasleft();
        ForesightBrain.step(xs, e, 2);
        uint256 warm = g0 - gasleft();
        _report("step", cold, warm, vm.lastCallGas(), STEP_TARGET);
    }

    function test_gas_predict() public {
        uint256[6] memory ws = w;
        uint256[2] memory xs = x;
        uint256 g0 = gasleft();
        ForesightBrain.predict(ws, xs, f);
        uint256 cold = g0 - gasleft();
        g0 = gasleft();
        ForesightBrain.predict(ws, xs, f);
        uint256 warm = g0 - gasleft();
        _report("predict", cold, warm, vm.lastCallGas(), PREDICT_TARGET);
    }

    function test_gas_update() public {
        uint256[6] memory ws = w;
        uint256[2] memory xs = x;
        uint256 g0 = gasleft();
        ForesightBrain.update(ws, xs, f, 14e6, 15e6, 671_089);
        uint256 cold = g0 - gasleft();
        g0 = gasleft();
        ForesightBrain.update(ws, xs, f, 16e6, 15e6, 671_089 | ForesightBrain.FREEZE_BIAS);
        uint256 warm = g0 - gasleft();
        _report("update", cold, warm, vm.lastCallGas(), UPDATE_TARGET);
    }

    function test_gas_predictLin() public {
        uint256[2] memory vs = v;
        uint256 g0 = gasleft();
        ForesightBrain.predictLin(vs, f);
        uint256 cold = g0 - gasleft();
        g0 = gasleft();
        ForesightBrain.predictLin(vs, f);
        uint256 warm = g0 - gasleft();
        _report("predictLin", cold, warm, vm.lastCallGas(), PREDICT_LIN_TARGET);
    }

    function test_gas_updateLin() public {
        uint256[2] memory vs = v;
        uint256 g0 = gasleft();
        ForesightBrain.updateLin(vs, f, 14e6, 15e6, 671_089);
        uint256 cold = g0 - gasleft();
        g0 = gasleft();
        ForesightBrain.updateLin(vs, f, 16e6, 15e6, 671_089);
        uint256 warm = g0 - gasleft();
        _report("updateLin", cold, warm, vm.lastCallGas(), UPDATE_LIN_TARGET);
    }

    function test_gas_levelFeatures() public {
        uint256 g0 = gasleft();
        ForesightBrain.levelFeatures(0.97e18);
        uint256 cold = g0 - gasleft();
        g0 = gasleft();
        ForesightBrain.levelFeatures(0.81e18);
        uint256 warm = g0 - gasleft();
        _report("levelFeatures", cold, warm, vm.lastCallGas(), LEVEL_FEATURES_TARGET);
    }

    /// @dev For the record only: the readable reference re-derives the reservoir (224 hashes) on every step.
    function test_gas_referenceIsForReadingNotRunning() public {
        uint256[2] memory xs = x;
        uint256[6] memory ws = w;
        ReferenceBrain.seed();
        ReferenceBrain.step(xs, e, 1);
        emit log_named_uint("ReferenceBrain.step (library frame)", vm.lastCallGas().gasTotalUsed);
        ReferenceBrain.update(ws, xs, f, 14e6, 15e6, 671_089);
        emit log_named_uint("ReferenceBrain.update (library frame)", vm.lastCallGas().gasTotalUsed);
    }

    function _report(string memory name, uint256 cold, uint256 warm, Vm.Gas memory frame, uint256 target) internal {
        emit log_named_uint(string.concat(name, " library frame"), frame.gasTotalUsed);
        emit log_named_uint(string.concat(name, " warm call"), warm);
        emit log_named_uint(string.concat(name, " cold call"), cold);
        emit log_named_uint(string.concat(name, " target"), target);
        assertLe(frame.gasTotalUsed, target, string.concat(name, ": library frame over its gas target"));
        assertLe(warm, target + CALLER_OVERHEAD, string.concat(name, ": warm call over target + caller overhead"));
    }
}
