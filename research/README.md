# research/: spike S0.1 "Skill (twin first)"

Python 3.12 float twin of the Foresight model (spec §4), a fixed-point emulation of the brain formats
(`docs/brain-api.md`), the tape builders and the episode miner. The findings are in
[`docs/research/S0.1-skill-report.md`](../docs/research/S0.1-skill-report.md); the draft pre-registration is
[`docs/PREREG.draft.md`](../docs/PREREG.draft.md).

## Reproduce

```bash
# or, in one go: ./run_all.sh
cd "research"                                     # the repo directory name ends with a space: quote it
uv venv .venv --python 3.12 && uv pip install --python .venv/bin/python -r requirements.txt
.venv/bin/python build_tapes.py july-train july-holdout kelpdao   # tape/raw/<tape>/{manifest,logs,truth}
.venv/bin/python mine_bank.py                                      # tape/raw/bank-v0/ (universe, episodes, tapes)
.venv/bin/python verify_tapes.py                                   # mirror, cache and hash checks
.venv/bin/python experiments.py                                    # results/main.json (+ cache/runs.pkl)
.venv/bin/python vault_run.py                                      # results/vault.json
.venv/bin/python write_outputs.py                                  # config.json, weights_float.json
.venv/bin/python robustness.py                                     # results/seeds_extra.json, h_sensitivity.json
.venv/bin/python report_tables.py                                  # docs/research/S0.1-tables.md
.venv/bin/python -m unittest discover -s tests                     # unit tests of the twin
```

Every RPC response is cached in `tape/raw/<tape>/rpc-cache/rpc.sqlite` (keyed by sha256 of method and params), so
a rebuild from the cache is offline and byte-identical; `manifest.json` records the sha256 of `logs.jsonl` and
`truth.jsonl`. With an empty cache the builders need roughly 10 min per July tape, 2 min for KelpDAO and about
40 min for the bank, at the polite rates in `rpc.py`.

## Files

| File | What it does |
|---|---|
| `rpc.py` | Cached, batched JSON-RPC over a pool of keyless archive endpoints (blastapi, mevblocker, thirdweb, tenderly), with per-endpoint batch caps and 429 backoff. `eth_getLogs` goes to tenderly (wide ranges) |
| `chain.py` | Addresses, topics, ABI helpers (Multicall3 `aggregate3`), and `BlockClock`, which resolves "last block with timestamp <= T" from log anchors, probing only intervals with a missed slot |
| `build_tapes.py` | july-train, july-holdout, kelpdao in the `tape/SCHEMA.md` format |
| `mine_bank.py` | The spec §7.3 miner and one tape per episode (bank-v0) |
| `tape.py` | Loader, exact Morpho mirror, and the per-tick stream FR-LAB sees (5 Morpho topics, Aave updates after the lab's 0.25 pp / 5 min filter, truth resync every tick) |
| `model.py` | Float twin: reservoir from a seed, features, NLMS pinball heads, ACI, e-process; `FixedBrain` (integer step/predict/update) |
| `fixed_twin.py` | Fixed-point run of the chosen configuration |
| `experiments.py` | Tuning (july-train only), evaluation, bootstrap CIs, decision metrics, e-process power, ablation, seeds, quantization |
| `vault_sim.py`, `vault_run.py` | Rough vault counterfactual (arms A, C2, D, B, B-PRE) at matched idle |
| `write_outputs.py` | `config.json` and `weights_float.json` for later stages |
| `robustness.py` | 20 extra reservoir seeds and the H sensitivity (information only) |
| `run_all.sh` | Everything above, in order |
| `report_tables.py` | Renders the result tables into markdown |

## Data conventions

- **Tape windows.** Time-specified tapes use fromBlock = first block with timestamp > fromTime and toBlock = last
  block with timestamp <= toTime (july-train: 22,913,695 .. 22,949,536). The block-specified kelpdao tape uses
  fromTime = ts(fromBlock) - 1, so its first truth row is the pre-state.
- **Truth.** Row k is read at T_k = fromTime + 80k from the last block with timestamp <= T_k, with one
  Multicall3 `aggregate3` per row: `market(id)` for the three markets and Aave `getReserveData(WETH)`.
- **Aave u.** `u = liquidityRate / (variableBorrowRate * (1 - RF))`, with RF read from the reserve configuration in
  the same call (15% on every tape). This is the rate-implied supply usage ratio, the only quantity an RC can get
  from `ReserveDataUpdated` without extra reads. It ignores unbacked and treasury accrual; on Base Sepolia it was
  within 0.25 pp of debt / (debt + liquidity) (design record). truth.jsonl stores the raw rates as well.
- **bank-v0 truth** is produced by the exact mirror from genesis (all six Morpho topics) and the latest Aave update
  at each boundary, then spot-checked against an archive `eth_call` at every 120th row plus the last; the
  manifest of each episode records the check. A bank row's `block` is the last block at or before T that carries a
  tracked log (Morpho, any universe market, or Aave WETH); the tracked state there equals the state at the last
  block at or before T. This is a deviation from "eth_call at every boundary" made to stay polite to keyless RPCs; the
  mirror is exact to the wei (0 mismatches over every July and KelpDAO row, and over 4,348 weekly samples of the 32
  bank markets).
- **Labels and inputs** follow the lab, not mainnet: the mirror is resynced from truth at every tick, AccrueInterest
  is not an input, and Aave updates pass the lab's re-emission filter.

## Numbers this package fixes for later stages

`config.json` (H, leak shift, eta, gammas, hand rule, feature centring and scaling, event-input and label
definitions, e-process constants, tape hashes) and `weights_float.json` (persistence init and end-of-warm-up
weights, with Q8.24 lanes and the provisional weights hash). The reservoir seed in both is **provisional**: the
real seed comes from a Lasna block hash committed in `PreRegistry` (spec §3.1), so the end-of-warm-up weights must
be recomputed with it. The persistence init (and its hash) does not depend on the seed.

## Sizes and what to commit

- July and KelpDAO tapes: about 35 MB of `logs.jsonl` + `truth.jsonl` together.
- bank-v0: 702 episode directories, about 510 MB of jsonl (each window carries 8 h of dense Aave updates), plus
  `universe.json`, `episodes.json` and `manifest.json` (with every episode's sha256). The episodes are fully
  regenerable with `mine_bank.py`, so the recommendation is to commit only the three index files and the
  `ep*/manifest.json` files, or to use Git LFS for `ep*/*.jsonl`. `.gitignore` is outside this package.
- `rpc-cache/` (about 0.8 GB in total) and `research/cache/` are git-ignored.

## Results at a glance (details in the report)

| | july-holdout | kelpdao | bank-v0 (702 episodes) |
|---|---|---|---|
| Model / CP\* (L90) | 1.120 [1.052, 1.194] | 0.912 [0.686, 1.242] | 1.254 [1.236, 1.273] |
| Model / LIN | 1.098 [1.048, 1.153] | 1.001 [0.829, 1.191] | 1.169 [1.156, 1.182] |
| Model / FROZEN | 0.917 [0.873, 0.962] | 0.666 [0.520, 0.888] | 0.870 [0.860, 0.881] |
| Coverage of q90\* | 0.901 | 0.895 | 0.899 |
