#!/usr/bin/env bash
# Reproduce S0.1 end to end from research/ (offline when tape/raw/*/rpc-cache is warm).
set -euo pipefail
cd "$(dirname "$0")"
PY=.venv/bin/python
[ -x "$PY" ] || { uv venv .venv --python 3.12 && uv pip install --python "$PY" -r requirements.txt; }
$PY build_tapes.py july-train july-holdout kelpdao
$PY mine_bank.py
$PY verify_tapes.py
$PY experiments.py
$PY vault_run.py
$PY write_outputs.py
$PY robustness.py
$PY report_tables.py
$PY -m unittest discover -s tests
