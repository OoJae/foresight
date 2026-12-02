// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @notice One mainnet log inside a frame. The driver re-emits `topics` and `data` exactly as they are here.
/// @param logIndex The log's index in its mainnet block (provenance and the hash chain only).
/// @param topics 0 to 4 topics.
struct SrcLog {
    uint32 logIndex;
    bytes32[] topics;
    bytes data;
}

/// @notice One mainnet transaction: every tape log it emitted, in log order.
/// @param seq Position of the frame in the tape (0, 1, 2, ...). The driver applies frames strictly in order.
/// @param srcBlock Mainnet block number.
/// @param tapeTime Mainnet block timestamp, in seconds.
/// @param srcTxHash Mainnet transaction hash.
struct Frame {
    uint64 seq;
    uint64 srcBlock;
    uint64 tapeTime;
    bytes32 srcTxHash;
    SrcLog[] logs;
}

/// @notice One tick boundary: archive truth at `tapeTime = fromTime + tickNo * tickSeconds`.
/// @param truth Layout in `TapeFormat` (TRUTH_*).
struct Tick {
    uint64 tickNo;
    uint64 tapeTime;
    uint256[] truth;
}

/// @notice Everything `TapeDriver.openTape` needs. `truth0` is tick 0, the snapshot the clones are seeded from.
/// @param tapeId Tape identifier, e.g. keccak256("kelpdao-2026-04-18").
/// @param tapeHash The committed hash chain over every log of the tape (`TapeFormat.chain`); compared at close.
/// @param srcChainId Origin chain of the tape (1 for Ethereum).
/// @param srcMorpho Morpho Blue on the origin chain (provenance only).
/// @param marketIds Mainnet market ids in role order (M1, M2, L).
/// @param feeWad Mainnet market fees in role order, WAD (for the tape supply index).
/// @param aaveReserve The Aave reserve whose `ReserveDataUpdated` logs (topic1) are filtered and re-emitted.
/// @param aaveReserveFactorBps Its reserve factor, for u = liquidityRate / (variableBorrowRate * (1 - RF)).
/// @param flags `TapeFormat.FLAG_*`.
/// @param trueUpWad Interest gap, as a fraction of clone supply, above which a tick trues the clone up (WAD).
/// @param trackingTolWad Null-vault tracking tolerance on |u_clone - u_mainnet| (WAD); breaches are logged.
/// @param paceSpeed Pacing: a frame or tick may not land before its tape time divided by this speed, measured from
/// the open (wall clock). 0 disables pacing (Foundry and fast rehearsals).
struct OpenParams {
    bytes32 tapeId;
    bytes32 tapeHash;
    uint256 srcChainId;
    address srcMorpho;
    uint64 fromBlock;
    uint64 toBlock;
    uint64 fromTime;
    uint32 tickSeconds;
    bytes32[3] marketIds;
    uint64[3] feeWad;
    address aaveReserve;
    uint16 aaveReserveFactorBps;
    uint8 flags;
    uint64 trueUpWad;
    uint64 trackingTolWad;
    uint32 paceSpeed;
    string label;
    Tick truth0;
}

/// @title TapeFormat
/// @notice Constants and pure helpers shared by the TapeDriver, its tests, the encoder (tape/encode_frames.ts) and
/// the Reactive side, which decodes `TapeTick.truth`.
///
/// `TapeTick.truth` layout (uint256[], length 2 + 2 * nMarkets, nMarkets = 3 in role order M1, M2, L):
///   truth[0]           = srcBlock: the archive block the totals were read at (last block with timestamp <= tick time)
///   truth[1 + 2i]      = mainnet market id of role i (bytes32 as uint256)
///   truth[2 + 2i]      = totalSupplyAssets << 128 | totalBorrowAssets   (stored totals, as `Morpho.market(id)`)
///   truth[1 + 2n]      = Aave liquidityRate << 128 | variableBorrowRate   (RAY, 0 if the tape has no Aave data)
library TapeFormat {
    /* ---- mainnet topic0s (byte-identical re-emission; the driver routes on them) ---- */
    bytes32 internal constant MORPHO_SUPPLY = 0xedf8870433c83823eb071d3df1caa8d008f12f6440918c20d75a3602cda30fe0;
    bytes32 internal constant MORPHO_WITHDRAW = 0xa56fc0ad5702ec05ce63666221f796fb62437c32db1aa1aa075fc6484cf58fbf;
    bytes32 internal constant MORPHO_BORROW = 0x570954540bed6b1304a87dfe815a5eda4a648f7097a16240dcd85c9b5fd42a43;
    bytes32 internal constant MORPHO_REPAY = 0x52acb05cebbd3cd39715469f22afbf5a17496295ef3bc9bb5944056c63ccaa09;
    bytes32 internal constant MORPHO_ACCRUE = 0x9d9bd501d0657d7dfe415f779a620a62b78bc508ddc0891fbbd8b7ac0f8fce87;
    bytes32 internal constant MORPHO_LIQUIDATE = 0xa4946ede45d0c6f06a0f5ce92c9ad3b4751452d2fe0e25010783bcab57a67e41;
    bytes32 internal constant AAVE_RESERVE_DATA_UPDATED =
        0x804c9b842b2748a22bb64b345453a3de7ca54a6ca45ce00d415894979e22897a;

    /// @dev keccak256("TapeTick(bytes32,uint64,uint64,uint256[])"), pinned by the spec (section 5.1).
    bytes32 internal constant TAPE_TICK_TOPIC = 0xa0760130e9c4d07d21bd5a4f2ffa502da29354a73755c68d0bfb746d64e59eab;

    /* ---- roles, triplets, arms ---- */
    uint256 internal constant N_ROLES = 3; // M1 (wstETH/WETH 96.5), M2 (weETH/WETH 94.5), L (wstETH/WETH 94.5)
    uint256 internal constant N_TRIPLETS = 4; // one per arm: A, C2, B, D
    uint256 internal constant N_CLONES = 12; // market index = triplet * 3 + role
    uint8 internal constant ROLE_M1 = 0;
    uint8 internal constant ROLE_M2 = 1;
    uint8 internal constant ROLE_L = 2;
    uint256 internal constant TRUTH_LENGTH = 2 + 2 * N_ROLES;

    /* ---- open flags ---- */
    /// @dev Run-demand rule: while mainnet u >= 99%, exogenous lenders also take any clone free liquidity above
    /// mainnet's (section 7.1).
    uint8 internal constant FLAG_RUN_DEMAND = 1 << 0;
    /// @dev Interest true-up at ticks (section 7.1).
    uint8 internal constant FLAG_TRUE_UP = 1 << 1;
    /// @dev Null-vault rehearsal: the probe is not called (no depositor flows), tracking breaches are logged.
    uint8 internal constant FLAG_NULL_VAULT = 1 << 2;
    /// @dev Re-emit Aave ReserveDataUpdated only on a >= 0.25 pp change of u or every 5 minutes of tape time.
    uint8 internal constant FLAG_AAVE_FILTER = 1 << 3;
    uint8 internal constant FLAGS_DEFAULT = FLAG_RUN_DEMAND | FLAG_TRUE_UP | FLAG_AAVE_FILTER;

    /* ---- TapeAction kinds ---- */
    uint8 internal constant ACT_SUPPLY = 0;
    uint8 internal constant ACT_WITHDRAW = 1;
    uint8 internal constant ACT_BORROW = 2;
    uint8 internal constant ACT_REPAY = 3;
    /// @dev Liquidate: repaid plus bad-debt assets repaid by the exogenous borrower.
    uint8 internal constant ACT_LIQ_REPAY = 4;
    /// @dev Liquidate: bad-debt assets withdrawn by the exogenous lender (bad debt leaves supply too).
    uint8 internal constant ACT_LIQ_WITHDRAW = 5;
    /// @dev An earlier unserved exogenous withdrawal, served now.
    uint8 internal constant ACT_RETRY_WITHDRAW = 6;
    /// @dev An earlier unserved exogenous borrow, served now.
    uint8 internal constant ACT_RETRY_BORROW = 7;
    /// @dev Run-demand rule.
    uint8 internal constant ACT_RUN_DEMAND = 8;
    uint8 internal constant ACT_TRUEUP_SUPPLY = 9;
    uint8 internal constant ACT_TRUEUP_BORROW = 10;
    uint8 internal constant ACT_TRUEUP_REPAY = 11;
    uint8 internal constant ACT_TRUEUP_WITHDRAW = 12;
    uint8 internal constant ACT_SEED_SUPPLY = 13;
    uint8 internal constant ACT_SEED_BORROW = 14;
    uint8 internal constant ACT_SEED_REPAY = 15;
    uint8 internal constant ACT_SEED_WITHDRAW = 16;

    /* ---- numbers ---- */
    uint256 internal constant WAD = 1e18;
    uint256 internal constant RAY = 1e27;
    /// @dev 99% in WAD: the run-demand threshold.
    uint256 internal constant RUN_U_WAD = 0.99e18;
    /// @dev 0.25 pp in WAD: the Aave re-emission threshold.
    uint256 internal constant AAVE_DELTA_WAD = 0.0025e18;
    /// @dev 5 minutes of tape time: the Aave re-emission heartbeat.
    uint64 internal constant AAVE_HEARTBEAT = 300;

    /// @notice The hash chain step over one log: keccak256(abi.encode(prev, chainId, txHash, logIndex, topics, data)).
    function chain(
        bytes32 prev,
        uint256 chainId,
        bytes32 txHash,
        uint256 logIndex,
        bytes32[] calldata topics,
        bytes calldata data
    ) internal pure returns (bytes32) {
        return keccak256(abi.encode(prev, chainId, txHash, logIndex, topics, data));
    }

    /// @notice The schedule chain step over one tick (tick 0 at the open included): keccak256(abi.encode(prev, 1,
    /// tickNo, tapeTime, truth)). Binds the TapeTick truth the reactive side adopts as u_T, and the tick's time.
    function chainTick(bytes32 prev, uint64 tickNo, uint64 tapeTime, uint256[] calldata truth)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(prev, uint8(1), tickNo, tapeTime, truth));
    }

    /// @notice The schedule chain step over one frame header: keccak256(abi.encode(prev, 2, seq, srcBlock, tapeTime,
    /// srcTxHash)). Binds when each transaction is replayed relative to the ticks (its tick window).
    function chainFrame(bytes32 prev, uint64 seq, uint64 srcBlock, uint64 tapeTime, bytes32 srcTxHash)
        internal
        pure
        returns (bytes32)
    {
        return keccak256(abi.encode(prev, uint8(2), seq, srcBlock, tapeTime, srcTxHash));
    }

    /// @notice Order in which the four triplets receive a frame's actions: a permutation of (0, 1, 2, 3) chosen by
    /// `uint256(seed) % 24` through the Lehmer code, packed one byte per position (position k at byte k).
    function tripletOrder(bytes32 seed) internal pure returns (uint256 packed) {
        uint256 idx = uint256(seed) % 24;
        uint256 pool = 0x03020100; // remaining triplets, one per byte
        uint256 n = 4;
        uint256 fact = 6;
        for (uint256 k; k < 4; ++k) {
            uint256 d = idx / fact;
            idx %= fact;
            uint256 pick = (pool >> (8 * d)) & 0xff;
            packed |= pick << (8 * k);
            // remove byte d from the pool
            uint256 low = pool & ((1 << (8 * d)) - 1);
            uint256 high = pool >> (8 * (d + 1));
            pool = low | (high << (8 * d));
            --n;
            if (n > 0) fact /= n;
        }
    }

    /// @notice Seed of a frame's permutation.
    function frameSeed(bytes32 tapeId, uint64 seq, bytes32 srcTxHash) internal pure returns (bytes32) {
        return keccak256(abi.encode(tapeId, seq, srcTxHash));
    }

    /// @notice Seed of a tick's permutation (true-ups).
    function tickSeed(bytes32 tapeId, uint64 tickNo) internal pure returns (bytes32) {
        return keccak256(abi.encode(tapeId, "tick", tickNo));
    }
}
