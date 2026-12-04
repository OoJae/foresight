# The replay lab (REPLAY of mainnet, not live)

Status: revision 1 (2026-12-02). Normative for `src/lab/`, `tape/*.ts` and `test/lab/`. It implements spec §3.2
("Lab"), §7.1 (the tape lab) and the measuring half of §7.2 (arms, depositors, meter). Section numbers in `§x.y`
refer to [`docs/spec.md`](spec.md).

Everything the lab emits is a **replay of recorded Ethereum mainnet history**. The contracts say so in their names,
NatSpec, a `LABEL` constant and the `TapeOpened.label` string, and nothing in the lab is presented as live data.

## v1.2 additions (2026-12-03)

Where this revision and spec v1.2 differ, the spec wins. Three changes touch the lab:

- **Arm E's slot** (spec v1.2 D14, §8). Slot 1 of a lab stack holds arm C2 (the static floor, the default) or arm E:
  FR-E, a trigger-only instance (TRIGGER mode: it pokes on every material forecast move, with no gate), with its own
  team RR (RR-E), allocator-E and vault E on the team's Equalize. `deploy/lab.json` picks it with `"slot1": "C2"` or
  `"slot1": "E"`; bit 1 of `arms` is slot 1 either way, so `src/lab` (four clone triplets) is unchanged. Arm E is the
  control for "reacting alone"; it runs in Foundry, in a second `make reproduce` configuration with slot 1 = E (run
  2, which ran at `0318e8b`), and never in the Mini.
- **The Mini's window** (spec v1.2 §5.5, D21; `deploy/mini.json`, arms A and B). FR-LAB starts from its state at the
  end of KelpDAO tick 249: `make mini-state` replays ticks 0–249 in Foundry (`prepare_tape --ticks 0-249`) and writes
  it. The Mini, and `make mini` and `make demo` in Foundry, replay ticks 250–370 (17:35–20:16 UTC, 121 ticks) from that
  state: the window is prepared as `--ticks 249-370`, whose row 249 is the opening snapshot, and an adjacency assertion
  checks that the two windows meet at tick 249. A windowed tape has its own tape id, which FR-LAB's clock reads from
  `reports/mini/tape.json`. FR-LAB runs kind DEMO (2): no claim is drawn from the Mini. What each step writes
  (`reports/mini-state/`, `reports/mini/`, `reports/demo/demo.json`), the synthetic-fixture targets and
  `make demo-loop` are listed in [`docs/operations.md`](operations.md) section 0.4. **The Mini ran on chain on
  2026-12-03** (On-chain replay; a REPLAY, not live; no claims): the tape drove 122 ticks and 679 frames on Base
  Sepolia, and `npx tsx ops/mini_loops.ts` verifies all 11 publish loops and all 6 rebalance loops
  (`reports/mini-onchain.json`). Its acceptance, FR-LAB's trace equal to `make mini`'s, missed: 949 events on chain
  against 951, first at tick 1's publish, whose TTL FR-LAB reads from the Lasna clock; the model path first differs at
  tick 2 through the cross bit, which no Foundry run before the post-hoc clock replay set. Vault B ran 3 times on
  RR-B's own triggers, and FR-LAB's 3 pokes were held back by RR-B's min gap
  ([`docs/research/RESULTS-v1.2.md`](research/RESULTS-v1.2.md) §10).
- **The Mini's RRs on `watchMarkets: []`** (spec v1.2 D34). RR-A and RR-B run the team's shipped configuration, with
  no clone-market watches (`"watchClones": false` in `deploy/mini.json`), so the Mini shows the team's allocator as
  shipped. Every claim venue keeps the watch-on comparator of spec v1.2 D26 (`deploy/lab.json`).

## 1. Context

Foresight's experiment (§7.2) asks one question: when a supply run locks the Morpho WETH markets, does a vault
steered by Foresight let its depositors out more often than the team's default and two non-neural baselines, at the
same idle cost? Answering it needs the real crunch (KelpDAO, 2026-04-18) to happen again, four times, on markets
whose only difference is the vault's strategy. The lab does that on Base Sepolia:

- the **TapeDriver** replays the mainnet tape one transaction at a time. It re-emits the original logs for the
  Reactive contracts, and it applies each Morpho action to four clone triplets, one per arm;
- the **WithdrawProbe** is the depositor: it replays a real vault's redemptions into all four vaults at once;
- the **ExperimentMeter** scores the arms on-chain;
- the **RevivableLock** freezes the control arms' scheduler (RR-AC) while keeping it fundable;
- the **PreRegistry** commits seeds, tape hashes and the pre-registration before any run.

## 2. Goals and non-goals

Goals:

- L1. **Provenance.** Every replayed log is byte-identical to its mainnet original and hash-chained, so the run can
  be checked against Etherscan and against the tape hash committed beforehand.
- L2. **Faithful physics.** With the vaults passive, each clone market tracks mainnet utilization within 1 bp over
  the whole window, and locks (u ≥ 99%) at the same moment as mainnet.
- L3. **Attribution.** The four triplets receive identical exogenous flows, so differences between arms come from
  the vaults' strategies. A per-frame permutation removes any systematic ordering advantage.
- L4. **On-chain scoring.** Failures, exit times, stuck time, idle%, withdrawable%, yield at tape APYs and the
  externality can all be read with `eth_call` and recomputed from logs.
- L5. **Operable for 24 h at 1×.** The replay is owner-only, paced, resumable after any interruption, and
  idempotent: a frame can never be applied twice.

Non-goals:

- Modelling the *vaults'* strategies. That is the allocator's job, through the team's unmodified contracts.
- Simulating mainnet prices or liquidations. Clone collateral uses a fixed 1:1 price, and mainnet liquidations are
  replayed as their effect on the market totals.

## 3. Components

| Contract | Role | Size (runtime) |
|---|---|---|
| `TapeDriver` | Replays frames and ticks; re-emits logs; acts on the 12 clone markets; mirrors mainnet | 21,601 B |
| `WithdrawProbe` | The arm vaults' only depositor; replays the redemption schedule | 4,926 B |
| `ExperimentMeter` | Per-arm scoreboard and the pre-registered verdict | 9,292 B |
| `RevivableLock` | Owns RR-AC; its only function is `revive()` | 738 B |
| `PreRegistry` | Append-only `Committed(kind, hash, uri)`; future-block seed commitments | 2,300 B |
| `LabToken` (tWETH, mwstETH, mweETH) | 18-decimal mocks with allowlisted transfers | 2,813 B |
| `OracleMock` | A fixed-price Morpho oracle (12 instances give 12 distinct market ids) | 106 B |

All contracts compile with solc ^0.8.29, cancun and via_ir (the repository's settings). `src/lab/TapeTypes.sol`
holds the shared structs and `TapeFormat`, a library of constants and pure helpers that the Reactive side can import
to decode `TapeTick`.

### 3.1 Lab topology (Base Sepolia)

```
                 frames + ticks (owner)                 mainnet-id logs, TapeTick
   tape/driver.ts ──────────────────────► TapeDriver ─────────────────────────────► FR-LAB, FR-BASE (Lasna)
                                             │  exogenous lender + borrower
                                             ▼
        triplet 0 (A)      triplet 1 (C2)      triplet 2 (B)      triplet 3 (D)
        M1 M2 L            M1 M2 L             M1 M2 L            M1 M2 L        12 ACI markets, 12 OracleMocks
          ▲                  ▲                   ▲                  ▲
       vault A            vault C2            vault B            vault D        each: 1 adapter, L = liquidity market
          ▲──────────────────┴───── WithdrawProbe ─┴──────────────────┘         (one request hits all four)
                                      │ outcomes
                                      ▼
                               ExperimentMeter ◄──── checkpoint after every frame and tick (TapeDriver)
```

Each triplet is {M1 wstETH/WETH 0.965, M2 weETH/WETH 0.945, L wstETH/WETH 0.945} on the ACI IRM. The ACI IRM is
required because the adapter enforces it (`IrmMismatch`). Clone market `m = triplet * 3 + role`, with roles
(M1, M2, L) = (0, 1, 2) and arms (A, C2, B, D) = triplets (0, 1, 2, 3).

### 3.2 Lock-down

`LabToken` checks its allowlist on **both ends of every balance movement**, mints included. The allowlist holds
Morpho, the four vaults and their adapters, the TapeDriver, the WithdrawProbe and the owner. Nobody else can hold a
lab token, so nobody else can supply to, borrow from, repay or flash-loan a clone market (a flash loan transfers to
the caller, which reverts), deposit into a vault (even 0 assets: the transfer's sender is not allowlisted), or emit
clone Borrow/Repay events for the team's RCs. Approvals are unrestricted, because an approval moves nothing. Tested in
`test_labTokens_onlyLabAddressesCanHoldThem` and the `LabTokenTest` suite.

What the allowlist does **not** stop (review 2026-12, `test/lab/LockDown.t.sol`):

- **Zero-asset vault exits.** `vault.withdraw(0, address(vault), anyone)` moves nothing (`_move(vault, vault, 0)` has
  an allowlisted address at both ends), burns no share and passes VaultV2's gates, yet emits the vault's `Withdraw`
  event. Every arm's team RR subscribes to it and pays one reaction per event before dropping it as below
  `minFlowAssets`; about 0.011 lREACT each at 100 gwei. An outsider looping it can put RR-AC, RR-B or RR-D in debt,
  which stops that RR's acks and cron and halts its vault's scheduler. No gate of VaultV2 or of the token can block it
  (the receiver can be the vault itself and a zero-share owner passes a zero-allowance check). Handling: each RR is
  funded with 15 lREACT (`deploy/lab.json`), `ops/health.ts` alerts on burn spikes, low runway and debt, and the
  runbooks are `RevivableLock.revive{value}()` (RR-AC) and `depositTo` + `coverDebt()` / `fr.rrCall(resume)` (RR-B,
  RR-D).
- **`forceDeallocate` is permissionless** in VaultV2. With the default penalty of 0 its trailing `withdraw(0, …)` needs
  no share, so anyone could have moved any arm's funds from any clone market into idle. Every lab vault therefore sets
  `forceDeallocatePenalty(adapter) = 2%` (VaultV2's maximum; `LabDeploy._wireVault`, the lab fixture): any non-zero
  penalty rounds up to at least 1 wei, which an outsider has no shares to pay, so the call reverts
  (`test_forceDeallocate_byAnOutsider_revertsOnEveryArm`). The lab itself never force-deallocates.

## 4. Tape format and encoding

### 4.1 Raw tape

`tape/raw/<tape>/{manifest.json, logs.jsonl, truth.jsonl}` is the research package's format, defined in
[`tape/SCHEMA.md`](../tape/SCHEMA.md). The lab reads it and never writes there.

An optional `redemptions.jsonl` (one `{ "t": <unix seconds>, "assets": "<wei>" }` per line) gives the depositor
schedule. It holds the real Withdraw events of the pre-registered most-exposed vault. This file is a **proposal to
the research package**: SCHEMA.md does not define it yet.

### 4.2 Calldata structs (`src/lab/TapeTypes.sol`)

| Struct | Fields |
|---|---|
| `Frame` | `seq` (0, 1, 2, … in tape order), `srcBlock`, `tapeTime` (mainnet block timestamp), `srcTxHash`, `logs[]` |
| `SrcLog` | `logIndex`, `topics[]` (0 to 4), `data` |
| `Tick` | `tickNo`, `tapeTime = fromTime + tickNo × tickSeconds`, `truth[]` |
| `OpenParams` | tape id and hash, source, market ids (M1, M2, L), fees, Aave reserve and reserve factor, flags, thresholds, pacing, label, `truth0` (tick 0) |

### 4.3 `TapeTick.truth` layout (consumed by FR-LAB and FR-BASE)

`event TapeTick(bytes32 indexed tapeId, uint64 indexed tickNo, uint64 tapeTime, uint256[] truth)`. Its topic0 is
`0xa0760130e9c4d07d21bd5a4f2ffa502da29354a73755c68d0bfb746d64e59eab`, pinned and asserted in a test.

| Index | Value |
|---|---|
| `truth[0]` | archive block of the boundary (the last block with timestamp ≤ tick time) |
| `truth[1 + 2i]` | mainnet market id of role i (M1, M2, L) |
| `truth[2 + 2i]` | `totalSupplyAssets << 128 \| totalBorrowAssets` (stored totals, as `Morpho.market(id)`) |
| `truth[7]` | Aave WETH `liquidityRate << 128 \| variableBorrowRate` (RAY) |

Tick 0 is emitted inside `openTape`, right after `TapeOpened`, so an RC that subscribes only to `TapeTick` still
receives the opening snapshot.

### 4.4 Encoding rules (`tape/encode_frames.ts`)

1. Logs are sorted by (block, logIndex) and grouped by transaction. **One frame per mainnet transaction**; a frame's
   logs keep their order.
2. Transactions in blocks ≤ `truth[0].block` are already inside the snapshot and are dropped. Transactions after the
   last tick + `tickSeconds` cannot be ticked and are dropped. The meta file counts both.
3. **Tape hash.** `h_i = keccak256(abi.encode(h_{i-1}, chainId, txHash, logIndex, topics, data))`, starting from
   `h_0 = 0`, over every framed log in order (`TapeFormat.chain`). When nothing is dropped it equals the hash over
   the whole `logs.jsonl` (`rawHash` in the meta). The research package should commit this value.
4. Every Aave log is sent. The driver filters re-emission on-chain (§5.6), so the on-chain running hash covers the
   whole tape.
5. Ticks are the truth rows after the first; row 0 is `OpenParams.truth0`.
6. The probe schedule is `redemptions.jsonl` scaled by `--probe-scale-wad` (default 1e15, i.e. 1/1000).
7. The encoder replays the mirror rules (§5.2 of the spec) from row 0 and compares them with every later row. The
   meta reports mismatches.

Output: `encoded.hex` holds `abi.encode(OpenParams, Frame[], Tick[], uint64[] probeTimes, uint128[] probeAssets)`,
and `encoded.meta.json` holds the counts. With `--chunks n` the encoder also writes `chunks/` (the open parameters
plus pieces of n items), because a whole day does not fit in one EVM call's memory in Foundry.

Results on the real tapes (`tape/raw/`, built by `research/build_tapes.py`):

| Tape | Frames | Logs | Ticks | Max logs/frame | Mirror vs archive truth |
|---|---|---|---|---|---|
| kelpdao | 3,813 | 5,153 | 1,083 | 8 | 0 mismatches in 1,083 rows |
| july-train | 9,949 | 12,351 | 5,400 | 9 | 0 mismatches in 5,400 rows |
| july-holdout | 13,555 | 16,650 | 7,560 | 12 | 0 mismatches in 7,560 rows |

## 5. Replay physics

### 5.1 Ordering and idempotency

- `advance(Frame[] frames, Tick[] ticks)` merges the two lists by tape time. A tick at t comes after every frame
  with `tapeTime ≤ t` and before every later frame (`mergeItems` in TS implements the same rule).
- A frame must carry `seq == nextSeq`, and its tape time must lie in (last tick, next tick]. Source blocks never go
  backwards, and a frame's block must be after the last tick's block. A tick must carry `tickNo == nextTickNo` and
  the exact boundary time, and its truth must name the tape's market ids.
- Any violation reverts the whole call, so a batch is atomic. A resent frame is refused with `BadSeq`.
- **Pacing** (`paceSpeed`, 0 = off): an item may not land before `openedAt + clockOffset + (tapeTime − fromTime) /
  speed` on the wall clock (`Early(due)`). This makes the 1× claim checkable on-chain. `shiftClock(s)` moves the
  schedule forward after an interruption, is logged, and can never move it backwards.

### 5.2 Re-emission and the mainnet mirror

For every log of a frame, the driver:

1. extends the hash chain;
2. re-emits the log with `LOG0`..`LOG4` from calldata (same topics, same data), except an Aave update that the
   filter drops (§5.6);
3. if topic1 is a tape market id, updates its mainnet mirror with the spec's rules:
   - Supply adds `assets` (word 0) to supply;
   - Withdraw subtracts `assets` (word 1; word 0 is the caller) from supply;
   - Borrow adds word 1 to borrow;
   - Repay subtracts word 0 from borrow, flooring at zero;
   - AccrueInterest adds `interest` (word 1) to both totals;
   - Liquidate subtracts repaid from borrow, then bad debt from both.

AccrueInterest also advances the **tape supply index** of the role: `index *= 1 + interest·(1 − fee)/supply`. It is
the realized mainnet supply return, which the meter uses for yield. At every tick the mirror is compared with
`truth`: a difference emits `MirrorDrift` and the mirror is resynced. On all three real tapes the difference is zero.

### 5.3 Acting on the clones

Each Morpho action (Supply, Withdraw, Borrow, Repay, Liquidate; AccrueInterest has no clone action) is applied to
the role's market in all four triplets. The triplet order comes from
`tripletOrder(keccak256(abi.encode(tapeId, seq, srcTxHash)))`: `uint256(seed) % 24` selects one of the 24
permutations through the Lehmer code. Each action is a single Morpho call inside try/catch, and it emits
`TapeAction(seq, srcTxHash, kind, market, requested, served)`.

The exogenous lender and borrower is the driver itself. It mints tWETH when it is short, and it keeps 1e27 of mock
collateral per market at a fixed 1:1 price, so its borrowing is never health-limited and never liquidatable. Amounts
are bounded before each call so that nothing reverts:

| Action | Executed amount |
|---|---|
| Supply | the full amount |
| Withdraw | min(request, clone free liquidity, exogenous position) |
| Borrow | min(request, clone free liquidity) |
| Repay | first cancels unserved borrows (§5.4), then min(rest, exogenous debt) |
| Liquidate | repay(repaid + bad debt), then withdraw(bad debt) |

Free liquidity is read from Morpho's stored totals. That is exact, because interest accrual adds the same amount to
supply and to borrow. The position read the same way is a lower bound, because accrual only raises it.

### 5.4 Carve-out and carry-forward

- **Carve-out seeding** (`openTape`). Each clone market is brought to mainnet totals: the exogenous side supplies
  `mainnet supply − what is already there` (the vault's allocation) and borrows mainnet borrow. A second tape
  adjusts the existing state (supply up or down, borrow up or down). So **clone totals equal mainnet at t0** exactly
  (`test_carveOut_cloneTotalsEqualMainnetAtT0`). If the vault alone held more than mainnet supply, the open emits
  `CarveOutShort`.
- **Carry-forward.** A withdrawal or borrow that mainnet served but the clone could not serve (because a vault took
  liquidity out) is kept per market (`pendingW`, `pendingB`) and retried after every frame until it is served
  (`RETRY_*` actions). A later repay first cancels unserved borrowing. Unserved withdrawals are the
  **externality** (§6).

### 5.5 Run demand (`FLAG_RUN_DEMAND`)

While mainnet u ≥ 99% on a role, after every frame, the exogenous lenders of each clone take any free liquidity
above mainnet's: they withdraw `clone free − mainnet free` (`RUN_DEMAND`, bounded by their position). For a Withdraw
frame this is exactly §7.1's "max(mainnet-served, clone free − mainnet free)". It also catches liquidity that a vault
added between frames. Below 99% nothing is swept (`test_runDemand_*`).

### 5.6 Aave filter (`FLAG_AAVE_FILTER`)

A `ReserveDataUpdated` for the tape's reserve is re-emitted only on a change of at least 0.25 pp in
u = liquidityRate / (variableBorrowRate·(1 − RF)), or 5 minutes of tape time after the last re-emitted one. Every
Aave log still extends the hash chain and is counted (`aaveSeen`, `aaveReemitted`). On KelpDAO it keeps **225 of
3,399** WETH updates, which is the data study's figure.

### 5.7 Interest true-up (`FLAG_TRUE_UP`)

The clone IRM does not start in mainnet's state, so clone interest drifts away from mainnet interest. At each tick
the driver accrues every clone market and compares two quantities since that market's last true-up:

- the clone's interest: its borrow total minus `tbaRef`, which follows the exogenous borrower's own borrows and
  repays, so vault flows never count as interest;
- mainnet's interest: the sum of AccrueInterest on the role.

If the gap exceeds `trueUpWad` of clone supply (default 0.5 bp), a labelled exogenous `supply + borrow` (clone
short) or `repay + withdraw` (clone ahead) closes it, and the reference rolls forward. These actions carry
`seq = tickNo` and `srcTxHash = 0`.

### 5.8 Null-vault mode (`FLAG_NULL_VAULT`)

This is the rehearsal of §7.1. The probe is not called, rebalancing is off (no RC is wired), and each tick logs the
per-triplet tracking error `TapeTracking(tickNo, errWad[4])` and keeps the maximum in `maxTrackingErrWad`. A
triplet above `trackingTolWad` (1 bp) emits `TrackingBreach`. Results:

| Tape | Worst \|u_clone − u_mainnet\| | True-ups | Lock times (u ≥ 99%) |
|---|---|---|---|
| synthetic fixture (2 h, stress rates) | 0.133 bp (0.46 bp with the true-up off) | 16 | — |
| **kelpdao (24 h, real)** | **0.056 bp** | 32 | **all 12 clones lock at mainnet's frame: L 19:59:47, M1 20:02:35, M2 20:11:59** |

## 6. Experiment metering

The **WithdrawProbe** holds every share of the four vaults. It is the only depositor, funded with 50 tWETH per
vault. It replays a sealed, append-only schedule `(tapeTime, assets)` whose hash
(`keccak256(abi.encode(times, amounts))`) can be committed in the PreRegistry. After each frame, the driver calls
`onFrame(tapeTime)`:

- requests that are due become open;
- each open request is tried at every vault that has not yet paid it, in the fixed order A, C2, B, D, inside the
  same transaction;
- a vault that refuses is retried at every later frame;
- the first attempt is logged as `WithdrawAttempt(id, arm, tapeTime, assets, ok, errSelector)`, and a later success
  as `WithdrawServed(id, arm, scheduledAt, servedAt, assets, attempts)`.

A request is all-or-nothing (`VaultV2.withdraw`), with gas bounded by `gasPerAttempt`.

The **ExperimentMeter** is checkpointed by the driver after every frame and tick. It integrates exactly over tape
time between checkpoints (left Riemann: the state read at a checkpoint holds until the next). A rebalance that lands
between two frames is therefore seen at the next frame, at most one inter-frame gap late, for every arm alike.

| Metric (per arm) | Definition |
|---|---|
| requests, served, open | requests that came due; paid; still owed |
| first-try failures, failed value | requests refused at their first attempt (count, Σ assets) |
| failed attempts | all refusals, retries included |
| exit time sum and max | Σ and max of (paid at − scheduled at) |
| **stuck seconds** | Σ over refused requests of (paid at, or now − first refusal); `stuckMinutes = stuck / 60` |
| idle%, withdrawable% | ∫ idle dt / ∫ assets dt and ∫ (idle + min(position in L, L free)) dt / ∫ assets dt, in bps |
| yield | Σ over roles of position × (tape supply index growth) / index: earned at mainnet's realized supply returns, never at clone rates |
| drag vs A | A's annualized yield rate − this arm's (WAD per year) |
| **externality** | ∫ (triplet's unserved exogenous withdrawals) dt (wei·s), its peak, and Σ (mainnet withdrawal − clone amount served at once) |

Assets are real assets: idle tWETH plus the adapter's supply in the triplet's three markets at stored totals.

`verdict()` implements the pre-registered rule. B wins only if stuck(B) < stuck(X), where X is whichever of C2 and
D has less stuck time (a tie goes to the one with less idle), and idle%(B) ≤ idle%(X) + 0.5 pp.

On the KelpDAO day (Foundry replay, run 1, `make reproduce` at `0318e8b`; seen data, descriptive) `verdict()` returned
**B wins = false**: the rival was D, with the same 72 stuck seconds as B (a tie, so stuck(B) < stuck(D) fails), at 672
against B's 685 bps idle. Run 2 (slot 1 = E) gives no verdict by design; its E is compared only with its A. The tables
as printed, the winner rule applied pair by pair and the context each row needs (E's idle, B's EARNED period, D beside
B against C2) are in [`docs/research/RESULTS-v1.2.md`](research/RESULTS-v1.2.md) §6; the README's results section
gives them first. None of it is C8 evidence, which is BANK-FORWARD only.

On the synthetic fixture with four static allocations (`FixtureExperiment.t.sol`), arms A (20 in L) and C2 (40 in
L) end with **identical** stuck time (46 min) and an identical externality. While L is locked, L's free liquidity,
not the vault's position in it, bounds every exit. This is the hazard of §2, measured.

## 7. Trust model

| Actor | Can | Cannot |
|---|---|---|
| TapeDriver owner (operator) | open, advance and close tapes, in order; shift the pacing clock forward; set triplets and hooks between tapes; supply each TapeTick's truth and each frame's time and source block | re-apply or skip a frame or tick; replay a frame early when pacing is on; alter a log (breaks the tape hash: `TapeClosed.hashMatches`); alter a truth or re-time a frame (breaks the schedule hash: `TapeAttested.scheduleMatches`, against the value set with `setExpectedSchedule` before the open and committed in PreRegistry); touch vault funds |
| TapeDriver | act as the exogenous lender and borrower on the clones; mint lab tokens | touch any vault position; act outside the 12 clone markets (they are fixed per tape) |
| WithdrawProbe owner | fund the vaults; append to the schedule before the seal | change the schedule after the seal; trigger attempts (only the driver can) |
| ExperimentMeter | — | be written by anyone but the driver (checkpoints) and the probe (outcomes) |
| RevivableLock | `revive()` for anyone: pause then resume RR-AC with the caller's value | anything else: no other function, no fallback, no receive |
| PreRegistry owner | append commitments; commit a future block | edit or remove a commitment; commit a block that is already mined; commit a second seed block (exactly one `SEED_BLOCK` commitment, so no choosing among several revealed seeds: `test_seedBlock_isCommittedOnce_noSecondCandidate`) |
| Anyone | call `revive()`; reveal a committed seed within 256 blocks of its block; emit a vault `Withdraw` with a zero-asset withdraw (each a paid reaction of that vault's RR: see 3.2) | hold lab tokens, so they cannot supply, borrow, repay or flash-loan on the clones or deposit; `forceDeallocate` an arm's funds (2% penalty, no shares to pay it) |

## 8. Failure modes

| Failure | Effect | Handling |
|---|---|---|
| `driver.ts` crashes or the RPC drops | frames stop | rerun: it reads `nextSeq`/`nextTickNo` and continues; `--rebase-after` shifts the clock if late |
| A batch reverts (bad order, early, out of gas) | nothing applied | `driver.ts` re-reads state, backs off and retries; batches shrink under the per-transaction gas cap |
| A Morpho call reverts on a clone | that triplet's action serves 0 | logged in `TapeAction`; unserved withdrawals and borrows carry forward |
| The probe or meter reverts | the frame still applies | `HookFailed(hook, reason)` (`test_driver_survivesARevertingHook`) |
| A truth row disagrees with the mirror | — | `MirrorDrift`, then resync from truth |
| A clone strays from mainnet | — | `TapeTracking` each tick; `TrackingBreach` in null-vault mode |
| RR-AC runs out of funds | control arms stop rebalancing | anyone calls `RevivableLock.revive{value}` (`test_revive_settlesDebtAndRestoresSubscriptions`) |

## 9. Costs (Foundry, measured)

| Transaction | Gas |
|---|---|
| `openTape` (seed 12 clone markets) | 3.91M |
| Frame: AccrueInterest + Withdraw (4 triplets, probe and meter hooked) | 1.05M |
| Frame: one Aave update, re-emitted / filtered | 0.67M / 0.49M |
| Tick: TapeTick + 12 true-up checks + tracking + meter | 1.20M |
| Frame with a probe request (4 vault withdrawals) | 2.19M |
| 50-log burst frame of the fixture (same-block group) | 5.74M |
| Worst case: 50 Morpho actions in one frame × 4 triplets | 6.17M (< 16,777,216, the EIP-7825 cap) |

The meter's checkpoint (12 positions, 4 balances) is most of a small frame's cost. A KelpDAO day is about 3,800
frames and 1,083 ticks, so roughly 4 billion gas on Base Sepolia, which costs little at testnet gas prices.
`driver.ts` sizes each transaction with `eth_estimateGas` and stays under the 2^24 per-transaction cap.

## 10. Operating

Encode a tape (fixtures default to their own folder; a tape under `tape/raw/` needs `--out`). `--null-vault` encodes
the null-vault mode (§5.8) and `--chunks 250` sets the Foundry chunk size:

```bash
npx tsx tape/encode_frames.ts tape/raw/kelpdao --out reports/tmp/kelpdao-tape --pace 1
```

Replay at 1× with `DRIVER` exported as the TapeDriver's address (`jq -r .driver` of the stack's base deployment file):
`npx tsx tape/driver.ts --rpc $BASE_SEPOLIA_RPC --driver $DRIVER --tape reports/tmp/kelpdao-tape/encoded.hex --speed 1
--open --close --rebase-after 60 --account deployer`, and after any interruption run the same command again: it
continues from the chain's `nextSeq`/`nextTickNo`. `--account deployer` signs with the foundry keystore
(`~/.foundry/keystores/deployer`; the password is asked on the terminal, hidden, and the key is decrypted in the
process and never written or logged). The driver's argument rules (`tape/driver.ts` `parseArgs`): keys come in only
through `--account`, which takes a bare keystore name (`cast wallet list`), never a path or a key, and needs a terminal
for the hidden prompt; `TAPE_DRIVER_PK` in the environment and every raw-key flag (`--private-key`, `--pk`, `--key`,
`--mnemonic`, their plural, `=` and glued forms, in any letter case) are refused; `--driver` and `--from` take only a
0x address, `--rpc` and `--tape` refuse a value holding whitespace or 64 or more hex digits, and an argument that is
not a flag is refused. Any key-like value is refused unshown: no error prints a value, only the flag's name or the
argument's position. `--from` sends through an anvil node's unlocked account instead. The Mini's commands, with the
probe's schedule and seal, are in [`docs/operations.md`](operations.md) section 0.4, O4.

Deployment wiring for one stack, in order:

1. Deploy the tokens, the 12 oracles and markets, the vaults and adapters, and the TapeDriver.
2. Allowlist Morpho, the driver, the vaults, the adapters and the probe on all three tokens, and make the driver a
   minter.
3. Call `setTriplet(j, [M1, M2, L])` for each triplet.
4. Deploy the probe, then the meter (it reads the clone ids from the driver).
5. Call `probe.setRecorder(meter)` and `driver.setHooks(probe, meter)`.
6. Fund the probe, then call `probe.fund(50e18)`.
7. Call `probe.schedule(...)`, then `probe.seal()`, and commit the schedule hash.
8. `openTape`.

For RR-AC: configure it, then call `rr.transferOwnership(<lock address computed in advance>)` and deploy
`RevivableLock(rr)`.

## 11. Verification

`FOUNDRY_PROFILE=lab forge build && FOUNDRY_PROFILE=lab forge test` runs the Solidity suites, and
`npx vitest run tape/` runs the TS suites. The anvil end-to-end test needs `anvil` and the lab build.

| Suite | Covers |
|---|---|
| `TapeReplay.t.sol` | byte-identical re-emission of all 1,427 fixture logs; hash chain = committed hash (TS ≡ Solidity); carve-out at t0; null-vault ≤ 1 bp and its dependence on the true-up; permutation per frame seed, recomputed; the 50-log burst |
| `TapeDriverRules.t.sol` | run demand (on, off, below 99%); carry-forward of withdrawals and borrows; true-up both ways and below threshold; every mirror rule including Liquidate; drift resync; Aave filter decisions; ordering, atomic batches and resume; pacing and `shiftClock`; owner-only; re-seeding a second tape; TS permutation vectors and the uniformity of all 24 permutations; lock-down |
| `ProbeAndMeter.t.sol` | four-vault requests in one transaction; retries every frame; exact counts, stuck seconds and exit times; time-weighted idle and withdrawable; yield at tape returns and drag; externality integral; verdict; a reverting hook |
| `FixtureExperiment.t.sol` | the whole fixture with the probe on four static arms: probe and meter agree |
| `KelpdaoReplay.t.sol` | the real KelpDAO day: ≤ 1 bp, the three lock times, mirror = truth at 1,083 ticks, full hash (skipped without `tape/fixtures/kelpdao/chunks`) |
| `RevivableLock.t.sol` | team RR on the real Omni system contract: metered debt, no reactions in debt, `revive()` by anyone, reactions resume; no other power |
| `PreRegistryAndToken.t.sol` | append-only commitments, pinned event, future-block seeds and the 256-block reveal window; token allowlist |
| `LabGas.t.sol` | `test_gas_*` ceilings for the table in §9 |
| `tape/*.test.ts` | the fixture regenerates bit-for-bit; encoding, hash, truth layout, merge order, drops, scaling; `driver.ts` on anvil: open, stop after 400 items, hand the TapeDriver to a keystore-decrypted account, resume and close signing with it, with a matching hash; the keystore reader (scrypt and pbkdf2, wrong password, tampered ciphertext, the hidden prompt) and the refusal of a key in the environment or on the command line |

## 12. Decisions

- **D-L1.** The exogenous lender and borrower is one address, the driver, with oversized mock collateral at a fixed
  price. Clone borrowing is never health-limited, and no clone position can be liquidated.
- **D-L2.** Aave filtering is done on-chain, not in the encoder, so the on-chain running hash covers the whole
  committed tape.
- **D-L3.** The true-up compares interest only (through `tbaRef`), so a vault's deliberate flows are never undone.
- **D-L4.** A repay cancels unserved borrowing before it repays real debt. The exogenous borrower's net position
  then follows mainnet's.
- **D-L5.** The run-demand rule is a post-frame sweep. For Withdraw frames it is identical to §7.1's formula, and it
  also catches liquidity that vaults add between frames.
- **D-L6.** Hooks run inside try/catch: a metering bug can never stop or corrupt the replay.
- **D-L7.** Tick 0 is emitted at the open, after `TapeOpened`. RCs therefore need no extra subscription for the
  snapshot.
- **D-L8.** `RevivableLock` accepts the ownership in its constructor. Its only function is `revive()`.
- **D-L9.** The seed block is committed only while it is still in the future, and anyone can reveal the seed within
  256 blocks. There is exactly one seed-block commitment (a second one reverts, and the kind cannot be used with a
  plain `commit`), so the operator cannot commit several future blocks and keep the seed it likes; `seedBlock()` returns
  the official one. If nobody reveals it in time, the seed is still keccak256(abi.encode(blockhash(X))), checkable
  off-chain.
- **D-L10.** The meter values positions at Morpho's stored totals and credits yield at the tape's realized supply
  returns. Clone IRM rates, which are an artifact of the replay, never enter the score.
- **D-L11 (review 2026-12).** The tape hash binds the logs only. The TapeTick truth (which FR-LAB adopts as u_T, hence
  labels, CP\*, scores and the tier) and every frame's time and block are operator inputs, so the driver keeps a second
  chain, the **schedule hash** (`TapeFormat.chainTick` over truth0 and every tick, `chainFrame` over every frame header,
  in replay order). The encoder computes it (`encoded.meta.json` `scheduleHash`, `tape/encode_frames.ts scheduleHash`);
  it is committed in PreRegistry next to the tape hash and set with `setExpectedSchedule` before the open; `closeTape`
  emits `TapeAttested(tapeId, scheduleHash, scheduleMatches)` next to `TapeClosed`. `test_scheduleHash_*`.

## 13. Limits

- The rules of §5.4 to §5.7 are modelling choices (Appendix A of the spec). Each one can be switched off per tape,
  and the null-vault rehearsal bounds their effect, but they remain choices.
- Clone interest is trued up to mainnet's at 80 s granularity. Between ticks the clones accrue at their own IRM
  state.
- The probe's requests are all-or-nothing. A depositor that would take a partial exit is not modelled.
- `redemptions.jsonl` and the probe scaling are proposals: the research package must still produce the
  pre-registered redemption tape.
