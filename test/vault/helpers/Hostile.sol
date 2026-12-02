// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice Answers any call (a store's `getMany`, an allocator's `vaultConfig`/`markets`, a vault's views) the way a
/// broken or hostile contract might, so tests can show ForesightStrategy fails closed to the bot plan and never
/// reverts. Reads only, so it also works under the allocator's staticcall.
contract HostileStore {
    enum Mode {
        Revert,
        Empty,
        Short,
        WrongLength,
        OutOfRange,
        NonCanonicalOffset,
        Huge,
        BurnGas
    }

    Mode public mode;

    function setMode(Mode m) external {
        mode = m;
    }

    fallback(bytes calldata input) external returns (bytes memory) {
        Mode m = mode;
        if (m == Mode.Revert) revert("hostile");
        if (m == Mode.Empty) return "";
        if (m == Mode.Short) return abi.encode(uint256(1));
        if (m == Mode.Huge) return new bytes(200_000);
        if (m == Mode.BurnGas) {
            uint256 x;
            while (true) {
                x = uint256(keccak256(abi.encode(x)));
            }
        }
        uint256 n;
        if (input.length >= 4 + 96) {
            (, bytes32[] memory ids) = abi.decode(input[4:], (address, bytes32[]));
            n = ids.length;
        }
        // A getMany-shaped answer: header (epoch, validUntil, flags, tag), offset, length, q90s; gate open, valid.
        uint256 epoch = 1;
        uint256 offset = 0xa0;
        uint256 len = n;
        if (m == Mode.OutOfRange) epoch = uint256(type(uint64).max) + 1;
        if (m == Mode.NonCanonicalOffset) offset = 0xc0;
        if (m == Mode.WrongLength) len = n + 1;
        bytes memory out = abi.encodePacked(epoch, uint256(type(uint64).max), uint256(3), bytes32(0), offset, len);
        for (uint256 i; i < len; ++i) {
            out = abi.encodePacked(out, uint256(1e18));
        }
        return out;
    }
}
