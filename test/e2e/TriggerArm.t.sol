// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { CallbackResult } from "reactive-test-lib/ReactiveTest.sol";

import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";

import { IForecastStore, ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";

import { LabStack } from "./helpers/LabStack.sol";

/// @notice Arm E end to end (spec-v1.2 D14, 4.1, 6, 8; build plan P5 L1): slot 1 holds FR-E (TRIGGER: CP1, no gate),
/// which owns RR-E; vault E is registered on the team's Equalize under allocator E, so FR-E's publishes are inert for
/// it and only FR-E's ack-gated poke differs from arm A. Deployed as the lab deploys it: parameters from
/// deploy/fr-params.json, `setKind(3, true)`, `lockConfig` last.
/// - FR-E pokes RR-E while CLOSED, on a material move (>= 2 pp of the store value against the last publish) and its
///   Stored ack; the publish carries gateOpen = 0;
/// - vault E runs the team's Equalize, through RR-E and allocator E, with rvmIds checked;
/// - FR-E never emits TierChanged, and its status heartbeats never poke.
contract TriggerArmTest is LabStack {
    uint8 internal constant STATUS_EXECUTED = 0;
    uint8 internal constant STATUS_NOOP = 1;

    function setUp() public {
        StackConfig memory c = _handConfig(false, 0, false);
        c.armE = true;
        c.kind = T.KIND_TAPE_TEST;
        c.lock = true;
        _deployStack(c);
        _openHand();
    }

    /// FR-E's first forecast is material (a move from no publish): published with gateOpen = 0 while CLOSED, stored,
    /// acked; the ack pokes RR-E inside FR-E's react(); RR-E's rebalance runs vault E through allocator E and the
    /// team's Equalize; RR-E acks and FR-E observes the run.
    function test_frE_pokesRrE_whileClosed_vaultERunsTheTeamEqualize() public {
        CallbackResult[] memory r = _handTick();
        assertEq(frE.tier().tier, FR.TIER_CLOSED, "CLOSED");
        uint64 epoch = _pub(frE).epoch;
        assertEq(epoch, 1);

        (bool req, Vm.Log memory pr) = _findEmitted(address(frE), I.PublishRequested.selector);
        assertTrue(req);
        (uint8 flags,, uint8 trig) = abi.decode(pr.data, (uint8, uint32, uint8));
        assertTrue(trig & FR.P_DELTA != 0, "a delta (material) publish");
        assertEq(flags, uint8(T.KIND_TAPE_TEST << T.KIND_SHIFT), "gateOpen = 0, no PREPOSITION, kind 3");

        CallbackResult memory toStore = _fromTo(r, address(frE), address(store));
        assertTrue(toStore.success);
        assertEq(_arg0(toStore.payload), address(frE), "rvmId = FR-E");
        (IForecastStore.SourceState memory h, uint64[] memory q) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertEq(h.epoch, epoch);
        for (uint256 i; i < 3; ++i) {
            assertGt(q[i], 0);
            assertLe(q[i], 1e18, "the store value is at most 1 (D43)");
        }

        // Ack -> poke (nested in FR-E's react) -> RR-E's callback -> allocator E -> Equalize -> RebalanceProcessed.
        uint256 iAck = _indexOf(address(frE), I.AckReceived.selector, 0);
        uint256 iRun = _indexOf(address(rrE), ReallocationReactive.RebalanceRequested.selector, iAck);
        uint256 iPoked = _indexOf(address(frE), I.RRPoked.selector, iAck);
        assertLt(iAck, iRun, "ack first");
        assertEq(iPoked, iRun + 1, "RR-E's request from inside FR-E's react(), then RRPoked");
        CallbackResult memory toAlloc = _fromTo(r, address(rrE), address(allocE));
        assertTrue(toAlloc.success, "rebalance delivered");
        assertEq(_arg0(toAlloc.payload), address(rrE), "rvmId = RR-E");
        uint8[] memory st = _rebalanceStatuses(address(allocE), address(vaults[ARM_E]));
        assertEq(st.length, 1, "one run of vault E");
        assertTrue(st[0] == STATUS_EXECUTED || st[0] == STATUS_NOOP);
        _assertEmitted(address(rrE), ReallocationReactive.AckReceived.selector);
        _assertEmitted(address(frE), I.RebalanceObserved.selector);
        assertEq(_rrState(rrE, ARM_E).inFlight, 0, "RR-E's loop closed");

        // No other arm was touched.
        assertEq(_rebalanceStatuses(address(allocAC), address(vaults[ARM_A])).length, 0, "A untouched");
        assertEq(_rrState(rrB, ARM_B).sentAt, 0, "FR-LAB (CLOSED) never pokes");
        assertEq(_rrState(rrD, ARM_D).sentAt, 0, "FR-BASE (CLOSED) never pokes");
    }

    /// The arm-E wiring: FR-E (TRIGGER) owns RR-E; allocator E accepts only RR-E; vault E is registered on the team's
    /// Equalize (not ForesightStrategy), with the team's settings; RR-AC runs vault A alone; FR-E is a store source for
    /// triplet 1's clone ids.
    function test_armE_wiring() public view {
        assertEq(frE.core().mode, FR.MODE_TRIGGER);
        assertEq(rrE.owner(), address(frE), "RR-E owned by FR-E");
        assertEq(allocE.reactiveSender(), address(rrE));
        assertEq(rrE.allocatorOf(BASE_SEPOLIA), address(allocE));
        ReactiveAllocator.VaultConfig memory e = allocE.vaultConfig(address(vaults[ARM_E]));
        assertEq(address(e.settings.strategy), address(equalize), "vault E: the team's Equalize");
        assertEq(keccak256(e.settings.params), keccak256(_equalizeParams()));
        assertEq(e.settings.cooldown, COOLDOWN);
        assertEq(e.settings.maxMoveBps, MAX_MOVE_BPS);
        assertTrue(vaults[ARM_E].isAllocator(address(allocE)));
        assertFalse(vaults[ARM_E].isAllocator(address(allocAC)), "slot 1 is not C2");
        (, ReallocationReactive.VaultState memory s,) = rrAC.vaultInfo(BASE_SEPOLIA, address(vaults[ARM_E]));
        assertEq(s.sentAt, 0);
        assertEq(rrAC.owner(), address(lock));
        assertTrue(store.isSource(address(frE)));
        (ReallocationReactive.VaultParams memory p,,) = rrE.vaultInfo(BASE_SEPOLIA, address(vaults[ARM_E]));
        assertEq(p.minGapBlocks, MIN_GAP, "team defaults");
        assertEq(p.ackTimeoutBlocks, ACK_TIMEOUT);
    }

    /// Over 54 ticks with flows that move L by 5 pp and back (ticks 11 and 22, each past RR-E's min gap since the
    /// last poke), then quiet: FR-E never emits TierChanged and stays CLOSED; every publish has gateOpen = 0; it pokes
    /// on material publishes only, never on the status heartbeat that follows 30 quiet ticks.
    function test_frE_neverEmitsTierChanged_andPokesOnlyOnMaterialMoves() public {
        uint256 materialPubs;
        uint256 statusPubs;
        uint256 pokes;
        for (uint256 i = 1; i <= 54; ++i) {
            if (i == 11) _handBorrow(2, 20e18, 10); // L 0.90 -> 0.95
            if (i == 22) _handRepay(2, 20e18, 10); // and back
            _handTick();
            _assertNotEmitted(address(frE), I.TierChanged.selector);
            assertEq(frE.tier().tier, FR.TIER_CLOSED);
            Vm.Log[] memory logs = _recordedLogs();
            for (uint256 j; j < logs.length; ++j) {
                Vm.Log memory l = logs[j];
                if (l.emitter != address(frE) || l.topics.length == 0) continue;
                if (l.topics[0] == I.PublishRequested.selector) {
                    (uint8 flags,, uint8 trig) = abi.decode(l.data, (uint8, uint32, uint8));
                    assertEq(flags & (T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION), 0, "gateOpen = 0");
                    if (trig & FR.P_DELTA != 0) ++materialPubs;
                    else ++statusPubs;
                } else if (l.topics[0] == I.RRPoked.selector) {
                    ++pokes;
                }
            }
        }
        assertGe(materialPubs, 3, "the first forecast and both 5 pp moves were published as material");
        assertGt(statusPubs, 0, "a status heartbeat went out (30 quiet ticks)");
        assertGe(pokes, 3, "each material publish poked RR-E");
        assertLe(pokes, materialPubs, "never on a status publish");
        _assertNotEmitted(address(frE), I.ReactFailed.selector);
    }

    function _fromTo(CallbackResult[] memory rs, address sender, address recipient)
        internal
        pure
        returns (CallbackResult memory)
    {
        for (uint256 i; i < rs.length; ++i) {
            if (rs[i].sender == sender && rs[i].recipient == recipient) return rs[i];
        }
        revert("no such callback");
    }
}
