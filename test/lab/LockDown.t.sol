// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Test.sol";
import { IVaultV2 } from "@vault-v2/interfaces/IVaultV2.sol";

import { LabFixture } from "./helpers/LabFixture.sol";

/// @notice What outsiders (no lab token, no share) can and cannot do to the lab vaults (docs/architecture.md section 6,
/// docs/lab.md "Lock-down"). Regression tests for the December 2026 review.
contract LockDownTest is LabFixture {
    bytes32 internal constant VAULT_WITHDRAW = keccak256("Withdraw(address,address,address,uint256,uint256)");

    function setUp() public {
        _deployLab(true, 1_776_538_800 - 1 hours);
    }

    /// Review finding: with VaultV2's default forceDeallocate penalty (0), anyone could move any arm's funds from any
    /// clone market into idle for free, outside the allocator, its strategy, cooldown and maxMove. Every lab vault now
    /// has a non-zero penalty on its adapter, so the trailing penalty withdraw needs shares (or an allowance) the
    /// outsider does not have: the call reverts and nothing moves.
    function test_forceDeallocate_byAnOutsider_revertsOnEveryArm() public {
        for (uint256 j; j < 4; ++j) {
            IVaultV2 v = vaults[j];
            address ad = address(adapters[j]);
            assertEq(v.forceDeallocatePenalty(ad), FORCE_DEALLOCATE_PENALTY, "penalty set on the adapter");
            assertEq(v.balanceOf(stranger), 0);
            uint256 idle = tWETH.balanceOf(address(v));
            bytes memory m1 = abi.encode(clones[j * 3]);

            vm.prank(stranger);
            vm.expectRevert();
            v.forceDeallocate(ad, m1, 10e18, stranger);
            // Nor on behalf of the depositor (no allowance).
            vm.prank(stranger);
            vm.expectRevert();
            v.forceDeallocate(ad, m1, 10e18, address(probe));
            assertEq(tWETH.balanceOf(address(v)), idle, "nothing moved");
        }
    }

    /// Review finding (documented, not closable by gates): the token allowlist blocks every flow that moves a balance
    /// (a 0-asset deposit included), but a 0-asset withdraw with the vault itself as receiver moves nothing, burns no
    /// share and passes VaultV2's gates, so an outsider can emit the vault's `Withdraw` event at will. Each one is a
    /// paid reaction of the team RR scheduling that vault. Pinned here so the trust tables stay true; mitigations are
    /// operational (RR headroom, burn-rate alerts in ops/health.ts, revive / rrCall(resume) runbooks).
    function test_lockDown_zeroAssetWithdrawByAnOutsider_isNotBlocked_knownLimit() public {
        IVaultV2 v = vaults[2];
        assertFalse(tWETH.isAllowed(stranger));
        vm.prank(stranger);
        vm.expectRevert();
        v.deposit(0, stranger);

        uint256 supply = v.totalSupply();
        vm.recordLogs();
        vm.prank(stranger);
        v.withdraw(0, address(v), stranger);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        bool emitted;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(v) && logs[i].topics[0] == VAULT_WITHDRAW) emitted = true;
        }
        assertTrue(emitted, "a Withdraw event every RR of this vault pays to react to");
        assertEq(v.totalSupply(), supply, "nothing burned");
    }
}
