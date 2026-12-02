// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";

import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";
import { CallbackProxy } from "@system/omni/CallbackProxy.sol";
import { ERC1967Proxy } from "@system/omni/proxies/ERC1967Proxy.sol";
import { Id, MarketParams } from "@morpho-blue/interfaces/IMorpho.sol";
import { MarketParamsLib } from "@morpho-blue/libraries/MarketParamsLib.sol";

import { MorphoVaultFixture } from "@team-test/helpers/MorphoVaultFixture.sol";
import { ERC20Mock } from "@team-test/helpers/Mocks.sol";

import { IForecastStore, ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForecastStore } from "../../src/vault/ForecastStore.sol";

import { BaseTimeEtch } from "./helpers/BaseTimeEtch.sol";

/// @notice `setForecast` delivered through the real Omni `CallbackProxy` (system-smart-contracts, behind its ERC1967
/// proxy) with the live Base parameters: extraGas 80k, maxChargeGas 50k, gas price coefficient 1.1. The proxy
/// forwards `gasleft - (extraGas + maxChargeGas)` to the store, then charges the store, which has no reserve, so the
/// charge goes through `pay` (the store pays from its own balance). Morpho holds 8 live markets and BaseTime is the
/// real predeploy bytecode. Every account and slot is cooled before the call, so it is a cold first publish.
/// The transaction gas modelled is 21,000 + calldata (16/4 per byte) + execution measured from the test's CALL
/// (which pays a cold access to the proxy that a real transaction's `to` does not: conservative).
contract ForecastStoreGasTest is MorphoVaultFixture {
    using MarketParamsLib for MarketParams;

    uint256 internal constant EXTRA_GAS = 80_000;
    uint256 internal constant MAX_CHARGE_GAS = 50_000;
    uint256 internal constant COEFF_PER_1000 = 1_100;
    uint256 internal constant CALLBACK_GAS_LIMIT = 600_000; // spec 5.3
    uint256 internal constant N_IDS = 8; // ForesightTypes.MAX_IDS
    uint32 internal constant TTL = 15 minutes;
    bytes32 internal constant CALLBACK_FAILURE_TOPIC = keccak256("CallbackFailure(address,bytes)");
    bytes32 internal constant ACK_TOPIC = 0x851ff6b28768713261ceeaa4ec99abd41eb1988dba525563e7d70d8530011b07;

    address internal operator = makeAddr("validator");
    address internal storeOwner = makeAddr("storeOwner");
    address internal source = makeAddr("FR-LAB");
    address internal coldSource = makeAddr("FR-unprimed");
    address internal proxy;
    address internal proxyImpl;
    ForecastStore internal store;
    bytes32[] internal ids;

    function setUp() public {
        vm.warp(1_750_000_000);
        _deployMorphoAndVault();
        // Five more markets for eight live ids, each with supply and borrows.
        for (uint256 i; i < N_IDS; ++i) {
            MarketParams memory p;
            if (i < N_MARKETS) {
                p = marketParams[i];
            } else {
                ERC20Mock collateral = new ERC20Mock(string.concat("XCOLL", vm.toString(i)), 18);
                p = MarketParams(address(loanToken), address(collateral), address(oracle), irm, 0.86e18);
                morpho.createMarket(p);
                marketParams.push(p);
            }
            _lend(i, 1_000e6);
            _borrow(i, 500e6 + i * 50e6);
            ids.push(Id.unwrap(p.id()));
        }
        BaseTimeEtch.install(vm, 600);

        proxyImpl = address(new CallbackProxy());
        address[] memory senders = new address[](1);
        senders[0] = operator;
        proxy = address(
            new ERC1967Proxy(
                proxyImpl,
                abi.encode(
                    CallbackProxy.InitialConfig({
                        owner: makeAddr("proxyOwner"),
                        maxChargeGas: MAX_CHARGE_GAS,
                        extraGas: EXTRA_GAS,
                        gasPriceCoeffPer1000: COEFF_PER_1000,
                        callbackSenders: senders
                    })
                )
            )
        );
        store = new ForecastStore(IPayable(payable(proxy)), storeOwner, address(morpho), TTL);
        vm.deal(address(store), 0.02 ether); // spec 5.6: 0.02 ETH per store
        vm.startPrank(storeOwner);
        store.setSource(source, true, ids);
        store.setSource(coldSource, true, new bytes32[](0));
        vm.stopPrank();
        // Base-like fees, so the proxy really charges the store.
        vm.fee(0.005 gwei);
        vm.txGasPrice(0.006 gwei);
    }

    /* HELPERS */

    function _payload(address rc, uint64 epoch) internal view returns (bytes memory) {
        uint64[] memory q = new uint64[](N_IDS);
        for (uint256 i; i < N_IDS; ++i) {
            q[i] = uint64(0.8e18 + i * 0.02e18);
        }
        return abi.encodeCall(
            ForecastStore.setForecast,
            (rc, epoch, TTL, T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION, ids, q, keccak256("weightsHash"))
        );
    }

    function _calldataGas(bytes memory data) internal pure returns (uint256 g) {
        for (uint256 i; i < data.length; ++i) {
            g += data[i] == 0 ? 4 : 16;
        }
    }

    function _coolAll() internal {
        vm.cool(proxy);
        vm.cool(proxyImpl);
        vm.cool(address(store));
        vm.cool(address(morpho));
        vm.cool(BaseTimeEtch.BASE_TIME);
        vm.cool(BaseTimeEtch.IMPLEMENTATION);
        vm.cool(operator);
    }

    /// @dev One callback transaction of `txGasLimit` gas from the operator: returns whether the store took it (no
    /// CallbackFailure, one ack) and the modelled transaction gas.
    function _deliver(bytes memory payload, uint256 txGasLimit) internal returns (bool delivered, uint256 txGas) {
        bytes memory config = abi.encode(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: block.chainid, recipient: address(store), gasLimit: uint64(txGasLimit), payload: payload
            })
        );
        bytes memory txData =
            abi.encodeCall(CallbackProxy.deliverCallback, (ISystemContract.CallbackVersion.V_1_0, config));
        uint256 intrinsic = 21_000 + _calldataGas(txData);
        _coolAll();
        vm.recordLogs();
        vm.prank(operator, operator);
        uint256 before = gasleft();
        (bool ok,) = proxy.call{ gas: txGasLimit - intrinsic }(txData);
        txGas = intrinsic + before - gasleft();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 acks;
        bool failure;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == CALLBACK_FAILURE_TOPIC) failure = true;
            if (logs[i].emitter == address(store) && logs[i].topics[0] == ACK_TOPIC) ++acks;
        }
        delivered = ok && !failure && acks == 1;
    }

    /// @dev The store's own execution, cold, called directly as the proxy.
    function _storeGas(bytes memory payload) internal returns (uint256 used) {
        _coolAll();
        vm.prank(proxy);
        uint256 before = gasleft();
        (bool ok,) = address(store).call(payload);
        used = before - gasleft();
        assertTrue(ok);
    }

    /* TESTS */

    function test_gas_coldSetForecast8Ids_deliveredWithin600kThroughTheProxy() public {
        uint256 storeBalance = address(store).balance;
        (bool delivered, uint256 txGas) = _deliver(_payload(source, 1), CALLBACK_GAS_LIMIT);
        assertTrue(delivered, "cold publish delivered at the 600k callback gas limit");
        assertLt(txGas, CALLBACK_GAS_LIMIT);
        (IForecastStore.SourceState memory h, uint64[] memory q) = store.getMany(source, ids);
        assertEq(h.epoch, 1);
        assertEq(q[7], 0.94e18);
        assertEq(CallbackProxy(payable(proxy)).debt(address(store)), 0, "the store paid its callback");
        assertLt(address(store).balance, storeBalance);
        console2.log("cold setForecast, 8 ids, through the proxy (tx gas):", txGas);
    }

    function test_gas_coldSetForecast8Ids_storeExecution() public {
        uint256 cold = _storeGas(_payload(source, 1));
        uint256 warm = _storeGas(_payload(source, 2));
        uint256 unprimed = _storeGas(_payload(coldSource, 1));
        console2.log("store execution, cold primed publish, 8 ids:", cold);
        console2.log("store execution, second publish, 8 ids (cooled):", warm);
        console2.log("store execution, cold unprimed publish, 8 ids:", unprimed);
        assertLt(cold, 200_000);
        assertGt(unprimed, cold + 8 * 15_000, "priming saves ~17k per id");
    }

    /// @dev The smallest callback gas limit at which the cold publish still lands, and what a too-small limit does.
    function test_gas_minimumCallbackGasLimitForAColdPublish() public {
        bytes memory payload = _payload(source, 1);
        uint256 lo = 150_000;
        uint256 hi = CALLBACK_GAS_LIMIT;
        while (hi - lo > 1_000) {
            uint256 mid = (lo + hi) / 2;
            uint256 snap = vm.snapshotState();
            (bool delivered,) = _deliver(payload, mid);
            vm.revertToState(snap);
            if (delivered) hi = mid;
            else lo = mid;
        }
        console2.log("minimum callback gas limit for a cold 8-id publish (+-1k):", hi);
        assertLt(hi, CALLBACK_GAS_LIMIT / 2 + 100_000, "600k leaves wide headroom");

        // Below that the proxy swallows the out-of-gas: CallbackFailure, nothing stored, no ack.
        (bool ok,) = _deliver(payload, lo - 20_000);
        assertFalse(ok);
        (IForecastStore.SourceState memory h,) = store.getMany(source, ids);
        assertEq(h.epoch, 0);
    }
}
