// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { FR, FRStorage, Layout, Market, Flow, Core } from "./FRStorage.sol";
import { BrainCall } from "./BrainCall.sol";
import { Q } from "./Q.sol";
import { Pack } from "./Pack.sol";

/// @title Mirror
/// @notice The event path of ForesightReactive (spec 4.1, 5.2): decodes Morpho and Aave logs, keeps the market mirror
/// exact, applies the self-influence guard, fills the per-tick flow accumulators, and steps the reservoir once per
/// exogenous Morpho event. Linked and called by DELEGATECALL: it reads and writes ForesightReactive's storage.
///
/// Decoding (verified against Morpho Blue's EventsLib): `Supply(id, caller, onBehalf, assets, shares)` and
/// `Repay(id, caller, onBehalf, assets, shares)` carry the assets in data word 0; `Withdraw(id, caller, onBehalf,
/// receiver, assets, shares)` and `Borrow(id, caller, onBehalf, receiver, assets, shares)` carry the (non-indexed)
/// caller in word 0 and the assets in word 1; `AccrueInterest(id, prevBorrowRate, interest, feeShares)` carries the
/// interest in word 1; `Liquidate(id, caller, borrower, repaidAssets, repaidShares, seizedAssets, badDebtAssets,
/// badDebtShares)` carries the repaid assets in word 0 and the bad debt in word 3. Supply's onBehalf is topic3,
/// Withdraw's is topic2. Short data never reverts: the log is ignored.
///
/// Mirror rules (spec 5.2): Supply adds to tsa; Withdraw subtracts from tsa; Borrow adds to tba; Repay subtracts from
/// tba; AccrueInterest adds the interest to both; Liquidate subtracts the repaid assets from tba, then the bad debt
/// from both. Every subtraction floors at zero and every addition saturates at 2^104 - 1 (2 * 10^13 ETH).
///
/// Event input e (Q12, brain lanes 0..7): [size, supply flag, borrow flag, cross flag, f1s, f2s, aave du, tick flag]
/// with size = +assets / prior free for Withdraw and Borrow, -assets / prior free for Supply, Repay and Liquidate,
/// clipped to +-4; f1s, f2s = the centred and scaled level features at the post-event utilization; aave du =
/// 32 (u_Aave - u_Aave at this market's previous step), clipped to +-4; tick flag 0.
library Mirror {
    uint256 private constant K_SUPPLY = 0;
    uint256 private constant K_WITHDRAW = 1;
    uint256 private constant K_BORROW = 2;
    uint256 private constant K_REPAY = 3;
    uint256 private constant K_LIQUIDATE = 4;
    uint256 internal constant MAX104 = (uint256(1) << 104) - 1;

    /// @notice Applies one Morpho log of slot `m`.
    /// @param cross An earlier log of the same origin transaction touched another slot.
    /// @param scLevel Centre and inverse scale of f1 and f2: c1 | c2 << 32 | invS1 << 64 | invS2 << 96 (Q24).
    function onMorpho(
        uint256 m,
        uint256 topic0,
        uint256 topic2,
        uint256 topic3,
        bytes calldata data,
        bool cross,
        uint256 scLevel
    ) external {
        Layout storage s = FRStorage.load();
        Market storage mk = s.mk[m];
        uint256 tsa0 = mk.tsa;
        uint256 tba0 = mk.tba;
        uint256 tsa = tsa0;
        uint256 tba = tba0;
        uint256 a;
        uint256 kind;
        bool own;

        if (topic0 == FR.MORPHO_ACCRUE) {
            if (data.length < 64) return;
            uint256 interest = Q.word(data, 1);
            mk.tsa = uint104(_add(tsa, interest));
            mk.tba = uint104(_add(tba, interest));
            return;
        } else if (topic0 == FR.MORPHO_SUPPLY) {
            if (data.length < 32) return;
            a = Q.word(data, 0);
            kind = K_SUPPLY;
            own = address(uint160(topic3)) == mk.ownAdapter;
            tsa = _add(tsa, a);
        } else if (topic0 == FR.MORPHO_WITHDRAW) {
            if (data.length < 64) return;
            a = Q.word(data, 1);
            kind = K_WITHDRAW;
            own = address(uint160(topic2)) == mk.ownAdapter;
            tsa = _sub(tsa, a);
        } else if (topic0 == FR.MORPHO_BORROW) {
            if (data.length < 64) return;
            a = Q.word(data, 1);
            kind = K_BORROW;
            tba = _add(tba, a);
        } else if (topic0 == FR.MORPHO_REPAY) {
            if (data.length < 32) return;
            a = Q.word(data, 0);
            kind = K_REPAY;
            tba = _sub(tba, a);
        } else if (topic0 == FR.MORPHO_LIQUIDATE) {
            if (data.length < 128) return;
            a = Q.word(data, 0);
            uint256 bad = Q.word(data, 3);
            kind = K_LIQUIDATE;
            tba = _sub(_sub(tba, a), bad);
            tsa = _sub(tsa, bad);
        } else {
            return;
        }
        if (a > MAX104) a = MAX104;
        mk.tsa = uint104(tsa);
        mk.tba = uint104(tba);

        Core memory c = Pack.loadCore(s.core);
        if (!c.inited) return; // before the first tick only the mirror moves
        int256 u0 = int256(Q.uQ24(tsa0, tba0));
        int256 u1 = int256(Q.uQ24(tsa, tba));
        if (own) {
            // Self-influence guard: our own adapter's flows move the mirror and the own-flow tally (removed from
            // du_ex at the close), and nothing else: no step, no flow features, no peak.
            mk.ownDu = int16(Q.sat16(mk.ownDu + Q.rshift(u1 - u0, 9)));
            return;
        }

        Flow memory fl = Pack.loadFlow(mk.fl);
        uint256 hm = Q.toQ15(uint256(u1));
        if (hm > fl.hmax) fl.hmax = uint16(hm);
        bool drain = kind == K_WITHDRAW || kind == K_BORROW;
        uint256 free0 = tsa0 > tba0 ? tsa0 - tba0 : 0;
        if (free0 == 0) free0 = 1;
        unchecked {
            if (tsa0 > 0) {
                int256 frac = Q.div(int256(a << 20), int256(tsa0)); // Q20
                if (kind == K_SUPPLY) fl.ns = Q.sat24(int256(fl.ns) + frac);
                else if (kind == K_WITHDRAW) fl.ns = Q.sat24(int256(fl.ns) - frac);
                else if (kind == K_BORROW) fl.nb = Q.sat24(int256(fl.nb) + frac);
                else fl.nb = Q.sat24(int256(fl.nb) - frac);
            }
            if (u1 > u0) {
                uint256 pj = uint256(fl.pj) + uint256(Q.rshift(u1 - u0, 8)); // Q16
                fl.pj = uint16(pj > 0xffff ? 0xffff : pj);
            }
        }
        int256 r12 = Q.min(Q.div(int256(a << 12), int256(free0)), 4 << 12);
        bool inRing = fl.f8 & FR.X_IN_RING != 0;
        uint16 f8 = fl.f8 & ~FR.X_IN_RING;
        if (drain && r12 > int256(uint256(f8))) f8 = uint16(uint256(r12));
        fl.f8 = f8 | (inRing ? FR.X_IN_RING : 0);

        if (c.mode == FR.MODE_MODEL) {
            uint256 ua15 = Q.toQ15(s.aaveState.uaCur);
            uint256 e = uint256(drain ? r12 : -r12) & 0xffff;
            if (kind <= K_WITHDRAW) e |= uint256(4096) << 16;
            else e |= uint256(4096) << 32;
            if (cross) e |= uint256(4096) << 48;
            (int256 f1s, int256 f2s) = levelScaled(uint256(u1), scLevel);
            e |= (uint256(f1s) & 0xffff) << 64;
            e |= (uint256(f2s) & 0xffff) << 80;
            e |= (uint256(aaveDuQ12(ua15, fl.uaLast)) & 0xffff) << 96;
            fl.uaLast = uint16(ua15);
            uint256[2] memory x;
            if (inRing) {
                uint256[3] storage slot = mk.ring[uint256(c.lastTick) % c.ringLen];
                x = [slot[0], slot[1]];
                fl.f8 = f8; // the state now lives in Market.x again
            } else {
                x = mk.x;
            }
            BrainCall.step(x, e, c.leakShift);
            mk.x = x;
        }
        Pack.storeFlow(mk.fl, fl);
    }

    /// @notice Aave `ReserveDataUpdated` for the configured reserve: u = liquidityRate / (variableBorrowRate (1 - RF)).
    function onAave(bytes calldata data) external {
        if (data.length < 96) return;
        Layout storage s = FRStorage.load();
        s.aaveState.uaCur = uint32(aaveU(Q.word(data, 0), Q.word(data, 2), s.aave.rfBps));
        s.aaveState.sentinel = 1;
    }

    /// @notice liquidityRate / (variableBorrowRate (1 - RF)) in Q24 (half to even, saturating); 0 if vbr = 0.
    function aaveU(uint256 lr, uint256 vbr, uint256 rfBps) internal pure returns (uint256 u) {
        if (vbr == 0 || lr >= (uint256(1) << 160) || vbr >= (uint256(1) << 160)) return 0;
        u = uint256(Q.div(int256((lr << 24) * 10_000), int256(vbr * (10_000 - rfBps))));
        if (u > type(uint32).max) u = type(uint32).max;
    }

    /// @notice Centred, scaled f1 = 4u - 2 and f2 = -1/2 log2(max(1 - u, 2^-16)) at utilization uQ24, as int16 Q12.
    function levelScaled(uint256 uQ24_, uint256 scLevel) internal returns (int256 f1s, int256 f2s) {
        int256 f2Q12 = BrainCall.f2((uQ24_ * 1e18) >> 24);
        f1s = scale(4 * int256(uQ24_) - (int256(1) << 25), scLevel, 0);
        f2s = scale(f2Q12 << 12, scLevel, 1);
    }

    /// @notice clip((f - c) / s, +-8) as int16 Q12: f, c and 1/s in Q24, one rounding (half to even).
    /// @param i Feature index within the packed word: centre lane i (int32) and inverse scale lane i + 2 (uint32).
    function scale(int256 fQ24, uint256 packed, uint256 i) internal pure returns (int256) {
        unchecked {
            int256 c = Q.lane32(packed, i);
            int256 inv = int256((packed >> (32 * (i + 2))) & 0xffffffff);
            return Q.sat16(Q.rshift((fQ24 - c) * inv, 36));
        }
    }

    /// @notice 32 (ua - uaLast) clipped to +-4: Q15 inputs, Q12 output (half to even).
    function aaveDuQ12(uint256 ua15, uint256 uaLast15) internal pure returns (int256) {
        unchecked {
            return Q.clamp(Q.rshift((int256(ua15) - int256(uaLast15)) * 32, 3), -16_384, 16_384);
        }
    }

    function _add(uint256 a, uint256 b) private pure returns (uint256) {
        unchecked {
            uint256 c = a + b;
            return c > MAX104 || c < a ? MAX104 : c;
        }
    }

    function _sub(uint256 a, uint256 b) private pure returns (uint256) {
        return a > b ? a - b : 0;
    }
}
