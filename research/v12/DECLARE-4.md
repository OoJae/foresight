# research/v12 declaration addendum 4: POST HOC variants of D-9

**Date:** 2026-12-03. **Status: POST HOC.** Written after the declared run of `parity.py` (DECLARE-3.md §2, sha256
`88bd313e…ed14`) had printed its output (`results/parity.json`, sha256 `10855b20dc098192d53253e7761e041913b5bda21f0c52f350bfc7f296f673e5`),
and after `vault_v12.py` and `w0_blind.py` had run. Hashed into `declare_record.json` before `parity_posthoc.py` ran.
Nothing in DECLARE-3 changes: `parity.py` and its output are untouched, its numbers are the declared D-9 result and are
printed first, and its verdict (`all_within_tolerance`) stands.

**What was seen.** Under DECLARE-3 §2 the chain mode missed the tolerances: ENS coverage on KelpDAO −6.9 pp, ENS L90
+1.3% (july-train) and +0.8% (holdout), the e-process path by up to 1.9 in log10 E, B's later KelpDAO tier changes,
and every expert's coverage by 0.2–0.5 pp on july-train. The information mode "clamp" (float arithmetic, experts
clamped to [0, 1] in the mix) already gave most of the ENS, e-process and tier differences (KelpDAO ENS coverage
0.903 → 0.825), while the experts' coverage shifts appeared only in "chain".

**Why variants.** (1) The chain scores on the Q15 grid (`uHist` is uint16 Q15, published values are Q15); the declared
metric scores float labels against Q15 forecasts, which by itself moves coverage where a label sits between grid
points (e.g. y = u in a calm tick). (2) The clamp result points at market-ticks locked at 100%, where clamped experts
equal 1 and a negative θ_ENS puts ENS just below the label.

**Variants (information only; labelled post hoc wherever quoted).** `parity_posthoc.py`, which imports `parity.py`,
re-runs its three modes, and stops unless the declared chain-vs-off L90 and coverage numbers come out identical:
- **A4, grid scoring.** Labels rounded half-even to Q15; float forecasts clamped and rounded half-even to Q15; chain
  values as committed. L90 = Σ loss10 / (10·2^15); coverage = share of y_Q15 ≤ q_Q15. Every DECLARE-3 tolerance is
  re-evaluated on that grid (per predictor L90 and coverage, ESN/ESN-FRZ, KelpDAO tier-change ticks and the e-process
  with grid labels and grid forecasts in the stream).
- **A5, where clamping bites.** Coverage of ENS and CP1 at market-ticks whose label is 1 (locked at 100%) and at the
  rest, per mode and set; on KelpDAO, the scaled-Δ bets of ENS against CP1 per mode (steps with d ≤ −0.999, with
  d ≥ 0.999, the mean bet, the max log10 E).

**Script hashes.**

| Script | sha256 | Role |
|---|---|---|
| `research/v12/parity_posthoc.py` | `3999510c9c80c9b3788a99db3e2dd97eeec75d915cee93f9b18fb8c005a40378` | A4, A5 |
