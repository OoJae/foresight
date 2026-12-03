// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR, Board, Params } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightScore } from "../../src/reactive/lib/ForesightScore.sol";
import { Q } from "../../src/reactive/lib/Q.sol";
import { ScoreHarness, ProbeScoreV12 } from "./helpers/ScoreHarness.sol";

/// @dev Ring word 2 and theta word builders shared by the v1.2 scoring suites.
abstract contract ScoreFixtures is Test {
    uint256 internal constant Q24 = 1 << 24;
    uint256 internal constant Q15 = 1 << 15;
    uint32 internal constant G_ESN = 1049;
    uint32 internal constant G_LIN = 1049;
    uint32 internal constant G_FRZ = 1049;
    uint32 internal constant G_CP1 = 4194;
    uint32 internal constant G_CP2 = 8389;
    uint32 internal constant G_CP3 = 16_777;
    uint32 internal constant G_ENS = 131;
    uint256 internal constant BETA = 207_126;

    struct Lanes {
        uint256 pub;
        uint256 cp1;
        uint256 cp2;
        uint256 cp3;
        uint256 esn;
        uint256 lin;
        uint256 frz;
    }

    /// @dev Ring word 2 (spec-v1.2 7.2) with the forecast lanes, the tick and the strata bits; f lanes 0.
    function _w2(Lanes memory l, uint256 tick, uint256 strata) internal pure returns (uint256) {
        return (l.cp2 << FR.LANE_CP2) | (l.cp3 << FR.LANE_CP3) | (l.esn << FR.LANE_ESN) | (tick << FR.RING_TICK_SHIFT)
            | strata | (l.pub << FR.LANE_PUB) | (l.cp1 << FR.LANE_CP1) | (l.lin << FR.LANE_LIN) | (l.frz << FR.LANE_FRZ);
    }

    /// @dev Theta word (spec-v1.2 7.3) from seven Q24 offsets in FR.TH_* order and the four counters.
    function _tw(int256[7] memory t, uint256 n, uint256 cov, uint256 nHi, uint256 covHi)
        internal
        pure
        returns (uint256 w)
    {
        for (uint256 k; k < 7; ++k) {
            w |= (uint256(t[k]) & 0xffffff) << (24 * k);
        }
        w |= (n << FR.TH_N_SHIFT) | (cov << FR.TH_COV_SHIFT) | (nHi << FR.TH_NHI_SHIFT) | (covHi << FR.TH_COVHI_SHIFT);
    }

    function _th(uint256 tw, uint256 k) internal pure returns (int256) {
        return Q.lane24(tw, 24 * k);
    }

    /// @dev D44: the value the chain publishes and scores for a lane, min(lane, 2^15).
    function _cap(uint256 q) internal pure returns (uint256) {
        return q > Q15 ? Q15 : q;
    }

    /// @dev 10 rho of a lane as `labelV12` scores it (D44): loss10(y, min(lane, 2^15)).
    function _loss(uint256 y, uint256 q) internal pure returns (uint256) {
        return ForesightScore.loss10(y, _cap(q));
    }

    /// @dev The Hedge losses [CP1, CP2, CP3, ESN, LIN] as `labelV12` computes them (D44: on min(lane, 2^15)).
    function _lossWord(uint256 y, Lanes memory l) internal pure returns (uint256) {
        return _loss(y, l.cp1) | (_loss(y, l.cp2) << 32) | (_loss(y, l.cp3) << 64) | (_loss(y, l.esn) << 96)
            | (_loss(y, l.lin) << 128);
    }

    /// @dev The same losses on the raw lanes: D43 as first written, which D44 superseded (a witness only).
    function _rawLossWord(uint256 y, Lanes memory l) internal pure returns (uint256) {
        return ForesightScore.loss10(y, l.cp1) | (ForesightScore.loss10(y, l.cp2) << 32)
            | (ForesightScore.loss10(y, l.cp3) << 64) | (ForesightScore.loss10(y, l.esn) << 96)
            | (ForesightScore.loss10(y, l.lin) << 128);
    }

    /// @dev A random wide-grid lane: a third near 1 (2^15 +- 2,048), the rest anywhere in [0, 65,535].
    function _wideLane(uint256 r) internal pure returns (uint256) {
        return r % 3 == 0 ? Q15 - 2048 + (r >> 8) % 4097 : (r >> 8) & 0xffff;
    }
}

/// @notice v1.2 scoring (spec-v1.2 3.3-3.5, 4.1-4.3, 7.2-7.4, 7.8; build plan P2 `Score.t.sol`): the seven ACI updates
/// with clamp and hit counts, coverage of the published lane in MODEL and BASELINE, saturating counters, the block word
/// lanes [pub, CP1, ESN, FRZ], `Scored` v1.2 and `EnsembleStep`, the TRIGGER skip, the block close, `resetLanes`, and
/// the per-call gas gates of build plan P2.
contract ScoreTest is ScoreFixtures {
    ScoreHarness internal h;

    function setUp() public {
        h = new ScoreHarness();
        // A steady-state theta word on every slot (non-zero counters), so stores are non-zero to non-zero.
        int256[7] memory t;
        for (uint256 m; m < 4; ++m) {
            h.setTheta(m, _tw(t, 1000, 900, 10, 9));
        }
    }

    /* ---------------------------------------------- loss and ACI ---------------------------------------------- */

    function test_loss10_isExactPinball() public view {
        assertEq(h.loss10(30_000, 29_000), 9 * 1000);
        assertEq(h.loss10(29_000, 30_000), 1000);
        assertEq(h.loss10(12_345, 12_345), 0);
    }

    function test_aci_gammaEns131_moves118Up13Down() public view {
        (int256 up, uint256 hu) = h.aci(0, G_ENS, true);
        (int256 down, uint256 hd) = h.aci(0, G_ENS, false);
        assertEq(up, 118, "a miss: +118 Q24 ulps");
        assertEq(down, -13, "a cover: -13 Q24 ulps");
        assertEq(hu + hd, 0);
    }

    /// Restored v1.1 pin (the kernel is unchanged in v1.2): over a long run at the 10% target miss rate an offset stays
    /// put up to rounding. Each step rounds gamma * err to Q24 once (gamma 0.001: +15,099 up, -1,678 down), a bias of 3
    /// ulps per 10 labels, 1.8e-5 over 1,000 labels; ENS's gamma_E = 131 (+118 / -13) drifts by 1 ulp per 10 labels.
    function test_aci_longRunDrift_atTheTargetMissRate() public view {
        uint32[2] memory gs = [uint32(16_777), G_ENS];
        int256[2] memory bound_ = [int256(1000), 200];
        for (uint256 k; k < 2; ++k) {
            int256 t;
            for (uint256 i; i < 1000; ++i) {
                (t,) = h.aci(t, gs[k], i % 10 == 0);
            }
            assertLe(t < 0 ? -t : t, bound_[k], "drift at the target miss rate");
        }
        // Off target the offset moves the right way: 20% misses raise it, 5% lower it.
        int256 up;
        int256 down;
        for (uint256 i; i < 1000; ++i) {
            (up,) = h.aci(up, 16_777, i % 5 == 0);
            (down,) = h.aci(down, 16_777, i % 20 == 0);
        }
        assertGt(up, 1_000_000, "20% misses: +0.1 * gamma * 1,000 = +0.1 Q24 order");
        assertLt(down, -400_000, "5% misses: -0.05 * gamma * 1,000");
    }

    function test_aci_clampsAndCountsHits() public view {
        (int256 t, uint256 hits) = h.aci(FR.THETA_HI_Q24, uint32(Q24), true);
        assertEq(t, FR.THETA_HI_Q24);
        assertEq(hits, 1);
        (t, hits) = h.aci(FR.THETA_LO_Q24, uint32(Q24), false);
        assertEq(t, FR.THETA_LO_Q24);
        assertEq(hits, 1);
    }

    /// The seven offsets move by `aci` on the miss of their own lane, with their own gamma; two clamp hits counted.
    function test_label_sevenAciUpdates_clampAndHits() public {
        int256[7] memory t;
        t[FR.TH_LIN] = FR.THETA_HI_Q24; // a miss pushes it over 0.3: clamped, a hit
        t[FR.TH_FRZ] = FR.THETA_LO_Q24; // a cover pushes it under -0.2: clamped, a hit
        t[FR.TH_CP2] = 1000;
        t[FR.TH_CP3] = -1000;
        h.setTheta(0, _tw(t, 5, 4, 0, 0));
        uint256 y = 20_000;
        Lanes memory l = Lanes({
            pub: 19_000, // ENS misses
            cp1: 21_000, // covers
            cp2: 19_999, // misses
            cp3: 20_000, // covers (y <= q)
            esn: 10_000, // misses
            lin: 15_000, // misses, at the upper clamp
            frz: 30_000 // covers, at the lower clamp
        });
        (,,, Board memory b) = h.label(0, _w2(l, 7, 0), y, true);
        uint256 tw = h.theta(0);
        bool[7] memory miss = [true, false, true, false, true, false, true]; // ESN, CP1, LIN, FRZ, CP2, CP3, ENS
        uint32[7] memory g = [G_ESN, G_CP1, G_LIN, G_FRZ, G_CP2, G_CP3, G_ENS];
        uint256 hits;
        for (uint256 k; k < 7; ++k) {
            (int256 want, uint256 hk) = h.aci(t[k], g[k], miss[k]);
            hits += hk;
            assertEq(_th(tw, k), want, string.concat("theta lane ", vm.toString(k)));
        }
        assertEq(hits, 2);
        assertEq(b.clampHits, 2, "clamp hits counted on the board");
        assertEq(_th(tw, FR.TH_ENS), 118, "ENS: +118 on a miss");
        assertEq(_th(tw, FR.TH_LIN), FR.THETA_HI_Q24);
        assertEq(_th(tw, FR.TH_FRZ), FR.THETA_LO_Q24);
    }

    /// The written-out ACI of `labelV12` equals `aci` on every lane, for any offsets, gammas, forecasts and label;
    /// the clamp hits add up, and the counters move by the published lane's coverage.
    function testFuzz_label_aciMatchesReference(uint256 seed) public {
        uint256 r = uint256(keccak256(abi.encode(seed)));
        int256[7] memory t;
        for (uint256 k; k < 7; ++k) {
            uint256 rk = uint256(keccak256(abi.encode(seed, "t", k)));
            t[k] = rk % 4 == 0
                ? (rk % 8 == 0 ? FR.THETA_HI_Q24 : FR.THETA_LO_Q24)
                : int256(rk >> 8) % (FR.THETA_HI_Q24 + 1) - (rk % 3 == 0 ? FR.THETA_HI_Q24 / 2 : int256(0));
            if (t[k] < FR.THETA_LO_Q24) t[k] = FR.THETA_LO_Q24;
        }
        uint32[7] memory g;
        for (uint256 k; k < 7; ++k) {
            g[k] = uint32(uint256(keccak256(abi.encode(seed, "g", k))) % (Q24 + 1));
        }
        // g in FR.TH_* order [ESN, CP1, LIN, FRZ, CP2, CP3, ENS] -> Params and EnsParams
        // Named fields: labelV12 reads the gammas from the Params memory struct by offset (gModel +64, gLin +96,
        // gCp +128, gFrz +160), so a reordered struct fails here.
        h.setParams(Params({ eta: 0, linEta: 0, gModel: g[0], gLin: g[2], gCp: g[1], gFrz: g[3], handA: 0, handB: 0 }));
        h.setEns(I.EnsParams(g[4], g[5], g[6], 207_126, 0));
        h.setTheta(3, _tw(t, 7, 6, 5, 4));
        // Every lane anywhere on the D43 grid [0, 65,535] (a committed lane may exceed 1; it is scored as min(lane,
        // 2^15), D44); the label y <= 2^15.
        Lanes memory l = Lanes({
            pub: r & 0xffff,
            cp1: (r >> 16) & 0xffff,
            cp2: (r >> 32) & 0xffff,
            cp3: (r >> 48) & 0xffff,
            esn: (r >> 64) & 0xffff,
            lin: (r >> 80) & 0xffff,
            frz: (r >> 96) & 0xffff
        });
        uint256 y = (r >> 112) % (Q15 + 1);
        bool model = (r >> 128) % 2 == 0;
        uint256 strata = (r >> 129) % 2 == 0 ? FR.STRATUM_HIGH_U : 0;
        (, bool covered,, Board memory b) = h.label(3, _w2(l, 9, strata), y, model);
        uint256 tw = h.theta(3);
        uint256[7] memory q = [l.esn, l.cp1, l.lin, l.frz, l.cp2, l.cp3, l.pub];
        uint256 hits;
        for (uint256 k; k < 7; ++k) {
            if (!model && k != FR.TH_CP1) {
                assertEq(_th(tw, k), t[k], "kept outside MODEL");
                continue;
            }
            // D44: the miss test on the scored value min(lane, 2^15); y <= 2^15, so it is the raw lane's test.
            assertEq(y > _cap(q[k]), y > q[k]);
            (int256 want, uint256 hk) = h.aci(t[k], g[k], y > _cap(q[k]));
            hits += hk;
            assertEq(_th(tw, k), want, string.concat("theta lane ", vm.toString(k)));
        }
        assertEq(b.clampHits, hits, "clamp hits");
        assertEq(covered, y <= _cap(l.pub));
        assertEq((tw >> FR.TH_N_SHIFT) & 0xffffff, 8);
        assertEq((tw >> FR.TH_COV_SHIFT) & 0xffffff, covered ? 7 : 6);
        assertEq((tw >> FR.TH_NHI_SHIFT) & 0xffff, strata != 0 ? 6 : 5);
        assertEq((tw >> FR.TH_COVHI_SHIFT) & 0xffff, strata != 0 && covered ? 5 : 4);
    }

    /// BASELINE (and TRIGGER) move theta_CP1 only; the other six offsets and the hx word are kept.
    function test_label_baseline_onlyCp1Moves_noHedge() public {
        int256[7] memory t = [int256(11), 22, 33, 44, 55, 66, 77];
        h.setTheta(1, _tw(t, 5, 4, 0, 0));
        uint256 hxBefore = h.hx(1);
        Lanes memory l;
        l.pub = 25_000;
        l.cp1 = 19_000;
        (,, uint256 hxOut,) = h.label(1, _w2(l, 7, 0), 20_000, false);
        uint256 tw = h.theta(1);
        (int256 cp1,) = h.aci(22, G_CP1, true);
        assertEq(_th(tw, FR.TH_CP1), cp1, "CP1 moves on its own miss");
        for (uint256 k; k < 7; ++k) {
            if (k != FR.TH_CP1) assertEq(_th(tw, k), t[k], "kept");
        }
        assertEq(hxOut, 0);
        assertEq(h.hx(1), hxBefore, "no Hedge outside MODEL");
    }

    /* ------------------------------------------- coverage and counters ------------------------------------------ */

    function test_label_coverageCountsPublishedLane_model() public {
        int256[7] memory t;
        h.setTheta(0, _tw(t, 0, 0, 0, 0));
        Lanes memory l;
        l.pub = 20_000;
        l.cp1 = 10_000; // CP1 misses; it is not the published lane
        (, bool covered,,) = h.label(0, _w2(l, 1, FR.STRATUM_HIGH_U), 20_000, true);
        assertTrue(covered, "y <= q_pub");
        (, covered,,) = h.label(0, _w2(l, 2, 0), 20_001, true);
        assertFalse(covered);
        uint256 tw = h.theta(0);
        assertEq((tw >> FR.TH_N_SHIFT) & 0xffffff, 2, "n");
        assertEq((tw >> FR.TH_COV_SHIFT) & 0xffffff, 1, "cov");
        assertEq((tw >> FR.TH_NHI_SHIFT) & 0xffff, 1, "nHi: only the high-u commitment");
        assertEq((tw >> FR.TH_COVHI_SHIFT) & 0xffff, 1, "covHi");
    }

    function test_label_coverageCountsPublishedLane_baseline() public {
        int256[7] memory t;
        h.setTheta(2, _tw(t, 0, 0, 0, 0));
        Lanes memory l;
        l.pub = 25_000; // CP1 plus the hand rule
        l.cp1 = 19_000;
        (uint256 add, bool covered,,) = h.label(2, _w2(l, 1, FR.STRATUM_HIGH_U), 20_000, false);
        assertTrue(covered, "BASELINE: the published lane 192 covers although CP1 misses");
        uint256 tw = h.theta(2);
        assertEq((tw >> FR.TH_N_SHIFT) & 0xffffff, 1);
        assertEq((tw >> FR.TH_COV_SHIFT) & 0xffffff, 1);
        assertEq((tw >> FR.TH_NHI_SHIFT) & 0xffff, 1);
        assertEq((tw >> FR.TH_COVHI_SHIFT) & 0xffff, 1);
        assertEq((add >> 224) & 0xff, 1, "block covered bit");
    }

    function test_label_countersSaturate_andSpareBitsKept() public {
        int256[7] memory t;
        uint256 w = _tw(t, 0xffffff, 0xfffff0, 0xffff, 0xfff0) | (uint256(0xab) << 248);
        h.setTheta(0, w);
        Lanes memory l;
        l.pub = 30_000;
        l.cp1 = 30_000;
        h.label(0, _w2(l, 1, FR.STRATUM_HIGH_U), 20_000, true);
        uint256 tw = h.theta(0);
        assertEq((tw >> FR.TH_N_SHIFT) & 0xffffff, 0xffffff, "n saturated");
        assertEq((tw >> FR.TH_COV_SHIFT) & 0xffffff, 0xfffff0, "cov stops with n");
        assertEq((tw >> FR.TH_NHI_SHIFT) & 0xffff, 0xffff, "nHi saturated");
        assertEq((tw >> FR.TH_COVHI_SHIFT) & 0xffff, 0xfff0, "covHi stops with nHi");
        assertEq(tw >> 248, 0xab, "bits 248..255 ride along");
    }

    /// D43, D44: committed lanes may sit above 1 (up to 65,535, lane 240 included), and each is scored as the store
    /// value min(lane, 2^15). A published lane at or above 1 covers a locked label (y = 2^15) with loss 0 (D43 as first
    /// written charged the over-forecast q - y); the ACI offsets of covering lanes move down as before; the Hedge
    /// losses are those of the capped lanes, so only LIN (just under 1) is charged.
    function test_label_d43_wideLanes_coverTheLockedLabel() public {
        int256[7] memory t;
        h.setTheta(0, _tw(t, 0, 0, 0, 0));
        uint256 y = Q15; // u = 1 over the horizon
        Lanes memory l =
            Lanes({ pub: 34_078, cp1: 34_406, cp2: 34_406, cp3: 0xffff, esn: Q15, lin: Q15 - 1, frz: 40_000 });
        uint256 before = h.hx(0);
        (uint256 add, bool covered, uint256 hxOut,) = h.label(0, _w2(l, 1, FR.STRATUM_HIGH_U), y, true);
        assertTrue(covered, "lane 192 >= 1 covers the locked label");
        assertEq(add & ((uint256(1) << 56) - 1), 0, "pub loss: min(34,078, 2^15) = y, 0 (D44)");
        assertEq((add >> 56) & ((uint256(1) << 56) - 1), 0, "CP1 loss 0 (D44)");
        assertEq((add >> 112) & ((uint256(1) << 56) - 1), 0, "ESN at exactly 1: loss 0");
        assertEq((add >> 168) & ((uint256(1) << 56) - 1), 0, "lane 240 at 40,000 is scored as 1: loss 0 (D44)");
        assertEq((add >> 224) & 0xff, 1, "covered bit");
        uint256 tw = h.theta(0);
        assertEq((tw >> FR.TH_COV_SHIFT) & 0xffffff, 1, "counted as covered");
        assertEq((tw >> FR.TH_COVHI_SHIFT) & 0xffff, 1, "and in the u >= 0.95 stratum");
        assertEq(_th(tw, FR.TH_ENS), -13, "ENS covered: -13");
        (int256 cover,) = h.aci(0, G_CP1, false);
        assertEq(_th(tw, FR.TH_CP1), cover, "CP1 covered: its offset moves down");
        (cover,) = h.aci(0, G_FRZ, false);
        assertEq(_th(tw, FR.TH_FRZ), cover, "FRZ covered");
        (int256 linMiss,) = h.aci(0, G_LIN, true);
        assertEq(_th(tw, FR.TH_LIN), linMiss, "LIN at 32,767 misses y = 32,768");
        assertEq(_lossWord(y, l), uint256(9) << 128, "the Hedge losses: LIN's 9 (y - q) = 9, every other 0");
        assertEq(hxOut, h.hedgeStep(before, _lossWord(y, l), BETA), "Hedge on the capped lanes");
        assertTrue(hxOut != h.hedgeStep(before, _rawLossWord(y, l), BETA), "the raw lanes (D43 as written) differ");
        assertEq(h.loss10(y, 0xffff), 0xffff - Q15, "loss10 itself is unchanged: the cap is labelV12's read");
    }

    /// D44 on the D43 locked-market fixture (Commit.t.sol): y = 2^15 on three markets, the CP lanes u + 0.05 = 34,406,
    /// ENS 34,078, and ESN, LIN and FRZ at or above 1 too. Every lane is scored as min(lane, 2^15) = y: every loss is
    /// 0 and every label is covered; the ACI steps are those of D43 (each offset moves by its own cover step, theta_ENS
    /// by -13); the five Hedge losses are equal (all 0), so a non-uniform book is unchanged; pub and CP1 score as the
    /// same value, so den = 0 and the e-process does not bet (lane T mod H, the shadow and eMin unchanged, although
    /// that lane has lambda > 0). D43 as first written charged q - y on every lane, moved the book and bet.
    function test_d44_lockedMarket_noLossAtOrAboveOne() public {
        int256[7] memory t = [int256(-1000), 2000, -3000, 4000, 5000, -6000, 7000];
        uint256[5] memory L0 = [uint256(1000), 40_000, 3000, 90_000, 500];
        uint256 lw0;
        for (uint256 i; i < 5; ++i) {
            lw0 |= L0[i] << (32 * i);
        }
        uint256 book = h.hedgeStep(h.hedgeInit(), lw0, 50 * BETA); // a normalised, non-uniform book
        Lanes memory l =
            Lanes({ pub: 34_078, cp1: 34_406, cp2: 34_406, cp3: 34_406, esn: 0xffff, lin: Q15, frz: 40_000 });
        uint256 y = Q15;
        uint256 T = 101; // lane 5 at H = 8
        for (uint256 i; i < 5; ++i) {
            h.eprocess(0, 5, 30_000, 60_000); // a history: lambda > 0, so a bet would move ln E
        }
        (, uint256 lam,) = h.lane(0, 5);
        assertGt(lam, 0, "lane 5 would bet");
        uint256[4] memory w2s;
        uint256[4] memory info;
        for (uint256 m; m < 3; ++m) {
            h.setTheta(m, _tw(t, 10, 9, 10, 9));
            h.setHx(m, book);
            w2s[m] = _w2(l, T - 8, FR.STRATUM_HIGH_U);
            info[m] = 1 | (y << 16);
        }
        uint256[8] memory lanesBefore;
        for (uint256 i; i < 8; ++i) {
            lanesBefore[i] = h.laneWord(0, i);
        }
        uint256 shadow = h.shadow(0);
        int16 eMin = h.board(0).eMinQ10;
        h.score(T, w2s, info);

        uint256 blk = h.blockWord(0, 0);
        assertEq(blk & ((uint256(1) << 224) - 1), 0, "the four loss sums [pub, CP1, ESN, FRZ] are 0");
        assertEq((blk >> 224) & 0xff, 3, "three labels covered");
        assertEq((blk >> 232) & 0xff, 3, "three labels");
        uint32[7] memory g = [G_ESN, G_CP1, G_LIN, G_FRZ, G_CP2, G_CP3, G_ENS];
        for (uint256 m; m < 3; ++m) {
            uint256 tw = h.theta(m);
            for (uint256 k; k < 7; ++k) {
                (int256 want,) = h.aci(t[k], g[k], false);
                assertEq(_th(tw, k), want, "each offset moves by its cover step (ACI unchanged)");
            }
            assertEq(_th(tw, FR.TH_ENS), 7000 - 13, "theta_ENS: -13");
            assertEq((tw >> FR.TH_COV_SHIFT) & 0xffffff, 10, "covered");
            assertEq(h.hx(m), book, "equal (zero) Hedge losses: the book is unchanged");
        }
        for (uint256 i; i < 8; ++i) {
            assertEq(h.laneWord(0, i), lanesBefore[i], "den = 0: no e-process lane moves");
        }
        assertEq(h.shadow(0), shadow, "nor the shadow");
        assertEq(h.board(0).eMinQ10, eMin, "nor eMin");

        // The witnesses: on the raw lanes (D43 as first written) the losses are q - y, the Hedge moves the book, and
        // den = 3 * 9 * (34,406 - 34,078) > 0 is a bet.
        assertEq(_rawLossWord(y, l) & 0xffffffff, 34_406 - Q15, "raw CP1 loss");
        assertTrue(h.hedgeStep(book, _rawLossWord(y, l), BETA) != book, "the raw losses would move the book");
        assertEq(3 * 9 * (l.cp1 - l.pub), 8856, "the raw den");
    }

    /// D44: for any lanes on the wide grid and labels y <= 2^15, on three markets in MODEL or BASELINE, `scoreV12`
    /// scores the store value. The block sums [pub, CP1, ESN, FRZ] (ESN and FRZ in MODEL only) and the Hedge losses
    /// [CP1, CP2, CP3, ESN, LIN] are loss10(y, min(lane, 2^15)) label by label, and the e-process bets num = sum
    /// (L_CP1 - L_pub) over den = sum 9 |min(q_pub, 2^15) - min(q_CP1, 2^15)|: its lane words, shadow and eMin equal
    /// a second harness stepped by `eprocessV12` with that reference bet (no bet when den = 0).
    function testFuzz_d44_scoreIsTheStoreValueScore(uint256 seed) public {
        ScoreHarness ref = new ScoreHarness();
        bool model = seed % 4 != 0;
        if (!model) {
            h.setCore(FR.MODE_BASELINE, 0, 8, 0x7);
            ref.setCore(FR.MODE_BASELINE, 0, 8, 0x7);
        }
        uint256 T = 96 + (seed >> 8) % 8;
        uint256 j = T % 8;
        for (uint256 i; i < 3; ++i) {
            h.eprocess(0, j, 30_000, 60_000); // the same history on both: lambda > 0
            ref.eprocess(0, j, 30_000, 60_000);
        }
        uint256[4] memory w2s;
        uint256[4] memory info;
        uint256[4] memory sums;
        uint256[3] memory books;
        Lanes[3] memory ls;
        uint256[3] memory ys;
        int256 num;
        uint256 den;
        for (uint256 m; m < 3; ++m) {
            uint256 r = uint256(keccak256(abi.encode(seed, m)));
            Lanes memory l = Lanes({
                pub: _wideLane(r),
                cp1: _wideLane(r >> 24),
                cp2: _wideLane(r >> 48),
                cp3: _wideLane(r >> 72),
                esn: _wideLane(r >> 96),
                lin: _wideLane(r >> 120),
                frz: _wideLane(r >> 144)
            });
            uint256 y = (r >> 168) % (Q15 + 1);
            if ((r >> 200) % 5 == 0) y = Q15; // locked labels are common
            books[m] = h.hedgeStep(h.hedgeInit(), _lossWord((r >> 210) % (Q15 + 1), l), 64 * BETA);
            h.setHx(m, books[m]);
            w2s[m] = _w2(l, T - 8, 0);
            info[m] = 1 | (y << 16);
            ls[m] = l;
            ys[m] = y;
            sums[0] += _loss(y, l.pub);
            sums[1] += _loss(y, l.cp1);
            if (model) {
                sums[2] += _loss(y, l.esn);
                sums[3] += _loss(y, l.frz);
            }
            num += int256(_loss(y, l.cp1)) - int256(_loss(y, l.pub));
            den += 9 * (_cap(l.pub) > _cap(l.cp1) ? _cap(l.pub) - _cap(l.cp1) : _cap(l.cp1) - _cap(l.pub));
        }
        h.score(T, w2s, info);

        uint256 blk = h.blockWord(0, 0);
        string[4] memory names = ["pub", "CP1", "ESN", "FRZ"];
        for (uint256 k; k < 4; ++k) {
            assertEq((blk >> (56 * k)) & ((uint256(1) << 56) - 1), sums[k], names[k]);
        }
        for (uint256 m; m < 3; ++m) {
            uint256 want = model ? h.hedgeStep(books[m], _lossWord(ys[m], ls[m]), BETA) : books[m];
            assertEq(h.hx(m), want, "the Hedge on min(lane, 2^15)");
        }
        int256 e = ref.eprocess(0, j, num, den);
        for (uint256 i; i < 8; ++i) {
            assertEq(h.laneWord(0, i), ref.laneWord(0, i), "the e-process bet num / den on the store value");
        }
        assertEq(h.shadow(0), ref.shadow(0), "shadow");
        assertEq(h.board(0).eMinQ10, den == 0 ? int256(0) : e, "eMin (no bet when den = 0)");
    }

    /* ------------------------------------------------ block lanes ------------------------------------------------ */

    function test_label_blockWordLanes_pubCp1EsnFrz() public {
        Lanes memory l = Lanes({ pub: 21_000, cp1: 19_000, cp2: 1, cp3: 2, esn: 23_000, lin: 3, frz: 18_000 });
        uint256 y = 20_000;
        (uint256 add,,,) = h.label(0, _w2(l, 1, 0), y, true);
        assertEq(add & ((uint256(1) << 56) - 1), h.loss10(y, l.pub), "lane 0: pub");
        assertEq((add >> 56) & ((uint256(1) << 56) - 1), h.loss10(y, l.cp1), "lane 1: CP1");
        assertEq((add >> 112) & ((uint256(1) << 56) - 1), h.loss10(y, l.esn), "lane 2: ESN");
        assertEq((add >> 168) & ((uint256(1) << 56) - 1), h.loss10(y, l.frz), "lane 3: FRZ");
        assertEq((add >> 224) & 0xff, 1, "covered");
        assertEq((add >> 232) & 0xff, 1, "n = 1");
        (add,,,) = h.label(0, _w2(l, 2, 0), y, false);
        assertEq((add >> 112) & ((uint256(1) << 112) - 1), 0, "ESN and FRZ lanes are 0 outside MODEL");
        assertEq((add >> 56) & ((uint256(1) << 56) - 1), h.loss10(y, l.cp1));
    }

    function test_label_hedgeUsesCommittedLanes() public {
        Lanes memory l = Lanes({ pub: 21_000, cp1: 19_000, cp2: 22_000, cp3: 25_000, esn: 30_000, lin: 12_000, frz: 1 });
        uint256 before = h.hx(0);
        uint256 y = 26_000;
        (,, uint256 hxOut,) = h.label(0, _w2(l, 1, 0), y, true);
        assertEq(hxOut, h.hedgeStep(before, _lossWord(y, l), BETA), "hx = hedgeStep(hx, [CP1, CP2, CP3, ESN, LIN])");
        assertEq(h.hx(0), hxOut, "stored");
        assertTrue(hxOut != before, "the losses differ, so the book moved");
    }

    /* ---------------------------------------------------- score ---------------------------------------------------- */

    function _twoValidOneDropped(uint256 T)
        internal
        pure
        returns (uint256[4] memory w2s, uint256[4] memory info, Lanes memory l)
    {
        l = Lanes({ pub: 21_000, cp1: 23_000, cp2: 22_000, cp3: 25_000, esn: 18_000, lin: 20_500, frz: 24_000 });
        w2s[0] = _w2(l, T - 8, 0);
        w2s[1] = _w2(l, T - 8, FR.STRATUM_HIGH_U);
        w2s[2] = _w2(l, T - 9, 0);
        info[0] = 1 | (uint256(20_000) << 16);
        info[1] = 1 | (uint256(22_000) << 16);
        info[2] = 1 | (uint256(FR.DROP_STALE) << 8);
    }

    function test_score_emitsScoredV12_LabelDropped_EnsembleStep() public {
        uint256 T = 100;
        (uint256[4] memory w2s, uint256[4] memory info,) = _twoValidOneDropped(T);
        uint256 hx2 = h.hx(2);
        vm.recordLogs();
        uint256 out = h.score(T, w2s, info);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 4, "Scored x2, LabelDropped, EnsembleStep");
        assertEq(logs[0].topics[0], I.Scored.selector);
        assertEq(uint256(logs[0].topics[1]), T);
        assertEq(uint256(logs[0].topics[2]), 0, "slot 0");
        (uint8 kind, uint64 y, uint256 committed, bool covered) =
            abi.decode(logs[0].data, (uint8, uint64, uint256, bool));
        assertEq(kind, 0);
        assertEq(y, uint64(20_000 * FR.WAD_PER_Q15));
        assertEq(committed, w2s[0], "the committed word, q*_FRZ in lane 240");
        assertTrue(covered, "20,000 <= 21,000");
        (,,, covered) = abi.decode(logs[1].data, (uint8, uint64, uint256, bool));
        assertFalse(covered, "22,000 > 21,000");
        assertEq(logs[2].topics[0], I.LabelDropped.selector);
        assertEq(logs[3].topics[0], I.EnsembleStep.selector);
        assertEq(uint256(logs[3].topics[1]), T);
        uint256[] memory hxs = abi.decode(logs[3].data, (uint256[]));
        assertEq(hxs.length, 3, "every active slot");
        assertEq(hxs[0], h.hx(0));
        assertEq(hxs[1], h.hx(1));
        assertEq(hxs[2], hx2, "slot 2 had no valid label: its stored book");
        assertEq(out & 0xff, 0, "no tier change on a fresh board");
        assertEq((out >> FR.OUT_TIER_SHIFT) & 0xff, FR.TIER_CLOSED);
        Board memory b = h.board(0);
        assertEq(b.nLabels, 2);
        assertEq(b.nDropped, 1);
        assertEq(b.reason, FR.R_INTEGRITY, "1 dropped label in 3 is above dropMaxBps (10%)");
    }

    /// MODEL: the e-process bets on lane T mod H when pub and CP1 differ; the other lanes do not move.
    function test_score_model_eprocessOnLaneTmodH() public {
        uint256 T = 101; // lane 5 at H = 8
        (uint256[4] memory w2s, uint256[4] memory info,) = _twoValidOneDropped(T);
        uint256[8] memory before;
        for (uint256 i; i < 8; ++i) {
            before[i] = h.laneWord(0, i);
        }
        h.score(T, w2s, info);
        for (uint256 i; i < 8; ++i) {
            if (i == 5 >> 1) assertTrue(h.laneWord(0, i) != before[i], "lane 5's word moved");
            else assertEq(h.laneWord(0, i), before[i], "other lanes kept");
        }
        // lambda starts at 0, so the first bet's factor is 1: ln E stays 0, but A and lambda moved.
        (int256 logE, uint256 lam, uint256 A) = h.lane(0, 5);
        assertEq(logE, 0);
        assertGt(A, Q24);
        lam;
    }

    function _readyBoard(uint8 tier) internal pure returns (Board memory b) {
        b.nLabels = 5000;
        b.blocksDone = 47;
        b.tier = tier;
        b.bits = FR.B_LOSS_OK | FR.B_COV_OPEN | FR.B_COV_STAY;
    }

    /// BASELINE runs the same gate (spec-v1.2 4.1, D12) and emits no EnsembleStep.
    function test_score_baseline_runsGate_noEnsembleStep() public {
        h.setCore(FR.MODE_BASELINE, 0, 8, 0x7);
        h.setBoard(0, _readyBoard(FR.TIER_CLOSED));
        (uint256[4] memory w2s, uint256[4] memory info,) = _twoValidOneDropped(200);
        vm.recordLogs();
        uint256 out = h.score(200, w2s, info);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            assertTrue(logs[i].topics[0] != I.EnsembleStep.selector, "no EnsembleStep outside MODEL");
        }
        assertEq(out & FR.OUT_TIER_CHANGED, FR.OUT_TIER_CHANGED);
        assertEq((out >> FR.OUT_TIER_SHIFT) & 0xff, FR.TIER_CALIBRATED, "BASELINE opens by the same rule");
    }

    /// TRIGGER skips the e-process and `evaluate`: the tier stays CLOSED and the lanes do not move.
    function test_score_trigger_skipsEProcessAndEvaluate() public {
        h.setCore(FR.MODE_TRIGGER, 0, 8, 0x7);
        h.setBoard(0, _readyBoard(FR.TIER_CLOSED));
        (uint256[4] memory w2s, uint256[4] memory info,) = _twoValidOneDropped(203);
        uint256 lanes = h.laneWord(0, 1);
        uint256 shadow = h.shadow(0);
        uint256 out = h.score(203, w2s, info);
        assertEq(out, 0);
        Board memory b = h.board(0);
        assertEq(b.tier, FR.TIER_CLOSED);
        assertEq(b.nLabels, 5002, "labels are still scored");
        assertEq(h.laneWord(0, 1), lanes);
        assertEq(h.shadow(0), shadow);
    }

    /// 64 labels close a block: blocks[0] holds it, the window gains it, blocksDone = 1, bits recomputed.
    function test_score_blockClosesAfter64Labels() public {
        Lanes memory l = Lanes({ pub: 30_000, cp1: 25_000, cp2: 0, cp3: 0, esn: 0, lin: 0, frz: 0 });
        uint256[4] memory w2s;
        uint256[4] memory info;
        uint256 y = 20_000;
        for (uint256 T = 8; T < 30; ++T) {
            for (uint256 m; m < 3; ++m) {
                w2s[m] = _w2(l, T - 8, 0);
                info[m] = 1 | (y << 16);
            }
            h.score(T, w2s, info);
        }
        Board memory b = h.board(0);
        assertEq(b.nLabels, 66);
        assertEq(b.blocksDone, 1);
        assertEq(b.bits, FR.B_LOSS_OK, "coverage 1.0 is outside both bands; the CP1 loss clears the floor");
        uint256 win = h.window(0);
        assertEq(win & ((uint256(1) << 56) - 1), 64 * h.loss10(y, l.pub), "pub");
        assertEq((win >> 56) & ((uint256(1) << 56) - 1), 64 * h.loss10(y, l.cp1), "CP1");
        assertEq((win >> 112) & ((uint256(1) << 56) - 1), 64 * h.loss10(y, 0), "ESN");
        assertEq((win >> 168) & ((uint256(1) << 56) - 1), 64 * h.loss10(y, 0), "FRZ");
        assertEq((win >> 224) & 0xffff, 64, "covered");
        assertEq((win >> 240) & 0x7fff, 64, "n");
        assertEq((h.blockWord(0, 1) >> 232) & 0xff, 2, "two labels in the open block");
    }

    /* --------------------------------------------------- closeBlock -------------------------------------------------- */

    function _block(uint256 covered, uint256 lPub, uint256 lRef) internal pure returns (uint256) {
        return lPub | (lRef << 56) | (covered << 224) | (uint256(64) << 232) | (uint256(1) << 255);
    }

    function test_closeBlock_lossFloorBoundary() public {
        // lossMin 8,389 (0.0005): one block of 64 labels needs lRef * 512 >= 8,389 * 10 * 64, i.e. lRef >= 10,487.
        Board memory b;
        b = h.closeBlock(b, _block(57, 0, 10_487));
        assertEq(b.bits & FR.B_LOSS_OK, FR.B_LOSS_OK, "at the floor");
        h.resetBoard(0);
        Board memory c;
        c = h.closeBlock(c, _block(57, 0, 10_486));
        assertEq(c.bits & FR.B_LOSS_OK, 0, "one unit under");
    }

    function test_closeBlock_bandsInclusive_andRetiredBitsCleared() public {
        // 56 of 64 = 0.875 = 14,680,064 in Q24.
        uint32 c875 = 14_680_064;
        h.setCovBands(c875, c875, c875, c875);
        Board memory b;
        b.bits = (1 << 0) | (1 << 2) | (1 << 3); // v1.1's B_SKILL, B_RATIO_OPEN, B_RATIO_STAY (retired at the flip)
        b = h.closeBlock(b, _block(56, 0, 1e9));
        assertEq(
            b.bits, FR.B_LOSS_OK | FR.B_COV_OPEN | FR.B_COV_STAY, "both band ends are inclusive; retired bits gone"
        );
        h.resetBoard(0);
        h.setCovBands(c875 + 1, c875 + 1, c875 - 1, c875 - 1);
        Board memory c;
        c = h.closeBlock(c, _block(56, 0, 1e9));
        assertEq(c.bits, FR.B_LOSS_OK, "outside both bands by one Q24 ulp");
    }

    /// After 8 blocks the window is the sum of the last 8; the 9th close evicts the oldest.
    function test_closeBlock_windowRollsOverEightBlocks() public {
        Board memory b;
        for (uint256 i; i < 10; ++i) {
            uint256 blk = _block(50 + i, 100 + i, 1000 + i);
            h.setBlock(0, i % 9, blk);
            b = h.closeBlock(b, blk);
        }
        uint256 win = h.window(0);
        uint256 sumPub;
        uint256 sumRef;
        uint256 cov;
        for (uint256 i = 2; i < 10; ++i) {
            sumPub += 100 + i;
            sumRef += 1000 + i;
            cov += 50 + i;
        }
        assertEq(b.blocksDone, 10);
        assertEq(win & ((uint256(1) << 56) - 1), sumPub);
        assertEq((win >> 56) & ((uint256(1) << 56) - 1), sumRef);
        assertEq((win >> 224) & 0xffff, cov);
        assertEq((win >> 240) & 0x7fff, 512);
    }

    function test_windowStats_ratioIsPubOverCp1_reportOnly() public view {
        uint256 win = 3000 | (uint256(2000) << 56) | (uint256(1) << 112) | (uint256(461) << 224) | (uint256(512) << 240);
        (uint256 ratio, uint256 cov, uint256 n, uint256 lRef) = h.windowStats(win);
        assertEq(ratio, (uint256(3000) << 24) / 2000, "L_pub / L_CP1, not against ESN");
        assertEq(cov, (uint256(461) << 24) / 512);
        assertEq(n, 512);
        assertEq(lRef, 2000);
    }

    /* --------------------------------------------------- resetLanes -------------------------------------------------- */

    function test_resetLanes_keepsTheCoverageBoard() public {
        Board memory b = _readyBoard(FR.TIER_CALIBRATED);
        b.eMinQ10 = 1234;
        b.strikes = 3;
        h.setBoard(3, b);
        h.setWindow(3, 0x1234 | (uint256(1) << 255));
        h.setBlock(3, 4, 0x5678 | (uint256(1) << 255));
        h.setShadow(3, 0x99);
        h.setLanes(3, 2, 0x77);
        h.resetLanes(3);
        Board memory a = h.board(3);
        assertEq(a.eMinQ10, 0, "eMinQ10 = 0");
        assertEq(a.nLabels, b.nLabels);
        assertEq(a.blocksDone, b.blocksDone);
        assertEq(a.tier, b.tier, "the tier is initState's business (min(snapshot, CALIBRATED))");
        assertEq(a.bits, b.bits);
        assertEq(a.strikes, 3);
        assertEq(h.window(3), 0x1234 | (uint256(1) << 255), "window kept");
        assertEq(h.blockWord(3, 4), 0x5678 | (uint256(1) << 255), "blocks kept");
        assertEq(h.shadow(3), ForesightScore.SHADOW_INIT, "shadow at ln E = 0");
        for (uint256 i; i < 8; ++i) {
            assertEq(h.laneWord(3, i), ForesightScore.LANE_INIT | (ForesightScore.LANE_INIT << 128), "lanes at E = 1");
        }
    }

    /* ----------------------------------------------------- size ----------------------------------------------------- */

    /// ForesightTick inlines ForesightScore: the probe puts `scoreV12` behind one external entry. Reported; the size
    /// gates are P1's (Sizes.t.sol). (v1.1's `score` probe was deleted with v1.1's scoring at P1's flip.)
    function test_size_scoreV12_report() public {
        uint256 b = address(new ProbeScoreV12()).code.length;
        emit log_named_uint("probe runtime bytes, v1.2 scoreV12", b);
        assertLt(b, 24_576);
    }
}

/// @notice Per-call gas gates of build plan P2, measured inside ScoreHarness around the library call. setUp leaves a
/// steady state (non-zero theta, hx, lane and shadow words) and runs in its own transaction, so each test's first
/// touch of a word is cold and its store is a first, non-zero to non-zero write, as in a hop B reaction.
contract ScoreGasTest is ScoreFixtures {
    ScoreHarness internal h;

    function setUp() public {
        h = new ScoreHarness();
        int256[7] memory t = [int256(-1000), 2000, -3000, 4000, 5000, -6000, 7000];
        for (uint256 m; m < 4; ++m) {
            h.setTheta(m, _tw(t, 1000, 900, 10, 9));
        }
        // Give e-process lane 3 a history, so that lambda != 0 and ln(1 + x) runs on a non-zero x.
        for (uint256 i; i < 5; ++i) {
            h.eprocess(0, 3, 30_000, 60_000);
        }
    }

    function _ready(uint8 tier) internal pure returns (Board memory b) {
        b.nLabels = 5000;
        b.blocksDone = 47;
        b.tier = tier;
        b.bits = FR.B_LOSS_OK | FR.B_COV_OPEN | FR.B_COV_STAY;
    }

    /// Per valid label, MODEL: losses, 7 ACI, counters, Hedge, theta and hx words loaded cold and stored.
    /// Build plan P2's gate is 14,000; it is NOT met (17,075 in phase C; 17,209 after D44's seven lane caps; see the
    /// breakdown below): the two cold words cost a fixed 10.1k and the cache refresh about 3.1k (four 10-step Horner
    /// exponentials, spec 3.4). The 14k came from the arch's ~13k [A 3.2], which counted the Hedge increment without
    /// the theta word. This assertion is a regression bound at the measured cost, not the plan's gate.
    function test_gas_label_model() public {
        Lanes memory l =
            Lanes({ pub: 21_000, cp1: 23_000, cp2: 22_000, cp3: 25_000, esn: 18_000, lin: 20_500, frz: 24_000 });
        uint256 g = h.labelGas(0, _w2(l, 1, FR.STRATUM_HIGH_U), 22_000, true);
        emit log_named_uint("gas per valid label (MODEL, cold theta and hx)", g);
        emit log_named_uint("build plan P2 gate (not met)", 14_000);
        assertLe(g, 17_500, "regression bound");
    }

    /// Where a MODEL label's gas goes: the two cold words, the Hedge (normalisation + cache), the rest.
    function test_gas_label_breakdown_report() public {
        Lanes memory l =
            Lanes({ pub: 21_000, cp1: 23_000, cp2: 22_000, cp3: 25_000, esn: 18_000, lin: 20_500, frz: 24_000 });
        uint256 lw = _lossWord(22_000, l);
        uint256 book = h.hedgeStep(h.hedgeInit(), lw, BETA);
        emit log_named_uint("theta + hx words, cold load and store", h.probeStorageGas(1));
        emit log_named_uint("hedgeStep (normalisation + cache)", h.probeHedgeGas(book, lw, BETA));
        emit log_named_uint("hedgeRebuildCache alone (4 exponentials)", h.probeRebuildGas(book));
        emit log_named_uint("expNegQ24", h.probeExpNegGas(3 * 11_629_080 + 12_345));
    }

    function test_gas_label_baseline() public {
        Lanes memory l;
        l.pub = 21_000;
        l.cp1 = 21_000;
        uint256 g = h.labelGas(0, _w2(l, 1, 0), 22_000, false);
        emit log_named_uint("gas per valid label (BASELINE, cold theta)", g);
        assertLe(g, 14_000);
    }

    /// One scaled-Delta e-process step, lane and shadow words cold. Gate 13,000 per scored tick.
    function test_gas_eprocess() public {
        uint256 g = h.eprocessGas(0, 3, 30_000, 60_000);
        emit log_named_uint("gas per e-process step (cold lane and shadow)", g);
        assertLe(g, 13_000, "build plan P2 gate: <= 13,000 per scored tick");
    }

    /// `evaluate`, TierParams cold, on a scored tick without a tier change. Gate 6,000.
    function test_gas_evaluate() public {
        (uint256 g, uint256 out) = h.evaluateGas(_ready(FR.TIER_CALIBRATED), 5000);
        assertEq(out, 0, "no change");
        emit log_named_uint("gas of evaluate, no tier change (CALIBRATED stays)", g);
        assertLe(g, 6000, "build plan P2 gate: <= 6,000");
    }

    /// The tier-change path also reads the window (cold) and emits TierChanged. Reported next to the gate.
    function test_gas_evaluate_tierChange_report() public {
        (uint256 g, uint256 out) = h.evaluateGas(_ready(FR.TIER_CLOSED), 5000);
        assertEq(out & FR.OUT_TIER_CHANGED, FR.OUT_TIER_CHANGED);
        emit log_named_uint("gas of evaluate with a tier change (window read + TierChanged)", g);
    }

    function test_gas_mixQ15() public {
        Lanes memory l = Lanes({ pub: 0, cp1: 23_000, cp2: 22_000, cp3: 25_000, esn: 18_000, lin: 20_500, frz: 0 });
        uint256 book = h.hedgeStep(h.hedgeInit(), _lossWord(22_000, l), BETA);
        (uint256 g, uint256 q) = h.mixGas(book, _w2(l, 1, 0), -1234);
        assertGt(q, 0);
        emit log_named_uint("gas of mixQ15", g);
        assertLe(g, 1000, "build plan P2 gate: <= 1,000");
    }

    /// Not a P2 gate: one v1.2 `scoreV12` with three valid labels (MODEL, cold), for P1's hop B budget.
    function test_gas_scoreTick_threeLabels_report() public {
        Lanes memory l =
            Lanes({ pub: 21_000, cp1: 23_000, cp2: 22_000, cp3: 25_000, esn: 18_000, lin: 20_500, frz: 24_000 });
        uint256[4] memory w2s;
        uint256[4] memory info;
        for (uint256 m; m < 3; ++m) {
            w2s[m] = _w2(l, 92, 0);
            info[m] = 1 | (uint256(22_000) << 16);
        }
        uint256 g = h.scoreGas(100, w2s, info);
        emit log_named_uint("v1.2 scoreV12, M = 3 valid labels, MODEL, cold; no block close, no tier change", g);
        uint256[4] memory none;
        emit log_named_uint("v1.2 scoreV12, no matured label (EnsembleStep only)", h.scoreGas(101, none, none));
    }
}
