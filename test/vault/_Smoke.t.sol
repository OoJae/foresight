// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { MorphoVaultFixture } from "@team-test/helpers/MorphoVaultFixture.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";
import { IForecastStore } from "../../src/interfaces/IForecastStore.sol";

contract SmokeTest is MorphoVaultFixture {
    function test_fixtureDeploys() public {
        _deployMorphoAndVault();
        assertTrue(address(vault) != address(0));
    }
}
