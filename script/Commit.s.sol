// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { stdJson } from "forge-std/StdJson.sol";

import { PreRegistry } from "../src/lab/PreRegistry.sol";

import { FRConfig } from "./lib/FRConfig.sol";

/// @notice O3, the PreRegistry commits on Lasna (build plan §4 O3, P5 L3; PREREG F2; spec-v1.2 D30): each commitment's
/// kind and hash come from a file under reports/ (or deploy/fr-params.json for CONFIG), as listed in
/// `deploy/commits.json`, never typed by hand. Groups:
///   GROUP=o3        PREREG (sha256 of docs/PREREG.v1.2.md, from reports/prereg/v1.2.sha256), CONFIG (ConfigLocked's
///                   tierParamsHash and modelParamsHash), MODEL (FR-LAB's warm-start modelHash), STATE (FR-LAB
///                   TAPE-TEST, FR-BASE, FR-E and the Mini DEMO state), TAPE (the KelpDAO tape hash and schedule hash,
///                   the Mini window's schedule hashes). Before Mini PHASE=wire-lasna (its lockConfig) and before the
///                   tape opens.
///   GROUP=main      STATE of FR-MAIN (reports/mainnet/fr-main.initstate.json, DeployMainnet PHASE=mirrors), between
///                   PHASE=mirrors and PHASE=init.
///   GROUP=addresses ADDRESSES: keccak256 of each deployment file, after O4/O5.
/// Every source is read and checked before the broadcast (a missing file reverts with the whole list); an entry
/// whose (kind, hash) is already in the registry is skipped, so a re-run after a partial failure commits only the rest.
/// The registry: `REGISTRY`, else `.registry` of the plan's `registryFrom` (the Mini's, reports/deployments/
/// mini-lasna.json); `NEW_REGISTRY=true` deploys one first (O3 "deploy PreRegistry on Lasna if not yet") and writes
/// reports/deployments/prereg-lasna.json.
///   GROUP=o3 forge script script/Commit.s.sol --rpc-url $LASNA_RPC                                   (dry run: the table)
///   GROUP=o3 forge script script/Commit.s.sol --rpc-url $LASNA_RPC --account <keystore> --broadcast
/// Environment: `GROUP` (default o3), `COMMITS_CFG` (default deploy/commits.json; rehearsals point at a plan under
/// reports/tmp/), `REGISTRY`, `NEW_REGISTRY`, `DEPLOY_OUT_DIR`.
contract Commit is Script {
    using stdJson for string;

    string internal constant PLAN = "deploy/commits.json";

    struct Item {
        bytes32 kind;
        bytes32 hash;
        string uri;
        string source;
    }

    function run() external {
        string memory p = vm.readFile(vm.envOr("COMMITS_CFG", string(PLAN)));
        require(block.chainid == p.readUint(".lasnaChainId"), "run on Lasna");
        string memory group = vm.envOr("GROUP", string("o3"));
        Item[] memory items = plan(p, group);

        bool fresh = vm.envOr("NEW_REGISTRY", false);
        address reg = fresh ? address(0) : _registry(p);
        bool[] memory skip = new bool[](items.length);
        if (!fresh) _markCommitted(PreRegistry(reg), items, skip);
        _print(group, reg, items, skip);

        vm.startBroadcast();
        if (fresh) {
            (, address me,) = vm.readCallers();
            reg = address(new PreRegistry(me));
        }
        for (uint256 i; i < items.length; ++i) {
            if (skip[i]) continue;
            uint256 idx = PreRegistry(reg).commit(items[i].kind, items[i].hash, items[i].uri);
            console2.log("committed index", idx);
        }
        vm.stopBroadcast();
        if (fresh) {
            string memory dir = vm.envOr("DEPLOY_OUT_DIR", string("reports/deployments/"));
            vm.createDir(dir, true);
            vm.writeJson(vm.serializeAddress("prereg", "registry", reg), string.concat(dir, "prereg-lasna.json"));
            console2.log("PreRegistry deployed:", reg);
        }
    }

    /// @notice The group's commitments from plan `p`, every source read and checked; reverts listing every missing
    /// file. Public for test/e2e/Scripts.t.sol.
    function plan(string memory p, string memory group) public view returns (Item[] memory items) {
        string memory base = string.concat(".groups.", group);
        require(p.keyExists(base), string.concat("no group ", group, " in the plan"));
        uint256 n;
        while (p.keyExists(string.concat(base, "[", vm.toString(n), "]"))) ++n;
        items = new Item[](n);
        string memory missing;
        for (uint256 i; i < n; ++i) {
            string memory e = string.concat(base, "[", vm.toString(i), "]");
            string memory path = p.readStringOr(string.concat(e, ".path"), "");
            if (bytes(path).length != 0 && !vm.exists(path)) {
                missing = string.concat(missing, " ", path);
                continue;
            }
            items[i] = _item(p, e, path);
        }
        require(bytes(missing).length == 0, string.concat("missing sources (nothing sent):", missing));
    }

    function _item(string memory p, string memory e, string memory path) internal view returns (Item memory it) {
        string memory kind = p.readString(string.concat(e, ".kind"));
        require(bytes(kind).length != 0 && bytes(kind).length <= 32, "kind: 1-32 bytes");
        it.kind = bytes32(bytes(kind));
        require(it.kind != bytes32("SEED_BLOCK"), "SEED_BLOCK is a future-block commitment, never commit()");
        it.uri = p.readString(string.concat(e, ".uri"));
        it.source = p.readString(string.concat(e, ".source"));
        bytes32 s = keccak256(bytes(it.source));
        if (s == keccak256("sha256File")) {
            it.hash = parseHex32(vm.readFile(path));
        } else if (s == keccak256("initState")) {
            (bytes32 h, bytes32 mh,) = FRConfig.loadInit(path); // both of the file's hashes are checked here
            bytes32 f = keccak256(bytes(p.readString(string.concat(e, ".field"))));
            require(
                f == keccak256("stateHash") || f == keccak256("modelHash"), "initState field: stateHash | modelHash"
            );
            it.hash = f == keccak256("stateHash") ? h : mh;
        } else if (s == keccak256("json")) {
            it.hash = vm.readFile(path).readBytes32(p.readString(string.concat(e, ".field")));
        } else if (s == keccak256("tierParams")) {
            it.hash = FRConfig.tierParamsHash(path);
        } else if (s == keccak256("modelParams")) {
            it.hash = FRConfig.modelParamsHash(path);
        } else if (s == keccak256("keccakFile")) {
            it.hash = keccak256(bytes(vm.readFile(path)));
        } else {
            revert(string.concat("unknown source: ", it.source));
        }
        require(it.hash != bytes32(0), string.concat("zero hash from ", path));
    }

    /// @notice The first 64 hex digits of `s` (after an optional 0x): a `sha256sum` line or a bare hex digest.
    function parseHex32(string memory s) public pure returns (bytes32 h) {
        bytes memory b = bytes(s);
        uint256 i;
        while (i < b.length && (b[i] == " " || b[i] == "\n" || b[i] == "\t")) ++i;
        if (i + 1 < b.length && b[i] == "0" && (b[i + 1] == "x" || b[i + 1] == "X")) i += 2;
        require(b.length >= i + 64, "not a 32-byte hex digest");
        uint256 v;
        for (uint256 k; k < 64; ++k) {
            uint8 c = uint8(b[i + k]);
            uint8 d;
            if (c >= 48 && c <= 57) d = c - 48;
            else if (c >= 97 && c <= 102) d = c - 87;
            else if (c >= 65 && c <= 70) d = c - 55;
            else revert("not a 32-byte hex digest");
            v = (v << 4) | d;
        }
        require(i + 64 == b.length || !_isHex(b[i + 64]), "digest longer than 32 bytes");
        h = bytes32(v);
    }

    function _isHex(bytes1 c) private pure returns (bool) {
        return (c >= "0" && c <= "9") || (c >= "a" && c <= "f") || (c >= "A" && c <= "F");
    }

    function _registry(string memory p) internal view returns (address reg) {
        reg = vm.envOr("REGISTRY", address(0));
        if (reg == address(0)) {
            string memory from = p.readString(".registryFrom");
            require(vm.exists(from), string.concat(from, " is missing: set REGISTRY, or NEW_REGISTRY=true"));
            reg = vm.readFile(from).readAddress(".registry");
        }
        require(reg.code.length != 0, "no PreRegistry at REGISTRY on this chain");
    }

    function _markCommitted(PreRegistry r, Item[] memory items, bool[] memory skip) internal view {
        uint256 n = r.count();
        for (uint256 j; j < n; ++j) {
            PreRegistry.Entry memory e = r.entry(j);
            for (uint256 i; i < items.length; ++i) {
                if (items[i].kind == e.kind && items[i].hash == e.hash) skip[i] = true;
            }
        }
    }

    function _print(string memory group, address reg, Item[] memory items, bool[] memory skip) internal pure {
        console2.log("GROUP", group, "registry", reg);
        for (uint256 i; i < items.length; ++i) {
            console2.log(skip[i] ? "  already committed:" : "  commit:", kindString(items[i].kind), items[i].uri);
            console2.logBytes32(items[i].hash);
        }
    }

    /// @notice A left-aligned bytes32 kind ("PREREG") as a string, without its zero padding.
    function kindString(bytes32 k) public pure returns (string memory) {
        uint256 n;
        while (n < 32 && k[n] != 0) ++n;
        bytes memory b = new bytes(n);
        for (uint256 i; i < n; ++i) {
            b[i] = k[i];
        }
        return string(b);
    }
}
