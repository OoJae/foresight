// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { ReferenceBrain } from "../../src/brain/ReferenceBrain.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR, Core, Params, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice The tick (spec-v1.2 3.7, 7.1, 7.2): initialisation, commitments, maturation, the strict test-then-train order
/// checked bit for bit against ReferenceBrain (the brain on `w2 & FEAT_MASK`), FROZEN at maturity, drops, the split
/// tick against the one-hop tick (the same event sequences), and BASELINE.
contract TickTest is FRTestBase {
    uint8 internal constant H = 8;
    uint256 internal constant RL = H + 1; // ring length, both modes
    bytes32 internal constant SCORED = keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)");
    bytes32 internal constant COMMITTED = keccak256("Committed(uint64,uint256[])");
    bytes32 internal constant ENSEMBLE_STEP = keccak256("EnsembleStep(uint64,uint256[])");
    bytes32 internal constant TRAIN_STEP = keccak256("TrainStep(uint64,uint8,bytes32)");
    bytes32 internal constant TIER_CHANGED = keccak256("TierChanged(uint8,uint8,uint8,uint64,uint64,int64)");
    bytes32 internal constant PUBLISH_REQUESTED = keccak256("PublishRequested(uint64,uint8,uint32,uint8)");
    bytes32 internal constant CALLBACK_REQUEST = keccak256("CallbackRequest(uint256,address,address,uint8,bytes)");
    bytes32 internal constant DROPPED = keccak256("LabelDropped(uint64,bytes32,uint8)");
    uint8 internal constant FLAG_WIND_DOWN = 1 << 2; // ForesightTypes.FLAG_WIND_DOWN

    function setUp() public {
        _deploy(FR.MODE_MODEL, H, false);
    }

    function _count(Vm.Log[] memory logs, bytes32 t0) internal view returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(fr) && logs[i].topics[0] == t0) ++n;
        }
    }

    /// @dev The committed lane grid of D43, written out: Q24 -> Q15 half to even, clamped to [0, 65,535] (a lane may
    /// exceed 2^15 = 1; only the published q90 is cut to 1).
    function _q15(int256 q) internal pure returns (uint256) {
        if (q <= 0) return 0;
        int256 v = ReferenceBrain.rshiftHalfEven(q, 9);
        return v > 0xffff ? 0xffff : uint256(v);
    }

    /// @dev q*_FRZ at maturity: Q24 -> Q15 half to even, clamped to [0, 2^15] (D43 lists the committed lanes only).
    function _q15Frz(int256 q) internal pure returns (uint256) {
        if (q <= 0) return 0;
        if (q >= int256(1 << 24)) return 1 << 15;
        return uint256(ReferenceBrain.rshiftHalfEven(q, 9));
    }

    /* ------------------------------------------------ init, commit ----------------------------------------------- */

    function test_init_firstTickOnlyInitialises() public {
        tsa[0] = 41_000e18; // the truth differs from the (zero) mirror: the init takes it without a strike
        vm.recordLogs();
        _tick();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_count(logs, COMMITTED), 0, "no commitment at the init tick");
        assertEq(fr.slotState(0).tsa, 41_000e18);
        assertEq(fr.tier().strikes, 0);
        assertTrue(_core().inited);
    }

    /// One `Committed` per tick with ring word 2 of every active slot, in slot order; the ring has H + 1 slots.
    function test_tick_commitsEveryMarket() public {
        _tick();
        vm.recordLogs();
        _tick();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_count(logs, COMMITTED), 1);
        assertEq(_core().ringLen, RL, "H + 1 slots in one-hop mode too");
        uint256[] memory words;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == COMMITTED) {
                assertEq(uint256(logs[i].topics[1]), 1);
                words = abi.decode(logs[i].data, (uint256[]));
            }
        }
        assertEq(words.length, 3);
        for (uint8 m; m < 3; ++m) {
            uint256[3] memory slot = fr.ring(m, 1 % RL);
            assertEq((slot[2] >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY, 1, "commit of tick 1");
            assertEq(words[m], slot[2], "Committed carries the ring word");
        }
    }

    function test_duplicateOrOlderTick_isIgnored() public {
        _run(3, 1);
        Core memory c = _core();
        vm.recordLogs();
        _deliver(_tickRec(nextTick - 1)); // the same tickNo again (a new log: not a cursor duplicate)
        assertEq(_count(vm.getRecordedLogs(), COMMITTED), 0);
        assertEq(_core().lastTick, c.lastTick);
    }

    /* ---------------------------------------------- maturation, labels ----------------------------------------------- */

    function test_labels_matureExactlyHTicksLater() public {
        _tick(); // init (tick 0)
        for (uint256 t = 1; t <= H; ++t) {
            vm.recordLogs();
            _randomFlows(t, 3);
            _tick();
            assertEq(_count(vm.getRecordedLogs(), SCORED), 0, "nothing matures before T = 1 + H");
        }
        vm.recordLogs();
        _tick(); // tick H + 1: the commitments of tick 1 mature
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_count(logs, SCORED), 3);
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == SCORED) {
                assertEq(uint256(logs[i].topics[1]), H + 1);
                (,, uint256 committed,) = abi.decode(logs[i].data, (uint8, uint64, uint256, bool));
                assertEq((committed >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY, 1, "the commitment of tick 1");
            }
        }
    }

    /// y = max(uHist over the H ticks after the commitment), uHist = the per-tick peak including intra-tick events.
    function test_label_isThePeakOverTheHorizon() public {
        _tick();
        uint256 peak;
        for (uint256 t = 1; t <= H + 1; ++t) {
            if (t == 5) {
                // An intra-tick spike that is gone by the close: it still counts in the peak.
                uint256 free = tsa[2] - tba[2];
                _borrow(2, free * 9 / 10);
                peak = fr.slotState(2).uQ24 >> 9;
                _repay(2, free * 9 / 10);
            }
            vm.recordLogs();
            _tick();
        }
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == SCORED && uint256(logs[i].topics[2]) == 2) {
                (, uint64 y,,) = abi.decode(logs[i].data, (uint8, uint64, uint256, bool));
                assertGe(uint256(y), peak * FR.WAD_PER_Q15 - FR.WAD_PER_Q15, "the label saw the spike");
                assertLe(uint256(y), (peak + 1) * FR.WAD_PER_Q15);
                return;
            }
        }
        revert("no Scored for slot 2");
    }

    /* ------------------------------------------- test, then train (exact) ------------------------------------------- */

    struct Snap {
        uint256[6] W;
        uint256[6] F;
        uint256[2] V;
        int32[7][3] theta;
        uint256[3][3] matured; // ring slots of T - H
    }

    function _snap(uint256 T) internal view returns (Snap memory s) {
        (s.W, s.F, s.V) = fr.weights();
        for (uint8 m; m < 3; ++m) {
            s.theta[m] = fr.slotState(m).thetaQ24;
            s.matured[m] = fr.ring(m, (T - H) % RL);
        }
    }

    /// The commitments at T use W, V and theta as they were before T (ESN and LIN on the feature lanes only), and the
    /// update is ReferenceBrain's NLMS on z_{T-H} & FEAT_MASK with the matured labels, market by market in slot order:
    /// the same bits as the specification library. FROZEN is evaluated at maturity on the same masked word.
    function test_testThenTrain_bitExactAgainstReferenceBrain() public {
        _run(H + 5, 7);
        uint256 T = nextTick;
        Snap memory before = _snap(T);
        _randomFlows(99, 3);
        vm.recordLogs();
        _tick();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        // 1. Test: the new commitments used W, V and theta before this tick's updates.
        for (uint8 m; m < 3; ++m) {
            uint256[3] memory c = fr.ring(m, T % RL);
            uint256 f = c[2] & FR.FEAT_MASK;
            int256 q = ReferenceBrain.predict(before.W, [c[0], c[1]], f);
            assertEq((c[2] >> FR.LANE_ESN) & 0xffff, _q15(q + before.theta[m][FR.TH_ESN]), "ESN, old W");
            int256 ql = ReferenceBrain.predictLin(before.V, f);
            assertEq((c[2] >> FR.LANE_LIN) & 0xffff, _q15(ql + before.theta[m][FR.TH_LIN]), "LIN, old V");
        }

        // 2. Train: replay the NLMS updates on the matured z with the published labels.
        uint256[6] memory W = before.W;
        uint256[2] memory V = before.V;
        (Params memory p,,,) = fr.config();
        for (uint256 m; m < 3; ++m) {
            (uint64 yWad, uint256 committed) = _scoredOf(logs, m);
            uint256[3] memory z = before.matured[m];
            uint256 fz = z[2] & FR.FEAT_MASK;
            // FROZEN is evaluated at maturity from the committed z and theta_FRZ(commit), on the feature lanes.
            int256 qf = ReferenceBrain.predict(before.F, [z[0], z[1]], fz) + (ReferenceBrain.lane16(z[2], 15) << 9);
            assertEq((committed >> FR.LANE_FRZ) & 0xffff, _q15Frz(qf), "FROZEN at maturity");
            int256 y = int256(uint256(yWad) / FR.WAD_PER_Q15) << 9;
            int256 q = ReferenceBrain.predict(W, [z[0], z[1]], fz);
            W = ReferenceBrain.update(W, [z[0], z[1]], fz, y, q, p.eta);
            int256 ql = ReferenceBrain.predictLin(V, fz);
            V = ReferenceBrain.updateLin(V, fz, y, ql, p.linEta);
        }
        (uint256[6] memory W1,, uint256[2] memory V1) = fr.weights();
        for (uint256 i; i < 6; ++i) {
            assertEq(W1[i], W[i], "W bit-exact");
        }
        assertEq(V1[0], V[0], "V bit-exact");
        assertEq(V1[1], V[1]);
        assertEq(fr.weightsHash(), keccak256(abi.encode(W)));
        assertEq(_count(logs, TRAIN_STEP), 1);
    }

    function _scoredOf(Vm.Log[] memory logs, uint256 m) internal pure returns (uint64 y, uint256 committed) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == SCORED && uint256(logs[i].topics[2]) == m) {
                (, y, committed,) = abi.decode(logs[i].data, (uint8, uint64, uint256, bool));
                return (y, committed);
            }
        }
        revert("no Scored");
    }

    /* ------------------------------------------------ drops and resets ----------------------------------------------- */

    function test_gap_strikesAndDropsLabelsSpanningIt() public {
        _run(H + 2, 3);
        ++nextTick; // tick nextTick is lost
        vm.recordLogs();
        _tick();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertGe(fr.tier().strikes, 1, "a missing tick is an integrity strike");
        // Its own maturing commitment (tick T - H) spans the missing tick: dropped as GAP.
        assertEq(_count(logs, DROPPED), 3);
        // Later labels whose window spans the gap are dropped too.
        vm.recordLogs();
        _tick();
        assertEq(_count(vm.getRecordedLogs(), DROPPED), 3, "GAP");
        assertGe(fr.scores().nDropped, 6);
    }

    function test_resetSlots_dropsPendingLabelsAndReinitialises() public {
        _run(H + 3, 5);
        uint256 before = fr.scores().nDropped;
        vm.recordLogs();
        fr.resetSlots();
        assertEq(_count(vm.getRecordedLogs(), DROPPED), 3 * H, "every pending commitment");
        assertEq(fr.scores().nDropped, before, "resets are not integrity drops");
        assertFalse(_core().inited);
        vm.recordLogs();
        _tick();
        assertEq(_count(vm.getRecordedLogs(), COMMITTED), 0, "the next tick initialises");
    }

    function test_drift_isPublishedAndStrikesAboveTolerance() public {
        _run(3, 9);
        // Small drift (interest-like): no event, no strike, the mirror follows the truth.
        tsa[0] += 5e15; // u moves by ~1e-7: resynced, below the 1e-6 report threshold
        _tick();
        assertEq(fr.tier().strikes, 0);
        assertEq(fr.slotState(0).tsa, tsa[0], "resynced");
        // Large drift: MirrorDrift and a strike.
        tba[1] += tsa[1] / 100;
        vm.expectEmit(true, true, false, false, address(fr));
        emit I.MirrorDrift(uint64(nextTick), ids[1], 0, 0, 0, 0);
        _tick();
        assertEq(fr.tier().strikes, 1);
    }

    /* --------------------------------------------------- split tick -------------------------------------------------- */

    /// @dev Hash chains of one instance's event sequences: Committed, Scored, EnsembleStep, TrainStep, publishes
    /// (PublishRequested and the setForecast payload), TierChanged; and their counts.
    struct Seq {
        bytes32[6] h;
        uint256[6] n;
    }

    Seq internal seqOne;
    Seq internal seqSplit;
    /// @dev windDown publishes (FLAG_WIND_DOWN in PublishRequested) per instance: [one hop, split].
    uint256[2] internal windDowns;

    function _absorb(Vm.Log[] memory logs, address oneHop, address split) internal {
        bytes32[6] memory t0 = [COMMITTED, SCORED, ENSEMBLE_STEP, TRAIN_STEP, PUBLISH_REQUESTED, TIER_CHANGED];
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (l.emitter == SYS && l.topics[0] == CALLBACK_REQUEST) {
                address rc = address(uint160(uint256(l.topics[2])));
                if (rc != oneHop && rc != split) continue;
                Seq storage q = rc == oneHop ? seqOne : seqSplit;
                q.h[4] = keccak256(abi.encode(q.h[4], l.data)); // the setForecast payload, modelTag included
                continue;
            }
            if (l.emitter != oneHop && l.emitter != split) continue;
            Seq storage s = l.emitter == oneHop ? seqOne : seqSplit;
            for (uint256 k; k < 6; ++k) {
                if (l.topics[0] != t0[k]) continue;
                s.h[k] = keccak256(abi.encode(s.h[k], l.topics, l.data));
                ++s.n[k];
            }
            if (l.topics[0] == PUBLISH_REQUESTED) {
                (uint8 flags,,) = abi.decode(l.data, (uint8, uint32, uint8));
                if (flags & FLAG_WIND_DOWN != 0) ++windDowns[l.emitter == oneHop ? 0 : 1];
            }
        }
    }

    /// @dev One tick `t` to both instances: the same flows and TapeTick; the split one gets hop B (and hop C if due) in
    /// the tick's own block, as the one-hop tick runs them. Every other tick (`ack`) acks the publish in flight on both
    /// (the same epochs), so that heartbeats, timeouts and resends all occur.
    function _equivTick(ForesightReactive oneHop, ForesightReactive split, uint64 t, bool ack) internal {
        vm.recordLogs();
        fr = oneHop;
        _randomFlowsNoTruth(t);
        fr = split;
        _replayLast();
        vm.warp(vm.getBlockTimestamp() + TICK_SECONDS);
        vm.roll(vm.getBlockNumber() + TICK_BLOCKS);
        _deliverTo(oneHop, _tickRec(t));
        _deliverTo(split, _tickRec(t));
        _deliverTo(split, _hopRec(split, t, FR.HOP_B, 0));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        _absorb(logs, address(oneHop), address(split));
        (bool due, uint256 arg) = _learnArgOf(logs, address(split), t);
        if (due) {
            vm.recordLogs();
            _deliverTo(split, _hopRec(split, t, FR.HOP_LEARN, arg));
            _absorb(vm.getRecordedLogs(), address(oneHop), address(split));
        }
        if (ack) {
            (Pub memory pa,) = oneHop.pub();
            (Pub memory pb,) = split.pub();
            assertEq(pa.inFlight, pb.inFlight, "the same epoch in flight");
            if (pa.inFlight != 0) {
                vm.recordLogs();
                fr = oneHop;
                _ack(uint64(pa.inFlight), FR.ACK_STORED);
                fr = split;
                _ack(uint64(pb.inFlight), FR.ACK_STORED);
                _absorb(vm.getRecordedLogs(), address(oneHop), address(split));
            }
        }
    }

    /// @dev A CALIBRATED coverage board (b-cov, spec-v1.2 5.2) for `initState`: 13 blocks done, 9,000 labels, the loss
    /// and both coverage bits set; a window and blocks consistent with each other (the window minus any evicted block
    /// never underflows).
    function _openBoard(I.InitState memory st) internal pure {
        uint256 bits = FR.B_LOSS_OK | FR.B_COV_OPEN | FR.B_COV_STAY;
        st.hasBoard = true;
        st.board.header = 9000 | (uint256(13) << 64) | (uint256(FR.TIER_CALIBRATED) << 112)
            | (uint256(FR.R_OK) << 120) | (bits << 128);
        st.board.window = (uint256(1) << 255) | (uint256(512) << 240) | (uint256(470) << 224) | 123_456;
        for (uint256 i; i < 9; ++i) {
            st.board.blocks[i] = (uint256(1) << 255) | (uint256(64) << 232) | (uint256(58 + i % 3) << 224) | (i + 1);
        }
        st.board.blocks[4] = uint256(1) << 255; // the open block (13 % 9), empty
    }

    /// The split tick runs the same sequence as the one-hop tick (spec-v1.2 3.7), event by event: Committed, Scored,
    /// EnsembleStep, TrainStep, TierChanged and the publishes (PublishRequested and the setForecast payload, modelTag
    /// included), and so are the final weights, scores, offsets and Hedge books.
    /// - Phase 1: H + 40 ticks of random flows from a fresh instance (default gate, CLOSED: statuses, timeouts).
    /// - Phase 2: both install the same state (`initState` with the phase-1 weights, offsets and Hedge books and a
    ///   CALIBRATED coverage board) under a permissive gate, run open (heartbeats, deltas), lose a tick (an integrity
    ///   strike: the downgrade to CLOSED and its windDown publish, in hop B), wait out the hold and reopen (a second
    ///   TierChanged and its publish). Both tier changes and the windDown are compared between the two instances.
    function test_split_isEquivalentToOneHop() public {
        ForesightReactive oneHop = fr;
        _deploySplitTwin();
        ForesightReactive split = fr;
        uint256 start = nextTick;
        for (uint256 i; i < H + 40; ++i) {
            _equivTick(oneHop, split, uint64(start + i), i % 2 == 0);
        }

        // Phase 2: the same installed, CALIBRATED state on both; a permissive gate (never EARNED).
        I.InitState memory st = oneHop.exportState();
        assertEq(keccak256(abi.encode(st)), keccak256(abi.encode(split.exportState())), "the same state after phase 1");
        _openBoard(st);
        I.TierParams memory tp = ForesightDefaults.tiers();
        tp.minLabelsPerH = 0;
        tp.lossMinQ24 = 0;
        tp.covOpenLoQ24 = 0;
        tp.covCloseLoQ24 = 0;
        tp.covOpenHiQ24 = uint32(1 << 24);
        tp.covCloseHiQ24 = uint32(1 << 24);
        bytes32 h = keccak256(abi.encode(st));
        ForesightReactive[2] memory both = [oneHop, split];
        for (uint256 k; k < 2; ++k) {
            both[k].setTierParams(tp);
            both[k].initState(h, st);
            assertEq(both[k].tier().tier, FR.TIER_CALIBRATED, "installed CALIBRATED");
        }
        uint256 t = start + H + 40;
        uint256 gapAt = 12;
        bool closed;
        bool reopened;
        for (uint256 i; i < 50; ++i) {
            if (i == gapAt) ++t; // a lost tick on both: integrity strike, downgrade, windDown
            _equivTick(oneHop, split, uint64(t), i % 2 == 0);
            ++t;
            uint8 tier = oneHop.tier().tier;
            assertEq(split.tier().tier, tier, "the same tier");
            if (i >= gapAt && tier == FR.TIER_CLOSED) closed = true;
            if (closed && tier == FR.TIER_CALIBRATED) reopened = true;
        }
        nextTick = uint64(t);
        assertTrue(closed, "the lost tick closed the gate");
        assertTrue(reopened, "the gate reopened after the hold");

        string[6] memory names = ["Committed", "Scored", "EnsembleStep", "TrainStep", "publish", "TierChanged"];
        for (uint256 k; k < 6; ++k) {
            assertEq(seqSplit.h[k], seqOne.h[k], names[k]);
            assertEq(seqSplit.n[k], seqOne.n[k], names[k]);
        }
        assertGt(seqOne.n[0], 0, "commitments");
        assertGt(seqOne.n[1], 0, "labels");
        assertGt(seqOne.n[2], 0, "Hedge steps");
        assertGt(seqOne.n[3], 0, "training");
        assertGt(seqOne.n[4], 1, "publishes");
        emit log_named_uint("TierChanged events (each instance)", seqOne.n[5]);
        emit log_named_uint("windDown publishes (each instance)", windDowns[0]);
        emit log_named_uint("publishes (each instance)", seqOne.n[4]);
        assertGe(seqOne.n[5], 2, "tier changes: the downgrade and the reopening");
        assertGt(windDowns[0], 0, "a windDown publish");
        assertEq(windDowns[1], windDowns[0], "the same windDowns");
        assertEq(oneHop.weightsHash(), split.weightsHash(), "same weights");
        I.ScoreView memory a = oneHop.scores();
        I.ScoreView memory b = split.scores();
        assertEq(a.nLabels, b.nLabels);
        assertGt(a.nLabels, 0);
        assertEq(a.nDropped, b.nDropped);
        assertEq(a.lossPubWad, b.lossPubWad);
        assertEq(a.lossRefWad, b.lossRefWad);
        assertEq(keccak256(abi.encode(a.logEQ24)), keccak256(abi.encode(b.logEQ24)), "same e-process");
        for (uint8 m; m < 3; ++m) {
            I.SlotView memory va = oneHop.slotState(m);
            I.SlotView memory vb = split.slotState(m);
            assertEq(keccak256(abi.encode(va.thetaQ24)), keccak256(abi.encode(vb.thetaQ24)), "theta");
            assertEq(keccak256(abi.encode(va.hedge, va.mix)), keccak256(abi.encode(vb.hedge, vb.mix)), "hx");
        }
    }

    /// @dev TickContinue(t, HOP_LEARN, arg) emitted by `rc` among `logs`.
    function _learnArgOf(Vm.Log[] memory logs, address rc, uint64 t) internal pure returns (bool, uint256) {
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (
                l.emitter == rc && uint256(l.topics[0]) == FR.TICK_CONTINUE_V12 && uint256(l.topics[1]) == t
                    && uint256(l.topics[2]) == FR.HOP_LEARN
            ) return (true, abi.decode(l.data, (uint256)));
        }
        return (false, 0);
    }

    /* ---------------------------------------------------- BASELINE --------------------------------------------------- */

    /// The hand rule's mechanism (v1.1's a = 0.94, b = 0.01, set here explicitly: v1.2's default disables it, D12).
    function test_baseline_handRuleAndNoBrain() public {
        _deploy(FR.MODE_BASELINE, H, false);
        I.ModelParams memory mp = ForesightDefaults.model();
        mp.H = H;
        mp.handAQ24 = 15_770_583; // 0.94
        mp.handBQ24 = 167_772; // 0.01
        fr.setModelParams(mp);
        // Aave u = 0.03 / (0.0315 * 0.85) = 1.12 >= a = 0.94: the hand rule adds b = 0.01 to u.
        aaveLr = 0.03e27;
        aaveVbr = 0.0315e27;
        _tick();
        _run(2, 4);
        uint256 u = fr.slotState(0).uQ24;
        int256 tC = fr.slotState(0).thetaQ24[FR.TH_CP1];
        uint256[3] memory c = fr.ring(0, (nextTick - 1) % RL);
        uint256 qHand = (c[2] >> FR.LANE_PUB) & 0xffff;
        uint256 qCp = (c[2] >> FR.LANE_CP1) & 0xffff;
        assertEq(qCp, _q15(int256(u) + tC));
        uint256 rule = _q15(int256(u) + 167_772);
        assertEq(qHand, qCp > rule ? qCp : rule, "max(CP1, u + b)");
        assertEq(c[2] & ((uint256(1) << 160) - 1), 0, "no features, no CP2/CP3/ESN lanes in BASELINE");
        (uint256[6] memory W,,) = fr.weights();
        _run(H + 2, 5);
        (uint256[6] memory W2,,) = fr.weights();
        assertEq(keccak256(abi.encode(W)), keccak256(abi.encode(W2)), "no training in BASELINE");
        assertEq(fr.slotState(0).x[0], 0, "no reservoir");
        assertEq(fr.tier().tier, FR.TIER_CLOSED, "the gate starts CLOSED (no evidence yet)");
        assertGt(fr.scores().nLabels, 0, "CP1 (the published lane) is still scored");
    }

    /// v1.2 default (spec-v1.2 3.2, D12): handA = 2.0 is never reached, so BASELINE publishes CP1 itself (lane 192 ==
    /// lane 208) even when Aave u is above 1.
    function test_baseline_handRuleDisabledByDefault() public {
        _deploy(FR.MODE_BASELINE, H, false);
        aaveLr = 0.03e27;
        aaveVbr = 0.0315e27;
        _tick();
        _run(H + 3, 4);
        assertGe(fr.aave().uaCur, 1 << 24, "Aave u >= 1");
        for (uint256 r; r < RL; ++r) {
            uint256 w2 = fr.ring(0, r)[2];
            if ((w2 >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY == FR.RING_EMPTY) continue;
            assertEq((w2 >> FR.LANE_PUB) & 0xffff, (w2 >> FR.LANE_CP1) & 0xffff, "published = CP1");
        }
    }

    /* ---------------------------------------------------- helpers ---------------------------------------------------- */

    /// @dev The last flows sent to the one-hop instance: (market, assets, borrow?, origin block), replayed to the split one.
    uint256[4][] internal lastFlows;

    function _randomFlowsNoTruth(uint256 seed) internal {
        delete lastFlows;
        for (uint256 j; j < 3; ++j) {
            uint256 r = uint256(keccak256(abi.encode(seed, j)));
            uint256 m = r % 3;
            uint256 a = tsa[m] * ((r >> 16) % 100 + 1) / 10_000;
            bool borrow = (r >> 8) % 2 == 0 && a < tsa[m] - tba[m];
            if (borrow) tba[m] += a;
            else tsa[m] += a;
            lastFlows.push([m, a, borrow ? 1 : 0, ++originBlock[BASE_SEPOLIA]]);
            _deliverTo(fr, _flowRec(lastFlows[lastFlows.length - 1]));
        }
    }

    function _replayLast() internal {
        for (uint256 i; i < lastFlows.length; ++i) {
            _deliverTo(fr, _flowRec(lastFlows[i]));
        }
    }

    function _flowRec(uint256[4] memory f) internal view returns (IReactive.LogRecord memory) {
        bool borrow = f[2] == 1;
        bytes memory data = borrow ? abi.encode(address(1), f[1], f[1]) : abi.encode(f[1], f[1]);
        return _recAt(borrow ? FR.MORPHO_BORROW : FR.MORPHO_SUPPLY, uint256(ids[f[0]]), data, f[3]);
    }

    function _recAt(uint256 t0, uint256 t1, bytes memory data, uint256 bn)
        internal
        view
        returns (IReactive.LogRecord memory r)
    {
        r.chainId = BASE_SEPOLIA;
        r.contractAddress = driver;
        r.topic0 = t0;
        r.topic1 = t1;
        r.topic2 = 1;
        r.topic3 = 1;
        r.data = data;
        r.blockNumber = bn;
        r.blockHash = uint256(keccak256(abi.encode("block", BASE_SEPOLIA, bn)));
        r.txHash = uint256(keccak256(abi.encode("tx", BASE_SEPOLIA, bn)));
    }

    function _deploySplitTwin() internal {
        uint64 savedTick = nextTick;
        uint256[3] memory sa = tsa;
        uint256[3] memory sb = tba;
        fr = new ForesightReactive(_deployment(FR.MODE_MODEL, H));
        vm.deal(address(fr), 10 ether);
        for (uint8 i; i < 3; ++i) {
            fr.setSlot(i, I.SlotConfig(uint64(BASE_SEPOLIA), driver, ids[i], pubIds[i], ownAdapter, false));
        }
        fr.setClock(FR.CLOCK_TAPE, BASE_SEPOLIA, driver, uint256(TAPE_ID));
        fr.setStore(BASE_SEPOLIA, store, 600_000, 20, 900);
        fr.setAave(BASE_SEPOLIA, driver, weth, 1500);
        fr.setFlags(FR.F_SPLIT);
        // Same init tick as the one-hop instance.
        if (savedTick > 0) _deliverTo(fr, _tickRec(0));
        nextTick = savedTick;
        tsa = sa;
        tba = sb;
    }
}
