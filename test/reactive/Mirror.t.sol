// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IReactive } from "@reactive/src/interfaces/IReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice Morpho decoding, the mirror rules, the self-influence guard and the per-event reservoir step (spec 4.1, 5.2).
contract MirrorTest is FRTestBase {
    address internal morpho = makeAddr("Morpho");
    bytes32 internal constant MAIN_ID = keccak256("mainnet market");

    function setUp() public {
        _deploy(FR.MODE_MODEL, 12, false);
        // A mainnet-style slot (Morpho emitter, AccrueInterest subscribed), initialised by the next tick.
        fr.setSlot(3, I.SlotConfig(1, morpho, MAIN_ID, keccak256("pub"), ownAdapter, true));
        _tick();
    }

    function _main(uint256 t0, uint256 t2, uint256 t3, bytes memory data) internal returns (uint256) {
        return _deliver(_rec(1, morpho, t0, uint256(MAIN_ID), t2, t3, data));
    }

    function _totals() internal view returns (uint256, uint256) {
        I.SlotView memory v = fr.slotState(3);
        return (v.tsa, v.tba);
    }

    /* ------------------------------------------------ mirror rules ------------------------------------------------ */

    function test_mirror_supplyWithdrawBorrowRepay_decodeTheRightWords() public {
        address caller = makeAddr("caller");
        _main(FR.MORPHO_SUPPLY, uint160(caller), uint160(caller), abi.encode(uint256(1000e18), uint256(999e18)));
        // Withdraw and Borrow: the non-indexed caller is word 0, the assets word 1.
        _main(FR.MORPHO_WITHDRAW, uint160(caller), uint160(caller), abi.encode(caller, uint256(100e18), uint256(99e18)));
        _main(FR.MORPHO_BORROW, uint160(caller), uint160(caller), abi.encode(caller, uint256(600e18), uint256(599e18)));
        _main(FR.MORPHO_REPAY, uint160(caller), uint160(caller), abi.encode(uint256(50e18), uint256(49e18)));
        (uint256 tsa, uint256 tba) = _totals();
        assertEq(tsa, 900e18);
        assertEq(tba, 550e18);
    }

    function test_mirror_accrueAddsInterestToBoth() public {
        _main(FR.MORPHO_SUPPLY, 0, 0, abi.encode(uint256(1000e18), uint256(0)));
        _main(FR.MORPHO_BORROW, 0, 0, abi.encode(address(0), uint256(800e18), uint256(0)));
        // AccrueInterest(id, prevBorrowRate, interest, feeShares): interest is word 1.
        _main(FR.MORPHO_ACCRUE, 0, 0, abi.encode(uint256(123), uint256(7e18), uint256(1)));
        (uint256 tsa, uint256 tba) = _totals();
        assertEq(tsa, 1007e18);
        assertEq(tba, 807e18);
    }

    function test_mirror_liquidateRepaidThenBadDebt() public {
        _main(FR.MORPHO_SUPPLY, 0, 0, abi.encode(uint256(1000e18), uint256(0)));
        _main(FR.MORPHO_BORROW, 0, 0, abi.encode(address(0), uint256(800e18), uint256(0)));
        // Liquidate(repaidAssets, repaidShares, seizedAssets, badDebtAssets, badDebtShares).
        _main(FR.MORPHO_LIQUIDATE, 0, 0, abi.encode(uint256(300e18), uint256(1), uint256(2), uint256(20e18), uint256(3)));
        (uint256 tsa, uint256 tba) = _totals();
        assertEq(tba, 480e18, "800 - 300 repaid - 20 bad debt");
        assertEq(tsa, 980e18, "bad debt leaves supply too");
    }

    function test_mirror_floorsAtZero() public {
        _main(FR.MORPHO_SUPPLY, 0, 0, abi.encode(uint256(10e18), uint256(0)));
        _main(FR.MORPHO_REPAY, 0, 0, abi.encode(uint256(5e18), uint256(0)));
        _main(FR.MORPHO_WITHDRAW, 0, 0, abi.encode(address(0), uint256(50e18), uint256(0)));
        (uint256 tsa, uint256 tba) = _totals();
        assertEq(tsa, 0);
        assertEq(tba, 0);
    }

    function test_mirror_shortDataNeverReverts() public {
        _main(FR.MORPHO_SUPPLY, 0, 0, abi.encode(uint256(10e18), uint256(0)));
        (uint256 tsa0, uint256 tba0) = _totals();
        _main(FR.MORPHO_WITHDRAW, 0, 0, hex"00");
        _main(FR.MORPHO_BORROW, 0, 0, abi.encode(uint256(1)));
        _main(FR.MORPHO_LIQUIDATE, 0, 0, abi.encode(uint256(1), uint256(2)));
        _main(FR.MORPHO_ACCRUE, 0, 0, "");
        (uint256 tsa, uint256 tba) = _totals();
        assertEq(tsa, tsa0);
        assertEq(tba, tba0);
    }

    function test_mirror_saturatesAt2Pow104() public {
        _main(FR.MORPHO_SUPPLY, 0, 0, abi.encode(type(uint256).max, uint256(0)));
        _main(FR.MORPHO_SUPPLY, 0, 0, abi.encode(type(uint256).max, uint256(0)));
        (uint256 tsa,) = _totals();
        assertEq(tsa, (uint256(1) << 104) - 1);
    }

    /* ------------------------------------------- self-influence guard -------------------------------------------- */

    /// Our own adapter's Supply/Withdraw move the mirror and nothing else: no reservoir step, no flow features, no peak.
    function test_guard_ownAdapterFlowsOnlyMoveTheMirror() public {
        _supply(0, 100e18, makeAddr("lender")); // an exogenous event first, so x lives in Market.x
        I.SlotView memory before = fr.slotState(0);
        _supply(0, 500e18, ownAdapter);
        _withdraw(0, 200e18, ownAdapter);
        I.SlotView memory afterOwn = fr.slotState(0);
        assertEq(afterOwn.tsa, before.tsa + 300e18, "the mirror moved");
        assertEq(afterOwn.x[0], before.x[0], "no reservoir step");
        assertEq(afterOwn.x[1], before.x[1]);
        assertEq(afterOwn.flow, before.flow, "no flow features, no peak");
        assertTrue(afterOwn.ownDu != 0, "the own-flow tally is kept for du_ex");
        // The same flows from someone else step the reservoir and move the accumulators.
        _supply(0, 500e18, makeAddr("lender"));
        I.SlotView memory afterExo = fr.slotState(0);
        assertTrue(afterExo.x[0] != afterOwn.x[0] || afterExo.x[1] != afterOwn.x[1]);
        assertTrue(afterExo.flow != afterOwn.flow);
        // The tick removes our own flows from du_ex and resets the tally.
        _tick();
        assertEq(fr.slotState(0).ownDu, 0);
    }

    function test_guard_ownAdapterBorrowIsExogenous() public {
        // Only Supply/Withdraw can be our adapter's; a Borrow is always exogenous whoever the caller.
        I.SlotView memory before = fr.slotState(0);
        _deliver(
            _rec(
                BASE_SEPOLIA,
                driver,
                FR.MORPHO_BORROW,
                uint256(ids[0]),
                uint160(ownAdapter),
                uint160(ownAdapter),
                abi.encode(ownAdapter, uint256(1e18), uint256(1e18))
            )
        );
        assertTrue(fr.slotState(0).flow != before.flow);
    }

    /* ------------------------------------------- per-event reservoir step ----------------------------------------- */

    function test_event_stepsTheReservoirOncePerExogenousEvent() public {
        I.SlotView memory a = fr.slotState(1);
        _borrow(1, 10e18);
        I.SlotView memory b = fr.slotState(1);
        assertTrue(a.x[0] != b.x[0] || a.x[1] != b.x[1]);
        // AccrueInterest moves the mirror only.
        _main(FR.MORPHO_SUPPLY, 0, 0, abi.encode(uint256(1000e18), uint256(0)));
        I.SlotView memory c = fr.slotState(3);
        _main(FR.MORPHO_ACCRUE, 0, 0, abi.encode(uint256(0), uint256(1e18), uint256(0)));
        I.SlotView memory d = fr.slotState(3);
        assertEq(d.x[0], c.x[0]);
        assertEq(d.x[1], c.x[1]);
        assertEq(d.flow, c.flow);
    }

    function test_event_beforeTheFirstTickOnlyMovesTheMirror() public {
        fr.resetSlots();
        I.SlotView memory a = fr.slotState(0);
        _borrow(0, 10e18);
        I.SlotView memory b = fr.slotState(0);
        assertEq(b.tba, a.tba + 10e18);
        assertEq(b.x[0], 0);
        assertEq(b.flow, a.flow);
    }

    /// The first event after a tick reads x_T from the ring (the tick wrote it only there) and moves it to Market.x.
    function test_event_afterTickReadsTheCommittedState() public {
        _tick();
        I.SlotView memory v = fr.slotState(2);
        uint256[3] memory slot = fr.ring(2, _core().lastTick % _core().ringLen);
        assertEq(v.x[0], slot[0], "the current state is the committed x_T");
        assertEq(v.x[1], slot[1]);
        assertTrue((v.flow >> 208) & FR.X_IN_RING != 0);
        _borrow(2, 1e18);
        I.SlotView memory w = fr.slotState(2);
        assertEq((w.flow >> 208) & FR.X_IN_RING, 0, "moved back to Market.x");
        uint256[3] memory again = fr.ring(2, _core().lastTick % _core().ringLen);
        assertEq(again[0], slot[0], "the commitment is untouched");
        assertEq(again[1], slot[1]);
    }

    /// The cross flag (an earlier log of the same origin transaction touched another slot) changes the event input.
    function test_crossFlag_sameTransactionAcrossMarkets() public {
        ForesightReactive twin = _twin();
        bytes memory data = abi.encode(address(1), uint256(1e18), uint256(1e18));
        // Same transaction (same txHash), two markets: the second log carries the cross flag.
        IReactive.LogRecord memory a = _rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[0]), 1, 1, data);
        IReactive.LogRecord memory b = _rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[1]), 1, 1, data);
        b.txHash = a.txHash;
        b.blockNumber = a.blockNumber;
        b.blockHash = a.blockHash;
        b.logIndex = 1;
        _deliver(a);
        _deliver(b);
        // Same logs in separate transactions on an identical instance.
        IReactive.LogRecord memory b2 = b;
        b2.txHash = uint256(keccak256("another tx"));
        _deliverTo(twin, a);
        _deliverTo(twin, b2);
        assertTrue(fr.slotState(1).x[0] != twin.slotState(1).x[0] || fr.slotState(1).x[1] != twin.slotState(1).x[1]);
        assertEq(fr.slotState(0).x[0], twin.slotState(0).x[0], "the first log is not cross");
    }

    function _twin() internal returns (ForesightReactive t) {
        ForesightReactive saved = fr;
        t = new ForesightReactive(ForesightDefaults.deployment(FR.MODE_MODEL, 1));
        fr = t;
        for (uint8 i; i < 3; ++i) {
            fr.setSlot(i, I.SlotConfig(uint64(BASE_SEPOLIA), driver, ids[i], pubIds[i], ownAdapter, false));
        }
        fr.setClock(FR.CLOCK_TAPE, BASE_SEPOLIA, driver, uint256(TAPE_ID));
        fr.setAave(BASE_SEPOLIA, driver, weth, 1500);
        fr.setSlot(3, I.SlotConfig(1, morpho, MAIN_ID, keccak256("pub"), ownAdapter, true));
        vm.prank(SYS);
        fr.react(_tickRec(nextTick - 1));
        fr = saved;
    }
}
