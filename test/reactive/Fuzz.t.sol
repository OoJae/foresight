// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Invariants under random input: react() never reverts and no routed handler fails; the weights stay within
/// the +-8 clip; the e-process lanes stay valid; epochs only grow.
contract FuzzTest is FRTestBase {
    bytes32 internal constant REACT_FAILED = keccak256("ReactFailed(uint8,bytes4)");
    uint256 internal constant W_MAX = uint256(8) << 24;

    uint256[10] internal topics = [
        FR.MORPHO_SUPPLY,
        FR.MORPHO_WITHDRAW,
        FR.MORPHO_BORROW,
        FR.MORPHO_REPAY,
        FR.MORPHO_ACCRUE,
        FR.MORPHO_LIQUIDATE,
        FR.AAVE_RDU,
        FR.TAPE_TICK,
        FR.FORECAST_ACK,
        FR.TICK_CONTINUE_V12
    ];

    function _randomLog(uint256 r) internal returns (IReactive.LogRecord memory log) {
        uint256 k = r % 12;
        uint256 t0 = k < 10 ? topics[k] : (k == 10 ? FR.REBALANCE_PROCESSED : r >> 8);
        address emitter = (r >> 16) % 5 == 0 ? makeAddr("random") : (k == 8 ? store : k == 9 ? address(fr) : driver);
        uint256 chain = (r >> 24) % 7 == 0 ? 1 : (k == 9 ? LASNA : BASE_SEPOLIA);
        uint256 t1 = (r >> 32) % 3 == 0 ? uint256(keccak256(abi.encode(r))) : k < 6 ? uint256(ids[(r >> 40) % 3])
            : k == 6 ? uint160(weth) : k == 7 ? uint256(TAPE_ID) : k == 8 ? uint160(address(fr)) : (r >> 48) % 64;
        uint256 len = (r >> 56) % 400;
        bytes memory data = new bytes(len);
        for (uint256 i; i < len; i += 32) {
            bytes32 w = keccak256(abi.encode(r, i));
            // Sometimes plausible sizes, sometimes anything at all.
            if ((r >> 64) % 2 == 0) w = bytes32(uint256(w) % 1e24);
            for (uint256 b; b < 32 && i + b < len; ++b) {
                data[i + b] = w[b];
            }
        }
        if (k == 7 && (r >> 72) % 2 == 0) data = abi.encode(uint64(r), _truth()); // a well-formed TapeTick
        log = _rec(chain, emitter, t0, t1, (r >> 80) % 50, (r >> 96) % 3, data);
        if ((r >> 104) % 4 == 0) log.blockNumber = originBlock[chain] / 2; // stale
    }

    function _fuzzRun(uint256 seed, bool split) internal {
        _deploy(FR.MODE_MODEL, 4, split);
        _tick();
        vm.recordLogs();
        uint256 lastEpoch;
        for (uint256 i; i < 60; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            if (r % 5 == 0) {
                _randomFlows(r, 2);
                _tick();
                if (split) _hopB(nextTick - 1);
                if (split && _learnDue(nextTick - 1)) _hopC(nextTick - 1);
            } else {
                IReactive.LogRecord memory log = _randomLog(r);
                vm.prank(SYS);
                (bool ok,) = address(fr).call(abi.encodeCall(IReactive.react, (log)));
                assertTrue(ok, "react() reverted");
            }
            uint256 e = _pub().epoch;
            assertGe(e, lastEpoch, "epochs only grow");
            lastEpoch = e;
        }
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(fr) && logs[i].topics[0] == REACT_FAILED) {
                emit log_named_bytes32("ReactFailed reason", bytes32(logs[i].data));
                revert("a routed handler failed");
            }
        }
    }

    function testFuzz_react_neverReverts_oneHop(uint256 seed) public {
        _fuzzRun(seed, false);
    }

    function testFuzz_react_neverReverts_split(uint256 seed) public {
        _fuzzRun(seed, true);
    }

    /// Weights stay within +-8 (Q8.24) under extreme flows and the largest learning rates.
    function testFuzz_weights_stayWithinClip(uint256 seed) public {
        _deploy(FR.MODE_MODEL, 4, false);
        I.ModelParams memory mp = ForesightDefaults.model();
        mp.H = 4;
        mp.etaQ24 = 1 << 24; // eta = 1.0
        mp.linEtaQ24 = 1 << 24;
        fr.setModelParams(mp);
        _tick();
        for (uint256 i; i < 30; ++i) {
            uint256 r = uint256(keccak256(abi.encode(seed, i)));
            uint256 m = r % 3;
            uint256 free = tsa[m] - tba[m];
            if ((r >> 8) % 2 == 0) _borrow(m, free * ((r >> 16) % 100) / 100);
            else _repay(m, tba[m] * ((r >> 16) % 100) / 100);
            if ((r >> 24) % 3 == 0) _aave(((r >> 32) % 1000) * 1e24, 1e26);
            _tick();
        }
        (uint256[6] memory W,, uint256[2] memory V) = fr.weights();
        for (uint256 i; i < 43; ++i) {
            int256 v = int256(int32(uint32(W[i / 8] >> (32 * (i % 8)))));
            assertLe(v < 0 ? uint256(-v) : uint256(v), W_MAX, "|w| <= 8");
        }
        for (uint256 i; i < 11; ++i) {
            int256 v = int256(int32(uint32(V[i / 8] >> (32 * (i % 8)))));
            assertLe(v < 0 ? uint256(-v) : uint256(v), W_MAX, "|v| <= 8");
        }
        assertGt(fr.scores().nLabels, 0);
    }
}
