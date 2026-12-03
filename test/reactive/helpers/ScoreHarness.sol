// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IForesightReactive as I } from "../../../src/reactive/IForesightReactive.sol";
import {
    FR,
    FRStorage,
    Layout,
    Market,
    Core,
    Params,
    Board,
    ScoreBoard
} from "../../../src/reactive/lib/FRStorage.sol";
import { ForesightScore } from "../../../src/reactive/lib/ForesightScore.sol";
import { Pack } from "../../../src/reactive/lib/Pack.sol";
import { Q } from "../../../src/reactive/lib/Q.sol";

/// @notice Exposes ForesightScore's v1.2 functions (spec-v1.2 3.3-3.5, 4.2, 4.3, 7.10) and Q's Hedge kernels on a
/// private copy of the namespaced layout, with the spec-v1.2 configuration (3.2, 4.4) at H = 8. The `*Gas` entry points
/// return the gas of the library call alone (gasleft() around it); the tests cool the harness first, so every slot is
/// read cold, as in a hop B reaction.
contract ScoreHarness {
    constructor() {
        Layout storage s = FRStorage.load();
        _tiersV12(s);
        s.params = Params({
            eta: 10_486, linEta: 10_486, gModel: 1049, gLin: 1049, gCp: 4194, gFrz: 1049, handA: 33_554_432, handB: 0
        });
        s.ens = I.EnsParams(8389, 16_777, 131, 207_126, 0);
        Core memory c;
        c.mode = FR.MODE_MODEL;
        c.H = 8;
        c.ringLen = 9;
        c.activeMask = 0x7;
        Pack.storeCore(s.core, c);
        for (uint256 k; k < FR.N_KINDS; ++k) {
            ForesightScore.resetBoard(s.boards[k]);
        }
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            s.mk[m].hx = ForesightScore.hedgeInit();
            s.mk[m].marketId = bytes32(m + 1);
        }
    }

    /// @dev spec-v1.2 4.4, written field by field.
    function _tiersV12(Layout storage s) internal {
        s.tp.eOpenQ24 = 38_630_968;
        s.tp.eCloseQ24 = 27_001_888;
        s.tp.dropMaxBps = 1000;
        s.tp.holdTicks = 32;
        s.tp.minLabelsPerH = 100;
        s.tp.lossMinQ24 = 8389;
        s.tp.covOpenLoQ24 = 14_428_406;
        s.tp.covOpenHiQ24 = 15_770_583;
        s.tp.covCloseLoQ24 = 13_925_089;
        s.tp.covCloseHiQ24 = 16_273_900;
        s.tp.driftTolQ24 = 168;
        s.tp.maxTickGapSecs = 0;
    }

    /* ------------------------------------------------- configuration ------------------------------------------------- */

    function setCore(uint8 mode, uint8 kind, uint8 H, uint8 activeMask) external {
        Layout storage s = FRStorage.load();
        Core memory c = Pack.loadCore(s.core);
        c.mode = mode;
        c.kind = kind;
        c.H = H;
        c.ringLen = H + 1;
        c.activeMask = activeMask;
        Pack.storeCore(s.core, c);
    }

    function setParams(Params calldata p) external {
        FRStorage.load().params = p;
    }

    function setEns(I.EnsParams calldata e) external {
        FRStorage.load().ens = e;
    }

    function setLossMin(uint16 v) external {
        FRStorage.load().tp.lossMinQ24 = v;
    }

    function setCovBands(uint32 openLo, uint32 openHi, uint32 closeLo, uint32 closeHi) external {
        Layout storage s = FRStorage.load();
        s.tp.covOpenLoQ24 = openLo;
        s.tp.covOpenHiQ24 = openHi;
        s.tp.covCloseLoQ24 = closeLo;
        s.tp.covCloseHiQ24 = closeHi;
    }

    function setE(int64 eOpenQ24, int64 eCloseQ24) external {
        Layout storage s = FRStorage.load();
        s.tp.eOpenQ24 = eOpenQ24;
        s.tp.eCloseQ24 = eCloseQ24;
    }

    function setTheta(uint256 m, uint256 w) external {
        Pack.setThetaWord(FRStorage.load().mk[m].th, w);
    }

    function setHx(uint256 m, uint256 w) external {
        FRStorage.load().mk[m].hx = w;
    }

    function setBoard(uint8 kind, Board calldata b) external {
        Pack.storeBoard(FRStorage.load().boards[kind].b, b);
    }

    function setWindow(uint8 kind, uint256 w) external {
        FRStorage.load().boards[kind].window = w;
    }

    function setBlock(uint8 kind, uint256 i, uint256 w) external {
        FRStorage.load().boards[kind].blocks[i] = w;
    }

    function setShadow(uint8 kind, uint256 w) external {
        FRStorage.load().boards[kind].shadow = w;
    }

    function setLanes(uint8 kind, uint256 i, uint256 w) external {
        FRStorage.load().boards[kind].lanes[i] = w;
    }

    function resetBoard(uint8 kind) external {
        ForesightScore.resetBoard(FRStorage.load().boards[kind]);
    }

    /* ----------------------------------------------------- views ----------------------------------------------------- */

    function theta(uint256 m) external view returns (uint256) {
        return Pack.thetaWord(FRStorage.load().mk[m].th);
    }

    function hx(uint256 m) external view returns (uint256) {
        return FRStorage.load().mk[m].hx;
    }

    function board(uint8 kind) external view returns (Board memory) {
        return Pack.loadBoard(FRStorage.load().boards[kind].b);
    }

    function window(uint8 kind) external view returns (uint256) {
        return FRStorage.load().boards[kind].window;
    }

    function blockWord(uint8 kind, uint256 i) external view returns (uint256) {
        return FRStorage.load().boards[kind].blocks[i];
    }

    function shadow(uint8 kind) external view returns (uint256) {
        return FRStorage.load().boards[kind].shadow;
    }

    function laneWord(uint8 kind, uint256 i) external view returns (uint256) {
        return FRStorage.load().boards[kind].lanes[i];
    }

    /// @notice E-process lane j of board `kind`: ln E (Q24), lambda (Q24), A (Q24).
    function lane(uint8 kind, uint256 j) external view returns (int256 logE, uint256 lam, uint256 A) {
        uint256 lw = FRStorage.load().boards[kind].lanes[j >> 1];
        uint256 l = (lw >> ((j & 1) * 128)) & type(uint128).max;
        assembly {
            logE := signextend(5, l)
        }
        lam = (l >> 48) & 0xffffff;
        A = (l >> 72) & ((uint256(1) << 56) - 1);
    }

    /* ---------------------------------------------------- kernels ---------------------------------------------------- */

    function expNeg(uint256 x) external pure returns (uint256) {
        return Q.expNegQ24(x);
    }

    /* ------------------------------------------- gas breakdown probes ------------------------------------------- */

    function probeHedgeGas(uint256 w, uint256 lw, uint256 beta) external view returns (uint256 gasUsed) {
        uint256 g = gasleft();
        uint256 r = ForesightScore.hedgeStep(w, lw, beta);
        gasUsed = g - gasleft();
        if (r == 1) gasUsed = 0;
    }

    function probeRebuildGas(uint256 w) external view returns (uint256 gasUsed) {
        uint256 g = gasleft();
        uint256 r = ForesightScore.hedgeRebuildCache(w);
        gasUsed = g - gasleft();
        if (r == 1) gasUsed = 0;
    }

    function probeStorageGas(uint256 m) external returns (uint256 gasUsed) {
        Market storage mk = FRStorage.load().mk[m];
        uint256 g = gasleft();
        uint256 a = Pack.thetaWord(mk.th);
        Pack.setThetaWord(mk.th, a + 1);
        uint256 b = mk.hx;
        mk.hx = b + 1;
        gasUsed = g - gasleft();
    }

    function probeExpNegGas(uint256 x) external view returns (uint256 gasUsed) {
        uint256 g = gasleft();
        uint256 r = Q.expNegQ24(x);
        gasUsed = g - gasleft();
        if (r == 1) gasUsed = 0;
    }

    function expNegGas(uint256 x) external view returns (uint256 gasUsed, uint256 e) {
        uint256 g = gasleft();
        e = Q.expNegQ24(x);
        gasUsed = g - gasleft();
    }

    function udivHE(uint256 n, uint256 d) external pure returns (uint256) {
        return Q.udivHE(n, d);
    }

    function loss10(uint256 y, uint256 q) external pure returns (uint256) {
        return ForesightScore.loss10(y, q);
    }

    function aci(int256 t, uint32 gamma, bool miss) external pure returns (int256 out, uint256 hits) {
        return ForesightScore.aci(t, gamma, miss, 0);
    }

    function rshift(int256 v, uint256 sh) external pure returns (int256) {
        return Q.rshift(v, sh);
    }

    function hedgeInit() external pure returns (uint256) {
        return ForesightScore.hedgeInit();
    }

    function hedgeRebuildCache(uint256 w) external pure returns (uint256) {
        return ForesightScore.hedgeRebuildCache(w);
    }

    function hedgeStep(uint256 w, uint256 lw, uint256 betaQ24) external pure returns (uint256) {
        return ForesightScore.hedgeStep(w, lw, betaQ24);
    }

    function mix(uint256 w, uint256 w2, int256 thetaEnsQ24) external pure returns (uint256) {
        return ForesightScore.mixQ15(w, w2, thetaEnsQ24);
    }

    function windowStats(uint256 win) external pure returns (uint256 ratio, uint256 cov, uint256 n, uint256 lRef) {
        return ForesightScore.windowStatsV12(win);
    }

    /* --------------------------------------------------- stateful --------------------------------------------------- */

    /// @notice v1.2 `score` on the harness state (core, params, ens, tiers, boards, theta and hx words).
    function score(uint256 T, uint256[4] memory w2s, uint256[4] memory info) external returns (uint256) {
        return ForesightScore.scoreV12(T, w2s, info);
    }

    /// @notice Gas of `scoreV12` alone (the call's own transaction overhead excluded).
    function scoreGas(uint256 T, uint256[4] memory w2s, uint256[4] memory info) external returns (uint256 gasUsed) {
        uint256 g = gasleft();
        ForesightScore.scoreV12(T, w2s, info);
        gasUsed = g - gasleft();
    }

    /// @notice One valid label of slot m, as `scoreV12` runs it (board header from storage, written back).
    function label(uint256 m, uint256 w2, uint256 y, bool model)
        external
        returns (uint256 add, bool covered, uint256 hxOut, Board memory b)
    {
        Layout storage s = FRStorage.load();
        ScoreBoard storage sb = s.boards[Pack.loadCore(s.core).kind];
        b = Pack.loadBoard(sb.b);
        (add, covered, hxOut) = ForesightScore.labelV12(s.mk[m], s.params, ForesightScore.ensWord(s), b, w2, y, model);
        Pack.storeBoard(sb.b, b);
    }

    /// @notice Gas of one valid label (`labelV12`: losses, 7 ACI, counters, theta word load and store, Hedge with the
    /// hx load and store); the per-tick loads (params, ens, board header) are outside the measurement.
    function labelGas(uint256 m, uint256 w2, uint256 y, bool model) external returns (uint256 gasUsed) {
        Layout storage s = FRStorage.load();
        Params memory p = s.params;
        uint256 ens = ForesightScore.ensWord(s);
        Board memory b;
        Market storage mk = s.mk[m];
        uint256 g = gasleft();
        ForesightScore.labelV12(mk, p, ens, b, w2, y, model);
        gasUsed = g - gasleft();
    }

    /// @notice One e-process step on board `kind`, lane j.
    function eprocess(uint8 kind, uint256 j, int256 num, uint256 den) external returns (int256) {
        Layout storage s = FRStorage.load();
        return ForesightScore.eprocessV12(s.boards[kind], j, num, den, Pack.loadCore(s.core).H);
    }

    function eprocessGas(uint8 kind, uint256 j, int256 num, uint256 den) external returns (uint256 gasUsed) {
        Layout storage s = FRStorage.load();
        ScoreBoard storage sb = s.boards[kind];
        uint256 H = Pack.loadCore(s.core).H;
        uint256 g = gasleft();
        ForesightScore.eprocessV12(sb, j, num, den, H);
        gasUsed = g - gasleft();
    }

    /// @notice The tier rule on a crafted board header (its bits as `closeBlockV12` would set them); the window word
    /// of board 0 feeds TierChanged's ratio and coverage.
    function evaluate(Board memory b, uint256 T) external returns (uint256 out, Board memory after_) {
        Layout storage s = FRStorage.load();
        out = ForesightScore.evaluateV12(s, s.boards[0], b, Pack.loadCore(s.core).H, T);
        after_ = b;
    }

    function evaluateGas(Board memory b, uint256 T) external returns (uint256 gasUsed, uint256 out) {
        Layout storage s = FRStorage.load();
        ScoreBoard storage sb = s.boards[0];
        uint256 H = Pack.loadCore(s.core).H;
        uint256 g = gasleft();
        out = ForesightScore.evaluateV12(s, sb, b, H, T);
        gasUsed = g - gasleft();
    }

    function mixGas(uint256 w, uint256 w2, int256 thetaEnsQ24) external view returns (uint256 gasUsed, uint256 q) {
        uint256 g = gasleft();
        q = ForesightScore.mixQ15(w, w2, thetaEnsQ24);
        gasUsed = g - gasleft();
    }

    /// @notice `closeBlockV12` on board 0 with the header `b`: returns the header after it.
    function closeBlock(Board memory b, uint256 blk) external returns (Board memory) {
        Layout storage s = FRStorage.load();
        ForesightScore.closeBlockV12(s, s.boards[0], b, blk);
        return b;
    }

    function resetLanes(uint8 kind) external {
        ForesightScore.resetLanes(FRStorage.load().boards[kind]);
    }

    /// @notice An implementation check of the e-process against Ville's bound (EProcess.t.sol; not validity evidence):
    /// lanes reset, then `ticks` scored ticks on lane T mod H. Each tick draws three markets (q_CP1 in [0.40, 1.00],
    /// q_pub = q_CP1 + U[-5 pp, +5 pp], y around them), computes the bet's num and den exactly as `scoreV12` does, and
    /// replaces num's sign by a fair coin. Returns whether min_j ln E_j ever reached `eOpenQ24` and the largest
    /// eMinQ10 seen.
    function villeRun(uint256 seed, uint256 ticks) external returns (bool crossed, int256 maxEMinQ10) {
        Layout storage s = FRStorage.load();
        ScoreBoard storage sb = s.boards[0];
        ForesightScore.resetLanes(sb);
        uint256 H = Pack.loadCore(s.core).H;
        int256 eOpenQ10 = (int256(s.tp.eOpenQ24) + (1 << 14) - 1) >> 14; // ceil: E >= 10 on the Q10 shadow
        maxEMinQ10 = type(int256).min;
        for (uint256 T; T < ticks; ++T) {
            uint256 r = uint256(keccak256(abi.encode(seed, T)));
            int256 num;
            uint256 den;
            for (uint256 k; k < 3; ++k) {
                uint256 qc = 13_107 + (r % 19_662); // [0.40, 1.00) in Q15
                r >>= 16;
                uint256 qp = qc + (r % 3277);
                qp = qp > 1638 ? qp - 1638 : 0; // q_CP1 + U[-5, +5) pp
                if (qp > FR.Q15) qp = FR.Q15;
                r >>= 16;
                uint256 y = r % 36_045; // [0, 1.1) in Q15, clamped as hop B does
                if (y > FR.Q15) y = FR.Q15;
                r >>= 16;
                num += int256(ForesightScore.loss10(y, qc)) - int256(ForesightScore.loss10(y, qp));
                den += 9 * (qp > qc ? qp - qc : qc - qp);
            }
            if (den == 0) continue;
            int256 mag = num < 0 ? -num : num;
            int256 e = ForesightScore.eprocessV12(sb, T % H, (r & 1) == 1 ? mag : -mag, den, H);
            if (e > maxEMinQ10) maxEMinQ10 = e;
            if (e >= eOpenQ10) crossed = true;
        }
    }
}

/// @notice Size probe: the runtime bytes of v1.2's `scoreV12` behind one external entry (Score.t.sol logs it).
contract ProbeScoreV12 {
    function run(uint256 T, uint256[4] memory w2s, uint256[4] memory info) external returns (uint256) {
        return ForesightScore.scoreV12(T, w2s, info);
    }
}
