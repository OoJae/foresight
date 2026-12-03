// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

// Fixed-width packing: every narrowing cast below is bounded by construction (saturated or masked first).
// forge-lint: disable-start(unsafe-typecast)

import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

import { IForesightReactive as I } from "../IForesightReactive.sol";
import {
    FR,
    FRStorage,
    Layout,
    Market,
    SlotCfg,
    Flow,
    Theta,
    Core,
    Params,
    StoreCfg,
    RRCfg,
    AaveCfg,
    ClockCfg,
    ScoreBoard,
    Board
} from "./FRStorage.sol";
import { ForesightScore } from "./ForesightScore.sol";
import { ForesightState } from "./ForesightState.sol";

/// @title ForesightAdmin
/// @notice Configuration, subscriptions and read models of ForesightReactive, linked and called by DELEGATECALL (the
/// contract's owner checks run before every call). Kept out of the contract so that every artifact stays under
/// 24,576 bytes.
///
/// Subscriptions (spec 5.1) are a set of (chainId, contract, topic0, topic1) filters mirrored in storage, so that
/// `pause` can remove them all and `resume` restore them: per slot the five Morpho topics (six with AccrueInterest)
/// filtered on the market id; Aave ReserveDataUpdated filtered on the reserve; the clock (CronN on the Reactive chain,
/// or TapeTick filtered on the tapeId); the store's ForecastAck filtered on this contract; the allocator's
/// RebalanceProcessed filtered on the vault; and, in split mode, this contract's own TickContinue (the v1.2 topic,
/// FR.TICK_CONTINUE_V12).
library ForesightAdmin {
    ISystemContract internal constant SYSTEM = ISystemContract(payable(0x8888888888888888888888888888888888888888));
    uint256 internal constant IGNORE = 0xa65f96fc951c35ead38878e0f0b7a3c744a6f5ccc1476b313353ce31712313ad;

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                               CONSTRUCTION                                                   */
    /* ------------------------------------------------------------------------------------------------------------ */

    function initialize(address owner_, I.Deployment memory d) external {
        Layout storage s = FRStorage.load();
        if (d.mode > FR.MODE_TRIGGER || d.kind >= FR.N_KINDS) revert I.InvalidParams();
        s.owner = owner_;
        emit I.OwnershipTransferred(owner_);
        Core memory c;
        c.mode = d.mode;
        c.kind = d.kind;
        s.core = c;
        _setModel(s, d.model);
        _setTiers(s, d.tiers);
        ForesightState.applyEns(s, d.ens);
        s.W = d.w0;
        s.F = d.w0;
        s.V = d.v0;
        s.wHash = keccak256(abi.encode(d.w0));
        for (uint256 k; k < FR.N_KINDS; ++k) {
            ForesightScore.resetBoard(s.boards[k]);
        }
        s.store = StoreCfg(address(0), 0, uint24(FR.PUBLISH_GAS), 20, 900);
        s.aave.rfBps = 1500;
        s.aaveState.sentinel = 1;
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                                  SLOTS                                                       */
    /* ------------------------------------------------------------------------------------------------------------ */

    /// @notice Configures slot i, subscribes its Morpho topics and resets every slot's state (the next tick
    /// re-initialises them; weights, theta of other slots and scores are kept).
    function setSlot(uint8 i, I.SlotConfig calldata cfg) external {
        if (
            i >= FR.MAX_SLOTS || cfg.chainId == 0 || cfg.emitter == address(0) || cfg.marketId == bytes32(0)
                || cfg.publishId == bytes32(0)
        ) revert I.InvalidParams();
        Layout storage s = FRStorage.load();
        Market storage mk = s.mk[i];
        Core memory c = s.core;
        if ((c.activeMask >> i) & 1 != 0) _clearSlot(s, mk);
        bytes32 key = FRStorage.routeKey(cfg.chainId, cfg.emitter, cfg.marketId);
        if (s.route[key] != 0) revert I.InvalidParams(); // one market, one slot
        s.route[key] = uint256(i) + 1;
        mk.cfg = SlotCfg(cfg.chainId, cfg.emitter, cfg.accrue);
        mk.marketId = cfg.marketId;
        mk.publishId = cfg.publishId;
        mk.ownAdapter = cfg.ownAdapter;
        mk.tsa = 0;
        mk.tba = 0;
        mk.ownDu = 0;
        mk.idTag = uint32(uint256(cfg.marketId));
        mk.th = Theta(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
        mk.hx = ForesightScore.hedgeInit();
        // Prime the ring with non-zero words so that no tick ever pays a zero-to-non-zero SSTORE.
        for (uint256 r; r < FR.RING; ++r) {
            uint256[3] storage slot = mk.ring[r];
            slot[0] = 1;
            slot[1] = 1;
            slot[2] = FR.RING_EMPTY << FR.RING_TICK_SHIFT;
        }
        _subSlot(s, mk, true);
        c.activeMask |= uint8(1 << i);
        s.core = c;
        _resetSlots(s);
        emit I.SlotSet(i, cfg.chainId, cfg.emitter, cfg.marketId, cfg.publishId);
    }

    function resetSlots() external {
        _resetSlots(FRStorage.load());
    }

    function _clearSlot(Layout storage s, Market storage mk) private {
        _subSlot(s, mk, false);
        delete s.route[FRStorage.routeKey(mk.cfg.chainId, mk.cfg.emitter, mk.marketId)];
        _dropPending(s, mk, s.core);
    }

    function _subSlot(Layout storage s, Market storage mk, bool on) private {
        SlotCfg memory sc = mk.cfg;
        uint256 id = uint256(mk.marketId);
        uint256[6] memory topics = [
            FR.MORPHO_SUPPLY,
            FR.MORPHO_WITHDRAW,
            FR.MORPHO_BORROW,
            FR.MORPHO_REPAY,
            FR.MORPHO_LIQUIDATE,
            FR.MORPHO_ACCRUE
        ];
        uint256 n = sc.accrue ? 6 : 5;
        for (uint256 k; k < n; ++k) {
            if (on) _sub(s, sc.chainId, sc.emitter, topics[k], id);
            else _unsub(s, sc.chainId, sc.emitter, topics[k], id);
        }
    }

    function _resetSlots(Layout storage s) private {
        Core memory c = s.core;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 == 0) continue;
            Market storage mk = s.mk[m];
            _dropPending(s, mk, c);
            mk.x = [uint256(0), uint256(0)];
            mk.fl = Flow(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
            mk.ownDu = 0;
            mk.uHist = 0;
            delete s.cursor[mk.cfg.chainId];
        }
        delete s.cursor[s.clock.chainId];
        _rebaseBoards(s, c.lastTick);
        emit I.SlotsReset(c.lastTick);
        // A hop C still due will not run (its tick numbering is gone): W and V keep their values.
        if (c.flags & FR.F_LEARN_DUE != 0) emit I.LearnLost(c.pendingB);
        c.inited = false;
        c.lastTick = 0;
        c.pendingB = 0;
        c.flags &= ~FR.F_LEARN_DUE;
        s.core = c;
    }

    /// @dev The tick numbering restarts after a reset (the next tape's tickNo starts again at 0), while the integrity
    /// state of every scoreboard is kept in tick numbers. So, at the reset: the gap marker is cleared (every commitment
    /// made before it was just dropped as RESET, so none can span the gap), and an integrity hold is converted to the
    /// number of ticks it still had to run. The init tick that follows re-anchors that remainder on its own tick
    /// number (`ForesightTick._init`). A second reset before the init leaves the remainder as it is (lastTick is 0).
    function _rebaseBoards(Layout storage s, uint256 lastTick) private {
        for (uint256 k; k < FR.N_KINDS; ++k) {
            Board storage b = s.boards[k].b;
            uint256 hold = b.holdUntil;
            uint256 rest = hold > lastTick ? hold - lastTick : 0;
            if (rest != hold || b.lastGapTick != 0) {
                b.holdUntil = uint40(rest);
                b.lastGapTick = 0;
            }
        }
    }

    /// @notice Drops every commitment that has not matured (LabelDropped RESET, not an integrity drop) and marks the
    /// whole ring empty; the reservoir state, the flows and the tick numbering are untouched. Used by `freezeTwin`, so
    /// that no FROZEN commitment made before the freeze is scored with the frozen head.
    function dropPending() external {
        Layout storage s = FRStorage.load();
        Core memory c = s.core;
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            if ((c.activeMask >> m) & 1 != 0) _dropPending(s, s.mk[m], c);
        }
    }

    /// @notice One-way configuration lock (see ForesightReactive.lockConfig). Emits ConfigLocked v1.2 (spec-v1.2 7.8):
    /// keccak256(abi.encode(tierParams)), keccak256(abi.encode(modelParams, ensParams)) and the stateHash of the last
    /// `initState` (0 if none). `modelParams` is the ModelParams struct as deployed or last set (H and the leak shift
    /// from the core word, the rates from `params`), so the second hash equals keccak256(abi.encode(model, ens)) of
    /// the deployment's or the last setters' arguments (ForesightDefaults: model(), ens()).
    function lockConfig() external {
        Layout storage s = FRStorage.load();
        s.configLocked = true;
        Core memory c = s.core;
        Params memory p = s.params;
        I.ModelParams memory mp =
            I.ModelParams(c.H, c.leakShift, p.eta, p.linEta, p.gModel, p.gLin, p.gCp, p.gFrz, p.handA, p.handB);
        emit I.ConfigLocked(keccak256(abi.encode(s.tp)), keccak256(abi.encode(mp, s.ens)), s.stateHash);
    }

    /// @dev LabelDropped(RESET) for every commitment that has not matured, then the whole ring is marked empty.
    function _dropPending(Layout storage s, Market storage mk, Core memory c) private {
        for (uint256 r; r < FR.RING; ++r) {
            uint256 w2 = mk.ring[r][2];
            uint256 tc = (w2 >> FR.RING_TICK_SHIFT) & FR.RING_EMPTY;
            if (tc == FR.RING_EMPTY) continue;
            // Unmatured, or matured at the tick whose hop B has not run (hop C due means hop B already scored it).
            bool unscored = c.pendingB != 0 && c.flags & FR.F_LEARN_DUE == 0 && tc + c.H == c.pendingB;
            if (c.inited && (tc + c.H > c.lastTick || unscored)) {
                emit I.LabelDropped(uint64(tc), mk.marketId, FR.DROP_RESET);
            }
            mk.ring[r][2] = w2 | (FR.RING_EMPTY << FR.RING_TICK_SHIFT);
        }
        s; // storage of the scoreboard is untouched: RESET drops are not integrity drops
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                          CLOCK, STORE, AAVE, RR                                              */
    /* ------------------------------------------------------------------------------------------------------------ */

    function setClock(uint8 clock, uint256 chainId, address emitter, uint256 topic) external {
        Layout storage s = FRStorage.load();
        if (clock == FR.CLOCK_CRON) {
            if (
                topic != FR.CRON1 && topic != FR.CRON10 && topic != FR.CRON100 && topic != FR.CRON1000
                    && topic != FR.CRON10000
            ) revert I.InvalidParams();
            chainId = block.chainid;
            emitter = FR.CRON_EMITTER;
        } else if (clock != FR.CLOCK_TAPE || chainId == 0 || emitter == address(0) || topic == 0) {
            revert I.InvalidParams();
        }
        Core memory c = s.core;
        if (c.clock != FR.CLOCK_NONE) _clockFilter(s, c.clock, false);
        s.clock = ClockCfg(uint64(chainId), emitter);
        s.clockTopic = topic;
        c.clock = clock;
        c.topicTag = uint32(topic);
        s.core = c;
        _clockFilter(s, clock, true);
        emit I.ClockSet(clock, chainId, emitter, topic);
    }

    function _clockFilter(Layout storage s, uint8 clock, bool on) private {
        ClockCfg memory k = s.clock;
        (uint256 t0, uint256 t1) = clock == FR.CLOCK_CRON ? (s.clockTopic, IGNORE) : (FR.TAPE_TICK, s.clockTopic);
        if (on) _sub(s, k.chainId, k.emitter, t0, t1);
        else _unsub(s, k.chainId, k.emitter, t0, t1);
    }

    function setStore(uint256 chainId, address store, uint32 gasLimit, uint16 timeoutBlocks, uint16 maxTtl) external {
        if (
            store == address(0) || chainId == 0 || chainId > type(uint40).max || gasLimit < 100_000
                || gasLimit > type(uint24).max || timeoutBlocks == 0 || maxTtl == 0
        ) revert I.InvalidParams();
        Layout storage s = FRStorage.load();
        StoreCfg memory old = s.store;
        uint256 me = uint256(uint160(address(this)));
        if (old.store != address(0)) _unsub(s, old.chainId, old.store, FR.FORECAST_ACK, me);
        s.store = StoreCfg(store, uint40(chainId), uint24(gasLimit), timeoutBlocks, maxTtl);
        _sub(s, chainId, store, FR.FORECAST_ACK, me);
        emit I.StoreSet(chainId, store, gasLimit, timeoutBlocks, maxTtl);
    }

    function setAave(uint256 chainId, address emitter, address reserve, uint16 rfBps) external {
        if (chainId == 0 || emitter == address(0) || reserve == address(0) || rfBps >= 10_000) {
            revert I.InvalidParams();
        }
        Layout storage s = FRStorage.load();
        AaveCfg memory old = s.aave;
        if (old.emitter != address(0)) _unsub(s, old.chainId, old.emitter, FR.AAVE_RDU, s.aaveReserve);
        s.aave = AaveCfg(emitter, uint64(chainId), rfBps);
        s.aaveReserve = uint256(uint160(reserve));
        _sub(s, chainId, emitter, FR.AAVE_RDU, uint256(uint160(reserve)));
        emit I.AaveSet(chainId, emitter, reserve, rfBps);
    }

    function setRR(address rr, uint256 chainId, address vault, address allocator) external {
        Layout storage s = FRStorage.load();
        if (s.rrAllocator != address(0)) {
            _unsub(s, s.rr.chainId, s.rrAllocator, FR.REBALANCE_PROCESSED, uint256(uint160(s.rrVault)));
        }
        s.rr = RRCfg(rr, uint64(chainId));
        s.rrVault = vault;
        s.rrAllocator = allocator;
        if (allocator != address(0)) _sub(s, chainId, allocator, FR.REBALANCE_PROCESSED, uint256(uint160(vault)));
        emit I.RRSet(rr, chainId, vault, allocator);
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                               PARAMETERS                                                     */
    /* ------------------------------------------------------------------------------------------------------------ */

    function setTierParams(I.TierParams calldata tp) external {
        Layout storage s = FRStorage.load();
        if (s.configLocked) revert I.ConfigIsLocked();
        _setTiers(s, tp);
    }

    function _setTiers(Layout storage s, I.TierParams memory tp) private {
        if (
            tp.covCloseLoQ24 > tp.covOpenLoQ24 || tp.covOpenLoQ24 > tp.covOpenHiQ24 || tp.covOpenHiQ24 > tp.covCloseHiQ24
                || tp.eCloseQ24 > tp.eOpenQ24 || tp.dropMaxBps > 10_000 || tp.holdTicks == 0
        ) revert I.InvalidParams();
        s.tp = tp;
        Core memory c = s.core;
        c.driftTolQ24 = tp.driftTolQ24;
        c.maxTickGapSecs = tp.maxTickGapSecs;
        s.core = c;
        emit I.TierParamsSet(tp);
    }

    /// @notice New hyperparameters. A new H or leak changes the meaning of the ring and the state: the slots reset.
    function setModelParams(I.ModelParams calldata mp) external {
        Layout storage s = FRStorage.load();
        if (s.configLocked) revert I.ConfigIsLocked();
        Core memory c = s.core;
        bool reset = mp.H != c.H || mp.leakShift != c.leakShift;
        _setModel(s, mp);
        if (reset) _resetSlots(s);
    }

    function _setModel(Layout storage s, I.ModelParams memory mp) private {
        if (
            mp.H < FR.MIN_H || mp.H > FR.MAX_H || (mp.leakShift != 1 && mp.leakShift != 2) || mp.etaQ24 > FR.Q24
                || mp.linEtaQ24 > FR.Q24 || mp.gammaModelQ24 > FR.Q24 || mp.gammaLinQ24 > FR.Q24
                || mp.gammaCpQ24 > FR.Q24 || mp.gammaFrzQ24 > FR.Q24
        ) revert I.InvalidParams();
        Core memory c = s.core;
        c.H = mp.H;
        c.leakShift = mp.leakShift;
        c.ringLen = mp.H + 1; // H + 1 in both tick modes (FR.RING)
        s.core = c;
        s.params = Params(
            mp.etaQ24,
            mp.linEtaQ24,
            mp.gammaModelQ24,
            mp.gammaLinQ24,
            mp.gammaCpQ24,
            mp.gammaFrzQ24,
            mp.handAQ24,
            mp.handBQ24
        );
        emit I.ModelParamsSet(mp);
    }

    /// @notice Sets SPLIT, SYNTH_INDEX, KEEPER and FREEZE_BIAS. Switching SPLIT (un)subscribes our own TickContinue
    /// (FR.TICK_CONTINUE_V12) and resets the slots (no hop of the old mode may run in the new one).
    function setFlags(uint8 flags) external {
        uint8 settable = FR.F_SPLIT | FR.F_SYNTH_INDEX | FR.F_KEEPER | FR.F_FREEZE_BIAS;
        if (flags & ~settable != 0) revert I.InvalidParams();
        Layout storage s = FRStorage.load();
        Core memory c = s.core;
        bool splitChange = (c.flags ^ flags) & FR.F_SPLIT != 0;
        // Pause and the transient tick bits (MATERIAL, LEARN_DUE) are not the owner's to set.
        c.flags = (c.flags & ~settable) | flags;
        s.core = c;
        if (splitChange) {
            if (flags & FR.F_SPLIT != 0) _sub(s, block.chainid, address(this), FR.TICK_CONTINUE_V12, IGNORE);
            else _unsub(s, block.chainid, address(this), FR.TICK_CONTINUE_V12, IGNORE);
            _resetSlots(s);
        }
        emit I.FlagsSet(flags);
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                              STATE                                                           */
    /* ------------------------------------------------------------------------------------------------------------ */

    function setPaused(bool paused) external {
        Layout storage s = FRStorage.load();
        Core memory c = s.core;
        if ((c.flags & FR.F_PAUSED != 0) == paused) return;
        c.flags = paused ? c.flags | FR.F_PAUSED : c.flags & ~FR.F_PAUSED;
        s.core = c;
        uint256 n = s.filters.length;
        for (uint256 i; i < n; ++i) {
            I.Filter memory f = s.filters[i];
            if (paused) SYSTEM.unsubscribe(f.chainId, f.contract_, f.topic0, f.topic1, IGNORE, IGNORE);
            else SYSTEM.subscribe(f.chainId, f.contract_, f.topic0, f.topic1, IGNORE, IGNORE);
        }
        emit I.PausedSet(paused);
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                              SUBSCRIPTIONS                                                   */
    /* ------------------------------------------------------------------------------------------------------------ */

    function _sub(Layout storage s, uint256 chainId, address c, uint256 t0, uint256 t1) private {
        I.Filter memory f = I.Filter(chainId, c, t0, t1);
        bytes32 k = keccak256(abi.encode(f));
        if (s.filterIndex[k] != 0) return;
        s.filters.push(f);
        s.filterIndex[k] = s.filters.length;
        if (s.core.flags & FR.F_PAUSED == 0) SYSTEM.subscribe(chainId, c, t0, t1, IGNORE, IGNORE);
    }

    function _unsub(Layout storage s, uint256 chainId, address c, uint256 t0, uint256 t1) private {
        bytes32 k = keccak256(abi.encode(I.Filter(chainId, c, t0, t1)));
        uint256 idx = s.filterIndex[k];
        if (idx == 0) return;
        uint256 last = s.filters.length - 1;
        if (idx - 1 != last) {
            I.Filter memory moved = s.filters[last];
            s.filters[idx - 1] = moved;
            s.filterIndex[keccak256(abi.encode(moved))] = idx;
        }
        s.filters.pop();
        delete s.filterIndex[k];
        if (s.core.flags & FR.F_PAUSED == 0) SYSTEM.unsubscribe(chainId, c, t0, t1, IGNORE, IGNORE);
    }
}
