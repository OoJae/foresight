#!/usr/bin/env bash
# S0.1d pipeline. Run from anywhere; the repo directory name ends with a space, so every path is quoted.
set -euo pipefail
cd "$(dirname "$0")/.."
PY=.venv/bin/python
export PYTHONDONTWRITEBYTECODE=1
mkdir -p floor/cache
if [ "${SKIP_TUNE:-0}" != "1" ]; then
  $PY -W ignore floor/tune.py | tee floor/cache/tune.log                     # july-train only -> floor/train_choice.json
  $PY -W ignore floor/addendum_tune.py | tee floor/cache/addendum_tune.log   # july-train only -> floor/addendum_choice.json
fi
$PY -W ignore -m unittest discover -s floor/tests                            # no look-ahead, parity, frontier, accounting
$PY -W ignore floor/forecasts.py | tee floor/cache/forecasts.log             # checks the hashes -> floor/cache/forecasts.pkl
$PY -W ignore floor/evaluate.py | tee floor/cache/evaluate.log               # -> floor/results.json
$PY -W ignore floor/posthoc_same_config.py | tee floor/cache/posthoc.log     # ADDENDUM-2 (post hoc) -> posthoc_same_config.json
$PY floor/report_tables.py                                                   # -> floor/tables.md
