// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";
import { CallbackResult } from "reactive-test-lib/ReactiveTest.sol";

import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";

import { IForecastStore, ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";

import { LabStack } from "./helpers/LabStack.sol";

/// @notice The full lab loop on reactive-test-lib (omni branch), through the real Omni system contract and a callback
/// proxy with the live Base parameters (spec sections 3, 5.3-5.5, 10 "End-to-end"):
///
///   TapeDriver logs (Base Sepolia) -> FR react (Lasna; split hops A, B, C) -> setForecast callback -> ForecastStore
///   -> ForecastAck -> FR react -> synchronous poke of the team RR that FR owns, inside that same reactive
///   transaction -> rebalance callback -> team ReactiveAllocator -> ForesightStrategy (wrapping the team's Equalize)
///   -> Vault V2 -> RebalanceProcessed -> RR ack and FR RebalanceObserved.
///
/// Every callback's rvmId is checked: the store accepts only FR-LAB / FR-BASE, each allocator only its own RR.
///
/// v1.2 (spec-v1.2 7.1, 3.7, D12): every tick runs in three hops through the engine (A commits, B scores, sets the tier
/// and publishes, C learns), so the publish carries the wHash of the W that committed its q90s, read before the tick's
/// hop C. FR-BASE runs the same gate as FR-LAB: CLOSED, it sends status publishes that never poke; CALIBRATED, its
/// publishes poke RR-D, and vault D stays TRIM-only (D never becomes EARNED, den = 0). The arm-E loop (FR-E TRIGGER
/// poking RR-E while CLOSED) is in TriggerArm.t.sol.
contract FullLoopTest is LabStack {
    uint8 internal constant STATUS_EXECUTED = 0;
    uint8 internal constant STATUS_NOOP = 1;

    function setUp() public {
        // FR-LAB with H = 4 and a relaxed gate (on every instance, so FR-BASE's too), so CALIBRATED opens after a
        // test-sized warm-up (8 blocks of 64 labels). The gate itself is tested in test/reactive/{TierRule,Score,
        // GateTiming}.t.sol; this suite tests the loop around it.
        _deployStack(_handConfig(false, 4, true));
        _openHand();
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  FR-LAB                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev Plays hand ticks (a borrow or repay frame every few ticks, so the event path runs too) until `fr`'s tier
    /// changes. The captured logs and returned callbacks are those of the tick on which it changed; `wBefore` is
    /// `fr`'s weightsHash read just before that tick (so before its hop C).
    function _warmUntilTierChange(ForesightReactive fr, uint8 from)
        internal
        returns (CallbackResult[] memory r, uint256 ticks, bytes32 wBefore)
    {
        for (ticks = 1; ticks <= 260; ++ticks) {
            if (ticks % 5 == 0) {
                if (ticks % 10 == 0) _handRepay(ticks % 3, 4e18, 30);
                else _handBorrow(ticks % 3, 4e18, 30);
            }
            wBefore = fr.weightsHash();
            r = _handTick();
            if (fr.tier().tier != from) return (r, ticks, wBefore);
        }
        revert("tier never changed");
    }

    /// The whole loop for FR-LAB (the neural network) and vault B, on the tick where its gate opens, with the tick's
    /// three hops in order.
    function test_fullLoop_frLab_tierChange_publishAckPokeRebalance() public {
        (CallbackResult[] memory r, uint256 ticks, bytes32 wBefore) = _warmUntilTierChange(frLab, FR.TIER_CLOSED);
        assertEq(frLab.tier().tier, FR.TIER_CALIBRATED, "the gate opened (TRIM)");
        console2.log("FR-LAB CALIBRATED after ticks:", ticks);
        uint64 tk = uint64(frLab.core().lastTick);

        // 0. Three hops through the engine (spec-v1.2 7.1): hop A commits and hands T to hop B; hop B scores, changes
        //    the tier, hands the labels to hop C and publishes; hop C learns (TrainStep), after the publish.
        uint256 iCommit = _indexOfTick(address(frLab), I.Committed.selector, tk, 0);
        uint256 iHopB = _indexOfHop(address(frLab), tk, FR.HOP_B, iCommit);
        uint256 iTier = _indexOf(address(frLab), I.TierChanged.selector, iHopB);
        uint256 iHopC = _indexOfHop(address(frLab), tk, FR.HOP_LEARN, iTier);
        uint256 iReq = _indexOf(address(frLab), I.PublishRequested.selector, iTier);
        uint256 iTrain = _indexOfTick(address(frLab), I.TrainStep.selector, tk, iHopC);
        assertLt(iCommit, type(uint256).max, "hop A: Committed(T)");
        assertLt(iHopB, type(uint256).max, "hop A hands T to hop B (TickContinue HOP_B)");
        assertLt(iTier, type(uint256).max, "hop B: TierChanged");
        assertLt(iHopC, type(uint256).max, "hop B hands the labels to hop C (TickContinue HOP_LEARN)");
        assertLt(iReq, type(uint256).max, "hop B: the publish after the tier change");
        assertLt(iTrain, type(uint256).max, "hop C: TrainStep(T)");
        assertLt(iReq, iTrain, "the publish goes out in hop B, before hop C learns");
        assertEq(_countTick(address(frLab), I.Committed.selector, tk), 1, "one hop A");
        assertEq(_countHop(address(frLab), tk, FR.HOP_B), 1, "one hop B");
        assertEq(_countHop(address(frLab), tk, FR.HOP_LEARN), 1, "one hop C");
        assertEq(_countEmitted(address(frLab), I.PublishRequested.selector), 1, "one publish");
        assertEq(frLab.core().pendingB, 0, "the tick is complete");

        // 1. TierChanged -> PublishRequested (hop B) -> setForecast delivered to the store, rvmId = FR-LAB.
        CallbackResult memory toStore = _fromTo(r, address(frLab), address(store));
        assertTrue(toStore.success, "setForecast delivered");
        assertEq(_arg0(toStore.payload), address(frLab), "rvmId injected = FR-LAB");
        assertEq(toStore.gasLimit, PUBLISH_GAS);

        // 2. ForecastAck (Stored, gate open) -> FR-LAB AckReceived -> the poke inside the same reactive transaction.
        uint64 epoch = _pub(frLab).epoch;
        (bool found, Vm.Log memory ack) = _ackFor(address(frLab), epoch);
        assertTrue(found, "ForecastAck for FR-LAB's epoch");
        (uint8 status,, uint8 flags, bytes32 tag,) =
            abi.decode(ack.data, (uint8, uint64, uint8, bytes32, IForecastStore.MarketState[]));
        assertEq(status, T.STATUS_STORED);
        assertTrue(flags & T.FLAG_GATE_OPEN != 0, "gate open");
        assertEq(flags & T.FLAG_PREPOSITION, 0, "CALIBRATED is TRIM only");
        // spec-v1.2 3.5, 7.1: the q90s were committed by the W of before this tick's hop C, and the tag names it.
        assertEq(tag, wBefore, "modelTag = the weights that made the forecast (read before hop C)");
        (, bytes32 trained) = abi.decode(_recordedLogs()[iTrain].data, (uint8, bytes32));
        assertEq(trained, frLab.weightsHash(), "hop C's TrainStep names the W after learning");
        assertTrue(trained != wBefore, "hop C changed W after the publish");
        uint256 iAck = _indexOf(address(frLab), I.AckReceived.selector, iReq);
        uint256 iRun = _indexOf(address(rrB), ReallocationReactive.RebalanceRequested.selector, iAck);
        uint256 iPoked = _indexOf(address(frLab), I.RRPoked.selector, iAck);
        assertLt(iAck, iRun, "ack first");
        assertLt(iRun, iPoked, "RR-B sent its callback from inside FR-LAB's react()");
        // One reactive transaction: [CallbackRequest (system, sender RR-B), RebalanceRequested (RR-B), RRPoked (FR-LAB)].
        assertEq(iPoked, iRun + 1, "RRPoked right after RR-B's request");
        Vm.Log memory req = _recordedLogs()[iRun - 1];
        assertEq(req.topics[0], TOPIC_CALLBACK_REQUEST, "the system contract's CallbackRequest");
        assertEq(address(uint160(uint256(req.topics[2]))), address(rrB), "requested by RR-B (nested in FR-LAB's react)");

        // 3. rebalance delivered to allocator B with rvmId = RR-B (not FR-LAB): the nested callback's sender is the
        //    inner reactive contract, as on Lasna (spec section 1, S0.2).
        CallbackResult memory toAlloc = _fromTo(r, address(rrB), address(allocB));
        assertTrue(toAlloc.success, "rebalance delivered");
        assertEq(_arg0(toAlloc.payload), address(rrB), "rvmId injected = RR-B");
        assertEq(toAlloc.gasLimit, RR_CALLBACK_GAS);
        assertEq(allocB.reactiveSender(), address(rrB));

        // 4. RebalanceProcessed (ForesightStrategy ran) -> RR-B ack, FR-LAB RebalanceObserved.
        uint8[] memory st = _rebalanceStatuses(address(allocB), address(vaults[ARM_B]));
        assertEq(st.length, 1, "one run");
        assertTrue(st[0] == STATUS_EXECUTED || st[0] == STATUS_NOOP, "executed or no-op");
        _assertEmitted(address(rrB), ReallocationReactive.AckReceived.selector);
        _assertEmitted(address(frLab), I.RebalanceObserved.selector);
        ReallocationReactive.VaultState memory s = _rrState(rrB, ARM_B);
        assertEq(s.inFlight, 0, "RR-B's loop closed");
        assertEq(s.failures, 0);

        // 5. The store holds FR-LAB's forecast and the strategy reads it for vault B.
        (IForecastStore.SourceState memory h, uint64[] memory q) = store.getMany(address(frLab), _cloneIds(ARM_B));
        assertEq(h.epoch, epoch);
        assertGe(h.validUntil, block.timestamp);
        for (uint256 i; i < 3; ++i) {
            assertGt(q[i], 0, "a q90 per market");
        }
        (,, ForesightStrategy.Trace memory tr,) = strategy.explainVault(allocB, address(vaults[ARM_B]));
        assertEq(tr.header.epoch, epoch, "strategy reads the stored forecast");
        assertTrue(uint8(tr.outcome) >= uint8(ForesightStrategy.Outcome.NoNeed), "forecast in force (not a fail-safe)");
        assertFalse(tr.preposition, "TRIM only");
    }

    /// FR-LAB stays CLOSED during most of the warm-up: its status publishes are never material, so they never poke.
    function test_fullLoop_frLab_closedStatusPublishesNeverPoke() public {
        _handTicks(3);
        assertEq(frLab.tier().tier, FR.TIER_CLOSED);
        assertGt(_pub(frLab).epoch, 0, "status publishes went out");
        (IForecastStore.SourceState memory h,) = store.getMany(address(frLab), _cloneIds(ARM_B));
        assertEq(h.flags & T.FLAG_GATE_OPEN, 0, "gate closed on Base");
        assertEq(_rrState(rrB, ARM_B).sentAt, 0, "RR-B never poked");
        (,, ForesightStrategy.Trace memory tr,) = strategy.explainVault(allocB, address(vaults[ARM_B]));
        assertEq(uint8(tr.outcome), uint8(ForesightStrategy.Outcome.GateClosed), "vault B runs the bot plan");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  FR-BASE                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// v1.2 (D12): FR-BASE (CP1, the Aave hand rule disabled) runs FR-LAB's gate. Its first forecast is a CLOSED status
    /// publish (gateOpen = 0, no PREPOSITION) that never pokes RR-D; vault D runs the bot plan. (v1.1 published it as
    /// EARNED and poked from the first forecast; that override is deleted.)
    function test_fullLoop_frBase_closedFirstForecast_isAStatusPublishThatNeverPokes() public {
        CallbackResult[] memory r = _handTick();
        uint64 epoch = _pub(frBase).epoch;
        assertEq(epoch, 1);
        assertEq(frBase.tier().tier, FR.TIER_CLOSED);

        CallbackResult memory toStore = _fromTo(r, address(frBase), address(store));
        assertTrue(toStore.success);
        assertEq(_arg0(toStore.payload), address(frBase), "rvmId = FR-BASE");
        (IForecastStore.SourceState memory h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        assertEq(h.epoch, epoch);
        assertEq(h.flags, uint8(T.KIND_TAPE << T.KIND_SHIFT), "a status publish: gate closed, no PREPOSITION");

        _assertEmitted(address(frBase), I.AckReceived.selector);
        _assertNotEmitted(address(frBase), I.RRPoked.selector);
        _assertNotEmitted(address(frBase), I.RRPokeSkipped.selector);
        assertEq(_rrState(rrD, ARM_D).sentAt, 0, "RR-D never poked");
        assertEq(_rebalanceStatuses(address(allocD), address(vaults[ARM_D])).length, 0, "vault D did not run");
        (,, ForesightStrategy.Trace memory tr,) = strategy.explainVault(allocD, address(vaults[ARM_D]));
        assertEq(uint8(tr.outcome), uint8(ForesightStrategy.Outcome.GateClosed), "vault D runs the bot plan");
    }

    /// The whole loop for FR-BASE (the tuned rule) and vault D, on the tick where its gate opens: the same ack-gated
    /// poke reaches RR-D and vault D's strategy, which reads the forecast TRIM-only (D never becomes EARNED).
    function test_fullLoop_frBase_tierChange_publishAckPokeRebalance_trimOnly() public {
        (CallbackResult[] memory r,,) = _warmUntilTierChange(frBase, FR.TIER_CLOSED);
        assertEq(frBase.tier().tier, FR.TIER_CALIBRATED, "FR-BASE's gate opened (TRIM)");
        uint256 iTier = _indexOf(address(frBase), I.TierChanged.selector, 0);
        uint256 iReq = _indexOf(address(frBase), I.PublishRequested.selector, iTier);
        assertLt(iReq, type(uint256).max, "publish after the tier change");

        CallbackResult memory toStore = _fromTo(r, address(frBase), address(store));
        assertTrue(toStore.success);
        assertEq(_arg0(toStore.payload), address(frBase), "rvmId = FR-BASE");
        uint64 epoch = _pub(frBase).epoch;
        (IForecastStore.SourceState memory h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        assertEq(h.epoch, epoch);
        assertEq(h.flags, uint8(T.FLAG_GATE_OPEN | (T.KIND_TAPE << T.KIND_SHIFT)), "gate open, TRIM only");

        _assertEmitted(address(frBase), I.RRPoked.selector);
        CallbackResult memory toAlloc = _fromTo(r, address(rrD), address(allocD));
        assertTrue(toAlloc.success);
        assertEq(_arg0(toAlloc.payload), address(rrD), "rvmId = RR-D");
        uint8[] memory st = _rebalanceStatuses(address(allocD), address(vaults[ARM_D]));
        assertEq(st.length, 1);
        assertTrue(st[0] == STATUS_EXECUTED || st[0] == STATUS_NOOP);
        _assertEmitted(address(frBase), I.RebalanceObserved.selector);

        (,, ForesightStrategy.Trace memory tr,) = strategy.explainVault(allocD, address(vaults[ARM_D]));
        assertEq(tr.header.epoch, epoch, "strategy reads FR-BASE's stored forecast");
        assertTrue(uint8(tr.outcome) >= uint8(ForesightStrategy.Outcome.NoNeed), "forecast in force (not a fail-safe)");
        assertFalse(tr.preposition, "D is TRIM-only (den = 0: never EARNED)");
        assertTrue(frBase.tier().tier != FR.TIER_EARNED);
    }

    /// A callback is accepted only with the right rvmId: the store rejects an unknown source at authentication, and
    /// each allocator rejects any RR but its own (both revert, so the proxy reports CallbackFailure and no ack).
    function test_fullLoop_callbacksAuthenticateTheirSender() public {
        _handTick();
        // FR-BASE's publish payload, replayed with FR-LAB's rvmId into allocator D's slot: refused.
        assertFalse(store.isSource(address(rrD)));
        bytes memory forged = abi.encodeWithSignature("rebalance(address,address,uint64)", address(rrB), address(vaults[ARM_D]), 1);
        uint256 epochBefore = _pub(frBase).epoch;
        (bool ok,) = _deliverByHand(address(allocD), forged, 3_000_000);
        assertTrue(ok, "the proxy swallows the failure");
        _settle();
        _assertNotEmitted(address(allocD), TOPIC_REBALANCE_PROCESSED);
        // And a store write in the name of RR-D (not a source): no ack, nothing stored.
        bytes memory forgedStore = abi.encodeWithSignature(
            "setForecast(address,uint64,uint32,uint8,bytes32[],uint64[],bytes32)",
            address(rrD),
            uint64(99),
            uint32(600),
            T.FLAG_GATE_OPEN,
            _cloneIds(ARM_D),
            new uint64[](3),
            bytes32(0)
        );
        _deliverByHand(address(store), forgedStore, 600_000);
        _settle();
        _assertNotEmitted(address(store), TOPIC_FORECAST_ACK);
        assertEq(_pub(frBase).epoch, epochBefore);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                          WIRING AND CONTROL ARMS                                           */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// The runbook's end state (spec section 10): one team RR and allocator per steering arm, RR-AC frozen behind the
    /// lock, Equalize for A, STATIC for C2, FORECAST for B (FR-LAB) and D (FR-BASE), team defaults everywhere.
    function test_wiring_matchesTheRunbook() public view {
        // v1.2: split mode subscribes each FR to its own TickContinue (topic0 FR.TICK_CONTINUE_V12).
        _assertSubscribedToTickContinue(frLab);
        _assertSubscribedToTickContinue(frBase);
        assertEq(rrAC.owner(), address(lock), "RR-AC owned by RevivableLock");
        assertEq(rrB.owner(), address(frLab), "RR-B owned by FR-LAB");
        assertEq(rrD.owner(), address(frBase), "RR-D owned by FR-BASE");
        assertEq(allocAC.reactiveSender(), address(rrAC));
        assertEq(allocB.reactiveSender(), address(rrB));
        assertEq(allocD.reactiveSender(), address(rrD));
        assertEq(rrAC.allocatorOf(BASE_SEPOLIA), address(allocAC));
        assertEq(rrB.allocatorOf(BASE_SEPOLIA), address(allocB));
        assertEq(rrD.allocatorOf(BASE_SEPOLIA), address(allocD));

        ReactiveAllocator.VaultConfig memory a = allocAC.vaultConfig(address(vaults[ARM_A]));
        assertEq(address(a.settings.strategy), address(equalize), "A: the team's Equalize");
        ReactiveAllocator.VaultConfig memory c2 = allocAC.vaultConfig(address(vaults[ARM_C2]));
        assertEq(address(c2.settings.strategy), address(strategy));
        assertEq(uint8(strategy.decodeParams(c2.settings.params).mode), uint8(ForesightStrategy.Mode.STATIC));
        ReactiveAllocator.VaultConfig memory b = allocB.vaultConfig(address(vaults[ARM_B]));
        ForesightStrategy.Params memory pb = strategy.decodeParams(b.settings.params);
        assertEq(pb.source, address(frLab));
        assertEq(pb.floorBps, FLOOR_BPS);
        ReactiveAllocator.VaultConfig memory d = allocD.vaultConfig(address(vaults[ARM_D]));
        assertEq(strategy.decodeParams(d.settings.params).source, address(frBase));
        for (uint256 j; j < 4; ++j) {
            ReactiveAllocator.VaultConfig memory v =
                (j < 2 ? allocAC : j == 2 ? allocB : allocD).vaultConfig(address(vaults[j]));
            assertEq(v.settings.cooldown, COOLDOWN);
            assertEq(v.settings.maxMoveBps, MAX_MOVE_BPS);
            assertEq(v.settings.liquidityReserveBps, RESERVE_BPS);
            assertEq(v.settings.depositHeadroomBps, HEADROOM_BPS);
            assertFalse(vaults[j].isAllocator(allocator), "the fixture's helper allocator was removed");
        }
        (ReallocationReactive.VaultParams memory p,,) = rrB.vaultInfo(BASE_SEPOLIA, address(vaults[ARM_B]));
        assertEq(p.minGapBlocks, 665);
        assertEq(p.ackTimeoutBlocks, 1847);
        assertEq(p.heartbeatBlocks, 15_956);
        assertEq(p.maxAttempts, 3);
        assertEq(p.callbackGasLimit, 3_000_000);
        assertEq(p.minFlowAssets, 0.5e18);
    }

    /// FR pokes only its own RR. The control arms (A, C2) run on the team's own triggers: a vault flow above
    /// minFlowAssets makes RR-AC run vault A through allocator AC and Equalize, untouched by either FR.
    function test_controlArms_runOnlyOnTheTeamsTriggers() public {
        _handTicks(3);
        assertEq(_rrState(rrAC, ARM_A).sentAt, 0, "no Foresight trigger reaches RR-AC");
        assertEq(_rrState(rrAC, ARM_C2).sentAt, 0);

        // A depositor flow into vault A (the lab's operator may hold tWETH).
        vm.startPrank(operator);
        tWETH.mint(operator, 1e18);
        tWETH.approve(address(vaults[ARM_A]), 1e18);
        vaults[ARM_A].deposit(1e18, operator);
        vm.stopPrank();
        CallbackResult[] memory r = _settle();
        CallbackResult memory toAlloc = _fromTo(r, address(rrAC), address(allocAC));
        assertTrue(toAlloc.success, "RR-AC ran vault A");
        assertEq(_arg0(toAlloc.payload), address(rrAC));
        assertEq(_rebalanceStatuses(address(allocAC), address(vaults[ARM_A])).length, 1);
        assertEq(_rrState(rrAC, ARM_C2).sentAt, 0, "C2 untouched");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 HELPERS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _fromTo(CallbackResult[] memory rs, address sender, address recipient)
        internal
        pure
        returns (CallbackResult memory r)
    {
        for (uint256 i; i < rs.length; ++i) {
            if (rs[i].sender == sender && rs[i].recipient == recipient) return rs[i];
        }
        revert("no such callback");
    }

    function _assertSubscribedToTickContinue(ForesightReactive fr) internal view {
        I.Filter[] memory fs = fr.filters();
        bool found;
        for (uint256 i; i < fs.length; ++i) {
            if (fs[i].contract_ == address(fr) && fs[i].topic0 == FR.TICK_CONTINUE_V12) found = true;
        }
        assertTrue(found, "subscribed to its own v1.2 TickContinue");
        assertTrue(fr.core().flags & FR.F_SPLIT != 0, "split mode");
    }

    /// @dev Index of the first captured log of `emitter` with `topic0` and topic1 = `tick`, at or after `from`.
    function _indexOfTick(address emitter, bytes32 topic0, uint64 tick, uint256 from) internal view returns (uint256) {
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i = from; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (l.emitter == emitter && l.topics.length > 1 && l.topics[0] == topic0 && uint256(l.topics[1]) == tick) {
                return i;
            }
        }
        return type(uint256).max;
    }

    /// @dev Index of `emitter`'s TickContinue(tick, hop) (matched by topic0, spec-v1.2 7.8), at or after `from`.
    function _indexOfHop(address emitter, uint64 tick, uint8 hop, uint256 from) internal view returns (uint256) {
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i = from; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (
                l.emitter == emitter && l.topics.length == 3 && l.topics[0] == bytes32(FR.TICK_CONTINUE_V12)
                    && uint256(l.topics[1]) == tick && uint256(l.topics[2]) == hop
            ) return i;
        }
        return type(uint256).max;
    }

    function _countTick(address emitter, bytes32 topic0, uint64 tick) internal view returns (uint256 n) {
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (l.emitter == emitter && l.topics.length > 1 && l.topics[0] == topic0 && uint256(l.topics[1]) == tick) {
                ++n;
            }
        }
    }

    function _countHop(address emitter, uint64 tick, uint8 hop) internal view returns (uint256 n) {
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (
                l.emitter == emitter && l.topics.length == 3 && l.topics[0] == bytes32(FR.TICK_CONTINUE_V12)
                    && uint256(l.topics[1]) == tick && uint256(l.topics[2]) == hop
            ) ++n;
        }
    }

    function _ackFor(address rc, uint64 epoch) internal view returns (bool, Vm.Log memory) {
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (
                l.emitter == address(store) && l.topics.length == 3 && l.topics[0] == TOPIC_FORECAST_ACK
                    && address(uint160(uint256(l.topics[1]))) == rc && uint256(l.topics[2]) == epoch
            ) return (true, l);
        }
        Vm.Log memory none;
        return (false, none);
    }
}
