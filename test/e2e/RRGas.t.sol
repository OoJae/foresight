// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { OmniConstants } from "reactive-test-lib/OmniConstants.sol";
import { ReactEngine } from "reactive-test-lib/ReactEngine.sol";
import { SubscriptionIndex } from "reactive-test-lib/SubscriptionIndex.sol";
import { SubscriptionStore } from "reactive-test-lib/ReactiveTypes.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";

import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { EqualizeUtilizationsStrategy } from "@team/strategies/EqualizeUtilizationsStrategy.sol";

import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { Frame, SrcLog, TapeFormat as F } from "../../src/lab/TapeTypes.sol";

import { LabStack } from "./helpers/LabStack.sol";

/// @dev A react() that does nothing: the method's calibration (as test/reactive/Gas.t.sol's).
contract EmptyReact {
    function react(IReactive.LogRecord calldata) external { }
}

/// @notice Gas of the team's unmodified `ReallocationReactive.react()` for every reaction a Mini run causes on RR-A and
/// RR-B (spec-v1.2 9.3, 9.4 O4; red-team log Pass 6), and of the `poke` FR-LAB calls inside its own ack reaction.
///
/// **Method** (the method of spec-v1.2 9.1, test/reactive/Gas.t.sol): the reactive pipeline runs one engine round at a
/// time (`_settleMeasured`). Before each round, every log that the round will deliver to RR-A or RR-B (an origin log,
/// a carried-over log, or Cron1000 for a cron marker) is delivered first by the system contract to that RR, as the same
/// `LogRecord` the engine builds, in a top-level call: forge runs it as its own transaction (isolation), so storage is
/// cold as in a fresh reactive transaction, and the transaction's intrinsic and calldata gas, which the network pays
/// outside react(), is subtracted. The calldata is encoded before the measured window (a low-level call), so the test
/// frame's own memory growth stays out of the figure (`test_rrGas_harnessCalibration`: 353 gas of residual). The state
/// is then reverted (and the call's own logs dropped), and the engine delivers the log as usual. A round delivers at
/// most one log per vault to each RR here, so each measurement sees the state the engine's delivery sees. Each reaction
/// is classed by what it did (from its own logs). `RRGAS_TRACE=true` logs every measurement.
///
/// **Measured** (phase F; RR-A and RR-B give the same figures; fee = 100 gwei x (gas + 100,000), spec-v1.2 9.3):
/// - vault flow >= minFlowAssets that sends: 46,048 (the vault's first send) / 43,778 (later sends): 0.0146 lREACT
/// - vault flow that only marks dirty: 13,288 (0.0113); below minFlowAssets: 5,522 (0.0106)
/// - RebalanceProcessed for the request in flight: 20,928, 26,228 after a timeout and resend (0.0121 / 0.0126);
///   repeated (ignored): 10,002 (0.0110)
/// - Cron1000, no send: 17,268 idle, 17,769 dirty within minGapBlocks, 19,996 with a request in flight (0.0117-0.0120)
/// - Cron1000 that sends (dirty vault, or the heartbeat): 51,062 / 51,334 (0.0151)
/// - Cron1000 ack timeout (RequestTimedOut) and resend: 78,901 (0.0179)
/// - FR-LAB's poke of RR-B, inside FR-LAB's ack reaction (no reaction of its own; spec-v1.2 9.1's "ForecastAck + RR
///   poke" row contains it): 47,917 when it sends, 14,973 with a request in flight
/// - watch-on only (the lab's comparator, not the Mini): a watched Morpho event 44,063 when it sends, 13,596 otherwise
/// `make mini`'s estimate (P4, before this file) assumes 50,000 gas (0.0150 lREACT) for every RR reaction.
abstract contract RRGasBase is LabStack {
    using SubscriptionIndex for SubscriptionStore;

    /* ---- spec-v1.2 9.3 ---- */
    uint256 internal constant FEE_WEI_PER_GAS = 100 gwei;
    uint256 internal constant FEE_BASE_GAS = 100_000;
    /// @dev make mini's assumed gas per RR reaction (spec-v1.2 9.4 O4, before this measurement).
    uint256 internal constant ASSUMED_RR_GAS = 50_000;

    /* ---- the topics the team RR reacts to (ReallocationReactive's constants) ---- */
    uint256 internal constant VAULT_DEPOSIT = uint256(keccak256("Deposit(address,address,uint256,uint256)"));
    uint256 internal constant VAULT_WITHDRAW = uint256(keccak256("Withdraw(address,address,address,uint256,uint256)"));
    uint256 internal constant RR_ACK = uint256(keccak256("RebalanceProcessed(address,uint64,uint8,uint256,bytes)"));

    /* ---- reaction classes (by what the reaction did) ---- */
    /// @dev A vault Deposit/Withdraw >= minFlowAssets on an idle vault, gap passed: sends the rebalance callback.
    uint8 internal constant FLOW_SEND = 0;
    /// @dev ... with a request in flight or within minGapBlocks: marks the vault dirty only.
    uint8 internal constant FLOW_MARK = 1;
    /// @dev ... below minFlowAssets: returns early.
    uint8 internal constant FLOW_DUST = 2;
    /// @dev RebalanceProcessed for the request in flight (AckReceived), nothing to resend.
    uint8 internal constant ACK_DONE = 3;
    /// @dev ... and the vault was dirty with the gap passed: resends.
    uint8 internal constant ACK_SEND = 4;
    /// @dev RebalanceProcessed for no request in flight (a repeated delivery): ignored.
    uint8 internal constant ACK_IGNORED = 5;
    /// @dev Cron1000: the round-robin visit, nothing sent (idle, a dirty vault within minGapBlocks, or a request in
    /// flight not yet timed out).
    uint8 internal constant CRON_QUIET = 6;
    /// @dev Cron1000: a dirty vault or a heartbeat due: sends.
    uint8 internal constant CRON_SEND = 7;
    /// @dev Cron1000: the request in flight timed out (RequestTimedOut), then the resend.
    uint8 internal constant CRON_TIMEOUT = 8;
    /// @dev Morpho Borrow/Repay/Liquidate on a watched market (watch-on only; the Mini watches none): sends.
    uint8 internal constant MARKET_SEND = 9;
    /// @dev ... marks the vault only.
    uint8 internal constant MARKET_MARK = 10;
    /// @dev FR-LAB's `poke` (inside FR-LAB's ForecastAck reaction, not a reaction of its own): sends.
    uint8 internal constant POKE_SEND = 11;
    /// @dev ... with a request in flight: marks the vault only.
    uint8 internal constant POKE_MARK = 12;
    uint8 internal constant N_CLASS = 13;

    /// @dev Per RR ([0] RR-A = RR-AC, [1] RR-B) and class: count, min, max.
    uint256[N_CLASS][2] internal nOf;
    uint256[N_CLASS][2] internal minOf;
    uint256[N_CLASS][2] internal maxOf;

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                MEASUREMENT                                                 */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice `_settle`, one engine round at a time, measuring each RR-A and RR-B reaction before its round.
    function _settleMeasured() internal {
        delete _env.capturedLogs;
        for (uint256 round; round < 16; ++round) {
            _parkFresh();
            uint256 n = _env.pendingLogs.length;
            if (n == 0) return;
            Vm.Log[] memory logs = new Vm.Log[](n);
            for (uint256 i; i < n; ++i) {
                logs[i] = _env.pendingLogs[i];
            }
            for (uint256 i; i < n; ++i) {
                _measureLog(logs[i]);
            }
            ReactEngine.run(_env, vm, fees);
        }
        revert("RRGas: not quiescent after 16 rounds");
    }

    /// @dev Moves the logs recorded since the last round behind the carried-over ones (the order the engine reads them
    /// in) and captures them as the engine would, so a measured call's own logs are alone in the recording buffer.
    function _parkFresh() internal {
        Vm.Log[] memory fresh = vm.getRecordedLogs();
        for (uint256 i; i < fresh.length; ++i) {
            _env.pendingLogs.push(fresh[i]);
            if (fresh[i].topics.length == 0 || fresh[i].topics[0] != OmniConstants.FAKE_CRON_TOPIC) {
                _env.capturedLogs.push(fresh[i]);
            }
        }
    }

    /// @dev The RR-A and RR-B reactions a pending log causes in the engine (its subscription index), each measured.
    function _measureLog(Vm.Log memory l) internal {
        IReactive.LogRecord memory rec;
        address[] memory subs;
        if (l.topics.length != 0 && l.topics[0] == OmniConstants.FAKE_CRON_TOPIC) {
            uint256 bn = abi.decode(l.data, (uint256));
            if (bn % 1000 != 0) return;
            rec = _cronRecord(bn);
            subs = _env.subscriptions
                .findSubscribers(
                    LASNA, OmniConstants.LEGACY_PROXY_ADDR, [uint256(OmniConstants.CRON_TOPIC_1000), bn, 0, 0], 2
                );
        } else {
            if (l.topics.length == 0 || l.emitter == OmniConstants.SYSTEM_ADDR || !_env.contractRegistered[l.emitter]) {
                return;
            }
            uint256 chain = _env.chainOfContract[l.emitter];
            rec = _record(l, chain);
            subs = _env.subscriptions
                .findSubscribers(chain, l.emitter, [rec.topic0, rec.topic1, rec.topic2, rec.topic3], l.topics.length);
        }
        for (uint256 j; j < subs.length; ++j) {
            if (subs[j] == address(rrAC)) _measureReact(0, rec);
            else if (subs[j] == address(rrB)) _measureReact(1, rec);
        }
    }

    /// @notice One reaction of RR `k` to `rec`, delivered by the system contract in a transaction of its own, then
    /// reverted; returns react()'s gas and the class.
    function _measureReact(uint8 k, IReactive.LogRecord memory rec) internal returns (uint256 used, uint8 cls) {
        ReallocationReactive rr = k == 0 ? rrAC : rrB;
        uint256 snap = vm.snapshotState();
        uint256 chain = block.chainid;
        vm.chainId(LASNA);
        _coolReactive(address(rr));
        used = _isolatedCall(OmniConstants.SYSTEM_ADDR, address(rr), abi.encodeCall(IReactive.react, (rec)));
        cls = _classify(rr, rec, vm.getRecordedLogs());
        vm.revertToStateAndDelete(snap);
        vm.chainId(chain);
        _note(k, cls, used);
    }

    /// @dev `to.call(cd)` from `from` as a top-level call (its own transaction under forge's isolation): the gas it
    /// used, less the transaction's intrinsic and calldata gas. The calldata is encoded before the measured window, so
    /// the test frame's own memory growth (it rises over a long test) stays out of the figure. Reverts if the call does.
    function _isolatedCall(address from, address to, bytes memory cd) internal returns (uint256 used) {
        uint256 intrinsic = _intrinsic(cd);
        vm.prank(from);
        uint256 g = gasleft();
        (bool ok,) = to.call(cd);
        used = g - gasleft();
        require(ok, "RRGas: the measured call reverted");
        used = used > intrinsic ? used - intrinsic : 0;
    }

    /// @notice FR-LAB's `poke(chainId, vault B)` on RR-B, as FR-LAB calls it inside its ack reaction (spec-v1.2 4.1),
    /// in a transaction of its own, then reverted. Part of FR-LAB's "ForecastAck + RR poke" reaction (spec-v1.2 9.1),
    /// not a reaction of RR-B.
    function _measurePoke() internal returns (uint256 used, uint8 cls) {
        _parkFresh();
        uint256 snap = vm.snapshotState();
        uint256 chain = block.chainid;
        vm.chainId(LASNA);
        _coolReactive(address(rrB));
        used = _isolatedCall(
            address(frLab),
            address(rrB),
            abi.encodeCall(ReallocationReactive.poke, (BASE_SEPOLIA, address(vaults[ARM_B])))
        );
        cls = _sent(address(rrB), vm.getRecordedLogs()) ? POKE_SEND : POKE_MARK;
        vm.revertToStateAndDelete(snap);
        vm.chainId(chain);
        _note(1, cls, used);
    }

    function _classify(ReallocationReactive rr, IReactive.LogRecord memory rec, Vm.Log[] memory out)
        internal
        pure
        returns (uint8)
    {
        bool sent = _sent(address(rr), out);
        uint256 t0 = rec.topic0;
        if (t0 == VAULT_DEPOSIT || t0 == VAULT_WITHDRAW) {
            if (sent) return FLOW_SEND;
            (uint256 assets,) = abi.decode(rec.data, (uint256, uint256));
            return assets < MIN_FLOW ? FLOW_DUST : FLOW_MARK;
        }
        if (t0 == RR_ACK) {
            if (!_has(address(rr), ReallocationReactive.AckReceived.selector, out)) return ACK_IGNORED;
            return sent ? ACK_SEND : ACK_DONE;
        }
        if (t0 == uint256(OmniConstants.CRON_TOPIC_1000)) {
            if (_has(address(rr), ReallocationReactive.RequestTimedOut.selector, out)) return CRON_TIMEOUT;
            return sent ? CRON_SEND : CRON_QUIET;
        }
        if (t0 == uint256(F.MORPHO_BORROW) || t0 == uint256(F.MORPHO_REPAY) || t0 == uint256(F.MORPHO_LIQUIDATE)) {
            return sent ? MARKET_SEND : MARKET_MARK;
        }
        revert("RRGas: a reaction outside the team RR's subscriptions");
    }

    function _sent(address rr, Vm.Log[] memory out) internal pure returns (bool) {
        return _has(rr, ReallocationReactive.RebalanceRequested.selector, out);
    }

    function _has(address emitter, bytes32 topic0, Vm.Log[] memory out) internal pure returns (bool) {
        for (uint256 i; i < out.length; ++i) {
            if (out[i].emitter == emitter && out[i].topics.length != 0 && out[i].topics[0] == topic0) return true;
        }
        return false;
    }

    function _note(uint8 k, uint8 cls, uint256 used) internal {
        if (vm.envOr("RRGAS_TRACE", false)) {
            emit log_named_uint(
                string.concat(k == 0 ? "RR-A" : "RR-B", " @", vm.toString(block.number), " ", _className(cls)), used
            );
        }
        if (nOf[k][cls] == 0 || used < minOf[k][cls]) minOf[k][cls] = used;
        if (used > maxOf[k][cls]) maxOf[k][cls] = used;
        ++nOf[k][cls];
    }

    /// @dev The engine's record of an origin or reactive-chain log (ReactEngine._toLogRecord).
    function _record(Vm.Log memory l, uint256 chain) internal view returns (IReactive.LogRecord memory r) {
        uint256 n = l.topics.length;
        r.chainId = chain;
        r.contractAddress = l.emitter;
        r.topic0 = uint256(l.topics[0]);
        r.topic1 = n > 1 ? uint256(l.topics[1]) : 0;
        r.topic2 = n > 2 ? uint256(l.topics[2]) : 0;
        r.topic3 = n > 3 ? uint256(l.topics[3]) : 0;
        r.data = l.data;
        r.blockNumber = block.number;
        r.opCode = n;
    }

    /// @dev The engine's Cron1000 record (ReactEngine._cronRecord).
    function _cronRecord(uint256 bn) internal pure returns (IReactive.LogRecord memory r) {
        r.chainId = LASNA;
        r.contractAddress = OmniConstants.LEGACY_PROXY_ADDR;
        r.topic0 = uint256(OmniConstants.CRON_TOPIC_1000);
        r.topic1 = bn;
        r.blockNumber = bn;
        r.opCode = 2;
    }

    /// @dev Cold, as in a fresh reactive transaction: the RR and the system contract (proxy and implementation).
    function _coolReactive(address rr) internal {
        vm.cool(rr);
        vm.cool(OmniConstants.SYSTEM_ADDR);
        vm.cool(address(uint160(uint256(vm.load(OmniConstants.SYSTEM_ADDR, OmniConstants.ERC1967_IMPL_SLOT)))));
    }

    function _intrinsic(bytes memory cd) internal pure returns (uint256 g) {
        g = 21_000;
        for (uint256 i; i < cd.length; ++i) {
            g += cd[i] == 0 ? 4 : 16;
        }
    }

    /// @dev Spec-v1.2 9.3: one reaction of `gas`, in wei of lREACT.
    function _fee(uint256 gas) internal pure returns (uint256) {
        return (gas + FEE_BASE_GAS) * FEE_WEI_PER_GAS;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                               TAPE AND FLOWS                                               */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev A depositor flow: the probe (every vault's only depositor) withdraws `assets` from vault `arm`.
    function _withdraw(uint8 arm, uint256 assets) internal {
        vm.prank(address(probe));
        vaults[arm].withdraw(assets, address(probe), address(probe));
    }

    /// @dev A one-log frame `offset` seconds after the last hand tick, then the measured pipeline.
    function _measuredFrame(SrcLog memory log_, uint64 offset) internal {
        uint64 time = HAND_T0 + 80 * (nextTickNo - 1) + offset;
        Frame memory f = _frame(nextSeq++, time, _one(log_));
        _now(time);
        vm.prank(operator);
        driver.advance(_frames(f), _noTicks());
        _settleMeasured();
    }

    /// @dev Moves the Lasna clock to the next multiple of 1000 plus `past` blocks (Cron1000 fires), then the measured
    /// pipeline.
    function _measuredCron(uint256 past) internal {
        uint256 bn = vm.getBlockNumber();
        _forward(1000 - bn % 1000 + past);
        _settleMeasured();
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  REPORT                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _className(uint8 c) internal pure returns (string memory) {
        string[13] memory names = [
            "vault flow (Deposit/Withdraw >= minFlowAssets), sends the callback",
            "vault flow, request in flight or within minGapBlocks: marks dirty",
            "vault flow below minFlowAssets: early return",
            "RebalanceProcessed for the request in flight (AckReceived)",
            "RebalanceProcessed, vault dirty and gap passed: resends",
            "RebalanceProcessed for no request in flight (repeat): ignored",
            "Cron1000, nothing sent (idle, dirty within minGapBlocks, or a request in flight)",
            "Cron1000, dirty vault or heartbeat due: sends",
            "Cron1000, ack timeout (RequestTimedOut) and resend",
            "watched Morpho Borrow/Repay/Liquidate: sends (watch-on only)",
            "watched Morpho event: marks dirty (watch-on only)",
            "FR-LAB's poke (inside FR-LAB's ack reaction): sends",
            "FR-LAB's poke, request in flight: marks dirty"
        ];
        return names[c];
    }

    function _report(uint8 k, string memory rrName) internal {
        for (uint8 c; c < N_CLASS; ++c) {
            if (nOf[k][c] == 0) continue;
            emit log(string.concat(rrName, ": ", _className(c)));
            emit log_named_uint("  reactions measured", nOf[k][c]);
            emit log_named_uint("  react() gas, min", minOf[k][c]);
            emit log_named_uint("  react() gas, max", maxOf[k][c]);
            emit log_named_decimal_uint("  fee at max, lREACT (100 gwei x (gas + 100k))", _fee(maxOf[k][c]), 18);
        }
    }
}

/// @notice The Mini's topology (`StackConfig.miniArms`, deploy/mini.json) and its RR reactions, measured.
contract RRGasMiniTest is RRGasBase {
    using stdJson for string;

    function setUp() public {
        StackConfig memory c = _handConfig(false, 0, false); // watchClones off: the Mini's watchMarkets: [] (D34)
        c.miniArms = true;
        _deployStack(c);
        _openHand();
    }

    /// The stack `make mini` and `make demo` run is the Mini's deployment (deploy/mini.json, script/Mini.s.sol: arms =
    /// 5): arms A and B only, RR-A on vault A alone and handed to the lock, RR-B owned by FR-LAB, no clone watches,
    /// FR-LAB the store's only source, and the team parameters, allocator settings and funding of deploy/mini.json.
    function test_miniArms_matchesDeployMiniJson() public view {
        string memory j = vm.readFile("deploy/mini.json");
        assertEq(j.readUint(".arms"), 5, "deploy/mini.json: arms A and B (bits 0 and 2)");
        assertFalse(j.readBool(".reactive.watchClones"), "deploy/mini.json: watchMarkets: []");

        // Base: vaults and allocators of arms A and B only.
        assertTrue(address(vaults[ARM_A]) != address(0) && address(vaults[ARM_B]) != address(0), "vaults A and B");
        assertEq(address(vaults[1]), address(0), "no vault in slot 1 (no C2, no E)");
        assertEq(address(vaults[ARM_D]), address(0), "no vault D");
        assertEq(address(adapters[1]), address(0));
        assertEq(address(adapters[ARM_D]), address(0));
        assertEq(address(allocD), address(0), "no allocator D");
        assertEq(address(allocE), address(0), "no allocator E");
        for (uint256 a; a < 4; ++a) {
            assertEq(address(probe.vaults(a)), address(vaults[a]), "the probe deposits in A and B only");
            assertEq(meter.vaults(a), address(vaults[a]), "the meter tracks A and B only");
        }
        // The deposit and the starting split (interest since the deployment is a few wei per tWETH: 0.1% tolerance).
        uint256 assets = j.readUint(".vault.assetsPerVault");
        uint256[] memory split = j.readUintArray(".vault.startSplitBps");
        for (uint256 k; k < 2; ++k) {
            uint8 arm = k == 0 ? ARM_A : ARM_B;
            assertApproxEqRel(vaults[arm].totalAssets(), assets, 0.001e18, "assetsPerVault");
            assertApproxEqRel(_vaultSupply(arm, 0), assets * split[0] / 10_000, 0.001e18, "starting split M1");
            assertApproxEqRel(_vaultSupply(arm, 1), assets * split[1] / 10_000, 0.001e18, "starting split M2");
        }
        assertTrue(store.isSource(address(frLab)), "FR-LAB is the store's source");

        // Allocators: Equalize for A, ForesightStrategy FORECAST with source FR-LAB for B; deploy/mini.json bounds.
        ReactiveAllocator.Settings memory sA = allocAC.vaultConfig(address(vaults[ARM_A])).settings;
        ReactiveAllocator.Settings memory sB = allocB.vaultConfig(address(vaults[ARM_B])).settings;
        assertEq(address(sA.strategy), address(equalize), "vault A on the team's Equalize");
        assertEq(address(sB.strategy), address(strategy), "vault B on ForesightStrategy");
        ReactiveAllocator.Settings[2] memory ss = [sA, sB];
        for (uint256 k; k < 2; ++k) {
            assertEq(ss[k].cooldown, j.readUint(".allocator.cooldownSeconds"), "cooldownSeconds");
            assertEq(ss[k].maxMoveBps, j.readUint(".allocator.maxMoveBps"), "maxMoveBps");
            assertEq(ss[k].liquidityReserveBps, j.readUint(".allocator.liquidityReserveBps"), "liquidityReserveBps");
            assertEq(ss[k].depositHeadroomBps, j.readUint(".allocator.depositHeadroomBps"), "depositHeadroomBps");
        }
        EqualizeUtilizationsStrategy.Params memory eq = abi.decode(sA.params, (EqualizeUtilizationsStrategy.Params));
        assertEq(eq.minUtilizationDeltaBips, j.readUint(".equalize.minUtilizationDeltaBips"));
        assertEq(eq.capBuffer, j.readUint(".equalize.capBufferPercentTimes100") * 1e14);
        ForesightStrategy.Params memory fp = abi.decode(sB.params, (ForesightStrategy.Params));
        assertEq(uint8(fp.mode), uint8(ForesightStrategy.Mode.FORECAST));
        assertEq(fp.source, address(frLab), "vault B reads FR-LAB");
        assertEq(fp.store, address(store));
        assertEq(fp.floorBps, j.readUint(".foresight.floorBps"));
        assertEq(fp.maxExtraBps, j.readUint(".foresight.maxExtraBps"));
        assertEq(fp.outflowCapBps, j.readUint(".foresight.outflowCapBps"));
        assertEq(fp.liqSafetyBps, j.readUint(".foresight.liqSafetyBps"));
        assertEq(allocAC.reactiveSender(), address(rrAC));
        assertEq(allocB.reactiveSender(), address(rrB));

        // Lasna: RR-A (RR-AC) on vault A alone, owned by the lock; RR-B owned by FR-LAB; no RR-D, FR-BASE, RR-E, FR-E.
        assertEq(address(rrD), address(0), "no RR-D");
        assertEq(address(frBase), address(0), "no FR-BASE");
        assertEq(address(rrE), address(0));
        assertEq(address(frE), address(0));
        assertEq(rrAC.vaultCount(), 1, "RR-A runs vault A alone");
        assertEq(rrB.vaultCount(), 1, "RR-B runs vault B alone");
        assertEq(rrAC.owner(), address(lock), "RR-A handed to the RevivableLock");
        assertEq(rrB.owner(), address(frLab), "RR-B owned by FR-LAB");
        ReallocationReactive[2] memory rrs = [rrAC, rrB];
        uint8[2] memory arms = [ARM_A, ARM_B];
        for (uint256 k; k < 2; ++k) {
            (ReallocationReactive.VaultParams memory p,, bytes32[] memory watches) =
                rrs[k].vaultInfo(BASE_SEPOLIA, address(vaults[arms[k]]));
            assertEq(watches.length, 0, "no market watches (watchMarkets: [])");
            assertEq(rrs[k].filters().length, 4, "Cron1000, the allocator's acks, the vault's Deposit and Withdraw");
            assertEq(rrs[k].cronTopic(), FR.CRON1000, "cronTier Cron1000");
            assertEq(rrs[k].vaultsPerTick(), j.readUint(".reactive.vaultsPerTick"));
            assertEq(p.minGapBlocks, j.readUint(".reactive.minGapBlocks"));
            assertEq(p.ackTimeoutBlocks, j.readUint(".reactive.ackTimeoutBlocks"));
            assertEq(p.heartbeatBlocks, j.readUint(".reactive.heartbeatBlocks"));
            assertEq(p.maxAttempts, j.readUint(".reactive.maxAttempts"));
            assertEq(p.callbackGasLimit, j.readUint(".reactive.callbackGasLimit"));
            assertEq(p.minFlowAssets, j.readUint(".reactive.minFlowAssets"));
        }
        assertEq(keccak256(bytes(j.readString(".reactive.cronTier"))), keccak256("Cron1000"));

        // Funding (deploy/mini.json .funding) and FR-LAB's publish settings.
        assertEq(MINI_STORE_WEI, j.readUint(".funding.storeWei"));
        assertEq(MINI_ALLOCATOR_WEI, j.readUint(".funding.allocatorWei"));
        assertEq(MINI_RR_WEI, j.readUint(".funding.rrWei"));
        assertEq(MINI_FR_WEI, j.readUint(".funding.frWei"));
        assertEq(PUBLISH_GAS, j.readUint(".fr.publishGas"));
        assertEq(TIMEOUT_BLOCKS, j.readUint(".fr.timeoutBlocks"));
        assertEq(MAX_TTL, j.readUint(".fr.maxTtl"));
        assertEq(MAX_TTL, j.readUint(".store.maxTtl"));
    }

    /// Every class of reaction a Mini run causes on RR-A and RR-B, measured on the Mini's stack: depositor flows (the
    /// probe's withdrawals: sending, marking, dust), their acks, a repeated ack, Cron1000 (quiet, dirty vault, heartbeat,
    /// an ack timeout after a lost callback), and FR-LAB's poke of RR-B (sending, and with a request in flight). The
    /// Mini's RRs watch no market (D34), so no Morpho event reaches them (RRGasLabWatchTest measures that path).
    function test_rrGas_miniReactions() public {
        // 1. Flows on idle vaults: each RR sends; the allocators' acks follow in the next round.
        _withdraw(ARM_A, 1e18);
        _withdraw(ARM_B, 1e18);
        _settleMeasured();
        assertEq(_rebalanceStatuses(address(allocAC), address(vaults[ARM_A])).length, 1, "vault A ran");
        assertEq(_rebalanceStatuses(address(allocB), address(vaults[ARM_B])).length, 1, "vault B ran");
        _repeatLastAck(address(allocAC), address(vaults[ARM_A]));

        // 2. Flows within minGapBlocks of the last send: dirty only. Then dust.
        _withdraw(ARM_A, 1e18);
        _withdraw(ARM_B, 1e18);
        _settleMeasured();
        _withdraw(ARM_A, 0.1e18);
        _withdraw(ARM_B, 0.1e18);
        _settleMeasured();

        // 3. Cron1000: both vaults are dirty; within minGapBlocks of the last send the visit is quiet, past it each RR
        //    sends (then the acks); then quiet visits.
        for (uint256 i; i < 4; ++i) {
            _measuredCron(0);
        }

        // 4. FR-LAB's poke on an idle RR-B, the gap passed: sends (measured, then reverted).
        _measurePoke();

        // 5. Heartbeat: Cron1000 until heartbeatBlocks since the last send.
        uint256 sends = nOf[0][CRON_SEND];
        for (uint256 i; i < 17 && nOf[0][CRON_SEND] == sends; ++i) {
            _measuredCron(0);
        }
        assertEq(nOf[0][CRON_SEND], sends + 1, "the heartbeat fired");

        // 6. A lost callback: each RR reacts to a flow and its rebalance callback is never delivered; FR-LAB's poke
        //    then finds RR-B in flight; ackTimeoutBlocks later Cron1000 times the request out and resends.
        _measuredCron(700); // past minGapBlocks since the heartbeat's send
        _withdraw(ARM_A, 1e18);
        _withdraw(ARM_B, 1e18);
        _deliverLosingCallbacks();
        _measurePoke();
        for (uint256 i; i < 3 && nOf[0][CRON_TIMEOUT] == 0; ++i) {
            _measuredCron(0);
        }

        _report(0, "RR-A");
        _report(1, "RR-B");
        uint8[10] memory seen = [
            FLOW_SEND,
            FLOW_MARK,
            FLOW_DUST,
            ACK_DONE,
            ACK_IGNORED,
            CRON_QUIET,
            CRON_SEND,
            CRON_TIMEOUT,
            POKE_SEND,
            POKE_MARK
        ];
        for (uint256 i; i < seen.length; ++i) {
            uint8 c = seen[i];
            bool pokeOnly = c == POKE_SEND || c == POKE_MARK; // FR-LAB pokes RR-B only
            bool repeatA = c == ACK_IGNORED; // the repeated ack is RR-A's
            if (!pokeOnly) assertGt(nOf[0][c], 0, string.concat("RR-A: ", _className(c)));
            if (!repeatA) assertGt(nOf[1][c], 0, string.concat("RR-B: ", _className(c)));
        }
        assertEq(
            nOf[0][MARKET_SEND] + nOf[0][MARKET_MARK] + nOf[1][MARKET_SEND] + nOf[1][MARKET_MARK],
            0,
            "D34: the Mini's RRs watch no market, so no Morpho event reaches them"
        );
        _gate();
    }

    /// The method's calibration (test/reactive/Gas.t.sol): an empty react() with a flow-sized record costs little more
    /// than the transaction's intrinsic and calldata gas, which the method subtracts; isolation is on.
    function test_rrGas_harnessCalibration() public {
        EmptyReact e = new EmptyReact();
        Vm.Log memory l;
        l.emitter = address(vaults[ARM_A]);
        l.topics = new bytes32[](4);
        l.topics[0] = bytes32(VAULT_WITHDRAW);
        l.data = abi.encode(uint256(1e18), uint256(1e18));
        bytes memory cd = abi.encodeCall(IReactive.react, (_record(l, BASE_SEPOLIA)));
        uint256 intrinsic = _intrinsic(cd);
        uint256 g = gasleft();
        (bool ok,) = address(e).call(cd);
        uint256 raw = g - gasleft();
        assertTrue(ok);
        emit log_named_uint("raw gas of an empty react() with a vault-flow record", raw);
        emit log_named_uint("intrinsic + calldata gas subtracted", intrinsic);
        assertGe(raw, intrinsic, "top-level calls are isolated: the raw figure includes the transaction's own gas");
        emit log_named_uint("residual counted by the method", raw - intrinsic);
        assertLe(raw - intrinsic, 2000, "the residual is small next to every figure");
    }

    /* ---- helpers ---- */

    /// @dev The network delivers at least once: the last RebalanceProcessed of `vault` again (RR-A ignores it).
    function _repeatLastAck(address alloc, address vault) internal {
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i = logs.length; i > 0; --i) {
            Vm.Log memory l = logs[i - 1];
            if (
                l.emitter == alloc && l.topics.length == 3 && l.topics[0] == TOPIC_REBALANCE_PROCESSED
                    && address(uint160(uint256(l.topics[1]))) == vault
            ) {
                _env.pendingLogs.push(l);
                _settleMeasured();
                return;
            }
        }
        revert("no ack to repeat");
    }

    /// @dev The vaults' flow logs reach their RRs (measured, then delivered for real by the system contract), but the
    /// callbacks the RRs request are lost: no delivery, so no ack. The vaults' other logs reach no subscriber.
    function _deliverLosingCallbacks() internal {
        Vm.Log[] memory fresh = vm.getRecordedLogs();
        for (uint256 i; i < fresh.length; ++i) {
            Vm.Log memory l = fresh[i];
            bool fromA = l.emitter == address(vaults[ARM_A]);
            if (!fromA && l.emitter != address(vaults[ARM_B])) {
                _env.pendingLogs.push(l); // not a vault's: the engine delivers it as usual
                continue;
            }
            if (l.topics.length == 0 || uint256(l.topics[0]) != VAULT_WITHDRAW) continue; // no subscriber
            uint8 k = fromA ? 0 : 1;
            IReactive.LogRecord memory rec = _record(l, BASE_SEPOLIA);
            (, uint8 cls) = _measureReact(k, rec);
            assertEq(cls, FLOW_SEND, "the flow sends a callback");
            uint256 chain = block.chainid;
            vm.chainId(LASNA);
            vm.prank(OmniConstants.SYSTEM_ADDR);
            (k == 0 ? rrAC : rrB).react(rec);
            vm.chainId(chain);
            vm.getRecordedLogs(); // the CallbackRequest and RebalanceRequested: lost on the way
        }
        _settleMeasured();
        (, ReallocationReactive.VaultState memory sA,) = rrAC.vaultInfo(BASE_SEPOLIA, address(vaults[ARM_A]));
        (, ReallocationReactive.VaultState memory sB,) = rrB.vaultInfo(BASE_SEPOLIA, address(vaults[ARM_B]));
        assertTrue(sA.inFlight != 0 && sB.inFlight != 0, "both requests in flight, never delivered");
    }

    /// @dev Regression bounds on the measured figures (this file's numbers, with headroom), so a change of the team
    /// RR, the system contract or the method shows here.
    function _gate() internal view {
        for (uint8 k; k < 2; ++k) {
            assertLe(maxOf[k][FLOW_SEND], 55_000, "flow that sends");
            assertLe(maxOf[k][FLOW_MARK], 20_000, "flow that marks");
            assertLe(maxOf[k][FLOW_DUST], 10_000, "dust flow");
            assertLe(maxOf[k][ACK_DONE], 35_000, "ack");
            assertLe(maxOf[k][ACK_IGNORED], 15_000, "repeated ack");
            assertLe(maxOf[k][CRON_QUIET], 25_000, "quiet cron");
            assertLe(maxOf[k][CRON_SEND], 60_000, "cron that sends");
            assertLe(maxOf[k][CRON_TIMEOUT], 90_000, "cron timeout and resend");
            // make mini's assumed 50,000 (spec-v1.2 9.4 O4) covers every class but the sending crons.
            assertLe(maxOf[k][FLOW_SEND], ASSUMED_RR_GAS, "a sending flow is under make mini's assumed 50,000");
            assertLe(maxOf[k][ACK_DONE], ASSUMED_RR_GAS, "an ack is under make mini's assumed 50,000");
            assertLe(maxOf[k][CRON_QUIET], ASSUMED_RR_GAS, "a quiet cron is under make mini's assumed 50,000");
        }
        assertLe(maxOf[1][POKE_SEND], 55_000, "poke that sends");
        assertLe(maxOf[1][POKE_MARK], 20_000, "poke that marks");
    }
}

/// @notice The lab's watch-on comparator (spec D26; `make reproduce`, O6; not the Mini): RR-AC and RR-B also react to
/// Morpho Borrow/Repay/Liquidate on their triplets' clone markets.
contract RRGasLabWatchTest is RRGasBase {
    function setUp() public {
        _deployStack(_handConfig(true, 0, false));
        _openHand();
    }

    /// A borrow and a repay on the tape: the driver mirrors each on every triplet, so each watching RR reacts once per
    /// watched vault: the first sends, the second (within minGapBlocks of that send) marks the vault dirty. The open
    /// itself sent and left the vaults dirty: Cron1000 cleans them first, and the clock moves past minGapBlocks.
    function test_rrGas_watchedMarketEvents_labOnly() public {
        _measuredCron(0);
        _measuredCron(0);
        _measuredCron(700);
        _measuredFrame(_borrowLog(0, _handIds()[0], 4e18), 10);
        _measuredFrame(_repayLog(0, _handIds()[0], 2e18), 20);
        _report(0, "RR-AC (vaults A and C2)");
        _report(1, "RR-B");
        for (uint8 k; k < 2; ++k) {
            assertGt(nOf[k][MARKET_SEND], 0, "a watched market event sends");
            assertGt(nOf[k][MARKET_MARK], 0, "a watched market event marks");
            assertLe(maxOf[k][MARKET_SEND], 55_000, "watched market event that sends");
            assertLe(maxOf[k][MARKET_MARK], 20_000, "watched market event that marks");
        }
    }
}
