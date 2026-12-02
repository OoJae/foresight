// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";

import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { EqualizeUtilizationsStrategy } from "@team/strategies/EqualizeUtilizationsStrategy.sol";
import { VaultSnapshot, MarketAction, Reallocation } from "@team/interfaces/IReallocationStrategy.sol";

import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForecastStore } from "../../src/vault/ForecastStore.sol";
import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";

import { HostileStore } from "./helpers/Hostile.sol";

/// @notice Parity by construction: whenever Foresight may not act, ForesightStrategy returns the team Equalize plan
/// unchanged. Checked on all 500 vectors the team generated from the bot's own TypeScript
/// (lib/morpho-vault-v2-reallocation/test/differential/vectors/equalize.json, read in place), against both the bot's
/// expected answer and the Solidity Equalize, for every reason Foresight stands aside.
contract ForesightStrategyParityTest is Test {
    string internal constant VECTORS = "lib/morpho-vault-v2-reallocation/test/differential/vectors/equalize.json";

    address internal proxy = makeAddr("callbackProxy");
    address internal source = makeAddr("FR-LAB");
    address internal storeOwner = makeAddr("storeOwner");

    EqualizeUtilizationsStrategy internal equalize;
    ForesightStrategy internal strategy;
    ForecastStore internal store;
    uint64 internal epoch;

    function setUp() public {
        vm.warp(1_750_000_000);
        equalize = new EqualizeUtilizationsStrategy();
        strategy = new ForesightStrategy();
        store = new ForecastStore(IPayable(payable(proxy)), storeOwner, address(0), 15 minutes);
        vm.prank(storeOwner);
        store.setSource(source, true, new bytes32[](0));
    }

    function _params(address store_) internal view returns (ForesightStrategy.Params memory) {
        return ForesightStrategy.Params({
            base: equalize,
            baseParams: "",
            allocator: address(0xA110C),
            mode: ForesightStrategy.Mode.FORECAST,
            store: store_,
            source: source,
            floorBps: 10_000,
            maxExtraBps: 10_000,
            outflowCapBps: 10_000,
            liqSafetyBps: 0,
            staticFloorBps: 10_000
        });
    }

    /// @dev A stored (not cleared) publish with `flags`. The vectors' markets have no forecast of their own, which
    /// Foresight reads as persistence; with the floor at 100% it would act on every vector if allowed to.
    function _publish(uint8 flags) internal {
        bytes32[] memory ids = new bytes32[](1);
        ids[0] = keccak256("some other market");
        uint64[] memory q = new uint64[](1);
        q[0] = 1e18;
        vm.prank(proxy);
        store.setForecast(source, ++epoch, 15 minutes, flags, ids, q, keccak256("tag"));
    }

    /// @dev Replays every vector and checks, besides parity, that Foresight stood aside for the reason `why`.
    function _replay(ForesightStrategy.Params memory p, ForesightStrategy.Outcome why)
        internal
        view
        returns (uint256 nonEmpty)
    {
        string memory json = vm.readFile(VECTORS);
        bytes[] memory snapshots = vm.parseJsonBytesArray(json, ".snapshots");
        bytes[] memory params = vm.parseJsonBytesArray(json, ".params");
        bytes[] memory expected = vm.parseJsonBytesArray(json, ".expected");
        assertEq(snapshots.length, 500, "all 500 vectors");

        for (uint256 i; i < snapshots.length; ++i) {
            VaultSnapshot memory s = abi.decode(snapshots[i], (VaultSnapshot));
            p.baseParams = params[i];
            Reallocation memory got = strategy.computeReallocation(s, abi.encode(p));
            Reallocation memory bot = equalize.computeReallocation(s, params[i]);
            assertEq(abi.encode(got), abi.encode(bot), string.concat("Equalize parity, vector ", vm.toString(i)));
            (,, ForesightStrategy.Trace memory trace,) = strategy.explain(s, abi.encode(p));
            assertEq(uint8(trace.outcome), uint8(why), string.concat("reason, vector ", vm.toString(i)));

            (bytes32[] memory dIds, uint256[] memory dAssets, bytes32[] memory aIds, uint256[] memory aAssets) =
                abi.decode(expected[i], (bytes32[], uint256[], bytes32[], uint256[]));
            _assertActions(got.deallocations, dIds, dAssets, i);
            _assertActions(got.allocations, aIds, aAssets, i);
            if (dIds.length + aIds.length > 0) ++nonEmpty;
        }
    }

    function _assertActions(MarketAction[] memory got, bytes32[] memory ids, uint256[] memory assets, uint256 v)
        internal
        pure
    {
        assertEq(got.length, ids.length, string.concat("action count, vector ", vm.toString(v)));
        for (uint256 j; j < got.length; ++j) {
            assertEq(keccak256(abi.encode(got[j].params)), ids[j], string.concat("market, vector ", vm.toString(v)));
            assertEq(got[j].assets, assets[j], string.concat("assets, vector ", vm.toString(v)));
        }
    }

    function test_parity_gateClosed_all500Vectors() public {
        _publish(T.FLAG_PREPOSITION); // valid, but neither GATE_OPEN nor WIND_DOWN
        assertGt(
            _replay(_params(address(store)), ForesightStrategy.Outcome.GateClosed), 100, "too few vectors with actions"
        );
    }

    function test_parity_expired_all500Vectors() public {
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION);
        vm.warp(block.timestamp + 15 minutes + 1);
        assertGt(_replay(_params(address(store)), ForesightStrategy.Outcome.Expired), 100);
    }

    function test_parity_neverPublished_all500Vectors() public view {
        assertGt(_replay(_params(address(store)), ForesightStrategy.Outcome.Expired), 100);
    }

    function test_parity_revokedSource_all500Vectors() public {
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION);
        vm.prank(storeOwner);
        store.setSource(source, false, new bytes32[](0));
        assertGt(_replay(_params(address(store)), ForesightStrategy.Outcome.Expired), 100);
    }

    function test_parity_storeWithoutCode_all500Vectors() public {
        assertGt(_replay(_params(makeAddr("noCode")), ForesightStrategy.Outcome.StoreUnavailable), 100);
    }

    function test_parity_storeReverts_all500Vectors() public {
        HostileStore hostile = new HostileStore();
        hostile.setMode(HostileStore.Mode.Revert);
        assertGt(_replay(_params(address(hostile)), ForesightStrategy.Outcome.StoreUnavailable), 100);
    }

    /// @dev Gate open, but the vectors' vault and allocator addresses have no code: the context read fails closed.
    function test_parity_gateOpenContextUnreadable_all500Vectors() public {
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION);
        assertGt(_replay(_params(address(store)), ForesightStrategy.Outcome.ContextUnavailable), 100);
    }
}
