// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { FeeMode, CallbackResult } from "reactive-test-lib/ReactiveTest.sol";
import { OmniConstants } from "reactive-test-lib/OmniConstants.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { CallbackProxy } from "@system/omni/CallbackProxy.sol";

import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { Reallocation } from "@team/interfaces/IReallocationStrategy.sol";

import { IForecastStore, ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { FR, Pub, Core } from "../../src/reactive/lib/FRStorage.sol";
import { Tick } from "../../src/lab/TapeTypes.sol";

import { LabStack } from "./helpers/LabStack.sol";

/// @notice The unhappy paths of the loop (spec section 10, "End-to-end": lost callback, Stale, windDown, Cooldown,
/// skipped poke, debt), end to end on reactive-test-lib (omni branch): the real system contract, a callback proxy with
/// the live Base parameters, the team's unmodified RR and allocator, Foresight's store and strategy.
///
/// A callback "lost in transit" is modelled by taking its recipient out of the library's registry for one cycle: the
/// system contract emits the CallbackRequest, the library drops it at delivery (as a network that never delivers). A
/// lost or delayed hop is FR's own TickContinue held back by `_stepLosing` (and possibly delivered late).
///
/// v1.2 (spec-v1.2 D12, 4.1, 6): a CLOSED FR-BASE never pokes, so the publish-and-poke paths run on FR-E (TRIGGER,
/// slot 1 = arm E: CP1, no gate, a >= 2 pp move is material whatever the tier) with RR-E, allocator E and vault E.
/// The Base-side expiry checks stay on vault D, whose strategy reads FR-BASE's stored forecast.
contract UnhappyPathsTest is LabStack {
    uint8 internal constant STATUS_EXECUTED = 0;
    uint8 internal constant STATUS_NOOP = 1;
    uint8 internal constant STATUS_COOLDOWN = 2;
    bytes32 internal constant TOPIC_KEEPER_POKED = keccak256("KeeperPoked(address,address,address,bool,uint8)");

    function setUp() public {
        StackConfig memory c = _handConfig(false, 4, true);
        c.armE = true;
        _deployStack(c);
        _openHand();
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                           LOST CALLBACK, STALE                                             */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// A publish whose callback never arrives times out after 20 Lasna blocks and is resent under a new epoch at the
    /// next tick; the resend of a material publish keeps its materiality, so its ack still pokes RR-E.
    function test_lostCallback_timesOutAndResendsUnderANewEpoch() public {
        _lose(address(store), true);
        _handTick(); // FR-E's first (material) publish is lost
        _lose(address(store), false);
        Pub memory p = _pub(frE);
        uint64 lost = uint64(p.inFlight);
        assertEq(lost, 1);
        assertTrue(p.pending & FR.P_MATERIAL != 0, "a material publish");
        (IForecastStore.SourceState memory h,) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertEq(h.epoch, 0, "nothing reached the store");
        assertEq(_rrState(rrE, ARM_E).sentAt, 0, "no ack, no poke");

        _handTick(); // 74 blocks later: timeout, resend
        (bool timedOut, Vm.Log memory to) = _findEmitted(address(frE), I.PublishTimedOut.selector);
        assertTrue(timedOut, "PublishTimedOut");
        assertEq(uint256(to.topics[1]), lost);
        p = _pub(frE);
        assertEq(p.epoch, lost + 1, "resent under a new epoch");
        assertEq(p.inFlight, 0, "and acked");
        (h,) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertEq(h.epoch, lost + 1);
        _assertEmitted(address(frE), I.RRPoked.selector);
        assertEq(_rebalanceStatuses(address(allocE), address(vaults[ARM_E])).length, 1, "vault E ran");
    }

    /// The lost callback turns up late, after its resend landed: the store acks it Stale (it holds a newer epoch),
    /// FR-E records a LateAck and never pokes on it.
    function test_lostCallback_lateDelivery_isAckedStale_andNeverPokes() public {
        _lose(address(store), true);
        _handTick();
        _lose(address(store), false);
        bytes memory late = _payloadOf(address(frE));
        _handTick(); // resend (epoch 2) lands and pokes
        assertEq(_pub(frE).epoch, 2);
        _assertEmitted(address(frE), I.RRPoked.selector);
        uint64 rrSent = _rrState(rrE, ARM_E).sentAt;

        _forward(30);
        (bool ok,) = _deliverByHand(address(store), late, PUBLISH_GAS);
        assertTrue(ok);
        _settle();
        (bool found, Vm.Log memory ack) = _findEmitted(address(store), TOPIC_FORECAST_ACK);
        assertTrue(found);
        (uint8 status,,,,) = abi.decode(ack.data, (uint8, uint64, uint8, bytes32, IForecastStore.MarketState[]));
        assertEq(status, T.STATUS_STALE, "the store already holds epoch 2");
        (bool lateAck, Vm.Log memory la) = _findEmitted(address(frE), I.LateAck.selector);
        assertTrue(lateAck);
        assertEq(uint256(la.topics[1]), 1);
        _assertNotEmitted(address(frE), I.RRPoked.selector);
        _assertNotEmitted(address(frE), I.RRPokeSkipped.selector);
        assertEq(_rrState(rrE, ARM_E).sentAt, rrSent, "RR-E untouched");
        (IForecastStore.SourceState memory h,) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertEq(h.epoch, 2, "the newer forecast stays");
    }

    /// Three timeouts in a row: PublishStalled and a 2^k-tick backoff (FR-E's material publishes), while Base-side
    /// expiry returns vault D to the bot plan (Equalize) without any callback (FR-BASE's last stored forecast, from
    /// tick 1, expires on its own clock).
    function test_threeTimeouts_stall_andBaseExpiryReturnsTheBotPlan() public {
        _handTick(); // epoch 1 of every source stored (TTL 640 s)
        (IForecastStore.SourceState memory h,) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertEq(h.epoch, 1);
        (h,) = store.getMany(address(frBase), _cloneIds(ARM_D));
        assertEq(h.epoch, 1);
        uint64 validUntil = h.validUntil;

        _lose(address(store), true);
        _handBorrow(2, 20e18, 10); // L 0.90 -> 0.95: a material change for FR-E
        _handTick(); // publish 2: lost
        _handTick(); // timeout 1, resend 3: lost
        _handTick(); // timeout 2, resend 4: lost
        _handTick(); // timeout 3: stalled
        (bool stalled, Vm.Log memory sl) = _findEmitted(address(frE), I.PublishStalled.selector);
        assertTrue(stalled, "PublishStalled");
        (uint8 timeouts, uint32 backoff) = abi.decode(sl.data, (uint8, uint32));
        assertEq(timeouts, 3);
        assertEq(backoff, 2, "2^(3-2) ticks");
        _assertNotEmitted(address(frE), I.PublishRequested.selector);
        (h,) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertEq(h.epoch, 1, "nothing new reached the store");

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
    /// its TTL ("no snap-back"). The windDown is acked Stored but is not material: a closed gate never pokes (spec-v1.2
    /// 4.1, phase E), so RR-B is not poked and vault B does not run. Until the TTL passes, a run on the team's own
    /// schedule would find vault B's strategy TRIM-only on that last forecast; after it, the bot plan.
    function test_windDown_afterAnIntegrityStrike_trimOnlyUntilTtlThenBotPlan() public {
        _warmLabToCalibrated();
        // Ten ticks (740 blocks > the 665-block min gap since the tier-change poke), so RR-B would accept a poke at the
        // windDown's ack: its absence is the gate's. The gate-open heartbeats at TTL/2 keep a live forecast on Base, so
        // there is something to wind down.
        _handTicks(10);
        uint256 lastQ = _lastQ90(frLab);

        _strikeTick();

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
        // The ack checked is the windDown's own: the epoch (topic1) of the PublishRequested that carries WIND_DOWN.
        (uint64 windDownEpoch,) = _publishWith(frLab, T.FLAG_WIND_DOWN, 0);
        Vm.Log memory ack = _ackOf(frLab, windDownEpoch);
        (uint8 ackStatus,,) = abi.decode(ack.data, (uint8, uint64, uint64));
        assertEq(ackStatus, FR.ACK_STORED, "Stored");
        ReallocationReactive.VaultState memory rs = _rrState(rrB, ARM_B);
        assertEq(rs.inFlight, 0, "RR-B idle");
        assertGe(vm.getBlockNumber(), uint256(rs.sentAt) + MIN_GAP, "RR-B past its min gap");
        _assertNotEmitted(address(frLab), I.RRPoked.selector);
        _assertNotEmitted(address(frLab), I.RRPokeSkipped.selector);
        assertEq(_rebalanceStatuses(address(allocB), address(vaults[ARM_B])).length, 0, "vault B did not run");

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

    /// The keeper fallback (F_KEEPER; the build plan's O1 fail path, the keeper flag for vault B): the store pokes
    /// allocator B synchronously after any written publish that carries FLAG_KEEPER, and FR-LAB sets FLAG_KEEPER only
    /// on a material publish (spec-v1.2 4.1, phase F). The opening tier change is material: FLAG_KEEPER at the keeper
    /// gas limit, and the store pokes allocator B (a run of vault B with request id 0). The windDown after an integrity
    /// strike is not: no FLAG_KEEPER, the normal gas limit, the store acks it Stored and pokes nothing, and no keeper
    /// run of vault B follows. A closed gate never pokes, through the RR or through the store.
    function test_keeperFallback_windDownAfterAnIntegrityStrike_storeNeverPokes() public {
        uint8 kept = _core(frLab).flags & (FR.F_SPLIT | FR.F_SYNTH_INDEX | FR.F_FREEZE_BIAS);
        frLab.setFlags(kept | FR.F_KEEPER);
        vm.prank(curator);
        allocB.setKeeper(address(store), true);
        vm.prank(storeOwner);
        store.setKeeperTarget(address(frLab), address(allocB), address(vaults[ARM_B]));

        _warmLabToCalibrated();
        (uint64 e, uint8 flags) = _publishWith(frLab, 0, FR.P_TIER);
        assertEq(flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN, "the opening tier change, gate open");
        (uint64 gasLimit, uint8 sent) = _storeCallOf(frLab, e);
        assertEq(sent & T.FLAG_KEEPER, T.FLAG_KEEPER, "material: FLAG_KEEPER");
        assertEq(gasLimit, FR.KEEPER_GAS, "material: the keeper gas limit");
        assertEq(_keeperPokes(address(frLab)), 1, "the store poked allocator B");
        assertEq(_keeperRuns(allocB, ARM_B), 1, "a keeper run of vault B");

        _handTicks(10);
        _strikeTick();
        _assertEmitted(address(frLab), I.IntegrityStrike.selector);
        assertEq(frLab.tier().tier, FR.TIER_CLOSED);

        (e, flags) = _publishWith(frLab, T.FLAG_WIND_DOWN, 0);
        assertEq(flags & T.FLAG_GATE_OPEN, 0, "the windDown, gate closed");
        (uint8 ackStatus,,) = abi.decode(_ackOf(frLab, e).data, (uint8, uint64, uint64));
        assertEq(ackStatus, FR.ACK_STORED, "Stored");
        assertEq(_keeperPokes(address(frLab)), 0, "the store did not poke allocator B");
        assertEq(_keeperRuns(allocB, ARM_B), 0, "no keeper run of vault B");
        (gasLimit, sent) = _storeCallOf(frLab, e);
        assertEq(sent & T.FLAG_KEEPER, 0, "not material: no FLAG_KEEPER");
        assertEq(gasLimit, PUBLISH_GAS, "not material: the normal gas limit");
        _assertNotEmitted(address(frLab), I.RRPoked.selector);
        _assertNotEmitted(address(frLab), I.RRPokeSkipped.selector);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                              COOLDOWN, SKIPS                                               */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// The curator runs vault E by hand; FR-E's poke lands inside the allocator's 600 s cooldown. RR-E receives
    /// Cooldown, keeps the vault dirty, and its own Cron1000 tick resends once its min gap (665 blocks = 720 s) has
    /// passed. FR-E observes both runs.
    function test_cooldown_pokeInsideTheAllocatorCooldown_rrResendsAfterMinGap() public {
        _now(HAND_T0 + 40);
        vm.prank(curator);
        allocE.poke(address(vaults[ARM_E])); // a manual run: request id 0, ignored by RR-E
        _settle();

        _handTick(); // FR-E's first material publish -> poke -> RR-E -> allocator: Cooldown
        uint8[] memory st = _rebalanceStatuses(address(allocE), address(vaults[ARM_E]));
        assertEq(st.length, 1);
        assertEq(st[0], STATUS_COOLDOWN, "inside the allocator's cooldown");
        ReallocationReactive.VaultState memory s = _rrState(rrE, ARM_E);
        assertEq(s.inFlight, 0);
        assertTrue(s.dirty, "RR-E will retry");
        assertEq(s.failures, 0, "Cooldown is not a failure");
        (bool seen, Vm.Log memory ob) = _findEmitted(address(frE), I.RebalanceObserved.selector);
        assertTrue(seen);
        (uint8 obStatus,) = abi.decode(ob.data, (uint8, uint256));
        assertEq(obStatus, STATUS_COOLDOWN);

        // RR-E's own retry: the first Cron1000 tick at or after sentAt + minGap.
        uint256 due = uint256(s.sentAt) + MIN_GAP;
        _forward(due + 1000 - due % 1000 - vm.getBlockNumber());
        _settle();
        st = _rebalanceStatuses(address(allocE), address(vaults[ARM_E]));
        assertEq(st.length, 1, "RR-E resent from its cron tick");
        assertTrue(st[0] == STATUS_EXECUTED || st[0] == STATUS_NOOP);
        assertFalse(_rrState(rrE, ARM_E).dirty);
    }

    /// A material ack within RR-E's min gap is skipped (MIN_GAP), and one while RR-E has a request in flight is
    /// skipped (IN_FLIGHT): RR-E's own state is never touched, so its timeout and retry still run.
    function test_skippedPoke_minGapAndInFlight_rrStateUntouched() public {
        _handTick(); // poke 1: RR-E runs vault E
        ReallocationReactive.VaultState memory s1 = _rrState(rrE, ARM_E);
        assertGt(s1.sentAt, 0);

        _handBorrow(2, 20e18, 10); // L 0.90 -> 0.95
        _handTick();
        (bool skipped, Vm.Log memory sk) = _findEmitted(address(frE), I.RRPokeSkipped.selector);
        assertTrue(skipped, "material ack inside the min gap");
        assertEq(abi.decode(sk.data, (uint8)), FR.SKIP_MIN_GAP);
        assertEq(_rrState(rrE, ARM_E).sentAt, s1.sentAt, "RR-E untouched");

        // Past the min gap; RR-E's next callback is lost, so it stays in flight.
        _handTicks(10);
        _lose(address(allocE), true);
        _handRepay(2, 20e18, 10); // back to 0.90: material again
        _handTick();
        _lose(address(allocE), false);
        _assertEmitted(address(frE), I.RRPoked.selector);
        ReallocationReactive.VaultState memory s2 = _rrState(rrE, ARM_E);
        assertGt(s2.inFlight, 0, "RR-E's callback is lost in transit");

        _handBorrow(2, 20e18, 10);
        _handTick();
        (skipped, sk) = _findEmitted(address(frE), I.RRPokeSkipped.selector);
        assertTrue(skipped);
        assertEq(abi.decode(sk.data, (uint8)), FR.SKIP_IN_FLIGHT);
        assertEq(_rrState(rrE, ARM_E).inFlight, s2.inFlight, "still RR-E's own request");

        // The team's own recovery: ackTimeout on a cron tick, then a resend that lands.
        uint256 due = uint256(s2.sentAt) + ACK_TIMEOUT;
        _forward(due + 1000 - due % 1000 - vm.getBlockNumber());
        _settle();
        _assertEmitted(address(rrE), ReallocationReactive.RequestTimedOut.selector);
        assertEq(_rrState(rrE, ARM_E).inFlight, 0, "resent and acked");
        assertEq(_rebalanceStatuses(address(allocE), address(vaults[ARM_E])).length, 1);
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
    /// every later callback to it (InDebt) until someone deposits for it. FR-E's timeout and resend carry the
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
        CallbackResult[] memory r = _handTick(); // FR-E's next material publish: refused at the proxy
        CallbackResult memory c = _fromTo(r, address(frE), address(store));
        assertFalse(c.success, "InDebt: not delivered");
        uint64 refused = uint64(_pub(frE).inFlight);
        assertGt(refused, 0);
        (IForecastStore.SourceState memory h,) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertLt(h.epoch, refused);

        p.depositTo{ value: 0.02 ether }(address(store));
        assertEq(p.debt(address(store)), 0, "deposit settles the debt");
        _handTick(); // timeout, resend under a new epoch: lands
        _assertEmitted(address(frE), I.PublishTimedOut.selector);
        (h,) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertGt(h.epoch, refused, "delivered again after the deposit");
        assertEq(_pub(frE).inFlight, 0, "and acked");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                         LOST AND DELAYED HOPS                                              */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// A lost hop C (spec-v1.2 7.1): FR-LAB's TickContinue(T, HOP_LEARN) is never delivered. Hop B ran (scored, may
    /// publish) but W and V never learn from tick T. At the next clock hop A emits LearnLost(T) and W and V keep their
    /// values; that tick then runs all three hops as usual, and a stale delivery of the lost hop C does nothing.
    function test_lostHopC_learnLost_wUnchanged_nextTickFine() public {
        _handTicks(6); // FR-LAB (H = 4) learns from tick 5 on
        bytes32 w0 = _wv(frLab);
        bytes32 wh0 = frLab.weightsHash();

        // Tick T: hop C lost.
        Vm.Log[] memory lostC = _handTickLosingHop(frLab, FR.HOP_LEARN);
        uint64 tickT = uint64(frLab.core().lastTick);
        assertEq(lostC.length, 1, "one hop C held back");
        _assertEmitted(address(frLab), I.Scored.selector); // hop B ran
        _assertNotEmitted(address(frLab), I.TrainStep.selector);
        Core memory c = frLab.core();
        assertEq(c.pendingB, tickT, "hop C of T is still due");
        assertTrue(c.flags & FR.F_LEARN_DUE != 0);
        assertEq(_wv(frLab), w0, "no learning from T");

        // Tick T + 1, its own hop C held for a moment: hop A gives T's learning up (LearnLost), W and V unchanged.
        Vm.Log[] memory nextC = _handTickLosingHop(frLab, FR.HOP_LEARN);
        (bool lostSeen, Vm.Log memory ll) = _findEmitted(address(frLab), I.LearnLost.selector);
        assertTrue(lostSeen, "LearnLost");
        assertEq(uint256(ll.topics[1]), tickT, "for tick T");
        assertEq(_countEmitted(address(frLab), I.LearnLost.selector), 1);
        assertEq(_wv(frLab), w0, "W and V keep their values");
        assertEq(frLab.weightsHash(), wh0);
        _assertNotEmitted(address(frLab), I.LabelDropped.selector); // T's labels were scored; only learning is lost
        _assertEmitted(address(frLab), I.Scored.selector); // hop B of T + 1 ran
        assertEq(frLab.core().pendingB, tickT + 1);

        // T + 1's hop C arrives (before the next clock): it learns as usual.
        _deliverLate(nextC);
        (bool trained, Vm.Log memory ts) = _findEmitted(address(frLab), I.TrainStep.selector);
        assertTrue(trained, "the next tick is fine: hop C learns");
        assertEq(uint256(ts.topics[1]), tickT + 1);
        assertTrue(_wv(frLab) != w0, "W moved");
        assertEq(frLab.core().pendingB, 0, "tick complete");
        assertEq(frLab.core().flags & FR.F_LEARN_DUE, 0);

        // The lost hop C of T turns up after all: a no-op.
        bytes32 w1 = _wv(frLab);
        _deliverLate(lostC);
        _assertNotEmitted(address(frLab), I.TrainStep.selector);
        assertEq(_wv(frLab), w1, "a stale hop C changes nothing");

        // And the clock after that runs normally.
        _handTick();
        _assertNotEmitted(address(frLab), I.LearnLost.selector);
        _assertEmitted(address(frLab), I.TrainStep.selector);
        _assertNotEmitted(address(frLab), I.ReactFailed.selector);
    }

    /// A hop B delayed past the next clock (spec-v1.2 7.1): FR-E's TickContinue(T, HOP_B) arrives only after tick
    /// T + 1. Hop A of T + 1 drops T's matured labels as HOP_LOST; T + 1 scores and publishes the (material) move
    /// once; the late hop B of T is a no-op: no second publish, no second poke, no score.
    function test_hopBDelayedPastTheNextClock_labelsHopLost_noDoublePublish() public {
        _handTicks(12); // FR-E (H = 8) scores from tick 9 on; RR-E's min gap since the tick-1 poke has passed
        uint64 epoch0 = _pub(frE).epoch;

        _handBorrow(2, 20e18, 10); // L 0.90 -> 0.95: a material move for FR-E
        Vm.Log[] memory lateB = _handTickLosingHop(frE, FR.HOP_B);
        uint64 tickT = uint64(frE.core().lastTick);
        assertEq(lateB.length, 1, "hop B of T held back");
        _assertNotEmitted(address(frE), I.Scored.selector);
        _assertNotEmitted(address(frE), I.PublishRequested.selector);
        assertEq(frE.core().pendingB, tickT, "hop B of T still due");

        // Tick T + 1 (the next clock): T's labels are dropped as HOP_LOST, then T + 1 runs and publishes once.
        _handTick();
        assertEq(_countLabelDrops(address(frE), FR.DROP_HOP_LOST), 3, "T's three matured labels: HOP_LOST");
        assertEq(_countEmitted(address(frE), I.PublishRequested.selector), 1, "one publish, at T + 1");
        assertEq(_pub(frE).epoch, epoch0 + 1);
        assertEq(_countEmitted(address(frE), I.RRPoked.selector), 1, "one poke");
        assertEq(frE.core().pendingB, 0);

        // The delayed hop B of T arrives: nothing happens.
        _deliverLate(lateB);
        _assertNotEmitted(address(frE), I.Scored.selector);
        _assertNotEmitted(address(frE), I.PublishRequested.selector);
        _assertNotEmitted(address(frE), I.RRPoked.selector);
        _assertNotEmitted(address(frE), I.ReactFailed.selector);
        assertEq(_pub(frE).epoch, epoch0 + 1, "no double publish");
        (IForecastStore.SourceState memory h,) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertEq(h.epoch, epoch0 + 1);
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

    /// @dev keccak256 of FR's W and V (the heads hop C trains).
    function _wv(ForesightReactive fr) internal view returns (bytes32) {
        (uint256[6] memory w,, uint256[2] memory v) = fr.weights();
        return keccak256(abi.encode(w, v));
    }

    function _countLabelDrops(address fr, uint8 reason) internal view returns (uint256 n) {
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (
                l.emitter == fr && l.topics.length == 3 && l.topics[0] == I.LabelDropped.selector
                    && abi.decode(l.data, (uint8)) == reason
            ) ++n;
        }
    }

    function _lastQ90(ForesightReactive fr) internal view returns (uint256 q) {
        (, q) = fr.pub();
    }

    /// @dev A TapeTick whose truth says L has 1 WETH more supply than the logs did (a lost log): |du| = 0.0022 > the
    /// 1e-5 drift tolerance, an integrity strike.
    function _strikeTick() internal {
        Tick memory k = _tickNow(nextTickNo);
        k.truth[7] = _aaveWord(0.02e27, 0.03e27);
        uint256 lw = k.truth[6];
        k.truth[6] = ((lw >> 128) + 1e18) << 128 | (lw & type(uint128).max);
        _step(_noFrames(), _ticks(k), k.tapeTime);
        ++nextTickNo;
    }

    /// @dev The one PublishRequested of `fr` in the last cycle whose flags hold `flagMask` and whose trigger holds
    /// `triggerMask`: its epoch (topic1) and flags.
    function _publishWith(ForesightReactive fr, uint8 flagMask, uint8 triggerMask)
        internal
        view
        returns (uint64 epoch, uint8 flags)
    {
        Vm.Log[] memory logs = _recordedLogs();
        uint256 n;
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (l.emitter != address(fr) || l.topics.length != 2 || l.topics[0] != I.PublishRequested.selector) {
                continue;
            }
            (uint8 f,, uint8 trig) = abi.decode(l.data, (uint8, uint32, uint8));
            if (f & flagMask != flagMask || trig & triggerMask != triggerMask) continue;
            (epoch, flags) = (uint64(uint256(l.topics[1])), f);
            ++n;
        }
        assertEq(n, 1, "one such publish");
        assertGt(epoch, 0);
    }

    /// @dev The one AckReceived of `fr` in the last cycle for `epoch` (topic1).
    function _ackOf(ForesightReactive fr, uint64 epoch) internal view returns (Vm.Log memory ack) {
        Vm.Log[] memory logs = _recordedLogs();
        uint256 n;
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (l.emitter != address(fr) || l.topics.length != 2 || l.topics[0] != I.AckReceived.selector) continue;
            if (uint256(l.topics[1]) != epoch) continue;
            ack = l;
            ++n;
        }
        assertEq(n, 1, "that publish was acked, once");
    }

    /// @dev The setForecast callback `fr` requested to the store for `epoch` in the last cycle: its gas limit and the
    /// flags it carries.
    function _storeCallOf(ForesightReactive fr, uint64 epoch) internal view returns (uint64 gasLimit, uint8 flags) {
        (uint64[] memory gs, bytes[] memory payloads) = _capturedCallbacks(address(store));
        uint256 n;
        for (uint256 i; i < payloads.length; ++i) {
            if (_arg0(payloads[i]) != address(fr)) continue;
            bytes memory pl = payloads[i];
            uint256 e;
            uint256 f;
            // setForecast(address rvmId, uint64 epoch, uint32 ttl, uint8 flags, ...): head words 1 and 3.
            assembly ("memory-safe") {
                e := mload(add(pl, 68))
                f := mload(add(pl, 132))
            }
            if (e != epoch) continue;
            (gasLimit, flags) = (gs[i], uint8(f));
            ++n;
        }
        assertEq(n, 1, "one setForecast callback for that epoch");
    }

    /// @dev The store's KeeperPoked for `source` in the last cycle (each must have succeeded).
    function _keeperPokes(address source) internal view returns (uint256 n) {
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (l.emitter != address(store) || l.topics.length != 4 || l.topics[0] != TOPIC_KEEPER_POKED) continue;
            if (address(uint160(uint256(l.topics[1]))) != source) continue;
            (bool ok,) = abi.decode(l.data, (bool, uint8));
            assertTrue(ok, "the keeper poke succeeded");
            ++n;
        }
    }

    /// @dev Keeper runs (RebalanceProcessed with request id 0) of `arm`'s vault under `alloc` in the last cycle.
    function _keeperRuns(ReactiveAllocator alloc, uint8 arm) internal view returns (uint256 n) {
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (
                l.emitter == address(alloc) && l.topics.length == 3 && l.topics[0] == TOPIC_REBALANCE_PROCESSED
                    && address(uint160(uint256(l.topics[1]))) == address(vaults[arm]) && uint256(l.topics[2]) == 0
            ) ++n;
        }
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
