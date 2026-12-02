// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";

import { PreRegistry } from "../../src/lab/PreRegistry.sol";
import { LabToken } from "../../src/lab/mocks/LabToken.sol";
import { OracleMock } from "../../src/lab/mocks/OracleMock.sol";

contract PreRegistryTest is Test {
    address internal owner = makeAddr("owner");
    address internal stranger = makeAddr("stranger");
    PreRegistry internal reg;

    function setUp() public {
        vm.roll(1_000);
        reg = new PreRegistry(owner);
    }

    function test_commit_appendsAndEmitsPinnedEvent() public {
        bytes32 kind = reg.KIND_TAPE();
        vm.expectEmit(address(reg));
        emit PreRegistry.Committed(kind, keccak256("tape"), "ipfs://tape");
        vm.prank(owner);
        uint256 i = reg.commit(kind, keccak256("tape"), "ipfs://tape");
        assertEq(i, 0);
        PreRegistry.Entry memory e = reg.entry(0);
        assertEq(e.kind, kind);
        assertEq(e.hash, keccak256("tape"));
        assertEq(e.blockNumber, 1_000);
        assertFalse(e.futureBlock);
        assertEq(
            PreRegistry.Committed.selector, keccak256("Committed(bytes32,bytes32,string)"), "event signature (spec 3.1)"
        );
    }

    /// @dev Block order is the proof: a later commitment has a later block, and nothing can be rewritten.
    function test_commit_isAppendOnlyAndOrdered() public {
        vm.startPrank(owner);
        reg.commit(reg.KIND_PREREG(), keccak256("v1"), "");
        vm.roll(1_005);
        reg.commit(reg.KIND_PREREG(), keccak256("v2"), "");
        reg.commit(reg.KIND_WEIGHTS(), keccak256("w"), "");
        vm.stopPrank();
        assertEq(reg.count(), 3);
        assertLt(reg.entry(0).blockNumber, reg.entry(1).blockNumber);
        (uint256 idx, PreRegistry.Entry memory e) = reg.latest(reg.KIND_PREREG());
        assertEq(idx, 1);
        assertEq(e.hash, keccak256("v2"));
        assertEq(reg.entry(0).hash, keccak256("v1"), "the first commitment is still there");
    }

    function test_commit_ownerOnly() public {
        bytes32 kind = reg.KIND_CONFIG();
        vm.prank(stranger);
        vm.expectRevert(PreRegistry.Unauthorized.selector);
        reg.commit(kind, bytes32(0), "");
        vm.prank(stranger);
        vm.expectRevert(PreRegistry.Unauthorized.selector);
        reg.commitFutureBlock(kind, 2_000, "");
    }

    function test_seedBlock_mustBeInTheFuture_andRevealsWithin256Blocks() public {
        bytes32 kind = reg.KIND_SEED_BLOCK();
        vm.prank(owner);
        vm.expectRevert(abi.encodeWithSelector(PreRegistry.NotFuture.selector, 1_000, 1_000));
        reg.commitFutureBlock(kind, 1_000, "");
        vm.prank(owner);
        uint256 i = reg.commitFutureBlock(kind, 1_010, "seed for the reservoir");
        assertEq(reg.entry(i).hash, bytes32(uint256(1_010)));

        vm.expectRevert(abi.encodeWithSelector(PreRegistry.SeedUnavailable.selector, 1_010, 1_000));
        reg.revealSeed(i); // not mined yet

        vm.roll(1_011);
        bytes32 bh = keccak256("block 1010");
        vm.setBlockhash(1_010, bh);
        vm.prank(stranger); // anyone
        bytes32 seed = reg.revealSeed(i);
        assertEq(seed, keccak256(abi.encode(bh)));
        assertEq(reg.seedOf(i), seed);
        vm.expectRevert(PreRegistry.AlreadyRevealed.selector);
        reg.revealSeed(i);
    }

    function test_seedBlock_cannotRevealAfterTheWindow() public {
        bytes32 kind = reg.KIND_SEED_BLOCK();
        vm.prank(owner);
        uint256 i = reg.commitFutureBlock(kind, 1_010, "");
        vm.roll(1_010 + 300);
        vm.expectRevert(abi.encodeWithSelector(PreRegistry.SeedUnavailable.selector, 1_010, 1_310));
        reg.revealSeed(i);
    }

    /// Review finding: several future-block commitments let the operator reveal them all and pick the seed it likes.
    /// There is exactly one seed-block commitment; the official seed is its seed, even if a later block is committed
    /// under another kind.
    function test_seedBlock_isCommittedOnce_noSecondCandidate() public {
        bytes32 kind = reg.KIND_SEED_BLOCK();
        vm.expectRevert(abi.encodeWithSelector(PreRegistry.NoEntry.selector, kind));
        reg.seedBlock();
        vm.startPrank(owner);
        reg.commit(reg.KIND_TAPE(), keccak256("tape"), "");
        uint256 i = reg.commitFutureBlock(kind, 1_010, "the seed block");
        vm.expectRevert(abi.encodeWithSelector(PreRegistry.SeedBlockAlreadyCommitted.selector, i));
        reg.commitFutureBlock(kind, 1_020, "a second candidate");
        vm.expectRevert(PreRegistry.NotAFutureBlockCommitment.selector);
        reg.commit(kind, bytes32(uint256(1_030)), "nor as a plain commitment");
        reg.commitFutureBlock(reg.KIND_CONFIG(), 1_040, "other kinds may still commit future blocks");
        vm.stopPrank();

        (uint256 idx, uint64 x, bytes32 seed) = reg.seedBlock();
        assertEq(idx, i);
        assertEq(x, 1_010);
        assertEq(seed, bytes32(0), "not revealed yet");
        vm.roll(1_011);
        vm.setBlockhash(1_010, keccak256("block 1010"));
        bytes32 revealed = reg.revealSeed(i);
        (,, seed) = reg.seedBlock();
        assertEq(seed, revealed, "the official seed is the one commitment's");
    }

    function test_revealSeed_rejectsOrdinaryCommitments() public {
        bytes32 kind = reg.KIND_TAPE();
        vm.prank(owner);
        reg.commit(kind, bytes32(uint256(5)), "");
        vm.expectRevert(PreRegistry.NotAFutureBlockCommitment.selector);
        reg.revealSeed(0);
    }

    function test_ownership_twoStep() public {
        address next = makeAddr("next");
        vm.prank(owner);
        reg.transferOwnership(next);
        assertEq(reg.owner(), owner);
        vm.prank(next);
        reg.acceptOwnership();
        assertEq(reg.owner(), next);
    }
}

contract LabTokenTest is Test {
    address internal owner = makeAddr("owner");
    address internal minter = makeAddr("minter");
    address internal a = makeAddr("a");
    address internal b = makeAddr("b");
    address internal outsider = makeAddr("outsider");
    LabToken internal tok;

    function setUp() public {
        tok = new LabToken("tWETH", owner);
        vm.startPrank(owner);
        address[] memory list = new address[](3);
        (list[0], list[1], list[2]) = (minter, a, b);
        tok.setAllowedBatch(list);
        tok.setMinter(minter, true);
        vm.stopPrank();
    }

    function test_metadata() public view {
        assertEq(tok.name(), "tWETH");
        assertEq(tok.symbol(), "tWETH");
        assertEq(tok.decimals(), 18);
        assertTrue(tok.isAllowed(owner), "the owner is allowlisted");
    }

    function test_mint_onlyMintersToAllowed() public {
        vm.prank(minter);
        tok.mint(a, 5e18);
        assertEq(tok.balanceOf(a), 5e18);
        assertEq(tok.totalSupply(), 5e18);
        vm.prank(a);
        vm.expectRevert(LabToken.Unauthorized.selector);
        tok.mint(a, 1);
        vm.prank(minter);
        vm.expectRevert(abi.encodeWithSelector(LabToken.NotAllowed.selector, outsider));
        tok.mint(outsider, 1);
    }

    function test_transfer_bothEndsMustBeAllowed() public {
        vm.prank(minter);
        tok.mint(a, 5e18);
        vm.prank(a);
        tok.transfer(b, 1e18);
        assertEq(tok.balanceOf(b), 1e18);
        vm.prank(a);
        vm.expectRevert(abi.encodeWithSelector(LabToken.NotAllowed.selector, outsider));
        tok.transfer(outsider, 1);
        // An allowance does not let an outsider pull tokens to itself.
        vm.prank(a);
        tok.approve(outsider, type(uint256).max);
        vm.prank(outsider);
        vm.expectRevert(abi.encodeWithSelector(LabToken.NotAllowed.selector, outsider));
        tok.transferFrom(a, outsider, 1);
        // De-listing freezes an address.
        vm.prank(owner);
        tok.setAllowed(b, false);
        vm.prank(b);
        vm.expectRevert(abi.encodeWithSelector(LabToken.NotAllowed.selector, b));
        tok.transfer(a, 1);
    }

    function test_transferFrom_spendsAllowance() public {
        vm.prank(minter);
        tok.mint(a, 5e18);
        vm.prank(a);
        tok.approve(b, 2e18);
        vm.prank(b);
        tok.transferFrom(a, b, 1.5e18);
        assertEq(tok.allowance(a, b), 0.5e18);
        vm.prank(b);
        vm.expectRevert(LabToken.InsufficientAllowance.selector);
        tok.transferFrom(a, b, 1e18);
        vm.prank(a);
        vm.expectRevert(LabToken.InsufficientBalance.selector);
        tok.transfer(b, 10e18);
    }

    function test_admin_ownerOnly_twoStepOwnership() public {
        vm.startPrank(outsider);
        vm.expectRevert(LabToken.Unauthorized.selector);
        tok.setAllowed(outsider, true);
        vm.expectRevert(LabToken.Unauthorized.selector);
        tok.setMinter(outsider, true);
        vm.stopPrank();
        vm.prank(owner);
        tok.transferOwnership(a);
        vm.prank(a);
        tok.acceptOwnership();
        assertEq(tok.owner(), a);
    }

    function testFuzz_transfer_conservesSupply(uint96 x, uint96 y) public {
        vm.prank(minter);
        tok.mint(a, uint256(x) + y);
        vm.prank(a);
        tok.transfer(b, y);
        assertEq(tok.balanceOf(a) + tok.balanceOf(b), tok.totalSupply());
    }

    function test_oracleMock_fixedPrice() public {
        OracleMock o = new OracleMock(1e36);
        assertEq(o.price(), 1e36);
    }
}
