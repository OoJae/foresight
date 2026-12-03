// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Gas of every react() path at M = 3 markets and H = 8 (spec-v1.2 9.1, every row asserted), with the v1.2
/// default configuration (ForesightDefaults). Each delivery is its own transaction (forge isolation), so storage and
/// libraries start cold as in production; `_deliver` subtracts the transaction's intrinsic and calldata gas, which the
/// network pays outside react().
/// Gates (spec-v1.2 9.1): every split hop <= 300,000 (hop A max with the gate open, hop A after a missing tick, hop B
/// without and with a publish, the opening hop B, the downgrade hop Bs with their windDown (integrity after a lost
/// tick; coverage at a block close, also against the 285,000 target), hop C, the Cron100 hops); the
/// first learning hop C < 760,000; FR-BASE (gated) and FR-E one-hop ticks <= 456,000; the one-hop MODEL tick at M = 3
/// < 760,000 (tests only); ForecastAck + RR poke <= 150,000, a plain ack <= 40,000; a Morpho event <= 100,000, an Aave
/// update <= 40,000. Targets, asserted as well: hop A <= 290,000 and hop B <= 285,000 (with and without a publish,
/// and on the opening tick). The one-hop MODEL tick at M = 2 (the second O2 fallback, J10) is measured and reported,
/// and asserted against 456,000 while it holds. Steady state excludes the one-time warm-up writes of a fresh instance
/// (the first scoring hop B writes every theta word from zero; the first learning hop C most weight lanes), reported
/// separately.
contract GasTest is FRTestBase {
    uint8 internal constant H = 8;
    uint256 internal constant HOP_A_TARGET = 290_000;
    uint256 internal constant HOP_B_TARGET = 285_000;

    struct Max {
        uint256 a;
        uint256 bQuiet; // hop B without a publish
        uint256 bPub; // hop B with a publish
        uint256 bBlock; // hop B completing a 64-label block
        uint256 c;
        uint256 firstB; // the first scoring hop B (one-time zero-to-non-zero writes)
        uint256 firstC; // the first learning hop C (one-time zero-to-non-zero writes)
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
            uint256 labelsBefore = fr.scores().nLabels;
            uint256 epochBefore = _pub().epoch;
            uint256 a = _tick();
            uint64 t = nextTick - 1;
            uint256 b = _hopB(t);
            bool published = _pub().epoch != epochBefore;
            bool scored = fr.scores().nLabels != labelsBefore;
            uint256 c = _learnDue(t) ? _hopC(t) : 0;
            _ackInFlight();
            if (a > mx.a) mx.a = a;
            if (scored && mx.firstB == 0) {
                mx.firstB = b;
                mx.firstC = c;
                continue;
            }
            if (published) {
                if (b > mx.bPub) mx.bPub = b;
            } else if (b > mx.bQuiet) {
                mx.bQuiet = b;
            }
            if (fr.scores().blocksDone != blocksBefore && b > mx.bBlock) mx.bBlock = b;
            if (c > mx.c) mx.c = c;
        }
    }

    /// Tier parameters that open CALIBRATED as soon as 8 blocks are complete (test only).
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

    /// The harness method of `_deliver` (raw gasleft difference of a top-level call, minus the transaction's intrinsic
    /// and calldata gas) on a react() that does nothing, with a tick-sized record: the residual is the call overhead
    /// the method still counts (cold account access, ABI decoding of the record), small next to every gate. If forge
    /// stopped isolating top-level calls the raw measurement would fall below the intrinsic gas and this test fails.
    function test_gas_harnessCalibration() public {
        _deploy(FR.MODE_MODEL, H, true);
        EmptyReact e = new EmptyReact();
        IReactive.LogRecord memory r = _tickRec(0);
        bytes memory cd = abi.encodeCall(IReactive.react, (r));
        uint256 g = gasleft();
        e.react(r);
        uint256 raw = g - gasleft();
        uint256 intrinsic = _intrinsic(cd);
        emit log_named_uint("raw gas of an empty react() with a TapeTick record", raw);
        emit log_named_uint("intrinsic + calldata gas subtracted by _deliver", intrinsic);
        assertGe(raw, intrinsic, "top-level calls are isolated: the raw figure includes the transaction's own gas");
        emit log_named_uint("residual counted by the method", raw - intrinsic);
        assertLe(raw - intrinsic, 5000, "the residual is small next to every gate");
    }

    /* --------------------------------------------------- split tick ------------------------------------------------- */

    function test_gas_splitTick_M3_H8() public {
        _deploy(FR.MODE_MODEL, H, true);
        Max memory mx = _runSplit(90);
        emit log_named_uint("hop A (close, step, commit, mix, Committed), max", mx.a);
        emit log_named_uint("hop B (mature, FROZEN, score, Hedge, tier, publish decision), no publish, max", mx.bQuiet);
        emit log_named_uint("hop B with a (status) publish, max", mx.bPub);
        emit log_named_uint("hop B completing a 64-label block, max", mx.bBlock);
        emit log_named_uint("hop C (learn W and V, wHash, TrainStep), max", mx.c);
        emit log_named_uint("first scoring hop B (one-time theta-word writes)", mx.firstB);
        emit log_named_uint("first learning hop C (one-time weight-lane writes)", mx.firstC);
        emit log_named_uint("target hop A", HOP_A_TARGET);
        emit log_named_uint("target hop B", HOP_B_TARGET);
        assertGt(mx.bBlock, 0, "a block completed");
        assertGt(mx.bPub, 0, "a publish happened in hop B");
        assertGt(mx.c, 0, "hop C ran");
        assertLe(mx.a, HOP_GAS_CAP, "hop A");
        assertLe(mx.bQuiet, HOP_GAS_CAP, "hop B");
        assertLe(mx.bPub, HOP_GAS_CAP, "hop B with a publish");
        assertLe(mx.c, HOP_GAS_CAP, "hop C");
        assertLe(mx.a, HOP_A_TARGET, "hop A target");
        assertLe(mx.bQuiet, HOP_B_TARGET, "hop B target");
        assertLe(mx.bPub, HOP_B_TARGET, "hop B with a publish, target");
        assertLe(mx.bBlock, HOP_B_TARGET, "hop B completing a block, target");
        assertLt(mx.firstB, 760_000, "the first scoring hop fits a reactive transaction");
        assertLt(mx.firstC, 760_000, "the first learning hop fits a reactive transaction");
    }

    /// The rare paths: the opening hop B (tier change + its publish in the same hop), hop A with the gate open, hop A
    /// after a missing tick (strike), and the two downgrade hop Bs with their windDown publish: the coverage downgrade
    /// at a block close (3 labels, closeBlock, TierChanged, windDown) and the integrity downgrade after a lost tick.
    function test_gas_splitTick_tierChangeAndWindDown() public {
        _deploy(FR.MODE_MODEL, H, true);
        fr.setTierParams(_permissive());
        _tick();
        uint256 bOpen;
        for (uint256 i; i < 260 && fr.tier().tier == FR.TIER_CLOSED; ++i) {
            _labTick(i);
            _tick();
            uint64 t = nextTick - 1;
            bOpen = _hopB(t);
            if (_learnDue(t)) _hopC(t);
            _ackInFlight();
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED);
        // Open-gate steady state: heartbeats and 2 pp triggers.
        uint256 aOpen;
        uint256 bOpenMax;
        for (uint256 i; i < 12; ++i) {
            _labTick(1000 + i);
            uint256 a = _tick();
            if (a > aOpen) aOpen = a;
            uint64 t = nextTick - 1;
            uint256 b = _hopB(t);
            if (b > bOpenMax) bOpenMax = b;
            if (_learnDue(t)) _hopC(t);
            _ackInFlight();
        }
        // A coverage downgrade at a block close (the costlier downgrade path: 3 labels, closeBlock, the tier change,
        // TierChanged and the windDown publish, all in one hop B): a stay band the window coverage cannot meet takes
        // effect at the next block close.
        I.TierParams memory tight = _permissive();
        tight.covOpenHiQ24 = 0;
        tight.covCloseHiQ24 = 0; // bands [0, 0]: any coverage above 0 is out
        fr.setTierParams(tight);
        uint256 bCov;
        bool covWind;
        for (uint256 i; i < 40 && fr.tier().tier == FR.TIER_CALIBRATED; ++i) {
            _labTick(1100 + i);
            uint256 blocksBefore = fr.scores().blocksDone;
            uint256 labelsBefore = fr.scores().nLabels;
            _tick();
            uint64 t = nextTick - 1;
            uint256 b = _hopB(t);
            if (fr.tier().tier == FR.TIER_CLOSED) {
                bCov = b;
                assertEq(fr.scores().blocksDone, blocksBefore + 1, "the downgrade came with a block close");
                assertEq(fr.scores().nLabels, labelsBefore + 3, "three labels scored in that hop");
                assertEq(fr.tier().reason, FR.R_MISCALIBRATED);
                covWind = _pub().pending & FR.P_WIND_SENT != 0;
            }
            if (_learnDue(t)) _hopC(t);
            _ackInFlight();
        }
        assertEq(fr.tier().tier, FR.TIER_CLOSED, "coverage downgrade");
        assertTrue(covWind, "its windDown was published in the same hop B");
        // Reopen at the next block close under the permissive bands, for the integrity path below.
        fr.setTierParams(_permissive());
        for (uint256 i; i < 40 && fr.tier().tier == FR.TIER_CLOSED; ++i) {
            _labTick(1200 + i);
            _tick();
            uint64 t = nextTick - 1;
            _hopB(t);
            if (_learnDue(t)) _hopC(t);
            _ackInFlight();
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "reopened");
        for (uint256 i; i < 4; ++i) {
            _labTick(1300 + i);
            _tick();
            uint64 t = nextTick - 1;
            _hopB(t);
            if (_learnDue(t)) _hopC(t);
            _ackInFlight();
        }

        ++nextTick; // a lost tick: integrity strike -> downgrade in hop B, windDown published there
        uint256 aGap = _tick();
        uint64 tg = nextTick - 1;
        uint256 bDown = _hopB(tg);
        uint256 cDown = _learnDue(tg) ? _hopC(tg) : 0;
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        emit log_named_uint("hop B with the tier change (CLOSED -> CALIBRATED) and its publish", bOpen);
        emit log_named_uint("hop A with the gate open, max", aOpen);
        emit log_named_uint("hop B with the gate open (delta / heartbeat publishes), max", bOpenMax);
        emit log_named_uint("hop A after a missing tick (strike)", aGap);
        emit log_named_uint("hop B with the downgrade (integrity, gap) and its windDown publish", bDown);
        emit log_named_uint("hop B with a coverage downgrade at a block close (3 labels) and its windDown", bCov);
        emit log_named_uint("hop C after the downgrade", cDown);
        assertLe(bOpen, HOP_GAS_CAP);
        assertLe(aOpen, HOP_GAS_CAP);
        assertLe(bOpenMax, HOP_GAS_CAP);
        assertLe(aGap, HOP_GAS_CAP);
        assertLe(bDown, HOP_GAS_CAP);
        assertLe(bCov, HOP_GAS_CAP);
        assertLe(bCov, HOP_B_TARGET, "the coverage downgrade at a block close, target");
        assertLe(cDown, HOP_GAS_CAP);
        assertLe(aOpen, HOP_A_TARGET, "hop A max (gate open), target");
        assertLe(bOpen, HOP_B_TARGET, "the opening hop B with its publish, target");
        assertLe(bOpenMax, HOP_B_TARGET, "hop B with a publish (gate open), target");
    }

    /* ---------------------------------------------------- one hop --------------------------------------------------- */

    function _maxOneHop(uint256 n) internal returns (uint256 mx) {
        _tick();
        for (uint256 i; i < n; ++i) {
            _labTick(i);
            uint256 g = _tick();
            _ackInFlight();
            if (nextTick > H + 3 && g > mx) mx = g;
        }
    }

    /// One hop at M = 3 (tests only): above the 456k gate; it still fits a reactive transaction.
    function test_gas_oneHopTick_M3_H8() public {
        _deploy(FR.MODE_MODEL, H, false);
        uint256 mx = _maxOneHop(60);
        emit log_named_uint("one-hop MODEL tick, M = 3, max", mx);
        assertLt(mx, 760_000, "fits a reactive transaction");
    }

    /// One hop at M = 2 (spec-v1.2 9.1: "report (<= 456,000 if supported)", estimated ~427k; the second O2 fallback,
    /// J10): the steady-state max, the opening tick (a block close, the tier change and its publish in one reaction;
    /// permissive gate) and the gate-open ticks after it. Measured 2026-12-03 before D43: steady 435,142 and gate open
    /// 440,748 (asserted <= 456,000); the opening tick 457,495, 1,495 over 456,000. After D43 (same fixture, a different
    /// trajectory: lanes may now exceed 1): steady 435,193, gate open 444,366, opening tick 461,273 (5,273 over). After
    /// D44 (the same fixture; the scored losses, hence the Hedge weights and the e-process bets, are the store value's,
    /// so the trajectory moves again): steady 435,417, gate open 442,157, opening tick 459,031 (3,031 over). The
    /// opening tick is asserted only against the 760,000 that reach react() and reported (not tuned).
    function test_gas_oneHopTick_M2_H8_report() public {
        _deploy(FR.MODE_MODEL, H, false);
        _deactivateSlot2();
        uint256 mx = _maxOneHop(60);
        fr.setTierParams(_permissive());
        uint256 open;
        for (uint256 i; i < 400 && fr.tier().tier == FR.TIER_CLOSED; ++i) {
            _labTick(3000 + i);
            open = _tick();
            _ackInFlight();
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED);
        uint256 openMax;
        for (uint256 i; i < 12; ++i) {
            _labTick(4000 + i);
            uint256 g = _tick();
            _ackInFlight();
            if (g > openMax) openMax = g;
        }
        emit log_named_uint("one-hop MODEL tick, M = 2, steady max (report; 456,000 if supported)", mx);
        emit log_named_uint("one-hop MODEL tick, M = 2, opening tick (tier change + publish)", open);
        emit log_named_uint("one-hop MODEL tick, M = 2, gate open (publishes), max", openMax);
        emit log_named_uint("456,000 gate (60% of 760,000)", TICK_GAS_CAP);
        assertLe(mx, TICK_GAS_CAP, "steady state within 456,000");
        assertLe(openMax, TICK_GAS_CAP, "gate-open ticks within 456,000");
        assertLt(open, 760_000, "the opening tick fits a reactive transaction (reported against 456,000)");
    }

    function _deactivateSlot2() internal {
        // A fresh instance with two slots.
        fr = new ForesightReactiveTwoSlots()
            .deploy(_deployment(FR.MODE_MODEL, H), driver, ids, pubIds, ownAdapter, store, weth, TAPE_ID);
        fr.acceptOwnership();
        vm.deal(address(fr), 10 ether);
        nextTick = 0;
    }

    /// FR-BASE (arm D): BASELINE one hop with the gate (spec-v1.2 6); the opening tick (permissive gate) included.
    function test_gas_baselineTick_gated_M3() public {
        _deploy(FR.MODE_BASELINE, H, false);
        uint256 mx = _maxOneHop(40);
        fr.setTierParams(_permissive());
        uint256 open;
        for (uint256 i; i < 260 && fr.tier().tier == FR.TIER_CLOSED; ++i) {
            _labTick(2000 + i);
            open = _tick();
            _ackInFlight();
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "D's gate opens by the same rule");
        emit log_named_uint("FR-BASE tick (one hop, gated), M = 3, max", mx);
        emit log_named_uint("FR-BASE opening tick (one hop, tier change + publish)", open);
        assertLe(mx, TICK_GAS_CAP);
        assertLe(open, TICK_GAS_CAP);
    }

    /// FR-E (arm E): TRIGGER one hop (no e-process, no evaluate).
    function test_gas_triggerTick_M3() public {
        _deploy(FR.MODE_TRIGGER, H, false);
        uint256 mx = _maxOneHop(40);
        emit log_named_uint("FR-E tick (TRIGGER, one hop), M = 3, max", mx);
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
        uint256 accrue =
            _deliver(_rec(1, mo, FR.MORPHO_ACCRUE, uint256(keccak256("main")), 0, 0, abi.encode(0, 1e15, 0)));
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
        _deploy(FR.MODE_TRIGGER, H, false);
        ReallocationReactive rr = new ReallocationReactive(FR.CRON1000, 1);
        address alloc = makeAddr("allocator-E");
        address vault = makeAddr("vault-E");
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
        _tick(); // a material publish (TRIGGER, q90 moved from nothing)
        Pub memory p = _pub();
        assertGt(p.pending & FR.P_MATERIAL, 0);
        uint256 ackPoke = _ack(uint64(p.inFlight), FR.ACK_STORED);
        (, ReallocationReactive.VaultState memory s,) = rr.vaultInfo(BASE_SEPOLIA, vault);
        assertGt(s.inFlight, 0, "poked");
        // A plain ack (nothing material).
        _tick();
        p = _pub();
        uint256 lateTick;
        while (p.inFlight == 0 && lateTick++ < 40) {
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
        uint256 maxC;
        for (uint256 i; i < H + 30; ++i) {
            _randomFlows(i, 3);
            vm.roll(vm.getBlockNumber() + 100);
            vm.warp(vm.getBlockTimestamp() + 81);
            uint256 a = _deliver(_rec(LASNA, FR.CRON_EMITTER, FR.CRON100, vm.getBlockNumber(), 0, 0, ""));
            uint64 t = uint64(_core().lastTick);
            uint256 b = _hopB(t);
            uint256 c = _learnDue(t) ? _hopC(t) : 0;
            _ackInFlight();
            if (i > H + 3) {
                if (a > maxA) maxA = a;
                if (b > maxB) maxB = b;
                if (c > maxC) maxC = c;
            }
        }
        emit log_named_uint("Cron100 hop A (FR-MAIN), max", maxA);
        emit log_named_uint("Cron100 hop B (FR-MAIN), max", maxB);
        emit log_named_uint("Cron100 hop C (FR-MAIN), max", maxC);
        assertLe(maxA, HOP_GAS_CAP);
        assertLe(maxB, HOP_GAS_CAP);
        assertLe(maxC, HOP_GAS_CAP);
    }
}

import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";

/// @dev A react() that does nothing (the harness calibration).
contract EmptyReact {
    function react(IReactive.LogRecord calldata) external { }
}

/// @dev Deploys a two-slot FR-LAB instance (for the M = 2 one-hop measurement).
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
