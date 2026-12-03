// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm, VmSafe } from "forge-std/Vm.sol";

import { AbstractPayer } from "@reactive/src/base/AbstractPayer.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { IVaultV2 } from "@vault-v2/interfaces/IVaultV2.sol";
import { Id, Market } from "@morpho-blue/interfaces/IMorpho.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";

import { IForecastStore, ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForecastStore } from "../../src/vault/ForecastStore.sol";

import { VaultTestBase } from "./helpers/VaultTestBase.sol";
import { BaseTimeEtch } from "./helpers/BaseTimeEtch.sol";

contract ForecastStoreTest is VaultTestBase {
    bytes32 internal constant ACK_TOPIC = 0x851ff6b28768713261ceeaa4ec99abd41eb1988dba525563e7d70d8530011b07;
    bytes32 internal constant KEEPER_TOPIC = keccak256("KeeperPoked(address,address,address,bool,uint8)");

    struct Ack {
        address rc;
        uint64 epoch;
        uint8 status;
        uint64 landedAtMs;
        uint8 flags;
        bytes32 modelTag;
        IForecastStore.MarketState[] states;
    }

    function setUp() public {
        _deployStack();
        _lend(0, 1_000e6);
        _lend(1, 2_000e6);
        _borrow(1, 1_500e6);
    }

    /* HELPERS */

    function _call(uint64 e, uint32 ttl, uint8 flags, bytes32[] memory ids, uint64[] memory q90)
        internal
        returns (Ack memory ack)
    {
        vm.recordLogs();
        vm.prank(proxy);
        store.setForecast(source, e, ttl, flags, ids, q90, MODEL_TAG);
        ack = _onlyAck(vm.getRecordedLogs());
    }

    /// @dev Decodes the single ForecastAck in `logs`, failing if there is not exactly one.
    function _onlyAck(Vm.Log[] memory logs) internal view returns (Ack memory ack) {
        uint256 count;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(store) || logs[i].topics[0] != ACK_TOPIC) continue;
            ++count;
            ack.rc = address(uint160(uint256(logs[i].topics[1])));
            ack.epoch = uint64(uint256(logs[i].topics[2]));
            (ack.status, ack.landedAtMs, ack.flags, ack.modelTag, ack.states) =
                abi.decode(logs[i].data, (uint8, uint64, uint8, bytes32, IForecastStore.MarketState[]));
        }
        assertEq(count, 1, "exactly one ForecastAck");
    }

    function _header() internal view returns (IForecastStore.SourceState memory h, uint64[] memory q) {
        return store.getMany(source, _ids());
    }

    function _ids(uint256 n) internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](n);
        for (uint256 i; i < n; ++i) {
            ids[i] = keccak256(abi.encode("id", i));
        }
    }

    function _qs(uint256 n, uint64 value) internal pure returns (uint64[] memory q) {
        q = new uint64[](n);
        for (uint256 i; i < n; ++i) {
            q[i] = value;
        }
    }

    /* AUTHENTICATION */

    function test_setForecast_revertsWhenNotTheCallbackProxy() public {
        address stranger = makeAddr("stranger");
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(AbstractPayer.NotAuthorized.selector, stranger, proxy));
        store.setForecast(source, 1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(1, 2, 3), MODEL_TAG);
    }

    function test_setForecast_revertsForAnUnknownSource() public {
        address other = makeAddr("otherRC");
        vm.prank(proxy);
        vm.expectRevert(abi.encodeWithSelector(ForecastStore.UnknownSource.selector, other));
        store.setForecast(other, 1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(1, 2, 3), MODEL_TAG);
    }

    function test_setForecast_revertsForARevokedSource() public {
        vm.prank(storeOwner);
        store.setSource(source, false, new bytes32[](0));
        vm.prank(proxy);
        vm.expectRevert(abi.encodeWithSelector(ForecastStore.UnknownSource.selector, source));
        store.setForecast(source, 1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(1, 2, 3), MODEL_TAG);
    }

    /* STATUSES */

    function test_status_stored_writesHeaderAndForecasts() public {
        Ack memory ack = _call(1, TTL, T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION, _ids(), _q(0.5e18, 0.9e18, 1e18));
        assertEq(ack.status, T.STATUS_STORED);
        assertEq(ack.rc, source);
        assertEq(ack.epoch, 1);
        assertEq(ack.flags, T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION);
        assertEq(ack.modelTag, MODEL_TAG);

        (IForecastStore.SourceState memory h, uint64[] memory q) = _header();
        assertEq(h.epoch, 1);
        assertEq(h.validUntil, block.timestamp + TTL);
        assertEq(h.flags, T.FLAG_GATE_OPEN | T.FLAG_PREPOSITION);
        assertEq(h.modelTag, MODEL_TAG);
        assertEq(q[0], 0.5e18);
        assertEq(q[1], 0.9e18);
        assertEq(q[2], 1e18);
        assertTrue(store.isSource(source));
    }

    function test_status_cleared_emptyIdsClearEverything() public {
        _call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 0.9e18, 1e18));
        Ack memory ack = _call(2, TTL, T.FLAG_WIND_DOWN, new bytes32[](0), new uint64[](0));
        assertEq(ack.status, T.STATUS_CLEARED);
        assertEq(ack.states.length, 0);
        (IForecastStore.SourceState memory h, uint64[] memory q) = _header();
        assertEq(h.epoch, 2);
        assertEq(h.validUntil, 0, "a cleared source is expired");
        assertEq(h.flags, T.FLAG_WIND_DOWN);
        assertEq(q[0] + q[1] + q[2], 0, "no forecast survives a clear");
    }

    function test_status_stale_equalOrLowerEpochWritesNothing() public {
        _call(5, TTL, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 0.6e18, 0.7e18));
        (IForecastStore.SourceState memory before, uint64[] memory qBefore) = _header();

        vm.warp(block.timestamp + 60);
        Ack memory ack = _call(5, TTL, 0, _ids(), _q(0.1e18, 0.1e18, 0.1e18));
        assertEq(ack.status, T.STATUS_STALE);
        ack = _call(4, TTL, 0, _ids(), _q(0.1e18, 0.1e18, 0.1e18));
        assertEq(ack.status, T.STATUS_STALE);
        assertEq(ack.epoch, 4, "the ack echoes the epoch it answers");

        (IForecastStore.SourceState memory h, uint64[] memory q) = _header();
        assertEq(abi.encode(h), abi.encode(before));
        assertEq(abi.encode(q), abi.encode(qBefore));
    }

    function test_status_clamped_q90AboveWad() public {
        Ack memory ack = _call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 1e18 + 1, type(uint64).max));
        assertEq(ack.status, T.STATUS_CLAMPED);
        (, uint64[] memory q) = _header();
        assertEq(q[0], 0.5e18);
        assertEq(q[1], 1e18);
        assertEq(q[2], 1e18);
    }

    function test_status_clamped_ttlAboveMaxTtl() public {
        Ack memory ack = _call(1, MAX_TTL + 1, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 0.5e18, 0.5e18));
        assertEq(ack.status, T.STATUS_CLAMPED);
        (IForecastStore.SourceState memory h,) = _header();
        assertEq(h.validUntil, block.timestamp + MAX_TTL);
    }

    function test_status_malformed_lengthMismatchWritesNothing() public {
        Ack memory ack = _call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _qs(2, 0.5e18));
        assertEq(ack.status, T.STATUS_MALFORMED);
        (IForecastStore.SourceState memory h,) = _header();
        assertEq(h.epoch, 0, "nothing written");
        // A malformed publish does not burn the epoch: the corrected one is accepted.
        assertEq(_call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _qs(3, 0.5e18)).status, T.STATUS_STORED);
    }

    function test_status_malformed_moreThanMaxIds() public {
        Ack memory ack = _call(1, TTL, T.FLAG_GATE_OPEN, _ids(9), _qs(9, 0.5e18));
        assertEq(ack.status, T.STATUS_MALFORMED);
        assertEq(ack.states.length, 0, "no totals for an oversized publish");
        (IForecastStore.SourceState memory h,) = _header();
        assertEq(h.epoch, 0);
        assertEq(_call(1, TTL, T.FLAG_GATE_OPEN, _ids(8), _qs(8, 0.5e18)).status, T.STATUS_STORED, "8 ids fit");
    }

    /* TTL AND READS */

    function test_validUntil_expiresAfterTtl() public {
        _call(1, 300, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 0.5e18, 0.5e18));
        (IForecastStore.SourceState memory h,) = _header();
        assertEq(h.validUntil, block.timestamp + 300);
        vm.warp(block.timestamp + 300);
        (h,) = _header();
        assertGe(h.validUntil, block.timestamp, "valid through its last second");
        vm.warp(block.timestamp + 1);
        (h,) = _header();
        assertLt(h.validUntil, block.timestamp, "expired");
    }

    function test_getMany_idsLeftOutOfTheLatestPublishReadZero() public {
        _call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 0.6e18, 0.7e18));
        bytes32[] memory one = new bytes32[](1);
        one[0] = Id.unwrap(_id(2));
        uint64[] memory q1 = new uint64[](1);
        q1[0] = 0.8e18;
        _call(2, TTL, T.FLAG_GATE_OPEN, one, q1);
        (, uint64[] memory q) = _header();
        assertEq(q[0], 0, "id 0 not in epoch 2");
        assertEq(q[1], 0, "id 1 not in epoch 2");
        assertEq(q[2], 0.8e18);
    }

    function test_getMany_unknownIdAndNeverPublishedSourceReadZero() public view {
        (IForecastStore.SourceState memory h, uint64[] memory q) = store.getMany(source, _ids(4));
        assertEq(h.epoch, 0);
        assertEq(h.validUntil, 0);
        assertEq(h.modelTag, bytes32(0), "the tag sentinel never leaks");
        assertEq(q.length, 4);
        assertEq(q[0] + q[1] + q[2] + q[3], 0);
    }

    function test_getMany_revokedSourceReadsExpiredAndClosed() public {
        _call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 0.6e18, 0.7e18));
        vm.prank(storeOwner);
        store.setSource(source, false, new bytes32[](0));
        (IForecastStore.SourceState memory h, uint64[] memory q) = _header();
        assertEq(h.epoch, 1);
        assertEq(h.validUntil, 0);
        assertEq(h.flags, 0);
        assertEq(q[0] + q[1] + q[2], 0);
        assertFalse(store.isSource(source));

        // Re-allowing restores the data and keeps epochs monotonic.
        vm.prank(storeOwner);
        store.setSource(source, true, new bytes32[](0));
        (h, q) = _header();
        assertEq(q[1], 0.6e18);
        assertEq(_call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(1, 1, 1)).status, T.STATUS_STALE);
    }

    /* SENTINEL PRIMING */

    /// @dev The cold first publish after `setSource` writes only slots that are already non-zero.
    function test_setSource_primesEverySlotACallbackWrites() public {
        assertTrue(store.isPrimed(source, _ids()));
        vm.startStateDiffRecording();
        vm.prank(proxy);
        store.setForecast(source, 1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 0.6e18, 0.7e18), MODEL_TAG);
        Vm.AccountAccess[] memory accesses = vm.stopAndReturnStateDiff();
        uint256 writes = _assertNoZeroToNonZeroWrites(accesses);
        assertEq(writes, 1 + 1 + N_MARKETS, "head, tag and one cell per id");
    }

    function test_setSource_unprimedIdsPayZeroToNonZero() public {
        bytes32[] memory fresh = _ids(2);
        assertFalse(store.isPrimed(source, fresh));
        vm.prank(storeOwner);
        store.setSource(source, true, fresh);
        assertTrue(store.isPrimed(source, fresh), "priming later ids keeps the source");
    }

    function test_setSource_repeatedCallsKeepData() public {
        _call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 0.6e18, 0.7e18));
        vm.prank(storeOwner);
        store.setSource(source, true, _ids());
        (IForecastStore.SourceState memory h, uint64[] memory q) = _header();
        assertEq(h.epoch, 1);
        assertEq(q[2], 0.7e18);
    }

    function _assertNoZeroToNonZeroWrites(Vm.AccountAccess[] memory accesses) internal view returns (uint256 writes) {
        for (uint256 i; i < accesses.length; ++i) {
            for (uint256 j; j < accesses[i].storageAccesses.length; ++j) {
                VmSafe.StorageAccess memory s = accesses[i].storageAccesses[j];
                if (!s.isWrite || s.account != address(store) || s.reverted) continue;
                ++writes;
                assertTrue(s.previousValue != bytes32(0), "no zero to non-zero SSTORE");
            }
        }
    }

    /* ACK CONTENTS */

    function test_ack_carriesMorphoTotalsForEachId() public {
        Ack memory ack = _call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 0.6e18, 0.7e18));
        assertEq(ack.states.length, N_MARKETS);
        for (uint256 i; i < N_MARKETS; ++i) {
            Market memory m = morpho.market(_id(i));
            assertEq(ack.states[i].id, Id.unwrap(_id(i)));
            assertEq(ack.states[i].totalSupplyAssets, m.totalSupplyAssets);
            assertEq(ack.states[i].totalBorrowAssets, m.totalBorrowAssets);
        }
        assertEq(ack.states[1].totalBorrowAssets, 1_500e6);
    }

    function test_ack_statesOnStaleAndUnknownIds() public {
        _call(3, TTL, T.FLAG_GATE_OPEN, _ids(), _q(0.5e18, 0.6e18, 0.7e18));
        Ack memory ack = _call(2, TTL, 0, _ids(2), _qs(2, 1));
        assertEq(ack.status, T.STATUS_STALE);
        assertEq(ack.states.length, 2, "totals are reported whatever the status");
        assertEq(ack.states[0].totalSupplyAssets, 0, "an id Morpho does not know reads zero");
    }

    function test_ack_noStatesWithoutMorpho() public {
        ForecastStore mainnet = new ForecastStore(IPayable(payable(proxy)), storeOwner, address(0), MAX_TTL);
        vm.prank(storeOwner);
        mainnet.setSource(source, true, _ids());
        vm.recordLogs();
        vm.prank(proxy);
        mainnet.setForecast(source, 1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(1, 2, 3), MODEL_TAG);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        (,,,, IForecastStore.MarketState[] memory states) =
            abi.decode(logs[0].data, (uint8, uint64, uint8, bytes32, IForecastStore.MarketState[]));
        assertEq(states.length, 0);
    }

    function test_ack_landedAtMsFromBaseTime() public {
        BaseTimeEtch.install(vm, 600);
        Ack memory ack = _call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(1, 2, 3));
        assertEq(ack.landedAtMs, block.timestamp * 1000 + 600);
    }

    function test_ack_landedAtMsFallsBackWithoutBaseTime() public {
        assertEq(BaseTimeEtch.BASE_TIME.code.length, 0);
        Ack memory ack = _call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(1, 2, 3));
        assertEq(ack.landedAtMs, block.timestamp * 1000);
    }

    function test_ack_landedAtMsFallsBackWhenBaseTimeReverts() public {
        vm.etch(BaseTimeEtch.BASE_TIME, hex"5f5ffd"); // PUSH0 PUSH0 REVERT
        Ack memory ack = _call(1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(1, 2, 3));
        assertEq(ack.landedAtMs, block.timestamp * 1000);
    }

    /* NEVER REVERTS AFTER AUTHENTICATION */

    /// @dev Any payload from an allowed source through the proxy is acknowledged exactly once with the right status.
    function testFuzz_setForecast_neverRevertsAfterAuth(
        uint64 e,
        uint32 ttl,
        uint8 flags,
        uint8 nIds,
        uint8 nQ,
        uint64 qSeed,
        bool keeper
    ) public {
        _call(7, TTL, T.FLAG_GATE_OPEN, _ids(), _q(1, 2, 3));
        if (keeper) {
            vm.prank(storeOwner);
            store.setKeeperTarget(source, address(allocator), address(vault));
        }
        nIds = uint8(bound(nIds, 0, 12));
        nQ = uint8(bound(nQ, 0, 12));
        uint64[] memory q = new uint64[](nQ);
        for (uint256 i; i < nQ; ++i) {
            q[i] = uint64(uint256(keccak256(abi.encode(qSeed, i))));
        }
        Ack memory ack = _call(e, ttl, flags, _ids(nIds), q);

        uint8 expected;
        if (nIds != nQ || nIds > T.MAX_IDS) {
            expected = T.STATUS_MALFORMED;
        } else if (e <= 7) {
            expected = T.STATUS_STALE;
        } else if (nIds == 0) {
            expected = T.STATUS_CLEARED;
        } else {
            expected = ttl > MAX_TTL ? T.STATUS_CLAMPED : T.STATUS_STORED;
            for (uint256 i; i < nQ; ++i) {
                if (q[i] > T.WAD) expected = T.STATUS_CLAMPED;
            }
        }
        assertEq(ack.status, expected);
        assertEq(ack.epoch, e);
        assertEq(ack.flags, flags);
        assertEq(ack.rc, source);
    }

    /* KEEPER FALLBACK */

    function _keeperSetUp() internal {
        vm.prank(allocatorOwner);
        allocator.setKeeper(address(store), true);
        vm.prank(storeOwner);
        store.setKeeperTarget(source, address(allocator), address(vault));
        // A deposit lands in L while markets 1 and 2 are hot: Equalize wants to move.
        _lend(2, 1_000e6);
        _borrow(2, 950e6);
        _deposit(depositor, 3_000e6);
    }

    function test_keeper_pokesTheAllocatorAfterTheAck() public {
        _keeperSetUp();
        vm.recordLogs();
        vm.prank(proxy);
        store.setForecast(source, 1, TTL, T.FLAG_GATE_OPEN | T.FLAG_KEEPER, _ids(), _q(1, 2, 3), MODEL_TAG);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        _onlyAck(logs);

        uint256 ackAt = type(uint256).max;
        uint256 rebalanceAt = type(uint256).max;
        bool pokedOk;
        uint8 pokedStatus;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == ACK_TOPIC) ackAt = i;
            if (logs[i].emitter == address(allocator) && logs[i].topics[0] == REBALANCE_TOPIC) {
                rebalanceAt = i;
                assertEq(uint256(logs[i].topics[2]), 0, "keeper runs carry request id 0");
            }
            if (logs[i].topics[0] == KEEPER_TOPIC) (pokedOk, pokedStatus) = abi.decode(logs[i].data, (bool, uint8));
        }
        assertLt(ackAt, rebalanceAt, "ack first, then the run");
        assertTrue(pokedOk);
        assertEq(pokedStatus, uint8(ReactiveAllocator.Status.Executed));
        assertGt(_vaultSupply(1) + _vaultSupply(2), 0, "the run moved funds");
    }

    function test_keeper_failedPokeNeverReverts() public {
        _keeperSetUp();
        vm.prank(allocatorOwner);
        allocator.setKeeper(address(store), false); // poke now reverts Unauthorized
        vm.recordLogs();
        vm.prank(proxy);
        store.setForecast(source, 1, TTL, T.FLAG_GATE_OPEN | T.FLAG_KEEPER, _ids(), _q(1, 2, 3), MODEL_TAG);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_onlyAck(logs).status, T.STATUS_STORED);
        bool found;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] != KEEPER_TOPIC) continue;
            found = true;
            (bool ok,) = abi.decode(logs[i].data, (bool, uint8));
            assertFalse(ok);
        }
        assertTrue(found);
    }

    function test_keeper_onlyWithTheFlagAndOnlyWhenWritten() public {
        _keeperSetUp();
        // No flag: no poke.
        vm.recordLogs();
        vm.prank(proxy);
        store.setForecast(source, 1, TTL, T.FLAG_GATE_OPEN, _ids(), _q(1, 2, 3), MODEL_TAG);
        assertEq(_count(vm.getRecordedLogs(), KEEPER_TOPIC), 0);
        // Stale: no poke.
        vm.recordLogs();
        vm.prank(proxy);
        store.setForecast(source, 1, TTL, T.FLAG_KEEPER, _ids(), _q(1, 2, 3), MODEL_TAG);
        assertEq(_count(vm.getRecordedLogs(), KEEPER_TOPIC), 0);
        // Malformed: no poke.
        vm.recordLogs();
        vm.prank(proxy);
        store.setForecast(source, 2, TTL, T.FLAG_KEEPER, _ids(), _qs(1, 1), MODEL_TAG);
        assertEq(_count(vm.getRecordedLogs(), KEEPER_TOPIC), 0);
        // Cleared with the flag: the bot plan resumes, so a run is useful.
        vm.recordLogs();
        vm.prank(proxy);
        store.setForecast(source, 2, TTL, T.FLAG_KEEPER, new bytes32[](0), new uint64[](0), MODEL_TAG);
        assertEq(_count(vm.getRecordedLogs(), KEEPER_TOPIC), 1);
    }

    function test_keeper_noTargetNoPoke() public {
        vm.recordLogs();
        vm.prank(proxy);
        store.setForecast(source, 1, TTL, T.FLAG_KEEPER, _ids(), _q(1, 2, 3), MODEL_TAG);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(_count(logs, KEEPER_TOPIC), 0);
        assertEq(_count(logs, REBALANCE_TOPIC), 0);
    }

    /// The closed-gate case (spec-v1.2 4.1, phase F). The store pokes on FLAG_KEEPER alone and never reads the gate
    /// flag (FR-E, TRIGGER, publishes its material forecasts with the gate flag clear, and those must poke), so "a
    /// closed gate never pokes" is FR's rule: FR sets FLAG_KEEPER only on a material publish. A closed gate's publishes
    /// as FR sends them (a downgrade's windDown, then a status: gate flag clear, no FLAG_KEEPER) are written and poke
    /// nothing; the same windDown with FLAG_KEEPER, as FR sent it before phase F, pokes.
    function test_keeper_closedGatePublishesAsFrSendsThem_neverPoke() public {
        _keeperSetUp();
        uint8 kind = T.KIND_TAPE << T.KIND_SHIFT;
        uint8[2] memory sent = [kind | T.FLAG_WIND_DOWN, kind];
        for (uint256 i; i < sent.length; ++i) {
            vm.recordLogs();
            vm.prank(proxy);
            store.setForecast(source, uint64(i + 1), TTL, sent[i], _ids(), _q(1, 2, 3), MODEL_TAG);
            Vm.Log[] memory logs = vm.getRecordedLogs();
            assertEq(_onlyAck(logs).status, T.STATUS_STORED, "written");
            assertEq(_count(logs, KEEPER_TOPIC), 0, "no keeper poke");
            assertEq(_count(logs, REBALANCE_TOPIC), 0, "no run");
        }
        vm.recordLogs();
        vm.prank(proxy);
        store.setForecast(source, 3, TTL, kind | T.FLAG_WIND_DOWN | T.FLAG_KEEPER, _ids(), _q(1, 2, 3), MODEL_TAG);
        assertEq(_count(vm.getRecordedLogs(), KEEPER_TOPIC), 1, "FLAG_KEEPER alone decides");
    }

    function _count(Vm.Log[] memory logs, bytes32 topic) internal pure returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics[0] == topic) ++n;
        }
    }

    /* OWNER AND FUNDING */

    function test_constructor_rejectsBadConfig() public {
        vm.expectRevert(ForecastStore.InvalidConfig.selector);
        new ForecastStore(IPayable(payable(proxy)), address(0), address(morpho), MAX_TTL);
        vm.expectRevert(ForecastStore.InvalidConfig.selector);
        new ForecastStore(IPayable(payable(proxy)), storeOwner, address(morpho), 0);
        vm.expectRevert(ForecastStore.InvalidConfig.selector);
        new ForecastStore(IPayable(payable(proxy)), storeOwner, address(morpho), 1 days + 1);
    }

    function test_ownerFunctions_onlyOwner() public {
        address stranger = makeAddr("stranger");
        vm.startPrank(stranger);
        vm.expectRevert(ForecastStore.Unauthorized.selector);
        store.setSource(stranger, true, new bytes32[](0));
        vm.expectRevert(ForecastStore.Unauthorized.selector);
        store.setKeeperTarget(source, stranger, stranger);
        vm.expectRevert(ForecastStore.Unauthorized.selector);
        store.setMaxTtl(60);
        vm.expectRevert(ForecastStore.Unauthorized.selector);
        store.withdrawNative(payable(stranger), 0);
        vm.expectRevert(ForecastStore.Unauthorized.selector);
        store.transferOwnership(stranger);
        vm.stopPrank();
    }

    function test_setSource_rejectsZeroAddress() public {
        vm.prank(storeOwner);
        vm.expectRevert(ForecastStore.InvalidConfig.selector);
        store.setSource(address(0), true, new bytes32[](0));
    }

    function test_setMaxTtl_bounds() public {
        vm.startPrank(storeOwner);
        vm.expectRevert(ForecastStore.InvalidConfig.selector);
        store.setMaxTtl(0);
        vm.expectRevert(ForecastStore.InvalidConfig.selector);
        store.setMaxTtl(1 days + 1);
        store.setMaxTtl(60);
        vm.stopPrank();
        assertEq(store.maxTtl(), 60);
        Ack memory ack = _call(1, 61, T.FLAG_GATE_OPEN, _ids(), _q(1, 2, 3));
        assertEq(ack.status, T.STATUS_CLAMPED);
    }

    function test_transferOwnership_isTwoStep() public {
        address next = makeAddr("next");
        vm.prank(storeOwner);
        store.transferOwnership(next);
        assertEq(store.owner(), storeOwner);
        vm.expectRevert(ForecastStore.Unauthorized.selector);
        store.acceptOwnership();
        vm.prank(next);
        store.acceptOwnership();
        assertEq(store.owner(), next);
        assertEq(store.pendingOwner(), address(0));
    }

    function test_funding_proxyPullsAndOwnerWithdraws() public {
        vm.deal(address(store), 0.02 ether);
        vm.prank(makeAddr("stranger"));
        vm.expectRevert();
        store.pay(1);

        vm.prank(proxy);
        store.pay(0.005 ether);
        assertEq(proxy.balance, 0.005 ether, "the proxy charges the store");

        address payable treasury = payable(makeAddr("treasury"));
        vm.prank(storeOwner);
        store.withdrawNative(treasury, 0.015 ether);
        assertEq(treasury.balance, 0.015 ether);
        assertEq(address(store).balance, 0);
    }
}
