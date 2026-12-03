// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { ReferenceBrain } from "../../src/brain/ReferenceBrain.sol";
import { FR, Params } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightScore } from "../../src/reactive/lib/ForesightScore.sol";
import { Q } from "../../src/reactive/lib/Q.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Hop A's commitment (spec-v1.2 3.3, 3.5, 7.2): ring word 2 lane by lane, the brain on `w2 & FEAT_MASK` only,
/// the published lane equal to `mixQ15` of the hx that hop B(T - 1) left, and `predictNow` equal to `Committed`. D43:
/// every committed lane and the mix live on the wide grid [0, 65,535] (Q15), and only the q90 sent to the store is cut
/// to 1 (the locked-market case of D-9, and a fuzz of the store value). D44: hop B scores that store value,
/// min(lane, 1), and q*_FRZ at maturity is on the wide grid too.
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

    /// @dev The committed lane grid of D43, written out: Q24 -> Q15 half to even, clamped to [0, 65,535] (a lane may
    /// exceed 2^15 = 1; only the published q90 is cut to 1).
    function _q15(int256 q) internal pure returns (uint256) {
        if (q <= 0) return 0;
        int256 v = ReferenceBrain.rshiftHalfEven(q, 9);
        return v > 0xffff ? 0xffff : uint256(v);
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

    /* ----------------------------------------------------- D43 ----------------------------------------------------- */

    int32 internal constant PLUS_5PCT = 838_861; // round(0.05 * 2^24)
    int32 internal constant MINUS_1PCT = -167_772; // round(-0.01 * 2^24)

    /// @dev An InitState with the current weights, the simulator's mirrors, the given offsets on every market (ESN and
    /// LIN `tNet`, CP1..CP3 `tCp`, ENS `tEns`, FRZ 0) and, with `cpOnly`, a Hedge book that weighs CP1..CP3 only (ESN and
    /// LIN at the INT32_MIN floor, weight 0), so that the mix is the plain mean of the three CP lanes.
    function _state(int32 tCp, int32 tNet, int32 tEns, bool cpOnly) internal view returns (I.InitState memory st) {
        (st.w, st.f, st.v) = fr.weights();
        for (uint256 m; m < 3; ++m) {
            st.tsa[m] = uint128(tsa[m]);
            st.tba[m] = uint128(tba[m]);
            int32[7] memory th;
            th[FR.TH_ESN] = tNet;
            th[FR.TH_LIN] = tNet;
            th[FR.TH_CP1] = tCp;
            th[FR.TH_CP2] = tCp;
            th[FR.TH_CP3] = tCp;
            th[FR.TH_ENS] = tEns;
            st.theta[m] = th;
            if (cpOnly) {
                uint256 floor_ = uint256(uint32(type(int32).min));
                st.hedge[m] = (floor_ << (32 * FR.HX_ESN)) | (floor_ << (32 * FR.HX_LIN));
            }
        }
    }

    /// D43, the D-9 case (research/v12/results/parity_posthoc.json A5): a market locked at u = 1 over the horizon, every
    /// expert offset > 0 and theta_ENS < 0. v1.2's D24 clamp cut each expert to exactly 1 before the mix, so the mix plus
    /// the negative theta_ENS sat just under the locked label and ENS missed. On the wide grid the CP lanes are
    /// u + 0.05 = 34,406 (> 2^15), the mix with theta_ENS = -0.01 is 34,078 >= 2^15: lane 192 covers y = 1; the store
    /// receives exactly 1e18 (and `lastQ90` holds it); `predictNow` returns the raw lane (> 1e18, documented).
    /// D44: hop B scores min(lane, 1) = y, so over the first 64-label block the published and CP1 losses are 0 (D43 as
    /// first written charged q - y), the e-process never bets (den = 0 at every tick: ln E stays 0 on every lane), and
    /// the offsets still move by their cover steps (theta_ENS by -13 a label, theta_CP1 by CP1's).
    function test_d43_lockedMarket_publishedLaneCoversLockedLabel() public {
        _deploy(FR.MODE_MODEL, H, true);
        for (uint256 m; m < 3; ++m) {
            tba[m] = tsa[m]; // u = 1 exactly, and no flows: locked for the whole run
        }
        I.InitState memory st = _state(PLUS_5PCT, PLUS_5PCT, MINUS_1PCT, true);
        fr.initState(keccak256(abi.encode(st)), st);
        _tick(); // init, T = 0
        vm.recordLogs();
        _tick(); // hop A of T = 1
        (uint64 T, uint256[] memory words) = _committed(vm.getRecordedLogs());
        assertEq(T, 1);
        // The v1.2 rule on the same state, for the record: experts cut to 2^15, mix = 2^15, plus theta_ENS, cut again.
        uint256 v12 = Q.q15Clamped(int256(uint256(1 << 15) << 9) + MINUS_1PCT);
        assertLt(v12, 1 << 15, "under D24's clamp the locked label is missed");
        for (uint8 m; m < 3; ++m) {
            uint256 w2 = words[m];
            assertEq(fr.slotState(m).uQ24, 1 << 24, "u = 1");
            assertEq((w2 >> FR.LANE_CP1) & 0xffff, 34_406, "CP1 = u + 0.05, above 1, not cut");
            assertEq((w2 >> FR.LANE_CP2) & 0xffff, 34_406, "CP2");
            assertEq((w2 >> FR.LANE_CP3) & 0xffff, 34_406, "CP3");
            uint256 q = (w2 >> FR.LANE_PUB) & 0xffff;
            assertEq(q, 34_078, "ENS = 34,406 - 0.01: still above 1");
            assertGe(q, 1 << 15, "lane 192 >= 2^15");
            (uint64 qEns,,,,,,) = fr.predictNow(m);
            assertEq(qEns, 34_078 * FR.WAD_PER_Q15, "predictNow: the committed lane, raw");
            assertGt(qEns, 1e18, "a view may exceed 1e18 (D43, documented)");
        }
        // Hop B of T = 1: the first (CLOSED status) publish carries ring[1]'s lane 192, cut to 1.
        (, Vm.Log[] memory logs) = _hopBLogs(1);
        Req[] memory rs = _requests(logs, address(fr));
        assertEq(rs.length, 1, "the first status publish");
        assertEq(rs[0].q90.length, 3);
        (, uint256 last) = fr.pub();
        for (uint256 k; k < 3; ++k) {
            assertEq(rs[0].q90[k], 1e18, "the store receives exactly 1e18");
            assertEq(uint64(last >> (64 * k)), 1e18, "lastQ90 holds the published (cut) value");
        }
        if (_learnDue(1)) _hopC(1);
        // T = 2 .. H, then hop B of T = 1 + H matures the commitment of T = 1.
        for (uint256 i; i < H - 1; ++i) {
            _tickSplit();
        }
        _tick();
        (, logs) = _hopBLogs(1 + H);
        uint256 seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(fr) || logs[i].topics[0] != SCORED) continue;
            (, uint64 y, uint256 committed, bool covered) = abi.decode(logs[i].data, (uint8, uint64, uint256, bool));
            assertEq((committed >> FR.RING_TICK_SHIFT) & 0xffffff, 1, "the commitment of T = 1");
            assertEq(y, 1e18, "the locked label y = 1");
            assertEq((committed >> FR.LANE_PUB) & 0xffff, 34_078);
            assertTrue(covered, "the label counts as covered");
            ++seen;
        }
        assertEq(seen, 3);
        for (uint8 m; m < 3; ++m) {
            I.SlotView memory v = fr.slotState(m);
            assertEq(v.n, 1);
            assertEq(v.covered, 1, "coverage counts it");
            assertEq(v.coveredHighU, 1, "and in the u >= 0.95 stratum");
            assertEq(v.thetaQ24[FR.TH_ENS], MINUS_1PCT - 13, "ENS's ACI saw a cover (-13)");
        }

        // D44: 21 more maturities (22 x 3 = 66 labels): the first block of 64 closes. CP1 stays above 1 (theta_CP1
        // falls by 420 Q24 a label) and so does ENS, so every published and CP1 loss is 0 and no tick bets.
        if (_learnDue(1 + H)) _hopC(1 + H);
        for (uint256 i; i < 21; ++i) {
            _tickSplit();
        }
        I.ScoreView memory sv = fr.scores();
        assertEq(sv.blocksDone, 1, "one block closed");
        assertEq(sv.windowLabels, 64);
        assertEq(sv.windowCovered, 64, "every locked label covered");
        assertEq(sv.lossPubWad, 0, "ENS (34,078 and up) scored as 1 = y: loss 0 (D43 as written: q - y)");
        assertEq(sv.lossRefWad, 0, "CP1 (34,406 and down to ~34,388) scored as 1: loss 0");
        for (uint256 j; j < 16; ++j) {
            assertEq(sv.logEQ24[j], 0, "den = 0 at every tick: no bet");
        }
        (Params memory p,,,) = fr.config();
        for (uint8 m; m < 3; ++m) {
            I.SlotView memory v = fr.slotState(m);
            assertEq(v.n, 22);
            assertEq(v.covered, 22);
            assertEq(v.thetaQ24[FR.TH_ENS], MINUS_1PCT - 13 * 22, "ENS: -13 per covered label (ACI unchanged)");
            int256 tCp1 = PLUS_5PCT;
            for (uint256 k; k < 22; ++k) {
                (tCp1,) = ForesightScore.aci(tCp1, p.gCp, false, 0);
            }
            assertEq(v.thetaQ24[FR.TH_CP1], tCp1, "CP1: its cover step per label");
            assertLt(tCp1, PLUS_5PCT, "theta_CP1 moved down");
        }
    }

    int32 internal constant BIAS_1_5 = 25_165_824; // 1.5 in Q24

    /// D44 (2): q*_FRZ at maturity is on the wide grid like every other lane. A frozen head F = bias 1.5 (every other
    /// lane 0) gives q*_FRZ = 1.5 + theta_FRZ at every commitment. `predictNow` returns it raw (1.5e18 > 1e18 at the
    /// install, theta_FRZ = 0); hop B writes it raw into lane 240 (49,152 > 2^15 for the commitment of T = 1; D43
    /// wrote `q15Clamped`'s 32,768); and it is scored as min(FRZ, 1): over the first 64-label block the window's FRZ
    /// loss equals the sum of loss10(y, min(lane 240, 2^15)) over the Scored labels, not the raw lanes' sum.
    function test_d44_frzWide() public {
        _deploy(FR.MODE_MODEL, H, true);
        I.InitState memory st = _state(0, 0, 0, false);
        delete st.f;
        st.f[5] = uint256(uint32(BIAS_1_5)) << 64; // the bias lane (42) of the frozen head
        fr.initState(keccak256(abi.encode(st)), st);
        _tick(); // init, T = 0
        _randomFlows(1, 3);
        _tick(); // hop A of T = 1
        for (uint8 m; m < 3; ++m) {
            (,,,,,, uint64 qF) = fr.predictNow(m);
            assertEq(qF, 49_152 * FR.WAD_PER_Q15, "predictNow: FRZ = 1.5, raw");
            assertGt(qF, 1e18, "a view may exceed 1e18 (D44, documented)");
        }
        assertEq(Q.q15Clamped(int256(BIAS_1_5)), 1 << 15, "D43 cut it to 1 at maturity");
        uint64 t = 1;
        _hopB(t);
        if (_learnDue(t)) _hopC(t);
        uint256 n;
        uint256 sumCap; // 10 rho on min(lane 240, 2^15), the first 64 labels
        uint256 sumRaw; // the same on the raw lane
        while (n < 64) {
            _randomFlows(uint256(keccak256(abi.encode("frz", t))), 3);
            _tick();
            ++t;
            (, Vm.Log[] memory logs) = _hopBLogs(t);
            if (_learnDue(t)) _hopC(t);
            for (uint256 i; i < logs.length && n < 64; ++i) {
                if (logs[i].emitter != address(fr) || logs[i].topics[0] != SCORED) continue;
                (, uint64 y, uint256 committed,) = abi.decode(logs[i].data, (uint8, uint64, uint256, bool));
                uint256 q = (committed >> FR.LANE_FRZ) & 0xffff;
                assertGt(q, 1 << 15, "lane 240 holds the raw q*_FRZ, above 1");
                if (n < 3) assertEq(q, 49_152, "the commitment of T = 1: predictNow's value");
                uint256 yq = y / FR.WAD_PER_Q15;
                sumCap += ForesightScore.loss10(yq, q > 1 << 15 ? 1 << 15 : q);
                sumRaw += ForesightScore.loss10(yq, q);
                ++n;
            }
        }
        I.ScoreView memory sv = fr.scores();
        assertEq(sv.blocksDone, 1, "one block closed");
        assertEq(sv.lossFrzWad, sumCap * FR.WAD_PER_Q15 / 10, "FRZ scored as min(FRZ, 1)");
        assertGt(sumRaw, sumCap, "the raw lane would have been charged more");
    }

    /// D43: whatever the state (random offsets in [-0.2, 0.3], a random Hedge book, u in [0.9, 1] or locked at 1), the
    /// q90 that leaves the chain is min(lane 192, 2^15) in WAD, exactly, so never above 1e18, and `lastQ90` never holds
    /// more; the committed lane itself (and `predictNow`) may exceed 1.
    function test_d43_storeValueNeverAbove1(uint256 seed) public {
        // setUp's instance: MODEL, split, init tick done, nothing published yet.
        uint256 r = uint256(keccak256(abi.encode(seed)));
        I.InitState memory st;
        (st.w, st.f, st.v) = fr.weights();
        for (uint256 m; m < 3; ++m) {
            uint256 rm = uint256(keccak256(abi.encode(r, m)));
            tba[m] = rm % 3 == 0 ? tsa[m] : tsa[m] * (9000 + (rm >> 8) % 1001) / 10_000;
            st.tsa[m] = uint128(tsa[m]);
            st.tba[m] = uint128(tba[m]);
            for (uint256 k; k < 7; ++k) {
                uint256 rk = uint256(keccak256(abi.encode(rm, k)));
                // biased to positive offsets, so that lanes above 1 are common
                st.theta[m][k] = int32(FR.THETA_LO_Q24 + int256(rk % uint256(FR.THETA_HI_Q24 - FR.THETA_LO_Q24 + 1)));
                if (rk % 3 == 0 && st.theta[m][k] < 0) st.theta[m][k] = -st.theta[m][k];
            }
            uint256 top = (rm >> 40) % 5;
            for (uint256 i; i < 5; ++i) {
                if (i == top) continue;
                int256 v = -int256((rm >> (48 + 8 * i)) % 256) << 19; // down to about -2^27 (Q24)
                st.hedge[m] |= (uint256(v) & 0xffffffff) << (32 * i);
            }
        }
        fr.initState(keccak256(abi.encode(st)), st);
        _tick(); // init
        vm.recordLogs();
        _tick(); // hop A
        (uint64 T, uint256[] memory words) = _committed(vm.getRecordedLogs());
        (, Vm.Log[] memory logs) = _hopBLogs(T);
        Req[] memory rs = _requests(logs, address(fr));
        assertEq(rs.length, 1, "the first status publish");
        (, uint256 last) = fr.pub();
        for (uint8 k; k < 3; ++k) {
            uint256 lane = (words[k] >> FR.LANE_PUB) & 0xffff;
            uint256 want = (lane > 1 << 15 ? 1 << 15 : lane) * FR.WAD_PER_Q15;
            assertEq(rs[0].q90[k], want, "q90 = min(lane 192, 2^15) in WAD");
            assertLe(rs[0].q90[k], 1e18, "never above 1e18");
            assertEq(uint64(last >> (64 * k)), want);
            (uint64 qEns,,,,,,) = fr.predictNow(k);
            assertEq(qEns, lane * FR.WAD_PER_Q15, "predictNow: the raw lane");
        }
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
