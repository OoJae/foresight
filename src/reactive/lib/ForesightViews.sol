// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { ForesightBrain } from "../../brain/ForesightBrain.sol";
import { IForesightReactive as I } from "../IForesightReactive.sol";
import { FR, FRStorage, Layout, Market, Core, Board, ScoreBoard } from "./FRStorage.sol";
import { ForesightScore } from "./ForesightScore.sol";
import { ForesightTick } from "./ForesightTick.sol";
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
        v.lossPubWad = (win & m56) * FR.WAD_PER_Q15 / 10;
        v.lossRefWad = ((win >> 56) & m56) * FR.WAD_PER_Q15 / 10;
        v.lossEsnWad = ((win >> 112) & m56) * FR.WAD_PER_Q15 / 10;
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
        (uint256 ratio, uint256 cov,,) = ForesightScore.windowStatsV12(sb.window);
        v.tier = b.tier;
        v.reason = b.reason;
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
        uint256 tw = Pack.thetaWord(mk.th);
        for (uint256 k; k < FR.N_THETA; ++k) {
            v.thetaQ24[k] = int32(Q.lane24(tw, 24 * k));
        }
        uint256 hx = mk.hx;
        for (uint256 k; k < FR.N_EXPERTS; ++k) {
            v.hedge[k] = int32(Q.lane32(hx, k));
            v.mix[k] = uint16(hx >> (FR.HX_M_SHIFT + 16 * k));
        }
        v.n = uint32((tw >> FR.TH_N_SHIFT) & 0xffffff);
        v.covered = uint32((tw >> FR.TH_COV_SHIFT) & 0xffffff);
        v.nHighU = uint16(tw >> FR.TH_NHI_SHIFT);
        v.coveredHighU = uint16(tw >> FR.TH_COVHI_SHIFT);
    }

    /// @notice The forecasts a tick would commit now for slot i (spec-v1.2 7.8), WAD: ENS, CP1, CP2, CP3, ESN, LIN and
    /// FRZ, through the same commit math as hop A (`ForesightTick.commitWord` / `commitBaseline`), from the current
    /// state: x and the feature lanes of the last tick, the mirror's u, theta and the Hedge book. Right after hop A
    /// (before hop B) the first six equal that tick's `Committed` lanes. FRZ = F . z + theta_FRZ (the theta lane rounded
    /// to Q15 as at commit), the value hop B writes into lane 240 at maturity. BASELINE and TRIGGER: ENS is the
    /// published lane (CP1 or the hand rule), CP1 its own; the others are 0.
    /// D43, D44: all seven are lane values (Q15 in [0, 65,535] times 1e18 / 2^15; FRZ on the same wide grid since D44),
    /// so any of them may exceed 1e18 (up to 65,535 / 32,768 WAD); the q90 a publish sends for ENS is min(ENS, 1e18),
    /// and hop B scores each lane as min(lane, 1e18).
    function predictNow(uint8 i) external view returns (uint64[7] memory q) {
        Layout storage s = FRStorage.load();
        Core memory c = s.core;
        if (i >= FR.MAX_SLOTS || (c.activeMask >> i) & 1 == 0) return q;
        Market storage mk = s.mk[i];
        uint256 uT = Q.uQ24(mk.tsa, mk.tba);
        uint256 tw = Pack.thetaWord(mk.th);
        uint256 w2;
        if (c.mode != FR.MODE_MODEL) {
            w2 = ForesightTick.commitBaseline(uT, tw, s.aaveState.uaCur, s.params);
        } else {
            uint256 f = c.ringLen == 0 ? 0 : mk.ring[c.lastTick % c.ringLen][2] & FR.FEAT_MASK;
            uint256[2] memory x = currentX(s, mk);
            int256 qE = ForesightBrain.predict(s.W, x, f);
            int256 qL = ForesightBrain.predictLin(s.V, f);
            w2 = ForesightTick.commitWord(f, uT, qE, qL, tw, mk.hx);
            int256 qF = ForesightBrain.predict(s.F, x, f) + (Q.lane16(w2, 15) << 9);
            q[6] = _wad(Q.q15Wide(qF));
        }
        uint256[6] memory lanes = [FR.LANE_PUB, FR.LANE_CP1, FR.LANE_CP2, FR.LANE_CP3, FR.LANE_ESN, FR.LANE_LIN];
        for (uint256 k; k < 6; ++k) {
            q[k] = _wad((w2 >> lanes[k]) & 0xffff);
        }
    }

    /// @notice The instance's state as an InitState (spec-v1.2 7.7, D31), ABI-encoded (ForesightReactive.exportState
    /// returns these bytes as its `InitState`): W, F, V; per active market the mirrors, the seven offsets in FR.TH_*
    /// order and the Hedge log-weights (bits 0..159 of hx; inactive markets 0); the Aave u; F_FREEZE_BIAS; and the
    /// current kind's coverage board (`hasBoard` = true) with its header normalised as `initState` installs it
    /// (`Pack.normaliseBoardWord`: the remaining hold, no gap marker, tier at most CALIBRATED, eMinQ10 = 0). So
    /// `initState(h, exportState())` is a fixed point: right after it `exportState()` is unchanged and its hash is the
    /// installed stateHash. Not carried, by design (spec-v1.2 5.2, 7.7): the e-process lanes and the shadow word, the
    /// theta word's coverage counters, the ring, x, the flows and the publish state.
    function exportState() external view returns (bytes memory) {
        Layout storage s = FRStorage.load();
        Core memory c = s.core;
        I.InitState memory st;
        st.w = s.W;
        st.f = s.F;
        st.v = s.V;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            st.tsa[m] = mk.tsa;
            st.tba[m] = mk.tba;
            uint256 tw = Pack.thetaWord(mk.th);
            for (uint256 k; k < FR.N_THETA; ++k) {
                st.theta[m][k] = int32(Q.lane24(tw, 24 * k));
            }
            st.hedge[m] = mk.hx & ForesightScore.HX_V_MASK;
        }
        st.aaveUQ24 = s.aaveState.uaCur;
        st.freezeBias = c.flags & FR.F_FREEZE_BIAS != 0;
        st.hasBoard = true;
        ScoreBoard storage sb = s.boards[c.kind];
        uint256 hw = Pack.boardWord(sb.b);
        uint256 hold = (hw >> 160) & type(uint40).max;
        // Inited: an absolute tick, turned into its remainder (as a reset does); otherwise already a remainder.
        uint256 rest = !c.inited ? hold : hold > c.lastTick ? hold - c.lastTick : 0;
        st.board.header = Pack.normaliseBoardWord(hw, rest, s.tp.holdTicks);
        st.board.window = sb.window;
        for (uint256 i; i < FR.BLOCK_RING; ++i) {
            st.board.blocks[i] = sb.blocks[i];
        }
        return abi.encode(st);
    }

    /// @notice The current reservoir state of a market: Market.x, or the ring slot of the last tick (FR.X_IN_RING).
    function currentX(Layout storage s, Market storage mk) internal view returns (uint256[2] memory x) {
        if (mk.fl.f8 & FR.X_IN_RING != 0 && s.core.ringLen != 0) {
            uint256[3] storage slot = mk.ring[uint256(s.core.lastTick) % s.core.ringLen];
            return [slot[0], slot[1]];
        }
        return mk.x;
    }

    function _wad(uint256 q15) private pure returns (uint64) {
        return uint64(q15 * FR.WAD_PER_Q15);
    }
}
