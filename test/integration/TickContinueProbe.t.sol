// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { ReactiveTest } from "reactive-test-lib/ReactiveTest.sol";
import { FeeMode } from "reactive-test-lib/ReactiveTypes.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";

import { TickContinueProbe } from "../../script/00_SpikeTickContinue.s.sol";

/// @notice Spike O2's probe on the reactive-test-lib Omni system contract: the cron tick emits two self-subscribed
/// `TickContinue` logs with a data word, both come back to the probe with the word intact, and the 180k and 290k gas
/// burns complete. This only shows the probe is correct; whether Lasna delivers the same way is what the spike measures.
contract TickContinueProbeTest is ReactiveTest {
    uint256 internal constant LASNA = 5_318_007;
    uint256 internal constant CRON100 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    bytes32 internal constant RECEIVED = keccak256("Received(uint64,uint8,bool,uint256,uint256)");
    bytes32 internal constant CONTINUE = 0x2bdc423aeed6d55a8f12a627db5bfa1137312ef81a22ac54c46e9c421d474f78;

    TickContinueProbe internal probe;

    function setUp() public {
        vm.roll(1_000);
        _reactiveSetUp(LASNA);
        probe = new TickContinueProbe{ value: 2 ether }(CRON100, 2, 180_000, 290_000);
        _registerContract(LASNA, address(probe));
        _reactUntilQuiescent(FeeMode.Subsidized, 4); // apply the subscriptions
    }

    function test_topicMatchesTheV12Event() public view {
        assertEq(bytes32(probe.CONTINUE_TOPIC()), CONTINUE);
    }

    function test_cronTick_deliversBothContinues_withDataIntact_andBurnsTheHopSizes() public {
        _emitCron(100);
        _reactUntilQuiescent(FeeMode.Subsidized, 6);
        assertEq(probe.emitted(), 1);
        assertEq(probe.received(), 2, "both continues delivered");
        assertEq(probe.bad(), 0, "data words intact");

        Vm.Log[] memory logs = _recordedLogs();
        uint256 seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(probe) || logs[i].topics[0] != RECEIVED) continue;
            (bool ok,, uint256 burned) = abi.decode(logs[i].data, (bool, uint256, uint256));
            uint8 hop = uint8(uint256(logs[i].topics[2]));
            assertTrue(ok);
            assertGe(burned, hop == 1 ? 180_000 : 290_000, "burned at least the hop size");
            ++seen;
        }
        assertEq(seen, 2);
    }

    function test_stopsEmittingAfterTicks_andReleasesItsCron() public {
        for (uint256 b = 100; b <= 400; b += 100) {
            vm.roll(b);
            _emitCron(b);
            _reactUntilQuiescent(FeeMode.Subsidized, 6);
        }
        assertEq(probe.emitted(), 2, "only `ticks` ticks emit");
        assertEq(probe.received(), 4);
        assertFalse(probe.cronOn(), "cron unsubscribed after the last tick");
    }

    function test_rejectsAWrongDataWord() public {
        // A forged continue from another address is ignored (not counted), and one with the right emitter but a
        // wrong word counts as bad: simulate the latter by calling react as the system with a tampered record.
        IReactive.LogRecord memory r;
        r.chainId = LASNA;
        r.contractAddress = address(probe);
        r.topic0 = uint256(CONTINUE);
        r.topic1 = 7;
        r.topic2 = 1;
        r.data = abi.encode(uint256(123));
        vm.prank(0x8888888888888888888888888888888888888888);
        probe.react(r);
        assertEq(probe.received(), 1);
        assertEq(probe.bad(), 1);
    }

    function test_stop_onlyOwner_returnsBalance() public {
        vm.prank(address(0xBAD));
        vm.expectRevert(TickContinueProbe.Unauthorized.selector);
        probe.stop(payable(address(0xBAD)), 1);

        uint256 before = address(this).balance;
        probe.stop(payable(address(this)), 1 ether);
        assertEq(address(this).balance, before + 1 ether);
        assertFalse(probe.cronOn());
    }

    receive() external payable { }
}
