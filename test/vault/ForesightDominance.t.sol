// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { VaultSnapshot, Reallocation } from "@team/interfaces/IReallocationStrategy.sol";

import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";

import { VaultTestBase } from "./helpers/VaultTestBase.sol";

/// @notice Spec 5.5's invariant, fuzzed through the team's real `_shape` and `execute` on real Morpho and Vault V2,
/// including locked markets (u = 100%). From the same state, the allocator runs once with the bot (Equalize) and once
/// with ForesightStrategy (FORECAST or STATIC, TRIM or PREPOSITION, wind-down, random forecasts and parameters):
/// (a) idle + withdrawable(L) after Foresight's run >= after the bot's executable outcome (a failed bot run counts as
///     a no-op), up to `ROUNDING` wei of per-action rounding in `_shape` and Morpho's share math;
/// (b) Foresight's run is Executed, NoOp or Cooldown, never Failed;
/// (c) before shaping, per market, Foresight allocates at most and deallocates at least what the bot does, with one
///     non-zero action per market.
/// Runs: 512 by default, 4096 with FOUNDRY_PROFILE=ci.
contract ForesightDominanceTest is VaultTestBase {
    uint256 internal constant USDC = 1e6;
    /// @dev `_shape` rounds each scaled allocation down and deallocation up, and Morpho rounds shares, so two plans
    /// that are equal in exact arithmetic can differ by a few wei per action (at most 6 actions here).
    uint256 internal constant ROUNDING = 12;

    struct World {
        uint256[3] lend;
        uint256 deposit;
        uint256[2] toMarkets;
        uint256 toIdle;
        uint256[3] borrowBps;
        uint64[3] q90;
        uint8 flags;
        bool staticMode;
        uint16 floorBps;
        uint16 maxExtraBps;
        uint16 outflowCapBps;
        uint16 liqSafetyBps;
        uint16 maxMoveBps;
        uint16 reserveBps;
        uint16 headroomBps;
        uint32 elapsed;
    }

    function setUp() public {
        _deployStack();
    }

    function _build(World memory w) internal returns (ForesightStrategy.Params memory p) {
        for (uint256 i; i < N_MARKETS; ++i) {
            uint256 lent = bound(w.lend[i], 0, 5_000 * USDC);
            if (lent > 0) _lend(i, lent);
        }
        uint256 deposit = bound(w.deposit, 1 * USDC, 5_000 * USDC);
        _deposit(depositor, deposit); // lands in L
        uint256 m1 = bound(w.toMarkets[0], 0, deposit);
        uint256 m2 = bound(w.toMarkets[1], 0, deposit - m1);
        uint256 toIdle = bound(w.toIdle, 0, deposit - m1 - m2);
        _seedDeallocate(0, m1 + m2 + toIdle);
        _seedAllocate(1, m1);
        _seedAllocate(2, m2);
        for (uint256 i; i < N_MARKETS; ++i) {
            // One draw in four locks the market outright.
            uint256 bps = w.borrowBps[i] % 4 == 0 ? 10_000 : bound(w.borrowBps[i], 0, 10_000);
            uint256 amount = _free(i) * bps / 10_000;
            if (amount > 0) _borrow(i, amount);
        }
        vm.warp(block.timestamp + bound(w.elapsed, 0, 3 days));

        ReactiveAllocator.Settings memory s = _botSettings();
        s.maxMoveBps = uint16(bound(w.maxMoveBps, 1, 10_000));
        s.liquidityReserveBps = uint16(bound(w.reserveBps, 0, 10_000));
        s.depositHeadroomBps = uint16(bound(w.headroomBps, 0, 9_999));
        _configure(s);

        // Mostly an open gate or a wind-down, so Foresight acts; any flags otherwise.
        uint8 flags = w.flags;
        if (flags & 0xc0 != 0xc0) flags |= w.flags & 0x40 != 0 ? T.FLAG_WIND_DOWN : T.FLAG_GATE_OPEN;
        uint64[] memory q = new uint64[](N_MARKETS);
        for (uint256 i; i < N_MARKETS; ++i) {
            // One draw in eight is "no forecast for this market" (q90 = 0).
            q[i] = w.q90[i] % 8 == 0 ? 0 : uint64(bound(w.q90[i], 0, 1e18));
        }
        _publish(flags & 0x3f, q);

        p = _params(w.staticMode ? ForesightStrategy.Mode.STATIC : ForesightStrategy.Mode.FORECAST);
        p.floorBps = uint16(bound(w.floorBps, 0, 10_000));
        p.staticFloorBps = p.floorBps;
        p.maxExtraBps = uint16(bound(w.maxExtraBps, 0, 10_000));
        p.outflowCapBps = uint16(bound(w.outflowCapBps, 0, 10_000));
        p.liqSafetyBps = uint16(bound(w.liqSafetyBps, 0, 10_000));
    }

    function testFuzz_foresightDominatesTheBotsExecutableOutcome(World memory w) public {
        ForesightStrategy.Params memory p = _build(w);

        // (c) on the allocator's own snapshot, before shaping.
        VaultSnapshot memory s = _snapshot();
        Reallocation memory bot = equalize.computeReallocation(s, _equalizeParams());
        (, Reallocation memory f, ForesightStrategy.Trace memory t,) = strategy.explain(s, abi.encode(p));
        assertEq(abi.encode(strategy.computeReallocation(s, abi.encode(p))), abi.encode(f));
        assertFalse(t.repaired, "Equalize plans are always executable");
        for (uint256 i; i < N_MARKETS; ++i) {
            assertLe(_amountFor(f.allocations, i), _amountFor(bot.allocations, i), "(c) allocation");
            assertGe(_amountFor(f.deallocations, i), _amountFor(bot.deallocations, i), "(c) deallocation");
        }
        assertTrue(_distinct(f), "(c) one action per market");
        for (uint256 k; k < f.allocations.length; ++k) {
            assertGt(f.allocations[k].assets, 0);
        }
        for (uint256 k; k < f.deallocations.length; ++k) {
            assertGt(f.deallocations[k].assets, 0);
        }

        // (a) and (b) through the allocator.
        uint256 before = _liquid();
        uint256 snap = vm.snapshotState();
        (ReactiveAllocator.Status botStatus,) = _run();
        uint256 botLiquid = botStatus == ReactiveAllocator.Status.Failed ? before : _liquid();
        vm.revertToState(snap);

        ReactiveAllocator.Settings memory cfg = allocator.vaultConfig(address(vault)).settings;
        cfg.strategy = strategy;
        cfg.params = abi.encode(p);
        _configure(cfg);
        (ReactiveAllocator.Status fStatus,) = _run();
        assertTrue(
            fStatus == ReactiveAllocator.Status.Executed || fStatus == ReactiveAllocator.Status.NoOp
                || fStatus == ReactiveAllocator.Status.Cooldown,
            "(b) status"
        );
        assertGe(_liquid() + ROUNDING, botLiquid, "(a) liquidity");
    }

    /// @dev A trajectory: eight runs along Foresight's own path, the market moving between them (borrows up to a lock,
    /// new supply, time) and the forecast flapping between CLOSED, CALIBRATED, EARNED and wind-down. At every step
    /// (a) and (b) hold against the bot's run from the same state, so dominance does not depend on a fresh start.
    function testFuzz_trajectory_everyRunDominatesTheBotFromTheSameState(uint256 seed) public {
        World memory w;
        w.lend = [uint256(2_000 * USDC), 2_000 * USDC, 2_000 * USDC];
        w.deposit = 3_000 * USDC;
        w.toMarkets = [uint256(800 * USDC), 800 * USDC];
        w.borrowBps = [uint256(5_001), 8_001, 9_001];
        w.q90 = [uint64(1), 1, 1];
        w.maxMoveBps = MAX_MOVE_BPS;
        w.reserveBps = RESERVE_BPS;
        w.headroomBps = HEADROOM_BPS;
        w.floorBps = FLOOR_BPS;
        w.maxExtraBps = MAX_EXTRA_BPS;
        w.outflowCapBps = OUTFLOW_CAP_BPS;
        w.liqSafetyBps = LIQ_SAFETY_BPS;
        ForesightStrategy.Params memory p = _build(w);
        ReactiveAllocator.Settings memory fSettings = _foresightSettings(p);
        _configure(fSettings);

        for (uint256 step; step < 8; ++step) {
            uint256 r = uint256(keccak256(abi.encode(seed, step)));
            _move(r);
            _publish(_flagsFor(r), _q(uint64(r % 1e18), uint64((r >> 64) % 1e18), uint64((r >> 128) % 1e18)));

            uint256 before = _liquid();
            uint256 snap = vm.snapshotState();
            _configure(_botSettings());
            (ReactiveAllocator.Status bs,) = _run();
            uint256 botLiquid = bs == ReactiveAllocator.Status.Failed ? before : _liquid();
            vm.revertToState(snap);

            (ReactiveAllocator.Status fs,) = _run();
            assertTrue(fs != ReactiveAllocator.Status.Failed, "(b) no failed run along the path");
            assertGe(_liquid() + ROUNDING, botLiquid, "(a) at every step");
        }
    }

    /// @dev The fuzz domain is not vacuous: over 256 deterministic worlds drawn like the fuzzer's, every branch of
    /// the strategy fires (trim, additions outside L, additions from L, wind-down, STATIC, locked markets) and the
    /// smallest margin of (a) is reported.
    function test_fuzzDomain_exercisesEveryBranch() public {
        uint256[8] memory c; // trimmed, added, addedFromL, noNeed, standAside, windDown, static, locked
        int256 tightest = type(int256).max;
        for (uint256 n; n < 256; ++n) {
            World memory w = _world(uint256(keccak256(abi.encode("world", n))));
            uint256 snap = vm.snapshotState();
            ForesightStrategy.Params memory p = _build(w);
            VaultSnapshot memory s = _snapshot();
            (, Reallocation memory f, ForesightStrategy.Trace memory t,) = strategy.explain(s, abi.encode(p));
            if (t.trimmed > 0) ++c[0];
            if (t.added > 0) ++c[1];
            if (t.liquidityMarket != bytes32(0) && _amountFor(f.deallocations, 0) > 0 && t.added > 0) ++c[2];
            if (t.outcome == ForesightStrategy.Outcome.NoNeed) ++c[3];
            if (uint8(t.outcome) < uint8(ForesightStrategy.Outcome.NoNeed)) ++c[4];
            if (t.header.flags & T.FLAG_WIND_DOWN != 0 && t.outcome == ForesightStrategy.Outcome.Adjusted) ++c[5];
            if (t.mode == ForesightStrategy.Mode.STATIC && t.outcome == ForesightStrategy.Outcome.Adjusted) ++c[6];
            if (_free(0) == 0 || _free(1) == 0 || _free(2) == 0) ++c[7];

            uint256 inner = vm.snapshotState();
            (ReactiveAllocator.Status bs,) = _run();
            uint256 botLiquid = bs == ReactiveAllocator.Status.Failed ? 0 : _liquid();
            vm.revertToState(inner);
            ReactiveAllocator.Settings memory cfg = allocator.vaultConfig(address(vault)).settings;
            cfg.strategy = strategy;
            cfg.params = abi.encode(p);
            _configure(cfg);
            _run();
            if (bs != ReactiveAllocator.Status.Failed) {
                int256 margin = int256(_liquid()) - int256(botLiquid);
                if (margin < tightest) tightest = margin;
            }
            vm.revertToState(snap);
        }
        emit log_named_uint("worlds with a trim", c[0]);
        emit log_named_uint("worlds with added deallocations", c[1]);
        emit log_named_uint("  of which from L", c[2]);
        emit log_named_uint("worlds with no need", c[3]);
        emit log_named_uint("worlds where Foresight stood aside (closed, expired)", c[4]);
        emit log_named_uint("worlds adjusted under wind-down", c[5]);
        emit log_named_uint("worlds adjusted in STATIC mode", c[6]);
        emit log_named_uint("worlds with a locked market", c[7]);
        emit log_named_int("tightest margin of (a), wei", tightest);
        for (uint256 i; i < c.length; ++i) {
            assertGt(c[i], 0, string.concat("branch never exercised: ", vm.toString(i)));
        }
        assertGe(tightest, -int256(ROUNDING));
    }

    function _world(uint256 r) internal pure returns (World memory w) {
        uint256[24] memory x;
        for (uint256 i; i < x.length; ++i) {
            x[i] = uint256(keccak256(abi.encode(r, i)));
        }
        w.lend = [x[0], x[1], x[2]];
        w.deposit = x[3];
        w.toMarkets = [x[4], x[5]];
        w.toIdle = x[6] % 4 == 0 ? x[6] : 0;
        w.borrowBps = [x[7], x[8], x[9]];
        w.q90 = [uint64(x[10]), uint64(x[11]), uint64(x[12])];
        w.flags = uint8(x[13]);
        w.staticMode = x[14] % 4 == 0;
        w.floorBps = uint16(x[15] % 5_000);
        w.maxExtraBps = uint16(x[16]);
        w.outflowCapBps = uint16(x[17]);
        w.liqSafetyBps = uint16(x[18] % 2_000);
        w.maxMoveBps = uint16(x[19]);
        w.reserveBps = uint16(x[20] % 3_000);
        w.headroomBps = uint16(x[21]);
        w.elapsed = uint32(x[22] % 2 == 0 ? 0 : x[22]);
    }

    function _flagsFor(uint256 r) internal pure returns (uint8) {
        uint256 tier = r % 4;
        if (tier == 0) return 0; // CLOSED
        if (tier == 1) return T.FLAG_GATE_OPEN; // CALIBRATED
        if (tier == 2) return T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION; // EARNED
        return T.FLAG_WIND_DOWN; // downgrade
    }

    /// @dev Between runs: time passes, a borrower adds or repays, a lender may leave, the cooldown elapses.
    function _move(uint256 r) internal {
        vm.warp(block.timestamp + COOLDOWN + (r % 1 hours));
        uint256 i = (r >> 8) % N_MARKETS;
        uint256 borrow = _free(i) * ((r >> 24) % 10_001) / 10_000;
        uint256 lend = (r >> 40) % (1_000 * USDC);
        if ((r >> 16) % 3 == 0 && borrow > 0) _borrow(i, borrow);
        else if ((r >> 16) % 3 == 1 && lend > 0) _lend(i, lend);
    }
}
