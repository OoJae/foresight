// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { AbstractPayer } from "@reactive/src/base/AbstractPayer.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR, Core } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Subscriptions, routing on (chainId, emitter, topic0), the dedup cursor and the reorg check (spec 5.1, 5.2).
contract RoutingTest is FRTestBase {
    function setUp() public {
        _deploy(FR.MODE_MODEL, 12, false);
        _tick(); // tick 0: the slots are initialised from the truth
    }

    function _u(uint256 m) internal view returns (uint256) {
        return fr.slotState(uint8(m)).uQ24;
    }

    /* ---------------------------------------------- subscriptions ---------------------------------------------- */

    function test_subscriptions_matchSpecFilters() public view {
        I.Filter[] memory f = fr.filters();
        // 3 markets x 5 Morpho topics (no AccrueInterest in the lab) + TapeTick + ForecastAck + Aave RDU.
        assertEq(f.length, 18);
        uint256 morpho;
        bool tape;
        bool ack;
        bool aave;
        for (uint256 i; i < f.length; ++i) {
            if (f[i].topic0 == FR.TAPE_TICK) {
                tape = f[i].contract_ == driver && f[i].topic1 == uint256(TAPE_ID) && f[i].chainId == BASE_SEPOLIA;
            } else if (f[i].topic0 == FR.FORECAST_ACK) {
                ack = f[i].contract_ == store && f[i].topic1 == uint256(uint160(address(fr)));
            } else if (f[i].topic0 == FR.AAVE_RDU) {
                aave = f[i].contract_ == driver && f[i].topic1 == uint256(uint160(weth));
            } else {
                assertTrue(f[i].topic0 != FR.MORPHO_ACCRUE, "the lab never subscribes to AccrueInterest");
                assertEq(f[i].contract_, driver);
                ++morpho;
            }
        }
        assertEq(morpho, 15);
        assertTrue(tape && ack && aave);
    }

    /// spec-v1.2 7.1: split mode subscribes our own v1.2 TickContinue(uint64,uint8,uint256); v1.1's two-argument topic
    /// is never subscribed.
    function test_subscriptions_splitAddsOwnTickContinueV12() public {
        fr.setFlags(FR.F_SPLIT);
        I.Filter[] memory f = fr.filters();
        I.Filter memory last = f[f.length - 1];
        assertEq(last.contract_, address(fr));
        assertEq(last.topic0, FR.TICK_CONTINUE_V12);
        assertEq(last.chainId, LASNA);
        for (uint256 i; i < f.length; ++i) {
            assertTrue(f[i].topic0 != TICK_CONTINUE_V11, "the old topic is not subscribed");
        }
        fr.setFlags(0);
        assertEq(fr.filters().length, 18);
    }

    function test_subscriptions_accrueSlotHasSixTopics() public {
        fr.setSlot(3, I.SlotConfig(1, makeAddr("morpho"), keccak256("m4"), keccak256("p4"), address(0), true));
        assertEq(fr.filters().length, 24);
    }

    /* ------------------------------------------------- routing ------------------------------------------------- */

    function test_react_onlySystem() public {
        IReactive.LogRecord memory r = _rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[0]), 0, 0, "");
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, address(this), SYS));
        fr.react(r);
    }

    function test_dispatch_onlySelf() public {
        IReactive.LogRecord memory r = _rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[0]), 0, 0, "");
        vm.expectRevert(I.Unauthorized.selector);
        fr.dispatch(FR.ROUTE_MORPHO, 0, false, r);
    }

    function test_route_morphoOnlyForConfiguredMarketEmitterAndChain() public {
        uint256 u0 = _u(0);
        bytes memory data = abi.encode(address(1), uint256(1000e18), uint256(1000e18));
        _deliver(_rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(keccak256("other")), 0, 0, data));
        _deliver(_rec(BASE_SEPOLIA, makeAddr("notDriver"), FR.MORPHO_BORROW, uint256(ids[0]), 0, 0, data));
        _deliver(_rec(1, driver, FR.MORPHO_BORROW, uint256(ids[0]), 0, 0, data));
        assertEq(_u(0), u0, "nothing routed");
        _deliver(_rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[0]), 0, 0, data));
        assertGt(_u(0), u0, "the configured stream is routed");
    }

    function test_route_aaveOnlyForTheReserve() public {
        uint256 before = fr.aave().uaCur;
        bytes memory data = abi.encode(uint256(0.05e27), uint256(0), uint256(0.06e27), uint256(1e27), uint256(1e27));
        _deliver(_rec(BASE_SEPOLIA, driver, FR.AAVE_RDU, uint160(makeAddr("USDC")), 0, 0, data));
        assertEq(fr.aave().uaCur, before, "another reserve");
        _deliver(_rec(BASE_SEPOLIA, driver, FR.AAVE_RDU, uint160(weth), 0, 0, data));
        // u = liquidityRate / (variableBorrowRate (1 - RF)) = 0.05 / (0.06 * 0.85), Q24 half to even.
        uint256 want = (uint256(0.05e27 << 24) * 10_000 * 2 + 0.06e27 * 8500) / (2 * 0.06e27 * 8500);
        assertEq(fr.aave().uaCur, want);
        _deliver(_rec(BASE_SEPOLIA, driver, FR.AAVE_RDU, uint160(weth), 0, 0, hex"1234"));
        assertEq(fr.aave().uaCur, want, "short data ignored");
    }

    function test_route_ackForAnotherRcIgnored() public {
        _tick(); // first publish (status heartbeat), epoch 1 in flight
        assertEq(_pub().inFlight, 1);
        bytes memory data = abi.encode(uint8(0), uint64(0), uint8(0), bytes32(0), new bytes32[](0));
        _deliver(_rec(BASE_SEPOLIA, store, FR.FORECAST_ACK, uint160(makeAddr("otherRc")), 1, 0, data));
        _deliver(_rec(BASE_SEPOLIA, makeAddr("fakeStore"), FR.FORECAST_ACK, uint160(address(fr)), 1, 0, data));
        assertEq(_pub().inFlight, 1);
        _ack(1, 0);
        assertEq(_pub().inFlight, 0);
    }

    function test_route_tapeTickOfAnotherTapeIgnored() public {
        uint32 before = _core().lastTick;
        vm.warp(vm.getBlockTimestamp() + 80);
        _deliver(
            _rec(BASE_SEPOLIA, driver, FR.TAPE_TICK, uint256(keccak256("july")), 1, 0, abi.encode(uint64(0), _truth()))
        );
        assertEq(_core().lastTick, before);
    }

    /// @dev v1.1's `TickContinue(uint64 indexed tick, uint8 indexed hop)`.
    uint256 internal constant TICK_CONTINUE_V11 = 0x1f3dc3ee190b6dfa98020bc90b5b6606d2e0adbaaf1e803fb2cd79d6a04f7176;

    function test_route_tickContinueOnlyInSplitMode() public {
        _tick();
        uint32 before = _core().lastTick;
        assertEq(_core().pendingB, 0);
        vm.recordLogs();
        _deliver(_rec(LASNA, address(fr), FR.TICK_CONTINUE_V12, before, FR.HOP_B, 0, abi.encode(0)));
        assertEq(vm.getRecordedLogs().length, 0, "ignored in one-hop mode");
    }

    /// The route checks the topic (v1.2 only) and `contractAddress == this` (spec-v1.2 7.1): v1.1's topic and a
    /// TickContinue emitted by another contract never run a hop.
    function test_route_tickContinue_oldTopicAndOtherEmitterIgnored() public {
        _deploy(FR.MODE_MODEL, 8, true);
        _tick();
        _tick(); // hop A of tick 1: hop B due
        uint64 t = nextTick - 1;
        assertEq(_core().pendingB, t);
        vm.recordLogs();
        _deliver(_rec(LASNA, address(fr), TICK_CONTINUE_V11, t, 1, 0, ""));
        _deliver(_rec(LASNA, makeAddr("impostor"), FR.TICK_CONTINUE_V12, t, FR.HOP_B, 0, abi.encode(0)));
        assertEq(vm.getRecordedLogs().length, 0, "nothing ran");
        assertEq(_core().pendingB, t, "hop B still due");
        _hopB(t);
        assertEq(_core().pendingB, 0, "the real one runs");
    }

    function test_paused_reactIgnoresEverything() public {
        fr.pause();
        uint256 u0 = _u(0);
        _borrow(0, 1000e18);
        assertEq(_u(0), u0);
        fr.resume();
        _borrow(0, 1000e18);
        assertGt(_u(0), u0);
    }

    /* ---------------------------------------------- dedup cursor ----------------------------------------------- */

    function test_dedup_repeatedLogIsAppliedOnce() public {
        IReactive.LogRecord memory r = _rec(
            BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[0]), 0, 0, abi.encode(address(1), 500e18, 500e18)
        );
        _deliver(r);
        uint256 tba = fr.slotState(0).tba;
        _deliver(r); // the network delivers at least once
        assertEq(fr.slotState(0).tba, tba);
    }

    function test_dedup_olderBlockDroppedSameBlockLaterIndexAccepted() public {
        bytes memory data = abi.encode(address(1), 100e18, 100e18);
        IReactive.LogRecord memory r = _rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[0]), 0, 0, data);
        r.logIndex = 5;
        _deliver(r);
        uint256 tba = fr.slotState(0).tba;
        IReactive.LogRecord memory older = r;
        older.logIndex = 4;
        _deliver(older);
        assertEq(fr.slotState(0).tba, tba, "same block, lower index: dropped");
        IReactive.LogRecord memory later = r;
        later.logIndex = 6;
        _deliver(later);
        assertEq(fr.slotState(0).tba, tba + 100e18, "same block, higher index: applied");
        IReactive.LogRecord memory past = r;
        past.blockNumber = r.blockNumber - 1;
        past.logIndex = 99;
        _deliver(past);
        assertEq(fr.slotState(0).tba, tba + 100e18, "older block: dropped");
    }

    function test_reorg_sameBlockOtherHash_strikesAndIsReported() public {
        bytes memory data = abi.encode(address(1), 100e18, 100e18);
        IReactive.LogRecord memory r = _rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[0]), 0, 0, data);
        _deliver(r);
        uint256 oldHash = r.blockHash;
        IReactive.LogRecord memory replaced = r; // (the same memory: r is not used again)
        replaced.blockHash = uint256(keccak256("another block"));
        replaced.logIndex = 1;
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.ReorgSuspected(BASE_SEPOLIA, uint64(r.blockNumber), 1, uint64(oldHash), uint64(replaced.blockHash));
        vm.expectEmit(false, false, false, false, address(fr));
        emit I.IntegrityStrike(0, FR.STRIKE_REORG, 0);
        _deliver(replaced);
        I.TierView memory t = fr.tier();
        assertEq(t.strikes, 1);
        assertGt(t.holdUntil, _core().lastTick, "the gate is held closed");
    }

    function test_reorg_sameIndexOtherHash_isDroppedAndStrikes() public {
        bytes memory data = abi.encode(address(1), 100e18, 100e18);
        IReactive.LogRecord memory r = _rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[0]), 0, 0, data);
        _deliver(r);
        uint256 tba = fr.slotState(0).tba;
        r.blockHash = uint256(keccak256("another block"));
        _deliver(r);
        assertEq(fr.slotState(0).tba, tba, "a log at an index already processed is not applied twice");
        assertEq(fr.tier().strikes, 1);
    }

    /// The omni branch of reactive-test-lib delivers logIndex = blockHash = txHash = 0: without the flag the second log of a block
    /// is a duplicate; with it every such log gets a running index.
    function test_synthIndex_acceptsTestHarnessRecords() public {
        bytes memory data = abi.encode(address(1), 100e18, 100e18);
        IReactive.LogRecord memory r = _rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[0]), 0, 0, data);
        r.blockHash = 0;
        r.txHash = 0;
        _deliver(r);
        uint256 tba = fr.slotState(0).tba;
        _deliver(r);
        assertEq(fr.slotState(0).tba, tba, "dropped without the flag");
        fr.setFlags(FR.F_SYNTH_INDEX);
        _tick(); // the flag change resets nothing here (no split change); a tick to keep the cursor moving
        r.blockNumber = ++originBlock[BASE_SEPOLIA];
        _deliver(r);
        uint256 tba2 = fr.slotState(0).tba;
        _deliver(r);
        assertEq(fr.slotState(0).tba, tba2 + 100e18, "accepted with the flag");
    }

    function test_dedup_isPerOriginChain() public {
        // A log of another chain with a lower block number is not compared with the Base Sepolia cursor.
        fr.setSlot(3, I.SlotConfig(1, makeAddr("morpho"), keccak256("m4"), keccak256("p4"), address(0), true));
        _tick();
        bytes memory data = abi.encode(uint256(100e18), uint256(100e18)); // Supply: assets in word 0
        IReactive.LogRecord memory r = _rec(1, makeAddr("morpho"), FR.MORPHO_SUPPLY, uint256(keccak256("m4")), 0, 0, data);
        r.blockNumber = 1;
        _deliver(r);
        assertEq(fr.slotState(3).tsa, 100e18);
    }

    /* -------------------------------------------------- cron --------------------------------------------------- */

    function test_cron_ticksOnTheCronTopicAndNeverDecodesData() public {
        fr.setClock(FR.CLOCK_CRON, 0, address(0), FR.CRON100);
        fr.resetSlots();
        // Cron100: emitted on the Reactive chain by 0x...fffFfF, block number in topic1, empty data.
        vm.roll(vm.getBlockNumber() + 100);
        _deliver(_rec(LASNA, FR.CRON_EMITTER, FR.CRON100, vm.getBlockNumber(), 0, 0, ""));
        Core memory c = _core();
        assertTrue(c.inited);
        assertEq(c.lastTick, 1);
        vm.roll(vm.getBlockNumber() + 100);
        vm.warp(vm.getBlockTimestamp() + 81);
        _deliver(_rec(LASNA, FR.CRON_EMITTER, FR.CRON100, vm.getBlockNumber(), 0, 0, hex"deadbeef"));
        assertEq(_core().lastTick, 2);
        // Another cron tier is not our clock.
        _deliver(_rec(LASNA, FR.CRON_EMITTER, FR.CRON10, vm.getBlockNumber(), 0, 0, ""));
        assertEq(_core().lastTick, 2);
    }
}
