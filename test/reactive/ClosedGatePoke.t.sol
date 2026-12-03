// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice "A closed gate never pokes" RR, without exception (spec-v1.2 4.1, the paragraph on a downgrade to CLOSED;
/// 11 "Worst case"; phase E). A MODEL or BASELINE instance (one hop, H = 4, test-only tier parameters that open
/// the gate as soon as the window is full) owns a real, unmodified ReallocationReactive that is idle and past its min
/// gap whenever an ack arrives, so any poke attempt would show as RRPoked or RRPokeSkipped:
/// - a downgrade to CLOSED publishes windDown, not material: its Stored or Clamped ack emits neither event (MODEL and
///   BASELINE);
/// - a material publish sent while CALIBRATED whose gate closes before its ack: the ack does not poke (MODEL and
///   BASELINE);
/// - a material publish requeued (timeout, or `resetPublish`) after the gate closed is resent not material;
/// - controls: EARNED -> CALIBRATED still publishes windDown with the gate open and pokes on a Stored ack, and TRIGGER
///   (FR-E, no gate, tier CLOSED) still pokes on a material Stored or Clamped ack, the requeued resend included.
/// The keeper fallback (F_KEEPER; phase F): the store pokes the allocator synchronously on any written publish that
/// carries FLAG_KEEPER, so FR sets FLAG_KEEPER (and the keeper gas limit) only on a material publish. A CLOSED status,
/// a downgrade's windDown, a material publish resent after the gate closed and a gate-open heartbeat carry neither;
/// a gate-open material publish (its timeout resend included), EARNED -> CALIBRATED's windDown and TRIGGER's material
/// publish carry both. That channel is judged at the send: a gate-open send whose callback executes on Base after the
/// gate closed (late delivery, or a timed-out send that lands before its resend) still makes the store poke once. These
/// tests pin FR's flags, not delivery order.
/// The v1.1-style flows test (`test_noPokeWhileClosed_modelAndBaseline`, Baseline.t.sol) stays as it is.
contract ClosedGatePokeTest is FRTestBase {
    uint8 internal constant H = 4;
    uint256 internal constant RR_ACK = 0xee0cdc0224e2552ddce10a6ae9c2ddaeb2f930a1a53410bcc7592be71bd79396;
    uint16 internal constant RR_MIN_GAP = 1;

    ReallocationReactive internal rr;
    address internal allocator = makeAddr("allocator");
    address internal vault = makeAddr("vault");

    /* --------------------------------------------------- fixture -------------------------------------------------- */

    /// @dev Test-only tier parameters: no label, loss or coverage floor (the gate opens once the window holds 8
    /// blocks), with the given e-process thresholds (eClose <= eOpen).
    function _tiers(int64 eOpen, int64 eClose) internal pure returns (I.TierParams memory tp) {
        tp = ForesightDefaults.tiers();
        tp.minLabelsPerH = 0;
        tp.lossMinQ24 = 0;
        tp.covOpenLoQ24 = 0;
        tp.covCloseLoQ24 = 0;
        tp.covOpenHiQ24 = uint32(1 << 24);
        tp.covCloseHiQ24 = uint32(1 << 24);
        tp.eOpenQ24 = eOpen;
        tp.eCloseQ24 = eClose;
    }

    /// @dev The setForecast request's gas limit without and with the keeper fallback (FRTestBase's `setStore`).
    uint64 internal constant PUBLISH_GAS = 600_000;

    function _wireRR() internal {
        rr = new ReallocationReactive(FR.CRON1000, 1);
        rr.setAllocator(BASE_SEPOLIA, allocator);
        rr.addVault(
            BASE_SEPOLIA,
            vault,
            ReallocationReactive.VaultParams({
                minGapBlocks: RR_MIN_GAP,
                ackTimeoutBlocks: 1847,
                heartbeatBlocks: 15_956,
                maxAttempts: 3,
                callbackGasLimit: 3_000_000,
                minFlowAssets: 0.5e18
            })
        );
        rr.transferOwnership(address(fr));
        fr.setRR(address(rr), BASE_SEPOLIA, vault, allocator);
        fr.acceptRrOwnership();
    }

    /// @dev A MODEL or BASELINE instance (one hop) with an owned RR, initialised (tick 0).
    function _instance(uint8 mode, int64 eOpen, int64 eClose) internal {
        _deploy(mode, H, false);
        fr.setTierParams(_tiers(eOpen, eClose));
        _wireRR();
        _tick();
    }

    /// @dev A MODEL instance (one hop) with an owned RR, initialised (tick 0).
    function _model(int64 eOpen, int64 eClose) internal {
        _instance(FR.MODE_MODEL, eOpen, eClose);
    }

    function _rrState() internal view returns (ReallocationReactive.VaultState memory s) {
        (, s,) = rr.vaultInfo(BASE_SEPOLIA, vault);
    }

    /// @dev The allocator acks RR's request in flight (Executed), so that RR is idle again.
    function _rrSettle() internal {
        uint64 rid = _rrState().inFlight;
        if (rid == 0) return;
        IReactive.LogRecord memory r;
        r.chainId = BASE_SEPOLIA;
        r.contractAddress = allocator;
        r.topic0 = RR_ACK;
        r.topic1 = uint160(vault);
        r.topic2 = rid;
        r.data = abi.encode(uint8(0), uint256(0), bytes(""));
        vm.prank(SYS);
        rr.react(r);
    }

    /// @dev Acks FR's publish in flight (Stored) and settles RR.
    function _ackAndSettle() internal {
        Pub memory p = _pub();
        if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
        _rrSettle();
    }

    /// @dev RR would accept a poke now: not paused, nothing in flight, no failures or attempts, min gap passed. So a
    /// poke attempt would emit RRPoked, and a skip would have to be FR's own.
    function _assertRrWouldAcceptAPoke() internal view {
        ReallocationReactive.VaultState memory s = _rrState();
        assertFalse(rr.paused(), "RR not paused");
        assertEq(s.inFlight, 0, "RR idle");
        assertEq(s.failures, 0, "no RR failures");
        assertEq(s.attempts, 0, "no RR attempts");
        assertGe(vm.getBlockNumber(), uint256(s.sentAt) + RR_MIN_GAP, "RR's min gap passed");
    }

    /// @dev Ticks with random flows, acking every publish and settling RR, until the tier is `want`; then acks the
    /// tier change's publish (gate open: it pokes) and settles RR.
    function _openTo(uint8 want) internal {
        uint256 guard;
        while (fr.tier().tier != want && guard++ < 300) {
            _randomFlows(guard, 2);
            _ackAndSettle();
            _tick();
        }
        assertEq(fr.tier().tier, want, "the window filled and the gate opened");
        _ackAndSettle();
    }

    /// @dev Moves a market by a quarter of its free liquidity per tick, acking non-material publishes, until a
    /// material publish (P_DELTA, gate open) is in flight; returns its epoch.
    function _materialInFlight() internal returns (uint64) {
        for (uint256 i; i < 40; ++i) {
            Pub memory p = _pub();
            if (p.inFlight != 0 && p.pending & FR.P_MATERIAL != 0) return uint64(p.inFlight);
            _ackAndSettle();
            uint256 m = i % 3;
            uint256 a = (tsa[m] - tba[m]) / 4;
            if (i % 2 == 0) _borrow(m, a);
            else _repay(m, a);
            _tick();
        }
        revert("no material publish");
    }

    /// @dev Delivers a ForecastAck and counts FR's RRPoked and RRPokeSkipped in that reaction.
    function _ackCounting(uint64 epoch, uint8 status) internal returns (uint256 pokes, uint256 skips) {
        vm.recordLogs();
        _ack(epoch, status);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_countOf(logs, address(fr), I.AckReceived.selector), 1, "the ack of the epoch in flight");
        pokes = _countOf(logs, address(fr), I.RRPoked.selector);
        skips = _countOf(logs, address(fr), I.RRPokeSkipped.selector);
    }

    /// @dev One tick with its setForecast requests and logs.
    function _tickRequests() internal returns (Req[] memory rs, Vm.Log[] memory logs) {
        vm.recordLogs();
        _tick();
        logs = vm.getRecordedLogs();
        rs = _requests(logs, address(fr));
    }

    /// @dev The gas limit of every callback FR requested among `logs` (the system contract's CallbackRequest), in
    /// order: one per setForecast request of `_requests`.
    function _gasLimits(Vm.Log[] memory logs) internal view returns (uint64[] memory out) {
        out = new uint64[](logs.length);
        uint256 n;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != SYS || logs[i].topics[0] != CALLBACK_REQUEST_T0) continue;
            if (address(uint160(uint256(logs[i].topics[2]))) != address(fr)) continue;
            (, bytes memory cfgBytes) = abi.decode(logs[i].data, (uint8, bytes));
            out[n++] = abi.decode(cfgBytes, (ISystemContract.CallbackConfiguration_V_1_0)).gasLimit;
        }
        assembly ("memory-safe") {
            mstore(out, n)
        }
    }

    /// @dev One tick that sends exactly one setForecast request: the request and its gas limit.
    function _tickOneSend() internal returns (Req memory r, uint64 gasLimit) {
        (Req[] memory rs, Vm.Log[] memory logs) = _tickRequests();
        uint64[] memory gs = _gasLimits(logs);
        assertEq(rs.length, 1, "one setForecast request");
        assertEq(gs.length, 1, "one callback request");
        return (rs[0], gs[0]);
    }

    /// @dev With F_KEEPER on, the publish just sent carries FLAG_KEEPER and the keeper gas limit iff it is material
    /// (phase F), and `material` says which it must be.
    function _assertKeeper(Req memory r, uint64 gasLimit, bool material, string memory what) internal view {
        assertEq(_pub().inFlight, r.epoch, what);
        assertEq(_pub().pending & FR.P_MATERIAL != 0, material, string.concat(what, ": materiality"));
        if (material) {
            assertEq(r.flags & T.FLAG_KEEPER, T.FLAG_KEEPER, string.concat(what, ": FLAG_KEEPER"));
            assertEq(gasLimit, FR.KEEPER_GAS, string.concat(what, ": keeper gas limit"));
        } else {
            assertEq(r.flags & T.FLAG_KEEPER, 0, string.concat(what, ": no FLAG_KEEPER"));
            assertEq(gasLimit, PUBLISH_GAS, string.concat(what, ": the normal gas limit"));
        }
    }

    /* ----------------------------------- (a) a downgrade to CLOSED never pokes ------------------------------------ */

    function test_closedGate_downgradeWindDown_ackStored_neverPokes() public {
        _downgradeWindDownNeverPokes(FR.MODE_MODEL, FR.ACK_STORED);
    }

    function test_closedGate_downgradeWindDown_ackClamped_neverPokes() public {
        _downgradeWindDownNeverPokes(FR.MODE_MODEL, FR.ACK_CLAMPED);
    }

    function test_closedGate_baseline_downgradeWindDown_ackStored_neverPokes() public {
        _downgradeWindDownNeverPokes(FR.MODE_BASELINE, FR.ACK_STORED);
    }

    function test_closedGate_baseline_downgradeWindDown_ackClamped_neverPokes() public {
        _downgradeWindDownNeverPokes(FR.MODE_BASELINE, FR.ACK_CLAMPED);
    }

    /// CALIBRATED, then a lost tick: an integrity strike downgrades to CLOSED, and the tier change publishes windDown
    /// at once (the last q90 for the rest of its TTL, gate closed). It is not material, and its ack (`status`) emits
    /// neither RRPoked nor RRPokeSkipped while RR would accept a poke.
    function _downgradeWindDownNeverPokes(uint8 mode, uint8 status) internal {
        _instance(mode, type(int64).max, type(int64).max); // CALIBRATED only
        _openTo(FR.TIER_CALIBRATED);

        ++nextTick; // a lost tick: strike, CLOSED in this tick's scoring
        (Req[] memory rs,) = _tickRequests();
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertEq(fr.tier().reason, FR.R_INTEGRITY);
        assertEq(rs.length, 1, "the downgrade publishes at once");
        assertEq(rs[0].trigger & (FR.P_TIER | FR.P_WIND), FR.P_TIER | FR.P_WIND, "a tier change with windDown");
        assertEq(rs[0].flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN, "WIND_DOWN");
        assertEq(rs[0].flags & T.FLAG_GATE_OPEN, 0, "gate closed");
        Pub memory p = _pub();
        assertEq(p.inFlight, rs[0].epoch);
        assertEq(p.pending & FR.P_MATERIAL, 0, "a windDown sent with the gate closed is not material");
        assertEq(p.pending & FR.P_WIND_SENT, FR.P_WIND_SENT);

        _assertRrWouldAcceptAPoke();
        (uint256 pokes, uint256 skips) = _ackCounting(rs[0].epoch, status);
        assertEq(pokes, 0, "no RRPoked");
        assertEq(skips, 0, "no RRPokeSkipped: no poke is even attempted");
        assertEq(_rrState().inFlight, 0, "RR untouched");
        assertEq(_pub().inFlight, 0, "the ack still cleared the publish");
    }

    /* ------------------------- (b) a material publish whose gate closes before its ack ---------------------------- */

    function test_closedGate_materialSentWhileCalibrated_closedBeforeAck_neverPokes() public {
        _closedBeforeAckNeverPokes(FR.MODE_MODEL);
    }

    function test_closedGate_baseline_materialSentWhileCalibrated_closedBeforeAck_neverPokes() public {
        _closedBeforeAckNeverPokes(FR.MODE_BASELINE);
    }

    /// A material publish (P_DELTA) goes out while CALIBRATED; the gate closes (lost tick) before its ack arrives. The
    /// ack finds the tier CLOSED and does not poke. The windDown that waited for the free slot goes out at the next
    /// tick, not material, and its ack does not poke either.
    function _closedBeforeAckNeverPokes(uint8 mode) internal {
        _instance(mode, type(int64).max, type(int64).max);
        fr.setStore(BASE_SEPOLIA, store, 600_000, 200, 900); // a 200-block timeout: the publish outlives one tick (74)
        _openTo(FR.TIER_CALIBRATED);
        uint64 e = _materialInFlight();
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "sent with the gate open");
        _rrSettle();

        ++nextTick; // a lost tick: CLOSED, while the material publish is still in flight
        (Req[] memory rs,) = _tickRequests();
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertEq(rs.length, 0, "one publish in flight at most: the windDown waits");
        Pub memory p = _pub();
        assertEq(p.inFlight, e, "still in flight, not timed out");
        assertEq(p.pending & FR.P_MATERIAL, FR.P_MATERIAL, "it was sent material");
        assertEq(p.pending & (FR.P_TIER | FR.P_WIND), FR.P_TIER | FR.P_WIND, "the windDown is pending");

        _assertRrWouldAcceptAPoke();
        (uint256 pokes, uint256 skips) = _ackCounting(e, FR.ACK_STORED);
        assertEq(pokes, 0, "the gate closed before the ack: no RRPoked");
        assertEq(skips, 0, "and no RRPokeSkipped");
        assertEq(_rrState().inFlight, 0, "RR untouched");

        (rs,) = _tickRequests();
        assertEq(rs.length, 1, "the pending windDown goes out");
        assertEq(rs[0].flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN);
        assertEq(rs[0].flags & T.FLAG_GATE_OPEN, 0);
        assertEq(_pub().pending & FR.P_MATERIAL, 0, "not material");
        _assertRrWouldAcceptAPoke();
        (pokes, skips) = _ackCounting(rs[0].epoch, FR.ACK_STORED);
        assertEq(pokes + skips, 0, "its ack does not poke");
    }

    /* ----------------------------- (c) a material publish requeued after the gate closed -------------------------- */

    /// A material publish goes out while CALIBRATED and is never acked; the next tick is a lost tick: its scoring closes
    /// the gate, then the publish times out (74 blocks > 20) and is requeued and resent at once under a new epoch, with
    /// its delta and the windDown. The resend is decided at the tier of the resend: not material. Its ack does not poke.
    function test_closedGate_materialTimedOut_resentAfterClose_notMaterial_neverPokes() public {
        _model(type(int64).max, type(int64).max);
        _openTo(FR.TIER_CALIBRATED);
        uint64 e = _materialInFlight();
        _rrSettle();

        ++nextTick;
        (Req[] memory rs, Vm.Log[] memory logs) = _tickRequests();
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertEq(_countOf(logs, address(fr), I.PublishTimedOut.selector), 1, "the material publish timed out");
        assertEq(rs.length, 1, "and was resent at once");
        assertEq(rs[0].epoch, e + 1, "under a new epoch");
        assertEq(rs[0].trigger & (FR.P_RESEND | FR.P_DELTA), FR.P_RESEND | FR.P_DELTA, "a requeued material publish");
        assertEq(rs[0].flags & T.FLAG_GATE_OPEN, 0, "gate closed");
        assertEq(_pub().pending & FR.P_MATERIAL, 0, "resent with the gate closed: not material");

        _assertRrWouldAcceptAPoke();
        (uint256 pokes, uint256 skips) = _ackCounting(e + 1, FR.ACK_STORED);
        assertEq(pokes, 0, "no RRPoked");
        assertEq(skips, 0, "no RRPokeSkipped");
    }

    /// The same through `resetPublish`: the material publish is still in flight when the gate closes (a 200-block
    /// timeout); the owner gives it up; the next tick resends it (P_RESEND | P_DELTA) with the gate closed: not
    /// material, and its Clamped ack does not poke.
    function test_closedGate_materialReset_resentAfterClose_notMaterial_neverPokes() public {
        _model(type(int64).max, type(int64).max);
        fr.setStore(BASE_SEPOLIA, store, 600_000, 200, 900);
        _openTo(FR.TIER_CALIBRATED);
        uint64 e = _materialInFlight();
        _rrSettle();

        ++nextTick;
        (Req[] memory rs,) = _tickRequests();
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertEq(rs.length, 0);
        assertEq(_pub().inFlight, e);
        fr.resetPublish();

        (rs,) = _tickRequests();
        assertEq(rs.length, 1, "resent at the next tick");
        assertEq(rs[0].epoch, e + 1);
        assertEq(rs[0].trigger & (FR.P_RESEND | FR.P_DELTA), FR.P_RESEND | FR.P_DELTA);
        assertEq(rs[0].flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN, "with the pending windDown");
        assertEq(_pub().pending & FR.P_MATERIAL, 0, "not material");

        _assertRrWouldAcceptAPoke();
        (uint256 pokes, uint256 skips) = _ackCounting(e + 1, FR.ACK_CLAMPED);
        assertEq(pokes + skips, 0, "its ack does not poke");
    }

    /* ----------------------------------- (d) EARNED -> CALIBRATED: still pokes ------------------------------------ */

    /// The gate opens straight to EARNED (test-only: eOpen = eClose = int64.min); its evidence is then lost (eOpen =
    /// eClose = int64.max): EARNED -> CALIBRATED at the next scored tick publishes windDown with the gate open (no
    /// PREPOSITION), material as in v1.1, and its Stored ack pokes RR.
    function test_openGate_earnedToCalibrated_windDown_ackStored_stillPokes() public {
        _model(type(int64).min, type(int64).min);
        _openTo(FR.TIER_EARNED);
        fr.setTierParams(_tiers(type(int64).max, type(int64).max));

        (Req[] memory rs,) = _tickRequests();
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED);
        assertEq(fr.tier().reason, FR.R_EVIDENCE_LOST);
        assertEq(rs.length, 1, "the downgrade publishes at once");
        assertEq(rs[0].trigger & (FR.P_TIER | FR.P_WIND), FR.P_TIER | FR.P_WIND);
        assertEq(rs[0].flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN, "WIND_DOWN");
        assertEq(rs[0].flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN, "gate still open");
        assertEq(rs[0].flags & T.FLAG_PREPOSITION, 0, "TRIM only");
        assertEq(_pub().pending & FR.P_MATERIAL, FR.P_MATERIAL, "material, as before");

        _assertRrWouldAcceptAPoke();
        vm.expectEmit(true, false, false, false, address(fr));
        emit I.RRPoked(rs[0].epoch);
        _ack(rs[0].epoch, FR.ACK_STORED);
        assertGt(_rrState().inFlight, 0, "RR sent its rebalance callback, from its own state machine");
    }

    /* ---------------------------------------- (e) TRIGGER is unchanged -------------------------------------------- */

    /// FR-E (TRIGGER): no gate, the tier stays CLOSED, and a >= 2 pp delta is material whatever the tier: its Stored
    /// ack pokes.
    function test_trigger_materialAckWhileClosed_stillPokes() public {
        _deploy(FR.MODE_TRIGGER, H, false);
        _wireRR();
        _tick();
        _tick(); // the first forecast: material (the q90 moved from nothing)
        assertEq(fr.tier().tier, FR.TIER_CLOSED, "TRIGGER's tier is CLOSED");
        Pub memory p = _pub();
        assertEq(p.pending & FR.P_MATERIAL, FR.P_MATERIAL);
        _assertRrWouldAcceptAPoke();
        vm.expectEmit(true, false, false, false, address(fr));
        emit I.RRPoked(uint64(p.inFlight));
        _ack(uint64(p.inFlight), FR.ACK_STORED);
        assertGt(_rrState().inFlight, 0, "poked");
    }

    /// FR-E: a material publish that times out is resent at tier CLOSED and stays material; its Clamped ack pokes.
    function test_trigger_materialResentWhileClosed_staysMaterial_andPokes() public {
        _deploy(FR.MODE_TRIGGER, H, false);
        _wireRR();
        _tick();
        _tick();
        uint64 e = uint64(_pub().inFlight);
        assertEq(_pub().pending & FR.P_MATERIAL, FR.P_MATERIAL);

        (Req[] memory rs, Vm.Log[] memory logs) = _tickRequests(); // 74 blocks > 20: timeout, resend
        assertEq(_countOf(logs, address(fr), I.PublishTimedOut.selector), 1);
        assertEq(rs.length, 1);
        assertEq(rs[0].epoch, e + 1);
        assertEq(rs[0].trigger & (FR.P_RESEND | FR.P_DELTA), FR.P_RESEND | FR.P_DELTA);
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertEq(_pub().pending & FR.P_MATERIAL, FR.P_MATERIAL, "TRIGGER: the resend stays material while CLOSED");

        _assertRrWouldAcceptAPoke();
        vm.expectEmit(true, false, false, false, address(fr));
        emit I.RRPoked(e + 1);
        _ack(e + 1, FR.ACK_CLAMPED);
    }

    /* ------------------------ (f) the keeper fallback: FLAG_KEEPER only on a material publish --------------------- */

    /// @dev Like `_materialInFlight`, from an acked state: moves a market per tick until a material publish goes out;
    /// returns its request and gas limit. Every non-material publish on the way (gate-open heartbeats) carries no
    /// FLAG_KEEPER.
    function _materialSend() internal returns (Req memory, uint64) {
        for (uint256 i; i < 40; ++i) {
            _ackAndSettle();
            uint256 m = i % 3;
            uint256 a = (tsa[m] - tba[m]) / 4;
            if (i % 2 == 0) _borrow(m, a);
            else _repay(m, a);
            (Req[] memory rs, Vm.Log[] memory logs) = _tickRequests();
            if (rs.length == 0) continue;
            uint64[] memory gs = _gasLimits(logs);
            if (_pub().pending & FR.P_MATERIAL != 0) return (rs[0], gs[0]);
            _assertKeeper(rs[0], gs[0], false, "a non-material publish on the way");
        }
        revert("no material publish");
    }

    /// F_KEEPER on, gate CLOSED (MODEL and BASELINE): the status carries no FLAG_KEEPER and goes out at the normal gas
    /// limit, so the store, which pokes the allocator on FLAG_KEEPER, does not poke. Before phase F every publish of a
    /// keeper instance carried FLAG_KEEPER.
    function test_keeper_closedStatus_noKeeperFlag() public {
        uint8[2] memory modes = [FR.MODE_MODEL, FR.MODE_BASELINE];
        for (uint256 i; i < modes.length; ++i) {
            _instance(modes[i], type(int64).max, type(int64).max);
            fr.setFlags(FR.F_KEEPER);
            (Req memory r, uint64 g) = _tickOneSend();
            assertEq(fr.tier().tier, FR.TIER_CLOSED);
            assertEq(r.trigger, FR.P_STATUS, "the first status");
            assertEq(r.flags & T.FLAG_GATE_OPEN, 0, "gate closed");
            _assertKeeper(r, g, false, "a CLOSED status");
        }
    }

    /// F_KEEPER on (MODEL and BASELINE): CALIBRATED, then a lost tick downgrades to CLOSED, and the windDown goes out
    /// without FLAG_KEEPER at the normal gas limit: the store does not poke the allocator with the gate closed.
    function test_keeper_downgradeWindDown_noKeeperFlag() public {
        uint8[2] memory modes = [FR.MODE_MODEL, FR.MODE_BASELINE];
        for (uint256 i; i < modes.length; ++i) {
            _instance(modes[i], type(int64).max, type(int64).max);
            fr.setFlags(FR.F_KEEPER);
            _openTo(FR.TIER_CALIBRATED);

            ++nextTick; // a lost tick: strike, CLOSED in this tick's scoring
            (Req memory r, uint64 g) = _tickOneSend();
            assertEq(fr.tier().tier, FR.TIER_CLOSED);
            assertEq(fr.tier().reason, FR.R_INTEGRITY);
            assertEq(r.trigger & (FR.P_TIER | FR.P_WIND), FR.P_TIER | FR.P_WIND, "a tier change with windDown");
            assertEq(r.flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN, "WIND_DOWN");
            assertEq(r.flags & T.FLAG_GATE_OPEN, 0, "gate closed");
            _assertKeeper(r, g, false, "the windDown of a downgrade to CLOSED");
        }
    }

    function test_keeper_materialResentAfterClose_noKeeperFlag() public {
        _keeperMaterialResentAfterClose(FR.MODE_MODEL);
    }

    function test_keeper_baseline_materialResentAfterClose_noKeeperFlag() public {
        _keeperMaterialResentAfterClose(FR.MODE_BASELINE);
    }

    /// F_KEEPER on: a material publish sent while CALIBRATED (FLAG_KEEPER, keeper gas) that times out across a lost
    /// tick is resent with the gate closed: not material, so without FLAG_KEEPER and at the normal gas limit. The
    /// given-up send keeps its FLAG_KEEPER: if its callback still executes on Base before the resend's, the store pokes
    /// once (judged at the send).
    function _keeperMaterialResentAfterClose(uint8 mode) internal {
        _instance(mode, type(int64).max, type(int64).max);
        fr.setFlags(FR.F_KEEPER);
        _openTo(FR.TIER_CALIBRATED);
        (Req memory r, uint64 g) = _materialSend();
        assertEq(r.flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN, "sent with the gate open");
        _assertKeeper(r, g, true, "the material publish while CALIBRATED");
        uint64 e = r.epoch;
        _rrSettle();

        ++nextTick; // a lost tick: CLOSED, then the publish times out (74 blocks > 20) and is resent at once
        (r, g) = _tickOneSend();
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertEq(r.epoch, e + 1, "under a new epoch");
        assertEq(r.trigger & (FR.P_RESEND | FR.P_DELTA), FR.P_RESEND | FR.P_DELTA, "a requeued material publish");
        assertEq(r.flags & T.FLAG_GATE_OPEN, 0, "gate closed");
        _assertKeeper(r, g, false, "the material publish resent after the gate closed");
    }

    /// F_KEEPER on, gate open (MODEL, CALIBRATED): a material publish that times out while the gate stays open is
    /// resent at once, material again, with FLAG_KEEPER at the keeper gas limit.
    function test_keeper_materialResentWhileOpen_keepsKeeperFlag() public {
        _model(type(int64).max, type(int64).max);
        fr.setFlags(FR.F_KEEPER);
        _openTo(FR.TIER_CALIBRATED);
        (Req memory r, uint64 g) = _materialSend();
        _assertKeeper(r, g, true, "the material publish while CALIBRATED");
        uint64 e = r.epoch;
        _rrSettle();

        (Req[] memory rs, Vm.Log[] memory logs) = _tickRequests(); // 74 blocks > 20: timeout, resend
        assertEq(_countOf(logs, address(fr), I.PublishTimedOut.selector), 1, "the material publish timed out");
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "the gate stayed open");
        assertEq(rs.length, 1, "and was resent at once");
        uint64[] memory gs = _gasLimits(logs);
        assertEq(gs.length, 1, "one callback request");
        assertEq(rs[0].epoch, e + 1, "under a new epoch");
        assertEq(rs[0].trigger & (FR.P_RESEND | FR.P_DELTA), FR.P_RESEND | FR.P_DELTA, "a requeued material publish");
        assertEq(rs[0].flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN, "gate open");
        _assertKeeper(rs[0], gs[0], true, "the material publish resent with the gate open");
    }

    /// F_KEEPER on, gate open (MODEL, CALIBRATED): the opening tier change and a >= 2 pp delta are material and carry
    /// FLAG_KEEPER at the keeper gas limit (the store pokes on the flag, set with the gate open at the send); a
    /// heartbeat alone is not material and carries neither, as its ack does not poke RR.
    function test_keeper_gateOpenMaterial_flagAndKeeperGas_heartbeatWithout() public {
        _model(type(int64).max, type(int64).max);
        fr.setFlags(FR.F_KEEPER);
        Req memory r;
        uint64 g;
        uint256 guard;
        while (fr.tier().tier == FR.TIER_CLOSED && guard++ < 300) {
            _randomFlows(guard, 2);
            _ackAndSettle();
            (Req[] memory rs, Vm.Log[] memory logs) = _tickRequests();
            if (rs.length == 0) continue;
            (r, g) = (rs[0], _gasLimits(logs)[0]);
            if (fr.tier().tier == FR.TIER_CLOSED) _assertKeeper(r, g, false, "a CLOSED status on the way");
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "the window filled and the gate opened");
        assertEq(r.trigger & FR.P_TIER, FR.P_TIER, "the tier change published at once");
        assertEq(r.flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN);
        _assertKeeper(r, g, true, "the opening tier change");

        (r, g) = _materialSend();
        assertEq(r.trigger & FR.P_DELTA, FR.P_DELTA, "a delta");
        assertEq(r.flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN);
        _assertKeeper(r, g, true, "a gate-open delta");

        bool hb;
        for (uint256 i; i < 12 && !hb; ++i) {
            _ackAndSettle();
            (Req[] memory rs, Vm.Log[] memory logs) = _tickRequests();
            if (rs.length == 0) continue;
            assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "the gate stays open");
            bool material = rs[0].trigger & (FR.P_DELTA | FR.P_TIER | FR.P_WIND) != 0;
            _assertKeeper(rs[0], _gasLimits(logs)[0], material, "a gate-open publish");
            if (!material && rs[0].trigger & FR.P_HEARTBEAT != 0) hb = true;
        }
        assertTrue(hb, "a heartbeat alone went out with the gate open");
    }

    /// F_KEEPER on: EARNED -> CALIBRATED publishes windDown with the gate open, material as before: FLAG_KEEPER.
    function test_keeper_earnedToCalibrated_windDown_keepsKeeperFlag() public {
        _model(type(int64).min, type(int64).min);
        fr.setFlags(FR.F_KEEPER);
        _openTo(FR.TIER_EARNED);
        fr.setTierParams(_tiers(type(int64).max, type(int64).max));

        (Req memory r, uint64 g) = _tickOneSend();
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED);
        assertEq(r.trigger & (FR.P_TIER | FR.P_WIND), FR.P_TIER | FR.P_WIND);
        assertEq(r.flags & T.FLAG_WIND_DOWN, T.FLAG_WIND_DOWN, "WIND_DOWN");
        assertEq(r.flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN, "gate still open");
        _assertKeeper(r, g, true, "EARNED -> CALIBRATED windDown");
    }

    /// F_KEEPER on, FR-E (TRIGGER: no gate, tier CLOSED, gateOpen = 0): a material publish carries FLAG_KEEPER at the
    /// keeper gas limit, and so does its resend after a timeout.
    function test_keeper_trigger_materialWhileClosed_keepsKeeperFlag() public {
        _deploy(FR.MODE_TRIGGER, H, false);
        _wireRR();
        fr.setFlags(FR.F_KEEPER);
        _tick();
        (Req memory r, uint64 g) = _tickOneSend(); // the first forecast: material (the q90 moved from nothing)
        assertEq(fr.tier().tier, FR.TIER_CLOSED, "TRIGGER's tier is CLOSED");
        assertEq(r.flags & T.FLAG_GATE_OPEN, 0, "gateOpen = 0");
        _assertKeeper(r, g, true, "TRIGGER's material publish");

        uint64 e = r.epoch;
        (r, g) = _tickOneSend(); // 74 blocks > 20: timeout, resend
        assertEq(r.epoch, e + 1);
        assertEq(r.trigger & (FR.P_RESEND | FR.P_DELTA), FR.P_RESEND | FR.P_DELTA);
        _assertKeeper(r, g, true, "TRIGGER's resend at tier CLOSED");
    }
}
