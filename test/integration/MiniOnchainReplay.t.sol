// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { console2 } from "forge-std/console2.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";
import { SystemContract } from "@system/omni/SystemContract.sol";
import { CallbackProxy } from "@system/omni/CallbackProxy.sol";
import { AbstractProxiedPayableBridge } from "@system/omni/base/AbstractProxiedPayableBridge.sol";
import { OmniConstants } from "reactive-test-lib/OmniConstants.sol";
import { SubscriptionIndex } from "reactive-test-lib/SubscriptionIndex.sol";
import { SubscriptionStore, PendingCallback, DeferredSub } from "reactive-test-lib/ReactiveTypes.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";

import { FR, FRStorage } from "../../src/reactive/lib/FRStorage.sol";
import { Frame, Tick, OpenParams, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { MiniWindow } from "./MiniRehearsal.t.sol";

/// @notice The Mini's on-chain run (O4, 2026-12-03; DEMO, no claims; REPLAY of Ethereum mainnet KelpDAO ticks 250-370,
/// not live) replayed in Foundry on the chain's own clock: `make mini-replay` (phase J, P4). Env-gated
/// (MINI_ONCHAIN=1, with MINI_TAPE and MINI_STATE as `make mini`), so the default `forge test` skips it.
///
/// Input: reports/mini-replay/clock.hex (script/reproduce/mini_onchain_clock.ts, read-only from Lasna and Base Sepolia):
/// every reaction of FR-LAB, RR-A and RR-B after FR-LAB's lockConfig (Lasna block 9,870,744) in Lasna order, each with
/// the Lasna block and timestamp it ran at and the LogRecord it was delivered (the system contract's `trigger` input),
/// the RRs' state at the lock, and FR-LAB's on-chain trace as per-event leaves keccak256(abi.encode(topics, data'))
/// (data' = data, AckReceived's status only: MiniRehearsal.t.sol:983-989's rule).
///
/// Every replay starts from the Mini harness (`MiniWindow`, miniArms; the committed reports/mini-state/initstate.json
/// under kind DEMO, setKind(2, true) -> initState -> lockConfig), with RR-A and RR-B set to their on-chain state at the
/// lock (lastRequestId, which is the deploy block << 24, sentAt, lastHeartbeat; nothing in flight), and records
/// FR-LAB's trace the way `make mini` does (MiniWindow._onLabLog). Four replays, each compared event by event with the
/// chain, in full and on the model path alone (Committed, EnsembleStep, Scored, TierChanged, TrainStep, TickContinue,
/// LabelDropped, IntegrityStrike, MirrorDrift, ReorgSuspected, LearnLost); the last three each give Foundry one more
/// on-chain input:
/// - `inputs`: no tape in Foundry. Each on-chain reaction of FR-LAB, RR-A and RR-B is delivered as it was on chain (its
///   LogRecord, with the chain's addresses mapped to the Foundry stack's) at the Lasna block and timestamp it ran at;
///   FR-LAB runs the Mini's flags (F_SPLIT only; the records carry real block hashes, tx hashes and log indices). The
///   chain's own Base side (store acks, allocator runs, vault flows) comes in as records, so no callback is executed.
/// - `clock`: `make mini`'s tape playback (the Foundry Base side: driver, store, allocators, vaults at tape time) with a
///   copy of reactive-test-lib's delivery loop in which every reaction of FR-LAB, RR-A and RR-B runs at the Lasna block
///   and timestamp of the on-chain reaction it matches (driver logs in order, hops by tick and hop, acks by epoch, runs
///   by request id, vault flows in order), the Base clock restored after it; Cron1000 fires at the chain's blocks
///   (Foundry's synthetic cron is off). The records keep the library's metadata (tx hash, block hash, log index 0).
/// - `clock-origin`: `clock`, and every matched Base-origin record also carries the chain's origin block number, block
///   hash, tx hash and log index (FR-LAB's `cross` bit and dedup cursor, ForesightReactive._admit).
/// - `clock-origin-order`: `clock-origin`, and FR-LAB's deliveries in the chain's order: a matched delivery waits until
///   every earlier on-chain FR-LAB delivery has been made (Foundry executes a callback in the same instant; on chain it
///   lands seconds later, after the next tape item at times).
/// `inputs` asserts the whole trace, the model path and the final weightsHash equal to the chain's; `clock-origin-order`
/// asserts the model path and the final weightsHash; `clock` and `clock-origin` only record where they differ.
/// Writes MINI_REPLAY_OUT (default reports/mini-replay/)<replay>/{fr-lab-trace.jsonl, replay.json}.
/// DEMO makes no claims (spec-v1.2 5.5, 11): this is a reproduction of a recorded run, nothing about skill.
contract MiniOnchainReplayTest is MiniWindow {
    using SubscriptionIndex for SubscriptionStore;

    /// @dev One on-chain reaction (script/reproduce/mini_onchain_clock.ts encodeForFoundry).
    struct D {
        uint8 target; // 0 FR-LAB, 1 RR-A, 2 RR-B
        uint8 role; // origin emitter: R_*
        uint64 lasnaBlock;
        uint64 lasnaTs;
        uint64 txIndex;
        uint256 chainId;
        address contractAddress;
        uint256[4] topics;
        bytes data;
        uint256 blockNumber;
        uint256 opCode;
        uint256 blockHash;
        uint256 txHash;
        uint256 logIndex;
    }

    uint8 internal constant MODE_INPUTS = 0;
    uint8 internal constant MODE_CLOCK = 1;
    uint8 internal constant MODE_CLOCK_ORIGIN = 2;
    uint8 internal constant MODE_ORDER = 3;

    uint8 internal constant R_DRIVER = 0;
    uint8 internal constant R_STORE = 1;
    uint8 internal constant R_ALLOC_AC = 2;
    uint8 internal constant R_ALLOC_B = 3;
    uint8 internal constant R_VAULT_A = 4;
    uint8 internal constant R_VAULT_B = 5;
    uint8 internal constant R_FR_LAB = 6;
    uint8 internal constant R_OTHER = 7;

    uint8 internal constant T_LAB = 0;
    uint8 internal constant T_RR_A = 1;
    uint8 internal constant T_RR_B = 2;
    uint8 internal constant T_NONE = 255;

    /// @dev ReallocationReactive storage (no storage in its bases): lastRequestId at slot 5, `_vaults` at slot 8; a
    /// Vault's VaultState at +6 (active, chainId, vault, VaultParams over three slots before it). Checked against the
    /// views before any write.
    uint256 internal constant RR_SLOT_LAST_REQUEST = 5;
    uint256 internal constant RR_SLOT_VAULTS = 8;
    uint256 internal constant RR_VAULT_STATE = 6;
    /// @dev FR's Core word: FRStorage.SLOT + 2 (owner, pendingOwner, core); flags in bits 24..31 (Pack.loadCore).
    uint256 internal constant FR_CORE_SLOT = uint256(FRStorage.SLOT) + 2;

    bool internal on;
    string internal replayOut;
    string internal modeName;
    uint8 internal mode;

    /* ---- the chain (clock.hex) ---- */
    address[9] internal chainAddr; // driver, store, allocAC, allocB, vault A, vault B, FR-LAB, RR-A, RR-B
    bytes32[6] internal want; // traceHash, modelTraceHash, weightsHash, tierParamsHash, modelParamsHash, stateHash
    uint64[6] internal rrLock; // RR-A lastRequestId, lastHeartbeat, sentAt; RR-B the same
    D[] internal ds;
    bytes32[] internal leaves;
    bytes32[] internal modelLeaves;

    /* ---- matching (clock, clock-origin, clock-origin-order) ---- */
    mapping(bytes32 => uint256) internal keyed; // key => index + 1
    uint256[] internal driverQ;
    uint256 internal driverK;
    uint256[][3] internal flowQ;
    uint256[3] internal flowK;
    uint256[] internal cronQ;
    uint256 internal cronK;
    uint64 internal lastBn;
    uint64 internal lastTs;
    uint256 internal matched;
    uint256 internal unmatched;
    uint256 internal cronsFired;
    uint256 internal orderMismatch;
    uint256 internal firstOrderMismatch = type(uint256).max;
    uint256 internal flowMismatch;
    uint256 internal flowAssetsMismatch;
    uint256 internal originRegress;
    uint256 internal lastOriginBn;
    uint256 internal lastOriginLi;
    uint256 internal lastOriginJ;
    string internal regressList;
    string internal unmatchedList;
    uint256 internal unmatchedListed;
    uint256 internal savedGasPrice;
    uint256 internal savedBaseFee;
    /* ---- clock-origin-order: FR-LAB's deliveries in the chain's order ---- */
    uint256[] internal labOrder; // on-chain indices of FR-LAB's reactions
    mapping(uint256 => uint256) internal labPos; // on-chain index => position in labOrder
    uint256 internal labNext;
    mapping(uint256 => IReactive.LogRecord) internal heldRec;
    mapping(uint256 => bool) internal isHeld;
    uint256 internal held;
    uint256 internal flushed;
    /* ---- the Base side right after the open ---- */
    uint256 internal openAssetsB;
    int256[3] internal openRateAtTarget;
    uint256[3] internal openSupply;
    uint256[3] internal openBorrow;

    /* ---- the comparison ---- */
    uint256 internal nLab;
    uint256 internal nModel;
    bytes32 internal modelHash;
    uint256 internal firstDiff = type(uint256).max;
    uint256 internal firstDiffTick;
    bytes32 internal firstDiffTopic;
    uint256 internal firstModelDiff = type(uint256).max;
    uint256 internal firstModelDiffTick;
    bytes32 internal firstModelDiffTopic;

    function setUp() public {
        on = vm.envOr("MINI_ONCHAIN", uint256(0)) == 1;
        if (!on) return;
        _setUpWindow(false);
        require(real, "MINI_ONCHAIN replays the KelpDAO window: set MINI_TAPE as make mini-replay does");
        replayOut = vm.envOr("MINI_REPLAY_OUT", string("reports/mini-replay/"));
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 THE REPLAYS                                                */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice FR-LAB, RR-A and RR-B fed the chain's own records at the chain's clock.
    function test_replay_inputs() public {
        vm.skip(!on, "MINI_ONCHAIN=1 unset: make mini-replay runs it");
        _begin(MODE_INPUTS, "inputs");
        _setMiniFlags();
        for (uint256 i; i < ds.length; ++i) {
            _deliverChain(i);
        }
        assertEq(frLab.core().lastTick, nTicks, "FR-LAB reached the last tick");
        assertEq(frLab.core().pendingB, 0, "no hop pending at the end");
        assertEq(labReactFailed, 0, "no FR-LAB handler failed");
        _finish();
        // Reproduced bit for bit: FR-LAB's whole on-chain trace, its model path and its final weights.
        assertEq(nLab, leaves.length, "as many FR-LAB events as on chain");
        assertEq(firstDiff, type(uint256).max, "every FR-LAB event equals the chain's");
        assertEq(traceHash, want[0], "trace hash = the chain's");
        assertEq(modelHash, want[1], "model-path trace hash = the chain's");
        assertEq(frLab.weightsHash(), want[2], "weightsHash = the chain's");
    }

    /// @notice `make mini`'s tape playback, every reaction at the chain's Lasna block and timestamp.
    function test_replay_clock() public {
        vm.skip(!on, "MINI_ONCHAIN=1 unset: make mini-replay runs it");
        _begin(MODE_CLOCK, "clock");
        _playReplay();
        _assertReplayed();
        _finish();
    }

    /// @notice `clock`, with the chain's origin metadata on every matched Base-origin record.
    function test_replay_clockOrigin() public {
        vm.skip(!on, "MINI_ONCHAIN=1 unset: make mini-replay runs it");
        _begin(MODE_CLOCK_ORIGIN, "clock-origin");
        _playReplay();
        _assertReplayed();
        _finish();
    }

    /// @notice `clock-origin`, with FR-LAB's deliveries in the chain's order.
    function test_replay_clockOriginOrder() public {
        vm.skip(!on, "MINI_ONCHAIN=1 unset: make mini-replay runs it");
        _begin(MODE_ORDER, "clock-origin-order");
        _playReplay();
        _assertReplayed();
        _finish();
        // Reproduced bit for bit from Foundry's own tape playback: the model path and the final weights. The full trace
        // is not (the vault-B runs' moved amounts are Base-side values: reports/mini-replay/summary.json).
        assertEq(nModel, modelLeaves.length, "as many model-path events as on chain");
        assertEq(firstModelDiff, type(uint256).max, "every model-path event equals the chain's");
        assertEq(modelHash, want[1], "model-path trace hash = the chain's");
        assertEq(frLab.weightsHash(), want[2], "weightsHash = the chain's");
        assertEq(originRegress, 0, "FR-LAB saw the chain's origin order");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                   SET UP                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _begin(uint8 m, string memory name) internal {
        mode = m;
        modeName = name;
        _load();
        _assertInstall();
        assertEq(labLock[0], want[3], "ConfigLocked.tierParamsHash = the chain's");
        assertEq(labLock[1], want[4], "ConfigLocked.modelParamsHash = the chain's");
        assertEq(labLock[2], want[5], "ConfigLocked.stateHash = the chain's");
        _setRRAtLock(rrAC, address(vaults[ARM_A]), rrLock[0], rrLock[1], rrLock[2]);
        _setRRAtLock(rrB, address(vaults[ARM_B]), rrLock[3], rrLock[4], rrLock[5]);
        string memory dir = string.concat(replayOut, name, "/");
        vm.createDir(dir, true);
        tracePath = string.concat(dir, "fr-lab-trace.jsonl");
        if (vm.exists(tracePath)) vm.removeFile(tracePath);
        writeTrace = true;
        lastBn = ds[0].lasnaBlock;
        lastTs = ds[0].lasnaTs;
    }

    function _load() internal {
        string memory path = string.concat(replayOut, "clock.hex");
        require(
            vm.exists(path), "reports/mini-replay/clock.hex absent: script/reproduce/mini_onchain_clock.ts writes it"
        );
        (
            address[9] memory ca,
            bytes32[6] memory hs,
            uint64[6] memory rr,
            D[] memory dl,
            bytes32[] memory lv,
            bool[] memory md
        ) = abi.decode(
            vm.parseBytes(vm.trim(vm.readFile(path))), (address[9], bytes32[6], uint64[6], D[], bytes32[], bool[])
        );
        chainAddr = ca;
        want = hs;
        rrLock = rr;
        for (uint256 i; i < dl.length; ++i) {
            ds.push(dl[i]);
            _index(i, dl[i]);
        }
        for (uint256 i; i < lv.length; ++i) {
            leaves.push(lv[i]);
            if (md[i]) modelLeaves.push(lv[i]);
        }
    }

    /// @dev The matching tables: FR-LAB's driver logs in order, its hops by (tick, hop), acks by epoch, runs by request
    /// id; each RR's vault flows in order and runs by request id; the crons in Lasna order.
    function _index(uint256 i, D memory d) internal {
        if (d.target == T_LAB) {
            labPos[i] = labOrder.length;
            labOrder.push(i);
            if (d.role == R_DRIVER) {
                driverQ.push(i);
            } else if (d.role == R_FR_LAB) {
                keyed[_key(T_LAB, R_FR_LAB, d.topics[1], d.topics[2])] = i + 1;
            } else if (d.role == R_STORE || d.role == R_ALLOC_B) {
                keyed[_key(T_LAB, d.role, d.topics[0], d.topics[2])] = i + 1;
            }
        } else {
            if (d.role == R_VAULT_A || d.role == R_VAULT_B) {
                flowQ[d.target].push(i);
            } else if (d.role == R_ALLOC_AC || d.role == R_ALLOC_B) {
                keyed[_key(d.target, d.role, d.topics[0], d.topics[2])] = i + 1;
            } else if (d.role == R_OTHER && bytes32(d.topics[0]) == OmniConstants.CRON_TOPIC_1000) {
                cronQ.push(i);
            }
        }
    }

    function _key(uint8 t, uint8 r, uint256 a, uint256 b) internal pure returns (bytes32) {
        return keccak256(abi.encode(t, r, a, b));
    }

    /// @dev An RR's on-chain state at FR-LAB's lock (both RRs were deployed and wired before it; nothing in flight):
    /// lastRequestId (deploy block << 24), sentAt and lastHeartbeat; dirty, attempts, failures, ranLate, inFlight and
    /// timedOut are 0 on chain (clock.json rrAtLock).
    function _setRRAtLock(ReallocationReactive rr, address vault, uint64 req, uint64 hb, uint64 sentAt) internal {
        bytes32 s5 = bytes32(RR_SLOT_LAST_REQUEST);
        assertEq(uint256(vm.load(address(rr), s5)), rr.lastRequestId(), "RR layout: lastRequestId");
        vm.store(address(rr), s5, bytes32(uint256(req)));
        assertEq(rr.lastRequestId(), req);
        bytes32 base = keccak256(abi.encode(rr.vaultKey(BASE_SEPOLIA, vault), RR_SLOT_VAULTS));
        bytes32 slot = bytes32(uint256(base) + RR_VAULT_STATE);
        (, ReallocationReactive.VaultState memory s,) = rr.vaultInfo(BASE_SEPOLIA, vault);
        uint256 w = uint256(vm.load(address(rr), slot));
        assertEq(uint64(w >> 160), s.lastHeartbeat, "RR layout: VaultState.lastHeartbeat");
        assertEq(uint64(w >> 96), s.sentAt, "RR layout: VaultState.sentAt");
        assertEq(uint64(w >> 32), s.inFlight, "RR layout: VaultState.inFlight");
        vm.store(address(rr), slot, bytes32((uint256(hb) << 160) | (uint256(sentAt) << 96)));
        vm.store(address(rr), bytes32(uint256(slot) + 1), bytes32(0)); // timedOut
        (, s,) = rr.vaultInfo(BASE_SEPOLIA, vault);
        assertEq(s.lastHeartbeat, hb);
        assertEq(s.sentAt, sentAt);
        assertEq(s.inFlight, 0);
        assertFalse(s.dirty);
        assertEq(s.attempts + s.failures, 0);
    }

    /// @dev The Mini's FR-LAB flags (Lasna FlagsSet(1): F_SPLIT, then F_FREEZE_BIAS from the installed state). The
    /// harness adds F_SYNTH_INDEX because the test library delivers zero block hashes, tx hashes and log indices; the
    /// chain's records carry real ones, so it is cleared here and nothing else changes.
    function _setMiniFlags() internal {
        bytes32 slot = bytes32(FR_CORE_SLOT);
        uint256 w = uint256(vm.load(address(frLab), slot));
        uint8 f = frLab.core().flags;
        assertEq(uint8(w >> 24), f, "FR layout: Core.flags");
        assertEq(uint8(w >> 8), frLab.core().kind, "FR layout: Core.kind");
        assertEq(
            f & (FR.F_SPLIT | FR.F_SYNTH_INDEX | FR.F_KEEPER), FR.F_SPLIT | FR.F_SYNTH_INDEX, "the harness's flags"
        );
        w &= ~(uint256(FR.F_SYNTH_INDEX) << 24);
        vm.store(address(frLab), slot, bytes32(w));
        assertEq(frLab.core().flags, f & ~FR.F_SYNTH_INDEX, "the Mini's flags");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                        INPUTS: THE CHAIN'S OWN RECORDS                                     */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _deliverChain(uint256 i) internal {
        D storage d = ds[i];
        IReactive.LogRecord memory r = _chainRecord(d);
        vm.roll(d.lasnaBlock);
        vm.warp(d.lasnaTs);
        delete _env.capturedLogs;
        vm.getRecordedLogs();
        vm.chainId(LASNA);
        vm.txGasPrice(0);
        vm.fee(0);
        vm.prank(OmniConstants.INJ_ADDR);
        SystemContract(payable(OmniConstants.SYSTEM_ADDR)).trigger(IReactive(payable(_targetAddr(d.target))), r);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        for (uint256 j; j < logs.length; ++j) {
            _env.capturedLogs.push(logs[j]);
        }
        _tally("");
        _compareCycle();
    }

    /// @dev The chain's record with the chain's addresses mapped to the Foundry stack's: the emitter, the store ack's
    /// rc (topic1) and the run's vault (topic1); everything else as delivered.
    function _chainRecord(D storage d) internal view returns (IReactive.LogRecord memory r) {
        r.chainId = d.chainId;
        r.contractAddress = _mapRole(d.role, d.contractAddress);
        r.topic0 = d.topics[0];
        r.topic1 = d.topics[1];
        r.topic2 = d.topics[2];
        r.topic3 = d.topics[3];
        if (d.role == R_STORE && bytes32(d.topics[0]) == TOPIC_FORECAST_ACK) {
            require(address(uint160(d.topics[1])) == chainAddr[6], "an ack for FR-LAB");
            r.topic1 = uint256(uint160(address(frLab)));
        } else if ((d.role == R_ALLOC_AC || d.role == R_ALLOC_B) && bytes32(d.topics[0]) == TOPIC_REBALANCE_PROCESSED) {
            address v = address(uint160(d.topics[1]));
            r.topic1 = uint256(
                uint160(v == chainAddr[4] ? address(vaults[ARM_A]) : v == chainAddr[5] ? address(vaults[ARM_B]) : v)
            );
        }
        r.data = d.data;
        r.blockNumber = d.blockNumber;
        r.opCode = d.opCode;
        r.blockHash = d.blockHash;
        r.txHash = d.txHash;
        r.logIndex = d.logIndex;
    }

    function _mapRole(uint8 role, address a) internal view returns (address) {
        if (role == R_DRIVER) return address(driver);
        if (role == R_STORE) return address(store);
        if (role == R_ALLOC_AC) return address(allocAC);
        if (role == R_ALLOC_B) return address(allocB);
        if (role == R_VAULT_A) return address(vaults[ARM_A]);
        if (role == R_VAULT_B) return address(vaults[ARM_B]);
        if (role == R_FR_LAB) return address(frLab);
        return a;
    }

    function _targetAddr(uint8 t) internal view returns (address) {
        return t == T_LAB ? address(frLab) : t == T_RR_A ? address(rrAC) : address(rrB);
    }

    function _targetOf(address a) internal view returns (uint8) {
        return a == address(frLab) ? T_LAB : a == address(rrAC) ? T_RR_A : a == address(rrB) ? T_RR_B : T_NONE;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                      CLOCK, CLOCK-ORIGIN, CLOCK-ORIGIN-ORDER: THE TAPE ON THE CHAIN'S CLOCK                */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev MiniTape._play with this file's delivery loop (`_quiesce`) and Base clock (`_baseNow`, no synthetic cron);
    /// the crons the chain fired after the last matched reaction fire at the end.
    function _playReplay() internal {
        (uint64[] memory times, uint128[] memory assets) = _schedule();
        vm.startPrank(operator);
        probe.schedule(times, assets);
        probe.seal();
        vm.stopPrank();
        _baseNow(open_.fromTime);
        OpenParams memory op = open_;
        op.flags = F.FLAGS_DEFAULT;
        vm.prank(operator);
        driver.openTape(op);
        _quiesce(true);
        _tally("");
        _compareCycle();
        _readBaseAtOpen();
        uint256 n = vm.parseJsonUint(vm.readFile(string.concat(tapeDir, "/chunks/index.json")), ".chunks");
        for (uint256 i; i < n; ++i) {
            this.playChunkReplay(i);
        }
        vm.prank(operator);
        driver.closeTape();
        _quiesce(true);
        _tally("");
        _compareCycle();
        // The chain's remaining crons, each at its own block (a send's callback and its cascade run in the same pass).
        delete _env.capturedLogs;
        while (cronK < cronQ.length) {
            _fireChain(cronQ[cronK++]);
        }
        _flushHeld();
        _deliverCallbacks();
        _applyDeferred();
        _quiesce(false);
        _tally("");
        _compareCycle();
    }

    function playChunkReplay(uint256 i) external {
        require(msg.sender == address(this));
        Tape memory t;
        string memory path = string.concat(tapeDir, "/chunks/", _pad4(i), ".hex");
        (t.frames, t.ticks) = abi.decode(vm.parseBytes(vm.trim(vm.readFile(path))), (Frame[], Tick[]));
        Cursor memory c = Cursor(0, 0);
        while (c.i < t.frames.length || c.k < t.ticks.length) {
            uint256 time = _nextTime(t, c);
            (Frame[] memory fs, Tick[] memory ts) = _group(t, c, time);
            this.stepGroupReplay(fs, ts, time);
        }
    }

    /// @dev MiniTape.stepGroup with `_baseNow` and `_quiesce`.
    function stepGroupReplay(Frame[] calldata fs, Tick[] calldata ts, uint256 time) external {
        require(msg.sender == address(this));
        _beforeStep(ts.length != 0);
        _baseNow(time);
        vm.prank(operator);
        driver.advance(fs, ts);
        bytes memory ctx = _afterAdvance(fs);
        _quiesce(true);
        _tally(ctx);
        _compareCycle();
        items += fs.length + ts.length;
        ++steps;
        if (ts.length != 0) {
            ticksPlayed += ts.length;
            _afterTicks(ts);
        }
    }

    /// @dev Vault B and its three clone markets right after the open (the Base side's starting point; compared with the
    /// chain's in summary.json): vault B's totalAssets, each clone's supply and borrow assets, and the IRM's rateAtTarget.
    function _readBaseAtOpen() internal {
        bytes32[] memory ids = _cloneIds(ARM_B);
        openAssetsB = vaults[ARM_B].totalAssets();
        for (uint256 r; r < 3; ++r) {
            (bool ok, bytes memory ret) = irm.staticcall(abi.encodeWithSignature("rateAtTarget(bytes32)", ids[r]));
            openRateAtTarget[r] = ok && ret.length >= 32 ? abi.decode(ret, (int256)) : int256(0);
            (ok, ret) = address(morpho).staticcall(abi.encodeWithSignature("market(bytes32)", ids[r]));
            if (ok && ret.length >= 192) {
                (uint128 sa,, uint128 ba) = abi.decode(ret, (uint128, uint128, uint128));
                openSupply[r] = sa;
                openBorrow[r] = ba;
            }
        }
    }

    function _baseAtOpenJson() internal view returns (string memory) {
        if (mode == MODE_INPUTS) return "null";
        string memory a = string.concat('{"vaultBTotalAssets":"', vm.toString(openAssetsB), '","markets":[');
        for (uint256 r; r < 3; ++r) {
            a = string.concat(
                a,
                r == 0 ? "" : ",",
                '{"role":"',
                _roleName(r),
                '","totalSupplyAssets":"',
                vm.toString(openSupply[r]),
                '","totalBorrowAssets":"',
                vm.toString(openBorrow[r]),
                '","rateAtTarget":"',
                vm.toString(openRateAtTarget[r]),
                '"}'
            );
        }
        return string.concat(a, "]}");
    }

    /// @dev The Base side's clock: tape time, and LabStack's block number for it (1.083 s per block), never backwards.
    /// No cron: the chain's crons fire at the chain's blocks (`_cronsBefore`).
    function _baseNow(uint256 t) internal {
        if (t > vm.getBlockTimestamp()) vm.warp(t);
        uint256 bn = LASNA_B0 + (t > t0 ? (t - t0) * 1000 / LASNA_BLOCK_MS : 0);
        if (bn > vm.getBlockNumber()) vm.roll(bn);
    }

    /* ---- reactive-test-lib's ReactEngine.run, with a clock hook around every trigger ---- */

    /// @dev ReactiveTest._reactUntilQuiescent (16 rounds); `fresh` resets the captured logs as it does.
    function _quiesce(bool fresh) internal {
        if (fresh) delete _env.capturedLogs;
        for (uint256 round; round < 16; ++round) {
            _round();
            if (_env.pendingLogs.length == 0) break;
        }
    }

    function _round() internal {
        uint256 entryChain = _env.activeChainId;
        savedGasPrice = tx.gasprice;
        savedBaseFee = block.basefee;
        Vm.Log[] memory fresh = vm.getRecordedLogs();
        uint256 np = _env.pendingLogs.length;
        Vm.Log[] memory logs = new Vm.Log[](np + fresh.length);
        for (uint256 i; i < np; ++i) {
            logs[i] = _env.pendingLogs[i];
        }
        for (uint256 j; j < fresh.length; ++j) {
            logs[np + j] = fresh[j];
            if (!_isFakeCron(fresh[j])) _env.capturedLogs.push(fresh[j]);
        }
        delete _env.pendingLogs;
        vm.chainId(_env.reactiveChainId);
        for (uint256 i; i < logs.length; ++i) {
            _process(logs[i]);
        }
        _deliverCallbacks();
        _applyDeferred();
        vm.chainId(entryChain);
        _env.activeChainId = entryChain;
        vm.txGasPrice(savedGasPrice);
        vm.fee(savedBaseFee);
    }

    function _process(Vm.Log memory log) internal {
        if (_isFakeCron(log)) return; // never emitted here (`_baseNow` has no cron); ignored as the library expands it
        if (log.emitter == OmniConstants.SYSTEM_ADDR) {
            _systemLog(log, false);
            return;
        }
        if (!_env.contractRegistered[log.emitter]) return;
        uint256 origin = _env.chainOfContract[log.emitter];
        uint256 n = log.topics.length;
        uint256[4] memory t;
        for (uint256 i; i < n && i < 4; ++i) {
            t[i] = uint256(log.topics[i]);
        }
        address[] memory subs = _env.subscriptions.findSubscribers(origin, log.emitter, t, n);
        for (uint256 i; i < subs.length; ++i) {
            IReactive.LogRecord memory rec = IReactive.LogRecord({
                chainId: origin,
                contractAddress: log.emitter,
                topic0: t[0],
                topic1: t[1],
                topic2: t[2],
                topic3: t[3],
                data: log.data,
                blockNumber: vm.getBlockNumber(),
                opCode: n,
                blockHash: 0,
                txHash: 0,
                logIndex: 0
            });
            _trigger(subs[i], rec);
        }
    }

    /// @dev The hook: the reaction runs at the Lasna block and timestamp of the on-chain reaction it matches (an
    /// unmatched one at the last matched clock), after the chain's crons that preceded that reaction; from clock-origin
    /// on, a matched Base-origin record also carries the chain's origin metadata; in clock-origin-order a matched FR-LAB
    /// delivery waits until every earlier on-chain FR-LAB delivery has been made. The Base clock is restored after it.
    function _trigger(address sub, IReactive.LogRecord memory rec) internal {
        (bool ok, uint256 j) = _match(sub, rec);
        if (!ok) {
            if (_targetOf(sub) != T_NONE) _noteUnmatched(sub, rec);
            _fireAt(sub, rec, lastBn, lastTs);
            return;
        }
        ++matched;
        _cronsBefore(j);
        if (mode >= MODE_CLOCK_ORIGIN && rec.chainId == BASE_SEPOLIA) {
            D storage d = ds[j];
            rec.blockNumber = d.blockNumber;
            rec.blockHash = d.blockHash;
            rec.txHash = d.txHash;
            rec.logIndex = d.logIndex;
        }
        if (mode != MODE_ORDER || sub != address(frLab)) {
            _deliverMatched(sub, rec, j);
            return;
        }
        uint256 pos = labPos[j];
        if (pos > labNext) {
            heldRec[j] = rec;
            isHeld[j] = true;
            ++held;
            return;
        }
        _deliverMatched(sub, rec, j);
        if (pos == labNext) {
            ++labNext;
            _releaseHeld();
        }
    }

    /// @dev The held FR-LAB deliveries that are now next in the chain's order.
    function _releaseHeld() internal {
        while (labNext < labOrder.length && isHeld[labOrder[labNext]]) {
            uint256 h = labOrder[labNext++];
            isHeld[h] = false;
            IReactive.LogRecord memory r = heldRec[h];
            _deliverMatched(address(frLab), r, h);
        }
    }

    /// @dev End of the run: anything still held goes out in the chain's order (`flushed` counts them).
    function _flushHeld() internal {
        for (uint256 p = labNext; p < labOrder.length; ++p) {
            uint256 h = labOrder[p];
            if (!isHeld[h]) continue;
            isHeld[h] = false;
            ++flushed;
            IReactive.LogRecord memory r = heldRec[h];
            _deliverMatched(address(frLab), r, h);
        }
        labNext = labOrder.length;
    }

    function _deliverMatched(address sub, IReactive.LogRecord memory rec, uint256 j) internal {
        D storage d = ds[j];
        lastBn = d.lasnaBlock;
        lastTs = d.lasnaTs;
        if (sub == address(frLab) && mode >= MODE_CLOCK_ORIGIN && rec.chainId == BASE_SEPOLIA) {
            if (d.blockNumber < lastOriginBn || (d.blockNumber == lastOriginBn && d.logIndex <= lastOriginLi)) {
                _noteRegress(j, d);
            }
            (lastOriginBn, lastOriginLi, lastOriginJ) = (d.blockNumber, d.logIndex, j);
        }
        _fireAt(sub, rec, d.lasnaBlock, d.lasnaTs);
    }

    function _fireAt(address sub, IReactive.LogRecord memory rec, uint64 b, uint64 t) internal {
        uint256 ts = vm.getBlockTimestamp();
        uint256 bn = vm.getBlockNumber();
        vm.roll(b);
        vm.warp(t);
        _fire(sub, rec);
        vm.roll(bn);
        vm.warp(ts);
    }

    /// @dev Every on-chain cron (both RRs) before on-chain reaction `j`, each at its own Lasna block and timestamp.
    function _cronsBefore(uint256 j) internal {
        while (cronK < cronQ.length && cronQ[cronK] < j) {
            _fireChain(cronQ[cronK++]);
        }
    }

    function _fireChain(uint256 c) internal {
        D storage d = ds[c];
        uint256 ts = vm.getBlockTimestamp();
        uint256 bn = vm.getBlockNumber();
        vm.roll(d.lasnaBlock);
        vm.warp(d.lasnaTs);
        uint256 entryChain = vm.getChainId();
        vm.chainId(LASNA);
        _fire(_targetAddr(d.target), _chainRecord(d));
        vm.chainId(entryChain);
        ++cronsFired;
        vm.roll(bn);
        vm.warp(ts);
    }

    /// @dev ReactEngine._matchAndTrigger's body for one subscriber.
    function _fire(address sub, IReactive.LogRecord memory rec) internal {
        vm.txGasPrice(0);
        vm.fee(0);
        vm.prank(OmniConstants.INJ_ADDR);
        try SystemContract(payable(OmniConstants.SYSTEM_ADDR)).trigger(IReactive(payable(sub)), rec) { }
        catch (bytes memory err) {
            if (bytes4(err) != AbstractProxiedPayableBridge.InDebt.selector) {
                assembly {
                    revert(add(err, 0x20), mload(err))
                }
            }
        }
        Vm.Log[] memory out = vm.getRecordedLogs();
        uint256 from;
        for (uint256 i; i < out.length; ++i) {
            if (
                out[i].emitter == OmniConstants.SYSTEM_ADDR && out[i].topics.length > 0
                    && out[i].topics[0] == OmniConstants.TOPIC_REACTIVE_CONTRACT_REVERTED
            ) {
                from = i;
                break;
            }
        }
        for (uint256 i = from; i < out.length; ++i) {
            _env.capturedLogs.push(out[i]);
            if (out[i].emitter == OmniConstants.SYSTEM_ADDR) _systemLog(out[i], true);
            else _env.pendingLogs.push(out[i]);
        }
    }

    function _systemLog(Vm.Log memory log, bool deferred) internal {
        bytes32 t0 = log.topics.length > 0 ? log.topics[0] : bytes32(0);
        if (t0 == OmniConstants.TOPIC_SUBSCRIBE || t0 == OmniConstants.TOPIC_UNSUBSCRIBE) {
            address subscriber = address(uint160(uint256(log.topics[1])));
            if (!_env.isReactiveContract[subscriber]) return;
            uint256 chainId = uint256(log.topics[2]);
            address listen = address(uint160(uint256(log.topics[3])));
            (uint256 a, uint256 b, uint256 c, uint256 e) = abi.decode(log.data, (uint256, uint256, uint256, uint256));
            bool sub = t0 == OmniConstants.TOPIC_SUBSCRIBE;
            if (deferred) {
                _env.deferredSubs.push(DeferredSub(sub, chainId, listen, a, b, c, e, subscriber));
            } else if (sub) {
                _env.subscriptions.add(chainId, listen, a, b, c, e, subscriber);
            } else {
                _env.subscriptions.remove(chainId, listen, a, b, c, e, subscriber);
            }
        } else if (t0 == OmniConstants.TOPIC_CALLBACK_REQUEST) {
            address sender = address(uint160(uint256(log.topics[2])));
            (, bytes memory configuration) = abi.decode(log.data, (uint8, bytes));
            ISystemContract.CallbackConfiguration_V_1_0 memory c =
                abi.decode(configuration, (ISystemContract.CallbackConfiguration_V_1_0));
            _env.pendingCallbacks.push(PendingCallback(c.chainId, sender, c.recipient, c.gasLimit, c.payload));
        } else if (t0 == OmniConstants.TOPIC_BLACKLIST) {
            _env.subscriptions.setActive(address(uint160(uint256(log.topics[1]))), false);
        } else if (t0 == OmniConstants.TOPIC_WHITELIST) {
            _env.subscriptions.setActive(address(uint160(uint256(log.topics[1]))), true);
        }
    }

    /// @dev ReactEngine._deliverCallbacks / _deliverOne (Base callbacks run on the Base clock: `_trigger` restored it).
    function _deliverCallbacks() internal {
        uint256 n = _env.pendingCallbacks.length;
        for (uint256 i; i < n; ++i) {
            PendingCallback storage cb = _env.pendingCallbacks[i];
            require(cb.destChainId != _env.reactiveChainId, "reactive-chain callbacks unsupported");
            address proxy_ = _env.callbackProxyOf[cb.destChainId];
            if (proxy_ == address(0)) continue;
            if (!_env.contractRegistered[cb.recipient] || _env.chainOfContract[cb.recipient] != cb.destChainId) {
                continue;
            }
            bytes memory payload = cb.payload;
            address sender = cb.sender;
            if (payload.length >= 36) {
                assembly {
                    mstore(add(add(payload, 0x20), 4), sender)
                }
            }
            uint256 entryChain = vm.getChainId();
            vm.chainId(cb.destChainId);
            vm.txGasPrice(0);
            vm.fee(0);
            ISystemContract.CallbackConfiguration_V_1_0 memory config = ISystemContract.CallbackConfiguration_V_1_0({
                chainId: cb.destChainId, recipient: cb.recipient, gasLimit: cb.gasLimit, payload: payload
            });
            vm.prank(_env.senderOf[cb.destChainId]);
            try CallbackProxy(payable(proxy_))
                .deliverCallback(ISystemContract.CallbackVersion.V_1_0, abi.encode(config)) { }
                catch { }
            vm.chainId(entryChain);
            Vm.Log[] memory cbLogs = vm.getRecordedLogs();
            for (uint256 j; j < cbLogs.length; ++j) {
                _env.capturedLogs.push(cbLogs[j]);
                _env.pendingLogs.push(cbLogs[j]);
            }
        }
        delete _env.pendingCallbacks;
    }

    function _applyDeferred() internal {
        uint256 n = _env.deferredSubs.length;
        for (uint256 i; i < n; ++i) {
            DeferredSub storage d = _env.deferredSubs[i];
            if (d.isSubscribe) {
                _env.subscriptions
                    .add(d.chainId, d.listenContract, d.topic0, d.topic1, d.topic2, d.topic3, d.subscriber);
            } else {
                _env.subscriptions
                    .remove(d.chainId, d.listenContract, d.topic0, d.topic1, d.topic2, d.topic3, d.subscriber);
            }
        }
        delete _env.deferredSubs;
    }

    function _isFakeCron(Vm.Log memory log) internal pure returns (bool) {
        return log.topics.length > 0 && log.topics[0] == OmniConstants.FAKE_CRON_TOPIC;
    }

    /* ---- matching a Foundry delivery to the on-chain reaction ---- */

    function _match(address sub, IReactive.LogRecord memory rec) internal returns (bool, uint256) {
        uint8 tgt = _targetOf(sub);
        if (tgt == T_NONE) return (false, 0);
        address e = rec.contractAddress;
        if (tgt == T_LAB) {
            if (e == address(driver)) {
                if (driverK >= driverQ.length) return (false, 0);
                uint256 j = driverQ[driverK++];
                D storage d = ds[j];
                if (
                    d.topics[0] != rec.topic0 || d.topics[1] != rec.topic1 || d.topics[2] != rec.topic2
                        || d.topics[3] != rec.topic3 || keccak256(d.data) != keccak256(rec.data)
                ) {
                    ++orderMismatch;
                    if (firstOrderMismatch == type(uint256).max) firstOrderMismatch = driverK - 1;
                }
                return (true, j);
            }
            if (e == address(frLab)) return _keyedMatch(_key(T_LAB, R_FR_LAB, rec.topic1, rec.topic2));
            if (e == address(store)) return _keyedMatch(_key(T_LAB, R_STORE, rec.topic0, rec.topic2));
            if (e == address(allocB)) return _keyedMatch(_key(T_LAB, R_ALLOC_B, rec.topic0, rec.topic2));
            return (false, 0);
        }
        if (e == address(vaults[ARM_A]) || e == address(vaults[ARM_B])) {
            if (flowK[tgt] >= flowQ[tgt].length) return (false, 0);
            uint256 j = flowQ[tgt][flowK[tgt]++];
            if (keccak256(ds[j].data) != keccak256(rec.data) || ds[j].topics[0] != rec.topic0) ++flowMismatch;
            // Deposit/Withdraw data = (assets, shares): the RR reads the assets; the shares follow the vault's share price.
            if (ds[j].topics[0] != rec.topic0 || _word0(ds[j].data) != _word0(rec.data)) ++flowAssetsMismatch;
            return (true, j);
        }
        if (e == address(allocAC)) return _keyedMatch(_key(tgt, R_ALLOC_AC, rec.topic0, rec.topic2));
        if (e == address(allocB)) return _keyedMatch(_key(tgt, R_ALLOC_B, rec.topic0, rec.topic2));
        return (false, 0);
    }

    function _word0(bytes memory b) internal pure returns (bytes32 w) {
        if (b.length < 32) return bytes32(0);
        assembly {
            w := mload(add(b, 32))
        }
    }

    function _keyedMatch(bytes32 k) internal view returns (bool, uint256) {
        uint256 v = keyed[k];
        return v == 0 ? (false, 0) : (true, v - 1);
    }

    /// @dev FR-LAB is handed, in Foundry's delivery order, a Base record the chain delivered before the previous one
    /// (by origin block and log index): its cursor (ForesightReactive._admit) drops it, as the chain would have.
    function _noteRegress(uint256 j, D storage d) internal {
        ++originRegress;
        D storage p = ds[lastOriginJ];
        regressList = string.concat(
            regressList,
            originRegress == 1 ? "" : ",",
            '{"tick":',
            vm.toString(frLab.core().lastTick),
            ',"delivered":',
            _recJson(j, d),
            ',"after":',
            _recJson(lastOriginJ, p),
            "}"
        );
    }

    function _recJson(uint256 j, D storage d) internal view returns (string memory) {
        return string.concat(
            '{"onchainIndex":',
            vm.toString(j),
            ',"role":',
            vm.toString(d.role),
            ',"topic0":"',
            vm.toString(bytes32(d.topics[0])),
            '","baseBlock":',
            vm.toString(d.blockNumber),
            ',"logIndex":',
            vm.toString(d.logIndex),
            ',"lasnaBlock":',
            vm.toString(d.lasnaBlock),
            "}"
        );
    }

    function _noteUnmatched(address sub, IReactive.LogRecord memory rec) internal {
        ++unmatched;
        if (unmatchedListed >= 24) return;
        ++unmatchedListed;
        string memory who = sub == address(frLab) ? "frLab" : sub == address(rrAC) ? "rrA" : "rrB";
        string memory from = rec.contractAddress == address(store)
            ? "store"
            : rec.contractAddress == address(allocB)
                ? "allocB"
                : rec.contractAddress == address(allocAC)
                    ? "allocAC"
                    : rec.contractAddress == address(driver) ? "driver" : vm.toString(rec.contractAddress);
        unmatchedList = string.concat(
            unmatchedList,
            unmatchedListed == 1 ? "" : ",",
            '{"target":"',
            who,
            '","from":"',
            from,
            '","topic0":"',
            vm.toString(bytes32(rec.topic0)),
            '","topic2":"',
            vm.toString(bytes32(rec.topic2)),
            '","tick":',
            vm.toString(frLab.core().lastTick),
            ',"heldAtLasnaBlock":',
            vm.toString(lastBn),
            "}"
        );
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                               THE COMPARISON                                               */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev FR-LAB's logs of the last cycle, in the order MiniWindow._onLabLog chained them, against the chain's leaves.
    function _compareCycle() internal {
        uint256 n = _env.capturedLogs.length;
        for (uint256 i; i < n; ++i) {
            Vm.Log storage l = _env.capturedLogs[i];
            if (l.emitter != address(frLab) || l.topics.length == 0) continue;
            bytes32 t0 = l.topics[0];
            bytes memory data = l.data;
            if (t0 == TOPIC_ACK_RECEIVED) data = abi.encode(uint8(uint256(bytes32(l.data))));
            bytes32 leaf = keccak256(abi.encode(l.topics, data));
            uint256 tick = frLab.core().lastTick;
            uint256 k = nLab++;
            if (firstDiff == type(uint256).max && (k >= leaves.length || leaves[k] != leaf)) {
                (firstDiff, firstDiffTick, firstDiffTopic) = (k, tick, t0);
            }
            if (!_isModel(t0)) continue;
            modelHash = keccak256(abi.encode(modelHash, l.topics, data));
            uint256 m = nModel++;
            if (firstModelDiff == type(uint256).max && (m >= modelLeaves.length || modelLeaves[m] != leaf)) {
                (firstModelDiff, firstModelDiffTick, firstModelDiffTopic) = (m, tick, t0);
            }
        }
    }

    function _isModel(bytes32 t0) internal pure returns (bool) {
        return t0 == keccak256("Committed(uint64,uint256[])") || t0 == keccak256("EnsembleStep(uint64,uint256[])")
            || t0 == keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)") || t0 == TOPIC_TIER_CHANGED
            || t0 == keccak256("TrainStep(uint64,uint8,bytes32)") || t0 == bytes32(FR.TICK_CONTINUE_V12)
            || t0 == keccak256("LabelDropped(uint64,bytes32,uint8)")
            || t0 == keccak256("IntegrityStrike(uint64,uint8,uint64)")
            || t0 == keccak256("MirrorDrift(uint64,bytes32,uint128,uint128,uint128,uint128)")
            || t0 == keccak256("ReorgSuspected(uint256,uint64,uint32,uint64,uint64)")
            || t0 == keccak256("LearnLost(uint64)");
    }

    function _finish() internal {
        bool fullEq = traceHash == want[0] && nLab == leaves.length;
        bool modelEq = modelHash == want[1] && nModel == modelLeaves.length;
        bool wEq = frLab.weightsHash() == want[2];
        string memory dir = string.concat(replayOut, modeName, "/");
        string memory a = string.concat(
            '{"replay":"',
            modeName,
            '","note":',
            _jStr(_note()),
            ',"onchain":{"traceHash":"',
            vm.toString(want[0]),
            '","events":',
            vm.toString(leaves.length),
            ',"modelTraceHash":"',
            vm.toString(want[1]),
            '","modelEvents":',
            vm.toString(modelLeaves.length),
            ',"weightsHash":"',
            vm.toString(want[2]),
            '"}'
        );
        string memory b = string.concat(
            ',"foundry":{"traceHash":"',
            vm.toString(traceHash),
            '","events":',
            vm.toString(nLab),
            ',"modelTraceHash":"',
            vm.toString(modelHash),
            '","modelEvents":',
            vm.toString(nModel),
            ',"weightsHash":"',
            vm.toString(frLab.weightsHash()),
            '","publishes":',
            vm.toString(labPublishes),
            ',"pokes":',
            vm.toString(labPokes),
            ',"pokesSkipped":',
            vm.toString(labSkips),
            "}"
        );
        string memory c = string.concat(
            ',"fullTraceEqual":',
            fullEq ? "true" : "false",
            ',"modelTraceEqual":',
            modelEq ? "true" : "false",
            ',"weightsHashEqual":',
            wEq ? "true" : "false",
            ',"firstDifference":',
            _diffJson(firstDiff, firstDiffTick, firstDiffTopic),
            ',"firstModelDifference":',
            _diffJson(firstModelDiff, firstModelDiffTick, firstModelDiffTopic)
        );
        string memory d = string.concat(
            ',"delivery":{"matched":',
            vm.toString(matched),
            ',"unmatched":',
            vm.toString(unmatched),
            ',"chainCronsFired":',
            vm.toString(cronsFired),
            ',"driverOrderMismatch":',
            vm.toString(orderMismatch),
            ',"firstDriverOrderMismatch":',
            firstOrderMismatch == type(uint256).max ? "null" : vm.toString(firstOrderMismatch),
            ',"vaultFlowMismatch":',
            vm.toString(flowMismatch),
            ',"vaultFlowAssetsMismatch":',
            vm.toString(flowAssetsMismatch),
            ',"heldForChainOrder":',
            vm.toString(held),
            ',"flushedAtEnd":',
            vm.toString(flushed),
            ',"originCursorRegressions":',
            vm.toString(originRegress),
            ',"originCursorRegressionsList":[',
            regressList,
            "]",
            ',"unmatchedFirst":[',
            unmatchedList,
            "]},",
            '"baseAtOpen":',
            _baseAtOpenJson(),
            "}"
        );
        vm.writeFile(string.concat(dir, "replay.json"), string.concat(a, b, c, d));

        console2.log(
            string.concat(
                "=== make mini-replay: ", modeName, " (REPLAY of the Mini's on-chain run; DEMO, no claims) ==="
            )
        );
        console2.log(_note());
        console2.log("FR-LAB events Foundry / chain:", nLab, leaves.length);
        console2.log("trace hash Foundry / chain:");
        console2.logBytes32(traceHash);
        console2.logBytes32(want[0]);
        console2.log("model-path trace hash Foundry / chain:");
        console2.logBytes32(modelHash);
        console2.logBytes32(want[1]);
        console2.log("weightsHash Foundry / chain:");
        console2.logBytes32(frLab.weightsHash());
        console2.logBytes32(want[2]);
        console2.log(
            string.concat("full trace equal: ", fullEq ? "yes" : "no", "; model path equal: ", modelEq ? "yes" : "no")
        );
        if (firstDiff != type(uint256).max) {
            console2.log("first difference at event / tick:", firstDiff, firstDiffTick);
        }
        if (firstModelDiff != type(uint256).max) {
            console2.log("first model-path difference at event / tick:", firstModelDiff, firstModelDiffTick);
        }
        if (mode != MODE_INPUTS) {
            console2.log("deliveries matched / unmatched / chain crons fired:", matched, unmatched, cronsFired);
            console2.log("driver order mismatches / vault flow mismatches:", orderMismatch, flowMismatch);
            console2.log("FR-LAB origin cursor regressions / held for the chain's order:", originRegress, held);
        }
        console2.log("wrote", string.concat(dir, "replay.json, fr-lab-trace.jsonl"));
    }

    function _diffJson(uint256 i, uint256 tick, bytes32 t0) internal pure returns (string memory) {
        if (i == type(uint256).max) return "null";
        return string.concat(
            '{"index":', vm.toString(i), ',"tick":', vm.toString(tick), ',"topic0":"', vm.toString(t0), '"}'
        );
    }

    function _note() internal view returns (string memory) {
        if (mode == MODE_INPUTS) {
            return string.concat(
                "inputs: FR-LAB, RR-A and RR-B fed every on-chain reaction's LogRecord (chain addresses mapped to the ",
                "Foundry stack's) at the Lasna block and timestamp it ran at, from the committed mini-state under kind ",
                "DEMO, FR-LAB on the Mini's flags (F_SPLIT), the RRs at their on-chain state at the lock; no tape and no ",
                "callback in Foundry (the chain's Base side comes in as records)."
            );
        }
        return string.concat(
            modeName,
            ": make mini's tape playback in Foundry (",
            _windowWords(),
            "), every reaction of FR-LAB, RR-A and RR-B at the Lasna block and timestamp of the on-chain reaction it ",
            "matches, the chain's Cron1000 at the chain's blocks, the RRs at their on-chain state at the lock",
            mode == MODE_CLOCK
                ? "; records with the test library's metadata (tx hash, block hash, log index 0; F_SPLIT | F_SYNTH_INDEX)"
                : "; every matched Base-origin record with the chain's origin block, block hash, tx hash and log index",
            mode == MODE_ORDER
                ? "; FR-LAB's deliveries in the chain's order (a matched one waits for the earlier ones)."
                : "."
        );
    }
}
