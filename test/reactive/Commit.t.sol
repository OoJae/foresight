// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { ReferenceBrain } from "../../src/brain/ReferenceBrain.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightScore } from "../../src/reactive/lib/ForesightScore.sol";
import { Q } from "../../src/reactive/lib/Q.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Hop A's commitment (spec-v1.2 3.3, 3.5, 7.2): ring word 2 lane by lane, the brain on `w2 & FEAT_MASK` only,
/// the published lane equal to `mixQ15` of the hx that hop B(T - 1) left, and `predictNow` equal to `Committed`.
contract CommitTest is FRTestBase {
    uint8 internal constant H = 8;
    uint256 internal constant RL = H + 1;
    bytes32 internal constant COMMITTED = keccak256("Committed(uint64,uint256[])");
    bytes32 internal constant SCORED = keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)");

    struct Before {
        uint256[6] W;
        uint256[2] V;
        int32[7][3] theta;
        uint256[3] hx;
    }

    function setUp() public {
        _deploy(FR.MODE_MODEL, H, true);
        _tick(); // init
    }

    function _q15(int256 q) internal pure returns (uint256) {
        if (q <= 0) return 0;
        if (q >= int256(1 << 24)) return 1 << 15;
        return uint256(ReferenceBrain.rshiftHalfEven(q, 9));
    }

    function _hx(uint8 m) internal view returns (uint256 hx) {
        I.SlotView memory v = fr.slotState(m);
        for (uint256 k; k < 5; ++k) {
            hx |= (uint256(uint32(v.hedge[k])) << (32 * k)) | (uint256(v.mix[k]) << (160 + 16 * k));
        }
    }

    function _before() internal view returns (Before memory b) {
        (b.W,, b.V) = fr.weights();
        for (uint8 m; m < 3; ++m) {
            b.theta[m] = fr.slotState(m).thetaQ24;
            b.hx[m] = _hx(m);
        }
    }

    /// Split ticks with flows (A, B, C), so that theta, hx, W and V have all moved.
    function _warm(uint256 n) internal {
        for (uint256 i; i < n; ++i) {
            _randomFlows(i + 100, 3);
            _tickSplit();
        }
    }

    function _committed(Vm.Log[] memory logs) internal view returns (uint64 t, uint256[] memory words) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(fr) && logs[i].topics[0] == COMMITTED) {
                return (uint64(uint256(logs[i].topics[1])), abi.decode(logs[i].data, (uint256[])));
            }
        }
        revert("no Committed");
    }

    /* ------------------------------------------------------------------------------------------------------------ */

    /// Ring word 2 (spec-v1.2 7.2), every lane against an independent computation from the state before the tick:
    /// f1..f5 (0..79) and f9 (128..143) are the feature lanes; CP2 (80), CP3 (96) = u + theta; 112..127 spare = 0; ESN
    /// (144) = brain(W, x_T, features) + theta_ESN; tick (160); strata (184, 185); ENS (192) = the mix; CP1 (208);
    /// LIN (224) = lin(V, features) + theta_LIN; theta_FRZ at commit (240, int16 Q15).
    function test_commit_laneLayout() public {
        _warm(H + 6);
        Before memory b = _before();
        _randomFlows(7, 3);
        vm.recordLogs();
        _tick();
        (uint64 T, uint256[] memory words) = _committed(vm.getRecordedLogs());
        assertEq(T, nextTick - 1);
        assertEq(words.length, 3);
        I.Deployment memory d = ForesightDefaults.deployment(FR.MODE_MODEL, 1);
        for (uint8 m; m < 3; ++m) {
            uint256 w2 = words[m];
            uint256[3] memory slot = fr.ring(m, T % RL);
            assertEq(slot[2], w2, "the ring holds the Committed word");
            int256 u = int256(fr.slotState(m).uQ24); // the mirror after hop A = u_T
            int32[7] memory th = b.theta[m];
            // f1 = 4u - 2, centred and scaled to int16 Q12 (one half-to-even rounding).
            int256 f1 = ReferenceBrain.rshiftHalfEven(
                (4 * u - (int256(1) << 25) - d.centreQ24[0]) * int256(uint256(d.invScaleQ24[0])), 36
            );
            if (f1 > 32_767) f1 = 32_767;
            if (f1 < -32_768) f1 = -32_768;
            assertEq(Q.lane16(w2, 0), f1, "f1 at lane 0");
            assertEq((w2 >> FR.LANE_CP2) & 0xffff, _q15(u + th[FR.TH_CP2]), "CP2 at 80");
            assertEq((w2 >> FR.LANE_CP3) & 0xffff, _q15(u + th[FR.TH_CP3]), "CP3 at 96");
            assertEq((w2 >> FR.LANE_SPARE) & 0xffff, 0, "112..127 spare (was f8)");
            uint256 f = w2 & FR.FEAT_MASK;
            int256 qE = ReferenceBrain.predict(b.W, [slot[0], slot[1]], f);
            assertEq((w2 >> FR.LANE_ESN) & 0xffff, _q15(qE + th[FR.TH_ESN]), "ESN at 144");
            assertEq((w2 >> FR.RING_TICK_SHIFT) & 0xffffff, T, "tick at 160");
            assertEq((w2 & FR.STRATUM_HIGH_U) != 0, u * 20 >= 19 * int256(FR.Q24), "u >= 0.95 stratum at 184");
            assertEq((w2 >> 186) & 0x3f, 0, "strata bits 186..191 unused");
            assertEq((w2 >> FR.LANE_CP1) & 0xffff, _q15(u + th[FR.TH_CP1]), "CP1 at 208");
            int256 qL = ReferenceBrain.predictLin(b.V, f);
            assertEq((w2 >> FR.LANE_LIN) & 0xffff, _q15(qL + th[FR.TH_LIN]), "LIN at 224");
            assertEq(
                Q.lane16(w2, 15), ReferenceBrain.rshiftHalfEven(int256(th[FR.TH_FRZ]), 9), "theta_FRZ (Q15) at 240"
            );
            assertEq((w2 >> FR.LANE_PUB) & 0xffff, ForesightScore.mixQ15(b.hx[m], w2, th[FR.TH_ENS]), "ENS at 192");
        }
    }

    /// The brain never sees a forecast lane (spec-v1.2 3.1, 7.2): every brain call uses `w2 & FEAT_MASK`, so its results
    /// equal those on the pure feature word, and NLMS (which moves only along non-zero inputs) never moves the weights
    /// of lanes 5, 6, 7 and 9 (f6, f7, f8, f10; in the ring word CP2, CP3, spare, ESN): they stay exactly 0 in W, F and
    /// V. The unmasked word would move them (the negative control).
    function test_brainNeverSeesForecastLanes() public {
        _warm(H + 30);
        (uint256[6] memory W, uint256[6] memory F, uint256[2] memory V) = fr.weights();
        // W, F: f lanes are W[4] lanes 0..7 (f1..f8) and W[5] lanes 0..1 (f9, f10). V: V[0] lanes 0..7, V[1] lanes 0..1.
        uint256[2][4] memory zeroLanes = [[uint256(4), 5], [uint256(4), 6], [uint256(4), 7], [uint256(5), 1]];
        for (uint256 k; k < 4; ++k) {
            assertEq(uint32(W[zeroLanes[k][0]] >> (32 * zeroLanes[k][1])), 0, "W on a forecast lane stays 0");
            assertEq(uint32(F[zeroLanes[k][0]] >> (32 * zeroLanes[k][1])), 0, "F on a forecast lane stays 0");
        }
        assertEq(uint32(V[0] >> 160), 0, "V f6");
        assertEq(uint32(V[0] >> 192), 0, "V f7");
        assertEq(uint32(V[0] >> 224), 0, "V f8");
        assertEq(uint32(V[1] >> 32), 0, "V f10");
        assertTrue(uint32(W[4] >> 32) != 0 || uint32(W[4] >> 64) != 0, "feature lanes did learn");

        // The masked word equals the pure feature word (lanes 0..4 and 8 copied one by one), and the unmasked word
        // differs: brain calls on the latter would read forecasts.
        uint8 m = 1;
        uint256[3] memory slot = fr.ring(m, _core().lastTick % RL);
        uint256 pure_;
        for (uint256 k; k < 10; ++k) {
            if (k == 5 || k == 6 || k == 7 || k == 9) continue;
            pure_ |= uint256(uint16(uint256(slot[2] >> (16 * k)))) << (16 * k);
        }
        assertEq(slot[2] & FR.FEAT_MASK, pure_, "w2 & FEAT_MASK is the pure feature word");
        assertTrue(slot[2] & ((uint256(1) << 160) - 1) != pure_, "the raw word carries forecasts in lanes 5, 6, 9");
        uint256[6] memory Wp = ReferenceBrain.update(W, [slot[0], slot[1]], slot[2], 1 << 23, 0, 1 << 20);
        assertTrue(uint32(Wp[4] >> 160) != 0, "negative control: the unmasked word would move f6's weight");
    }

    /// The published lane is `ForesightScore.mixQ15` of the Hedge book hop B(T - 1) left and theta_ENS before T, and
    /// equals the integer formula of spec-v1.2 3.5 written out here.
    function test_committedEqualsMixQ15() public {
        _warm(H + 12);
        Before memory b = _before();
        vm.recordLogs();
        _tick();
        (, uint256[] memory words) = _committed(vm.getRecordedLogs());
        for (uint8 m; m < 3; ++m) {
            uint256 w2 = words[m];
            uint256 hx = b.hx[m];
            int256 tEns = b.theta[m][FR.TH_ENS];
            assertEq((w2 >> FR.LANE_PUB) & 0xffff, ForesightScore.mixQ15(hx, w2, tEns), "mixQ15");
            // num = (sum m_i q_i) << 9 over [CP1, CP2, CP3, ESN, LIN]; den = sum m_i; q = clamp(udivHE + theta_ENS).
            uint256[5] memory lane = [FR.LANE_CP1, FR.LANE_CP2, FR.LANE_CP3, FR.LANE_ESN, FR.LANE_LIN];
            uint256 num;
            uint256 den;
            for (uint256 k; k < 5; ++k) {
                uint256 mi = (hx >> (160 + 16 * k)) & 0xffff;
                num += mi * ((w2 >> lane[k]) & 0xffff);
                den += mi;
            }
            assertGe(den, 32_768, "a valid cache");
            uint256 q = num << 9;
            uint256 qd = q / den;
            uint256 r = q - qd * den;
            if (2 * r > den || (2 * r == den && qd & 1 == 1)) ++qd; // half to even
            assertEq((w2 >> FR.LANE_PUB) & 0xffff, _q15(int256(qd) + tEns), "the spec formula");
        }
    }

    /// `predictNow` runs hop A's commit math on the current state: right after hop A (before hop B) its ENS, CP1, CP2,
    /// CP3, ESN and LIN equal the Committed lanes in WAD, and its FRZ equals the q*_FRZ that hop B scores for that
    /// commitment H ticks later (F does not change in between).
    function test_predictNowEqualsCommitted() public {
        _warm(H + 4);
        vm.recordLogs();
        _tick();
        (uint64 T, uint256[] memory words) = _committed(vm.getRecordedLogs());
        uint64[3] memory frz;
        for (uint8 m; m < 3; ++m) {
            (uint64 qE, uint64 c1, uint64 c2, uint64 c3, uint64 qN, uint64 qL, uint64 qF) = fr.predictNow(m);
            uint256 w2 = words[m];
            assertEq(qE, ((w2 >> FR.LANE_PUB) & 0xffff) * FR.WAD_PER_Q15, "ENS");
            assertEq(c1, ((w2 >> FR.LANE_CP1) & 0xffff) * FR.WAD_PER_Q15, "CP1");
            assertEq(c2, ((w2 >> FR.LANE_CP2) & 0xffff) * FR.WAD_PER_Q15, "CP2");
            assertEq(c3, ((w2 >> FR.LANE_CP3) & 0xffff) * FR.WAD_PER_Q15, "CP3");
            assertEq(qN, ((w2 >> FR.LANE_ESN) & 0xffff) * FR.WAD_PER_Q15, "ESN");
            assertEq(qL, ((w2 >> FR.LANE_LIN) & 0xffff) * FR.WAD_PER_Q15, "LIN");
            frz[m] = qF;
        }
        // Hop B(T), C(T), then H more ticks: commitment T matures at T + H.
        _hopB(T);
        if (_learnDue(T)) _hopC(T);
        for (uint256 i; i < H - 1; ++i) {
            _tickSplit();
        }
        _tick();
        (, Vm.Log[] memory logs) = _hopBLogs(T + H);
        uint256 seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != SCORED) continue;
            uint256 m = uint256(logs[i].topics[2]);
            (,, uint256 committed,) = abi.decode(logs[i].data, (uint8, uint64, uint256, bool));
            assertEq((committed >> FR.RING_TICK_SHIFT) & 0xffffff, T, "the commitment of T");
            assertEq(((committed >> FR.LANE_FRZ) & 0xffff) * FR.WAD_PER_Q15, frz[m], "FRZ: predictNow = maturity");
            ++seen;
        }
        assertEq(seen, 3);
    }

    /// BASELINE (and TRIGGER): predictNow's ENS and CP1 are the published and CP1 lanes; the other lanes are 0.
    function test_predictNowEqualsCommitted_baseline() public {
        _deploy(FR.MODE_BASELINE, H, false);
        _tick();
        _run(4, 3);
        vm.recordLogs();
        _tick();
        (, uint256[] memory words) = _committed(vm.getRecordedLogs());
        for (uint8 m; m < 3; ++m) {
            (uint64 qE, uint64 c1, uint64 c2, uint64 c3, uint64 qN, uint64 qL, uint64 qF) = fr.predictNow(m);
            assertEq(qE, ((words[m] >> FR.LANE_PUB) & 0xffff) * FR.WAD_PER_Q15);
            assertEq(c1, ((words[m] >> FR.LANE_CP1) & 0xffff) * FR.WAD_PER_Q15);
            assertEq(uint256(c2) + c3 + qN + qL + qF, 0);
        }
    }
}
