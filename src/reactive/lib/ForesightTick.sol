// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { ForesightBrain } from "../../brain/ForesightBrain.sol";
import { IForesightReactive as I } from "../IForesightReactive.sol";
import { FR, FRStorage, Layout, Market, Flow, Theta, Core, Params, AaveState } from "./FRStorage.sol";
import { BrainCall } from "./BrainCall.sol";
import { ForesightScore } from "./ForesightScore.sol";
import { Mirror } from "./Mirror.sol";
import { Q } from "./Q.sol";
import { Pack } from "./Pack.sol";

/// @title ForesightTick
/// @notice The tick of ForesightReactive (spec 4.1, 4.2), linked and called by DELEGATECALL. At each tick, per market,
/// in this order (test, then train):
/// 1. close the features (and, in the lab, resync the mirror from the TapeTick truth);
/// 2. take the tick step of the reservoir;
/// 3. predict with every predictor and commit the predictions;
/// 4. score the commitments that mature now (made H ticks ago);
/// 5. update the heads on z_{T-H};
/// 6. overwrite the ring slot.
/// Every predictor of every market commits with the weights as they were before this tick's updates, as in the twin.
/// FROZEN never trains, so its commitment is its calibration offset theta_F(T) plus F . z_T, and F . z_T is evaluated
/// when the label matures, from the committed z_T (the same numbers, one hop later; it keeps F out of hop A).
/// With the split flag, steps 1-3 run in hop A (`tick`) and 4-5 in hop B (`hopB`), triggered by our own TickContinue
/// log; the ring then has H + 1 slots so that hop A never overwrites the commitment hop B still has to score.
///
/// Features (raw in Q24, then centred and scaled to int16 Q12 with the deployment's frozen constants):
/// f1 = 4u - 2; f2 = -1/2 log2(max(1 - u, 2^-16)) (brain.levelFeatures); f3, f4 = 32 EWMA(du_ex) at rates 1/4 and
/// 1/32; f5 = 16 EWMA1/4(net borrow / tsa); f6 = 16 EWMA1/4(net supply / tsa); f7 = 32 EWMA1/4(positive jumps);
/// f8 = largest drain / prior free liquidity in the tick, in [0, 4]; f9 = 32 EWMA1/4(du of Aave WETH);
/// f10 = max over the other markets of f3. du_ex = u_T - u_{T-1} - (our own adapter's flows). EWMAs are Q20 (f9's is
/// Q24): m += (x - m) >> k, rounded half to even.
library ForesightTick {
    /// @dev Bits 0..119 of the flow word: the five EWMA lanes m3..m7.
    uint256 private constant FLOW_EWMA_MASK = (uint256(1) << 120) - 1;
    /// @dev MirrorDrift is published from 1e-6 in u (Q24), the spec's bound for 80 s of interest.
    uint256 private constant DRIFT_REPORT_Q24 = 17;

    /// @dev Per-tick working set (memory).
    struct Work {
        uint256[4] uT;
        int256[4] f3;
        uint256[4] w2;
        uint256[4] x0;
        uint256[4] x1;
        uint256[4] fw; // flow words (raw): EWMAs updated at the close, accumulators of the tick
        int256 m9;
        uint256 ua; // Aave u now (Q24)
    }

    /// @notice A clock tick: the whole tick, or hop A of a split tick.
    /// @param T Tick number: the TapeTick's tickNo, or the cron tick counter.
    /// @param data The TapeTick data (tapeTime, truth[]) when `hasTruth`; ignored otherwise.
    /// @param sc Feature constants: centre lanes 0..7 and 8..9 (int32), inverse scale lanes 0..7 and 8..9 (uint32).
    /// @return out FR.OUT_* bits.
    function tick(uint256 T, bytes calldata data, bool hasTruth, uint256[4] calldata sc)
        external
        returns (uint256 out)
    {
        Layout storage s = FRStorage.load();
        Core memory c = Pack.loadCore(s.core);
        if ((c.inited && T <= c.lastTick) || T >= FR.RING_EMPTY) return 0; // a repeated or older tick
        if (c.pendingB != 0) {
            _dropLostHop(s, c);
            c.pendingB = 0;
        }
        if (!c.inited) {
            _init(s, c, T, data, hasTruth);
            return 0;
        }
        if (T != uint256(c.lastTick) + 1) {
            ForesightScore.strike(s, T, FR.STRIKE_GAP);
            s.boards[c.kind].b.lastGapTick = uint40(T - 1);
        }
        uint256 gap = block.timestamp - c.lastTickTs;
        if (c.maxTickGapSecs != 0 && gap > c.maxTickGapSecs) ForesightScore.strike(s, T, FR.STRIKE_CLOCK);
        c.tickSecs = uint16(gap == 0 ? 1 : gap > 3600 ? 3600 : gap);

        Work memory w;
        _close(s, c, w, T, data, hasTruth);
        if (c.mode == FR.MODE_MODEL) _predict(s, c, w, T, sc);
        else _predictBaseline(s, c, w, T);

        bool split = c.flags & FR.F_SPLIT != 0;
        // One hop: score the commitment of T - H before its ring slot (T mod H) is overwritten.
        if (!split) out = _scored(c, _mature(s, c, T));
        uint256 r = T % c.ringLen;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            uint256[3] storage slot = s.mk[m].ring[r];
            if (c.mode == FR.MODE_MODEL) {
                slot[0] = w.x0[m];
                slot[1] = w.x1[m];
            }
            slot[2] = w.w2[m];
        }
        c.flags = (c.flags & ~FR.F_MATERIAL) | (_material(s, c, w) ? FR.F_MATERIAL : 0);
        if (split) {
            c.pendingB = uint32(T);
            emit I.TickContinue(uint64(T), FR.HOP_B);
        }
        c.lastTick = uint32(T);
        c.lastTickTs = uint32(block.timestamp);
        Pack.storeCore(s.core, c);
        return out | FR.OUT_PREDICTED;
    }

    /// @notice Hop B of a split tick: mature, score, learn, tier. Runs once, for the tick hop A announced.
    function hopB(uint256 T) external returns (uint256 out) {
        Layout storage s = FRStorage.load();
        Core memory c = Pack.loadCore(s.core);
        if (T == 0 || c.pendingB != T) return 0;
        c.pendingB = 0;
        out = _scored(c, _mature(s, c, T)) | FR.OUT_HOP;
        if (out & FR.OUT_TIER_CHANGED != 0) {
            // The hop code carries the tier trigger (and windDown on a downgrade) to hop C.
            c.flags |= FR.F_TIER_PENDING;
            emit I.TickContinue(
                uint64(T), out & FR.OUT_DOWNGRADE != 0 ? FR.HOP_PUBLISH_WIND : FR.HOP_PUBLISH_TIER
            );
        } else if (c.flags & FR.F_PUB_DUE != 0) {
            emit I.TickContinue(uint64(T), FR.HOP_PUBLISH);
        }
        Pack.storeCore(s.core, c);
    }

    /// @dev While the gate is open (or in BASELINE), any |q90 - last published q90| >= 2 pp (spec 5.3).
    function _material(Layout storage s, Core memory c, Work memory w) private view returns (bool) {
        if (c.mode == FR.MODE_MODEL && c.tier == FR.TIER_CLOSED) return false;
        uint256 last = s.lastQ90;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            uint256 q = ((w.w2[m] >> 192) & 0xffff) * FR.WAD_PER_Q15;
            uint256 l = uint64(last >> (64 * m));
            if ((q > l ? q - l : l - q) >= FR.DELTA_Q90_WAD) return true;
        }
        return false;
    }

    /// @dev Keeps the core's copy of the tier in step with the scoreboard after a scored MODEL tick.
    function _scored(Core memory c, uint256 out) private pure returns (uint256) {
        if (out & FR.OUT_SCORED != 0 && c.mode == FR.MODE_MODEL) c.tier = uint8(out >> FR.OUT_TIER_SHIFT);
        return out;
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                               1. CLOSE                                                       */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// @dev Truth resync, u_T, the peak entry of uHist, the EWMAs (MODEL) and the Aave EWMA. Works on the raw flow word
    /// (layout in FRStorage.Flow): w.fw[m] keeps the tick's accumulators and the updated EWMA lanes.
    function _close(Layout storage s, Core memory c, Work memory w, uint256 T, bytes calldata data, bool hasTruth)
        private
    {
        bool model = c.mode == FR.MODE_MODEL;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            uint256 tsa = mk.tsa;
            uint256 tba = mk.tba;
            int256 ownDu = mk.ownDu;
            if (hasTruth) (tsa, tba) = _resync(s, mk, m, T, data, tsa, tba, c.driftTolQ24);
            if (ownDu != 0) mk.ownDu = 0;
            uint256 uT = Q.uQ24(tsa, tba);
            w.uT[m] = uT;
            uint256 fw = Pack.flowWord(mk.fl);
            uint256 peak = Q.toQ15(uT);
            uint256 hmax = (fw >> 224) & 0xffff;
            if (hmax > peak) peak = hmax;
            mk.uHist = Q.put16(mk.uHist, T & 15, int256(peak));
            if (model) {
                unchecked {
                    int256 du = Q.rshift(int256(uT), 4) - int256((fw >> 168) & 0xffffff) - (ownDu << 5); // Q20
                    int256 m3 = _ewma(fw, 0, du, 2);
                    uint256 lanes = uint256(m3) & 0xffffff;
                    lanes |= (uint256(_ewma(fw, 24, du, 5)) & 0xffffff) << 24;
                    lanes |= (uint256(_ewma(fw, 48, Q.lane24(fw, 120), 2)) & 0xffffff) << 48; // m5 <- nb
                    lanes |= (uint256(_ewma(fw, 72, Q.lane24(fw, 144), 2)) & 0xffffff) << 72; // m6 <- ns
                    lanes |= (uint256(_ewma(fw, 96, int256((fw >> 192) & 0xffff) << 4, 2)) & 0xffffff) << 96; // m7 <- pj
                    fw = (fw & ~FLOW_EWMA_MASK) | lanes;
                    w.f3[m] = m3 << 9; // 32 m3, Q20 -> Q24
                }
            }
            w.fw[m] = fw;
        }
        AaveState memory a = s.aaveState;
        w.ua = a.uaCur;
        if (model) {
            a.m9 = Q.sat32(int256(a.m9) + Q.rshift(int256(uint256(a.uaCur)) - int256(uint256(a.uaPrevTick)) - a.m9, 2));
            a.uaPrevTick = a.uaCur;
            a.sentinel = 1;
            s.aaveState = a;
            w.m9 = a.m9;
        }
    }

    /// @dev Lab: the mirror against the TapeTick truth (role order = slot order). The mirror takes the truth whenever
    /// their Q24 utilizations differ (the model only consumes u; wei-level interest drift is otherwise left until it
    /// moves u). A difference of at least 1e-6 in u (the spec's bound for 80 s of interest) is published as MirrorDrift;
    /// one above the tolerance is also an integrity strike.
    function _resync(
        Layout storage s,
        Market storage mk,
        uint256 m,
        uint256 T,
        bytes calldata data,
        uint256 tsa,
        uint256 tba,
        uint256 tol
    ) private returns (uint256, uint256) {
        (bool ok, uint256 tTsa, uint256 tTba) = truthOf(data, m, mk.idTag);
        if (!ok) return (tsa, tba);
        if (tTsa > Mirror.MAX104) tTsa = Mirror.MAX104;
        if (tTba > Mirror.MAX104) tTba = Mirror.MAX104;
        uint256 uM = Q.uQ24(tsa, tba);
        uint256 uTr = Q.uQ24(tTsa, tTba);
        if (uM == uTr) return (tsa, tba);
        uint256 d = uM > uTr ? uM - uTr : uTr - uM;
        if (d >= DRIFT_REPORT_Q24) {
            emit I.MirrorDrift(uint64(T), mk.marketId, uint128(tsa), uint128(tba), uint128(tTsa), uint128(tTba));
            if (d > tol) ForesightScore.strike(s, T, FR.STRIKE_DRIFT);
        }
        mk.tsa = uint104(tTsa);
        mk.tba = uint104(tTba);
        return (tTsa, tTba);
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                         2-3. STEP, PREDICT, COMMIT                                           */
    /* ------------------------------------------------------------------------------------------------------------ */

    function _predict(Layout storage s, Core memory c, Work memory w, uint256 T, uint256[4] calldata sc) private {
        uint256[6] memory W = s.W;
        uint256[2] memory V = s.V;
        uint256[2] memory x;
        uint256 ua15 = Q.toQ15(w.ua);
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            uint256 fw = w.fw[m];
            uint256 uT = w.uT[m];
            uint256 fWord = _features(w, m, c.activeMask, sc);

            // Tick step: e = [0, 0, 0, 0, f1s, f2s, aave du, 1].
            uint256 e = (fWord & 0xffffffff) << 64;
            e |= (uint256(Mirror.aaveDuQ12(ua15, fw >> 240)) & 0xffff) << 96;
            e |= uint256(4096) << 112;
            if (fw & (uint256(FR.X_IN_RING) << 208) != 0) {
                uint256[3] storage prev = mk.ring[uint256(c.lastTick) % c.ringLen];
                x[0] = prev[0];
                x[1] = prev[1];
            } else {
                x[0] = mk.x[0];
                x[1] = mk.x[1];
            }
            // x_T is written only to the ring; the flag tells the next event where to find it.
            BrainCall.step(x, e, c.leakShift);
            w.x0[m] = x[0];
            w.x1[m] = x[1];

            int256 qM = BrainCall.predict(W, x, fWord);
            int256 qL = BrainCall.predictLin(V, fWord);
            uint256 tw = Pack.thetaWord(mk.th);
            uint256 w2 = fWord | (T << FR.RING_TICK_SHIFT) | _strata(uT, (fw >> 208) & 0x7fff);
            w2 |= Q.q15Clamped(qM + Q.lane32(tw, 0)) << 192;
            w2 |= Q.q15Clamped(int256(uT) + Q.lane32(tw, 1)) << 208;
            w2 |= Q.q15Clamped(qL + Q.lane32(tw, 2)) << 224;
            w2 |= (uint256(Q.rshift(Q.lane32(tw, 3), 9)) & 0xffff) << 240; // theta_F(T); F . z_T is added at maturity
            w.w2[m] = w2;
            emit I.Forecast(uint64(T), uint8(m), uint64(((w2 >> 192) & 0xffff) * FR.WAD_PER_Q15), _contrib(W, fWord, qM));

            // Keep the EWMAs; reset the accumulators; u_T, its peak and the Aave u for the next tick; x is in the ring.
            Pack.setFlowWord(mk.fl, _nextFlow(fw, uT, ua15, true));
        }
    }

    /// @dev BASELINE: CP* = u + theta_CP*, and the Aave hand rule max(CP*, u + b if u_Aave >= a). No brain.
    function _predictBaseline(Layout storage s, Core memory c, Work memory w, uint256 T) private {
        Params memory p = s.params;
        int64[5] memory none;
        uint256 ua15 = Q.toQ15(w.ua);
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            uint256 uT = w.uT[m];
            int256 qC = int256(uT) + mk.th.tC;
            int256 qH = qC;
            if (w.ua >= p.handA) qH = Q.max(qC, int256(uT + p.handB));
            uint256 w2 = (T << FR.RING_TICK_SHIFT) | _strata(uT, (w.fw[m] >> 208) & 0x7fff);
            w2 |= Q.q15Clamped(qH) << 192;
            w2 |= Q.q15Clamped(qC) << 208;
            w.w2[m] = w2;
            emit I.Forecast(uint64(T), uint8(m), uint64(((w2 >> 192) & 0xffff) * FR.WAD_PER_Q15), none);
            Pack.setFlowWord(mk.fl, _nextFlow(0, uT, ua15, false));
        }
    }

    /// @dev The flow word for the next tick: EWMA lanes kept, accumulators reset, uPrev = u_T, hmax = u_T, uaLast.
    function _nextFlow(uint256 fw, uint256 uT, uint256 ua15, bool xInRing) private pure returns (uint256) {
        return (fw & FLOW_EWMA_MASK) | (uint256(Q.toQ20(uT)) << 168) | (xInRing ? uint256(FR.X_IN_RING) << 208 : 0)
            | (Q.toQ15(uT) << 224) | (ua15 << 240);
    }

    /// @dev The ten scaled features of market m, packed as int16 Q12 lanes 0..9: f = (f1 .. f10) in Q24, then
    /// clip(rshift((f - c) * invS, 36), int16), one half-to-even rounding each.
    function _features(Work memory w, uint256 m, uint256 mask, uint256[4] calldata sc)
        private
        returns (uint256 fWord)
    {
        uint256 uT = w.uT[m];
        uint256 fw = w.fw[m];
        int256 f2 = BrainCall.f2((uT * 1e18) >> 24);
        int256 f10;
        bool seen;
        for (uint256 j; j < FR.MAX_SLOTS; ++j) {
            if (j == m || (mask >> j) & 1 == 0) continue;
            if (!seen || w.f3[j] > f10) f10 = w.f3[j];
            seen = true;
        }
        unchecked {
            uint256 c0 = sc[0];
            uint256 s0 = sc[2];
            fWord = _scaled(4 * int256(uT) - (int256(1) << 25), c0, s0, 0);
            fWord |= _scaled(f2 << 12, c0, s0, 1) << 16;
            fWord |= _scaled(w.f3[m], c0, s0, 2) << 32;
            fWord |= _scaled(Q.lane24(fw, 24) << 9, c0, s0, 3) << 48; // 32 m4
            fWord |= _scaled(Q.lane24(fw, 48) << 8, c0, s0, 4) << 64; // 16 m5
            fWord |= _scaled(Q.lane24(fw, 72) << 8, c0, s0, 5) << 80; // 16 m6
            fWord |= _scaled(Q.lane24(fw, 96) << 9, c0, s0, 6) << 96; // 32 m7
            fWord |= _scaled(int256((fw >> 208) & 0x7fff) << 12, c0, s0, 7) << 112; // f8
            fWord |= _scaled(32 * w.m9, sc[1], sc[3], 0) << 128; // f9
            fWord |= _scaled(f10, sc[1], sc[3], 1) << 144; // f10
        }
    }

    /// @dev One scaled feature lane (uint16 two's complement): centre lane k of `cw` (int32), inverse scale lane k of
    /// `sw` (uint32), all Q24.
    function _scaled(int256 f, uint256 cw, uint256 sw, uint256 k) private pure returns (uint256 v) {
        assembly ("memory-safe") {
            let sh := mul(32, k)
            let p := mul(sub(f, signextend(3, shr(sh, cw))), and(shr(sh, sw), 0xffffffff))
            let q := sar(36, p)
            let rem := sub(p, shl(36, q))
            let half := shl(35, 1)
            if or(gt(rem, half), and(eq(rem, half), and(q, 1))) { q := add(q, 1) }
            if slt(q, sub(0, 32768)) { q := sub(0, 32768) }
            if sgt(q, 32767) { q := 32767 }
            v := and(q, 0xffff)
        }
    }

    /// @dev Readout split (Q24): [reservoir + bias, level f1-f2, flows f3-f8, Aave f9, peers f10]. The four feature
    /// groups are rounded once each (half to even); the reservoir part is the remainder, so the parts sum to q exactly.
    function _contrib(uint256[6] memory W, uint256 fWord, int256 q) private pure returns (int64[5] memory out) {
        unchecked {
            uint256 w4 = W[4];
            int256 level = Q.lane32(w4, 0) * Q.lane16(fWord, 0) + Q.lane32(w4, 1) * Q.lane16(fWord, 1);
            int256 flows = Q.lane32(w4, 2) * Q.lane16(fWord, 2) + Q.lane32(w4, 3) * Q.lane16(fWord, 3)
                + Q.lane32(w4, 4) * Q.lane16(fWord, 4) + Q.lane32(w4, 5) * Q.lane16(fWord, 5)
                + Q.lane32(w4, 6) * Q.lane16(fWord, 6) + Q.lane32(w4, 7) * Q.lane16(fWord, 7);
            int256 aave = Q.rshift(Q.lane32(W[5], 0) * Q.lane16(fWord, 8), 12);
            int256 peers = Q.rshift(Q.lane32(W[5], 1) * Q.lane16(fWord, 9), 12);
            level = Q.rshift(level, 12);
            flows = Q.rshift(flows, 12);
            out[0] = int64(q - level - flows - aave - peers);
            out[1] = int64(level);
            out[2] = int64(flows);
            out[3] = int64(aave);
            out[4] = int64(peers);
        }
    }

    /// @dev Coverage strata of a commitment: u >= 0.95, and a drain of at least 10% of free liquidity in the tick.
    function _strata(uint256 uT, uint256 f8) private pure returns (uint256 st) {
        if (uT * 20 >= 19 * FR.Q24) st |= FR.STRATUM_HIGH_U;
        if (f8 * 10 >= 4096) st |= FR.STRATUM_BIG_FLOW;
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                         4-5. MATURE, SCORE, LEARN                                            */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// @dev Scores the commitments of tick T - H and trains the heads on them, market by market in slot order.
    /// Returns ForesightScore's bits, with the tier after scoring in bits 8..15.
    function _mature(Layout storage s, Core memory c, uint256 T) private returns (uint256 out) {
        uint256 H = c.H;
        if (T < H) return 0;
        uint256 idx = (T - H) % c.ringLen;
        uint256[4] memory w2s;
        uint256[4] memory info;
        uint256[8] memory xs; // x words of each matured commitment
        uint256 lastGap = s.boards[c.kind].b.lastGapTick;
        bool model = c.mode == FR.MODE_MODEL;
        bool any;
        uint256[6] memory F;
        uint256[2] memory x;
        bool fLoaded;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            uint256[3] storage slot = mk.ring[idx];
            uint256 w2 = slot[2];
            uint256 tc = (w2 >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY;
            if (tc == FR.RING_EMPTY) continue;
            uint256 reason = tc != T - H ? FR.DROP_STALE : tc < lastGap ? FR.DROP_GAP : 0;
            uint256 y;
            if (reason == 0) {
                // y = max of the H uHist lanes of ticks tc+1 .. T: rotate lane (tc+1) mod 16 to position 0.
                y = Q.maxLaneU16(Q.rotr16(mk.uHist, (tc + 1) & 15), H);
                if (model) {
                    // FROZEN: q*_F = F . z_{T-H} + theta_F(T - H), from the committed z.
                    if (!fLoaded) {
                        F = s.F;
                        fLoaded = true;
                    }
                    x[0] = slot[0];
                    x[1] = slot[1];
                    xs[2 * m] = x[0];
                    xs[2 * m + 1] = x[1];
                    int256 qF = BrainCall.predict(F, x, w2) + (Q.lane16(w2, 15) << 9);
                    w2 = (w2 & ~(uint256(0xffff) << 240)) | (Q.q15Clamped(qF) << 240);
                }
            }
            w2s[m] = w2;
            info[m] = 1 | (reason << 8) | (y << 16);
            any = true;
        }
        if (!any) return 0;
        out = ForesightScore.score(T, w2s, info) | FR.OUT_SCORED;
        if (!model) return out;

        uint256[6] memory W = s.W;
        uint256[2] memory V = s.V;
        Params memory p = s.params;
        uint256 freeze = c.flags & FR.F_FREEZE_BIAS != 0 ? ForesightBrain.FREEZE_BIAS : 0;
        uint256 n;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            uint256 inf = info[m];
            if (inf & 1 == 0 || (inf >> 8) & 0xff != 0) continue;
            uint256 f = w2s[m];
            int256 y = int256(Q.min(int256((inf >> 16) & 0xffff), int256(FR.Q15)) << 9);
            x[0] = xs[2 * m];
            x[1] = xs[2 * m + 1];
            int256 q = BrainCall.predict(W, x, f);
            BrainCall.update(W, x, f, y, q, p.eta | freeze);
            int256 ql = BrainCall.predictLin(V, f);
            BrainCall.updateLin(V, f, y, ql, p.linEta | freeze);
            ++n;
        }
        if (n == 0) return out;
        s.W = W;
        s.V = V;
        emit I.TrainStep(uint64(T), uint8(n), keccak256(abi.encode(W)));
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                               HELPERS                                                        */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// @dev The first tick after a reset: mirrors from the truth (lab), u_0, the Aave reference; no strike, no score.
    function _init(Layout storage s, Core memory c, uint256 T, bytes calldata data, bool hasTruth) private {
        AaveState memory a = s.aaveState;
        if (hasTruth) {
            uint256 aw = truthAave(data);
            if (aw != 0) a.uaCur = uint32(Mirror.aaveU(aw >> 128, aw & type(uint128).max, s.aave.rfBps));
        }
        a.uaPrevTick = a.uaCur;
        a.m9 = 0;
        a.sentinel = 1;
        s.aaveState = a;
        uint256 ua15 = Q.toQ15(a.uaCur);
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            if (hasTruth) {
                (bool ok, uint256 tTsa, uint256 tTba) = truthOf(data, m, mk.idTag);
                if (ok) {
                    mk.tsa = uint104(tTsa > Mirror.MAX104 ? Mirror.MAX104 : tTsa);
                    mk.tba = uint104(tTba > Mirror.MAX104 ? Mirror.MAX104 : tTba);
                }
            }
            mk.ownDu = 0;
            uint256 uT = Q.uQ24(mk.tsa, mk.tba);
            uint256 u15 = Q.toQ15(uT);
            Pack.storeFlow(mk.fl, Flow(0, 0, 0, 0, 0, 0, 0, Q.toQ20(uT), 0, 0, uint16(u15), uint16(ua15)));
            mk.uHist = Q.put16(0, T & 15, int256(u15));
        }
        c.inited = true;
        c.lastTick = uint32(T);
        c.lastTickTs = uint32(block.timestamp);
        Pack.storeCore(s.core, c);
        // A reset left every integrity hold as the number of ticks it still has to run (ForesightAdmin._rebaseBoards):
        // re-anchor it on this tick's number, which may restart at 0 (a new tape) or continue (a mid-tape reset).
        if (T != 0) {
            for (uint256 k; k < FR.N_KINDS; ++k) {
                uint256 hold = s.boards[k].b.holdUntil;
                if (hold != 0) s.boards[k].b.holdUntil = uint40(T + hold);
            }
        }
    }

    /// @dev Split mode: hop B of the previous tick never ran, and hop A is about to reuse its ring slot.
    function _dropLostHop(Layout storage s, Core memory c) private {
        uint256 T = c.pendingB;
        if (T < c.H) return;
        uint256 idx = (T - c.H) % c.ringLen;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            uint256 tc = (mk.ring[idx][2] >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY;
            if (tc == FR.RING_EMPTY) continue;
            emit I.LabelDropped(uint64(tc), mk.marketId, FR.DROP_HOP_LOST);
            if (s.boards[c.kind].b.nDropped < type(uint24).max) ++s.boards[c.kind].b.nDropped;
        }
    }

    /// @dev EWMA lane at bit offset `o` of a flow word: m + rshift(x - m, k), saturated to int24.
    function _ewma(uint256 fw, uint256 o, int256 x, uint256 k) private pure returns (int256) {
        unchecked {
            int256 m = Q.lane24(fw, o);
            return Q.sat24(m + Q.rshift(x - m, k));
        }
    }

    /// @notice Role `r` of a TapeTick truth: (ok, tsa, tba), ok only if the low 32 bits of the role's id are `tag`
    /// (the slot's market). Never reverts.
    /// @dev data = abi.encode(uint64 tapeTime, uint256[] truth); truth = [srcBlock, id_0, totals_0, ..., aave].
    function truthOf(bytes calldata data, uint256 r, uint32 tag) internal pure returns (bool, uint256, uint256) {
        uint256 off = Q.word(data, 1);
        if (off % 32 != 0 || off > data.length) return (false, 0, 0);
        uint256 base = off / 32;
        uint256 len = Q.word(data, base);
        if (len < 2 * r + 3) return (false, 0, 0);
        if (uint32(Q.word(data, base + 2 + 2 * r)) != tag) return (false, 0, 0);
        uint256 t = Q.word(data, base + 3 + 2 * r);
        return (true, t >> 128, t & type(uint128).max);
    }

    /// @notice The Aave word of a TapeTick truth (liquidityRate << 128 | variableBorrowRate), or 0.
    function truthAave(bytes calldata data) internal pure returns (uint256) {
        uint256 off = Q.word(data, 1);
        if (off % 32 != 0 || off > data.length) return 0;
        uint256 base = off / 32;
        uint256 len = Q.word(data, base);
        if (len < 3 || len % 2 != 0) return 0;
        return Q.word(data, base + len);
    }
}
