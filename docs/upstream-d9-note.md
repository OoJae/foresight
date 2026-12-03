# Upstream note on D9: DRAFT for the user to post

> **DRAFT, not posted.** Written for the maintainers of
> [`Reactive-Network/morpho-vault-v2-reallocation`](https://github.com/Reactive-Network/morpho-vault-v2-reallocation)
> (pinned here at `bf6f162`). The user reviews it and posts it themselves, as an issue or a discussion; nothing in this
> repo posts it. Simulation numbers are from our offline research simulation (float, on data our earlier studies had
> already seen) and carry their study label (S0.1c, S0.1d, S0.1e); the KelpDAO facts are from archive reads (our spec
> v1.1 §2 and data study); the config values are from your `deploy/example.json`. The text keeps to spec v1.2 §11 and
> is checked by `ops/claims_lint.ts`.

---

**Title:** Supply runs by other lenders reach the allocator only through the vault's own flows or the heartbeat: a
guarded trigger, a static floor, and a small `poker` role

Hello, and thank you for the allocator and its design notes; we build on them unmodified.

## 1. The blind spot

Your D9 ("No self-triggering subscriptions") and §3.1 rule out watching Morpho `Supply`/`Withdraw`, because every
executed run makes the vault's adapter emit them (review finding B2). The consequence, with the shipped
`deploy/example.json` (`"watchMarkets": []`, `"heartbeatBlocks": 21600`, about 4.8 h; `"minGapBlocks": 900`, about
12 min), is that a supply run by other lenders in the vault's markets reaches the scheduler only through the vault's
own `Deposit`/`Withdraw` or the heartbeat. Market watching, when turned on, adds `Borrow`/`Repay`/`Liquidate`, which a
pure supply run does not emit.

The case we studied is 2026-04-18 (KelpDAO): curator vaults pulled 25,133 ETH out of two big Morpho WETH markets on
Ethereum with no liquidations, and Aave's WETH market and four Morpho WETH markets passed 99% utilization within 27
minutes (19:45:23 to 20:11:59 UTC).

## 2. The guard: watch `Supply`/`Withdraw`, ignore your own adapter

The loop D9 avoids comes from the vault's own adapter. A reactive contract can watch `Supply` and `Withdraw` on the
vault's markets and drop every event whose `onBehalf` is the vault's adapter: those events only update a mirror of the
vault's own position, never the trigger. The vault's own runs then cannot trigger the next run, and other lenders' exits
can. In our implementation the adapter is a per-market config field (`ownAdapter`, `src/reactive/IForesightReactive.sol`)
and the filter sits in the reactive contract's event handler; the same guard works without any forecasting, as a plain
threshold on other lenders' net withdrawals.

This closes the gap for a vault steered by Foresight, while it has authority; the guard is offered upstream. It needs
no change to your allocator or strategy code: our contract calls your `ReallocationReactive.poke(chainId, vault)`, and
your own state machine (`dirty`, `inFlight`, `minGapBlocks`, `maxAttempts`) still decides whether a request goes out.
We ran this nested poke (our reactive contract calling your RR inside its own `react()`) on Lasna → Base Sepolia
against your allocator in its shipped configuration; the transactions are listed in our README (S0.2).

## 3. What a triggered run should do: our simulation says a floor, not speed

We measured this in a rough tick-level sketch of a vault on bank-clean, 398 calendar-disjoint stress episodes mined
from Ethereum Morpho and Aave WETH markets (S0.1c §8). It is a sketch: no interest, no partial fills, and stuck time
sits in only 2–22 of the 398 tapes, so the intervals are wide.

- **Speed alone did not help.** Poking `EqualizeUtilizationsStrategy` on supply runs, with no withdrawable floor, gave
  +199 stuck-minutes against the unpoked bot (95% CI −76 to +501; 3 of the 8 episodes that differed favoured the
  poke) at 1× withdrawals. Equalize moves the vault's liquidity toward markets above the target utilization, which
  during a supply run is the market being drained.
- **The trigger runs the vault sooner, after the move (S0.1e §10, §11; no forecasting).** In our simulation, our
  trigger ran the vault about a minute after a market's utilization crossed 95% (median 1.3 minutes, against 61 with
  your shipped config, a figure set by the simulated depositors' own withdrawals); in 85% of crunches the first run
  still came after the market reached 99%, and reacting sooner did not reduce stuck time (+152 stuck-minutes, 3 of the
  8 episodes that differed favoured the poke, p = 0.73). This is the ungated trigger, as in our lab's trigger-only arm;
  in our gated vaults a poke also needs an open gate, which was open at 41.5% of bank onsets (S0.1e §5).
- **A static withdrawable floor had the least stuck time, at an idle cost.** A floor on what the vault can pay out (idle plus the
  liquidity market's withdrawable), with permission to pull liquidity back from other markets, had the least stuck
  time: 47 against the bot's 331 stuck-minutes at 1× (paired difference −284, 95% CI −560 to −53), and 625 against
  1,000 at 5× withdrawals (−375, CI −724 to −64). It held 1.0 pp more idle at 1× (4.84% against 3.88%) and 0.8 pp more
  at 5× (2.99% against 2.17%). Our pre-declared rule allows 0.5 pp of extra idle, so by that rule it is not a win; at
  1× only 7 episodes differed (6 favoured the floor, exact sign test p = 0.125, not significant). At 5× it had less
  than the bot in 9 of the 10 episodes that differed (p = 0.021).
- **Among static floors, the one with pull-back had less stuck time.** The same floor without permission to pull liquidity back had 152
  stuck-minutes at 1×; at 5× the floor with pull-back had less stuck time in all 8 episodes that differed (−384
  stuck-minutes, exact sign test p = 0.008, +0.36 pp idle; S0.1e §10). That compares two static floors on data our
  studies had seen; it is not a forecasting result.
- **Forecasting the floor added nothing.** Sizing the same floor by a forecast (ours or a tuned conformal rule's) or by
  current utilization showed no benefit over a static floor of the same idle (S0.1d).

So the suggestion is engineering, not AI: the guarded trigger above, and, for curators who accept the idle, an
optional static withdrawable floor in the strategy, stated with its cost. Our `ForesightStrategy`
(`src/vault/ForesightStrategy.sol`) has a STATIC mode that implements this floor with pull-back, wrapped around your
Equalize, and a fuzz test (`test/vault/ForesightDominance.t.sol`, through your real `_shape` and `execute`) checks that
after every run the vault is at least as liquid as your bot would have left it from the same state. It is MIT, like
your code, if any of it is useful.

One caution we owe you: a poke makes your strategy run sooner than its own schedule would, at most once per its minimum
gap. Our sketch shows that sooner runs of plain Equalize can hurt, which is why our vaults pair the poke with a floor.

## 4. A minimal `poker` role, so that no ownership transfer is needed

Today `ReallocationReactive.poke` is `onlyOwner`, so to poke your scheduler our contract must own the RR instance
(`transferOwnership`). That hands a third party every owner power over the vault's scheduler (vault params, market
watching, pause, `withdrawNative`). A narrow role would avoid it:

```solidity
mapping(address => bool) public isPoker;
event PokerSet(address indexed poker, bool enabled);

function setPoker(address poker, bool enabled) external onlyOwner {
    isPoker[poker] = enabled;
    emit PokerSet(poker, enabled);
}

/// @notice Marks the vault dirty and sends if the state machine allows. Unlike the owner's poke it does not reset
/// `attempts`, so it cannot override retry exhaustion; min gap, in-flight and pause rules apply unchanged.
function pokeAsPoker(uint256 chainId, address vault) external {
    if (!isPoker[msg.sender]) revert Unauthorized();
    if (paused) revert Paused();
    Vault storage v = _active(chainId, vault);
    v.state.dirty = true;
    _maybeSend(v);
}
```

On Reactive the caller of `pokeAsPoker` is a reactive contract calling from its own `react()`, which we have shown
works on Lasna. The owner keeps every other power and can revoke a poker at any time; each change is an event. The worst
a poker can do is make the vault run as soon as your own state machine allows, which is what a flow or a heartbeat
already does, and make the RR pay for the callback of each send it allows: at most one per min gap.

## 5. What we are not claiming

The trigger needs no forecasting, and in our simulations forecasting did not protect depositors better than a static
floor or a tuned rule. In our float simulation (S0.1c), our learner is not distinguishable from a well-tuned conformal
rule on the July holdout and bank-clean. We publish that record, and the forward mainnet record will test it on data
nobody tuned on.

Thank you for reading. Code, tests and the full study reports are in our repository; we are happy to open a pull
request for the `poker` role if you would like one.
