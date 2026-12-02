#!/usr/bin/env bash
# S0.1c pipeline. Run from anywhere; the repo directory name ends with a space, so every path is quoted.
set -euo pipefail
cd "$(dirname "$0")/.."
PY=.venv/bin/python
mkdir -p ensemble/cache
if [ "${SKIP_TUNE:-0}" != "1" ]; then
  $PY ensemble/tune.py | tee ensemble/cache/tune.log            # july-train only -> ensemble/train_choice.json
fi
$PY -m unittest discover -s ensemble/tests                      # no look-ahead, parity and reproduction tests
$PY -W ignore ensemble/evaluate.py | tee ensemble/cache/evaluate.log   # -> ensemble/results.json (about 4 min)
$PY -W ignore ensemble/vault.py | tee ensemble/cache/vault.log         # -> ensemble/vault.json
$PY ensemble/report_tables.py                                   # -> ensemble/tables.md
