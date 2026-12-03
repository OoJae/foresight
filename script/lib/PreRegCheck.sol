// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { PreRegistry } from "../../src/lab/PreRegistry.sol";

/// @title PreRegCheck
/// @notice The hash check every `lockConfig` in a script waits for (build plan section 4 O3 before O4 and O5; spec-v1.2
/// D30): the Lasna PreRegistry must already hold each commitment the lock refers to. `DeployMainnet` PHASE=init (FR-MAIN:
/// PREREG, CONFIG x2, MODEL, STATE) and `Mini.s.sol` PHASE=wire-lasna (FR-LAB DEMO: PREREG, CONFIG x2, STATE) both run
/// it before their broadcast, so a missing commitment costs nothing and names itself.
library PreRegCheck {
    /// @notice One required commitment: `kind` (a left-aligned bytes32 string, as PreRegistry's KIND_* constants) with
    /// `hash`, or any hash of that kind when `hash` is 0 (PREREG: the frozen document's sha256 is read from the
    /// registry, never typed). `what` names it in the revert.
    struct Need {
        bytes32 kind;
        bytes32 hash;
        string what;
    }

    /// @notice The needs that `r` does not hold, joined by "; " ("" when it holds them all).
    function missing(PreRegistry r, Need[] memory needs) internal view returns (string memory out) {
        bool[] memory seen = new bool[](needs.length);
        uint256 n = r.count();
        for (uint256 i; i < n; ++i) {
            PreRegistry.Entry memory e = r.entry(i);
            for (uint256 k; k < needs.length; ++k) {
                if (e.kind == needs[k].kind && (needs[k].hash == bytes32(0) || e.hash == needs[k].hash)) {
                    seen[k] = true;
                }
            }
        }
        for (uint256 k; k < needs.length; ++k) {
            if (seen[k]) continue;
            out = bytes(out).length == 0 ? needs[k].what : string.concat(out, "; ", needs[k].what);
        }
    }

    /// @notice Reverts with "PreRegistry <addr> lacks: <list>" unless `r` holds every need.
    function requireAll(PreRegistry r, Need[] memory needs) internal view {
        require(address(r).code.length != 0, "PreRegistry: no contract at that address on this chain");
        string memory m = missing(r, needs);
        require(bytes(m).length == 0, string.concat("PreRegistry lacks (commit them first, Commit.s.sol): ", m));
    }

    /// @notice The commitments behind a `lockConfig` of an instance with parameters `tierHash` / `modelParamsHash`
    /// (ConfigLocked's first two hashes) and InitState `stateHash`, plus MODEL = `modelHash` when it is not 0
    /// (FR-MAIN, D30).
    function lockNeeds(bytes32 tierHash, bytes32 modelParamsHash, bytes32 stateHash, bytes32 modelHash)
        internal
        pure
        returns (Need[] memory needs)
    {
        needs = new Need[](modelHash == bytes32(0) ? 4 : 5);
        needs[0] = Need("PREREG", bytes32(0), "PREREG (F2: the frozen PREREG's sha256)");
        needs[1] = Need("CONFIG", tierHash, "CONFIG = tierParamsHash");
        needs[2] = Need("CONFIG", modelParamsHash, "CONFIG = modelParamsHash");
        needs[3] = Need("STATE", stateHash, "STATE = the InitState's stateHash");
        if (modelHash != bytes32(0)) needs[4] = Need("MODEL", modelHash, "MODEL = modelHash");
    }
}
