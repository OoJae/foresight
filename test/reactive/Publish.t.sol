// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Publish triggers, payload, acks, timeouts and backoff (spec 5.3), through the real Omni system contract.
contract PublishTest is FRTestBase {
    bytes32 internal constant CALLBACK_REQUEST = keccak256("CallbackRequest(uint256,address,address,uint8,bytes)");

    struct Call {
        bool found;
        uint256 chainId;
        address recipient;
        uint64 gasLimit;
        uint64 epoch;
        uint32 ttl;
        uint8 flags;
        bytes32[] ids;
        uint64[] q90;
        bytes32 tag;
    }

    function setUp() public {
        _deploy(FR.MODE_MODEL, 12, false);
        _tick(); // init
    }

    /// The last setForecast request the system contract recorded for this contract.
    function _call(Vm.Log[] memory logs) internal view returns (Call memory c) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != SYS || logs[i].topics[0] != CALLBACK_REQUEST) continue;
            if (address(uint160(uint256(logs[i].topics[2]))) != address(fr)) continue;
            (, bytes memory cfgBytes) = abi.decode(logs[i].data, (uint8, bytes));
            ISystemContract.CallbackConfiguration_V_1_0 memory cfg =
                abi.decode(cfgBytes, (ISystemContract.CallbackConfiguration_V_1_0));
            bytes memory payload = cfg.payload;
            assertEq(bytes4(payload), FR.SET_FORECAST, "setForecast selector 0x36a79db6");
            bytes memory args = new bytes(payload.length - 4);
            for (uint256 k; k < args.length; ++k) {
                args[k] = payload[k + 4];
            }
            address rvm;
            (rvm, c.epoch, c.ttl, c.flags, c.ids, c.q90, c.tag) =
                abi.decode(args, (address, uint64, uint32, uint8, bytes32[], uint64[], bytes32));
            assertEq(rvm, address(0), "rvmId slot left to the network");
            c.found = true;
            c.chainId = cfg.chainId;
            c.recipient = cfg.recipient;
            c.gasLimit = cfg.gasLimit;
        }
    }

    function _tickCall() internal returns (Call memory) {
        vm.recordLogs();
        _tick();
        return _call(vm.getRecordedLogs());
    }

    /* ------------------------------------------------ payload --------------------------------------------------- */

    function test_publish_statusHeartbeatWhileClosed_payload() public {
        Call memory c = _tickCall();
        assertTrue(c.found, "the first tick publishes a status");
        assertEq(c.chainId, BASE_SEPOLIA);
        assertEq(c.recipient, store);
        assertEq(c.gasLimit, 600_000);
        assertEq(c.epoch, 1);
        assertEq(c.ttl, 640, "min(15 min, 8 measured ticks of 80 s)");
        assertEq(c.flags, uint8(1 << T.KIND_SHIFT), "TAPE kind, gate closed");
        assertEq(c.tag, fr.weightsHash());
        assertEq(c.ids.length, 3);
        for (uint256 m; m < 3; ++m) {
            assertEq(c.ids[m], pubIds[m]);
            uint256[3] memory slot = fr.ring(uint8(m), 1 % 12);
            assertEq(uint256(c.q90[m]), ((slot[2] >> 192) & 0xffff) * FR.WAD_PER_Q15, "the committed q90, WAD");
            assertLe(c.q90[m], 1e18);
            // Absolute scale: the markets sit at u ~ 0.85-0.89, so a q90 is a WAD in that range (not a raw Q15).
            assertGt(c.q90[m], 0.8e18);
        }
        Pub memory p = _pub();
        assertEq(p.inFlight, 1);
        assertEq(p.pending & FR.P_MATERIAL, 0, "a status heartbeat is not material");
    }

    function test_publish_closedGateWaitsThirtyTicksBetweenStatuses() public {
        _tickCall();
        _ack(1, FR.ACK_STORED);
        for (uint256 i; i < 29; ++i) {
            assertFalse(_tickCall().found);
        }
        Call memory c = _tickCall();
        assertTrue(c.found);
        assertEq(c.epoch, 2);
    }

    /* ---------------------------------------------------- acks ---------------------------------------------------- */

    function test_ack_clearsInFlight_lateAndUnknownEpochs() public {
        _tickCall();
        vm.expectEmit(true, false, false, false, address(fr));
        emit I.AckReceived(1, 0, 0, 0);
        _ack(1, FR.ACK_STORED);
        assertEq(_pub().inFlight, 0);
        _ack(1, FR.ACK_STORED); // repeated: late
        _ack(7, FR.ACK_STORED); // never sent: ignored
        assertEq(_pub().epoch, 1);
    }

    /* --------------------------------------------- timeout, backoff ---------------------------------------------- */

    function test_timeout_resendsUnderANewEpoch_thenStallsWithBackoff() public {
        Call memory c = _tickCall();
        assertEq(c.epoch, 1);
        // No ack: each tick is 74 Lasna blocks > the 20-block timeout.
        c = _tickCall();
        assertEq(c.epoch, 2, "resent under a new epoch");
        c = _tickCall();
        assertEq(c.epoch, 3);
        vm.expectEmit(false, false, false, true, address(fr));
        emit I.PublishStalled(3, 2);
        c = _tickCall(); // third consecutive timeout: stall, back off 2^1 ticks
        assertFalse(c.found);
        assertFalse(_tickCall().found, "still backing off");
        c = _tickCall();
        assertEq(c.epoch, 4, "resumes after 2 ticks");
        vm.expectEmit(false, false, false, true, address(fr));
        emit I.PublishStalled(4, 4);
        _tickCall(); // 2^2
        // An ack of the epoch in flight resets the timeout count; a late ack of an older one does not.
        for (uint256 i; i < 4; ++i) {
            _tickCall();
        }
        Pub memory p = _pub();
        assertEq(p.timeouts, 4);
        _ack(uint64(p.epoch), FR.ACK_STORED);
        if (p.inFlight != 0) assertEq(_pub().timeouts, 0);
    }

    /* ------------------------------------------------- BASELINE --------------------------------------------------- */

    function test_baseline_publishesGateOpenAndPreposition() public {
        _deploy(FR.MODE_BASELINE, 12, false);
        _tick();
        Call memory c = _tickCall();
        assertTrue(c.found);
        assertEq(c.flags, uint8((1 << T.KIND_SHIFT) | T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION), "D always applies its rule");
        assertEq(_pub().pending & FR.P_MATERIAL, FR.P_MATERIAL, "the first q90 moved >= 2 pp from nothing");
    }

    function test_keeperFlag_raisesTheGasLimitAndFlags() public {
        fr.setFlags(FR.F_KEEPER);
        Call memory c = _tickCall();
        assertEq(c.gasLimit, FR.KEEPER_GAS);
        assertEq(c.flags & T.FLAG_KEEPER, T.FLAG_KEEPER);
    }

    /* ---------------------------------------------- split: hop C -------------------------------------------------- */

    function test_split_publishGoesThroughHopC() public {
        _deploy(FR.MODE_MODEL, 12, true);
        _tick();
        vm.recordLogs();
        _tick(); // hop A decides
        assertFalse(_call(vm.getRecordedLogs()).found, "hop A never requests the callback");
        assertTrue(_core().flags & FR.F_PUB_DUE != 0);
        vm.recordLogs();
        _hopB(nextTick - 1);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertFalse(_call(logs).found, "nor hop B");
        bool handedOver;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == bytes32(FR.TICK_CONTINUE) && uint256(logs[i].topics[2]) == FR.HOP_PUBLISH) {
                handedOver = true;
            }
        }
        assertTrue(handedOver, "hop B emits TickContinue(T, 2)");
        vm.recordLogs();
        _hopC(nextTick - 1);
        Call memory c = _call(vm.getRecordedLogs());
        assertTrue(c.found);
        assertEq(c.epoch, 1);
        assertEq(_core().flags & FR.F_PUB_DUE, 0);
        // A repeated hop C publishes nothing more.
        vm.recordLogs();
        _hopC(nextTick - 1);
        assertFalse(_call(vm.getRecordedLogs()).found);
    }

    /* ------------------------------------------ tiers: open, windDown --------------------------------------------- */

    /// A permissive gate (for the test only) opens CALIBRATED as soon as the window is full: the tier change publishes
    /// at once with the gate open; an integrity strike then downgrades, which publishes windDown with the last q90 for
    /// the rest of its TTL ("no snap-back").
    function test_tierChange_publishesOpenGate_thenWindDownOnDowngrade() public {
        _deploy(FR.MODE_MODEL, 4, false);
        I.TierParams memory tp = ForesightDefaults.tiers();
        tp.minLabelsPerH = 0;
        tp.lossMinQ24 = 0;
        tp.ratioOpenQ24 = type(uint32).max;
        tp.ratioCloseQ24 = type(uint32).max;
        tp.covOpenLoQ24 = 0;
        tp.covCloseLoQ24 = 0;
        tp.covOpenHiQ24 = uint32(1 << 24);
        tp.covCloseHiQ24 = uint32(1 << 24);
        tp.eOpenQ24 = type(int64).max;
        tp.eCloseQ24 = type(int64).max;
        tp.eSkillQ24 = type(int64).max;
        fr.setTierParams(tp);
        _tick();
        Call memory c;
        uint256 guard;
        while (fr.tier().tier == FR.TIER_CLOSED && guard++ < 300) {
            _randomFlows(guard, 2);
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
            c = _tickCall();
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "the window filled and the gate opened");
        assertTrue(c.found, "the tier change published at once");
        assertEq(c.flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN);
        assertEq(c.flags & T.FLAG_PREPOSITION, 0, "TRIM only");
        uint64[] memory openQ = c.q90;
        _ack(c.epoch, FR.ACK_STORED);

        // Integrity strike (a missing tick) -> CLOSED -> windDown with the last q90 for the rest of its TTL.
        ++nextTick;
        c = _tickCall();
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertEq(fr.tier().reason, FR.R_INTEGRITY);
        assertTrue(c.found);
        assertEq(c.flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN);
        assertEq(c.flags & T.FLAG_GATE_OPEN, 0);
        assertLt(c.ttl, 640, "only the rest of the last TTL");
        for (uint256 m; m < 3; ++m) {
            assertEq(c.q90[m], openQ[m], "the last q90 stays in force");
        }
    }
}
