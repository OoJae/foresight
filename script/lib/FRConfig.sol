// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { stdJson } from "forge-std/StdJson.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";

/// @title FRConfig
/// @notice The v1.2 FR configuration as every deployment path applies it (build plan P5 L2): the lab stack in Foundry
/// (`test/e2e/helpers/LabStack.sol`, which `make reproduce`, `make mini` and `make demo` use), `LabDeploy` (DeployLasna,
/// Wire, Mini) and `DeployMainnet`.
///
/// - **Parameters** (spec-v1.2 3.2, 4.4, 7.5): `ModelParams`, `EnsParams` and `TierParams` come from one JSON file,
///   `deploy/fr-params.json` by default, so FR-LAB, FR-BASE, FR-E (and FR-MAIN) get the same `TierParams` by
///   construction (spec-v1.2 6: equal `tierParamsHash` in `ConfigLocked`). The feature constants and the initial heads
///   stay `ForesightDefaults`' (spec-v1.2 3.1).
/// - **State** (spec-v1.2 5.2, 7.7): an `InitState` file is JSON with
///   `{ "instance", "mode", "stateHash", "modelHash", "initState" }`, where `initState` is the hex of
///   `abi.encode(InitState)` (a static tuple, so `stateHash` = keccak256 of those bytes = the `expectedHash` that
///   `initState` checks on chain) and `modelHash` = keccak256(abi.encode(w, f, v, theta, hedge, freezeBias)) (D30).
///   `loadInit` checks both hashes before anything is sent; `writeInit` writes the same format (for P4's
///   `make warmstart` and `make mini-state`, from `exportState()`).
/// - **Order** (spec-v1.2 5.2 step 4, 7.9): `setKind(kind, true)` → `initState(stateHash, st)` → `lockConfig()`, last,
///   after every other setter (slots, clock, store, Aave, flags, RR). `setFlags(F_SPLIT)` subscribes the v1.2
///   `TickContinue` (topic0 `FR.TICK_CONTINUE_V12`) itself.
library FRConfig {
    using stdJson for string;

    Vm private constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    /// @notice The default parameter file (spec-v1.2 3.2, 4.4, 7.5).
    string internal constant PARAMS = "deploy/fr-params.json";

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                               PARAMETERS                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice `ModelParams`, `EnsParams` and `TierParams` from the JSON file at `path`.
    function readParams(string memory path)
        internal
        view
        returns (I.ModelParams memory mp, I.EnsParams memory e, I.TierParams memory tp)
    {
        string memory j = VM.readFile(path);
        return (model(j), ens(j), tiers(j));
    }

    /// @notice The constructor argument for `mode` and `kind`: `ForesightDefaults.deployment` (feature constants, w0,
    /// v0) with the three parameter blocks of `path`.
    function deployment(string memory path, uint8 mode, uint8 kind) internal view returns (I.Deployment memory d) {
        d = ForesightDefaults.deployment(mode, kind);
        (d.model, d.ens, d.tiers) = readParams(path);
    }

    function model(string memory j) internal pure returns (I.ModelParams memory mp) {
        mp.H = uint8(j.readUint(".model.H"));
        mp.leakShift = uint8(j.readUint(".model.leakShift"));
        mp.etaQ24 = uint32(j.readUint(".model.etaQ24"));
        mp.linEtaQ24 = uint32(j.readUint(".model.linEtaQ24"));
        mp.gammaModelQ24 = uint32(j.readUint(".model.gammaModelQ24"));
        mp.gammaLinQ24 = uint32(j.readUint(".model.gammaLinQ24"));
        mp.gammaCpQ24 = uint32(j.readUint(".model.gammaCpQ24"));
        mp.gammaFrzQ24 = uint32(j.readUint(".model.gammaFrzQ24"));
        mp.handAQ24 = uint32(j.readUint(".model.handAQ24"));
        mp.handBQ24 = uint32(j.readUint(".model.handBQ24"));
    }

    function ens(string memory j) internal pure returns (I.EnsParams memory e) {
        e.gammaCp2Q24 = uint32(j.readUint(".ens.gammaCp2Q24"));
        e.gammaCp3Q24 = uint32(j.readUint(".ens.gammaCp3Q24"));
        e.gammaEnsQ24 = uint32(j.readUint(".ens.gammaEnsQ24"));
        e.betaQ24 = uint32(j.readUint(".ens.betaQ24"));
        e.alphaQ24 = uint32(j.readUint(".ens.alphaQ24"));
    }

    function tiers(string memory j) internal pure returns (I.TierParams memory tp) {
        tp.eOpenQ24 = int64(j.readInt(".tiers.eOpenQ24"));
        tp.eCloseQ24 = int64(j.readInt(".tiers.eCloseQ24"));
        tp.dropMaxBps = uint16(j.readUint(".tiers.dropMaxBps"));
        tp.holdTicks = uint16(j.readUint(".tiers.holdTicks"));
        tp.minLabelsPerH = uint16(j.readUint(".tiers.minLabelsPerH"));
        tp.lossMinQ24 = uint16(j.readUint(".tiers.lossMinQ24"));
        tp.covOpenLoQ24 = uint32(j.readUint(".tiers.covOpenLoQ24"));
        tp.covOpenHiQ24 = uint32(j.readUint(".tiers.covOpenHiQ24"));
        tp.covCloseLoQ24 = uint32(j.readUint(".tiers.covCloseLoQ24"));
        tp.covCloseHiQ24 = uint32(j.readUint(".tiers.covCloseHiQ24"));
        tp.driftTolQ24 = uint16(j.readUint(".tiers.driftTolQ24"));
        tp.maxTickGapSecs = uint16(j.readUint(".tiers.maxTickGapSecs"));
    }

    /* ---------------------------------------------------------------------------------------------------------- */
    /*                                               INIT STATE                                                   */
    /* ---------------------------------------------------------------------------------------------------------- */

    /// @notice modelHash of an InitState (spec-v1.2 7.7, D30).
    function modelHash(I.InitState memory st) internal pure returns (bytes32) {
        return keccak256(abi.encode(st.w, st.f, st.v, st.theta, st.hedge, st.freezeBias));
    }

    /// @notice `ConfigLocked.tierParamsHash` for the TierParams of the file at `path` (spec-v1.2 7.9): keccak256 of the
    /// ABI-encoded struct, as `ForesightAdmin.lockConfig` hashes `s.tp`.
    function tierParamsHash(string memory path) internal view returns (bytes32) {
        (,, I.TierParams memory tp) = readParams(path);
        return keccak256(abi.encode(tp));
    }

    /// @notice `ConfigLocked.modelParamsHash` for the file at `path`: keccak256(abi.encode(ModelParams, EnsParams)),
    /// the struct `lockConfig` rebuilds from storage (spec-v1.2 7.7, "ConfigLocked's model hash"). The two agree for
    /// every parameter set the constructor accepts (test/e2e/Scripts.t.sol pins it against a real lock).
    function modelParamsHash(string memory path) internal view returns (bytes32) {
        (I.ModelParams memory mp, I.EnsParams memory e,) = readParams(path);
        return keccak256(abi.encode(mp, e));
    }

    /// @notice FR-MAIN's InitState (spec-v1.2 5.2 "FR-MAIN", 5.6): FR-LAB's model part (W, F, V, theta, Hedge,
    /// freezeBias: the same modelHash, D30), the mirrors `tsa`/`tba` of slots 0-2 read at block b0, the Aave u at b0,
    /// and no board (a fresh MAIN_FORWARD board). Slot 3 stays empty.
    function mainInit(I.InitState memory lab, uint128[3] memory tsa, uint128[3] memory tba, uint32 aaveUQ24)
        internal
        pure
        returns (I.InitState memory st)
    {
        (st.w, st.f, st.v, st.theta, st.hedge, st.freezeBias) =
        (lab.w, lab.f, lab.v, lab.theta, lab.hedge, lab.freezeBias);
        for (uint256 i; i < 3; ++i) {
            (st.tsa[i], st.tba[i]) = (tsa[i], tba[i]);
        }
        st.aaveUQ24 = aaveUQ24;
    }

    /// @notice Reverts with a message naming `path` and how to produce it when the InitState file is absent. Scripts
    /// call it before their broadcast, so a missing file costs nothing.
    function requireInit(string memory path, string memory hint) internal view {
        require(VM.exists(path), string.concat("InitState file not found: ", path, " (", hint, ")"));
    }

    /// @notice Reads an InitState file and checks it: keccak256 of the encoded state equals `stateHash`, and the
    /// state's modelHash equals `modelHash`. Reverts on any mismatch, before anything is sent.
    function loadInit(string memory path)
        internal
        view
        returns (bytes32 stateHash, bytes32 mHash, I.InitState memory st)
    {
        string memory j = VM.readFile(path);
        bytes memory raw = j.readBytes(".initState");
        stateHash = j.readBytes32(".stateHash");
        mHash = j.readBytes32(".modelHash");
        require(keccak256(raw) == stateHash, string.concat("InitState hash mismatch: ", path));
        st = abi.decode(raw, (I.InitState));
        // A static tuple re-encodes to the same bytes: the on-chain check keccak256(abi.encode(st)) sees this hash.
        require(keccak256(abi.encode(st)) == stateHash, string.concat("InitState is not canonical: ", path));
        require(modelHash(st) == mHash, string.concat("modelHash mismatch: ", path));
    }

    /// @notice Writes `st` as an InitState file (the format `loadInit` reads). Returns its stateHash. Fields a caller
    /// serialized beforehand under the object key `string.concat("initstate:", path)` are written with it
    /// (DeployMainnet PHASE=mirrors adds b0 and the raw reads).
    function writeInit(string memory path, string memory instance, uint8 mode, I.InitState memory st)
        internal
        returns (bytes32 stateHash)
    {
        bytes memory raw = abi.encode(st);
        stateHash = keccak256(raw);
        string memory k = string.concat("initstate:", path);
        VM.serializeString(k, "instance", instance);
        VM.serializeUint(k, "mode", mode);
        VM.serializeBytes32(k, "stateHash", stateHash);
        VM.serializeBytes32(k, "modelHash", modelHash(st));
        string memory json = VM.serializeBytes(k, "initState", raw);
        VM.writeJson(json, path);
    }
}
