// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { IForesightReactive as I } from "../IForesightReactive.sol";
import { FR, FRStorage, Layout, Market, Core, Params, Theta, Board, ScoreBoard } from "./FRStorage.sol";
import { Q } from "./Q.sol";
import { Pack } from "./Pack.sol";

/// @title ForesightScore
/// @notice Scoring, calibration, evidence and tiers (spec 4.3, 4.4), run on matured labels inside `react()`, on
/// ForesightReactive's storage. Its functions are internal: they compile into the ForesightTick artifact (19-20 KB),
/// which saves the cold library access of a separate DELEGATECALL in every hop B.
///
/// Per label (test-then-train: these commitments were fixed H ticks ago):
/// - loss: rho(y, q) = (y - q)(0.9 - 1{y < q}), with y and q in Q15 and q clamped to [0, 1]. 10 rho is then an exact
///   integer (9 (y - q) or q - y), so the per-block sums carry no rounding at all;
/// - calibration (ACI, per market and predictor): theta += gamma (1{y > q*} - 0.1), clamped to [-0.2, 0.3], one
///   half-to-even rounding in Q24. Clamp hits are counted;
/// - coverage of the published predictor, per market and per stratum (u >= 0.95 at commit; a drain of >= 10% of free
///   liquidity in the commit tick).
/// Per block of 64 labels: the window (last 8 blocks) and its verdicts (loss floor, ratio and coverage against the open
/// and stay thresholds). Per scored tick: one e-process lane, then the tier with hysteresis.
library ForesightScore {
    uint256 private constant M56 = (uint256(1) << 56) - 1;
    uint256 private constant SUMS = (uint256(1) << 224) - 1;
    uint256 private constant BLOCK_SENTINEL = uint256(1) << 255;
    /// @dev Window word: bit 255 is a sentinel (the label count n uses bits 240..249).
    uint256 internal constant WINDOW_SENTINEL = uint256(1) << 255;
    /// @dev Sixteen shadow lanes at ln E = 0 in offset binary.
    uint256 internal constant SHADOW_INIT = 0x8000800080008000800080008000800080008000800080008000800080008000;
    /// @dev A lane starts at ln E = 0, lambda = 0, A = 1.
    uint256 internal constant LANE_INIT = uint256(1) << (24 + 72);

    /// @notice Scores the labels maturing at tick T (one per active slot at most), updates the scoreboard of the
    /// current kind, the e-process and (MODEL) the tier.
    /// @param w2s Ring word 2 of each matured commitment (f | tick | strata | q15 x 4, FROZEN's already evaluated).
    /// @param info Per slot: bit 0 = a commitment matured, bits 8..15 = drop reason (0 = valid), bits 16..31 = y (Q15).
    /// @return out FR.OUT_* bits.
    function score(uint256 T, uint256[4] memory w2s, uint256[4] memory info) internal returns (uint256 out) {
        Layout storage s = FRStorage.load();
        Core memory c = Pack.loadCore(s.core);
        ScoreBoard storage sb = s.boards[c.kind];
        Board memory b = Pack.loadBoard(sb.b);
        Params memory p = s.params;
        bool model = c.mode == FR.MODE_MODEL;
        uint256 bi = b.blocksDone % FR.BLOCK_RING;
        uint256 blk = sb.blocks[bi];
        int256 dSum;
        uint256 nD;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            uint256 inf = info[m];
            if (inf & 1 == 0) continue;
            Market storage mk = s.mk[m];
            uint256 w2 = w2s[m];
            uint8 reason = uint8(inf >> 8);
            if (reason != 0) {
                emit I.LabelDropped(uint64((w2 >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY), mk.marketId, reason);
                if (reason != FR.DROP_RESET && b.nDropped < type(uint24).max) ++b.nDropped;
                continue;
            }
            uint256 y = (inf >> 16) & 0xffff;
            if (y > FR.Q15) y = FR.Q15;
            (uint256 add, bool covered) = _label(mk, p, b, w2, y, model);
            // Exact loss sums: one block per 64 labels, a ring of 9 so that the evicted block is still readable.
            unchecked {
                blk += add;
            }
            blk |= BLOCK_SENTINEL;
            if ((blk >> 232) & 0xff == FR.BLOCK_LABELS) {
                sb.blocks[bi] = blk;
                _closeBlock(s, sb, b, blk);
                bi = b.blocksDone % FR.BLOCK_RING;
                blk = BLOCK_SENTINEL;
            }

            unchecked {
                dSum += int256((add >> 56) & M56) - int256(add & M56);
                ++nD;
                ++b.nLabels;
            }
            _emitScored(T, m, c.kind, y, w2, covered);
        }
        sb.blocks[bi] = blk;
        if (model) {
            if (nD > 0) b.eMinQ10 = int16(eprocess(sb, T % c.H, dSum, nD, c.H));
            out = evaluate(s, sb, b, c, T) | (uint256(b.tier) << FR.OUT_TIER_SHIFT);
        }
        Pack.storeBoard(sb.b, b);
    }

    /// @dev One valid label: losses, ACI offsets and coverage counters of market `mk`, on the raw theta word (layout in
    /// FRStorage.Theta). Returns the block increment (the four 10-rho sums, covered, n = 1) and whether the model's
    /// q90 covered y.
    function _label(Market storage mk, Params memory p, Board memory b, uint256 w2, uint256 y, bool model)
        private
        returns (uint256 add, bool covered)
    {
        uint256 qM = (w2 >> 192) & 0xffff;
        uint256 qC = (w2 >> 208) & 0xffff;
        uint256 qL = (w2 >> 224) & 0xffff;
        uint256 qF = (w2 >> 240) & 0xffff;
        covered = y <= qM;
        add = loss10(y, qM) | (loss10(y, qC) << 56) | (uint256(1) << 232) | (covered ? uint256(1) << 224 : 0);
        if (model) add |= (loss10(y, qL) << 112) | (loss10(y, qF) << 168);

        uint256 tw = Pack.thetaWord(mk.th);
        uint256 hits;
        uint256 lanes;
        int256 t;
        if (model) {
            (t, hits) = aci(Q.lane32(tw, 0), p.gModel, y > qM, hits);
            lanes = uint256(t) & 0xffffffff;
            (t, hits) = aci(Q.lane32(tw, 2), p.gLin, y > qL, hits);
            lanes |= (uint256(t) & 0xffffffff) << 64;
            (t, hits) = aci(Q.lane32(tw, 3), p.gFrz, y > qF, hits);
            lanes |= (uint256(t) & 0xffffffff) << 96;
        } else {
            lanes = tw & ((uint256(0xffffffff) << 64) | (uint256(0xffffffff) << 96) | 0xffffffff);
        }
        (t, hits) = aci(Q.lane32(tw, 1), p.gCp, y > qC, hits);
        lanes |= (uint256(t) & 0xffffffff) << 32;
        if (hits != 0) {
            uint256 ch = uint256(b.clampHits) + hits;
            b.clampHits = uint24(ch > type(uint24).max ? type(uint24).max : ch);
        }
        uint256 cnt = tw >> 128;
        unchecked {
            uint256 c1 = covered ? 1 : 0;
            if (cnt & 0xffffffff != 0xffffffff) cnt += 1 + (c1 << 32); // n, cov
            if (w2 & FR.STRATUM_HIGH_U != 0 && (cnt >> 64) & 0xffff != 0xffff) cnt += (1 << 64) + (c1 << 80);
            if (w2 & FR.STRATUM_BIG_FLOW != 0 && (cnt >> 96) & 0xffff != 0xffff) cnt += (1 << 96) + (c1 << 112);
        }
        Pack.setThetaWord(mk.th, lanes | (cnt << 128));
    }

    function _emitScored(uint256 T, uint256 m, uint8 kind, uint256 y, uint256 w2, bool covered) private {
        emit I.Scored(
            uint64(T),
            uint8(m),
            kind,
            uint64(y * FR.WAD_PER_Q15),
            uint64(((w2 >> 192) & 0xffff) * FR.WAD_PER_Q15),
            uint64(((w2 >> 208) & 0xffff) * FR.WAD_PER_Q15),
            uint64(((w2 >> 224) & 0xffff) * FR.WAD_PER_Q15),
            uint64(((w2 >> 240) & 0xffff) * FR.WAD_PER_Q15),
            covered
        );
    }

    /// @notice 10 rho(y, q) in Q15: 9 (y - q) when y >= q, else q - y. Exact.
    function loss10(uint256 y, uint256 q) internal pure returns (uint256) {
        unchecked {
            return y >= q ? 9 * (y - q) : q - y;
        }
    }

    /// @notice theta += gamma (1{miss} - 0.1), rounded half to even in Q24, clamped to [-0.2, 0.3].
    function aci(int256 theta, uint32 gamma, bool miss, uint256 hits) internal pure returns (int256, uint256) {
        unchecked {
            int256 err = (miss ? int256(FR.Q24) : int256(0)) - FR.TENTH_Q24;
            int256 t = theta + Q.rshift(int256(uint256(gamma)) * err, 24);
            if (t < FR.THETA_LO_Q24) {
                t = FR.THETA_LO_Q24;
                ++hits;
            } else if (t > FR.THETA_HI_Q24) {
                t = FR.THETA_HI_Q24;
                ++hits;
            }
            return (t, hits);
        }
    }

    /// @dev A block of 64 labels completed: roll the window (last 8 blocks) and recompute its verdicts.
    function _closeBlock(Layout storage s, ScoreBoard storage sb, Board memory b, uint256 blk) private {
        uint256 win = sb.window + (blk & SUMS) + (((blk >> 224) & 0xff) << 224) + (FR.BLOCK_LABELS << 240);
        if (b.blocksDone >= FR.WINDOW_BLOCKS) {
            uint256 old = sb.blocks[(uint256(b.blocksDone) + 1) % FR.BLOCK_RING];
            win -= (old & SUMS) + (((old >> 224) & 0xff) << 224) + (FR.BLOCK_LABELS << 240);
        }
        sb.window = win;
        unchecked {
            ++b.blocksDone;
        }
        I.TierParams memory tp = s.tp;
        (uint256 ratio, uint256 cov, uint256 n, uint256 lRef) = windowStats(win);
        uint8 bits = b.bits & FR.B_SKILL;
        if (lRef * 512 >= uint256(tp.lossMinQ24) * 10 * n) bits |= FR.B_LOSS_OK;
        if (ratio <= tp.ratioOpenQ24) bits |= FR.B_RATIO_OPEN;
        if (ratio <= tp.ratioCloseQ24) bits |= FR.B_RATIO_STAY;
        if (cov >= tp.covOpenLoQ24 && cov <= tp.covOpenHiQ24) bits |= FR.B_COV_OPEN;
        if (cov >= tp.covCloseLoQ24 && cov <= tp.covCloseHiQ24) bits |= FR.B_COV_STAY;
        b.bits = bits;
    }

    /// @notice Window statistics: loss ratio L_model / min(L_CP*, L_LIN) and coverage (Q24), labels, reference loss.
    function windowStats(uint256 win) internal pure returns (uint256 ratio, uint256 cov, uint256 n, uint256 lRef) {
        n = (win >> 240) & 0x7fff;
        uint256 lM = win & M56;
        lRef = (win >> 56) & M56;
        uint256 lLin = (win >> 112) & M56;
        if (lLin < lRef) lRef = lLin;
        ratio = lRef == 0 ? (lM == 0 ? FR.Q24 : type(uint32).max) : (lM << 24) / lRef;
        if (ratio > type(uint32).max) ratio = type(uint32).max;
        cov = n == 0 ? 0 : (((win >> 224) & 0xffff) << 24) / n;
    }

    /// @notice One step of e-process lane j (spec 4.4): E_j <- E_j (1 + lambda_j Delta), then lambda_j by online Newton
    /// step from lane j's own past. Returns floor(ln(min_j E_j) * 2^10) from the shadow copy.
    /// @dev Delta = mean over markets of rho(y, q_CP*) - rho(y, q_model), floored to Q24, in [-0.9, 0.9]; lambda in
    /// [0, 1/2], so the factor is >= 0.55 and no clipping is needed. ln(1 + x) is floored (a conservative wealth).
    /// ONS: z = Delta / (1 + lambda Delta), A += z^2, lambda <- clip(lambda + c z / A, 0, 1/2), c = 2 / (2 - ln 3).
    function eprocess(ScoreBoard storage sb, uint256 j, int256 dSum, uint256 nD, uint256 H) internal returns (int256) {
        uint256 wi = j >> 1;
        uint256 sh = (j & 1) * 128;
        uint256 lw = sb.lanes[wi];
        uint256 lane = (lw >> sh) & type(uint128).max;
        int256 logE;
        assembly ("memory-safe") {
            logE := signextend(5, lane)
        }
        int256 lam = int256((lane >> 48) & 0xffffff);
        int256 A = int256((lane >> 72) & M56);
        unchecked {
            int256 d = Q.floorDiv(dSum * 512, int256(10 * nD)); // Q24
            int256 x48 = lam * d;
            logE += Q.ln1pQ24(x48);
            int256 z = Q.floorDiv(d << 24, int256(FR.Q24) + (x48 >> 24));
            A += (z * z) >> 24;
            lam = Q.clamp(lam + Q.floorDiv(FR.ONS_C_Q24 * z, A), 0, FR.LAMBDA_MAX_Q24);
        }
        if (logE > (int256(1) << 47) - 1) logE = (int256(1) << 47) - 1;
        if (logE < -(int256(1) << 47)) logE = -(int256(1) << 47);
        if (A > int256(M56)) A = int256(M56);
        lane = (uint256(logE) & ((uint256(1) << 48) - 1)) | (uint256(lam) << 48) | (uint256(A) << 72);
        sb.lanes[wi] = (lw & ~(uint256(type(uint128).max) << sh)) | (lane << sh);

        // Shadow lanes are offset binary (value + 2^15) so the word is never zero.
        uint256 shadow = Q.put16(sb.shadow, j, Q.sat16(logE >> 14) + 32_768);
        sb.shadow = shadow;
        return Q.minLaneU16(shadow, H) - 32_768;
    }

    /// @notice Tier evaluation with hysteresis (spec 4.3) on the board in memory; returns FR.OUT_* bits.
    /// @dev CLOSED -> CALIBRATED needs integrity, evidence (8 complete blocks, n / H >= minLabelsPerH, the reference
    /// loss floor), ratio <= ratioOpen and coverage in the open band; it stays while ratio <= ratioClose and coverage is
    /// in the stay band. EARNED additionally needs ln(min_j E_j) >= eOpen and stays while >= eClose.
    function evaluate(Layout storage s, ScoreBoard storage sb, Board memory b, Core memory c, uint256 T)
        internal
        returns (uint256 out)
    {
        I.TierParams memory tp = s.tp;
        int256 eMin = int256(b.eMinQ10) << 14;
        bool integrity = T >= b.holdUntil
            && uint256(b.nDropped) * 10_000 <= uint256(tp.dropMaxBps) * (uint256(b.nLabels) + b.nDropped);
        bool evidence = b.blocksDone >= FR.WINDOW_BLOCKS && b.nLabels >= uint256(tp.minLabelsPerH) * c.H
            && b.bits & FR.B_LOSS_OK != 0;
        uint8 from = b.tier;
        uint8 to;
        uint8 reason;
        bool closed = from == FR.TIER_CLOSED;
        if (!integrity) {
            reason = FR.R_INTEGRITY;
        } else if (!evidence) {
            reason = FR.R_NO_EVIDENCE;
        } else if (b.bits & (closed ? FR.B_RATIO_OPEN : FR.B_RATIO_STAY) == 0) {
            reason = FR.R_INFERIOR;
        } else if (b.bits & (closed ? FR.B_COV_OPEN : FR.B_COV_STAY) == 0) {
            reason = FR.R_MISCALIBRATED;
        } else if (from == FR.TIER_EARNED) {
            to = eMin < tp.eCloseQ24 ? FR.TIER_CALIBRATED : FR.TIER_EARNED;
            reason = to == FR.TIER_EARNED ? FR.R_OK : FR.R_EVIDENCE_LOST;
        } else {
            to = eMin >= tp.eOpenQ24 ? FR.TIER_EARNED : FR.TIER_CALIBRATED;
            reason = to == FR.TIER_EARNED ? FR.R_EVIDENCE : FR.R_OK;
        }
        if (to != from) {
            (uint256 ratio, uint256 cov,,) = windowStats(sb.window);
            emit I.TierChanged(
                from, to, reason, uint64(ratio * 1e18 >> 24), uint64(cov * 1e18 >> 24), int64(eMin * 1e18 >> 24)
            );
            out = FR.OUT_TIER_CHANGED | (to < from ? FR.OUT_DOWNGRADE : 0);
        }
        b.tier = to;
        b.reason = reason;
        b.bits = (b.bits & ~FR.B_SKILL) | (to != FR.TIER_CLOSED && eMin >= tp.eSkillQ24 ? FR.B_SKILL : 0);
    }

    /// @notice Integrity strike: keeps the gate closed for `holdTicks` ticks (spec 4.3, 5.2).
    function strike(Layout storage s, uint256 T, uint8 cause) internal {
        Board storage b = s.boards[s.core.kind].b;
        uint256 until = T + s.tp.holdTicks;
        if (until > b.holdUntil) b.holdUntil = uint40(until);
        if (b.strikes < type(uint24).max) ++b.strikes;
        emit I.IntegrityStrike(uint64(T), cause, uint64(b.holdUntil));
    }

    /// @notice Resets one scoreboard (a new evaluation kind starts at E = 1).
    function resetBoard(ScoreBoard storage sb) internal {
        sb.b = Board(0, 0, 0, 0, FR.TIER_CLOSED, FR.R_NO_EVIDENCE, 0, 0, 0, 0, 0);
        sb.window = WINDOW_SENTINEL;
        sb.shadow = SHADOW_INIT;
        for (uint256 i; i < FR.BLOCK_RING; ++i) {
            sb.blocks[i] = BLOCK_SENTINEL;
        }
        uint256 init = LANE_INIT | (LANE_INIT << 128);
        for (uint256 i; i < 8; ++i) {
            sb.lanes[i] = init;
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*   v1.2 library boundary (spec-v1.2 7.10): signatures frozen in M0 by P1; P2 owns the bodies. `score` keeps  */
    /*   its signature above. Each stub reverts, and nothing in v1.1 calls one.                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice A v1.2 stub was called before its body landed.
    error NotImplemented();

    /// @notice The ensemble mix of spec-v1.2 3.5, used by `_commit` and `predictNow`: with the cached weights m_i of
    /// `hx` (FR.HX_*) and the committed, clamped Q15 expert lanes of `w2` (FR.LANE_*),
    /// q*_ENS = q15Clamped(udivHE((sum_i m_i q_i) << 9, sum_i m_i) + thetaEnsQ24).
    function mixQ15(uint256 hx, uint256 w2, int256 thetaEnsQ24) internal pure returns (uint256 qEnsQ15) {
        hx;
        w2;
        thetaEnsQ24;
        qEnsQ15;
        revert NotImplemented();
    }

    /// @notice A fresh Hedge book: v_i = 0, m_i = 32,768 (uniform). Used by `setSlot` and `initState`.
    function hedgeInit() internal pure returns (uint256 hx) {
        hx;
        revert NotImplemented();
    }

    /// @notice `hx` with its m cache rebuilt from its log-weights: m_i = rshift_halfEven(expNegQ24(-v_i), 9).
    function hedgeRebuildCache(uint256 hx) internal pure returns (uint256) {
        hx;
        revert NotImplemented();
    }

    /// @notice Sets every e-process lane and the shadow word of `sb` to their initial values (E = 1) and eMinQ10 to 0;
    /// the coverage board is kept (b-cov, spec-v1.2 5.2).
    function resetLanes(ScoreBoard storage sb) internal {
        sb.shadow = sb.shadow; // a no-op that keeps the signature's (writing) mutability until the body lands
        revert NotImplemented();
    }
}
