// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice When can the gate first open on a fresh board at H = 8 with three markets (spec-v1.2 5.1; replaces v1.1's
/// R17 pin of tick 412 at H = 12)? A fresh board holds 3 (T - H) labels at tick T (the first commitment is made at tick
/// 1, after the init tick 0, and matures at tick 1 + H). Every condition other than the one under test is made
/// permissive (coverage bands [0, 1], no loss floor, EARNED unreachable), so only label counts bind; no flows are
/// needed. On the KelpDAO tape (tick n = 12:02:22 UTC + 80 n s) tick 179 is 16:01:02 UTC and tick 275 is 18:09:02 UTC,
/// both before Aave's 99% at tick 347. Run in both tick modes: the tier changes in the one-hop tick, or in hop B of
/// the same tick in split mode. These are the spec's integer counts, not a timing claim about any tape.
contract GateTimingTest is FRTestBase {
    uint8 internal constant H = 8;

    function _gate(uint16 minLabelsPerH) internal pure returns (I.TierParams memory tp) {
        tp = ForesightDefaults.tiers();
        tp.minLabelsPerH = minLabelsPerH;
        tp.lossMinQ24 = 0;
        tp.covOpenLoQ24 = 0;
        tp.covCloseLoQ24 = 0;
        tp.covOpenHiQ24 = uint32(1 << 24);
        tp.covCloseHiQ24 = uint32(1 << 24);
        tp.eOpenQ24 = type(int64).max;
        tp.eCloseQ24 = type(int64).max;
    }

    /// The first tick at which the tier is CALIBRATED, and the board's label count then.
    function _firstOpen(uint16 minLabelsPerH, bool split) internal returns (uint256 openedAt, uint256 labels) {
        _deploy(FR.MODE_MODEL, H, split);
        fr.setTierParams(_gate(minLabelsPerH));
        _tick(); // init, tick 0
        for (uint256 guard; fr.tier().tier == FR.TIER_CLOSED && guard < 400; ++guard) {
            if (split) _tickSplit();
            else _tick();
        }
        openedAt = _core().lastTick;
        labels = fr.scores().nLabels;
    }

    /// G1's evidence floor n >= 100 H = 800 labels: 3 (T - 8) >= 800 first holds at T = 275 (801 labels). spec-v1.2
    /// 5.1's table gives 275 (18:09:02 UTC).
    function test_gate_floor100_firstOpensAtTick275_H8() public {
        assertEq(uint256(ForesightDefaults.tiers().minLabelsPerH) * H, 800, "n / H >= 100 at H = 8");
        (uint256 t1, uint256 n1) = _firstOpen(ForesightDefaults.tiers().minLabelsPerH, false);
        emit log_named_uint("floor 100 H, one hop: first CALIBRATED tick (spec 5.1: 275)", t1);
        assertEq(t1, 275, "one hop");
        assertEq(n1, 801, "3 (275 - 8) labels");
        (uint256 t2, uint256 n2) = _firstOpen(ForesightDefaults.tiers().minLabelsPerH, true);
        emit log_named_uint("floor 100 H, split: first CALIBRATED tick (spec 5.1: 275)", t2);
        assertEq(t2, 275, "split: hop B of tick 275");
        assertEq(n2, 801);
    }

    /// The window alone (8 completed blocks of 64 labels = 512): 3 (T - 8) >= 512 first holds at T = 179 (513 labels;
    /// the 512th label closes the eighth block inside tick 179's scoring). spec-v1.2 5.1: 179 (16:01:02 UTC).
    function test_gate_windowOnly_firstOpensAtTick179_H8() public {
        (uint256 t1, uint256 n1) = _firstOpen(0, false);
        emit log_named_uint("window only, one hop: first CALIBRATED tick (spec 5.1: 179)", t1);
        assertEq(t1, 179, "one hop");
        assertEq(n1, 513, "3 (179 - 8) labels");
        assertEq(fr.scores().blocksDone, 8);
        (uint256 t2,) = _firstOpen(0, true);
        emit log_named_uint("window only, split: first CALIBRATED tick (spec 5.1: 179)", t2);
        assertEq(t2, 179, "split: hop B of tick 179");
    }

    /// The default gate (every G1 condition) never opens before the evidence floor allows: still CLOSED at tick 274
    /// whatever the coverage, with NO_EVIDENCE as the reason.
    function test_gate_defaultTiers_closedThroughTick274_noEvidence() public {
        _deploy(FR.MODE_MODEL, H, false);
        _tick();
        for (uint256 i; i < 274; ++i) {
            _tick();
            assertEq(fr.tier().tier, FR.TIER_CLOSED);
        }
        assertEq(_core().lastTick, 274);
        assertEq(fr.scores().nLabels, 798);
        assertEq(fr.tier().reason, FR.R_NO_EVIDENCE);
    }
}
