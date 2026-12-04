<!-- The pre-registration page's prose. Sections are picked by name in src/pages/prereg.tsx. -->

<!-- @section intro -->
What was declared before each analysis ran, and what is frozen so far. Each instance's configuration is locked on
chain before its run; the KelpDAO replay checks the implementation; the clean test is a forward record on data no
study has seen (new bank episodes, or a Reactive mainnet record if FR-MAIN is deployed later), which has no result yet. A hash here proves when a text was fixed, not that a result is confirmed.

<!-- @section prereg-title -->
## The pre-registration

<!-- @section prereg-draft -->
**Status: draft.** The pre-registration (`docs/PREREG.v1.2.draft.md`) is not frozen yet. At the freeze (F1, before
the first full-day v1.2 KelpDAO run in Foundry) its open items are filled, the file is renamed
`docs/PREREG.v1.2.md`, and its sha256 is recorded in `reports/prereg/v1.2.sha256`; anything changed after that is a
disclosed deviation, never a silent edit. Until then the frozen hash is pending. The draft's current hash is shown
only so you can tell versions apart; it commits to nothing.

<!-- @section prereg-frozen -->
**Status: frozen (F1, commit `eedcf1e`).** The sha256 below is recorded in `reports/prereg/v1.2.sha256`. Anything
changed after it is a disclosed deviation. The first runs scored against it, the KelpDAO day replayed in Foundry and
the Mini's window rehearsed in Foundry (commit `0318e8b`), are reported row by row, misses first, in
[the results](docs/research/RESULTS-v1.2.md); the misses are published as missed, and nothing was re-tuned.

<!-- @section f2 -->
At the second freeze point (F2), before any `lockConfig`, the same hash is committed to the PreRegistry contract on
Lasna together with the configuration, model and state hashes each instance installs. Those commitments appear here
once they are made.

<!-- @section posthoc -->
Two design changes were made after seeing data and before the freeze, and both are disclosed as post hoc: spec D43
(a learner's committed forecast may be above one; only the value that leaves the chain is cut to one) and spec D44
(the chain scores the value it publishes, `min(lane, 1)`). After the freeze, one output field of the first scoring
(the recomputed EARNED interval) was corrected post hoc, under `research/v12/DECLARE-8.md` (listed below); the
declared output is kept beside it.

<!-- @section declare-title -->
## The research declarations

<!-- @section declare -->
Each DECLARE file in `research/v12/` fixed the variants and verdict rules of one analysis and was hashed before that
analysis touched the data it declares. The post-hoc ones say so in their own note. The hashes are sha256 of the files
as committed (`research/v12/declare_record.json`).

<!-- @section warmstart-title -->
## The warm-start state

<!-- @section warmstart -->
**In-sample Foundry replay of the tuning set.** Every instance starts from a warm state: the identical bytecode run in
Foundry over the July tuning data (`make warmstart`). These hashes identify the state each instance installs with
`initState`; they are not a result, and the tuning data is in-sample by definition
(`reports/warmstart/hashes.json`).
