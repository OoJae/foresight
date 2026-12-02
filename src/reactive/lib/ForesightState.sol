// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { IForesightReactive as I } from "../IForesightReactive.sol";
import { FR, FRStorage, Layout, Market, Theta, Core } from "./FRStorage.sol";
import { ForesightAdmin } from "./ForesightAdmin.sol";
import { ForesightScore } from "./ForesightScore.sol";

/// @title ForesightState
/// @notice Owner operations on the model state of ForesightReactive (initState, resyncMirror, freezeTwin, setKind),
/// linked and called by DELEGATECALL; split from ForesightAdmin so that every artifact stays under 24,576 bytes.
library ForesightState {
    function setKind(uint8 kind, bool reset) external {
        if (kind >= FR.N_KINDS) revert I.InvalidParams();
        Layout storage s = FRStorage.load();
        if (reset) ForesightScore.resetBoard(s.boards[kind]);
        Core memory c = s.core;
        c.kind = kind;
        c.tier = s.boards[kind].b.tier;
        s.core = c;
        emit I.KindSet(kind);
    }

    function initState(bytes32 expectedHash, I.InitState calldata st) external {
        bytes32 h = keccak256(abi.encode(st));
        if (h != expectedHash) revert I.HashMismatch(expectedHash, h);
        Layout storage s = FRStorage.load();
        ForesightAdmin.resetSlots();
        s.W = st.w;
        s.F = st.f;
        s.V = st.v;
        Core memory c = s.core;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            mk.tsa = uint104(st.tsa[m] > type(uint104).max ? type(uint104).max : st.tsa[m]);
            mk.tba = uint104(st.tba[m] > type(uint104).max ? type(uint104).max : st.tba[m]);
            Theta memory th = mk.th;
            th.tM = st.theta[m][0];
            th.tC = st.theta[m][1];
            th.tL = st.theta[m][2];
            th.tF = st.theta[m][3];
            mk.th = th;
        }
        s.aaveState.uaCur = st.aaveUQ24;
        emit I.StateInitialized(h, keccak256(abi.encode(st.w)));
    }

    function resyncMirror(uint8 i, uint128 tsa, uint128 tba) external {
        Layout storage s = FRStorage.load();
        if (i >= FR.MAX_SLOTS || (s.core.activeMask >> i) & 1 == 0) revert I.InvalidParams();
        Market storage mk = s.mk[i];
        emit I.MirrorDrift(s.core.lastTick, mk.marketId, mk.tsa, mk.tba, tsa, tba);
        mk.tsa = uint104(tsa > type(uint104).max ? type(uint104).max : tsa);
        mk.tba = uint104(tba > type(uint104).max ? type(uint104).max : tba);
    }

    function freezeTwin() external {
        Layout storage s = FRStorage.load();
        s.F = s.W;
        s.core.flags |= FR.F_FREEZE_BIAS;
        emit I.TwinFrozen(keccak256(abi.encode(s.W)));
    }

}
