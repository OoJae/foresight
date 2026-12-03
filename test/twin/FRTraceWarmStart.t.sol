// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { FRStorage } from "../../src/reactive/lib/FRStorage.sol";
import { Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { LabStack } from "../e2e/helpers/LabStack.sol";

/// @notice Debug trace for the FR-level twin (spec-v1.2 10, build plan P3): july-train replayed exactly as
/// `make warmstart` replays it (test/integration/WarmStart.t.sol: the same `LabStack`, slot 1 = arm E, kind 1, the
/// persistence init, split ticks), and after every step that plays a tick in [TWIN_TRACE_FROM, TWIN_TRACE_TO] the raw
/// storage words of FR-LAB, FR-BASE and FR-E are written as one JSON line per instance. `twin/warmStart.ts --dump`
/// writes the same lines, so the first diverging tick and word can be found with a line diff.
///
/// Runs only with TWIN_TRACE=1 (a plain `forge test` / `make test` skips it). Environment:
///   TWIN_TRACE_TAPE  prepared tape directory (script/reproduce/prepare_tape.ts --no-schedule), default
///                    reports/tmp/p3-july-train
///   TWIN_TRACE_FROM  first tick dumped (default 0); TWIN_TRACE_TO last tick dumped and played (default 40)
///   TWIN_TRACE_OUT   output file (default reports/tmp/p3-trace/foundry.jsonl)
///
/// Words (offsets from FRStorage.SLOT, pinned by test/reactive/Layout.t.sol): core +2, aaveState +15, W +18..+23,
/// F +24..+29, V +30..+31, wHash +32; market m at +34 + 62m (tsa|tba|ownDu|idTag +4, x +5..+6, flow +7, uHist +8,
/// theta +9, hx +10, ring slot r at +11 + 3r); the kind-k board at +282 + 20k (header, window, shadow, blocks[9],
/// lanes[8]). Reading storage, not views, keeps the dump independent of the view code.
contract FRTraceWarmStart is LabStack {
    uint256 internal constant MK_BASE = 34;
    uint256 internal constant MK_SIZE = 62;
    uint256 internal constant BOARD_BASE = 282;
    uint256 internal constant BOARD_SIZE = 20;
    uint256 internal constant RING_LEN = 9; // H + 1 with deploy/fr-params.json (H = 8)

    bool internal on;
    string internal tapeDir;
    string internal outFile;
    uint256 internal fromTick;
    uint256 internal toTick;
    OpenParams internal open_;
    bool internal done;

    function setUp() public {
        on = vm.envOr("TWIN_TRACE", uint256(0)) == 1;
        if (!on) return;
        tapeDir = vm.envOr("TWIN_TRACE_TAPE", string("reports/tmp/p3-july-train"));
        outFile = vm.envOr("TWIN_TRACE_OUT", string("reports/tmp/p3-trace/foundry.jsonl"));
        fromTick = vm.envOr("TWIN_TRACE_FROM", uint256(0));
        toTick = vm.envOr("TWIN_TRACE_TO", uint256(40));
        open_ =
            abi.decode(vm.parseBytes(vm.trim(vm.readFile(string.concat(tapeDir, "/chunks/open.hex")))), (OpenParams));
        StackConfig memory c;
        c.tapeId = open_.tapeId;
        c.marketIds = open_.marketIds;
        c.startTime = open_.fromTime - 10 minutes;
        c.armE = true;
        _deployStack(c);
    }

    function test_twinTrace_julyTrain() public {
        vm.skip(!on, "TWIN_TRACE unset: the twin's debug trace runs only with TWIN_TRACE=1");
        vm.createDir(_dir(outFile), true);
        vm.writeFile(outFile, "");

        _now(open_.fromTime);
        OpenParams memory op = open_;
        op.flags = F.FLAGS_DEFAULT; // as WarmStart.t.sol
        vm.prank(operator);
        driver.openTape(op);
        _settle();
        if (fromTick == 0) _dump(0);

        uint256 n = vm.parseJsonUint(vm.readFile(string.concat(tapeDir, "/chunks/index.json")), ".chunks");
        for (uint256 i; i < n && !done; ++i) {
            this.playChunk(i);
        }
    }

    function playChunk(uint256 i) external {
        require(msg.sender == address(this));
        Tape memory t;
        string memory path = string.concat(tapeDir, "/chunks/", _pad4(i), ".hex");
        (t.frames, t.ticks) = abi.decode(vm.parseBytes(vm.trim(vm.readFile(path))), (Frame[], Tick[]));
        Cursor memory c = Cursor(0, 0);
        while ((c.i < t.frames.length || c.k < t.ticks.length) && !done) {
            uint256 time = _nextTime(t, c);
            (Frame[] memory fs, Tick[] memory ts) = _group(t, c, time);
            this.stepGroup(fs, ts, time);
        }
    }

    function stepGroup(Frame[] calldata fs, Tick[] calldata ts, uint256 time) external {
        require(msg.sender == address(this));
        _step(fs, ts, time);
        for (uint256 j; j < ts.length; ++j) {
            uint256 tk = ts[j].tickNo;
            if (tk >= fromTick && tk <= toTick) _dump(tk);
            if (tk >= toTick) done = true;
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  DUMP                                                      */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _dump(uint256 tk) internal {
        ForesightReactive[3] memory frs = [frLab, frBase, frE];
        for (uint256 k; k < 3; ++k) {
            vm.writeLine(outFile, _line(tk, k, address(frs[k])));
        }
    }

    function _line(uint256 tk, uint256 k, address fr) internal view returns (string memory s) {
        s = string.concat('{"tick":', vm.toString(tk), ',"fr":', vm.toString(k));
        s = string.concat(s, ',"core":"', _w(fr, 2), '","aave":"', _w(fr, 15), '","wHash":"', _w(fr, 32), '"');
        s = string.concat(s, ',"W":', _words(fr, 18, 6), ',"F":', _words(fr, 24, 6), ',"V":', _words(fr, 30, 2));
        s = string.concat(s, ',"m":[');
        for (uint256 m; m < 3; ++m) {
            uint256 b = MK_BASE + MK_SIZE * m;
            uint256 r = tk % RING_LEN;
            s = string.concat(s, m == 0 ? "" : ",", "{", '"mirror":"', _w(fr, b + 4), '","x":', _words(fr, b + 5, 2));
            s = string.concat(s, ',"flow":"', _w(fr, b + 7), '","uHist":"', _w(fr, b + 8), '","th":"', _w(fr, b + 9));
            s = string.concat(s, '","hx":"', _w(fr, b + 10), '","ring":', _words(fr, b + 11 + 3 * r, 3), "}");
        }
        uint256 bb = BOARD_BASE + BOARD_SIZE * 1; // kind 1 (TAPE), the warm start's board
        s = string.concat(s, '],"board":', _words(fr, bb, 12), ',"lanes":', _words(fr, bb + 12, 8), "}");
    }

    function _w(address fr, uint256 off) internal view returns (string memory) {
        return vm.toString(vm.load(fr, bytes32(uint256(FRStorage.SLOT) + off)));
    }

    function _words(address fr, uint256 off, uint256 n) internal view returns (string memory s) {
        s = "[";
        for (uint256 i; i < n; ++i) {
            s = string.concat(s, i == 0 ? '"' : ',"', _w(fr, off + i), '"');
        }
        s = string.concat(s, "]");
    }

    function _pad4(uint256 i) internal pure returns (string memory) {
        bytes memory b = bytes(vm.toString(i));
        while (b.length < 4) {
            b = bytes.concat("0", b);
        }
        return string(b);
    }

    /// @dev The directory part of a path ("" if none).
    function _dir(string memory p) internal pure returns (string memory) {
        bytes memory b = bytes(p);
        uint256 cut;
        for (uint256 i; i < b.length; ++i) {
            if (b[i] == "/") cut = i;
        }
        bytes memory d = new bytes(cut);
        for (uint256 i; i < cut; ++i) {
            d[i] = b[i];
        }
        return string(d);
    }
}
