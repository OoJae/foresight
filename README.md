# Foresight

**Foresight watches the supply runs that the Reactive team's unmodified Morpho Vault V2 allocator never reacts to, and
can poke the team's own scheduler; its on-chain learner is scored against a tuned rule in public events, in a Foundry
replay of the KelpDAO day and on Lasna.** In the sketch, the arm that helped is our own strategy contract
(ForesightStrategy) in its static mode, with no forecast and no AI (lab arm C2). It had the least stuck time in our
simulations while holding 0.8 to 1.0 pp more idle cash than the team's bot, which is not a win by our pre-declared
rule (S0.1c; on the KelpDAO day in Foundry the same floor had 432 s stuck, at the most idle: one tape, descriptive).

**Site:** [oojae.github.io/foresight](https://oojae.github.io/foresight/): the Mini's on-chain loops with explorer links,
and the pre-registration page.

**Video (2:53):** [youtu.be/mzzKyTSb7Jc](https://youtu.be/mzzKyTSb7Jc)

## On chain: the Mini (On-chain replay: a REPLAY of the KelpDAO crunch, not live; no claims)

**Missed first: the Mini's trace check (O4).** Foresight's event trace on chain was to equal its Foundry rehearsal's.
It does not: 949 events on chain (trace hash `0x0c7a1cbe…fe85`) against the rehearsal's 951 (`0xa0246e73…fa78`). The
first difference is tick 1's publish, whose time-to-live is 648 s on chain against 640: Foresight measures its tick
from the Reactive chain's own clock, 81 s there and 80 in Foundry. The rest of the cause, and what a post-hoc replay
reproduces, is [below](#the-minis-trace-check-o4-missed).

**What ran** (2026-12-03; [`reports/mini-onchain.json`](reports/mini-onchain.json)). Foresight's reactive contract,
FR-LAB, ran on Lasna (the Reactive testnet) against the team's own schedulers and allocators, unmodified: vault A on
the team's bot, vault B on Foresight's strategy, both on Base Sepolia. On chain their bytecode matches the team's
pinned commit `bf6f162`, immutables masked (`script/verify_team_bytecode.sh`; its record:
[`reports/team-bytecode-mini.json`](reports/team-bytecode-mini.json)). A tape driver replayed the KelpDAO crunch window from
Ethereum mainnet (17:35–20:16 UTC on 2026-04-18) in real time, on 2026-12-03 from 19:13 to 21:55 UTC: 122 ticks and 679
frames, and at the close the tape's hash matched the one it opened with. It is a REPLAY, not live, and no claims are
drawn from it. All 11 publish loops and all 6 rebalance loops pass every check of `npx tsx ops/mini_loops.ts`
(read-only), which joins each leg to its cause by the Reactive receipt and the callback's payload, never by time.
Three of them, each from its origin to the acknowledgement:

1. **Foresight's first publish** (tick 1, the gate closed):
   - Base Sepolia, the tape's tick (`TapeTick`):
     [`0xf27161be506f4c3e568bcc568f9b12428bacf8dcc58f692cf43931f8b9be81cd`](https://sepolia.basescan.org/tx/0xf27161be506f4c3e568bcc568f9b12428bacf8dcc58f692cf43931f8b9be81cd)
   - Lasna, Foresight's reaction (`Committed`, `TickContinue`):
     [`0x8265a2ea74ac82f0b74fc5a237195e3c5b006de255ed0195e9be0b579f7ad381`](https://lasna.reactscan.net/tx/0x8265a2ea74ac82f0b74fc5a237195e3c5b006de255ed0195e9be0b579f7ad381),
     then its publish (`PublishRequested`):
     [`0x1e4d0507aa49df688fbcdfa2eaba6f344aa54b79386b315235369cc356a03abd`](https://lasna.reactscan.net/tx/0x1e4d0507aa49df688fbcdfa2eaba6f344aa54b79386b315235369cc356a03abd)
   - Base Sepolia, the callback (`setForecast`, then `ForecastAck`, Stored):
     [`0x7323aaac1ed8a4a094ac43051bc30dfb5a6807322f3b87cf4ba1f07279b4dc52`](https://sepolia.basescan.org/tx/0x7323aaac1ed8a4a094ac43051bc30dfb5a6807322f3b87cf4ba1f07279b4dc52)
   - Lasna, Foresight's ack (`AckReceived`):
     [`0x601a65b262c03ff05c99d66f596d1ece055152f6f82e9872512883ee29ac5c0b`](https://lasna.reactscan.net/tx/0x601a65b262c03ff05c99d66f596d1ece055152f6f82e9872512883ee29ac5c0b)
2. **The gate opens on chain** (tick 93; its poke held back by the team scheduler's minimum gap):
   - Base Sepolia, the tape's tick:
     [`0xffd27f20f9f50e21eca43997a56459af092696242824b9c08af291cf40c592d2`](https://sepolia.basescan.org/tx/0xffd27f20f9f50e21eca43997a56459af092696242824b9c08af291cf40c592d2)
   - Lasna, Foresight's reaction:
     [`0x927f806d9a224741f6d26c2ffe507eb3c4ad25fc2443897cb97450abf701822b`](https://lasna.reactscan.net/tx/0x927f806d9a224741f6d26c2ffe507eb3c4ad25fc2443897cb97450abf701822b),
     then `TierChanged` (CLOSED → CALIBRATED) and the publish:
     [`0x89beb4629257ef8b6f24ddb31691b73b762f0f6ec9691e43c975d143443cab5d`](https://lasna.reactscan.net/tx/0x89beb4629257ef8b6f24ddb31691b73b762f0f6ec9691e43c975d143443cab5d)
   - Base Sepolia, the callback (`ForecastAck`, Stored):
     [`0xa585240c53d04d1d87db3fdaa3efbdd601a7b9ca22a8655f025020faad035529`](https://sepolia.basescan.org/tx/0xa585240c53d04d1d87db3fdaa3efbdd601a7b9ca22a8655f025020faad035529)
   - Lasna, Foresight's ack, with `RRPokeSkipped` (the team's scheduler had run 41 blocks too recently):
     [`0x2b9f620c9303737611294c6e59021a625836055fd73266a743572e2c907972b4`](https://lasna.reactscan.net/tx/0x2b9f620c9303737611294c6e59021a625836055fd73266a743572e2c907972b4)
3. **Vault B rebalances** (the team's scheduler for vault B, on a depositor's withdrawal):
   - Base Sepolia, the withdrawal:
     [`0x42bea07330487433beb960e776df8be68690e39b607129b5a2761d6f307a7a26`](https://sepolia.basescan.org/tx/0x42bea07330487433beb960e776df8be68690e39b607129b5a2761d6f307a7a26)
   - Lasna, the team scheduler's request (`RebalanceRequested`):
     [`0x8a1b9f584d81e2e51bada540396579d79775eab3ebd69e43e194e9c0cd3e9c0d`](https://lasna.reactscan.net/tx/0x8a1b9f584d81e2e51bada540396579d79775eab3ebd69e43e194e9c0cd3e9c0d)
   - Base Sepolia, the team allocator's `RebalanceProcessed` (Executed, 9.673 tWETH moved):
     [`0xedb5cf9fdda575ecd522ab3d93b154965c582358893d8f94f59065eb59c38d88`](https://sepolia.basescan.org/tx/0xedb5cf9fdda575ecd522ab3d93b154965c582358893d8f94f59065eb59c38d88)
   - Lasna, the scheduler's ack:
     [`0x7b8f2c9701942f4b2d870fe5d9d5ba65ae8dd5ee18e06e86af2e511f5d31471d`](https://lasna.reactscan.net/tx/0x7b8f2c9701942f4b2d870fe5d9d5ba65ae8dd5ee18e06e86af2e511f5d31471d),
     and Foresight observing the run (`RebalanceObserved`):
     [`0x460a356b36171022bf924377a81bcc57eb0181b881104dc613330046bb7f013b`](https://lasna.reactscan.net/tx/0x460a356b36171022bf924377a81bcc57eb0181b881104dc613330046bb7f013b)

**The gate opened on chain, at the same tape tick as in the Foundry rehearsal.** In the Mini's window it was open
from 19:38 UTC (tape time; Lasna block 9,883,180, 21:17:11 UTC) to the window's end at 20:16, covering Aave's 99% at
19:45 and the locks at 19:59 and 20:11, with a window coverage of 0.879 when it opened. It is a revocable license:
across 398 bank crunches it was open at the onset 41.5% of the time, less than on ordinary ticks (63%; the bank rate
is the twin's, S0.1e).

**Vault B ran on the team's own triggers; Foresight's pokes were held back.** The team's scheduler for vault B (RR-B)
ran it 3 times: on two of the depositors' withdrawals (Executed, moving 9.673 and 9.234 tWETH) and on its own cron
(nothing to move); vault A, on the team's bot, ran on the same three triggers, and Foresight observed all of vault B's.
Both of vault B's runs that moved funds (requests …929 and …930, the later at Lasna block 9,882,557) came before the
gate opened at block 9,883,180, while ForesightStrategy passed the bot's plan through unchanged, and vault A's runs at
the same Lasna blocks moved the same 9.673 and 9.234 tWETH. With its gate open, Foresight's 3 material publishes were
acknowledged, and each time it held its poke back because RR-B had run within its 665-block minimum gap (41, 459 and
237 blocks short): Foresight never overrides the team scheduler's own minimum gap. A poke can make the team's strategy
run sooner than its own schedule would, at most once per its minimum gap and only while the gate is open. So no
Foresight poke reached the team's scheduler on chain; in the Foundry rehearsal one did, and the run it caused had
nothing to move.

**Latency and cost.** A publish loop took 9–15 Base Sepolia blocks (2–3 s) from the tape's tick to the callback, and 2
Lasna blocks (2–3 s) from Foresight's first reaction to its ack; Lasna's block timestamps run about 1 s behind Base's,
so order is read by blocks on each chain. From the lock to the run's end, Foresight's contract spent 13.2065 lREACT
(the rehearsal's estimate for the window: 13.522) and each team scheduler 0.4125, its cron included; the tape driver
spent 0.003861 Base Sepolia ETH over 463 transactions.

## Also on chain: two transport tests (On-chain test)

> **Transport test (On-chain test, S0.2):** our test contract, inside its own `react()`, pokes the team's unmodified
> scheduler, whose callback reaches the team's allocator. Loop 1:
> [ping, Base Sepolia](https://sepolia.basescan.org/tx/0xec16008f9ad0655fdcb57b55fe7f6fd5281c8f65e9c0b328ef32500efb20f754) → [poke and the scheduler's request, Lasna](https://lasna.reactscan.net/tx/0xc6bf1ec28b500895470afd05b019f84ca1241b38b4f7bc2f2f373917633c6476) → [the allocator's callback, Base Sepolia](https://sepolia.basescan.org/tx/0xd6a1f9a6c2555097779a87b05c4848e166f8fb02b7b5bcb045de3e8d20443d7c) → [the scheduler's ack, Lasna](https://lasna.reactscan.net/tx/0x647f959a174a713696fb82afbeeaf7a664f1ad9106dfe5ed4d766d282d13d053).
The team allocator answered `NoOp` or `Cooldown`, so no funds moved; 10 of 10 poked loops passed (pass mark: 10 of 10).

> **Transport test (On-chain test, O2):** v1.2's reactive contract splits each tick into hops, chained through its own
> `TickContinue` event, which carries a data word. On Lasna a probe contract did this on 10 cron ticks: 20 of 20
> deliveries arrived with the word intact, and each reaction burned at least the gas of the hop it stood in for
> ([probe](https://lasna.reactscan.net/address/0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3),
> [deploy](https://lasna.reactscan.net/tx/0xd939def5145f37124d76132a384405cdd76246018ca3c7f13ae5417768d312cf),
> [stop](https://lasna.reactscan.net/tx/0xd7c7f78511d1f34a9b3ee8ab265d9b28459a5f0fcbb91be4687960cab1a96ba0)). Like
> S0.2, it checks transport only.

**Status (2026-12-04).** The pre-registration is frozen (F1, `eedcf1e`). Scored against it: the KelpDAO day replayed in
Foundry with every arm (`make reproduce`) and the Mini's window rehearsed in Foundry (`make mini-state`, `make mini`,
`make demo`), all at `0318e8b`, a REPLAY, not live; their results come next, as they came out. On chain: the Mini (its
Lasna side recorded at `c4ab0b3`, its commits, wiring and lock at `b23a4e6`), run on 2026-12-03 (above), and the two
transport tests, which passed and were wound down at `2f94bf3` (S0.2's test scheduler paused and back with our deployer
key; O2's probe stopped). FR-MAIN, the mainnet shadow, is built and fork-rehearsed but not deployed for this submission,
so nothing is live. The v1.2 contracts and their Foundry suites pass at `f4baa35`, the full loop on v1.2 and the
closed-gate tests among them ([Build, test, check](#build-test-check) has the counts). The TypeScript twin reproduces
the warm start's hashes; its publish path is not covered yet. Every row below says where its result comes from. The v1.1
build and its results are kept under [Earlier configuration (v1)](#earlier-configuration-v1-2026-12-02).

## Pre-registered results: the KelpDAO day, replayed in Foundry

**By our pre-declared rule, Foresight's vault does not win: it ties the tuned-rule arm on stuck time at more idle.**
In the Foundry replay of the KelpDAO day (run 1, `0318e8b`; a REPLAY, not live), vault B (Foresight: the ensemble,
gated) and vault D (the tuned rule under the same gate) each left depositors' exits stuck for 72 s in all, B at 685
and D at 672 bps idle. The rule (spec §8) needs strictly less stuck time at no more than 0.5 pp more idle, so B does
not win. KelpDAO is a day every study had seen: this replay checks the implementation and is never evidence for a
claim. Every pre-registered row, scored against the frozen file:
[`docs/research/RESULTS-v1.2.md`](docs/research/RESULTS-v1.2.md). The verdict rules and tolerances were frozen before
the run; the scorer was declared after the run's printed summaries were seen and before it read the events
(`research/v12/DECLARE-7.md`), and one of its fields was corrected post hoc (`research/v12/DECLARE-8.md`).

The other pre-registered checks of this run, misses first (Foundry replay, run 1, `0318e8b`):

- **Missed: the fixed-point check against our recomputation of the chain's arithmetic** (PREREG R-TAPE). The
  ensemble's loss came out −0.16% from it, the network against its frozen copy −0.75% (tolerance ±0.1% each), and the
  e-process up to 0.07 off in log10 E (tolerance 0.05); coverage was within (−0.06 pp). The float twin's expectation
  (S0.1c), every arm within one 80 s tick, was not reproduced: the arms span 936 s. The ensemble against its own
  frozen copy, the ratio the confirmatory claim uses, was not computed on this run.
- **Missed: the fixed-point check against the float twin** (PREREG R-PARITY, spec D-9). The ensemble was within (loss
  −0.06%, coverage −0.19 pp), the single learners were not, and one later gate change came at twin tick 909 (08:15
  UTC on 04-19) instead of 930. Published as missed, beside the two earlier fixed-point misses in "What we found";
  nothing was re-tuned.
- **Met: the gate on the replay** (PREREG R-GATE). On the KelpDAO replay the gate was open from 19:27 to 20:23 UTC,
  covering Aave's 99% at 19:45 and the locks at 19:59 and 20:11. It opened because the forecaster began to miss, and
  it is a revocable license: across 398 bank crunches it was open at the onset 41.5% of the time, less than on
  ordinary ticks (63%; the bank rate is the twin's, S0.1e §5).
- **Met: a closed gate never pokes** (PREREG D-8). While their gates were closed, the ensemble's and the tuned rule's
  forecasters sent 0 pokes and skipped none; the ungated trigger (arm E, run 2) poked 7 times, as designed.

The vault, as the replay printed it (Foundry replay; 100 depositor requests per vault, a disclosed stand-in for the
vault's share of the mainnet lenders' withdrawals). Run 2 replaces C2 with E and gives no verdict, by design: E is
compared only with run 2's A, whose row equals run 1's.

| Arm (Foundry replay, `0318e8b`) | What runs the team's allocator | Stuck s | Idle bps | Withdrawable bps | First-try failures | Runs executed | By the rule (spec §8: less stuck time at no more than 0.5 pp more idle; one tape, descriptive) |
|---|---|---|---|---|---|---|---|
| A, run 1 | the team's bot (Equalize), never poked | 936 | 603 | 914 | 3 | 19 | —: no arm wins against it by the rule here (each holds more than 0.5 pp more idle) |
| C2, run 1 | our strategy contract's static floor, with pull-back; no forecast, no AI | 432 | 937 | 1,238 | 1 | 45 | against A: no (+3.34 pp idle) |
| B, run 1 | Foresight: the ensemble, gated (see below for its second tier) | 72 | 685 | 968 | 2 | 19 | **the verdict: no win** (against D, a tie on stuck time); against A: no (+0.82 pp idle); against C2: meets it on this one tape (−2.52 pp idle), but D, with no ensemble, had the same 72 s |
| D, run 1 | the tuned rule, under the same gate | 72 | 672 | 954 | 2 | 18 | against A: no (+0.69 pp idle); against C2: meets it on this one tape |
| E, run 2 (no verdict by design) | the team's bot poked on supply runs: no gate, no forecast | 0 | 710 | 1,014 | 0 | 22 | against A: no (+1.07 pp idle); within run 2, against B and D: meets it on this one tape (+0.25 and +0.38 pp idle) |

What each row needs beside it. E's 0 stuck seconds came at 710 against A's 603 bps idle, +1.07 pp, above the 0.5 pp
allowance: no win by the rule, and E is the ungated trigger. Within run 2, E against B and against D meets the rule on
this one tape (0 against 72 s, at +0.25 and +0.38 pp idle): on this tape, reacting without the gate did at least as
well; descriptive, one tape, not a verdict (that comparison is pre-registered only on forward bank data). B against C2
meets both of the rule's conditions on this one tape (72 against 432 s, 685 against 937 bps), but that says nothing for
the forecast: D, the tuned rule with no ensemble, had the same 72 s, and C2 differs from both in its floor and in what
it may do. C2, the arm with the least stuck time in the bank sketch (S0.1c), had 432 s here at the most idle: one seen
tape, not the bank. From 09:01 to 11:06 UTC on 2026-04-19, after the crunch, B's gate held its second tier (EARNED: in
the on-chain e-process against the tuned rule, the published forecast was conditionally better at some times
(anytime-valid); never a skill result), so in its 28 publishes then vault B could also pull liquidity back from other
markets; D's gate never has that tier. One seen tape is one episode: no interval and no sign test exist, and none of
these rows is evidence of protection.

Also on this replay (descriptive): the network's Hedge weight averaged 0.201 (equal share 0.20); the network, with the
linear head, moved the published forecast by a median 1.0 bp (p95 79, max 215), against a 2 pp threshold for acting;
about half of KelpDAO's market-ticks are locked at 100%, where the effect is 0 by clamping; without them the median is
17 bp (post hoc).

![The Mini's window of the KelpDAO crunch, replayed in Foundry: utilization, the published forecast, the gate and the vault's runs](reports/figures/hero.svg)

*The Mini's window, replayed in Foundry (`make demo`, `0318e8b`; no claims): KelpDAO 17:35–20:16 UTC on the
wstETH/WETH market the team's strategy allocates into, from the forecaster's state after the day's earlier ticks,
replayed in Foundry. Dashed: the market's actual peak utilization; solid: the published forecast; shaded: the gate
open; marks above: the vault's runs; bars below: other lenders' withdrawals. Under it: the network's marginal effect,
with the linear head, and the ensemble minus the tuned rule, in bp. Runs of the Foresight vault: 4; runs whose plans
differ from the bot's: 0.*

### The Mini's trace check (O4): missed

**Missed: the Mini's trace check** (build plan O4; On-chain replay, no claims; not one of the pre-registered verdicts).
Foresight's decoded event trace on chain was to equal the Foundry rehearsal's (`make mini`), or every difference was
to be explained by delivery timing, and the run was to show one full loop from a publish through a poke to the team
allocator's run. The traces differ (949 events and `0x0c7a1cbe…fe85` on chain, 951 and `0xa0246e73…fa78` in Foundry);
the model's path first differs for a reason that is not timing (below); and no poke reached the team's scheduler
(above). Published as missed; nothing was re-tuned ([`docs/research/RESULTS-v1.2.md`](docs/research/RESULTS-v1.2.md)
§10).

Why they differ (Foundry clock replay, `make mini-replay`: a post-hoc analysis of the recorded run, no claims):

- **The publish path follows the Reactive chain.** The publish's time-to-live comes from Lasna's clock (81 s against
  80 at tick 1), and its timeouts and the team scheduler's minimum gap from Lasna's block numbers and the scheduler's
  own cron: 11 publishes, 0 pokes and 3 held back on chain, against the rehearsal's 12, 1 and 1.
- **The model's path first differs at tick 2, because of one input:** Foresight's "cross" bit, set when an earlier
  log of the same mainnet transaction touched another market. Foundry's test library delivers every log with a zero
  transaction hash, so no Foundry run before the post-hoc clock replay set it; in the Mini's window 24 Morpho logs
  carried it on chain, all from genuine cross-market mainnet transactions.
- **Delivery order.** Foundry runs a callback at once, while on chain it lands seconds later; twice, two deliveries
  arrived in the other order.

Post hoc, Foundry, fed the chain's own delivered records at the chain's clock, reproduces FR-LAB's 949 on-chain events
byte for byte (949 of 949, trace hash `0x0c7a1cbe…fe85`). Post hoc, from its own tape playback given the chain's
clock, origin metadata and delivery order, it reproduces the whole model path (921 of 921 events) and the final
weights hash; 2 events still differ there, vault B's two moved amounts, which differ from the fifth decimal place on.
The clock replay attributes that, without reproducing it, to the clone markets' interest accrual on Base Sepolia's
clock ([`reports/mini-replay/summary.json`](reports/mini-replay/summary.json)). This reproduces an implementation; it
tests no forecast and does not turn the miss into a pass. **Harness fidelity, disclosed:** every Foundry run behind
the pre-registered checks (the warm start, `make reproduce`, `make mini-state`, `make mini`) ran with the cross bit
never set; how much this contributes to the two fixed-point misses above is not computed.

## Run it

```bash
make demo-loop
```

`make demo-loop` runs one whole loop in Foundry with no wallet, RPC or tokens (forecast → store → ack → poke of the
team's unmodified scheduler → the team's allocator → `RebalanceProcessed`) and prints the loop's event hash chain
under the header "synthetic fixture, relaxed gate: a harness check, not the Mini's configuration": a synthetic tape
with the gate relaxed so that it opens (`DemoOpenGateFixtureTest` in `test/integration/Demo.t.sol`). It needs the
submodules (`git submodule update --init --recursive`), and the first `forge build` takes several minutes (via-IR);
later runs reuse it. Then:

```bash
make test
```

`make test` runs the Solidity and TypeScript suites (after `npm ci`). `make demo` replays the KelpDAO crunch window
in Foundry from the committed state (the Mini's window; no claims) and prints the event chain and every plan
difference; `make reproduce` replays the whole KelpDAO day with every arm, the results above. Both rewrite their
committed outputs (`reports/demo/`, `reports/mini/tape.json`; `reports/reproduce*.json`, `reports/reproduce/`), so
`git diff` shows whether a rerun came out the same. Also read-only or local: `npx tsx ops/mini_loops.ts` rebuilds
every loop of the Mini from Lasna and Base Sepolia (it writes `reports/mini-onchain.json`), `npx tsx ops/loops.ts`
reads every S0.2 loop on Lasna and Base Sepolia with each transaction hash, `make mini-replay` replays the Mini's
recorded run in Foundry (post hoc; the first step reads Lasna), and `make warmstart` replays the July tuning tape in
Foundry and writes the three warm-start files (`make warmstart-check` reruns it and compares them byte for byte; what
it prints is an in-sample replay of the tuning set, not a result).

## In one minute

- **The gap.** The team's allocator never reacts to other lenders leaving its markets (D9); with its shipped config it
  reacts to the vault's own flows and a 4.8 h heartbeat.
- **The fix, with no AI.** Foresight watches those withdrawals with a self-influence guard and pokes the team's own
  scheduler, unmodified, at most once per its 12-minute minimum gap; in the v1.2 design a closed gate never pokes.
- **What the sketch showed** (S0.1c). Reacting alone did not reduce stuck time. Our strategy contract's static floor,
  with no forecast, had the least, at 1.0 pp more idle cash: not a win by our pre-declared rule.
- **What the AI changes** (S0.1c, S0.1e). The ensemble is not distinguishable from the tuned rule; in our bank
  simulation the network, with the linear head, moves the published forecast by a median 7.5 bp.
- **Cost** (estimate, spec §9.3). About 119 REACT a day on mainnet for the ensemble instance, more than twice what a
  rule-only instance would cost.

## Where each result comes from

**Live**: the mainnet instance (Reactive mainnet → Base), a shadow that steers no vault. FR-MAIN, the mainnet shadow,
is ready to deploy; not live yet. **On-chain replay**: the
KelpDAO crunch window replayed on Lasna → Base Sepolia through the team's allocator in its shipped config ("the
Mini", a short testnet replay; no claims are drawn from it). **On-chain test**: a testnet check of one mechanism with
no tape (here S0.2's transport and O2's split tick); it says nothing about protection. **Foundry**: our bytecode run
locally against the real Reactive system contract, Morpho and Vault V2. **Twin**: the offline research simulation
(float, except the fixed-point row, a Python recomputation of the chain's arithmetic labelled by its study; on data
every study had seen).

| Label | What | Status, 2026-12-04 | Check it |
|---|---|---|---|
| Live | The mainnet instance (FR-MAIN: Reactive mainnet → Base), a shadow that steers no vault | Not deployed for this submission: FR-MAIN is built and rehearsed end to end on forks (`docs/operations.md` O5) | — |
| On-chain replay | The Mini: KelpDAO, 2026-04-18 17:35–20:16 UTC, vault A (the team's bot) against vault B (Foresight), on Lasna and Base Sepolia | Ran on 2026-12-03 (a REPLAY, not live; no claims). Missed first: its trace did not equal the Foundry rehearsal's (949 against 951 events; [above](#the-minis-trace-check-o4-missed)). 11 of 11 publish loops and 6 of 6 rebalance loops pass every check; the gate opened at the rehearsal's tape tick; vault B ran 3 times on the team's own triggers, and Foresight's 3 pokes were held back by the team scheduler's minimum gap | [`reports/mini-onchain.json`](reports/mini-onchain.json), `npx tsx ops/mini_loops.ts`, [`reports/deployments/mini-lasna.json`](reports/deployments/mini-lasna.json), [`reports/deployments/mini-base.json`](reports/deployments/mini-base.json), [Addresses](#addresses) |
| On-chain test | S0.2: a reactive contract, inside its own `react()`, pokes the team's unmodified scheduler (RR); the RR's callback reaches the team's allocator on Base Sepolia | Of 11 pings, 10 of 10 poked loops closed with a passing status and 1 ping was skipped by our test poker's own min-gap gate (SpikePoker; pass mark: 10 of 10); the allocator answered "nothing to do" or "cooling down" (`NoOp`, `Cooldown`), so no funds moved (S0.2). Then wound down: the test scheduler paused and handed back to our deployer key | [`reports/s02-loops.json`](reports/s02-loops.json), `npx tsx ops/loops.ts`; loop 1 below |
| On-chain test | O2: v1.2's split tick on Lasna. A probe contract, on each cron tick, emits `TickContinue` with a data word to itself from inside `react()`; on each delivery it checks the word and burns about the gas of a hop C or a hop A reaction | Passed, then stopped: over 10 cron ticks, 20 of 20 deliveries arrived with the data word intact (0 bad), both of a tick's deliveries in one Lasna block, two blocks after the tick's Cron100 log; every reaction burned at least its hop's gas (the least burned: 183,113 against hop C's 180,000 and 293,357 against hop A's 290,000; On-chain test, O2) | [`reports/deployments/spike-o2.json`](reports/deployments/spike-o2.json); probe [`0x61C695eC…E3B55d3`](https://lasna.reactscan.net/address/0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3), [deploy](https://lasna.reactscan.net/tx/0xd939def5145f37124d76132a384405cdd76246018ca3c7f13ae5417768d312cf), [stop](https://lasna.reactscan.net/tx/0xd7c7f78511d1f34a9b3ee8ab265d9b28459a5f0fcbb91be4687960cab1a96ba0) |
| Foundry | The KelpDAO day replayed with every arm (`make reproduce`, `0318e8b`), scored against the frozen pre-registration | By our pre-declared rule Foresight's vault does not win: it ties the tuned-rule arm (72 s stuck each) at more idle (685 against 672 bps). The two fixed-point checks missed; the gate check was met (open 19:27–20:23 UTC; a revocable license: across 398 bank crunches it was open at the onset 41.5% of the time, against 63% on ordinary ticks, S0.1e) and a closed gate never poked. A replay of a seen day: no claims | [Results above](#pre-registered-results-the-kelpdao-day-replayed-in-foundry), [`docs/research/RESULTS-v1.2.md`](docs/research/RESULTS-v1.2.md), [`reports/reproduce.json`](reports/reproduce.json), [`reports/reproduce-run2.json`](reports/reproduce-run2.json) |
| Foundry | The Mini's window rehearsed (`make mini-state`, `make mini`, `make demo`, `0318e8b`): KelpDAO 17:35–20:16 UTC, vault A against vault B, from the forecaster's state after the day's earlier ticks | The gate CALIBRATED at ticks 347, 358 and 367, the crunch ticks (a revocable license: open at the onset of 41.5% of 398 bank crunches, against 63% on ordinary ticks, S0.1e); runs of the Foresight vault: 4, runs whose plans differ from the bot's: 0 (the scan's honest row). No claims | [`reports/mini/scan.json`](reports/mini/scan.json), [`reports/mini/mini.json`](reports/mini/mini.json), [`reports/demo/demo.json`](reports/demo/demo.json) |
| Foundry | The full loop: forecast → store → ack → poke of the team's scheduler → team allocator → `RebalanceProcessed` | Passes on v1.2 at `f4baa35`: the full loop (`test/e2e/FullLoop.t.sol`) and the closed-gate tests (`test/reactive/ClosedGatePoke.t.sol`: no poke at the send, at the ack or on a resend once the gate is closed), in the default suite; counts under [Build, test, check](#build-test-check) | `make demo-loop`, `forge test --match-path 'test/e2e/*'` |
| Foundry | Per run, the vault is at least as liquid as the team's bot would have left it from the same state | A fuzz property through the team's real `_shape` and `execute`, within the test's rounding allowance (`ROUNDING = 12` wei); it runs at the repo's default fuzz depth in `make test`, and no deeper run is recorded | [`docs/vault.md`](docs/vault.md) §2.3, `test/vault/ForesightDominance.t.sol` |
| Foundry | The team's contracts run unmodified | Bytecode equals the pinned submodule's own build (immutables masked); on chain, the Mini's deployment of them matches too (the On-chain replay row) | `test/integration/TeamBytecode.t.sol`, `script/verify_team_bytecode.sh`, [`reports/team-bytecode-mini.json`](reports/team-bytecode-mini.json) |
| Twin | The research results below | Done; every number carries its study | [S0.1c](docs/research/S0.1c-ensemble-report.md), [S0.1d](docs/research/S0.1d-floor-report.md), [S0.1e](docs/research/S0.1e-v12-tooling.md) |

S0.2 loop 1 (all ten are printed by `npx tsx ops/loops.ts` and recorded in
[`reports/s02-loops.json`](reports/s02-loops.json)):
- Base Sepolia, ping:
  [`0xec16008f9ad0655fdcb57b55fe7f6fd5281c8f65e9c0b328ef32500efb20f754`](https://sepolia.basescan.org/tx/0xec16008f9ad0655fdcb57b55fe7f6fd5281c8f65e9c0b328ef32500efb20f754)
- Lasna, poke and the team RR's request in the same transaction:
  [`0xc6bf1ec28b500895470afd05b019f84ca1241b38b4f7bc2f2f373917633c6476`](https://lasna.reactscan.net/tx/0xc6bf1ec28b500895470afd05b019f84ca1241b38b4f7bc2f2f373917633c6476)
- Base Sepolia, the team allocator's `RebalanceProcessed` (`NoOp`: nothing to do):
  [`0xd6a1f9a6c2555097779a87b05c4848e166f8fb02b7b5bcb045de3e8d20443d7c`](https://sepolia.basescan.org/tx/0xd6a1f9a6c2555097779a87b05c4848e166f8fb02b7b5bcb045de3e8d20443d7c)
- Lasna, the team RR's ack:
  [`0x647f959a174a713696fb82afbeeaf7a664f1ad9106dfe5ed4d766d282d13d053`](https://lasna.reactscan.net/tx/0x647f959a174a713696fb82afbeeaf7a664f1ad9106dfe5ed4d766d282d13d053)

## What we found (Twin)

The details behind "In one minute". The first two are facts about the code; every result after them names its study.

- **The gap, exactly.** The team's allocator runs at most once per 12-minute minimum gap, with a 4.8 h heartbeat (the
  team's [`deploy/example.json`](https://github.com/Reactive-Network/morpho-vault-v2-reallocation/blob/bf6f162/deploy/example.json):
  `heartbeatBlocks: 21600`, `minGapBlocks: 900`; design decision
  [D9](https://github.com/Reactive-Network/morpho-vault-v2-reallocation/blob/bf6f162/docs/architecture.md)).
- **The gate.** The forecast may act only while its recent coverage sits in a band around 90%
  ([`docs/gate.md`](docs/gate.md)). In the v1.2 design a closed gate never pokes, and once the last forecast's
  wind-down has expired at its short time-to-live, the vault runs exactly as the team designed it.
- **Depositors, in the vault sketch** (S0.1c, S0.1d, S0.1e; a rough sketch on data every study had seen; the bank sets
  and terms are defined under the table below):
  - Poking the team's rebalancing strategy (Equalize, which moves liquidity from markets below the vault's target
    utilization to markets above it) on supply runs, with no withdrawable floor, did not reduce stuck time: +199
    stuck-minutes (95% CI −76 to +501; 3 of the 8 episodes that differed favoured the poke), bank-clean 1× (S0.1c).
    Equalize moves the vault's liquidity into the market being drained.
  - A static withdrawable floor that can also pull liquidity back from other markets had the least stuck time: 47
    against the team bot's 331 stuck-minutes at 1× (paired difference −284, 95% CI −560 to −53) and 625 against 1,000
    at 5× withdrawals (−375, CI −724 to −64; less than the bot in 9 of the 10 episodes that differed, exact sign test
    p = 0.021; S0.1c). In the lab it is arm C2, our own `ForesightStrategy` in its static mode, with no forecast and no
    AI; at S0.1c's 1.0 and 0.8 pp more idle (1× and 5×) it is not a win by our pre-declared rule, which allows 0.5 pp
    of extra idle. Stuck time sits in only 2–22 of 398 tapes (at 1×: 2 for the floor, 7 for the bot), so these
    intervals are wide, and at 1× an exact sign test over the episodes that differed is not significant (6 of 7,
    p = 0.125; S0.1e §10).
  - Sizing that floor by our forecast, by the tuned rule's forecast or by current utilization showed no benefit over a
    static floor of the same idle (S0.1d).
- **The AI** (the v1.2 design; its numbers are Twin, S0.1c). Five learners train or adapt inside `react()`: three
  conformal rules, an echo-state network and a linear head. An on-chain Hedge combines them every tick and publishes
  its weights; at the rate chosen on July data it behaves as an equal average (the network's weight stayed at about
  0.20). The ensemble is calibrated and learns online, but in the twin it is not distinguishable from the tuned rule
  on the July holdout and bank-clean. It gives no warning: it looks 8 ticks of 80 s ahead (10.7 minutes), less than
  the team's 12-minute minimum gap between runs (S0.1c), and 633 of 701 bank crunches are faster than one gap (S0.1).
- **What the network changes, measured** (Twin, S0.1e: float, seen data, descriptive). "The network" here is the
  network with the linear head: the effect is the published forecast minus the same mix of the three conformal rules
  alone. In the bank twin it moves the published forecast by a median 7.5 bp (p95 49, max 418), against a 2 pp
  threshold for acting. On the KelpDAO replay the median is 0.5 bp (p95 77, max 210), low because about half of
  KelpDAO's market-ticks are locked at 100%, where the effect is 0 by clamping; without them the median is 16 bp (post
  hoc). Removing the network changes 14 of 3,206 run plans on the bank twin and 0 of 26 on the KelpDAO replay; next to
  that, 643 of 2,248 and 5 of 22 material publishes flip, counted against the last published value, which includes
  the network (144 of 2,248 against its own last value, post hoc). Before the KelpDAO locks it pulled the forecast down
  on two of the three markets (median −16 and −9 bp).
- **Cost** (estimate, spec §9.3): about 119 REACT a day on mainnet for the ensemble instance; a rule-only instance
  would cost about 51. In our bank simulation the network moves the forecast by a median 7.5 bp (S0.1e).

Loss ratios compare quantile losses; a ratio below one favours the first predictor, and a 95% CI that includes one is
a tie. Every row names its study; all are float, on data an earlier study had seen, except the fixed-point row, which
recomputes the chain's arithmetic in Python.

| Question | Answer | Numbers (95% CI) | Study |
|---|---|---|---|
| Does the network alone do better than a well-tuned conformal rule? | No: every CI includes 1 | July holdout 0.969 [0.930, 1.009], bank-clean 1.005 [0.993, 1.015], bank-causal 0.978 [0.951, 1.005] | S0.1c §3 |
| Does the ensemble? | Not distinguishable from the tuned rule on the July holdout and bank-clean | July holdout 0.985 [0.968, 1.004]; bank-clean 1.005 [0.998, 1.012] (week blocks [0.990, 1.016]) | S0.1c §3, S0.1e §2 |
| Does learning online help? | Against its own frozen copy, yes. The frozen copy is worse than the tuned rule, so online learning brings the ensemble back to the rule's level; it does not add skill over it | ensemble / frozen copy 0.943 [0.934, 0.950] on bank-clean (5.7% lower loss; week blocks [0.931, 0.953]); the network alone 0.797 | S0.1c §4, S0.1e §2 |
| Is the published forecast calibrated? | Yes, as every predictor with a conformal correction is: it is the license to act, not evidence of skill, and the license mostly tracks the market regime | coverage 0.903–0.905 on every out-of-sample set (target 0.90); the tuned rule's gate agrees with ours 84–90% of the time | S0.1c §5, S0.1e §5 |
| Does the Hedge move weight between learners? | No: at the July-tuned rate it is an equal average | network weight mean 0.201–0.207 (equal share 0.20); a faster Hedge (β = 30) went winner-take-all and was worse on July (1.015 against 0.968 × the tuned rule) | S0.1c §1, §3, §6 |
| How much does the network move the published forecast? | Little, against a 2 pp threshold for acting | median 7.5 bp (p95 49, max 418) on bank-clean; on KelpDAO 0.5 bp because half its market-ticks are clamped at 100% (16 bp without them, post hoc); run plans changed 14 of 3,206 (bank) and 0 of 26 (KelpDAO), material publishes flipped 643 of 2,248 and 5 of 22 (declared definition) | S0.1e §3, §4 |
| Is the gate open when crunches start? | Less often than otherwise: it is a revocable license, not a warning | open at 41.5% of 398 bank-crunch onsets, against 63% over the same episodes; on KelpDAO, in the float twin, open 19:26–20:22 UTC with July's coverage window carried (disclosed) and 19:18–20:15 when the gate starts with no carried history. The Foundry replay's check of the fixed-point gate (`make reproduce`) was met: its window is in the results above, with the Foundry label | S0.1e §5; Foundry replay, run 1 (`0318e8b`) |
| Does the chain's fixed-point arithmetic reproduce the float twin? | No, three times. Our first fixed-point check of the ensemble, declared against spec D24, missed its tolerances: clamping every learner's forecast at 100% made the published forecast sit just under markets locked at 100%. After seeing this we changed the design, post hoc and disclosed (spec D43 and D44): a forecast may exceed 100% inside the chain, which scores and publishes it capped at 100%. Rerun post hoc under that design, the check missed its tolerances again, while the gate's crunch window held. On the Foundry replay the chain's own arithmetic missed them a third time, and there too the gate's crunch window held | Declared (spec D24): the ensemble's coverage on the KelpDAO replay fell from 0.903 to 0.833 in our Python recomputation of the chain's arithmetic. Post hoc (spec D43+D44): coverage 0.901 against 0.903 in float, within its 0.2 pp tolerance, but the ensemble's L90 is +0.22% on july-train and +0.11% on KelpDAO against a 0.1% tolerance, and its e-process path is off by up to 0.27 in log10 E against a 0.05 tolerance. Foundry replay, run 1 (`0318e8b`): against the post-hoc recomputation, the ensemble's L90 −0.16% and its e-process off by up to 0.07 in log10 E (coverage −0.06 pp, within); against the float twin, the ensemble within (L90 −0.06%, coverage −0.19 pp), the single learners outside. Nothing was re-tuned | S0.1e §9 (chain-semantics recomputation, spec D24, seen data, descriptive); S0.1e §14, §16 and `parity_d43.json` (S0.1e (chain-semantics recomputation, spec D43+D44, seen data, descriptive; POST HOC)); Foundry replay, run 1 (`0318e8b`), [`docs/research/RESULTS-v1.2.md`](docs/research/RESULTS-v1.2.md) §2 |
| Does reacting to supply runs alone protect depositors? | No | +199 stuck-minutes [−76, +501], bank-clean 1×; 3 of the 8 episodes that differed favoured the poke | S0.1c §8, S0.1e §10 |
| How soon does our trigger run the vault after a crunch starts? (no AI) | About a minute after a market's utilization crosses 95%, usually after it has reached 99%; reacting sooner did not reduce stuck time. The trigger acts after the move; it is no forecast and no protection | median 1.3 minutes to the first run, against 61 with the team's shipped config (a figure set by the simulated depositors' own two-hourly withdrawals); in 85% of crunches the first run still came after the market reached 99%; +152 stuck-minutes against the unpoked bot, 3 of the 8 episodes that differed favoured the poke, p = 0.73. The ungated trigger, as in the lab's trigger-only arm; in the gated vaults a poke also needs an open gate, open at 41.5% of bank onsets (S0.1e §5) | S0.1e §10, §11 |
| Does a withdrawable floor? | It had the least stuck time, at an idle cost; not a win by our pre-declared rule; the intervals are wide | floor minus bot: −284 [−560, −53] stuck-minutes at 1× (47 against 331, +1.0 pp idle) and −375 [−724, −64] at 5× (625 against 1,000, +0.8 pp idle); stuck time in only 2–22 of 398 tapes; at 1× an exact sign test over the differing episodes is not significant (6 of 7, p = 0.125); the same floor without pull-back had 152 stuck-minutes at 1×. At 5× the pull-back's difference (−384, 8 of 8 differing episodes, p = 0.008) compares two static floors on seen data; it is not a forecasting result | S0.1c §8, S0.1e §10 |
| Does sizing that floor by a forecast help? | No benefit shown over a static floor of the same idle; the test had little power at 1× | with the configuration held fixed (post hoc), current utilization gave the same stuck-minutes as either forecast with 0.12–0.36 pp less idle | S0.1d |
| Does the forecast give warning? | No | horizon 8 ticks of 80 s (10.7 min); 633 of 701 bank crunches go from below 95% to at least 99% utilization faster than one 12-minute gap | S0.1c §9 (H = 8), S0.1 (crunch speeds) |

The bank: bank-v0, 702 mined stress episodes from Ethereum Morpho and Aave WETH markets. **bank-clean** keeps the 687
that do not overlap the July tuning data (398 calendar clusters; overlap-free, not causal); **bank-causal** keeps the
195 that start after it (135 clusters). Each study pre-declared its variants and verdict rules before loading its test
sets, but every set here had been seen by an earlier study; the clean test is a forward record on data no study has
seen (new bank episodes, or a Reactive mainnet record if FR-MAIN is deployed later), which has no result yet.

Terms used above, as the studies (S0.1c, S0.1e) use them. **The July holdout**: July 2025 data kept out of tuning. **A
tape**: one replayed stress episode. **Stuck-minutes**: minutes that depositors' exit requests waited unserved, summed
over requests and episodes. **1× and 5×**: the simulated depositors' withdrawals as replayed, and scaled five times. **A
material publish**: a forecast that moved by at least 2 percentage points since the last publish, or a change of the
gate; only these can lead to a poke, and in the v1.2 design only while the gate is open (the trigger-only arm E has no
gate), both when the forecast is published and when the store acknowledges it (the wind-down published as the gate
closes is not material). **Market-ticks**: one market at one 80-second tick. **The bank simulation (bank twin)**: the
research simulation run over the bank's episodes.

## Read the AI in two minutes

- The network: [`src/brain/ReferenceBrain.sol`](src/brain/ReferenceBrain.sol), the readable reference. The on-chain
  brain's six kernels match it bit for bit in the differential tests (`test/brain/Differential.t.sol`), which pass on
  the v1.2 build at `f4baa35`.
- The gate, in plain words: [`docs/gate.md`](docs/gate.md).
- The Hedge update: [`src/reactive/lib/ForesightScore.sol`](src/reactive/lib/ForesightScore.sol) (v1.2; its Foundry
  tests, `test/reactive/Hedge.t.sol` and `Score.t.sol`, pass at `f4baa35`).
- What a run holds back: our strategy contract (`ForesightStrategy`) cuts the team bot's allocations outside the
  liquidity market until a forecast-based withdrawable amount reaches a floor; after every run the vault is at least
  as liquid as the team's bot would have left it from the same state ([`docs/vault.md`](docs/vault.md) §2.2, §2.3).
- The studies: [S0.1c](docs/research/S0.1c-ensemble-report.md) (the ensemble),
  [S0.1d](docs/research/S0.1d-floor-report.md) (the forecast-sized floor), both negative where it matters, and
  [S0.1e](docs/research/S0.1e-v12-tooling.md) (the network's measured effect, the gate at crunch onsets, the
  fixed-point check, the vault sketch with our trigger, and how soon the vault runs).

<!-- claims-lint:top-end -->

---

## Who holds the key, and how is it limited?

| Key / actor | Can | Cannot |
|---|---|---|
| FR-LAB's owner | Configure FR-LAB, **including the tier gate's thresholds, the learning rates and the initial state** (`setTierParams`, `setModelParams`, `setEnsParams`, `initState`: each emits a public event) until the one-way `lockConfig()`; `rrCall` on RR-B (curator-equivalent over vault B's scheduler only); pause it | Through FR-LAB: touch vaults A, C2, D or their schedulers; move funds; change any cap; make vault B less liquid than the bot's executable plan. After `lockConfig()`: open the gate. (In the lab every role is one key: see the last row) |
| FR-LAB itself (the ensemble) | Publish clamped q90s for B's three markets (TTL ≤ 15 min); after a Stored or Clamped ack of a material publish, poke RR-B **only while its gate is open (when it publishes and when the ack arrives) and only if RR-B is idle** (no request in flight, no failures or attempts, its min gap passed); the wind-down it publishes as its gate closes never pokes | Choose amounts or markets; skip the allocator's cooldown, maxMove, reserve or headroom; pre-position liquidity unless EARNED (a second tier that, in the twin, opened on KelpDAO only after the crunch, on bank-causal after 39 days, and never on the July holdout or bank-clean, S0.1c; in the Foundry replay of the KelpDAO day it held 09:01–11:06 UTC on 04-19, after the crunch, and is only ever "conditionally better at some times (anytime-valid)") |
| `ForecastStore` owner | Allow or revoke a source (revocation = the bot plan at the next run); set `maxTtl` ≤ 1 day | Write or edit a forecast (only the callback proxy carrying an allowed rvmId) |
| RR-AC (control arms A, C2) | Nothing but the team's own triggers: it is owned by `RevivableLock`, whose only function, `revive()`, settles its debt (anyone may call it) | Be reconfigured or steered by anyone |
| The allocators' owner (curator) | Everything in the team's table (their `docs/architecture.md` 6.1) | — |
| Anyone | Move mainnet features with real, costly flows; `revive()`, `coverDebt()`. **Emit a lab vault's `Withdraw` event for free** (`withdraw(0, vault, self)` needs no token and no share), each a paid reaction of the team RR scheduling that vault: enough of them drain an RR into debt. Bounded by RR headroom, `ops/health.ts` burn-rate and debt alerts, and the revive / coverDebt runbooks | Hold lab tokens (so: supply, borrow or repay on the clone markets, or deposit); `forceDeallocate` an arm's funds (non-zero penalty on every lab vault); call `setForecast`, `poke` or `rebalance` |
| The callback proxy's owner and operators | Deliver callbacks, and therefore (they submit the rvmId word, and the owner can upgrade the proxy) write as any allowed source or trigger a run as RR-B/RR-D | Exceed what a source can do: the strategy's caps, the TTL and revocation still bind (as in the team's own trust table) |
| The lab operator key (`--account deployer`) | **Holds every lab role today**: FR-LAB and FR-BASE owner, ForecastStore owner, owner of all three allocators, curator of every vault (timelock 0), TapeDriver and PreRegistry owner; so it can change caps or strategies of A, C2, D and steer the replay | Act unseen: every admin action is an on-chain event, and "zero admin events inside the official window" is the control. Before the official window, allocator ownership and curatorship move to a separate key or multisig with a non-zero vault timelock ([`docs/operations.md`](docs/operations.md)) |

**Who can poke.** After `lockConfig` nobody can open the gate. The operator can still call `rrCall` on RR-B; any such
call in a window is a public event, reported (zero expected). To be poked, the team's RR is owned by FR; the upstream
note proposes a minimal "poker" role so that no ownership transfer is needed.

**Worst case.** Per run, the vault is at least as liquid as the team's bot would have left it from the same state. A
poke can make the team's strategy run sooner than its own schedule would, at most once per its minimum gap and only
while the gate is open; our arm E shows (in our simulation, S0.1e) that sooner runs of plain Equalize can hurt (on the
KelpDAO day in Foundry, E had 0 s stuck at +1.07 pp idle: one tape); B and D apply a 15% floor on those runs. A closed
gate never pokes. The per-run guarantee compares with the bot's run from the same state, not with the
bot's own schedule; D41's property test has not been run, so no bound beyond the per-run guarantee is claimed. A wrong
forecast can also make TRIM withhold the bot's allocations, which costs yield; the exposure ends at the forecast's TTL
or at revocation. Details: [`docs/architecture.md`](docs/architecture.md) §6 and [`docs/vault.md`](docs/vault.md) §3.

**Safety rail** (Foundry, spec D37's sabotage test). If the network breaks, the coverage gate is what stops the vault
acting on it: in a Foundry test with a broken network the gate left CALIBRATED for CLOSED after 30 ticks, and the
echo-state network's Hedge weight fell below 5% only after 162–189 ticks, depending on the market
([`reports/sabotage.json`](reports/sabotage.json); a synthetic fixture, not a tape; D37 sets no pass threshold).

## How it fits together (design; the status table above says what is deployed)

```mermaid
flowchart LR
 E["Ethereum Morpho M1, M2, L + Aave WETH"] --> FM["FR-MAIN (Reactive mainnet, shadow)"]
 FM -- setForecast --> SM["ForecastStore (Base)"] -- ForecastAck --> FM
 subgraph LAB["Lab: Lasna + Base Sepolia (REPLAY of mainnet)"]
  TD["TapeDriver: byte-identical mainnet logs + TapeTick truth"]
  FL["FR-LAB (the ensemble, gated)"]
  FB["FR-BASE (the tuned rule, same gate)"]
  FS["ForecastStore"]
  RB["RR-B (team)"]
  RD["RR-D (team)"]
  RAC["RR-AC (team), owned by RevivableLock"]
  AL["Allocators AC, B, D (team)"]
  ST["ForesightStrategy -> team Equalize"]
  V["Vaults A, C2, B, D on 4 clone triplets"]
 end
 TD --> FL & FB
 FL & FB -- setForecast --> FS -- ForecastAck --> FL & FB
 FL -- "poke, same reactive tx" --> RB
 FB -- "poke, same reactive tx" --> RD
 RAC & RB & RD -- rebalance --> AL --> V
 AL -. strategy .-> ST -. getMany .-> FS
```

Every tick runs in three hops: commit the forecast, then score and publish, then learn. Two tiers: **CALIBRATED** (the
forecast's recent coverage sits in a band around 90%, with enough labels and a minimum loss) may only TRIM; **EARNED**
(an anytime-valid e-process of the ensemble against the tuned rule reaches 10) may also PREPOSITION capped liquidity.
FR-BASE runs the identical gate on the tuned rule alone. A downgrade winds down; an expired, closed or unreadable
forecast is the bot's plan, exactly. Spec: [`docs/spec-v1.2.md`](docs/spec-v1.2.md) (over
[`docs/spec.md`](docs/spec.md) v1.1); pre-registration, frozen at F1 (`eedcf1e`, 2026-12-03): [`docs/PREREG.v1.2.md`](docs/PREREG.v1.2.md), its sha256 in
[`reports/prereg/v1.2.sha256`](reports/prereg/v1.2.sha256).

## Internal names

| Name | Meaning |
|---|---|
| the ensemble (HALLA) | a per-market Hedge over the five learners below, plus an ensemble conformal correction (ACI); the published forecast |
| the tuned rule (CPg = CP1) | the best single conformal rule tuned on July data (an offset on current utilization, ACI step 2.5·10⁻⁴) |
| CP2, CP3 (= CP\*) | the same rule at ACI steps 5·10⁻⁴ and 10⁻³ |
| ESN | the echo-state network: a 32-unit reservoir with an NLMS quantile head |
| LIN | a linear head on the same core features |
| G1 | the CALIBRATED rule: coverage band over 8 blocks, label floor and loss floor, no loss-ratio test |
| b-cov, "July coverage carried" | the warm start: FR-LAB's state after July, computed in Foundry; the July coverage board is carried, the e-process starts fresh |
| TAPE-TEST, DEMO | the kinds of a replay of a seen tape (KelpDAO) and of the Mini; neither is ever claim evidence. The README's "Foundry replay, run 1" and "run 2" results are TAPE-TEST (`make reproduce`); its rows on the Mini's window (`make mini`, `make demo`) are DEMO, and so is the Mini on chain: `docs/research/RESULTS-v1.2.md` §10 and `research/v12/prereg_numbers.json` (`onchain.*`) and `reports/mini-onchain.json` keep the internal name "On-chain, Mini (DEMO)"; RESULTS §10 and this README use spec §11's "On-chain replay"; P4's post-hoc Foundry replay of the recorded run is "Foundry clock replay" (`clockreplay.*`) |
| the Mini | the on-chain replay: KelpDAO ticks 250–370 (17:35–20:16 UTC) replayed at 1× on Lasna → Base Sepolia from FR-LAB's state at the end of tick 249, vault A (team bot) against vault B (Foresight), with the team's shipped `watchMarkets: []`; no claims. It ran on 2026-12-03 (FR tick k is source tick 249 + k; the gate opened at FR tick 93, source tick 342) |
| TRIM, PREPOSITION | what `ForesightStrategy` may do to a run: TRIM cuts the bot's allocations outside the liquidity market until the forecast withdrawable reaches the floor (needs CALIBRATED); PREPOSITION also adds capped deallocations (needs EARNED) |
| Equalize | the team's `EqualizeUtilizationsStrategy`: moves liquidity from markets below the vault's target utilization to markets above it |
| `NoOp`, `Cooldown` | `RebalanceProcessed` statuses of the team allocator: nothing to move; inside the allocator's cooldown (600 s with the team defaults) |
| FR-LAB, FR-BASE, FR-E, FR-MAIN | instances: the ensemble in the lab (arm B), the tuned rule in the lab (arm D), trigger only (arm E, Foundry), the mainnet shadow |
| Arms A, E, C2, D, B | the team bot; the bot poked on supply runs; a static floor with pull-back; the tuned rule with gated TRIM; the ensemble with gated TRIM |

## Addresses

**Base Sepolia (84532), the Mini's vault side** ([`reports/deployments/mini-base.json`](reports/deployments/mini-base.json)):

| Contract | Address |
|---|---|
| ForecastStore | `0x6961d8c49bd5cD9c1Ce8f02352bFcA638ab7ad75` |
| ForesightStrategy | `0xA1351E534292287b4140f9c4495C37C9D6996A43` |
| Team Equalize strategy | `0xD05FEFE8734eDb828E5F9cB1ea3aa874ee5C43c6` |
| Team ReactiveAllocator (arms A, C2), vault A | `0xC3E8fe5932f19904c04bcF28dE409a1b556348d1` |
| Team ReactiveAllocator, vault B | `0x6b350aDc35A094cACA440E7a6165df43ee5680C6` |
| Vault A (team bot) | `0xd3c461F4fe3584DEA1172794F1450E07D25656eb` |
| Vault B (Foresight) | `0x6e35DB90d9B28381511Cd3FdcDCaF03b4A67bE03` |
| TapeDriver | `0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583` |
| WithdrawProbe (the depositors' stand-in; its schedule sealed before the run) | `0xD2e4EF1B665d81E4483b4Fc79Ac4dD615a2EAf1D` |

**Lasna (5318007), the Mini's reactive side** ([`reports/deployments/mini-lasna.json`](reports/deployments/mini-lasna.json);
locked in block 9,870,744 by
[`0xd2e8e35b…a242c`](https://lasna.reactscan.net/tx/0xd2e8e35bdd82044ae9563b70942188d998dd0f1d8642653920902000b85a242c)):

| Contract | Address |
|---|---|
| FR-LAB (Foresight, the ensemble; vault B) | [`0x968D886fB53D0c145C3e6512e793b0a4bb6B3471`](https://lasna.reactscan.net/address/0x968D886fB53D0c145C3e6512e793b0a4bb6B3471) |
| Team ReallocationReactive RR-B (vault B), owned by FR-LAB | [`0x5d0fC470DB288F6b997b2fa20A102000fa42e255`](https://lasna.reactscan.net/address/0x5d0fC470DB288F6b997b2fa20A102000fa42e255) |
| Team ReallocationReactive RR-A (vault A), owned by RevivableLock | [`0x0245AdbEbD66DB09224E3Ff0e815D269D76b6811`](https://lasna.reactscan.net/address/0x0245AdbEbD66DB09224E3Ff0e815D269D76b6811) |
| RevivableLock (its only function settles RR-A's debt) | [`0x992D9E64A05CE779C8856fBf9079Ac3AdB9190CF`](https://lasna.reactscan.net/address/0x992D9E64A05CE779C8856fBf9079Ac3AdB9190CF) |
| PreRegistry (14 entries: the frozen PREREG's sha256 at index 0) | [`0x0357fc8eF0342FCfA149cFab04Fe954bCB7246E0`](https://lasna.reactscan.net/address/0x0357fc8eF0342FCfA149cFab04Fe954bCB7246E0) |

The PreRegistry holds the Mini's configuration, state and schedule hashes (O3's 12 entries, all mined before the
lock), then the hashes of its two deployment files. The Mini window's tape hash is not an entry: it is fixed when the
tape opens and attested when it closes (`TapeClosed.hashMatches`).

**S0.2 nested poke** ([`reports/deployments/spike-s02.json`](reports/deployments/spike-s02.json)): SpikePing on Base
Sepolia `0x52397CAf51910F18e7D5F2502c6B758961b039e5`; on Lasna, SpikePoker `0x4E50d2A1a5EB127033d2dd69dDA8B91ed0354678`
and the team's ReallocationReactive `0xD99A08E72be2437d73f11AAcc8965Da2c78064e0`; it targets the vault-B allocator
above. Wound down after the test (`2f94bf3`): that ReallocationReactive is paused and owned by our deployer key again.

**O2 TickContinue probe** ([`reports/deployments/spike-o2.json`](reports/deployments/spike-o2.json)): on Lasna,
`0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3`, stopped after its ten ticks (cron off; the rest of its funding returned
less a 0.05 lREACT margin).

Mainnet (FR-MAIN and its store on Base): built and fork-rehearsed; not deployed for this submission. Public constants
the deployment uses (callback proxies, canonical Morpho and Vault V2 factories, the tape markets) are in
[`docs/operations.md`](docs/operations.md) §1.

## Limits

- **Externality.** Foresight does not create liquidity: TRIM withholds supply from crunching markets and PREPOSITION
  takes capped liquidity, so part of a Foresight vault's exits is paid by other lenders. Floors that rise with
  utilization hold back more than a static floor of equal idle (S0.1d). The meter reports the exogenous shortfall per
  arm.
- **No edge against the tuned rule** (above). Only a forward record on data no study has seen (new bank episodes, or
  a Reactive mainnet record if FR-MAIN is deployed later) is a clean test; it has no result yet.
- **No lead time.** 633 of 701 bank crunches are faster than one scheduler gap (S0.1); the forecast only sizes what a
  run holds back.
- **The research numbers are float.** Our first fixed-point check of the ensemble missed its tolerances (declared,
  spec D24). After a design change made post hoc (spec D43 and D44: a forecast may exceed 100% inside the chain, which
  scores and publishes it capped at 100%), the rerun, also post hoc, missed them again (S0.1e (chain-semantics
  recomputation, spec D43+D44, seen data, descriptive; POST HOC); the fixed-point row of "What we found"). The Foundry
  replay of the chain itself missed them as well (`0318e8b`; R-TAPE and R-PARITY, published as missed). No parameter
  was re-tuned.
- **The team's RR often runs on its own triggers first,** so many pokes are skipped by design: Foresight never
  overrides the team scheduler's own minimum gap. A poke can make the team's strategy run sooner than its own schedule
  would, at most once per its minimum gap and only while the gate is open. On chain in the Mini all three of
  Foresight's pokes were skipped this way.
- **The lab is a replay.** Carve-out seeding, the run-demand rule, the interest true-up and the depositor stand-in are
  builder choices, switchable and bounded by the null-vault rehearsal.
- **One lab key** holds every lab role until the hand-over (table above). Zero-asset `Withdraw` events can drain any
  RR into debt, the team's included.

## Differences from the bot (Morpho's reallocation bot and the team's port)

| Bot / team port | Foresight | Why |
|---|---|---|
| Acts on current utilization | Sizes what a run holds back by a forecast q90, gated by on-chain calibration | Sizes what a run holds back; the studies found no lead time and no gain over current utilization (S0.1c, S0.1d) |
| Never reacts to other lenders' Supply/Withdraw (D9); reacts to the vault's own flows and borrower-side events if watching is on | FR watches the *mainnet* Supply/Withdraw stream with a self-influence guard and pokes RR on a material forecast change while its gate is open | A supply run otherwise reaches the scheduler only through the vault's own flows or the heartbeat |
| Equalize may move the vault's liquidity into hot markets | TRIM cuts the bot's allocations outside the liquidity market until the forecast withdrawable reaches the floor; it acts only when there is a shortfall | Withdrawals come only from idle + the liquidity market |
| — | Everything else is the team's: snapshot, `_shape`, cooldown, maxMove, reserve, headroom, execution, retries | Zero lines changed |

## Build, test, check

```bash
git submodule update --init --recursive
npm ci
forge build
forge test
npx vitest run
npx tsx ops/claims_lint.ts
make demo-loop
make warmstart
make warmstart-check
npx tsx twin/warmStart.ts --check --tape reports/tmp/warmstart-july-train
script/verify_team_bytecode.sh
```

**At `f4baa35` (2026-12-03), Foundry and the other suites:** `forge test` (default profile) 556 passed, with 3 skipped
that need an environment variable; the reactive profile 286 of 286; `npx vitest run` 252 passed, 3 skipped; the app's
tests (`npm --prefix app test`) 105; the research's v12 Python suite 115; the claims lint 0 findings. Among them: the
full loop on v1.2 (`test/e2e/FullLoop.t.sol`), the closed-gate tests (`test/reactive/ClosedGatePoke.t.sol`) and the
brain's differential tests (`test/brain/Differential.t.sol`). **After step 5 (`0318e8b`) and its scoring**, the
suites that changed: `npx vitest run` 254 passed, 3 skipped; the app's tests 109; the research's v12 Python suite 124
(with `research/v12/tape_test.py`'s tests); the claims lint 0 findings. The Foundry suites were not rerun.

- `forge build`: Foundry 1.x, solc 0.8.29+ (0.8.35 resolved), cancun, via_ir; the first build takes several minutes.
  `forge test` runs every package, the end-to-end tests on reactive-test-lib (omni).
- `npx vitest run`: the TypeScript suites (brain kernels bit-exact with ReferenceBrain, the generator, the tape tools,
  ops).
- `npx tsx ops/claims_lint.ts`: the claims lint (spec v1.2 §11) over the judge-facing text; it also runs in CI.
- `make warmstart`: about 82 s, no key, no RPC. It replays the July tuning tape in Foundry through FR-LAB, FR-BASE and
  FR-E and writes `reports/warmstart/` (the three InitState files, their hashes, a summary and the tape's hashes).
  Every number in `reports/warmstart/summary.json` is an in-sample Foundry replay of the tuning set, not a result.
  `make warmstart-check` runs it again into `reports/tmp/` and compares every file byte for byte.
- `twin/warmStart.ts`, a TypeScript replay of the july-train warm start, gives the same stateHash, modelHash and
  weightsHash as `make warmstart` for FR-LAB, FR-BASE and FR-E (REPLAY, not live); its publish path is not covered
  yet. The command above (about 25 s; `make twin-check` prepares the tape itself) reads the tape `make warmstart`
  prepared and writes its comparison to `reports/twin/warmstart-check.json`, the committed record, which a rerun
  rewrites unchanged. Since it does not replay the publish path, spec §10's FR-level twin check (R12) stays open: the
  FR state is computed by the identical bytecode in Foundry, and the brain kernels are bit-exact with ReferenceBrain.
- `make demo-loop`: the synthetic fixture with a relaxed gate, one whole loop and its event hash chain (see "Run it");
  a harness check, not the Mini's configuration. `make demo`, `make mini-state` and `make mini` ran after the
  pre-registration freeze, at step 5 (`0318e8b`). `make mini-state-fixture`, `make mini-fixture` and
  `make demo-fixture` run the Mini's pipeline on the synthetic fixture, into `reports/tmp/fixture-window/`; under the
  Mini's own gate the fixture's gate stays closed, so they show no loop.
- `script/verify_team_bytecode.sh`: our build of the team's contracts equals the pinned submodule's standalone build;
  with `RPC_URL` and `DEPLOYMENT` set it compares a deployment instead ([`docs/operations.md`](docs/operations.md)).

**The site** (`app/`: the overview, the live page and the pre-registration page). `npm --prefix app run build`
writes `app/dist/`, which any static host can serve. `.github/workflows/pages.yml` publishes it to GitHub Pages on a
push to `main`; it does nothing until the repository is public and Settings → Pages → Build and deployment → Source is
set to **GitHub Actions** ([`app/README.md`](app/README.md)). The site's hero chart and the README's
(`reports/figures/hero.svg`, written by `npm --prefix app run hero-svg`) draw the same `reports/demo/demo.json`.

Deployment, funding, monitoring and runbooks: [`docs/operations.md`](docs/operations.md). Design:
[`docs/architecture.md`](docs/architecture.md). Build plan: [`docs/design/v1.2-build-plan.md`](docs/design/v1.2-build-plan.md).

## Earlier configuration (v1, 2026-12-02)

Everything in this section is from the v1.1 build and the v1 research configuration (H = 12, the earlier reservoir,
all ten features, a fresh scoreboard). It is kept as the record of that configuration. The v1.2 results above replace
it; none of its numbers are v1.2 numbers.

### What v1.1 proved, as of 2026-12-02

| What | Status | Evidence |
|---|---|---|
| A callback requested by an RC that another RC's `react()` called is delivered, with rvmId = the inner RC | Observed on Lasna → Base Sepolia (third-party transactions, read-only) | spec v1.1 §1 (`0xf1aecfbc…` → `0x4bcb4755…`) |
| The full loop: tape log → FR react (hops) → setForecast → ForecastAck → poke of the team RR inside the same reactive tx → team allocator → ForesightStrategy → `RebalanceProcessed` | **Local** (Foundry, real Omni system contract and proxy, real Morpho and Vault V2) | `test/e2e/FullLoop.t.sol` |
| Lost callback, Stale, wind-down, Cooldown, skipped poke, debt (RC and store) | **Local** | `test/e2e/UnhappyPaths.t.sol` |
| Cold setForecast at the live proxy parameters (extraGas 80k, maxCharge 50k, ×1.1) within 600k | **Local**: 182,678 gas | `test/e2e/ColdPublishAndFrames.t.sol` |
| The four-arm KelpDAO experiment | **Local** (`make reproduce`): not the official run | below |
| The team's contracts are unmodified | **Local**: our build = the submodule's standalone build, immutables masked; also on anvil forks after a rehearsal deployment | `test/integration/TeamBytecode.t.sol`, `script/verify_team_bytecode.sh` |
| The deployment runbook (DeployBaseLab, DeployLasna, Wire) | **Rehearsed on anvil forks** of Base Sepolia and Lasna, keyless | `reports/phase1.md` §8 |
| S0.2 nested poke | Then: script ready. It has since run on chain (top table) | `script/00_SpikeNestedPoke.s.sol` |
| July warm-up on chain | Dropped in v1.2: the warm start is computed in Foundry (spec v1.2 D10) | — |

### v1 research twin (S0.1, [`docs/research/S0.1-skill-report.md`](docs/research/S0.1-skill-report.md))

L90 loss ratios with 95% block-bootstrap CIs (blocks of 64 labels, stratified by market). Lower is better for the
first predictor. CP\* was the spec's simple rule then; v1.2 compares with the tuned rule instead.

| Claim (S0.1) | bank-v0 (702 mined stress episodes, 2024–2026) | July holdout | KelpDAO | Verdict |
|---|---|---|---|---|
| Model / CP\* | 1.254 [1.236, 1.273] | 1.120 [1.052, 1.194] | 0.912 [0.686, 1.242] | No edge: worse on the bank, in all 31 markets |
| Model / FROZEN (online learning) | 0.870 [0.860, 0.881] | 0.917 [0.873, 0.962] | 0.666 [0.520, 0.888] | Online better than frozen (across seeds, η and H) |
| Model / LIN (recurrence) | 1.169 [1.156, 1.182] | 1.098 [1.048, 1.153] | 1.001 [0.829, 1.191] | Recurrence did not help in v1. In S0.1c ESN beat LIN on every set (bank-clean 0.944 [0.932, 0.955]); that configuration was chosen after earlier bank results were known |
| Coverage of q90 | 0.895–0.901 pooled on every tape | | | Calibrated, as every ACI-wrapped predictor is |
| E-process reaches 10 (EARNED) | never above 1 on any set | | | Not reachable as specified then |

The 2026-12 review found that S0.1 ran with a reservoir the chain cannot instantiate and with some features defined
differently from the chain; the v2 rerun and S0.1c (the v1.2 numbers above) use the chain's reservoir and features
([`docs/reviews/2026-12-review.md`](docs/reviews/2026-12-review.md)). Features f6, f7, f8 and f10 were designed after
studying KelpDAO; dropping them improved the v1 model on every set, and v1.2 drops them.

### v1.1 `make reproduce` (Foundry, the KelpDAO day 2026-04-18/19)

Default v1.1 parameters everywhere; FR-LAB starts from the persistence initialisation. 100 depositor requests per vault
follow a disclosed stand-in rule: the vault's pro-rata share of the mainnet lenders' withdrawals on the three markets.

| Arm (v1.1) | First-try failures | Stuck minutes | Idle | Withdrawable | Runs executed / no-op |
|---|---|---|---|---|---|
| A: team Equalize (RR-AC) | 3 | 15 | 6.03% | 9.14% | 19 / 46 |
| C2: static floor (RR-AC) | 1 | 7 | 9.37% | 12.38% | 45 / 20 |
| B: Foresight, FR-LAB (RR-B) | 2 | 8 | 6.45% | 9.59% | 19 / 46 |
| D: CP\* + Aave rule, FR-BASE (RR-D) | 0 | 0 | 13.42% | 16.25% | 46 / 20 |

Verdict rule then: **B does not win** (rival D: 0 stuck minutes), and structurally so: with v1.1's evidence floor
(H = 12) FR-LAB's gate could not open on a fresh scoreboard before tick 412, after Aave hit 99% at tick 347 and the
markets locked at 358 and 367; it first opened at tick 503, so B ran the bot plan through the crunch. D had no gate in
v1.1 and held 13.42% idle against B's 6.45%. v1.2 fixes the gate timing (H = 8, a coverage-only gate, the warm start)
and gives FR-BASE the same gate. FR-LAB pokes in this run: 2 sent, 11 skipped because the RR had just run (v1.1). Full
table: `reports/reproduce.json` as it stood before step 5 (`git show 7b46380:reports/reproduce.json`); step 5
replaced it with the v1.2 run.

### v1.1 cost (measured)

| Item (v1.1 build) | Measured |
|---|---|
| Tick, split in hops (A, B ≤ 300k each; C only on publish ticks) | 291k + 288k (+ 81k) gas |
| Morpho event (reservoir step) / Aave update | 65–74k / 28k gas |
| ForecastAck + synchronous RR poke | 92k gas |
| Cold setForecast through the live Base proxy (8 ids) | 271,868 gas (limit 600k) |
| Rebalance with Foresight PREPOSITION through the proxy | 806,655 gas (team limit 3.0M) |

Sizes: every artifact under 24,576 bytes (largest then: ForesightReactive 23,362 B). Full tables:
[`docs/architecture.md`](docs/architecture.md) §8 and [`reports/phase1.md`](reports/phase1.md).

## Credits and licenses

Built for the Reactive Omni Buildathon, "Reactive Meets AI" track. **Reactive Network** for
[`morpho-vault-v2-reallocation`](https://github.com/Reactive-Network/morpho-vault-v2-reallocation) (pinned at
`bf6f162`, deployed unmodified), reactive-lib-omni and reactive-test-lib (omni branch); Morpho for Vault V2 and Morpho
Blue. License: MIT ([`LICENSE`](LICENSE)). The team's code is MIT by SPDX header and is used from its pinned
submodule, unmodified; reactive-lib-omni is UNLICENSED and not vendored; Vault V2 and Morpho Blue cores are GPL and
test-only. Details: [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
