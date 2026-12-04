# The gate, in plain words

**Status, 2026-12-04:** the v1.2 design (spec v1.2 §4). The v1.2 reactive contract ran on chain once, in the Mini (On-chain
replay, 2026-12-03: a REPLAY of the KelpDAO crunch on Lasna and Base Sepolia, not live; no claims; below); FR-MAIN,
the mainnet shadow, is ready to deploy; not live yet. The research results
below are from the float research twin on data that earlier studies had already seen (S0.1c, S0.1e; the bank crunch
speeds are S0.1's and the floor result S0.1d's), except the fixed-point paragraph, which is our Python recomputation of
the chain's arithmetic (S0.1e §9, and §14 and §16, each with its own label). Every result carries its study label; the
thresholds are spec §4.4's values, and one coverage sequence is red-team analysis (spec §4.5), marked where it appears.
This page replaces the pitch's `ReferenceGate`; the normative text is [`docs/spec-v1.2.md`](spec-v1.2.md) §4.1–§4.5, and
the Solidity is `evaluateV12` and `closeBlockV12` in
[`src/reactive/lib/ForesightScore.sol`](../src/reactive/lib/ForesightScore.sol). At `f4baa35` the v1.2 Foundry suites
pass (Foundry: `forge test`, default profile, 556 passed with 3 skipped that need an environment variable; the reactive
profile 286 of 286), among them the gate's tests (`test/reactive/TierRule.t.sol`, `GateTiming.t.sol`), the closed-gate
tests (`test/reactive/ClosedGatePoke.t.sol`) and the full loop on v1.2 (`test/e2e/FullLoop.t.sol`). The TypeScript twin
reproduces the warm start's hashes; its publish path is not covered yet (spec §10).

## In one paragraph

The forecast may act on a vault only while it holds a **license**: over its most recent 512 scored outcomes, the
share that fell at or under the published 90% forecast (its *coverage*) must sit in a band around 90%, with enough
outcomes, a market that is moving at all, and no data-integrity problem. The license is **revocable**: it closes as
soon as coverage leaves a wider band, and a closed gate never pokes. It is **not evidence of skill**: every predictor
wrapped in a conformal correction passes it, the tuned rule's own gate agrees with ours 84–90% of the time, and it
mostly tracks the market regime (S0.1e). It **gives no warning**: across 398 bank crunches it was open at the onset
less often than on ordinary ticks (41.5% against 63%, S0.1e).

## What the gate controls

| Gate | The forecaster (FR-LAB for the ensemble, FR-BASE for the tuned rule) | The vault's run (`ForesightStrategy`) |
|---|---|---|
| **Closed** (`CLOSED`) | Keeps training and scoring; publishes nothing material; **never pokes** the team's scheduler | The team bot's plan, exactly, on the team's own schedule |
| **Open** (`CALIBRATED`) | A material change (the forecast moved by ≥ 2 pp since the last publish, or the tier changed and the gate is open after the change) is published; after a Stored or Clamped acknowledgement it pokes the team's scheduler if the gate is still open then and that scheduler is idle and past its minimum gap | TRIM: cuts the bot's allocations outside the liquidity market until the forecast withdrawable amount reaches the floor; after every run the vault is at least as liquid as the team's bot would have left it from the same state |
| **Downgrade** (open → closed) | Publishes a wind-down: the last forecast stays in force, TRIM only, until its TTL. The wind-down is not material and never pokes, and the acknowledgement of a material publish that arrives after the gate closed pokes nothing | TRIM only until the TTL, then the bot's plan |
| `EARNED` (a second tier) | Needs `CALIBRATED` plus an anytime-valid e-process of the published forecast against the tuned rule at 10. Falling back from `EARNED` to `CALIBRATED` keeps the gate open: its wind-down publish is material and may poke | May also add capped deallocations (PREPOSITION). Measured against the tuned rule, it means only "conditionally better at some times"; it is never evidence that the forecast beats that rule (spec D33) |

A trigger-only instance (arm E, Foundry only) has no gate: it pokes on every material change, at any tier. It is the
control for "reacting alone".

## Pseudo-code

The tick is 80 s; the horizon H is 8 ticks (10.7 minutes). Each tick matures the forecasts made H ticks ago into
labels (one per market), scores them, then evaluates the gate on the scoreboard of the current kind (a replay of a
seen tape, the Mini or the mainnet record each keep their own).

```text
// Rolled at every completed block of 64 labels (all markets pooled):
window      = the last 8 completed blocks              // 512 labels
coverage    = covered(window) / labels(window)         // of the PUBLISHED forecast (FR-BASE: the tuned rule)
moving      = tunedRuleLoss(window) / labels(window) >= 0.0005    // a loss floor: a flat market proves nothing
inOpenBand  = 0.86 <= coverage <= 0.94
inStayBand  = 0.83 <= coverage <= 0.97

// At every scored tick T:
if T < holdUntil or dropped > 10% of (labels + dropped):        // a data-integrity strike holds it 32 ticks
    tier = CLOSED; reason = INTEGRITY
elif blocksDone < 8 or labels < 100 * H or not moving:            // 800 labels at H = 8
    tier = CLOSED; reason = NO_EVIDENCE
elif not (inOpenBand if tier == CLOSED else inStayBand):          // hysteresis: open narrow, stay wide
    tier = CLOSED; reason = MISCALIBRATED
else:
    tier = CALIBRATED (or EARNED, see above); reason = OK

// Publish (ensemble and tuned-rule instances alike). q90 is the forecast capped at 100% (spec D43, D44).
if tierChanged:
    publish(q90, tier)              // a tier change always publishes; a downgrade's publish is the wind-down:
                                    // the last q90 stays in force, TRIM only, until its TTL
elif tier >= CALIBRATED and |q90 - lastPublished| >= 2 pp:
    publish(q90, tier)              // a forecast move
material = (a tier change or a forecast move) and tier >= CALIBRATED at the send
// (Heartbeat and status publishes keep the store fresh; they are not material and never poke. A downgrade to
// CLOSED is sent with the tier already CLOSED, so its wind-down is not material; nor is a resend after the gate closed.)

// Poke: only on the ack of a material publish, and only while tier >= CALIBRATED when the ack arrives.
on a Stored or Clamped ack of a material publish:
    if tier < CALIBRATED: nothing                                 // the gate closed meanwhile: no poke, no RRPokeSkipped
    elif teamScheduler.idle and teamScheduler.minGapPassed: poke(teamScheduler)
    else: emit RRPokeSkipped(reason)                              // the team scheduler's own minimum gap is never overridden
// A closed gate never pokes. EARNED -> CALIBRATED keeps the gate open: that wind-down is material and may poke.
```

Every tier change emits `TierChanged(from, to, reason, ratio, coverage, e)` and publishes; a downgrade's publish is the
wind-down. The ratio of the published forecast's loss to the tuned rule's is reported there and plays no part in the
gate.

## What it is, and what it is not (spec §4.5)

- **A license, not evidence of skill.** Every predictor with a conformal correction is calibrated by construction
  (S0.1c §5: coverage 0.903–0.905 on every out-of-sample set).
- **A weak test.** Window coverage over 512 labels has a 5th–95th percentile range of 0.80–0.98 even for a calibrated
  forecaster (S0.1c §7a).
- **It flaps.** It switches 4–8 times a day on every set; on KelpDAO with July's coverage window carried it switches
  8.0 times a day and is open 37% of the tape (S0.1c §7a, S0.1e §5). The team scheduler's own minimum gap throttles
  the runs that follow.
- **It mostly tracks the market regime.** The 512-label window coverage varies 7–47 times more than a binomial would
  (bank-clean ×13, July holdout ×24, KelpDAO ×38). A calibrated stream with independent misses and the holdout's label
  counts would be open 96% of the time with 0.14 switches a day; ours was open 64% with 5.0. The ensemble's gate and
  the tuned rule's agree 84–90% of the time (S0.1e §5). "License" is therefore close to "the market is in a regime the
  window has seen".
- **It does not open ahead of crunches.** Across 398 bank-clean crunch onsets, the ensemble's gate was open at the
  onset 41.5% of the time (week-block CI 35.9% to 47.4%) and 40.9% in the hour before, against 63.0% over the same
  episodes; the tuned rule's gate 47.5%. 26% of onsets fell while coverage was above 0.94, which keeps a closed gate
  shut (S0.1e §5). On KelpDAO it opens because coverage falls from calm over-coverage into the band as the forecaster
  starts to miss (window coverage 0.957, 0.912, 0.863, 0.814 over the onset; spec §4.5, red-team analysis), and it
  closes as misses pile up. The thresholds were set knowing KelpDAO's timeline.
- **It buys no lead time.** H = 8 ticks (10.7 minutes) is shorter than the team's 12-minute minimum gap, so at most one
  run follows a forecast, and only if the team's scheduler has not just run; 633 of 701 bank crunches go from below
  95% to at least 99% utilization inside one gap (S0.1). The forecast's only role in a run is how much the run holds
  back, and the floor study found no gain from that over current utilization (S0.1d).

## On the KelpDAO replay (in Foundry, where the replay check R-GATE was met, and in the float twin)

Times are UTC on 2026-04-18 (after midnight, 2026-04-19). Aave's WETH market reached 99% at 19:45:23; two Morpho
markets locked at 19:59 and 20:11.

**In Foundry** (the first full-day v1.2 replay, `make reproduce` at `0318e8b`, run 1; seen data, no claims), the
pre-registered check R-GATE was met: the ensemble's gate was CALIBRATED at all three moments. On the KelpDAO replay
the gate was open from 19:27 to 20:23 UTC, covering Aave's 99% at 19:45 and the locks at 19:59 and 20:11. It opened
because the forecaster began to miss, and it is a revocable license: across 398 bank crunches it was open at the onset
41.5% of the time, less than on ordinary ticks (63%; S0.1e §5).

| Gate (Foundry replay, run 1, `0318e8b`) | Open intervals over the day | Open at all three moments | Share of the tape open |
|---|---|---|---|
| The ensemble, July's coverage window carried | 13:46–17:05, 19:27–20:23, 23:43–02:05 and 08:15–11:06 | yes | 0.392 |
| The tuned rule, July's coverage window carried | 15:11–17:33, 19:27–20:23, 00:11–02:05 and 08:15–09:41 | yes | 0.274 |

Inside the ensemble's last interval, from 09:01 to 11:06, its gate held the second tier: in the on-chain e-process
against the tuned rule, the published forecast was conditionally better at some times (anytime-valid). That is no
skill result, and the tuned rule's gate never has that tier. Every interval, with its reason:
[`docs/research/RESULTS-v1.2.md`](research/RESULTS-v1.2.md) §4, §5.

**On chain, in the Mini** (On-chain replay, 2026-12-03: the crunch window, 17:35–20:16 UTC, replayed in real time on
Lasna and Base Sepolia from the ensemble's state after the day's earlier ticks; a REPLAY, not live; no claims). The
gate opened (CLOSED → CALIBRATED, Lasna block 9,883,180, 21:17:11 UTC; window coverage 0.879) at 19:38 UTC in tape
time, the same tape tick as in the Foundry rehearsal of that window (`make mini`), and stayed open to the window's end
at 20:16, covering Aave's 99% at 19:45 and the locks at 19:59 and 20:11; it was the run's only tier change. It is a
revocable license: across 398 bank crunches it was open at the onset 41.5% of the time, less than on ordinary ticks
(63%; S0.1e §5). With the gate open, three material publishes were acknowledged, and each time the poke was held back
because the team's scheduler had run within its minimum gap (`SKIP_MIN_GAP`), so no poke reached it: Foresight never
overrides the team scheduler's own minimum gap. A poke can make the team's strategy run sooner than its own schedule
would, at most once per its minimum gap and only while the gate is open. Vault B's two runs that moved funds came
before the gate opened (Lasna blocks 9,881,373 and 9,882,557), while `ForesightStrategy` passed the bot's plan through
unchanged, and vault A's runs at the same Lasna blocks moved the same 9.673 and 9.234 tWETH. A window of one seen
day: this is the mechanism working on chain, not R-GATE (a Foundry check of the full day) and not evidence for a claim
([`docs/research/RESULTS-v1.2.md`](research/RESULTS-v1.2.md) §10.5; `reports/mini-onchain.json`).

**In the float twin:**

| Gate (S0.1e §5) | Open intervals around the crunch | Open at all three moments | Share of the tape open |
|---|---|---|---|
| The ensemble, July's coverage window carried (disclosed) | 13:45–17:03 and 19:26–20:22 | yes | 0.37 |
| The tuned rule, July's coverage window carried | 15:10–17:31 and 19:26–20:22 | yes | 0.27 |
| The ensemble, fresh board | 19:18–20:15 | yes | 0.24 |

These intervals describe the replay; they are not a claim. Across 398 bank crunches the same gate was open at the
onset 41.5% of the time, less than on ordinary ticks (63%). "Fresh board" means the gate starts with no carried
history.

**Fixed point.** Our Python recomputation of the chain's arithmetic as first specified (S0.1e (chain-semantics
recomputation, spec D24, seen data, descriptive), §9) kept the crunch window: the ensemble's gate is open at all three
moments and the same through tick 375, and differs after it. That check missed its other tolerances: the ensemble's
coverage on the KelpDAO replay fell from 0.903 to 0.833. After seeing this we changed the design, post hoc and
disclosed (spec D43 and D44): a forecast may exceed 100% inside the chain, which scores and publishes it capped at
100%. Rerun post hoc under that design, the check missed its tolerances again (S0.1e (chain-semantics recomputation,
spec D43+D44, seen data, descriptive; POST HOC), §14, §16): coverage 0.901 against 0.903 in float, within its 0.2 pp
tolerance, but the ensemble's L90 is +0.22% on july-train and +0.11% on KelpDAO against a 0.1% tolerance, and its
e-process path is off by up to 0.27 in log10 E against a 0.05 tolerance. In the same post-hoc rerun the crunch window
held: the ensemble's gate is open at all three moments with either board, and its intervals equal the float twin's
except one reopening late in the tape at tick 909 instead of 930, with July's coverage window carried. Nothing was
re-tuned. In Foundry (`0318e8b`, above) the chain's own fixed-point gate opened and closed at the same ticks as that
post-hoc rerun, 909 included, counted in the twin's numbering (the chain numbers its ticks one higher); R-GATE, which
asks only for the three crunch moments, was met; the same run missed D-9's other tolerances again (R-TAPE and R-PARITY, published as missed:
[`docs/research/RESULTS-v1.2.md`](research/RESULTS-v1.2.md) §2). Nothing was tuned.

## Thresholds (`TierParams` v1.2, identical for every instance; spec §4.4)

| Field | Value | Meaning |
|---|---|---|
| `covOpenLo`, `covOpenHi` | 0.86, 0.94 | coverage band to open |
| `covCloseLo`, `covCloseHi` | 0.83, 0.97 | coverage band to stay open |
| `minLabelsPerH` | 100 | label floor: 800 labels at H = 8 |
| `lossMin` | 0.0005 per label | the tuned rule's mean pinball loss in the window must reach this |
| `dropMaxBps` | 1000 | at most 10% of labels dropped |
| `holdTicks` | 32 | ticks the gate stays closed after an integrity strike |
| `eOpen`, `eClose` | ln 10, ln 5 | the second tier's e-process thresholds |

After `lockConfig()` nobody can change these or open the gate by hand; every earlier change is a public event
(`TierParamsSet`).
