# research/v12 declaration addendum 2: POST HOC variants of D-2 and W5

**Date:** 2026-12-03. **Status: POST HOC.** Written after the declared run of `netmarg.py` (DECLARE.md §4, sha256
`b2a5cc8b…29cf`) and of `gate_onsets.py` had printed their outputs; hashed into `declare_record.json` before the
changed `netmarg.py` ran. Nothing in DECLARE.md changes: its §4 numbers stay the declared ones and are printed first.
The declared run's output is kept unchanged in `research/v12/results/netmarg.declared-run1.json`.

**What was seen.** Under DECLARE.md §4 the W5 publish and poke decisions with mix\_−net are compared with a reference
that contains the network (the last published q\*_ENS; q\*_ENS at the last run). The declared run printed, for
bank-clean's first-of-cluster episodes, 643 flipped of 2,248 material publishes (588 of them "gained") and 917 flipped
poke decisions against 1,606 pokes, while only 14 of 3,206 run plans changed and the absolute effect had a median of
7.5 bp. On KelpDAO the clamped median was 0.5 bp, with 49% of market-ticks below one Q15 ulp, most of them ticks where
both values are clamped at 1 (markets locked at 100%).

**Why a variant.** A level difference between q\*_ENS and mix\_−net that does not move between ticks can, by itself,
cross the 2 pp line against the shared reference, although a network-free stream would not have moved by 2 pp against
its own last publish. The declared figure therefore mixes the network's tick-to-tick effect with its level offset.

**Variants (information only; labelled post hoc wherever quoted).**
- **A1, publishes, own reference.** The DELTA decision with mix\_−net is also computed against mix\_−net at the tick of
  the last publish (the same publish ticks as the actual stream; a windDown keeps both references). Flips: material →
  not (lost) and not → material (gained).
- **A2, pokes, own reference and split.** In the sketch, the poke decision with mix\_−net is also computed against
  mix\_−net at the tick of the last run (when the sketch stored its reference). For both references, gained and lost
  poke flips are counted separately; for the own reference, the run triggers flipped (no other trigger at that tick).
- **A3, D-2 where the clamp does not bind both.** D-2 summarised over the market-ticks where q\*_ENS and mix\_−net are
  not both at the same bound (both ≥ 1 or both ≤ 0), KelpDAO and bank-clean.
- The declared numbers must come out identical in the new run (checked against `netmarg.declared-run1.json`).

**Script hashes.**

| Script | sha256 | Role |
|---|---|---|
| `research/v12/netmarg.py` | `05adc612e04ea84d82824dc653a4a1b76b3dfc64573d0e7bb3d8b9d8abd5cd00` | DECLARE.md §4 + A1–A3 |
