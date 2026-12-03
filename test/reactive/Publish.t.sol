// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR, FRStorage, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Publish triggers, payload, acks, timeouts and backoff (spec 5.3, spec-v1.2 3.7, 6, 7.1), through the real Omni
/// system contract: in split mode the publish is made in hop B (delta, heartbeat, status, tier; a tier change publishes
/// in the same hop), never in hop A or hop C; the modelTag is the cached wHash = keccak256(abi.encode(W)).
contract PublishTest is FRTestBase {
    uint8 internal constant H = 8;
    uint256 internal constant RL = H + 1;
    bytes32 internal constant CALLBACK_REQUEST = keccak256("CallbackRequest(uint256,address,address,uint8,bytes)");
    bytes32 internal constant PUBLISH_REQUESTED = keccak256("PublishRequested(uint64,uint8,uint32,uint8)");
    bytes32 internal constant TIER_CHANGED = keccak256("TierChanged(uint8,uint8,uint8,uint64,uint64,int64)");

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
        uint8 trigger;
    }

    function setUp() public {
        _deploy(FR.MODE_MODEL, H, false);
        _tick(); // init
    }

    /// The last setForecast request the system contract recorded for this contract, with its PublishRequested trigger.
    function _call(Vm.Log[] memory logs) internal view returns (Call memory c) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(fr) && logs[i].topics[0] == PUBLISH_REQUESTED) {
                (,, c.trigger) = abi.decode(logs[i].data, (uint8, uint32, uint8));
            }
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

    function _has(Vm.Log[] memory logs, bytes32 t0) internal view returns (bool) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(fr) && logs[i].topics[0] == t0) return true;
        }
        return false;
    }

    function _tickCall() internal returns (Call memory) {
        vm.recordLogs();
        _tick();
        return _call(vm.getRecordedLogs());
    }

    /// @dev The cached wHash (Layout.wHash, FRStorage.SLOT + 32).
    function _wHash() internal view returns (bytes32) {
        return vm.load(address(fr), bytes32(uint256(FRStorage.SLOT) + 32));
    }

    /// @dev Tier parameters that open CALIBRATED as soon as 8 blocks are complete (test only).
    function _permissive() internal pure returns (I.TierParams memory tp) {
        tp = ForesightDefaults.tiers();
        tp.minLabelsPerH = 0;
        tp.lossMinQ24 = 0;
        tp.covOpenLoQ24 = 0;
        tp.covCloseLoQ24 = 0;
        tp.covOpenHiQ24 = uint32(1 << 24);
        tp.covCloseHiQ24 = uint32(1 << 24);
        tp.eOpenQ24 = type(int64).max;
        tp.eCloseQ24 = type(int64).max;
    }

    /// @dev Split: ticks with A, B and C until the gate opens; acks every publish. Returns the opening hop B's logs.
    function _splitUntilOpen() internal returns (Vm.Log[] memory openLogs) {
        uint256 guard;
        while (fr.tier().tier == FR.TIER_CLOSED && guard++ < 400) {
            _randomFlows(guard, 2);
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
            _tick();
            uint64 t = nextTick - 1;
            (, openLogs) = _hopBLogs(t);
            if (_learnDue(t)) _hopC(t);
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "the window filled and the gate opened");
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
        assertEq(c.trigger, FR.P_STATUS);
        assertEq(c.tag, fr.weightsHash());
        assertEq(c.tag, _wHash(), "modelTag = the cached wHash");
        assertEq(c.ids.length, 3);
        for (uint256 m; m < 3; ++m) {
            assertEq(c.ids[m], pubIds[m]);
            uint256[3] memory slot = fr.ring(uint8(m), 1 % RL);
            assertEq(uint256(c.q90[m]), ((slot[2] >> FR.LANE_PUB) & 0xffff) * FR.WAD_PER_Q15, "q*_pub, WAD");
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

    /// spec-v1.2 6 (D12): BASELINE publishes the board's tier like MODEL. CLOSED: a status with gateOpen = 0, never
    /// PREPOSITION, not material (v1.1 published BASELINE as EARNED).
    function test_baseline_closedPublishesStatus_gateClosed_noPreposition() public {
        _deploy(FR.MODE_BASELINE, H, false);
        _tick();
        Call memory c = _tickCall();
        assertTrue(c.found);
        assertEq(c.flags, uint8(1 << T.KIND_SHIFT), "gate closed, no PREPOSITION");
        assertEq(c.trigger, FR.P_STATUS);
        assertEq(_pub().pending & FR.P_MATERIAL, 0, "a CLOSED BASELINE status is not material");
    }

    /// The keeper fallback (spec 5.4; spec-v1.2 4.1, phase F): with F_KEEPER on, a material publish (here the opening
    /// tier change, gate open) carries FLAG_KEEPER at the keeper gas limit; the CLOSED status before it carries neither
    /// (every case: ClosedGatePoke.t.sol). One hop, a permissive gate (test only).
    function test_keeperFlag_raisesTheGasLimitAndFlags() public {
        _deploy(FR.MODE_MODEL, 4, false);
        fr.setTierParams(_permissive());
        fr.setFlags(FR.F_KEEPER);
        _tick();
        Call memory c = _tickCall();
        assertEq(c.trigger, FR.P_STATUS, "a CLOSED status first");
        assertEq(c.gasLimit, 600_000, "not material: the normal gas limit");
        assertEq(c.flags & T.FLAG_KEEPER, 0, "not material: no FLAG_KEEPER");
        uint256 guard;
        while (fr.tier().tier == FR.TIER_CLOSED && guard++ < 300) {
            _randomFlows(guard, 2);
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
            c = _tickCall();
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "the window filled and the gate opened");
        assertTrue(c.found, "the tier change published at once");
        assertTrue(c.trigger & FR.P_TIER != 0);
        assertEq(c.flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN);
        assertEq(_pub().pending & FR.P_MATERIAL, FR.P_MATERIAL, "material");
        assertEq(c.gasLimit, FR.KEEPER_GAS);
        assertEq(c.flags & T.FLAG_KEEPER, T.FLAG_KEEPER);
    }

    /* --------------------------------------------- split: hop B publishes ----------------------------------------- */

    /// Split (spec-v1.2 3.7): hop A never requests the callback; hop B decides and publishes (here the first status);
    /// hop C (learning) and a repeated hop B publish nothing.
    function test_split_publishIsMadeInHopB_neverInHopAOrC() public {
        _deploy(FR.MODE_MODEL, H, true);
        _tick();
        vm.recordLogs();
        _tick(); // hop A
        assertFalse(_call(vm.getRecordedLogs()).found, "hop A never requests the callback");
        uint64 t = nextTick - 1;
        (, Vm.Log[] memory logs) = _hopBLogs(t);
        Call memory c = _call(logs);
        assertTrue(c.found, "hop B publishes");
        assertEq(c.epoch, 1);
        assertEq(c.trigger, FR.P_STATUS);
        vm.recordLogs();
        _deliver(_hopRec(fr, t, FR.HOP_B, 0)); // a duplicate hop B
        assertFalse(_call(vm.getRecordedLogs()).found, "a repeated hop B publishes nothing");
        // Once labels mature, hop C learns and publishes nothing.
        for (uint256 i; i < H + 1; ++i) {
            _ack(uint64(_pub().inFlight), FR.ACK_STORED);
            _tickSplit();
        }
        _tick();
        t = nextTick - 1;
        _hopB(t);
        assertTrue(_learnDue(t), "labels matured: hop C due");
        vm.recordLogs();
        _hopC(t);
        Vm.Log[] memory cl = vm.getRecordedLogs();
        assertFalse(_call(cl).found, "hop C never publishes");
        assertTrue(_has(cl, keccak256("TrainStep(uint64,uint8,bytes32)")), "hop C trains");
    }

    /* ------------------------------------------ tiers: open, windDown --------------------------------------------- */

    /// A permissive gate (for the test only) opens CALIBRATED as soon as the window is full: the tier change publishes
    /// at once with the gate open; an integrity strike then downgrades, which publishes windDown with the last q90 for
    /// the rest of its TTL ("no snap-back"). One hop.
    function test_tierChange_publishesOpenGate_thenWindDownOnDowngrade() public {
        _deploy(FR.MODE_MODEL, 4, false);
        fr.setTierParams(_permissive());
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
        assertTrue(c.trigger & FR.P_TIER != 0);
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

    /// Split: the hop B whose scoring changes the tier publishes it in the same hop (TierChanged and the setForecast
    /// request in one reaction, gate open); the hop B of the downgrade publishes the windDown in the same hop.
    function test_split_tierChange_publishesInTheSameHopB() public {
        _deploy(FR.MODE_MODEL, 4, true);
        fr.setTierParams(_permissive());
        _tick();
        Vm.Log[] memory openLogs = _splitUntilOpen();
        assertTrue(_has(openLogs, TIER_CHANGED), "the tier changed in this hop B");
        Call memory c = _call(openLogs);
        assertTrue(c.found, "and published in the same hop");
        assertTrue(c.trigger & FR.P_TIER != 0);
        assertEq(c.flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN);
        uint64[] memory openQ = c.q90;
        _ack(c.epoch, FR.ACK_STORED);
        if (_learnDue(nextTick - 1)) _hopC(nextTick - 1);

        ++nextTick; // a lost tick: strike, downgrade in the next hop B
        vm.recordLogs();
        _tick();
        assertFalse(_call(vm.getRecordedLogs()).found, "hop A never publishes");
        (, Vm.Log[] memory downLogs) = _hopBLogs(nextTick - 1);
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertTrue(_has(downLogs, TIER_CHANGED));
        c = _call(downLogs);
        assertTrue(c.found, "the downgrade publishes in the same hop B");
        assertEq(c.flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN);
        assertEq(c.flags & T.FLAG_GATE_OPEN, 0);
        for (uint256 m; m < 3; ++m) {
            assertEq(c.q90[m], openQ[m], "the last q90 stays in force");
        }
    }

    /// Split, gate open: a >= 2 pp move of q*_pub publishes in hop B as material (P_DELTA); with no move a heartbeat
    /// goes out once half the last TTL has passed (P_HEARTBEAT, not material).
    function test_split_deltaAndHeartbeat_publishInHopB() public {
        _deploy(FR.MODE_MODEL, 4, true);
        fr.setTierParams(_permissive());
        _tick();
        _splitUntilOpen();
        _ack(uint64(_pub().inFlight), FR.ACK_STORED);
        if (_learnDue(nextTick - 1)) _hopC(nextTick - 1);

        // Delta: a borrow of most of market 0's free liquidity lifts u (and every CP lane) by ~8 pp.
        _borrow(0, (tsa[0] - tba[0]) * 7 / 10);
        _tick();
        (, Vm.Log[] memory logs) = _hopBLogs(nextTick - 1);
        Call memory c = _call(logs);
        assertTrue(c.found, "a delta publishes in hop B");
        assertTrue(c.trigger & FR.P_DELTA != 0, "P_DELTA");
        assertEq(c.flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN);
        assertEq(_pub().pending & FR.P_MATERIAL, FR.P_MATERIAL, "material: its ack pokes");
        _ack(c.epoch, FR.ACK_STORED);
        if (_learnDue(nextTick - 1)) _hopC(nextTick - 1);

        // Heartbeat: no more moves; the next publish is a heartbeat after lastTtl / 2.
        bool hb;
        for (uint256 i; i < 8 && !hb; ++i) {
            _tick();
            (, logs) = _hopBLogs(nextTick - 1);
            c = _call(logs);
            if (_learnDue(nextTick - 1)) _hopC(nextTick - 1);
            if (!c.found) continue;
            if (fr.tier().tier == FR.TIER_CLOSED) break;
            if (c.trigger & FR.P_HEARTBEAT != 0 && c.trigger & FR.P_DELTA == 0) hb = true;
            _ack(c.epoch, FR.ACK_STORED);
        }
        assertTrue(hb, "a heartbeat published in hop B");
        assertEq(_pub().pending & FR.P_MATERIAL, 0, "a heartbeat alone is not material");
    }

    /* --------------------------------------------------- modelTag ------------------------------------------------- */

    /// spec-v1.2 3.5: the publish's modelTag is the cached wHash = keccak256(abi.encode(W)), written by initialize,
    /// initState, hop C (learning) and freezeTwin. In split mode hop B publishes before hop C learns, so the tag is the
    /// hash of the W that committed the published q90s.
    function test_modelTag_isWHash_afterInitLearnFreezeTwinAndInitState() public {
        _deploy(FR.MODE_MODEL, H, true);
        // initialize
        (uint256[6] memory w0,,) = fr.weights();
        assertEq(_wHash(), keccak256(abi.encode(w0)), "initialize writes wHash");
        _tick();
        _tick();
        (, Vm.Log[] memory logs) = _hopBLogs(nextTick - 1);
        assertEq(_call(logs).tag, keccak256(abi.encode(w0)), "first publish: W0");

        // learn (hop C): every publish carries the wHash of the W before its own tick's hop C.
        uint256 tagged;
        bytes32 first;
        for (uint256 i; i < 40; ++i) {
            Pub memory p = _pub();
            if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
            _randomFlows(i, 3);
            _tick();
            uint64 t = nextTick - 1;
            bytes32 before = fr.weightsHash();
            (, logs) = _hopBLogs(t);
            Call memory c = _call(logs);
            if (_learnDue(t)) _hopC(t);
            assertEq(_wHash(), fr.weightsHash(), "wHash = keccak256(W) after every hop C");
            if (!c.found) continue;
            assertEq(c.tag, before, "modelTag = wHash of the W that committed the q90s");
            if (first == 0) first = c.tag;
            ++tagged;
        }
        assertGt(tagged, 0);
        assertTrue(fr.weightsHash() != keccak256(abi.encode(w0)), "the head learned");

        // freezeTwin: wHash written (W unchanged).
        fr.freezeTwin();
        assertEq(_wHash(), fr.weightsHash(), "freezeTwin writes wHash");

        // initState: wHash = keccak256(st.w); the next publish carries it.
        I.InitState memory st;
        (st.w, st.f, st.v) = fr.weights();
        st.w[0] ^= 0x1000;
        for (uint256 m; m < 3; ++m) {
            st.hedge[m] = 0;
        }
        fr.initState(keccak256(abi.encode(st)), st);
        assertEq(_wHash(), keccak256(abi.encode(st.w)), "initState writes wHash");
        _ack(uint64(_pub().inFlight), FR.ACK_STORED);
        _tick(); // init tick after the reset
        for (uint256 i; i < 31; ++i) {
            _tick();
            (, logs) = _hopBLogs(nextTick - 1);
            Call memory c = _call(logs);
            if (c.found) {
                assertEq(c.tag, keccak256(abi.encode(st.w)), "the publish after initState carries the new W");
                return;
            }
        }
        revert("no publish after initState");
    }
}
