// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IForesightReactive as I } from "../../../src/reactive/IForesightReactive.sol";
import { FR, FRStorage, Layout, Core, Board, ScoreBoard } from "../../../src/reactive/lib/FRStorage.sol";
import { ForesightScore } from "../../../src/reactive/lib/ForesightScore.sol";
import { ForesightDefaults } from "../../../src/reactive/ForesightDefaults.sol";
import { Pack } from "../../../src/reactive/lib/Pack.sol";
import { Q } from "../../../src/reactive/lib/Q.sol";

/// @notice Exposes ForesightScore's internal functions on a private copy of the namespaced layout.
contract ScoreHarness {
    constructor() {
        Layout storage s = FRStorage.load();
        s.tp = ForesightDefaults.tiers();
        Core memory c;
        c.H = 12;
        c.ringLen = 12;
        Pack.storeCore(s.core, c);
        ForesightScore.resetBoard(s.boards[0]);
    }

    function setTiers(I.TierParams calldata tp) external {
        FRStorage.load().tp = tp;
    }

    function setH(uint8 H) external {
        Layout storage s = FRStorage.load();
        Core memory c = Pack.loadCore(s.core);
        c.H = H;
        Pack.storeCore(s.core, c);
    }

    /// @notice One e-process step on lane j with sum of (10 rho_CP - 10 rho_model) over n labels (Q15 units).
    function eprocess(uint256 j, int256 dSum, uint256 nD) external returns (int256 eMinQ10) {
        Layout storage s = FRStorage.load();
        return ForesightScore.eprocess(s.boards[0], j, dSum, nD, Pack.loadCore(s.core).H);
    }

    function lane(uint256 j) external view returns (int256 logE, uint256 lam, uint256 A) {
        uint256 lw = FRStorage.load().boards[0].lanes[j >> 1];
        uint256 l = (lw >> ((j & 1) * 128)) & type(uint128).max;
        assembly {
            logE := signextend(5, l)
        }
        lam = (l >> 48) & 0xffffff;
        A = (l >> 72) & ((uint256(1) << 56) - 1);
    }

    /// @notice Tier evaluation on a crafted board: window stats are folded into bits as `_closeBlock` would.
    function evaluate(Board memory b, uint256 window, uint256 T) external returns (uint256 out, Board memory after_) {
        Layout storage s = FRStorage.load();
        ScoreBoard storage sb = s.boards[0];
        sb.window = window;
        I.TierParams memory tp = s.tp;
        (uint256 ratio, uint256 cov, uint256 n, uint256 lRef) = ForesightScore.windowStats(window);
        uint8 bits = b.bits & FR.B_SKILL;
        if (lRef * 512 >= uint256(tp.lossMinQ24) * 10 * n) bits |= FR.B_LOSS_OK;
        if (ratio <= tp.ratioOpenQ24) bits |= FR.B_RATIO_OPEN;
        if (ratio <= tp.ratioCloseQ24) bits |= FR.B_RATIO_STAY;
        if (cov >= tp.covOpenLoQ24 && cov <= tp.covOpenHiQ24) bits |= FR.B_COV_OPEN;
        if (cov >= tp.covCloseLoQ24 && cov <= tp.covCloseHiQ24) bits |= FR.B_COV_STAY;
        b.bits = bits;
        out = ForesightScore.evaluate(s, sb, b, Pack.loadCore(s.core), T);
        after_ = b;
    }

    function aci(int256 theta, uint32 gamma, bool miss) external pure returns (int256 t, uint256 hits) {
        return ForesightScore.aci(theta, gamma, miss, 0);
    }

    function loss10(uint256 y, uint256 q) external pure returns (uint256) {
        return ForesightScore.loss10(y, q);
    }

    function ln1p(int256 xQ48) external pure returns (int256) {
        return Q.ln1pQ24(xQ48);
    }

    function rshift(int256 v, uint256 sh) external pure returns (int256) {
        return Q.rshift(v, sh);
    }

    function div(int256 n, int256 d) external pure returns (int256) {
        return Q.div(n, d);
    }

    function uQ24(uint256 tsa, uint256 tba) external pure returns (uint256) {
        return Q.uQ24(tsa, tba);
    }
}
