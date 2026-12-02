# Foresight. Run from the repository root (its directory name may contain spaces: every path below is relative).
#
#   make reproduce        the four-arm KelpDAO experiment in Foundry (real Omni system contract); writes reports/reproduce.json
#   make test             every Solidity suite (default profile), then the TypeScript suites
#   make phase1           build + every test suite (Solidity, TypeScript, research) + sizes, logs in reports/tmp/
#
# Nothing here deploys, signs or sends a transaction. Deployment is in docs/operations.md.

SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c

RAW_KELPDAO      ?= tape/raw/kelpdao
REPRODUCE_DIR    ?= reports/tmp/reproduce-kelpdao
# full = the whole 24 h tape (KelpDAO, 2026-04-18/19); crunch = 3 h either side of the first lock;
# onset = the DEMO slice, 60 min before the first lock to 15 min after (19:00-20:15 UTC on KelpDAO).
REPRODUCE_WINDOW ?= full
# The full day needs far more than the default 2^32 test gas (the reactive-test-lib engine stores every log it routes).
REPRODUCE_GAS    ?= 1000000000000
PYTHON           ?= research/.venv/bin/python

.PHONY: help build test test-sol test-e2e test-ts test-research reproduce reproduce-fixture sizes gas \
        verify-team-bytecode phase1 clean-reports

help:
	@sed -n '2,8p' Makefile

build:
	forge build

test: test-sol test-ts

test-sol: build
	forge test

# The e2e suites on reactive-test-lib (omni branch). Build first: --match-path compiles sparsely.
test-e2e: build
	forge test --match-path 'test/e2e/*'

test-ts:
	npx vitest run

test-research:
	@if [ -x "$(PYTHON)" ]; then cd research && .venv/bin/python -m unittest discover -s tests; \
	else echo "research venv missing: cd research && uv venv .venv --python 3.12 && uv pip install --python .venv/bin/python -r requirements.txt"; exit 1; fi

# The experiment. With the real KelpDAO tape present it is prepared (window, depositor schedule, encoder, chunks) into
# $(REPRODUCE_DIR) and replayed; without it, the lab's synthetic fixture is replayed instead.
reproduce: build
	@if [ -f "$(RAW_KELPDAO)/manifest.json" ]; then \
		npx tsx script/reproduce/prepare_tape.ts "$(RAW_KELPDAO)" --out "$(REPRODUCE_DIR)" --window $(REPRODUCE_WINDOW) > /dev/null; \
		echo "tape: $(RAW_KELPDAO) (window $(REPRODUCE_WINDOW)) -> $(REPRODUCE_DIR)"; \
		REPRODUCE_TAPE="$(REPRODUCE_DIR)" forge test --match-path test/integration/Reproduce.t.sol \
			--gas-limit $(REPRODUCE_GAS) -vv; \
	else \
		echo "$(RAW_KELPDAO) absent: replaying the synthetic lab fixture (tape/fixtures/synthetic)"; \
		$(MAKE) reproduce-fixture; \
	fi
	@echo "results: reports/reproduce.json"

reproduce-fixture: build
	REPRODUCE_OUT=reports/reproduce.json forge test --match-path test/integration/Reproduce.t.sol -vv

sizes:
	forge build --sizes

gas: build
	forge test --match-test 'test_gas' -vv

# Builds the team submodule standalone (its own foundry.toml) and diffs runtime code, immutables masked, against
# eth_getCode at the addresses in deploy/<network>.json. Read-only RPC calls only.
verify-team-bytecode:
	script/verify_team_bytecode.sh

phase1: build
	@mkdir -p reports/tmp
	forge test 2>&1 | tee reports/tmp/forge-test.log | tail -n 5
	npx vitest run 2>&1 | tee reports/tmp/vitest.log | tail -n 8
	@if [ -x "$(PYTHON)" ]; then (cd research && .venv/bin/python -m unittest discover -s tests 2>&1 | tee ../reports/tmp/research.log | tail -n 4); fi
	forge build --sizes 2>&1 > reports/tmp/sizes.log || true
	@echo "logs in reports/tmp/; summary in reports/phase1.md"

clean-reports:
	rm -rf reports/tmp
