// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { ForesightBrain } from "../../brain/ForesightBrain.sol";

/// @title BrainCall
/// @notice Lean DELEGATECALLs into the linked ForesightBrain: the arguments are static, so the calldata is the selector
/// followed by the words as they already sit in memory (MCOPY), and array results are written back in place. Same
/// functions, same selectors and same bits as `ForesightBrain.f(...)`; it only skips Solidity's generic ABI encoder and
/// the result allocations (about 0.5-1.5k gas per call; a tick makes 17). A brain revert is bubbled up unchanged.
/// @dev `address(ForesightBrain)` is the linked library address (a link reference, like a direct library call).
library BrainCall {
    uint256 private constant STEP = 0x0049d7a9;
    uint256 private constant PREDICT = 0x9c7439ac;
    uint256 private constant UPDATE = 0xe06a4717;
    uint256 private constant PREDICT_LIN = 0x40ef0abe;
    uint256 private constant UPDATE_LIN = 0xa476b38a;
    uint256 private constant LEVEL = 0xc4a5c77c;

    /// @notice x <- ForesightBrain.step(x, e, leakShift), in place.
    function step(uint256[2] memory x, uint256 e, uint256 leakShift) internal {
        address lib = address(ForesightBrain);
        assembly ("memory-safe") {
            let p := mload(0x40)
            mstore(p, shl(224, STEP))
            mcopy(add(p, 4), x, 64)
            mstore(add(p, 68), e)
            mstore(add(p, 100), leakShift)
            if iszero(delegatecall(gas(), lib, p, 132, x, 64)) {
                returndatacopy(p, 0, returndatasize())
                revert(p, returndatasize())
            }
        }
    }

    /// @notice ForesightBrain.predict(w, x, f).
    function predict(uint256[6] memory w, uint256[2] memory x, uint256 f) internal returns (int256 q) {
        address lib = address(ForesightBrain);
        assembly ("memory-safe") {
            let p := mload(0x40)
            mstore(p, shl(224, PREDICT))
            mcopy(add(p, 4), w, 192)
            mcopy(add(p, 196), x, 64)
            mstore(add(p, 260), f)
            if iszero(delegatecall(gas(), lib, p, 292, p, 32)) {
                returndatacopy(p, 0, returndatasize())
                revert(p, returndatasize())
            }
            q := mload(p)
        }
    }

    /// @notice w <- ForesightBrain.update(w, x, f, y, q, eta), in place.
    function update(uint256[6] memory w, uint256[2] memory x, uint256 f, int256 y, int256 q, uint256 eta) internal {
        address lib = address(ForesightBrain);
        assembly ("memory-safe") {
            let p := mload(0x40)
            mstore(p, shl(224, UPDATE))
            mcopy(add(p, 4), w, 192)
            mcopy(add(p, 196), x, 64)
            mstore(add(p, 260), f)
            mstore(add(p, 292), y)
            mstore(add(p, 324), q)
            mstore(add(p, 356), eta)
            if iszero(delegatecall(gas(), lib, p, 388, w, 192)) {
                returndatacopy(p, 0, returndatasize())
                revert(p, returndatasize())
            }
        }
    }

    /// @notice ForesightBrain.predictLin(v, f).
    function predictLin(uint256[2] memory v, uint256 f) internal returns (int256 q) {
        address lib = address(ForesightBrain);
        assembly ("memory-safe") {
            let p := mload(0x40)
            mstore(p, shl(224, PREDICT_LIN))
            mcopy(add(p, 4), v, 64)
            mstore(add(p, 68), f)
            if iszero(delegatecall(gas(), lib, p, 100, p, 32)) {
                returndatacopy(p, 0, returndatasize())
                revert(p, returndatasize())
            }
            q := mload(p)
        }
    }

    /// @notice v <- ForesightBrain.updateLin(v, f, y, q, eta), in place.
    function updateLin(uint256[2] memory v, uint256 f, int256 y, int256 q, uint256 eta) internal {
        address lib = address(ForesightBrain);
        assembly ("memory-safe") {
            let p := mload(0x40)
            mstore(p, shl(224, UPDATE_LIN))
            mcopy(add(p, 4), v, 64)
            mstore(add(p, 68), f)
            mstore(add(p, 100), y)
            mstore(add(p, 132), q)
            mstore(add(p, 164), eta)
            if iszero(delegatecall(gas(), lib, p, 196, v, 64)) {
                returndatacopy(p, 0, returndatasize())
                revert(p, returndatasize())
            }
        }
    }

    /// @notice The f2 lane of ForesightBrain.levelFeatures(uWad) (int16 Q12).
    function f2(uint256 uWad) internal returns (int256 v) {
        address lib = address(ForesightBrain);
        assembly ("memory-safe") {
            let p := mload(0x40)
            mstore(p, shl(224, LEVEL))
            mstore(add(p, 4), uWad)
            if iszero(delegatecall(gas(), lib, p, 36, p, 64)) {
                returndatacopy(p, 0, returndatasize())
                revert(p, returndatasize())
            }
            v := mload(add(p, 32))
        }
    }
}
