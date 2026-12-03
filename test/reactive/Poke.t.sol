// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice The ack-gated synchronous poke of the team's ReallocationReactive (spec 5.4), against a real, unmodified RR
/// owned by ForesightReactive (transferOwnership, then acceptRrOwnership), on a TRIGGER instance (FR-E).
contract PokeTest is FRTestBase {
    ReallocationReactive internal rr;
    address internal allocatorB = makeAddr("allocator-B");
    address internal vaultB = makeAddr("vault-B");
    uint256 internal constant RR_ACK = 0xee0cdc0224e2552ddce10a6ae9c2ddaeb2f930a1a53410bcc7592be71bd79396;

    function setUp() public {
        // FR-E (TRIGGER, spec-v1.2 6): a >= 2 pp delta publishes as material regardless of the tier, from the first
        // tick (the q90 moved from nothing). v1.1 used BASELINE, which published as EARNED; in v1.2 a CLOSED BASELINE
        // never pokes. The ack-gated poke itself is the same in every mode.
        _deploy(FR.MODE_TRIGGER, 8, false);
        rr = new ReallocationReactive(FR.CRON1000, 1);
        rr.setAllocator(BASE_SEPOLIA, allocatorB);
        // Team defaults converted to Lasna blocks (spec 3.1).
        rr.addVault(BASE_SEPOLIA, vaultB, _params());
        rr.transferOwnership(address(fr));
        fr.setRR(address(rr), BASE_SEPOLIA, vaultB, allocatorB);
        fr.acceptRrOwnership();
        assertEq(rr.owner(), address(fr));
        _tick();
    }

    function _params() internal pure returns (ReallocationReactive.VaultParams memory) {
        return ReallocationReactive.VaultParams({
            minGapBlocks: 665,
            ackTimeoutBlocks: 1847,
            heartbeatBlocks: 15_956,
            maxAttempts: 3,
            callbackGasLimit: 3_000_000,
            minFlowAssets: 0.5e18
        });
    }

    function _rrState() internal view returns (ReallocationReactive.VaultState memory s) {
        (, s,) = rr.vaultInfo(BASE_SEPOLIA, vaultB);
    }

    /// The allocator's RebalanceProcessed ack, delivered to RR (as the network would).
    function _rrAck(uint64 requestId, uint8 status) internal {
        IReactive.LogRecord memory r;
        r.chainId = BASE_SEPOLIA;
        r.contractAddress = allocatorB;
        r.topic0 = RR_ACK;
        r.topic1 = uint160(vaultB);
        r.topic2 = requestId;
        r.data = abi.encode(status, uint256(0), bytes(""));
        vm.prank(SYS);
        rr.react(r);
    }

    function _rrCron() internal {
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = FR.CRON_EMITTER;
        r.topic0 = FR.CRON1000;
        vm.prank(SYS);
        rr.react(r);
    }

    /// Ticks until FR has a material publish in flight; returns its epoch.
    function _materialInFlight() internal returns (uint64) {
        for (uint256 i; i < 40; ++i) {
            Pub memory p = _pub();
            if (p.inFlight != 0 && p.pending & FR.P_MATERIAL != 0) return uint64(p.inFlight);
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
            // Move a market by more than 2 pp so the next forecast is material.
            uint256 m = i % 3;
            uint256 a = (tsa[m] - tba[m]) / 4;
            if (i % 2 == 0) _borrow(m, a);
            else _repay(m, a);
            _tick();
        }
        revert("no material publish");
    }

    /* ---------------------------------------------------- pokes --------------------------------------------------- */

    function test_poke_onStoredAckOfAMaterialPublish() public {
        uint64 e = _materialInFlight();
        assertEq(_rrState().inFlight, 0);
        vm.expectEmit(true, false, false, false, address(fr));
        emit I.RRPoked(e);
        _ack(e, FR.ACK_STORED);
        ReallocationReactive.VaultState memory s = _rrState();
        assertGt(s.inFlight, 0, "RR sent its rebalance callback, from its own state machine");
        assertEq(s.attempts, 0);
    }

    function test_poke_onClampedAckToo() public {
        uint64 e = _materialInFlight();
        vm.expectEmit(true, false, false, false, address(fr));
        emit I.RRPoked(e);
        _ack(e, FR.ACK_CLAMPED);
    }

    function test_poke_notOnStaleOrMalformedAck() public {
        uint64 e = _materialInFlight();
        _ack(e, 2); // Stale: the store holds newer data
        assertEq(_rrState().inFlight, 0);
        e = _materialInFlight();
        _ack(e, 4); // Malformed
        assertEq(_rrState().inFlight, 0);
    }

    function test_poke_skippedWhileRrHasARequestInFlight() public {
        uint64 e = _materialInFlight();
        _ack(e, FR.ACK_STORED); // poked: RR request in flight
        uint64 rid = _rrState().inFlight;
        assertGt(rid, 0);
        e = _materialInFlight();
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RRPokeSkipped(e, FR.SKIP_IN_FLIGHT);
        _ack(e, FR.ACK_STORED);
        assertEq(_rrState().inFlight, rid, "RR untouched");
    }

    function test_poke_skippedWithinRrMinGap() public {
        uint64 e = _materialInFlight();
        _ack(e, FR.ACK_STORED);
        _rrAck(_rrState().inFlight, 0); // Executed: RR idle again, sentAt recent
        e = _materialInFlight(); // a few ticks: < 665 blocks since RR's send
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RRPokeSkipped(e, FR.SKIP_MIN_GAP);
        _ack(e, FR.ACK_STORED);
    }

    function test_poke_skippedAfterRrFailures_keepsItsBackoff() public {
        uint64 e = _materialInFlight();
        _ack(e, FR.ACK_STORED);
        _rrAck(_rrState().inFlight, 5); // Failed: RR backs off (failures = 1)
        assertEq(_rrState().failures, 1);
        vm.roll(vm.getBlockNumber() + 10_000);
        e = _materialInFlight();
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RRPokeSkipped(e, FR.SKIP_FAILURES);
        _ack(e, FR.ACK_STORED);
        assertEq(_rrState().failures, 1);
    }

    function test_poke_skippedAfterRrRetriesExhausted_keepsRetriesExhausted() public {
        uint64 e = _materialInFlight();
        _ack(e, FR.ACK_STORED);
        // Three lost deliveries: RR times out three times (cron ticks past ackTimeout) and gives up until its heartbeat.
        for (uint256 i; i < 3; ++i) {
            vm.roll(vm.getBlockNumber() + 1847);
            _rrCron();
        }
        ReallocationReactive.VaultState memory s = _rrState();
        assertEq(s.attempts, 3);
        assertEq(s.inFlight, 0);
        e = _materialInFlight();
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RRPokeSkipped(e, FR.SKIP_ATTEMPTS);
        _ack(e, FR.ACK_STORED);
        assertEq(_rrState().attempts, 3, "a poke would have reset RR's attempts");
    }

    function test_poke_skippedWhenRrPaused() public {
        fr.rrCall(abi.encodeCall(ReallocationReactive.pause, ()), 0);
        uint64 e = _materialInFlight();
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RRPokeSkipped(e, FR.SKIP_RR_PAUSED);
        _ack(e, FR.ACK_STORED);
    }

    function test_poke_failsSoftWithoutOwnership() public {
        // Hand RR back: FR can no longer poke; the failure is reported, never reverted.
        fr.rrCall(abi.encodeCall(ReallocationReactive.transferOwnership, (address(this))), 0);
        rr.acceptOwnership();
        uint64 e = _materialInFlight();
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RRPokeSkipped(e, FR.SKIP_POKE_FAILED);
        _ack(e, FR.ACK_STORED);
    }

    function test_poke_notSet() public {
        fr.setRR(address(0), 0, address(0), address(0));
        uint64 e = _materialInFlight();
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RRPokeSkipped(e, FR.SKIP_NOT_SET);
        _ack(e, FR.ACK_STORED);
    }

    function test_noPoke_forAStatusHeartbeat() public {
        _deploy(FR.MODE_MODEL, 12, false); // a closed MODEL gate publishes status heartbeats only
        rr = new ReallocationReactive(FR.CRON1000, 1);
        rr.setAllocator(BASE_SEPOLIA, allocatorB);
        rr.addVault(BASE_SEPOLIA, vaultB, _params());
        rr.transferOwnership(address(fr));
        fr.setRR(address(rr), BASE_SEPOLIA, vaultB, allocatorB);
        fr.acceptRrOwnership();
        _tick();
        _tick();
        Pub memory p = _pub();
        assertEq(p.pending & FR.P_MATERIAL, 0);
        _ack(uint64(p.inFlight), FR.ACK_STORED);
        assertEq(_rrState().inFlight, 0);
    }

    /// A hostile or broken RR (huge or short return data, reverts) cannot break the ack: the publish state machine still
    /// clears, and the skip is reported.
    function test_poke_hostileRrCannotBreakTheAck() public {
        ReturnBomb bomb = new ReturnBomb();
        fr.setRR(address(bomb), BASE_SEPOLIA, vaultB, allocatorB);
        uint64 e = _materialInFlight();
        bomb.setMode(1); // 4 KB of 0xff for every call (within the 30k gas cap of the read)
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RRPokeSkipped(e, FR.SKIP_RR_PAUSED); // only the first word is read: non-zero = paused
        _ack(e, FR.ACK_STORED);
        assertEq(_pub().inFlight, 0, "the ack still cleared the publish");
        e = _materialInFlight();
        bomb.setMode(2); // 31 bytes: too short
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RRPokeSkipped(e, FR.SKIP_READ_FAILED);
        _ack(e, FR.ACK_STORED);
        e = _materialInFlight();
        bomb.setMode(3); // reverts
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RRPokeSkipped(e, FR.SKIP_READ_FAILED);
        _ack(e, FR.ACK_STORED);
    }

    /* -------------------------------------------- owner pass-through ---------------------------------------------- */

    function test_rrCall_curatorEquivalentOverItsVault() public {
        ReallocationReactive.VaultParams memory p = _params();
        p.minGapBlocks = 700;
        fr.rrCall(abi.encodeCall(ReallocationReactive.updateVault, (BASE_SEPOLIA, vaultB, p)), 0);
        (ReallocationReactive.VaultParams memory got,,) = rr.vaultInfo(BASE_SEPOLIA, vaultB);
        assertEq(got.minGapBlocks, 700);
        vm.prank(makeAddr("stranger"));
        vm.expectRevert(I.Unauthorized.selector);
        fr.rrCall(abi.encodeCall(ReallocationReactive.pause, ()), 0);
        // A failing call reverts the owner transaction (it is not react()).
        vm.expectRevert();
        fr.rrCall(abi.encodeCall(ReallocationReactive.addVault, (BASE_SEPOLIA, vaultB, p)), 0);
    }

    function test_rebalanceProcessed_isObserved() public {
        vm.expectEmit(true, false, false, true, address(fr));
        emit I.RebalanceObserved(42, 0, 7e18);
        _deliver(
            _rec(BASE_SEPOLIA, allocatorB, RR_ACK, uint160(vaultB), 42, 0, abi.encode(uint8(0), uint256(7e18), bytes("")))
        );
    }
}

/// @dev A fake RR that answers every call with a return-data bomb, too little data, or a revert.
contract ReturnBomb {
    uint256 public mode;

    function setMode(uint256 m) external {
        mode = m;
    }

    fallback() external {
        uint256 m = mode;
        assembly {
            if eq(m, 1) {
                for { let i := 0 } lt(i, 4096) { i := add(i, 32) } { mstore(i, not(0)) }
                return(0, 4096)
            }
            if eq(m, 2) { return(0, 31) }
            revert(0, 0)
        }
    }
}
