# Foresight: DoraHacks BUIDL submission text

> **For the person submitting (not pasted).** Reactive Omni Buildathon, track "Reactive Meets AI"; the form closes
> 2026-12-05 20:00 UTC. Paste each field below as it stands. One placeholder is filled by hand and nothing else is:
> `[VIDEO URL]` (the uploaded video, under 3 minutes). The mainnet shadow's line says FR-MAIN is built and rehearsed
> but not deployed for this submission (the user decided on 2026-12-04 not to fund it). Change that line only if FR-MAIN
> is live before the form is sent, and then only to "live since Reactive mainnet block <n>, debt 0, at <address>" from
> its deployment record (the tagline's last clause may then become "…, and on Reactive mainnet", pitch §2.1); never
> write what FR-MAIN will do. Delete a line rather than soften it. If the form limits the length (the description is
> long, mostly links), cut in this order: "Why the trace differs" to its first two sentences (the miss, then the
> post-hoc trace); "In our simulations"; loops 3 and 5 (a pointer to `reports/mini-onchain.json` stays); the
> RevivableLock, Equalize and WithdrawProbe rows. Never cut "At a glance", the verdict, the misses, loops 1, 2 and 4,
> or the pre-registration. Spec §11 binds every sentence: the Mini's label is "On-chain replay" (spec §11 Labels; DEMO
> is explained once, in "Where each result comes from"), and every post-hoc number says "post hoc" in its own
> sentence. The claims lint reads this file by default (`npx tsx ops/claims_lint.ts docs/SUBMISSION.md`: 0 findings,
> its number check included), and every number in the pasted text is in `research/v12/prereg_numbers.json` with its
> source (each number also read against its entry for meaning).
> The repo links point at `main`, so they open only after the push (build plan §8). Sources:
> `reports/mini-onchain.json` (P5, `ops/mini_loops.ts`), `docs/research/RESULTS-v1.2.md` §1 and §10 (P6),
> `reports/mini-replay/summary.json` (P4), `reports/team-bytecode-mini.json`, `reports/deployments/mini-{lasna,base}.json`,
> the README. Owner: P0.

---

**BUIDL name:** Foresight

**Track:** Reactive Meets AI

**GitHub:** https://github.com/OoJae/foresight
**Site:** https://oojae.github.io/foresight/ (the Mini's on-chain loops with explorer links, and the pre-registration)

**Demo video:** [VIDEO URL]

**Tagline:** Foresight watches the supply runs that the Reactive team's unmodified Morpho Vault V2 allocator never
reacts to, and can poke the team's own scheduler; its on-chain learner trains inside `react()` and is scored against a
tuned rule in public events, in a Foundry replay of the KelpDAO day and on Lasna.

**Summary (one paragraph):** A Morpho Vault V2 depositor can exit only through idle cash and one liquidity market. The
Reactive team's allocator rebalances on the vault's own flows, but by design (their decision D9) it never reacts to
other lenders leaving its markets, so a supply run like KelpDAO's (25,133 ETH, 18 April 2026) reaches it only through
the vault's own flows or a 4.8 h heartbeat. Foresight is a reactive contract that watches those withdrawals with a
guard that filters out the vault's own adapter, and pokes the team's own scheduler, unmodified; that part needs no AI.
The AI part: five learners (three conformal rules, an echo-state network and a linear head) train inside `react()`
every tick, an on-chain Hedge combines them, and the published forecast may shape what a vault run holds back only
while a coverage gate is open; a closed gate never pokes. On 2026-12-03 Foresight ran on Lasna beside the team's
unmodified scheduler, with the team's unmodified allocator and two vaults on Base Sepolia, over a replay of the
KelpDAO crunch window (On-chain replay: Ethereum mainnet data, not live; no claims). We froze a pre-registration
before our first full-day run and report against it, misses first: the on-chain run's event trace did not equal its
Foundry rehearsal's, no Foresight poke reached the team's scheduler on chain, both fixed-point checks missed, and by
our pre-declared rule Foresight's vault does not win.

---

**Description (paste from here to the end, as Markdown):**

## Foresight

**At a glance.**
- **On chain (On-chain replay: the Mini, a REPLAY of the crunch window, not live; no claims):** Foresight's reactive
  contract ran on Lasna for the whole replayed crunch window, beside the team's unmodified scheduler, with the team's
  unmodified allocator on Base Sepolia: 11 of 11 publish loops and 6 of 6 rebalance loops verified leg by leg, 0
  failed reactions of 551. Addresses and every leg's hash are below.
- **The verdict:** by our pre-declared rule, Foresight's vault does not win (Foundry replay of the KelpDAO day).
- **Missed:** on chain (On-chain replay), the trace hash against the Foundry rehearsal and a Foresight poke of the
  team's scheduler (all 3 attempts skipped by its minimum gap); in Foundry (Foundry replay, run 1), both fixed-point
  checks of the chain against our research.

**Where each result comes from.** **On-chain replay (the Mini; no claims)**: the Mini, our replay on Lasna and Base
Sepolia. Its tape is a REPLAY of Ethereum mainnet (KelpDAO ticks 250–370: mainnet blocks 24,908,279–24,909,081,
17:35–20:16 UTC on 2026-04-18), driven at 1× from 19:13 to 21:55 UTC on 2026-12-03 (2 h 41 min); it is NOT live, and
it makes no claims (DEMO, the pre-registration's name for such a run). **Foundry clock replay**: a post-hoc
reproduction of the Mini's recorded run in Foundry, not pre-registered. **Foundry replay, run 1**: `make reproduce` at
commit `0318e8b`, the KelpDAO day replayed in Foundry on the real Reactive system contract, a day every study had
seen, so it checks the implementation and is not evidence for a claim. **In our simulations**: the float research
twin (studies S0.1c, S0.1e), on data every study had seen. **On-chain test**: a testnet check of one mechanism with no
tape.

### What it is

The Reactive team's allocator never reacts to other lenders leaving its markets (D9); with its shipped config it
reacts to the vault's own flows and a 4.8 h heartbeat. Foresight watches those withdrawals with a self-influence guard
and pokes the team's own scheduler (its `ReallocationReactive`, RR), unmodified; this part needs no AI. Five learners
train or adapt inside `react()`: three conformal rules, an echo-state network and a linear head. An on-chain Hedge
combines them every tick and publishes its weights; at the rate chosen on July data it behaves as an equal average.
The published forecast goes to a store on the vault's chain, and our strategy contract (`ForesightStrategy`) may use
it to size what a run holds back, only while the coverage gate is open; with the gate closed it hands the run the
team bot's plan unchanged. The forecast looks about 11 minutes ahead, less than the team's 12-minute minimum gap
between runs, so it gives no warning.

### What runs on chain

**On Lasna (Reactive testnet); On-chain replay (the Mini; no claims):**

| Contract | Address |
|---|---|
| FR-LAB, Foresight's reactive contract (the Mini's instance) | [0x968D886fB53D0c145C3e6512e793b0a4bb6B3471](https://lasna.reactscan.net/address/0x968D886fB53D0c145C3e6512e793b0a4bb6B3471) |
| RR-B, the team's unmodified ReallocationReactive for vault B (owned by FR-LAB, which may poke it) | [0x5d0fC470DB288F6b997b2fa20A102000fa42e255](https://lasna.reactscan.net/address/0x5d0fC470DB288F6b997b2fa20A102000fa42e255) |
| RR-A, the team's unmodified ReallocationReactive for vault A (owned by a lock contract, so nobody can steer it) | [0x0245AdbEbD66DB09224E3Ff0e815D269D76b6811](https://lasna.reactscan.net/address/0x0245AdbEbD66DB09224E3Ff0e815D269D76b6811) |
| RevivableLock, RR-A's owner | [0x992D9E64A05CE779C8856fBf9079Ac3AdB9190CF](https://lasna.reactscan.net/address/0x992D9E64A05CE779C8856fBf9079Ac3AdB9190CF) |
| PreRegistry (the commitments below) | [0x0357fc8eF0342FCfA149cFab04Fe954bCB7246E0](https://lasna.reactscan.net/address/0x0357fc8eF0342FCfA149cFab04Fe954bCB7246E0) |

**On Base Sepolia; On-chain replay (the Mini; no claims):**

| Contract | Address |
|---|---|
| Vault A (the team's bot: Equalize) | [0xd3c461F4fe3584DEA1172794F1450E07D25656eb](https://sepolia.basescan.org/address/0xd3c461F4fe3584DEA1172794F1450E07D25656eb) |
| Vault B (Foresight's arm: the team's allocator with our strategy) | [0x6e35DB90d9B28381511Cd3FdcDCaF03b4A67bE03](https://sepolia.basescan.org/address/0x6e35DB90d9B28381511Cd3FdcDCaF03b4A67bE03) |
| The team's ReactiveAllocator, vault A | [0xC3E8fe5932f19904c04bcF28dE409a1b556348d1](https://sepolia.basescan.org/address/0xC3E8fe5932f19904c04bcF28dE409a1b556348d1) |
| The team's ReactiveAllocator, vault B | [0x6b350aDc35A094cACA440E7a6165df43ee5680C6](https://sepolia.basescan.org/address/0x6b350aDc35A094cACA440E7a6165df43ee5680C6) |
| The team's Equalize strategy | [0xD05FEFE8734eDb828E5F9cB1ea3aa874ee5C43c6](https://sepolia.basescan.org/address/0xD05FEFE8734eDb828E5F9cB1ea3aa874ee5C43c6) |
| ForesightStrategy (vault B's strategy; wraps Equalize) | [0xA1351E534292287b4140f9c4495C37C9D6996A43](https://sepolia.basescan.org/address/0xA1351E534292287b4140f9c4495C37C9D6996A43) |
| ForecastStore (receives Foresight's callbacks) | [0x6961d8c49bd5cD9c1Ce8f02352bFcA638ab7ad75](https://sepolia.basescan.org/address/0x6961d8c49bd5cD9c1Ce8f02352bFcA638ab7ad75) |
| TapeDriver (replays the mainnet logs; emits `TapeTick`) | [0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583](https://sepolia.basescan.org/address/0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583) |
| WithdrawProbe (the depositors' scheduled withdrawals) | [0xD2e4EF1B665d81E4483b4Fc79Ac4dD615a2EAf1D](https://sepolia.basescan.org/address/0xD2e4EF1B665d81E4483b4Fc79Ac4dD615a2EAf1D) |

The team's contracts are unmodified: both allocators, Equalize, RR-A and RR-B match the team repo's pinned commit
`bf6f162` on chain, immutables masked (record:
[`reports/team-bytecode-mini.json`](https://github.com/OoJae/foresight/blob/main/reports/team-bytecode-mini.json);
`script/verify_team_bytecode.sh`, commands below).

**Reactive mainnet:** FR-MAIN, a mainnet shadow, is built and rehearsed end to end on forks of Base, Reactive mainnet
and Lasna; it is not deployed for this submission.

**Earlier on-chain tests (no tape; they say nothing about protection):**
- **On-chain test, S0.2:** our test contract, inside its own `react()`, poked the team's unmodified scheduler, and the
  callback reached the team's allocator in 10 of 10 loops (loop 1:
  [ping](https://sepolia.basescan.org/tx/0xec16008f9ad0655fdcb57b55fe7f6fd5281c8f65e9c0b328ef32500efb20f754),
  [poke](https://lasna.reactscan.net/tx/0xc6bf1ec28b500895470afd05b019f84ca1241b38b4f7bc2f2f373917633c6476),
  [callback](https://sepolia.basescan.org/tx/0xd6a1f9a6c2555097779a87b05c4848e166f8fb02b7b5bcb045de3e8d20443d7c),
  [ack](https://lasna.reactscan.net/tx/0x647f959a174a713696fb82afbeeaf7a664f1ad9106dfe5ed4d766d282d13d053)).
- **On-chain test, O2:** our split tick's seam on Lasna; a probe's self-addressed `TickContinue` deliveries arrived
  with their data word intact, 20 of 20
  ([probe](https://lasna.reactscan.net/address/0x61C695eCdBa95A291d52dDDB2da8686FEe3B55d3),
  [deploy](https://lasna.reactscan.net/tx/0xd939def5145f37124d76132a384405cdd76246018ca3c7f13ae5417768d312cf),
  [stop](https://lasna.reactscan.net/tx/0xd7c7f78511d1f34a9b3ee8ab265d9b28459a5f0fcbb91be4687960cab1a96ba0)).

### Full loops, every leg: On-chain replay (the Mini; no claims)

B = Base Sepolia, L = Lasna. Each leg is joined to the one before it by the Lasna reaction receipt's reference to the
log it reacted to (checked against the reaction's input and Base's own receipt), and each callback by its payload,
never by time. All 11 publish loops and 6 rebalance loops are in [`reports/mini-onchain.json`](https://github.com/OoJae/foresight/blob/main/reports/mini-onchain.json).

**1. First publish** (FR tick 1, epoch 1; the gate closed, so a status publish that cannot poke):
1. B, `TapeTick(1)` from the TapeDriver (origin): [0xf27161be506f4c3e568bcc568f9b12428bacf8dcc58f692cf43931f8b9be81cd](https://sepolia.basescan.org/tx/0xf27161be506f4c3e568bcc568f9b12428bacf8dcc58f692cf43931f8b9be81cd)
2. L, FR-LAB's first hop (`Committed`, `TickContinue`): [0x8265a2ea74ac82f0b74fc5a237195e3c5b006de255ed0195e9be0b579f7ad381](https://lasna.reactscan.net/tx/0x8265a2ea74ac82f0b74fc5a237195e3c5b006de255ed0195e9be0b579f7ad381)
3. L, FR-LAB's publish (`PublishRequested(1)` and its callback request): [0x1e4d0507aa49df688fbcdfa2eaba6f344aa54b79386b315235369cc356a03abd](https://lasna.reactscan.net/tx/0x1e4d0507aa49df688fbcdfa2eaba6f344aa54b79386b315235369cc356a03abd)
4. B, the callback: `setForecast` → `ForecastAck(1, Stored)`: [0x7323aaac1ed8a4a094ac43051bc30dfb5a6807322f3b87cf4ba1f07279b4dc52](https://sepolia.basescan.org/tx/0x7323aaac1ed8a4a094ac43051bc30dfb5a6807322f3b87cf4ba1f07279b4dc52)
5. L, FR-LAB's `AckReceived(1)`: [0x601a65b262c03ff05c99d66f596d1ece055152f6f82e9872512883ee29ac5c0b](https://lasna.reactscan.net/tx/0x601a65b262c03ff05c99d66f596d1ece055152f6f82e9872512883ee29ac5c0b)

**2. Vault B rebalance, request …929** (a probe withdrawal; the team's allocator Executed, moved 9.673 tWETH):
1. B, the withdrawal from vault B (origin): [0x42bea07330487433beb960e776df8be68690e39b607129b5a2761d6f307a7a26](https://sepolia.basescan.org/tx/0x42bea07330487433beb960e776df8be68690e39b607129b5a2761d6f307a7a26)
2. L, RR-B's `RebalanceRequested`: [0x8a1b9f584d81e2e51bada540396579d79775eab3ebd69e43e194e9c0cd3e9c0d](https://lasna.reactscan.net/tx/0x8a1b9f584d81e2e51bada540396579d79775eab3ebd69e43e194e9c0cd3e9c0d)
3. B, the callback: allocator B's `RebalanceProcessed(Executed)`: [0xedb5cf9fdda575ecd522ab3d93b154965c582358893d8f94f59065eb59c38d88](https://sepolia.basescan.org/tx/0xedb5cf9fdda575ecd522ab3d93b154965c582358893d8f94f59065eb59c38d88)
4. L, RR-B's `AckReceived`: [0x7b8f2c9701942f4b2d870fe5d9d5ba65ae8dd5ee18e06e86af2e511f5d31471d](https://lasna.reactscan.net/tx/0x7b8f2c9701942f4b2d870fe5d9d5ba65ae8dd5ee18e06e86af2e511f5d31471d)
5. L, FR-LAB's `RebalanceObserved`: [0x460a356b36171022bf924377a81bcc57eb0181b881104dc613330046bb7f013b](https://lasna.reactscan.net/tx/0x460a356b36171022bf924377a81bcc57eb0181b881104dc613330046bb7f013b)

**3. Vault B rebalance, request …930** (a probe withdrawal; Executed, moved 9.234 tWETH):
1. B, the withdrawal from vault B (origin): [0x62b32d02041d1fedd18cbac921ddb9e57348be90b88dfc1153b1376aabb1a551](https://sepolia.basescan.org/tx/0x62b32d02041d1fedd18cbac921ddb9e57348be90b88dfc1153b1376aabb1a551)
2. L, RR-B's `RebalanceRequested`: [0x1cc711b35d464ef1dd339c5e326005a306e83f8c143abc4367d55c8d9d41b057](https://lasna.reactscan.net/tx/0x1cc711b35d464ef1dd339c5e326005a306e83f8c143abc4367d55c8d9d41b057)
3. B, the callback: allocator B's `RebalanceProcessed(Executed)`: [0xa2e9333af2f1dcf6b6ea86e0d16f8c8c400dc96833729efa9c296aae27c79311](https://sepolia.basescan.org/tx/0xa2e9333af2f1dcf6b6ea86e0d16f8c8c400dc96833729efa9c296aae27c79311)
4. L, RR-B's `AckReceived`: [0x8538d57e6f8bf3524cf979b017ece25c9217f63d9cdbe48007b2336aed1996a8](https://lasna.reactscan.net/tx/0x8538d57e6f8bf3524cf979b017ece25c9217f63d9cdbe48007b2336aed1996a8)
5. L, FR-LAB's `RebalanceObserved`: [0x7a932ac1d6130fe14e21cdfcf4975fd438a6724fe2e242de60a02396194cf72e](https://lasna.reactscan.net/tx/0x7a932ac1d6130fe14e21cdfcf4975fd438a6724fe2e242de60a02396194cf72e)

**4. The gate's only change** (FR tick 93, epoch 5: `TierChanged` CLOSED → CALIBRATED, a gate-open publish; its ack
skipped the poke because RR-B was inside its minimum gap):
1. B, `TapeTick(93)` (origin): [0xffd27f20f9f50e21eca43997a56459af092696242824b9c08af291cf40c592d2](https://sepolia.basescan.org/tx/0xffd27f20f9f50e21eca43997a56459af092696242824b9c08af291cf40c592d2)
2. L, FR-LAB's first hop: [0x927f806d9a224741f6d26c2ffe507eb3c4ad25fc2443897cb97450abf701822b](https://lasna.reactscan.net/tx/0x927f806d9a224741f6d26c2ffe507eb3c4ad25fc2443897cb97450abf701822b)
3. L, FR-LAB's scoring, `TierChanged`, Hedge step and `PublishRequested(5)`: [0x89beb4629257ef8b6f24ddb31691b73b762f0f6ec9691e43c975d143443cab5d](https://lasna.reactscan.net/tx/0x89beb4629257ef8b6f24ddb31691b73b762f0f6ec9691e43c975d143443cab5d)
4. B, the callback: `ForecastAck(5, Stored)`: [0xa585240c53d04d1d87db3fdaa3efbdd601a7b9ca22a8655f025020faad035529](https://sepolia.basescan.org/tx/0xa585240c53d04d1d87db3fdaa3efbdd601a7b9ca22a8655f025020faad035529)
5. L, `AckReceived(5)` and `RRPokeSkipped` (minimum gap): [0x2b9f620c9303737611294c6e59021a625836055fd73266a743572e2c907972b4](https://lasna.reactscan.net/tx/0x2b9f620c9303737611294c6e59021a625836055fd73266a743572e2c907972b4)

**5. A material publish** (FR tick 107, epoch 8, gate open: the forecast moved enough to act on; its ack skipped the
poke on RR-B's minimum gap):
1. B, `TapeTick(107)` (origin): [0xd5b60be0fde9e699e3e55fc569990e35fab8d29ef9891b512683148ae82c53c1](https://sepolia.basescan.org/tx/0xd5b60be0fde9e699e3e55fc569990e35fab8d29ef9891b512683148ae82c53c1)
2. L, FR-LAB's first hop: [0x579b6ec57b84335adb76e5b2eb714e08542bdc503e20a630084359dbc3edf186](https://lasna.reactscan.net/tx/0x579b6ec57b84335adb76e5b2eb714e08542bdc503e20a630084359dbc3edf186)
3. L, FR-LAB's scoring, Hedge step and `PublishRequested(8)`: [0x66cc065c9cedb8bc0927d05fe20d0ee033f50786be45e86d8ee874c8f5002370](https://lasna.reactscan.net/tx/0x66cc065c9cedb8bc0927d05fe20d0ee033f50786be45e86d8ee874c8f5002370)
4. B, the callback: `ForecastAck(8, Stored)`: [0x4cd281f4750613a5910e0123a8f46e128a5c4c15711619eb0e71450c177fee88](https://sepolia.basescan.org/tx/0x4cd281f4750613a5910e0123a8f46e128a5c4c15711619eb0e71450c177fee88)
5. L, `AckReceived(8)` and `RRPokeSkipped` (minimum gap): [0x8c9fd17b75f4edc51a9789a8a903383c1fd75ccd40e0a983b5b6dc47941852bc](https://lasna.reactscan.net/tx/0x8c9fd17b75f4edc51a9789a8a903383c1fd75ccd40e0a983b5b6dc47941852bc)

**Latency, per chain.** Publish loops took 9–15 Base Sepolia blocks and 2–3 s from `TapeTick` to the callback, and
2 Lasna blocks and 2–3 s from the first reaction to the ack. Lasna's block timestamps run about 1 s behind Base
Sepolia's, so a reaction can show an earlier second than its cause (loop 1's first hop does) and a cross-chain
subtraction reads low; we order legs by blocks on each chain, never by comparing the two chains' clocks.

### The results: the verdict first, then the misses

**The pre-registered verdict (Foundry replay, run 1).** By our pre-declared rule, Foresight's vault does not win. On
the KelpDAO day, replayed in Foundry after the pre-registration was frozen, Foresight's vault tied the tuned rule's
vault on stuck time, 72 s each, at 685 against 672 bps idle; the rule needs strictly less stuck time at no more than
0.5 pp more idle.

**Missed on chain, in the On-chain replay (the Mini; no claims).**
- **The trace check.** FR-LAB's on-chain event trace was to equal its Foundry rehearsal's. It does not: 949 events and
  trace hash `0x0c7a1cbe4a82a374228feda36ae1ac2dfaedc17d541b8f8e655c26120a3afe85` on chain, against 951 events and
  `0xa0246e73d6fd893e6f8cf1283cc9d27affe2e0e6cfee3f84dfb1e1bb81e4fa78` in Foundry. The first difference is tick 1's
  publish: its time-to-live is 648 s on chain against 640 s, because FR measures its tick length from the Lasna
  clock (81 s against 80 s). The learners' path first differs at tick 2, through a cross-market input bit that no
  Foundry run behind our pre-registered checks had set (the test library delivers a zero transaction hash; on chain 24
  Morpho logs carried the bit, all from real cross-market mainnet transactions). That is a harness gap, not delivery
  timing, so the check's fallback clause ("every difference explained by delivery timing") is not met either.
- **No poke reached the team's scheduler.** FR-LAB published 11 forecasts, every one stored. The 3 that could poke
  (the gate opening and two material moves) were each skipped, because RR-B had run shortly before and was inside its
  minimum gap: 41, 459 and 237 blocks short. So the loop "publish → poke → the team's allocator runs", which the Foundry
  rehearsal showed once, does not exist on chain. Foresight never overrides the team scheduler's own minimum gap. A
  poke can make the team's strategy run sooner than its own schedule would, at most once per its minimum gap and only
  while the gate is open.

**Missed, in Foundry (Foundry replay, run 1).** Both fixed-point checks of the chain against our research. Against our
recomputation of the chain's arithmetic, the ensemble's loss differs by −0.16% (tolerance 0.1%) and the network
against its frozen copy by −0.75%; against the float research, every lane but the ensemble's is outside the
tolerance. Published as missed, beside two earlier fixed-point misses in our research.

**Met, in Foundry (Foundry replay, run 1).** On the KelpDAO replay the gate was open from 19:27 to 20:23 UTC, covering
Aave's 99% at 19:45 and the locks at 19:59 and 20:11. It opened because the forecaster began to miss, and it is a
revocable license: across 398 bank crunches it was open at the onset 41.5% of the time, less than on ordinary ticks
(63%; S0.1e). A closed gate never poked (0 times).

**Also on chain, in the On-chain replay (the Mini; no claims): reported only.**
- **The learners ran inside `react()` on Lasna.** After the lock FR-LAB committed forecasts at 121 ticks, scored 339
  matured ones and ran 113 training steps and 113 Hedge steps, each step's weights hash in a public event (the last:
  `0x50b52870887b336da431f5f0d79a646b6afbc6d8a44feaa16cd2c415c0042ed2`); 485 reactions, 0 failed, 0 debt.
- **The gate changed once**, CLOSED → CALIBRATED at FR tick 93, which is source tick 342 of the KelpDAO tape, the same
  tick as in the Foundry rehearsal, and it was CALIBRATED at the crunch ticks 347, 358 and 367, as in the rehearsal.
  No poke or skip while it was closed. The same revocable license as above, not a warning.
- **The two vaults came out the same.** Vault B ran 3 times, each run started by the team's scheduler (2 probe
  withdrawals, 1 cron), none by Foresight. Its two runs that moved funds (9.673 and 9.234 tWETH) came while the gate
  was closed, when our strategy hands the run the bot's plan unchanged, and vault A's runs at the same Lasna blocks
  moved the same 9.673 and 9.234 tWETH; its run after the gate opened was a NoOp. Of the probe's 18 scheduled
  withdrawals per vault, 15 of 18 were served at the first try and 3 refused, in vault A and in vault B alike. The
  Foundry rehearsal of the same window said the same: the Foresight vault ran 4 times, and its plan differed from the
  bot's in none.
- **The tape is attested**: `TapeClosed` with hashMatches true (679 frames, 122 ticks) and the schedule attested with
  scheduleMatches true.
- **No operator action in the window.** After the lock our deployer key, which owns FR-LAB (and FR-LAB owns RR-B),
  sent no Lasna transaction except the two deployment-file commitments, and its 463 Base Sepolia transactions while
  the tape ran were all the tape driver's.

**Why the trace differs (Foundry clock replay; post hoc, not pre-registered; it changes no verdict).** The Mini's
pre-declared trace check stays MISSED: it compared the committed Foundry rehearsal, and that comparison missed (above).
Post hoc: Foundry, fed the chain's own delivered records at the chain's clock, reproduces FR-LAB's 949 on-chain events
byte for byte (trace hash `0x0c7a1cbe…fe85`). Post hoc, from its own tape playback given the chain's clock, origin
metadata and delivery order, Foundry reproduces the learners' whole path (921 of 921 events) and the final weights
hash. Post hoc, 2 events still differ in that replay: vault B's moved amounts at ticks 68 and 84, which we attribute,
without reproducing it, to Base Sepolia's clock and the clone markets' interest accrual. Every Foundry run behind our
pre-registered checks (the warm start, the KelpDAO day, the rehearsal) had the cross-market bit unset, and only the
clock replay, post hoc, set it; we disclose that gap and have not computed its share of the fixed-point misses.

**In our simulations (S0.1c, S0.1e; seen data).** The ensemble is not distinguishable from the tuned rule (bank-clean
1.005 [0.998, 1.012]), and the network, with the linear head, moves the published forecast by a median 7.5 bp,
against 2 pp for acting. In the sketch, the arm that helped is our own strategy contract (`ForesightStrategy`) in its
static mode, with no forecast and no AI (lab arm C2). It held about 0.8–1.0 pp more idle cash than the team's bot,
so it is not a win by our pre-declared rule. (On the KelpDAO day in Foundry the same floor had 432 s stuck, at the
most idle, 937 bps: one tape, descriptive.)

### The pre-registration

- **Frozen in git** at commit `eedcf1e` (2026-12-03 15:33 UTC), before the first full-day run (`0318e8b`, 15:36 UTC):
  [`docs/PREREG.v1.2.md`](https://github.com/OoJae/foresight/blob/main/docs/PREREG.v1.2.md), sha256 `081b3db4760c50830f7ad0add347fb38ae84c8de3fd2b7e46eb5f7c9a7ae6573`
  ([`reports/prereg/v1.2.sha256`](https://github.com/OoJae/foresight/blob/main/reports/prereg/v1.2.sha256)).
- **Committed to the PreRegistry contract on Lasna** before the Mini's lock: that sha256 is entry 0
  ([0xa41f634d8cb60b7250b08e48e7ce35814383a3108e94e7ac401ded2f43086ac4](https://lasna.reactscan.net/tx/0xa41f634d8cb60b7250b08e48e7ce35814383a3108e94e7ac401ded2f43086ac4),
  block 9,870,370), followed by the configuration hashes, the warm-start model hash, four state hashes and four tape
  and schedule hashes: 12 of 12 mined by block 9,870,392, before FR-LAB's `lockConfig` at block 9,870,744
  ([0xd2e8e35bdd82044ae9563b70942188d998dd0f1d8642653920902000b85a242c](https://lasna.reactscan.net/tx/0xd2e8e35bdd82044ae9563b70942188d998dd0f1d8642653920902000b85a242c)),
  whose `ConfigLocked` hashes equal the committed ones. The two deployment files' hashes followed (14 entries).
- **What these commits show, and what they do not.** They fixed the Mini's configuration and starting state before
  its lock and its tape. They were mined after the Foundry replay, so for that run the order rests on git. The tape's
  own hash is not a registry entry: it is fixed by `TapeOpened` and attested by `TapeClosed`; the registry holds the
  window's schedule hash and the probe's withdrawal schedule hash, both attested on Base Sepolia. A commitment confirms
  no result: the KelpDAO replay checks the implementation, and the clean test is a forward record on data no study
  has seen (new bank episodes, or a Reactive mainnet record if FR-MAIN is deployed later), which has no result yet.

### What it cost, measured in the On-chain replay (the Mini; no claims)

FR-LAB spent 13.2065 lREACT from the lock to the run's end (Foundry's estimate: 13.522), with no top-ups and no debt;
the team's RR-A and RR-B spent 0.4125 lREACT each, including their cron burn before the tape started; the Base Sepolia
deployer spent 0.003861 ETH on the tape's 463 transactions. On Reactive mainnet the ensemble instance is estimated
(spec §9.3, not measured: FR-MAIN is not live) at about 119 REACT a day; a rule-only instance would cost about 51.

### How to verify

Every command below is read-only or local; none needs a wallet or a key (they need Foundry and Node.js).

```bash
git clone --recursive https://github.com/OoJae/foresight
cd foresight
npm ci
make demo-loop
make reproduce
npx tsx ops/mini_loops.ts
RPC_URL=https://base-sepolia-rpc.publicnode.com DEPLOYMENT=reports/deployments/mini-base.json script/verify_team_bytecode.sh
RPC_URL=https://lasna-rpc.rnk.dev DEPLOYMENT=reports/deployments/mini-lasna.json script/verify_team_bytecode.sh
make mini-replay
npx tsx ops/claims_lint.ts
```

- `make demo-loop` runs one whole loop in Foundry with no wallet, RPC or tokens (forecast → store → ack → poke of the
  team's unmodified scheduler → the team's allocator → `RebalanceProcessed`), on a synthetic fixture with the gate
  relaxed: a harness check, not the Mini's configuration. The first build takes about 6 minutes.
- `make reproduce` replays the whole KelpDAO day in Foundry with every arm and rewrites `reports/reproduce*.json`, so
  `git diff` shows whether it came out the same.
- `npx tsx ops/mini_loops.ts` rebuilds every Mini loop above from Lasna and Base Sepolia public RPCs, read-only, into
  `reports/mini-onchain.json`.
- `script/verify_team_bytecode.sh` builds the team's pinned repo standalone and compares runtime code with the chain,
  immutables masked.
- `make mini-replay` is the clock replay above, post hoc (it reads Lasna up to a pinned block).
- `npx tsx ops/claims_lint.ts` checks our judge-facing text against our own claims policy.

### Links

- Repo: https://github.com/OoJae/foresight (the README gives every result with its source label).
- Site: https://oojae.github.io/foresight/ (built from `app/` by `.github/workflows/pages.yml`).
- Results against the frozen pre-registration, misses first:
  [`docs/research/RESULTS-v1.2.md`](https://github.com/OoJae/foresight/blob/main/docs/research/RESULTS-v1.2.md) (§10 is the Mini on chain).
- The pre-registration: [`docs/PREREG.v1.2.md`](https://github.com/OoJae/foresight/blob/main/docs/PREREG.v1.2.md).
- Every Mini loop, leg by leg: [`reports/mini-onchain.json`](https://github.com/OoJae/foresight/blob/main/reports/mini-onchain.json).
- The team's bytecode on chain against its pinned commit: [`reports/team-bytecode-mini.json`](https://github.com/OoJae/foresight/blob/main/reports/team-bytecode-mini.json).
- Demo video: [VIDEO URL]
