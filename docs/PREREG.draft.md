# Foresight pre-registration: DRAFT (from spike S0.1)

**Status:** draft, 2026-12-02. This draft becomes `PREREG.md` when its sha256 is committed through `PreRegistry`
(`Committed(kind = PREREG, hash, uri)`), before the official KelpDAO run and before the FR-MAIN weights go live.
Anything still marked **DECIDE** (1–4) must be settled first. Numbers come from
[`docs/research/S0.1-skill-report.md`](research/S0.1-skill-report.md).

## 1. What is being tested

| ID | Claim | Kind of evidence | Expected from S0.1 |
|---|---|---|---|
| P1 (primary, AI) | Online learning inside `react()` lowers q90 pinball loss against its own frozen copy (FROZEN = end-of-warm-up weights, live θ) | bank (twin), KelpDAO (on-chain, twin-reproduced), MAIN-FORWARD | **Holds**: bank −13.0% [−14.0, −11.9]; holdout −8.3% [−12.7, −3.8]; KelpDAO −33% [−48, −11] |
| P2 (primary, calibration) | q90\* is calibrated: pooled coverage in [0.86, 0.94] for each kind; per market reported | all kinds | **Holds**: 0.895–0.901 pooled; per market 0.84–0.90 on the bank |
| P3 (vault, spec §7.2) | B wins only if stuck-minutes(B) < min(stuck-minutes(C2), stuck-minutes(D)), with idle(B) ≤ that arm's idle + 0.5 pp | KelpDAO on-chain at 1×, once | **Unlikely / noise**: under TRIM-only, B ≈ A within one tick on KelpDAO in the rough counterfactual |
| S1 (secondary) | The model beats CP\* | e-process (anytime) and bank L90 CI | **Does not hold**: bank 1.25× [1.24, 1.27], worse in 31 of 31 markets; holdout 1.12× |
| S2 (secondary) | Recurrence helps: ESN beats LIN | bank L90 CI | **Does not hold**: bank 1.17× [1.16, 1.18]; holdout 1.10× |
| S3 (descriptive) | Earlier warnings: recall (≥ 12 min), median lead and false-alarm hours at τ ∈ {0.95, 0.99}, against CP\* and the hand rule | bank, KelpDAO | Higher recall only at 1.6–2.2× the false-alarm time (bank), so no claim |
| S4 (descriptive) | Ablation of the † features f6, f7, f8, f10 | bank | They hurt: dropping all four lowers loss by 5–11% (see §4) |

A secondary claim is stated as true **only** if its verdict rule (§5) is met. Every result is published,
whatever its outcome.

## 2. Frozen artefacts (hashes are committed on-chain)

| Artefact | Value |
|---|---|
| Model and twin code | `research/` at the commit that adds this file. The bit-exact reference is `src/brain/ReferenceBrain.sol` plus `twin/` (S0.8); `research/model.py: FixedBrain` emulates the same formats to measure quantization |
| Config | `research/config.json`, sha256 `a2cc4ea94189a0e639066a9446d054bbe526c8ed9840058ea1a20188c5f1165d` (S0.1 draft; recompute after the DECIDE items) |
| Tapes | `tape/raw/{july-train, july-holdout, kelpdao}/manifest.json` sha256 values (below); `tape/raw/bank-v0/manifest.json` (sha256 `b8577f4602b3ff2e64989bb944c745bfe8d83b17c6cb0589420833fd22fb016d`; 702 episodes, each with its own logs/truth sha256) |
| Reservoir seed | keccak256(blockhash(Lasna block X)), with X committed in `PreRegistry` before block X is mined. The S0.1 seed is provisional |
| Initial weights | Persistence (q90 = u + 0.02 through the centred f1). weightsHash `0x1e42f5da3061331c258b84be84b0a911017ffaa16336f8f9df850b3045d92007` (seed-independent) |
| End-of-warm-up weights | Recomputed by the twin with the committed seed. The on-chain July warm-up must reproduce that hash bit-exactly |

Tape hashes (sha256 of `logs.jsonl` / `truth.jsonl`):

| Tape | logs.jsonl sha256 | truth.jsonl sha256 |
|---|---|---|
| july-train | `bc49d509b1abf96b7393cb94f13453aca6641fd5053b0fe878faed5a6e734b44` | `140485631011cf71f641e65e3f668a92009fd96cceb95f01d81b59a9f2fb892d` |
| july-holdout | `b3a3adadae96e4380bc234f00e4055dcd9b303926415a25bcacaab03b6be230f` | `58cf13b9b715cbc95099b77f082a9e5ba1c468c19671fa111b008f16e9c2d078` |
| kelpdao | `a2ab0261fc40104f6eefecbf27ab7d50f0ff7405ae53483f4744a124877391e6` | `9cc35e46eacf76910786e867686025b50de59397641df3047a5867dbcc5d41ab` |

## 3. Hyperparameters (chosen on july-train only; spec §4)

| Parameter | Value | How it was chosen |
|---|---|---|
| Tick | 80 s (TapeTick); Cron100 on mainnet | spec |
| H | 12 ticks (16 min) | Lexicographic rule on july-train: recall at q\* ≥ 0.99 with ≥ 12 min lead, then false-alarm hours, then L90 ratio to CP\*. H = 12 and 16 tied on recall; 12 had fewer false alarms |
| Leak shift s | 2 | L90 on july-train, grid {1, 2} |
| η (q90 head) | 0.01 | L90, grid {0.01, 0.02, 0.04}. This is the lower edge of the grid (see DECIDE-2) |
| γ (ACI) | model 0.001, LIN 0.001, CP\* 0.001 | L90, grid {0.001, 0.002, 0.005, 0.01}. This is the lower edge of the grid |
| LIN η | 0.005 | L90, grid {0.005, 0.01, 0.02, 0.04, 0.08, 0.16} |
| Hand rule (FR-BASE / D) | a = 0.94, b = 0.01, on CP\* with γ = 0.001 | L90, a ∈ {0.92, 0.94, 0.95, 0.96, 0.97, 0.98} × b ∈ {0.01, 0.02, 0.04, 0.08} |
| Head | NLMS pinball, τ = 0.9, ε = 2⁻⁴, clip ±8, pooled across markets, bias frozen after warm-up | spec |
| θ clamp | [−0.2, 0.3], θ₀ = 0 | spec |
| Features | f1–f10, centred and scaled with the July constants in `config.json` | spec; **see DECIDE-1** |
| Forecast scoring | q\* clamped to [0, 1] before scoring | S0.1. Labels are in [0, 1], so the clamp never hurts, and it gives \|Δ\| ≤ 0.9 |

Every predictor family had the same budget of 24 configurations (the CP\* spec grid has 4; a budget-matched
24-config CP\* grid is reported next to it).

## 4. Open decisions (settle before committing)

- **DECIDE-1: † features.**
  - On july-train alone, dropping f6, f7, f8 and f10 lowers the model's prequential loss by 6.8%. Dropping f10
    alone lowers it by 6.0%. Out of sample the gains are 7.6% (holdout), 11.4% (KelpDAO) and 5.0% (bank).
  - Option A (spec as written): keep all ten features and publish the ablation.
  - Option B (recommended, justified on july-train only): drop all four † features, which also removes the
    look-ahead criticism.
  - Either way, the ablation stays a reported analysis.
- **DECIDE-2: η grid.**
  - The July optimum is at the grid's lower edge. η = 0.0025 improves every set (bank: 1.07× CP\* instead of 1.25×) but does not change any verdict.
  - Option A: keep η = 0.01.
  - Option B: re-tune on july-train over {0.0025, 0.005, 0.01} before the commit.
- **DECIDE-3: the CALIBRATED loss gate.**
  - The model fails ΣL_model ≤ 1.05·min(ΣL_CP\*, ΣL_LIN) overall. Over a rolling 8×64-label window the condition
    holds in 31% of windows on the holdout, 51% on KelpDAO and 14% on the bank, so the tier would flap.
  - Option A: add hysteresis on the ratio (for example, open at ≤ 1.05 and close at > 1.10), and accept "mostly
    CLOSED, reason INFERIOR".
  - Option B: gate TRIM on integrity plus calibration only, since TRIM is non-extractive, and keep the loss test and
    the e-process for EARNED.
- **DECIDE-4: e-process scaling.**
  - As specified (λ ∈ [0, ½] on raw Δ ≈ 1e-3), the e-process has zero power: even a model 20% better than CP\*
    would need about 140k labels.
  - Option A: keep it, and state plainly that EARNED cannot open in the project's lifetime.
  - Option B (recommended): use Δ_t / c_t with the predictable bound c_t = 0.9 · mean_k |q_CP\*,k − q_model,k|,
    fixed at commit. Validity under H0 is unchanged (Ville on each lane), and its power is real (S0.1 §3.6).
  - Under both options the current model would not reach E ≥ 10, because its observed edge is negative.

## 5. Verdict rules

- **P1 holds** if L90(model)/L90(FROZEN) < 1 with the 95% block-bootstrap upper bound < 1:
  - on bank-v0, and on the official KelpDAO run as reproduced by the twin;
  - MAIN-FORWARD is reported continuously, with its CI once n/H ≥ 100.
- **P2 holds** if the pooled coverage for a kind lies in [0.86, 0.94]. Per-market and per-stratum coverage (u ≥ 0.95;
  a flow ≥ 25% of free liquidity in the last 4 ticks) is reported without a pass/fail rule.
- **P3 (spec §7.2)**:
  - B wins only if stuck-minutes(B) < min(C2, D) and idle(B) ≤ that arm's idle + 0.5 pp.
  - C2's floor and D's (a, b) are tuned in the bench so their July idle% matches B's within 0.5 pp.
  - Externality, meaning the served shortfall of the triplet's exogenous withdrawers, is shown next to the verdict.
- **S1 holds** only if min_j E_j ≥ 10 for some kind (anytime-valid, P(false) ≤ 0.10), or the bank-v0 L90 ratio to
  CP\* has its upper bound < 1. The SKILL badge needs E ≥ 20.
- **S2 holds** only if the bank-v0 ESN/LIN upper bound < 1.
- **S3** is descriptive. "Earlier warning" may be claimed only where recall (≥ 12 min) is higher **and**
  false-alarm hours are no higher than the comparator's at the same τ.
- **Block bootstrap:** blocks of 64 consecutive labels, resampled within market (strata), 2,000 resamples,
  numpy seed 7.

## 6. Data kinds

| Kind | Source | Use |
|---|---|---|
| TAPE-TRAIN | july-train (2025-07-14 00:00 – 07-19 00:00 UTC, blocks 22,913,695 – 22,949,536) | warm-up and all tuning |
| TAPE-HOLDOUT | july-holdout (07-19 – 07-26, blocks 22,949,537 – 22,999,594) | twin only; never tuned on |
| TAPE-TEST | kelpdao (blocks 24,906,625 – 24,913,825) at 1×, run once on-chain | P1, P2, P3 |
| BANK | bank-v0: 702 episodes from the §7.3 rule over 2024-01-01 – 2026-11-30, excluding training and the KelpDAO day | P1, S1–S4 (twin) |
| BANK-FORWARD | episodes after 2026-11-30, mined by the same rule | P1, S1 (twin), forward only |
| MAIN-FORWARD | live FR-MAIN | P1, P2, S1 |

**Order on-chain and in the twin:**
1. Warm-up on july-train.
2. Freeze the head bias.
3. Run the holdout week, then KelpDAO.
4. Run the bank in chronological order, starting from the end-of-holdout state.

The reservoir, EWMAs and ring reset at every tape change (`resetSlots`); weights and θ carry over. E restarts at 1
for each kind.

## 7. Arms (spec §7.2)

| Arm | Strategy | Scheduler | Parameters |
|---|---|---|---|
| A | team Equalize | RR-AC | team `example.json` |
| C2 | STATIC floor, q90 := u_now | RR-AC | staticFloorBps tuned to B's July idle ± 0.5 pp |
| D | FORECAST from CP\* + hand rule (a = 0.94, b = 0.01), PREPOSITION always | RR-D + ack-gated poke | floor 1500, maxExtra 3000, outflowCap 2000, liqSafety 500; (a, b) or floor re-tuned to matched idle |
| B | FORECAST from FR-LAB, tiered (CALIBRATED → TRIM; EARNED → PREPOSITION) | RR-B + ack-gated poke | as D |

## 8. Known weaknesses, disclosed in advance

- S0.1 found the model worse than CP\* out of sample (bank 1.25×). Most of the online-vs-frozen gain is the model
  re-fitting away from July weights that do not transfer; it is not skill beyond persistence.
- 633 of the 701 Morpho bank onsets go from u < 0.95 to ≥ 0.99 within one RR minGap. No predictor warns on those,
  so per-episode recall is low for every arm.
- With 5 KelpDAO events and 9 July-holdout events, per-tape event metrics have no power. Only the bank can support
  S3.
- bank-v0 truth comes from an exact mirror, spot-checked against archive calls. Its windows include 3 markets, not
  the lab triplet.
- The reservoir seed used in S0.1 is provisional. The verdicts were the same for all 25 seeds tried (S0.1 §3.8).
