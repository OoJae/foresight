// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";

import { Core, Flow, Theta, Board, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { Pack } from "../../src/reactive/lib/Pack.sol";

/// @notice Pack's one-word load/store helpers agree with Solidity's own packed layout, field by field, both ways.
contract PackTest is Test {
    Core internal core;
    Flow internal flow;
    Theta internal theta;
    Board internal board;
    Pub internal pubState;

    function _rnd(uint256 seed, uint256 i) internal pure returns (uint256) {
        return uint256(keccak256(abi.encode(seed, i)));
    }

    function testFuzz_pack_core(uint256 seed) public {
        Core memory c = Core({
            mode: uint8(_rnd(seed, 0)),
            kind: uint8(_rnd(seed, 1)),
            clock: uint8(_rnd(seed, 2)),
            flags: uint8(_rnd(seed, 3)),
            activeMask: uint8(_rnd(seed, 4)),
            inited: _rnd(seed, 5) & 1 == 1,
            H: uint8(_rnd(seed, 6)),
            ringLen: uint8(_rnd(seed, 7)),
            leakShift: uint8(_rnd(seed, 8)),
            tier: uint8(_rnd(seed, 9)),
            lastTick: uint32(_rnd(seed, 10)),
            pendingB: uint32(_rnd(seed, 11)),
            lastTickTs: uint32(_rnd(seed, 12)),
            topicTag: uint32(_rnd(seed, 13)),
            tickSecs: uint16(_rnd(seed, 14)),
            driftTolQ24: uint16(_rnd(seed, 15)),
            maxTickGapSecs: uint16(_rnd(seed, 16))
        });
        core = c; // Solidity's layout
        assertEq(keccak256(abi.encode(Pack.loadCore(core))), keccak256(abi.encode(c)), "load");
        (uint8 tier, uint8 mode) = Pack.tierAndMode(core);
        assertEq(tier, c.tier, "tierAndMode: tier");
        assertEq(mode, c.mode, "tierAndMode: mode");
        delete core;
        Pack.storeCore(core, c); // Pack's layout
        assertEq(keccak256(abi.encode(core)), keccak256(abi.encode(c)), "store");
    }

    function testFuzz_pack_flow(uint256 seed) public {
        Flow memory f = Flow({
            m3: int24(uint24(_rnd(seed, 0))),
            m4: int24(uint24(_rnd(seed, 1))),
            m5: int24(uint24(_rnd(seed, 2))),
            m6: int24(uint24(_rnd(seed, 3))),
            m7: int24(uint24(_rnd(seed, 4))),
            nb: int24(uint24(_rnd(seed, 5))),
            ns: int24(uint24(_rnd(seed, 6))),
            uPrev: uint24(_rnd(seed, 7)),
            pj: uint16(_rnd(seed, 8)),
            f8: uint16(_rnd(seed, 9)),
            hmax: uint16(_rnd(seed, 10)),
            uaLast: uint16(_rnd(seed, 11))
        });
        flow = f;
        assertEq(keccak256(abi.encode(Pack.loadFlow(flow))), keccak256(abi.encode(f)), "load");
        delete flow;
        Pack.storeFlow(flow, f);
        assertEq(keccak256(abi.encode(flow)), keccak256(abi.encode(f)), "store");
    }

    function testFuzz_pack_theta(uint256 seed) public {
        Theta memory t = Theta({
            tEsn: int24(uint24(_rnd(seed, 0))),
            tCp1: int24(uint24(_rnd(seed, 1))),
            tLin: int24(uint24(_rnd(seed, 2))),
            tFrz: int24(uint24(_rnd(seed, 3))),
            tCp2: int24(uint24(_rnd(seed, 4))),
            tCp3: int24(uint24(_rnd(seed, 5))),
            tEns: int24(uint24(_rnd(seed, 6))),
            n: uint24(_rnd(seed, 7)),
            cov: uint24(_rnd(seed, 8)),
            nHi: uint16(_rnd(seed, 9)),
            covHi: uint16(_rnd(seed, 10))
        });
        theta = t;
        assertEq(keccak256(abi.encode(Pack.loadTheta(theta))), keccak256(abi.encode(t)), "load");
        delete theta;
        Pack.storeTheta(theta, t);
        assertEq(keccak256(abi.encode(theta)), keccak256(abi.encode(t)), "store");
    }

    function testFuzz_pack_board(uint256 seed) public {
        Board memory b = Board({
            nLabels: uint40(_rnd(seed, 0)),
            nDropped: uint24(_rnd(seed, 1)),
            blocksDone: uint24(_rnd(seed, 2)),
            clampHits: uint24(_rnd(seed, 3)),
            tier: uint8(_rnd(seed, 4)),
            reason: uint8(_rnd(seed, 5)),
            bits: uint8(_rnd(seed, 6)),
            strikes: uint24(_rnd(seed, 7)),
            holdUntil: uint40(_rnd(seed, 8)),
            lastGapTick: uint40(_rnd(seed, 9)),
            eMinQ10: int16(uint16(_rnd(seed, 10)))
        });
        board = b;
        assertEq(keccak256(abi.encode(Pack.loadBoard(board))), keccak256(abi.encode(b)), "load");
        delete board;
        Pack.storeBoard(board, b);
        assertEq(keccak256(abi.encode(board)), keccak256(abi.encode(b)), "store");
    }

    function testFuzz_pack_pub(uint256 seed) public {
        Pub memory p = Pub({
            epoch: uint40(_rnd(seed, 0)),
            inFlight: uint40(_rnd(seed, 1)),
            sentAt: uint40(_rnd(seed, 2)),
            timeouts: uint8(_rnd(seed, 3)),
            pending: uint8(_rnd(seed, 4)),
            lastPubTick: uint32(_rnd(seed, 5)),
            lastPubTs: uint40(_rnd(seed, 6)),
            lastTtl: uint16(_rnd(seed, 7)),
            backoffUntil: uint32(_rnd(seed, 8))
        });
        pubState = p;
        assertEq(keccak256(abi.encode(Pack.loadPub(pubState))), keccak256(abi.encode(p)), "load");
        delete pubState;
        Pack.storePub(pubState, p);
        assertEq(keccak256(abi.encode(pubState)), keccak256(abi.encode(p)), "store");
    }
}
