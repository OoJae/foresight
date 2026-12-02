# Third-party notices

Foresight's own code is MIT (see `LICENSE`). It vendors no third-party source. Dependencies are git submodules, each pinned to a commit, and each is compiled under its own settings.

| Dependency | Pin | License | How it is used |
|---|---|---|---|
| Reactive-Network/morpho-vault-v2-reallocation | `bf6f162f4f839d9b67341cab1589f781a7a4d93f` | SPDX MIT in every `src/` file and in the README. The repo has no LICENSE file; we credit "Reactive Network" | Deployed **unmodified**: `ReactiveAllocator`, `ReallocationReactive` and `EqualizeUtilizationsStrategy`. `IReallocationStrategy` is imported. Its test fixture and vectors are read in place |
| Reactive-Network/reactive-lib-omni | `3ade0dcf` (nested in the pin above) | SPDX UNLICENSED | Imported (`AbstractReactive`, `AbstractCallback`, `AbstractPayer`); not vendored |
| Reactive-Network/system-smart-contracts | nested | see upstream | Test only (the system contract in local end-to-end tests) |
| Reactive-Network/reactive-test-lib (omni) | `b1258ef3` (nested) | see upstream | Test only |
| morpho-org/vault-v2 | `0c853532` (nested) | GPL-2.0-or-later (core); MIT (interfaces) | Interfaces imported; the core is test only (deployed from its own artifacts) |
| morpho-org/morpho-blue | nested in vault-v2 | GPL-2.0-or-later (core); MIT (interfaces) | Interfaces imported; the core is test only |
| foundry-rs/forge-std | nested | MIT / Apache-2.0 | Test only |

We've asked upstream to add a LICENSE file to morpho-vault-v2-reallocation.
