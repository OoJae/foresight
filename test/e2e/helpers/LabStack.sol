// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { ReactiveTest, FeeMode, CallbackResult } from "reactive-test-lib/ReactiveTest.sol";
import { ReactEngine } from "reactive-test-lib/ReactEngine.sol";
import { OmniConstants } from "reactive-test-lib/OmniConstants.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { CallbackProxy } from "@system/omni/CallbackProxy.sol";
import { ERC1967Proxy } from "@system/omni/proxies/ERC1967Proxy.sol";
import { IVaultV2 } from "@vault-v2/interfaces/IVaultV2.sol";
import { IVaultV2Factory } from "@vault-v2/interfaces/IVaultV2Factory.sol";
import { IMorphoMarketV1AdapterV2 } from "@vault-v2/adapters/interfaces/IMorphoMarketV1AdapterV2.sol";
import { IMorphoMarketV1AdapterV2Factory } from "@vault-v2/adapters/interfaces/IMorphoMarketV1AdapterV2Factory.sol";
import { MarketParams } from "@morpho-blue/interfaces/IMorpho.sol";

import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { EqualizeUtilizationsStrategy } from "@team/strategies/EqualizeUtilizationsStrategy.sol";
import { IReallocationStrategy } from "@team/interfaces/IReallocationStrategy.sol";

import { ForecastStore } from "../../../src/vault/ForecastStore.sol";
import { ForesightStrategy } from "../../../src/vault/ForesightStrategy.sol";
import { ForesightReactive } from "../../../src/reactive/ForesightReactive.sol";
import { IForesightReactive as I } from "../../../src/reactive/IForesightReactive.sol";
import { FR, Pub, Core } from "../../../src/reactive/lib/FRStorage.sol";
import { ForesightTypes as T } from "../../../src/interfaces/IForecastStore.sol";
import { RevivableLock, IReallocationReactiveLifecycle } from "../../../src/lab/RevivableLock.sol";
import { Frame, Tick, SrcLog, OpenParams, TapeFormat as F } from "../../../src/lab/TapeTypes.sol";
import { ExperimentMeter } from "../../../src/lab/ExperimentMeter.sol";
import { IWithdrawRecorder } from "../../../src/lab/WithdrawProbe.sol";
import { ITapeDriverView } from "../../../src/lab/interfaces/ILabHooks.sol";

import { LabFixture } from "../../lab/helpers/LabFixture.sol";
import { FRConfig } from "../../../script/lib/FRConfig.sol";

/// @notice The whole Foresight lab stack, as spec section 3 and the section 10 runbook deploy it, on one Foundry EVM
/// that reactive-test-lib (omni branch) (the real Omni system contract, callback proxies and subscription index) turns into two
/// chains:
///
/// - **Base Sepolia (84532):** real Morpho Blue + AdaptiveCurveIrm, the 12 clone markets in four triplets, four Vault V2
///   with Morpho Market V1 adapters (arms A, C2, B, D), the TapeDriver, WithdrawProbe and ExperimentMeter (the lab
///   fixture of test/lab), the team's unmodified `ReactiveAllocator` x3 (AC, B, D) and `EqualizeUtilizationsStrategy`,
///   Foresight's `ForecastStore` and `ForesightStrategy`, and a callback proxy with the **live Base parameters**
///   (extraGas 80k, maxChargeGas 50k, gas price coefficient 1.1).
/// - **Lasna (5318007):** the team's unmodified `ReallocationReactive` x3 (RR-AC owned by `RevivableLock`, RR-B owned
///   by FR-LAB, RR-D owned by FR-BASE), with the team defaults converted to Lasna blocks, and two `ForesightReactive`
///   instances: FR-LAB (MODEL) and FR-BASE (BASELINE), in split-tick mode (three hops per tick, spec-v1.2 7.1).
///
/// **Slot 1** (build plan P5 L1; spec-v1.2 D14, 8) holds arm C2 (vault 1 on ForesightStrategy STATIC under RR-AC) or,
/// with `StackConfig.armE`, arm E: FR-E (TRIGGER: CP1, no gate, a material move of 2 pp pokes) owning its own RR-E,
/// allocator-E, and vault 1 registered on the team's Equalize (FR-E's publishes are inert for it; only the poke
/// differs from arm A). RR-AC then runs vault A alone.
///
/// **The Mini's topology** (`StackConfig.miniArms`; deploy/mini.json `arms` = 5, script/Mini.s.sol, LabDeploy mask 0x5;
/// spec-v1.2 5.5, D34) deploys arms A and B only: vaults A and B (no vault in slots 1 and 3), allocators AC and B, the
/// store with FR-LAB as its only source, RR-AC on vault A alone (the Mini's RR-A, handed to the RevivableLock) and RR-B
/// owned by FR-LAB; no C2, no D, no RR-D, no FR-BASE, no arm E. Base and Lasna funding are deploy/mini.json's. The 12
/// clone markets and the driver's four triplets stay, as on the Mini's Base side. `make mini` and `make demo` use it.
///
/// **v1.2 FR deployment** (build plan P5 L2; `script/lib/FRConfig.sol`): `ModelParams`, `EnsParams` and `TierParams`
/// from `deploy/fr-params.json` for every instance (the same `TierParams`, spec-v1.2 6); after the wiring,
/// `setKind(kind, true)` (`StackConfig.kind`, 3 = TAPE_TEST for the lab) → `initState` from a hash-checked InitState
/// file → `lockConfig`, last. Split mode subscribes the v1.2 `TickContinue` (`FR.TICK_CONTINUE_V12`).
///
/// Clocks: tape time is the Base Sepolia timestamp (`vm.warp`); the shared block number is Lasna's, advanced at
/// 1.083 s per block (`_now`), and Cron1000 fires whenever it crosses a multiple of 1000. Every TapeDriver call is
/// followed by `_reactUntilQuiescent`, so each origin log, reactive transaction and callback runs through the real
/// system contract in stream order.
///
/// reactive-test-lib (omni branch) delivers logIndex, blockHash and txHash as 0, so both FR instances run with
/// `F_SYNTH_INDEX` (a running per-block index; docs/reactive.md section 3) until the upstream fix lands.
abstract contract LabStack is ReactiveTest, LabFixture {
    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                CONSTANTS                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    uint256 internal constant LASNA = 5_318_007;
    uint256 internal constant BASE_SEPOLIA = 84_532;
    /// @dev Live Base callback proxy parameters (spec section 1; docs/vault.md section 5).
    uint256 internal constant EXTRA_GAS = 80_000;
    uint256 internal constant MAX_CHARGE_GAS = 50_000;
    uint256 internal constant COEFF_PER_1000 = 1_100;
    /// @dev Lasna block time in milliseconds (spec section 1).
    uint256 internal constant LASNA_BLOCK_MS = 1_083;
    uint256 internal constant LASNA_B0 = 30_000_000;

    /// @dev Team defaults (deploy/example.json) converted to Lasna blocks (spec section 3.1).
    uint64 internal constant MIN_GAP = 665;
    uint64 internal constant ACK_TIMEOUT = 1_847;
    uint64 internal constant HEARTBEAT = 15_956;
    uint8 internal constant MAX_ATTEMPTS = 3;
    uint64 internal constant RR_CALLBACK_GAS = 3_000_000;
    uint256 internal constant MIN_FLOW = 0.5e18;
    /// @dev Allocator settings from the team's deploy/example.json.
    uint32 internal constant COOLDOWN = 600;
    uint16 internal constant MAX_MOVE_BPS = 2_000;
    uint16 internal constant RESERVE_BPS = 1_000;
    uint16 internal constant HEADROOM_BPS = 1_000;
    /// @dev ForesightStrategy for B and D (spec 5.5); C2's static floor is research S0.1's rough idle-matched value.
    uint16 internal constant FLOOR_BPS = 1_500;
    uint16 internal constant MAX_EXTRA_BPS = 3_000;
    uint16 internal constant OUTFLOW_CAP_BPS = 2_000;
    uint16 internal constant LIQ_SAFETY_BPS = 500;
    uint16 internal constant C2_STATIC_FLOOR_BPS = 1_100;
    /// @dev FR publish settings (spec 5.3).
    uint32 internal constant PUBLISH_GAS = 600_000;
    uint16 internal constant TIMEOUT_BLOCKS = 20;
    uint32 internal constant MAX_TTL = 900;

    uint8 internal constant ARM_A = 0;
    uint8 internal constant ARM_C2 = 1;
    /// @dev Arm E takes slot 1 (triplet 1, vault 1) instead of C2 (spec-v1.2 D14: `src/lab` has four triplets).
    uint8 internal constant ARM_E = 1;
    uint8 internal constant ARM_B = 2;
    uint8 internal constant ARM_D = 3;

    /// @dev Topics the tests look for.
    bytes32 internal constant TOPIC_CALLBACK_REQUEST = OmniConstants.TOPIC_CALLBACK_REQUEST;
    bytes32 internal constant TOPIC_REBALANCE_PROCESSED = bytes32(FR.REBALANCE_PROCESSED);
    bytes32 internal constant TOPIC_FORECAST_ACK = bytes32(FR.FORECAST_ACK);

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 STATE                                                      */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice Stack options.
    /// @param tapeId The tape the FR clocks follow (TapeTick topic1).
    /// @param marketIds The tape's mainnet market ids (M1, M2, L): FR slots route on them.
    /// @param startTime Base timestamp at deployment (the tape opens later, at its own fromTime).
    /// @param watchClones Each team RR also watches its triplet's clone Borrow/Repay/Liquidate (spec 5.1). Off in
    /// e2e tests that need a deterministic RR schedule; on in `make reproduce`.
    /// @param labH FR-LAB's horizon H (0 = the default, 12).
    /// @param permissiveLabTiers Relax the tier gate (evidence floor 1 label per H, no loss floor, any coverage) so
    /// CALIBRATED can open within a test-sized warm-up. Applied to every FR instance, so they keep the same
    /// `TierParams` (spec-v1.2 6). Never used by `make reproduce`.
    /// @param armE Slot 1 = arm E (FR-E TRIGGER + RR-E + allocator-E + vault 1 on Equalize) instead of C2 (L1).
    /// @param kind 0: keep the deployment's kind (TAPE, 1) and its board; else `setKind(kind, true)` on every FR before
    /// `initState` (the lab: 3 = TAPE_TEST, spec-v1.2 5.2; the Mini and `make demo`: 2 = DEMO).
    /// @param initLab InitState file for FR-LAB (`FRConfig` format, hash-checked); "" = no `initState`.
    /// @param initBase ... for FR-BASE. @param initE ... for FR-E.
    /// @param lock `lockConfig()` on every FR, last.
    /// @param miniArms deploy/mini.json's topology (`arms` = 5): arms A and B only, RR-AC on vault A alone, no C2, no D,
    /// no RR-D, no FR-BASE (allocD, rrD, frBase stay zero, as do vaults[1], vaults[3] and their adapters); the Mini's
    /// funding. Not combinable with `armE`. False (the default) keeps the lab's four arms.
    struct StackConfig {
        bytes32 tapeId;
        bytes32[3] marketIds;
        uint256 startTime;
        bool watchClones;
        uint8 labH;
        bool permissiveLabTiers;
        bool armE;
        uint8 kind;
        string initLab;
        string initBase;
        string initE;
        bool lock;
        bool miniArms;
    }

    /// @dev deploy/mini.json `.funding` (spec-v1.2 9.4 O4): Base prepaid callback credit (store, each allocator) and the
    /// Lasna balances PHASE=lasna sends (each RR, FR-LAB). `StackConfig.miniArms` only; the lab keeps spec 5.6's.
    uint256 internal constant MINI_STORE_WEI = 0.005 ether;
    uint256 internal constant MINI_ALLOCATOR_WEI = 0.01 ether;
    uint256 internal constant MINI_RR_WEI = 2 ether;
    uint256 internal constant MINI_FR_WEI = 30 ether;

    StackConfig internal cfg;
    FeeMode internal fees = FeeMode.Subsidized;

    address internal proxy;
    address internal storeOwner = makeAddr("storeOwner");
    address internal rrOperator = makeAddr("rrOperator");
    ForecastStore internal store;
    EqualizeUtilizationsStrategy internal equalize;
    ForesightStrategy internal strategy;
    ReactiveAllocator internal allocAC;
    ReactiveAllocator internal allocB;
    ReactiveAllocator internal allocD;
    /// @dev Arm E only (`StackConfig.armE`).
    ReactiveAllocator internal allocE;
    ReallocationReactive internal rrAC;
    ReallocationReactive internal rrB;
    ReallocationReactive internal rrD;
    ReallocationReactive internal rrE;
    RevivableLock internal lock;
    ForesightReactive internal frLab;
    ForesightReactive internal frBase;
    ForesightReactive internal frE;

    uint256 internal t0;

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                               DEPLOYMENT                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice Deploys and wires the whole stack in the order of the spec section 10 runbook.
    function _deployStack(StackConfig memory c) internal {
        require(!(c.miniArms && c.armE), "LabStack: miniArms (arms A and B) has no slot 1, so no arm E");
        // The lab's four arms, or the Mini's two (`miniArms`: A and B; deploy/mini.json `arms` = 5).
        bool lab = !c.miniArms;
        cfg = c;
        _reactiveSetUp(LASNA);
        _registerLiveChain(BASE_SEPOLIA);

        // 1. Base Sepolia: mocks, oracles, clone markets, vaults and adapters, driver, probe, meter (lab fixture). The
        //    Mini's base has vaults A and B only.
        _switchToChain(BASE_SEPOLIA);
        _deployLab(lab, c.startTime);
        if (!lab) _deployMiniVaults();
        t0 = c.startTime;
        equalize = new EqualizeUtilizationsStrategy();
        strategy = new ForesightStrategy();
        store = new ForecastStore(IPayable(payable(proxy)), storeOwner, address(morpho), MAX_TTL);

        // 4. Lasna (the allocators need the RR addresses): team RRs and the FR instances (v1.2 parameters from
        //    deploy/fr-params.json, build plan P5 L2).
        _switchToChain(LASNA);
        vm.startPrank(rrOperator);
        rrAC = new ReallocationReactive(FR.CRON1000, 8);
        rrB = new ReallocationReactive(FR.CRON1000, 8);
        if (lab) rrD = new ReallocationReactive(FR.CRON1000, 8);
        if (c.armE) rrE = new ReallocationReactive(FR.CRON1000, 8);
        vm.stopPrank();
        frLab = new ForesightReactive(_frDeployment(FR.MODE_MODEL));
        if (lab) frBase = new ForesightReactive(_frDeployment(FR.MODE_BASELINE));
        if (c.armE) frE = new ForesightReactive(_frDeployment(FR.MODE_TRIGGER));
        _registerContract(LASNA, address(rrAC));
        _registerContract(LASNA, address(rrB));
        if (lab) _registerContract(LASNA, address(rrD));
        _registerContract(LASNA, address(frLab));
        if (lab) _registerContract(LASNA, address(frBase));
        if (c.armE) {
            _registerContract(LASNA, address(rrE));
            _registerContract(LASNA, address(frE));
        }

        // 1 (cont). Base Sepolia: the team's allocators, owned by the curator.
        _switchToChain(BASE_SEPOLIA);
        allocAC = new ReactiveAllocator(IPayable(payable(proxy)), address(rrAC), curator);
        allocB = new ReactiveAllocator(IPayable(payable(proxy)), address(rrB), curator);
        if (lab) allocD = new ReactiveAllocator(IPayable(payable(proxy)), address(rrD), curator);
        if (c.armE) allocE = new ReactiveAllocator(IPayable(payable(proxy)), address(rrE), curator);

        // 2. Vault wiring. Slot 1: C2 (STATIC under allocator AC) or E (the team's Equalize under allocator E); none
        //    in the Mini.
        _wireVault(ARM_A, allocAC, _equalizeSettings());
        if (c.armE) {
            _wireVault(ARM_E, allocE, _equalizeSettings());
        } else if (lab) {
            _wireVault(ARM_C2, allocAC, _foresightSettings(allocAC, ForesightStrategy.Mode.STATIC, address(0)));
        }
        _wireVault(ARM_B, allocB, _foresightSettings(allocB, ForesightStrategy.Mode.FORECAST, address(frLab)));
        if (lab) {
            _wireVault(ARM_D, allocD, _foresightSettings(allocD, ForesightStrategy.Mode.FORECAST, address(frBase)));
        }

        // 3. Store: the lab sources, slots primed with the ids each publishes (its own triplet's clone ids). FR-E is a
        //    source too (its ack gates its poke), though no strategy reads it. The Mini's only source is FR-LAB.
        vm.startPrank(storeOwner);
        store.setSource(address(frLab), true, _cloneIds(ARM_B));
        if (lab) store.setSource(address(frBase), true, _cloneIds(ARM_D));
        if (c.armE) store.setSource(address(frE), true, _cloneIds(ARM_E));
        vm.stopPrank();
        // Funding: the lab's spec 5.6 (0.02 ETH per store, 0.05 ETH per allocator), or the Mini's deploy/mini.json.
        uint256 allocWei = lab ? 0.05 ether : MINI_ALLOCATOR_WEI;
        vm.deal(address(store), lab ? 0.02 ether : MINI_STORE_WEI);
        vm.deal(address(allocAC), allocWei);
        vm.deal(address(allocB), allocWei);
        if (lab) vm.deal(address(allocD), allocWei);
        if (c.armE) vm.deal(address(allocE), allocWei);

        _registerContract(BASE_SEPOLIA, address(driver));
        _registerContract(BASE_SEPOLIA, address(store));
        _registerContract(BASE_SEPOLIA, address(allocAC));
        _registerContract(BASE_SEPOLIA, address(allocB));
        if (lab) _registerContract(BASE_SEPOLIA, address(allocD));
        if (c.armE) _registerContract(BASE_SEPOLIA, address(allocE));
        for (uint256 j; j < 4; ++j) {
            if (address(vaults[j]) != address(0)) _registerContract(BASE_SEPOLIA, address(vaults[j]));
        }
        if (c.watchClones) _registerContract(BASE_SEPOLIA, address(morpho));

        // 4 (cont). Lasna wiring: the team RRs, RR-AC handed to the lock, then each FR and its RR.
        _switchToChain(LASNA);
        _wireRR(rrAC, allocAC, ARM_A);
        if (lab && !c.armE) {
            vm.prank(rrOperator);
            rrAC.addVault(BASE_SEPOLIA, address(vaults[ARM_C2]), _rrParams());
            if (c.watchClones) _watch(rrAC, ARM_C2);
        }
        address predicted = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));
        vm.prank(rrOperator);
        rrAC.transferOwnership(predicted);
        lock = new RevivableLock(IReallocationReactiveLifecycle(address(rrAC)));

        _wireRR(rrB, allocB, ARM_B);
        if (lab) _wireRR(rrD, allocD, ARM_D);
        if (c.armE) _wireRR(rrE, allocE, ARM_E);
        _wireFR(frLab, rrB, allocB, ARM_B);
        if (lab) _wireFR(frBase, rrD, allocD, ARM_D);
        if (c.armE) _wireFR(frE, rrE, allocE, ARM_E);
        if (c.labH != 0 || c.permissiveLabTiers) _tuneLab(c.labH, c.permissiveLabTiers);

        // v1.2 order, last (spec-v1.2 5.2 step 4, 7.9): setKind(kind, true) -> initState -> lockConfig.
        _finishFR(frLab, c.initLab);
        if (lab) _finishFR(frBase, c.initBase);
        if (c.armE) _finishFR(frE, c.initE);

        uint256 frWei = lab ? 10 ether : MINI_FR_WEI;
        uint256 rrWei = lab ? 10 ether : MINI_RR_WEI;
        vm.deal(address(frLab), frWei);
        vm.deal(address(rrAC), rrWei);
        vm.deal(address(rrB), rrWei);
        if (lab) {
            vm.deal(address(frBase), frWei);
            vm.deal(address(rrD), rrWei);
        }
        if (c.armE) {
            vm.deal(address(frE), frWei);
            vm.deal(address(rrE), rrWei);
        }

        // Apply every subscription made above.
        _reactUntilQuiescent(FeeMode.Subsidized, 4);
    }

    /// @dev `StackConfig.miniArms`: the lab fixture's vaults (LabFixture._deployVaults: the canonical factories, the
    /// caps, the forceDeallocate penalty, L as liquidity market, the probe as the only depositor of 50 tWETH, the
    /// starting split M1 20 / M2 10 / L 20) for arms A and B only, as LabDeploy deploys mask 0x5 (deploy/mini.json:
    /// `startSplitBps` [4000, 2000] of `assetsPerVault` 50 tWETH). The fixture built the meter before any vault
    /// existed; it is rebuilt over [A, 0, B, 0] and set as the probe's recorder and the driver's meter hook.
    function _deployMiniVaults() internal {
        IVaultV2Factory vaultFactory = IVaultV2Factory(deployCode("VaultV2Factory.sol:VaultV2Factory"));
        IMorphoMarketV1AdapterV2Factory adapterFactory = IMorphoMarketV1AdapterV2Factory(
            deployCode(
                "MorphoMarketV1AdapterV2Factory.sol:MorphoMarketV1AdapterV2Factory", abi.encode(address(morpho), irm)
            )
        );
        uint8[2] memory arms = [ARM_A, ARM_B];
        for (uint256 k; k < 2; ++k) {
            uint256 j = arms[k];
            IVaultV2 v = IVaultV2(vaultFactory.createVaultV2(operator, address(tWETH), bytes32(j)));
            IMorphoMarketV1AdapterV2 a =
                IMorphoMarketV1AdapterV2(adapterFactory.createMorphoMarketV1AdapterV2(address(v)));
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
            _curatorDo(v, abi.encodeCall(IVaultV2.setForceDeallocatePenalty, (address(a), FORCE_DEALLOCATE_PENALTY)));
            vm.startPrank(allocator);
            v.setLiquidityAdapterAndData(address(a), abi.encode(clones[j * 3 + 2]));
            v.setMaxRate(MAX_MAX_RATE);
            vm.stopPrank();
        }
        vm.startPrank(operator);
        tWETH.mint(address(probe), 2 * VAULT_ASSETS);
        probe.setVaults(vaults);
        probe.fund(VAULT_ASSETS);
        vm.stopPrank();
        for (uint256 k; k < 2; ++k) {
            _move(arms[k], 2, 0, 20e18);
            _move(arms[k], 2, 1, 10e18);
        }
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

    /// @dev Registers a chain with reactive-test-lib, then replaces its callback proxy with one carrying the live Base
    /// parameters (the library's default proxy uses extraGas 100k and coefficient 1.0, and has no setters). The
    /// library delivers through `_env.callbackProxyOf[chainId]`, pranking as its default callback sender.
    function _registerLiveChain(uint256 chainId) internal {
        _registerChain(chainId);
        address[] memory senders = new address[](1);
        senders[0] = OmniConstants.CALLBACK_SENDER;
        proxy = address(
            new ERC1967Proxy(
                address(new CallbackProxy()),
                abi.encode(
                    CallbackProxy.InitialConfig({
                        owner: address(this),
                        maxChargeGas: MAX_CHARGE_GAS,
                        extraGas: EXTRA_GAS,
                        gasPriceCoeffPer1000: COEFF_PER_1000,
                        callbackSenders: senders
                    })
                )
            )
        );
        _env.callbackProxyOf[chainId] = proxy;
    }

    /// @dev Spec section 10 runbook, step 2: registerVault and addMarket before the allocator pass-throughs; the
    /// curator's setIsAllocator (timelock 0); the pass-throughs (liquidity market L, max rate). Caps and the deposit
    /// were made by the lab fixture (caps before any deposit). The fixture's helper allocator is then removed, so the
    /// team allocator is the vault's only allocator.
    function _wireVault(uint8 arm, ReactiveAllocator a, ReactiveAllocator.Settings memory s) internal {
        IVaultV2 v = vaults[arm];
        vm.startPrank(curator);
        a.registerVault(address(v), adapters[arm], s);
        for (uint256 r; r < 3; ++r) {
            a.addMarket(address(v), clones[arm * 3 + r]);
        }
        vm.stopPrank();
        _curatorDo(v, abi.encodeCall(IVaultV2.setIsAllocator, (address(a), true)));
        vm.startPrank(curator);
        a.setLiquidityAdapterAndData(address(v), address(adapters[arm]), abi.encode(clones[arm * 3 + 2]));
        a.setMaxRate(address(v), MAX_MAX_RATE);
        vm.stopPrank();
        _curatorDo(v, abi.encodeCall(IVaultV2.setIsAllocator, (allocator, false)));
    }

    function _wireRR(ReallocationReactive rr, ReactiveAllocator a, uint8 arm) internal {
        vm.startPrank(rrOperator);
        rr.setAllocator(BASE_SEPOLIA, address(a));
        rr.addVault(BASE_SEPOLIA, address(vaults[arm]), _rrParams());
        vm.stopPrank();
        if (cfg.watchClones) _watch(rr, arm);
    }

    function _watch(ReallocationReactive rr, uint8 arm) internal {
        vm.startPrank(rrOperator);
        for (uint256 r; r < 3; ++r) {
            rr.watchMarket(BASE_SEPOLIA, address(vaults[arm]), address(morpho), driver.cloneId(arm * 3 + r));
        }
        vm.stopPrank();
    }

    /// @dev One FR instance: three slots on the TapeDriver's mainnet-id logs (published under its own triplet's clone
    /// ids), the TapeTick clock, the store, Aave WETH, split ticks, and its team RR (transferOwnership then
    /// acceptRrOwnership).
    function _wireFR(ForesightReactive fr, ReallocationReactive rr, ReactiveAllocator a, uint8 arm) internal {
        bytes32[] memory pubIds = _cloneIds(arm);
        for (uint8 i; i < 3; ++i) {
            fr.setSlot(
                i, I.SlotConfig(uint64(BASE_SEPOLIA), address(driver), cfg.marketIds[i], pubIds[i], address(adapters[arm]), false)
            );
        }
        fr.setClock(FR.CLOCK_TAPE, BASE_SEPOLIA, address(driver), uint256(cfg.tapeId));
        fr.setStore(BASE_SEPOLIA, address(store), PUBLISH_GAS, TIMEOUT_BLOCKS, uint16(MAX_TTL));
        fr.setAave(BASE_SEPOLIA, address(driver), AAVE_WETH, 1500);
        fr.setFlags(FR.F_SPLIT | FR.F_SYNTH_INDEX);
        vm.prank(rrOperator);
        rr.transferOwnership(address(fr));
        fr.setRR(address(rr), BASE_SEPOLIA, address(vaults[arm]), address(a));
        fr.acceptRrOwnership();
    }

    /// @dev The constructor argument of every lab FR: spec-v1.2 parameters from deploy/fr-params.json, kind TAPE.
    function _frDeployment(uint8 mode) internal view returns (I.Deployment memory) {
        return FRConfig.deployment(FRConfig.PARAMS, mode, T.KIND_TAPE);
    }

    /// @dev Test-sized tuning, before the kind, the state and the lock: FR-LAB's H, and the permissive gate on every
    /// instance (so all keep the same TierParams).
    function _tuneLab(uint8 H, bool permissive) internal {
        if (H != 0) {
            (I.ModelParams memory mp,,) = FRConfig.readParams(FRConfig.PARAMS);
            mp.H = H;
            frLab.setModelParams(mp);
        }
        if (permissive) {
            I.TierParams memory tp = _permissiveTiers();
            frLab.setTierParams(tp);
            if (address(frBase) != address(0)) frBase.setTierParams(tp);
            if (cfg.armE) frE.setTierParams(tp);
        }
    }

    /// @dev setKind(kind, true) -> initState(stateHash, st) from `initFile` (hash-checked by FRConfig.loadInit, then
    /// on chain) -> lockConfig, each only if configured.
    function _finishFR(ForesightReactive fr, string memory initFile) internal {
        if (cfg.kind != 0) fr.setKind(cfg.kind, true);
        if (bytes(initFile).length != 0) {
            (bytes32 h,, I.InitState memory st) = FRConfig.loadInit(initFile);
            fr.initState(h, st);
        }
        if (cfg.lock) fr.lockConfig();
    }

    function _permissiveTiers() internal view returns (I.TierParams memory tp) {
        (,, tp) = FRConfig.readParams(FRConfig.PARAMS);
        tp.minLabelsPerH = 1;
        tp.lossMinQ24 = 0;
        tp.covCloseLoQ24 = 0;
        tp.covOpenLoQ24 = 0;
        tp.covOpenHiQ24 = uint32(FR.Q24);
        tp.covCloseHiQ24 = uint32(FR.Q24);
    }

    function _rrParams() internal pure returns (ReallocationReactive.VaultParams memory) {
        return ReallocationReactive.VaultParams({
            minGapBlocks: MIN_GAP,
            ackTimeoutBlocks: ACK_TIMEOUT,
            heartbeatBlocks: HEARTBEAT,
            maxAttempts: MAX_ATTEMPTS,
            callbackGasLimit: RR_CALLBACK_GAS,
            minFlowAssets: MIN_FLOW
        });
    }

    function _equalizeParams() internal pure returns (bytes memory) {
        return abi.encode(EqualizeUtilizationsStrategy.Params(250, new bytes32[](0), new uint256[](0), 0.9999e18));
    }

    function _equalizeSettings() internal view returns (ReactiveAllocator.Settings memory) {
        return ReactiveAllocator.Settings(
            IReallocationStrategy(address(equalize)), _equalizeParams(), COOLDOWN, MAX_MOVE_BPS, RESERVE_BPS, HEADROOM_BPS
        );
    }

    function _foresightParams(ReactiveAllocator a, ForesightStrategy.Mode mode, address source)
        internal
        view
        returns (ForesightStrategy.Params memory)
    {
        bool forecast = mode == ForesightStrategy.Mode.FORECAST;
        return ForesightStrategy.Params({
            base: IReallocationStrategy(address(equalize)),
            baseParams: _equalizeParams(),
            allocator: address(a),
            mode: mode,
            store: forecast ? address(store) : address(0),
            source: source,
            floorBps: FLOOR_BPS,
            maxExtraBps: MAX_EXTRA_BPS,
            outflowCapBps: OUTFLOW_CAP_BPS,
            liqSafetyBps: LIQ_SAFETY_BPS,
            staticFloorBps: forecast ? 0 : C2_STATIC_FLOOR_BPS
        });
    }

    function _foresightSettings(ReactiveAllocator a, ForesightStrategy.Mode mode, address source)
        internal
        view
        returns (ReactiveAllocator.Settings memory)
    {
        return ReactiveAllocator.Settings(
            IReallocationStrategy(address(strategy)),
            abi.encode(_foresightParams(a, mode, source)),
            COOLDOWN,
            MAX_MOVE_BPS,
            RESERVE_BPS,
            HEADROOM_BPS
        );
    }

    function _cloneIds(uint8 arm) internal view returns (bytes32[] memory ids) {
        ids = new bytes32[](3);
        for (uint256 r; r < 3; ++r) {
            ids[r] = driver.cloneId(arm * 3 + r);
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                           CLOCKS AND STEPPING                                              */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice Moves both clocks to tape time `t`: the Base timestamp, and the Lasna block number at 1.083 s per
    /// block from the deployment. Fires Cron1000 when a multiple of 1000 is crossed. Never moves backwards.
    function _now(uint256 t) internal {
        if (t > vm.getBlockTimestamp()) vm.warp(t);
        uint256 bn = LASNA_B0 + (t > t0 ? (t - t0) * 1000 / LASNA_BLOCK_MS : 0);
        uint256 old = vm.getBlockNumber();
        if (bn > old) {
            vm.roll(bn);
            if (bn / 1000 > old / 1000) _emitCron(bn - bn % 1000);
        }
    }

    /// @notice Moves the Lasna block number forward by `blocks` (and time by 1.083 s per block), with cron.
    function _forward(uint256 blocks) internal {
        uint256 old = vm.getBlockNumber();
        uint256 bn = old + blocks;
        vm.roll(bn);
        vm.warp(vm.getBlockTimestamp() + blocks * LASNA_BLOCK_MS / 1000);
        if (bn / 1000 > old / 1000) _emitCron(bn - bn % 1000);
    }

    /// @notice One TapeDriver call at tape time `time`, then every reaction and callback it causes, in stream order.
    function _step(Frame[] memory fs, Tick[] memory ts, uint256 time) internal returns (CallbackResult[] memory) {
        _now(time);
        vm.prank(operator);
        driver.advance(fs, ts);
        return _reactUntilQuiescent(fees, 16);
    }

    /// @notice Runs the reactive pipeline on whatever was emitted since the last cycle (cron, callbacks, ...).
    function _settle() internal returns (CallbackResult[] memory) {
        return _reactUntilQuiescent(fees, 16);
    }

    /// @notice `_step`, except that the network never delivers the reactive-chain logs of `emitter` with `topic0` and
    /// `topic2` (e.g. FR's own TickContinue for one hop): each cycle's carried-over logs are filtered before the next
    /// cycle. The held-back logs are returned in order, so a test can deliver them late with `_deliverLate`.
    function _stepLosing(
        Frame[] memory fs,
        Tick[] memory ts,
        uint256 time,
        address emitter,
        bytes32 topic0,
        uint256 topic2
    )
        internal
        returns (CallbackResult[] memory r, Vm.Log[] memory held)
    {
        _now(time);
        vm.prank(operator);
        driver.advance(fs, ts);
        delete _env.capturedLogs; // accumulate captured logs across rounds, as _reactUntilQuiescent does
        r = new CallbackResult[](0);
        held = new Vm.Log[](0);
        for (uint256 round; round < 16; ++round) {
            r = _catResults(r, ReactEngine.run(_env, vm, fees));
            held = _concatLogs(held, _holdPending(emitter, topic0, topic2));
            if (_env.pendingLogs.length == 0) break;
        }
    }

    /// @notice Delivers logs held back by `_stepLosing` now (a late delivery), then settles.
    function _deliverLate(Vm.Log[] memory logs) internal returns (CallbackResult[] memory) {
        for (uint256 i; i < logs.length; ++i) {
            _env.pendingLogs.push(logs[i]);
        }
        return _settle();
    }

    function _holdPending(address emitter, bytes32 topic0, uint256 topic2) private returns (Vm.Log[] memory out) {
        uint256 n = _env.pendingLogs.length;
        Vm.Log[] memory all = new Vm.Log[](n);
        for (uint256 i; i < n; ++i) {
            all[i] = _env.pendingLogs[i];
        }
        delete _env.pendingLogs;
        out = new Vm.Log[](n);
        uint256 k;
        for (uint256 i; i < n; ++i) {
            Vm.Log memory l = all[i];
            if (
                l.emitter == emitter && l.topics.length > 2 && l.topics[0] == topic0 && uint256(l.topics[2]) == topic2
            ) {
                out[k++] = l;
            } else {
                _env.pendingLogs.push(l);
            }
        }
        assembly {
            mstore(out, k)
        }
    }

    function _catResults(CallbackResult[] memory a, CallbackResult[] memory b)
        private
        pure
        returns (CallbackResult[] memory c)
    {
        c = new CallbackResult[](a.length + b.length);
        for (uint256 i; i < a.length; ++i) {
            c[i] = a[i];
        }
        for (uint256 i; i < b.length; ++i) {
            c[a.length + i] = b[i];
        }
    }

    function _concatLogs(Vm.Log[] memory a, Vm.Log[] memory b) private pure returns (Vm.Log[] memory c) {
        c = new Vm.Log[](a.length + b.length);
        for (uint256 i; i < a.length; ++i) {
            c[i] = a[i];
        }
        for (uint256 i; i < b.length; ++i) {
            c[a.length + i] = b[i];
        }
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                          HAND-BUILT TAPES                                                  */
    /* ---------------------------------------------------------------------------------------------------------- */

    uint64 internal nextSeq;
    uint64 internal nextTickNo = 1;

    /// @notice Hand tape config for `_deployStack`: the lab fixture's hand ids and tape id.
    function _handConfig(bool watchClones, uint8 labH, bool permissive) internal pure returns (StackConfig memory c) {
        c.tapeId = keccak256("hand-tape");
        c.marketIds = [ID_M1, ID_M2, ID_L];
        // Ten minutes before the open: the RRs' first heartbeat (15,956 Lasna blocks after wiring) then falls after a
        // 175-tick warm-up, so it cannot pre-empt the poke tests (an earlier heartbeat makes FR skip with MIN_GAP).
        c.startTime = HAND_T0 - 10 minutes;
        c.watchClones = watchClones;
        c.labH = labH;
        c.permissiveLabTiers = permissive;
    }

    /// @notice Opens the hand tape at HAND_T0 with mainnet-like totals (u = 0.90 on every market) and Aave rates, then
    /// lets the FRs initialise on tick 0.
    function _openHand() internal {
        uint256[3] memory tsa = [uint256(1_000e18), 800e18, 400e18];
        uint256[3] memory tba = [uint256(900e18), 720e18, 360e18];
        OpenParams memory p = _handOpen(tsa, tba, F.FLAGS_DEFAULT);
        p.truth0.truth[7] = _aaveWord(0.02e27, 0.03e27);
        _now(HAND_T0);
        vm.prank(operator);
        driver.openTape(p);
        _settle();
    }

    function _aaveWord(uint256 lr, uint256 vbr) internal pure returns (uint256) {
        return lr << 128 | vbr;
    }

    /// @notice Tick `nextTickNo` of the hand tape, with the driver's mirror as truth (no drift).
    function _handTick() internal returns (CallbackResult[] memory r) {
        Tick memory k = _tickNow(nextTickNo);
        k.truth[7] = _aaveWord(0.02e27, 0.03e27);
        r = _step(_noFrames(), _ticks(k), k.tapeTime);
        ++nextTickNo;
    }

    /// @notice `_handTick`, with `fr`'s own TickContinue for hop `hop` never delivered (held back and returned).
    function _handTickLosingHop(ForesightReactive fr, uint8 hop) internal returns (Vm.Log[] memory held) {
        Tick memory k = _tickNow(nextTickNo);
        k.truth[7] = _aaveWord(0.02e27, 0.03e27);
        (, held) = _stepLosing(_noFrames(), _ticks(k), k.tapeTime, address(fr), bytes32(FR.TICK_CONTINUE_V12), hop);
        ++nextTickNo;
    }

    /// @notice `n` quiet hand ticks.
    function _handTicks(uint256 n) internal {
        for (uint256 i; i < n; ++i) {
            _handTick();
        }
    }

    /// @notice One frame (one mainnet transaction) `offset` seconds after the last tick, carrying `logs`.
    function _handFrame(SrcLog[] memory logs, uint64 offset) internal returns (CallbackResult[] memory) {
        uint64 time = HAND_T0 + 80 * (nextTickNo - 1) + offset;
        Frame memory f = _frame(nextSeq++, time, logs);
        return _step(_frames(f), _noTicks(), time);
    }

    /// @notice A borrow of `assets` in hand market role `role`, as a one-log frame.
    function _handBorrow(uint256 role, uint256 assets, uint64 offset) internal returns (CallbackResult[] memory) {
        return _handFrame(_one(_borrowLog(0, _handIds()[role], assets)), offset);
    }

    function _handRepay(uint256 role, uint256 assets, uint64 offset) internal returns (CallbackResult[] memory) {
        return _handFrame(_one(_repayLog(0, _handIds()[role], assets)), offset);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                 READS                                                      */
    /* ---------------------------------------------------------------------------------------------------------- */

    function _pub(ForesightReactive fr) internal view returns (Pub memory p) {
        (p,) = fr.pub();
    }

    function _core(ForesightReactive fr) internal view returns (Core memory) {
        return fr.core();
    }

    function _rrState(ReallocationReactive rr, uint8 arm) internal view returns (ReallocationReactive.VaultState memory s) {
        (, s,) = rr.vaultInfo(BASE_SEPOLIA, address(vaults[arm]));
    }

    function _deliveredTo(CallbackResult[] memory rs, address recipient) internal pure returns (uint256 n) {
        for (uint256 i; i < rs.length; ++i) {
            if (rs[i].recipient == recipient && rs[i].success) ++n;
        }
    }

    function _firstTo(CallbackResult[] memory rs, address recipient) internal pure returns (CallbackResult memory r) {
        for (uint256 i; i < rs.length; ++i) {
            if (rs[i].recipient == recipient) return rs[i];
        }
    }

    /// @dev Payload arg0 (the injected rvmId) of a delivered callback.
    function _arg0(bytes memory payload) internal pure returns (address a) {
        assembly {
            a := mload(add(payload, 36))
        }
    }

    /// @dev Index of the first captured log from `emitter` with `topic0` at or after `from`, or type(uint256).max.
    function _indexOf(address emitter, bytes32 topic0, uint256 from) internal view returns (uint256) {
        Vm.Log[] memory logs = _recordedLogs();
        for (uint256 i = from; i < logs.length; ++i) {
            if (logs[i].emitter == emitter && logs[i].topics.length > 0 && logs[i].topics[0] == topic0) return i;
        }
        return type(uint256).max;
    }

    /// @dev RebalanceProcessed(vault, requestId, status, moved, reason) statuses seen in the last cycle for `vault`.
    function _rebalanceStatuses(address alloc, address vault) internal view returns (uint8[] memory out) {
        Vm.Log[] memory logs = _recordedLogs();
        uint256 n;
        out = new uint8[](logs.length);
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (
                l.emitter == alloc && l.topics.length == 3 && l.topics[0] == TOPIC_REBALANCE_PROCESSED
                    && address(uint160(uint256(l.topics[1]))) == vault
            ) {
                (uint8 st,,) = abi.decode(l.data, (uint8, uint256, bytes));
                out[n++] = st;
            }
        }
        assembly {
            mstore(out, n)
        }
    }

    /// @dev The callback requests captured in the last cycle whose recipient is `recipient`, as (gasLimit, payload with
    /// rvmId injected) pairs, in order. Used to deliver a callback by hand (late, or at an exact gas limit).
    function _capturedCallbacks(address recipient)
        internal
        view
        returns (uint64[] memory gasLimits, bytes[] memory payloads)
    {
        Vm.Log[] memory logs = _recordedLogs();
        gasLimits = new uint64[](logs.length);
        payloads = new bytes[](logs.length);
        uint256 n;
        for (uint256 i; i < logs.length; ++i) {
            Vm.Log memory l = logs[i];
            if (l.emitter != OmniConstants.SYSTEM_ADDR || l.topics.length < 4 || l.topics[0] != TOPIC_CALLBACK_REQUEST) {
                continue;
            }
            (, bytes memory config) = abi.decode(l.data, (uint8, bytes));
            ISystemContract.CallbackConfiguration_V_1_0 memory c =
                abi.decode(config, (ISystemContract.CallbackConfiguration_V_1_0));
            if (c.recipient != recipient) continue;
            bytes memory payload = c.payload;
            address sender = address(uint160(uint256(l.topics[2])));
            assembly {
                mstore(add(payload, 36), sender)
            }
            gasLimits[n] = c.gasLimit;
            payloads[n++] = payload;
        }
        assembly {
            mstore(gasLimits, n)
            mstore(payloads, n)
        }
    }

    /// @notice Delivers a callback by hand, as the validator would: a transaction of `txGasLimit` gas to the proxy,
    /// from the callback sender. Returns whether the proxy call succeeded and the transaction gas (21,000 + calldata
    /// + execution). The proxy swallows a failing recipient (CallbackFailure), so callers check the recipient's state
    /// for delivery. Logs stay recorded for the next reactive cycle.
    function _deliverByHand(address recipient, bytes memory payload, uint256 txGasLimit)
        internal
        returns (bool ok, uint256 txGas)
    {
        bytes memory config = abi.encode(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: BASE_SEPOLIA, recipient: recipient, gasLimit: uint64(txGasLimit), payload: payload
            })
        );
        bytes memory txData =
            abi.encodeCall(CallbackProxy.deliverCallback, (ISystemContract.CallbackVersion.V_1_0, config));
        uint256 intrinsic = 21_000;
        for (uint256 i; i < txData.length; ++i) {
            intrinsic += txData[i] == 0 ? 4 : 16;
        }
        uint256 chainBefore = vm.getChainId();
        vm.chainId(BASE_SEPOLIA);
        vm.prank(OmniConstants.CALLBACK_SENDER, OmniConstants.CALLBACK_SENDER);
        uint256 before = gasleft();
        (ok,) = proxy.call{ gas: txGasLimit - intrinsic }(txData);
        txGas = intrinsic + before - gasleft();
        vm.chainId(chainBefore);
    }
}
