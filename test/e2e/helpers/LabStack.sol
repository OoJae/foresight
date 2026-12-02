// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { ReactiveTest, FeeMode, CallbackResult } from "reactive-test-lib/ReactiveTest.sol";
import { OmniConstants } from "reactive-test-lib/OmniConstants.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { CallbackProxy } from "@system/omni/CallbackProxy.sol";
import { ERC1967Proxy } from "@system/omni/proxies/ERC1967Proxy.sol";
import { IVaultV2 } from "@vault-v2/interfaces/IVaultV2.sol";
import { MarketParams } from "@morpho-blue/interfaces/IMorpho.sol";

import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { EqualizeUtilizationsStrategy } from "@team/strategies/EqualizeUtilizationsStrategy.sol";
import { IReallocationStrategy } from "@team/interfaces/IReallocationStrategy.sol";

import { ForecastStore } from "../../../src/vault/ForecastStore.sol";
import { ForesightStrategy } from "../../../src/vault/ForesightStrategy.sol";
import { ForesightReactive } from "../../../src/reactive/ForesightReactive.sol";
import { IForesightReactive as I } from "../../../src/reactive/IForesightReactive.sol";
import { ForesightDefaults } from "../../../src/reactive/ForesightDefaults.sol";
import { FR, Pub, Core } from "../../../src/reactive/lib/FRStorage.sol";
import { RevivableLock, IReallocationReactiveLifecycle } from "../../../src/lab/RevivableLock.sol";
import { Frame, Tick, SrcLog, OpenParams, TapeFormat as F } from "../../../src/lab/TapeTypes.sol";

import { LabFixture } from "../../lab/helpers/LabFixture.sol";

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
///   instances: FR-LAB (MODEL) and FR-BASE (BASELINE), in split-tick mode.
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
    /// @param permissiveLabTiers Relax FR-LAB's tier gate (evidence floor 1 label per H, no loss floor, any ratio and
    /// coverage) so CALIBRATED can open within a test-sized warm-up. Never used by `make reproduce`.
    struct StackConfig {
        bytes32 tapeId;
        bytes32[3] marketIds;
        uint256 startTime;
        bool watchClones;
        uint8 labH;
        bool permissiveLabTiers;
    }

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
    ReallocationReactive internal rrAC;
    ReallocationReactive internal rrB;
    ReallocationReactive internal rrD;
    RevivableLock internal lock;
    ForesightReactive internal frLab;
    ForesightReactive internal frBase;

    uint256 internal t0;

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                               DEPLOYMENT                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice Deploys and wires the whole stack in the order of the spec section 10 runbook.
    function _deployStack(StackConfig memory c) internal {
        cfg = c;
        _reactiveSetUp(LASNA);
        _registerLiveChain(BASE_SEPOLIA);

        // 1. Base Sepolia: mocks, oracles, clone markets, vaults and adapters, driver, probe, meter (lab fixture).
        _switchToChain(BASE_SEPOLIA);
        _deployLab(true, c.startTime);
        t0 = c.startTime;
        equalize = new EqualizeUtilizationsStrategy();
        strategy = new ForesightStrategy();
        store = new ForecastStore(IPayable(payable(proxy)), storeOwner, address(morpho), MAX_TTL);

        // 4. Lasna (the allocators need the RR addresses): team RRs and the two FR instances.
        _switchToChain(LASNA);
        vm.startPrank(rrOperator);
        rrAC = new ReallocationReactive(FR.CRON1000, 8);
        rrB = new ReallocationReactive(FR.CRON1000, 8);
        rrD = new ReallocationReactive(FR.CRON1000, 8);
        vm.stopPrank();
        frLab = new ForesightReactive(ForesightDefaults.deployment(FR.MODE_MODEL, 1));
        frBase = new ForesightReactive(ForesightDefaults.deployment(FR.MODE_BASELINE, 1));
        _registerContract(LASNA, address(rrAC));
        _registerContract(LASNA, address(rrB));
        _registerContract(LASNA, address(rrD));
        _registerContract(LASNA, address(frLab));
        _registerContract(LASNA, address(frBase));

        // 1 (cont). Base Sepolia: the team's allocators, owned by the curator.
        _switchToChain(BASE_SEPOLIA);
        allocAC = new ReactiveAllocator(IPayable(payable(proxy)), address(rrAC), curator);
        allocB = new ReactiveAllocator(IPayable(payable(proxy)), address(rrB), curator);
        allocD = new ReactiveAllocator(IPayable(payable(proxy)), address(rrD), curator);

        // 2. Vault wiring.
        _wireVault(ARM_A, allocAC, _equalizeSettings());
        _wireVault(ARM_C2, allocAC, _foresightSettings(allocAC, ForesightStrategy.Mode.STATIC, address(0)));
        _wireVault(ARM_B, allocB, _foresightSettings(allocB, ForesightStrategy.Mode.FORECAST, address(frLab)));
        _wireVault(ARM_D, allocD, _foresightSettings(allocD, ForesightStrategy.Mode.FORECAST, address(frBase)));

        // 3. Store: the two lab sources, slots primed with the ids each publishes (its own triplet's clone ids).
        vm.startPrank(storeOwner);
        store.setSource(address(frLab), true, _cloneIds(ARM_B));
        store.setSource(address(frBase), true, _cloneIds(ARM_D));
        vm.stopPrank();
        // Funding (spec 5.6): 0.02 ETH per store, 0.05 ETH per allocator.
        vm.deal(address(store), 0.02 ether);
        vm.deal(address(allocAC), 0.05 ether);
        vm.deal(address(allocB), 0.05 ether);
        vm.deal(address(allocD), 0.05 ether);

        _registerContract(BASE_SEPOLIA, address(driver));
        _registerContract(BASE_SEPOLIA, address(store));
        _registerContract(BASE_SEPOLIA, address(allocAC));
        _registerContract(BASE_SEPOLIA, address(allocB));
        _registerContract(BASE_SEPOLIA, address(allocD));
        for (uint256 j; j < 4; ++j) {
            _registerContract(BASE_SEPOLIA, address(vaults[j]));
        }
        if (c.watchClones) _registerContract(BASE_SEPOLIA, address(morpho));

        // 4 (cont). Lasna wiring: the team RRs, ownership handed to the lock, FR-LAB and FR-BASE.
        _switchToChain(LASNA);
        _wireRR(rrAC, allocAC, ARM_A);
        vm.prank(rrOperator);
        rrAC.addVault(BASE_SEPOLIA, address(vaults[ARM_C2]), _rrParams());
        if (c.watchClones) _watch(rrAC, ARM_C2);
        address predicted = vm.computeCreateAddress(address(this), vm.getNonce(address(this)));
        vm.prank(rrOperator);
        rrAC.transferOwnership(predicted);
        lock = new RevivableLock(IReallocationReactiveLifecycle(address(rrAC)));

        _wireRR(rrB, allocB, ARM_B);
        _wireRR(rrD, allocD, ARM_D);
        _wireFR(frLab, rrB, allocB, ARM_B);
        _wireFR(frBase, rrD, allocD, ARM_D);
        if (c.labH != 0 || c.permissiveLabTiers) _tuneLab(c.labH, c.permissiveLabTiers);

        vm.deal(address(frLab), 10 ether);
        vm.deal(address(frBase), 10 ether);
        vm.deal(address(rrAC), 10 ether);
        vm.deal(address(rrB), 10 ether);
        vm.deal(address(rrD), 10 ether);

        // Apply every subscription made above.
        _reactUntilQuiescent(FeeMode.Subsidized, 4);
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

    function _tuneLab(uint8 H, bool permissive) internal {
        if (H != 0) {
            I.ModelParams memory mp = ForesightDefaults.model();
            mp.H = H;
            frLab.setModelParams(mp);
        }
        if (permissive) frLab.setTierParams(_permissiveTiers());
    }

    function _permissiveTiers() internal pure returns (I.TierParams memory tp) {
        tp = ForesightDefaults.tiers();
        tp.minLabelsPerH = 1;
        tp.lossMinQ24 = 0;
        tp.ratioOpenQ24 = type(uint32).max;
        tp.ratioCloseQ24 = type(uint32).max;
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
