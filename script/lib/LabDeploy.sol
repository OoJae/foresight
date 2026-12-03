// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { stdJson } from "forge-std/StdJson.sol";

import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { IVaultV2 } from "@vault-v2/interfaces/IVaultV2.sol";
import { IVaultV2Factory } from "@vault-v2/interfaces/IVaultV2Factory.sol";
import { IMorphoMarketV1AdapterV2 } from "@vault-v2/adapters/interfaces/IMorphoMarketV1AdapterV2.sol";
import { IMorphoMarketV1AdapterV2Factory } from "@vault-v2/adapters/interfaces/IMorphoMarketV1AdapterV2Factory.sol";
import { IMorpho, Id, MarketParams } from "@morpho-blue/interfaces/IMorpho.sol";
import { MarketParamsLib } from "@morpho-blue/libraries/MarketParamsLib.sol";

import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { EqualizeUtilizationsStrategy } from "@team/strategies/EqualizeUtilizationsStrategy.sol";
import { IReallocationStrategy } from "@team/interfaces/IReallocationStrategy.sol";

import { ForecastStore } from "../../src/vault/ForecastStore.sol";
import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";
import { ForesightReactive } from "../../src/reactive/ForesightReactive.sol";
import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { LabToken } from "../../src/lab/mocks/LabToken.sol";
import { OracleMock } from "../../src/lab/mocks/OracleMock.sol";
import { TapeDriver } from "../../src/lab/TapeDriver.sol";
import { WithdrawProbe, IWithdrawRecorder } from "../../src/lab/WithdrawProbe.sol";
import { ExperimentMeter } from "../../src/lab/ExperimentMeter.sol";
import { RevivableLock, IReallocationReactiveLifecycle } from "../../src/lab/RevivableLock.sol";
import { PreRegistry } from "../../src/lab/PreRegistry.sol";
import { ITapeDriverView } from "../../src/lab/interfaces/ILabHooks.sol";

import { FRConfig } from "./FRConfig.sol";

/// @title LabDeploy
/// @notice The lab deployment of spec section 10 (runbook steps 1 to 4), shared by DeployBaseLab, DeployLasna, Wire
/// and Mini. Every parameter comes from a JSON file under deploy/ (`deploy/lab.json`, `deploy/mini.json`); every
/// address a later step needs is written to `reports/deployments/<profile>-<chainId>.json` and read back from there.
/// No key is read or stored here: the broadcaster is whatever `--account` / `--private-key` / `--ledger` the operator
/// passes to `forge script`.
///
/// Order (the allocator and the RR each need the other's address; the allocator's reactive sender is a storage
/// variable, so the Base contracts go first, as in the spec runbook):
///   1. DeployBaseLab  (Base Sepolia)  mocks, oracles, 12 clone markets, driver, probe, meter, vaults + adapters from
///      the canonical factories, Equalize, ForesightStrategy, ForecastStore, allocators AC/B/D, vault wiring.
///   2. DeployLasna    (Lasna)         PreRegistry, team RR-AC/B/D (Cron1000), FR-LAB, FR-BASE (libraries linked).
///   3. Wire PHASE=base   (Base Sepolia) allocators' reactive senders, B and D's FORECAST settings, store sources.
///   4. Wire PHASE=lasna  (Lasna)        RRs: allocator, vaults, clone watches; RR-AC to the RevivableLock; RR-B and RR-D
///      to FR-LAB and FR-BASE (transferOwnership, then acceptRrOwnership); FR slots, clock, store, Aave, split; then,
///      last, each FR's setKind(kind, true) -> initState (hash-checked file) -> lockConfig (v1.2, below).
/// Arms are a bit mask: bit a = arm a (A 0, slot 1, B 2, D 3). The lab is 0xF; the Mini profile is A and B (0x5).
///
/// **Slot 1** (build plan P5 L1; spec-v1.2 D14, 8) holds arm C2 (`"slot1": "C2"`, the default: vault 1 on
/// ForesightStrategy STATIC under allocator AC and RR-AC) or arm E (`"slot1": "E"`: FR-E in TRIGGER mode owning RR-E,
/// allocator E, and vault 1 registered on the team's Equalize; FR-E is a store source for triplet 1's clone ids).
///
/// **v1.2 FR deployment** (build plan P5 L2; `FRConfig`): every FR is constructed with `ModelParams`, `EnsParams` and
/// `TierParams` from `.fr.params` (deploy/fr-params.json: the same TierParams for FR-LAB, FR-BASE and FR-E, spec-v1.2
/// 6) and kind TAPE; split mode (`.fr.split`) subscribes the v1.2 TickContinue. After the wiring: `setKind(.fr.kind,
/// true)` (lab 3 = TAPE_TEST, Mini 2 = DEMO), `initState` from `.fr.initState.{frLab,frBase,frE}` (hash-checked by
/// `FRConfig.loadInit`, then on chain), and `lockConfig` (`.fr.lock`), last. `FR_NO_INIT=true` (fork rehearsals
/// before `make warmstart`) skips both initState and the lock, never one without the other.
///
/// **Environment overrides** (rehearsals; none is needed for a real run): `FR_INIT_LAB`, `FR_INIT_BASE`, `FR_INIT_E`
/// (an InitState file in place of the profile's: forge can read only ./reports, ./deploy and the other fs_permissions
/// paths, so a synthetic file goes under reports/tmp/); `FR_TAPE_ID` (the clock's tape id in place of `.tape.tapeId`);
/// `DEPLOY_CFG`, `DEPLOY_OUT_DIR` (above). `_checkInits` runs before the broadcast of every Lasna phase.
abstract contract LabDeploy is Script {
    using stdJson for string;
    using MarketParamsLib for MarketParams;

    uint8 internal constant ARM_A = 0;
    uint8 internal constant ARM_C2 = 1;
    /// @dev Arm E takes slot 1 instead of C2 (`"slot1": "E"`).
    uint8 internal constant ARM_E = 1;
    uint8 internal constant ARM_B = 2;
    uint8 internal constant ARM_D = 3;
    uint256 internal constant MAX_MAX_RATE = 200e16 / uint256(365 days);
    /// @dev Every lab vault's forceDeallocate penalty on its adapter: VaultV2's maximum (2%). The lab never
    /// force-deallocates; a non-zero penalty only shuts out callers who hold no shares (docs/architecture.md section 6).
    uint256 internal constant FORCE_DEALLOCATE_PENALTY = 0.02e18;
    string internal constant OUT_DIR = "reports/deployments/";

    /// @notice Addresses of the Base side, as written to and read from the deployment file.
    struct BaseOut {
        address tWETH;
        address mwstETH;
        address mweETH;
        address driver;
        address probe;
        address meter;
        address store;
        address equalize;
        address strategy;
        address allocAC;
        address allocB;
        address allocD;
        /// @dev Slot 1 = E only.
        address allocE;
        address[4] vaults;
        address[4] adapters;
        /// @dev Read by the Lasna phases, which cannot call Base contracts.
        address morpho;
        bytes32[12] cloneIds;
    }

    /// @notice Addresses of the Lasna side.
    struct LasnaOut {
        address registry;
        address rrAC;
        address rrB;
        address rrD;
        address frLab;
        address frBase;
        address lock;
        /// @dev Slot 1 = E only.
        address rrE;
        address frE;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                CONFIG I/O                                                  */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _profile() internal view returns (string memory) {
        return vm.envOr("PROFILE", string("lab"));
    }

    /// @dev deploy/<profile>.json, or the file `DEPLOY_CFG` names (rehearsals of a variant, e.g. slot 1 = E, written
    /// under reports/tmp/).
    function _cfg(string memory profile) internal view returns (string memory) {
        return vm.readFile(vm.envOr("DEPLOY_CFG", string.concat("deploy/", profile, ".json")));
    }

    /// @dev `DEPLOY_OUT_DIR` redirects the deployment files (rehearsals on a fork write to reports/tmp/, never next to
    /// real deployments).
    function _outPath(string memory profile, string memory side) internal view returns (string memory) {
        return string.concat(vm.envOr("DEPLOY_OUT_DIR", string(OUT_DIR)), profile, "-", side, ".json");
    }

    function _has(uint256 mask, uint8 arm) internal pure returns (bool) {
        return (mask >> arm) & 1 != 0;
    }

    /// @dev Slot 1 holds arm E (`"slot1": "E"`) rather than C2 (the default).
    function _slot1E(string memory c) internal view returns (bool) {
        return keccak256(bytes(c.readStringOr(".slot1", "C2"))) == keccak256("E");
    }

    /// @dev Allocator AC exists for arm A, and for slot 1 when it holds C2.
    function _needsAC(string memory c, uint256 mask) internal view returns (bool) {
        return _has(mask, ARM_A) || (_has(mask, ARM_C2) && !_slot1E(c));
    }

    function _me() internal returns (address me) {
        (, me,) = vm.readCallers();
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                           STEP 1: BASE SEPOLIA                                             */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice Runbook steps 1-3 on the vault chain. Must run inside a broadcast.
    function _deployBase(string memory c, uint256 mask) internal returns (BaseOut memory o) {
        address me = _me();
        IMorpho morpho = IMorpho(c.readAddress(".baseSepolia.morpho"));
        address irm = c.readAddress(".baseSepolia.adaptiveCurveIrm");
        IPayable proxy = IPayable(payable(c.readAddress(".baseSepolia.callbackProxy")));

        // Mocks (allowlisted transfers: only lab addresses can ever hold them), oracles and the 12 clone markets.
        LabToken t = new LabToken("tWETH", me);
        LabToken st = new LabToken("mwstETH", me);
        LabToken we = new LabToken("mweETH", me);
        (o.tWETH, o.mwstETH, o.mweETH) = (address(t), address(st), address(we));
        MarketParams[12] memory p = _createMarkets(c, morpho, irm, o);
        o.morpho = address(morpho);
        for (uint256 m; m < 12; ++m) {
            o.cloneIds[m] = Id.unwrap(p[m].id());
        }

        TapeDriver driver = new TapeDriver(morpho, t, irm, me);
        o.driver = address(driver);
        LabToken[3] memory toks = [t, st, we];
        for (uint256 i; i < 3; ++i) {
            toks[i].setAllowed(address(morpho), true);
            toks[i].setAllowed(address(driver), true);
            toks[i].setAllowed(me, true);
            toks[i].setMinter(address(driver), true);
        }
        for (uint8 j; j < 4; ++j) {
            driver.setTriplet(j, [p[j * 3], p[j * 3 + 1], p[j * 3 + 2]]);
        }
        WithdrawProbe probe = new WithdrawProbe(address(driver), t, me);
        o.probe = address(probe);
        t.setAllowed(address(probe), true);

        // Strategies, store, allocators (reactive senders are set by Wire once the RRs exist).
        o.equalize = address(new EqualizeUtilizationsStrategy());
        o.strategy = address(new ForesightStrategy());
        o.store = address(new ForecastStore(proxy, me, address(morpho), uint32(c.readUint(".store.maxTtl"))));
        if (_needsAC(c, mask)) o.allocAC = address(new ReactiveAllocator(proxy, me, me));
        if (_has(mask, ARM_E) && _slot1E(c)) o.allocE = address(new ReactiveAllocator(proxy, me, me));
        if (_has(mask, ARM_B)) o.allocB = address(new ReactiveAllocator(proxy, me, me));
        if (_has(mask, ARM_D)) o.allocD = address(new ReactiveAllocator(proxy, me, me));

        // Vaults and adapters from the canonical factories, wired in the runbook's order.
        IVaultV2Factory vf = IVaultV2Factory(c.readAddress(".baseSepolia.vaultV2Factory"));
        IMorphoMarketV1AdapterV2Factory af = IMorphoMarketV1AdapterV2Factory(c.readAddress(".baseSepolia.adapterFactory"));
        for (uint8 a; a < 4; ++a) {
            if (!_has(mask, a)) continue;
            IVaultV2 v = IVaultV2(vf.createVaultV2(me, address(t), keccak256(abi.encode("foresight-lab", a))));
            IMorphoMarketV1AdapterV2 ad = IMorphoMarketV1AdapterV2(af.createMorphoMarketV1AdapterV2(address(v)));
            (o.vaults[a], o.adapters[a]) = (address(v), address(ad));
            t.setAllowed(address(v), true);
            t.setAllowed(address(ad), true);
            _wireVault(c, o, p, a);
        }

        // Depositor: the probe holds every share; the same starting split everywhere (M1 20%, M2 10%... of the vault).
        probe.setVaults(
            [IVaultV2(o.vaults[0]), IVaultV2(o.vaults[1]), IVaultV2(o.vaults[2]), IVaultV2(o.vaults[3])]
        );
        uint256 assets = c.readUint(".vault.assetsPerVault");
        uint256 nArms;
        for (uint8 a; a < 4; ++a) {
            if (_has(mask, a)) ++nArms;
        }
        t.mint(address(probe), nArms * assets);
        probe.fund(assets);
        for (uint8 a; a < 4; ++a) {
            if (_has(mask, a)) _startingSplit(c, o, p, a, assets);
        }

        ExperimentMeter meter = new ExperimentMeter(ITapeDriverView(address(driver)), address(probe), o.vaults, o.adapters);
        o.meter = address(meter);
        probe.setRecorder(IWithdrawRecorder(address(meter)));
        driver.setHooks(probe, meter);

        // Funding (spec 5.6): small balances the proxy can draw, reserves through depositTo.
        _depositTo(address(proxy), o.store, c.readUint(".funding.storeWei"));
        uint256 af_ = c.readUint(".funding.allocatorWei");
        if (o.allocAC != address(0)) _depositTo(address(proxy), o.allocAC, af_);
        if (o.allocB != address(0)) _depositTo(address(proxy), o.allocB, af_);
        if (o.allocD != address(0)) _depositTo(address(proxy), o.allocD, af_);
        if (o.allocE != address(0)) _depositTo(address(proxy), o.allocE, af_);
    }

    function _createMarkets(string memory c, IMorpho morpho, address irm, BaseOut memory o)
        internal
        returns (MarketParams[12] memory p)
    {
        uint256[3] memory lltv = [c.readUint(".markets.lltvM1"), c.readUint(".markets.lltvM2"), c.readUint(".markets.lltvL")];
        uint256 price = c.readUint(".markets.oraclePrice");
        for (uint256 j; j < 4; ++j) {
            for (uint256 r; r < 3; ++r) {
                address coll = r == 1 ? o.mweETH : o.mwstETH;
                p[j * 3 + r] = MarketParams(o.tWETH, coll, address(new OracleMock(price)), irm, lltv[r]);
                morpho.createMarket(p[j * 3 + r]);
            }
        }
    }

    /// @dev Runbook step 2 for one vault: registerVault and addMarket before the allocator pass-throughs; with timelock
    /// 0 setIsAllocator and addAdapter; then the caps on the adapter, collateral and market ids of every market, before
    /// any deposit; the forceDeallocate penalty; then the pass-throughs (liquidity market L, max rate). The final
    /// settings are written by `configureVault` (here for A and C2; B and D in Wire, once FR-LAB and FR-BASE exist). Vault
    /// E keeps the team's Equalize it is registered with.
    function _wireVault(string memory c, BaseOut memory o, MarketParams[12] memory p, uint8 a) internal {
        IVaultV2 v = IVaultV2(o.vaults[a]);
        ReactiveAllocator al = ReactiveAllocator(payable(_allocOf(o, a)));
        // Registered with the team's Equalize; the arm's own settings follow with configureVault.
        al.registerVault(address(v), IMorphoMarketV1AdapterV2(o.adapters[a]), _settings(c, o, ARM_A, address(0)));
        for (uint256 r; r < 3; ++r) {
            al.addMarket(address(v), p[a * 3 + r]);
        }
        address me = _me();
        v.setCurator(me);
        _curatorDo(v, abi.encodeCall(IVaultV2.addAdapter, (o.adapters[a])));
        _curatorDo(v, abi.encodeCall(IVaultV2.setIsAllocator, (address(al), true)));
        _cap(v, abi.encode("this", o.adapters[a]));
        _cap(v, abi.encode("collateralToken", o.mwstETH));
        _cap(v, abi.encode("collateralToken", o.mweETH));
        for (uint256 r; r < 3; ++r) {
            _cap(v, abi.encode("this/marketParams", o.adapters[a], p[a * 3 + r]));
        }
        // forceDeallocate is permissionless; with the default penalty of 0 its trailing `withdraw(0, ...)` needs no
        // shares, so anyone could move any arm's funds from any clone market into idle, outside the allocator, its
        // strategy, cooldown and maxMove. Any non-zero penalty rounds up to >= 1 wei, which an outsider cannot pay.
        _curatorDo(v, abi.encodeCall(IVaultV2.setForceDeallocatePenalty, (o.adapters[a], FORCE_DEALLOCATE_PENALTY)));
        al.setLiquidityAdapterAndData(address(v), o.adapters[a], abi.encode(p[a * 3 + 2]));
        al.setMaxRate(address(v), MAX_MAX_RATE);
        if (a == ARM_C2 && o.allocE == address(0)) al.configureVault(address(v), _settings(c, o, a, address(0)));
    }

    /// @dev Every vault starts from the same allocation (deploy/<profile>.json `.vault.startSplitBps`: M1, M2 of the
    /// deposit, the rest in L), set by the operator as a temporary allocator whose role is then removed.
    function _startingSplit(string memory c, BaseOut memory o, MarketParams[12] memory p, uint8 a, uint256 assets)
        internal
    {
        IVaultV2 v = IVaultV2(o.vaults[a]);
        address me = _me();
        uint256[] memory split = c.readUintArray(".vault.startSplitBps");
        _curatorDo(v, abi.encodeCall(IVaultV2.setIsAllocator, (me, true)));
        for (uint256 r; r < 2; ++r) {
            uint256 x = assets * split[r] / 10_000;
            if (x == 0) continue;
            v.deallocate(o.adapters[a], abi.encode(p[a * 3 + 2]), x);
            v.allocate(o.adapters[a], abi.encode(p[a * 3 + r]), x);
        }
        _curatorDo(v, abi.encodeCall(IVaultV2.setIsAllocator, (me, false)));
    }

    function _curatorDo(IVaultV2 v, bytes memory call) internal {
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
        _curatorDo(v, abi.encodeCall(IVaultV2.increaseRelativeCap, (idData, 1e18)));
    }

    function _depositTo(address proxy, address who, uint256 amount) internal {
        if (amount == 0) return;
        (bool ok,) = proxy.call{ value: amount }(abi.encodeWithSignature("depositTo(address)", who));
        require(ok, "depositTo failed");
    }

    /// @dev Slot 1's allocator is allocator E when slot 1 holds E (allocE set), else AC.
    function _allocOf(BaseOut memory o, uint8 a) internal pure returns (address) {
        if (a == 1 && o.allocE != address(0)) return o.allocE;
        return a < 2 ? o.allocAC : a == ARM_B ? o.allocB : o.allocD;
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                SETTINGS                                                    */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _equalizeParams(string memory c) internal pure returns (bytes memory) {
        return abi.encode(
            EqualizeUtilizationsStrategy.Params({
                minUtilizationDeltaBips: c.readUint(".equalize.minUtilizationDeltaBips"),
                marketIds: new bytes32[](0),
                marketMinUtilizationDeltaBips: new uint256[](0),
                capBuffer: c.readUint(".equalize.capBufferPercentTimes100") * 1e14
            })
        );
    }

    /// @notice An arm's allocator settings: Equalize for A (and, until Wire, for B and D); ForesightStrategy STATIC for
    /// C2; ForesightStrategy FORECAST with `source` for B (FR-LAB) and D (FR-BASE). Team example.json bounds for all.
    function _settings(string memory c, BaseOut memory o, uint8 a, address source)
        internal
        pure
        returns (ReactiveAllocator.Settings memory s)
    {
        s.cooldown = uint32(c.readUint(".allocator.cooldownSeconds"));
        s.maxMoveBps = uint16(c.readUint(".allocator.maxMoveBps"));
        s.liquidityReserveBps = uint16(c.readUint(".allocator.liquidityReserveBps"));
        s.depositHeadroomBps = uint16(c.readUint(".allocator.depositHeadroomBps"));
        if (a == ARM_A || (a != ARM_C2 && source == address(0))) {
            s.strategy = IReallocationStrategy(o.equalize);
            s.params = _equalizeParams(c);
            return s;
        }
        bool forecast = a != ARM_C2;
        s.strategy = IReallocationStrategy(o.strategy);
        s.params = abi.encode(
            ForesightStrategy.Params({
                base: IReallocationStrategy(o.equalize),
                baseParams: _equalizeParams(c),
                allocator: _allocOf(o, a),
                mode: forecast ? ForesightStrategy.Mode.FORECAST : ForesightStrategy.Mode.STATIC,
                store: forecast ? o.store : address(0),
                source: source,
                floorBps: uint16(c.readUint(".foresight.floorBps")),
                maxExtraBps: uint16(c.readUint(".foresight.maxExtraBps")),
                outflowCapBps: uint16(c.readUint(".foresight.outflowCapBps")),
                liqSafetyBps: uint16(c.readUint(".foresight.liqSafetyBps")),
                staticFloorBps: forecast ? 0 : uint16(c.readUint(".foresight.c2StaticFloorBps"))
            })
        );
    }

    function _rrParams(string memory c) internal pure returns (ReallocationReactive.VaultParams memory) {
        return ReallocationReactive.VaultParams({
            minGapBlocks: uint64(c.readUint(".reactive.minGapBlocks")),
            ackTimeoutBlocks: uint64(c.readUint(".reactive.ackTimeoutBlocks")),
            heartbeatBlocks: uint64(c.readUint(".reactive.heartbeatBlocks")),
            maxAttempts: uint8(c.readUint(".reactive.maxAttempts")),
            callbackGasLimit: uint64(c.readUint(".reactive.callbackGasLimit")),
            minFlowAssets: c.readUint(".reactive.minFlowAssets")
        });
    }

    /// @dev Triplet `a`'s clone market ids (M1, M2, L), from the deployment file: the Lasna phases cannot read Base.
    function _cloneIds(BaseOut memory b, uint8 a) internal pure returns (bytes32[] memory ids) {
        ids = new bytes32[](3);
        for (uint256 r; r < 3; ++r) {
            ids[r] = b.cloneIds[a * 3 + r];
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                             STEP 2: LASNA                                                  */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice Runbook step 4 (contracts): PreRegistry, the team RRs (Cron1000), FR-LAB, FR-BASE and (slot 1 = E)
    /// RR-E and FR-E, each FR with the v1.2 parameters of `.fr.params` and kind TAPE (the lab's kind is set at the end
    /// of the wiring). forge links the FR libraries (ForesightBrain, Mirror, ForesightTick, ForesightAdmin,
    /// ForesightState, ForesightViews) itself.
    function _deployLasna(string memory c, uint256 mask) internal returns (LasnaOut memory o) {
        address me = _me();
        o.registry = address(new PreRegistry(me));
        uint256 rrFund = c.readUint(".funding.rrWei");
        uint256 frFund = c.readUint(".funding.frWei");
        uint256 perTick = c.readUint(".reactive.vaultsPerTick");
        if (_needsAC(c, mask)) {
            o.rrAC = address(new ReallocationReactive{ value: rrFund }(FR.CRON1000, perTick));
        }
        if (_has(mask, ARM_B)) {
            o.rrB = address(new ReallocationReactive{ value: rrFund }(FR.CRON1000, perTick));
            o.frLab = address(new ForesightReactive{ value: frFund }(_frDeployment(c, FR.MODE_MODEL)));
        }
        if (_has(mask, ARM_D)) {
            o.rrD = address(new ReallocationReactive{ value: rrFund }(FR.CRON1000, perTick));
            o.frBase = address(new ForesightReactive{ value: frFund }(_frDeployment(c, FR.MODE_BASELINE)));
        }
        if (_has(mask, ARM_E) && _slot1E(c)) {
            o.rrE = address(new ReallocationReactive{ value: rrFund }(FR.CRON1000, perTick));
            o.frE = address(new ForesightReactive{ value: frFund }(_frDeployment(c, FR.MODE_TRIGGER)));
        }
    }

    /// @dev The v1.2 constructor argument: `.fr.params` (default deploy/fr-params.json), kind TAPE.
    function _frDeployment(string memory c, uint8 mode) internal view returns (I.Deployment memory) {
        return FRConfig.deployment(c.readStringOr(".fr.params", FRConfig.PARAMS), mode, T.KIND_TAPE);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                STEP 3/4: WIRE                                              */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice Base side of the wiring: each allocator accepts its own RR; B and D get their FORECAST settings; the
    /// store allows FR-LAB and FR-BASE, priming the slots each will write (its own triplet's clone ids).
    function _wireBase(string memory c, BaseOut memory b, LasnaOut memory l, uint256 mask) internal {
        ForecastStore store = ForecastStore(payable(b.store));
        if (b.allocAC != address(0)) ReactiveAllocator(payable(b.allocAC)).setReactiveSender(l.rrAC);
        if (_has(mask, ARM_B)) {
            ReactiveAllocator(payable(b.allocB)).setReactiveSender(l.rrB);
            ReactiveAllocator(payable(b.allocB)).configureVault(b.vaults[ARM_B], _settings(c, b, ARM_B, l.frLab));
            store.setSource(l.frLab, true, _cloneIds(b, ARM_B));
        }
        if (_has(mask, ARM_D)) {
            ReactiveAllocator(payable(b.allocD)).setReactiveSender(l.rrD);
            ReactiveAllocator(payable(b.allocD)).configureVault(b.vaults[ARM_D], _settings(c, b, ARM_D, l.frBase));
            store.setSource(l.frBase, true, _cloneIds(b, ARM_D));
        }
        if (b.allocE != address(0)) {
            // Vault E stays on the team's Equalize (registered so in step 1); FR-E is a source only for its acks.
            ReactiveAllocator(payable(b.allocE)).setReactiveSender(l.rrE);
            store.setSource(l.frE, true, _cloneIds(b, ARM_E));
        }
    }

    /// @notice Lasna side of the wiring, after the curator's setIsAllocator executed (step 1): the RRs, the hand-over of
    /// RR-AC to the RevivableLock (address computed in advance), RR-B and RR-D to their FR, and the FR configuration.
    function _wireLasna(string memory c, BaseOut memory b, LasnaOut memory l, uint256 mask) internal returns (address lock) {
        bool watch = c.readBool(".reactive.watchClones");
        if (l.rrAC != address(0)) lock = _wireAC(c, b, l, mask, watch);
        if (_has(mask, ARM_B)) {
            _wireFR(c, b, ForesightReactive(payable(l.frLab)), ReallocationReactive(payable(l.rrB)), ARM_B, watch);
            _finishFR(c, ForesightReactive(payable(l.frLab)), ".fr.initState.frLab");
        }
        if (_has(mask, ARM_D)) {
            _wireFR(c, b, ForesightReactive(payable(l.frBase)), ReallocationReactive(payable(l.rrD)), ARM_D, watch);
            _finishFR(c, ForesightReactive(payable(l.frBase)), ".fr.initState.frBase");
        }
        if (l.frE != address(0)) {
            _wireFR(c, b, ForesightReactive(payable(l.frE)), ReallocationReactive(payable(l.rrE)), ARM_E, watch);
            _finishFR(c, ForesightReactive(payable(l.frE)), ".fr.initState.frE");
        }
    }

    /// @notice v1.2 order, last (spec-v1.2 5.2 step 4, 7.9): `setKind(.fr.kind, true)` → `initState` from the file at
    /// `initKey` (hash-checked by `FRConfig.loadInit`, then on chain; skipped if the profile names none) →
    /// `lockConfig` (`.fr.lock`). With `FR_NO_INIT=true` neither initState nor the lock is sent. The file is read when
    /// the script runs: `_initPath` (an `FR_INIT_*` variable overrides the profile) and a clear revert if it is absent.
    function _finishFR(string memory c, ForesightReactive fr, string memory initKey) internal {
        if (c.keyExists(".fr.kind")) fr.setKind(uint8(c.readUint(".fr.kind")), true);
        if (vm.envOr("FR_NO_INIT", false)) {
            console2.log("FR_NO_INIT: no initState, no lockConfig for", address(fr));
            return;
        }
        string memory path = _initPath(c, initKey);
        if (bytes(path).length != 0) {
            FRConfig.requireInit(path, _initHint(c));
            (bytes32 h, bytes32 mh, I.InitState memory st) = FRConfig.loadInit(path);
            fr.initState(h, st);
            console2.log("initState", address(fr), path);
            console2.logBytes32(h);
            console2.logBytes32(mh);
        }
        if (c.readBoolOr(".fr.lock", false)) fr.lockConfig();
    }

    /// @dev The InitState file for the instance at `initKey` (`.fr.initState.frLab|frBase|frE`): the variable
    /// `FR_INIT_LAB|FR_INIT_BASE|FR_INIT_E` if set (fork rehearsals point it at a file under reports/tmp/), else the
    /// profile's path; "" if neither names one.
    function _initPath(string memory c, string memory initKey) internal view returns (string memory) {
        bytes32 k = keccak256(bytes(initKey));
        string memory env = k == keccak256(".fr.initState.frLab")
            ? "FR_INIT_LAB"
            : k == keccak256(".fr.initState.frBase") ? "FR_INIT_BASE" : "FR_INIT_E";
        string memory fallback_ = c.keyExists(initKey) ? c.readString(initKey) : "";
        return vm.envOr(env, fallback_);
    }

    /// @dev What produces the profile's InitState files (shown when one is missing).
    function _initHint(string memory c) internal view returns (string memory) {
        return c.readUintOr(".fr.kind", 0) == 2
            ? "make mini-state writes it; or set FR_INIT_LAB, or FR_NO_INIT=true for a rehearsal"
            : "make warmstart writes it; or set FR_INIT_LAB/FR_INIT_BASE/FR_INIT_E, or FR_NO_INIT=true for a rehearsal";
    }

    /// @notice Preflight, before any broadcast: every InitState file the Lasna wiring will install exists and passes
    /// `FRConfig.loadInit` (both hashes). A Mini or lab run fails here, at no cost, rather than after funding the FRs.
    function _checkInits(string memory c, uint256 mask) internal view {
        if (vm.envOr("FR_NO_INIT", false)) return;
        string[3] memory keys = [".fr.initState.frLab", ".fr.initState.frBase", ".fr.initState.frE"];
        bool[3] memory used = [_has(mask, ARM_B), _has(mask, ARM_D), _has(mask, ARM_E) && _slot1E(c)];
        for (uint256 k; k < 3; ++k) {
            if (!used[k]) continue;
            string memory path = _initPath(c, keys[k]);
            if (bytes(path).length == 0) continue;
            FRConfig.requireInit(path, _initHint(c));
            (bytes32 h, bytes32 mh,) = FRConfig.loadInit(path);
            console2.log("InitState ok:", path);
            console2.logBytes32(h);
            console2.logBytes32(mh);
        }
    }

    /// @dev RR-AC: allocator AC, vaults A and C2, their clone watches, then the hand-over to the RevivableLock, whose
    /// address is computed in advance (the transferOwnership transaction takes the operator's next nonce).
    function _wireAC(string memory c, BaseOut memory b, LasnaOut memory l, uint256 mask, bool watch)
        internal
        returns (address lock)
    {
        uint256 chain = c.readUint(".baseSepolia.chainId");
        ReallocationReactive rr = ReallocationReactive(payable(l.rrAC));
        rr.setAllocator(chain, b.allocAC);
        for (uint8 a; a < 2; ++a) {
            if (!_has(mask, a) || (a == ARM_C2 && b.allocE != address(0))) continue; // slot 1 = E has its own RR
            rr.addVault(chain, b.vaults[a], _rrParams(c));
            if (watch) _watch(rr, chain, b, a);
        }
        address me = _me();
        address predicted = vm.computeCreateAddress(me, vm.getNonce(me) + 1);
        rr.transferOwnership(predicted);
        lock = address(new RevivableLock(IReallocationReactiveLifecycle(address(rr))));
        require(lock == predicted, "lock address");
    }

    function _watch(ReallocationReactive rr, uint256 chain, BaseOut memory b, uint8 a) internal {
        for (uint256 r; r < 3; ++r) {
            rr.watchMarket(chain, b.vaults[a], b.morpho, b.cloneIds[a * 3 + r]);
        }
    }

    /// @dev One FR and its team RR: the RR's allocator, vault and watches; FR's slots (the tape's mainnet ids, published
    /// under the arm's clone ids), clock, store, Aave and split mode; then RR handed to FR (transferOwnership, then
    /// FR's acceptRrOwnership). Split into small steps to keep the IR pipeline's stack shallow.
    function _wireFR(
        string memory c,
        BaseOut memory b,
        ForesightReactive fr,
        ReallocationReactive rr,
        uint8 a,
        bool watch
    ) internal {
        _wireRR(c, b, rr, a, watch);
        _frSlots(c, b, fr, a);
        _frConfig(c, b, fr);
        rr.transferOwnership(address(fr));
        fr.setRR(address(rr), c.readUint(".baseSepolia.chainId"), b.vaults[a], _allocOf(b, a));
        fr.acceptRrOwnership();
    }

    function _wireRR(string memory c, BaseOut memory b, ReallocationReactive rr, uint8 a, bool watch) internal {
        uint256 chain = c.readUint(".baseSepolia.chainId");
        rr.setAllocator(chain, _allocOf(b, a));
        rr.addVault(chain, b.vaults[a], _rrParams(c));
        if (watch) _watch(rr, chain, b, a);
    }

    function _frSlots(string memory c, BaseOut memory b, ForesightReactive fr, uint8 a) internal {
        bytes32[] memory tapeIds = c.readBytes32Array(".tape.marketIds");
        uint64 chain = uint64(c.readUint(".baseSepolia.chainId"));
        for (uint8 i; i < 3; ++i) {
            fr.setSlot(i, I.SlotConfig(chain, b.driver, tapeIds[i], b.cloneIds[a * 3 + i], b.adapters[a], false));
        }
    }

    /// @dev The clock's topic is the tape's id: `.tape.tapeId`, or `FR_TAPE_ID` (a windowed tape, such as the Mini's
    /// ticks 250-370, has its own id: tape/encode_frames.ts `tapeIdOf(name)`).
    function _frConfig(string memory c, BaseOut memory b, ForesightReactive fr) internal {
        uint256 chain = c.readUint(".baseSepolia.chainId");
        fr.setClock(FR.CLOCK_TAPE, chain, b.driver, uint256(_tapeId(c)));
        fr.setStore(
            chain,
            b.store,
            uint32(c.readUint(".fr.publishGas")),
            uint16(c.readUint(".fr.timeoutBlocks")),
            uint16(c.readUint(".fr.maxTtl"))
        );
        fr.setAave(chain, b.driver, c.readAddress(".tape.aaveReserve"), uint16(c.readUint(".fr.aaveReserveFactorBps")));
        fr.setFlags(c.readBool(".fr.split") ? FR.F_SPLIT : 0);
    }

    /// @dev `FR_TAPE_ID` if set; else, when the profile names `.tape.tapeIdFrom` (the Mini: the window's tape summary
    /// that `make mini` writes), that file's `.tapeId`, with a clear revert if it is absent; else `.tape.tapeId`.
    function _tapeId(string memory c) internal view returns (bytes32) {
        bytes32 env = vm.envOr("FR_TAPE_ID", bytes32(0));
        if (env != bytes32(0)) return env;
        if (c.keyExists(".tape.tapeIdFrom")) {
            string memory from = c.readString(".tape.tapeIdFrom");
            require(vm.exists(from), string.concat("tape summary not found: ", from, " (make mini writes it; or set FR_TAPE_ID)"));
            return vm.readFile(from).readBytes32(".tapeId");
        }
        return c.readBytes32(".tape.tapeId");
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                             DEPLOYMENT FILES                                               */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _saveBase(string memory profile, BaseOut memory o) internal {
        string memory k = "base";
        vm.serializeUint(k, "chainId", block.chainid);
        vm.serializeAddress(k, "tWETH", o.tWETH);
        vm.serializeAddress(k, "mwstETH", o.mwstETH);
        vm.serializeAddress(k, "mweETH", o.mweETH);
        vm.serializeAddress(k, "driver", o.driver);
        vm.serializeAddress(k, "probe", o.probe);
        vm.serializeAddress(k, "meter", o.meter);
        vm.serializeAddress(k, "store", o.store);
        vm.serializeAddress(k, "equalize", o.equalize);
        vm.serializeAddress(k, "strategy", o.strategy);
        vm.serializeAddress(k, "allocAC", o.allocAC);
        vm.serializeAddress(k, "allocB", o.allocB);
        vm.serializeAddress(k, "allocD", o.allocD);
        vm.serializeAddress(k, "allocE", o.allocE);
        address[] memory v = new address[](4);
        address[] memory ad = new address[](4);
        for (uint256 i; i < 4; ++i) {
            (v[i], ad[i]) = (o.vaults[i], o.adapters[i]);
        }
        vm.serializeAddress(k, "vaults", v);
        vm.serializeAddress(k, "morpho", o.morpho);
        bytes32[] memory ids = new bytes32[](12);
        for (uint256 m; m < 12; ++m) {
            ids[m] = o.cloneIds[m];
        }
        vm.serializeBytes32(k, "cloneIds", ids);
        string memory json = vm.serializeAddress(k, "adapters", ad);
        vm.createDir(vm.envOr("DEPLOY_OUT_DIR", string(OUT_DIR)), true); // writeJson does not create folders
        vm.writeJson(json, _outPath(profile, "base"));
        console2.log("wrote", _outPath(profile, "base"));
    }

    function _loadBase(string memory profile) internal view returns (BaseOut memory o) {
        string memory j = vm.readFile(_outPath(profile, "base"));
        o.tWETH = j.readAddress(".tWETH");
        o.mwstETH = j.readAddress(".mwstETH");
        o.mweETH = j.readAddress(".mweETH");
        o.driver = j.readAddress(".driver");
        o.probe = j.readAddress(".probe");
        o.meter = j.readAddress(".meter");
        o.store = j.readAddress(".store");
        o.equalize = j.readAddress(".equalize");
        o.strategy = j.readAddress(".strategy");
        o.allocAC = j.readAddress(".allocAC");
        o.allocB = j.readAddress(".allocB");
        o.allocD = j.readAddress(".allocD");
        o.allocE = j.readAddressOr(".allocE", address(0)); // files written before slot 1 = E existed have none
        address[] memory v = j.readAddressArray(".vaults");
        address[] memory ad = j.readAddressArray(".adapters");
        for (uint256 i; i < 4; ++i) {
            (o.vaults[i], o.adapters[i]) = (v[i], ad[i]);
        }
        o.morpho = j.readAddress(".morpho");
        bytes32[] memory ids = j.readBytes32Array(".cloneIds");
        for (uint256 m; m < 12; ++m) {
            o.cloneIds[m] = ids[m];
        }
    }

    function _saveLasna(string memory profile, LasnaOut memory o) internal {
        string memory k = "lasna";
        vm.serializeUint(k, "chainId", block.chainid);
        vm.serializeAddress(k, "registry", o.registry);
        vm.serializeAddress(k, "rrAC", o.rrAC);
        vm.serializeAddress(k, "rrB", o.rrB);
        vm.serializeAddress(k, "rrD", o.rrD);
        vm.serializeAddress(k, "frLab", o.frLab);
        vm.serializeAddress(k, "frBase", o.frBase);
        vm.serializeAddress(k, "rrE", o.rrE);
        vm.serializeAddress(k, "frE", o.frE);
        string memory json = vm.serializeAddress(k, "lock", o.lock);
        vm.createDir(vm.envOr("DEPLOY_OUT_DIR", string(OUT_DIR)), true); // writeJson does not create folders
        vm.writeJson(json, _outPath(profile, "lasna"));
        console2.log("wrote", _outPath(profile, "lasna"));
    }

    function _loadLasna(string memory profile) internal view returns (LasnaOut memory o) {
        string memory j = vm.readFile(_outPath(profile, "lasna"));
        o.registry = j.readAddress(".registry");
        o.rrAC = j.readAddress(".rrAC");
        o.rrB = j.readAddress(".rrB");
        o.rrD = j.readAddress(".rrD");
        o.frLab = j.readAddress(".frLab");
        o.frBase = j.readAddress(".frBase");
        o.lock = j.readAddress(".lock");
        o.rrE = j.readAddressOr(".rrE", address(0));
        o.frE = j.readAddressOr(".frE", address(0));
    }

    function _requireChain(string memory c, string memory key) internal view {
        require(block.chainid == c.readUint(key), string.concat("wrong chain for this step: expected ", key));
    }

    // referenced so the compiler keeps the import used in signatures elsewhere
    function _id(MarketParams memory p) internal pure returns (Id) {
        return p.id();
    }
}
