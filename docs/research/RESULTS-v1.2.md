# Foresight v1.2: results against the frozen pre-registration (step 5, TAPE-TEST and DEMO)

**Date:** 2026-12-03; §10 (the Mini on chain) added 2026-12-04, and §1, §10 and §11 revised the same day after the
phase J verification (spec §11's label for the Mini, the cross-bit wording, "post hoc" in each clock-replay sentence).
**Package:** build plan v1.2, P6. **Scores:** the
step-5 outputs of `0318e8b` against `docs/PREREG.v1.2.md`, frozen at F1 (`eedcf1e`; sha256
`081b3db4760c50830f7ad0add347fb38ae84c8de3fd2b7e46eb5f7c9a7ae6573`, `reports/prereg/v1.2.sha256`; code commit `e020a63`;
spec sha256 `4be588d0…9a9e`), and the Mini's on-chain run (O4, 2026-12-03). Neither the PREREG nor the spec is changed
here; anything that would need a change is listed in §11 as a request.

**What the data are.** Every Foundry number below comes from a **REPLAY in Foundry** on the real Reactive system
contract (reactive-test-lib), **not live**; the comparators beside them (the float twin, the chain-semantics
recomputation) carry their own labels. Since 2026-12-03 the Mini has also run **on chain** (§10, label **"On-chain
replay"**, spec §11's label for the Mini): FR-LAB, RR-A and RR-B on Lasna, the vaults on Base Sepolia, fed a **REPLAY
of Ethereum mainnet** (KelpDAO ticks 250–370), **not live**, DEMO, **no claims**. FR-MAIN (O5), the mainnet shadow, is
ready to deploy (the user decided to fund it); not live yet, so no number here is labelled Live.
- **TAPE-TEST** (PREREG §4, kind 3): `make reproduce`, the first full-day v1.2 KelpDAO run, from the warm start
  (`reports/warmstart/`), every instance locked under kind 3. Run 1: arms A, C2, B, D (`reports/reproduce.json`,
  `reports/reproduce/events.jsonl`). Run 2: E in slot 1 (`reports/reproduce-run2.json`, `events-run2.jsonl`; no
  verdict by design). Label on every TAPE-TEST number: **"Foundry replay, TAPE-TEST, run 1"** (or run 2).
- **DEMO** (kind 2): `make mini-state`, `make mini` (the Foundry rehearsal of the Mini, with the J6 scan) and
  `make demo`, KelpDAO ticks 250–370 (`reports/mini-state/**`, `reports/mini/**`, `reports/demo/demo.json`). **No
  claims** (PREREG §4, spec §5.5).
- **On-chain replay** (§10; the Mini, DEMO, no claims): the same window as `make mini`, run on Lasna (5318007) and
  Base Sepolia (84532), read back without a key (`reports/mini-onchain.json`, `ops/mini_loops.ts`, P5;
  `reports/mini-replay/clock.json`, P4). The registry's `onchain.*` entries and `reports/mini-onchain.json` keep the
  internal study name "On-chain, Mini (DEMO)"; it names the same run. **Foundry clock replay** (§10.8): `make
  mini-replay` (P4), a post-hoc reproduction of that run in Foundry, not pre-registered. Both DEMO: **no claims**.
- **KelpDAO is seen data.** TAPE-TEST checks the implementation; it is never evidence for a claim (PREREG §0 item 3,
  S9; spec §11 item 11). The confirmatory claim (C1) and the secondary rules wait for MAIN-FORWARD and BANK-FORWARD.

**How it was scored.** `research/v12/tape_test.py` decodes the events and re-derives every number Reproduce.t.sol
printed; its stop rules (the published-lane loss sum equal to `loss10PublishedWad`, coverage equal to `coverageBps`,
the three loss ratios, the label counts, the `covered` flags) all passed, in both runs and for FR-LAB, FR-BASE and
FR-E. It was declared in `research/v12/DECLARE-7.md` (sha256 `fc31d30a…f43d`, recorded 15:52:33 UTC) before it read
the events, and after the step-5 summaries had been seen (DECLARE-7 §0 lists what was seen). One field was corrected
post hoc (`DECLARE-8.md`, `965e0b95…c81c`; §5 below); the declared output is kept as
`research/v12/results/tape_test.declared-run1.json`. Output: `research/v12/results/tape_test.json`. Every number
quoted here is in `research/v12/prereg_numbers.json` with its source pointer and label (593 entries: 591 checked and
matching, 2 informational with `checked: false`; 0 mismatches).

**Tick numbering.** FR numbers its ticks one higher than the twin (S0.1c §10: the twin's commitment at tick 0 is FR's
at tick 1; spec §5.3 "on chain possibly one tick later"). Below, "FR tick" is the chain's and "twin tick" the
numbering the PREREG's expectations are written in (twin = FR − 1). UTC is the tape row time of the FR tick
(12:02:22 UTC + 80 s × FR tick, 2026-04-18; times after midnight are 2026-04-19).

---

## 1. The verdict list (misses first)

| Row | Outcome | Number (label: Foundry replay, TAPE-TEST, run 1 unless stated) |
|---|---|---|
| **R-TAPE** | **missed** | ENS/CP1 0.8486 against the chain expectation 0.8501 (*KelpDAO only: one day, a shock where the fast rule CP3 also wins (CP3/CP1 0.818); parity numbers, not a skill comparison*; ENS L90 −0.16%, outside D-9's ±0.1%; CP1 +0.01%); ESN/ESN-FRZ 0.8444 against 0.8508 (−0.75%, outside ±0.1%); e-process off by up to 0.07 in log10 E at the stored points (tolerance 0.05); vault "every arm within one 80 s tick" (float twin) not reproduced: arms span 936 s. Within tolerance: ENS coverage 0.9008 against 0.9014 (−0.06 pp); the e-process peak (log10 E 1.75 against 1.77, the same tick); the tier-change ticks (equal in the twin's numbering). ENS/ENS-FRZ: **not computed** |
| **R-PARITY** (D-9; the Foundry run against S0.1c's float HALLA, KelpDAO) | **missed** (the declared D24 run and the post-hoc D43+D44 rerun missed already; this is the chain itself) | ENS L90 −0.06% and coverage −0.19 pp (within); CP1 −0.28%, CP2 +0.58%, CP3 +0.27%, ESN −0.38%, LIN +0.35% and −0.28 pp, FRZ +0.78% and −0.28 pp (outside); ESN/ESN-FRZ −1.16%; e-process peak 1.75 against 1.86; B's gate change at twin tick 909 against the float's 930 |
| **O4's acceptance** (build plan §4 O4; the Mini on chain, label: On-chain replay; DEMO, no claims) | **MISSED** | FR-LAB's decoded-event trace on chain: 949 events, `0x0c7a1cbe…fe85`; the Foundry rehearsal's (`make mini`): 951 events, `0xa0246e73…fa78`. First difference: event 2, tick 1's PublishRequested (ttl 648 against 640: FR reads the Lasna clock). The clause "or every difference is explained by delivery timing" is not met as worded (the cross bit, §10.1), and no FR-LAB poke reached RR-B (0 `RRPoked`, 3 skipped by RR-B's min gap), so no publish → poke → run loop exists on chain. §10 |
| **Foundry vault verdict** (spec §8 winner rule, B against the better of C2 and D; docs/lab.md §6) | **B does not win** (`verdictBWins = false`) | B 72 s stuck, rival D 72 s: a tie, so stuck(B) < stuck(D) fails; idle 685 against 672 bps (+0.13 pp, inside the 0.5 pp allowance). Descriptive (D-6): C8 is a BANK-FORWARD rule, and its expected outcome is "no forecast arm wins" |
| C8's three questions, on TAPE-TEST (descriptive only) | reacting (E vs A): **no win** by the rule; forecasting over reacting (B vs E, within run 2): **no win** for B (72 against 0 s stuck); the ensemble over the tuned rule (B vs D): **no win** (tie) | E 0 s against A 936 s stuck, but idle 710 against 603 bps (+1.07 pp, above the 0.5 pp allowance). Within run 2 the ungated trigger E had less stuck time than B and D within the 0.5 pp idle allowance (0 against 72 s; +0.25 and +0.38 pp): on this one tape, reacting without the gate did at least as well; descriptive, one tape, not a C8 verdict (C8 is BANK-FORWARD only). Foundry replay, TAPE-TEST, run 2 |
| Every pair by the rule (spec §8; one tape, point estimates; descriptive, D-6) | B vs A **no** (+0.82 pp idle); D vs A **no** (+0.69 pp); C2 vs A **no** (+3.34 pp); E vs A **no** (+1.07 pp, run 2); B vs D **no** (tie, 72 s each); B vs C2 **meets it on this one tape** (−2.52 pp; D, with no ensemble, had the same 72 s); D vs C2 meets it on this one tape (−2.65 pp); E vs B and E vs D meet it on this one tape (run 2; +0.25 and +0.38 pp) | Every other ordered pair fails the stuck condition. E is compared only within run 2 (C2 is not in run 2). Table in §6. None of these is C8 evidence or a protection result (spec §11 item 3) |
| **R-GATE** | **met** | FR-LAB CALIBRATED at FR ticks 347, 358 and 367 (tier 1/1/1, as Reproduce.t.sol reads it), and at the twin's 347, 358 and 367 (FR 348, 359, 368): the crunch interval is FR 334–376, 19:27–20:23 UTC. FR-BASE also 1/1/1 |
| D-8 "a closed gate never pokes" (expected zero) | **met** | 0 `RRPoked` and 0 `RRPokeSkipped` of FR-LAB or FR-BASE while CLOSED; 0 gate-open publishes while CLOSED; 0 publishes with `FLAG_KEEPER`; 0 timeouts (FR-E, TRIGGER mode, pokes regardless of the tier: 7 pokes, as designed) |
| D-8 on the Mini on chain (On-chain replay) | reported | 551 Lasna reactions after the lock (FR-LAB 485, RR-A 33, RR-B 33), 0 failed; after the lock FR-LAB emitted no `LabelDropped`, `LearnLost`, `PublishStalled`, `PublishTimedOut`, `ReactFailed` or `FlagsSet`; 11 publishes, every ack Stored; 0 `RRPoked`, 3 `RRPokeSkipped` (SKIP_MIN_GAP), all while CALIBRATED; debt 0. `rrCall` emits no FR-LAB event: not decoded (§10.5) |
| C2 (descriptive precondition), kind TAPE-TEST | ENS coverage **in the band** [0.86, 0.94] | 0.9008 (2,905 of 3,225; `coverageBps` 9007 is floored; 0.901 at three decimals); every predictor in §3 |
| C1 | **not reached** | MAIN-FORWARD and BANK-FORWARD do not exist yet; on TAPE-TEST ENS/ENS-FRZ is **not computed** (no ENS-FRZ script; the float twin's 0.955 has no Foundry counterpart here) |
| C4a, C4b, C5, C7 | **not reached** | BANK-FORWARD's single look needs ≥ 30 clusters over ≥ 6 weeks (miner weekly from 2026-12-07); MAIN-FORWARD is not live |
| C6 | recorded as not met (S0.1c); forward: descriptive (D-1, D-2 below) | — |
| C9 | unchanged (twin only, S0.1e §11); no TAPE-TEST row | — |
| D-1, D-2, D-3, D-4, D-5, D-6, D-10 | reported (§3–§6) | ESN's Hedge weight mean 0.201; the network with the linear head moves the published q90 by a median 1.0 bp (p95 79, max 215); gate open share 0.392; KelpDAO-only ENS/CP1 0.8486 [0.789, 0.960] (*KelpDAO only: one day, a shock where the fast rule CP3 also wins; parity numbers, not a skill comparison*) |
| D-12 (cost) | reported: the rehearsal's estimate and one on-chain measurement (both DEMO) | the Mini's window in Foundry: FR-LAB 13.522 lREACT, RR-A 0.312, RR-B 0.325 (spec §9.3 fees; an estimate). On chain (On-chain replay): FR-LAB spent 13.2065 lREACT from the lock to the run's end, RR-A and RR-B 0.4125 each (with their Cron1000 burn from the lock to the tape's start), the Base Sepolia deployer 0.003861 ETH on 463 driver txs (§10.7). D-12's cost per day by mode (spec D40) is not measured |
| W5 on `make reproduce` | **not computed** | run plans need vault snapshots, which the events do not carry; material-publish flips need a port of the chain's publish rule (DECLARE-7 §3) |
| D-7 | not run | — |
| D-9 | see R-PARITY | — |
| D-11, D-13 | unchanged (Foundry sabotage fixture; S0.1d) | — |
| Mini rehearsal and demo | DEMO, **no claims** | the gate CALIBRATED at source ticks 347/358/367 in the Mini's window; J6 scan: **0 of 4** runs of vault B whose plan differs from the bot's (the honest row) |
| The Mini on chain (On-chain replay; §10) | DEMO, **no claims**; O4's acceptance **MISSED** (above) | 11 of 11 publish loops and 6 of 6 rebalance loops pass every check; the gate opened CLOSED → CALIBRATED at the rehearsal's source tick, 342 (Lasna 21:17:11 UTC), and was CALIBRATED at 347/358/367; vault B ran 3 times (2 Executed, 9.673 and 9.234 tWETH; 1 NoOp), each started by the team's RR (2 withdrawals, 1 Cron1000), none by a Foresight poke |

---

## 2. R-TAPE and R-PARITY in full

**R-TAPE, as pre-registered (PREREG §1.3):** "The fixed-point TAPE-TEST run reproduces the expected values within the
D-9 tolerances." The chain expectation is "S0.1e (chain-semantics recomputation, spec D43+D44, seen data,
descriptive; POST HOC)" (`parity_d43.json` `d43_hcap`); the float twin is S0.1c's. DECLARE-7 §1 fixed how each value
is judged before the events were read.

| Value (PREREG §1.3) | Foundry replay, TAPE-TEST, run 1 | Chain expectation (POST HOC) | Float twin | Tolerance (D-9) | Outcome |
|---|---|---|---|---|---|
| ENS coverage | 0.9008 (`coverageBps` 9007) | 0.9014 (−0.06 pp) | 0.9026 (−0.19 pp) | ±0.2 pp | within both |
| ENS/CP1 = ENS/CPg (*KelpDAO only: one day, a shock where the fast rule CP3 also wins (CP3/CP1 0.818); parity numbers, not a skill comparison*) | 0.8486 | 0.8501 (ratio −0.17%) | 0.8468 (+0.22%) | L90 ±0.1% per predictor | **missed**: ENS L90 7.1662 against 7.1778 (−0.16%); CP1 8.4444 against 8.4436 (+0.01%, within) |
| E-process, ENS against CP1, from E = 1 (an implementation check; PREREG D-5: never a headline on TAPE-TEST) | peak log10 E 1.75 (E ≈ 56) at twin tick 1,063 (FR 1,064); end 1.70 | peak 1.77 (E ≈ 59) at 1,063; end 1.72 | peak 1.86 (E ≈ 73) at 1,063; end 1.82 | path within 0.05 | **missed** at the stored points: twin tick 347 −0.062, 358 −0.049, 367 −0.069, 331 −0.005, peak −0.023, end −0.023; the full path is **not computed** (the expectation is stored only at these points) |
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
| B vs C2 | 72 vs 432 | 685 vs 937 | yes | yes (−2.52) | meets both conditions on this one tape (descriptive; D, with no ensemble, had the same 72 s) |
| D vs C2 | 72 vs 432 | 672 vs 937 | yes | yes (−2.65) | meets both conditions on this one tape (descriptive) |
| E vs B (run 2) | 0 vs 72 | 710 vs 685 | yes | yes (+0.25) | meets both conditions on this one tape (descriptive; the ungated trigger) |
| E vs D (run 2) | 0 vs 72 | 710 vs 672 | yes | yes (+0.38) | meets both conditions on this one tape (descriptive; the ungated trigger) |
| B vs E, D vs E (run 2) | 72 vs 0 | 685, 672 vs 710 | no | yes | no |

Every other ordered pair (A against any arm, C2 against B or D) fails the stuck condition. E is compared only within
run 2, where C2 does not run; run 2's B and D rows equal run 1's.

How to read the rows that meet the rule (favourable single-tape observations, recorded as such and never as findings,
PREREG §0). B and D against C2: D, the tuned rule with no ensemble and TRIM only throughout, has the same 72 s, so the
difference to C2 does not come from the ensemble; the arms differ in floor (1500 against 1100 bps) and action set (C2
may deallocate toward its floor; B could only while EARNED, §5; spec §8 "C2 against B therefore compares the action
set as well as the floor's source"). The float sketch had C2 with the least stuck time on the bank; on this tape in
Foundry it had 432 s at the most idle. E against B and D: within run 2 the ungated trigger E had less stuck time than
B and D within the 0.5 pp idle allowance (0 against 72 s; +0.25 and +0.38 pp): on this one tape, reacting without the
gate did at least as well; descriptive, one tape, not a C8 verdict (C8 is BANK-FORWARD only). None of this is C8
evidence; spec §11 item 3 applies unchanged.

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

The same window then ran on chain: §10.

**Hashes (PREREG §9: "the Foundry trace hash, the warm-start hashes").** Warm start (`reports/warmstart/`,
TAPE-TEST): FR-LAB stateHash `0xcb9141ae63eed4796ff8d8e362d1c11b5c1abffdffed81b038c2908ba55815ec` and modelHash
`0x207dcc9349e982d016b6e939fab54682a0639fffdcf31eb56fbae64c0a188e41`; FR-BASE stateHash
`0x6479bcedcaa876d4627668140cc20be596fdf524510b667386c550e6b13f16b7`; FR-E stateHash
`0xed715158ded94c7686b792032a780c2adfe37633d4c762bee6a25b5da0c588f7`. `ConfigLocked` (every instance): tierParams
`0x10f84ab2ea4b85b71030ff01e634a95c7ec8fbf389e37463505bd705dec3fc7c`, modelParams
`0x7e6915646be1504c47492227994820471fc148d562d947c742e68d02dff82d77`. Run 1's final weightsHash: FR-LAB
`0x3ca38c4395d4330a2d4cc354f146eccc6410cd39019033f9b257552340b12319`, FR-BASE
`0x1e42f5da3061331c258b84be84b0a911017ffaa16336f8f9df850b3045d92007` (`reports/reproduce.json`). `make reproduce`
writes no trace hash; its traces are the event files, sha256 `ecb0dd39ceceab11bc68dd32ea49c8a5fef293c4ea97e0fdd6fef6afc85d9ec6`
(`reports/reproduce/events.jsonl`, run 1) and `97154a0be9fa841b887a97005dfafce0b61b0730e22239770a11499e9169e33f`
(`events-run2.jsonl`). The Mini: the DEMO stateHash `0xdb813f7ed5d71cfd40de4d243c090c090d0fab2be36a7c6d25282319018d28d6`;
the rehearsal's FR-LAB trace hash `0xa0246e73d6fd893e6f8cf1283cc9d27affe2e0e6cfee3f84dfb1e1bb81e4fa78` (951 events)
and final weightsHash `0x6869bcaf53a34d43aac8719f6cf86c96459e2429a8624583580a40a9a1c7be32` (`reports/mini/mini.json`);
on chain, §10. The twin's matching trace hash waits for spec §10 (R12 open).

---

## 10. The Mini on chain (O4; DEMO, no claims)

**What ran.** On 2026-12-03 the Mini ran on chain: FR-LAB `0x968D886fB53D0c145C3e6512e793b0a4bb6B3471`, RR-A
`0x0245AdbEbD66DB09224E3Ff0e815D269D76b6811` (owned by RevivableLock `0x992D9E64A05CE779C8856fBf9079Ac3AdB9190CF`), RR-B
`0x5d0fC470DB288F6b997b2fa20A102000fa42e255` (owned by FR-LAB) and PreRegistry `0x0357fc8eF0342FCfA149cFab04Fe954bCB7246E0`
on Lasna (5318007); vaults A and B, the team's allocators, ForecastStore, TapeDriver
`0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583` and WithdrawProbe `0xD2e4EF1B665d81E4483b4Fc79Ac4dD615a2EAf1D` on Base
Sepolia (84532; `reports/deployments/mini-lasna.json`, `mini-base.json`). The tape is a **REPLAY of Ethereum
mainnet**: KelpDAO ticks 250–370 (mainnet blocks 24,908,279–24,909,081; 17:35–20:16 UTC on 2026-04-18), driven at 1×
by `tape/driver.ts` from 19:13 to 21:55 UTC on 2026-12-03. **It is not live.** FR-LAB is kind 2 (DEMO): **no claims**
are drawn from it (PREREG §4; spec §5.5, §11).

**Labels.** Every number in §10.1–§10.7 is **"On-chain replay"** (spec §11's label for the Mini; DEMO, no claims);
§10.8's are **"Foundry clock replay"** (`make mini-replay`, P4: a post-hoc reproduction analysis of the recorded run,
not pre-registered; it says nothing about skill, and each of its numbers says "post hoc" in its own sentence or its
table's header); the rehearsal's (`make mini`) keep §9's label. All are in `prereg_numbers.json` (`onchain.*`, whose
study name is the internal "On-chain, Mini (DEMO)"; `clockreplay.*`; `mini.*`).

**Sources, all read without a key.** `reports/mini-onchain.json` and `reports/mini-onchain-trace.jsonl` (P5,
`npx tsx ops/mini_loops.ts`: Lasna blocks 9,870,745–9,887,329, Base Sepolia from 66,986,251); `reports/mini-replay/`
(P4: `clock.json`, every reaction after the lock to Lasna block 9,885,784; `summary.json` and one `compare.json` per
replay); the commit broadcasts `broadcast/Commit.s.sol/5318007/`. **How the legs are joined: never by time.** A Lasna
reaction's receipt names the log it reacted to (refChainId, refTx, refEventIndex), and its input carries the same
LogRecord; the two must agree. Each Base origin is checked against Base's own receipt. A Base callback must carry the
Lasna CallbackRequest's config byte for byte, except the first payload argument, which the network fills with FR-LAB
or RR-B.

**P6's own checks of these records** (no RPC; `prereg_numbers.py`): FR-LAB's trace hash recomputed from
`reports/mini-onchain-trace.jsonl` with `MiniRehearsal.t.sol`'s rule is `0x0c7a1cbe…fe85` (949 events), and from
`reports/mini/fr-lab-trace.jsonl` `0xa0246e73…fa78` (951 events); P4's extractor (`reports/mini-replay/onchain-trace.jsonl`)
and `reports/tmp/mini-trace/onchain.jsonl` give the same on-chain hash. O3's 12 commitments equal their source files
(12 of 12) and addresses-mini's 2 equal keccak256 of the two deployment files as they are (2 of 2).

### 10.1 Misses first

| Row | Outcome | Numbers (On-chain replay unless stated) |
|---|---|---|
| **O4's acceptance** (build plan §4 O4): FR-LAB's decoded-event trace on chain equal to the Foundry rehearsal's (`make mini`), `ConfigLocked` left out and `AckReceived` reduced to its status | **MISSED** | 949 events, trace hash `0x0c7a1cbe4a82a374228feda36ae1ac2dfaedc17d541b8f8e655c26120a3afe85` on chain; 951 events, `0xa0246e73d6fd893e6f8cf1283cc9d27affe2e0e6cfee3f84dfb1e1bb81e4fa78` in the rehearsal. First difference: event 2, tick 1's PublishRequested, ttl 648 on chain against 640 (ttl = 8 × tickSecs; tickSecs is measured from the Lasna block.timestamp, `src/reactive/lib/ForesightTick.sol:83-85`: 81 s on chain against 80 s in Foundry). Counts equal for Committed 121, Scored 339, EnsembleStep 113, TrainStep 113, TickContinue 234, TierChanged 1; the publish path differs: PublishRequested and AckReceived 11 and 11 on chain against 12 and 12, `RRPoked` 0 against 1, `RRPokeSkipped` 3 against 1, RebalanceObserved 3 against 4. The model path differs from tick 2's Committed (lane values in the last digits). Last weightsHash `0x50b52870…2ed2` on chain against `0x6869bcaf…be32` |
| O4's alternative clause: "or every difference is explained by delivery timing (lost or late hops reported)" | **not met as worded** | No hop was lost (0 failed reactions of 551; no `LabelDropped` or `LearnLost`) and P4 attributes every difference post hoc (§10.8), but the model path's first difference (tick 2) comes from FR-LAB's cross bit, read from the origin transaction hash, which the Foundry harness behind the pre-registered checks never delivers (only the clock replay, post hoc, does: §10.8): a harness-fidelity gap, not delivery timing |
| O4's "at least one full loop publish → ForecastAck → RRPoked → RebalanceProcessed" | **not on chain** | FR-LAB poked RR-B 0 times: all 3 attempts were skipped (SKIP_MIN_GAP), because RR-B had just run (§10.5). The rehearsal's one poke (source tick 359) caused a NoOp run. The full loops on chain are 11 publish loops and 6 rebalance loops started by the team's RRs (2 withdrawals and 1 Cron1000 per vault), of which FR-LAB observed vault B's 3 |
| The clock replay's Base side (Foundry clock replay; post hoc) | not reproduced | Post hoc, with every on-chain input on the Lasna side, 2 events still differ: vault B's moved amounts at ticks 68 and 84, 9.673073730062980532 and 9.234112096150235041 tWETH on chain against 9.673024007759130595 and 9.234121319249870825 in Foundry (§10.8) |

### 10.2 The pre-registration commits (O3, F2) and the lock

- **PreRegistry: 14 entries.** O3's 12, mined at Lasna blocks 9,870,370–9,870,392: index 0 is the frozen PREREG's sha256
  `0x081b3db4760c50830f7ad0add347fb38ae84c8de3fd2b7e46eb5f7c9a7ae6573`; then CONFIG ×2 (tierParams, modelParams), MODEL
  (FR-LAB's warm-start modelHash), STATE ×4 (FR-LAB, FR-BASE, FR-E TAPE-TEST and the Mini's DEMO state), TAPE ×4 (the
  KelpDAO tape hash and schedule hash, the Mini window's schedule hash `0x679c3993…a07f` at index 10 and its probe's
  schedule hash `0x614c04e5…f1e6` at index 11). Then addresses-mini's 2 (indices 12 and 13; blocks 9,876,068 and
  9,876,070). Every receipt has status 1.
- **F2's order held:** every O3 commitment was mined before FR-LAB's `lockConfig` at block 9,870,744 (17:31:59 UTC; tx
  `0xd2e8e35bdd82044ae9563b70942188d998dd0f1d8642653920902000b85a242c`). `ConfigLocked`: tierParams `0x10f84ab2…`,
  modelParams `0x7e691564…`, both equal to the CONFIG entries; FR-LAB's installed stateHash `0xdb813f7e…28d6` equals the
  Mini's STATE entry.
- **What the commits prove:** they were mined after step 5 (`0318e8b`), so they prove nothing about step 5's order;
  the PREREG was frozen in git before that run (red-team J9-20). They fix the Mini's configuration and state before its
  lock and its tape.
- **The tape hash is not a PreRegistry entry.** `0x70daa6781c3081aa61051e26b32092d78ef832e5ab35873df3909fe5aec911d5`
  is fixed by TapeOpened and attested by TapeClosed (hashMatches true); the registry holds the window's schedule hash
  (index 10) and the probe's (index 11).
- **Team bytecode:** both allocators, Equalize, RR-A and RR-B match the pin `bf6f162` on chain (immutables masked;
  `script/verify_team_bytecode.sh`, rerun read-only by `ops/team_bytecode_mini.ts` (P5, 2026-12-04); record:
  `reports/team-bytecode-mini.json`). The phase J
  verification pass built the pinned team repo standalone and compared it with `eth_getCode` at the Mini's blocks,
  immutables masked: both allocators, Equalize, RR-A and RR-B each matched. P6 did not re-run it.

### 10.3 The tape (Base Sepolia)

- `setExpectedSchedule` (19:13:08 UTC, tx `0x1d2ac912b55fe87a89bcd17746591d77f15a7bc6eb876decca4a784b6da16a57`): schedule
  hash `0x679c3993…a07f`, PreRegistry index 10.
- TapeOpened (19:13:09 UTC, tx `0x63d8d13808cb288be3ebc0c97ef42869ab0cf936730c9beeb7630dc49523752b`): tape hash
  `0x70daa678…11d5`, equal to the rehearsal's (`reports/mini/mini.json`); label "REPLAY of Ethereum mainnet
  kelpdao-t249-370, blocks 24908279-24909081. NOT LIVE."
- TapeClosed (21:54:42 UTC, tx `0x77d96fd5591eee3b1f1aea3a976ccdb969ebb8c0861e4679d648da05c40e42ba`): hashMatches true,
  679 frames, 824 logs, 122 ticks. TapeAttested in the same tx: schedule hash `0x679c3993…a07f`, scheduleMatches true.
- 801 items applied (122 ticks + 679 frames); 184 re-emitted logs, equal to the sum of the frames' nReemitted; 463
  driver txs from `setExpectedSchedule` to the close.
- The probe's schedule, sealed at 19:10:20 UTC (tx `0x5f90f22e23604778d4c3f3378d3e9e6c180cddaa4723fbb3d3bb073ee3201f9c`):
  18 withdrawals per vault, hash `0x614c04e5…f1e6`, equal to PreRegistry index 11. 36 attempts: in each of vaults A and
  B, 15 of 18 served at the first try and 3 refused (the rehearsal: 15 of 18 each).

### 10.4 The loops

- **11 of 11 publish loops and 6 of 6 rebalance loops pass every check** of `ops/mini_loops.ts` (P5, with its test
  `ops/mini_loops.test.ts`). The phase J verification pass (a separate agent in this repo, not an outside party)
  re-checked every one of these loops on chain with its own checker, which shares no code with `ops/mini_loops.ts`:
  the reaction receipts' references, the trigger inputs field by field, the Base origins, the callback configs, no
  `CallbackFailure`, epochs, ticks and the block order on each chain; 0 errors. Its checker is not committed; `npx tsx
  ops/mini_loops.ts` is the repo's way to rebuild the record.
- Publish loops (TapeTick on Base → hop A on Lasna → hop B's PublishRequested on Lasna → `setForecast` and ForecastAck on
  Base → AckReceived on Lasna), at FR ticks 1, 31, 61, 91, 93, 98, 103, 107, 110, 114, 118: 4 STATUS publishes with
  the gate closed, then 7 with it open (TIER at 93; HEARTBEAT at 98, 103, 114, 118; DELTA at 107 and 110). Every ack
  Stored. FR tick k is source tick 249 + k.
- Rebalance loops (the trigger → the RR's RebalanceRequested on Lasna → the allocator's RebalanceProcessed on Base →
  the RR's AckReceived on Lasna): 3 per vault (§10.6).
- **Latency, per chain** (block timestamps, 1 s resolution). Publish loops: 9–15 Base Sepolia blocks and 2–3 s from
  TapeTick to the callback; 2 Lasna blocks and 2–3 s from hop A to the ack (1 block from hop B's publish). Vault-flow
  runs: 7–9 Base blocks and 1–2 s from the withdrawal to the callback. Across chains, ping to ack reads 1–2 s, but
  Lasna's block timestamps run about 1 s behind Base's (a reaction can carry an earlier second than its cause), so a
  cross-chain subtraction reads low; order is checked by blocks on each chain, never by comparing timestamps across
  chains.

**The five showcase loops** (`reports/mini-onchain.json` `showcase`; B = Base Sepolia, L = Lasna; origin → reaction →
callback → ack):

1. First publish (tick 1, epoch 1, STATUS; gate closed): B `0xf27161be506f4c3e568bcc568f9b12428bacf8dcc58f692cf43931f8b9be81cd`
   → L `0x8265a2ea74ac82f0b74fc5a237195e3c5b006de255ed0195e9be0b579f7ad381` (hop A) → L
   `0x1e4d0507aa49df688fbcdfa2eaba6f344aa54b79386b315235369cc356a03abd` (publish) → B
   `0x7323aaac1ed8a4a094ac43051bc30dfb5a6807322f3b87cf4ba1f07279b4dc52` → L
   `0x601a65b262c03ff05c99d66f596d1ece055152f6f82e9872512883ee29ac5c0b`.
2. Vault B rebalance, request …929 (a probe withdrawal; Executed, 9.673 tWETH): B
   `0x42bea07330487433beb960e776df8be68690e39b607129b5a2761d6f307a7a26` → L
   `0x8a1b9f584d81e2e51bada540396579d79775eab3ebd69e43e194e9c0cd3e9c0d` → B
   `0xedb5cf9fdda575ecd522ab3d93b154965c582358893d8f94f59065eb59c38d88` → L
   `0x7b8f2c9701942f4b2d870fe5d9d5ba65ae8dd5ee18e06e86af2e511f5d31471d` (RR-B's ack); FR-LAB observed it in L
   `0x460a356b36171022bf924377a81bcc57eb0181b881104dc613330046bb7f013b`.
3. Vault B rebalance, request …930 (a probe withdrawal; Executed, 9.234 tWETH): B
   `0x62b32d02041d1fedd18cbac921ddb9e57348be90b88dfc1153b1376aabb1a551` → L
   `0x1cc711b35d464ef1dd339c5e326005a306e83f8c143abc4367d55c8d9d41b057` → B
   `0xa2e9333af2f1dcf6b6ea86e0d16f8c8c400dc96833729efa9c296aae27c79311` → L
   `0x8538d57e6f8bf3524cf979b017ece25c9217f63d9cdbe48007b2336aed1996a8`; FR-LAB observed it in L
   `0x7a932ac1d6130fe14e21cdfcf4975fd438a6724fe2e242de60a02396194cf72e`.
4. Gate-open publish (TierChanged at tick 93, epoch 5, TIER; its ack skipped the poke on RR-B's min gap): B
   `0xffd27f20f9f50e21eca43997a56459af092696242824b9c08af291cf40c592d2` → L
   `0x927f806d9a224741f6d26c2ffe507eb3c4ad25fc2443897cb97450abf701822b` → L
   `0x89beb4629257ef8b6f24ddb31691b73b762f0f6ec9691e43c975d143443cab5d` → B
   `0xa585240c53d04d1d87db3fdaa3efbdd601a7b9ca22a8655f025020faad035529` → L
   `0x2b9f620c9303737611294c6e59021a625836055fd73266a743572e2c907972b4`.
5. Material DELTA publish (tick 107, epoch 8, gate open; its ack skipped the poke): B
   `0xd5b60be0fde9e699e3e55fc569990e35fab8d29ef9891b512683148ae82c53c1` → L
   `0x579b6ec57b84335adb76e5b2eb714e08542bdc503e20a630084359dbc3edf186` → L
   `0x66cc065c9cedb8bc0927d05fe20d0ee033f50786be45e86d8ee874c8f5002370` → B
   `0x4cd281f4750613a5910e0123a8f46e128a5c4c15711619eb0e71450c177fee88` → L
   `0x8c9fd17b75f4edc51a9789a8a903383c1fd75ccd40e0a983b5b6dc47941852bc`.

### 10.5 The gate and the three skipped pokes

- **The gate opened on chain:** `TierChanged` CLOSED → CALIBRATED (reason OK) at Lasna block 9,883,180, 21:17:11 UTC
  (tx `0x89beb4629257ef8b6f24ddb31691b73b762f0f6ec9691e43c975d143443cab5d`), FR tick 93 = source tick 342 (19:38 UTC
  on 2026-04-18 in tape time), the same source tick as in the rehearsal; window coverage 0.879. `TierChanged`'s
  report-only ratio L_pub/L_ref read 0.982 (spec §4.2: it plays no part in the gate; one window of KelpDAO only, a
  shock where the fast rule CP3 also wins; not a skill comparison). It was the run's only tier change, so the gate was
  CALIBRATED after source ticks 347, 358 and 367, as in the rehearsal (DEMO: R-GATE is a TAPE-TEST row; this is not a
  second R-GATE). The same reaction published epoch 5 (TIER, GATE_OPEN).
- **The three RRPokeSkipped, all SKIP_MIN_GAP** (reason 7: the team RR had just run). RR-B's state was read the block
  before each skip, and FR's own min-gap condition holds in all three (RR-B's min gap: 665 blocks):

| Epoch (trigger) | Skip at Lasna block | RR-B's last run | Its gap ends at | Short by |
|---|---|---|---|---|
| 5 (TIER, tick 93) | 9,883,181 | 9,882,557 (request …930, a withdrawal, Executed) | 9,883,222 | 41 blocks |
| 8 (DELTA, tick 107) | 9,884,207 | 9,884,001 (request …931, Cron1000, NoOp) | 9,884,666 | 459 blocks |
| 9 (DELTA, tick 110) | 9,884,429 | 9,884,001 | 9,884,666 | 237 blocks |

- The rehearsal's one poke came at source tick 359; on chain the publish at that tick (epoch 9, FR tick 110, DELTA)
  found RR-B inside its min gap after its Cron1000 run at block 9,884,001. Post hoc, P4's clock replay, on the
  chain's blocks with the chain's Cron1000, gives the same 0 pokes and 3 skips (§10.8).
- **D-8 on chain:** 0 failed reactions of 551 (FR-LAB 485, RR-A 33, RR-B 33); after the lock FR-LAB emitted no
  `LabelDropped`, `LearnLost`, `PublishStalled`, `PublishTimedOut`, `ReactFailed` or `FlagsSet` (its 949 logs are the 10
  types counted in §10.1); 0 pokes or skips while CLOSED; debt 0; FR-LAB's cursor dropped 0 deliveries. `rrCall` emits
  no FR-LAB event and is not decoded.

### 10.6 The vaults' runs (RR-A and RR-B, the team's code)

| Run | Started by | Allocator's result | FR-LAB |
|---|---|---|---|
| RR-B request …929 (Lasna 9,881,373) | the probe's withdrawal, Base tx `0x42bea073…7a26` | Executed, moved 9.673073730062980532 tWETH | observed (RebalanceObserved) |
| RR-B request …930 (Lasna 9,882,557) | the probe's withdrawal, Base tx `0x62b32d02…a551` | Executed, moved 9.234112096150235041 tWETH | observed |
| RR-B request …931 (Lasna 9,884,001) | Cron1000 | NoOp | observed |
| RR-A requests …497, …498, …499 (the same Lasna blocks) | two withdrawals, then Cron1000 | Executed 9.67307372704699962 and 9.234112069369427634 tWETH, then NoOp | — |

Vault B ran 3 times on chain (the rehearsal: 4, one of them after Foresight's poke); no run of either vault was started
by a Foresight poke. Vaults A and B ran at the same Lasna blocks, and their moved amounts are within 3e-8 tWETH of each
other. Nothing here compares Foresight's plan with the bot's (the J6 scan is a Foundry row, §9).

### 10.7 Cost (measured; DEMO)

- **FR-LAB:** 30 lREACT at the lock, 16.7934716 at the run's end (Lasna block 9,885,245) and still at block 9,887,329:
  **13.2065 lREACT spent**, no top-ups, debt 0, for 485 reactions. The rehearsal's estimate at spec §9.3's fees was
  13.522 for 487 reactions (§9).
- **RR-A and RR-B:** 2 lREACT each at the lock; 0.4125 each spent to the run's end and 0.4379 to block 9,887,329. This
  includes their Cron1000 burn between the lock (17:31 UTC) and the tape's start (19:13 UTC); the rehearsal's estimates
  (0.312 and 0.325) cover the window only.
- **Base Sepolia:** the deployer spent 0.003861 ETH on 463 txs, equal to the summed fees of the driver txs; its nonce
  rose by exactly 463.
- One DEMO run's spend; D-12's cost per day by mode (spec D40) is not measured here.

### 10.8 Why the trace differs: P4's clock replay (Foundry clock replay; POST HOC)

**O4's pre-declared acceptance stays MISSED** (§10.1): it compared the committed rehearsal (`make mini`), and that
comparison missed. Nothing in this subsection changes that or any other verdict. Reported post hoc, as P4 found it
(`reports/mini-replay/summary.json`; `make mini-replay`): the Foundry rehearsal and four replays, each adding one
on-chain input; RR-A and RR-B start from their on-chain state at the lock. Every replay row's numbers are post hoc
(the rehearsal row is `make mini`'s, §9):

| Replay (Foundry clock replay; post hoc) | Adds | Full trace (949 on chain) | Model path (921 events) | Publish path (publishes, pokes, skips) |
|---|---|---|---|---|
| rehearsal (`make mini`) | nothing from the chain: tape time as the clock, the test library's zero tx hash, block hash and log index | 951 events; differs from event 2 (tick 1); 707 positions differ | differs from tick 2's Committed | 12, 1, 1 |
| clock | the chain's clock: every FR-LAB, RR-A and RR-B reaction at the Lasna block and timestamp of the on-chain reaction it matches; Cron1000 at the chain's blocks | 949; equal through tick 1; 642 positions differ | the rehearsal's (the clock does not enter it); weightsHash not equal | 11, 0, 3: the chain's |
| clock-origin | and the chain's origin metadata on every Base-origin record (origin block, block hash, tx hash, log index) | 948; equal through tick 67; 149 positions differ | equal through tick 114; final weightsHash equal | 11, 0, 3 |
| clock-origin-order | and FR-LAB's deliveries in the chain's order | 949; **2 events differ**: vault B's RebalanceObserved at ticks 68 and 84 | **equal, 921 of 921**; final weightsHash `0x50b52870…2ed2` equal | 11, 0, 3 |
| inputs | no tape: the chain's own delivered records at the chain's clock, FR-LAB on the Mini's flags (F_SPLIT) | **equal, 949 of 949** (`0x0c7a1cbe…fe85`) | equal | 11, 0, 3 |

**Causes, as P4 states them (post hoc).**
1. **The Lasna clock** (block.timestamp → tickSecs, `ForesightTick.sol:83-85`) enters the publish path only: the TTL
   (81 s against 80 s at tick 1: 648 against 640), the heartbeat and the wind-down. Post hoc, the clock replay shows
   that the model path does not read it.
2. **Lasna block numbers and the chain's crons** (publish timeout and latency; RR-B's min gap at the poke) give the
   chain's publish path: post hoc, the clock replay gives the chain's 11 publishes, 0 pokes and 3 skips (SKIP_MIN_GAP),
   against the rehearsal's 12, 1, 1.
3. **The model path's cause is not the clock but FR-LAB's cross bit** (`_admit`: an earlier log of the same origin tx
   touched another slot; event input lane 3). reactive-test-lib delivers tx hash 0, so no Foundry run before the
   post-hoc clock replay set it (its clock-origin, clock-origin-order and inputs replays deliver the chain's origin tx
   hash, and so set it); on chain 24 Morpho logs had cross = 1, all 24 from genuine cross-market mainnet transactions
   (the first: mainnet `0xf84dec62570f873ca37574a48d6ff7fbfaefc84b2afb9ca2866278cb47b14da8`, a Withdraw on M2 then two
   Supply on M1, Base tx `0x92e1d7acee6e59d4f2fd1423860d8e1179a4fa0244a742744b27e4a750759be4`, between ticks 1 and 2),
   so tick 2's Committed differs. FR-LAB's cursor dropped 0 on-chain deliveries.
4. **Delivery order.** Foundry executes a callback at once; on chain it lands seconds later. Twice the order differs:
   at tick 105 the chain delivered allocator B's RebalanceProcessed (Base block 67,058,312) before the driver's TapeTick
   (67,058,607), and at tick 114 an Aave update (67,062,216) before the epoch-10 ForecastAck (67,062,223); Foundry
   delivered each pair the other way round. Post hoc, with the chain's metadata in Foundry's order, FR-LAB's cursor
   drops the earlier-on-chain record (one RebalanceObserved lost; tick 115's Committed differs in the Aave lanes).
5. **The residual Base side.** Post hoc, vault B's moved amounts still differ: 9.673073730062980532 on chain against
   9.673024007759130595 tWETH in the replay (tick 68) and 9.234112096150235041 against 9.234121319249870825 (tick 84).
   At the open every Base amount is equal (vault B 50 tWETH; the clone markets' supply and borrow assets and shares),
   but the clone markets' AdaptiveCurveIrm
   rateAtTarget right after the open is 1,128,432,715 to 1,128,448,788 on chain (the open's first accrual after about
   73,580 s idle at zero utilization) against 1,267,185,639 in Foundry (10 minutes idle), and from then on the Base
   clock is Base Sepolia's wall clock and callback latency against tape time. All 30 vault flows that reached the RRs
   carry the chain's exact assets but other shares (the share price holds the accrued interest). FR-LAB only echoes
   these amounts. Not reproduced: it needs Foundry's Base side on the chain's Base clock and IRM state (deferred).

**What this shows, and what it does not.** O4's pre-declared acceptance stays MISSED: the acceptance compared the
committed rehearsal, and that comparison missed; the replay does not turn the miss into a pass. Post hoc: Foundry, fed
the chain's own delivered records at the chain's clock, reproduces FR-LAB's 949 on-chain events byte for byte (trace
hash `0x0c7a1cbe…fe85`). Post hoc, Foundry's own tape playback, once given the chain's clock, origin metadata and
delivery order, reproduces the whole model path (921 of 921 events) and the final weightsHash. This post-hoc
reproduction checks an implementation on one recorded DEMO run, not a forecast, and it says nothing about skill.
**Harness fidelity, disclosed:** every Foundry run behind the pre-registered checks (the warm start, `make reproduce`,
`make mini-state`, `make mini`) ran with the cross bit never set, and no Foundry run before the post-hoc clock replay
set it, so in those runs Foundry's model inputs differ from FR-LAB's on-chain inputs whenever a mainnet transaction
touches two tape markets. The float twin sets the feature from the mainnet transaction (`research/model.py`); whether
this gap contributes to R-TAPE's and R-PARITY's misses on the network-dependent lanes (§2) is not computed (§11).

---

## 11. Deviations, limits and requests (for the orchestrator)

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
7. **Vault rows need their context wherever quoted:** E's 0 stuck seconds came with +1.07 pp idle against A (no win
   by the rule) and is the ungated trigger; within run 2, E against B and against D meets the rule on this one tape
   (+0.25 and +0.38 pp: reacting without the gate did at least as well; descriptive, one tape, not a C8 verdict); B
   had PREPOSITION authority while EARNED (28 publishes, FR 944–1,037), which D never has; B against C2 meets the rule
   on this one tape but D has the same stuck time (§6). Spec §11 item 3 forbids reading any of these as protection.
8. **EARNED** (FR 944–1,038) is reported only in spec §4.3's words (§5); never as an achievement (spec §11 item 4).
9. **O4's acceptance is MISSED** (§10.1): the on-chain trace hash differs from the rehearsal's. Published as missed;
   nothing re-tuned, and the clock replay (§10.8, post hoc) attributes the difference without turning it into a pass.
   P6 reads the acceptance's alternative clause ("or every difference is explained by delivery timing") as not met,
   because the model path's first difference is the cross bit, not timing; and the "full loop" item as not met on chain
   (0 `RRPoked`). Request (orchestrator): confirm these two readings, or name the reading the README should use.
10. **Harness fidelity, disclosed (§10.8):** no Foundry run behind the pre-registered checks (the warm start, `make
    reproduce`, `make mini-state`, `make mini`) set FR-LAB's cross bit, and none before the post-hoc clock replay did
    (the test library delivers tx hash 0); on chain 24 Morpho logs of the Mini's window carried it. The README discloses
    it (phase J). Request (orchestrator): whether the harness should deliver the origin tx hash (P4's proposal:
    synthesize it per mainnet tx from the tape; red-team Pass 10 recommends deferring it past the submission). Not
    computed: its share of R-TAPE's and R-PARITY's misses on the network-dependent lanes (any such rerun is post hoc and
    changes no verdict).
11. **Not computed on the Mini's on-chain events** (DEMO, descriptive): D-2 (the network's effect on the published
    q90, the on-chain counterpart of `make demo`'s 28.7 bp) and W5 (PREREG D-5/W5 list the Mini as a venue). The
    events are in `reports/mini-onchain-trace.jsonl`; both would be descriptive and labelled "On-chain replay".
12. **Labels and numbers for the README, the video and the submission** (the orchestrator's decision, phase K): spec
    §11's "On-chain replay" for the Mini, with "REPLAY of Ethereum mainnet, NOT live", "no claims" and O4's miss
    first; "DEMO, no claims" may stay in explanatory text, and the registry's internal study name "On-chain, Mini
    (DEMO)" is not a judge-facing label. "Foundry clock replay" for §10.8, with "post hoc" in each sentence that gives
    one of its numbers, after O4's miss. Every number of §10 is in `prereg_numbers.json`. Never say the tape hash was
    committed in the PreRegistry (§10.2). Quote coverage on the KelpDAO run as 0.9008 (`coverageBps` 9007 is floored);
    the registry keeps 0.9007 only as the stored bps. The pitch's 0.9007: fixed by P0 (the pitch now quotes 0.9008).
    The registry now holds 593 entries (591 checked and matching, 2 informational: `fuzz.runs`, not verified, and
    `hedge.beta30.l90`, not checked here); the build plan's stale "351 entries, every one matching": fixed by P0.
