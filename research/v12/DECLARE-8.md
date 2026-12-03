# research/v12 addendum 8 (POST HOC): the EARNED emulation in `tape_test.py`

**Date:** 2026-12-03, about 15:55 UTC. **Package:** build plan v1.2, P6. **POST HOC:** written after `tape_test.py`'s
declared output (DECLARE-7, `results/tape_test.json`, kept unchanged as `results/tape_test.declared-run1.json`,
sha256 `21442b35e9b46ce47b08499c6806756502f5f2425bdfad6f996527a37dc0fd8d`) was seen; hashed before the changed script
ran on the KelpDAO events.

## What changes, and why

One output field, `eprocess.recomputed_earned_ticks_fr` (an off-chain cross-check of FR-LAB's EARNED interval; the
on-chain EARNED status is `TierChanged`'s and is unchanged). The declared run computed it as S0.1c's
`evidence.earned_state(path)` AND the gate open, which carries the evidence hysteresis through CLOSED ticks: the
recomputed process first reached E ≥ 10 at FR tick 776, while FR-LAB was CLOSED (632–910), stayed above 5 until the
gate reopened at 910, and so the field read [910, 1037]. Spec v1.2 §4.3 defines EARNED as CALIBRATED and
min_j ln E_j ≥ ln 10, back to CALIBRATED below ln 5; a CLOSED tier ends it. The changed script applies the hysteresis
only while the gate is open. Found by reading the declared output against the on-chain `TierChanged` at 944
(`eMin` log10 E 1.015) and at 910 (0.919), not by tuning anything. No other line of the script changes, and every
other field of the output must equal the declared run's (checked when it reran; `created_utc`, `lock` and the
script's own hash excepted).

## Script hashes at the time of hashing

| Script | sha256 | Role |
|---|---|---|
| `research/v12/tape_test.py` | `e1f6fe534ce3a7cbd1f6c02b382a0c96b7b40104ce3999d13f5cf2bc1a05ae81` | DECLARE-7 §1–§3, with this addendum's EARNED emulation |
