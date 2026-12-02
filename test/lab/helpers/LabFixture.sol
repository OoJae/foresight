// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test, Vm } from "forge-std/Test.sol";

import { IVaultV2 } from "@vault-v2/interfaces/IVaultV2.sol";
import { IVaultV2Factory } from "@vault-v2/interfaces/IVaultV2Factory.sol";
import { IMorphoMarketV1AdapterV2 } from "@vault-v2/adapters/interfaces/IMorphoMarketV1AdapterV2.sol";
import { IMorphoMarketV1AdapterV2Factory } from "@vault-v2/adapters/interfaces/IMorphoMarketV1AdapterV2Factory.sol";
import { IMorpho, Id, MarketParams, Market, Position } from "@morpho-blue/interfaces/IMorpho.sol";
import { MarketParamsLib } from "@morpho-blue/libraries/MarketParamsLib.sol";
import { SharesMathLib } from "@morpho-blue/libraries/SharesMathLib.sol";

import { LabToken } from "../../../src/lab/mocks/LabToken.sol";
import { OracleMock } from "../../../src/lab/mocks/OracleMock.sol";
import { TapeDriver } from "../../../src/lab/TapeDriver.sol";
import { WithdrawProbe, IWithdrawRecorder } from "../../../src/lab/WithdrawProbe.sol";
import { ExperimentMeter } from "../../../src/lab/ExperimentMeter.sol";
import { ITapeDriverView } from "../../../src/lab/interfaces/ILabHooks.sol";
import { SrcLog, Frame, Tick, OpenParams, TapeFormat as F } from "../../../src/lab/TapeTypes.sol";

/// @notice The replay lab on real Morpho Blue, AdaptiveCurveIrm, VaultV2 and MorphoMarketV1AdapterV2 (deployed from
/// their own compiled artifacts, test/lab/imports): tWETH/mwstETH/mweETH, 12 OracleMocks and 12 clone markets in four
/// triplets {M1 0.965, M2 0.945, L 0.945}, one Vault V2 per triplet (arms A, C2, B, D) with L as liquidity market,
/// the TapeDriver, the WithdrawProbe (the vaults' depositor) and the ExperimentMeter. Plus helpers to load the
/// encoded synthetic tape (tape/fixtures/synthetic/encoded.hex) and to build frames by hand.
abstract contract LabFixture is Test {
    using MarketParamsLib for MarketParams;
    using SharesMathLib for uint256;

    uint256 internal constant WAD = 1e18;
    uint256 internal constant LLTV_M1 = 0.965e18;
    uint256 internal constant LLTV_M2 = 0.945e18;
    uint256 internal constant LLTV_L = 0.945e18;
    uint256 internal constant VAULT_ASSETS = 50e18;
    uint256 internal constant MAX_MAX_RATE = 200e16 / uint256(365 days);
    /// @dev VaultV2's maximum (2%): the lab never force-deallocates; the penalty only shuts outsiders out.
    uint256 internal constant FORCE_DEALLOCATE_PENALTY = 0.02e18;
    string internal constant FIXTURE = "tape/fixtures/synthetic/encoded.hex";

    address internal operator = makeAddr("operator");
    address internal curator = makeAddr("curator");
    address internal allocator = makeAddr("allocator");
    address internal stranger = makeAddr("stranger");

    IMorpho internal morpho;
    address internal irm;
    LabToken internal tWETH;
    LabToken internal mwstETH;
    LabToken internal mweETH;
    TapeDriver internal driver;
    WithdrawProbe internal probe;
    ExperimentMeter internal meter;
    IVaultV2[4] internal vaults;
    IMorphoMarketV1AdapterV2[4] internal adapters;
    MarketParams[12] internal clones;

    /* ---------------------------------------------------------------------------------------- deployment */

    /// @param withVaults Deploy the four arm vaults (each holding `VAULT_ASSETS`, split M1 20 / M2 10 / L 20).
    function _deployLab(bool withVaults, uint256 startTime) internal {
        vm.warp(startTime);
        vm.roll(30_000_000);
        address morphoOwner = makeAddr("morphoOwner");
        morpho = IMorpho(deployCode("Morpho.sol:Morpho", abi.encode(morphoOwner)));
        irm = deployCode("AdaptiveCurveIrm.sol:AdaptiveCurveIrm", abi.encode(address(morpho)));

        tWETH = new LabToken("tWETH", operator);
        mwstETH = new LabToken("mwstETH", operator);
        mweETH = new LabToken("mweETH", operator);

        vm.startPrank(morphoOwner);
        morpho.enableIrm(irm);
        morpho.enableLltv(LLTV_M1);
        morpho.enableLltv(LLTV_M2);
        vm.stopPrank();

        for (uint256 j; j < 4; ++j) {
            clones[j * 3] = _market(address(mwstETH), LLTV_M1);
            clones[j * 3 + 1] = _market(address(mweETH), LLTV_M2);
            clones[j * 3 + 2] = _market(address(mwstETH), LLTV_L);
        }

        driver = new TapeDriver(morpho, tWETH, irm, operator);
        vm.startPrank(operator);
        LabToken[3] memory toks = [tWETH, mwstETH, mweETH];
        for (uint256 i; i < 3; ++i) {
            toks[i].setAllowed(address(morpho), true);
            toks[i].setAllowed(address(driver), true);
            toks[i].setMinter(address(driver), true);
        }
        for (uint8 j; j < 4; ++j) {
            driver.setTriplet(j, [clones[j * 3], clones[j * 3 + 1], clones[j * 3 + 2]]);
        }
        vm.stopPrank();

        probe = new WithdrawProbe(address(driver), tWETH, operator);
        vm.prank(operator);
        tWETH.setAllowed(address(probe), true);

        if (withVaults) _deployVaults();

        address[4] memory va;
        address[4] memory ad;
        for (uint256 j; j < 4; ++j) {
            va[j] = address(vaults[j]);
            ad[j] = address(adapters[j]);
        }
        meter = new ExperimentMeter(ITapeDriverView(address(driver)), address(probe), va, ad);
        vm.startPrank(operator);
        probe.setRecorder(IWithdrawRecorder(address(meter)));
        driver.setHooks(probe, meter);
        vm.stopPrank();
    }

    function _market(address collateral, uint256 lltv) internal returns (MarketParams memory p) {
        p = MarketParams(address(tWETH), collateral, address(new OracleMock(1e36)), irm, lltv);
        morpho.createMarket(p);
    }

    function _deployVaults() internal {
        IVaultV2Factory vaultFactory = IVaultV2Factory(deployCode("VaultV2Factory.sol:VaultV2Factory"));
        IMorphoMarketV1AdapterV2Factory adapterFactory = IMorphoMarketV1AdapterV2Factory(
            deployCode(
                "MorphoMarketV1AdapterV2Factory.sol:MorphoMarketV1AdapterV2Factory", abi.encode(address(morpho), irm)
            )
        );
        for (uint256 j; j < 4; ++j) {
            IVaultV2 v = IVaultV2(vaultFactory.createVaultV2(operator, address(tWETH), bytes32(j)));
            IMorphoMarketV1AdapterV2 a = IMorphoMarketV1AdapterV2(adapterFactory.createMorphoMarketV1AdapterV2(address(v)));
            vaults[j] = v;
            adapters[j] = a;
            vm.startPrank(operator);
            tWETH.setAllowed(address(v), true);
            tWETH.setAllowed(address(a), true);
            v.setCurator(curator);
            vm.stopPrank();
            _curatorDo(v, abi.encodeCall(IVaultV2.addAdapter, (address(a))));
            _curatorDo(v, abi.encodeCall(IVaultV2.setIsAllocator, (allocator, true)));
            _cap(v, abi.encode("this", address(a)));
            _cap(v, abi.encode("collateralToken", address(mwstETH)));
            _cap(v, abi.encode("collateralToken", address(mweETH)));
            for (uint256 r; r < 3; ++r) {
                _cap(v, abi.encode("this/marketParams", address(a), clones[j * 3 + r]));
            }
            // A non-zero forceDeallocate penalty: with 0, anyone holding no share could move any arm's funds from any
            // clone market into idle at will (VaultV2.forceDeallocate is permissionless; its penalty withdraw of 0
            // assets needs no shares). Any penalty rounds up to >= 1 wei, which an outsider has no shares to pay.
            _curatorDo(v, abi.encodeCall(IVaultV2.setForceDeallocatePenalty, (address(a), FORCE_DEALLOCATE_PENALTY)));
            vm.startPrank(allocator);
            v.setLiquidityAdapterAndData(address(a), abi.encode(clones[j * 3 + 2]));
            v.setMaxRate(MAX_MAX_RATE);
            vm.stopPrank();
        }
        // The probe is the depositor of every vault.
        vm.startPrank(operator);
        tWETH.mint(address(probe), 4 * VAULT_ASSETS);
        probe.setVaults(vaults);
        probe.fund(VAULT_ASSETS);
        vm.stopPrank();
        // Initial split: M1 20, M2 10, L 20 (the deposit went to L).
        for (uint256 j; j < 4; ++j) {
            _move(j, 2, 0, 20e18);
            _move(j, 2, 1, 10e18);
        }
    }

    function _curatorDo(IVaultV2 v, bytes memory call) internal {
        vm.prank(curator);
        v.submit(call);
        (bool ok, bytes memory ret) = address(v).call(call);
        if (!ok) {
            assembly {
                revert(add(ret, 32), mload(ret))
            }
        }
    }

    function _cap(IVaultV2 v, bytes memory idData) internal {
        _curatorDo(v, abi.encodeCall(IVaultV2.increaseAbsoluteCap, (idData, type(uint128).max)));
        _curatorDo(v, abi.encodeCall(IVaultV2.increaseRelativeCap, (idData, WAD)));
    }

    /// @dev The allocator moves `assets` of vault j from role `from` to role `to` (via idle).
    function _move(uint256 j, uint256 from, uint256 to, uint256 assets) internal {
        vm.startPrank(allocator);
        vaults[j].deallocate(address(adapters[j]), abi.encode(clones[j * 3 + from]), assets);
        vaults[j].allocate(address(adapters[j]), abi.encode(clones[j * 3 + to]), assets);
        vm.stopPrank();
    }

    /* ---------------------------------------------------------------------------------------- reads */

    function _cloneMarket(uint256 m) internal view returns (Market memory) {
        return morpho.market(clones[m].id());
    }

    function _u(uint256 tsa, uint256 tba) internal pure returns (uint256) {
        return tsa == 0 ? 0 : tba * WAD / tsa;
    }

    function _vaultSupply(uint256 j, uint256 r) internal view returns (uint256) {
        Id id = clones[j * 3 + r].id();
        Market memory mk = morpho.market(id);
        return uint256(morpho.position(id, address(adapters[j])).supplyShares)
            .toAssetsDown(mk.totalSupplyAssets, mk.totalSupplyShares);
    }

    function _free(uint256 m) internal view returns (uint256) {
        Market memory mk = _cloneMarket(m);
        return mk.totalSupplyAssets - mk.totalBorrowAssets;
    }

    /* ---------------------------------------------------------------------------------------- the encoded tape */

    struct Tape {
        OpenParams open;
        Frame[] frames;
        Tick[] ticks;
        uint64[] probeTimes;
        uint128[] probeAssets;
    }

    function _loadTape() internal view returns (Tape memory t) {
        bytes memory raw = vm.parseBytes(vm.trim(vm.readFile(FIXTURE)));
        (t.open, t.frames, t.ticks, t.probeTimes, t.probeAssets) =
            abi.decode(raw, (OpenParams, Frame[], Tick[], uint64[], uint128[]));
    }

    function _open(Tape memory t, uint8 flags) internal {
        t.open.flags = flags;
        vm.warp(t.open.fromTime);
        vm.prank(operator);
        driver.openTape(t.open);
    }

    function _schedule(Tape memory t) internal {
        vm.startPrank(operator);
        probe.schedule(t.probeTimes, t.probeAssets);
        probe.seal();
        vm.stopPrank();
    }

    /// @dev Cursor over the merged item stream of a tape.
    struct Cursor {
        uint256 i; // next frame
        uint256 k; // next tick
    }

    /// @notice Plays the tape at "1x": every group of items with the same tape time is one `advance` call made at
    /// that block timestamp. Stops after the first group whose time exceeds `untilTime`.
    function _play(Tape memory t, Cursor memory c, uint256 untilTime) internal {
        while (c.i < t.frames.length || c.k < t.ticks.length) {
            uint256 time = _nextTime(t, c);
            if (time > untilTime) return;
            (Frame[] memory fs, Tick[] memory ts) = _group(t, c, time);
            if (block.timestamp < time) vm.warp(time);
            vm.prank(operator);
            driver.advance(fs, ts);
        }
    }

    function _nextTime(Tape memory t, Cursor memory c) internal pure returns (uint256) {
        bool tickNext = c.k < t.ticks.length && (c.i == t.frames.length || t.ticks[c.k].tapeTime < t.frames[c.i].tapeTime);
        return tickNext ? t.ticks[c.k].tapeTime : t.frames[c.i].tapeTime;
    }

    /// @dev The consecutive merged items with tape time `time` (frames with that time, then ticks at that time).
    function _group(Tape memory t, Cursor memory c, uint256 time)
        internal
        pure
        returns (Frame[] memory fs, Tick[] memory ts)
    {
        uint256 i0 = c.i;
        uint256 k0 = c.k;
        while (c.i < t.frames.length || c.k < t.ticks.length) {
            bool tickNext =
                c.k < t.ticks.length && (c.i == t.frames.length || t.ticks[c.k].tapeTime < t.frames[c.i].tapeTime);
            uint256 tt = tickNext ? t.ticks[c.k].tapeTime : t.frames[c.i].tapeTime;
            if (tt != time) break;
            if (tickNext) ++c.k;
            else ++c.i;
        }
        fs = new Frame[](c.i - i0);
        for (uint256 x; x < fs.length; ++x) {
            fs[x] = t.frames[i0 + x];
        }
        ts = new Tick[](c.k - k0);
        for (uint256 x; x < ts.length; ++x) {
            ts[x] = t.ticks[k0 + x];
        }
    }

    /* ---------------------------------------------------------------------------------------- hand-built tapes */

    bytes32 internal constant ID_M1 = keccak256("hand/M1");
    bytes32 internal constant ID_M2 = keccak256("hand/M2");
    bytes32 internal constant ID_L = keccak256("hand/L");
    address internal constant AAVE_WETH = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    uint64 internal constant HAND_T0 = 1_800_000_000;
    uint64 internal constant HAND_B0 = 20_000_000;

    function _handIds() internal pure returns (bytes32[3] memory) {
        return [ID_M1, ID_M2, ID_L];
    }

    function _truth(uint64 srcBlock, uint256[3] memory tsa, uint256[3] memory tba)
        internal
        pure
        returns (uint256[] memory t)
    {
        t = new uint256[](F.TRUTH_LENGTH);
        t[0] = srcBlock;
        bytes32[3] memory ids = _handIds();
        for (uint256 r; r < 3; ++r) {
            t[1 + 2 * r] = uint256(ids[r]);
            t[2 + 2 * r] = tsa[r] << 128 | tba[r];
        }
    }

    function _handOpen(uint256[3] memory tsa, uint256[3] memory tba, uint8 flags)
        internal
        pure
        returns (OpenParams memory p)
    {
        p.tapeId = keccak256("hand-tape");
        p.srcChainId = 1;
        p.srcMorpho = 0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb;
        p.fromBlock = HAND_B0 + 1;
        p.toBlock = HAND_B0 + 10_000;
        p.fromTime = HAND_T0;
        p.tickSeconds = 80;
        p.marketIds = _handIds();
        p.aaveReserve = AAVE_WETH;
        p.aaveReserveFactorBps = 1500;
        p.flags = flags;
        p.trueUpWad = 5e13;
        p.trackingTolWad = 1e14;
        p.label = "HAND-BUILT TEST TAPE. NOT LIVE.";
        p.truth0 = Tick(0, HAND_T0, _truth(HAND_B0, tsa, tba));
    }

    function _topics(bytes32 a) internal pure returns (bytes32[] memory t) {
        t = new bytes32[](1);
        t[0] = a;
    }

    function _topics(bytes32 a, bytes32 b) internal pure returns (bytes32[] memory t) {
        t = new bytes32[](2);
        (t[0], t[1]) = (a, b);
    }

    function _topics(bytes32 a, bytes32 b, bytes32 c, bytes32 d) internal pure returns (bytes32[] memory t) {
        t = new bytes32[](4);
        (t[0], t[1], t[2], t[3]) = (a, b, c, d);
    }

    function _supplyLog(uint32 li, bytes32 id, uint256 assets) internal pure returns (SrcLog memory) {
        return SrcLog(li, _topics(F.MORPHO_SUPPLY, id, bytes32(uint256(1)), bytes32(uint256(2))), abi.encode(assets, assets * 1e6));
    }

    function _withdrawLog(uint32 li, bytes32 id, uint256 assets) internal pure returns (SrcLog memory) {
        return SrcLog(
            li,
            _topics(F.MORPHO_WITHDRAW, id, bytes32(uint256(3)), bytes32(uint256(3))),
            abi.encode(address(4), assets, assets * 1e6)
        );
    }

    function _borrowLog(uint32 li, bytes32 id, uint256 assets) internal pure returns (SrcLog memory) {
        return SrcLog(
            li,
            _topics(F.MORPHO_BORROW, id, bytes32(uint256(5)), bytes32(uint256(5))),
            abi.encode(address(6), assets, assets * 1e6)
        );
    }

    function _repayLog(uint32 li, bytes32 id, uint256 assets) internal pure returns (SrcLog memory) {
        return SrcLog(li, _topics(F.MORPHO_REPAY, id, bytes32(uint256(7)), bytes32(uint256(8))), abi.encode(assets, assets * 1e6));
    }

    function _accrueLog(uint32 li, bytes32 id, uint256 rate, uint256 interest) internal pure returns (SrcLog memory) {
        return SrcLog(li, _topics(F.MORPHO_ACCRUE, id), abi.encode(rate, interest, uint256(0)));
    }

    function _rduLog(uint32 li, uint256 liquidityRate, uint256 variableBorrowRate) internal pure returns (SrcLog memory) {
        return SrcLog(
            li,
            _topics(F.AAVE_RESERVE_DATA_UPDATED, bytes32(uint256(uint160(AAVE_WETH)))),
            abi.encode(liquidityRate, uint256(0), variableBorrowRate, uint256(1e27), uint256(1e27))
        );
    }

    function _frame(uint64 seq, uint64 tapeTime, SrcLog[] memory logs) internal pure returns (Frame memory) {
        // One-second source blocks: block = HAND_B0 + (tapeTime - HAND_T0); tick n reads block HAND_B0 + 80 n.
        return Frame(seq, HAND_B0 + (tapeTime - HAND_T0), tapeTime, keccak256(abi.encode("tx", seq)), logs);
    }

    function _one(SrcLog memory a) internal pure returns (SrcLog[] memory l) {
        l = new SrcLog[](1);
        l[0] = a;
    }

    function _frames(Frame memory a) internal pure returns (Frame[] memory f) {
        f = new Frame[](1);
        f[0] = a;
    }

    function _noTicks() internal pure returns (Tick[] memory) {
        return new Tick[](0);
    }

    function _noFrames() internal pure returns (Frame[] memory) {
        return new Frame[](0);
    }

    function _ticks(Tick memory a) internal pure returns (Tick[] memory t) {
        t = new Tick[](1);
        t[0] = a;
    }

    /// @dev Tick n of a hand tape, with the driver's own mirror as truth (no drift).
    function _tickNow(uint64 n) internal view returns (Tick memory) {
        uint256[3] memory tsa;
        uint256[3] memory tba;
        for (uint256 r; r < 3; ++r) {
            (tsa[r], tba[r]) = driver.mirror(r);
        }
        return Tick(n, HAND_T0 + 80 * n, _truth(HAND_B0 + 80 * n, tsa, tba));
    }

    function _advance(Frame[] memory fs, Tick[] memory ts) internal {
        vm.prank(operator);
        driver.advance(fs, ts);
    }

    /// @dev Counts TapeAction logs of `kind` among recorded logs.
    function _countActions(Vm.Log[] memory logs, uint8 kind) internal view returns (uint256 n) {
        bytes32 sig = TapeDriver.TapeAction.selector;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == address(driver) && logs[i].topics.length == 4 && logs[i].topics[0] == sig) {
                if (uint256(logs[i].topics[3]) == kind) ++n;
            }
        }
    }
}
