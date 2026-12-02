// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @title PreRegistry
/// @notice Commit-only, append-only on-chain registry (Lasna) of what Foresight fixes before each run: the seed
/// block, the tape hashes, PREREG.md, the config hash, the initial weights hash and the official addresses. Block
/// order proves each commitment came first. Nothing can be edited or removed.
/// @dev The seed block is committed with `commitFutureBlock`, which only accepts a block that is still in the future,
/// so the seed `keccak256(blockhash(X))` was unknown when it was fixed. Anyone can `revealSeed` it within 256 blocks
/// of X, which stores it here for good. There is exactly one seed-block commitment (KIND_SEED_BLOCK): a second one
/// reverts, so the operator cannot commit several future blocks and pick the seed it prefers. If nobody reveals it
/// within 256 blocks, the official seed is still keccak256(abi.encode(blockhash(X))), checkable off-chain.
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
    /// @notice Index + 1 of the one KIND_SEED_BLOCK commitment (0 = none yet).
    uint256 public seedBlockEntry;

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
    /// @notice The seed block can be committed once, and only with `commitFutureBlock`.
    error SeedBlockAlreadyCommitted(uint256 index);

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    constructor(address owner_) {
        owner = owner_;
        emit OwnershipTransferred(owner_);
    }

    /// @notice Appends a commitment. `uri` points to the committed document (repo path at a commit, IPFS, ...).
    /// KIND_SEED_BLOCK is refused here: the seed block must be a future-block commitment.
    function commit(bytes32 kind, bytes32 hash, string calldata uri) external onlyOwner returns (uint256 index) {
        if (kind == KIND_SEED_BLOCK) revert NotAFutureBlockCommitment();
        return _append(kind, hash, false, uri);
    }

    /// @notice Commits a future block number (stored as `hash = bytes32(blockNumber)`), e.g. the seed block X.
    function commitFutureBlock(bytes32 kind, uint64 blockNumber, string calldata uri)
        external
        onlyOwner
        returns (uint256 index)
    {
        if (blockNumber <= block.number) revert NotFuture(blockNumber, block.number);
        if (kind == KIND_SEED_BLOCK) {
            uint256 prev = seedBlockEntry;
            if (prev != 0) revert SeedBlockAlreadyCommitted(prev - 1);
            seedBlockEntry = _entries.length + 1;
        }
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

    /// @notice The official seed block: the one KIND_SEED_BLOCK commitment, its block X and the revealed seed (0 until
    /// `revealSeed`). Reverts if none was committed.
    function seedBlock() external view returns (uint256 index, uint64 blockNumber, bytes32 seed) {
        uint256 e = seedBlockEntry;
        if (e == 0) revert NoEntry(KIND_SEED_BLOCK);
        index = e - 1;
        blockNumber = uint64(uint256(_entries[index].hash));
        seed = seedOf[index];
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
