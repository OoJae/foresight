// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

// Forces compilation of Vault V2 and the Morpho Market V1 adapter with their own compiler (0.8.28), for `deployCode`.
// forge-lint: disable-next-item(unused-import)
import { VaultV2Factory } from "../../../lib/morpho-vault-v2-reallocation/lib/vault-v2/src/VaultV2Factory.sol";
import { MorphoMarketV1AdapterV2Factory } from
    "../../../lib/morpho-vault-v2-reallocation/lib/vault-v2/src/adapters/MorphoMarketV1AdapterV2Factory.sol";
