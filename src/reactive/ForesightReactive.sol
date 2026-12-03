// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { AbstractReactive } from "@reactive/src/base/AbstractReactive.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

import { ForesightBrain } from "../brain/ForesightBrain.sol";
import { ForesightTypes as T } from "../interfaces/IForecastStore.sol";
import { IForesightReactive } from "./IForesightReactive.sol";
import {
    FR,
    FRStorage,
    Layout,
    Market,
    Core,
    Params,
    StoreCfg,
    RRCfg,
    AaveCfg,
    AaveState,
    Pub
} from "./lib/FRStorage.sol";
import { ForesightScore } from "./lib/ForesightScore.sol";
import { ForesightTick } from "./lib/ForesightTick.sol";
import { ForesightAdmin } from "./lib/ForesightAdmin.sol";
import { ForesightViews } from "./lib/ForesightViews.sol";
import { ForesightState } from "./lib/ForesightState.sol";
import { Mirror } from "./lib/Mirror.sol";
import { Q } from "./lib/Q.sol";
import { Pack } from "./lib/Pack.sol";

/// @title ForesightReactive
/// @notice An ensemble forecaster that learns inside `react()` (spec-v1.2 0, 3): three conformal rules, an echo-state
/// network and a linear head commit a q90 every tick, and a per-market Hedge mixes them into the published forecast.
/// One bytecode, several instances: FR-MAIN (Reactive mainnet, Cron100, Ethereum Morpho + Aave, publishes to the Base
/// mainnet store), FR-LAB (MODEL), FR-BASE (BASELINE) and FR-E (TRIGGER) (Lasna, TapeTick, the TapeDriver's
/// mainnet-id logs, steering vaults through the team's RR).
///
/// `react()` routes every subscribed log on (chainId, emitter, topic0), drops duplicates with a (block, logIndex,
/// blockHash) cursor per origin chain, and runs the routed handler through a self-call wrapped in try/catch: it never
/// reverts after authentication. The work lives in linked libraries called by DELEGATECALL, so every artifact stays
/// under 24,576 bytes: `Mirror` (event path), `ForesightTick` (the three hops, with `ForesightScore` inlined: scores,
/// ACI, Hedge, e-process, tiers), `ForesightAdmin` and `ForesightState` (configuration), `ForesightViews` and the
/// generated `ForesightBrain` (numerics).
///
/// Authority (spec 5.6): FR publishes forecasts with `setForecast` through the Reactive callback proxy, and, after a
/// Stored or Clamped ack of a material publish, pokes the team's `ReallocationReactive` it owns, only while the gate is
/// open (tier >= CALIBRATED; TRIGGER at any tier) and only when RR's own state machine is idle (no request in flight, no
/// failures, no attempts, the min gap passed). With the keeper fallback on (F_KEEPER), only a material publish carries
/// FLAG_KEEPER, on which the store pokes the allocator when the callback executes on Base. A MODEL or BASELINE
/// publish sent with the gate closed pokes through neither channel (spec-v1.2 4.1, phases E and F). The RR channel
/// re-checks the tier at the ack; the keeper channel is judged at the send, so a material publish sent with the gate
/// open whose callback executes after the gate closed (late delivery, or a timed-out send that lands before its
/// resend) still makes the store poke once. It holds no vault power.
contract ForesightReactive is AbstractReactive, IForesightReactive {
    /// @dev Feature centre (int32 Q24) lanes 0..7 and 8..9, inverse scale (uint32 Q24) lanes 0..7 and 8..9.
    uint256 private immutable SC0;
    uint256 private immutable SC1;
    uint256 private immutable SC2;
    uint256 private immutable SC3;
    /// @dev f1 and f2 constants for the event path: c1 | c2 << 32 | invS1 << 64 | invS2 << 96.
    uint256 private immutable SC_LEVEL;

    modifier onlyOwner() {
        if (msg.sender != FRStorage.load().owner) revert Unauthorized();
        _;
    }

    constructor(Deployment memory d) payable {
        uint256 c0;
        uint256 c1;
        uint256 s0;
        uint256 s1;
        for (uint256 i; i < 10; ++i) {
            uint256 sh = 32 * (i & 7);
            uint256 cv = uint256(uint32(d.centreQ24[i])) << sh;
            uint256 sv = uint256(d.invScaleQ24[i]) << sh;
            if (i < 8) {
                c0 |= cv;
                s0 |= sv;
            } else {
                c1 |= cv;
                s1 |= sv;
            }
        }
        SC0 = c0;
        SC1 = c1;
        SC2 = s0;
        SC3 = s1;
        SC_LEVEL = (c0 & 0xffffffffffffffff) | ((s0 & 0xffffffffffffffff) << 64);
        ForesightAdmin.initialize(msg.sender, d);
    }

    /* ============================================================================================================ */
    /*                                                    REACT                                                     */
    /* ============================================================================================================ */

    /// @notice Entry point for every subscribed log. Only the system contract may call it; it never reverts after that.
    function react(LogRecord calldata log) external onlySystem {
        Layout storage s = FRStorage.load();
        Core memory c = Pack.loadCore(s.core);
        if (c.flags & FR.F_PAUSED != 0) return;
        (uint8 route, uint256 slot) = _classify(s, c, log);
        if (route == FR.ROUTE_NONE) return;
        // Our own TickContinue logs skip the cursor: a repeat is a no-op (hop B and hop C each run once per tick, on
        // `pendingB` and F_LEARN_DUE).
        bool cross;
        if (route != FR.ROUTE_HOP) {
            bool fresh;
            (fresh, cross) = _admit(s, c, log, route, slot);
            if (!fresh) return;
        }
        try this.dispatch(route, slot, cross, log) { }
        catch (bytes memory err) {
            emit ReactFailed(route, bytes4(err));
        }
    }

    /// @notice The routed handler, run as a self-call so that a failure rolls back cleanly and is reported.
    /// @dev Only callable by this contract (from `react`).
    function dispatch(uint8 route, uint256 slot, bool cross, LogRecord calldata log) external {
        if (msg.sender != address(this)) revert Unauthorized();
        if (route == FR.ROUTE_MORPHO) {
            Mirror.onMorpho(slot, log.topic0, log.topic2, log.topic3, log.data, cross, SC_LEVEL);
        } else if (route == FR.ROUTE_TICK) {
            Layout storage s = FRStorage.load();
            Core memory c = Pack.loadCore(s.core);
            bool tape = c.clock == FR.CLOCK_TAPE;
            uint256 t = tape ? log.topic2 : uint256(c.lastTick) + 1;
            // Split: hop A only (out = 0). One hop: hop A and hop B's scoring, then the publish, then hop C's learning.
            (uint256 out, uint256 yPacked) =
                ForesightTick.tick(t, tape ? log.data : log.data[0:0], tape, [SC0, SC1, SC2, SC3]);
            if (out != 0) _afterTick(s, t, out);
            if (yPacked != 0) ForesightTick.hopC(t, yPacked);
        } else if (route == FR.ROUTE_AAVE) {
            Mirror.onAave(log.data);
        } else if (route == FR.ROUTE_ACK) {
            _onAck(log);
        } else if (route == FR.ROUTE_HOP) {
            // TickContinue(tick, hop, arg): hop B scores and publishes; hop C learns on the labels in `arg`.
            if (log.topic2 == FR.HOP_B) {
                uint256 out = ForesightTick.hopB(log.topic1);
                if (out != 0) _afterTick(FRStorage.load(), log.topic1, out);
            } else if (log.topic2 == FR.HOP_LEARN) {
                ForesightTick.hopC(log.topic1, Q.word(log.data, 0));
            }
        } else if (route == FR.ROUTE_REBALANCE) {
            emit RebalanceObserved(uint64(log.topic2), uint8(Q.word(log.data, 0)), Q.word(log.data, 1));
        }
    }

    /// @dev Route on (chainId, emitter, topic0) and, where it identifies the stream, topic1.
    function _classify(Layout storage s, Core memory c, LogRecord calldata log)
        private
        view
        returns (uint8, uint256)
    {
        uint256 t0 = log.topic0;
        if (
            t0 == FR.MORPHO_SUPPLY || t0 == FR.MORPHO_WITHDRAW || t0 == FR.MORPHO_BORROW || t0 == FR.MORPHO_REPAY
                || t0 == FR.MORPHO_ACCRUE || t0 == FR.MORPHO_LIQUIDATE
        ) {
            uint256 r = s.route[FRStorage.routeKey(log.chainId, log.contractAddress, bytes32(log.topic1))];
            return r == 0 ? (FR.ROUTE_NONE, 0) : (FR.ROUTE_MORPHO, r - 1);
        }
        if (t0 == FR.AAVE_RDU) {
            AaveCfg memory a = s.aave;
            if (log.chainId == a.chainId && log.contractAddress == a.emitter && log.topic1 == s.aaveReserve) {
                return (FR.ROUTE_AAVE, 0);
            }
        } else if (t0 == FR.FORECAST_ACK) {
            StoreCfg memory st = s.store;
            if (
                log.chainId == st.chainId && log.contractAddress == st.store
                    && log.topic1 == uint256(uint160(address(this)))
            ) return (FR.ROUTE_ACK, 0);
        } else if (t0 == FR.TICK_CONTINUE_V12) {
            if (log.contractAddress == address(this) && c.flags & FR.F_SPLIT != 0) return (FR.ROUTE_HOP, 0);
        } else if (t0 == FR.REBALANCE_PROCESSED) {
            if (
                log.contractAddress == s.rrAllocator && log.chainId == s.rr.chainId
                    && log.topic1 == uint256(uint160(s.rrVault))
            ) return (FR.ROUTE_REBALANCE, 0);
        } else if (c.clock == FR.CLOCK_TAPE ? t0 == FR.TAPE_TICK : log.contractAddress == FR.CRON_EMITTER) {
            // The subscription already filters (chain, emitter, topic0, topic1); the 32-bit tag of the clock topic
            // (tapeId, or the cron topic0) kept in the core word guards against a stale filter after a clock change
            // without an extra storage read.
            if (c.clock != FR.CLOCK_NONE && uint32(c.clock == FR.CLOCK_TAPE ? log.topic1 : t0) == c.topicTag) {
                return (FR.ROUTE_TICK, 0);
            }
        }
        return (FR.ROUTE_NONE, 0);
    }

    /// @dev Dedup cursor per origin chain: (block, logIndex, low 64 bits of blockHash, low 64 bits of txHash, the slots
    /// touched by that transaction). A log at or below the cursor is dropped. The same block with another hash is a
    /// suspected reorg: an integrity strike, and the mirror is resynced (lab: next TapeTick; mainnet: resyncMirror).
    function _admit(Layout storage s, Core memory c, LogRecord calldata log, uint8 route, uint256 slot)
        private
        returns (bool, bool)
    {
        uint256 key = log.chainId;
        uint256 cur = s.cursor[key];
        uint256 bn = log.blockNumber;
        uint256 li = log.logIndex;
        uint256 hl = uint64(log.blockHash);
        uint256 tl = uint64(log.txHash);
        uint256 cb = uint64(cur);
        uint256 ci = uint32(cur >> 64);
        uint256 ch = uint64(cur >> 96);
        uint256 ct = uint64(cur >> 160);
        uint256 mask = (cur >> 224) & 0xff;
        if (cur != 0) {
            if (c.flags & FR.F_SYNTH_INDEX != 0 && log.blockHash == 0 && log.txHash == 0) {
                li = bn == cb ? ci + 1 : 0;
            } else {
                if (bn < cb) return (false, false);
                if (bn == cb) {
                    if (hl != ch) {
                        emit ReorgSuspected(key, uint64(bn), uint32(li), uint64(ch), uint64(hl));
                        ForesightScore.strike(s, c.lastTick, FR.STRIKE_REORG);
                        if (li <= ci) {
                            s.cursor[key] = (cur & ~(uint256(type(uint64).max) << 96)) | (hl << 96);
                            return (false, false);
                        }
                    } else if (li <= ci) {
                        return (false, false);
                    }
                }
            }
        }
        if (tl == 0 || tl != ct) mask = 0;
        bool cross;
        if (route == FR.ROUTE_MORPHO && tl != 0) {
            cross = mask & ~(uint256(1) << slot) != 0;
            mask |= uint256(1) << slot;
        }
        s.cursor[key] = uint64(bn) | (uint256(uint32(li)) << 64) | (hl << 96) | (tl << 160) | (mask << 224)
            | (uint256(1) << 255);
        return (true, cross);
    }

    /* ============================================================================================================ */
    /*                                             PUBLISH, ACK, POKE                                               */
    /* ============================================================================================================ */

    /// @dev Publish triggers (spec 5.3, spec-v1.2 6), timeout and backoff, after hop B's scoring of tick t (split) or the
    /// one-hop tick. At most one publish in flight; triggers that find one in flight wait in `pending` and go out at
    /// the next tick after its ack or timeout. The tier is the board's in every mode (no BASELINE-as-EARNED): CLOSED
    /// sends the 30-tick status with gateOpen = 0; a delta (F_MATERIAL, never set while CLOSED except in TRIGGER), a
    /// heartbeat (gate open) or a tier change publishes at once, in the same hop.
    function _afterTick(Layout storage s, uint256 t, uint256 out) private {
        StoreCfg memory st = s.store;
        if (st.store == address(0)) return;
        Core memory c = Pack.loadCore(s.core);
        Pub memory p = Pack.loadPub(s.pub);
        uint256 pubBefore = Pack.pubWord(s.pub);
        if (p.inFlight != 0 && block.number >= uint256(p.sentAt) + st.timeoutBlocks) {
            // Saturating: a run of 255+ unacknowledged publishes (store in debt, proxy outage) must not overflow and
            // revert every later tick; the backoff is already capped at 2^3 ticks.
            if (p.timeouts < type(uint8).max) ++p.timeouts;
            emit PublishTimedOut(p.inFlight, p.timeouts);
            _requeue(p);
            if (p.timeouts >= FR.MAX_TIMEOUTS_BEFORE_STALL) {
                uint256 k = p.timeouts - 2;
                if (k > 3) k = 3;
                p.backoffUntil = uint32(t + (1 << k));
                emit PublishStalled(p.timeouts, uint32(1 << k));
            }
        }
        uint8 tr = c.tier;
        uint8 trig = p.pending & FR.P_TRIGGERS;
        if (out & FR.OUT_TIER_CHANGED != 0) trig |= FR.P_TIER | (out & FR.OUT_DOWNGRADE != 0 ? FR.P_WIND : 0);
        if (out & FR.OUT_PREDICTED != 0) {
            if (c.flags & FR.F_MATERIAL != 0) trig |= FR.P_DELTA;
            if (tr != FR.TIER_CLOSED) {
                if (block.timestamp >= uint256(p.lastPubTs) + p.lastTtl / 2) trig |= FR.P_HEARTBEAT;
            } else if (p.epoch == 0 || t >= uint256(p.lastPubTick) + FR.STATUS_EVERY) {
                trig |= FR.P_STATUS;
            }
        }
        if (trig != 0 && p.inFlight == 0 && t >= p.backoffUntil) _publish(s, c, st, p, t, trig, tr);
        else p.pending = (p.pending & FR.P_INFLIGHT) | trig;
        // Most ticks change nothing here: skip the write.
        if (Pack.packPub(p) != pubBefore) Pack.storePub(s.pub, p);
    }

    /// @dev The publish in flight is given up (timeout or `resetPublish`): it is resent under a new epoch at the next
    /// tick. A material one is resent with P_DELTA, and `_publish` decides its materiality again with the tier at the
    /// resend: if the gate closed meanwhile (MODEL, BASELINE), the resend is not material, carries no FLAG_KEEPER and
    /// its ack never pokes (spec-v1.2 4.1, phase E); the given-up send keeps its own flags if it still lands (see
    /// `_publish`). A windDown one is resent as a windDown (P_TIER | P_WIND).
    function _requeue(Pub memory p) private pure {
        uint8 pend = p.pending;
        pend |= FR.P_RESEND;
        if (pend & FR.P_MATERIAL != 0) pend |= FR.P_DELTA;
        if (pend & FR.P_WIND_SENT != 0) pend |= FR.P_TIER | FR.P_WIND;
        p.pending = pend & ~FR.P_INFLIGHT;
        p.inFlight = 0;
    }

    /// @dev setForecast(address(0), ++epoch, ttl, flags, publishIds, q90, wHash) through the system contract: the q90s
    /// are the published lane of ring[t] cut to 1 (D43, `Q.storeWad`: the lane may exceed 2^15, the store never sees
    /// more than 1e18; hop B scores the same cut value, D44), the modelTag the cached wHash of the W that committed
    /// them. A downgrade to CLOSED re-sends the last q90 with WIND_DOWN for the rest of its TTL ("no snap-back"); the
    /// bot plan resumes when it expires on Base.
    /// Materiality (spec-v1.2 4.1, phase E): the publish is material (P_MATERIAL, its ack may poke RR) only if a delta,
    /// tier or windDown trigger sends it AND the gate is open at the send (tier >= CALIBRATED), or the instance is
    /// TRIGGER (no gate, any tier). So a downgrade to CLOSED publishes its windDown as not material, and so does a
    /// material publish resent (`_requeue`) after the gate closed: a closed gate never pokes RR. A downgrade from EARNED
    /// to CALIBRATED publishes its windDown with the gate open, material as before.
    /// Keeper fallback (F_KEEPER; spec-v1.2 4.1, phase F): the store pokes the allocator synchronously, in the callback
    /// that writes the publish on Base, whenever FLAG_KEEPER is set. FLAG_KEEPER and the keeper gas limit therefore go
    /// only on a material publish; a status, a heartbeat, a CLOSED windDown and a resend after the gate closed carry
    /// neither and use the publish gas limit of `setStore`. So a publish sent with the gate closed pokes through
    /// neither channel. The keeper channel is judged at the send, the RR channel again at the ack: a material publish
    /// sent with the gate open whose callback executes after the gate closed (late delivery, or a timed-out send that
    /// lands before its resend) still makes the store poke once.
    function _publish(Layout storage s, Core memory c, StoreCfg memory st, Pub memory p, uint256 t, uint8 trig, uint8 tr)
        private
    {
        uint256 ttl = uint256(c.tickSecs) * 8;
        if (ttl > st.maxTtl) ttl = st.maxTtl;
        if (ttl == 0) ttl = 1;
        // Material: a delta, tier or windDown trigger, sent with the gate open or in TRIGGER (spec-v1.2 4.1, phase E).
        bool material = trig & (FR.P_DELTA | FR.P_TIER | FR.P_WIND) != 0;
        if (tr == FR.TIER_CLOSED && c.mode != FR.MODE_TRIGGER) material = false;
        bool keepLast;
        uint8 flags = uint8(c.kind << T.KIND_SHIFT);
        if (tr >= FR.TIER_CALIBRATED) flags |= T.FLAG_GATE_OPEN;
        if (tr == FR.TIER_EARNED) flags |= T.FLAG_PREPOSITION;
        if (trig & FR.P_WIND != 0) {
            uint256 elapsed = block.timestamp - p.lastPubTs;
            if (elapsed < p.lastTtl && p.lastPubTs != 0) {
                flags |= T.FLAG_WIND_DOWN;
                if (tr == FR.TIER_CLOSED) {
                    keepLast = true;
                    ttl = p.lastTtl - elapsed;
                }
            }
        }
        // Keeper fallback: only a material publish may make the store poke (phase F).
        if (material && c.flags & FR.F_KEEPER != 0) flags |= T.FLAG_KEEPER;

        uint256 n;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 != 0) ++n;
        }
        bytes32[] memory ids = new bytes32[](n);
        uint64[] memory q90 = new uint64[](n);
        uint256 last = s.lastQ90;
        uint256 next;
        uint256 r = t % c.ringLen;
        uint256 k;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            ids[k] = mk.publishId;
            uint64 q = keepLast
                ? uint64(last >> (64 * m))
                : uint64(Q.storeWad((mk.ring[r][2] >> FR.LANE_PUB) & 0xffff));
            q90[k++] = q;
            next |= uint256(q) << (64 * m);
        }
        uint64 epoch = uint64(p.epoch) + 1;
        bytes memory payload =
            abi.encodeWithSelector(FR.SET_FORECAST, address(0), epoch, uint32(ttl), flags, ids, q90, s.wHash);
        try SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: st.chainId,
                recipient: st.store,
                gasLimit: flags & T.FLAG_KEEPER != 0 ? FR.KEEPER_GAS : st.gasLimit,
                payload: payload
            })
        ) {
            p.epoch = uint40(epoch);
            p.inFlight = uint40(epoch);
            p.sentAt = uint40(block.number);
            p.pending = (material ? FR.P_MATERIAL : 0) | (flags & T.FLAG_WIND_DOWN != 0 ? FR.P_WIND_SENT : 0);
            p.lastPubTick = uint32(t);
            p.lastPubTs = uint40(block.timestamp);
            p.lastTtl = uint16(ttl);
            s.lastQ90 = next;
            emit PublishRequested(epoch, flags, uint32(ttl), trig);
        } catch {
            p.pending = (p.pending & FR.P_INFLIGHT) | trig;
            emit PublishFailed(epoch);
        }
    }

    /// @dev ForecastAck: the epoch in flight clears it; an older one is late. A Stored or Clamped ack of a material
    /// publish pokes RR only if the gate is still open at the ack (tier >= CALIBRATED, or TRIGGER): a material publish
    /// sent while CALIBRATED whose gate closed before its ack does not poke (spec-v1.2 4.1, phase E: a closed gate never
    /// pokes RR). No poke is attempted then, so neither RRPoked nor RRPokeSkipped is emitted.
    function _onAck(LogRecord calldata log) private {
        Layout storage s = FRStorage.load();
        Pub memory p = Pack.loadPub(s.pub);
        uint256 epoch = log.topic2;
        if (epoch == 0 || epoch > p.epoch) return;
        uint8 status = uint8(Q.word(log.data, 0));
        if (epoch != p.inFlight) {
            emit LateAck(uint64(epoch), status);
            return;
        }
        bool material = p.pending & FR.P_MATERIAL != 0;
        emit AckReceived(uint64(epoch), status, uint64(Q.word(log.data, 1)), uint64(block.number - p.sentAt));
        p.inFlight = 0;
        p.timeouts = 0;
        p.pending &= ~FR.P_INFLIGHT;
        Pack.storePub(s.pub, p);
        if (!material || (status != FR.ACK_STORED && status != FR.ACK_CLAMPED)) return;
        // One SLOAD of the core word (warm: `react` read it), only on the path that may poke.
        (uint8 tr, uint8 mode) = Pack.tierAndMode(s.core);
        if (tr != FR.TIER_CLOSED || mode == FR.MODE_TRIGGER) _poke(s, uint64(epoch));
    }

    /// @dev Ack-gated synchronous poke of the team's ReallocationReactive (spec 5.4), reached from `_onAck` only while
    /// the gate is open (or in TRIGGER; spec-v1.2 4.1): read `paused()` and `vaultInfo(chainId, vault)`, and call
    /// `poke` only if RR's own state machine is idle, so its backoff and RetriesExhausted logic stay intact. Every call
    /// is gas-capped and never reverts this transaction.
    function _poke(Layout storage s, uint64 epoch) private {
        RRCfg memory rc = s.rr;
        address vault = s.rrVault;
        if (rc.rr == address(0) || vault == address(0)) {
            _skip(epoch, FR.SKIP_NOT_SET);
            return;
        }
        (bool ok, uint256[] memory w) = _call(rc.rr, 30_000, abi.encodeWithSignature("paused()"), 1, true);
        if (!ok) {
            _skip(epoch, FR.SKIP_READ_FAILED);
            return;
        }
        if (w[0] != 0) {
            _skip(epoch, FR.SKIP_RR_PAUSED);
            return;
        }
        // vaultInfo returns (VaultParams{minGapBlocks, ackTimeoutBlocks, heartbeatBlocks, maxAttempts,
        // callbackGasLimit, minFlowAssets}, VaultState{dirty, attempts, failures, ranLate, inFlight, sentAt,
        // lastHeartbeat, timedOut}, bytes32[] watches): 15 head words, of which we read words 0, 7, 8, 10 and 11.
        (ok, w) = _call(
            rc.rr, 100_000, abi.encodeWithSignature("vaultInfo(uint256,address)", uint256(rc.chainId), vault), 15, true
        );
        if (!ok) {
            _skip(epoch, FR.SKIP_READ_FAILED);
            return;
        }
        uint256 failures = w[8];
        if (w[10] != 0) {
            _skip(epoch, FR.SKIP_IN_FLIGHT);
            return;
        }
        if (failures != 0) {
            _skip(epoch, FR.SKIP_FAILURES);
            return;
        }
        if (w[7] != 0) {
            _skip(epoch, FR.SKIP_ATTEMPTS);
            return;
        }
        uint256 sentAt = w[11];
        if (sentAt != 0 && (failures > 64 || block.number < sentAt + (w[0] << failures))) {
            _skip(epoch, FR.SKIP_MIN_GAP);
            return;
        }
        (ok,) = _call(
            rc.rr, 400_000, abi.encodeWithSignature("poke(uint256,address)", uint256(rc.chainId), vault), 0, false
        );
        if (!ok) {
            _skip(epoch, FR.SKIP_POKE_FAILED);
            return;
        }
        emit RRPoked(epoch);
    }

    /// @dev A gas-capped call that copies at most `n` words of return data (no return-data bomb). `ok` also requires at
    /// least `n` words to have been returned.
    function _call(address target, uint256 gasCap, bytes memory data, uint256 n, bool isStatic)
        private
        returns (bool ok, uint256[] memory w)
    {
        w = new uint256[](n);
        assembly ("memory-safe") {
            switch isStatic
            case 1 { ok := staticcall(gasCap, target, add(data, 32), mload(data), 0, 0) }
            default { ok := call(gasCap, target, 0, add(data, 32), mload(data), 0, 0) }
            let need := mul(n, 32)
            if lt(returndatasize(), need) { ok := 0 }
            if ok { returndatacopy(add(w, 32), 0, need) }
        }
    }

    function _skip(uint64 epoch, uint8 reason) private {
        emit RRPokeSkipped(epoch, reason);
    }


    /* ============================================================================================================ */
    /*                                                   OWNER                                                      */
    /* ============================================================================================================ */

    function setSlot(uint8 i, SlotConfig calldata cfg) external onlyOwner {
        ForesightAdmin.setSlot(i, cfg);
    }

    /// @notice Clears x, the ring, uHist, flows and the cursors, and emits LabelDropped for pending labels. Weights,
    /// theta and scores are kept. Used at tape changes. The tick numbering restarts, so every scoreboard's gap marker is
    /// cleared and an integrity hold keeps only the ticks it still had to run, counted from the next (init) tick.
    function resetSlots() external onlyOwner {
        ForesightAdmin.resetSlots();
    }

    /// @param clock 1 = CRON (topic = cron topic0; chain and emitter are the Reactive chain's), 2 = TAPE (topic =
    /// tapeId).
    function setClock(uint8 clock, uint256 chainId, address emitter, uint256 topic) external onlyOwner {
        ForesightAdmin.setClock(clock, chainId, emitter, topic);
    }

    function setStore(uint256 chainId, address store, uint32 gasLimit, uint16 timeoutBlocks, uint16 maxTtl)
        external
        onlyOwner
    {
        ForesightAdmin.setStore(chainId, store, gasLimit, timeoutBlocks, maxTtl);
    }

    function setAave(uint256 chainId, address emitter, address reserve, uint16 reserveFactorBps) external onlyOwner {
        ForesightAdmin.setAave(chainId, emitter, reserve, reserveFactorBps);
    }

    /// @dev Reverts with ConfigIsLocked after `lockConfig`.
    function setTierParams(TierParams calldata tp) external onlyOwner {
        ForesightAdmin.setTierParams(tp);
    }

    /// @notice One-way: from now on `setTierParams`, `setModelParams` and `initState` revert, so the gate's thresholds,
    /// the learning rates and the weights can no longer be changed by the owner (call it once the configuration hash is
    /// committed in PreRegistry). Emits the hashes of what was locked.
    function lockConfig() external onlyOwner {
        ForesightAdmin.lockConfig();
    }

    /// @notice Ops escape hatch for the publish loop: the publish in flight (if any) is given up as a timeout would
    /// (delta and windDown triggers kept; the resend is material only if the gate is open then, or in TRIGGER), without
    /// counting; the timeout count and the backoff are cleared, so the next tick resends under a new epoch.
    function resetPublish() external onlyOwner {
        Layout storage s = FRStorage.load();
        Pub memory p = Pack.loadPub(s.pub);
        uint64 e = uint64(p.inFlight);
        if (e != 0) _requeue(p);
        p.timeouts = 0;
        p.backoffUntil = 0;
        Pack.storePub(s.pub, p);
        emit PublishReset(e);
    }

    function setModelParams(ModelParams calldata mp) external onlyOwner {
        ForesightAdmin.setModelParams(mp);
    }

    /// @param flags FR.F_SPLIT | FR.F_SYNTH_INDEX | FR.F_KEEPER | FR.F_FREEZE_BIAS (pause has its own functions).
    function setFlags(uint8 flags) external onlyOwner {
        ForesightAdmin.setFlags(flags);
    }

    /// @notice Switches the scoreboard in use (each data kind has its own; kinds are never pooled).
    function setKind(uint8 kind, bool reset) external onlyOwner {
        ForesightState.setKind(kind, reset);
    }

    /// @notice The team ReallocationReactive this instance owns, the vault it pokes, and the allocator whose
    /// RebalanceProcessed logs it observes.
    function setRR(address rr, uint256 chainId, address vault, address allocator) external onlyOwner {
        ForesightAdmin.setRR(rr, chainId, vault, allocator);
    }

    /// @notice Completes `rr.transferOwnership(address(this))`.
    function acceptRrOwnership() external onlyOwner {
        _rrCall(abi.encodeWithSignature("acceptOwnership()"), 0);
    }

    /// @notice Curator-equivalent call on the owned RR (e.g. addVault, setAllocator, resume), paid from this balance.
    function rrCall(bytes calldata data, uint256 value) external onlyOwner returns (bytes memory) {
        return _rrCall(data, value);
    }

    function _rrCall(bytes memory data, uint256 value) private returns (bytes memory ret) {
        bool ok;
        (ok, ret) = FRStorage.load().rr.rr.call{ value: value }(data);
        if (!ok) revert CallFailed(ret);
    }

    /// @notice Installs a committed state (spec-v1.2 5.2, 7.7): weights, mirrors, the seven offsets, the Hedge book
    /// (cache rebuilt) and, with `hasBoard`, the coverage board of the current kind (b-cov); the e-process restarts at
    /// E = 1 and the tier is at most CALIBRATED. Reverts unless keccak256(abi.encode(st)) == expectedHash, every theta is
    /// in [-0.2, 0.3] and every active market's log-weights have max 0. Locked by `lockConfig`. The next tick
    /// re-initialises the slots. Emits StateInitialized(stateHash, modelHash, weightsHash).
    function initState(bytes32, InitState calldata) external onlyOwner {
        _delegate(address(ForesightState), ForesightState.initState.selector);
    }

    /// @notice Ensemble parameters (spec-v1.2 7.5): every gamma <= 2^24, alpha == 0 (D3), beta < 256 * 2^24. Locked by
    /// `lockConfig`.
    function setEnsParams(EnsParams calldata) external onlyOwner {
        _delegate(address(ForesightState), ForesightState.setEnsParams.selector);
    }

    /// @dev Forwards this call's arguments, unchanged, to library function `sel` of `lib` by DELEGATECALL (the static
    /// calldata of these owner functions encodes the same way for the library), bubbling a revert. It saves the
    /// re-encoding of large calldata structs in this artifact (spec-v1.2 9.2).
    function _delegate(address lib, bytes4 sel) private {
        assembly ("memory-safe") {
            let p := mload(0x40)
            mstore(p, sel)
            calldatacopy(add(p, 4), 4, sub(calldatasize(), 4))
            if iszero(delegatecall(gas(), lib, p, calldatasize(), 0, 0)) {
                returndatacopy(p, 0, returndatasize())
                revert(p, returndatasize())
            }
        }
    }

    /// @notice Ops repair of one mirror (mainnet drift or a suspected reorg); anyone can check it with eth_call.
    function resyncMirror(uint8 i, uint128 tsa, uint128 tba) external onlyOwner {
        ForesightState.resyncMirror(i, tsa, tba);
    }

    /// @notice End of warm-up: FROZEN := the current head with theta_FRZ := theta_ESN per market (the end-of-warm-up
    /// model, theta included), every unmatured commitment is dropped (RESET), and both head biases are frozen from now
    /// on.
    function freezeTwin() external onlyOwner {
        ForesightState.freezeTwin();
    }

    /// @notice Removes every subscription (stops reacting and paying); the list is kept for `resume`.
    function pause() external onlyOwner {
        ForesightAdmin.setPaused(true);
    }

    /// @notice Settles debt from the balance, then restores every subscription.
    function resume() external payable onlyOwner {
        _coverDebt();
        ForesightAdmin.setPaused(false);
    }

    function coverDebt() external {
        _coverDebt();
    }

    function withdrawNative(address payable to, uint256 amount) external onlyOwner {
        _pay(to, amount);
    }

    function transferOwnership(address newOwner) external onlyOwner {
        FRStorage.load().pendingOwner = newOwner;
        emit OwnershipTransferStarted(newOwner);
    }

    function acceptOwnership() external {
        Layout storage s = FRStorage.load();
        if (msg.sender != s.pendingOwner) revert Unauthorized();
        s.owner = msg.sender;
        s.pendingOwner = address(0);
        emit OwnershipTransferred(msg.sender);
    }

    /* ============================================================================================================ */
    /*                                                   VIEWS                                                      */
    /* ============================================================================================================ */

    function owner() external view returns (address) {
        return FRStorage.load().owner;
    }

    function pendingOwner() external view returns (address) {
        return FRStorage.load().pendingOwner;
    }

    /// @notice True once `lockConfig` ran.
    function configLocked() external view returns (bool) {
        return FRStorage.load().configLocked;
    }

    /// @notice The q90 head W, its FROZEN copy F and LIN's V, in brain-api packing.
    function weights() external view returns (uint256[6] memory w, uint256[6] memory f, uint256[2] memory v) {
        Layout storage s = FRStorage.load();
        return (s.W, s.F, s.V);
    }

    /// @notice keccak256(abi.encode(W)): the modelTag of every publish.
    function weightsHash() external view returns (bytes32) {
        return keccak256(abi.encode(FRStorage.load().W));
    }

    /// @notice The reservoir seed of the linked brain.
    function seed() external pure returns (bytes32) {
        return ForesightBrain.seed();
    }

    function core() external view returns (Core memory) {
        return FRStorage.load().core;
    }

    function pub() external view returns (Pub memory, uint256 lastQ90) {
        Layout storage s = FRStorage.load();
        return (s.pub, s.lastQ90);
    }

    /// @notice Tier, reason, integrity hold, and the window evidence (report-only ratio, coverage, ln min E).
    function tier() external view returns (TierView memory) {
        return ForesightViews.tierView();
    }

    function scores() external view returns (ScoreView memory) {
        return ForesightViews.scoreView();
    }

    function slotState(uint8 i) external view returns (SlotView memory) {
        return ForesightViews.slotView(i);
    }

    /// @notice The forecasts a tick would commit now for slot i, WAD (spec-v1.2 7.8), by hop A's commit math, from the
    /// current state x, theta and Hedge book, the features of the last tick and the mirror's utilization. Right after
    /// hop A they equal that tick's `Committed` lanes; `qFrz` is the value hop B writes into lane 240 at maturity.
    /// D43, D44: all seven are lane values (qFrz on the same wide grid since D44), so each may exceed 1e18 (up to
    /// 65,535 / 32,768 WAD); a publish sends min(qEns, 1e18), and hop B scores every lane as min(lane, 1e18).
    function predictNow(uint8 i)
        external
        view
        returns (uint64 qEns, uint64 qCp1, uint64 qCp2, uint64 qCp3, uint64 qEsn, uint64 qLin, uint64 qFrz)
    {
        uint64[7] memory q = ForesightViews.predictNow(i);
        return (q[0], q[1], q[2], q[3], q[4], q[5], q[6]);
    }

    /// @notice The instance's state as an InitState (spec-v1.2 7.7, D31; ForesightViews.exportState): `initState(h,
    /// exportState())` is a fixed point, so anyone can check an installed state with eth_call (its hash is the
    /// stateHash of StateInitialized).
    function exportState() external view returns (InitState calldata) {
        bytes memory b = ForesightViews.exportState();
        assembly ("memory-safe") {
            return(add(b, 32), mload(b))
        }
    }

    function ring(uint8 i, uint256 r) external view returns (uint256[3] memory) {
        return FRStorage.load().mk[i].ring[r];
    }

    function config()
        external
        view
        returns (Params memory params, TierParams memory tiers, StoreCfg memory store, uint256[4] memory scaler)
    {
        Layout storage s = FRStorage.load();
        return (s.params, s.tp, s.store, [SC0, SC1, SC2, SC3]);
    }

    /// @notice Aave WETH utilization now and at the last tick (Q24), and its EWMA of per-tick changes.
    function aave() external view returns (AaveState memory) {
        return FRStorage.load().aaveState;
    }

    function filters() external view returns (Filter[] memory) {
        return FRStorage.load().filters;
    }
}
