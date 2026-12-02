// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";

import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";
import { CallbackProxy } from "@system/omni/CallbackProxy.sol";
import { ERC1967Proxy } from "@system/omni/proxies/ERC1967Proxy.sol";
import { IVaultV2 } from "@vault-v2/interfaces/IVaultV2.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { VaultSnapshot, Reallocation } from "@team/interfaces/IReallocationStrategy.sol";

import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";

import { VaultTestBase } from "./helpers/VaultTestBase.sol";

/// @notice ForesightStrategy's cost, and that a whole run with it fits the allocator's stipend: `rebalance` delivered
/// through the real Omni `CallbackProxy` with the live parameters (extraGas 80k, maxChargeGas 50k, x1.1) at the team's
/// callbackGasLimit of 3.0M (deploy/example.json). The allocator calls the strategy inside
/// `this.plan{gas: gasleft() - 60k}` as a staticcall; a strategy that ran out there would be acked `Failed`.
contract ForesightStrategyGasTest is VaultTestBase {
    uint256 internal constant USDC = 1e6;
    uint256 internal constant CALLBACK_GAS_LIMIT = 3_000_000;
    bytes32 internal constant CALLBACK_FAILURE_TOPIC = keccak256("CallbackFailure(address,bytes)");

    address internal operator = makeAddr("validator");
    address internal liveProxy;
    ReactiveAllocator internal liveAllocator;

    function setUp() public {
        _deployStack();
        // Every market equally hot (u = 0.6); the vault holds 1,000 in each: Equalize moves nothing, Foresight
        // pre-positions out of all three (the most work it can do in one run).
        for (uint256 i; i < N_MARKETS; ++i) {
            _lend(i, 1_000 * USDC);
        }
        _deposit(depositor, 3_000 * USDC);
        _seedDeallocate(0, 2_000 * USDC);
        _seedAllocate(1, 1_000 * USDC);
        _seedAllocate(2, 1_000 * USDC);
        for (uint256 i; i < N_MARKETS; ++i) {
            _borrow(i, 1_200 * USDC);
        }
    }

    function _measure(address target, bytes memory data) internal returns (uint256 used) {
        uint256 before = gasleft();
        (bool ok,) = target.call(data);
        used = before - gasleft();
        assertTrue(ok);
    }

    /// @dev Cost of one `computeReallocation`, called standalone (cold: the allocator's and the vault's slots are not
    /// yet warm, unlike inside a run) and inside the allocator's plan (`previewRebalance`, which first reads the
    /// snapshot and so warms them, exactly as `rebalance` does).
    function test_gas_strategyCostAgainstTheBot() public {
        VaultSnapshot memory s = _snapshot();
        uint256 bot = _measure(address(equalize), abi.encodeCall(equalize.computeReallocation, (s, _equalizeParams())));
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.FORECAST);
        bytes memory call = abi.encodeCall(strategy.computeReallocation, (s, abi.encode(p)));

        _publish(T.FLAG_PREPOSITION, _q(0.99e18, 0.98e18, 0.99e18)); // gate closed
        uint256 closed = _measure(address(strategy), call);
        _publish(T.FLAG_GATE_OPEN, _q(0.99e18, 0.98e18, 0.99e18)); // TRIM (nothing to trim here)
        uint256 trim = _measure(address(strategy), call);
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION, _q(0.99e18, 0.98e18, 0.99e18));
        uint256 prepos = _measure(address(strategy), call);
        (,, ForesightStrategy.Trace memory t,) = strategy.explain(s, abi.encode(p));
        assertGt(t.added, 0, "the PREPOSITION path ran");

        // Inside the allocator's plan: previewRebalance = takeSnapshot + strategy + _shape.
        uint256 planBot = _measure(address(allocator), abi.encodeCall(allocator.previewRebalance, (address(vault))));
        _configure(_foresightSettings(p));
        uint256 planForesight =
            _measure(address(allocator), abi.encodeCall(allocator.previewRebalance, (address(vault))));

        console2.log("Equalize.computeReallocation, 3 markets:", bot);
        console2.log("ForesightStrategy standalone, gate closed:", closed);
        console2.log("ForesightStrategy standalone, TRIM:", trim);
        console2.log("ForesightStrategy standalone, PREPOSITION (3 additions):", prepos);
        console2.log("allocator plan with Equalize:", planBot);
        console2.log("allocator plan with Foresight PREPOSITION:", planForesight);
        assertLt(prepos - bot, 250_000, "standalone overhead over the bot");
        assertLt(planForesight - planBot, 160_000, "overhead inside the allocator's plan");
    }

    /// @dev A full `rebalance` with Foresight pre-positioning, delivered through the live-parameter proxy at 3.0M.
    function test_stipend_rebalanceThroughTheProxyFitsTheTeamCallbackGasLimit() public {
        _deployLiveAllocator();
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION, _q(0.99e18, 0.98e18, 0.99e18));

        (bool delivered, ReactiveAllocator.Status status, uint256 txGas) = _deliverRebalance(CALLBACK_GAS_LIMIT);
        assertTrue(delivered, "no CallbackFailure");
        assertEq(uint8(status), uint8(ReactiveAllocator.Status.Executed));
        assertGt(_idle(), 0, "pre-positioned to idle");
        console2.log("rebalance with Foresight (PREPOSITION, 3 deallocations), tx gas:", txGas);
        assertLt(txGas, CALLBACK_GAS_LIMIT / 2, "less than half the team's callback gas limit");
    }

    /// @dev The smallest callback gas limit at which the same run still executes, against the bot's.
    function test_stipend_minimumCallbackGasLimit() public {
        _deployLiveAllocator();
        _publish(T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION, _q(0.99e18, 0.98e18, 0.99e18));
        uint256 lo = 300_000;
        uint256 hi = CALLBACK_GAS_LIMIT;
        while (hi - lo > 5_000) {
            uint256 mid = (lo + hi) / 2;
            uint256 snap = vm.snapshotState();
            (bool delivered, ReactiveAllocator.Status status,) = _deliverRebalance(mid);
            vm.revertToState(snap);
            if (delivered && status == ReactiveAllocator.Status.Executed) hi = mid;
            else lo = mid;
        }
        console2.log("minimum callback gas limit, Foresight PREPOSITION run (+-5k):", hi);
        assertLt(hi, CALLBACK_GAS_LIMIT / 2);
    }

    /* LIVE PROXY */

    function _deployLiveAllocator() internal {
        address impl = address(new CallbackProxy());
        address[] memory senders = new address[](1);
        senders[0] = operator;
        liveProxy = address(
            new ERC1967Proxy(
                impl,
                abi.encode(
                    CallbackProxy.InitialConfig({
                        owner: makeAddr("proxyOwner"),
                        maxChargeGas: 50_000,
                        extraGas: 80_000,
                        gasPriceCoeffPer1000: 1_100,
                        callbackSenders: senders
                    })
                )
            )
        );
        liveAllocator = new ReactiveAllocator(IPayable(payable(liveProxy)), reactiveSender, allocatorOwner);
        vm.deal(address(liveAllocator), 0.05 ether); // spec 5.6: 0.05 ETH per allocator
        _curatorDo(abi.encodeCall(IVaultV2.setIsAllocator, (address(liveAllocator), true)));
        ForesightStrategy.Params memory p = _params(ForesightStrategy.Mode.FORECAST);
        p.allocator = address(liveAllocator);
        vm.startPrank(allocatorOwner);
        liveAllocator.registerVault(address(vault), adapter, _foresightSettings(p));
        for (uint256 i; i < N_MARKETS; ++i) {
            liveAllocator.addMarket(address(vault), marketParams[i]);
        }
        vm.stopPrank();
        vm.fee(0.005 gwei);
        vm.txGasPrice(0.006 gwei);
    }

    function _deliverRebalance(uint256 txGasLimit)
        internal
        returns (bool delivered, ReactiveAllocator.Status status, uint256 txGas)
    {
        bytes memory payload = abi.encodeCall(ReactiveAllocator.rebalance, (reactiveSender, address(vault), 7));
        bytes memory config = abi.encode(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: block.chainid,
                recipient: address(liveAllocator),
                gasLimit: uint64(txGasLimit),
                payload: payload
            })
        );
        bytes memory txData =
            abi.encodeCall(CallbackProxy.deliverCallback, (ISystemContract.CallbackVersion.V_1_0, config));
        uint256 intrinsic = 21_000;
        for (uint256 i; i < txData.length; ++i) {
            intrinsic += txData[i] == 0 ? 4 : 16;
        }
        vm.recordLogs();
        vm.prank(operator, operator);
        uint256 before = gasleft();
        (bool ok,) = liveProxy.call{ gas: txGasLimit - intrinsic }(txData);
        txGas = intrinsic + before - gasleft();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool failure;
        bool acked;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == CALLBACK_FAILURE_TOPIC) failure = true;
            if (logs[i].emitter == address(liveAllocator) && logs[i].topics[0] == REBALANCE_TOPIC) {
                acked = true;
                (uint8 st,,) = abi.decode(logs[i].data, (uint8, uint256, bytes));
                status = ReactiveAllocator.Status(st);
            }
        }
        delivered = ok && !failure && acked;
    }
}
