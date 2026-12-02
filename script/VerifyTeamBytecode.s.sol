// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";

import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { EqualizeUtilizationsStrategy } from "@team/strategies/EqualizeUtilizationsStrategy.sol";

/// @notice "Zero lines of the team's code changed", proven (spec section 6): compares the runtime code of every team
/// contract we run with the submodule's **standalone** build (its own foundry.toml, pinned at bf6f162), immutables
/// masked. script/verify_team_bytecode.sh builds the submodule into reports/tmp/team-out first, then runs this.
///   LOCAL=true                  no RPC: the contracts this repository deploys (compiled by our foundry.toml from
///                               the submodule's sources) against the standalone artifacts
///   DEPLOYMENT=<file>           with --rpc-url: eth_getCode of every address in a deployment file
///                               (reports/deployments/<profile>-base.json: allocAC/B/D, equalize;
///                                reports/deployments/<profile>-lasna.json: rrAC/B/D)
/// Read-only: nothing is broadcast. Exits with a revert if any contract differs.
contract VerifyTeamBytecode is Script {
    using stdJson for string;

    /// @dev forge decodes JSON objects with their keys in alphabetical order.
    struct Ref {
        uint256 length;
        uint256 start;
    }

    function run() external {
        string memory teamOut = vm.envOr("TEAM_OUT", string("reports/tmp/team-out"));
        uint256 bad;
        if (vm.envOr("LOCAL", false)) {
            address proxy = address(0x476F44b11F5C942c58f4c8E3d0300E5710743585);
            // Simulation only: RR's constructor subscribes through the system contract, absent locally.
            vm.etch(0x8888888888888888888888888888888888888888, hex"00");
            bad += _check(teamOut, "ReactiveAllocator", address(new ReactiveAllocator(IPayable(payable(proxy)), address(1), address(2))));
            bad += _check(teamOut, "ReallocationReactive", address(new ReallocationReactive(0xe20b31294d84c3661ddc8f423abb9c70310d0cf172aa2714ead78029b325e3f4, 8)));
            bad += _check(teamOut, "EqualizeUtilizationsStrategy", address(new EqualizeUtilizationsStrategy()));
        } else {
            string memory d = vm.readFile(vm.envString("DEPLOYMENT"));
            string[3] memory alloc = [".allocAC", ".allocB", ".allocD"];
            string[3] memory rr = [".rrAC", ".rrB", ".rrD"];
            for (uint256 i; i < 3; ++i) {
                if (vm.keyExistsJson(d, alloc[i])) bad += _maybe(teamOut, "ReactiveAllocator", d.readAddress(alloc[i]));
                if (vm.keyExistsJson(d, rr[i])) bad += _maybe(teamOut, "ReallocationReactive", d.readAddress(rr[i]));
            }
            if (vm.keyExistsJson(d, ".equalize")) {
                bad += _maybe(teamOut, "EqualizeUtilizationsStrategy", d.readAddress(".equalize"));
            }
        }
        require(bad == 0, "team bytecode differs");
        console2.log("all team contracts match the standalone build (immutables masked)");
    }

    function _maybe(string memory teamOut, string memory name, address a) internal view returns (uint256) {
        return a == address(0) ? 0 : _check(teamOut, name, a);
    }

    /// @return 1 if `a`'s runtime code differs from the standalone artifact `name`, immutables masked; 0 if equal.
    function _check(string memory teamOut, string memory name, address a) internal view returns (uint256) {
        string memory art = vm.readFile(string.concat(teamOut, "/", name, ".sol/", name, ".json"));
        bytes memory want = art.readBytes(".deployedBytecode.object");
        bytes memory have = a.code;
        string memory refsPath = ".deployedBytecode.immutableReferences";
        if (vm.keyExistsJson(art, refsPath)) {
            string[] memory keys = vm.parseJsonKeys(art, refsPath);
            for (uint256 i; i < keys.length; ++i) {
                Ref[] memory refs = abi.decode(vm.parseJson(art, string.concat(refsPath, ".", keys[i])), (Ref[]));
                for (uint256 k; k < refs.length; ++k) {
                    _zero(want, refs[k]);
                    _zero(have, refs[k]);
                }
            }
        }
        bool same = keccak256(want) == keccak256(have);
        console2.log(string.concat(same ? "MATCH  " : "DIFFER ", name), a, have.length);
        return same ? 0 : 1;
    }

    function _zero(bytes memory code, Ref memory r) internal pure {
        for (uint256 j = r.start; j < r.start + r.length && j < code.length; ++j) {
            code[j] = 0;
        }
    }
}
