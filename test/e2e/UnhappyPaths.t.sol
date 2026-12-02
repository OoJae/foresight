// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { FeeMode, CallbackResult } from "reactive-test-lib/ReactiveTest.sol";
import { OmniConstants } from "reactive-test-lib/OmniConstants.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { CallbackProxy } from "@system/omni/CallbackProxy.sol";

import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { Reallocation } from "@team/interfaces/IReallocationStrategy.sol";

import { IForecastStore, ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { FR, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { Tick } from "../../src/lab/TapeTypes.sol";

import { LabStack } from "./helpers/LabStack.sol";

/// @notice The unhappy paths of the loop (spec section 10, "End-to-end": lost callback, Stale, windDown, Cooldown,
/// skipped poke, debt), end to end on reactive-test-lib (omni branch): the real system contract, a callback proxy with
/// the live Base parameters, the team's unmodified RR and allocator, Foresight's store and strategy.
///
/// A callback "lost in transit" is modelled by taking its recipient out of the library's registry for one cycle: the
/// system contract emits the CallbackRequest, the library drops it at delivery (as a network that never delivers).
contract UnhappyPathsTest is LabStack {
    uint8 internal constant STATUS_EXECUTED = 0;
    uint8 internal constant STATUS_NOOP = 1;
    uint8 internal constant STATUS_COOLDOWN = 2;

    function setUp() public {
        _deployStack(_handConfig(false, 4, true));
        _openHand();
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                           LOST CALLBACK, STALE                                             */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// A publish whose callback never arrives times out after 20 Lasna blocks and is resent under a new epoch at the
    /// next tick; the resend of a material publish keeps its materiality, so its ack still pokes RR-D.
    function test_lostCallback_timesOutAndResendsUnderANewEpoch() public {
        _lose(address(store), true);
        _handTick(); // FR-BASE's first (material) publish is lost
        _lose(address(store), false);
        Pub memory p = _pub(frBase);
        uint64 lost = uint64(p.inFlight);
        assertEq(lost, 1);
        (IForecastStore.SourceState memory h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        assertEq(h.epoch, 0, "nothing reached the store");
        assertEq(_rrState(rrD, ARM_D).sentAt, 0, "no ack, no poke");

        _handTick(); // 74 blocks later: timeout, resend
        (bool timedOut, Vm.Log memory to) = _findEmitted(address(frBase), I.PublishTimedOut.selector);
        assertTrue(timedOut, "PublishTimedOut");
        assertEq(uint256(to.topics[1]), lost);
        p = _pub(frBase);
        assertEq(p.epoch, lost + 1, "resent under a new epoch");
        assertEq(p.inFlight, 0, "and acked");
        (h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        assertEq(h.epoch, lost + 1);
        _assertEmitted(address(frBase), I.RRPoked.selector);
        assertEq(_rebalanceStatuses(address(allocD), address(vaults[ARM_D])).length, 1, "vault D ran");
    }

    /// The lost callback turns up late, after its resend landed: the store acks it Stale (it holds a newer epoch),
    /// FR-BASE records a LateAck and never pokes on it.
    function test_lostCallback_lateDelivery_isAckedStale_andNeverPokes() public {
        _lose(address(store), true);
        _handTick();
        _lose(address(store), false);
        bytes memory late = _payloadOf(address(frBase));
        _handTick(); // resend (epoch 2) lands and pokes
        assertEq(_pub(frBase).epoch, 2);
        uint64 rrSent = _rrState(rrD, ARM_D).sentAt;

        _forward(30);
        (bool ok,) = _deliverByHand(address(store), late, PUBLISH_GAS);
        assertTrue(ok);
        _settle();
        (bool found, Vm.Log memory ack) = _findEmitted(address(store), TOPIC_FORECAST_ACK);
        assertTrue(found);
        (uint8 status,,,,) = abi.decode(ack.data, (uint8, uint64, uint8, bytes32, IForecastStore.MarketState[]));
        assertEq(status, T.STATUS_STALE, "the store already holds epoch 2");
        (bool lateAck, Vm.Log memory la) = _findEmitted(address(frBase), I.LateAck.selector);
        assertTrue(lateAck);
        assertEq(uint256(la.topics[1]), 1);
        _assertNotEmitted(address(frBase), I.RRPoked.selector);
        _assertNotEmitted(address(frBase), I.RRPokeSkipped.selector);
        assertEq(_rrState(rrD, ARM_D).sentAt, rrSent, "RR-D untouched");
        (IForecastStore.SourceState memory h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        assertEq(h.epoch, 2, "the newer forecast stays");
    }

    /// Three timeouts in a row: PublishStalled and a 2^k-tick backoff, while Base-side expiry returns vault D to the
    /// bot plan (Equalize) without any callback.
    function test_threeTimeouts_stall_andBaseExpiryReturnsTheBotPlan() public {
        _handTick(); // epoch 1 stored (TTL 640 s)
        (IForecastStore.SourceState memory h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        assertEq(h.epoch, 1);
        uint64 validUntil = h.validUntil;

        _lose(address(store), true);
        _handBorrow(2, 20e18, 10); // L 0.90 -> 0.95: a material change
        _handTick(); // publish 2: lost
        _handTick(); // timeout 1, resend 3: lost
        _handTick(); // timeout 2, resend 4: lost
        _handTick(); // timeout 3: stalled
        (bool stalled, Vm.Log memory sl) = _findEmitted(address(frBase), I.PublishStalled.selector);
        assertTrue(stalled, "PublishStalled");
        (uint8 timeouts, uint32 backoff) = abi.decode(sl.data, (uint8, uint32));
        assertEq(timeouts, 3);
        assertEq(backoff, 2, "2^(3-2) ticks");
        _assertNotEmitted(address(frBase), I.PublishRequested.selector);

        // Base: the last stored forecast expires on its own clock and the strategy returns Equalize's plan exactly.
        _after(validUntil + 1);
        (Reallocation memory bot, Reallocation memory fs, ForesightStrategy.Trace memory tr,) =
            strategy.explainVault(allocD, address(vaults[ARM_D]));
        assertEq(uint8(tr.outcome), uint8(ForesightStrategy.Outcome.Expired));
        assertEq(keccak256(abi.encode(bot)), keccak256(abi.encode(fs)), "bot plan, unchanged");
        _lose(address(store), false);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 WINDDOWN                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// FR-LAB reaches CALIBRATED, then a TapeTick whose truth disagrees with the replayed logs (a lost log) is an
    /// integrity strike: the gate downgrades to CLOSED and FR-LAB re-sends its last q90 with WIND_DOWN for the rest of
    /// its TTL ("no snap-back"). The ack is material, so RR-B is poked; vault B's strategy then works TRIM-only, and
    /// once the TTL passes it returns the bot plan.
    function test_windDown_afterAnIntegrityStrike_trimOnlyUntilTtlThenBotPlan() public {
        _warmLabToCalibrated();
        // Ten ticks (740 blocks > the 665-block min gap since the tier-change poke). The gate-open heartbeats at
        // TTL/2 keep a live forecast on Base, so there is something to wind down.
        _handTicks(10);
        uint256 lastQ = _lastQ90(frLab);

        // L's truth says 1 WETH more supply than the logs did: |du| = 0.0022 > the 1e-5 drift tolerance.
        Tick memory k = _tickNow(nextTickNo);
        k.truth[7] = _aaveWord(0.02e27, 0.03e27);
        uint256 lw = k.truth[6];
        k.truth[6] = ((lw >> 128) + 1e18) << 128 | (lw & type(uint128).max);
        _step(_noFrames(), _ticks(k), k.tapeTime);
        ++nextTickNo;

        _assertEmitted(address(frLab), I.IntegrityStrike.selector);
        (bool changed, Vm.Log memory tc) = _findEmitted(address(frLab), I.TierChanged.selector);
        assertTrue(changed);
        (uint8 from, uint8 to, uint8 reason,,,) = abi.decode(tc.data, (uint8, uint8, uint8, uint64, uint64, int64));
        assertEq(from, FR.TIER_CALIBRATED);
        assertEq(to, FR.TIER_CLOSED);
        assertEq(reason, FR.R_INTEGRITY);

        (IForecastStore.SourceState memory h, uint64[] memory q) = store.getMany(address(frLab), _cloneIds(ARM_B));
        assertTrue(h.flags & T.FLAG_WIND_DOWN != 0, "WIND_DOWN");
        assertEq(h.flags & T.FLAG_GATE_OPEN, 0, "gate closed");
        for (uint256 i; i < 3; ++i) {
            assertEq(q[i], uint64(lastQ >> (64 * i)), "the last q90 stays in force");
        }
        assertLe(h.validUntil, block.timestamp + 640, "only for the rest of its TTL");
        _assertEmitted(address(frLab), I.RRPoked.selector);
        assertEq(_rebalanceStatuses(address(allocB), address(vaults[ARM_B])).length, 1, "vault B ran under wind-down");

        (,, ForesightStrategy.Trace memory tr,) = strategy.explainVault(allocB, address(vaults[ARM_B]));
        assertTrue(uint8(tr.outcome) >= uint8(ForesightStrategy.Outcome.NoNeed), "wind-down forecast honoured");
        assertFalse(tr.preposition, "TRIM only");

        _after(h.validUntil + 1);
        Reallocation memory bot;
        Reallocation memory fs;
        (bot, fs, tr,) = strategy.explainVault(allocB, address(vaults[ARM_B]));
        assertEq(uint8(tr.outcome), uint8(ForesightStrategy.Outcome.Expired));
        assertEq(keccak256(abi.encode(bot)), keccak256(abi.encode(fs)), "then the bot plan");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                              COOLDOWN, SKIPS                                               */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// The curator runs vault D by hand; FR-BASE's poke lands inside the allocator's 600 s cooldown. RR-D receives
    /// Cooldown, keeps the vault dirty, and its own Cron1000 tick resends once its min gap (665 blocks = 720 s) has
    /// passed. FR-BASE observes both runs.
    function test_cooldown_pokeInsideTheAllocatorCooldown_rrResendsAfterMinGap() public {
        _now(HAND_T0 + 40);
        vm.prank(curator);
        allocD.poke(address(vaults[ARM_D])); // a manual run: request id 0, ignored by RR-D
        _settle();

        _handTick(); // FR-BASE's first material publish -> poke -> RR-D -> allocator: Cooldown
        uint8[] memory st = _rebalanceStatuses(address(allocD), address(vaults[ARM_D]));
        assertEq(st.length, 1);
        assertEq(st[0], STATUS_COOLDOWN, "inside the allocator's cooldown");
        ReallocationReactive.VaultState memory s = _rrState(rrD, ARM_D);
        assertEq(s.inFlight, 0);
        assertTrue(s.dirty, "RR-D will retry");
        assertEq(s.failures, 0, "Cooldown is not a failure");
        (bool seen, Vm.Log memory ob) = _findEmitted(address(frBase), I.RebalanceObserved.selector);
        assertTrue(seen);
        (uint8 obStatus,) = abi.decode(ob.data, (uint8, uint256));
        assertEq(obStatus, STATUS_COOLDOWN);

        // RR-D's own retry: the first Cron1000 tick at or after sentAt + minGap.
        uint256 due = uint256(s.sentAt) + MIN_GAP;
        _forward(due + 1000 - due % 1000 - vm.getBlockNumber());
        _settle();
        st = _rebalanceStatuses(address(allocD), address(vaults[ARM_D]));
        assertEq(st.length, 1, "RR-D resent from its cron tick");
        assertTrue(st[0] == STATUS_EXECUTED || st[0] == STATUS_NOOP);
        assertFalse(_rrState(rrD, ARM_D).dirty);
    }

    /// A material ack within RR-D's min gap is skipped (MIN_GAP), and one while RR-D has a request in flight is
    /// skipped (IN_FLIGHT): RR-D's own state is never touched, so its timeout and retry still run.
    function test_skippedPoke_minGapAndInFlight_rrStateUntouched() public {
        _handTick(); // poke 1: RR-D runs vault D
        ReallocationReactive.VaultState memory s1 = _rrState(rrD, ARM_D);
        assertGt(s1.sentAt, 0);

        _handBorrow(2, 20e18, 10); // L 0.90 -> 0.95
        _handTick();
        (bool skipped, Vm.Log memory sk) = _findEmitted(address(frBase), I.RRPokeSkipped.selector);
        assertTrue(skipped, "material ack inside the min gap");
        assertEq(abi.decode(sk.data, (uint8)), FR.SKIP_MIN_GAP);
        assertEq(_rrState(rrD, ARM_D).sentAt, s1.sentAt, "RR-D untouched");

        // Past the min gap; RR-D's next callback is lost, so it stays in flight.
        _handTicks(10);
        _lose(address(allocD), true);
        _handRepay(2, 20e18, 10); // back to 0.90: material again
        _handTick();
        _lose(address(allocD), false);
        _assertEmitted(address(frBase), I.RRPoked.selector);
        ReallocationReactive.VaultState memory s2 = _rrState(rrD, ARM_D);
        assertGt(s2.inFlight, 0, "RR-D's callback is lost in transit");

        _handBorrow(2, 20e18, 10);
        _handTick();
        (skipped, sk) = _findEmitted(address(frBase), I.RRPokeSkipped.selector);
        assertTrue(skipped);
        assertEq(abi.decode(sk.data, (uint8)), FR.SKIP_IN_FLIGHT);
        assertEq(_rrState(rrD, ARM_D).inFlight, s2.inFlight, "still RR-D's own request");

        // The team's own recovery: ackTimeout on a cron tick, then a resend that lands.
        uint256 due = uint256(s2.sentAt) + ACK_TIMEOUT;
        _forward(due + 1000 - due % 1000 - vm.getBlockNumber());
        _settle();
        _assertEmitted(address(rrD), ReallocationReactive.RequestTimedOut.selector);
        assertEq(_rrState(rrD, ARM_D).inFlight, 0, "resent and acked");
        assertEq(_rebalanceStatuses(address(allocD), address(vaults[ARM_D])).length, 1);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                   DEBT                                                     */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// Metered fees. FR-BASE runs out of REACT: its reaction is charged, the charge fails, the system contract records
    /// the debt and deactivates its subscriptions, so it stops reacting. Base-side expiry returns vault D to the bot
    /// plan. Funding it and `coverDebt()` (anyone) settle the debt; it reacts again from the next tick.
    function test_debt_frBaseInDebt_stopsReacting_vaultFallsBack_coverDebtResumes() public {
        _handTick();
        (IForecastStore.SourceState memory h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        uint64 validUntil = h.validUntil;

        fees = FeeMode.Metered;
        vm.txGasPrice(100 gwei); // Reactive's base fee
        vm.deal(address(frBase), 0);
        _handTick();
        IPayable sys = IPayable(payable(OmniConstants.SYSTEM_ADDR));
        uint256 debt = sys.debt(address(frBase));
        assertGt(debt, 0, "in debt");
        uint32 stuckAt = frBase.core().lastTick;
        _handTicks(9); // 12 minutes: past the stored forecast's TTL
        assertEq(frBase.core().lastTick, stuckAt, "no reactions while in debt");
        assertEq(sys.debt(address(frBase)), debt, "and no further charges");

        _after(validUntil + 1);
        (,, ForesightStrategy.Trace memory tr,) = strategy.explainVault(allocD, address(vaults[ARM_D]));
        assertEq(uint8(tr.outcome), uint8(ForesightStrategy.Outcome.Expired), "vault D back on the bot plan");

        vm.deal(address(frBase), 1 ether);
        vm.prank(makeAddr("anyone"));
        frBase.coverDebt();
        assertEq(sys.debt(address(frBase)), 0, "debt settled");
        _settle(); // the system contract's WhitelistContract reactivates the subscriptions
        _handTick();
        assertGt(frBase.core().lastTick, stuckAt, "reacting again");
        assertLt(address(frBase).balance, 1 ether - debt, "and paying for it");
    }

    /// Metered fees on Base. The store cannot pay for a delivered callback: the proxy records its debt and refuses
    /// every later callback to it (InDebt) until someone deposits for it. FR-BASE's timeout and resend carry the
    /// publish across; nothing reverts on the Reactive side.
    function test_debt_storeInDebtToTheProxy_refusesCallbacks_untilDepositTo() public {
        _handTick(); // subsidized: both sources stored
        fees = FeeMode.Metered;
        vm.txGasPrice(0.006 gwei);
        vm.fee(0.005 gwei);
        vm.deal(address(store), 0);
        CallbackProxy p = CallbackProxy(payable(proxy));

        _handBorrow(2, 20e18, 10);
        _handTick(); // the first charged callback lands, then its charge fails: debt
        assertGt(p.debt(address(store)), 0, "store in debt to the proxy");

        _handRepay(2, 20e18, 10);
        CallbackResult[] memory r = _handTick(); // FR-BASE's next material publish: refused at the proxy
        CallbackResult memory c = _fromTo(r, address(frBase), address(store));
        assertFalse(c.success, "InDebt: not delivered");
        uint64 refused = uint64(_pub(frBase).inFlight);
        assertGt(refused, 0);
        (IForecastStore.SourceState memory h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        assertLt(h.epoch, refused);

        p.depositTo{ value: 0.02 ether }(address(store));
        assertEq(p.debt(address(store)), 0, "deposit settles the debt");
        _handTick(); // timeout, resend under a new epoch: lands
        _assertEmitted(address(frBase), I.PublishTimedOut.selector);
        (h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        assertGt(h.epoch, refused, "delivered again after the deposit");
        assertEq(_pub(frBase).inFlight, 0, "and acked");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 HELPERS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev Takes `recipient` out of (or back into) the library's registry: its callbacks are dropped at delivery
    /// while out, and its own logs are not routed.
    function _lose(address recipient, bool lost) internal {
        _env.contractRegistered[recipient] = !lost;
    }

    /// @dev Warps forward only (Morpho's accrual underflows if time goes back).
    function _after(uint256 t) internal {
        if (t > vm.getBlockTimestamp()) vm.warp(t);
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

    function _payloadOf(address rc) internal view returns (bytes memory) {
        (, bytes[] memory payloads) = _capturedCallbacks(address(store));
        for (uint256 i; i < payloads.length; ++i) {
            if (_arg0(payloads[i]) == rc) return payloads[i];
        }
        revert("no captured publish");
    }

    function _lastQ90(ForesightReactive fr) internal view returns (uint256 q) {
        (, q) = fr.pub();
    }

    function _warmLabToCalibrated() internal {
        for (uint256 i = 1; i <= 260; ++i) {
            if (i % 5 == 0) {
                if (i % 10 == 0) _handRepay(i % 3, 4e18, 30);
                else _handBorrow(i % 3, 4e18, 30);
            }
            _handTick();
            if (frLab.tier().tier == FR.TIER_CALIBRATED) return;
        }
        revert("FR-LAB never calibrated");
    }
}
