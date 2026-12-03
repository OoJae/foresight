// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { FR, Core, Flow, Theta, Board, Pub } from "./FRStorage.sol";

/// @title Pack
/// @notice One-SLOAD / one-SSTORE access to the hot one-word structs of ForesightReactive's storage.
/// @dev Solidity copies a packed struct between memory and storage member by member (a read-modify-write of the same
/// slot per member), which costs about 100-200 gas per member on top of the slot access. These helpers move the whole
/// word at once, with the field offsets of Solidity's own packing (members in declaration order from the low-order
/// bits). test/reactive/Pack.t.sol checks every helper against Solidity's own layout, field by field.
library Pack {
    /* ---------------------------------------------------- Core ---------------------------------------------------- */

    function loadCore(Core storage p) internal view returns (Core memory c) {
        uint256 w;
        assembly ("memory-safe") {
            w := sload(p.slot)
        }
        c.mode = uint8(w);
        c.kind = uint8(w >> 8);
        c.clock = uint8(w >> 16);
        c.flags = uint8(w >> 24);
        c.activeMask = uint8(w >> 32);
        c.inited = uint8(w >> 40) != 0;
        c.H = uint8(w >> 48);
        c.ringLen = uint8(w >> 56);
        c.leakShift = uint8(w >> 64);
        c.tier = uint8(w >> 72);
        c.lastTick = uint32(w >> 80);
        c.pendingB = uint32(w >> 112);
        c.lastTickTs = uint32(w >> 144);
        c.topicTag = uint32(w >> 176);
        c.tickSecs = uint16(w >> 208);
        c.driftTolQ24 = uint16(w >> 224);
        c.maxTickGapSecs = uint16(w >> 240);
    }

    /// @notice The current kind's tier and the mode only, from one SLOAD of the core word (the ack's poke rule).
    function tierAndMode(Core storage p) internal view returns (uint8 tier, uint8 mode) {
        uint256 w;
        assembly ("memory-safe") {
            w := sload(p.slot)
        }
        tier = uint8(w >> 72);
        mode = uint8(w);
    }

    function storeCore(Core storage p, Core memory c) internal {
        uint256 w = uint256(c.mode) | (uint256(c.kind) << 8) | (uint256(c.clock) << 16) | (uint256(c.flags) << 24)
            | (uint256(c.activeMask) << 32) | (c.inited ? uint256(1) << 40 : 0) | (uint256(c.H) << 48)
            | (uint256(c.ringLen) << 56) | (uint256(c.leakShift) << 64) | (uint256(c.tier) << 72)
            | (uint256(c.lastTick) << 80) | (uint256(c.pendingB) << 112) | (uint256(c.lastTickTs) << 144)
            | (uint256(c.topicTag) << 176) | (uint256(c.tickSecs) << 208) | (uint256(c.driftTolQ24) << 224)
            | (uint256(c.maxTickGapSecs) << 240);
        assembly ("memory-safe") {
            sstore(p.slot, w)
        }
    }

    /* ---------------------------------------------------- Flow ---------------------------------------------------- */

    function loadFlow(Flow storage p) internal view returns (Flow memory f) {
        uint256 w;
        assembly ("memory-safe") {
            w := sload(p.slot)
        }
        f.m3 = int24(uint24(w));
        f.m4 = int24(uint24(w >> 24));
        f.m5 = int24(uint24(w >> 48));
        f.m6 = int24(uint24(w >> 72));
        f.m7 = int24(uint24(w >> 96));
        f.nb = int24(uint24(w >> 120));
        f.ns = int24(uint24(w >> 144));
        f.uPrev = uint24(w >> 168);
        f.pj = uint16(w >> 192);
        f.f8 = uint16(w >> 208);
        f.hmax = uint16(w >> 224);
        f.uaLast = uint16(w >> 240);
    }

    function storeFlow(Flow storage p, Flow memory f) internal {
        uint256 w = uint256(uint24(f.m3)) | (uint256(uint24(f.m4)) << 24) | (uint256(uint24(f.m5)) << 48)
            | (uint256(uint24(f.m6)) << 72) | (uint256(uint24(f.m7)) << 96) | (uint256(uint24(f.nb)) << 120)
            | (uint256(uint24(f.ns)) << 144) | (uint256(f.uPrev) << 168) | (uint256(f.pj) << 192)
            | (uint256(f.f8) << 208) | (uint256(f.hmax) << 224) | (uint256(f.uaLast) << 240);
        assembly ("memory-safe") {
            sstore(p.slot, w)
        }
    }

    /* ---------------------------------------------------- Theta --------------------------------------------------- */

    /// @dev The theta word (spec-v1.2 7.3): seven int24 offsets at 24k, n and cov (uint24) at 168 and 192, nHi and
    /// covHi (uint16) at 216 and 232. Bits 248..255 are not a field (left as they are by the scorer).
    function loadTheta(Theta storage p) internal view returns (Theta memory t) {
        uint256 w;
        assembly ("memory-safe") {
            w := sload(p.slot)
        }
        t.tEsn = int24(uint24(w));
        t.tCp1 = int24(uint24(w >> 24));
        t.tLin = int24(uint24(w >> 48));
        t.tFrz = int24(uint24(w >> 72));
        t.tCp2 = int24(uint24(w >> 96));
        t.tCp3 = int24(uint24(w >> 120));
        t.tEns = int24(uint24(w >> 144));
        t.n = uint24(w >> 168);
        t.cov = uint24(w >> 192);
        t.nHi = uint16(w >> 216);
        t.covHi = uint16(w >> 232);
    }

    function storeTheta(Theta storage p, Theta memory t) internal {
        uint256 w = uint256(uint24(t.tEsn)) | (uint256(uint24(t.tCp1)) << 24) | (uint256(uint24(t.tLin)) << 48)
            | (uint256(uint24(t.tFrz)) << 72) | (uint256(uint24(t.tCp2)) << 96) | (uint256(uint24(t.tCp3)) << 120)
            | (uint256(uint24(t.tEns)) << 144) | (uint256(t.n) << 168) | (uint256(t.cov) << 192)
            | (uint256(t.nHi) << 216) | (uint256(t.covHi) << 232);
        assembly ("memory-safe") {
            sstore(p.slot, w)
        }
    }

    /* ---------------------------------------------------- Board --------------------------------------------------- */

    function loadBoard(Board storage p) internal view returns (Board memory b) {
        uint256 w;
        assembly ("memory-safe") {
            w := sload(p.slot)
        }
        b.nLabels = uint40(w);
        b.nDropped = uint24(w >> 40);
        b.blocksDone = uint24(w >> 64);
        b.clampHits = uint24(w >> 88);
        b.tier = uint8(w >> 112);
        b.reason = uint8(w >> 120);
        b.bits = uint8(w >> 128);
        b.strikes = uint24(w >> 136);
        b.holdUntil = uint40(w >> 160);
        b.lastGapTick = uint40(w >> 200);
        b.eMinQ10 = int16(uint16(w >> 240));
    }

    function storeBoard(Board storage p, Board memory b) internal {
        uint256 w = uint256(b.nLabels) | (uint256(b.nDropped) << 40) | (uint256(b.blocksDone) << 64)
            | (uint256(b.clampHits) << 88) | (uint256(b.tier) << 112) | (uint256(b.reason) << 120)
            | (uint256(b.bits) << 128) | (uint256(b.strikes) << 136) | (uint256(b.holdUntil) << 160)
            | (uint256(b.lastGapTick) << 200) | (uint256(uint16(b.eMinQ10)) << 240);
        assembly ("memory-safe") {
            sstore(p.slot, w)
        }
    }

    /// @dev The raw Board word (BoardSnapshot.header, spec-v1.2 7.7): nLabels at 0, nDropped 40, blocksDone 64,
    /// clampHits 88, tier 112, reason 120, bits 128, strikes 136, holdUntil 160, lastGapTick 200, eMinQ10 240.
    function boardWord(Board storage p) internal view returns (uint256 w) {
        assembly ("memory-safe") {
            w := sload(p.slot)
        }
    }

    function setBoardWord(Board storage p, uint256 w) internal {
        assembly ("memory-safe") {
            sstore(p.slot, w)
        }
    }

    /// @dev The b-cov normalisation of a Board word (spec-v1.2 5.2), applied by `initState` on install and by
    /// `exportState` on export, so that an exported state installs unchanged: `holdUntil` holds the remaining hold (at
    /// most `holdTicks`; the init tick re-anchors it on its own tick number, R9), no gap marker (`lastGapTick` = 0),
    /// the tier at most CALIBRATED (an EARNED snapshot becomes CALIBRATED with reason OK) and `eMinQ10` = 0 (the
    /// e-process restarts at E = 1). `rest` is the remaining hold before the cap.
    function normaliseBoardWord(uint256 w, uint256 rest, uint256 holdTicks) internal pure returns (uint256) {
        if (rest > holdTicks) rest = holdTicks;
        // Keep nLabels .. strikes (bits 0..159); holdUntil := rest; lastGapTick := 0; eMinQ10 := 0.
        w = (w & ((uint256(1) << 160) - 1)) | (rest << 160);
        if ((w >> 112) & 0xff > FR.TIER_CALIBRATED) {
            // tier := CALIBRATED, reason := OK (tier at bit 112, reason at bit 120)
            w = (w & ~(uint256(0xffff) << 112)) | (uint256(FR.TIER_CALIBRATED) << 112) | (uint256(FR.R_OK) << 120);
        }
        return w;
    }

    /* ----------------------------------------------------- Pub ---------------------------------------------------- */

    function loadPub(Pub storage p) internal view returns (Pub memory u) {
        uint256 w;
        assembly ("memory-safe") {
            w := sload(p.slot)
        }
        u.epoch = uint40(w);
        u.inFlight = uint40(w >> 40);
        u.sentAt = uint40(w >> 80);
        u.timeouts = uint8(w >> 120);
        u.pending = uint8(w >> 128);
        u.lastPubTick = uint32(w >> 136);
        u.lastPubTs = uint40(w >> 168);
        u.lastTtl = uint16(w >> 208);
        u.backoffUntil = uint32(w >> 224);
    }

    function packPub(Pub memory u) internal pure returns (uint256) {
        return uint256(u.epoch) | (uint256(u.inFlight) << 40) | (uint256(u.sentAt) << 80)
            | (uint256(u.timeouts) << 120) | (uint256(u.pending) << 128) | (uint256(u.lastPubTick) << 136)
            | (uint256(u.lastPubTs) << 168) | (uint256(u.lastTtl) << 208) | (uint256(u.backoffUntil) << 224);
    }

    function storePub(Pub storage p, Pub memory u) internal {
        uint256 w = packPub(u);
        assembly ("memory-safe") {
            sstore(p.slot, w)
        }
    }

    function pubWord(Pub storage p) internal view returns (uint256 w) {
        assembly ("memory-safe") {
            w := sload(p.slot)
        }
    }

    /* ------------------------------------------------- raw words -------------------------------------------------- */

    function flowWord(Flow storage p) internal view returns (uint256 w) {
        assembly ("memory-safe") {
            w := sload(p.slot)
        }
    }

    function setFlowWord(Flow storage p, uint256 w) internal {
        assembly ("memory-safe") {
            sstore(p.slot, w)
        }
    }

    function thetaWord(Theta storage p) internal view returns (uint256 w) {
        assembly ("memory-safe") {
            w := sload(p.slot)
        }
    }

    function setThetaWord(Theta storage p, uint256 w) internal {
        assembly ("memory-safe") {
            sstore(p.slot, w)
        }
    }
}
