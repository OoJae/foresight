// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Id, MarketParams } from "@morpho-blue/interfaces/IMorpho.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import {
    IReallocationStrategy,
    VaultSnapshot,
    MarketSnapshot,
    MarketAction,
    Reallocation
} from "@team/interfaces/IReallocationStrategy.sol";
import { ScriptedStrategy } from "@team-test/helpers/ScriptedStrategy.sol";

import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";

import { VaultTestBase } from "./helpers/VaultTestBase.sol";
import { HostileStore } from "./helpers/Hostile.sol";

/// @notice ForesightStrategy through the team's unmodified ReactiveAllocator (its `_shape` and `execute`), the team's
/// Equalize as the bot, and real Morpho Blue and Vault V2 (team fixture; market 0 is the liquidity market L).
contract ForesightStrategyTest is VaultTestBase {
    uint256 internal constant USDC = 1e6;

    function setUp() public {
        _deployStack();
    }

    /* SCENARIOS */

    /// @dev A deposit has just landed in L, which is cold, while markets 1 and 2 are hot: Equalize moves L into them.
    function _depositIntoColdL() internal {
        for (uint256 i; i < N_MARKETS; ++i) {
            _lend(i, 1_000 * USDC);
        }
        _borrow(0, 300 * USDC);
        _borrow(1, 900 * USDC);
        _borrow(2, 950 * USDC);
        _deposit(depositor, 3_000 * USDC);
    }

    /// @dev The vault holds 1,000 in each market and every market is equally hot: Equalize moves nothing (the
    /// supply-run case of spec section 2).
    function _equalHeat(uint256 borrowEach) internal {
        for (uint256 i; i < N_MARKETS; ++i) {
            _lend(i, 1_000 * USDC);
        }
        _deposit(depositor, 3_000 * USDC);
        _seedDeallocate(0, 2_000 * USDC);
        _seedAllocate(1, 1_000 * USDC);
        _seedAllocate(2, 1_000 * USDC);
        for (uint256 i; i < N_MARKETS; ++i) {
            _borrow(i, borrowEach);
        }
    }

    function _explain(ForesightStrategy.Params memory p)
        internal
        view
        returns (
            Reallocation memory bot,
            Reallocation memory f,
            ForesightStrategy.Trace memory t,
            ForesightStrategy.MarketDiff[] memory d
        )
    {
        return strategy.explain(_snapshot(), abi.encode(p));
    }

    /// @dev Runs the allocator once with the bot and once with Foresight from the same state; returns both outcomes.
    function _compare(ForesightStrategy.Params memory p)
        internal
        returns (
            ReactiveAllocator.Status botStatus,
            uint256 botLiquid,
            ReactiveAllocator.Status fStatus,
            uint256 fLiquid
        )
    {
        uint256 before = _liquid();
        uint256 snap = vm.snapshotState();
        (botStatus,) = _run();
        botLiquid = botStatus == ReactiveAllocator.Status.Failed ? before : _liquid();
        vm.revertToState(snap);
        _configure(_foresightSettings(p));
        (fStatus,) = _run();
        fLiquid = _liquid();
    }

    function _assertDominates(Reallocation memory bot, Reallocation memory f) internal view {
        for (uint256 i; i < N_MARKETS; ++i) {
            assertLe(_amountFor(f.allocations, i), _amountFor(bot.allocations, i), "allocation above the bot's");
            assertGe(_amountFor(f.deallocations, i), _amountFor(bot.deallocations, i), "deallocation below the bot's");
        }
        assertTrue(_distinct(f), "one action per market");
        for (uint256 k; k < f.allocations.length; ++k) {
            assertGt(f.allocations[k].assets, 0, "no zero entries");
        }
        for (uint256 k; k < f.deallocations.length; ++k) {
            assertGt(f.deallocations[k].assets, 0, "no zero entries");
        }
    }

    /* TRIM */

    function test_trim_withholdsAllocationsHottestFirstAndRemovesEmptiedEntries() public {
        _depositIntoColdL();
        _publish(T.FLAG_GATE_OPEN, _q(0.97e18, 0.95e18, 1e18));
        (Reallocation memory bot, Reallocation memory f, ForesightStrategy.Trace memory t,) =
            _explain(_params(ForesightStrategy.Mode.FORECAST));

        assertEq(uint8(t.outcome), uint8(ForesightStrategy.Outcome.Adjusted));
        assertFalse(t.preposition);
        assertEq(t.added, 0);
        // The bot's plan is 5x maxMove (k = 0.2), so reaching the 15% floor after scaling takes a pre-shape cut of
        // 450 / 0.2 = 2,250: all of market 2 (forecast 100%) and the rest from market 1.
        assertApproxEqAbs(t.trimmed, 2_250 * USDC, USDC);
        assertEq(_amountFor(f.allocations, 2), 0);
        assertEq(f.allocations.length, 1, "market 2's entry is removed, not zeroed");
        // The trim comes off the allocations the allocator would actually fund (its feasibility cut, mirrored).
        uint256 funded = _min3(
            _amountFor(bot.allocations, 1) + _amountFor(bot.allocations, 2),
            _amountFor(bot.deallocations, 0),
            type(uint256).max
        );
        assertEq(_amountFor(f.allocations, 1) + t.trimmed, funded);
        assertEq(abi.encode(f.deallocations), abi.encode(bot.deallocations), "TRIM never touches deallocations");
        assertGe(t.withdrawableForesight, t.floor);
        _assertDominates(bot, f);

        (ReactiveAllocator.Status bs, uint256 bl, ReactiveAllocator.Status fs, uint256 fl) =
            _compare(_params(ForesightStrategy.Mode.FORECAST));
        assertEq(uint8(bs), uint8(ReactiveAllocator.Status.Executed));
        assertEq(uint8(fs), uint8(ReactiveAllocator.Status.Executed));
        assertGt(fl, bl + 400 * USDC, "about the floor's worth more stays withdrawable");
        assertGe(_idle(), 450 * USDC - USDC, "the floor is idle after the run");
    }

    function test_trim_keepsAllocationsIntoTheLiquidityMarket() public {
        // L is the hot market: Equalize moves the cold markets into L.
        for (uint256 i; i < N_MARKETS; ++i) {
            _lend(i, 1_000 * USDC);
        }
        _deposit(depositor, 3_000 * USDC);
        _seedDeallocate(0, 2_000 * USDC);
        _seedAllocate(1, 1_000 * USDC);
        _seedAllocate(2, 1_000 * USDC);
        _borrow(0, 1_900 * USDC);
        _borrow(1, 200 * USDC);
        _borrow(2, 200 * USDC);
        _publish(T.FLAG_GATE_OPEN, _q(1e18, 1e18, 1e18));
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.FORECAST);
        p.floorBps = 5_000; // supplying into L counts as withdrawable in W, so ask for more than the bot leaves
        (Reallocation memory bot, Reallocation memory f, ForesightStrategy.Trace memory t,) = _explain(p);
        assertGt(_amountFor(bot.allocations, 0), 0, "the bot allocates into L");
        assertEq(_amountFor(bot.allocations, 1) + _amountFor(bot.allocations, 2), 0, "and only into L");
        assertGt(t.need, 0);
        assertEq(uint8(t.outcome), uint8(ForesightStrategy.Outcome.Unchanged), "nothing to trim outside L");
        assertEq(abi.encode(f), abi.encode(bot));
    }

    function test_trim_noNeedReturnsTheBotPlan() public {
        _depositIntoColdL();
        _publish(T.FLAG_GATE_OPEN, _q(0.5e18, 0.95e18, 1e18)); // L stays liquid: forecast free 2,000 > floor
        (Reallocation memory bot, Reallocation memory f, ForesightStrategy.Trace memory t,) =
            _explain(_params(ForesightStrategy.Mode.FORECAST));
        assertEq(uint8(t.outcome), uint8(ForesightStrategy.Outcome.NoNeed));
        assertEq(abi.encode(f), abi.encode(bot));
    }

    /* PREPOSITION */

    function test_preposition_movesOutOfMarketsForecastToLockWhenTheBotMovesNothing() public {
        _equalHeat(1_200 * USDC); // u = 0.6 everywhere
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION, _q(0.99e18, 0.98e18, 0.99e18));
        (Reallocation memory bot, Reallocation memory f, ForesightStrategy.Trace memory t,) =
            _explain(_params(ForesightStrategy.Mode.FORECAST));

        assertEq(bot.deallocations.length + bot.allocations.length, 0, "Equalize moves nothing");
        assertEq(uint8(t.outcome), uint8(ForesightStrategy.Outcome.Adjusted));
        assertTrue(t.preposition);
        // Per market outside L: outflowCap x free x (1 - liqSafety) = 20% x 800 x 95% = 152; hottest first.
        assertApproxEqAbs(_amountFor(f.deallocations, 2), 152 * USDC, USDC);
        assertApproxEqAbs(_amountFor(f.deallocations, 1), 152 * USDC, USDC);
        // Then L: its forecast free liquidity (20) is below the position (1,000), so moving 146 lifts W to the floor.
        assertApproxEqAbs(_amountFor(f.deallocations, 0), 146 * USDC, 2 * USDC);
        assertApproxEqAbs(t.withdrawableForesight, t.floor, 2 * USDC);
        assertLe(t.added, 600 * USDC, "within maxMove");
        assertEq(f.deallocations[0].params.collateralToken, marketParams[2].collateralToken, "hottest first");
        _assertDominates(bot, f);

        (ReactiveAllocator.Status bs, uint256 bl, ReactiveAllocator.Status fs, uint256 fl) =
            _compare(_params(ForesightStrategy.Mode.FORECAST));
        assertEq(uint8(bs), uint8(ReactiveAllocator.Status.NoOp));
        assertEq(uint8(fs), uint8(ReactiveAllocator.Status.Executed));
        assertGe(fl, bl + 300 * USDC, "markets 1 and 2 moved to idle");
        assertApproxEqAbs(_idle(), t.added, 2);
    }

    function test_preposition_onlyWhenThePublishAllowsIt() public {
        _equalHeat(1_200 * USDC);
        _publish(T.FLAG_GATE_OPEN, _q(0.99e18, 0.98e18, 0.99e18)); // CALIBRATED: TRIM only
        (,, ForesightStrategy.Trace memory t,) = _explain(_params(ForesightStrategy.Mode.FORECAST));
        assertFalse(t.preposition);
        assertEq(uint8(t.outcome), uint8(ForesightStrategy.Outcome.Unchanged));
    }

    function test_preposition_totalWithinTheMoveRoomTheBotLeaves() public {
        _equalHeat(1_200 * USDC);
        ReactiveAllocator.Settings memory s = _botSettings();
        s.maxMoveBps = 500; // limit 150
        _configure(s);
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION, _q(0.99e18, 0.98e18, 0.99e18));
        (,, ForesightStrategy.Trace memory t,) = _explain(_params(ForesightStrategy.Mode.FORECAST));
        assertEq(t.maxMoveBps, 500, "maxMoveBps read from allocator.vaultConfig");
        assertApproxEqAbs(t.added, 150 * USDC, 1);
    }

    function test_preposition_skipsLockedMarketsAndClampsToFreeLiquidity() public {
        _equalHeat(1_200 * USDC);
        _borrow(2, 800 * USDC); // market 2 locked: u = 100%
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION, _q(0.99e18, 0.98e18, 1e18));
        (Reallocation memory bot, Reallocation memory f,,) = _explain(_params(ForesightStrategy.Mode.FORECAST));
        assertEq(_free(2), 0);
        assertEq(_amountFor(f.deallocations, 2), 0, "nothing can leave a locked market");
        for (uint256 k; k < f.deallocations.length; ++k) {
            uint256 i = _indexOf(f.deallocations[k].params);
            assertLe(
                f.deallocations[k].assets,
                _amountFor(bot.deallocations, i) + _free(i) * (10_000 - LIQ_SAFETY_BPS) / 10_000
            );
        }
        (,, ReactiveAllocator.Status fs,) = _compare(_params(ForesightStrategy.Mode.FORECAST));
        assertTrue(fs == ReactiveAllocator.Status.Executed || fs == ReactiveAllocator.Status.NoOp);
    }

    function _min3(uint256 a, uint256 b, uint256 c) internal pure returns (uint256 m) {
        m = a < b ? a : b;
        m = m < c ? m : c;
    }

    function _indexOf(MarketParams memory p) internal view returns (uint256) {
        for (uint256 i; i < N_MARKETS; ++i) {
            if (keccak256(abi.encode(p)) == Id.unwrap(_id(i))) return i;
        }
        revert("unknown market");
    }

    /* WIND-DOWN AND GATING */

    function test_windDown_keepsTrimInForceAfterTheGateCloses() public {
        _depositIntoColdL();
        _publish(T.FLAG_WIND_DOWN | T.FLAG_PREPOSITION, _q(0.97e18, 0.95e18, 1e18));
        (,, ForesightStrategy.Trace memory t,) = _explain(_params(ForesightStrategy.Mode.FORECAST));
        assertEq(uint8(t.outcome), uint8(ForesightStrategy.Outcome.Adjusted), "no snap-back");
        assertFalse(t.preposition, "wind-down never pre-positions");
        assertGt(t.trimmed, 0);
    }

    function test_windDown_expiresToTheBotPlan() public {
        _depositIntoColdL();
        _publish(T.FLAG_WIND_DOWN, _q(0.97e18, 0.95e18, 1e18));
        vm.warp(block.timestamp + TTL + 1);
        (Reallocation memory bot, Reallocation memory f, ForesightStrategy.Trace memory t,) =
            _explain(_params(ForesightStrategy.Mode.FORECAST));
        assertEq(uint8(t.outcome), uint8(ForesightStrategy.Outcome.Expired));
        assertEq(abi.encode(f), abi.encode(bot));
    }

    function test_gateClosed_runsExactlyLikeTheBot() public {
        _depositIntoColdL();
        _publish(T.FLAG_PREPOSITION, _q(0.97e18, 0.95e18, 1e18));
        uint256 snap = vm.snapshotState();
        (ReactiveAllocator.Status bs, uint256 bm) = _run();
        uint256[3] memory botSupply = [_vaultSupply(0), _vaultSupply(1), _vaultSupply(2)];
        vm.revertToState(snap);
        _configure(_foresightSettings(_params(ForesightStrategy.Mode.FORECAST)));
        (ReactiveAllocator.Status fs, uint256 fm) = _run();
        assertEq(uint8(fs), uint8(bs));
        assertEq(fm, bm, "same amount moved");
        for (uint256 i; i < N_MARKETS; ++i) {
            assertEq(_vaultSupply(i), botSupply[i], "same allocation");
        }
    }

    /* LIQUIDITY MARKET AND ALLOCATOR CONTEXT */

    function test_liquidityMarket_derivedExactlyAsTheAllocatorDoes() public {
        _depositIntoColdL();
        _publish(T.FLAG_GATE_OPEN, _q(0.97e18, 0.95e18, 1e18));
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.FORECAST);
        (,, ForesightStrategy.Trace memory t,) = _explain(p);
        assertEq(t.liquidityMarket, Id.unwrap(_id(0)));

        vm.prank(allocatorOwner);
        allocator.setLiquidityAdapterAndData(address(vault), address(adapter), abi.encode(marketParams[1]));
        (,, t,) = _explain(p);
        assertEq(t.liquidityMarket, Id.unwrap(_id(1)));

        vm.prank(allocatorOwner);
        allocator.setLiquidityAdapterAndData(address(vault), address(adapter), abi.encode(uint256(1)));
        (,, t,) = _explain(p);
        assertEq(t.liquidityMarket, bytes32(0), "liquidity data must be 160 bytes");

        vm.prank(allocatorOwner);
        allocator.setLiquidityAdapterAndData(address(vault), address(0), abi.encode(marketParams[0]));
        (,, t,) = _explain(p);
        assertEq(t.liquidityMarket, bytes32(0), "the liquidity adapter must be the snapshot's adapter");
    }

    function test_maxMoveBps_isReadFromTheAllocatorsVaultConfig() public {
        _depositIntoColdL();
        _publish(T.FLAG_GATE_OPEN, _q(0.97e18, 0.95e18, 1e18));
        (,, ForesightStrategy.Trace memory t,) = _explain(_params(ForesightStrategy.Mode.FORECAST));
        assertEq(t.maxMoveBps, MAX_MOVE_BPS);
    }

    /* STATIC MODE (control arm C2) */

    function test_static_usesCurrentUtilizationAndAlwaysPrepositions() public {
        _equalHeat(1_800 * USDC); // u = 0.9: L's free liquidity 200 < floor 450
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.STATIC);
        p.store = address(0);
        (Reallocation memory bot, Reallocation memory f, ForesightStrategy.Trace memory t,) = _explain(p);
        assertEq(uint8(t.outcome), uint8(ForesightStrategy.Outcome.Adjusted));
        assertTrue(t.preposition);
        assertApproxEqAbs(t.withdrawableBot, 200 * USDC, USDC);
        assertGt(t.added, 0);
        _assertDominates(bot, f);
    }

    /* NEVER REVERTS, FAILS CLOSED */

    function test_hostileStore_failsClosedToTheBot() public {
        _depositIntoColdL();
        HostileStore hostile = new HostileStore();
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.FORECAST);
        p.store = address(hostile);
        Reallocation memory bot = equalize.computeReallocation(_snapshot(), _equalizeParams());
        for (uint8 m; m <= uint8(HostileStore.Mode.BurnGas); ++m) {
            hostile.setMode(HostileStore.Mode(m));
            Reallocation memory f = strategy.computeReallocation(_snapshot(), abi.encode(p));
            assertEq(abi.encode(f), abi.encode(bot), string.concat("mode ", vm.toString(m)));
            (,, ForesightStrategy.Trace memory t,) = _explain(p);
            assertEq(uint8(t.outcome), uint8(ForesightStrategy.Outcome.StoreUnavailable));
        }
        // And through the allocator's staticcall: the run is the bot's.
        hostile.setMode(HostileStore.Mode.BurnGas);
        _configure(_foresightSettings(p));
        (ReactiveAllocator.Status fs,) = _run();
        assertEq(uint8(fs), uint8(ReactiveAllocator.Status.Executed));
    }

    function test_hostileAllocatorOrVault_failsClosedToTheBot() public {
        _depositIntoColdL();
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION, _q(0.97e18, 0.95e18, 1e18));
        HostileStore hostile = new HostileStore();
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.FORECAST);
        p.allocator = address(hostile);
        Reallocation memory bot = equalize.computeReallocation(_snapshot(), _equalizeParams());
        for (uint8 m; m <= uint8(HostileStore.Mode.BurnGas); ++m) {
            hostile.setMode(HostileStore.Mode(m));
            (,, ForesightStrategy.Trace memory t,) = _explain(p);
            assertEq(uint8(t.outcome), uint8(ForesightStrategy.Outcome.ContextUnavailable));
            assertEq(abi.encode(strategy.computeReallocation(_snapshot(), abi.encode(p))), abi.encode(bot));
        }
        p.allocator = makeAddr("noCode");
        (,, ForesightStrategy.Trace memory t2,) = _explain(p);
        assertEq(uint8(t2.outcome), uint8(ForesightStrategy.Outcome.ContextUnavailable));
    }

    /// @dev The allocator runbook pre-validates a strategy with an empty snapshot (RegisterVault.s.sol).
    function test_emptySnapshot_neverReverts() public {
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION, _q(1e18, 1e18, 1e18));
        VaultSnapshot memory empty;
        Reallocation memory r =
            strategy.computeReallocation(empty, abi.encode(_params(ForesightStrategy.Mode.FORECAST)));
        assertEq(r.deallocations.length + r.allocations.length, 0);
        r = strategy.computeReallocation(empty, abi.encode(_params(ForesightStrategy.Mode.STATIC)));
        assertEq(r.deallocations.length + r.allocations.length, 0);
    }

    function test_baseRevert_propagates() public {
        ScriptedStrategy scripted = new ScriptedStrategy();
        scripted.setMode(ScriptedStrategy.Mode.Revert);
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.FORECAST);
        p.base = scripted;
        VaultSnapshot memory s = _snapshot();
        vm.expectRevert(bytes("scripted revert"));
        strategy.computeReallocation(s, abi.encode(p));
    }

    function test_decodeParams_rejectsInvalidConfiguration() public {
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.FORECAST);
        p.base = IReallocationStrategy(address(0));
        vm.expectRevert(ForesightStrategy.InvalidParams.selector);
        strategy.decodeParams(abi.encode(p));
        p = _params(ForesightStrategy.Mode.FORECAST);
        p.liqSafetyBps = 10_001;
        vm.expectRevert(ForesightStrategy.InvalidParams.selector);
        strategy.decodeParams(abi.encode(p));
        p = _params(ForesightStrategy.Mode.FORECAST);
        p.floorBps = 10_001;
        vm.expectRevert(ForesightStrategy.InvalidParams.selector);
        strategy.decodeParams(abi.encode(p));
    }

    /* REPAIR: a base whose plan the allocator would reject */

    function test_repair_executablePlanWhereTheBotWouldFail() public {
        _equalHeat(1_900 * USDC); // free 100 per market
        ScriptedStrategy scripted = new ScriptedStrategy();
        MarketAction[] memory d = new MarketAction[](1);
        d[0] = MarketAction(marketParams[1], 500 * USDC); // above market 1's free liquidity: execute would revert
        MarketAction[] memory a = new MarketAction[](1);
        a[0] = MarketAction(marketParams[2], 500 * USDC);
        scripted.script(d, a);
        _configure(ReactiveAllocator.Settings(scripted, "", COOLDOWN, 10_000, 0, 0));
        uint256 snap = vm.snapshotState();
        (ReactiveAllocator.Status bs,) = _run();
        assertEq(uint8(bs), uint8(ReactiveAllocator.Status.Failed), "the bot's own plan fails");
        vm.revertToState(snap);

        _publish(T.FLAG_GATE_OPEN, _q(0.99e18, 0.99e18, 0.99e18));
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.FORECAST);
        p.base = scripted;
        p.baseParams = "";
        (Reallocation memory bot, Reallocation memory f, ForesightStrategy.Trace memory t,) = _explain(p);
        assertTrue(t.repaired);
        assertEq(_amountFor(f.deallocations, 1), _free(1), "clamped to the executable bound");
        assertEq(f.allocations.length, 0, "allocations outside L dropped");
        assertGt(_amountFor(bot.deallocations, 1), _amountFor(f.deallocations, 1));
        uint256 before = _liquid();
        ReactiveAllocator.Settings memory s = _foresightSettings(p);
        s.maxMoveBps = 10_000;
        s.liquidityReserveBps = 0;
        s.depositHeadroomBps = 0;
        _configure(s);
        (ReactiveAllocator.Status fs,) = _run();
        assertEq(uint8(fs), uint8(ReactiveAllocator.Status.Executed));
        assertGe(_liquid(), before, "at least the bot's no-op");
    }

    /* EXPLAIN */

    function test_explainVault_matchesExplainOnTheAllocatorsSnapshot() public {
        _depositIntoColdL();
        _publish(T.FLAG_GATE_OPEN, _q(0.97e18, 0.95e18, 1e18));
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.FORECAST);
        _configure(_foresightSettings(p));
        (
            Reallocation memory bot,
            Reallocation memory f,
            ForesightStrategy.Trace memory t,
            ForesightStrategy.MarketDiff[] memory d
        ) = strategy.explainVault(allocator, address(vault));
        (Reallocation memory bot2, Reallocation memory f2, ForesightStrategy.Trace memory t2,) = _explain(p);
        assertEq(abi.encode(bot), abi.encode(bot2));
        assertEq(abi.encode(f), abi.encode(f2));
        assertEq(abi.encode(t), abi.encode(t2));
        assertEq(d.length, N_MARKETS);
        assertEq(d[2].q90, 1e18);
        assertEq(d[2].botAllocated, _amountFor(bot.allocations, 2));
        assertEq(d[2].foresightAllocated, 0);
        assertEq(d[0].botDeallocated, d[0].foresightDeallocated);
        assertEq(t.header.epoch, epoch);
        assertEq(t.header.modelTag, MODEL_TAG);
        // computeReallocation returns exactly explain's Foresight plan.
        assertEq(abi.encode(strategy.computeReallocation(_snapshot(), abi.encode(p))), abi.encode(f));
    }
}
