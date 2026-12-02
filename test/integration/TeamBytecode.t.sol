// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Test } from "forge-std/Test.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";

import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { EqualizeUtilizationsStrategy } from "@team/strategies/EqualizeUtilizationsStrategy.sol";

/// @notice Spike S0.7, offline half: the team contracts this repository compiles and deploys (from the pinned
/// submodule's sources, through our remappings and foundry.toml) have exactly the runtime code of the submodule's
/// standalone build with its own foundry.toml, immutables masked. Skipped until the standalone build exists
/// (`make verify-team-bytecode` or script/verify_team_bytecode.sh writes reports/tmp/team-out).
contract TeamBytecodeTest is Test {
    using stdJson for string;

    string internal constant TEAM_OUT = "reports/tmp/team-out";

    struct Ref {
        uint256 length;
        uint256 start;
    }

    function setUp() public {
        if (!vm.exists(string.concat(TEAM_OUT, "/ReactiveAllocator.sol/ReactiveAllocator.json"))) vm.skip(true);
    }

    function test_teamBytecode_ourBuildEqualsTheStandaloneBuild() public {
        address proxy = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
        // RR's constructor subscribes to its cron tier through the system contract: a no-op stands in for it here.
        vm.etch(0x8888888888888888888888888888888888888888, hex"00");
        _assertSame("ReactiveAllocator", address(new ReactiveAllocator(IPayable(payable(proxy)), address(1), address(2))));
        _assertSame(
            "ReallocationReactive",
            address(new ReallocationReactive(0xe20b31294d84c3661ddc8f423abb9c70310d0cf172aa2714ead78029b325e3f4, 8))
        );
        _assertSame("EqualizeUtilizationsStrategy", address(new EqualizeUtilizationsStrategy()));
    }

    function _assertSame(string memory name, address a) internal view {
        string memory art = vm.readFile(string.concat(TEAM_OUT, "/", name, ".sol/", name, ".json"));
        bytes memory want = art.readBytes(".deployedBytecode.object");
        bytes memory have = a.code;
        assertEq(have.length, want.length, string.concat(name, ": length"));
        string memory p = ".deployedBytecode.immutableReferences";
        if (vm.keyExistsJson(art, p)) {
            string[] memory keys = vm.parseJsonKeys(art, p);
            for (uint256 i; i < keys.length; ++i) {
                Ref[] memory refs = abi.decode(vm.parseJson(art, string.concat(p, ".", keys[i])), (Ref[]));
                for (uint256 k; k < refs.length; ++k) {
                    for (uint256 j = refs[k].start; j < refs[k].start + refs[k].length; ++j) {
                        want[j] = 0;
                        have[j] = 0;
                    }
                }
            }
        }
        assertEq(keccak256(have), keccak256(want), string.concat(name, ": runtime code, immutables masked"));
    }
}
