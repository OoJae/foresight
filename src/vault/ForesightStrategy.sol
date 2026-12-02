// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {
    IReallocationStrategy,
    VaultSnapshot,
    MarketSnapshot,
    MarketAction,
    Reallocation
} from "@team/interfaces/IReallocationStrategy.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { MarketParams } from "@morpho-blue/interfaces/IMorpho.sol";
import { IVaultV2 } from "@vault-v2/interfaces/IVaultV2.sol";

import { IForecastStore, ForesightTypes as T } from "../interfaces/IForecastStore.sol";

/// @title ForesightStrategy
/// @notice A stateless `IReallocationStrategy` that wraps a base strategy (the team's `EqualizeUtilizationsStrategy`,
/// "the bot") and keeps a forecast withdrawable floor. With a valid, gate-open forecast it may only:
/// - TRIM: cut the bot's allocations, highest forecast first;
/// - PREPOSITION (when the publish allows it): add capped deallocations to idle, hottest markets first, then the
///   liquidity market L if its forecast free liquidity is below the vault's position there.
/// Otherwise (store unreadable, forecast expired, gate closed, context unreadable, nothing needed) it returns the bot's
/// plan unchanged, so parity with the bot holds by construction. See docs/vault.md and spec section 5.5.
/// @dev Guarantees (tests in test/vault/ForesightStrategy*.t.sol, through the real allocator, Morpho and Vault V2):
/// - Reverts only when the base strategy reverts, or on invalid `Params` (a configuration error, caught by the
///   allocator runbook's `computeReallocation(emptySnapshot, params)` pre-check). Every external read is a gas-capped
///   `staticcall` with bounded return data and a strict shape check; a failed or malformed read means "bot plan".
/// - Per market, proposed allocations are at most the bot's and deallocations at least the bot's (before the
///   allocator's `_shape`). Trimmed-to-zero entries are removed, never zeroed, because `_assertDistinct` runs before
///   `_nonZero`; a deallocation is only added to a market the plan no longer allocates to.
/// - Every deallocation is executable: the bot's own are clamped to min(vaultAssets, free), everything Foresight adds
///   to min(vaultAssets, free x (1 - liqSafety)) and outflowCap x free x (1 - liqSafety).
/// - The total added is at most max(0, maxMove x totalAssets - bot deallocations), and the plan's allocations are
///   pre-cut exactly as the allocator's feasibility step would cut the bot's, so `_shape`'s scaling never dilutes the
///   bot's own entries and an added deallocation never funds an allocation the bot could not make. Hence after
///   execution idle + withdrawable(L) is at least that of the bot's executable outcome.
contract ForesightStrategy is IReallocationStrategy {
    // Zero-initialized locals are intended, as in the team's code (its foundry.toml excludes this lint).
    // forge-lint: disable-start(uninitialized-local)
    /// @notice FORECAST reads the store; STATIC uses current utilization as the forecast (the C2 control arm).
    enum Mode {
        FORECAST,
        STATIC
    }

    /// @notice Why a run returned what it did (see `explain`).
    enum Outcome {
        StoreUnavailable, // the store read failed or was malformed: bot plan
        Expired, // validUntil < block.timestamp: bot plan
        GateClosed, // neither FLAG_GATE_OPEN nor FLAG_WIND_DOWN: bot plan
        ContextUnavailable, // the allocator or vault views could not be read: bot plan
        NoNeed, // forecast withdrawable after the bot plan already meets the floor: bot plan
        Unchanged, // a need, but nothing to trim and no PREPOSITION room: bot plan
        Adjusted // the plan differs from the bot's
    }

    /// @notice Per-vault configuration, ABI-encoded in the allocator's `Settings.params`.
    /// @param base The bot strategy (the team's Equalize) and `baseParams` its own params.
    /// @param allocator The `ReactiveAllocator` that calls this strategy (read for `maxMoveBps` and its market list).
    /// @param store The `ForecastStore` and `source` the publishing reactive contract (FORECAST mode only).
    /// @param floorBps Forecast withdrawable floor, in bps of total assets (FORECAST mode).
    /// @param maxExtraBps Most that one run may add to forecast withdrawable, in bps of total assets.
    /// @param outflowCapBps Most that PREPOSITION may add per market, in bps of that market's free liquidity.
    /// @param liqSafetyBps Share of a market's free liquidity Foresight's additions never touch.
    /// @param staticFloorBps The floor in STATIC mode.
    struct Params {
        IReallocationStrategy base;
        bytes baseParams;
        address allocator;
        Mode mode;
        address store;
        address source;
        uint16 floorBps;
        uint16 maxExtraBps;
        uint16 outflowCapBps;
        uint16 liqSafetyBps;
        uint16 staticFloorBps;
    }

    /// @notice What `explain` reports besides the two plans. Amounts in the vault's asset, forecasts in WAD.
    /// @param withdrawableBot Forecast withdrawable (idle + L's forecast-withdrawable part) after the bot's plan.
    /// @param withdrawableForesight The same after Foresight's plan.
    /// @param need min(floor - withdrawableBot, maxExtra), or 0.
    /// @param trimmed Total cut from the bot's allocations; `added` total deallocation added to idle.
    /// @param repaired The bot's plan was not executable as given (an out-of-scope, duplicate or zero-cap action, or a
    /// deallocation above min(vaultAssets, free)); Foresight returned an executable plan without non-L allocations.
    struct Trace {
        Mode mode;
        Outcome outcome;
        bool preposition;
        bool repaired;
        bytes32 liquidityMarket;
        uint256 maxMoveBps;
        IForecastStore.SourceState header;
        uint256 floor;
        uint256 withdrawableBot;
        uint256 withdrawableForesight;
        uint256 need;
        uint256 trimmed;
        uint256 added;
    }

    /// @notice One snapshot market: the forecast used and what each plan does there (before `_shape`).
    struct MarketDiff {
        bytes32 id;
        uint256 q90;
        uint256 botAllocated;
        uint256 foresightAllocated;
        uint256 botDeallocated;
        uint256 foresightDeallocated;
    }

    /// @dev Working state, indexed by snapshot market.
    struct Work {
        uint256 n;
        uint256 iL;
        uint256 registered;
        uint256 maxMoveBps;
        uint256 floorBps;
        bool preposition;
        uint256[] q;
        uint256[] a;
        uint256[] d;
        bool[] hasD;
        uint256[] aOrder;
        uint256 na;
        uint256[] dOrder;
        uint256 nd;
    }

    /// @dev Plan aggregates from which the allocator's scaling and forecast withdrawable follow in O(1).
    /// `liquidityNow` is L's forecast-withdrawable part before the run: min(vaultAssets_L, tsa_L x (1 - q90_L)).
    struct Agg {
        uint256 idle;
        uint256 limit;
        uint256 allocated;
        uint256 deallocated;
        uint256 allocatedOutsideL;
        uint256 deallocatedOutsideL;
        int256 netOutOfL;
        uint256 liquidityNow;
    }

    uint256 public constant MAX_BPS = 10_000;
    uint256 internal constant WAD = 1e18;
    uint256 internal constant NONE = type(uint256).max;
    /// @notice Gas cap for the store read and for each allocator or vault view.
    uint256 public constant STORE_GAS = 250_000;
    uint256 public constant VIEW_GAS = 100_000;

    error InvalidParams();

    /* STRATEGY */

    /// @inheritdoc IReallocationStrategy
    function computeReallocation(VaultSnapshot calldata snapshot, bytes calldata params)
        external
        view
        returns (Reallocation memory r)
    {
        VaultSnapshot memory s = snapshot;
        Params memory p = decodeParams(params);
        Reallocation memory bot = p.base.computeReallocation(s, p.baseParams);
        (r,,) = _plan(s, p, bot);
    }

    /// @notice The bot's plan, Foresight's plan and how and why they differ, for `snapshot` and `params`.
    function explain(VaultSnapshot calldata snapshot, bytes calldata params)
        external
        view
        returns (Reallocation memory bot, Reallocation memory foresight, Trace memory trace, MarketDiff[] memory diffs)
    {
        return _explain(snapshot, decodeParams(params));
    }

    /// @notice `explain` for `vault` as `allocator` would see it now (its snapshot and its configured params). A view
    /// helper for dashboards: it reverts if the vault is unknown or not configured with this strategy.
    function explainVault(ReactiveAllocator allocator, address vault)
        external
        view
        returns (Reallocation memory bot, Reallocation memory foresight, Trace memory trace, MarketDiff[] memory diffs)
    {
        VaultSnapshot memory s = allocator.takeSnapshot(vault);
        return _explain(s, decodeParams(allocator.vaultConfig(vault).settings.params));
    }

    /// @notice Decodes and validates `Params`. Reverts `InvalidParams` on a zero base or a bps above 100%.
    function decodeParams(bytes memory params) public pure returns (Params memory p) {
        p = abi.decode(params, (Params));
        if (
            address(p.base) == address(0) || p.floorBps > MAX_BPS || p.maxExtraBps > MAX_BPS
                || p.outflowCapBps > MAX_BPS || p.liqSafetyBps > MAX_BPS || p.staticFloorBps > MAX_BPS
        ) revert InvalidParams();
    }

    /* PLAN */

    function _explain(VaultSnapshot memory s, Params memory p)
        internal
        view
        returns (Reallocation memory bot, Reallocation memory foresight, Trace memory trace, MarketDiff[] memory diffs)
    {
        bot = p.base.computeReallocation(s, p.baseParams);
        Work memory w;
        (foresight, trace, w) = _plan(s, p, bot);
        diffs = new MarketDiff[](s.markets.length);
        for (uint256 i; i < diffs.length; ++i) {
            bytes32 id = s.markets[i].id;
            diffs[i].id = id;
            diffs[i].q90 = w.q.length > i ? w.q[i] : _utilization(s.markets[i]);
            diffs[i].botAllocated = _amountFor(bot.allocations, id);
            diffs[i].botDeallocated = _amountFor(bot.deallocations, id);
            diffs[i].foresightAllocated = _amountFor(foresight.allocations, id);
            diffs[i].foresightDeallocated = _amountFor(foresight.deallocations, id);
        }
    }

    /// @dev Spec 5.5, steps 2 to 6. Returns `bot` itself whenever the outcome is not `Adjusted`.
    /// Sizing is done on the plan the allocator will execute: its feasibility cut is mirrored on the plan itself, and
    /// its maxMove scaling k = min(1, limit / max(allocated, deallocated)) is mirrored in `_forecastWithdrawable`, so a
    /// bot plan many times larger than maxMove does not dilute the trim. The allocator's headroom and reserve steps
    /// only cut allocations, which can only add withdrawable, so leaving them out sizes conservatively.
    function _plan(VaultSnapshot memory s, Params memory p, Reallocation memory bot)
        internal
        view
        returns (Reallocation memory f, Trace memory t, Work memory w)
    {
        f = bot;
        t.mode = p.mode;
        bool go;
        (go, w) = _context(s, p, t);
        if (!go) return (f, t, w);

        _load(s, bot, w, t);
        _mirrorFeasibility(s, w);
        Agg memory g = _aggregate(s, w);

        t.withdrawableBot = _forecastWithdrawable(g, 0, 0, 0);
        t.floor = s.totalAssets * w.floorBps / MAX_BPS;
        uint256 target = _min(t.floor, t.withdrawableBot + s.totalAssets * p.maxExtraBps / MAX_BPS);
        if (target > t.withdrawableBot) t.need = target - t.withdrawableBot;
        if (t.need == 0 && !t.repaired) {
            t.outcome = Outcome.NoNeed;
            t.withdrawableForesight = t.withdrawableBot;
            return (f, t, w);
        }

        // TRIM: the smallest cut outside L that reaches the target (or everything outside L).
        uint256 trim = t.need == 0 ? 0 : _search(g, target, 0, 0, g.allocatedOutsideL, 0);
        _trim(w, trim);
        t.trimmed = trim;

        // PREPOSITION: deallocations to idle within the room the bot leaves under maxMove.
        uint256 add;
        uint256 addL;
        if (w.preposition && _forecastWithdrawable(g, trim, 0, 0) < target && g.deallocated < g.limit) {
            (add, addL) = _preposition(s, p, w, g, target, trim);
        }
        t.added = add + addL;
        t.withdrawableForesight = _forecastWithdrawable(g, trim, add, addL);

        if (t.trimmed + t.added == 0 && !t.repaired) {
            t.outcome = Outcome.Unchanged;
            return (f, t, w);
        }
        t.outcome = Outcome.Adjusted;
        f = _build(s, w);
    }

    /// @dev Reads the forecast (or, in STATIC mode, current utilization) and the allocator's bounds. `go` is false,
    /// with `t.outcome` set, whenever the bot plan must be returned unchanged. Expiry is judged on the vault chain's
    /// block time, which is what `validUntil` was computed from.
    // forge-lint: disable-next-item(boolean-cst, block-timestamp)
    function _context(VaultSnapshot memory s, Params memory p, Trace memory t)
        internal
        view
        returns (bool go, Work memory w)
    {
        uint256 n = s.markets.length;
        w.n = n;
        w.q = new uint256[](n);
        if (p.mode == Mode.FORECAST) {
            (bool ok, IForecastStore.SourceState memory h, uint64[] memory q90) = _readStore(p.store, p.source, s);
            if (!ok) {
                t.outcome = Outcome.StoreUnavailable;
                return (false, w);
            }
            t.header = h;
            if (h.validUntil < block.timestamp) {
                t.outcome = Outcome.Expired;
                return (false, w);
            }
            if (h.flags & (T.FLAG_GATE_OPEN | T.FLAG_WIND_DOWN) == 0) {
                t.outcome = Outcome.GateClosed;
                return (false, w);
            }
            // windDown keeps the last q90 in force in TRIM mode only (spec 4.3: no snap-back, no new extraction).
            w.preposition = h.flags & T.FLAG_PREPOSITION != 0 && h.flags & T.FLAG_WIND_DOWN == 0;
            w.floorBps = p.floorBps;
            for (uint256 i; i < n; ++i) {
                // A missing forecast (q90 = 0) is read as persistence: the market's current utilization.
                w.q[i] = q90[i] == 0 ? _utilization(s.markets[i]) : _min(q90[i], WAD);
            }
        } else {
            w.preposition = true;
            w.floorBps = p.staticFloorBps;
            for (uint256 i; i < n; ++i) {
                w.q[i] = _utilization(s.markets[i]);
            }
        }
        t.preposition = w.preposition;

        bool ctx;
        (ctx, w.maxMoveBps, w.registered) = _readAllocator(p.allocator, s.vault);
        bytes32 liquidityMarket;
        if (ctx) (ctx, liquidityMarket) = _readLiquidityMarket(s.vault, s.adapter);
        if (!ctx) {
            t.outcome = Outcome.ContextUnavailable;
            return (false, w);
        }
        t.maxMoveBps = w.maxMoveBps;
        t.liquidityMarket = liquidityMarket;
        w.iL = NONE;
        if (liquidityMarket != bytes32(0)) {
            for (uint256 i; i < n; ++i) {
                if (s.markets[i].id == liquidityMarket) {
                    w.iL = i;
                    break;
                }
            }
        }
        return (true, w);
    }

    /// @dev Maps the bot's plan onto snapshot indices. What the allocator would reject (out of scope, duplicate,
    /// zero cap) is dropped and the bot's deallocations are clamped to min(vaultAssets, free); any such repair means
    /// the bot's plan would likely fail (a no-op), so non-L allocations are dropped too.
    function _load(VaultSnapshot memory s, Reallocation memory bot, Work memory w, Trace memory t) internal pure {
        uint256 n = w.n;
        w.a = new uint256[](n);
        w.d = new uint256[](n);
        w.hasD = new bool[](n);
        w.aOrder = new uint256[](n);
        w.dOrder = new uint256[](n);
        bool[] memory used = new bool[](n);

        for (uint256 k; k < bot.deallocations.length; ++k) {
            uint256 i = _indexOf(s, bot.deallocations[k].params);
            if (i == NONE || used[i]) {
                t.repaired = true;
                continue;
            }
            used[i] = true;
            MarketSnapshot memory m = s.markets[i];
            uint256 executable = _min(m.vaultAssets, _free(m));
            uint256 amount = bot.deallocations[k].assets;
            if (amount > executable) {
                amount = executable;
                t.repaired = true;
            }
            w.d[i] = amount;
            w.hasD[i] = true;
            w.dOrder[w.nd++] = i;
        }
        for (uint256 k; k < bot.allocations.length; ++k) {
            uint256 i = _indexOf(s, bot.allocations[k].params);
            if (i == NONE || used[i] || s.markets[i].absoluteCap == 0) {
                t.repaired = true;
                continue;
            }
            used[i] = true;
            w.a[i] = bot.allocations[k].assets;
            w.aOrder[w.na++] = i;
        }
        if (t.repaired) {
            for (uint256 k; k < w.na; ++k) {
                uint256 i = w.aOrder[k];
                if (i != w.iL) w.a[i] = 0;
            }
        }
    }

    /// @dev The allocator's feasibility step (`_shape`, bound 2), applied to the bot's deallocations: allocations to
    /// markets held but no longer registered are dropped, then allocations are cut, in order, to deallocations + idle.
    function _mirrorFeasibility(VaultSnapshot memory s, Work memory w) internal pure {
        uint256 available = s.idleAssets;
        for (uint256 k; k < w.nd; ++k) {
            available += w.d[w.dOrder[k]];
        }
        uint256 allocated;
        for (uint256 k; k < w.na; ++k) {
            uint256 i = w.aOrder[k];
            if (i >= w.registered) w.a[i] = 0;
            uint256 room = available - allocated;
            if (w.a[i] > room) w.a[i] = room;
            allocated += w.a[i];
        }
    }

    /// @dev Spec 5.5 step 4: cut `amount` from allocations outside L, highest forecast first. Each unit cut stays
    /// idle. Allocations into L are kept: cutting them adds nothing withdrawable, and a smaller total could raise the
    /// allocator's scale factor for the bot's own allocations.
    function _trim(Work memory w, uint256 amount) internal pure {
        uint256[] memory order = _hottestFirst(w.q, w.aOrder, w.na);
        for (uint256 k; k < order.length && amount > 0; ++k) {
            uint256 i = order[k];
            if (i == w.iL || w.a[i] == 0) continue;
            uint256 cut = _min(w.a[i], amount);
            w.a[i] -= cut;
            amount -= cut;
        }
    }

    /// @dev Spec 5.5 step 5: deallocations to idle, one entry per market, hottest markets first, then L, within
    /// room = limit - (bot deallocations), so the allocator never scales the bot's own entries down for them.
    /// Returns what was added outside L and in L.
    function _preposition(
        VaultSnapshot memory s,
        Params memory p,
        Work memory w,
        Agg memory g,
        uint256 target,
        uint256 trim
    ) internal pure returns (uint256 add, uint256 addL) {
        uint256 room = g.limit - g.deallocated;
        uint256[] memory all = new uint256[](w.n);
        for (uint256 i; i < w.n; ++i) {
            all[i] = i;
        }
        uint256[] memory order = _hottestFirst(w.q, all, w.n);
        uint256[] memory caps = new uint256[](w.n);
        uint256 capacity;
        for (uint256 i; i < w.n; ++i) {
            // A deallocation where the plan still allocates would fail `_assertDistinct`.
            if (i == w.iL || w.a[i] > 0) continue;
            caps[i] = _addable(s.markets[i], w.d[i], p);
            capacity += caps[i];
        }

        add = _search(g, target, trim, 0, _min(capacity, room), 1);
        uint256 left = add;
        for (uint256 k; k < order.length && left > 0; ++k) {
            uint256 i = order[k];
            uint256 x = _min(caps[i], left);
            if (x == 0) continue;
            _addDeallocation(w, i, x);
            left -= x;
        }

        // L last. Moving x out of L adds at most k x minus L's forecast-withdrawable part, so this only acts when L's
        // forecast free liquidity is below the vault's position there; otherwise the search finds no gain.
        uint256 iL = w.iL;
        if (iL == NONE || w.a[iL] > 0 || _forecastWithdrawable(g, trim, add, 0) >= target) return (add, 0);
        uint256 hi = _min(_addable(s.markets[iL], w.d[iL], p), room - add);
        addL = _search(g, target, trim, add, hi, 2);
        if (_forecastWithdrawable(g, trim, add, addL) <= _forecastWithdrawable(g, trim, add, 0)) return (add, 0);
        _addDeallocation(w, iL, addL);
    }

    function _addDeallocation(Work memory w, uint256 i, uint256 amount) internal pure {
        if (!w.hasD[i]) {
            w.hasD[i] = true;
            w.dOrder[w.nd++] = i;
        }
        w.d[i] += amount;
    }

    /// @dev What Foresight may add to market `m`'s deallocation `current`: at most outflowCap x free x (1 - liqSafety),
    /// and the merged total at most min(vaultAssets, free x (1 - liqSafety)).
    function _addable(MarketSnapshot memory m, uint256 current, Params memory p) internal pure returns (uint256) {
        uint256 keep = _free(m) * (MAX_BPS - p.liqSafetyBps);
        uint256 ceiling = _min(m.vaultAssets, keep / MAX_BPS);
        if (ceiling <= current) return 0;
        return _min(ceiling - current, keep * p.outflowCapBps / (MAX_BPS * MAX_BPS));
    }

    /* FORECAST WITHDRAWABLE */

    // Signed casts below convert amounts bounded by Morpho's uint128 totals; they cannot truncate.
    // forge-lint: disable-start(unsafe-typecast)

    function _aggregate(VaultSnapshot memory s, Work memory w) internal pure returns (Agg memory g) {
        g.idle = s.idleAssets;
        g.limit = s.totalAssets * w.maxMoveBps / MAX_BPS;
        for (uint256 i; i < w.n; ++i) {
            g.allocated += w.a[i];
            g.deallocated += w.d[i];
            if (i == w.iL) continue;
            g.allocatedOutsideL += w.a[i];
            g.deallocatedOutsideL += w.d[i];
        }
        if (w.iL == NONE) return g;
        MarketSnapshot memory m = s.markets[w.iL];
        g.netOutOfL = int256(w.d[w.iL]) - int256(w.a[w.iL]);
        g.liquidityNow = _min(m.vaultAssets, m.totalSupplyAssets * (WAD - w.q[w.iL]) / WAD);
    }

    /// @dev Spec 5.5's W = idle' + max(0, min(vA_L', tsa_L (1 - q90_L) + A_L - D_L)) for the plan the allocator will
    /// execute: the current plan with `trim` cut outside L, and `add` (outside L) and `addL` (in L) deallocations
    /// added, scaled by k = min(1, limit / max(allocated, deallocated)). With L's net outflow n = k (D_L - A_L):
    /// W = idle + k (D_nL - A_nL) + max(n, min(vA_L, tsa_L (1 - q90_L))). Without L the last term is 0.
    /// Non-decreasing in `trim`, `add` and `addL` (docs/vault.md).
    function _forecastWithdrawable(Agg memory g, uint256 trim, uint256 add, uint256 addL)
        internal
        pure
        returns (uint256)
    {
        uint256 allocated = g.allocated - trim;
        uint256 deallocated = g.deallocated + add + addL;
        uint256 larger = allocated > deallocated ? allocated : deallocated;
        (uint256 kNum, uint256 kDen) = larger > g.limit ? (g.limit, larger) : (1, 1);
        int256 net = int256(g.deallocatedOutsideL + add) - int256(g.allocatedOutsideL - trim);
        int256 wL = (g.netOutOfL + int256(addL)) * int256(kNum) / int256(kDen);
        if (wL < int256(g.liquidityNow)) wL = int256(g.liquidityNow);
        int256 total = int256(g.idle) + net * int256(kNum) / int256(kDen) + wL;
        return total > 0 ? uint256(total) : 0;
    }

    /// @dev An amount in [0, hi] on `axis` (0 trim, 1 add, 2 addL) at which forecast withdrawable reaches `target`
    /// (`hi` if none does), at most 2^-20 of `hi` above the smallest such amount. Bisection on a monotone function,
    /// at most about 21 steps of O(1) each; on the add axes it starts from `_linearGuess`, which brackets the exact
    /// answer within a few units, so it takes about five. The returned amount always reaches the target.
    function _search(Agg memory g, uint256 target, uint256 trim, uint256 add, uint256 hi, uint256 axis)
        internal
        pure
        returns (uint256)
    {
        if (_at(g, trim, add, hi, axis) < target) return hi;
        if (_at(g, trim, add, 0, axis) >= target) return 0;
        uint256 lo;
        if (axis != 0) {
            uint256 guess = _linearGuess(g, target, trim, add, axis);
            uint256 up = guess + 2 < hi ? guess + 2 : hi;
            if (_at(g, trim, add, up, axis) >= target) {
                hi = up;
                uint256 down = guess > 2 ? guess - 2 : 0;
                if (_at(g, trim, add, down, axis) < target) lo = down;
            }
        }
        uint256 precision = hi >> 20;
        while (hi - lo > 1 && hi - lo > precision) {
            uint256 mid = lo + (hi - lo) / 2;
            if (_at(g, trim, add, mid, axis) >= target) hi = mid;
            else lo = mid;
        }
        return hi;
    }

    /// @dev On the add axes the plan's deallocations stay within `limit` (the move room), so the scale factor
    /// k = kNum / kDen depends on allocations only and W is linear in the amount: solve it directly.
    function _linearGuess(Agg memory g, uint256 target, uint256 trim, uint256 add, uint256 axis)
        internal
        pure
        returns (uint256)
    {
        uint256 allocated = g.allocated - trim;
        (int256 kNum, int256 kDen) = allocated > g.limit ? (int256(g.limit), int256(allocated)) : (int256(1), int256(1));
        if (kNum == 0) return 0;
        int256 net = int256(g.deallocatedOutsideL + add) - int256(g.allocatedOutsideL - trim);
        int256 x;
        if (axis == 1) {
            int256 wL = g.netOutOfL * kNum / kDen;
            if (wL < int256(g.liquidityNow)) wL = int256(g.liquidityNow);
            // idle + (net + x) k + wL >= target
            x = (int256(target) - int256(g.idle) - wL) * kDen / kNum - net + 1;
        } else {
            // idle + net k + (netOutOfL + x) k >= target
            x = (int256(target) - int256(g.idle) - net * kNum / kDen) * kDen / kNum - g.netOutOfL + 1;
        }
        return x > 0 ? uint256(x) : 0;
    }

    function _at(Agg memory g, uint256 trim, uint256 add, uint256 v, uint256 axis) internal pure returns (uint256) {
        if (axis == 0) return _forecastWithdrawable(g, v, 0, 0);
        if (axis == 1) return _forecastWithdrawable(g, trim, v, 0);
        return _forecastWithdrawable(g, trim, add, v);
    }

    /// @dev Foresight's plan: deallocations in the bot's order then added markets, allocations in the bot's order,
    /// zero entries removed.
    function _build(VaultSnapshot memory s, Work memory w) internal pure returns (Reallocation memory f) {
        f.deallocations = _actions(s, w.d, w.dOrder, w.nd);
        f.allocations = _actions(s, w.a, w.aOrder, w.na);
    }

    function _actions(VaultSnapshot memory s, uint256[] memory amounts, uint256[] memory order, uint256 len)
        internal
        pure
        returns (MarketAction[] memory out)
    {
        uint256 count;
        for (uint256 k; k < len; ++k) {
            if (amounts[order[k]] > 0) ++count;
        }
        out = new MarketAction[](count);
        count = 0;
        for (uint256 k; k < len; ++k) {
            uint256 i = order[k];
            if (amounts[i] > 0) out[count++] = MarketAction(s.markets[i].params, amounts[i]);
        }
    }

    // forge-lint: disable-end(unsafe-typecast)

    /* READS (gas-capped, bounded, shape-checked; never revert) */

    // Every narrowing cast below follows an explicit range check; (bool, value) returns are not misused constants.
    // forge-lint: disable-start(unsafe-typecast, boolean-cst)

    /// @dev `store.getMany(source, ids)` for every snapshot market, accepted only in its exact canonical encoding.
    function _readStore(address store, address source, VaultSnapshot memory s)
        internal
        view
        returns (bool ok, IForecastStore.SourceState memory h, uint64[] memory q90)
    {
        uint256 n = s.markets.length;
        bytes32[] memory ids = new bytes32[](n);
        for (uint256 i; i < n; ++i) {
            ids[i] = s.markets[i].id;
        }
        uint256 expected = 0xc0 + 0x20 * n;
        (bool success, bytes memory ret, uint256 size) =
            _view(store, abi.encodeCall(IForecastStore.getMany, (source, ids)), STORE_GAS, expected);
        if (!success || size != expected) return (false, h, q90);
        uint256 epoch = _word(ret, 0x00);
        uint256 validUntil = _word(ret, 0x20);
        uint256 flags = _word(ret, 0x40);
        if (
            epoch > type(uint64).max || validUntil > type(uint64).max || flags > type(uint8).max
                || _word(ret, 0x80) != 0xa0 || _word(ret, 0xa0) != n
        ) return (false, h, q90);
        q90 = new uint64[](n);
        for (uint256 i; i < n; ++i) {
            uint256 q = _word(ret, 0xc0 + 0x20 * i);
            if (q > type(uint64).max) return (false, h, q90);
            q90[i] = uint64(q);
        }
        h = IForecastStore.SourceState(uint64(epoch), uint64(validUntil), uint8(flags), bytes32(_word(ret, 0x60)));
        ok = true;
    }

    /// @dev `maxMoveBps` from `allocator.vaultConfig(vault)` and the registered-market count from
    /// `allocator.markets(vault)`. VaultConfig is dynamic: [0x20][registered, paused, lastRun, adapter, 0xa0]
    /// [strategy, params offset, cooldown, maxMoveBps, ...], so maxMoveBps is the word at 0x120.
    function _readAllocator(address allocator, address vault)
        internal
        view
        returns (bool ok, uint256 maxMoveBps, uint256 registered)
    {
        (bool success, bytes memory ret, uint256 size) =
            _view(allocator, abi.encodeCall(ReactiveAllocator.vaultConfig, (vault)), VIEW_GAS, 0x180);
        if (!success || size < 0x180 || _word(ret, 0x00) != 0x20 || _word(ret, 0xa0) != 0xa0) return (false, 0, 0);
        maxMoveBps = _word(ret, 0x120);
        if (maxMoveBps > MAX_BPS) return (false, 0, 0);

        (success, ret, size) = _view(allocator, abi.encodeCall(ReactiveAllocator.markets, (vault)), VIEW_GAS, 0x40);
        if (!success || size < 0x40 || _word(ret, 0x00) != 0x20) return (false, 0, 0);
        registered = _word(ret, 0x20);
        if (registered > 256 || size != 0x40 + 0xa0 * registered) return (false, 0, 0);
        ok = true;
    }

    /// @dev The liquidity market exactly as the allocator derives it (`_liquidityMarket`): the vault's liquidity
    /// adapter must be the snapshot's adapter and its liquidity data 160 bytes (abi-encoded MarketParams); otherwise
    /// there is none (zero), which is not a failure.
    function _readLiquidityMarket(address vault, address adapter) internal view returns (bool ok, bytes32 id) {
        (bool success, bytes memory ret, uint256 size) =
            _view(vault, abi.encodeCall(IVaultV2.liquidityAdapter, ()), VIEW_GAS, 0x20);
        if (!success || size != 0x20 || _word(ret, 0x00) > type(uint160).max) return (false, 0);
        if (address(uint160(_word(ret, 0x00))) != adapter) return (true, 0);

        (success, ret, size) = _view(vault, abi.encodeCall(IVaultV2.liquidityData, ()), VIEW_GAS, 0xe0);
        if (!success || size < 0x40 || _word(ret, 0x00) != 0x20) return (false, 0);
        if (_word(ret, 0x20) != 160) return (true, 0);
        if (size < 0xe0) return (false, 0);
        assembly ("memory-safe") {
            id := keccak256(add(ret, 0x60), 160)
        }
        ok = true;
    }

    /// @dev A `staticcall` with at most `gasCap` gas that copies at most `maxCopy` bytes of return data and reports
    /// the full return size. Never reverts.
    function _view(address target, bytes memory data, uint256 gasCap, uint256 maxCopy)
        internal
        view
        returns (bool ok, bytes memory ret, uint256 size)
    {
        assembly ("memory-safe") {
            ok := staticcall(gasCap, target, add(data, 0x20), mload(data), 0, 0)
            size := returndatasize()
            let copy := size
            if gt(copy, maxCopy) { copy := maxCopy }
            ret := mload(0x40)
            mstore(ret, copy)
            returndatacopy(add(ret, 0x20), 0, copy)
            mstore(0x40, add(add(ret, 0x20), and(add(copy, 0x1f), not(0x1f))))
        }
    }

    /// @dev The word at byte `offset` of `b`; callers have checked `offset + 32 <= b.length`.
    function _word(bytes memory b, uint256 offset) internal pure returns (uint256 w) {
        assembly ("memory-safe") {
            w := mload(add(add(b, 0x20), offset))
        }
    }

    // forge-lint: disable-end(unsafe-typecast, boolean-cst)

    /* MATH AND LOOKUPS */

    /// @dev Indices `idx[0..len)` sorted by forecast, highest first; ties keep their order.
    function _hottestFirst(uint256[] memory q, uint256[] memory idx, uint256 len)
        internal
        pure
        returns (uint256[] memory out)
    {
        out = new uint256[](len);
        for (uint256 k; k < len; ++k) {
            uint256 v = idx[k];
            uint256 j = k;
            while (j > 0 && q[out[j - 1]] < q[v]) {
                out[j] = out[j - 1];
                --j;
            }
            out[j] = v;
        }
    }

    function _indexOf(VaultSnapshot memory s, MarketParams memory params) internal pure returns (uint256) {
        bytes32 id = keccak256(abi.encode(params));
        for (uint256 i; i < s.markets.length; ++i) {
            if (s.markets[i].id == id) return i;
        }
        return NONE;
    }

    function _amountFor(MarketAction[] memory actions, bytes32 id) internal pure returns (uint256 total) {
        for (uint256 k; k < actions.length; ++k) {
            if (keccak256(abi.encode(actions[k].params)) == id) total += actions[k].assets;
        }
    }

    function _utilization(MarketSnapshot memory m) internal pure returns (uint256) {
        if (m.totalSupplyAssets == 0) return 0;
        return _min(m.totalBorrowAssets * WAD / m.totalSupplyAssets, WAD);
    }

    function _free(MarketSnapshot memory m) internal pure returns (uint256) {
        return m.totalSupplyAssets > m.totalBorrowAssets ? m.totalSupplyAssets - m.totalBorrowAssets : 0;
    }

    function _min(uint256 a, uint256 b) internal pure returns (uint256) {
        return a < b ? a : b;
    }
    // forge-lint: disable-end(uninitialized-local)
}
