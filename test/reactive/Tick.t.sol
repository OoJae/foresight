// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { ReferenceBrain } from "../../src/brain/ReferenceBrain.sol";
import { FR, Core, Params } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice The tick (spec 4.2): initialisation, commitments, maturation, strict test-then-train order checked bit for
/// bit against ReferenceBrain, FROZEN at maturity, drops, the split tick and BASELINE.
contract TickTest is FRTestBase {
    uint8 internal constant H = 12;
    bytes32 internal constant SCORED = keccak256("Scored(uint64,uint8,uint8,uint64,uint64,uint64,uint64,uint64,bool)");
    bytes32 internal constant FORECAST = keccak256("Forecast(uint64,uint8,uint64,int64[5])");
    bytes32 internal constant DROPPED = keccak256("LabelDropped(uint64,bytes32,uint8)");

    function setUp() public {
        _deploy(FR.MODE_MODEL, H, false);
    }

    function _count(Vm.Log[] memory logs, bytes32 t0) internal view returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(fr) && logs[i].topics[0] == t0) ++n;
        }
    }

    function _q15(int256 q) internal pure returns (uint256) {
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
        assertEq(_count(logs, FORECAST), 0, "no commitment at the init tick");
        assertEq(fr.slotState(0).tsa, 41_000e18);
        assertEq(fr.tier().strikes, 0);
        assertTrue(_core().inited);
    }

    function test_tick_commitsEveryMarket() public {
        _tick();
        vm.recordLogs();
        _tick();
        assertEq(_count(vm.getRecordedLogs(), FORECAST), 3);
        for (uint8 m; m < 3; ++m) {
            uint256[3] memory slot = fr.ring(m, 1 % H);
            assertEq((slot[2] >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY, 1, "commit of tick 1");
        }
    }

    function test_duplicateOrOlderTick_isIgnored() public {
        _run(3, 1);
        Core memory c = _core();
        vm.recordLogs();
        _deliver(_tickRec(nextTick - 1)); // the same tickNo again (a new log: not a cursor duplicate)
        assertEq(_count(vm.getRecordedLogs(), FORECAST), 0);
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
            if (logs[i].topics[0] == SCORED) assertEq(uint256(logs[i].topics[1]), H + 1);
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
                (, uint64 y,,,,,) = abi.decode(logs[i].data, (uint8, uint64, uint64, uint64, uint64, uint64, bool));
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
        int32[4][3] theta;
        uint256[3][3] matured; // ring slots of T - H
    }

    function _snap(uint256 T) internal view returns (Snap memory s) {
        (s.W, s.F, s.V) = fr.weights();
        for (uint8 m; m < 3; ++m) {
            s.theta[m] = fr.slotState(m).thetaQ24;
            s.matured[m] = fr.ring(m, (T - H) % H);
        }
    }

    /// The commitments at T use the weights as they were before T's update, and the update is ReferenceBrain's NLMS on
    /// z_{T-H} with the matured labels, market by market in slot order: the same bits as the specification library.
    function test_testThenTrain_bitExactAgainstReferenceBrain() public {
        _run(H + 5, 7);
        uint256 T = nextTick;
        Snap memory before = _snap(T);
        _randomFlows(99, 3);
        vm.recordLogs();
        _tick();
        Vm.Log[] memory logs = vm.getRecordedLogs();

        // 1. Test: the new commitments used W before this tick's update.
        for (uint8 m; m < 3; ++m) {
            uint256[3] memory c = fr.ring(m, T % H);
            int256 q = ReferenceBrain.predict(before.W, [c[0], c[1]], c[2]);
            assertEq((c[2] >> 192) & 0xffff, _q15(q + before.theta[m][0]), "qModel committed with the old weights");
            int256 ql = ReferenceBrain.predictLin(before.V, c[2]);
            assertEq((c[2] >> 224) & 0xffff, _q15(ql + before.theta[m][2]), "qLIN committed with the old LIN head");
        }

        // 2. Train: replay the NLMS updates on the matured z with the published labels.
        uint256[6] memory W = before.W;
        uint256[2] memory V = before.V;
        (Params memory p,,,) = fr.config();
        for (uint256 m; m < 3; ++m) {
            (uint64 yWad, uint64 qF) = _scoredOf(logs, m);
            uint256[3] memory z = before.matured[m];
            // FROZEN is evaluated at maturity from the committed z and theta_F(commit).
            int256 qf = ReferenceBrain.predict(before.F, [z[0], z[1]], z[2]) + (ReferenceBrain.lane16(z[2], 15) << 9);
            assertEq(uint256(qF), _q15(qf) * FR.WAD_PER_Q15, "FROZEN at maturity");
            int256 y = int256(uint256(yWad) / FR.WAD_PER_Q15) << 9;
            int256 q = ReferenceBrain.predict(W, [z[0], z[1]], z[2]);
            W = ReferenceBrain.update(W, [z[0], z[1]], z[2], y, q, p.eta);
            int256 ql = ReferenceBrain.predictLin(V, z[2]);
            V = ReferenceBrain.updateLin(V, z[2], y, ql, p.linEta);
        }
        (uint256[6] memory W1,, uint256[2] memory V1) = fr.weights();
        for (uint256 i; i < 6; ++i) {
            assertEq(W1[i], W[i], "W bit-exact");
        }
        assertEq(V1[0], V[0], "V bit-exact");
        assertEq(V1[1], V[1]);
        assertEq(fr.weightsHash(), keccak256(abi.encode(W)));
    }

    function _scoredOf(Vm.Log[] memory logs, uint256 m) internal pure returns (uint64 y, uint64 qF) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == SCORED && uint256(logs[i].topics[2]) == m) {
                (, y,,,, qF,) = abi.decode(logs[i].data, (uint8, uint64, uint64, uint64, uint64, uint64, bool));
                return (y, qF);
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
        // Its own maturing commitment (tick T - H) was never made at the missing tick's slot: dropped as stale or gap.
        uint256 drops = _count(logs, DROPPED);
        assertEq(drops, 3);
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
        assertEq(_count(vm.getRecordedLogs(), FORECAST), 0, "the next tick initialises");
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

    /// The split tick computes the same thing as the one-hop tick: same weights, scores and calibration, bit for bit.
    function test_split_isEquivalentToOneHop() public {
        ForesightReactive oneHop = fr;
        _deploySplitTwin();
        ForesightReactive split = fr;
        uint256 start = nextTick;
        for (uint256 i; i < H + 30; ++i) {
            uint64 t = uint64(start + i);
            // The same flows and ticks to both instances.
            fr = oneHop;
            _randomFlowsNoTruth(t);
            fr = split;
            _replayLast();
            vm.warp(vm.getBlockTimestamp() + TICK_SECONDS);
            vm.roll(vm.getBlockNumber() + TICK_BLOCKS);
            _deliverTo(oneHop, _tickRec(t));
            _deliverTo(split, _tickRec(t));
            _hopBTo(split, t);
        }
        nextTick = uint64(start + H + 30);
        assertEq(oneHop.weightsHash(), split.weightsHash(), "same weights");
        I.ScoreView memory a = oneHop.scores();
        I.ScoreView memory b = split.scores();
        assertEq(a.nLabels, b.nLabels);
        assertGt(a.nLabels, 0);
        assertEq(a.lossModelWad, b.lossModelWad);
        assertEq(a.lossCpWad, b.lossCpWad);
        assertEq(keccak256(abi.encode(a.logEQ24)), keccak256(abi.encode(b.logEQ24)), "same e-process");
        for (uint8 m; m < 3; ++m) {
            assertEq(keccak256(abi.encode(oneHop.slotState(m).thetaQ24)), keccak256(abi.encode(split.slotState(m).thetaQ24)));
        }
    }

    function test_split_lostHopB_dropsItsLabels() public {
        _deploySplitTwin();
        for (uint256 i; i < H + 2; ++i) {
            _randomFlows(i, 2);
            _tick();
            _hopB(nextTick - 1);
        }
        _tick(); // hop B of this tick is lost
        vm.recordLogs();
        _tick();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 lost;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == DROPPED) {
                (uint8 reason) = abi.decode(logs[i].data, (uint8));
                if (reason == FR.DROP_HOP_LOST) ++lost;
            }
        }
        assertEq(lost, 3);
    }

    /* ---------------------------------------------------- BASELINE --------------------------------------------------- */

    function test_baseline_handRuleAndNoBrain() public {
        _deploy(FR.MODE_BASELINE, H, false);
        // Aave u = 0.03 / (0.0315 * 0.85) = 1.12 >= a = 0.94: the hand rule adds b = 0.01 to u.
        aaveLr = 0.03e27;
        aaveVbr = 0.0315e27;
        _tick();
        _run(2, 4);
        uint256 u = fr.slotState(0).uQ24;
        int256 tC = fr.slotState(0).thetaQ24[1];
        uint256[3] memory c = fr.ring(0, (nextTick - 1) % H);
        uint256 qHand = (c[2] >> 192) & 0xffff;
        uint256 qCp = (c[2] >> 208) & 0xffff;
        assertEq(qCp, _q15(int256(u) + tC));
        uint256 rule = _q15(int256(u) + 167_772);
        assertEq(qHand, qCp > rule ? qCp : rule, "max(CP*, u + b)");
        (uint256[6] memory W,,) = fr.weights();
        _run(H + 2, 5);
        (uint256[6] memory W2,,) = fr.weights();
        assertEq(keccak256(abi.encode(W)), keccak256(abi.encode(W2)), "no training in BASELINE");
        assertEq(fr.slotState(0).x[0], 0, "no reservoir");
        assertEq(fr.tier().tier, FR.TIER_CLOSED, "no tiers");
        assertGt(fr.scores().nLabels, 0, "CP* and the hand rule are still scored");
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
        ForesightReactive saved = fr;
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
        saved;
    }

    function _hopBTo(ForesightReactive t, uint64 tick) internal {
        _deliverTo(t, _rec(LASNA, address(t), FR.TICK_CONTINUE, tick, 1, 0, ""));
    }
}
