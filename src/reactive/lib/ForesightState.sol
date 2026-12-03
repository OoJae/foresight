// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { IForesightReactive as I } from "../IForesightReactive.sol";
import { FR, FRStorage, Layout, Market, Core, ScoreBoard } from "./FRStorage.sol";
import { ForesightAdmin } from "./ForesightAdmin.sol";
import { ForesightScore } from "./ForesightScore.sol";
import { Q } from "./Q.sol";
import { Pack } from "./Pack.sol";

/// @title ForesightState
/// @notice Owner operations on the model state of ForesightReactive (initState, setEnsParams, resyncMirror,
/// freezeTwin, setKind), linked and called by DELEGATECALL; split from ForesightAdmin so that every artifact stays under
/// 24,576 bytes. The v1.2 owner functions live here (spec-v1.2 7.9).
library ForesightState {
    /// @notice Switches the scoreboard in use. With `reset` the board of `kind` is erased (a new evaluation starts at
    /// E = 1, no labels): a `setKind(k, true)` after `initState` erases the installed b-cov snapshot (spec-v1.2 5.2).
    function setKind(uint8 kind, bool reset) external {
        if (kind >= FR.N_KINDS) revert I.InvalidParams();
        Layout storage s = FRStorage.load();
        if (reset) ForesightScore.resetBoard(s.boards[kind]);
        Core memory c = s.core;
        c.kind = kind;
        c.tier = c.mode == FR.MODE_TRIGGER ? FR.TIER_CLOSED : s.boards[kind].b.tier; // TRIGGER: always CLOSED
        s.core = c;
        emit I.KindSet(kind);
    }

    /// @notice Ensemble parameters (spec-v1.2 7.5). Locked by `lockConfig`.
    function setEnsParams(I.EnsParams calldata e) external {
        Layout storage s = FRStorage.load();
        if (s.configLocked) revert I.ConfigIsLocked();
        applyEns(s, e);
    }

    /// @dev Validates and stores EnsParams (spec-v1.2 7.5, D3): every gamma <= 2^24, alpha == 0 and beta < 256 * 2^24;
    /// emits EnsParamsSet. Shared by `setEnsParams` and the constructor (`ForesightAdmin.initialize`).
    function applyEns(Layout storage s, I.EnsParams memory e) internal {
        if (
            e.gammaCp2Q24 > FR.Q24 || e.gammaCp3Q24 > FR.Q24 || e.gammaEnsQ24 > FR.Q24 || e.alphaQ24 != 0
                || e.betaQ24 >= 256 * FR.Q24
        ) revert I.InvalidParams();
        s.ens = e;
        emit I.EnsParamsSet(e);
    }

    /// @notice Installs an InitState (spec-v1.2 5.2, 7.7; owner, before `lockConfig`):
    /// 1. checks keccak256(abi.encode(st)) == expectedHash, every theta in [-0.2, 0.3], and, per active market, that
    ///    the Hedge log-weights have max v = 0 with bits 160..255 of `st.hedge` zero;
    /// 2. resets the slots (the next tick re-initialises them), then writes W, F, V, the Aave u and, per active market,
    ///    the mirrors, the seven offsets (the coverage counters of the theta word are kept) and the Hedge book with its
    ///    m cache rebuilt on chain;
    /// 3. sets wHash and stateHash, and F_FREEZE_BIAS if asked;
    /// 4. b-cov: with `hasBoard` installs header, window and blocks into the board of the current kind; then,
    ///    unconditionally, normalises that board's header (`Pack.normaliseBoardWord`: the remaining hold, at most
    ///    `holdTicks`, re-anchored by the init tick; no gap marker; tier at most CALIBRATED) and sets every e-process
    ///    lane and the shadow word to E = 1 with eMinQ10 = 0 (`ForesightScore.resetLanes`); the core's tier copy
    ///    follows the board (TRIGGER's stays CLOSED: it has no gate, spec-v1.2 4.1);
    /// 5. emits StateInitialized(stateHash, modelHash, weightsHash) with modelHash = keccak256(abi.encode(st.w, st.f,
    ///    st.v, st.theta, st.hedge, st.freezeBias)) (D30).
    function initState(bytes32 expectedHash, I.InitState calldata st) external {
        Layout storage s = FRStorage.load();
        if (s.configLocked) revert I.ConfigIsLocked();
        bytes32 h = keccak256(abi.encode(st));
        if (h != expectedHash) revert I.HashMismatch(expectedHash, h);
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            for (uint256 k; k < FR.N_THETA; ++k) {
                int256 t = st.theta[m][k];
                if (t < FR.THETA_LO_Q24 || t > FR.THETA_HI_Q24) revert I.InvalidParams();
            }
        }
        ForesightAdmin.resetSlots();
        s.W = st.w;
        s.F = st.f;
        s.V = st.v;
        Core memory c = s.core;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            uint256 hv = st.hedge[m];
            if (hv > ForesightScore.HX_V_MASK || _maxV(hv) != 0) revert I.InvalidParams();
            Market storage mk = s.mk[m];
            mk.tsa = uint104(st.tsa[m] > type(uint104).max ? type(uint104).max : st.tsa[m]);
            mk.tba = uint104(st.tba[m] > type(uint104).max ? type(uint104).max : st.tba[m]);
            uint256 tw = Pack.thetaWord(mk.th) >> (24 * FR.N_THETA) << (24 * FR.N_THETA);
            for (uint256 k; k < FR.N_THETA; ++k) {
                tw |= (uint256(uint24(int24(st.theta[m][k]))) << (24 * k));
            }
            Pack.setThetaWord(mk.th, tw);
            mk.hx = ForesightScore.hedgeRebuildCache(hv);
        }
        s.aaveState.uaCur = st.aaveUQ24;

        // b-cov (spec-v1.2 5.2): the board of the current kind. resetSlots above already turned every hold into its
        // remainder and cleared the gap markers; a snapshot header carries its remainder as exported.
        ScoreBoard storage sb = s.boards[c.kind];
        uint256 hw = Pack.boardWord(sb.b);
        if (st.hasBoard) {
            hw = st.board.header;
            sb.window = st.board.window;
            for (uint256 i; i < FR.BLOCK_RING; ++i) {
                sb.blocks[i] = st.board.blocks[i];
            }
        }
        hw = Pack.normaliseBoardWord(hw, (hw >> 160) & type(uint40).max, s.tp.holdTicks);
        Pack.setBoardWord(sb.b, hw);
        ForesightScore.resetLanes(sb);
        c.tier = c.mode == FR.MODE_TRIGGER ? FR.TIER_CLOSED : uint8(hw >> 112); // TRIGGER's tier stays CLOSED
        if (st.freezeBias) c.flags |= FR.F_FREEZE_BIAS;
        s.core = c;

        bytes32 wh = keccak256(abi.encode(st.w));
        s.wHash = wh;
        s.stateHash = h;
        emit I.StateInitialized(h, keccak256(abi.encode(st.w, st.f, st.v, st.theta, st.hedge, st.freezeBias)), wh);
    }

    /// @dev max_i v_i over the five int32 log-weights of a Hedge book (bits 0..159).
    function _maxV(uint256 hv) private pure returns (int256 mx) {
        mx = type(int256).min;
        for (uint256 i; i < FR.N_EXPERTS; ++i) {
            int256 v = Q.lane32(hv, i);
            if (v > mx) mx = v;
        }
    }

    function resyncMirror(uint8 i, uint128 tsa, uint128 tba) external {
        Layout storage s = FRStorage.load();
        if (i >= FR.MAX_SLOTS || (s.core.activeMask >> i) & 1 == 0) revert I.InvalidParams();
        Market storage mk = s.mk[i];
        emit I.MirrorDrift(s.core.lastTick, mk.marketId, mk.tsa, mk.tba, tsa, tba);
        mk.tsa = uint104(tsa > type(uint104).max ? type(uint104).max : tsa);
        mk.tba = uint104(tba > type(uint104).max ? type(uint104).max : tba);
    }

    /// @notice End of warm-up: FROZEN := the end-of-warm-up model, theta included (research/experiments.py: "FROZEN =
    /// the end-of-warm-up model, theta included"; PREREG). Per active market theta_FRZ := theta_ESN (spec-v1.2 3.6,
    /// R10), since during warm-up theta_FRZ was calibrating the persistence init, not W. Every commitment that has not
    /// matured is dropped (RESET, not an integrity drop): a FROZEN commitment made before the freeze would otherwise be
    /// scored with the new F, trained on outcomes inside that label's own window. Both head biases are frozen from now
    /// on.
    function freezeTwin() external {
        Layout storage s = FRStorage.load();
        ForesightAdmin.dropPending();
        uint256[6] memory W = s.W;
        s.F = W;
        uint256 mask = s.core.activeMask;
        uint256 frz = uint256(0xffffff) << (24 * FR.TH_FRZ);
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((mask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            uint256 tw = Pack.thetaWord(mk.th);
            uint256 esn = (tw >> (24 * FR.TH_ESN)) & 0xffffff;
            Pack.setThetaWord(mk.th, (tw & ~frz) | (esn << (24 * FR.TH_FRZ)));
        }
        s.core.flags |= FR.F_FREEZE_BIAS;
        bytes32 h = keccak256(abi.encode(W));
        s.wHash = h;
        emit I.TwinFrozen(h);
    }
}
