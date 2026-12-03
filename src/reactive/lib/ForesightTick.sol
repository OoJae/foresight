// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { ForesightBrain } from "../../brain/ForesightBrain.sol";
import { IForesightReactive as I } from "../IForesightReactive.sol";
import { FR, FRStorage, Layout, Market, Flow, Core, Params, AaveState } from "./FRStorage.sol";
import { BrainCall } from "./BrainCall.sol";
import { ForesightScore } from "./ForesightScore.sol";
import { Mirror } from "./Mirror.sol";
import { Q } from "./Q.sol";
import { Pack } from "./Pack.sol";

/// @title ForesightTick
/// @notice The tick of ForesightReactive (spec-v1.2 3.7, 7.1), linked and called by DELEGATECALL. Test, then train,
/// in three hops:
/// - hop A (`tick`, at the clock): close the features (in the lab, resync the mirror from the TapeTick truth), take the
///   reservoir's tick step, commit CP1, CP2, CP3, ESN, LIN and their Hedge mix ENS (`commitWord`), emit `Committed`,
///   write ring slot T;
/// - hop B (`hopB`): mature the commitments of T - H (y = max uHist over T-H+1..T; FROZEN predicts on the committed
///   z), score them (`ForesightScore.score`: 7 ACI, Hedge, counters, blocks, e-process, tier) and decide F_MATERIAL on
///   ring[T] with the tier after scoring; ForesightReactive then publishes when due. In MODEL with a valid label it
///   hands the labels to hop C (`_handOff`);
/// - hop C (`hopC`): the NLMS updates of W and V on the matured commitments (`w2 & FEAT_MASK`), then `wHash` and
///   `TrainStep`.
/// With F_SPLIT each hop is its own reaction, B and C delivered by our own TickContinue(T, hop, arg). Without it one
/// reaction runs the same sequence: `tick` (A, then B's scoring), the publish, then `hopC`. Every predictor commits
/// with the state before tick T's updates: theta and hx after B(T - 1), W and V after C(T - 1). The ring has H + 1
/// slots in both modes, so the slot of T - H is first overwritten by hop A(T + 1).
///
/// Features (spec-v1.2 3.1, the core set; raw in Q24, then centred and scaled to int16 Q12 with the deployment's frozen
/// constants), in feature lanes 0..4 and 8: f1 = 4u - 2; f2 = -1/2 log2(max(1 - u, 2^-16)) (brain.levelFeatures);
/// f3, f4 = 32 EWMA(du_ex) at rates 1/4 and 1/32; f5 = 16 EWMA1/4(net borrow / tsa); f9 = 32 EWMA1/4(du of Aave WETH).
/// f6, f7 and f10 are no longer computed (lanes 5, 6, 7 and 9 of the ring word carry forecasts or 0, and FR.FEAT_MASK
/// hides them from the brain); f8 (the largest drain in the tick, kept by `Mirror`) only sets the big-flow stratum.
/// du_ex = u_T - u_{T-1} - (our own adapter's flows). EWMAs are Q20 (f9's is Q24): m += (x - m) >> k, rounded half to
/// even.
library ForesightTick {
    /// @dev Bits 0..119 of the flow word: the EWMA lanes (m3, m4, m5 kept; m6, m7 stay 0).
    uint256 private constant FLOW_EWMA_MASK = (uint256(1) << 120) - 1;
    /// @dev MirrorDrift is published from 1e-6 in u (Q24), the spec's bound for 80 s of interest.
    uint256 private constant DRIFT_REPORT_Q24 = 17;

    /// @dev Per-tick working set (memory).
    struct Work {
        uint256[4] uT;
        uint256[4] w2;
        uint256[4] x0;
        uint256[4] x1;
        uint256[4] fw; // flow words (raw): EWMAs updated at the close, accumulators of the tick
        int256 m9;
        uint256 ua; // Aave u now (Q24)
    }

    /// @notice A clock tick: hop A of a split tick, or (one hop) hop A and hop B's scoring.
    /// @param T Tick number: the TapeTick's tickNo, or the cron tick counter.
    /// @param data The TapeTick data (tapeTime, truth[]) when `hasTruth`; ignored otherwise.
    /// @param sc Feature constants: centre lanes 0..7 and 8..9 (int32), inverse scale lanes 0..7 and 8..9 (uint32).
    /// @return out FR.OUT_* bits for the publish decision (one hop only; 0 in split mode, where hop B decides).
    /// @return yPacked One hop: the matured labels for `hopC` (0 when nothing is to be learned).
    function tick(uint256 T, bytes calldata data, bool hasTruth, uint256[4] calldata sc)
        external
        returns (uint256 out, uint256 yPacked)
    {
        Layout storage s = FRStorage.load();
        Core memory c = Pack.loadCore(s.core);
        if ((c.inited && T <= c.lastTick) || T >= FR.RING_EMPTY) return (0, 0); // a repeated or older tick
        if (c.pendingB != 0) {
            _lostHop(s, c);
            c.pendingB = 0;
            c.flags &= ~FR.F_LEARN_DUE;
        }
        if (!c.inited) {
            _init(s, c, T, data, hasTruth);
            return (0, 0);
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
        _emitCommitted(T, c.activeMask, w.w2);

        bool split = c.flags & FR.F_SPLIT != 0;
        // One hop: hop B's scoring of T - H now (its ring slot differs from T's: the ring has H + 1 slots).
        if (!split) (out, yPacked) = _mature(s, c, T);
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
        if (split) {
            c.pendingB = uint32(T);
            emit I.TickContinue(uint64(T), FR.HOP_B, 0);
        } else {
            c.flags = (c.flags & ~FR.F_MATERIAL) | (_material(s, c, w.w2) ? FR.F_MATERIAL : 0);
            out |= FR.OUT_PREDICTED;
        }
        c.lastTick = uint32(T);
        c.lastTickTs = uint32(block.timestamp);
        Pack.storeCore(s.core, c);
    }

    /// @notice Hop B of split tick T (spec-v1.2 7.1): runs iff `pendingB == T` and hop C is not yet due. Matures and
    /// scores the commitments of T - H, then decides F_MATERIAL on ring[T] with the tier after scoring. In MODEL with a
    /// valid label it sets F_LEARN_DUE and hands the labels to hop C; otherwise the tick is done (`pendingB = 0`).
    /// @return out FR.OUT_* bits for the publish decision (0: nothing ran).
    function hopB(uint256 T) external returns (uint256 out) {
        Layout storage s = FRStorage.load();
        Core memory c = Pack.loadCore(s.core);
        if (T == 0 || c.pendingB != T || c.flags & FR.F_LEARN_DUE != 0) return 0;
        uint256 yPacked;
        (out, yPacked) = _mature(s, c, T);
        uint256 r = T % c.ringLen;
        uint256[4] memory w2s;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 != 0) w2s[m] = s.mk[m].ring[r][2];
        }
        c.flags = (c.flags & ~FR.F_MATERIAL) | (_material(s, c, w2s) ? FR.F_MATERIAL : 0);
        if (yPacked != 0) {
            c.flags |= FR.F_LEARN_DUE;
            _handOff(T, yPacked);
        } else {
            c.pendingB = 0;
        }
        Pack.storeCore(s.core, c);
        return out | FR.OUT_PREDICTED | FR.OUT_HOP;
    }

    /// @notice Hop C of split tick T (runs iff `pendingB == T` and F_LEARN_DUE; clears both), or, without F_SPLIT, the
    /// learning step of a one-hop tick, called by ForesightReactive after the publish with `tick`'s yPacked. A
    /// duplicate or late hop C is a no-op.
    /// @param arg TickContinue's data word (split) or `tick`'s yPacked (one hop).
    function hopC(uint256 T, uint256 arg) external {
        Layout storage s = FRStorage.load();
        Core memory c = Pack.loadCore(s.core);
        uint256 yPacked = arg;
        if (c.flags & FR.F_SPLIT != 0) {
            if (T == 0 || c.pendingB != T || c.flags & FR.F_LEARN_DUE == 0) return;
            c.pendingB = 0;
            c.flags &= ~FR.F_LEARN_DUE;
            Pack.storeCore(s.core, c);
            yPacked = _labelWord(arg);
        }
        _learn(s, c, T, yPacked);
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*            THE LABEL SEAM (spec-v1.2 7.1, D42): the only code the O2 data-word fallback changes                */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// @dev Hop B hands the matured labels (yPacked: y_m uint16 Q15 at bits 16m, valid bit at 240 + m) to hop C. Today
    /// they travel as TickContinue's data word. Under the O2 fallback (spec 7.1, 7.11): write them to `s.yPending` (a
    /// uint256 appended last in `Layout`) and emit TickContinue(T, HOP_LEARN, 0).
    function _handOff(uint256 T, uint256 yPacked) private {
        emit I.TickContinue(uint64(T), FR.HOP_LEARN, yPacked);
    }

    /// @dev Hop C's labels for its tick: today TickContinue's data word `arg`. Under the O2 fallback: read and clear
    /// `s.yPending` (arg is then 0).
    function _labelWord(uint256 arg) private pure returns (uint256 yPacked) {
        return arg;
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                             PUBLISH DECISION                                                 */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// @dev Any |q*_pub - last published q90| >= 2 pp (spec 5.3) among the commitments `w2s` of the latest tick. Never
    /// while CLOSED in MODEL and BASELINE (a closed gate never pokes, spec-v1.2 4.1, 6); TRIGGER ignores the tier.
    /// D43: q*_pub is compared as it would be published (`Q.storeWad`, cut to 1e18), against the last published q90
    /// (`lastQ90`, also cut): a lane that moves above 1 changes nothing the store would see, so it is never material.
    function _material(Layout storage s, Core memory c, uint256[4] memory w2s) private view returns (bool) {
        if (c.mode != FR.MODE_TRIGGER && c.tier == FR.TIER_CLOSED) return false;
        uint256 last = s.lastQ90;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            uint256 q = Q.storeWad((w2s[m] >> FR.LANE_PUB) & 0xffff);
            uint256 l = uint64(last >> (64 * m));
            if ((q > l ? q - l : l - q) >= FR.DELTA_Q90_WAD) return true;
        }
        return false;
    }

    /// @dev Committed(T, ring word 2 of every active slot, in slot order).
    function _emitCommitted(uint256 T, uint256 mask, uint256[4] memory w2) private {
        uint256 n;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((mask >> m) & 1 != 0) ++n;
        }
        uint256[] memory words = new uint256[](n);
        uint256 k;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((mask >> m) & 1 != 0) words[k++] = w2[m];
        }
        emit I.Committed(uint64(T), words);
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                               1. CLOSE                                                       */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// @dev Truth resync, u_T, the peak entry of uHist, the EWMAs m3, m4, m5 (MODEL) and the Aave EWMA. Works on the raw
    /// flow word (layout in FRStorage.Flow): w.fw[m] keeps the tick's accumulators and the updated EWMA lanes (m6 and m7,
    /// v1.1's f6 and f7, are no longer kept: their lanes stay 0).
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
                    fw = (fw & ~FLOW_EWMA_MASK) | lanes;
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
            uint256 fWord = _features(w, m, sc);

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

            // fWord holds only the core lanes, so fWord == fWord & FEAT_MASK: the brain sees features only.
            int256 qE = BrainCall.predict(W, x, fWord);
            int256 qL = BrainCall.predictLin(V, fWord);
            w.w2[m] = commitWord(fWord, uT, qE, qL, Pack.thetaWord(mk.th), mk.hx) | (T << FR.RING_TICK_SHIFT)
                | _strata(uT, (fw >> 208) & 0x7fff);

            // Keep the EWMAs; reset the accumulators; u_T, its peak and the Aave u for the next tick; x is in the ring.
            Pack.setFlowWord(mk.fl, _nextFlow(fw, uT, ua15, true));
        }
    }

    /// @notice The commitment of one MODEL market (spec-v1.2 3.3, 3.5, 7.2), shared by hop A and `predictNow`: the
    /// feature lanes `fWord` (f1..f5, f9), CP1..CP3 = u + theta, ESN = qE + theta_ESN, LIN = qL + theta_LIN (each on
    /// the D43 lane grid, `Q.q15Wide`: [0, 65,535] in Q15, so a lane may exceed 2^15 = 1), theta_FRZ at commit (int16
    /// Q15; q*_FRZ = F . z + theta_FRZ is evaluated at maturity, on the same grid, D44), and q*_ENS = mixQ15(hx, .,
    /// theta_ENS) in the published lane 192 (also on the wide grid). Only the value sent to the store is cut to 1, and
    /// hop B scores that value, min(lane, 2^15) (D44). Tick and strata are the caller's.
    /// @param uT Utilization (Q24). @param qE, qL The raw ESN and LIN outputs (Q24). @param tw The theta word.
    /// @param hx The Hedge book (its cache is the one hop B(T - 1) wrote).
    function commitWord(uint256 fWord, uint256 uT, int256 qE, int256 qL, uint256 tw, uint256 hx)
        internal
        pure
        returns (uint256 w2)
    {
        int256 u = int256(uT);
        w2 = fWord;
        w2 |= Q.q15Wide(u + Q.lane24(tw, 24 * FR.TH_CP2)) << FR.LANE_CP2;
        w2 |= Q.q15Wide(u + Q.lane24(tw, 24 * FR.TH_CP3)) << FR.LANE_CP3;
        w2 |= Q.q15Wide(qE + Q.lane24(tw, 24 * FR.TH_ESN)) << FR.LANE_ESN;
        w2 |= Q.q15Wide(u + Q.lane24(tw, 24 * FR.TH_CP1)) << FR.LANE_CP1;
        w2 |= Q.q15Wide(qL + Q.lane24(tw, 24 * FR.TH_LIN)) << FR.LANE_LIN;
        w2 |= (uint256(Q.rshift(Q.lane24(tw, 24 * FR.TH_FRZ), 9)) & 0xffff) << FR.LANE_FRZ;
        w2 |= ForesightScore.mixQ15(hx, w2, Q.lane24(tw, 24 * FR.TH_ENS)) << FR.LANE_PUB;
    }

    /// @notice The commitment of one BASELINE or TRIGGER market (spec-v1.2 4.1, D12), shared with `predictNow`: CP1 =
    /// u + theta_CP1 in lane 208 and, in the published lane 192, the Aave hand rule max(CP1, u + handB) when Aave u >=
    /// handA (disabled in v1.2 by handA = 2.0). Both on the D43 lane grid (`Q.q15Wide`); every other lane is 0; tick
    /// and strata are the caller's.
    function commitBaseline(uint256 uT, uint256 tw, uint256 ua, Params memory p) internal pure returns (uint256) {
        int256 qC = int256(uT) + Q.lane24(tw, 24 * FR.TH_CP1);
        int256 qH = qC;
        if (ua >= p.handA) qH = Q.max(qC, int256(uT + p.handB));
        return (Q.q15Wide(qH) << FR.LANE_PUB) | (Q.q15Wide(qC) << FR.LANE_CP1);
    }

    /// @dev BASELINE and TRIGGER: `commitBaseline`. No brain, no reservoir.
    function _predictBaseline(Layout storage s, Core memory c, Work memory w, uint256 T) private {
        Params memory p = s.params;
        uint256 ua15 = Q.toQ15(w.ua);
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            uint256 uT = w.uT[m];
            w.w2[m] = commitBaseline(uT, Pack.thetaWord(mk.th), w.ua, p) | (T << FR.RING_TICK_SHIFT)
                | _strata(uT, (w.fw[m] >> 208) & 0x7fff);
            Pack.setFlowWord(mk.fl, _nextFlow(0, uT, ua15, false));
        }
    }

    /// @dev The flow word for the next tick: EWMA lanes kept, accumulators reset, uPrev = u_T, hmax = u_T, uaLast.
    function _nextFlow(uint256 fw, uint256 uT, uint256 ua15, bool xInRing) private pure returns (uint256) {
        return (fw & FLOW_EWMA_MASK) | (uint256(Q.toQ20(uT)) << 168) | (xInRing ? uint256(FR.X_IN_RING) << 208 : 0)
            | (Q.toQ15(uT) << 224) | (ua15 << 240);
    }

    /// @dev The core features of market m as int16 Q12 lanes 0..4 (f1..f5) and 8 (f9); every other lane is 0: f = (f1
    /// .. f5, f9) in Q24, then clip(rshift((f - c) * invS, 36), int16), one half-to-even rounding each.
    function _features(Work memory w, uint256 m, uint256[4] calldata sc) private returns (uint256 fWord) {
        uint256 uT = w.uT[m];
        uint256 fw = w.fw[m];
        int256 f2 = BrainCall.f2((uT * 1e18) >> 24);
        unchecked {
            uint256 c0 = sc[0];
            uint256 s0 = sc[2];
            fWord = _scaled(4 * int256(uT) - (int256(1) << 25), c0, s0, 0);
            fWord |= _scaled(f2 << 12, c0, s0, 1) << 16;
            fWord |= _scaled(Q.lane24(fw, 0) << 9, c0, s0, 2) << 32; // 32 m3
            fWord |= _scaled(Q.lane24(fw, 24) << 9, c0, s0, 3) << 48; // 32 m4
            fWord |= _scaled(Q.lane24(fw, 48) << 8, c0, s0, 4) << 64; // 16 m5
            fWord |= _scaled(32 * w.m9, sc[1], sc[3], 0) << FR.LANE_F9; // f9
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

    /// @dev Coverage strata of a commitment: u >= 0.95, and a drain of at least 10% of free liquidity in the tick.
    function _strata(uint256 uT, uint256 f8) private pure returns (uint256 st) {
        if (uT * 20 >= 19 * FR.Q24) st |= FR.STRATUM_HIGH_U;
        if (f8 * 10 >= 4096) st |= FR.STRATUM_BIG_FLOW;
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                         4-5. MATURE, SCORE, LEARN                                            */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// @dev Hop B's scoring: matures the commitments of tick T - H (y = max uHist over T-H+1..T; in MODEL FROZEN
    /// predicts q*_FRZ = F . z + theta_FRZ on `w2 & FEAT_MASK`, into lane 240 by `Q.q15Wide`, D44), scores them in
    /// slot order (every lane as min(lane, 2^15), D44) and keeps the core's tier in step with the board (MODEL and
    /// BASELINE; TRIGGER's stays CLOSED). Returns ForesightScore's bits, with the tier after scoring in bits 8..15, and
    /// in MODEL the valid labels for hop C.
    function _mature(Layout storage s, Core memory c, uint256 T) private returns (uint256 out, uint256 yPacked) {
        uint256 H = c.H;
        if (T < H) return (0, 0);
        uint256 idx = (T - H) % c.ringLen;
        uint256[4] memory w2s;
        uint256[4] memory info;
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
                if (y > FR.Q15) y = FR.Q15;
                if (model) {
                    // FROZEN: q*_F = F . z_{T-H} + theta_F(T - H), from the committed z, on the wide grid like every
                    // other lane (D44: `Q.q15Wide`); hop B scores it as min(q*_FRZ, 2^15).
                    if (!fLoaded) {
                        F = s.F;
                        fLoaded = true;
                    }
                    x[0] = slot[0];
                    x[1] = slot[1];
                    int256 qF = BrainCall.predict(F, x, w2 & FR.FEAT_MASK) + (Q.lane16(w2, 15) << 9);
                    w2 = (w2 & ~(uint256(0xffff) << FR.LANE_FRZ)) | (Q.q15Wide(qF) << FR.LANE_FRZ);
                    yPacked |= (y << (16 * m)) | (uint256(1) << (240 + m));
                }
            }
            w2s[m] = w2;
            info[m] = 1 | (reason << 8) | (y << 16);
            any = true;
        }
        if (!any) return (0, 0);
        out = ForesightScore.score(T, w2s, info) | FR.OUT_SCORED;
        if (c.mode != FR.MODE_TRIGGER) c.tier = uint8(out >> FR.OUT_TIER_SHIFT);
    }

    /// @dev Hop C's learning: NLMS on W and V on the matured commitment of T - H of every market with a valid bit in
    /// `yPacked`, in slot order, the brain on `w2 & FEAT_MASK`; then `wHash` and TrainStep.
    function _learn(Layout storage s, Core memory c, uint256 T, uint256 yPacked) private {
        uint256 idx = (T - c.H) % c.ringLen;
        uint256[6] memory W = s.W;
        uint256[2] memory V = s.V;
        Params memory p = s.params;
        uint256 freeze = c.flags & FR.F_FREEZE_BIAS != 0 ? ForesightBrain.FREEZE_BIAS : 0;
        uint256[2] memory x;
        uint256 n;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((yPacked >> (240 + m)) & 1 == 0) continue;
            uint256[3] storage slot = s.mk[m].ring[idx];
            x[0] = slot[0];
            x[1] = slot[1];
            uint256 f = slot[2] & FR.FEAT_MASK;
            int256 y = int256((yPacked >> (16 * m)) & 0xffff) << 9;
            int256 q = BrainCall.predict(W, x, f);
            BrainCall.update(W, x, f, y, q, p.eta | freeze);
            int256 ql = BrainCall.predictLin(V, f);
            BrainCall.updateLin(V, f, y, ql, p.linEta | freeze);
            ++n;
        }
        if (n == 0) return;
        s.W = W;
        s.V = V;
        bytes32 h = keccak256(abi.encode(W));
        s.wHash = h;
        emit I.TrainStep(uint64(T), uint8(n), h);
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

    /// @dev Split mode, at hop A with `pendingB != 0` (spec-v1.2 7.1): hop C of `pendingB` never ran (F_LEARN_DUE):
    /// LearnLost, W and V keep their values; or hop B never ran: its maturing labels are dropped (HOP_LOST).
    function _lostHop(Layout storage s, Core memory c) private {
        uint256 T = c.pendingB;
        if (c.flags & FR.F_LEARN_DUE != 0) {
            emit I.LearnLost(uint64(T));
            return;
        }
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
