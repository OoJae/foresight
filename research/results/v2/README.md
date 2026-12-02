# S0.1 v2 rerun (2026-12-02, after the review)

**What changed in the code (v1 → v2).** `research/` now computes what the chain computes:

- **Reservoir** (`model.py: Reservoir.from_seed`): the brain's derivation, bit for bit (column `h & 31` with linear
  probing to a free column, sign from bit 255; inputs the same over 8 lanes). v1 used `h % 32` with collisions adding
  and the sign from bit 8, which the chain cannot instantiate. Checked against `test/vectors/brain/reservoir.json`
  (written by `twin/brain.ts deriveReservoir`, itself bit-exact against ReferenceBrain and ForesightBrain):
  `tests/test_twin.py::TestReservoir::test_derivation_equals_the_deployed_brain`.
- **f5, f6** (`model.py: features`): each event's assets over the supply just before it, summed over the tick
  (`Mirror.onMorpho`). v1 divided the tick's net flow by the close supply.
- **Aave merge** (`tape.py`, `model.py`): Aave updates are merged with Morpho events in (block, logIndex) order. v1
  merged by timestamp with Aave first, a small look-ahead within a block.
- Feature and reservoir caches are keyed on `FEATURES_VERSION` / `RESERVOIR_VERSION` (both 2), so no v1 cache is reused.

**How it was run.** The v2 code, in a clean copy with empty caches: `experiments.py`, `vault_run.py`,
`write_outputs.py`, `robustness.py`, `report_tables.py` (about 9 minutes). Tapes and the provisional seed are
unchanged. Files: `main.json`, `vault.json`, `seeds_extra.json`, `h_sensitivity.json`, `config.json`,
`weights_float.json`, `S0.1-tables.md`; and `v2_at_v1_config.json`, the v2 code evaluated at the v1 configuration
(H = 12, s = 2, hand a = 0.94), which isolates the code fix from the re-tuning.

**The july-train tuning rule now picks another configuration:** H = 8, s = 1 (η = 0.01, γ = 0.001, LIN η = 0.005,
hand rule a = 0.95, b = 0.01), against H = 12, s = 2 in v1. H = 8, 12 and 16 tie on recall (0.25 at q\* ≥ 0.99 with
≥ 12 min lead); H = 8 has the fewest false-alarm hours (0.84 per market-day, against 1.21 and 1.66). Adopting it is
PREREG **DECIDE-6**; nothing on chain has changed (`ForesightDefaults` is still H = 12, s = 2).

| L90 ratio [95% block-bootstrap CI] | v1 (H 12, s 2) | v2 code at v1 config (H 12, s 2) | v2 rerun (H 8, s 1) |
|---|---|---|---|
| bank-v0 model / CP\* | 1.254 [1.236, 1.273] | 1.259 [1.241, 1.277] | 1.286 [1.269, 1.302] |
| bank-v0 model / FROZEN (P1) | 0.870 [0.860, 0.881] | 0.925 [0.914, 0.936] | 0.704 [0.695, 0.713] |
| bank-v0 model / LIN | 1.169 [1.156, 1.182] | 1.169 [1.156, 1.182] | 1.188 [1.176, 1.200] |
| july-holdout model / CP\* | 1.120 [1.052, 1.194] | 1.147 [1.083, 1.220] | 1.226 [1.147, 1.324] |
| july-holdout model / FROZEN | 0.917 [0.873, 0.962] | **0.990 [0.947, 1.039]** | 0.824 [0.783, 0.866] |
| kelpdao model / CP\* | 0.912 [0.686, 1.242] | 0.826 [0.621, 1.123] | 0.919 [0.740, 1.163] |
| kelpdao model / FROZEN (P1) | 0.666 [0.520, 0.888] | 0.732 [0.592, 0.932] | 0.643 [0.527, 0.807] |
| pooled coverage of the model (holdout / kelpdao / bank) | 0.901 / 0.895 / 0.899 | 0.901 / 0.894 / 0.899 | 0.901 / 0.896 / 0.900 |

**What it means.**
- Every verdict of the pre-registration draft is unchanged: P1 (online beats FROZEN) holds on bank-v0 and KelpDAO in
  every column; S1 (beats CP\*) and S2 (beats LIN) do not hold; the e-process never reaches 10.
- The size of the P1 effect depends on the configuration more than v1 suggested: with the fixed code at H = 12 the bank
  gain shrinks from −13.0% to −7.5%, and on the July holdout it is no longer significant (upper bound 1.039). At the
  newly tuned H = 8, s = 1 it is larger than ever (−29.6% on the bank), while the model falls further behind CP\* and
  LIN. Much of the online-vs-frozen gain is still the model re-fitting away from July weights that do not transfer.
- Calibration (pooled coverage ≈ 0.90) holds for every predictor in every column: it is the ACI wrapper's property.
- The S0.1 report (`docs/research/S0.1-skill-report.md`), the README's research table and the PREREG draft still quote
  v1 and must be refreshed from whichever run DECIDE-6 adopts before the pre-registration is committed.
