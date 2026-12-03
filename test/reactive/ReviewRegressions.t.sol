// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { Pack } from "../../src/reactive/lib/Pack.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Regression tests for the December 2026 review (docs/reviews/2026-12-review.md). Each test is named after
/// the finding it closes: the publish timeout counter (R1), the windDown resend (R4), gap and hold state across tapes
/// (R9), the FROZEN comparator at freezeTwin (R10) and the configuration lock (R20). R17 (the default gate's evidence
/// floor, v1.1's tick-412 pin) moved to GateTiming.t.sol (H = 8: ticks 275 and 179). Adapted to v1.2: the TierParams
/// without the ratio test and the SKILL badge, the seven offsets in FR.TH_* order, the v1.2 InitState, the v1.2
/// ConfigLocked hashes and the setEnsParams lock, and R1, R4 and R10 also in split mode (the publish in hop B, the
/// learning in hop C).
contract ReviewRegressionsTest is FRTestBase {
    bytes32 internal constant CALLBACK_REQUEST = keccak256("CallbackRequest(uint256,address,address,uint8,bytes)");
    bytes32 internal constant REACT_FAILED = keccak256("ReactFailed(uint8,bytes4)");
    bytes32 internal constant DROPPED = keccak256("LabelDropped(uint64,bytes32,uint8)");
    /// @dev Base of the ERC-7201 layout (FRStorage.SLOT).
    uint256 internal constant LAYOUT = 0x0465ca9763db148a7f418c8ad668c6222739663febeb48ecfe7f04d8500cb000;

    struct Call {
        bool found;
        uint64 epoch;
        uint32 ttl;
        uint8 flags;
        uint64[] q90;
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                                  HELPERS                                                     */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// The last setForecast request recorded for `fr`, decoded.
    function _call(Vm.Log[] memory logs) internal view returns (Call memory c) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != SYS || logs[i].topics[0] != CALLBACK_REQUEST) continue;
            if (address(uint160(uint256(logs[i].topics[2]))) != address(fr)) continue;
            (, bytes memory cfgBytes) = abi.decode(logs[i].data, (uint8, bytes));
            ISystemContract.CallbackConfiguration_V_1_0 memory cfg =
                abi.decode(cfgBytes, (ISystemContract.CallbackConfiguration_V_1_0));
            bytes memory payload = cfg.payload;
            bytes memory args = new bytes(payload.length - 4);
            for (uint256 k; k < args.length; ++k) {
                args[k] = payload[k + 4];
            }
            address rvm;
            bytes32[] memory ids_;
            bytes32 tag;
            (rvm, c.epoch, c.ttl, c.flags, ids_, c.q90, tag) =
                abi.decode(args, (address, uint64, uint32, uint8, bytes32[], uint64[], bytes32));
            c.found = true;
        }
    }

    function _count(Vm.Log[] memory logs, address emitter, bytes32 t0) internal pure returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == emitter && logs[i].topics[0] == t0) ++n;
        }
    }

    /// A tick; returns its setForecast request (if any) and whether a routed handler failed.
    function _tickCall() internal returns (Call memory c, bool failed) {
        vm.recordLogs();
        _tick();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        c = _call(logs);
        failed = _count(logs, address(fr), REACT_FAILED) != 0;
    }

    /// The storage slot of `Layout.pub`, found by its packed value (the layout is ERC-7201 namespaced).
    function _pubSlot() internal view returns (bytes32) {
        (Pub memory p,) = fr.pub();
        uint256 w = Pack.packPub(p);
        for (uint256 i; i < 64; ++i) {
            bytes32 slot = bytes32(LAYOUT + i);
            if (uint256(vm.load(address(fr), slot)) == w) return slot;
        }
        revert("pub slot not found");
    }

    /// Tier parameters that open CALIBRATED as soon as the evidence floor `minLabelsPerH` is met (test only).
    function _permissive(uint16 minLabelsPerH) internal pure returns (I.TierParams memory tp) {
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

    /// A split tick (A, B, C); returns hop B's setForecast request (the publish is made there) and whether any hop's
    /// routed handler failed.
    function _splitCall() internal returns (Call memory c, bool failed) {
        vm.recordLogs();
        _tick();
        failed = _count(vm.getRecordedLogs(), address(fr), REACT_FAILED) != 0;
        uint64 t = nextTick - 1;
        (, Vm.Log[] memory logs) = _hopBLogs(t);
        c = _call(logs);
        failed = failed || _count(logs, address(fr), REACT_FAILED) != 0;
        if (_learnDue(t)) {
            vm.recordLogs();
            _hopC(t);
            failed = failed || _count(vm.getRecordedLogs(), address(fr), REACT_FAILED) != 0;
        }
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                        Finding: Pub.timeouts (uint8) overflow bricked every later tick                         */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// 300 unacknowledged publishes (store in debt, proxy outage): the count climbs, the backoff caps at 2^3 ticks, and
    /// every tick still commits. The count is then moved to 250 (vm.store; 255 timeouts take ~2,260 ticks naturally)
    /// and the loop runs well past 255: it saturates at 255, no dispatch reverts, the network keeps training, scoring
    /// and resending every 8 ticks; one ack of the epoch in flight resets it.
    function test_timeoutCounter_saturatesAt255_andTicksKeepCommitting() public {
        _deploy(FR.MODE_MODEL, 4, false);
        _tick(); // init
        uint256 sent;
        for (uint256 i; i < 300; ++i) {
            uint32 before = _core().lastTick;
            (Call memory c, bool failed) = _tickCall();
            assertFalse(failed, "no handler fails");
            assertEq(_core().lastTick, before + 1, "every tick commits");
            if (c.found) ++sent;
        }
        Pub memory p = _pub();
        assertGt(p.timeouts, 30, "the loop timed out again and again");
        assertGt(sent, 30);

        // Fast-forward the consecutive-timeout count close to the uint8 ceiling.
        bytes32 slot = _pubSlot();
        p.timeouts = 250;
        vm.store(address(fr), slot, bytes32(Pack.packPub(p)));
        assertEq(_pub().timeouts, 250);

        bytes32 w0 = fr.weightsHash();
        uint256 resends;
        for (uint256 i; i < 120; ++i) {
            uint32 before = _core().lastTick;
            (Call memory c, bool failed) = _tickCall();
            assertFalse(failed, "no ReactFailed (Panic 0x11) past 255 timeouts");
            assertEq(_core().lastTick, before + 1, "every tick still commits");
            if (c.found) ++resends;
        }
        assertEq(_pub().timeouts, 255, "saturated");
        assertGe(resends, 12, "still resending every 2^3 + 1 ticks");
        assertTrue(fr.weightsHash() != w0, "still training");

        // Recovery: the ack of the epoch in flight resets the count (wait for a resend first).
        uint256 guard;
        while (_pub().inFlight == 0 && guard++ < 20) {
            _tick();
        }
        _ack(uint64(_pub().inFlight), FR.ACK_STORED);
        assertEq(_pub().timeouts, 0, "an ack resets it");
    }

    /// R1 in split mode: the timeouts are counted in hop B (where v1.2 publishes); past 255 no hop fails, hop C keeps
    /// training and hop B keeps resending.
    function test_timeoutCounter_saturatesAt255_split() public {
        _deploy(FR.MODE_MODEL, 4, true);
        _tick(); // init
        for (uint256 i; i < 40; ++i) {
            (, bool failed) = _splitCall();
            assertFalse(failed);
        }
        Pub memory p = _pub();
        assertGt(p.timeouts, 3);
        bytes32 slot = _pubSlot();
        p.timeouts = 250;
        vm.store(address(fr), slot, bytes32(Pack.packPub(p)));
        bytes32 w0 = fr.weightsHash();
        uint256 resends;
        for (uint256 i; i < 120; ++i) {
            uint32 before = _core().lastTick;
            (Call memory c, bool failed) = _splitCall();
            assertFalse(failed, "no hop fails past 255 timeouts");
            assertEq(_core().lastTick, before + 1, "every hop A commits");
            if (c.found) ++resends;
        }
        assertEq(_pub().timeouts, 255, "saturated");
        assertGe(resends, 12, "hop B still resends every 2^3 + 1 ticks");
        assertTrue(fr.weightsHash() != w0, "hop C still trains");
    }

    /// The owner escape hatch: the stalled loop is cleared at once (no backoff, no count) and resends at the next tick
    /// under a new epoch; the epoch counter never goes back.
    function test_resetPublish_clearsTimeoutsAndBackoff_andResendsNextTick() public {
        _deploy(FR.MODE_MODEL, 12, false);
        _tick();
        for (uint256 i; i < 13; ++i) {
            _tick(); // five timeouts in a row: stalled, backing off 2^3 ticks
        }
        Pub memory p = _pub();
        assertEq(p.timeouts, 5);
        assertGt(p.backoffUntil, nextTick, "the next tick would not publish");
        uint64 epoch = uint64(p.epoch);
        vm.expectRevert(I.Unauthorized.selector);
        vm.prank(makeAddr("stranger"));
        fr.resetPublish();

        vm.expectEmit(address(fr));
        emit I.PublishReset(uint64(p.inFlight));
        fr.resetPublish();
        p = _pub();
        assertEq(p.timeouts, 0);
        assertEq(p.inFlight, 0);
        assertEq(p.backoffUntil, 0);
        assertEq(p.epoch, epoch, "epochs are never reused");
        assertTrue(p.pending & FR.P_RESEND != 0, "a resend is queued");
        (Call memory c,) = _tickCall();
        assertTrue(c.found, "resent at the next tick");
        assertEq(c.epoch, epoch + 1);
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                       Finding: a timed-out windDown publish was resent without windDown                       */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// Spec 4.3, "no snap-back": CALIBRATED opens and is acked; an integrity strike downgrades and publishes windDown
    /// with the last q90s; that callback is lost. The resend must again carry FLAG_WIND_DOWN, the gate closed, the
    /// same last q90s and only the rest of their TTL.
    function test_windDownResend_keepsWindDownAndTheLastQ90() public {
        _deploy(FR.MODE_MODEL, 4, false);
        fr.setTierParams(_permissive(0));
        _tick();
        Call memory c;
        uint256 guard;
        while (fr.tier().tier == FR.TIER_CLOSED && guard++ < 300) {
            _randomFlows(guard, 2);
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
            (c,) = _tickCall();
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED);
        uint64[] memory openQ = c.q90;
        _ack(c.epoch, FR.ACK_STORED);

        ++nextTick; // a missing tick: integrity strike, downgrade, windDown
        (c,) = _tickCall();
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertEq(c.flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN, "windDown sent");
        uint64 windEpoch = c.epoch;
        uint32 windTtl = c.ttl;
        assertTrue(_pub().pending & FR.P_WIND_SENT != 0, "the in-flight publish is marked windDown");

        // Lost: the next tick times it out and resends.
        (c,) = _tickCall();
        assertTrue(c.found, "resent");
        assertEq(c.epoch, windEpoch + 1);
        assertEq(c.flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN, "the resend is still a windDown");
        assertEq(c.flags & T.FLAG_GATE_OPEN, 0, "gate closed");
        assertLt(c.ttl, windTtl, "only the rest of the TTL");
        for (uint256 m; m < 3; ++m) {
            assertEq(c.q90[m], openQ[m], "the last q90 stays in force");
        }
        // Its ack clears the in-flight marks; the following status publishes are plain again.
        _ack(c.epoch, FR.ACK_STORED);
        assertEq(_pub().pending & FR.P_INFLIGHT, 0);
    }

    /// R4 in split mode: the downgrade's windDown goes out in hop B; its lost callback is resent by the next hop B,
    /// again as a windDown with the last q90s and only the rest of their TTL.
    function test_windDownResend_split() public {
        _deploy(FR.MODE_MODEL, 4, true);
        fr.setTierParams(_permissive(0));
        _tick();
        Call memory c;
        uint256 guard;
        while (fr.tier().tier == FR.TIER_CLOSED && guard++ < 400) {
            _randomFlows(guard, 2);
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
            (c,) = _splitCall();
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED);
        assertTrue(c.found, "the opening hop B published");
        uint64[] memory openQ = c.q90;
        _ack(c.epoch, FR.ACK_STORED);

        ++nextTick;
        (c,) = _splitCall();
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertEq(c.flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN, "windDown sent in hop B");
        uint64 windEpoch = c.epoch;
        uint32 windTtl = c.ttl;

        (c,) = _splitCall(); // lost: the next hop B times it out and resends
        assertTrue(c.found, "resent");
        assertEq(c.epoch, windEpoch + 1);
        assertEq(c.flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN, "the resend is still a windDown");
        assertEq(c.flags & T.FLAG_GATE_OPEN, 0, "gate closed");
        assertLt(c.ttl, windTtl, "only the rest of the TTL");
        for (uint256 m; m < 3; ++m) {
            assertEq(c.q90[m], openQ[m], "the last q90 stays in force");
        }
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                    Finding: gap and strike state carried over from one tape into the next                    */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// Tape 1 has a gap (ticks lost) late in the tape; after resetSlots, tape 2 restarts at tickNo 0 and is clean.
    /// No tape-2 label may be dropped as GAP, the drop count must not grow, and the old hold must not keep the gate
    /// at INTEGRITY for as many new-tape ticks as its old tick number.
    function test_tapeChange_gapAndHoldDoNotCarryIntoTheNextTape() public {
        _deploy(FR.MODE_MODEL, 4, false);
        _run(100, 1);
        nextTick += 2; // two TapeTicks lost
        _run(150, 2); // the 32-tick hold has long expired
        I.ScoreView memory sv = fr.scores();
        uint256 droppedBefore = sv.nDropped;
        uint256 labelsBefore = sv.nLabels;
        assertGt(droppedBefore, 0, "tape 1's gap dropped labels");
        assertGt(fr.tier().holdUntil, 100, "a hold in tape-1 tick numbers");

        fr.resetSlots();
        assertEq(fr.tier().holdUntil, 0, "the expired hold is gone");
        nextTick = 0; // tape 2
        vm.recordLogs();
        _run(80, 3);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_count(logs, address(fr), DROPPED), 0, "no tape-2 label is dropped");
        sv = fr.scores();
        assertEq(sv.nDropped, droppedBefore, "no new integrity drops");
        assertEq(sv.nLabels, labelsBefore + 3 * (80 - 4), "every tape-2 label is scored");
        assertTrue(fr.tier().reason != FR.R_INTEGRITY, "no integrity hold carried over");
    }

    /// A hold still running at the reset keeps exactly the ticks it had left, counted from the next tape's first tick
    /// (tickNo 0) or, for a reset in the middle of a tape, from the tick the tape continues at.
    function test_tapeChange_runningHoldKeepsOnlyItsRemainder() public {
        _deploy(FR.MODE_MODEL, 4, false);
        _run(60, 1);
        ++nextTick; // strike at the next tick: hold = T + 32
        _run(10, 2);
        uint256 hold = fr.tier().holdUntil;
        uint256 last = _core().lastTick;
        uint256 rest = hold - last;
        assertGt(rest, 0);

        fr.resetSlots();
        assertEq(fr.tier().holdUntil, rest, "converted to the remainder");
        nextTick = 0;
        _tick(); // init of tape 2 at tick 0
        assertEq(fr.tier().holdUntil, rest, "anchored on tick 0");

        // Mid-tape reset: the tape continues at tick 7, so the remainder is anchored there.
        _run(6, 3);
        uint256 rest2 = fr.tier().holdUntil - _core().lastTick;
        fr.resetSlots();
        uint256 resumeAt = nextTick;
        _tick();
        assertEq(fr.tier().holdUntil, resumeAt + rest2, "anchored on the tick the tape continues at");
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                       Finding: freezeTwin left theta_F calibrating the persistence init                       */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// FROZEN = the end-of-warm-up model, theta included (research/experiments.py, PREREG): theta_FRZ := theta_ESN for
    /// every market (spec-v1.2 3.6). Every commitment made before the freeze is dropped (RESET, not an integrity drop),
    /// so no FROZEN label is scored with a head trained on outcomes inside its own window.
    function test_freezeTwin_setsThetaFToThetaM_andDropsPendingCommitments() public {
        _deploy(FR.MODE_MODEL, 12, false);
        _run(120, 7);
        bool differ;
        for (uint8 m; m < 3; ++m) {
            int32[7] memory th = fr.slotState(m).thetaQ24;
            if (th[FR.TH_ESN] != th[FR.TH_FRZ]) differ = true;
        }
        assertTrue(differ, "during warm-up theta_F calibrates the persistence init, not W");
        uint256 dropped = fr.scores().nDropped;
        uint256 labels = fr.scores().nLabels;

        vm.recordLogs();
        fr.freezeTwin();
        assertEq(_count(vm.getRecordedLogs(), address(fr), DROPPED), 3 * 12, "every unmatured commitment");
        for (uint8 m; m < 3; ++m) {
            int32[7] memory th = fr.slotState(m).thetaQ24;
            assertEq(th[FR.TH_FRZ], th[FR.TH_ESN], "theta_FRZ = theta_ESN");
        }
        assertEq(fr.scores().nDropped, dropped, "RESET drops are not integrity drops");

        // The next H ticks score nothing (the dropped commitments); the first post-freeze commitment scores after H.
        _run(12, 8);
        assertEq(fr.scores().nLabels, labels, "no pre-freeze commitment is scored");
        _run(1, 9);
        assertEq(fr.scores().nLabels, labels + 3);
    }

    /// R10 in split mode, with hop C due at the freeze: the commitment hop B already scored is not dropped again (no
    /// double count), hop C still learns on it, and nothing made before the freeze is scored afterwards.
    function test_freezeTwin_split_hopCDue() public {
        _deploy(FR.MODE_MODEL, 8, true);
        _tick();
        for (uint256 i; i < 30; ++i) {
            _randomFlows(i, 3);
            _tickSplit();
        }
        _tick();
        uint64 t = nextTick - 1;
        _hopB(t);
        assertTrue(_learnDue(t), "hop C due");
        uint256 labels = fr.scores().nLabels;
        vm.recordLogs();
        fr.freezeTwin();
        assertEq(
            _count(vm.getRecordedLogs(), address(fr), DROPPED), 3 * 8, "the H unmatured commitments, not the scored one"
        );
        for (uint8 m; m < 3; ++m) {
            int32[7] memory th = fr.slotState(m).thetaQ24;
            assertEq(th[FR.TH_FRZ], th[FR.TH_ESN], "theta_FRZ = theta_ESN");
        }
        bytes32 w = fr.weightsHash();
        _hopC(t);
        assertTrue(fr.weightsHash() != w, "hop C still learns on the labels hop B scored");
        for (uint256 i; i < 8; ++i) {
            _tickSplit();
        }
        assertEq(fr.scores().nLabels, labels, "no pre-freeze commitment is scored");
        _tickSplit();
        assertEq(fr.scores().nLabels, labels + 3);
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                    Finding: the owner could change the gate at any time (no lock)                             */
    /* ------------------------------------------------------------------------------------------------------------ */

    function test_lockConfig_freezesTiersModelAndInitState() public {
        _deploy(FR.MODE_MODEL, 12, false);
        _tick();
        assertFalse(fr.configLocked());
        vm.expectRevert(I.Unauthorized.selector);
        vm.prank(makeAddr("stranger"));
        fr.lockConfig();

        // v1.2 fields (spec-v1.2 7.8): tier hash, keccak256(abi.encode(modelParams, ensParams)), stateHash (0: no
        // initState yet).
        I.ModelParams memory mp = ForesightDefaults.model();
        mp.H = 12;
        vm.expectEmit(true, true, true, true, address(fr));
        emit I.ConfigLocked(
            keccak256(abi.encode(ForesightDefaults.tiers())),
            keccak256(abi.encode(mp, ForesightDefaults.ens())),
            bytes32(0)
        );
        fr.lockConfig();
        assertTrue(fr.configLocked());

        vm.expectRevert(I.ConfigIsLocked.selector);
        fr.setTierParams(_permissive(1));
        vm.expectRevert(I.ConfigIsLocked.selector);
        fr.setEnsParams(ForesightDefaults.ens());
        vm.expectRevert(I.ConfigIsLocked.selector);
        fr.setModelParams(ForesightDefaults.model());
        I.InitState memory st;
        bytes32 h = keccak256(abi.encode(st));
        vm.expectRevert(I.ConfigIsLocked.selector);
        fr.initState(h, st);

        // Operations that do not touch the gate or the weights still work.
        fr.setKind(2, false);
        fr.resetSlots();
        fr.freezeTwin();
        _run(3, 1);
        assertTrue(fr.configLocked(), "one-way");
    }
}
