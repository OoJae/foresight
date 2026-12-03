# research/v12 declaration addendum 5: D-9 under spec decision D43 (POST HOC design change), and the E_chain exclusive count

**Date:** 2026-12-03. **Package:** build plan v1.2, P6. **Status: POST HOC, declared before running.** Spec decision
D43 (orchestrator, 2026-12-03) was made **after** D-9's declared run missed its tolerances (DECLARE-3 §2;
`results/parity.json`, sha256 `10855b20dc098192d53253e7761e041913b5bda21f0c52f350bfc7f296f673e5`) and after
DECLARE-4's post-hoc diagnosis (`results/parity_posthoc.json`, sha256
`d1df86028a12e824d282e35ef64d4756d6e78932a7e6818dfa3e039d1389a04d`). D43 changes the design (the clamp range of the
committed lanes), not a tuned value. This addendum was written and hashed into `declare_record.json` before
`parity_d43.py` or `echain_excl.py` touched a tape, a cached forecast or an S0.1c output; both were tested on synthetic
data only (`tests/test_parity_d43.py`). Nothing in DECLARE.md to DECLARE-4.md changes. `parity.py`,
`parity_posthoc.py`, `vault_v12.py` and their outputs are untouched; D-9's declared verdict (DECLARE-3: outside the
tolerances) stands and is quoted first wherever a D43 number is quoted. The D-9 tolerances are unchanged.

## 0. What was known when this was written (disclosed)

- Every output of DECLARE.md to DECLARE-4.md (`docs/research/S0.1e-v12-tooling.md` §1–§13), in particular: under spec
  D24 the chain mode misses D-9 (ENS L90 +1.29% july-train, +0.78% holdout; KelpDAO ENS coverage 0.903 → 0.833; the
  e-process path off by up to 1.87 in log10 E, KelpDAO's peak 1.86 → 0.19; B's KelpDAO tier ticks differ after tick
  375; every expert's coverage off by 0.2–0.46 pp on july-train; ESN/ESN-FRZ +0.12% / −0.41%); the clamp-only mode
  gives KelpDAO ENS coverage 0.825; post hoc A5: ENS coverage at locked labels 0.63 / 0.64 / 0.96 (float) against
  0.31 / 0.03 / 0.80 (chain), CP1 unchanged.
- The phase B verifier's findings: the chain rows carried the float-twin study label; no 32,768-run fuzz is recorded;
  E_chain's counters are an upper bound on runs the poke caused; the run-order wording; the interval notation.
- D43's text (§1).
- **One consequence is known before running (a derivation; the run checks it, §1).** For one expert, `q15Wide` and
  `q15Clamped` differ only where the lane exceeds 32,768 ≥ y_Q15, and there neither commit is a miss; so the expert's
  ACI path is the same under both, and min(wide lane, 32,768) equals the clamped lane. Under the declared metric,
  which clips every forecast to [0, 1] (S0.1c's scoring), every expert's and FRZ's D-9 row under D43 therefore equals
  parity.json's chain row. **The experts' declared misses and the ESN/ESN-FRZ miss stand under D43 whatever the run
  gives, so D43's overall D-9 verdict is "outside" in advance.** The open questions are the ensemble's rows (L90 and
  coverage), the KelpDAO tier-change ticks and the e-process path; §1 declares that subset's verdict separately.

## 1. `parity_d43.py`: D-9 under D43

**D43 (as given by the orchestrator, 2026-12-03).** Every committed forecast lane (CP1, CP2, CP3, ESN, LIN in MODEL;
CP1 and the published lane in BASELINE/TRIGGER) and the mixed ensemble lane 192 are clamped to [0, 65,535] in Q15
(about [0, 2)), half to even, by a new `Q.q15Wide(int256 qQ24)`; `mix = q15Wide(udivHE(num ≪ 9, den) + θ_ENS)`.
Labels stay in [0, 32,768]. Scoring (loss10, ACI, coverage, Hedge losses, e-process, evaluate) runs on the lane values
unchanged. Only the value that leaves the chain is clamped: the store receives min(lane, 32,768). FRZ's int16 θ lane
and the brain inputs are unchanged.

**Implementation** (the script's docstring is the full definition):
- `q15_wide_np(q) = rshift_halfEven(clip(q, 0, 65,535·2^9), 9)`, equal to clamping after rounding.
- `run_tape_q` and `halla_q` are parity.py's chain branch (`run_tape`, `halla_tape`, `aci_q24`) with the commit
  function as a parameter; everything else (Q24 parameters, integer ACI, integer Hedge, Q15 weight cache, `udivHE` mix,
  float NLMS heads with η at its Q24 value, run order: july-train cold, freeze, holdout continuing, KelpDAO from the
  end-of-train state) is parity.py's.
- **FRZ** keeps `q15Clamped` (D43's list does not name it); FRZ under `q15Wide` is computed beside it
  (`esn_frz_wide`, information). By the derivation above both have the same θ path (checked).

**Modes.** off (parity.py's float mode); chain (spec D24: `run_tape_q` with `q15Clamped`); **d43** (`q15Wide` for
CP1–CP3, ESN, LIN and ENS; Hedge losses `loss10(y, lane)`); d43_hcap (information: d43 with the Hedge losses on
min(lane, 32,768), the way S0.1c's float Hedge scored clipped experts; it locates any difference left between d43 and
the float design).

**Stop rules** (otherwise no number is produced): (1) off equals S0.1c's twin bit for bit (every expert, ESN-FRZ,
HALLA and its weights, all three sets); (2) `run_tape_q` with `q15Clamped` equals parity.py's `run_tape` chain mode bit
for bit (every predictor, the raw mix and the weights, all three sets); (3) the chain-vs-off L90 and coverage numbers
equal parity.json's declared ones exactly. **Recorded, not a stop rule:** the derivation check (every expert and FRZ
under d43 and d43_hcap, capped at 32,768, equals chain bit for bit; FRZ's θ path is the same under both commits); if it
fails the write-up says so.

**Metrics.**
- **Declared (primary; DECLARE-3 §2 unchanged), d43 against off:** L90 within ±0.1% and pooled coverage within ±0.2 pp
  per predictor (CP1, CP2, CP3, ESN, LIN, ENS, FRZ) per set (`parity.compare_set`: float labels, the committed values
  / 2^15, both sides clipped to [0, 1] as S0.1c scores); ESN/ESN-FRZ within ±0.1% (holdout, KelpDAO); KelpDAO
  tier-change ticks of B and D under boards (a) and (b) equal (`parity.gate_ticks`); the scaled-Δ e-process of ENS
  against CP1 within 0.05 log10 E at every step on each set (`parity.eproc_paths`). Two verdicts:
  `all_within_tolerance` (every tolerance; "outside" in advance, §0) and **`ens_subset_within_tolerance`** (ENS L90 and
  coverage on each set, the four KelpDAO tier-change tick lists, the e-process path on each set). Because this metric
  clips, a lane and its store value min(lane, 1) score identically under it (checked: `store_equals_lane_under_declared_metric`).
- **Lane (information):** d43 and d43_hcap scored on their lane values unclipped (what ForesightScore scores under D43)
  against off as S0.1c scored it (clipped): L90, coverage, ESN/ESN-FRZ (with FRZ and with FRZ wide), KelpDAO tier ticks
  and the e-process on streams whose forecasts are not clipped. The tolerances are printed beside it; it has no
  verdict.
- **Store value:** per predictor and set, the market-ticks whose lane exceeds 1 (where the store value differs from the
  lane), at locked labels too, and the largest lane.
- **A5 (as DECLARE-4):** coverage of ENS and CP1 at market-ticks whose label is 1 and at the rest, for off, chain, d43
  and d43_hcap on each set; on KelpDAO the scaled-Δ bets of ENS against CP1 (steps with d ≤ −0.999, d ≥ 0.999, the
  mean bet, max log10 E) for off, chain, d43, d43_hcap and d43 on its lanes.
- **KelpDAO gate:** for every mode and both metrics, the change ticks, equality with off, ticks with a different
  state, the state at ticks 347, 358 and 367, and the changes after tick 375.
- **E-process path:** per set and mode, max and end log10 E, max |Δ log10 E| against off and the steps beyond 0.05; on
  KelpDAO, log10 E at ticks 331, 347, 358, 367 and the tick of the peak.

Every number is reported whichever way it lands; nothing is re-tuned. Study label: "S0.1e (chain-semantics
recomputation in Python, spec D43, seen data, descriptive; POST HOC design change)".

## 2. `echain_excl.py`: the exclusive count behind "49.8%" (POST HOC count)

vault_v12.py's `pokes_made_a_run` and `pokes_led_to_executed_run` count a poke at every tick where the minimum gap had
elapsed, including ticks where the vault's own flow, a watched-market flow or the heartbeat would have run the vault at
that tick, so "1,329 of 2,671 (49.8%)" is an upper bound on runs the poke caused. `echain_excl.py` re-runs E_chain with
`sim_x` = `vault_v12.sim` plus three counters (nothing else changed): at tick k, **other** = the run decision before the
poke is looked at ((a watched-market flow or the vault's own served withdrawal) with the gap elapsed, or the heartbeat
due); an **exclusive** executed run is a poke-made run with other false that executed. Reported per set (bank-clean 1×
and 5×, KelpDAO board b 1× and 5×): material publishes, pokes delivered, pokes that made a run, executed runs
(vault_v12.py's numbers), exclusive runs, exclusive executed runs, coincident executed runs, both shares of material
publishes, and episodes with an exclusive executed run. Even an exclusive run is a count of ticks, not a counterfactual
effect (a poke-made run resets the gap and the cooldown). **Stop rule:** per episode `sim_x` gives `vault_v12.sim`'s
outputs exactly, and the summed counters equal vault_v12.json's E_chain `trigger` block. Study label: "S0.1e (float
twin, seen data, descriptive; POST HOC count)".

## 3. `prereg_numbers.py` (no seen data; not locked)

It gains: a chain-semantics study label for parity.json's chain rows (spec D24) and one for parity_d43.json's rows
(spec D43, POST HOC); the D43 ENS numbers that the write-up quotes; `fuzz.runs` (32,768) moved to `checked: false`
(the quote matches `docs/vault.md` §2.3, but no run with 32,768 fuzz runs is recorded: `foundry.toml` sets 512 and
4,096); and the E_chain share with the exclusive count beside it.

## 4. Script hashes at the time of hashing (FV5)

| Script | sha256 | Role |
|---|---|---|
| `research/v12/parity_d43.py` | `03560907c2a4be3374f3ce9a56586fd3d4da7130772c2000b506ed46b4bad637` | §1 |
| `research/v12/echain_excl.py` | `bfb395748fc0c397d51e0b4f110776187e44a5322fcda0cb0b06038321ce7892` | §2 |

Imported and unchanged (declared in DECLARE-3 §6): `v12_common.py` `d2ecd843…df32`, `twin.py` `e7c7f9df…84aa`,
`parity.py` `88bd313e…ed14`, `vault_v12.py` `3035520a…dabc`, `boot.py` `1f8b0038…e085`.
