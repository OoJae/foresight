// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { IForesightReactive as I } from "../IForesightReactive.sol";
import { FR, FRStorage, Layout, Market, Core, Params, Theta, Board, ScoreBoard } from "./FRStorage.sol";
import { Q } from "./Q.sol";
import { Pack } from "./Pack.sol";

/// @title ForesightScore
/// @notice Scoring, calibration, the Hedge, evidence and tiers (spec-v1.2 3.3-3.5, 4.2, 4.3), run on matured labels
/// inside hop B, on ForesightReactive's storage. Its functions are internal: they compile into the ForesightTick
/// artifact, which saves the cold library access of a separate DELEGATECALL in every hop B.
///
/// Per label (test-then-train: these commitments were fixed H ticks ago):
/// - loss: rho(y, q) = (y - q)(0.9 - 1{y < q}), with y in [0, 2^15] (u <= 1) and q = min(lane, 2^15), the committed
///   lane read as the value that leaves the chain (D43, D44: a committed lane, q*_FRZ included, lives on the wide grid
///   [0, 65,535] Q15 and may exceed 1; the chain publishes min(lane, 1) and scores that same number). 10 rho is then an
///   exact integer (9 (y - q) or q - y, at most 9 * 2^15 < 2^19), so the per-block sums carry no rounding;
/// - calibration (ACI, per market and predictor): theta += gamma (1{y > q*} - 0.1), clamped to [-0.2, 0.3], one
///   half-to-even rounding in Q24. Clamp hits are counted;
/// - coverage of the published predictor, per market (and for u >= 0.95 at commit); the Hedge update (MODEL).
/// Per block of 64 labels: the window (last 8 blocks) and its verdicts (loss floor, coverage against the open and stay
/// bands). Per scored tick: one e-process lane, then the tier with hysteresis.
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

    /// @notice Scores the labels maturing at tick T (spec-v1.2 7.10; the signature is frozen): `scoreV12`.
    function score(uint256 T, uint256[4] memory w2s, uint256[4] memory info) internal returns (uint256 out) {
        return scoreV12(T, w2s, info);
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

    /* ========================================================================================================== */
    /*   v1.2 (docs/spec-v1.2.md 3.3-3.5, 4.1-4.3, 7.2-7.5, 7.8, 7.10). `score` above runs `scoreV12`; v1.1's       */
    /*   _label, _emitScored, _closeBlock, windowStats, eprocess and evaluate were deleted at P1's flip.           */
    /*                                                                                                              */
    /*   Words, all per spec 7.2-7.5:                                                                               */
    /*   - ring word 2 (the commitment): FR.LANE_*; q*_FRZ is in lane 240 when `score` sees it (hop B fills it);   */
    /*   - theta word (Market.th, raw): seven int24 Q24 offsets in FR.TH_* order, then n, cov (uint24) and nHi,    */
    /*     covHi (uint16) of the PUBLISHED predictor; bits 248..255 are kept as they are;                          */
    /*   - hx word (Market.hx): v_i int32 Q24 at 32i, m_i uint16 Q15 at 160 + 16i, i over [CP1, CP2, CP3, ESN,    */
    /*     LIN] (FR.HX_*); bits 240..255 are written as 0;                                                          */
    /*   - ens word (Layout.ens, raw): gammaCp2 | gammaCp3 << 32 | gammaEns << 64 | beta << 96 | alpha << 128;     */
    /*   - block words: the four 10-rho sums are [pub, CP1, ESN, FRZ], each on min(lane, 2^15) (D44); ESN and FRZ  */
    /*     are 0 outside MODEL.                                                                                     */
    /* ========================================================================================================== */

    /// @dev hedgeInit(): v_i = 0 and m_i = 32,768 (uniform) for the five experts.
    uint256 internal constant HEDGE_INIT = (uint256(32_768) << 160) | (uint256(32_768) << 176)
        | (uint256(32_768) << 192) | (uint256(32_768) << 208) | (uint256(32_768) << 224);
    /// @dev Bits 0..159 of hx: the five log-weights.
    uint256 internal constant HX_V_MASK = (uint256(1) << 160) - 1;
    /// @dev 10 * 2^15: beta (Q24) times a 10-rho-Q15 loss difference, divided by this, is beta * rho in Q24.
    uint256 internal constant HEDGE_DIV = 327_680;

    /// @notice v1.2 `score` (spec 3.7 hop B, 7.10): scores the labels maturing at tick T, one per active slot at most,
    /// on the scoreboard of the current kind. Per valid label: the seven losses and ACI updates, the coverage counters
    /// of the published lane, the block sums and (MODEL) the Hedge update with its cache refresh; then `Scored`. Per
    /// scored tick, in MODEL and BASELINE: the scaled-Delta e-process lane T mod H (only when the denominator is
    /// non-zero), then `evaluateV12`. TRIGGER skips both, so its tier stays where it is (CLOSED). MODEL then emits
    /// `EnsembleStep` with every active slot's hx.
    /// @param w2s Ring word 2 of each matured commitment, with q*_FRZ in lane 240 (MODEL).
    /// @param info Per slot: bit 0 = a commitment matured, bits 8..15 = drop reason (0 = valid), bits 16..31 = y (Q15).
    /// @return out FR.OUT_* bits, with the tier after scoring in bits 8..15 (MODEL and BASELINE; 0 in TRIGGER).
    function scoreV12(uint256 T, uint256[4] memory w2s, uint256[4] memory info) internal returns (uint256 out) {
        Layout storage s = FRStorage.load();
        Core memory c = Pack.loadCore(s.core);
        ScoreBoard storage sb = s.boards[c.kind];
        Board memory b = Pack.loadBoard(sb.b);
        Tick memory x;
        x.p = s.params;
        x.ens = ensWord(s);
        x.T = T;
        x.kind = c.kind;
        x.model = c.mode == FR.MODE_MODEL;
        x.bi = b.blocksDone % FR.BLOCK_RING;
        x.blk = sb.blocks[x.bi];
        uint256[4] memory hxs;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if (info[m] & 1 != 0) hxs[m] = _scoreOne(s, sb, b, x, m, w2s[m], info[m]);
        }
        sb.blocks[x.bi] = x.blk;
        if (c.mode != FR.MODE_TRIGGER) {
            if (x.den != 0) b.eMinQ10 = int16(eprocessV12(sb, T % c.H, x.num, x.den, c.H));
            out = evaluateV12(s, sb, b, c.H, T) | (uint256(b.tier) << FR.OUT_TIER_SHIFT);
        }
        Pack.storeBoard(sb.b, b);
        if (x.model) _emitEnsembleStep(s, T, c.activeMask, hxs);
    }

    /// @dev Per-tick context of `scoreV12`: rates, the open block, and the e-process sums num = sum (L_CP1 - L_pub)
    /// (10-rho-Q15, the losses of `labelV12`) and den = sum 9 |min(q_CP1, 2^15) - min(q_pub, 2^15)| (Q15) over the
    /// tick's valid labels (D44: both on the store value, so |num| <= den still holds label by label).
    struct Tick {
        Params p;
        uint256 ens;
        uint256 T;
        uint256 bi;
        uint256 blk;
        int256 num;
        uint256 den;
        uint8 kind;
        bool model;
    }

    /// @dev One matured commitment of slot m: a dropped label is counted and reported; a valid one is scored
    /// (`labelV12`), added to the open block (closing it at 64 labels) and to the e-process sums, then `Scored`.
    /// Returns the hx word written (0 if none).
    function _scoreOne(
        Layout storage s,
        ScoreBoard storage sb,
        Board memory b,
        Tick memory x,
        uint256 m,
        uint256 w2,
        uint256 inf
    ) private returns (uint256 hx) {
        Market storage mk = s.mk[m];
        uint8 reason = uint8(inf >> 8);
        if (reason != 0) {
            emit I.LabelDropped(uint64((w2 >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY), mk.marketId, reason);
            if (reason != FR.DROP_RESET && b.nDropped < type(uint24).max) ++b.nDropped;
            return 0;
        }
        uint256 y = (inf >> 16) & 0xffff;
        if (y > FR.Q15) y = FR.Q15;
        uint256 add;
        bool covered;
        (add, covered, hx) = labelV12(mk, x.p, x.ens, b, w2, y, x.model);
        _addToBlock(s, sb, b, x, add);
        unchecked {
            x.num += int256((add >> 56) & M56) - int256(add & M56);
            // D44: the lanes as the losses read them, min(lane, 2^15).
            uint256 qP = (w2 >> FR.LANE_PUB) & 0xffff;
            uint256 qC = (w2 >> FR.LANE_CP1) & 0xffff;
            if (qP > FR.Q15) qP = FR.Q15;
            if (qC > FR.Q15) qC = FR.Q15;
            x.den += 9 * (qP > qC ? qP - qC : qC - qP);
            ++b.nLabels;
        }
        emit I.Scored(uint64(x.T), uint8(m), x.kind, uint64(y * FR.WAD_PER_Q15), w2, covered);
    }

    /// @dev Exact loss sums: one block per 64 labels, a ring of 9 so that the evicted block is still readable.
    function _addToBlock(Layout storage s, ScoreBoard storage sb, Board memory b, Tick memory x, uint256 add) private {
        uint256 blk;
        unchecked {
            blk = x.blk + add;
        }
        blk |= BLOCK_SENTINEL;
        if ((blk >> 232) & 0xff == FR.BLOCK_LABELS) {
            sb.blocks[x.bi] = blk;
            closeBlockV12(s, sb, b, blk);
            x.bi = b.blocksDone % FR.BLOCK_RING;
            blk = BLOCK_SENTINEL;
        }
        x.blk = blk;
    }

    /// @notice One valid label of market `mk` (spec 3.3-3.5, 7.3): losses, ACI offsets, coverage counters and, in
    /// MODEL, the Hedge update. Returns the block increment (10-rho sums [pub, CP1, ESN, FRZ] | covered | n = 1),
    /// whether the published q90 covered y, and the hx word written (0 outside MODEL).
    /// @dev ACI, each `aci` (one half-to-even rounding in Q24, clamp to [-0.2, 0.3], hits counted), on the miss of its
    /// own committed lane: CP1 (gammaCp) in every mode; in MODEL also ESN (gammaModel), LIN (gammaLin), FRZ
    /// (gammaFrz), CP2 and CP3 (EnsParams) and ENS (gammaEns, on the published lane). Outside MODEL the other six
    /// offsets are kept. The Hedge losses are those of the committed lanes [CP1, CP2, CP3, ESN, LIN]. D43, D44: a lane
    /// is a uint16 in [0, 65,535] and may exceed 2^15 = 1; every lane is read as min(lane, 2^15) before any use (pub
    /// 192, CP1 208, ESN 144, FRZ 240, LIN 224, CP2 80, CP3 96), so the seven losses, the block sums, the Hedge losses
    /// and the e-process are the store value's (the number the chain publishes). y <= 2^15, so y > lane iff y >
    /// min(lane, 2^15): the miss tests, the ACI steps and the coverage are those of the raw lane, and a lane at or
    /// above 1 covers with loss 0.
    function labelV12(
        Market storage mk,
        Params memory p,
        uint256 ens,
        Board memory b,
        uint256 w2,
        uint256 y,
        bool model
    ) internal returns (uint256 inc, bool covered, uint256 hx) {
        uint256 hits;
        uint256 lw; // the Hedge losses [CP1, CP2, CP3, ESN, LIN], 32 bits each
        Theta storage th = mk.th;
        // The integers of `loss10` and `aci` (Score.t.sol and Hedge.t.sol pin every lane against them), written out
        // in assembly for gas: 10 rho(y, q) = q - y if q > y, else 9 (y - q); each offset moves by
        // rshift_halfEven(gamma (1{miss} 2^24 - 1,677,722), 24), computed as floor((v + 2^23 - 1 + parity) / 2^24), then
        // is clamped to [-3,355,443, 5,033,165] with the hit counted. Gammas: Params (memory) gModel at +64, gLin +96,
        // gCp +128, gFrz +160 (pinned by Score.t.sol testFuzz_label_aciMatchesReference); the ens word for CP2,
        // CP3 and ENS. D44: each lane is capped at 2^15 (0x8000) right after it is read.
        assembly ("memory-safe") {
            let thSlot := th.slot
            let tw := sload(thSlot)
            {
                let qPub := and(shr(192, w2), 0xffff)
                if gt(qPub, 0x8000) { qPub := 0x8000 }
                covered := iszero(gt(y, qPub))
                let l := sub(qPub, y)
                if iszero(gt(qPub, y)) { l := mul(9, sub(y, qPub)) }
                inc := or(l, or(shl(232, 1), shl(224, covered)))
            }
            {
                // CP1, gammaCp: lane 208, offset bits 24
                let q := and(shr(208, w2), 0xffff)
                if gt(q, 0x8000) { q := 0x8000 }
                let l := sub(q, y)
                if iszero(gt(q, y)) { l := mul(9, sub(y, q)) }
                inc := or(inc, shl(56, l))
                lw := l
                let t := signextend(2, shr(24, tw))
                let pr := mul(mload(add(p, 128)), sub(mul(gt(y, q), 0x1000000), 1677722))
                t := add(t, sar(24, add(pr, add(0x7fffff, and(sar(24, pr), 1)))))
                if slt(t, not(3355442)) {
                    t := not(3355442)
                    hits := add(hits, 1)
                }
                if sgt(t, 5033165) {
                    t := 5033165
                    hits := add(hits, 1)
                }
                tw := or(and(tw, not(shl(24, 0xffffff))), shl(24, and(t, 0xffffff)))
            }
            if model {
                {
                    // ESN, gammaModel: lane 144, offset bits 0
                    let q := and(shr(144, w2), 0xffff)
                    if gt(q, 0x8000) { q := 0x8000 }
                    let l := sub(q, y)
                    if iszero(gt(q, y)) { l := mul(9, sub(y, q)) }
                    inc := or(inc, shl(112, l))
                    lw := or(lw, shl(96, l))
                    let t := signextend(2, shr(0, tw))
                    let pr := mul(mload(add(p, 64)), sub(mul(gt(y, q), 0x1000000), 1677722))
                    t := add(t, sar(24, add(pr, add(0x7fffff, and(sar(24, pr), 1)))))
                    if slt(t, not(3355442)) {
                        t := not(3355442)
                        hits := add(hits, 1)
                    }
                    if sgt(t, 5033165) {
                        t := 5033165
                        hits := add(hits, 1)
                    }
                    tw := or(and(tw, not(shl(0, 0xffffff))), shl(0, and(t, 0xffffff)))
                }
                {
                    // FRZ, gammaFrz: lane 240, offset bits 72
                    let q := and(shr(240, w2), 0xffff)
                    if gt(q, 0x8000) { q := 0x8000 }
                    let l := sub(q, y)
                    if iszero(gt(q, y)) { l := mul(9, sub(y, q)) }
                    inc := or(inc, shl(168, l))
                    let t := signextend(2, shr(72, tw))
                    let pr := mul(mload(add(p, 160)), sub(mul(gt(y, q), 0x1000000), 1677722))
                    t := add(t, sar(24, add(pr, add(0x7fffff, and(sar(24, pr), 1)))))
                    if slt(t, not(3355442)) {
                        t := not(3355442)
                        hits := add(hits, 1)
                    }
                    if sgt(t, 5033165) {
                        t := 5033165
                        hits := add(hits, 1)
                    }
                    tw := or(and(tw, not(shl(72, 0xffffff))), shl(72, and(t, 0xffffff)))
                }
                {
                    // LIN, gammaLin: lane 224, offset bits 48
                    let q := and(shr(224, w2), 0xffff)
                    if gt(q, 0x8000) { q := 0x8000 }
                    let l := sub(q, y)
                    if iszero(gt(q, y)) { l := mul(9, sub(y, q)) }
                    lw := or(lw, shl(128, l))
                    let t := signextend(2, shr(48, tw))
                    let pr := mul(mload(add(p, 96)), sub(mul(gt(y, q), 0x1000000), 1677722))
                    t := add(t, sar(24, add(pr, add(0x7fffff, and(sar(24, pr), 1)))))
                    if slt(t, not(3355442)) {
                        t := not(3355442)
                        hits := add(hits, 1)
                    }
                    if sgt(t, 5033165) {
                        t := 5033165
                        hits := add(hits, 1)
                    }
                    tw := or(and(tw, not(shl(48, 0xffffff))), shl(48, and(t, 0xffffff)))
                }
                {
                    // CP2, ens.gammaCp2: lane 80, offset bits 96
                    let q := and(shr(80, w2), 0xffff)
                    if gt(q, 0x8000) { q := 0x8000 }
                    let l := sub(q, y)
                    if iszero(gt(q, y)) { l := mul(9, sub(y, q)) }
                    lw := or(lw, shl(32, l))
                    let t := signextend(2, shr(96, tw))
                    let pr := mul(and(ens, 0xffffffff), sub(mul(gt(y, q), 0x1000000), 1677722))
                    t := add(t, sar(24, add(pr, add(0x7fffff, and(sar(24, pr), 1)))))
                    if slt(t, not(3355442)) {
                        t := not(3355442)
                        hits := add(hits, 1)
                    }
                    if sgt(t, 5033165) {
                        t := 5033165
                        hits := add(hits, 1)
                    }
                    tw := or(and(tw, not(shl(96, 0xffffff))), shl(96, and(t, 0xffffff)))
                }
                {
                    // CP3, ens.gammaCp3: lane 96, offset bits 120
                    let q := and(shr(96, w2), 0xffff)
                    if gt(q, 0x8000) { q := 0x8000 }
                    let l := sub(q, y)
                    if iszero(gt(q, y)) { l := mul(9, sub(y, q)) }
                    lw := or(lw, shl(64, l))
                    let t := signextend(2, shr(120, tw))
                    let pr := mul(and(shr(32, ens), 0xffffffff), sub(mul(gt(y, q), 0x1000000), 1677722))
                    t := add(t, sar(24, add(pr, add(0x7fffff, and(sar(24, pr), 1)))))
                    if slt(t, not(3355442)) {
                        t := not(3355442)
                        hits := add(hits, 1)
                    }
                    if sgt(t, 5033165) {
                        t := 5033165
                        hits := add(hits, 1)
                    }
                    tw := or(and(tw, not(shl(120, 0xffffff))), shl(120, and(t, 0xffffff)))
                }
                {
                    // ENS, ens.gammaEns, on the published lane's miss
                    let t := signextend(2, shr(144, tw))
                    let pr := mul(and(shr(64, ens), 0xffffffff), sub(mul(iszero(covered), 0x1000000), 1677722))
                    t := add(t, sar(24, add(pr, add(0x7fffff, and(sar(24, pr), 1)))))
                    if slt(t, not(3355442)) {
                        t := not(3355442)
                        hits := add(hits, 1)
                    }
                    if sgt(t, 5033165) {
                        t := 5033165
                        hits := add(hits, 1)
                    }
                    tw := or(and(tw, not(shl(144, 0xffffff))), shl(144, and(t, 0xffffff)))
                }
            }
            // Counters of the published predictor, saturating: n and cov (bits 168, 192) stop together at 2^24 - 1,
            // nHi and covHi (216, 232) at 2^16 - 1, so cov <= n always holds. Bits 248..255 are kept.
            if iszero(eq(and(shr(168, tw), 0xffffff), 0xffffff)) {
                tw := add(tw, or(shl(168, 1), shl(192, covered)))
            }
            if and(iszero(iszero(and(w2, shl(184, 1)))), iszero(eq(and(shr(216, tw), 0xffff), 0xffff))) {
                tw := add(tw, or(shl(216, 1), shl(232, covered)))
            }
            sstore(thSlot, tw)
        }
        if (model) {
            hx = hedgeStep(mk.hx, lw, uint32(ens >> 96));
            mk.hx = hx;
        }
        if (hits != 0) {
            uint256 ch = uint256(b.clampHits) + hits;
            b.clampHits = uint24(ch > type(uint24).max ? type(uint24).max : ch);
        }
    }

    /// @notice One Hedge update (spec 3.4) of the book `hx` with the five losses `lw` (10-rho-Q15, expert i at bits
    /// 32i, [CP1, CP2, CP3, ESN, LIN]) and the rate `betaQ24`:
    /// x_i = udivHE(beta (L_i - min_j L_j), 327,680); a_i = v_i - x_i; v_i' = max(a_i - max_j a_j, INT32_MIN); then the
    /// cache is rebuilt from v' (`hedgeRebuildCache`). The max lane is exactly 0 with weight 32,768; equal losses or
    /// beta = 0 leave a normalised book unchanged.
    /// @dev beta < 2^32 and L_i < 2^19, so beta (L_i - L_min) < 2^51 and a_i >= -2^31 - 2^33: no overflow anywhere.
    function hedgeStep(uint256 hx, uint256 lw, uint256 betaQ24) internal pure returns (uint256) {
        uint256 v;
        assembly ("memory-safe") {
            // udivHE(n, 327,680) = floor((n + 163,839 + parity(floor(n / 327,680))) / 327,680)
            function xhe(n) -> x {
                x := div(add(n, add(163839, and(div(n, 327680), 1))), 327680)
            }
            let l0 := and(lw, 0xffffffff)
            let l1 := and(shr(32, lw), 0xffffffff)
            let l2 := and(shr(64, lw), 0xffffffff)
            let l3 := and(shr(96, lw), 0xffffffff)
            let l4 := and(shr(128, lw), 0xffffffff)
            let lmin := l0
            if lt(l1, lmin) { lmin := l1 }
            if lt(l2, lmin) { lmin := l2 }
            if lt(l3, lmin) { lmin := l3 }
            if lt(l4, lmin) { lmin := l4 }
            let a0 := sub(signextend(3, shr(0, hx)), xhe(mul(betaQ24, sub(l0, lmin))))
            let a1 := sub(signextend(3, shr(32, hx)), xhe(mul(betaQ24, sub(l1, lmin))))
            let a2 := sub(signextend(3, shr(64, hx)), xhe(mul(betaQ24, sub(l2, lmin))))
            let a3 := sub(signextend(3, shr(96, hx)), xhe(mul(betaQ24, sub(l3, lmin))))
            let a4 := sub(signextend(3, shr(128, hx)), xhe(mul(betaQ24, sub(l4, lmin))))
            let mx := a0
            if sgt(a1, mx) { mx := a1 }
            if sgt(a2, mx) { mx := a2 }
            if sgt(a3, mx) { mx := a3 }
            if sgt(a4, mx) { mx := a4 }
            a0 := sub(a0, mx)
            if slt(a0, not(0x7fffffff)) { a0 := not(0x7fffffff) }
            a1 := sub(a1, mx)
            if slt(a1, not(0x7fffffff)) { a1 := not(0x7fffffff) }
            a2 := sub(a2, mx)
            if slt(a2, not(0x7fffffff)) { a2 := not(0x7fffffff) }
            a3 := sub(a3, mx)
            if slt(a3, not(0x7fffffff)) { a3 := not(0x7fffffff) }
            a4 := sub(a4, mx)
            if slt(a4, not(0x7fffffff)) { a4 := not(0x7fffffff) }
            v := or(
                or(and(a0, 0xffffffff), shl(32, and(a1, 0xffffffff))),
                or(or(shl(64, and(a2, 0xffffffff)), shl(96, and(a3, 0xffffffff))), shl(128, and(a4, 0xffffffff)))
            )
        }
        return hedgeRebuildCache(v);
    }

    /// @notice The ensemble mix of spec 3.5, used by `_commit` (hop A) and `predictNow`: with the cached weights m_i of
    /// `hx` and the committed Q15 expert lanes of `w2` (CP1 208, CP2 80, CP3 96, ESN 144, LIN 224; each in [0, 65,535]
    /// since D43, mixed as they are, not capped), q*_ENS = q15Wide(udivHE((sum_i m_i q_i) << 9, sum_i m_i) +
    /// thetaEnsQ24), in [0, 65,535] (D43: on the committed lane grid, not cut to 1). Only the value that leaves the
    /// chain is cut to 1 (`Q.storeWad`), and hop B scores that value, min(q*_ENS, 2^15), like every lane (D44).
    /// @dev The cache of a valid book has a lane at 32,768, so the denominator is >= 32,768. An all-zero cache (an hx
    /// word never written, whose log-weights are then all 0) is read as the uniform book it encodes. num < 5 * 2^15 *
    /// 2^16 = 2^34.4, so num << 9 cannot overflow.
    function mixQ15(uint256 hx, uint256 w2, int256 thetaEnsQ24) internal pure returns (uint256 qEnsQ15) {
        uint256 num;
        uint256 den;
        assembly ("memory-safe") {
            let m0 := and(shr(160, hx), 0xffff)
            let m1 := and(shr(176, hx), 0xffff)
            let m2 := and(shr(192, hx), 0xffff)
            let m3 := and(shr(208, hx), 0xffff)
            let m4 := and(shr(224, hx), 0xffff)
            den := add(add(add(m0, m1), add(m2, m3)), m4)
            if iszero(den) {
                m0 := 1
                m1 := 1
                m2 := 1
                m3 := 1
                m4 := 1
                den := 5
            }
            num := add(
                add(mul(m0, and(shr(208, w2), 0xffff)), mul(m1, and(shr(80, w2), 0xffff))),
                add(
                    add(mul(m2, and(shr(96, w2), 0xffff)), mul(m3, and(shr(144, w2), 0xffff))),
                    mul(m4, and(shr(224, w2), 0xffff))
                )
            )
        }
        return Q.q15Wide(int256(Q.udivHE(num << 9, den)) + thetaEnsQ24);
    }

    /// @notice A fresh Hedge book: v_i = 0, m_i = 32,768 (uniform). Used by `setSlot` and `initState`.
    function hedgeInit() internal pure returns (uint256 hx) {
        return HEDGE_INIT;
    }

    /// @notice `hx` with its m cache rebuilt from its log-weights: m_i = rshift_halfEven(expNegQ24(-v_i), 9). The
    /// log-weights (bits 0..159) are kept; bits 240..255 are cleared. A v_i >= 0 counts as 0 (weight 32,768); a valid
    /// book has max v = 0 (`initState` checks it).
    function hedgeRebuildCache(uint256 hx) internal pure returns (uint256 out) {
        // `Q.expNegQ24` and the rshift_halfEven by 9, inline per lane (Hedge.t.sol pins every lane against them).
        assembly ("memory-safe") {
            out := and(hx, 0xffffffffffffffffffffffffffffffffffffffff)
            for { let i := 0 } lt(i, 5) { i := add(i, 1) } {
                let v := signextend(3, shr(shl(5, i), hx))
                let m := 32768
                if slt(v, 0) {
                    let x := sub(0, v)
                    m := 0
                    if lt(x, 285212672) {
                        let k := div(x, 11629080)
                        let r := shl(24, sub(x, mul(k, 11629080)))
                        let one := shl(48, 1)
                        let t := sub(one, div(r, 10))
                        t := sub(one, div(shr(48, mul(r, t)), 9))
                        t := sub(one, div(shr(48, mul(r, t)), 8))
                        t := sub(one, div(shr(48, mul(r, t)), 7))
                        t := sub(one, div(shr(48, mul(r, t)), 6))
                        t := sub(one, div(shr(48, mul(r, t)), 5))
                        t := sub(one, div(shr(48, mul(r, t)), 4))
                        t := sub(one, div(shr(48, mul(r, t)), 3))
                        t := sub(one, div(shr(48, mul(r, t)), 2))
                        t := sub(one, shr(48, mul(r, t)))
                        let sh := add(24, k)
                        let e := shr(sh, t)
                        let rem := sub(t, shl(sh, e))
                        let half := shl(sub(sh, 1), 1)
                        if or(gt(rem, half), and(eq(rem, half), and(e, 1))) { e := add(e, 1) }
                        m := shr(9, e)
                        rem := and(e, 511)
                        if or(gt(rem, 256), and(eq(rem, 256), and(m, 1))) { m := add(m, 1) }
                    }
                }
                out := or(out, shl(add(160, shl(4, i)), m))
            }
        }
    }

    /// @notice One step of the scaled-Delta e-process (spec 4.3) on lane j: d = floor(2^24 num / den) in Q24, with
    /// num = sum_k (L_CP1,k - L_pub,k) and den = sum_k 9 |q_CP1,k - q_pub,k| over the tick's valid labels, each q the
    /// store value min(lane, 2^15) (D44; `scoreV12` builds both), then
    /// E_j <- E_j (1 + lambda_j d) with lambda_j in [0, 1/2] by v1.1's online Newton step on lane j's own past.
    /// Returns floor(ln(min_{j<H} E_j) * 2^10) from the shadow word. den = 0 is no bet: nothing is written.
    /// @dev Pinball loss is 9-Lipschitz in 10-rho-Q15 units, so |num| <= den and |d| <= 1 by construction; d is
    /// still clamped to [-1, 1] so that 1 + lambda d >= 1/2 holds for any input. ln(1 + x) is floored (conservative).
    function eprocessV12(ScoreBoard storage sb, uint256 j, int256 num, uint256 den, uint256 H)
        internal
        returns (int256)
    {
        if (den == 0) return Q.minLaneU16(sb.shadow, H) - 32_768;
        uint256 wi = j >> 1;
        uint256 sh = (j & 1) << 7;
        uint256 lw = sb.lanes[wi];
        int256 d;
        int256 logE;
        int256 x48;
        // The integers of v1.1's `eprocess` (EProcess.t.sol checks the two agree step by step); assembly for gas.
        assembly ("memory-safe") {
            // d = floor(num 2^24 / den), den > 0, clamped to [-2^24, 2^24]
            let n := shl(24, num)
            d := sdiv(n, den)
            if and(slt(n, 0), iszero(iszero(smod(n, den)))) { d := sub(d, 1) }
            if sgt(d, 0x1000000) { d := 0x1000000 }
            if slt(d, sub(0, 0x1000000)) { d := sub(0, 0x1000000) }
            let lane := shr(sh, lw)
            logE := signextend(5, lane)
            x48 := mul(and(shr(48, lane), 0xffffff), d) // lambda d, Q48
        }
        // logE += Q.ln1pQ24(x48), its series written out: x = x48 << 16 (Q64), t = x / (2 + x) truncated, then the odd
        // terms t^k / k to k = 23, each truncated, and floor(2 sum / 2^40) (EProcess.t.sol pins it against Q.ln1pQ24).
        assembly ("memory-safe") {
            let x := shl(16, x48)
            let t := sdiv(shl(64, x), add(shl(65, 1), x))
            let t2 := sar(64, mul(t, t))
            let term := t
            let sum := t
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 3))
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 5))
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 7))
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 9))
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 11))
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 13))
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 15))
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 17))
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 19))
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 21))
            term := sar(64, mul(term, t2))
            sum := add(sum, sdiv(term, 23))
            logE := add(logE, sar(40, shl(1, sum)))
        }
        assembly ("memory-safe") {
            let lane := shr(sh, lw)
            let lam := and(shr(48, lane), 0xffffff)
            let A := and(shr(72, lane), 0xffffffffffffff)
            // z = floor(d 2^24 / (2^24 + floor(x48 / 2^24))); the divisor is >= 2^23 since |lambda d| <= 1/2
            let dz := add(0x1000000, sar(24, x48))
            let nz := shl(24, d)
            let z := sdiv(nz, dz)
            if and(slt(nz, 0), iszero(iszero(smod(nz, dz)))) { z := sub(z, 1) }
            A := add(A, shr(24, mul(z, z)))
            // lambda <- clamp(lambda + floor(c z / A), 0, 1/2), c = 2 / (2 - ln 3) in Q24 (37,225,304)
            let nl := mul(37225304, z)
            let st := sdiv(nl, A)
            if and(slt(nl, 0), iszero(iszero(smod(nl, A)))) { st := sub(st, 1) }
            lam := add(lam, st)
            if slt(lam, 0) { lam := 0 }
            if sgt(lam, 0x800000) { lam := 0x800000 }
            if sgt(logE, 0x7fffffffffff) { logE := 0x7fffffffffff }
            if slt(logE, sub(0, 0x800000000000)) { logE := sub(0, 0x800000000000) }
            if gt(A, 0xffffffffffffff) { A := 0xffffffffffffff }
            lane := or(or(and(logE, 0xffffffffffff), shl(48, lam)), shl(72, A))
            lw := or(and(lw, not(shl(sh, 0xffffffffffffffffffffffffffffffff))), shl(sh, lane))
        }
        sb.lanes[wi] = lw;

        // Shadow lanes are offset binary (value + 2^15) so the word is never zero.
        uint256 shadow = Q.put16(sb.shadow, j, Q.sat16(logE >> 14) + 32_768);
        sb.shadow = shadow;
        // Q.minLaneU16(shadow, H) - 2^15, written out.
        int256 mn;
        assembly ("memory-safe") {
            mn := and(shadow, 0xffff)
            if lt(1, H) {
                let u := and(shr(16, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(2, H) {
                let u := and(shr(32, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(3, H) {
                let u := and(shr(48, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(4, H) {
                let u := and(shr(64, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(5, H) {
                let u := and(shr(80, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(6, H) {
                let u := and(shr(96, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(7, H) {
                let u := and(shr(112, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(8, H) {
                let u := and(shr(128, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(9, H) {
                let u := and(shr(144, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(10, H) {
                let u := and(shr(160, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(11, H) {
                let u := and(shr(176, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(12, H) {
                let u := and(shr(192, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(13, H) {
                let u := and(shr(208, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(14, H) {
                let u := and(shr(224, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
            if lt(15, H) {
                let u := and(shr(240, shadow), 0xffff)
                if lt(u, mn) { mn := u }
            }
        }
        return mn - 32_768;
    }

    /// @notice v1.2 tier rule (spec 4.2, 4.3) on the board in memory; returns FR.OUT_* bits.
    /// - integrity = T >= holdUntil && nDropped * 10^4 <= dropMaxBps * (nLabels + nDropped);
    /// - evidence = blocksDone >= 8 && nLabels >= minLabelsPerH * H && B_LOSS_OK (the loss floor, reference CP1);
    /// - CALIBRATED needs integrity, evidence and the window coverage in the open band (from CLOSED) or in the stay
    ///   band (otherwise); EARNED also needs ln(min_j E_j) >= eOpen and stays while >= eClose.
    /// Reasons: INTEGRITY, NO_EVIDENCE, MISCALIBRATED, OK, EVIDENCE, EVIDENCE_LOST. There is no ratio test (INFERIOR is
    /// never set) and no SKILL badge. TierChanged reports the window ratio L_pub / L_CP1 (report only), coverage and
    /// ln(min_j E_j), in WAD, the ratio and ln E saturated at the uint64 / int64 bounds instead of wrapping.
    function evaluateV12(Layout storage s, ScoreBoard storage sb, Board memory b, uint256 H, uint256 T)
        internal
        returns (uint256 out)
    {
        I.TierParams storage tp = s.tp;
        int256 eMin = int256(b.eMinQ10) << 14;
        uint8 from = b.tier;
        uint8 to;
        uint8 reason;
        if (
            T < b.holdUntil || uint256(b.nDropped) * 10_000 > uint256(tp.dropMaxBps) * (uint256(b.nLabels) + b.nDropped)
        ) {
            reason = FR.R_INTEGRITY;
        } else if (
            b.blocksDone < FR.WINDOW_BLOCKS || b.nLabels < uint256(tp.minLabelsPerH) * H || b.bits & FR.B_LOSS_OK == 0
        ) {
            reason = FR.R_NO_EVIDENCE;
        } else if (b.bits & (from == FR.TIER_CLOSED ? FR.B_COV_OPEN : FR.B_COV_STAY) == 0) {
            reason = FR.R_MISCALIBRATED;
        } else if (from == FR.TIER_EARNED) {
            to = eMin < tp.eCloseQ24 ? FR.TIER_CALIBRATED : FR.TIER_EARNED;
            reason = to == FR.TIER_EARNED ? FR.R_OK : FR.R_EVIDENCE_LOST;
        } else {
            to = eMin >= tp.eOpenQ24 ? FR.TIER_EARNED : FR.TIER_CALIBRATED;
            reason = to == FR.TIER_EARNED ? FR.R_EVIDENCE : FR.R_OK;
        }
        if (to != from) {
            (uint256 ratio, uint256 cov,,) = windowStatsV12(sb.window);
            // WAD, saturated rather than wrapped: the ratio (< 2^32 in Q24) passes uint64 above ~18.4, ln E (|eMin| <
            // 2^29 in Q24) passes int64 above ~9.22 nats (E > ~1e4). cov <= 1 always fits.
            uint256 rW = ratio * 1e18 >> 24;
            int256 eW = eMin * 1e18 >> 24;
            emit I.TierChanged(
                from,
                to,
                reason,
                uint64(rW > type(uint64).max ? type(uint64).max : rW),
                uint64(cov * 1e18 >> 24),
                int64(eW > type(int64).max ? type(int64).max : eW < type(int64).min ? type(int64).min : eW)
            );
            out = FR.OUT_TIER_CHANGED | (to < from ? FR.OUT_DOWNGRADE : 0);
        }
        b.tier = to;
        b.reason = reason;
    }

    /// @notice A block of 64 labels completed (v1.2): roll the window (last 8 blocks) and recompute its verdicts, the
    /// loss floor (mean CP1 loss per label >= lossMin) and the coverage bands of the published predictor. Every other
    /// bit of `b.bits` is cleared (B_SKILL and B_RATIO_* are retired).
    function closeBlockV12(Layout storage s, ScoreBoard storage sb, Board memory b, uint256 blk) internal {
        uint256 win = sb.window + (blk & SUMS) + (((blk >> 224) & 0xff) << 224) + (FR.BLOCK_LABELS << 240);
        if (b.blocksDone >= FR.WINDOW_BLOCKS) {
            uint256 old = sb.blocks[(uint256(b.blocksDone) + 1) % FR.BLOCK_RING];
            win -= (old & SUMS) + (((old >> 224) & 0xff) << 224) + (FR.BLOCK_LABELS << 240);
        }
        sb.window = win;
        unchecked {
            ++b.blocksDone;
        }
        I.TierParams storage tp = s.tp;
        (, uint256 cov, uint256 n, uint256 lRef) = windowStatsV12(win);
        uint8 bits;
        if (lRef * 512 >= uint256(tp.lossMinQ24) * 10 * n) bits |= FR.B_LOSS_OK;
        if (cov >= tp.covOpenLoQ24 && cov <= tp.covOpenHiQ24) bits |= FR.B_COV_OPEN;
        if (cov >= tp.covCloseLoQ24 && cov <= tp.covCloseHiQ24) bits |= FR.B_COV_STAY;
        b.bits = bits;
    }

    /// @notice v1.2 window statistics: the report-only ratio L_pub / L_CP1 (Q24, saturating at 2^32 - 1; 1 when both
    /// are 0), the coverage of the published predictor (Q24, floored), the label count and the reference (CP1) loss.
    function windowStatsV12(uint256 win) internal pure returns (uint256 ratio, uint256 cov, uint256 n, uint256 lRef) {
        n = (win >> 240) & 0x7fff;
        uint256 lPub = win & M56;
        lRef = (win >> 56) & M56;
        ratio = lRef == 0 ? (lPub == 0 ? FR.Q24 : type(uint32).max) : (lPub << 24) / lRef;
        if (ratio > type(uint32).max) ratio = type(uint32).max;
        cov = n == 0 ? 0 : (((win >> 224) & 0xffff) << 24) / n;
    }

    /// @notice Sets every e-process lane and the shadow word of `sb` to their initial values (E = 1) and eMinQ10 to 0;
    /// the coverage board (header otherwise, window, blocks) is kept (b-cov, spec 5.2).
    function resetLanes(ScoreBoard storage sb) internal {
        uint256 init = LANE_INIT | (LANE_INIT << 128);
        for (uint256 i; i < 8; ++i) {
            sb.lanes[i] = init;
        }
        sb.shadow = SHADOW_INIT;
        sb.b.eMinQ10 = 0;
    }

    /// @notice The raw `Layout.ens` word (EnsParams packed by Solidity: gammaCp2, gammaCp3, gammaEns, beta, alpha at
    /// bits 0, 32, 64, 96, 128; pinned by test/reactive/Layout.t.sol).
    function ensWord(Layout storage s) internal view returns (uint256 w) {
        I.EnsParams storage e = s.ens;
        assembly ("memory-safe") {
            w := sload(e.slot)
        }
    }

    /// @dev EnsembleStep(T, hx of every active slot in slot order): the word written by this tick's update, or the
    /// stored one for an active slot without a valid label.
    function _emitEnsembleStep(Layout storage s, uint256 T, uint256 mask, uint256[4] memory hxs) private {
        uint256 n;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((mask >> m) & 1 != 0) ++n;
        }
        uint256[] memory out = new uint256[](n);
        uint256 k;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((mask >> m) & 1 == 0) continue;
            uint256 hx = hxs[m];
            out[k++] = hx != 0 ? hx : s.mk[m].hx;
        }
        emit I.EnsembleStep(uint64(T), out);
    }
}
