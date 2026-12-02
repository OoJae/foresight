// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { AbstractPayer } from "@reactive/src/base/AbstractPayer.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";

import { IMorpho } from "@morpho-blue/interfaces/IMorpho.sol";

import { IForecastStore, ForesightTypes as T } from "../interfaces/IForecastStore.sol";

/// @notice Base's BaseTime predeploy (0x4200000000000000000000000000000000000030).
interface IBaseTime {
    function timestampMs() external view returns (uint64);
}

/// @notice The team allocator's keeper entry point (`ReactiveAllocator.poke`, returning its `Status`).
interface IKeeperPokable {
    function poke(address vault) external returns (uint8);
}

/// @title ForecastStore
/// @notice Destination-side store of Foresight's q90 utilization forecasts. A `ForesightReactive` instance on Reactive
/// Network publishes with a `setForecast` callback; `ForesightStrategy` reads the latest forecast with `getMany` inside
/// the team allocator's plan. One store serves any number of sources (reactive contracts); each source's data is
/// separate. See docs/vault.md.
/// @dev Invariants (tests in test/vault/ForecastStore.t.sol):
/// - `setForecast` reverts only on authentication: the caller must be the callback proxy and the injected `rvmId` an
///   allowed source. Everything after authentication is acknowledged with exactly one `ForecastAck`, never reverted, so
///   a bad publish can never turn into a callback failure that the reactive side would mistake for a lost callback.
/// - Epochs are strictly increasing per source; an older or equal epoch is acked `Stale` and writes nothing.
/// - `validUntil = block.timestamp + min(ttl, maxTtl)` is computed here, on the vault chain, so an expired forecast
///   fails closed to the bot plan with no callback at all.
/// - Callbacks never pay a zero-to-non-zero SSTORE: `setSource` primes every slot a publish writes with a non-zero
///   sentinel, so a cold publish pays 2.9k (not 22.1k) per slot and the first forecast fits the same gas limit as every
///   later one. Each slot is written once per publish.
/// Payment follows reactive-lib-omni's `AbstractPayer`: the callback proxy charges this contract with `pay`, and this
/// contract pays from its own balance. Keep that balance small (docs/vault.md, trust table) and withdraw the rest.
contract ForecastStore is AbstractPayer, IForecastStore {
    // Zero-initialized locals are intended, as in the team's code (its foundry.toml excludes this lint).
    // forge-lint: disable-start(uninitialized-local)
    /// @notice Base's BaseTime predeploy. `timestampMs()` returns the block time in milliseconds.
    address public constant BASE_TIME = 0x4200000000000000000000000000000000000030;
    /// @notice Upper bound for `maxTtl`.
    uint32 public constant MAX_TTL_LIMIT = 1 days;
    /// @notice Gas left back when the keeper fallback pokes the allocator, so the store always finishes its own call.
    uint256 public constant KEEPER_GAS_RESERVE = 30_000;
    /// @dev Gas caps for the view calls made while acknowledging. A misbehaving target can only lose its own data.
    uint256 internal constant BASE_TIME_GAS = 30_000;
    uint256 internal constant MORPHO_READ_GAS = 30_000;
    /// @dev Written to a never-published tag slot by `setSource` (read back as 0 while the source's epoch is 0).
    bytes32 internal constant TAG_SENTINEL = bytes32(uint256(1));

    /// @dev A source's header, packed into one slot: epoch | validUntil << 64 | flags << 128 | allowed << 136 |
    /// primed << 137. `primed` keeps the slot non-zero before the first publish.
    struct Head {
        uint64 epoch;
        uint64 validUntil;
        uint8 flags;
        bool allowed;
        bool primed;
    }

    /// @dev One forecast, packed into one slot: q90 | epoch << 64 | primed << 128. A q90 counts only while its epoch
    /// is the source's current epoch, so ids left out of a later publish read as "no forecast" without being cleared.
    struct Cell {
        uint64 q90;
        uint64 epoch;
        bool primed;
    }

    /// @notice Where the keeper fallback pokes for a source: `allocator.poke(vault)`.
    struct KeeperTarget {
        address allocator;
        address vault;
    }

    /// @notice Morpho Blue, whose totals for the published ids are returned in every ack (lab). Zero on mainnet, where
    /// the ack carries no totals.
    address public immutable morpho;

    address public owner;
    address public pendingOwner;
    /// @notice Longest validity a publish may ask for, in seconds.
    uint32 public maxTtl;

    /// @dev Packed `Head` and `Cell` slots (see `_packHead`, `_packCell`): one SSTORE per slot per publish.
    mapping(address source => uint256) internal _heads;
    mapping(address source => bytes32) internal _tags;
    mapping(address source => mapping(bytes32 id => uint256)) internal _cells;
    mapping(address source => KeeperTarget) public keeperTarget;

    event SourceSet(address indexed source, bool allowed, uint256 primedIds);
    event KeeperTargetSet(address indexed source, address indexed allocator, address indexed vault);
    /// @notice The keeper fallback's outcome. `status` is the allocator's `Status` when `success`, else 0.
    event KeeperPoked(
        address indexed source, address indexed allocator, address indexed vault, bool success, uint8 status
    );
    event MaxTtlSet(uint32 maxTtl);
    event OwnershipTransferStarted(address indexed newOwner);
    event OwnershipTransferred(address indexed newOwner);

    error Unauthorized();
    /// @notice The callback's injected `rvmId` is not an allowed source.
    error UnknownSource(address rvmId);
    error InvalidConfig();

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @param callbackProxy The Reactive callback proxy on this chain (Base Sepolia
    /// 0x476F44b11F5C942c58f4c8E3d0300E5710743585; Base 0xCc780DdE33f56f55dE778D42c930959374a4a068).
    /// @param owner_ The administrator: manages sources, the keeper fallback, `maxTtl` and the native balance.
    /// @param morpho_ Morpho Blue for ack totals (lab), or zero (mainnet).
    /// @param maxTtl_ Longest validity a publish may ask for, in seconds.
    // `morpho_` is zero on mainnet by design (the ack then carries no totals).
    // forge-lint: disable-next-item(missing-zero-check)
    constructor(IPayable callbackProxy, address owner_, address morpho_, uint32 maxTtl_)
        payable
        AbstractPayer(callbackProxy)
    {
        if (address(callbackProxy) == address(0) || owner_ == address(0) || maxTtl_ == 0 || maxTtl_ > MAX_TTL_LIMIT) revert InvalidConfig();
        owner = owner_;
        morpho = morpho_;
        maxTtl = maxTtl_;
        emit OwnershipTransferred(owner_);
        emit MaxTtlSet(maxTtl_);
    }

    /* CALLBACK */

    /// @inheritdoc IForecastStore
    /// @dev Status, in order of precedence: `Malformed` (length mismatch or more than MAX_IDS ids), `Stale` (epoch not
    /// above the stored one), `Cleared` (no ids), `Clamped` (a q90 above WAD or a ttl above `maxTtl` was cut), `Stored`.
    /// Malformed and Stale write nothing. With FLAG_KEEPER set and something written, the store then pokes the
    /// source's keeper target (the fallback for an unavailable nested RR poke), never reverting.
    function setForecast(
        address rvmId,
        uint64 epoch,
        uint32 ttl,
        uint8 flags,
        bytes32[] calldata ids,
        uint64[] calldata q90,
        bytes32 modelTag
    ) external onlyServiceProvider {
        Head memory head = _unpackHead(_heads[rvmId]);
        if (!head.allowed) revert UnknownSource(rvmId);

        uint8 status = _store(rvmId, head, epoch, ttl, flags, ids, q90, modelTag);
        // The only calls before the ack are gas-capped staticcalls (BaseTime, Morpho): nothing can reenter.
        // forge-lint: disable-next-line(reentrancy-events)
        emit ForecastAck(rvmId, epoch, status, _nowMs(), flags, modelTag, _states(ids));

        if (flags & T.FLAG_KEEPER != 0 && status != T.STATUS_STALE && status != T.STATUS_MALFORMED) {
            _keeperPoke(rvmId);
        }
    }

    /* VIEWS */

    /// @inheritdoc IForecastStore
    /// @dev A source that is no longer allowed reads as expired with a closed gate (its data is kept, so re-allowing it
    /// keeps epochs monotonic).
    function getMany(address source, bytes32[] calldata ids)
        external
        view
        returns (SourceState memory header, uint64[] memory q90)
    {
        Head memory head = _unpackHead(_heads[source]);
        header.epoch = head.epoch;
        if (head.allowed) {
            header.validUntil = head.validUntil;
            header.flags = head.flags;
        }
        if (head.epoch != 0) header.modelTag = _tags[source];

        q90 = new uint64[](ids.length);
        if (!head.allowed || head.epoch == 0) return (header, q90);
        mapping(bytes32 => uint256) storage cells = _cells[source];
        for (uint256 i; i < ids.length; ++i) {
            Cell memory c = _unpackCell(cells[ids[i]]);
            if (c.epoch == head.epoch) q90[i] = c.q90;
        }
    }

    /// @inheritdoc IForecastStore
    function isSource(address source) external view returns (bool) {
        return _unpackHead(_heads[source]).allowed;
    }

    /// @notice Whether the slots a publish of `ids` by `source` would write are all non-zero (primed or written).
    function isPrimed(address source, bytes32[] calldata ids) external view returns (bool) {
        if (_heads[source] == 0 || _tags[source] == bytes32(0)) return false;
        for (uint256 i; i < ids.length; ++i) {
            if (_cells[source][ids[i]] == 0) return false;
        }
        return true;
    }

    /* OWNER */

    /// @notice Allows or revokes a source (a reactive contract, as injected in `rvmId`) and primes the slots its
    /// publishes of `primeIds` will write. Calling it again with new ids primes them too; data and epochs are kept.
    /// @dev Revoking takes effect for readers at once: `getMany` reports a revoked source as expired and gate-closed.
    function setSource(address source, bool allowed, bytes32[] calldata primeIds) external onlyOwner {
        if (source == address(0)) revert InvalidConfig();
        Head memory head = _unpackHead(_heads[source]);
        head.allowed = allowed;
        head.primed = true;
        _heads[source] = _packHead(head);
        if (_tags[source] == bytes32(0)) _tags[source] = TAG_SENTINEL;
        mapping(bytes32 => uint256) storage cells = _cells[source];
        for (uint256 i; i < primeIds.length; ++i) {
            if (cells[primeIds[i]] == 0) cells[primeIds[i]] = _packCell(Cell(0, 0, true));
        }
        emit SourceSet(source, allowed, primeIds.length);
    }

    /// @notice Sets (or, with a zero allocator, removes) the keeper fallback for `source`. The allocator's owner must
    /// also `setKeeper(store, true)` for the poke to succeed.
    function setKeeperTarget(address source, address allocator, address vault) external onlyOwner {
        // A zero allocator removes the target.
        // forge-lint: disable-next-line(missing-zero-check)
        keeperTarget[source] = KeeperTarget(allocator, vault);
        emit KeeperTargetSet(source, allocator, vault);
    }

    function setMaxTtl(uint32 newMaxTtl) external onlyOwner {
        if (newMaxTtl == 0 || newMaxTtl > MAX_TTL_LIMIT) revert InvalidConfig();
        maxTtl = newMaxTtl;
        emit MaxTtlSet(newMaxTtl);
    }

    /// @dev Two-step: `newOwner` must call `acceptOwnership`; zero cancels a pending transfer.
    // forge-lint: disable-next-item(missing-zero-check)
    function transferOwnership(address newOwner) external onlyOwner {
        pendingOwner = newOwner;
        emit OwnershipTransferStarted(newOwner);
    }

    function acceptOwnership() external {
        if (msg.sender != pendingOwner) revert Unauthorized();
        owner = msg.sender;
        pendingOwner = address(0);
        emit OwnershipTransferred(msg.sender);
    }

    /* FUNDING */

    /// @notice Settles callback debt with this contract's balance. A contract in debt receives no callbacks.
    function coverDebt() external {
        _coverDebt();
    }

    function withdrawNative(address payable to, uint256 amount) external onlyOwner {
        _pay(to, amount);
    }

    /* INTERNAL */

    // Narrowing casts below unpack fields this contract packed, or follow an explicit range check.
    // forge-lint: disable-start(unsafe-typecast)

    function _store(
        address source,
        Head memory head,
        uint64 epoch,
        uint32 ttl,
        uint8 flags,
        bytes32[] calldata ids,
        uint64[] calldata q90,
        bytes32 modelTag
    ) internal returns (uint8 status) {
        uint256 n = ids.length;
        if (n != q90.length || n > T.MAX_IDS) return T.STATUS_MALFORMED;
        if (epoch <= head.epoch) return T.STATUS_STALE;

        _tags[source] = modelTag;
        if (n == 0) {
            _heads[source] = _packHead(Head(epoch, 0, flags, true, true));
            return T.STATUS_CLEARED;
        }

        status = T.STATUS_STORED;
        uint32 cap = maxTtl;
        if (ttl > cap) {
            ttl = cap;
            status = T.STATUS_CLAMPED;
        }
        mapping(bytes32 => uint256) storage cells = _cells[source];
        for (uint256 i; i < n; ++i) {
            uint64 q = q90[i];
            if (q > T.WAD) {
                q = uint64(T.WAD);
                status = T.STATUS_CLAMPED;
            }
            cells[ids[i]] = _packCell(Cell(q, epoch, true));
        }
        _heads[source] = _packHead(Head(epoch, uint64(block.timestamp) + ttl, flags, true, true));
    }

    function _packHead(Head memory h) internal pure returns (uint256) {
        return uint256(h.epoch) | uint256(h.validUntil) << 64 | uint256(h.flags) << 128
            | (h.allowed ? uint256(1) << 136 : 0) | (h.primed ? uint256(1) << 137 : 0);
    }

    function _unpackHead(uint256 w) internal pure returns (Head memory h) {
        h.epoch = uint64(w);
        h.validUntil = uint64(w >> 64);
        h.flags = uint8(w >> 128);
        h.allowed = (w >> 136) & 1 == 1;
        h.primed = (w >> 137) & 1 == 1;
    }

    function _packCell(Cell memory c) internal pure returns (uint256) {
        return uint256(c.q90) | uint256(c.epoch) << 64 | (c.primed ? uint256(1) << 128 : 0);
    }

    function _unpackCell(uint256 w) internal pure returns (Cell memory c) {
        c.q90 = uint64(w);
        c.epoch = uint64(w >> 64);
        c.primed = (w >> 128) & 1 == 1;
    }

    /// @dev BaseTime milliseconds where the predeploy answers, else `block.timestamp * 1000`. A call to an address
    /// without code succeeds with no return data, so the size check also covers chains without BaseTime.
    function _nowMs() internal view returns (uint64 ms) {
        bytes4 selector = IBaseTime.timestampMs.selector;
        bool ok;
        uint256 value;
        assembly ("memory-safe") {
            mstore(0x00, selector)
            ok := staticcall(BASE_TIME_GAS, BASE_TIME, 0x00, 0x04, 0x00, 0x20)
            if lt(returndatasize(), 0x20) { ok := 0 }
            value := mload(0x00)
        }
        if (ok && value != 0 && value <= type(uint64).max) return uint64(value);
        return uint64(block.timestamp) * 1000;
    }

    /// @dev Morpho totals for each id (lab), or nothing (no Morpho configured, or more ids than a publish may carry).
    function _states(bytes32[] calldata ids) internal view returns (MarketState[] memory states) {
        address m = morpho;
        if (m == address(0) || ids.length > T.MAX_IDS) return states;
        states = new MarketState[](ids.length);
        for (uint256 i; i < ids.length; ++i) {
            bytes32 id = ids[i];
            states[i].id = id;
            (states[i].totalSupplyAssets, states[i].totalBorrowAssets) = _marketTotals(m, id);
        }
    }

    /// @dev `Morpho.market(id)` returns (totalSupplyAssets, totalSupplyShares, totalBorrowAssets, ...). Zeros if the
    /// call fails or answers short.
    function _marketTotals(address m, bytes32 id) internal view returns (uint128 supply, uint128 borrow) {
        bytes4 selector = IMorpho.market.selector;
        assembly ("memory-safe") {
            let ptr := mload(0x40)
            mstore(ptr, selector)
            mstore(add(ptr, 0x04), id)
            let ok := staticcall(MORPHO_READ_GAS, m, ptr, 0x24, ptr, 0x60)
            if and(ok, iszero(lt(returndatasize(), 0xc0))) {
                supply := and(mload(ptr), 0xffffffffffffffffffffffffffffffff)
                borrow := and(mload(add(ptr, 0x40)), 0xffffffffffffffffffffffffffffffff)
            }
        }
    }

    /// @dev `allocator.poke(vault)` with all gas but `KEEPER_GAS_RESERVE`, copying at most one word back.
    function _keeperPoke(address source) internal {
        KeeperTarget memory t = keeperTarget[source];
        if (t.allocator == address(0)) return;
        uint256 g = gasleft();
        bool ok;
        uint256 status;
        if (g > KEEPER_GAS_RESERVE) {
            bytes4 selector = IKeeperPokable.poke.selector;
            address allocator = t.allocator;
            address vault = t.vault;
            assembly ("memory-safe") {
                let ptr := mload(0x40)
                mstore(ptr, selector)
                mstore(add(ptr, 0x04), vault)
                ok := call(sub(g, KEEPER_GAS_RESERVE), allocator, 0, ptr, 0x24, ptr, 0x20)
                if lt(returndatasize(), 0x20) { ok := 0 }
                if ok { status := mload(ptr) }
            }
        }
        // The event reports the outcome of the call just made; the store holds no state the call could corrupt.
        // forge-lint: disable-next-line(reentrancy-events)
        emit KeeperPoked(source, t.allocator, t.vault, ok, ok && status <= type(uint8).max ? uint8(status) : 0);
    }

    // forge-lint: disable-end(unsafe-typecast)
    // forge-lint: disable-end(uninitialized-local)
}
