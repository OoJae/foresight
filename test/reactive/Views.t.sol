// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightScore } from "../../src/reactive/lib/ForesightScore.sol";
import { Pack } from "../../src/reactive/lib/Pack.sol";
import { Q } from "../../src/reactive/lib/Q.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice The v1.2 views (spec-v1.2 7.7, 7.8; D31, D36): `exportState` and the live views the `/live` page uses.
contract ViewsTest is FRTestBase {
    uint8 internal constant H = 8;
    uint256 internal constant LAYOUT = 0x0465ca9763db148a7f418c8ad668c6222739663febeb48ecfe7f04d8500cb000;
    bytes32 internal constant COMMITTED = keccak256("Committed(uint64,uint256[])");
    bytes32 internal constant ENSEMBLE_STEP = keccak256("EnsembleStep(uint64,uint256[])");

    function _w(ForesightReactive t, uint256 slot) internal view returns (uint256) {
        return uint256(vm.load(address(t), bytes32(slot)));
    }

    /// Every state word `InitState` carries, read raw from storage: W, F, V (Layout +18..+31), per active
    /// market the mirror word's totals, the seven theta lanes (bits 0..167 of +9) and hx (+10), the Aave u, the
    /// F_FREEZE_BIAS bit, and the current kind's board: window, blocks (the header is compared normalised).
    function _stateWords(ForesightReactive t) internal view returns (uint256[] memory out) {
        out = new uint256[](64);
        uint256 k;
        for (uint256 i = 18; i < 32; ++i) {
            out[k++] = _w(t, LAYOUT + i); // W[6] +18, F[6] +24, V[2] +30 (lastQ90 +17, wHash +32)
        }
        for (uint256 m; m < 3; ++m) {
            uint256 base = LAYOUT + 34 + 62 * m;
            I.SlotView memory v = t.slotState(uint8(m));
            out[k++] = uint256(v.tsa) | (uint256(v.tba) << 128);
            out[k++] = _w(t, base + 9) & ((uint256(1) << 168) - 1);
            out[k++] = _w(t, base + 10);
        }
        out[k++] = t.aave().uaCur;
        out[k++] = t.core().flags & FR.F_FREEZE_BIAS;
        uint256 b = LAYOUT + 282 + 20 * t.core().kind;
        for (uint256 i = 1; i < 12; ++i) {
            if (i == 2) continue; // shadow: never carried (reset to E = 1)
            out[k++] = _w(t, b + i);
        }
        assembly ("memory-safe") {
            mstore(out, k)
        }
    }

    /// D31: `initState(exportState())` reproduces every state word. FR-LAB runs july-like flows in split mode under
    /// TAPE_TEST until its board has blocks, its Hedge book and offsets have moved, W has learned and FROZEN is set;
    /// then (a) a fresh instance installs the export and exports it back unchanged, with every carried storage word
    /// equal and keccak256(export) = its stateHash, and (b) the instance installs its own export as a fixed point.
    function test_exportState_roundTrip() public {
        _deploy(FR.MODE_MODEL, H, true);
        fr.setKind(3, true);
        _tick();
        for (uint256 i; i < 70; ++i) {
            _randomFlows(uint256(keccak256(abi.encode("rt", i))), 3);
            _tickSplit();
            if (i == 40) fr.freezeTwin();
        }
        ForesightReactive a = fr;
        assertGt(a.scores().blocksDone, 1, "the board has completed blocks");
        assertTrue(a.core().flags & FR.F_FREEZE_BIAS != 0);
        I.InitState memory st = a.exportState();
        assertTrue(st.hasBoard);
        assertTrue(st.freezeBias);
        assertEq(st.hedge[3], 0, "inactive slot");
        bytes32 h = keccak256(abi.encode(st));
        uint256[] memory wordsA = _stateWords(a);
        uint256 headerA = _w(a, LAYOUT + 282 + 20 * 3);

        // (a) A fresh instance of the same deployment.
        _deploy(FR.MODE_MODEL, H, true);
        ForesightReactive b = fr;
        b.setKind(3, true);
        vm.recordLogs();
        b.initState(h, st);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(b) && logs[i].topics[0] == I.StateInitialized.selector) {
                (bytes32 sh,,) = abi.decode(logs[i].data, (bytes32, bytes32, bytes32));
                assertEq(sh, h);
                seen = true;
            }
        }
        assertTrue(seen, "StateInitialized");
        assertEq(keccak256(abi.encode(b.exportState())), h, "exportState() after initState is the installed state");
        assertEq(vm.load(address(b), bytes32(LAYOUT + 33)), h, "stateHash");
        assertEq(b.weightsHash(), a.weightsHash());
        assertEq(vm.load(address(b), bytes32(LAYOUT + 32)), vm.load(address(a), bytes32(LAYOUT + 32)), "wHash");
        uint256[] memory wordsB = _stateWords(b);
        assertEq(wordsB.length, wordsA.length);
        for (uint256 i; i < wordsA.length; ++i) {
            assertEq(wordsB[i], wordsA[i], "every carried state word");
        }
        // The board header: A's, normalised (A's hold remainder, no gap marker, tier <= CALIBRATED, eMinQ10 0).
        uint256 hold = (headerA >> 160) & type(uint40).max;
        uint256 lastTickA = a.core().lastTick;
        uint256 rest = hold > lastTickA ? hold - lastTickA : 0;
        assertEq(_w(b, LAYOUT + 282 + 60), Pack.normaliseBoardWord(headerA, rest, 32), "header");
        assertEq(uint40(_w(b, LAYOUT + 282 + 60)), uint40(headerA), "labels");

        // (b) The same instance: its own export is a fixed point of initState.
        fr = a;
        a.initState(h, st);
        assertEq(keccak256(abi.encode(a.exportState())), h, "fixed point");
        uint256[] memory wordsA2 = _stateWords(a);
        for (uint256 i; i < wordsA.length; ++i) {
            assertEq(wordsA2[i], wordsA[i], "every carried state word, in place");
        }
        // And a second hop changes nothing (B -> C).
        _deploy(FR.MODE_MODEL, H, true);
        fr.setKind(3, true);
        fr.initState(keccak256(abi.encode(b.exportState())), b.exportState());
        assertEq(keccak256(abi.encode(fr.exportState())), h);
    }

    /// The export of a board with an integrity hold carries the remaining hold, which the importing instance re-anchors
    /// on its init tick (R9).
    function test_exportState_carriesTheRemainingHold() public {
        _deploy(FR.MODE_MODEL, H, false);
        _tick();
        _run(5, 1);
        ++nextTick; // a lost tick: strike, hold = T + 32
        _tick();
        uint256 holdUntil = fr.tier().holdUntil;
        uint256 lastTick = _core().lastTick;
        _run(3, 2);
        I.InitState memory st = fr.exportState();
        assertEq((st.board.header >> 160) & type(uint40).max, holdUntil - lastTick - 3, "the remaining hold");
        assertEq((st.board.header >> 200) & type(uint40).max, 0, "no gap marker");
        _deploy(FR.MODE_MODEL, H, false);
        fr.initState(keccak256(abi.encode(st)), st);
        nextTick = 1000;
        _tick();
        assertEq(fr.tier().holdUntil, 1000 + holdUntil - lastTick - 3, "re-anchored at the init tick");
    }

    /// D36 / spec-v1.2 7.8: the network's marginal effect from live views alone. Right after hop A of tick T (before
    /// hop B), `predictNow` equals the `Committed(T)` lanes and `slotState().mix` / `thetaQ24[ENS]` are the cache and
    /// theta_ENS that mixed them (the `EnsembleStep` of T - 1). From those views, ENS recomputes exactly, and
    /// mix_{-net} (the same formula over CP1..CP3 only, renormalised, the same theta_ENS) equals the chain's own mixQ15
    /// with the ESN and LIN weights set to 0.
    function test_liveViews_sufficeForMarginalEffect() public {
        _deploy(FR.MODE_MODEL, H, true);
        _tick();
        uint256[] memory prevHx;
        uint256 checked;
        for (uint256 i; i < 40; ++i) {
            _randomFlows(uint256(keccak256(abi.encode("live", i))), 3);
            vm.recordLogs();
            _tick(); // hop A of T
            uint64 t = nextTick - 1;
            uint256[] memory committed = _words(vm.getRecordedLogs(), COMMITTED);
            if (prevHx.length == 3) {
                for (uint8 m; m < 3; ++m) {
                    _checkMarginal(m, committed[m], prevHx[m]);
                    ++checked;
                }
            }
            (, Vm.Log[] memory logs) = _hopBLogs(t);
            uint256[] memory hx = _words(logs, ENSEMBLE_STEP);
            if (hx.length == 3) prevHx = hx;
            if (_learnDue(t)) _hopC(t);
        }
        assertGt(checked, 60, "checked at many ticks");
    }

    function _checkMarginal(uint8 m, uint256 w2, uint256 hxPrev) internal view {
        (uint64 qEns, uint64 qCp1, uint64 qCp2, uint64 qCp3, uint64 qEsn, uint64 qLin,) = fr.predictNow(m);
        I.SlotView memory v = fr.slotState(m);
        // predictNow == Committed(T) lanes (WAD = Q15 * 1e18 / 2^15, exact).
        assertEq(qEns, _wad(w2, FR.LANE_PUB), "ENS");
        assertEq(qCp1, _wad(w2, FR.LANE_CP1), "CP1");
        assertEq(qCp2, _wad(w2, FR.LANE_CP2), "CP2");
        assertEq(qCp3, _wad(w2, FR.LANE_CP3), "CP3");
        assertEq(qEsn, _wad(w2, FR.LANE_ESN), "ESN");
        assertEq(qLin, _wad(w2, FR.LANE_LIN), "LIN");
        // slotState's mix is the cache of the EnsembleStep of T - 1.
        for (uint256 k; k < 5; ++k) {
            assertEq(v.mix[k], uint16(hxPrev >> (160 + 16 * k)), "mix = EnsembleStep(T - 1) cache");
        }
        int256 thetaEns = v.thetaQ24[FR.TH_ENS];
        uint256[5] memory q = [_q15(qCp1), _q15(qCp2), _q15(qCp3), _q15(qEsn), _q15(qLin)];
        // ENS from the views (spec-v1.2 3.5).
        assertEq(_mix(v.mix, q, 5, thetaEns), (w2 >> FR.LANE_PUB) & 0xffff, "ENS recomputed from views");
        // mix_{-net}: CP1..CP3 only, renormalised, the same theta_ENS; equals mixQ15 with m_ESN = m_LIN = 0.
        uint256 minusNet = _mix(v.mix, q, 3, thetaEns);
        uint256 hx = uint256(0);
        for (uint256 k; k < 3; ++k) {
            hx |= uint256(v.mix[k]) << (160 + 16 * k);
        }
        assertEq(minusNet, ForesightScore.mixQ15(hx, w2, thetaEns), "mix_{-net} = the chain's mix without ESN, LIN");
    }

    /// q* = q15Clamped(udivHE((sum_{i<n} m_i q_i) << 9, sum_{i<n} m_i) + theta_ENS) (spec-v1.2 3.5).
    function _mix(uint16[5] memory mw, uint256[5] memory q, uint256 n, int256 thetaEns)
        internal
        pure
        returns (uint256)
    {
        uint256 num;
        uint256 den;
        for (uint256 k; k < n; ++k) {
            num += uint256(mw[k]) * q[k];
            den += mw[k];
        }
        return Q.q15Clamped(int256(Q.udivHE(num << 9, den)) + thetaEns);
    }

    function _wad(uint256 w2, uint256 lane) internal pure returns (uint64) {
        return uint64(((w2 >> lane) & 0xffff) * FR.WAD_PER_Q15);
    }

    function _q15(uint64 wad) internal pure returns (uint256) {
        return uint256(wad) / FR.WAD_PER_Q15;
    }

    function _words(Vm.Log[] memory logs, bytes32 t0) internal view returns (uint256[] memory out) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(fr) && logs[i].topics[0] == t0) {
                out = abi.decode(logs[i].data, (uint256[]));
            }
        }
    }
}
