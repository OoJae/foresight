// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { IMorpho, Id, Market } from "@morpho-blue/interfaces/IMorpho.sol";

import { ForecastStore } from "../src/vault/ForecastStore.sol";
import { ForesightReactive } from "../src/reactive/ForesightReactive.sol";
import { IForesightReactive as I } from "../src/reactive/IForesightReactive.sol";
import { FR, Core } from "../src/reactive/lib/FRStorage.sol";
import { Mirror } from "../src/reactive/lib/Mirror.sol";
import { ForesightTypes as T } from "../src/interfaces/IForecastStore.sol";
import { PreRegistry } from "../src/lab/PreRegistry.sol";

import { FRConfig } from "./lib/FRConfig.sol";
import { PreRegCheck } from "./lib/PreRegCheck.sol";

/// @notice O5, the live forward shadow (spec-v1.2 5.6, D20, D22, D30; build plan P5 L3): FR-MAIN on Reactive mainnet
/// (1597), subscribed to Ethereum Morpho M1, M2, L (with AccrueInterest) and Aave Core WETH, clocked by Cron100,
/// publishing to a ForecastStore on Base (8453). It steers no vault: the store has no strategy reading it.
///
///   PHASE=base     Base:             store-main (Morpho = 0: acks carry no totals), funded through depositTo.
///   PHASE=reactive Reactive mainnet: FR-MAIN (MODEL, kind MAIN_FORWARD) with `.fr.params` (deploy/fr-params.json:
///                                    the lab's TierParams, spec-v1.2 4.4), funded with REACT (the funding guard below),
///                                    then paused at once (`.fr.pauseUntilInit`: no tick, event or publish is paid for,
///                                    or seen on Base, before the committed model is in), then configured (slots,
///                                    Cron100, store, Aave, split; while paused each subscription is recorded, and
///                                    `resume` sends them all at the end of PHASE=init).
///   PHASE=source   Base:             store.setSource(FR-MAIN, true, ids), priming its slots.
///   PHASE=mirrors  Ethereum:         no broadcast. Builds FR-MAIN's InitState (spec-v1.2 5.2 "FR-MAIN"): FR-LAB's
///                                    model part from `.fr.modelFrom` (reports/warmstart/fr-lab.initstate.json,
///                                    hash-checked), tsa/tba of M1, M2, L from `Morpho.market(id)` read at block b0
///                                    (env B0, default the RPC's latest), the Aave WETH u at b0 by FR's own formula, no
///                                    board. Writes `.fr.initState` (reports/mainnet/fr-main.initstate.json) with b0
///                                    and the raw reads, and prints stateHash and modelHash for the O3 commit.
///   (Commit.s.sol GROUP=main on Lasna: PreRegistry.commit(STATE, stateHash).)
///   PHASE=init     Reactive mainnet: checks, before any broadcast: the file's own hashes; no board; mirrors set;
///                                    modelHash equal to FR-LAB's warm start (D30); FR-MAIN still paused; the Lasna
///                                    PreRegistry holds PREREG, CONFIG = tierParamsHash and modelParamsHash of
///                                    `.fr.params`, MODEL = modelHash and STATE = stateHash (the hash check,
///                                    `PreRegCheck`). Then, all while FR-MAIN is still paused (spec-v1.2 5.6,
///                                    orchestrator decision of phase D): `setKind(MAIN_FORWARD, true)` (a fresh board)
///                                    → `initState` → `lockConfig`; and `resume` last, so no Cron tick or Morpho event
///                                    runs on the constructor's state.
///
/// Funding (spec-v1.2 5.6, 9.4; orchestrator decision of phase D): PHASE=reactive needs `FR_MAIN_DAYS` (days of
/// runway) or `FR_MAIN_FUND_WEI`; there is no default amount. It refuses less than (119 x days + 10) REACT (≈ 119 REACT
/// a day, spec-v1.2 9.4 O5, plus a 10 REACT reserve; with `FR_MAIN_FUND_WEI` alone, days = 1) and prints the runway
/// the amount buys. With `FR_MAIN_DAYS` alone it sends exactly (119 x days + 10) REACT.
///
/// The mirror is event-sourced: Morpho events between b0 and `initState` are overwritten by the b0 totals, so run
/// mirrors → commit → init back to back (a few minutes; Morpho M1/M2/L see about 300 events a day). The first-hour
/// probe compares `slotState(i)` with `market(id)` at a checked block (docs/operations.md, O5); `resyncMirror` is the
/// runbook fix.
///
/// Parameters: deploy/mainnet.json. Addresses: reports/deployments/mainnet-{base,reactive}.json (`DEPLOY_OUT_DIR`
/// moves them for a rehearsal). Environment: `B0`, `FR_MAIN_INIT` (the InitState path), `FR_MODEL_FROM`,
/// `FR_MAIN_DAYS`, `FR_MAIN_FUND_WEI` (REACT sent at construction; see Funding), `LASNA_RPC`, `REGISTRY` (default:
/// `.registry` of `.lasna.registryFrom`), `SKIP_COMMIT_CHECK=true` (rehearsals only).
///
/// Two script contracts, so that only PHASE=reactive (which constructs FR-MAIN) makes forge deploy FR's six linked
/// libraries (≈ 20.7M gas; forge deploys them for every run of a script whose bytecode embeds FR's creation code):
///   PHASE=base     forge script script/DeployMainnet.s.sol:DeployMainnet --rpc-url $BASE_RPC --account deployer --broadcast
///   PHASE=reactive FR_MAIN_DAYS=7 forge script script/DeployMainnet.s.sol:DeployMainnetReactive --rpc-url https://mainnet-rpc.rnk.dev --account deployer --broadcast --slow
///   PHASE=source   forge script script/DeployMainnet.s.sol:DeployMainnet --rpc-url $BASE_RPC --account deployer --broadcast
///   PHASE=mirrors  forge script script/DeployMainnet.s.sol:DeployMainnet --rpc-url $ETH_RPC
///   PHASE=init     forge script script/DeployMainnet.s.sol:DeployMainnet --rpc-url https://mainnet-rpc.rnk.dev --account deployer --broadcast --slow
abstract contract MainnetBase is Script {
    using stdJson for string;

    string internal constant CFG = "deploy/mainnet.json";
    string internal constant OUT_DIR = "reports/deployments/";
    /// @dev FR-MAIN's burn (spec-v1.2 9.4 O5: ≈ 0.096 x 1,067 Cron100 ticks + ≈ 16 of events ≈ 119 REACT a day) and the
    /// reserve on top of the chosen days (orchestrator decision of phase D).
    uint256 internal constant REACT_PER_DAY = 119 ether;
    uint256 internal constant RESERVE_WEI = 10 ether;

    function _cfg() internal view returns (string memory) {
        return vm.readFile(vm.envOr("DEPLOY_CFG", string(CFG)));
    }

    function _out(string memory name) internal view returns (string memory) {
        return string.concat(vm.envOr("DEPLOY_OUT_DIR", string(OUT_DIR)), name);
    }

    function _initPath(string memory c) internal view returns (string memory) {
        return
            vm.envOr("FR_MAIN_INIT", c.readStringOr(".fr.initState", string("reports/mainnet/fr-main.initstate.json")));
    }

    function _modelFrom(string memory c) internal view returns (string memory) {
        return
            vm.envOr(
                "FR_MODEL_FROM", c.readStringOr(".fr.modelFrom", string("reports/warmstart/fr-lab.initstate.json"))
            );
    }

    function _base(string memory c) internal {
        require(block.chainid == c.readUint(".base.chainId"), "run on Base");
        address proxy = c.readAddress(".base.callbackProxy");
        vm.startBroadcast();
        (, address me,) = vm.readCallers();
        ForecastStore store =
            new ForecastStore(IPayable(payable(proxy)), me, address(0), uint32(c.readUint(".store.maxTtl")));
        (bool ok,) = proxy.call{ value: c.readUint(".store.fundingWei") }(
            abi.encodeWithSignature("depositTo(address)", address(store))
        );
        require(ok, "depositTo");
        vm.stopBroadcast();
        vm.createDir(vm.envOr("DEPLOY_OUT_DIR", string(OUT_DIR)), true);
        vm.writeJson(vm.serializeAddress("mb", "store", address(store)), _out("mainnet-base.json"));
        console2.log("store-main:", address(store));
    }

    function _source(string memory c) internal {
        require(block.chainid == c.readUint(".base.chainId"), "run on Base");
        ForecastStore store = ForecastStore(payable(vm.readFile(_out("mainnet-base.json")).readAddress(".store")));
        address fr = vm.readFile(_out("mainnet-reactive.json")).readAddress(".frMain");
        vm.startBroadcast();
        store.setSource(fr, true, c.readBytes32Array(".ethereum.marketIds"));
        vm.stopBroadcast();
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                       MIRRORS AT b0 (Ethereum, no broadcast)                               */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev FR-MAIN's InitState (spec-v1.2 5.2): FR-LAB's model part, the mirrors read at b0, no board.
    function _mirrors(string memory c) internal {
        require(block.chainid == 1, "PHASE=mirrors reads Ethereum mainnet: --rpc-url $ETH_RPC (archive if B0 is old)");
        uint256 b0 = vm.envOr("B0", block.number);
        if (b0 != block.number) vm.rollFork(b0);
        (bytes32 labHash, bytes32 labModel, I.InitState memory lab) = FRConfig.loadInit(_modelFrom(c));

        IMorpho morpho = IMorpho(c.readAddress(".ethereum.morpho"));
        bytes32[] memory ids = c.readBytes32Array(".ethereum.marketIds");
        uint128[3] memory tsa;
        uint128[3] memory tba;
        for (uint256 i; i < 3; ++i) {
            Market memory m = morpho.market(Id.wrap(ids[i]));
            (tsa[i], tba[i]) = (m.totalSupplyAssets, m.totalBorrowAssets);
            require(tsa[i] != 0, "market has no supply at b0: wrong id or block");
        }
        (uint256 lr, uint256 vbr) = _aaveRates(c.readAddress(".ethereum.aavePool"), c.readAddress(".ethereum.weth"));
        uint32 ua = uint32(Mirror.aaveU(lr, vbr, c.readUint(".fr.aaveReserveFactorBps")));
        I.InitState memory st = FRConfig.mainInit(lab, tsa, tba, ua);

        string memory path = _initPath(c);
        string memory k = string.concat("initstate:", path);
        vm.serializeUint(k, "b0", b0);
        vm.serializeUint(k, "b0Timestamp", block.timestamp);
        vm.serializeString(k, "modelFrom", _modelFrom(c));
        vm.serializeBytes32(k, "modelFromStateHash", labHash);
        vm.serializeUint(k, "aaveLiquidityRate", lr);
        vm.serializeUint(k, "aaveVariableBorrowRate", vbr);
        uint256[] memory a = new uint256[](3);
        uint256[] memory bb = new uint256[](3);
        for (uint256 i; i < 3; ++i) {
            (a[i], bb[i]) = (tsa[i], tba[i]);
        }
        vm.serializeUint(k, "tsa", a);
        vm.serializeUint(k, "tba", bb);
        vm.createDir(_dirOf(path), true);
        bytes32 h = FRConfig.writeInit(path, "fr-main", FR.MODE_MODEL, st);
        require(FRConfig.modelHash(st) == labModel, "model part differs from FR-LAB's");
        console2.log("wrote", path);
        console2.log("b0:", b0, "timestamp:", block.timestamp);
        console2.log("stateHash (commit as STATE before PHASE=init):");
        console2.logBytes32(h);
        console2.log("modelHash (FR-LAB's, D30):");
        console2.logBytes32(labModel);
        for (uint256 i; i < 3; ++i) {
            console2.log("slot", i);
            console2.log("  tsa", tsa[i], "tba", tba[i]);
        }
        console2.log("aave uQ24", ua);
    }

    /// @dev Aave v3 `getReserveData(asset)`: word 2 currentLiquidityRate, word 4 currentVariableBorrowRate (ray), the
    /// values FR's `ReserveDataUpdated` path reads (liquidityRate, variableBorrowRate).
    function _aaveRates(address pool, address asset) internal view returns (uint256 lr, uint256 vbr) {
        (bool ok, bytes memory r) = pool.staticcall(abi.encodeWithSignature("getReserveData(address)", asset));
        require(ok && r.length >= 160, "Aave getReserveData");
        (,, lr,, vbr) = abi.decode(r, (uint256, uint256, uint256, uint256, uint256));
    }

    function _dirOf(string memory path) internal pure returns (string memory) {
        bytes memory p = bytes(path);
        uint256 n = p.length;
        while (n > 0 && p[n - 1] != "/") --n;
        bytes memory d = new bytes(n);
        for (uint256 i; i < n; ++i) {
            d[i] = p[i];
        }
        return n == 0 ? "." : string(d);
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                                  INIT                                                      */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @dev PHASE=init (spec-v1.2 5.6, 7.9; orchestrator decision of phase D). Every check runs before the broadcast;
    /// then `_installInit` sends setKind → initState → lockConfig while FR-MAIN is still paused, and resume last.
    function _init(string memory c) internal {
        require(block.chainid == c.readUint(".reactive.chainId"), "run on Reactive mainnet");
        string memory path = _initPath(c);
        FRConfig.requireInit(path, "PHASE=mirrors on Ethereum writes it");
        (bytes32 h, bytes32 mh, I.InitState memory st) = FRConfig.loadInit(path);
        require(!st.hasBoard, "FR-MAIN starts from a fresh MAIN_FORWARD board");
        for (uint256 i; i < 3; ++i) {
            require(st.tsa[i] != 0, "FR-MAIN's mirrors are not set: run PHASE=mirrors");
        }
        (, bytes32 labModel,) = FRConfig.loadInit(_modelFrom(c));
        require(mh == labModel, "FR-MAIN's model must be FR-LAB's committed warm-start model");
        console2.log("b0 of the mirrors:", vm.readFile(path).readUintOr(".b0", 0));
        _checkCommitted(c, h, mh);

        ForesightReactive fr =
            ForesightReactive(payable(vm.readFile(_out("mainnet-reactive.json")).readAddress(".frMain")));
        Core memory core = fr.core();
        require(core.activeMask & 7 == 7, "FR-MAIN's three slots are not set: run PHASE=reactive");
        require(!fr.configLocked(), "FR-MAIN is already locked");
        bool paused = core.flags & FR.F_PAUSED != 0;
        require(
            paused || !c.readBoolOr(".fr.pauseUntilInit", true),
            "FR-MAIN is not paused: the install must run on a paused FR-MAIN (PHASE=reactive pauses it; spec-v1.2 5.6)"
        );
        uint8 kind = uint8(c.readUintOr(".fr.kind", T.KIND_MAIN_FORWARD));
        bool lock = c.readBoolOr(".fr.lock", false);
        vm.startBroadcast();
        _installInit(fr, kind, h, st, lock, paused);
        vm.stopBroadcast();
        console2.log("FR-MAIN", address(fr));
        console2.log("  setKind", uint256(kind), "-> initState -> lockConfig:", lock);
        console2.log("  resumed last:", paused);
        console2.log("  stateHash and modelHash:");
        console2.logBytes32(h);
        console2.logBytes32(mh);
    }

    /// @notice The PHASE=init sends, in the decided order (spec-v1.2 5.6): `setKind(kind, true)` → `initState(h, st)`
    /// → `lockConfig()` (if `lock`), all while FR-MAIN is paused, then `resume()` last (if `resume_`: it was paused),
    /// so no Cron tick or Morpho event runs on the constructor's state. Must run inside a broadcast (or, in a test, as
    /// FR-MAIN's owner).
    function _installInit(ForesightReactive fr, uint8 kind, bytes32 h, I.InitState memory st, bool lock, bool resume_)
        internal
    {
        fr.setKind(kind, true);
        fr.initState(h, st);
        if (lock) fr.lockConfig();
        if (resume_) fr.resume();
    }

    /// @notice The commitments FR-MAIN's lock refers to (O3 before O5; spec-v1.2 D30): PREREG, CONFIG = the
    /// ConfigLocked hashes of `.fr.params` (tierParamsHash, modelParamsHash), STATE = `h` and MODEL = `mh`.
    function _commitNeeds(string memory c, bytes32 h, bytes32 mh) internal view returns (PreRegCheck.Need[] memory) {
        string memory params = c.readStringOr(".fr.params", FRConfig.PARAMS);
        return PreRegCheck.lockNeeds(FRConfig.tierParamsHash(params), FRConfig.modelParamsHash(params), h, mh);
    }

    /// @dev The hash check (O3 before O5): the Lasna PreRegistry holds every `_commitNeeds`. Read on a fork of Lasna
    /// (`LASNA_RPC`, default `.lasna.rpc`), then back to Reactive mainnet before the broadcast.
    function _checkCommitted(string memory c, bytes32 h, bytes32 mh) internal {
        if (vm.envOr("SKIP_COMMIT_CHECK", false)) {
            console2.log("SKIP_COMMIT_CHECK=true: the PreRegistry is NOT checked (rehearsals only)");
            return;
        }
        PreRegCheck.Need[] memory needs = _commitNeeds(c, h, mh);
        address reg = vm.envOr("REGISTRY", address(0));
        if (reg == address(0)) reg = vm.readFile(c.readString(".lasna.registryFrom")).readAddress(".registry");
        uint256 home = vm.activeFork();
        vm.createSelectFork(vm.envOr("LASNA_RPC", c.readString(".lasna.rpc")));
        require(block.chainid == c.readUintOr(".lasna.chainId", 5_318_007), "LASNA_RPC is not Lasna");
        PreRegCheck.requireAll(PreRegistry(reg), needs);
        vm.selectFork(home);
        console2.log("PreRegistry", reg, "holds PREREG, CONFIG x2, MODEL and STATE");
    }

    /// @notice FR-MAIN's funding (spec-v1.2 5.6, 9.4; orchestrator decision of phase D): `fundWei`
    /// (`FR_MAIN_FUND_WEI`) or `days_` (`FR_MAIN_DAYS`) must be set, there is no default; the floor is
    /// (119 x days + 10) REACT (days = 1 when only the amount is given); with the days alone the floor is sent. Returns
    /// the amount, the floor, and the runway it buys in hours at 119 REACT a day after the 10 REACT reserve.
    function _funding(uint256 fundWei, uint256 days_)
        internal
        view
        returns (uint256 fund, uint256 floorWei, uint256 runwayHours)
    {
        require(
            fundWei != 0 || days_ != 0,
            "FR-MAIN funding: set FR_MAIN_DAYS (days of runway) or FR_MAIN_FUND_WEI; there is no default amount"
        );
        uint256 d = days_ == 0 ? 1 : days_;
        floorWei = REACT_PER_DAY * d + RESERVE_WEI;
        fund = fundWei != 0 ? fundWei : floorWei;
        require(
            fund >= floorWei,
            string.concat(
                "FR-MAIN funding ",
                vm.toString(fund),
                " wei is below (119 x ",
                vm.toString(d),
                " days + 10) REACT = ",
                vm.toString(floorWei),
                " wei"
            )
        );
        runwayHours = (fund - RESERVE_WEI) * 24 / REACT_PER_DAY;
    }
}

/// @notice PHASE=base | source | mirrors | init (no FR construction, so forge deploys no library).
contract DeployMainnet is MainnetBase {
    function run() external {
        string memory c = _cfg();
        bytes32 phase = keccak256(bytes(vm.envString("PHASE")));
        if (phase == keccak256("base")) {
            _base(c);
        } else if (phase == keccak256("source")) {
            _source(c);
        } else if (phase == keccak256("mirrors")) {
            _mirrors(c);
        } else if (phase == keccak256("init")) {
            _init(c);
        } else {
            revert(
                "DeployMainnet: PHASE=base | source | mirrors | init (PHASE=reactive: script/DeployMainnet.s.sol:DeployMainnetReactive)"
            );
        }
    }
}

/// @notice PHASE=reactive: constructs FR-MAIN (forge deploys and links its libraries in the same broadcast).
contract DeployMainnetReactive is MainnetBase {
    using stdJson for string;

    function run() external {
        require(
            keccak256(bytes(vm.envString("PHASE"))) == keccak256("reactive"), "DeployMainnetReactive: PHASE=reactive"
        );
        _reactive(_cfg());
    }

    function _reactive(string memory c) internal {
        require(block.chainid == c.readUint(".reactive.chainId"), "run on Reactive mainnet");
        address store = vm.readFile(_out("mainnet-base.json")).readAddress(".store");
        bytes32[] memory ids = c.readBytes32Array(".ethereum.marketIds");
        address morpho = c.readAddress(".ethereum.morpho");
        (uint256 fund, uint256 floorWei, uint256 runwayHours) =
            _funding(vm.envOr("FR_MAIN_FUND_WEI", uint256(0)), vm.envOr("FR_MAIN_DAYS", uint256(0)));
        console2.log("FR-MAIN funding (wei):", fund);
        console2.log("  floor, (119 x days + 10) REACT (wei):", floorWei);
        console2.log("  runway at 119 REACT a day after the 10 REACT reserve (hours):", runwayHours);
        vm.startBroadcast();
        // Funding + ≈ 30.3M gas (rehearsed): forge's own simulation refuses a short balance before anything is sent.
        ForesightReactive fr = new ForesightReactive{ value: fund }(
            FRConfig.deployment(c.readStringOr(".fr.params", FRConfig.PARAMS), FR.MODE_MODEL, T.KIND_MAIN_FORWARD)
        );
        // Paused first: the setters below record each subscription, and `resume` (PHASE=init) sends them all.
        if (c.readBoolOr(".fr.pauseUntilInit", true)) fr.pause();
        for (uint8 i; i < 3; ++i) {
            // The mainnet shadow publishes under the mainnet ids; it has no adapter of its own to guard.
            fr.setSlot(i, I.SlotConfig(1, morpho, ids[i], ids[i], address(0), true));
        }
        fr.setClock(FR.CLOCK_CRON, 0, address(0), FR.CRON100);
        fr.setStore(
            c.readUint(".base.chainId"),
            store,
            uint32(c.readUint(".fr.publishGas")),
            uint16(c.readUint(".fr.timeoutBlocks")),
            uint16(c.readUint(".fr.maxTtl"))
        );
        fr.setAave(
            1,
            c.readAddress(".ethereum.aavePool"),
            c.readAddress(".ethereum.weth"),
            uint16(c.readUint(".fr.aaveReserveFactorBps"))
        );
        fr.setFlags(c.readBoolOr(".fr.split", true) ? FR.F_SPLIT : 0);
        vm.stopBroadcast();
        vm.createDir(vm.envOr("DEPLOY_OUT_DIR", string(OUT_DIR)), true);
        vm.writeJson(vm.serializeAddress("mr", "frMain", address(fr)), _out("mainnet-reactive.json"));
        console2.log("FR-MAIN:", address(fr));
        console2.log("funded (wei):", fund);
    }
}
