// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";

import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { IVaultV2 } from "@vault-v2/interfaces/IVaultV2.sol";
import { Id, Market, MarketParams } from "@morpho-blue/interfaces/IMorpho.sol";

import { MorphoVaultFixture } from "@team-test/helpers/MorphoVaultFixture.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { EqualizeUtilizationsStrategy } from "@team/strategies/EqualizeUtilizationsStrategy.sol";
import {
    IReallocationStrategy,
    VaultSnapshot,
    MarketAction,
    Reallocation
} from "@team/interfaces/IReallocationStrategy.sol";

import { IForecastStore, ForesightTypes as T } from "../../../src/interfaces/IForecastStore.sol";
import { ForecastStore } from "../../../src/vault/ForecastStore.sol";
import { ForesightStrategy } from "../../../src/vault/ForesightStrategy.sol";

/// @notice The Base side of one Foresight arm on the team's own fixture: real Morpho Blue, AdaptiveCurveIrm, Vault V2
/// and MorphoMarketV1AdapterV2 (three markets, market 0 is the liquidity market L), the team's unmodified
/// `ReactiveAllocator` and `EqualizeUtilizationsStrategy` with the `deploy/example.json` settings, a `ForecastStore`
/// and a `ForesightStrategy`.
abstract contract VaultTestBase is MorphoVaultFixture {
    // Team defaults (deploy/example.json): cooldown 600 s, maxMove 2000, reserve 1000, headroom 1000, Equalize 250 bips.
    uint32 internal constant COOLDOWN = 600;
    uint16 internal constant MAX_MOVE_BPS = 2_000;
    uint16 internal constant RESERVE_BPS = 1_000;
    uint16 internal constant HEADROOM_BPS = 1_000;
    uint256 internal constant MIN_DELTA_BIPS = 250;
    // Spec 5.5 parameters for B and D.
    uint16 internal constant FLOOR_BPS = 1_500;
    uint16 internal constant MAX_EXTRA_BPS = 3_000;
    uint16 internal constant OUTFLOW_CAP_BPS = 2_000;
    uint16 internal constant LIQ_SAFETY_BPS = 500;
    uint32 internal constant MAX_TTL = 15 minutes;
    uint32 internal constant TTL = 15 minutes;
    bytes32 internal constant MODEL_TAG = keccak256("weightsHash");
    bytes32 internal constant REBALANCE_TOPIC = keccak256("RebalanceProcessed(address,uint64,uint8,uint256,bytes)");

    address internal proxy = makeAddr("callbackProxy");
    address internal source = makeAddr("FR-LAB");
    address internal storeOwner = makeAddr("storeOwner");
    address internal allocatorOwner = makeAddr("allocatorOwner");
    address internal reactiveSender = makeAddr("RR-B");
    /// @dev A second vault allocator, used only to put the vault in a given position before a run.
    address internal seeder = makeAddr("seeder");

    ForecastStore internal store;
    ForesightStrategy internal strategy;
    EqualizeUtilizationsStrategy internal equalize;
    ReactiveAllocator internal allocator;
    uint64 internal epoch;

    function _deployStack() internal {
        vm.warp(1_750_000_000);
        _deployMorphoAndVault();
        equalize = new EqualizeUtilizationsStrategy();
        strategy = new ForesightStrategy();
        store = new ForecastStore(IPayable(payable(proxy)), storeOwner, address(morpho), MAX_TTL);
        allocator = new ReactiveAllocator(IPayable(payable(proxy)), reactiveSender, allocatorOwner);
        _curatorDo(abi.encodeCall(IVaultV2.setIsAllocator, (address(allocator), true)));
        _curatorDo(abi.encodeCall(IVaultV2.setIsAllocator, (seeder, true)));

        vm.startPrank(allocatorOwner);
        allocator.registerVault(address(vault), adapter, _botSettings());
        for (uint256 i; i < N_MARKETS; ++i) {
            allocator.addMarket(address(vault), marketParams[i]);
        }
        allocator.setMaxRate(address(vault), MAX_MAX_RATE);
        allocator.setLiquidityAdapterAndData(address(vault), address(adapter), abi.encode(marketParams[0]));
        vm.stopPrank();

        vm.prank(storeOwner);
        store.setSource(source, true, _ids());
    }

    /* CONFIGURATION */

    function _equalizeParams() internal pure returns (bytes memory) {
        return abi.encode(
            EqualizeUtilizationsStrategy.Params(MIN_DELTA_BIPS, new bytes32[](0), new uint256[](0), 0.9999e18)
        );
    }

    function _params(ForesightStrategy.Mode mode) internal view returns (ForesightStrategy.Params memory) {
        return ForesightStrategy.Params({
            base: equalize,
            baseParams: _equalizeParams(),
            allocator: address(allocator),
            mode: mode,
            store: address(store),
            source: source,
            floorBps: FLOOR_BPS,
            maxExtraBps: MAX_EXTRA_BPS,
            outflowCapBps: OUTFLOW_CAP_BPS,
            liqSafetyBps: LIQ_SAFETY_BPS,
            staticFloorBps: FLOOR_BPS
        });
    }

    function _botSettings() internal view returns (ReactiveAllocator.Settings memory) {
        return
            ReactiveAllocator.Settings(equalize, _equalizeParams(), COOLDOWN, MAX_MOVE_BPS, RESERVE_BPS, HEADROOM_BPS);
    }

    function _foresightSettings(ForesightStrategy.Params memory p)
        internal
        view
        returns (ReactiveAllocator.Settings memory s)
    {
        s = _botSettings();
        s.strategy = strategy;
        s.params = abi.encode(p);
    }

    function _configure(ReactiveAllocator.Settings memory s) internal {
        vm.prank(allocatorOwner);
        allocator.configureVault(address(vault), s);
    }

    /* FORECASTS */

    function _ids() internal view returns (bytes32[] memory ids) {
        ids = new bytes32[](N_MARKETS);
        for (uint256 i; i < N_MARKETS; ++i) {
            ids[i] = Id.unwrap(_id(i));
        }
    }

    function _q(uint64 q0, uint64 q1, uint64 q2) internal pure returns (uint64[] memory q) {
        q = new uint64[](3);
        (q[0], q[1], q[2]) = (q0, q1, q2);
    }

    /// @dev A publish by `source` through the callback proxy, with the next epoch.
    function _publish(uint8 flags, uint64[] memory q90) internal {
        vm.prank(proxy);
        store.setForecast(source, ++epoch, TTL, flags, _ids(), q90, MODEL_TAG);
    }

    /* VAULT POSITIONING */

    function _seedAllocate(uint256 i, uint256 assets) internal {
        if (assets == 0) return;
        vm.prank(seeder);
        vault.allocate(address(adapter), abi.encode(marketParams[i]), assets);
    }

    function _seedDeallocate(uint256 i, uint256 assets) internal {
        if (assets == 0) return;
        vm.prank(seeder);
        vault.deallocate(address(adapter), abi.encode(marketParams[i]), assets);
    }

    function _free(uint256 i) internal view returns (uint256) {
        Market memory m = morpho.market(_id(i));
        return m.totalSupplyAssets > m.totalBorrowAssets ? m.totalSupplyAssets - m.totalBorrowAssets : 0;
    }

    function _idle() internal view returns (uint256) {
        return loanToken.balanceOf(address(vault));
    }

    /// @dev What the vault can pay out now: idle + min(its supply in L, L's free liquidity) (Vault V2 `exit`).
    function _liquid() internal view returns (uint256) {
        uint256 position = _vaultSupply(0);
        uint256 free = _free(0);
        return _idle() + (position < free ? position : free);
    }

    /* RUNS */

    /// @dev One allocator run as its owner (the deterministic run a callback triggers), its status from the ack.
    function _run() internal returns (ReactiveAllocator.Status status, uint256 moved) {
        vm.recordLogs();
        vm.prank(allocatorOwner);
        status = allocator.poke(address(vault));
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(allocator) && logs[i].topics[0] == REBALANCE_TOPIC) {
                (, moved,) = abi.decode(logs[i].data, (uint8, uint256, bytes));
            }
        }
    }

    function _snapshot() internal view returns (VaultSnapshot memory) {
        return allocator.takeSnapshot(address(vault));
    }

    function _amountFor(MarketAction[] memory actions, uint256 i) internal view returns (uint256 total) {
        bytes32 id = Id.unwrap(_id(i));
        for (uint256 k; k < actions.length; ++k) {
            if (keccak256(abi.encode(actions[k].params)) == id) total += actions[k].assets;
        }
    }

    function _distinct(Reallocation memory r) internal pure returns (bool) {
        uint256 n = r.deallocations.length + r.allocations.length;
        bytes32[] memory ids = new bytes32[](n);
        for (uint256 i; i < r.deallocations.length; ++i) {
            ids[i] = keccak256(abi.encode(r.deallocations[i].params));
        }
        for (uint256 i; i < r.allocations.length; ++i) {
            ids[r.deallocations.length + i] = keccak256(abi.encode(r.allocations[i].params));
        }
        for (uint256 i; i < n; ++i) {
            for (uint256 j = i + 1; j < n; ++j) {
                if (ids[i] == ids[j]) return false;
            }
        }
        return true;
    }
}
