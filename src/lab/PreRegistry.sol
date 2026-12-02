// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title PreRegistry
/// @notice Commit-only, append-only on-chain registry (Lasna) of what Foresight fixes before each run: the seed
/// block, the tape hashes, PREREG.md, the config hash, the initial weights hash and the official addresses. Block
/// order proves each commitment came first. Nothing can be edited or removed.
/// @dev The seed block is committed with `commitFutureBlock`, which only accepts a block that is still in the future,
/// so the seed `keccak256(blockhash(X))` was unknown when it was fixed. Anyone can `revealSeed` it within 256 blocks
/// of X, which stores it here for good.
contract PreRegistry {
    bytes32 public constant KIND_SEED_BLOCK = "SEED_BLOCK";
    bytes32 public constant KIND_TAPE = "TAPE";
    bytes32 public constant KIND_PREREG = "PREREG";
    bytes32 public constant KIND_CONFIG = "CONFIG";
    bytes32 public constant KIND_WEIGHTS = "WEIGHTS";
    bytes32 public constant KIND_ADDRESSES = "ADDRESSES";

    struct Entry {
        bytes32 kind;
        bytes32 hash;
        uint64 blockNumber;
        uint64 timestamp;
        bool futureBlock;
    }

    address public owner;
    address public pendingOwner;
    Entry[] internal _entries;
    /// @notice Seeds revealed from future-block commitments, by entry index.
    mapping(uint256 index => bytes32) public seedOf;

    /// @notice Pinned by the spec (section 3.1).
    event Committed(bytes32 indexed kind, bytes32 indexed hash, string uri);
    event SeedRevealed(uint256 indexed index, uint64 indexed blockNumber, bytes32 seed);
    event OwnershipTransferStarted(address indexed newOwner);
    event OwnershipTransferred(address indexed newOwner);

    error Unauthorized();
    /// @notice The committed block must still be in the future.
    error NotFuture(uint64 blockNumber, uint256 current);
    error NotAFutureBlockCommitment();
    /// @notice The block hash is not available: too early (block not mined) or too late (older than 256 blocks).
    error SeedUnavailable(uint64 blockNumber, uint256 current);
    error AlreadyRevealed();
    error NoEntry(bytes32 kind);

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    constructor(address owner_) {
        owner = owner_;
        emit OwnershipTransferred(owner_);
    }

    /// @notice Appends a commitment. `uri` points to the committed document (repo path at a commit, IPFS, ...).
    function commit(bytes32 kind, bytes32 hash, string calldata uri) external onlyOwner returns (uint256 index) {
        return _append(kind, hash, false, uri);
    }

    /// @notice Commits a future block number (stored as `hash = bytes32(blockNumber)`), e.g. the seed block X.
    function commitFutureBlock(bytes32 kind, uint64 blockNumber, string calldata uri)
        external
        onlyOwner
        returns (uint256 index)
    {
        if (blockNumber <= block.number) revert NotFuture(blockNumber, block.number);
        return _append(kind, bytes32(uint256(blockNumber)), true, uri);
    }

    /// @notice Stores the seed `keccak256(blockhash(X))` of future-block commitment `index`. Anyone may call it, after
    /// block X and within 256 blocks of it.
    function revealSeed(uint256 index) external returns (bytes32 seed) {
        Entry memory e = _entries[index];
        if (!e.futureBlock) revert NotAFutureBlockCommitment();
        if (seedOf[index] != bytes32(0)) revert AlreadyRevealed();
        uint64 x = uint64(uint256(e.hash));
        bytes32 bh = blockhash(x);
        if (bh == bytes32(0)) revert SeedUnavailable(x, block.number);
        seed = keccak256(abi.encode(bh));
        seedOf[index] = seed;
        emit SeedRevealed(index, x, seed);
    }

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

    /* VIEWS */

    function count() external view returns (uint256) {
        return _entries.length;
    }

    function entry(uint256 index) external view returns (Entry memory) {
        return _entries[index];
    }

    /// @notice The most recent entry of `kind` (reverts if none).
    function latest(bytes32 kind) external view returns (uint256 index, Entry memory e) {
        for (uint256 i = _entries.length; i > 0; --i) {
            if (_entries[i - 1].kind == kind) return (i - 1, _entries[i - 1]);
        }
        revert NoEntry(kind);
    }

    function _append(bytes32 kind, bytes32 hash, bool futureBlock, string calldata uri) internal returns (uint256 index) {
        index = _entries.length;
        _entries.push(Entry(kind, hash, uint64(block.number), uint64(block.timestamp), futureBlock));
        emit Committed(kind, hash, uri);
    }
}
