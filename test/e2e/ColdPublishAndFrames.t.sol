// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { console2 } from "forge-std/console2.sol";
import { OmniConstants } from "reactive-test-lib/OmniConstants.sol";
import { CallbackProxy } from "@system/omni/CallbackProxy.sol";

import { IForecastStore } from "../../src/interfaces/IForecastStore.sol";
import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { Frame, SrcLog } from "../../src/lab/TapeTypes.sol";

import { LabStack } from "./helpers/LabStack.sol";

/// @notice Two delivery-level properties, end to end on reactive-test-lib (omni branch):
/// - a **cold** `setForecast`, captured from FR's real CallbackRequest and delivered by hand as the validator would, in
///   a transaction of exactly the 600k callback gas limit, through a callback proxy with the live Base parameters
///   (extraGas 80k, maxChargeGas 50k, coefficient 1.1), with every account cooled and Base-like fees, the store paying
///   its own callback;
/// - **same-block multi-log frames**: several mainnet transactions with several logs each, replayed in one Base block,
///   all reach every FR instance and their mirrors equal the driver's.
///
/// v1.2 (spec-v1.2 D12, 4.1, 6): FR-BASE is gated like FR-LAB, so its first forecast is a CLOSED status publish that
/// never pokes. The poke path is tested on FR-E (TRIGGER, slot 1 = arm E), whose first forecast is material (a move
/// from no publish) whatever the tier: the same 3-id setForecast through the same store, then ack and poke.
contract ColdPublishAndFramesTest is LabStack {
    function setUp() public {
        StackConfig memory c = _handConfig(false, 0, false);
        c.armE = true;
        _deployStack(c);
        _openHand();
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                          COLD setForecast, 600k                                            */
    /* ---------------------------------------------------------------------------------------------------------- */

    function test_coldSetForecast_atLiveProxyParameters_landsWithin600k() public {
        CallbackProxy p = CallbackProxy(payable(proxy));
        assertEq(p._extraGas(), 80_000, "live extraGas");
        assertEq(p._maxChargeGas(), 50_000, "live maxChargeGas");
        assertEq(p._gasPriceCoeffPer1000(), 1_100, "live coefficient 1.1");

        // The first publish of each FR, captured at the system contract and held back from delivery.
        _env.contractRegistered[address(store)] = false;
        _handTick();
        _env.contractRegistered[address(store)] = true;
        (uint64[] memory limits, bytes[] memory payloads) = _capturedCallbacks(address(store));
        assertEq(payloads.length, 3, "FR-LAB's and FR-BASE's status publishes, FR-E's first (material) forecast");
        for (uint256 i; i < payloads.length; ++i) {
            assertEq(limits[i], PUBLISH_GAS, "requested at the 600k publish gas limit");
        }
        bytes memory payload = _payloadOf(payloads, address(frE));
        assertTrue(_pub(frE).pending & FR.P_MATERIAL != 0, "FR-E's first forecast is material");

        // Base-like fees; every account the delivery touches is cold, as in a fresh transaction.
        vm.fee(0.005 gwei);
        vm.txGasPrice(0.006 gwei);
        _cool();
        uint256 storeBalance = address(store).balance;
        (bool ok, uint256 txGas) = _deliverByHand(address(store), payload, PUBLISH_GAS);
        assertTrue(ok);
        (IForecastStore.SourceState memory h, uint64[] memory q) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertEq(h.epoch, 1, "the cold publish landed");
        assertEq(q.length, 3);
        assertLt(txGas, PUBLISH_GAS, "within the callback gas limit");
        assertEq(p.debt(address(store)), 0, "the store paid for its callback");
        assertLt(address(store).balance, storeBalance);
        console2.log("cold setForecast (3 ids) through the live-parameter proxy, tx gas:", txGas);

        // The ack flows back into the loop: FR-E clears its publish and pokes RR-E.
        _settle();
        _assertEmitted(address(frE), I.AckReceived.selector);
        _assertEmitted(address(frE), I.RRPoked.selector);
        assertEq(_pub(frE).inFlight, 0);
    }

    /// Below the limit the proxy keeps back (extraGas + maxChargeGas = 130k) plus the store's need, the callback fails
    /// inside the proxy (CallbackFailure), nothing is stored, and FR's timeout and resend take over.
    function test_coldSetForecast_tooLittleGas_failsCleanly_andTheResendLands() public {
        _env.contractRegistered[address(store)] = false;
        _handTick();
        _env.contractRegistered[address(store)] = true;
        (, bytes[] memory payloads) = _capturedCallbacks(address(store));
        bytes memory payload = _payloadOf(payloads, address(frE));
        _cool();
        (bool ok,) = _deliverByHand(address(store), payload, 200_000);
        assertTrue(ok, "the proxy swallows the failure");
        (IForecastStore.SourceState memory h,) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertEq(h.epoch, 0, "nothing stored");
        _settle();
        _assertNotEmitted(address(store), TOPIC_FORECAST_ACK);

        _handTick(); // timeout and resend under epoch 2, delivered by the network
        (h,) = store.getMany(address(frE), _cloneIds(ARM_E));
        assertEq(h.epoch, 2);
    }

    function _payloadOf(bytes[] memory payloads, address rc) internal pure returns (bytes memory) {
        for (uint256 i; i < payloads.length; ++i) {
            if (_arg0(payloads[i]) == rc) return payloads[i];
        }
        revert("no captured publish");
    }

    function _cool() internal {
        vm.cool(proxy);
        vm.cool(address(uint160(uint256(vm.load(proxy, 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc)))));
        vm.cool(address(store));
        vm.cool(address(morpho));
        vm.cool(OmniConstants.CALLBACK_SENDER);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                       SAME-BLOCK MULTI-LOG FRAMES                                          */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev Two mainnet transactions in the same block, with four and two logs: one TapeDriver call, one Base block.
    function _burst() internal returns (uint256 nLogs) {
        bytes32[3] memory ids = _handIds();
        SrcLog[] memory a = new SrcLog[](4);
        a[0] = _borrowLog(0, ids[0], 5e18);
        a[1] = _supplyLog(1, ids[1], 10e18);
        a[2] = _withdrawLog(2, ids[2], 3e18);
        a[3] = _rduLog(3, 0.025e27, 0.03e27);
        SrcLog[] memory b = new SrcLog[](2);
        b[0] = _repayLog(4, ids[0], 2e18);
        b[1] = _borrowLog(5, ids[2], 4e18);
        uint64 time = HAND_T0 + 80 * (nextTickNo - 1) + 20;
        Frame[] memory fs = new Frame[](2);
        fs[0] = _frame(nextSeq++, time, a);
        fs[1] = _frame(nextSeq++, time, b);
        _step(fs, _noTicks(), time);
        nLogs = 6;
    }

    function test_sameBlockMultiLogFrames_everyLogReachesBothFRs() public {
        _handTick();
        uint256 n = _burst();
        assertEq(driver.logCount(), n, "every log replayed");
        _assertMirrorsMatchDriver(frLab);
        _assertMirrorsMatchDriver(frBase);
        _assertMirrorsMatchDriver(frE);
        assertGt(frLab.aave().uaCur, 0, "the Aave update in the same transaction was routed too");
        _assertNotEmitted(address(frLab), I.ReactFailed.selector);

        _handTick();
        _assertNotEmitted(address(frLab), I.MirrorDrift.selector);
        _assertNotEmitted(address(frBase), I.MirrorDrift.selector);
        _assertNotEmitted(address(frE), I.MirrorDrift.selector);
        _assertNotEmitted(address(frLab), I.IntegrityStrike.selector);
    }

    /// Why both FRs run with F_SYNTH_INDEX on reactive-test-lib: it delivers logIndex, blockHash and txHash as 0, so
    /// without the flag every log after the first in a block looks like a duplicate to the dedup cursor and is
    /// dropped. The next TapeTick's truth exposes the gap (MirrorDrift, an integrity strike) and resyncs the mirror:
    /// the integrity path works, and the upstream fix (a per-log index and hash) is what removes the need for the flag.
    function test_sameBlockFrames_withoutSynthIndex_laterLogsAreDropped_andTheTickCatchesIt() public {
        frLab.setFlags(FR.F_SPLIT); // FR-LAB without the synthetic index; FR-BASE and FR-E keep it
        _handTick();
        _burst();
        (uint256 tsa,) = driver.mirror(1);
        assertTrue(frLab.slotState(1).tsa != tsa, "FR-LAB dropped the later logs of the block");
        _assertMirrorsMatchDriver(frBase);

        _handTick();
        _assertEmitted(address(frLab), I.MirrorDrift.selector);
        _assertEmitted(address(frLab), I.IntegrityStrike.selector);
        _assertNotEmitted(address(frBase), I.MirrorDrift.selector);
        _assertMirrorsMatchDriver(frLab); // resynced from the truth
    }

    function _assertMirrorsMatchDriver(ForesightReactive fr) internal view {
        for (uint8 i; i < 3; ++i) {
            (uint256 tsa, uint256 tba) = driver.mirror(i);
            I.SlotView memory v = fr.slotState(i);
            assertEq(v.tsa, tsa, "tsa");
            assertEq(v.tba, tba, "tba");
        }
    }
}
