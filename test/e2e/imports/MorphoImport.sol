// SPDX-License-Identifier: MIT
pragma solidity 0.8.19;

// Forces compilation of Morpho Blue and the adaptive curve IRM with their own compiler (from the pinned submodule),
// so these tests can deploy them with `deployCode`.
// forge-lint: disable-next-item(unused-import)
import { Morpho } from "../../../lib/morpho-vault-v2-reallocation/lib/vault-v2/lib/morpho-blue/src/Morpho.sol";
import { AdaptiveCurveIrm } from
    "../../../lib/morpho-vault-v2-reallocation/lib/vault-v2/lib/morpho-blue/src/periphery/adaptive-curve-irm/AdaptiveCurveIrm.sol";
