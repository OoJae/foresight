// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";

/// @notice Every deployed artifact of the package is under EIP-170's 24,576 bytes (enforced on Lasna), and the v1.2
/// soft gates of spec-v1.2 9.2 hold (ForesightReactive and ForesightAdmin <= 23,400, ForesightTick <= 22,500,
/// ForesightState and ForesightViews <= 12,000). Reads the compiled artifacts of `FOUNDRY_PROFILE=reactive forge
/// build` (out/reactive).
contract SizesTest is Test {
    uint256 internal constant EIP170 = 24_576;

    function _size(string memory name) internal view returns (uint256) {
        string memory path = string.concat("out/reactive/", name, ".sol/", name, ".json");
        // Unlinked library references are 40-character placeholders, the size of the 20-byte address they become.
        string memory hexCode = vm.parseJsonString(vm.readFile(path), ".deployedBytecode.object");
        return (bytes(hexCode).length - 2) / 2;
    }

    function test_sizes_everyArtifactUnderEip170() public {
        string[7] memory names = [
            "ForesightReactive",
            "ForesightTick",
            "Mirror",
            "ForesightAdmin",
            "ForesightState",
            "ForesightViews",
            "ForesightBrain"
        ];
        for (uint256 i; i < names.length; ++i) {
            uint256 n = _size(names[i]);
            emit log_named_uint(names[i], n);
            assertGt(n, 0);
            assertLt(n, EIP170, names[i]);
        }
    }

    /// spec-v1.2 9.2 soft gates (build plan P1 "Size gates").
    function test_sizes_v12SoftGates() public {
        string[5] memory names =
            ["ForesightReactive", "ForesightAdmin", "ForesightTick", "ForesightState", "ForesightViews"];
        uint256[5] memory gates = [uint256(23_400), 23_400, 22_500, 12_000, 12_000];
        for (uint256 i; i < names.length; ++i) {
            uint256 n = _size(names[i]);
            emit log_named_uint(string.concat(names[i], " (soft gate ", vm.toString(gates[i]), ")"), n);
            assertLe(n, gates[i], names[i]);
        }
    }
}
