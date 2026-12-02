// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ReactiveTest, FeeMode } from "reactive-test-lib/ReactiveTest.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { AbstractPayer } from "@reactive/src/base/AbstractPayer.sol";

import { ReallocationReactive } from "@team/ReallocationReactive.sol";

import { RevivableLock, IReallocationReactiveLifecycle } from "../../src/lab/RevivableLock.sol";

/// @dev Emits a Vault V2 `Deposit` (the topic the team's RC watches for a vault's flows).
contract FlowEmitter {
    event Deposit(address indexed sender, address indexed onBehalf, uint256 assets, uint256 shares);

    function deposit(uint256 assets) external {
        emit Deposit(msg.sender, msg.sender, assets, assets);
    }
}

/// @notice RevivableLock with the team's unmodified ReallocationReactive (pinned bf6f162) on the real Omni system
/// contract (reactive-test-lib): the RC runs out of funds under metered fees, stops reacting, and `revive()` — callable
/// by anyone — settles its debt and restores every subscription. The lock can do nothing else.
contract RevivableLockTest is ReactiveTest {
    uint256 internal constant LASNA = 5318007;
    uint256 internal constant BASE_SEPOLIA = 84532;
    uint256 internal constant CRON1000 = 0xe20b31294d84c3661ddc8f423abb9c70310d0cf172aa2714ead78029b325e3f4;

    address internal operator = makeAddr("operator");
    address internal stranger = makeAddr("stranger");
    ReallocationReactive internal rr;
    RevivableLock internal lock;
    FlowEmitter internal vaultX;
    FlowEmitter internal vaultY;

    function setUp() public {
        vm.warp(1_780_000_000);
        vm.roll(5_000_000);
        _reactiveSetUp(LASNA);
        _registerChain(BASE_SEPOLIA);

        vm.prank(operator);
        rr = new ReallocationReactive(CRON1000, 8);
        _registerContract(LASNA, address(rr));

        _switchToChain(BASE_SEPOLIA);
        vaultX = new FlowEmitter();
        vaultY = new FlowEmitter();
        _registerContract(BASE_SEPOLIA, address(vaultX));
        _registerContract(BASE_SEPOLIA, address(vaultY));

        // RR-AC is configured by its deployer, then handed to the lock (address computed in advance).
        _switchToChain(LASNA);
        ReallocationReactive.VaultParams memory p = ReallocationReactive.VaultParams({
            minGapBlocks: 665,
            ackTimeoutBlocks: 1847,
            heartbeatBlocks: 15_956,
            maxAttempts: 3,
            callbackGasLimit: 3_000_000,
            minFlowAssets: 0.5e18
        });
        vm.startPrank(operator);
        rr.addVault(BASE_SEPOLIA, address(vaultX), p);
        rr.addVault(BASE_SEPOLIA, address(vaultY), p);
        address predicted = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));
        rr.transferOwnership(predicted);
        vm.stopPrank();
        lock = new RevivableLock(IReallocationReactiveLifecycle(address(rr)));
        assertEq(address(lock), predicted);

        _reactUntilQuiescent(FeeMode.Subsidized, 4); // apply the subscriptions
    }

    function _dirty(FlowEmitter v) internal view returns (bool) {
        (, ReallocationReactive.VaultState memory s,) = rr.vaultInfo(BASE_SEPOLIA, address(v));
        return s.dirty;
    }

    function _debt() internal view returns (uint256) {
        return IPayable(payable(address(rr._SERVICE_PROVIDER()))).debt(address(rr));
    }

    function _flow(FlowEmitter v) internal {
        _switchToChain(BASE_SEPOLIA);
        v.deposit(1e18);
        _switchToChain(LASNA);
        _react(FeeMode.Metered);
    }

    /// @dev The RC reacts once with no funds: it ends up in debt, and then it receives nothing.
    function _intoDebt() internal returns (uint256 d) {
        vm.txGasPrice(1 gwei);
        assertEq(address(rr).balance, 0);
        _flow(vaultX);
        assertTrue(_dirty(vaultX), "reacted once");
        d = _debt();
        assertGt(d, 0, "in debt");
        _flow(vaultY);
        assertFalse(_dirty(vaultY), "an RC in debt receives nothing");
    }

    function test_lock_ownsTheTeamRC() public view {
        assertEq(rr.owner(), address(lock));
        assertEq(rr.pendingOwner(), address(0));
        assertEq(address(lock.rr()), address(rr));
    }

    function test_revive_settlesDebtAndRestoresSubscriptions() public {
        uint256 d = _intoDebt();
        uint256 nFilters = rr.filters().length;
        assertEq(nFilters, 5, "cron + Deposit/Withdraw for two vaults");

        vm.deal(stranger, 1 ether);
        vm.expectEmit(address(lock));
        emit RevivableLock.Revived(stranger, 1 ether, d, 0);
        vm.prank(stranger);
        lock.revive{ value: 1 ether }();

        assertEq(_debt(), 0, "debt settled");
        assertFalse(rr.paused(), "running again");
        assertEq(rr.owner(), address(lock), "still locked");
        assertEq(address(rr).balance, 1 ether - d, "the rest stays with the RC for future fees");
        assertEq(rr.filters().length, nFilters, "same subscriptions");

        _reactUntilQuiescent(FeeMode.Subsidized, 4); // apply unsubscribe-then-subscribe in stream order
        _flow(vaultY);
        assertTrue(_dirty(vaultY), "reacting again");
        assertLt(address(rr).balance, 1 ether - d, "and paying for it");
    }

    function test_revive_withTooLittleValueRevertsAndChangesNothing() public {
        uint256 d = _intoDebt();
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.InsufficientFunds.selector, d, 0));
        lock.revive();
        assertEq(_debt(), d);
        assertFalse(rr.paused());
    }

    function test_revive_withoutDebtIsHarmless() public {
        vm.prank(stranger);
        lock.revive();
        assertFalse(rr.paused());
        assertEq(_debt(), 0);
        assertEq(rr.filters().length, 5);
    }

    /// @dev The lock exposes `revive` and nothing else: every owner power of the RC is out of reach.
    function test_lock_hasNoOtherPower() public {
        bytes[6] memory calls = [
            abi.encodeWithSignature("poke(uint256,address)", BASE_SEPOLIA, address(vaultX)),
            abi.encodeWithSignature("transferOwnership(address)", stranger),
            abi.encodeWithSignature("withdrawNative(address,uint256)", stranger, 1),
            abi.encodeWithSignature("setAllocator(uint256,address)", BASE_SEPOLIA, stranger),
            abi.encodeWithSignature("removeVault(uint256,address)", BASE_SEPOLIA, address(vaultX)),
            abi.encodeWithSignature("pause()")
        ];
        for (uint256 i; i < calls.length; ++i) {
            (bool ok,) = address(lock).call(calls[i]);
            assertFalse(ok);
        }
        (bool sent,) = address(lock).call{ value: 1 }("");
        assertFalse(sent, "holds no funds");
        vm.prank(operator);
        vm.expectRevert(ReallocationReactive.Unauthorized.selector);
        rr.pause();
    }

    function test_constructor_requiresTheNomination() public {
        vm.prank(operator);
        ReallocationReactive other = new ReallocationReactive(CRON1000, 8);
        vm.expectRevert(ReallocationReactive.Unauthorized.selector);
        new RevivableLock(IReallocationReactiveLifecycle(address(other)));
    }
}
