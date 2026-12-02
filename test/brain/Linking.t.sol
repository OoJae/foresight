// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";

import { ForesightBrain } from "../../src/brain/ForesightBrain.sol";
import { ReferenceBrain } from "../../src/brain/ReferenceBrain.sol";

/// @notice The calling pattern ForesightReactive uses: state and weights in storage, the brain's `public` functions
/// called by DELEGATECALL through the linked library (forge links it automatically here; deployments pass
/// `--libraries src/brain/ForesightBrain.sol:ForesightBrain:<address>`).
contract BrainConsumer {
    uint256[2] public x;
    uint256[6] public w;

    constructor(uint256[6] memory w0) {
        w = w0;
        x = [uint256(1), uint256(1)]; // never store zero words (cold SSTORE of zero -> non-zero costs 20k)
    }

    function onEvent(uint256 e) external {
        x = ForesightBrain.step(x, e, 1);
    }

    /// @dev `onEvent`, measured from inside: SLOAD x, DELEGATECALL step, SSTORE x.
    function onEventMeasured(uint256 e) external returns (uint256 used) {
        uint256 g0 = gasleft();
        x = ForesightBrain.step(x, e, 1);
        used = g0 - gasleft();
    }

    function onLabel(uint256 f, int256 yQ24) external returns (int256 qQ24) {
        uint256[2] memory xs = x;
        uint256[6] memory ws = w;
        qQ24 = ForesightBrain.predict(ws, xs, f);
        w = ForesightBrain.update(ws, xs, f, yQ24, qQ24, 335_544 | ForesightBrain.FREEZE_BIAS);
    }
}

contract BrainLinkingTest is Test {
    function test_link_consumerMatchesReference() public {
        uint256[6] memory w0;
        w0[5] = 1 << 200; // a sentinel in the unused lanes, so no weight word is ever zero
        BrainConsumer c = new BrainConsumer(w0);
        uint256[2] memory x = [uint256(1), uint256(1)];
        uint256[6] memory w = w0;
        for (uint256 t; t < 20; ++t) {
            uint256 e = uint256(keccak256(abi.encode(t))) & ((1 << 128) - 1);
            uint256 f = uint256(keccak256(abi.encode("f", t))) & ((1 << 160) - 1);
            c.onEvent(e);
            x = ReferenceBrain.step(x, e, 1);
            int256 y = int256(uint256(keccak256(abi.encode("y", t))) % (1 << 24));
            int256 q = c.onLabel(f, y);
            assertEq(q, ReferenceBrain.predict(w, x, f));
            w = ReferenceBrain.update(w, x, f, y, q, 335_544 | ReferenceBrain.FREEZE_BIAS);
        }
        assertEq(c.x(0), x[0]);
        assertEq(c.x(1), x[1]);
        for (uint256 i; i < 6; ++i) {
            assertEq(c.w(i), w[i]);
        }
        assertEq(c.w(5) >> 96, w0[5] >> 96, "sentinel kept");
    }

    /// @dev A storage-backed event step as `react()` pays it, measured inside the consumer: 2 cold SLOADs, a cold
    /// DELEGATECALL into the brain, and 2 SSTOREs of non-zero over non-zero. (Forge runs each top-level call of a test
    /// as its own transaction, so slots and the library are cold, exactly as in a fresh `react()`.)
    function test_gas_consumerEventStep() public {
        uint256[6] memory w0;
        BrainConsumer c = new BrainConsumer(w0);
        c.onEvent(0x1234);
        uint256 used = c.onEventMeasured(0x0400_0800_f000_0100);
        emit log_named_uint("storage-backed event step in a fresh transaction", used);
        assertLe(used, 30_000);
    }
}
