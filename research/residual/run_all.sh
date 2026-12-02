#!/usr/bin/env bash
# S0.1b end to end, from research/ (needs the S0.1 caches: research/cache/*.pkl, runs.pkl; see research/README.md).
# Note: tune.py rewrites train_choice.json (and its timestamp); the committed file records the original choice.
set -euo pipefail
cd "$(dirname "$0")/.."
PY=.venv/bin/python
mkdir -p residual/cache
[ "${SKIP_TUNE:-0}" = 1 ] || $PY residual/tune.py
$PY -m unittest discover -s residual/tests
rm -f residual/cache/champion_runs.pkl
$PY residual/evaluate.py
$PY residual/vault_b.py
$PY residual/posthoc_cpw.py
$PY residual/finalize.py
$PY residual/report_tables.py > residual/cache/tables.md
