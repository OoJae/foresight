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
contract FullLoopTest is LabStack {
    uint8 internal constant STATUS_EXECUTED = 0;
    uint8 internal constant STATUS_NOOP = 1;

    function setUp() public {
        // FR-LAB with H = 4 and a relaxed gate, so CALIBRATED opens after a test-sized warm-up (8 blocks of 64
        // labels). The gate itself is tested in test/reactive/Score.t.sol; this suite tests the loop around it.
        _deployStack(_handConfig(false, 4, true));
        _openHand();
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  FR-LAB                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev Plays hand ticks (a borrow or repay frame every few ticks, so the event path runs too) until FR-LAB's
    /// tier changes. The captured logs and returned callbacks are those of the tick on which it changed.
    function _warmLabUntilTierChange(uint8 from) internal returns (CallbackResult[] memory r, uint256 ticks) {
        for (ticks = 1; ticks <= 260; ++ticks) {
            if (ticks % 5 == 0) {
                if (ticks % 10 == 0) _handRepay(ticks % 3, 4e18, 30);
                else _handBorrow(ticks % 3, 4e18, 30);
            }
            r = _handTick();
            if (frLab.tier().tier != from) return (r, ticks);
        }
        revert("FR-LAB tier never changed");
    }

    /// The whole loop for FR-LAB (the neural network) and vault B, on the tick where its gate opens.
    function test_fullLoop_frLab_tierChange_publishAckPokeRebalance() public {
        (CallbackResult[] memory r, uint256 ticks) = _warmLabUntilTierChange(FR.TIER_CLOSED);
        assertEq(frLab.tier().tier, FR.TIER_CALIBRATED, "the gate opened (TRIM)");
        console2.log("FR-LAB CALIBRATED after ticks:", ticks);

        // 1. TierChanged -> PublishRequested (hop C) -> setForecast delivered to the store, rvmId = FR-LAB.
        uint256 iTier = _indexOf(address(frLab), I.TierChanged.selector, 0);
        uint256 iReq = _indexOf(address(frLab), I.PublishRequested.selector, iTier);
        assertLt(iTier, type(uint256).max, "TierChanged");
        assertLt(iReq, type(uint256).max, "publish after the tier change");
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
        assertEq(tag, frLab.weightsHash(), "modelTag = the weights that made the forecast");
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

    /// FR-BASE (CP* + the Aave hand rule, no tiers) publishes with the gate open from its first forecast: the same
    /// ack-gated poke reaches RR-D and vault D's PREPOSITION-capable strategy.
    function test_fullLoop_frBase_firstForecastPokesRrD() public {
        CallbackResult[] memory r = _handTick();
        uint64 epoch = _pub(frBase).epoch;
        assertEq(epoch, 1);

        CallbackResult memory toStore = _fromTo(r, address(frBase), address(store));
        assertTrue(toStore.success);
        assertEq(_arg0(toStore.payload), address(frBase), "rvmId = FR-BASE");
        (IForecastStore.SourceState memory h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        assertEq(h.epoch, epoch);
        assertEq(h.flags, T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION | uint8(T.KIND_TAPE << T.KIND_SHIFT));

        _assertEmitted(address(frBase), I.RRPoked.selector);
        CallbackResult memory toAlloc = _fromTo(r, address(rrD), address(allocD));
        assertTrue(toAlloc.success);
        assertEq(_arg0(toAlloc.payload), address(rrD), "rvmId = RR-D");
        uint8[] memory st = _rebalanceStatuses(address(allocD), address(vaults[ARM_D]));
        assertEq(st.length, 1);
        assertTrue(st[0] == STATUS_EXECUTED || st[0] == STATUS_NOOP);
        _assertEmitted(address(frBase), I.RebalanceObserved.selector);

        (,, ForesightStrategy.Trace memory tr,) = strategy.explainVault(allocD, address(vaults[ARM_D]));
        assertTrue(tr.preposition, "D may pre-position (rule-based arm)");
        assertEq(tr.header.epoch, epoch);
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
