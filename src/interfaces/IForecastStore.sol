// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title Foresight shared types and the ForecastStore interface.
/// @notice This file is the contract between the Reactive side (ForesightReactive, which publishes) and the vault side
/// (ForecastStore, which stores and acks, and ForesightStrategy, which reads). Changing it changes all three.
///
/// Units: utilization and q90 are WAD (1e18 = 100%) carried in uint64. Times are Base block timestamps in seconds,
/// except `landedAtMs`, which is BaseTime (`0x4200000000000000000000000000000000000030.timestampMs()`) in milliseconds
/// where that predeploy exists, and `block.timestamp * 1000` elsewhere.
library ForesightTypes {
    // ---- publish flags (one byte per publish, applies to every id in it) -------------------------------------------
    /// @dev The source's tier is above CLOSED: the strategy may act on these forecasts.
    uint8 internal constant FLAG_GATE_OPEN = 1 << 0;
    /// @dev Mode: 0 = TRIM (withhold allocations only), 1 = PREPOSITION (also capped deallocations to idle).
    uint8 internal constant FLAG_PREPOSITION = 1 << 1;
    /// @dev The source just downgraded. The last q90 stays in force in TRIM mode until its TTL, then the bot plan.
    uint8 internal constant FLAG_WIND_DOWN = 1 << 2;
    /// @dev Bits 3..4: data kind (see KIND_*). Scoreboards are never pooled across kinds.
    uint8 internal constant KIND_SHIFT = 3;
    uint8 internal constant KIND_MASK = 0x3 << 3;
    /// @dev The store also pokes the allocator (keeper fallback, used only if the nested RR poke is unavailable).
    uint8 internal constant FLAG_KEEPER = 1 << 5;

    uint8 internal constant KIND_MAIN_FORWARD = 0;
    uint8 internal constant KIND_TAPE = 1;
    uint8 internal constant KIND_DEMO = 2;
    /// @dev v1.2 (docs/spec-v1.2.md D28): the KelpDAO showcase tape's scoreboard (TAPE-TEST), which `initState` may
    /// start from the July coverage board. Fits KIND_MASK; the vault side does not read the kind.
    uint8 internal constant KIND_TAPE_TEST = 3;

    // ---- ack statuses ------------------------------------------------------------------------------------------------
    uint8 internal constant STATUS_STORED = 0;
    uint8 internal constant STATUS_CLEARED = 1; // empty ids: the source's forecasts were cleared
    uint8 internal constant STATUS_STALE = 2; // epoch <= stored epoch: nothing written
    uint8 internal constant STATUS_CLAMPED = 3; // stored, but some q90 or the ttl was clamped
    uint8 internal constant STATUS_MALFORMED = 4; // length mismatch or more than MAX_IDS: nothing written

    uint256 internal constant MAX_IDS = 8;
    uint256 internal constant WAD = 1e18;
}

interface IForecastStore {
    /// @notice Header of a source's latest accepted publish.
    struct SourceState {
        uint64 epoch;
        uint64 validUntil; // block.timestamp + min(ttl, maxTtl) at the time it was stored
        uint8 flags;
        bytes32 modelTag; // the publishing model's weightsHash
    }

    /// @notice Destination-side market totals at ack time (lab only; empty on mainnet).
    struct MarketState {
        bytes32 id;
        uint128 totalSupplyAssets;
        uint128 totalBorrowAssets;
    }

    /// @notice Emitted exactly once per authenticated `setForecast`, whatever the outcome.
    /// topic0 = 0x851ff6b28768713261ceeaa4ec99abd41eb1988dba525563e7d70d8530011b07
    event ForecastAck(
        address indexed rc,
        uint64 indexed epoch,
        uint8 status,
        uint64 landedAtMs,
        uint8 flags,
        bytes32 modelTag,
        MarketState[] states
    );

    /// @notice Reactive callback entry point (selector 0x36a79db6). `rvmId` is injected by the network: it is the
    /// address of the reactive contract that requested the callback. Reverts only on authentication.
    function setForecast(
        address rvmId,
        uint64 epoch,
        uint32 ttl,
        uint8 flags,
        bytes32[] calldata ids,
        uint64[] calldata q90,
        bytes32 modelTag
    ) external;

    /// @notice The latest header and q90 per id for `source`. A q90 of 0 means "no forecast for this id".
    /// Callers must check `header.validUntil >= block.timestamp` and `header.flags & FLAG_GATE_OPEN`.
    function getMany(address source, bytes32[] calldata ids)
        external
        view
        returns (SourceState memory header, uint64[] memory q90);

    function isSource(address source) external view returns (bool);
}
