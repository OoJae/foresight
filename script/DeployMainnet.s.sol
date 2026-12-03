// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";

import { ForecastStore } from "../src/vault/ForecastStore.sol";
import { ForesightReactive } from "../src/reactive/ForesightReactive.sol";
import { IForesightReactive as I } from "../src/reactive/IForesightReactive.sol";
import { ForesightDefaults } from "../src/reactive/ForesightDefaults.sol";
import { FR } from "../src/reactive/lib/FRStorage.sol";

/// @notice Phase 2, the live forward shadow (spec sections 3.1, 10 runbook step 6): FR-MAIN on Reactive mainnet (1597),
/// subscribed to Ethereum Morpho M1, M2, L (with AccrueInterest) and Aave Core WETH, clocked by Cron100, publishing to a
/// ForecastStore on Base (8453). It steers no vault: the store has no strategy reading it.
///   PHASE=base     on Base:              store-main (Morpho = 0: acks carry no totals), funded through depositTo
///   PHASE=reactive on Reactive mainnet:  FR-MAIN (MODEL, kind MAIN_FORWARD), funded with REACT, configured
///   PHASE=source   on Base:              store.setSource(FR-MAIN, true, ids), priming its slots
///   PHASE=init     on Reactive mainnet:  FR-MAIN.initState(expectedHash, state) from deploy/mainnet-init.json
///                                        (the twin's July weights and the b0 mirror; reverts if the hash differs)
/// Parameters: deploy/mainnet.json. Addresses: reports/deployments/mainnet-{base,reactive}.json.
///   PHASE=base forge script script/DeployMainnet.s.sol --rpc-url $BASE_RPC --account <keystore> --broadcast
contract DeployMainnet is Script {
    using stdJson for string;

    string internal constant CFG = "deploy/mainnet.json";
    string internal constant OUT_BASE = "reports/deployments/mainnet-base.json";
    string internal constant OUT_REACTIVE = "reports/deployments/mainnet-reactive.json";

    function run() external {
        string memory c = vm.readFile(CFG);
        bytes32 phase = keccak256(bytes(vm.envString("PHASE")));
        if (phase == keccak256("base")) _base(c);
        else if (phase == keccak256("reactive")) _reactive(c);
        else if (phase == keccak256("source")) _source(c);
        else if (phase == keccak256("init")) _init(c);
        else revert("PHASE=base | reactive | source | init");
    }

    function _base(string memory c) internal {
        require(block.chainid == c.readUint(".base.chainId"), "run on Base");
        address proxy = c.readAddress(".base.callbackProxy");
        vm.startBroadcast();
        (, address me,) = vm.readCallers();
        ForecastStore store = new ForecastStore(IPayable(payable(proxy)), me, address(0), uint32(c.readUint(".store.maxTtl")));
        (bool ok,) = proxy.call{ value: c.readUint(".store.fundingWei") }(
            abi.encodeWithSignature("depositTo(address)", address(store))
        );
        require(ok, "depositTo");
        vm.stopBroadcast();
        vm.writeJson(vm.serializeAddress("mb", "store", address(store)), OUT_BASE);
        console2.log("store-main:", address(store));
    }

    function _reactive(string memory c) internal {
        require(block.chainid == c.readUint(".reactive.chainId"), "run on Reactive mainnet");
        address store = vm.readFile(OUT_BASE).readAddress(".store");
        bytes32[] memory ids = c.readBytes32Array(".ethereum.marketIds");
        address morpho = c.readAddress(".ethereum.morpho");
        vm.startBroadcast();
        ForesightReactive fr = new ForesightReactive{ value: c.readUint(".reactive.fundingWei") }(
            ForesightDefaults.deployment(FR.MODE_MODEL, 0)
        );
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
        fr.setAave(1, c.readAddress(".ethereum.aavePool"), c.readAddress(".ethereum.weth"), uint16(c.readUint(".fr.aaveReserveFactorBps")));
        fr.setFlags(FR.F_SPLIT);
        vm.stopBroadcast();
        vm.writeJson(vm.serializeAddress("mr", "frMain", address(fr)), OUT_REACTIVE);
        console2.log("FR-MAIN:", address(fr));
    }

    function _source(string memory c) internal {
        require(block.chainid == c.readUint(".base.chainId"), "run on Base");
        ForecastStore store = ForecastStore(payable(vm.readFile(OUT_BASE).readAddress(".store")));
        address fr = vm.readFile(OUT_REACTIVE).readAddress(".frMain");
        vm.startBroadcast();
        store.setSource(fr, true, c.readBytes32Array(".ethereum.marketIds"));
        vm.stopBroadcast();
    }

    /// @dev deploy/mainnet-init.json: { expectedHash, w[6], f[6], v[2], tsa[4], tba[4], theta[16] (row-major per slot:
    /// model, CP*, LIN, FROZEN, Q24), aaveUQ24 }, produced by the twin from the committed July weights and an archive
    /// read of the three markets and Aave at block b0 (docs/operations.md, "FR-MAIN initState").
    function _init(string memory c) internal {
        require(block.chainid == c.readUint(".reactive.chainId"), "run on Reactive mainnet");
        string memory j = vm.readFile("deploy/mainnet-init.json");
        I.InitState memory st;
        uint256[] memory w = j.readUintArray(".w");
        uint256[] memory f = j.readUintArray(".f");
        uint256[] memory v = j.readUintArray(".v");
        uint256[] memory tsa = j.readUintArray(".tsa");
        uint256[] memory tba = j.readUintArray(".tba");
        int256[] memory th = j.readIntArray(".theta");
        for (uint256 i; i < 6; ++i) {
            (st.w[i], st.f[i]) = (w[i], f[i]);
        }
        (st.v[0], st.v[1]) = (v[0], v[1]);
        for (uint256 i; i < 4; ++i) {
            st.tsa[i] = uint128(tsa[i]);
            st.tba[i] = uint128(tba[i]);
            // v1.2 InitState (spec-v1.2 7.7) takes seven offsets per slot [ESN, CP1, LIN, FRZ, CP2, CP3, ENS]; this
            // file still carries v1.1's four [model, CP*, LIN, FROZEN] (the same first four lanes). CP2, CP3, ENS and
            // the Hedge book (st.hedge) stay 0 until the v1.2 init file lands (build plan P5 L3).
            for (uint256 k; k < 4; ++k) {
                st.theta[i][k] = int32(th[i * 4 + k]);
            }
        }
        st.aaveUQ24 = uint32(j.readUint(".aaveUQ24"));
        ForesightReactive fr = ForesightReactive(payable(vm.readFile(OUT_REACTIVE).readAddress(".frMain")));
        vm.startBroadcast();
        fr.initState(j.readBytes32(".expectedHash"), st);
        vm.stopBroadcast();
    }
}
