// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IPayable } from "@reactive/src/interfaces/IPayable.sol";

/// @notice The lifecycle surface of the team's `ReallocationReactive` (pinned bf6f162) that the lock uses.
interface IReallocationReactiveLifecycle {
    function owner() external view returns (address);
    function paused() external view returns (bool);
    function acceptOwnership() external;
    function pause() external;
    function resume() external payable;
    // forge-lint: disable-next-line(mixed-case-function)
    function _SERVICE_PROVIDER() external view returns (IPayable);
}

/// @title RevivableLock
/// @notice Owns the team's ReallocationReactive that schedules the control arms (RR-AC: vaults A and C2) and can do
/// exactly one thing with it: `revive()`, which runs `pause()` then `resume{value}()`. `resume` settles the RC's
/// debt from its balance (topped up by `msg.value`) and restores every subscription, which is how a reactive contract
/// that ran out of funds is brought back. Anyone may call it. Nothing else can ever be done with RR-AC: its
/// configuration (allocator, vaults, watched markets, parameters) is frozen at the hand-over, so the control arms
/// run the team's default scheduler and no operator can steer them (spec 3.1 and the trust table in 5.6).
/// @dev Hand-over: configure RR-AC, call `rr.transferOwnership(lockAddress)` with the lock's address computed in
/// advance (CREATE), then deploy the lock: its constructor accepts the ownership and checks it.
/// `pause` and `resume` are each a no-op in the wrong state, and only the owner (this lock) can call them, so
/// `revive` always leaves the RC unpaused. A `revive` whose value cannot cover the debt reverts as a whole (the
/// team's `_pay` reverts), leaving the RC as it was.
contract RevivableLock {
    IReallocationReactiveLifecycle public immutable rr;

    /// @param debtBefore The RC's debt to the system contract before the revive (0 if unreadable).
    /// @param debtAfter Its debt after (0 when revived).
    event Revived(address indexed caller, uint256 value, uint256 debtBefore, uint256 debtAfter);

    error NotHandedOver();

    constructor(IReallocationReactiveLifecycle rr_) {
        rr = rr_;
        rr_.acceptOwnership();
        if (rr_.owner() != address(this)) revert NotHandedOver();
    }

    /// @notice Settles RR-AC's debt with `msg.value` (plus its balance) and restores its subscriptions.
    function revive() external payable {
        uint256 before = _debt();
        rr.pause();
        rr.resume{ value: msg.value }();
        emit Revived(msg.sender, msg.value, before, _debt());
    }

    function _debt() internal view returns (uint256) {
        try rr._SERVICE_PROVIDER() returns (IPayable sp) {
            try sp.debt(address(rr)) returns (uint256 d) {
                return d;
            } catch {
                return 0;
            }
        } catch {
            return 0;
        }
    }
}
