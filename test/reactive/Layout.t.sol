// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { Vm } from "forge-std/Vm.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import {
    FR, FRStorage, Layout, Market, ThetaV12, ScoreBoard, Scored
} from "../../src/reactive/lib/FRStorage.sol";
import { ForesightScore } from "../../src/reactive/lib/ForesightScore.sol";
import { Pack } from "../../src/reactive/lib/Pack.sol";
import { Q } from "../../src/reactive/lib/Q.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @dev Emits the overloaded v1.2 events, whose `.selector` Solidity cannot name, so that their topics can be read.
contract V12Emitter is I {
    function emitOverloads() external {
        emit TickContinue(1, 2, 3);
        emit StateInitialized(bytes32(uint256(1)), bytes32(uint256(2)), bytes32(uint256(3)));
    }
}

/// @notice Pins the v1.2 storage layout and word formats declared in milestone M0 (docs/spec-v1.2.md 7.1-7.8, 7.10;
/// build plan P1 `Layout.t.sol`): the Market slot offsets (hx at +10, the ring at +11..+61), the theta word field by
/// field, the Layout slots of ens, wHash and stateHash, the ring word 2 lanes and FEAT_MASK, the v1.2 topics, and the
/// library boundary signatures. The twin's state digest depends on these offsets.
contract LayoutTest is Test {
    Market internal mk;
    Market[2] internal two;
    ThetaV12 internal th;
    I.TierParams internal tp11;
    uint256 internal afterTp11;
    I.TierParamsV12 internal tp12;
    uint256 internal afterTp12;

    bytes32 internal constant MAGIC = keccak256("foresight/layout-test");

    function _slotOfMk() internal pure returns (uint256 base) {
        assembly ("memory-safe") {
            base := mk.slot
        }
    }

    function _word(uint256 slot) internal view returns (uint256) {
        return uint256(vm.load(address(this), bytes32(slot)));
    }

    /* ---------------------------------------------------- Market -------------------------------------------------- */

    function test_market_offsets_hxAt10_ringAt11to61_size62() public {
        uint256 base = _slotOfMk();
        mk.uHist = uint256(MAGIC) ^ 1;
        assertEq(_word(base + 8), uint256(MAGIC) ^ 1, "uHist at +8");
        Pack.setThetaWord(mk.th, uint256(MAGIC) ^ 2);
        assertEq(_word(base + 9), uint256(MAGIC) ^ 2, "th at +9");
        mk.hx = uint256(MAGIC) ^ 3;
        assertEq(_word(base + 10), uint256(MAGIC) ^ 3, "hx at +10");
        mk.ring[0][0] = uint256(MAGIC) ^ 4;
        assertEq(_word(base + 11), uint256(MAGIC) ^ 4, "ring[0][0] at +11");
        mk.ring[16][2] = uint256(MAGIC) ^ 5;
        assertEq(_word(base + 61), uint256(MAGIC) ^ 5, "ring[16][2] at +61");

        uint256 b2;
        assembly ("memory-safe") {
            b2 := two.slot
        }
        two[1].marketId = MAGIC;
        assertEq(_word(b2 + 62 + 1), uint256(MAGIC), "a Market is 62 slots");
    }

    /* ------------------------------------------------ Layout slots ------------------------------------------------ */

    function test_layout_v12Slots() public {
        Layout storage s = FRStorage.load();
        uint256 base = uint256(FRStorage.SLOT);

        s.ens = I.EnsParams(8389, 16_777, 131, 207_126, 0);
        uint256 ensWord = 8389 | (uint256(16_777) << 32) | (uint256(131) << 64) | (uint256(207_126) << 96);
        assertEq(_word(base + 8), ensWord, "ens at +8, fields at bits 0, 32, 64, 96, 128");
        s.ens.alphaQ24 = type(uint32).max;
        assertEq(_word(base + 8) >> 128, type(uint32).max, "alpha at bits 128..159");

        s.wHash = MAGIC;
        assertEq(_word(base + 32), uint256(MAGIC), "wHash at +32");
        s.stateHash = ~MAGIC;
        assertEq(_word(base + 33), uint256(~MAGIC), "stateHash at +33");

        s.mk[0].marketId = MAGIC;
        assertEq(_word(base + 34 + 1), uint256(MAGIC), "mk at +34");
        s.mk[3].hx = uint256(MAGIC) ^ 7;
        assertEq(_word(base + 34 + 3 * 62 + 10), uint256(MAGIC) ^ 7, "mk[3].hx");

        // Four scoreboards (FR.N_KINDS), 20 slots each, from +282.
        ScoreBoard storage sb = s.boards[3];
        sb.window = uint256(MAGIC) ^ 9;
        assertEq(_word(base + 282 + 3 * 20 + 1), uint256(MAGIC) ^ 9, "boards[3].window");
        sb.lanes[7] = uint256(MAGIC) ^ 10;
        assertEq(_word(base + 282 + 3 * 20 + 19), uint256(MAGIC) ^ 10, "boards[3].lanes[7] is the last board slot");
        s.configLocked = true;
        assertEq(_word(base + 366), 1, "configLocked after the four mappings and the filter array");
    }

    /// `Layout.tp` changes type from TierParams to TierParamsV12 when the v1.2 hops land; both are two slots, so `ens`
    /// and every later offset pinned above stay where they are.
    function test_tierParams_v11AndV12_bothTwoSlots() public pure {
        uint256 a;
        uint256 b;
        uint256 c;
        uint256 d;
        assembly ("memory-safe") {
            a := tp11.slot
            b := afterTp11.slot
            c := tp12.slot
            d := afterTp12.slot
        }
        assertEq(b - a, 2, "TierParams");
        assertEq(d - c, 2, "TierParamsV12");
    }

    /* ------------------------------------------------- theta word ------------------------------------------------- */

    function _theta(uint256 seed) internal pure returns (ThetaV12 memory t) {
        int24[7] memory v;
        for (uint256 k; k < 7; ++k) {
            v[k] = int24(int256(uint256(keccak256(abi.encode(seed, k))) % (1 << 24)) - (1 << 23));
        }
        uint256 r = uint256(keccak256(abi.encode(seed, "counters")));
        t = ThetaV12(
            v[0], v[1], v[2], v[3], v[4], v[5], v[6], uint24(r), uint24(r >> 24), uint16(r >> 48), uint16(r >> 64)
        );
    }

    function testFuzz_thetaV12_fieldByField(uint256 seed) public {
        ThetaV12 memory t = _theta(seed);
        th = t;
        uint256 slot;
        assembly ("memory-safe") {
            slot := th.slot
        }
        uint256 w = _word(slot);
        int24[7] memory lanes = [t.tEsn, t.tCp1, t.tLin, t.tFrz, t.tCp2, t.tCp3, t.tEns];
        uint256[7] memory idx = [FR.TH_ESN, FR.TH_CP1, FR.TH_LIN, FR.TH_FRZ, FR.TH_CP2, FR.TH_CP3, FR.TH_ENS];
        for (uint256 k; k < FR.N_THETA; ++k) {
            assertEq(idx[k], k, "TH_* order");
            assertEq(Q.lane24(w, 24 * idx[k]), int256(lanes[k]), "theta lane");
        }
        assertEq((w >> FR.TH_N_SHIFT) & 0xffffff, t.n, "n at 168");
        assertEq((w >> FR.TH_COV_SHIFT) & 0xffffff, t.cov, "cov at 192");
        assertEq((w >> FR.TH_NHI_SHIFT) & 0xffff, t.nHi, "nHi at 216");
        assertEq((w >> FR.TH_COVHI_SHIFT) & 0xffff, t.covHi, "covHi at 232");
        assertEq(w >> 248, 0, "bits 248..255 spare");
        assertEq(FR.TH_N_SHIFT, 168);
        assertEq(FR.TH_COV_SHIFT, 192);
        assertEq(FR.TH_NHI_SHIFT, 216);
        assertEq(FR.TH_COVHI_SHIFT, 232);

        // The other way: a raw word reads back field by field.
        vm.store(address(this), bytes32(slot), bytes32(w | (uint256(0xab) << 248)));
        ThetaV12 memory back = th;
        assertEq(keccak256(abi.encode(back)), keccak256(abi.encode(t)), "spare bits are not a field");
    }

    function test_thetaV12_rangeCoversTheClamp() public pure {
        // [-0.2, 0.3] in Q24 fits int24 (spec-v1.2 7.3: the range +-0.5 covers the clamp).
        assertGe(FR.THETA_LO_Q24, int256(type(int24).min));
        assertLe(FR.THETA_HI_Q24, int256(type(int24).max));
    }

    /* ------------------------------------------- ring word 2 and hx word ------------------------------------------- */

    function test_ringWord2_lanesAndFeatMask() public pure {
        assertEq(FR.LANE_CP2, 80);
        assertEq(FR.LANE_CP3, 96);
        assertEq(FR.LANE_SPARE, 112);
        assertEq(FR.LANE_F9, 128);
        assertEq(FR.LANE_ESN, 144);
        assertEq(FR.RING_TICK_SHIFT, 160);
        assertEq(FR.STRATUM_HIGH_U, uint256(1) << 184);
        assertEq(FR.STRATUM_BIG_FLOW, uint256(1) << 185);
        assertEq(FR.LANE_PUB, 192);
        assertEq(FR.LANE_CP1, 208);
        assertEq(FR.LANE_LIN, 224);
        assertEq(FR.LANE_FRZ, 240);
        assertEq(FR.LANE_PUB, FR.RING_Q_SHIFT, "the published lane stays where v1.1's model lane was");
        assertEq(FR.FEAT_MASK, 0xffff000000000000ffffffffffffffffffff);
        uint256 nonFeature = (uint256(0xffff) << FR.LANE_CP2) | (uint256(0xffff) << FR.LANE_CP3)
            | (uint256(0xffff) << FR.LANE_SPARE) | (uint256(0xffff) << FR.LANE_ESN) | (uint256(0xffffffff) << 160)
            | (uint256(type(uint64).max) << 192);
        assertEq(FR.FEAT_MASK & nonFeature, 0, "the brain never sees a forecast, the tick or the strata");
        assertEq(FR.FEAT_MASK | nonFeature, type(uint256).max, "every bit is a feature or not");
    }

    function test_hxWord_layout() public pure {
        assertEq(FR.N_EXPERTS, 5);
        assertEq(
            abi.encode(FR.HX_CP1, FR.HX_CP2, FR.HX_CP3, FR.HX_ESN, FR.HX_LIN),
            abi.encode(uint256(0), uint256(1), uint256(2), uint256(3), uint256(4))
        );
        assertEq(FR.HX_M_SHIFT, 32 * FR.N_EXPERTS, "m_0 right after v_4");
        assertEq(FR.HX_M_SHIFT + 16 * FR.N_EXPERTS, 240, "bits 240..255 spare");
    }

    /* -------------------------------------------- codes, kinds, topics -------------------------------------------- */

    function test_v12Codes() public pure {
        assertEq(FR.MODE_TRIGGER, 2);
        assertEq(FR.N_KINDS, 4);
        assertEq(T.KIND_TAPE_TEST, 3);
        assertEq((uint256(T.KIND_TAPE_TEST) << T.KIND_SHIFT) & ~uint256(T.KIND_MASK), 0, "kind 3 fits the flags");
        assertEq(FR.F_LEARN_DUE, 1 << 6);
        assertEq(FR.HOP_B, 1);
        assertEq(FR.HOP_LEARN, 2);
    }

    function test_v12Topics() public {
        assertEq(FR.TICK_CONTINUE, uint256(keccak256("TickContinue(uint64,uint8)")), "v1.1");
        assertEq(FR.TICK_CONTINUE_V12, uint256(keccak256("TickContinue(uint64,uint8,uint256)")), "v1.2");
        assertEq(Scored.selector, keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)"));
        assertEq(I.Committed.selector, keccak256("Committed(uint64,uint256[])"));
        assertEq(I.EnsembleStep.selector, keccak256("EnsembleStep(uint64,uint256[])"));
        assertEq(I.LearnLost.selector, keccak256("LearnLost(uint64)"));
        assertEq(I.EnsParamsSet.selector, keccak256("EnsParamsSet((uint32,uint32,uint32,uint32,uint32))"));
        assertEq(I.TierChanged.selector, keccak256("TierChanged(uint8,uint8,uint8,uint64,uint64,int64)"), "unchanged");
        assertEq(I.ConfigLocked.selector, keccak256("ConfigLocked(bytes32,bytes32,bytes32)"), "same ABI");

        V12Emitter e = new V12Emitter();
        vm.recordLogs();
        e.emitOverloads();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 2);
        assertEq(uint256(logs[0].topics[0]), FR.TICK_CONTINUE_V12, "TickContinue(tick, hop, arg)");
        assertEq(logs[0].data, abi.encode(uint256(3)), "arg is the data word");
        assertEq(logs[1].topics[0], keccak256("StateInitialized(bytes32,bytes32,bytes32)"));
    }

    /* ------------------------------------------ InitState v1.2 and views ------------------------------------------ */

    function test_initStateV12_isStaticAndHashable() public pure {
        I.InitStateV12 memory st;
        // 6 + 6 + 2 (w, f, v) + 4 + 4 (tsa, tba) + 28 (theta) + 4 (hedge) + 3 (aave, freezeBias, hasBoard) + 11 (board).
        assertEq(abi.encode(st).length, 68 * 32, "a static tuple: keccak256(abi.encode(st)) is the expected hash");
        st.theta[3][FR.TH_ENS] = -1;
        st.board.blocks[8] = 1;
        assertEq(abi.encode(st).length, 68 * 32);
    }

    /// The v1.2 library boundary (spec-v1.2 7.10): these assignments compile only while the signatures hold. Nothing
    /// is called (the M0 bodies revert until P2 lands them).
    function test_libraryBoundary_signaturesFrozen() public pure {
        function(uint256, uint256, int256) internal pure returns (uint256) mix = ForesightScore.mixQ15;
        function() internal pure returns (uint256) init = ForesightScore.hedgeInit;
        function(uint256) internal pure returns (uint256) rebuild = ForesightScore.hedgeRebuildCache;
        function(ScoreBoard storage) internal resetLanes = ForesightScore.resetLanes;
        function(ScoreBoard storage) internal resetBoard = ForesightScore.resetBoard;
        function(uint256, uint256[4] memory, uint256[4] memory) internal returns (uint256) score = ForesightScore.score;
        function(uint256) internal pure returns (uint256) expNeg = Q.expNegQ24;
        function(uint256, uint256) internal pure returns (uint256) udiv = Q.udivHE;
        (mix, init, rebuild, resetLanes, resetBoard, score, expNeg, udiv);
    }
}

/// @notice The v1.1 code paths leave every v1.2 word untouched in M0 (the stubs are not wired).
contract LayoutV11UntouchedTest is FRTestBase {
    function test_v11Run_leavesV12WordsZero() public {
        _deploy(FR.MODE_MODEL, 12, true);
        _run(40, 3);
        uint256 base = uint256(FRStorage.SLOT);
        assertEq(uint256(vm.load(address(fr), bytes32(base + 8))), 0, "ens");
        assertEq(uint256(vm.load(address(fr), bytes32(base + 32))), 0, "wHash");
        assertEq(uint256(vm.load(address(fr), bytes32(base + 33))), 0, "stateHash");
        for (uint256 m; m < FR.MAX_SLOTS; ++m) {
            assertEq(uint256(vm.load(address(fr), bytes32(base + 34 + 62 * m + 10))), 0, "hx");
        }
        assertGt(_core().lastTick, 30, "the run ticked");
    }
}
