# Foresight v1.2: results against the frozen pre-registration (step 5, TAPE-TEST and DEMO)

**Date:** 2026-12-03. **Package:** build plan v1.2, P6. **Scores:** the step-5 outputs of `0318e8b` against
`docs/PREREG.v1.2.md`, frozen at F1 (`eedcf1e`; sha256 `081b3db4760c50830f7ad0add347fb38ae84c8de3fd2b7e46eb5f7c9a7ae6573`,
`reports/prereg/v1.2.sha256`; code commit `e020a63`; spec sha256 `4be588d0…9a9e`). Neither the PREREG nor the spec is
changed here; anything that would need a change is listed in §10 as a request.

**What the data are.** Every number below comes from a **REPLAY in Foundry** on the real Reactive system contract
(reactive-test-lib), **not live**. Nothing of Foresight is deployed on chain yet.
- **TAPE-TEST** (PREREG §4, kind 3): `make reproduce`, the first full-day v1.2 KelpDAO run, from the warm start
  (`reports/warmstart/`), every instance locked under kind 3. Run 1: arms A, C2, B, D (`reports/reproduce.json`,
  `reports/reproduce/events.jsonl`). Run 2: E in slot 1 (`reports/reproduce-run2.json`, `events-run2.jsonl`; no
  verdict by design). Label on every TAPE-TEST number: **"Foundry replay, TAPE-TEST, run 1"** (or run 2).
- **DEMO** (kind 2): `make mini-state`, `make mini` (the Foundry rehearsal of the Mini, with the J6 scan) and
  `make demo`, KelpDAO ticks 250–370 (`reports/mini-state/**`, `reports/mini/**`, `reports/demo/demo.json`). **No
  claims** (PREREG §4, spec §5.5).
- **KelpDAO is seen data.** TAPE-TEST checks the implementation; it is never evidence for a claim (PREREG §0 item 3,
  S9; spec §11 item 11). The confirmatory claim (C1) and the secondary rules wait for MAIN-FORWARD and BANK-FORWARD.

**How it was scored.** `research/v12/tape_test.py` decodes the events and re-derives every number Reproduce.t.sol
printed; its stop rules (the published-lane loss sum equal to `loss10PublishedWad`, coverage equal to `coverageBps`,
the three loss ratios, the label counts, the `covered` flags) all passed, in both runs and for FR-LAB, FR-BASE and
FR-E. It was declared in `research/v12/DECLARE-7.md` (sha256 `fc31d30a…f43d`, recorded 15:52:33 UTC) before it read
the events, and after the step-5 summaries had been seen (DECLARE-7 §0 lists what was seen). One field was corrected
post hoc (`DECLARE-8.md`, `965e0b95…c81c`; §5 below); the declared output is kept as
`research/v12/results/tape_test.declared-run1.json`. Output: `research/v12/results/tape_test.json`. Every number
quoted here is in `research/v12/prereg_numbers.json` with its source pointer and label.

**Tick numbering.** FR numbers its ticks one higher than the twin (S0.1c §10: the twin's commitment at tick 0 is FR's
at tick 1; spec §5.3 "on chain possibly one tick later"). Below, "FR tick" is the chain's and "twin tick" the
numbering the PREREG's expectations are written in (twin = FR − 1). UTC is the tape row time of the FR tick
(12:02:22 UTC + 80 s × FR tick, 2026-04-18; times after midnight are 2026-04-19).

---

## 1. The verdict list (misses first)

| Row | Outcome | Number (label: Foundry replay, TAPE-TEST, run 1 unless stated) |
|---|---|---|
| **R-TAPE** | **missed** | ENS/CP1 0.8486 against the chain expectation 0.8501 (ENS L90 −0.16%, outside D-9's ±0.1%; CP1 +0.01%); ESN/ESN-FRZ 0.8444 against 0.8508 (−0.75%, outside ±0.1%); e-process off by up to 0.07 in log10 E at the stored points (tolerance 0.05); vault "every arm within one 80 s tick" (float twin) not reproduced: arms span 936 s. Within tolerance: ENS coverage 0.9008 against 0.9014 (−0.06 pp); the e-process peak (log10 E 1.75 against 1.77, the same tick); the tier-change ticks (equal in the twin's numbering). ENS/ENS-FRZ: **not computed** |
| **R-PARITY** (D-9; the Foundry run against S0.1c's float HALLA, KelpDAO) | **missed** (the declared D24 run and the post-hoc D43+D44 rerun missed already; this is the chain itself) | ENS L90 −0.06% and coverage −0.19 pp (within); CP1 −0.28%, CP2 +0.58%, CP3 +0.27%, ESN −0.38%, LIN +0.35% and −0.28 pp, FRZ +0.78% and −0.28 pp (outside); ESN/ESN-FRZ −1.16%; e-process peak 1.75 against 1.86; B's gate change at twin tick 909 against the float's 930 |
| **Foundry vault verdict** (spec §8 winner rule, B against the better of C2 and D; docs/lab.md §6) | **B does not win** (`verdictBWins = false`) | B 72 s stuck, rival D 72 s: a tie, so stuck(B) < stuck(D) fails; idle 685 against 672 bps (+0.13 pp, inside the 0.5 pp allowance). Descriptive (D-6): C8 is a BANK-FORWARD rule, and its expected outcome is "no forecast arm wins" |
| C8's three questions, on TAPE-TEST (descriptive only) | reacting (E vs A): **no win** by the rule; forecasting over reacting (B vs E): **not computed** (build plan P4: run 2's E is compared only with run 2's A); the ensemble over the tuned rule (B vs D): **no win** (tie) | E 0 s against A 936 s stuck, but idle 710 against 603 bps (+1.07 pp, above the 0.5 pp allowance); Foundry replay, TAPE-TEST, run 2 |
| **R-GATE** | **met** | FR-LAB CALIBRATED at FR ticks 347, 358 and 367 (tier 1/1/1, as Reproduce.t.sol reads it), and at the twin's 347, 358 and 367 (FR 348, 359, 368): the crunch interval is FR 334–376, 19:27–20:23 UTC. FR-BASE also 1/1/1 |
| D-8 "a closed gate never pokes" (expected zero) | **met** | 0 `RRPoked` and 0 `RRPokeSkipped` of FR-LAB or FR-BASE while CLOSED; 0 gate-open publishes while CLOSED; 0 publishes with `FLAG_KEEPER`; 0 timeouts (FR-E, TRIGGER mode, pokes regardless of the tier: 7 pokes, as designed) |
| C2 (descriptive precondition), kind TAPE-TEST | ENS coverage **in the band** [0.86, 0.94] | 0.9007 (2,905 of 3,225; 0.901 at three decimals); every predictor in §3 |
| C1 | **not reached** | MAIN-FORWARD and BANK-FORWARD do not exist yet; on TAPE-TEST ENS/ENS-FRZ is **not computed** (no ENS-FRZ script; the float twin's 0.955 has no Foundry counterpart here) |
| C4a, C4b, C5, C7 | **not reached** | BANK-FORWARD's single look needs ≥ 30 clusters over ≥ 6 weeks (miner weekly from 2026-12-07); MAIN-FORWARD is not live |
| C6 | recorded as not met (S0.1c); forward: descriptive (D-1, D-2 below) | — |
| C9 | unchanged (twin only, S0.1e §11); no TAPE-TEST row | — |
| D-1, D-2, D-3, D-4, D-5, D-6, D-10 | reported (§3–§6) | ESN's Hedge weight mean 0.201; the network with the linear head moves the published q90 by a median 1.0 bp (p95 79, max 215); gate open share 0.392; KelpDAO-only ENS/CP1 0.8486 [0.789, 0.960] |
| D-12 (cost) | reported (DEMO, an estimate) | the Mini's window: FR-LAB 13.522 lREACT, RR-A 0.312, RR-B 0.325 (spec §9.3 fees; not a measurement) |
| W5 on `make reproduce` | **not computed** | run plans need vault snapshots, which the events do not carry; material-publish flips need a port of the chain's publish rule (DECLARE-7 §3) |
| D-7 | not run | — |
| D-9 | see R-PARITY | — |
| D-11, D-13 | unchanged (Foundry sabotage fixture; S0.1d) | — |
| Mini rehearsal and demo | DEMO, **no claims** | the gate CALIBRATED at source ticks 347/358/367 in the Mini's window; J6 scan: **0 of 4** runs of vault B whose plan differs from the bot's (the honest row) |

---

## 2. R-TAPE and R-PARITY in full

**R-TAPE, as pre-registered (PREREG §1.3):** "The fixed-point TAPE-TEST run reproduces the expected values within the
D-9 tolerances." The chain expectation is "S0.1e (chain-semantics recomputation, spec D43+D44, seen data,
descriptive; POST HOC)" (`parity_d43.json` `d43_hcap`); the float twin is S0.1c's. DECLARE-7 §1 fixed how each value
is judged before the events were read.

| Value (PREREG §1.3) | Foundry replay, TAPE-TEST, run 1 | Chain expectation (POST HOC) | Float twin | Tolerance (D-9) | Outcome |
|---|---|---|---|---|---|
| ENS coverage | 0.9008 (`coverageBps` 9007) | 0.9014 (−0.06 pp) | 0.9026 (−0.19 pp) | ±0.2 pp | within both |
| ENS/CP1 = ENS/CPg | 0.8486 | 0.8501 (ratio −0.17%) | 0.8468 (+0.22%) | L90 ±0.1% per predictor | **missed**: ENS L90 7.1662 against 7.1778 (−0.16%); CP1 8.4444 against 8.4436 (+0.01%, within) |
| E-process, ENS against CP1, from E = 1 | peak log10 E 1.75 (E ≈ 56) at twin tick 1,063 (FR 1,064); end 1.70 | peak 1.77 (E ≈ 59) at 1,063; end 1.72 | peak 1.86 (E ≈ 73) at 1,063; end 1.82 | path within 0.05 | **missed** at the stored points: twin tick 347 −0.062, 358 −0.049, 367 −0.069, 331 −0.005, peak −0.023, end −0.023; the full path is **not computed** (the expectation is stored only at these points) |
| E-process bets | 635 of 1,075 steps | 635 | 633 | — | equal to the chain expectation |
| ESN/ESN-FRZ | 0.8444 | 0.8508 (−0.75%) | 0.8543 (−1.16%) | ±0.1% | **missed** |
| ENS/ENS-FRZ | **not computed** | none (not in the rerun) | 0.955 | — | not computed: the frozen ensemble needs `ensfrz.py` (spec §3.6), not written; reproduce.json's "ENS/FRZ" 0.8960 is ENS over the frozen *network* lane, a different quantity, and is not used in its place |
| Tier-change ticks, board (b) | FR-LAB 78, 227, 334, 376, 526, 632, 910, 1,038; FR-BASE 142, 248, 334, 376, 547, 632, 910, 974 | B 77, 226, 333, 375, 525, 631, 909, 1,037; D 141, 247, 333, 375, 546, 631, 909, 973 | B as the chain expectation but 930 for 909; D the same | equal | equal **in the twin's numbering** (every FR change is one tick later, S0.1c §10); not equal as raw numbers. The Foundry run reproduces the recomputation's 909 (float 930) |
| Vault at 1×: every arm within one 80 s tick (float twin only) | A 936 s, C2 432 s, B 72 s, D 72 s (run 1); E 0 s (run 2) | none | A 80 s, C2 80 s, B, D, E 0 s | — | **not reproduced** (spread 936 s). The venues' physics differ: the sketch had 12 depositor requests on this tape, the Foundry probe 100 (PREREG §8's stand-in, scaled) |

**Per predictor** (FR-LAB, run 1; L90 = summed q90 pinball loss on min(lane, 1); 3,225 labels). The rule experts
match the chain expectation to within 0.01% in L90 and 0.06 pp in coverage; the network-dependent lanes (ESN, FRZ)
and the ensemble do not, as PREREG §1.3 warned ("the recomputation uses the float brain, so the ESN-dependent values
may differ in Foundry"). Against the float twin (R-PARITY, D-9), only the ensemble is within both tolerances.

| Predictor | L90 | Coverage | vs chain expectation: L90, coverage | vs float twin: L90, coverage |
|---|---|---|---|---|
| ENS (published) | 7.1662 | 0.9008 | −0.163%, −0.06 pp | −0.057%, −0.19 pp |
| CP1 (CPg, the tuned rule) | 8.4444 | 0.8778 | +0.009%, 0.00 pp | −0.278%, −0.06 pp |
| CP2 | 7.7797 | 0.8816 | +0.007%, 0.00 pp | +0.584%, −0.09 pp |
| CP3 | 6.9082 | 0.8884 | +0.002%, +0.06 pp | +0.272%, +0.03 pp |
| ESN | 6.7534 | 0.8933 | −0.280%, −0.16 pp | −0.384%, 0.00 pp |
| LIN | 7.6552 | 0.8847 | +0.043%, −0.19 pp | +0.346%, −0.28 pp |
| FRZ (ESN-FRZ) | 7.9980 | 0.8974 | +0.475%, −0.22 pp | +0.781%, −0.28 pp |

FR-BASE's published lane equals FR-LAB's CP1 lane at every label (L90 8.4444, coverage 0.8778); FR-E's (run 2) has
the same L90 and coverage. Run 2's FR-LAB and FR-BASE score streams and tier changes equal run 1's exactly.

**The on-chain e-process against the recomputation.** `TierChanged.eMin` carries the chain's own min_j log E_j at
each tier change. The off-chain recomputation on the same store values agrees with it at all nine FR-LAB changes to
within 0.0004 in log10 E (for example 0.9195 against 0.9196 at FR 910, 1.0153 against 1.0154 at FR 944), so the
e-process rows above describe the chain's process, not a different one.

---

## 3. C2, D-4: coverage (descriptive)

C2, as pre-registered: "ENS's pooled coverage is in [0.86, 0.94] for each kind. A property of the ACI wrapper: every
predictor shares it." TAPE-TEST: ENS 0.9008, inside the band; every predictor's coverage is in §2's table (0.878 to
0.901). D-4, the chain's strata (commit word bits 184, 185):

| | M1 | M2 | L | u ≥ 0.95 at commit (n 1,738) | u < 0.95 (n 1,487) | drain ≥ 10% (n 146) |
|---|---|---|---|---|---|---|
| ENS | 0.9116 | 0.9274 | 0.8633 | 0.9494 | 0.8440 | 0.8699 |
| CP1 (FR-BASE) | 0.8977 | 0.9005 | 0.8353 | 0.9419 | 0.8030 | 0.8493 |
| ESN | 0.9005 | 0.9144 | 0.8651 | 0.9241 | 0.8574 | 0.8151 |

The research stratum (drain ≥ 25% at any of k−3..k) is **not computed** (it needs the tape's flows). The S0.1c float
twin had ENS 0.9517 at u ≥ 0.95 and 0.8453 below.

---

## 4. R-GATE, D-3: the gate on the replay

**R-GATE, as pre-registered (PREREG §1.3, §5):** "FR-LAB's tier is CALIBRATED or EARNED at ticks 347 (Aave ≥ 99%),
358 (L locks) and 367 (M2 locks) of the first full-day v1.2 Foundry run … Pass criterion: the three crunch ticks
only." **Met**: tier 1 (CALIBRATED) at FR ticks 347, 358 and 367 and at the twin's 347, 358, 367 (FR 348, 359, 368).
`reproduce.json` `tierAtRGateTicks` = [1, 1, 1] for FR-LAB and FR-BASE. The run started from the warm start's CLOSED
board (MISCALIBRATED, window coverage 0.783), as PREREG §1.3 expected.

**FR-LAB (B) open intervals** (CALIBRATED or EARNED; never a first-open tick on its own, spec §5.3):

| FR ticks (open–close) | Twin ticks | UTC | Opened (window coverage) | Closed by (window coverage) |
|---|---|---|---|---|
| 78–227 | 77–226 | 13:46–17:05 | 0.861 | MISCALIBRATED, over-coverage (0.979) |
| **334–376** | 333–375 | **19:27–20:23** | 0.904 | MISCALIBRATED (0.809) |
| 526–632 | 525–631 | 23:43–02:05 | 0.861 | NO_EVIDENCE (0.984) |
| 910–1,038 | 909–1,037 | 08:15–11:06 | 0.939 | MISCALIBRATED (0.773), from EARNED |

EARNED inside the last interval: FR 944–1,038, 09:01–11:06 UTC (§5). **FR-BASE (D):** 142–248 (15:11–17:33),
334–376 (19:27–20:23), 547–632 (00:11–02:05), 910–974 (08:15–09:41); never EARNED (den = 0 by design).

The crunch interval 19:27–20:23 UTC covers Aave's 99% (19:45) and the locks at 19:59 and 20:11. It opened as the
window coverage fell from over-coverage (closed at 17:05 with 0.979) into the band (0.904): the forecaster began to
miss, as spec §4.5 describes. D-3: open share 0.392 of the 1,083 ticks (float twin under board (b): 0.37), 8 switches
(8.0 a day); FR-BASE 0.274. Reason in force by tick, read at the last tier change (a reason change inside CLOSED emits
no event): FR-LAB OK 0.306, EVIDENCE (EARNED) 0.087, MISCALIBRATED 0.351, NO_EVIDENCE 0.257.

---

## 5. EARNED on the replay, and what it means

FR-LAB's run-1 tier changes include **944 1>2 (reason EVIDENCE)** and **1038 2>0 (MISCALIBRATED)**: CALIBRATED →
EARNED at FR tick 944 (09:01 UTC on 2026-04-19), back to CLOSED at 1,038 (11:06). At 944 the chain's min_j E_j was
about 10.4 (`eMin` log10 E 1.015, above the eOpen of 10).

**What the PREREG and the spec say EARNED is, and how it may be reported.**
- PREREG §7: the on-chain EARNED gate (PREPOSITION authority) has "≤ 0.10 false opening per instance and kind (Ville)
  under the conditional null. It is not a test of total-loss superiority."
- PREREG D-5: e-process paths and EARNED status are "worded only as 'conditionally better at some times
  (anytime-valid)', never as doing better than the rule overall. Never computed on BANK or TAPE-TEST for any headline
  (S1)."
- Spec §4.3 and §11 item 4: EARNED is worded only as "conditionally better at some times (anytime-valid)", in the
  e-process of the published forecast against the tuned rule (CP1); it is never evidence that the published predictor
  has lower total loss than the tuned rule, and nothing about EARNED or PREPOSITION is said as an achievement.

So the only permitted reading: on this seen tape, by the on-chain e-process of FR-LAB's published forecast against the
tuned rule (CP1), the forecast was conditionally better at some times (anytime-valid), from FR tick 944 until the gate
closed at 1,038. TAPE-TEST, descriptive, no claim, no headline.

**Against the expectation.** Spec §5.3 expected E ≥ 10 first at twin tick 775 ("research (a), because the e-process
starts at 1"; "EARNED also needs CALIBRATED then"). The recomputation on the Foundry store values first reaches E ≥ 10
at FR tick 776 (twin 775), while FR-LAB was CLOSED (632–910). When the gate reopened at 910 the chain's E was about
8.3 (`eMin` log10 E 0.919), below 10, so EARNED waited until 944. The recomputed EARNED interval with spec §4.3's
semantics is FR 944–1,037, equal to the chain's (DECLARE-8, POST HOC: the declared field applied the hysteresis
through CLOSED ticks and read 910; §0).

**What it changed in the vault.** While EARNED, FR-LAB's 28 publishes (FR ticks 944–1,037) carried
`FLAG_PREPOSITION`, so vault B could also deallocate in that period; D never had that authority. Every B row below
includes it.

---

## 6. D-6: the vault, runs 1 and 2 (descriptive; C8 is BANK-FORWARD only)

**Run 1, as Reproduce.t.sol printed it** (Foundry replay, TAPE-TEST, run 1):

| arm | requests | first-try fails | stuck min | exit max s | idle bps | withdrawable bps | drag 1e-6/yr | ext shortfall wei*s | runs exec/noop/cooldown/failed |
|---|---|---|---|---|---|---|---|---|---|
| A (Equalize) | 100 | 3 | 15 | 432 | 603 | 914 | 0 | 915501e18 | 19/46/0/0 |
| C2 (STATIC) | 100 | 1 | 7 | 432 | 937 | 1238 | 1569 | 920295e18 | 45/20/0/0 |
| B (FR-LAB) | 100 | 2 | 1 | 36 | 685 | 968 | 242 | 916455e18 | 19/48/0/0 |
| D (FR-BASE) | 100 | 2 | 1 | 36 | 672 | 954 | 164 | 916509e18 | 18/49/0/0 |

verdict (pre-registered rule): B wins = false; rival arm D; stuck B 72 s, stuck rival 72 s; idle bps B 685, rival 672.

**Run 2, as printed** (Foundry replay, TAPE-TEST, run 2; E is compared only with run 2's A):

| arm | requests | first-try fails | stuck min | exit max s | idle bps | withdrawable bps | drag 1e-6/yr | ext shortfall wei*s | runs exec/noop/cooldown/failed |
|---|---|---|---|---|---|---|---|---|---|
| A (Equalize) | 100 | 3 | 15 | 432 | 603 | 914 | 0 | 915501e18 | 19/46/0/0 |
| E (FR-E trigger) | 100 | 0 | 0 | 0 | 710 | 1014 | 12 | 915154e18 | 22/44/0/0 |
| B (FR-LAB) | 100 | 2 | 1 | 36 | 685 | 968 | 242 | 916455e18 | 19/48/0/0 |
| D (FR-BASE) | 100 | 2 | 1 | 36 | 672 | 954 | 164 | 916509e18 | 18/49/0/0 |

run 2: no verdict; E is compared only with this run's A. Run 2's A, B and D rows equal run 1's in every field.

**Stuck seconds** (the `stuckMinutes` column is the floor of stuck seconds / 60): A 936, C2 432, B 72, D 72; E 0.
Every arm served all 100 requests. Externality (`externalityShortfallPeakWei`): A 28.4672 ETH, B and D 28.4672, C2
29.7289, E 28.4673; the wei·s integrals are in the tables.

**The winner rule on this one tape** (spec §8: X beats Y iff stuck(X) < stuck(Y) and idle(X) ≤ idle(Y) + 0.5 pp;
point estimates; one tape is one episode, so no CI and no sign test exist):

| X vs Y | stuck s | idle bps | stuck lower | idle within +0.5 pp | X beats Y by the rule |
|---|---|---|---|---|---|
| B vs D | 72 vs 72 | 685 vs 672 | no (tie) | yes (+0.13) | **no** |
| D vs B | 72 vs 72 | 672 vs 685 | no (tie) | yes | no |
| E vs A (run 2) | 0 vs 936 | 710 vs 603 | yes | **no (+1.07)** | **no** |
| B vs A | 72 vs 936 | 685 vs 603 | yes | no (+0.82) | no |
| D vs A | 72 vs 936 | 672 vs 603 | yes | no (+0.69) | no |
| C2 vs A | 432 vs 936 | 937 vs 603 | yes | no (+3.34) | no |
| B vs C2 | 72 vs 432 | 685 vs 937 | yes | yes (−2.52) | yes |

How to read the last row (a favourable single-tape observation, recorded as such and never as a finding, PREREG
§0): D, the tuned rule with no ensemble and TRIM only throughout, has the same 72 s, so the difference to C2 does not
come from the ensemble; the arms differ in floor (1500 against 1100 bps) and action set (C2 may deallocate toward its
floor; B could only while EARNED, §5; spec §8 "C2 against B therefore compares the action set as well as the floor's
source"). The float sketch had C2 with the least stuck time on the bank; on this tape in Foundry it had 432 s at the
most idle. None of this is C8 evidence; spec §11 item 3 applies unchanged.

---

## 7. D-1, D-2, D-10: the learners on the replay (descriptive)

**D-1, Hedge weights** (cached weights m_i of `EnsembleStep`, 1,075 steps × 3 markets; equal share 0.20): ESN mean
0.201 (p5 0.200, p95 0.202, max 0.202), LIN 0.200 (max 0.201); none above 0.3; ESN + LIN max 0.403 (equal 0.40).
Through the onset (17:00–20:15 UTC, FR ticks 224–369) ESN 0.201, LIN 0.200. S0.1c (float): ESN 0.201–0.207, LIN
0.195–0.200. The Hedge stays near an equal average, as spec §11 "On-chain learners" says.

**D-2, the network with the linear head** (DECLARE.md §4 on chain values: e = min(q_ENS, 1) − clamp01(mix over CP1..CP3
+ θ_ENS), 3,222 market-ticks; the 27 of FR ticks 1–9 are left out, their weights come from the warm start's cache):

| | Foundry replay, TAPE-TEST, run 1 | S0.1e float twin, KelpDAO |
|---|---|---|
| \|e\| median, p95, max (bp) | 1.0, 79, 215 | 0.5, 77, 210 |
| market-ticks where both values are bound (at 1 or 0) | 48.0% | 48.9% |
| median without them (DECLARE-2's post-hoc definition, post hoc) | 17 bp | 16 bp |
| signed, twin ticks 331–355, M1 / M2 median (min) | −16 (−36) / −10 (−43) bp | −16 (−34) / −9 (−39) bp |
| share \|e\| ≥ 200 bp (the material threshold) | 0.09% | — |

Before the locks the network with the linear head pulled the forecast down on M1 and M2, as in the twin. Spec §11
"What the AI changes" rule (i) applies to the KelpDAO median (about half the market-ticks are bound at 100%).

**D-10, KelpDAO-only ratios** (Foundry replay, TAPE-TEST, run 1; *KelpDAO only: one day, a shock where the fast rule
CP3 also wins; parity numbers, not a skill comparison*; joint-market 256-tick blocks, PREREG §5, with 64, 512 and
moving blocks beside):

| Ratio | Value | Fixed 256 | Fixed 64 | Fixed 512 | Moving 256 | Float twin |
|---|---|---|---|---|---|---|
| ENS/CP1 | 0.8486 | [0.789, 0.960] | [0.797, 0.919] | [0.792, 0.927] | [0.775, 0.939] | 0.847 |
| ESN/CP1 | 0.800 | [0.690, 0.946] | [0.675, 0.935] | [0.679, 0.948] | [0.615, 0.945] | 0.801 |
| CP3/CP1 | 0.818 | [0.708, 0.973] | [0.731, 0.941] | [0.550, 0.882] | [0.752, 0.963] | 0.814 |
| ESN/ESN-FRZ | 0.8444 | [0.679, 0.918] | [0.727, 0.917] | [0.683, 0.903] | [0.726, 0.917] | 0.854 |
| ESN/LIN | 0.882 | [0.701, 1.008] | [0.760, 0.994] | [0.624, 0.941] | [0.814, 1.043] | 0.889 |

CP3/CP1 is 0.818 on this day, so D-10's label ("a shock where the fast rule CP3 also wins") holds. ESN/LIN is not robust to the
block length. None of these is a claim (spec §11 item 1; PREREG §0, S9).

---

## 8. D-8: operations (run 1; run 2 equal for FR-LAB and FR-BASE)

| | FR-LAB | FR-BASE | FR-E (run 2) |
|---|---|---|---|
| publishes (all acked Stored) | 141 | 110 | 75 |
| with `FLAG_GATE_OPEN` / `FLAG_PREPOSITION` / `FLAG_WIND_DOWN` / `FLAG_KEEPER` | 117 / 28 / 4 / 0 | 82 / 0 / 4 / 0 | 0 / 0 / 0 / 0 |
| `RRPoked` / `RRPokeSkipped` (all MIN_GAP) | 3 / 19 | 4 / 10 | 7 / 47 |
| pokes or skips while CLOSED (expected 0 for MODEL and BASELINE) | 0 | 0 | 7 and 47 (TRIGGER: no gate, by design) |
| gate-open publishes while CLOSED | 0 | 0 | 0 |
| timeouts | 0 | 0 | 0 |

Every label was scored (3,225 = 1,075 × 3, none dropped). `LabelDropped(HOP_LOST)`, `LearnLost`, `PublishStalled`,
`KeeperPoked`, `rrCall` and `FlagsSet` are not among the decoded events, so they are not reported from this run.

---

## 9. The Mini rehearsal and the demo (DEMO, no claims)

`make mini` (Foundry rehearsal of the Mini, O4; `deploy/mini.json`'s topology: vaults A and B, RR-A and RR-B on the
team's shipped `watchMarkets: []`), KelpDAO ticks 250–370 from FR-LAB's state at the end of tick 249
(`reports/mini-state/initstate.json`, stateHash `0xdb813f7e…28d6`):
- FR-LAB CLOSED → CALIBRATED at source tick 342; tier after source ticks 347, 358 and 367: CALIBRATED (1/1/1).
- 12 publishes, 1 `RRPoked`, 1 `RRPokeSkipped`; no timeout, `LearnLost` or `ReactFailed`. One loop with a poke, at
  source tick 359; the run it caused was a NoOp.
- Vaults A and B came out the same in this window: 18 requests, 15 served, 3 first-try failures, 1,617 stuck seconds
  each; B ran 4 times (2 executed, 2 NoOp), A 3.
- **J6 scan, the honest row: 0 of 4** runs of vault B where TRIM need > 0 and Foresight's plan differs from the bot's
  (`reports/mini/scan.json`).
- lREACT, an **estimate** at spec §9.3's fees (not a measurement): FR-LAB 13.522 (487 reactions), RR-A 0.312 (27),
  RR-B 0.325 (28), total 14.159.

`make demo` (same window and state; `reports/demo/demo.json`): the hero market is L (wstETH/WETH 94.5), 121 ticks; the
gate CALIBRATED 19:38–20:15 UTC; the network with the linear head moved L's published q90 by a median 28.7 bp (min
−18.9, max 48.2); the published q90 minus the tuned rule's, median 17.4 bp (−2.1 to 44.6); four runs of the Foresight
vault (three by the team's schedule, one after a Foresight poke at 20:01, a NoOp); other lenders' withdrawals on L of 8.2, 0.7,
94.0 and 39.9 ETH (the tape's mainnet Withdraw logs); 0 runs whose plans differ. The video's honest row reads
"runs of the Foresight vault: 4; runs whose plans differ: 0".

---

## 10. Deviations, limits and requests (for the orchestrator)

Nothing in the PREREG or the spec was changed. In order of weight:

1. **R-TAPE and R-PARITY missed** on the Foundry run (§2). Per PREREG §9 they are published as missed, beside the
   declared and post-hoc parity results; nothing is re-tuned.
2. **ENS/ENS-FRZ is not computed** (C1's ratio on TAPE-TEST; R-TAPE says "the Foundry run reports it against the
   float 0.955"). It needs `ensfrz.py` (frozen Hedge weights from the committed InitState, LIN-FRZ from the committed
   words; spec §3.6), declared in its own addendum before it runs. Request: decide whether P6 writes it now or the
   results keep "not computed". `reproduce.json`'s `lossRatioEnsOverFrzX1e4` (0.8960) must never be quoted as
   ENS/ENS-FRZ: it is ENS over the frozen network.
3. **W5 on `make reproduce` is not computed** (run plans need vault snapshots; material-publish flips need a port of
   the chain's publish rule). PREREG D-5/W5 list `make reproduce` as a venue.
4. **Post hoc (DECLARE-8):** one output field (the recomputed EARNED interval) was corrected after the declared
   output was seen; the declared output is kept. DECLARE-7's text says "about 15:55 UTC"; the record's 15:52:33 UTC
   is the authoritative time (before the scorer ran at 15:52:40).
5. **Tick numbering.** Reproduce.t.sol reads R-GATE at FR ticks 347/358/367, which are the twin's 346/357/366; the
   spec's ticks (twin numbering, spec §5.1) are FR 348/359/368. Both are CALIBRATED here, so R-GATE's outcome does
   not depend on it; any later reading of R-GATE should name its numbering.
6. **Spec §11 "Gate on the replay" may now be used** (R-GATE passed), with the Foundry label: open 19:27–20:23 UTC,
   always with the bank onset rate (41.5% against 63%, S0.1e).
7. **Vault rows need their context wherever quoted:** E's 0 stuck seconds came with +1.07 pp idle (no win by the
   rule) and is the ungated trigger; B had PREPOSITION authority while EARNED (28 publishes, FR 944–1,037), which D
   never has; B against C2 meets the rule on this one tape but D has the same stuck time (§6). Spec §11 item 3 forbids
   reading any of these as protection.
8. **EARNED** (FR 944–1,038) is reported only in spec §4.3's words (§5); never as an achievement (spec §11 item 4).
