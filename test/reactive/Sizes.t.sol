// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";

/// @notice Every deployed artifact of the package is under EIP-170's 24,576 bytes (enforced on Lasna). Reads the
/// compiled artifacts of `FOUNDRY_PROFILE=reactive forge build` (out/reactive).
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
}
