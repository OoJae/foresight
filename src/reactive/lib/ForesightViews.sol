// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { ForesightBrain } from "../../brain/ForesightBrain.sol";
import { IForesightReactive as I } from "../IForesightReactive.sol";
import { FR, FRStorage, Layout, Market, Theta, Core, Board, ScoreBoard } from "./FRStorage.sol";
import { ForesightScore } from "./ForesightScore.sol";
import { Q } from "./Q.sol";
import { Pack } from "./Pack.sol";

/// @title ForesightViews
/// @notice Read models of ForesightReactive (scoreboard, slots, a forecast now), linked and called by DELEGATECALL
/// from the contract's view functions.
library ForesightViews {
    function scoreView() external view returns (I.ScoreView memory v) {
        Layout storage s = FRStorage.load();
        Core memory c = s.core;
        ScoreBoard storage sb = s.boards[c.kind];
        Board memory b = sb.b;
        v.kind = c.kind;
        v.nLabels = b.nLabels;
        v.nDropped = b.nDropped;
        v.blocksDone = b.blocksDone;
        v.clampHits = b.clampHits;
        uint256 win = sb.window;
        uint256 m56 = (uint256(1) << 56) - 1;
        v.lossModelWad = (win & m56) * FR.WAD_PER_Q15 / 10;
        v.lossCpWad = ((win >> 56) & m56) * FR.WAD_PER_Q15 / 10;
        v.lossLinWad = ((win >> 112) & m56) * FR.WAD_PER_Q15 / 10;
        v.lossFrzWad = ((win >> 168) & m56) * FR.WAD_PER_Q15 / 10;
        v.windowCovered = uint16(win >> 224);
        v.windowLabels = uint16((win >> 240) & 0x7fff);
        int64 mn = type(int64).max;
        for (uint256 j; j < 16; ++j) {
            uint256 lane = (sb.lanes[j >> 1] >> ((j & 1) * 128)) & type(uint128).max;
            int256 logE;
            assembly ("memory-safe") {
                logE := signextend(5, lane)
            }
            v.logEQ24[j] = int64(logE);
            if (j < c.H && int64(logE) < mn) mn = int64(logE);
        }
        v.minLogEQ24 = mn;
    }

    function tierView() external view returns (I.TierView memory v) {
        Layout storage s = FRStorage.load();
        ScoreBoard storage sb = s.boards[s.core.kind];
        Board memory b = sb.b;
        (uint256 ratio, uint256 cov,,) = ForesightScore.windowStats(sb.window);
        v.tier = b.tier;
        v.reason = b.reason;
        v.skill = b.bits & FR.B_SKILL != 0;
        v.strikes = b.strikes;
        v.holdUntil = b.holdUntil;
        v.eMinQ24 = int64(b.eMinQ10) << 14;
        v.ratioQ24 = uint64(ratio);
        v.coverageQ24 = uint64(cov);
    }

    function slotView(uint8 i) external view returns (I.SlotView memory v) {
        Layout storage s = FRStorage.load();
        Market storage mk = s.mk[i];
        v.config = I.SlotConfig(mk.cfg.chainId, mk.cfg.emitter, mk.marketId, mk.publishId, mk.ownAdapter, mk.cfg.accrue);
        v.active = (s.core.activeMask >> i) & 1 != 0;
        v.tsa = mk.tsa;
        v.tba = mk.tba;
        v.uQ24 = Q.uQ24(mk.tsa, mk.tba);
        v.x = currentX(s, mk);
        v.flow = Pack.flowWord(mk.fl);
        v.ownDu = mk.ownDu;
        v.uHist = mk.uHist;
        Theta memory th = mk.th;
        v.thetaQ24 = [th.tM, th.tC, th.tL, th.tF];
        v.n = th.n;
        v.covered = th.cov;
        v.nHighU = th.nHi;
        v.coveredHighU = th.covHi;
        v.nBigFlow = th.nFlow;
        v.coveredBigFlow = th.covFlow;
    }

    function predictNow(uint8 i) external view returns (uint64 qM, uint64 qC, uint64 qL, uint64 qF) {
        Layout storage s = FRStorage.load();
        Core memory c = s.core;
        if (i >= FR.MAX_SLOTS || (c.activeMask >> i) & 1 == 0) return (0, 0, 0, 0);
        Market storage mk = s.mk[i];
        Theta memory th = mk.th;
        int256 u = int256(Q.uQ24(mk.tsa, mk.tba));
        qC = _wad(u + th.tC);
        if (c.mode == FR.MODE_BASELINE) {
            int256 qh = u + th.tC;
            if (s.aaveState.uaCur >= s.params.handA) qh = Q.max(qh, u + int256(uint256(s.params.handB)));
            return (_wad(qh), qC, 0, 0);
        }
        uint256 f = c.ringLen == 0 ? 0 : mk.ring[c.lastTick % c.ringLen][2];
        uint256[2] memory x = currentX(s, mk);
        qM = _wad(ForesightBrain.predict(s.W, x, f) + th.tM);
        qL = _wad(ForesightBrain.predictLin(s.V, f) + th.tL);
        qF = _wad(ForesightBrain.predict(s.F, x, f) + th.tF);
    }

    /// @notice The current reservoir state of a market: Market.x, or the ring slot of the last tick (FR.X_IN_RING).
    function currentX(Layout storage s, Market storage mk) internal view returns (uint256[2] memory x) {
        if (mk.fl.f8 & FR.X_IN_RING != 0 && s.core.ringLen != 0) {
            uint256[3] storage slot = mk.ring[uint256(s.core.lastTick) % s.core.ringLen];
            return [slot[0], slot[1]];
        }
        return mk.x;
    }

    function _wad(int256 qQ24) private pure returns (uint64) {
        return uint64(Q.q15Clamped(qQ24) * FR.WAD_PER_Q15);
    }

}
