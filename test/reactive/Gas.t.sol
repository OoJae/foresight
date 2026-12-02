// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Gas of every react() path at M = 3 markets and H = 16 (spec 4.5, S0.4). Each delivery is its own
/// transaction (forge isolation), so storage and libraries start cold as in production; `_deliver` subtracts the
/// transaction's intrinsic and calldata gas, which the network pays outside react().
/// Gates: a split hop <= 300,000; a one-hop tick <= 456,000 (60% of the ~760,000 that reach react()); every path below
/// 760,000. Steady state excludes the one-time warm-up writes (first training tick), reported separately.
contract GasTest is FRTestBase {
    uint8 internal constant H = 16;

    struct Max {
        uint256 a;
        uint256 aPublishDue;
        uint256 b;
        uint256 bBlock;
        uint256 c;
        uint256 firstB;
    }

    /// Lab realism: interest accrues on the truth between ticks (the mirror resyncs when u moves), Aave updates arrive,
    /// three exogenous events per tick, and every publish is acknowledged.
    function _labTick(uint256 i) internal {
        _randomFlows(uint256(keccak256(abi.encode("gas", i))), 3);
        if (i % 4 == 0) _aave(aaveLr + 1e23, aaveVbr);
        for (uint256 m; m < 3; ++m) {
            uint256 interest = tba[m] / 2_000_000; // ~80 s at a few % APR
            tsa[m] += interest;
            tba[m] += interest;
        }
    }

    function _ackInFlight() internal {
        Pub memory p = _pub();
        if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
    }

    function _runSplit(uint256 n) internal returns (Max memory mx) {
        _tick();
        for (uint256 i; i < n; ++i) {
            _labTick(i);
            uint256 blocksBefore = fr.scores().blocksDone;
            uint256 a = _tick();
            bool due = _core().flags & FR.F_PUB_DUE != 0;
            uint256 b = _hopB(nextTick - 1);
            uint256 c = _publishDue() ? _hopC(nextTick - 1) : 0;
            _ackInFlight();
            if (nextTick == H + 2) {
                mx.firstB = b; // the first training tick: one-time zero-to-non-zero writes
                continue;
            }
            if (nextTick < H + 2) continue;
            if (a > mx.a) mx.a = a;
            if (due && a > mx.aPublishDue) mx.aPublishDue = a;
            if (b > mx.b) mx.b = b;
            if (fr.scores().blocksDone != blocksBefore && b > mx.bBlock) mx.bBlock = b;
            if (c > mx.c) mx.c = c;
        }
    }

    /* --------------------------------------------------- split tick ------------------------------------------------- */

    function test_gas_splitTick_M3_H16() public {
        _deploy(FR.MODE_MODEL, H, true);
        Max memory mx = _runSplit(90);
        emit log_named_uint("hop A (close, step, predict, commit, publish decision), max", mx.a);
        emit log_named_uint("hop A with a publish due, max", mx.aPublishDue);
        emit log_named_uint("hop B (mature, score, learn, tier), max", mx.b);
        emit log_named_uint("hop B completing a 64-label block, max", mx.bBlock);
        emit log_named_uint("hop C (publish), max", mx.c);
        emit log_named_uint("first training hop B (one-time warm-up writes)", mx.firstB);
        assertGt(mx.bBlock, 0, "a block completed");
        assertGt(mx.c, 0, "a publish happened");
        assertLe(mx.a, HOP_GAS_CAP, "hop A");
        assertLe(mx.b, HOP_GAS_CAP, "hop B");
        assertLe(mx.c, HOP_GAS_CAP, "hop C");
        assertLt(mx.firstB, 760_000, "the warm-up tick fits a reactive transaction");
    }

    /// The rare paths: a tier change (hop B emits TickContinue with the tier code), its publish (hop C), a gap strike
    /// (hop A) and the windDown publish after the downgrade.
    function test_gas_splitTick_tierChangeAndWindDown() public {
        _deploy(FR.MODE_MODEL, H, true);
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
        uint256 bOpen;
        uint256 cOpen;
        for (uint256 i; i < 260 && fr.tier().tier == FR.TIER_CLOSED; ++i) {
            _labTick(i);
            _tick();
            bOpen = _hopB(nextTick - 1);
            cOpen = _publishDue() ? _hopC(nextTick - 1) : 0;
            _ackInFlight();
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED);
        // Open-gate steady state: heartbeats and 2 pp triggers.
        uint256 aOpen;
        for (uint256 i; i < 10; ++i) {
            _labTick(1000 + i);
            uint256 a = _tick();
            if (a > aOpen) aOpen = a;
            _hopB(nextTick - 1);
            if (_publishDue()) _hopC(nextTick - 1);
            _ackInFlight();
        }
        ++nextTick; // a lost tick: integrity strike -> downgrade
        uint256 aGap = _tick();
        uint256 bDown = _hopB(nextTick - 1);
        uint256 cWind = _hopC(nextTick - 1);
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        emit log_named_uint("hop B with the tier change (CLOSED -> CALIBRATED)", bOpen);
        emit log_named_uint("hop C publishing the open gate", cOpen);
        emit log_named_uint("hop A with the gate open, max", aOpen);
        emit log_named_uint("hop A after a missing tick (strike)", aGap);
        emit log_named_uint("hop B with the downgrade", bDown);
        emit log_named_uint("hop C publishing windDown", cWind);
        assertLe(bOpen, HOP_GAS_CAP);
        assertLe(cOpen, HOP_GAS_CAP);
        assertLe(aOpen, HOP_GAS_CAP);
        assertLe(aGap, HOP_GAS_CAP);
        assertLe(bDown, HOP_GAS_CAP);
        assertLe(cWind, HOP_GAS_CAP);
    }

    /* ---------------------------------------------------- one hop --------------------------------------------------- */

    function _maxOneHop(uint256 n) internal returns (uint256 mx) {
        _tick();
        for (uint256 i; i < n; ++i) {
            _labTick(i);
            uint256 g = _tick();
            _ackInFlight();
            if (nextTick > H + 2 && g > mx) mx = g;
        }
    }

    /// One hop at M = 3 exceeds the 456k gate (the split build is the production configuration at M = 3); it still fits
    /// a reactive transaction.
    function test_gas_oneHopTick_M3_H16() public {
        _deploy(FR.MODE_MODEL, H, false);
        uint256 mx = _maxOneHop(60);
        emit log_named_uint("one-hop tick, M = 3, max", mx);
        assertLt(mx, 760_000, "fits a reactive transaction");
    }

    /// One hop at M = 2 meets the 456k gate.
    function test_gas_oneHopTick_M2_H16() public {
        _deploy(FR.MODE_MODEL, H, false);
        _deactivateSlot2();
        uint256 mx = _maxOneHop(60);
        emit log_named_uint("one-hop tick, M = 2, max", mx);
        assertLe(mx, TICK_GAS_CAP);
    }

    function _deactivateSlot2() internal {
        // A fresh instance with two slots.
        fr = new ForesightReactiveTwoSlots().deploy(_deployment(FR.MODE_MODEL, H), driver, ids, pubIds, ownAdapter, store, weth, TAPE_ID);
        fr.acceptOwnership();
        vm.deal(address(fr), 10 ether);
        nextTick = 0;
    }

    function test_gas_baselineTick_M3() public {
        _deploy(FR.MODE_BASELINE, H, false);
        uint256 mx = _maxOneHop(40);
        emit log_named_uint("BASELINE tick (one hop), M = 3, max", mx);
        assertLe(mx, TICK_GAS_CAP);
    }

    /* ---------------------------------------------------- events ---------------------------------------------------- */

    function test_gas_eventPaths() public {
        _deploy(FR.MODE_MODEL, H, true);
        fr.setSlot(3, I.SlotConfig(1, makeAddr("Morpho"), keccak256("main"), keccak256("pub"), ownAdapter, true));
        _runSplit(H + 4);
        _tick();
        _hopB(nextTick - 1);
        uint256 first = _borrow(0, 10e18); // x from the ring, Market.x written cold
        uint256 second = _borrow(0, 10e18);
        uint256 supply = _supply(1, 10e18, makeAddr("lender"));
        uint256 withdraw = _withdraw(1, 5e18, makeAddr("lender"));
        uint256 repay = _repay(2, 1e18);
        uint256 own = _supply(1, 10e18, ownAdapter);
        uint256 aave = _aave(aaveLr + 1e23, aaveVbr);
        address mo = makeAddr("Morpho");
        uint256 accrue = _deliver(_rec(1, mo, FR.MORPHO_ACCRUE, uint256(keccak256("main")), 0, 0, abi.encode(0, 1e15, 0)));
        _deliver(_rec(1, mo, FR.MORPHO_SUPPLY, uint256(keccak256("main")), 0, 0, abi.encode(1000e18, 1)));
        _deliver(_rec(1, mo, FR.MORPHO_BORROW, uint256(keccak256("main")), 0, 0, abi.encode(address(1), 800e18, 1)));
        uint256 liq = _deliver(
            _rec(1, mo, FR.MORPHO_LIQUIDATE, uint256(keccak256("main")), 0, 0, abi.encode(10e18, 1, 1, 1e18, 1))
        );
        uint256 dup = _deliver(_rec(BASE_SEPOLIA, driver, 0, 0, 0, 0, "")); // unrouted
        emit log_named_uint("Morpho event, first after a tick (x from the ring)", first);
        emit log_named_uint("Morpho event (Borrow)", second);
        emit log_named_uint("Morpho event (Supply)", supply);
        emit log_named_uint("Morpho event (Withdraw)", withdraw);
        emit log_named_uint("Morpho event (Repay)", repay);
        emit log_named_uint("Morpho event (Liquidate)", liq);
        emit log_named_uint("own adapter Supply (mirror only)", own);
        emit log_named_uint("AccrueInterest (mirror only)", accrue);
        emit log_named_uint("Aave ReserveDataUpdated", aave);
        emit log_named_uint("unrouted log", dup);
        uint256[8] memory all = [first, second, supply, withdraw, repay, liq, own, accrue];
        for (uint256 i; i < all.length; ++i) {
            assertLe(all[i], 100_000);
        }
        assertLe(aave, 40_000);
    }

    function test_gas_ackAndPoke() public {
        _deploy(FR.MODE_BASELINE, H, false);
        ReallocationReactive rr = new ReallocationReactive(FR.CRON1000, 1);
        address alloc = makeAddr("allocator-B");
        address vault = makeAddr("vault-B");
        rr.setAllocator(BASE_SEPOLIA, alloc);
        rr.addVault(
            BASE_SEPOLIA,
            vault,
            ReallocationReactive.VaultParams({
                minGapBlocks: 665,
                ackTimeoutBlocks: 1847,
                heartbeatBlocks: 15_956,
                maxAttempts: 3,
                callbackGasLimit: 3_000_000,
                minFlowAssets: 0.5e18
            })
        );
        rr.transferOwnership(address(fr));
        fr.setRR(address(rr), BASE_SEPOLIA, vault, alloc);
        fr.acceptRrOwnership();
        _tick();
        _tick(); // a material publish (BASELINE, q90 from nothing)
        Pub memory p = _pub();
        assertGt(p.pending & FR.P_MATERIAL, 0);
        uint256 ackPoke = _ack(uint64(p.inFlight), FR.ACK_STORED);
        (, ReallocationReactive.VaultState memory s,) = rr.vaultInfo(BASE_SEPOLIA, vault);
        assertGt(s.inFlight, 0, "poked");
        // A plain ack (nothing material).
        _tick();
        p = _pub();
        uint256 lateTick;
        while (p.inFlight == 0 && lateTick++ < 10) {
            _tick();
            p = _pub();
        }
        uint256 plain = _ack(uint64(p.inFlight), 2); // a Stale ack: never pokes
        emit log_named_uint("ForecastAck + synchronous RR poke (RR requests its callback)", ackPoke);
        emit log_named_uint("ForecastAck without a poke", plain);
        assertLe(ackPoke, 150_000);
        assertLe(plain, 40_000);
    }

    /* ---------------------------------------------------- cron (FR-MAIN) -------------------------------------------- */

    function test_gas_cronClock_splitTick() public {
        _deploy(FR.MODE_MODEL, H, true);
        fr.setClock(FR.CLOCK_CRON, 0, address(0), FR.CRON100);
        fr.resetSlots();
        // FR-MAIN initialises its mirrors from initState (no TapeTick truth).
        I.InitState memory st;
        (st.w, st.f, st.v) = fr.weights();
        for (uint256 m; m < 3; ++m) {
            st.tsa[m] = uint128(tsa[m]);
            st.tba[m] = uint128(tba[m]);
        }
        fr.initState(keccak256(abi.encode(st)), st);
        uint256 maxA;
        uint256 maxB;
        for (uint256 i; i < H + 30; ++i) {
            _randomFlows(i, 3);
            vm.roll(vm.getBlockNumber() + 100);
            vm.warp(vm.getBlockTimestamp() + 81);
            uint256 a = _deliver(_rec(LASNA, FR.CRON_EMITTER, FR.CRON100, vm.getBlockNumber(), 0, 0, ""));
            uint256 t = _core().lastTick;
            uint256 b = _hopB(uint64(t));
            if (_publishDue()) _hopC(uint64(t));
            _ackInFlight();
            if (i > H + 2) {
                if (a > maxA) maxA = a;
                if (b > maxB) maxB = b;
            }
        }
        emit log_named_uint("Cron100 hop A (FR-MAIN), max", maxA);
        emit log_named_uint("Cron100 hop B (FR-MAIN), max", maxB);
        assertLe(maxA, HOP_GAS_CAP);
        assertLe(maxB, HOP_GAS_CAP);
    }
}

import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";

/// @dev Deploys a two-slot FR-LAB instance (for the M = 2 one-hop gate).
contract ForesightReactiveTwoSlots {
    function deploy(
        I.Deployment memory d,
        address driver,
        bytes32[3] memory ids,
        bytes32[3] memory pubIds,
        address ownAdapter,
        address store,
        address weth,
        bytes32 tapeId
    ) external returns (ForesightReactive fr) {
        fr = new ForesightReactive(d);
        for (uint8 i; i < 2; ++i) {
            fr.setSlot(i, I.SlotConfig(84_532, driver, ids[i], pubIds[i], ownAdapter, false));
        }
        fr.setClock(FR.CLOCK_TAPE, 84_532, driver, uint256(tapeId));
        fr.setStore(84_532, store, 600_000, 20, 900);
        fr.setAave(84_532, driver, weth, 1500);
        fr.transferOwnership(msg.sender);
    }
}
